`timescale 1ns/1ps

module mixed_precision_4d_gemm #(
    parameter M = 8,
    parameter K = 32,
    parameter N = 8,
    parameter TILE = 4,
    parameter LAYERS = 4,
    parameter CLUSTERS = 4,

    parameter LK = (K+LAYERS-1)/LAYERS,

    parameter AW_A = (LAYERS*M*LK > 1)
                     ? $clog2(LAYERS*M*LK) : 1,

    parameter AW_B = (LAYERS*LK*N > 1)
                     ? $clog2(LAYERS*LK*N) : 1
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [CLUSTERS*2-1:0] precision,

    input wire [CLUSTERS-1:0] a_wr_en,

    input wire [CLUSTERS*AW_A-1:0] a_wr_addr,

    input wire [CLUSTERS*16-1:0] a_wr_data,

    input wire [CLUSTERS-1:0] b_wr_en,

    input wire [CLUSTERS*AW_B-1:0] b_wr_addr,

    input wire [CLUSTERS*16-1:0] b_wr_data,

    output wire [CLUSTERS*M*N*64-1:0] C,

    output wire ready,
    output reg busy,
    output reg done,

    output wire [CLUSTERS-1:0] cluster_done,

    output reg [CLUSTERS-1:0] completed_mask,

    output reg [31:0] total_cycles,

    output wire [CLUSTERS*32-1:0] cluster_cycles
);

    wire [CLUSTERS-1:0] cluster_ready;

    wire launch;

    assign ready = !busy && (&cluster_ready);

    assign launch = start && ready;

    // ------------------------------------------------
    // Independent mixed-precision 3D clusters
    // ------------------------------------------------

    genvar c;

    generate

        for (c = 0; c < CLUSTERS; c = c + 1)
        begin : GEN_CLUSTER

            mixed_precision_splitk_gemm #(

                .M(M),
                .K(K),
                .N(N),

                .TILE(TILE),
                .LAYERS(LAYERS)

            ) cluster_inst (

                .clk(clk),
                .rst(rst),

                .start(launch),

                .precision(
                    precision[c*2 +: 2]
                ),

                .a_wr_en(
                    a_wr_en[c] && !busy
                ),

                .a_wr_addr(
                    a_wr_addr[c*AW_A +: AW_A]
                ),

                .a_wr_data(
                    a_wr_data[c*16 +: 16]
                ),

                .b_wr_en(
                    b_wr_en[c] && !busy
                ),

                .b_wr_addr(
                    b_wr_addr[c*AW_B +: AW_B]
                ),

                .b_wr_data(
                    b_wr_data[c*16 +: 16]
                ),

                .C(
                    C[c*M*N*64 +: M*N*64]
                ),

                .ready(cluster_ready[c]),
                .busy(),

                .done(cluster_done[c]),

                .total_cycles(
                    cluster_cycles[c*32 +: 32]
                ),

                .load_cycles(),
                .compute_cycles(),
                .store_cycles()

            );

        end

    endgenerate

    // ------------------------------------------------
    // Asynchronous cluster completion tracking
    // All clusters use the same clock.
    // ------------------------------------------------

    always @(posedge clk) begin

        if (rst) begin

            busy <= 0;
            done <= 0;

            completed_mask <= 0;

            total_cycles <= 0;

        end

        else begin

            done <= 0;

            if (launch) begin

                busy <= 1;

                completed_mask <= 0;

                total_cycles <= 0;

            end

            else if (busy) begin

                total_cycles <= total_cycles + 1;

                completed_mask <=
                    completed_mask | cluster_done;

                if (&(completed_mask | cluster_done)) begin

                    busy <= 0;

                    done <= 1;

                end

            end

        end

    end

endmodule