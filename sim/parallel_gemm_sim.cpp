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

    int M, K, N, T, P, B, bits;

    // T = Tile size
    // P = Number of Split-K layers
    // B = Number of independent clusters

    int lanes() const {
        return 16 / bits;
    }

    int chunk() const {
        return (K + P - 1) / P;
    }

    int groups() const {
        return (chunk() + lanes() - 1) / lanes();
    }

    int mt() const {
        return (M + T - 1) / T;
    }

    int nt() const {
        return (N + T - 1) / T;
    }
};

// =====================================================
// Signed packed arithmetic
// =====================================================

Word pack(
    Word w,
    int x,
    int l,
    int bits
) {

    unsigned mask = (1u << bits) - 1;

    return Word(
        w | ((unsigned(x) & mask) << (l * bits))
    );
}

int unpack(
    Word w,
    int l,
    int bits
) {

    unsigned x =
        (unsigned(w) >> (l * bits)) &
        ((1u << bits) - 1);

    return int(x) -
        ((x & (1u << (bits - 1)))
         ? (1 << bits) : 0);
}

// =====================================================
// Performance counters
// =====================================================

struct Stats {

    i64 cycles = 0;
    i64 macs = 0;

    i64 aReads = 0;
    i64 bReads = 0;

    i64 wordSlots = 0;
    i64 writes = 0;
    i64 adds = 0;
};

// =====================================================
// Individual 2D systolic layer
// =====================================================

struct Layer {

    int T, G;

    std::vector<Word> A, B;

    std::vector<Word> a, b;

    std::vector<Word> na, nb;

    std::vector<i64> acc;

    Layer(int t, int g)
        : T(t),
          G(g),
          A(t * g),
          B(g * t),
          a(t * t),
          b(t * t),
          na(t * t),
          nb(t * t),
          acc(t * t) {}

    void clear() {

        std::fill(a.begin(), a.end(), 0);

        std::fill(b.begin(), b.end(), 0);

        std::fill(acc.begin(), acc.end(), 0);
    }

    // Simulate one clock cycle for this layer

    void tick(
        int t,
        const Config& s,
        int p,
        int mr,
        int nr,
        Stats& st
    ) {

        for (int r = 0; r < T; ++r) {

            for (int c = 0; c < T; ++c) {

                int x = r * T + c;

                int qa = t - r;

                int qb = t - c;

                // Horizontal operand propagation

                na[x] = c
                    ? a[x - 1]
                    : (qa >= 0 && qa < G
                       ? A[r * G + qa] : 0);

                // Vertical operand propagation

                nb[x] = r
                    ? b[x - T]
                    : (qb >= 0 && qb < G
                       ? B[qb * T + c] : 0);

                int g = t - r - c;

                if (g >= 0 && g < G) {

                    for (
                        int l = 0;
                        l < s.lanes();
                        ++l
                    ) {

                        int h = g * s.lanes() + l;

                        int k = p * s.chunk() + h;

                        // Ignore invalid or padded lanes

                        if (
                            r < mr &&
                            c < nr &&
                            h < s.chunk() &&
                            k < s.K
                        ) {

                            acc[x] +=

                                i64(unpack(
                                    na[x], l, s.bits
                                )) *

                                unpack(
                                    nb[x], l, s.bits
                                );

                            ++st.macs;
                        }
                    }
                }
            }
        }

        // Simultaneous register updates

        a.swap(na);

        b.swap(nb);
    }
};

// =====================================================
// Accelerator output
// =====================================================

struct Result {

    Stats st;

    std::vector<i64> C;
};

// =====================================================
// 3D Split-K accelerator simulation
// =====================================================

Result simulate(
    const Config& s,
    const std::vector<int>& A,
    const std::vector<int>& B
) {

    int T = s.T;

    int G = s.groups();

    int L = s.lanes();

    // Create independent systolic layers

    std::vector<Layer> layers;

    for (int p = 0; p < s.P; ++p) {

        layers.emplace_back(T, G);
    }

    Result out;

    out.C.assign(s.M * s.N, 0);

    auto& st = out.st;

    // =================================================
    // Matrix tiling
    // =================================================

    for (int mi = 0; mi < s.mt(); ++mi) {

        for (int ni = 0; ni < s.nt(); ++ni) {

            int i = mi * T;

            int j = ni * T;

            int mr = std::min(T, s.M - i);

            int nr = std::min(T, s.N - j);

            // =========================================
            // LOAD state
            // =========================================

            for (int g = 0; g < G; ++g) {

                // Load all layers in parallel

                for (int p = 0; p < s.P; ++p) {

                    auto& e = layers[p];

                    // Load packed A operands

                    for (int r = 0; r < T; ++r) {

                        Word w = 0;

                        for (int l = 0; l < L; ++l) {

                            int h = g * L + l;

                            int k = p * s.chunk() + h;

                            if (
                                r < mr &&
                                h < s.chunk() &&
                                k < s.K
                            ) {

                                w = pack(
                                    w,
                                    A[(i + r) * s.K + k],
                                    l,
                                    s.bits
                                );

                                ++st.aReads;
                            }
                        }

                        e.A[r * G + g] = w;

                        ++st.wordSlots;
                    }

                    // Load packed B operands

                    for (int c = 0; c < T; ++c) {

                        Word w = 0;

                        for (int l = 0; l < L; ++l) {

                            int h = g * L + l;

                            int k = p * s.chunk() + h;

                            if (
                                c < nr &&
                                h < s.chunk() &&
                                k < s.K
                            ) {

                                w = pack(
                                    w,
                                    B[k * s.N + j + c],
                                    l,
                                    s.bits
                                );

                                ++st.bReads;
                            }
                        }

                        e.B[g * T + c] = w;

                        ++st.wordSlots;
                    }
                }

                // All layers loaded in the same cycle

                ++st.cycles;
            }

            // =========================================
            // LAUNCH state
            // =========================================

            for (auto& e : layers) {

                e.clear();
            }

            ++st.cycles;

            // =========================================
            // Parallel 3D computation
            // =========================================

            for (int t = 0; t < G + 2 * T - 2; ++t) {

                for (int p = 0; p < s.P; ++p) {

                    layers[p].tick(
                        t,
                        s,
                        p,
                        mr,
                        nr,
                        st
                    );
                }

                // All layers advance together

                ++st.cycles;
            }

            // Observe engine completion

            ++st.cycles;

            // =========================================
            // Partial-sum reduction and STORE
            // =========================================

            for (int r = 0; r < T; ++r) {

                for (int c = 0; c < T; ++c) {

                    if (r < mr && c < nr) {

                        i64 sum =
                            layers[0].acc[r * T + c];

                        for (int p = 1; p < s.P; ++p) {

                            sum +=
                                layers[p].acc[r * T + c];

                            ++st.adds;
                        }

                        out.C[(i + r) * s.N + j + c] =
                            sum;

                        ++st.writes;
                    }

                    // One output position per cycle

                    ++st.cycles;
                }
            }
        }
    }

    return out;
}

// =====================================================
// Golden reference matrix multiplication
// =====================================================

std::vector<i64> golden(
    const Config& s,
    const std::vector<int>& A,
    const std::vector<int>& B
) {

    std::vector<i64> C(s.M * s.N, 0);

    for (int i = 0; i < s.M; ++i) {

        for (int j = 0; j < s.N; ++j) {

            for (int k = 0; k < s.K; ++k) {

                C[i * s.N + j] +=

                    i64(A[i * s.K + k]) *

                    B[k * s.N + j];
            }
        }
    }

    return C;
}

// =====================================================
// 4D independent cluster simulation
// =====================================================

Stats batch(
    const Config& s,
    std::mt19937& rng
) {

    Stats total;

    int lim = 1 << (s.bits - 1);

    std::uniform_int_distribution<int> d(
        -lim,
        lim - 1
    );

    i64 tiles = i64(s.mt()) * s.nt();

    // Independent GEMM workloads

    for (int b = 0; b < s.B; ++b) {

        std::vector<int> A(s.M * s.K);

        std::vector<int> B(s.K * s.N);

        for (auto& x : A) {

            x = d(rng);
        }

        for (auto& x : B) {

            x = d(rng);
        }

        auto r = simulate(s, A, B);

        auto& v = r.st;

        // =============================================
        // Verify outputs and performance counters
        // =============================================

        if (

            r.C != golden(s, A, B) ||

            v.cycles !=

                tiles * (
                    2 * s.groups() +
                    2 * s.T +
                    s.T * s.T
                ) ||

            v.macs !=

                i64(s.M) * s.K * s.N ||

            v.aReads !=

                i64(s.M) * s.K * s.nt() ||

            v.bReads !=

                i64(s.K) * s.N * s.mt() ||

            v.wordSlots !=

                tiles * 2 * s.T *
                s.P * s.groups() ||

            v.writes !=

                i64(s.M) * s.N ||

            v.adds !=

                i64(s.M) * s.N * (s.P - 1)
        ) {

            throw std::runtime_error(
                "GEMM or counter mismatch"
            );
        }

        // Parallel execution latency

        total.cycles = std::max(
            total.cycles,
            v.cycles
        );

        // Aggregate performance counters

        total.macs += v.macs;

        total.aReads += v.aReads;

        total.bReads += v.bReads;

        total.wordSlots += v.wordSlots;

        total.writes += v.writes;

        total.adds += v.adds;
    }

    return total;
}

// =====================================================
// Automated testing
// =====================================================

void selfTest() {

    std::mt19937 rng(42);

    std::uniform_int_distribution<int>

        mn(1, 9),

        k(1, 25),

        t(1, 5),

        p(1, 6),

        b(1, 4);

    int cases = 0;

    for (int bits : {4, 8, 16}) {

        // Directed tests

        for (Config s : {

            Config{8, 32, 8, 4, 4, 1, bits},

            Config{7, 9, 5, 4, 4, 3, bits},

            Config{1, 1, 1, 1, 4, 2, bits}

        }) {

            batch(s, rng);

            ++cases;
        }

        // Randomized architecture configurations

        for (int i = 0; i < 50; ++i) {

            batch({

                mn(rng),

                k(rng),

                mn(rng),

                t(rng),

                p(rng),

                b(rng),

                bits

            }, rng);

            ++cases;
        }
    }

    std::cout

        << "PASS: "

        << cases

        << " parallel configurations\n";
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

        // Default accelerator configuration

        Config s {

            8,      // M

            32,     // K

            8,      // N

            4,      // Tile size

            4,      // Split-K layers

            4,      // Clusters

            4       // Precision
        };

        // Command-line configuration

        if (argc == 8) {

            s = {

                std::stoi(argv[1]),

                std::stoi(argv[2]),

                std::stoi(argv[3]),

                std::stoi(argv[4]),

                std::stoi(argv[5]),

                std::stoi(argv[6]),

                std::stoi(argv[7])
            };

        } else if (argc != 1) {

            throw std::runtime_error(
                "Usage: parallel_gemm_sim "
                "M K N TILE LAYERS CLUSTERS BITS"
            );
        }

        // Validate architecture

        if (

            s.M < 1 || s.M > 128 ||

            s.N < 1 || s.N > 128 ||

            s.K < 1 || s.K > 512 ||

            s.T < 1 || s.T > 16 ||

            s.P < 1 || s.P > 16 ||

            s.B < 1 || s.B > 16 ||

            (s.bits != 4 &&
             s.bits != 8 &&
             s.bits != 16)
        ) {

            throw std::runtime_error(
                "Invalid configuration"
            );
        }

        std::mt19937 rng(42);

        auto st = batch(s, rng);

        i64 pes =
            i64(s.T) * s.T * s.P * s.B;

        // 4D wrapper completion observation cycle

        i64 wall = st.cycles + 1;

        // =============================================
        // Performance report
        // =============================================

        std::cout

            << "Precision: INT"
            << s.bits

            << "\nSplit-K layers: "
            << s.P

            << "\nIndependent clusters: "
            << s.B

            << "\nTotal PEs: "
            << pes

            << "\nK per layer: "
            << s.chunk()

            << "\nPacked groups per layer: "
            << s.groups()

            << "\n3D cluster cycles: "
            << st.cycles

            << "\n4D wrapper cycles: "
            << wall

            << "\nUseful scalar MACs: "
            << st.macs

            << "\nValid A scalar reads: "
            << st.aReads

            << "\nValid B scalar reads: "
            << st.bReads

            << "\nPacked input slots (16-bit): "
            << st.wordSlots

            << "\nReduction additions: "
            << st.adds

            << "\nOutput writes: "
            << st.writes

            << std::fixed

            << std::setprecision(2)

            << "\nAggregate MACs/cycle: "
            << double(st.macs) / wall

            << "\nEnd-to-end lane utilization: "
            << 100.0 * st.macs /
               (wall * pes * s.lanes())

            << "%"

            << "\nPASS: all cluster GEMMs "
               "and counters matched\n";

        return 0;

    } catch (const std::exception& e) {

        std::cerr

            << "ERROR: "

            << e.what()

            << "\n";

        return 1;
    }
}