#include <algorithm>
#include <cstdint>
#include <iomanip>
#include <iostream>
#include <random>
#include <stdexcept>
#include <string>
#include <vector>

using i64 = std::int64_t;

// =====================================================
// Dataflow modes
// =====================================================

enum class Mode {
    OS,
    WS,
    IS,
    AUTO
};

const char* name(Mode m) {
    switch (m) {
        case Mode::OS: return "OS";
        case Mode::WS: return "WS";
        case Mode::IS: return "IS";
        default: return "AUTO";
    }
}

Mode parseMode(const std::string& s) {
    if (s == "OS" || s == "os")
        return Mode::OS;

    if (s == "WS" || s == "ws")
        return Mode::WS;

    if (s == "IS" || s == "is")
        return Mode::IS;

    if (s == "AUTO" || s == "auto")
        return Mode::AUTO;

    throw std::runtime_error(
        "Mode must be OS, WS, IS or AUTO"
    );
}

// =====================================================
// Matrix and tile configuration
// =====================================================

struct Shape {
    int M, K, N, T;

    int mt() const {
        return (M + T - 1) / T;
    }

    int kt() const {
        return (K + T - 1) / T;
    }

    int nt() const {
        return (N + T - 1) / T;
    }
};

// =====================================================
// Hardware performance counters
// =====================================================

struct Stats {
    i64 cycles = 0;

    i64 ar = 0;
    i64 br = 0;
    i64 cr = 0;
    i64 cw = 0;

    i64 usefulMACs = 0;
    i64 computeCycles = 0;

    i64 bytes() const {
        return ar + br + 8 * (cr + cw);
    }
};

// =====================================================
// Analytical performance predictor
// =====================================================

Stats predict(const Shape& s, Mode m) {

    i64 M = s.M;
    i64 K = s.K;
    i64 N = s.N;
    i64 T = s.T;

    i64 mt = s.mt();
    i64 kt = s.kt();
    i64 nt = s.nt();

    i64 tiles = mt * kt * nt;

    Stats p;

    p.ar = M * K *
           (m == Mode::IS ? 1 : nt);

    p.br = K * N *
           (m == Mode::WS ? 1 : mt);

    p.cr = (m == Mode::OS)
           ? 0
           : M * N * (kt - 1);

    p.cw = M * N *
           (m == Mode::OS ? 1 : kt);

    i64 aLoads = (m == Mode::IS)
                 ? mt * kt
                 : tiles;

    i64 bLoads = (m == Mode::WS)
                 ? nt * kt
                 : tiles;

    p.cycles = (3 * T + 2) * tiles
               + T * (aLoads + bLoads);

    p.computeCycles = (3 * T - 2) * tiles;

    p.usefulMACs = M * K * N;

    return p;
}

// =====================================================
// Adaptive dataflow scheduler
// =====================================================

Mode chooseMode(const Shape& s) {

    Mode best = Mode::OS;

    for (Mode m : {Mode::WS, Mode::IS}) {

        if (predict(s, m).bytes() <
            predict(s, best).bytes()) {

            best = m;
        }
    }

    return best;
}

// =====================================================
// Cycle-level systolic processing array
// =====================================================

class Array {

    int T;

    std::vector<i64> a;
    std::vector<i64> b;

    std::vector<i64> nextA;
    std::vector<i64> nextB;

    std::vector<i64> acc;

public:

    explicit Array(int t)
        : T(t),
          a(t * t),
          b(t * t),
          nextA(t * t),
          nextB(t * t),
          acc(t * t) {}

    void clear() {

        std::fill(a.begin(), a.end(), 0);

        std::fill(b.begin(), b.end(), 0);

        std::fill(acc.begin(), acc.end(), 0);
    }

    // Simulate one hardware clock cycle

    void tick(
        int step,
        const std::vector<i64>& A,
        const std::vector<i64>& B,
        int mr,
        int kr,
        int nr,
        Stats& st
    ) {

        for (int r = 0; r < T; ++r) {

            for (int c = 0; c < T; ++c) {

                int x = r * T + c;

                int qa = step - r;
                int qb = step - c;

                // A moves horizontally

                nextA[x] = c
                    ? a[x - 1]
                    : (qa >= 0 && qa < T
                       ? A[r * T + qa]
                       : 0);

                // B moves vertically

                nextB[x] = r
                    ? b[x - T]
                    : (qb >= 0 && qb < T
                       ? B[qb * T + c]
                       : 0);

                // Multiply-accumulate operation

                acc[x] += nextA[x] * nextB[x];

                // Count useful MAC operations

                int q = step - r - c;

                if (r < mr &&
                    c < nr &&
                    q >= 0 &&
                    q < kr) {

                    ++st.usefulMACs;
                }
            }
        }

        // Simultaneous register update

        a.swap(nextA);
        b.swap(nextB);

        ++st.cycles;
        ++st.computeCycles;
    }

    i64 get(int r, int c) const {
        return acc[r * T + c];
    }
};

// =====================================================
// Simulation result
// =====================================================

struct Result {

    Mode mode;

    Stats st;

    std::vector<i64> C;
};

// =====================================================
// Main accelerator simulation
// =====================================================

Result simulate(
    const Shape& s,
    const std::vector<i64>& A,
    const std::vector<i64>& B,
    Mode requested
) {

    Mode mode = requested == Mode::AUTO
                ? chooseMode(s)
                : requested;

    Result out {
        mode,
        {},
        std::vector<i64>(s.M * s.N, 0)
    };

    Stats& st = out.st;

    int T = s.T;

    Array pe(T);

    std::vector<i64> at(T * T);
    std::vector<i64> bt(T * T);
    std::vector<i64> localC(T * T);

    // Execute one matrix tile

    auto tile = [&](int m, int k, int n) {

        int i = m * T;
        int j = n * T;
        int h = k * T;

        int mr = std::min(T, s.M - i);
        int kr = std::min(T, s.K - h);
        int nr = std::min(T, s.N - j);

        // =============================================
        // PREP state
        // =============================================

        ++st.cycles;

        // =============================================
        // LOAD_A state
        // =============================================

        if (mode != Mode::IS || n == 0) {

            std::fill(at.begin(), at.end(), 0);

            for (int q = 0; q < T; ++q) {

                for (int r = 0; r < mr; ++r) {

                    if (q < kr) {

                        at[r * T + q] =
                            A[(i + r) * s.K + h + q];

                        ++st.ar;
                    }
                }

                ++st.cycles;
            }
        }

        // =============================================
        // LOAD_B state
        // =============================================

        if (mode != Mode::WS || m == 0) {

            std::fill(bt.begin(), bt.end(), 0);

            for (int q = 0; q < T; ++q) {

                for (int c = 0; c < nr; ++c) {

                    if (q < kr) {

                        bt[q * T + c] =
                            B[(h + q) * s.N + j + c];

                        ++st.br;
                    }
                }

                ++st.cycles;
            }
        }

        // =============================================
        // LAUNCH state
        // =============================================

        pe.clear();

        ++st.cycles;

        // =============================================
        // Systolic array computation
        // =============================================

        for (int t = 0; t < 3 * T - 2; ++t) {

            pe.tick(
                t,
                at,
                bt,
                mr,
                kr,
                nr,
                st
            );
        }

        // Observe completion signal

        ++st.cycles;

        // Initialize OS partial sums

        if (mode == Mode::OS && k == 0) {

            std::fill(
                localC.begin(),
                localC.end(),
                0
            );
        }

        // =============================================
        // COMMIT state
        // =============================================

        for (int r = 0; r < mr; ++r) {

            for (int c = 0; c < nr; ++c) {

                int x = (i + r) * s.N + j + c;

                i64 value = pe.get(r, c);

                if (mode == Mode::OS) {

                    // Keep partial sums locally

                    localC[r * T + c] += value;

                    // Write only completed outputs

                    if (k == s.kt() - 1) {

                        out.C[x] =
                            localC[r * T + c];

                        ++st.cw;
                    }

                } else {

                    // Read previous partial sum

                    if (k != 0) {

                        value += out.C[x];

                        ++st.cr;
                    }

                    // Write updated partial sum

                    out.C[x] = value;

                    ++st.cw;
                }
            }
        }

        ++st.cycles;
    };

    // =================================================
    // Output-stationary traversal
    // =================================================

    if (mode == Mode::OS) {

        for (int m = 0; m < s.mt(); ++m)

            for (int n = 0; n < s.nt(); ++n)

                for (int k = 0; k < s.kt(); ++k)

                    tile(m, k, n);
    }

    // =================================================
    // Weight-stationary traversal
    // =================================================

    else if (mode == Mode::WS) {

        for (int n = 0; n < s.nt(); ++n)

            for (int k = 0; k < s.kt(); ++k)

                for (int m = 0; m < s.mt(); ++m)

                    tile(m, k, n);
    }

    // =================================================
    // Input-stationary traversal
    // =================================================

    else {

        for (int m = 0; m < s.mt(); ++m)

            for (int k = 0; k < s.kt(); ++k)

                for (int n = 0; n < s.nt(); ++n)

                    tile(m, k, n);
    }

    return out;
}

// =====================================================
// Golden reference matrix multiplication
// =====================================================

std::vector<i64> reference(
    const Shape& s,
    const std::vector<i64>& A,
    const std::vector<i64>& B
) {

    std::vector<i64> C(s.M * s.N, 0);

    for (int i = 0; i < s.M; ++i) {

        for (int j = 0; j < s.N; ++j) {

            for (int k = 0; k < s.K; ++k) {

                C[i * s.N + j] +=
                    A[i * s.K + k] *
                    B[k * s.N + j];
            }
        }
    }

    return C;
}

// =====================================================
// Correctness and performance verification
// =====================================================

void verify(
    const Shape& s,
    const Result& r,
    const std::vector<i64>& gold
) {

    Stats p = predict(s, r.mode);

    const Stats& a = r.st;

    if (
        r.C != gold ||
        a.cycles != p.cycles ||
        a.ar != p.ar ||
        a.br != p.br ||
        a.cr != p.cr ||
        a.cw != p.cw ||
        a.usefulMACs != p.usefulMACs ||
        a.computeCycles != p.computeCycles
    ) {

        throw std::runtime_error(
            "GEMM or counter mismatch"
        );
    }
}

// =====================================================
// Random signed INT8 input generation
// =====================================================

void fill(
    std::vector<i64>& x,
    std::mt19937& rng
) {

    std::uniform_int_distribution<int> d(
        -128, 127
    );

    for (auto& v : x) {

        v = d(rng);
    }
}

// =====================================================
// Performance report
// =====================================================

void print(
    const Shape& s,
    const Result& r
) {

    const Stats& a = r.st;

    double macRate =
        double(a.usefulMACs) / a.cycles;

    double util =
        100.0 * macRate / (s.T * s.T);

    double computeUtil =
        100.0 * a.usefulMACs /
        (a.computeCycles * s.T * s.T);

    std::cout
        << "Mode: " << name(r.mode)

        << "\nCycles: " << a.cycles

        << "\nCompute cycles: "
        << a.computeCycles

        << "\nA reads: " << a.ar

        << "\nB reads: " << a.br

        << "\nC reads: " << a.cr

        << "\nC writes: " << a.cw

        << "\nScratchpad traffic (bytes): "
        << a.bytes()

        << "\nUseful MACs: "
        << a.usefulMACs

        << std::fixed
        << std::setprecision(2)

        << "\nMACs/cycle: "
        << macRate

        << "\nEnd-to-end PE utilization: "
        << util << "%"

        << "\nCompute-phase PE utilization: "
        << computeUtil << "%"

        << "\nPASS: GEMM and counters matched\n";
}

// =====================================================
// Automated self-test
// =====================================================

void selfTest() {

    std::mt19937 rng(42);

    std::vector<Shape> shapes = {

        {12, 12, 12, 4},

        {12, 4, 4, 4},

        {4, 4, 12, 4},

        {7, 9, 5, 4},

        {1, 1, 1, 1},

        {1, 1, 1, 4}
    };

    std::uniform_int_distribution<int> d(
        1, 12
    );

    std::uniform_int_distribution<int> t(
        1, 6
    );

    // Generate 100 randomized configurations

    for (int i = 0; i < 100; ++i) {

        shapes.push_back({

            d(rng),

            d(rng),

            d(rng),

            t(rng)
        });
    }

    int cases = 0;

    for (const Shape& s : shapes) {

        std::vector<i64> A(s.M * s.K);

        std::vector<i64> B(s.K * s.N);

        fill(A, rng);

        fill(B, rng);

        auto gold = reference(s, A, B);

        for (Mode m : {

            Mode::OS,

            Mode::WS,

            Mode::IS,

            Mode::AUTO

        }) {

            auto r = simulate(s, A, B, m);

            verify(s, r, gold);

            if (m == Mode::AUTO) {

                for (Mode other : {

                    Mode::OS,

                    Mode::WS,

                    Mode::IS

                }) {

                    if (
                        r.st.bytes() >
                        predict(s, other).bytes()
                    ) {

                        throw std::runtime_error(
                            "Scheduler mismatch"
                        );
                    }
                }
            }

            ++cases;
        }
    }

    // Directed scheduler verification

    if (
        chooseMode(shapes[0]) != Mode::OS ||

        chooseMode(shapes[1]) != Mode::WS ||

        chooseMode(shapes[2]) != Mode::IS
    ) {

        throw std::runtime_error(
            "Directed scheduler test failed"
        );
    }

    std::cout
        << "PASS: "
        << cases
        << " simulations matched GEMM and counters\n";
}

// =====================================================
// Main function
// =====================================================

int main(int argc, char* argv[]) {

    try {

        if (
            argc == 2 &&
            std::string(argv[1]) == "--self-test"
        ) {

            selfTest();

            return 0;
        }

        // Default configuration

        Shape s {
            12, 12, 12, 4
        };

        Mode m = Mode::AUTO;

        // Command-line configuration

        if (argc == 6) {

            s = {

                std::stoi(argv[1]),

                std::stoi(argv[2]),

                std::stoi(argv[3]),

                std::stoi(argv[4])
            };

            m = parseMode(argv[5]);

        } else if (argc != 1) {

            throw std::runtime_error(
                "Usage: systolic_sim M K N TILE MODE"
            );
        }

        // Validate configuration

        if (
            s.M < 1 ||
            s.K < 1 ||
            s.N < 1 ||
            s.T < 1 ||

            s.M > 256 ||
            s.K > 256 ||
            s.N > 256 ||
            s.T > 32
        ) {

            throw std::runtime_error(
                "Dimensions 1..256; TILE 1..32"
            );
        }

        std::mt19937 rng(42);

        std::vector<i64> A(s.M * s.K);

        std::vector<i64> B(s.K * s.N);

        fill(A, rng);

        fill(B, rng);

        auto r = simulate(s, A, B, m);

        verify(
            s,
            r,
            reference(s, A, B)
        );

        print(s, r);

        return 0;

    } catch (const std::exception& e) {

        std::cerr
            << "ERROR: "
            << e.what()
            << "\n";

        return 1;
    }
}