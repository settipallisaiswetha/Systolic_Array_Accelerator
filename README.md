
# Multi-Dataflow Systolic Array Accelerator

A parameterizable matrix multiplication accelerator implemented in SystemVerilog, accompanied by C++ architectural performance simulators, memory-system modelling, roofline analysis, design space exploration, and FPGA synthesis and timing analysis.

## Project Highlights

- Parameterizable 2D systolic array architecture.
- Signed integer multiply-accumulate processing elements.
- Tiled General Matrix Multiplication (GEMM).
- Output Stationary, Weight Stationary and Input Stationary dataflows.
- Automatic dataflow selection.
- Banked scratchpad memory.
- Double buffering and pipelined execution.
- Mixed-precision INT4, INT8 and INT16 computation.
- Sparse matrix computation.
- 3D Split-K and logical 4D computation.
- C++ architectural performance modelling.
- Roofline analysis and design space exploration.
- FPGA synthesis, placement, routing and timing analysis.

## Architecture Overview

```mermaid
flowchart TD
    A[Input Matrices] --> B[Banked Scratchpad]
    B --> C[GEMM Controller]
    C --> D[Dataflow Scheduler]
    D --> E[Systolic Array]
    E --> F[Accumulation and Writeback]
    F --> B
```

The project explores compute architecture, data reuse, memory bandwidth, tiling, scheduling and parallelism for matrix multiplication workloads.

## Processing Element

Each baseline processing element performs a signed multiply-accumulate operation:

C = C + A * B

Processing elements communicate operands with neighboring processing elements, enabling spatial computation and data reuse.

The baseline implementation uses a 4 x 4 systolic array containing 16 processing elements.

## Supported Dataflows

| Dataflow | Description |
|---|---|
| Output Stationary | Retains partial sums locally to reduce result-memory traffic |
| Weight Stationary | Reuses weight operands across computations |
| Input Stationary | Reuses input operands across computations |
| AUTO | Automatically selects a dataflow using the scheduling policy |

## Performance Modelling

The C++ architectural simulators evaluate:

- Total execution cycles
- Compute cycles
- Processing element utilization
- Memory access counts
- Scratchpad traffic
- Useful MAC operations
- MAC operations per cycle
- Arithmetic intensity
- Memory banking and contention
- Double-buffering effectiveness
- Mixed-precision computation
- Sparse computation
- Parallel GEMM execution

The performance models are used to investigate architectural trade-offs without requiring physical hardware execution for every configuration.

## Benchmark Results

All 24 final dataflow benchmark configurations passed matrix multiplication and counter validation.

### Execution Cycles

| GEMM Dimensions (M x K x N) | OS | WS | IS |
|---|---:|---:|---:|
| 8 x 8 x 8 | 176 | 160 | 160 |
| 16 x 16 x 16 | 1408 | 1216 | 1216 |
| 32 x 32 x 32 | 11264 | 9472 | 9472 |
| 16 x 32 x 8 | 1408 | 1216 | 1280 |
| 8 x 32 x 16 | 1408 | 1280 | 1216 |
| 7 x 9 x 5 | 264 | 240 | 240 |

![Execution Cycles](results/plots/01_execution_cycles.png)

### Scratchpad Memory Traffic

| GEMM Dimensions | OS (Bytes) | WS (Bytes) | IS (Bytes) |
|---|---:|---:|---:|
| 8 x 8 x 8 | 768 | 1728 | 1728 |
| 16 x 16 x 16 | 4096 | 15616 | 15616 |
| 32 x 32 x 32 | 24576 | 132096 | 132096 |
| 16 x 32 x 8 | 3072 | 16640 | 16896 |
| 8 x 32 x 16 | 3072 | 16896 | 16640 |
| 7 x 9 x 5 | 496 | 1571 | 1553 |

![Memory Traffic](results/plots/02_memory_traffic.png)

### Processing Element Utilization

![PE Utilization](results/plots/03_pe_utilization.png)

### Performance-Memory Trade-off

![Performance Memory Tradeoff](results/plots/04_performance_memory_tradeoff.png)

For a 32 x 32 x 32 GEMM workload:

- WS and IS reduce execution cycles by 15.91% compared with OS.
- OS reduces scratchpad memory traffic by 81.40% compared with WS and IS.
- WS and IS achieve approximately 1.19x execution speedup over OS.

The results demonstrate that the optimal dataflow depends on the architectural optimization objective.

The current AUTO scheduler selects OS for all six benchmark workloads, minimizing scratchpad traffic rather than execution cycles.

## Roofline Analysis

The roofline model evaluates the relationship among:

- Arithmetic intensity
- Computational throughput
- Memory bandwidth
- Peak compute capability

The model identifies memory-bound and compute-bound workloads and supports architectural bottleneck analysis.

## Design Space Exploration

The design space exploration model investigates combinations of:

- Processing element array dimensions
- Scratchpad bank counts
- Memory bandwidth
- Memory layout
- Single and double buffering

A total of 432 architectural configurations were explored.

## FPGA Synthesis and Timing Analysis

The baseline 4 x 4 systolic array was synthesized using Yosys and implemented using nextpnr.

### FPGA Target

- Device: Lattice ECP5-85K
- Package: CABGA381
- Speed grade: 6
- Target clock: 100 MHz

### Generic RTL Synthesis

| Metric | Result |
|---|---:|
| Total generic logic cells | 16001 |
| Sequential cells | 704 |
| Combinational cells | 15297 |
| Structural problems | 0 |

### FPGA Resource Utilization

| Resource | Used | Available | Utilization |
|---|---:|---:|---:|
| DSP multipliers | 16 | 156 | 10.26% |
| Flip-flops | 704 | 83640 | 0.84% |
| Combinational cells | 576 | 83640 | 0.69% |
| Block RAM | 0 | 208 | 0% |

### Timing Results

| Metric | Result |
|---|---:|
| Post-route maximum frequency | 104.57 MHz |
| Critical path delay | 9.56 ns |
| Logic delay | 6.37 ns |
| Routing delay | 3.20 ns |
| 100 MHz timing constraint | PASS |

### Theoretical Peak Throughput

At 104.57 MHz:

- Peak MAC throughput: 1.673 GMAC/s
- Peak operation throughput: 3.346 GOPS

One MAC is counted as two arithmetic operations.

These figures represent theoretical peak throughput and out-of-context FPGA implementation estimates of the baseline systolic array, not measured performance of the complete accelerator on physical hardware.

## Technologies Used

- SystemVerilog
- C++
- Python
- Matplotlib
- Icarus Verilog
- Yosys
- nextpnr
- OSS CAD Suite
- Git

## Repository Organization

```text
Systolic_Array_Accelerator/
├── rtl/
│   ├── mac_signed.sv
│   ├── pe.sv
│   ├── systolic_array.sv
│   ├── gemm_controller.sv
│   ├── scratchpad.sv
│   ├── banked_scratchpad.sv
│   ├── pipelined_gemm.sv
│   ├── input_stationary.sv
│   ├── multi_dataflow_engine.sv
│   └── multi_dataflow_gemm.sv
├── tb/
├── sim/
│   ├── systolic_sim.cpp
│   ├── mixed_precision_sim.cpp
│   ├── parallel_gemm_sim.cpp
│   ├── sparse_gemm_sim.cpp
│   ├── memory_gemm_sim.cpp
│   ├── roofline_sim.cpp
│   └── dse_sim.cpp
├── scripts/
│   └── plot_benchmarks.py
├── results/
│   ├── plots/
│   ├── synthesis/
│   ├── final_benchmark.csv
│   └── roofline_sweep.csv
└── README.md
```

This tree highlights selected project files and directories.

## Getting Started

### Compile the C++ Performance Simulator

```powershell
New-Item -ItemType Directory -Force results

g++ -std=c++17 -O2 sim/systolic_sim.cpp -o results/systolic_sim.exe
```

### Run GEMM Simulation

```powershell
.\results\systolic_sim.exe 32 32 32 4 OS
```

Arguments:

```text
M K N Tile_Size Dataflow
```

Supported dataflow options:

```text
OS WS IS AUTO
```

### Run RTL Simulation

```powershell
iverilog -g2012 -s tb_multi_dataflow_gemm -o results/multi_dataflow_sim rtl/scratchpad.sv rtl/banked_scratchpad.sv rtl/multi_dataflow_engine.sv rtl/multi_dataflow_gemm.sv tb/tb_multi_dataflow_gemm.sv

vvp results/multi_dataflow_sim
```

### Generate Performance Graphs

```powershell
py -m pip install matplotlib

py scripts/plot_benchmarks.py
```

### Run Generic RTL Synthesis

Activate the OSS CAD Suite environment before running:

```powershell
New-Item -ItemType Directory -Force results/synthesis

yosys -p "read_slang --top systolic_array rtl/mac_signed.sv rtl/pe.sv rtl/systolic_array.sv; synth -top systolic_array -flatten; check -assert; stat; write_verilog results/synthesis/systolic_array_netlist.v"
```

### FPGA Synthesis

```powershell
yosys -l results/synthesis/systolic_array_ecp5.log -p "read_slang --top systolic_array rtl/mac_signed.sv rtl/pe.sv rtl/systolic_array.sv; synth_ecp5 -top systolic_array -json results/synthesis/systolic_array_ecp5.json; check -assert; stat"
```

### FPGA Placement, Routing and Timing

```powershell
nextpnr-ecp5 --85k --package CABGA381 --speed 6 --out-of-context --json results/synthesis/systolic_array_ecp5.json --freq 100 --timing-allow-fail --report results/synthesis/systolic_array_timing.json --log results/synthesis/systolic_array_timing.log
```

## Verification

The project uses SystemVerilog testbenches and C++ reference computations to verify functional correctness and architectural performance counters.

The validation includes:

- Square matrices
- Rectangular matrices
- Irregular matrix dimensions
- Signed arithmetic
- Multiple dataflow configurations
- Mixed-precision computation
- Sparse matrix operations
- Performance counter validation

## Future Improvements

- Objective-aware adaptive scheduling
- Additional MAC pipeline stages
- Cycle-by-cycle RTL and C++ model correlation
- External DRAM timing models
- AXI memory interfaces
- Multi-array accelerator architecture
- Physical FPGA deployment
- ASIC synthesis and power estimation

## Author

Settipalli Sai Swetha

B.Tech - Electronics and Communication Engineering

National Institute of Technology Rourkela

Research Interests: GPU Architecture, Computer Architecture,
C++ Performance Modelling, Hardware Accelerators and Digital VLSI.
