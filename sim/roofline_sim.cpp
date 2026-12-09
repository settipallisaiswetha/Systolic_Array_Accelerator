#define main memory_gemm_original_main
#include "memory_gemm_sim.cpp"
#undef main

#include <cmath>

// =====================================================
// Roofline performance information
// =====================================================

struct Roof {

    double intensity;

    double peak;

    double bw;

    double ridge;

    double memoryRoof;

    double limit;

    double achieved;

    double efficiency;

    std::string bound;
};

// =====================================================
// Roofline performance analysis
// =====================================================

Roof analyze(
    i64 macs,
    i64 bytes,
    i64 cycles,
    double peak,
    double bw
) {

    if (
        macs <= 0 ||
        bytes <= 0 ||
        cycles <= 0 ||
        !std::isfinite(peak) ||
        !std::isfinite(bw) ||
        peak <= 0 ||
        bw <= 0
    ) {

        throw std::runtime_error(
            "Invalid roofline inputs"
        );
    }

    Roof r{};

    // Arithmetic intensity

    r.intensity =
        double(macs) / bytes;

    // Peak computational throughput

    r.peak = peak;

    // Memory bandwidth

    r.bw = bw;

    // Ridge point

    r.ridge =
        peak / bw;

    // Memory performance roof

    r.memoryRoof =
        r.intensity * bw;

    // Maximum achievable theoretical throughput

    r.limit =
        std::min(peak, r.memoryRoof);

    // Actual simulated throughput

    r.achieved =
        double(macs) / cycles;

    // Roofline efficiency

    r.efficiency =
        100 * r.achieved / r.limit;

    // =================================================
    // Workload classification
    // =================================================

    double eps =
        1e-9 * std::max(peak, r.memoryRoof);

    if (
        std::abs(peak - r.memoryRoof) <= eps
    ) {

        r.bound = "BALANCED";

    } else if (r.memoryRoof < peak) {

        r.bound = "MEMORY";

    } else {

        r.bound = "COMPUTE";
    }

    // Verify achieved performance does not exceed roof

    if (r.achieved > r.limit * (1 + 1e-9)) {

        throw std::runtime_error(
            "Throughput exceeds roof: check inputs"
        );
    }

    return r;
}

// =====================================================
// Convert cycle simulation counters into roofline data
// =====================================================

Roof fromStats(
    const Config& s,
    const Stats& st
) {

    // Shared input banks.
    // Each granted request transfers one INT8 byte.

    double bw = std::min({

        s.banks,

        s.bw,

        2 * s.T
    });

    return analyze(

        st.macs,

        st.ar + st.br,

        st.cycles,

        s.T * s.T,

        bw
    );
}

// =====================================================
// Print roofline performance report
// =====================================================

void printRoof(
    const Roof& r,
    double MHz
) {

    std::cout

        << std::fixed

        << std::setprecision(3)

        << "Arithmetic intensity (MAC/byte): "
        << r.intensity

        << "\nInput bandwidth ceiling (byte/cycle): "
        << r.bw

        << "\nCompute peak (MAC/cycle): "
        << r.peak

        << "\nRidge point (MAC/byte): "
        << r.ridge

        << "\nMemory roof (MAC/cycle): "
        << r.memoryRoof

        << "\nRoofline limit (MAC/cycle): "
        << r.limit

        << "\nAchieved (MAC/cycle): "
        << r.achieved

        << "\nRoofline efficiency (%): "
        << r.efficiency

        << "\nTheoretical limiting roof: "
        << r.bound

        << "\nAssumed clock (MHz): "
        << MHz

        << "\nAchieved GMAC/s: "

        << r.achieved * MHz / 1000.0

        << "\nRoofline GMAC/s: "

        << r.limit * MHz / 1000.0

        << "\nAchieved GOP/s (2 ops/MAC): "

        << 2 * r.achieved * MHz / 1000.0

        << "\n";
}

// =====================================================
// Run existing memory simulator
// =====================================================

Stats trial(const Config& s) {

    std::mt19937 rng(42);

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

    // Run Stage 21E cycle simulator

    auto st = simulate(s, A, B);

    // Verify GEMM and all counters

    verify(s, A, B, st);

    return st;
}

// =====================================================
// Automated architecture sweep and CSV output
// =====================================================

void sweep() {

    std::cout

        << "M,K,N,tile,banks,bw,layout,buffers,"

        << "cycles,input_bytes,output_bytes,macs,"

        << "intensity,peak,bandwidth_ceiling,"

        << "memory_roof,roofline,achieved,"

        << "efficiency,bound\n";

    std::cout

        << std::fixed

        << std::setprecision(6);

    // Sweep matrix dimensions

    for (int dim : {4, 8, 16, 32}) {

        // Sweep systolic array sizes

        for (int tile : {2, 4, 8}) {

            // Sweep number of memory banks

            for (int banks : {2, 4, 8}) {

                // Sweep available bandwidth

                for (int bw : {1, 4, 8}) {

                    // Sweep memory layouts

                    for (bool striped : {false, true}) {

                        // Sweep buffer configurations

                        for (int buffers : {1, 2}) {

                            Config s {

                                dim,

                                dim,

                                dim,

                                tile,

                                banks,

                                bw,

                                buffers,

                                striped
                            };

                            auto st = trial(s);

                            auto r = fromStats(s, st);

                            // Export performance data

                            std::cout

                                << s.M << ','

                                << s.K << ','

                                << s.N << ','

                                << s.T << ','

                                << s.banks << ','

                                << s.bw << ','

                                << (s.striped
                                    ? "STRIPED"
                                    : "ROW") << ','

                                << s.buffers << ','

                                << st.cycles << ','

                                << st.ar + st.br << ','

                                << 8 * st.cw << ','

                                << st.macs << ','

                                << r.intensity << ','

                                << r.peak << ','

                                << r.bw << ','

                                << r.memoryRoof << ','

                                << r.limit << ','

                                << r.achieved << ','

                                << r.efficiency << ','

                                << r.bound << '\n';
                        }
                    }
                }
            }
        }
    }
}

// =====================================================
// Automated verification
// =====================================================

void roofTest() {

    // Verify all three roofline classifications

    if (

        analyze(
            100, 100, 100, 16, 4
        ).bound != "MEMORY" ||

        analyze(
            100, 25, 100, 16, 4
        ).bound != "BALANCED" ||

        analyze(
            100, 10, 100, 16, 4
        ).bound != "COMPUTE"
    ) {

        throw std::runtime_error(
            "Roof classification failed"
        );
    }

    std::mt19937 rng(7);

    std::uniform_int_distribution<int>

        d(1, 12),

        t(1, 6),

        b(1, 8);

    // Randomized architectural testing

    for (int i = 0; i < 50; ++i) {

        Config s {

            d(rng),

            d(rng),

            d(rng),

            t(rng),

            b(rng),

            b(rng),

            1,

            i % 2 != 0
        };

        for (int buffers : {1, 2}) {

            s.buffers = buffers;

            auto st = trial(s);

            fromStats(s, st);
        }
    }

    std::cout

        << "PASS: 100 roofline simulations "

        << "and 3 classification tests\n";
}

// =====================================================
// Main function
// =====================================================

int main(int argc, char** argv) {

    try {

        // =============================================
        // Self-test mode
        // =============================================

        if (

            argc == 2 &&

            std::string(argv[1]) == "--self-test"
        ) {

            roofTest();

            return 0;
        }

        // =============================================
        // Architecture sweep mode
        // =============================================

        if (

            argc == 2 &&

            std::string(argv[1]) == "--sweep"
        ) {

            sweep();

            return 0;
        }

        // =============================================
        // Analyze counters from another simulator
        // =============================================

        if (

            argc == 8 &&

            std::string(argv[1]) == "--point"
        ) {

            double MHz = std::stod(argv[7]);

            if (!std::isfinite(MHz) || MHz <= 0) {

                throw std::runtime_error(
                    "Invalid clock"
                );
            }

            printRoof(

                analyze(

                    std::stoll(argv[2]),

                    std::stoll(argv[3]),

                    std::stoll(argv[4]),

                    std::stod(argv[5]),

                    std::stod(argv[6])
                ),

                MHz
            );

            return 0;
        }

        // =============================================
        // Default accelerator configuration
        // =============================================

        Config s {

            8,      // M

            8,      // K

            8,      // N

            4,      // Tile size

            4,      // Banks

            8,      // Bandwidth

            2,      // Buffers

            true    // Striped layout
        };

        double MHz = 500;

        // =============================================
        // User-defined architecture
        // =============================================

        if (argc == 10) {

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

                std::stoi(argv[8]),

                layout == "STRIPED"
            };

            MHz = std::stod(argv[9]);

        } else if (argc != 1) {

            throw std::runtime_error(

                "Usage: roofline_sim "

                "M K N TILE BANKS BW "

                "ROW|STRIPED BUFFERS MHz"
            );
        }

        // =============================================
        // Validate configuration
        // =============================================

        if (

            s.M < 1 || s.M > 128 ||

            s.K < 1 || s.K > 128 ||

            s.N < 1 || s.N > 128 ||

            s.T < 1 || s.T > 16 ||

            s.banks < 1 || s.banks > 128 ||

            s.bw < 1 || s.bw > 128 ||

            (s.buffers != 1 &&
             s.buffers != 2) ||

            !std::isfinite(MHz) ||

            MHz <= 0
        ) {

            throw std::runtime_error(
                "Invalid configuration"
            );
        }

        // Run cycle-level simulation

        auto st = trial(s);

        // Print actual simulation counters

        std::cout

            << "Simulated cycles: "
            << st.cycles

            << "\nUseful MACs: "
            << st.macs

            << "\nInput bytes: "
            << st.ar + st.br

            << "\nOutput bytes (separate port): "
            << 8 * st.cw

            << "\n";

        // Generate roofline report

        printRoof(
            fromStats(s, st),
            MHz
        );

        std::cout

            << "PASS: GEMM and roofline checks matched\n";

        return 0;

    } catch (const std::exception& e) {

        std::cerr

            << "ERROR: "

            << e.what()

            << "\n";

        return 1;
    }
}