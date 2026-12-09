#include <algorithm>
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <numeric>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

using i64 = std::int64_t;

// =====================================================
// Accelerator configuration
// =====================================================

struct Config {

    int M, K, N;

    int rowZero;
    int bZero;
    int aZero;
};

// =====================================================
// Input matrices
// =====================================================

struct Inputs {

    std::vector<int> A, B;
};

// Generate nonzero signed INT8 values

int nonzero(std::mt19937& rng) {

    std::uniform_int_distribution<int> d(-128, 126);

    int x = d(rng);

    return x < 0 ? x : x + 1;
}

// =====================================================
// Insert individual zero elements
// =====================================================

void insertZeros(
    std::vector<int>& v,
    int percent,
    std::mt19937& rng
) {

    std::vector<int> eligible;

    for (int i = 0; i < int(v.size()); ++i) {

        if (v[i] != 0) {

            eligible.push_back(i);
        }
    }

    std::shuffle(
        eligible.begin(),
        eligible.end(),
        rng
    );

    int count =
        int(eligible.size()) * percent / 100;

    for (int i = 0; i < count; ++i) {

        v[eligible[i]] = 0;
    }
}

// =====================================================
// Generate sparse input matrices
// =====================================================

Inputs makeInputs(
    const Config& s,
    std::mt19937& rng
) {

    Inputs in {

        std::vector<int>(s.M * s.K),

        std::vector<int>(s.K * s.N)
    };

    for (auto& x : in.A) {

        x = nonzero(rng);
    }

    for (auto& x : in.B) {

        x = nonzero(rng);
    }

    // Select random rows for structured sparsity

    std::vector<int> rows(s.K);

    std::iota(
        rows.begin(),
        rows.end(),
        0
    );

    std::shuffle(
        rows.begin(),
        rows.end(),
        rng
    );

    // Set entire rows of B to zero

    for (
        int i = 0;
        i < s.K * s.rowZero / 100;
        ++i
    ) {

        for (int c = 0; c < s.N; ++c) {

            in.B[rows[i] * s.N + c] = 0;
        }
    }

    // Additional unstructured sparsity

    insertZeros(in.B, s.bZero, rng);

    insertZeros(in.A, s.aZero, rng);

    return in;
}

// =====================================================
// Compressed matrix representation
// =====================================================

struct Compressed {

    std::vector<int> rows;

    std::vector<int> A, B;
};

// =====================================================
// Structured sparsity compression
// =====================================================

Compressed compress(
    const Config& s,
    const Inputs& in
) {

    Compressed v;

    // Identify active rows of B

    for (int k = 0; k < s.K; ++k) {

        bool active = false;

        for (int c = 0; c < s.N; ++c) {

            if (in.B[k * s.N + c] != 0) {

                active = true;
            }
        }

        if (active) {

            v.rows.push_back(k);
        }
    }

    int R = int(v.rows.size());

    v.A.resize(s.M * R);

    v.B.resize(R * s.N);

    // Compress the corresponding columns of A
    // and rows of B

    for (int g = 0; g < R; ++g) {

        int k = v.rows[g];

        for (int r = 0; r < s.M; ++r) {

            v.A[r * R + g] =
                in.A[r * s.K + k];
        }

        for (int c = 0; c < s.N; ++c) {

            v.B[g * s.N + c] =
                in.B[k * s.N + c];
        }
    }

    return v;
}

// =====================================================
// Performance counters
// =====================================================

struct Result {

    int active = 0;

    i64 cycles = 0;

    i64 executed = 0;

    i64 zeroSkipped = 0;

    i64 structural = 0;

    i64 aReads = 0;

    i64 bReads = 0;

    std::vector<i64> C;
};

// =====================================================
// Cycle-level sparse systolic array
// =====================================================

Result simulate(
    const Config& s,
    const Compressed& v
) {

    Result out;

    int R = int(v.rows.size());

    out.active = R;

    out.structural =
        i64(s.M) * s.N * (s.K - R);

    out.C.assign(s.M * s.N, 0);

    // Completely zero weight matrix

    if (R == 0) {

        return out;
    }

    // Pipeline registers

    std::vector<int> a(s.M * s.N, 0);

    std::vector<int> b(s.M * s.N, 0);

    std::vector<int> na(s.M * s.N);

    std::vector<int> nb(s.M * s.N);

    // =================================================
    // Main clock cycle simulation
    // =================================================

    for (
        int t = 0;
        t < R + s.M + s.N - 2;
        ++t
    ) {

        for (int r = 0; r < s.M; ++r) {

            for (int c = 0; c < s.N; ++c) {

                int x = r * s.N + c;

                int qa = t - r;

                int qb = t - c;

                // =====================================
                // Horizontal propagation of A
                // =====================================

                if (c > 0) {

                    na[x] = a[x - 1];

                } else if (qa >= 0 && qa < R) {

                    na[x] = v.A[r * R + qa];

                    ++out.aReads;

                } else {

                    na[x] = 0;
                }

                // =====================================
                // Vertical propagation of B
                // =====================================

                if (r > 0) {

                    nb[x] = b[x - s.N];

                } else if (qb >= 0 && qb < R) {

                    nb[x] = v.B[qb * s.N + c];

                    ++out.bReads;

                } else {

                    nb[x] = 0;
                }

                // =====================================
                // Active operand detection
                // =====================================

                int g = t - r - c;

                if (g >= 0 && g < R) {

                    // PE-level zero skipping

                    if (na[x] == 0 || nb[x] == 0) {

                        ++out.zeroSkipped;

                    } else {

                        // Execute MAC operation

                        out.C[x] +=

                            i64(na[x]) * nb[x];

                        ++out.executed;
                    }
                }
            }
        }

        // Simultaneous register updates

        a.swap(na);

        b.swap(nb);

        ++out.cycles;
    }

    return out;
}

// =====================================================
// Golden reference and counter verification
// =====================================================

void verify(
    const Config& s,
    const Inputs& in,
    const Result& out
) {

    std::vector<i64> gold(s.M * s.N, 0);

    i64 executed = 0;

    // Dense reference multiplication

    for (int r = 0; r < s.M; ++r) {

        for (int c = 0; c < s.N; ++c) {

            for (int k = 0; k < s.K; ++k) {

                int a = in.A[r * s.K + k];

                int b = in.B[k * s.N + c];

                gold[r * s.N + c] +=
                    i64(a) * b;

                if (a != 0 && b != 0) {

                    ++executed;
                }
            }
        }
    }

    // Independently verify active rows

    int active = 0;

    for (int k = 0; k < s.K; ++k) {

        auto first =
            in.B.begin() + k * s.N;

        if (std::any_of(

            first,

            first + s.N,

            [](int x) {
                return x != 0;
            }

        )) {

            ++active;
        }
    }

    i64 dense =
        i64(s.M) * s.K * s.N;

    i64 structural =
        i64(s.M) * s.N * (s.K - active);

    // Verify all performance counters

    if (

        out.C != gold ||

        out.executed != executed ||

        out.active != active ||

        out.structural != structural ||

        out.zeroSkipped !=
            dense - structural - executed ||

        out.cycles !=

            (active
             ? active + s.M + s.N - 2
             : 0) ||

        out.aReads !=
            i64(s.M) * active ||

        out.bReads !=
            i64(s.N) * active
    ) {

        throw std::runtime_error(
            "GEMM or counter mismatch"
        );
    }
}

// =====================================================
// Run simulation and generate performance report
// =====================================================

void run(
    const Config& s,
    std::mt19937& rng,
    bool print
) {

    auto in = makeInputs(s, rng);

    auto v = compress(s, in);

    auto out = simulate(s, v);

    verify(s, in, out);

    if (!print) {

        return;
    }

    i64 dense =
        i64(s.M) * s.K * s.N;

    i64 denseCycles =
        s.K + s.M + s.N - 2;

    i64 denseBytes =
        i64(s.M + s.N) * s.K;

    i64 sparseBytes =
        out.aReads + out.bReads;

    std::cout

        << "Active K rows: "
        << out.active

        << "\nRemoved K rows: "
        << s.K - out.active

        << "\nDense compute cycles: "
        << denseCycles

        << "\nSparse compute cycles: "
        << out.cycles

        << "\nDense scalar MACs: "
        << dense

        << "\nExecuted MACs: "
        << out.executed

        << "\nPE zero-skipped MACs: "
        << out.zeroSkipped

        << "\nStructurally skipped MACs: "
        << out.structural

        << "\nDense operand bytes: "
        << denseBytes

        << "\nCompressed operand bytes: "
        << sparseBytes

        << std::fixed

        << std::setprecision(2)

        << "\nMAC reduction: "
        << 100.0 * (dense - out.executed) / dense

        << "%"

        << "\nCompute cycle reduction: "

        << 100.0 *
           (denseCycles - out.cycles) /
           denseCycles

        << "%"

        << "\nCompute speedup: ";

    if (out.cycles) {

        std::cout

            << double(denseCycles) / out.cycles

            << "x";

    } else {

        std::cout
            << "N/A (no compute cycles)";
    }

    std::cout

        << "\nPASS: sparse GEMM "
           "and counters matched\n";
}

// =====================================================
// Automated correctness testing
// =====================================================

void selfTest() {

    std::mt19937 rng(42);

    int cases = 0;

    // Directed test configurations

    for (Config s : {

        Config{4, 16, 4, 0, 0, 0},

        Config{4, 16, 4, 50, 0, 0},

        Config{4, 16, 4, 100, 0, 0},

        Config{7, 9, 5, 25, 60, 20},

        Config{1, 1, 1, 0, 100, 0},

        Config{1, 1, 1, 0, 0, 100},

        Config{1, 1, 1, 0, 0, 0}

    }) {

        run(s, rng, false);

        ++cases;
    }

    // Randomized test configurations

    std::uniform_int_distribution<int>

        dim(1, 12),

        pct(0, 100);

    for (int i = 0; i < 100; ++i) {

        run({

            dim(rng),

            dim(rng),

            dim(rng),

            pct(rng),

            pct(rng),

            pct(rng)

        }, rng, false);

        ++cases;
    }

    std::cout

        << "PASS: "

        << cases

        << " sparse configurations\n";
}

// =====================================================
// Main function
// =====================================================

int main(int argc, char** argv) {

    try {

        if (

            argc == 2 &&

            std::string(argv[1]) == "--self-test"
        ) {

            selfTest();

            return 0;
        }

        // Default configuration

        Config s {

            4,      // M

            16,     // K

            4,      // N

            50,     // Zero row percentage

            0,      // Additional B sparsity

            0       // A sparsity
        };

        // Read command-line arguments

        if (argc == 7) {

            s = {

                std::stoi(argv[1]),

                std::stoi(argv[2]),

                std::stoi(argv[3]),

                std::stoi(argv[4]),

                std::stoi(argv[5]),

                std::stoi(argv[6])
            };

        } else if (argc != 1) {

            throw std::runtime_error(

                "Usage: sparse_gemm_sim "
                "M K N ROW_ZERO B_ZERO A_ZERO"
            );
        }

        // Validate configuration

        if (

            s.M < 1 || s.M > 64 ||

            s.N < 1 || s.N > 64 ||

            s.K < 1 || s.K > 1024 ||

            s.rowZero < 0 || s.rowZero > 100 ||

            s.bZero < 0 || s.bZero > 100 ||

            s.aZero < 0 || s.aZero > 100
        ) {

            throw std::runtime_error(
                "Invalid configuration"
            );
        }

        std::mt19937 rng(42);

        run(s, rng, true);

        return 0;

    } catch (const std::exception& e) {

        std::cerr

            << "ERROR: "

            << e.what()

            << "\n";

        return 1;
    }
}