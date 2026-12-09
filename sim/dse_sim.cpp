#include <algorithm>
#include <array>
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using i64 = std::int64_t;

// =====================================================
// Architecture configuration
// =====================================================

struct Design {

    int M, K, N;

    int tile;
    int banks;
    int bw;
    int buffers;

    std::string layout;

    i64 cycles;
    i64 macs;
    i64 inputBytes;
    i64 outputBytes;

    int pes() const {

        return tile * tile;
    }

    i64 bufferBytes() const {

        // A and B operand buffers
        // INT8 = 1 byte per element

        return 2LL * tile * tile * buffers;
    }

    double rate() const {

        return double(macs) / cycles;
    }
};

// =====================================================
// Hardware resource constraints
// =====================================================

struct Budget {

    int pes;

    int banks;

    int bw;

    i64 bufferBytes;
};

// =====================================================
// CSV parser
// =====================================================

std::vector<std::string> split(
    const std::string& line
) {

    std::stringstream ss(line);

    std::vector<std::string> fields;

    std::string x;

    while (std::getline(ss, x, ',')) {

        if (!x.empty() && x.back() == '\r') {

            x.pop_back();
        }

        fields.push_back(x);
    }

    return fields;
}

// =====================================================
// Read Stage 22 benchmarking results
// =====================================================

std::vector<Design> readCSV(
    const std::string& path
) {

    std::ifstream in(path);

    if (!in) {

        throw std::runtime_error(
            "Cannot open " + path
        );
    }

    std::string line;

    std::getline(in, line);

    auto header = split(line);

    const auto expected = split(

        "M,K,N,tile,banks,bw,layout,buffers,"

        "cycles,input_bytes,output_bytes,macs,"

        "intensity,peak,bandwidth_ceiling,"

        "memory_roof,roofline,achieved,"

        "efficiency,bound"
    );

    if (header != expected) {

        throw std::runtime_error(
            "Unexpected Stage 22 CSV header"
        );
    }

    std::vector<Design> designs;

    while (std::getline(in, line)) {

        if (line.empty() || line == "\r") {

            continue;
        }

        auto f = split(line);

        if (f.size() != 20) {

            throw std::runtime_error(
                "Incomplete CSV row"
            );
        }

        Design d {

            std::stoi(f[0]),

            std::stoi(f[1]),

            std::stoi(f[2]),

            std::stoi(f[3]),

            std::stoi(f[4]),

            std::stoi(f[5]),

            std::stoi(f[7]),

            f[6],

            std::stoll(f[8]),

            std::stoll(f[11]),

            std::stoll(f[9]),

            std::stoll(f[10])
        };

        // Validate configuration and counters

        if (

            d.M < 1 ||

            d.K < 1 ||

            d.N < 1 ||

            d.tile < 1 ||

            d.tile > 16 ||

            d.banks < 1 ||

            d.bw < 1 ||

            d.buffers < 1 ||

            d.buffers > 2 ||

            (d.layout != "ROW" &&
             d.layout != "STRIPED") ||

            d.cycles < 1 ||

            d.macs != i64(d.M) * d.K * d.N ||

            d.inputBytes < 1 ||

            d.outputBytes != 8LL * d.M * d.N
        ) {

            throw std::runtime_error(
                "Invalid simulation counters"
            );
        }

        designs.push_back(d);
    }

    if (designs.empty()) {

        throw std::runtime_error(
            "No CSV designs"
        );
    }

    return designs;
}

// =====================================================
// Resource budget checking
// =====================================================

bool feasible(
    const Design& d,
    const Budget& b
) {

    return

        d.pes() <= b.pes &&

        d.banks <= b.banks &&

        d.bw <= b.bw &&

        d.bufferBytes() <= b.bufferBytes;
}

// =====================================================
// Multi-objective optimization metrics
// =====================================================

std::array<i64, 5> objectives(
    const Design& d
) {

    return {

        d.cycles,

        d.pes(),

        d.banks,

        d.bw,

        d.bufferBytes()
    };
}

// =====================================================
// Pareto dominance checking
// =====================================================

bool dominates(
    const Design& a,
    const Design& b
) {

    auto x = objectives(a);

    auto y = objectives(b);

    bool better = false;

    for (std::size_t i = 0; i < x.size(); ++i) {

        // A must not be worse in any objective

        if (x[i] > y[i]) {

            return false;
        }

        // A must be strictly better in at least one

        if (x[i] < y[i]) {

            better = true;
        }
    }

    return better;
}

// =====================================================
// Architecture ranking
// =====================================================

bool rankLess(
    const Design& a,
    const Design& b
) {

    auto x = objectives(a);

    auto y = objectives(b);

    // Sort by latency, then hardware resources

    if (x != y) {

        return x < y;
    }

    // Deterministic tie-breaking

    return a.layout < b.layout;
}

// =====================================================
// Pareto-frontier generation
// =====================================================

std::vector<Design> pareto(
    const std::vector<Design>& candidates
) {

    std::vector<Design> front;

    for (
        std::size_t i = 0;
        i < candidates.size();
        ++i
    ) {

        bool dominated = false;

        for (
            std::size_t j = 0;
            j < candidates.size();
            ++j
        ) {

            if (

                i != j &&

                dominates(
                    candidates[j],
                    candidates[i]
                )
            ) {

                dominated = true;

                break;
            }
        }

        // Retain non-dominated architecture

        if (!dominated) {

            front.push_back(candidates[i]);
        }
    }

    std::sort(

        front.begin(),

        front.end(),

        rankLess
    );

    return front;
}

// =====================================================
// Export Pareto-optimal architectures
// =====================================================

void writeCSV(
    const std::string& path,
    const std::vector<Design>& designs
) {

    std::ofstream out(path);

    if (!out) {

        throw std::runtime_error(
            "Cannot write " + path
        );
    }

    out

        << "M,K,N,tile,banks,bw,layout,buffers,"

        << "cycles,pes,operand_buffer_bytes,"

        << "input_bytes,output_bytes,"

        << "macs,macs_per_cycle\n";

    out

        << std::fixed

        << std::setprecision(6);

    for (const auto& d : designs) {

        out

            << d.M << ','

            << d.K << ','

            << d.N << ','

            << d.tile << ','

            << d.banks << ','

            << d.bw << ','

            << d.layout << ','

            << d.buffers << ','

            << d.cycles << ','

            << d.pes() << ','

            << d.bufferBytes() << ','

            << d.inputBytes << ','

            << d.outputBytes << ','

            << d.macs << ','

            << d.rate() << '\n';
    }

    if (!out) {

        throw std::runtime_error(
            "CSV write failed"
        );
    }
}

// =====================================================
// Print individual architecture
// =====================================================

void printDesign(
    const Design& d
) {

    std::cout

        << "Tile=" << d.tile

        << " PEs=" << d.pes()

        << " Banks=" << d.banks

        << " BW=" << d.bw

        << " Layout=" << d.layout

        << " Buffers=" << d.buffers

        << " BufferBytes=" << d.bufferBytes()

        << " Cycles=" << d.cycles

        << " MACs/cycle="

        << std::fixed

        << std::setprecision(3)

        << d.rate()

        << '\n';
}

// =====================================================
// Automated correctness verification
// =====================================================

void selfTest() {

    Design a {

        8, 8, 8,

        2, 2, 1, 1,

        "ROW",

        100,

        512,

        512,

        512
    };

    Design b = a;

    b.cycles = 120;

    Design c = a;

    c.cycles = 60;

    c.tile = 4;

    Design d = a;

    d.layout = "STRIPED";

    auto f = pareto({a, b, c, d});

    if (

        !dominates(a, b) ||

        dominates(a, c) ||

        dominates(c, a) ||

        dominates(a, d) ||

        f.size() != 3 ||

        f.front().cycles != 60 ||

        !feasible(a, {4, 2, 1, 8}) ||

        feasible(c, {4, 2, 1, 8})
    ) {

        throw std::runtime_error(
            "DSE self-test failed"
        );
    }

    std::cout

        << "PASS: dominance, ties, "

        << "ranking and budget tests\n";
}

// =====================================================
// Main function
// =====================================================

int main(int argc, char** argv) {

    try {

        // Automated self-test

        if (

            argc == 2 &&

            std::string(argv[1]) == "--self-test"
        ) {

            selfTest();

            return 0;
        }

        // Default GEMM workload

        int M = 8;

        int K = 8;

        int N = 8;

        // Default hardware budget

        Budget budget {

            16,     // Maximum PEs

            4,      // Maximum memory banks

            8,      // Maximum bandwidth

            64      // Maximum operand buffer bytes
        };

        // User-defined hardware budget

        if (argc == 8) {

            M = std::stoi(argv[1]);

            K = std::stoi(argv[2]);

            N = std::stoi(argv[3]);

            budget = {

                std::stoi(argv[4]),

                std::stoi(argv[5]),

                std::stoi(argv[6]),

                std::stoll(argv[7])
            };

        } else if (argc != 1) {

            throw std::runtime_error(

                "Usage: dse_sim M K N MAX_PES "

                "MAX_BANKS MAX_BW MAX_BUFFER_BYTES"
            );
        }

        if (

            M < 1 || K < 1 || N < 1 ||

            budget.pes < 1 ||

            budget.banks < 1 ||

            budget.bw < 1 ||

            budget.bufferBytes < 1
        ) {

            throw std::runtime_error(
                "Invalid budget or workload"
            );
        }

        // =============================================
        // Load benchmarking data
        // =============================================

        auto all = readCSV(
            "results/roofline_sweep.csv"
        );

        std::vector<Design> workload;

        std::vector<Design> candidates;

        // =============================================
        // Filter configurations
        // =============================================

        for (const auto& d : all) {

            // Compare only identical GEMM workloads

            if (

                d.M != M ||

                d.K != K ||

                d.N != N
            ) {

                continue;
            }

            workload.push_back(d);

            // Apply hardware budget constraints

            if (feasible(d, budget)) {

                candidates.push_back(d);
            }
        }

        std::cout

            << "Loaded configurations: "

            << all.size()

            << "\nWorkload: "

            << M << " x " << K << " x " << N

            << "\nMatching configurations: "

            << workload.size()

            << "\nFeasible configurations: "

            << candidates.size()

            << '\n';

        if (workload.empty()) {

            throw std::runtime_error(
                "Workload not in sweep"
            );
        }

        if (candidates.empty()) {

            throw std::runtime_error(
                "No feasible design"
            );
        }

        // =============================================
        // Rank all feasible architectures
        // =============================================

        std::sort(

            candidates.begin(),

            candidates.end(),

            rankLess
        );

        // =============================================
        // Generate Pareto frontier
        // =============================================

        auto front = pareto(candidates);

        std::cout

            << "Pareto-optimal configurations: "

            << front.size()

            << "\n\nBest feasible design:\n";

        printDesign(candidates.front());

        // Print top five Pareto-optimal designs

        std::cout

            << "\nTop 5 Pareto designs:\n";

        for (

            std::size_t i = 0;

            i < std::min<std::size_t>(
                5, front.size()
            );

            ++i
        ) {

            printDesign(front[i]);
        }

        // =============================================
        // Export Pareto results
        // =============================================

        std::string path =

            "results/dse_pareto_" +

            std::to_string(M) + "x" +

            std::to_string(K) + "x" +

            std::to_string(N) + ".csv";

        writeCSV(path, front);

        std::cout

            << "\nSaved: "

            << path

            << "\nPASS: DSE completed\n";

        return 0;

    } catch (const std::exception& e) {

        std::cerr

            << "ERROR: "

            << e.what()

            << '\n';

        return 1;
    }
}