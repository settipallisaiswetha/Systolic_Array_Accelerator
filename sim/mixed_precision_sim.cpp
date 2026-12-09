#include <algorithm>
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

using i64 = std::int64_t;
using Word = std::uint16_t;

// =====================================================
// Accelerator configuration
// =====================================================

struct Config {

    int M, K, N, bits;

    int lanes() const {
        return 16 / bits;
    }

    int groups() const {
        return (K + lanes() - 1) / lanes();
    }
};

// =====================================================
// Pack signed integer into a 16-bit operand
// =====================================================

Word packLane(
    Word word,
    int value,
    int lane,
    int bits
) {

    unsigned mask = (1u << bits) - 1u;

    return static_cast<Word>(
        word |
        ((static_cast<unsigned>(value) & mask)
         << (lane * bits))
    );
}

// =====================================================
// Extract and sign-extend packed integer
// =====================================================

int unpackLane(
    Word word,
    int lane,
    int bits
) {

    unsigned mask = (1u << bits) - 1u;

    unsigned x =
        (static_cast<unsigned>(word) >>
         (lane * bits)) & mask;

    int value = static_cast<int>(x);

    // Sign extension

    if (x & (1u << (bits - 1))) {

        value -= (1 << bits);
    }

    return value;
}

// =====================================================
// Performance counters
// =====================================================

struct Result {

    i64 cycles = 0;

    i64 macs = 0;

    i64 packedMACs = 0;

    i64 aWords = 0;

    i64 bWords = 0;

    std::vector<i64> C;
};

// =====================================================
// Cycle-level mixed-precision systolic array
// =====================================================

Result simulate(
    const Config& s,
    const std::vector<int>& A,
    const std::vector<int>& B
) {

    int L = s.lanes();

    int G = s.groups();

    int M = s.M;

    int N = s.N;

    int K = s.K;

    // Packed input matrices

    std::vector<Word> ap(M * G, 0);

    std::vector<Word> bp(G * N, 0);

    // =================================================
    // Pack matrix A
    // =================================================

    for (int r = 0; r < M; ++r) {

        for (int k = 0; k < K; ++k) {

            ap[r * G + k / L] = packLane(

                ap[r * G + k / L],

                A[r * K + k],

                k % L,

                s.bits
            );
        }
    }

    // =================================================
    // Pack matrix B
    // =================================================

    for (int k = 0; k < K; ++k) {

        for (int c = 0; c < N; ++c) {

            bp[(k / L) * N + c] = packLane(

                bp[(k / L) * N + c],

                B[k * N + c],

                k % L,

                s.bits
            );
        }
    }

    // =================================================
    // PE pipeline registers
    // =================================================

    std::vector<Word> a(M * N, 0);

    std::vector<Word> b(M * N, 0);

    std::vector<Word> nextA(M * N, 0);

    std::vector<Word> nextB(M * N, 0);

    Result out;

    out.C.assign(M * N, 0);

    // =================================================
    // Main cycle simulation
    // =================================================

    for (int t = 0; t < G + M + N - 2; ++t) {

        for (int r = 0; r < M; ++r) {

            for (int c = 0; c < N; ++c) {

                int x = r * N + c;

                int qa = t - r;

                int qb = t - c;

                // =====================================
                // Horizontal propagation of A
                // =====================================

                if (c > 0) {

                    nextA[x] = a[x - 1];

                } else if (qa >= 0 && qa < G) {

                    nextA[x] = ap[r * G + qa];

                    ++out.aWords;

                } else {

                    nextA[x] = 0;
                }

                // =====================================
                // Vertical propagation of B
                // =====================================

                if (r > 0) {

                    nextB[x] = b[x - N];

                } else if (qb >= 0 && qb < G) {

                    nextB[x] = bp[qb * N + c];

                    ++out.bWords;

                } else {

                    nextB[x] = 0;
                }

                // =====================================
                // Determine active packed group
                // =====================================

                int g = t - r - c;

                if (g >= 0 && g < G) {

                    ++out.packedMACs;

                    // ================================
                    // Parallel packed MAC lanes
                    // ================================

                    for (int l = 0; l < L; ++l) {

                        // Ignore padded lanes

                        if (g * L + l < K) {

                            i64 av = unpackLane(

                                nextA[x],

                                l,

                                s.bits
                            );

                            i64 bv = unpackLane(

                                nextB[x],

                                l,

                                s.bits
                            );

                            // 64-bit accumulation

                            out.C[x] += av * bv;

                            ++out.macs;
                        }
                    }
                }
            }
        }

        // Simultaneous pipeline register update

        a.swap(nextA);

        b.swap(nextB);

        ++out.cycles;
    }

    return out;
}

// =====================================================
// Golden reference GEMM
// =====================================================

std::vector<i64> reference(
    const Config& s,
    const std::vector<int>& A,
    const std::vector<int>& B
) {

    std::vector<i64> C(s.M * s.N, 0);

    for (int r = 0; r < s.M; ++r) {

        for (int c = 0; c < s.N; ++c) {

            for (int k = 0; k < s.K; ++k) {

                C[r * s.N + c] +=

                    i64(A[r * s.K + k]) *

                    B[k * s.N + c];
            }
        }
    }

    return C;
}

// =====================================================
// Generate inputs and verify results
// =====================================================

Result run(
    const Config& s,
    std::mt19937& rng
) {

    int lo = -(1 << (s.bits - 1));

    int hi = (1 << (s.bits - 1)) - 1;

    std::uniform_int_distribution<int> d(lo, hi);

    std::vector<int> A(s.M * s.K);

    std::vector<int> B(s.K * s.N);

    for (auto& v : A) {

        v = d(rng);
    }

    for (auto& v : B) {

        v = d(rng);
    }

    // Test signed boundary values

    A[0] = lo;

    B[0] = lo;

    A.back() = hi;

    B.back() = hi;

    // Run accelerator

    auto out = simulate(s, A, B);

    // Verify results and performance counters

    if (

        out.C != reference(s, A, B) ||

        out.cycles !=
            s.groups() + s.M + s.N - 2 ||

        out.macs !=
            i64(s.M) * s.N * s.K ||

        out.packedMACs !=
            i64(s.M) * s.N * s.groups() ||

        out.aWords !=
            i64(s.M) * s.groups() ||

        out.bWords !=
            i64(s.N) * s.groups()
    ) {

        throw std::runtime_error(
            "Matrix or counter mismatch"
        );
    }

    return out;
}

// =====================================================
// Performance report
// =====================================================

void report(
    const Config& s,
    const Result& r
) {

    i64 slots =
        r.cycles * s.M * s.N * s.lanes();

    i64 pad =
        r.packedMACs * s.lanes() - r.macs;

    std::cout

        << "Precision: INT" << s.bits

        << "\nLanes per PE: "
        << s.lanes()

        << "\nPacked K groups: "
        << s.groups()

        << "\nCompute cycles: "
        << r.cycles

        << "\nUseful scalar MACs: "
        << r.macs

        << "\nActive packed PE cycles: "
        << r.packedMACs

        << "\nPadded lane slots: "
        << pad

        << "\nA packed words: "
        << r.aWords

        << "\nB packed words: "
        << r.bWords

        << "\nPacked input bytes: "
        << 2 * (r.aWords + r.bWords)

        << "\nResult bytes: "
        << 8LL * s.M * s.N

        << std::fixed
        << std::setprecision(2)

        << "\nMACs/cycle: "
        << double(r.macs) / r.cycles

        << "\nCompute lane utilization: "
        << 100.0 * r.macs / slots

        << "%"

        << "\nPASS: GEMM and counters matched\n";
}

// =====================================================
// Automated testing
// =====================================================

void selfTest() {

    std::mt19937 rng(42);

    std::uniform_int_distribution<int> mn(1, 8);

    std::uniform_int_distribution<int> k(1, 33);

    int tests = 0;

    for (int bits : {4, 8, 16}) {

        // Exhaustive signed encoding verification

        int lo = -(1 << (bits - 1));

        int hi = (1 << (bits - 1)) - 1;

        for (int v = lo; v <= hi; ++v) {

            if (

                unpackLane(

                    packLane(0, v, 0, bits),

                    0,

                    bits

                ) != v
            ) {

                throw std::runtime_error(
                    "Signed lane encoding failed"
                );
            }
        }

        // Directed test configurations

        for (Config s : {

            Config{4, 32, 4, bits},

            Config{7, 9, 5, bits},

            Config{1, 1, 1, bits},

            Config{1, 2, 4, bits}

        }) {

            run(s, rng);

            ++tests;
        }

        // Randomized test configurations

        for (int i = 0; i < 100; ++i) {

            run({

                mn(rng),

                k(rng),

                mn(rng),

                bits

            }, rng);

            ++tests;
        }
    }

    std::cout

        << "PASS: "

        << tests

        << " mixed-precision simulations\n";
}

// =====================================================
// Main function
// =====================================================

int main(int argc, char** argv) {

    try {

        // Automated testing mode

        if (

            argc == 2 &&

            std::string(argv[1]) == "--self-test"
        ) {

            selfTest();

            return 0;
        }

        // Default configuration

        Config s {

            4, 32, 4, 4
        };

        // User-defined configuration

        if (argc == 5) {

            s = {

                std::stoi(argv[1]),

                std::stoi(argv[2]),

                std::stoi(argv[3]),

                std::stoi(argv[4])
            };

        } else if (argc != 1) {

            throw std::runtime_error(
                "Usage: mixed_precision_sim M K N bits"
            );
        }

        // Configuration validation

        if (

            s.M < 1 ||

            s.M > 64 ||

            s.N < 1 ||

            s.N > 64 ||

            s.K < 1 ||

            s.K > 1024 ||

            (s.bits != 4 &&
             s.bits != 8 &&
             s.bits != 16)
        ) {

            throw std::runtime_error(
                "M,N: 1..64; K: 1..1024; bits: 4,8,16"
            );
        }

        std::mt19937 rng(42);

        report(s, run(s, rng));

        return 0;

    } catch (const std::exception& e) {

        std::cerr

            << "ERROR: "

            << e.what()

            << "\n";

        return 1;
    }
}