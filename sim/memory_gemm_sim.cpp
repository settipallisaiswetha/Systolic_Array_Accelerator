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
// Accelerator configuration
// =====================================================

struct Config {

    int M, K, N, T;

    int banks;
    int bw;
    int buffers;

    bool striped;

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
// Tile execution task
// =====================================================

struct Task {

    int m, k, n;
};

// =====================================================
// Individual memory request
// =====================================================

struct Request {

    bool isA;

    int source;
    int dest;
    int bank;
};

// =====================================================
// Tile buffer
// =====================================================

struct Slot {

    // 0 = Empty
    // 1 = Loading
    // 2 = Ready
    // 3 = Computing

    int state = 0;

    int id = -1;

    int g = 0;

    int step = 0;

    std::vector<int> A, B;

    std::vector<int> a, b;

    std::vector<int> na, nb;

    std::vector<i64> acc;

    std::vector<Request> pending;

    explicit Slot(int T)
        : A(T * T),
          B(T * T),
          a(T * T),
          b(T * T),
          na(T * T),
          nb(T * T),
          acc(T * T) {}
};

// =====================================================
// Performance counters
// =====================================================

struct Stats {

    i64 cycles = 0;

    i64 loadCycles = 0;

    i64 engineCycles = 0;

    i64 overlap = 0;

    i64 idleEngine = 0;

    i64 bankBlocked = 0;

    i64 bwBlocked = 0;

    i64 conflictCycles = 0;

    i64 bandwidthCycles = 0;

    i64 ar = 0;

    i64 br = 0;

    i64 cw = 0;

    i64 macs = 0;

    std::vector<i64> C;
};

// =====================================================
// Memory request generation
// =====================================================

void requests(
    const Config& s,
    Slot& x,
    const Task& t
) {

    x.pending.clear();

    int k = t.k * s.T + x.g;

    if (k >= s.K) {

        return;
    }

    // Generate A requests

    for (int r = 0; r < s.T; ++r) {

        int i = t.m * s.T + r;

        if (i >= s.M) {

            continue;
        }

        // Row-major or K-major striped layout

        int addr = s.striped

            ? k * s.M + i

            : i * s.K + k;

        x.pending.push_back({

            true,

            i * s.K + k,

            r * s.T + x.g,

            addr % s.banks
        });
    }

    // Generate B requests

    for (int c = 0; c < s.T; ++c) {

        int j = t.n * s.T + c;

        if (j >= s.N) {

            continue;
        }

        int addr =
            s.M * s.K + k * s.N + j;

        x.pending.push_back({

            false,

            k * s.N + j,

            x.g * s.T + c,

            addr % s.banks
        });
    }
}

// =====================================================
// Bank arbitration and memory loading
// =====================================================

void loadTick(
    const Config& s,
    Slot& x,
    const Task& t,
    const std::vector<int>& A,
    const std::vector<int>& B,
    Stats& st
) {

    // Each bank supports one access per clock

    std::vector<bool> used(
        s.banks,
        false
    );

    std::vector<Request> retry;

    int granted = 0;

    bool conflict = false;

    bool limited = false;

    for (const auto& r : x.pending) {

        // =============================================
        // Bank conflict
        // =============================================

        if (used[r.bank]) {

            ++st.bankBlocked;

            conflict = true;

            retry.push_back(r);
        }

        // =============================================
        // Global bandwidth limitation
        // =============================================

        else if (granted == s.bw) {

            ++st.bwBlocked;

            limited = true;

            retry.push_back(r);
        }

        // =============================================
        // Grant memory request
        // =============================================

        else {

            used[r.bank] = true;

            ++granted;

            if (r.isA) {

                x.A[r.dest] = A[r.source];

                ++st.ar;

            } else {

                x.B[r.dest] = B[r.source];

                ++st.br;
            }
        }
    }

    st.conflictCycles += conflict;

    st.bandwidthCycles += limited;

    // Retry blocked requests during the next clock

    x.pending.swap(retry);

    if (x.pending.empty()) {

        ++x.g;

        if (x.g == s.T) {

            // Tile completely loaded

            x.state = 2;

        } else {

            requests(s, x, t);
        }
    }
}

// =====================================================
// Cycle-level systolic processing engine
// =====================================================

void engineTick(
    const Config& s,
    Slot& x,
    const Task& t,
    Stats& st
) {

    int T = s.T;

    int W = 3 * T - 2;

    // =============================================
    // LAUNCH state
    // =============================================

    if (x.step == 0) {

        std::fill(
            x.a.begin(),
            x.a.end(),
            0
        );

        std::fill(
            x.b.begin(),
            x.b.end(),
            0
        );

        std::fill(
            x.acc.begin(),
            x.acc.end(),
            0
        );
    }

    // =============================================
    // Systolic computation
    // =============================================

    else if (x.step <= W) {

        int tick = x.step - 1;

        for (int r = 0; r < T; ++r) {

            for (int c = 0; c < T; ++c) {

                int z = r * T + c;

                int qa = tick - r;

                int qb = tick - c;

                // Horizontal propagation

                x.na[z] = c

                    ? x.a[z - 1]

                    : (qa >= 0 && qa < T

                       ? x.A[r * T + qa]

                       : 0);

                // Vertical propagation

                x.nb[z] = r

                    ? x.b[z - T]

                    : (qb >= 0 && qb < T

                       ? x.B[qb * T + c]

                       : 0);

                // Execute MAC

                x.acc[z] +=

                    i64(x.na[z]) * x.nb[z];

                int q = tick - r - c;

                if (

                    t.m * T + r < s.M &&

                    t.n * T + c < s.N &&

                    q >= 0 && q < T &&

                    t.k * T + q < s.K
                ) {

                    ++st.macs;
                }
            }
        }

        x.a.swap(x.na);

        x.b.swap(x.nb);
    }

    // =============================================
    // COMMIT state
    // One completion observation cycle precedes it
    // =============================================

    else if (x.step == W + 2) {

        for (

            int r = 0;

            r < T && t.m * T + r < s.M;

            ++r
        ) {

            for (

                int c = 0;

                c < T && t.n * T + c < s.N;

                ++c
            ) {

                int z =

                    (t.m * T + r) * s.N +

                    t.n * T + c;

                // Accumulate output tile

                st.C[z] += x.acc[r * T + c];

                // Count only completed output writes

                if (t.k == s.kt() - 1) {

                    ++st.cw;
                }
            }
        }

        // Release buffer

        x.state = 0;
    }

    ++x.step;
}

// =====================================================
// Full accelerator cycle simulation
// =====================================================

Stats simulate(
    const Config& s,
    const std::vector<int>& A,
    const std::vector<int>& B
) {

    // Generate output-stationary tile traversal

    std::vector<Task> tasks;

    for (int m = 0; m < s.mt(); ++m) {

        for (int n = 0; n < s.nt(); ++n) {

            for (int k = 0; k < s.kt(); ++k) {

                tasks.push_back({m, k, n});
            }
        }
    }

    // Create one or two tile buffers

    std::vector<Slot> slots;

    for (int i = 0; i < s.buffers; ++i) {

        slots.emplace_back(s.T);
    }

    Stats st;

    st.C.assign(s.M * s.N, 0);

    int next = 0;

    int done = 0;

    // =============================================
    // Global hardware clock
    // =============================================

    while (done < int(tasks.size())) {

        int loader = -1;

        int engine = -1;

        // Identify currently active buffers

        for (int i = 0; i < s.buffers; ++i) {

            if (slots[i].state == 1) {

                loader = i;
            }

            if (slots[i].state == 3) {

                engine = i;
            }
        }

        // =========================================
        // Schedule ready computation
        // =========================================

        if (engine < 0) {

            for (int i = 0; i < s.buffers; ++i) {

                if (

                    slots[i].state == 2 &&

                    (engine < 0 ||

                     slots[i].id < slots[engine].id)
                ) {

                    engine = i;
                }
            }

            if (engine >= 0) {

                slots[engine].state = 3;

                slots[engine].step = 0;
            }
        }

        // =========================================
        // Schedule next memory loading operation
        // =========================================

        if (

            loader < 0 &&

            next < int(tasks.size())
        ) {

            for (int i = 0; i < s.buffers; ++i) {

                if (slots[i].state != 0) {

                    continue;
                }

                loader = i;

                auto& x = slots[i];

                x.state = 1;

                x.id = next++;

                x.g = 0;

                std::fill(
                    x.A.begin(),
                    x.A.end(),
                    0
                );

                std::fill(
                    x.B.begin(),
                    x.B.end(),
                    0
                );

                requests(
                    s,
                    x,
                    tasks[x.id]
                );

                break;
            }
        }

        // =========================================
        // Memory loader clock
        // =========================================

        if (loader >= 0) {

            auto& x = slots[loader];

            loadTick(
                s,
                x,
                tasks[x.id],
                A,
                B,
                st
            );

            ++st.loadCycles;
        }

        // =========================================
        // Compute engine clock
        // =========================================

        if (engine >= 0) {

            auto& x = slots[engine];

            engineTick(
                s,
                x,
                tasks[x.id],
                st
            );

            ++st.engineCycles;

            if (x.state == 0) {

                ++done;
            }

        } else {

            ++st.idleEngine;
        }

        // Track memory-compute overlap

        if (loader >= 0 && engine >= 0) {

            ++st.overlap;
        }

        // Detect scheduler failure

        if (loader < 0 && engine < 0) {

            throw std::runtime_error(
                "Scheduler deadlock"
            );
        }

        ++st.cycles;
    }

    return st;
}

// =====================================================
// Golden reference and counter verification
// =====================================================

void verify(
    const Config& s,
    const std::vector<int>& A,
    const std::vector<int>& B,
    const Stats& st
) {

    std::vector<i64> gold(s.M * s.N, 0);

    for (int r = 0; r < s.M; ++r) {

        for (int c = 0; c < s.N; ++c) {

            for (int k = 0; k < s.K; ++k) {

                gold[r * s.N + c] +=

                    i64(A[r * s.K + k]) *

                    B[k * s.N + c];
            }
        }
    }

    i64 tiles =

        i64(s.mt()) * s.kt() * s.nt();

    if (

        st.C != gold ||

        st.macs != i64(s.M) * s.K * s.N ||

        st.ar != i64(s.M) * s.K * s.nt() ||

        st.br != i64(s.K) * s.N * s.mt() ||

        st.cw != i64(s.M) * s.N ||

        st.engineCycles != tiles * (3 * s.T + 1) ||

        st.loadCycles < tiles * s.T ||

        st.cycles !=

            st.loadCycles +

            st.engineCycles -

            st.overlap ||

        st.cycles !=

            st.engineCycles +

            st.idleEngine ||

        (s.buffers == 1 && st.overlap != 0)
    ) {

        throw std::runtime_error(
            "GEMM or counter mismatch"
        );
    }
}

// =====================================================
// Performance report
// =====================================================

void report(
    const Stats& st,
    const Config& s
) {

    std::cout

        << "Buffers: "
        << s.buffers

        << "\nTotal cycles: "
        << st.cycles

        << "\nLoader busy cycles: "
        << st.loadCycles

        << "\nEngine busy cycles: "
        << st.engineCycles

        << "\nOverlapped cycles: "
        << st.overlap

        << "\nEngine idle cycles: "
        << st.idleEngine

        << "\nBank-conflict cycles: "
        << st.conflictCycles

        << "\nBank-blocked request attempts: "
        << st.bankBlocked

        << "\nBandwidth-limited cycles: "
        << st.bandwidthCycles

        << "\nBandwidth-blocked request attempts: "
        << st.bwBlocked

        << "\nA reads: "
        << st.ar

        << "\nB reads: "
        << st.br

        << "\nC writes: "
        << st.cw

        << "\nLogical traffic bytes: "
        << st.ar + st.br + 8 * st.cw

        << "\nUseful MACs: "
        << st.macs

        << std::fixed

        << std::setprecision(2)

        << "\nMACs/cycle: "

        << double(st.macs) / st.cycles

        << "\nPE utilization: "

        << 100.0 * st.macs /

           (st.cycles * s.T * s.T)

        << "%"

        << "\nPASS: GEMM and counters matched\n";
}

// =====================================================
// Compare single and double buffering
// =====================================================

void run(
    Config s,
    std::mt19937& rng,
    bool print
) {

    std::uniform_int_distribution<int> d(
        -128,
        127
    );

    std::vector<int> A(s.M * s.K);

    std::vector<int> B(s.K * s.N);

    for (auto& v : A) {

        v = d(rng);
    }

    for (auto& v : B) {

        v = d(rng);
    }

    // Single buffering

    s.buffers = 1;

    auto single = simulate(s, A, B);

    verify(s, A, B, single);

    // Double buffering

    s.buffers = 2;

    auto dual = simulate(s, A, B);

    verify(s, A, B, dual);

    // Verify both configurations

    if (

        single.C != dual.C ||

        dual.cycles > single.cycles ||

        single.loadCycles != dual.loadCycles ||

        single.bankBlocked != dual.bankBlocked ||

        single.bwBlocked != dual.bwBlocked
    ) {

        throw std::runtime_error(
            "Buffer comparison mismatch"
        );
    }

    if (print) {

        s.buffers = 1;

        report(single, s);

        s.buffers = 2;

        report(dual, s);

        std::cout

            << "Double-buffer speedup: "

            << double(single.cycles) /
               dual.cycles

            << "x\n";
    }
}

// =====================================================
// Main function
// =====================================================

int main(int argc, char** argv) {

    try {

        std::mt19937 rng(42);

        // =========================================
        // Automated verification
        // =========================================

        if (

            argc == 2 &&

            std::string(argv[1]) == "--self-test"
        ) {

            std::uniform_int_distribution<int>

                d(1, 12),

                t(1, 5),

                b(1, 8);

            for (int i = 0; i < 100; ++i) {

                run({

                    d(rng),

                    d(rng),

                    d(rng),

                    t(rng),

                    b(rng),

                    b(rng),

                    1,

                    i % 2 != 0

                }, rng, false);
            }

            std::cout

                << "PASS: 200 buffer simulations\n";

            return 0;
        }

        // Default architecture

        Config s {

            8,      // M

            8,      // K

            8,      // N

            4,      // Tile size

            4,      // Memory banks

            8,      // Maximum grants per cycle

            1,      // Buffer count

            false   // Row-major layout
        };

        // Command-line configuration

        if (argc == 8) {

            std::string layout = argv[7];

            if (

                layout != "ROW" &&

                layout != "STRIPED"
            ) {

                throw std::runtime_error(
                    "Layout must be ROW or STRIPED"
                );
            }

            s = {

                std::stoi(argv[1]),

                std::stoi(argv[2]),

                std::stoi(argv[3]),

                std::stoi(argv[4]),

                std::stoi(argv[5]),

                std::stoi(argv[6]),

                1,

                layout == "STRIPED"
            };

        } else if (argc != 1) {

            throw std::runtime_error(

                "Usage: memory_gemm_sim "

                "M K N TILE BANKS BW ROW|STRIPED"
            );
        }

        // Validate configuration

        if (

            s.M < 1 || s.K < 1 || s.N < 1 ||

            s.M > 128 || s.K > 128 || s.N > 128 ||

            s.T < 1 || s.T > 16 ||

            s.banks < 1 || s.banks > 128 ||

            s.bw < 1 || s.bw > 128
        ) {

            throw std::runtime_error(
                "Invalid configuration"
            );
        }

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