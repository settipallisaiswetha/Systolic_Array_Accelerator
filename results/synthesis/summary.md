# FPGA Synthesis and Timing Summary

## Target Device

- FPGA: Lattice ECP5-85K
- Package: CABGA381
- Speed grade: 6
- Target frequency: 100 MHz
- Array dimensions: 4 x 4
- Processing elements: 16

## Generic RTL Synthesis

| Metric | Value |
|---|---:|
| Total logic cells | 16001 |
| Sequential cells | 704 |
| Combinational cells | 15297 |
| Structural problems | 0 |

## FPGA Resource Utilization

| Resource | Used |
|---|---:|
| DSP multipliers | 16 |
| Flip-flops | 704 |
| Carry-chain blocks | 256 |
| Combinational cells | 576 |
| Block RAM | 0 |

## Post-Route Timing

| Metric | Value |
|---|---:|
| Maximum frequency | 104.57 MHz |
| Critical path delay | 9.56 ns |
| Logic delay | 6.37 ns |
| Routing delay | 3.20 ns |
| 100 MHz timing constraint | PASS |

## Theoretical Peak Performance

- 1.673 GMAC/s
- 3.346 GOPS

## Tools

- Yosys 0.71+218
- nextpnr 0.11.1-147
- OSS CAD Suite

## Limitations

These results are obtained from out-of-context
FPGA synthesis and placement-and-routing of the
baseline systolic array.

Throughput represents theoretical peak performance,
not measured complete accelerator throughput.