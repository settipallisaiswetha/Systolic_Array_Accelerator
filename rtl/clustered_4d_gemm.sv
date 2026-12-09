`timescale 1ns/1ps

module clustered_4d_gemm #(
    parameter M = 8,
    parameter K = 16,
    parameter N = 8,
    parameter TILE = 4,
    parameter LAYERS = 4,
    parameter CLUSTERS = 4,

    parameter AW_A = (M*K > 1) ? $clog2(M*K) : 1,
    parameter AW_B = (K*N > 1) ? $clog2(K*N) : 1,
    parameter AW_C = (M*N > 1) ? $clog2(M*N) : 1
)(
    input wire clk,
    input wire rst,
    input wire start,

    // Independent dataflow mode for every cluster
    input wire [2*CLUSTERS-1:0] mode,

    // Host interface for matrix A
    input wire [CLUSTERS-1:0] a_wr_en,
    input wire [CLUSTERS*AW_A-1:0] a_wr_addr,
    input wire [CLUSTERS*8-1:0] a_wr_data,

    // Host interface for matrix B
    input wire [CLUSTERS-1:0] b_wr_en,
    input wire [CLUSTERS*AW_B-1:0] b_wr_addr,
    input wire [CLUSTERS*8-1:0] b_wr_data,

    // Host interface for matrix C
    input wire [CLUSTERS-1:0] c_rd_en,
    input wire [CLUSTERS*AW_C-1:0] c_rd_addr,
    output wire [CLUSTERS*32-1:0] c_rd_data,

    output wire ready,
    output wire busy,
    output wire done,

    // Individual cluster status
    output wire [CLUSTERS-1:0] cluster_done,

    // Performance counters
    output reg [31:0] total_cycles,
    output reg [63:0] aggregate_cycles,
    output reg [63:0] total_a_reads,
    output reg [63:0] total_b_reads,
    output reg [63:0] total_c_writes
);

    wire [CLUSTERS-1:0] cluster_ready;
    wire [CLUSTERS-1:0] cluster_busy;

    wire [32*CLUSTERS-1:0] cycles;
    wire [32*CLUSTERS-1:0] load_cycles;
    wire [32*CLUSTERS-1:0] compute_cycles;
    wire [32*CLUSTERS-1:0] reduction_cycles;
    wire [32*CLUSTERS-1:0] store_cycles;
    wire [32*CLUSTERS-1:0] overlap_cycles;
    wire [32*CLUSTERS-1:0] stall_cycles;

    wire [32*CLUSTERS-1:0] a_reads;
    wire [32*CLUSTERS-1:0] b_reads;
    wire [32*CLUSTERS-1:0] c_writes;

    wire launch;

    assign ready = &cluster_ready;
    assign busy = |cluster_busy;
    assign done = &cluster_done;

    assign launch = start && ready;

    // ------------------------------------------------
    // Instantiate independent 3D GEMM clusters
    // ------------------------------------------------

    genvar g;

    generate
        for (g = 0; g < CLUSTERS; g = g + 1) begin : GEN_CLUSTER

            splitk_3d_banked_gemm #(
                .M(M),
                .K(K),
                .N(N),
                .TILE(TILE),
                .LAYERS(LAYERS)
            ) cluster (
                clk,
                rst,
                launch,

                mode[g*2 +: 2],

                a_wr_en[g],
                a_wr_addr[g*AW_A +: AW_A],
                a_wr_data[g*8 +: 8],

                b_wr_en[g],
                b_wr_addr[g*AW_B +: AW_B],
                b_wr_data[g*8 +: 8],

                c_rd_en[g],
                c_rd_addr[g*AW_C +: AW_C],
                c_rd_data[g*32 +: 32],

                cluster_ready[g],
                cluster_busy[g],
                cluster_done[g],

                cycles[g*32 +: 32],
                load_cycles[g*32 +: 32],
                compute_cycles[g*32 +: 32],
                reduction_cycles[g*32 +: 32],
                store_cycles[g*32 +: 32],
                overlap_cycles[g*32 +: 32],
                stall_cycles[g*32 +: 32],

                a_reads[g*32 +: 32],
                b_reads[g*32 +: 32],
                c_writes[g*32 +: 32]
            );

        end
    endgenerate

    // ------------------------------------------------
    // Aggregate performance statistics
    // ------------------------------------------------

    integer i;

    always @(*) begin

        total_cycles     = 0;
        aggregate_cycles = 0;
        total_a_reads    = 0;
        total_b_reads    = 0;
        total_c_writes   = 0;

        for (i = 0; i < CLUSTERS; i = i + 1) begin

            // Parallel execution latency = maximum
            // latency among all clusters
            if (cycles[i*32 +: 32] > total_cycles)
                total_cycles = cycles[i*32 +: 32];

            // Total work across all clusters
            aggregate_cycles =
                aggregate_cycles + cycles[i*32 +: 32];

            total_a_reads =
                total_a_reads + a_reads[i*32 +: 32];

            total_b_reads =
                total_b_reads + b_reads[i*32 +: 32];

            total_c_writes =
                total_c_writes + c_writes[i*32 +: 32];

        end
    end

endmodule