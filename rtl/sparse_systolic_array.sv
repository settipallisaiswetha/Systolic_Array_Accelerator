`timescale 1ns/1ps

module sparse_systolic_array #(

    parameter M = 4,
    parameter K = 16,
    parameter N = 4,

    parameter IDX_W = (K > 1) ? $clog2(K) : 1,

    parameter CNT_W = $clog2(K+1)

)(
    input wire clk,
    input wire rst,
    input wire start,

    // Dense activation matrix

    input wire [M*K*8-1:0] A,

    // Compressed weight rows

    input wire [K*N*8-1:0] B_values,

    // Original K index of each compressed row

    input wire [K*IDX_W-1:0] row_indices,

    // Number of compressed rows

    input wire [CNT_W-1:0] row_count,

    // Result matrix

    output wire [M*N*64-1:0] C,

    output wire ready,
    output reg busy,
    output reg done,

    // Performance counters

    output reg [31:0] total_cycles,

    output reg [63:0] executed_macs,

    output reg [63:0] zero_skipped_macs,

    output reg [63:0] structural_skipped_macs,

    output wire [63:0] total_skipped_macs

);

    integer step;

    integer active_rows;

    wire launch;

    assign ready = !busy;

    assign launch = start && ready;

    assign total_skipped_macs =
        zero_skipped_macs + structural_skipped_macs;

    // ------------------------------------------------
    // Systolic interconnections
    // ------------------------------------------------

    wire [M*N*8-1:0] a_pipe;

    wire [M*N*8-1:0] b_pipe;

    wire [M*N*32-1:0] pe_executed;

    wire [M*N*32-1:0] pe_skipped;

    genvar r;
    genvar c;

    generate

        for (r = 0; r < M; r = r + 1)
        begin : GEN_ROW

            for (c = 0; c < N; c = c + 1)
            begin : GEN_COL

                localparam integer ROW_ID = r;

                localparam integer COL_ID = c;

                wire signed [7:0] a_input;

                wire signed [7:0] b_input;

                wire signed [31:0] group_id;

                wire valid;

                assign group_id =
                    step - ROW_ID - COL_ID;

                assign valid =

                    (group_id >= 0) &&

                    (group_id < active_rows);

                // ------------------------------------
                // A input using compressed K indices
                // ------------------------------------

                if (c == 0) begin : LEFT_EDGE

                    wire signed [31:0] q_a;

                    wire [IDX_W-1:0] original_k;

                    assign q_a = step - ROW_ID;

                    assign original_k =

                        ((q_a >= 0) &&
                         (q_a < active_rows))

                        ? row_indices[
                            q_a*IDX_W +: IDX_W
                        ]

                        : 0;

                    assign a_input =

                        ((q_a >= 0) &&
                         (q_a < active_rows) &&
                         (original_k < K))

                        ? A[
                            (ROW_ID*K+original_k)*8 +: 8
                        ]

                        : 8'd0;

                end

                else begin : LEFT_NEIGHBOR

                    assign a_input =
                        a_pipe[(r*N+c-1)*8 +: 8];

                end

                // ------------------------------------
                // Compressed B input
                // ------------------------------------

                if (r == 0) begin : TOP_EDGE

                    wire signed [31:0] q_b;

                    assign q_b = step - COL_ID;

                    assign b_input =

                        ((q_b >= 0) &&
                         (q_b < active_rows))

                        ? B_values[
                            (q_b*N+COL_ID)*8 +: 8
                        ]

                        : 8'd0;

                end

                else begin : TOP_NEIGHBOR

                    assign b_input =
                        b_pipe[((r-1)*N+c)*8 +: 8];

                end

                // ------------------------------------
                // Sparse processing element
                // ------------------------------------

                sparse_pe pe_inst (

                    .clk(clk),
                    .rst(rst),

                    .clear(launch),
                    .enable(busy),

                    .valid(valid),

                    .a_in(a_input),
                    .b_in(b_input),

                    .a_out(
                        a_pipe[(r*N+c)*8 +: 8]
                    ),

                    .b_out(
                        b_pipe[(r*N+c)*8 +: 8]
                    ),

                    .accumulator(
                        C[(r*N+c)*64 +: 64]
                    ),

                    .executed_macs(
                        pe_executed[(r*N+c)*32 +: 32]
                    ),

                    .skipped_macs(
                        pe_skipped[(r*N+c)*32 +: 32]
                    )

                );

            end

        end

    endgenerate

    // ------------------------------------------------
    // Aggregate PE performance counters
    // ------------------------------------------------

    integer p;

    always @(*) begin

        executed_macs = 0;

        zero_skipped_macs = 0;

        for (p = 0; p < M*N; p = p + 1) begin

            executed_macs = executed_macs +

                pe_executed[p*32 +: 32];

            zero_skipped_macs = zero_skipped_macs +

                pe_skipped[p*32 +: 32];

        end

    end

    // ------------------------------------------------
    // Sparsity-aware execution controller
    // ------------------------------------------------

    always @(posedge clk) begin

        if (rst) begin

            busy <= 0;
            done <= 0;

            step <= 0;

            active_rows <= 0;

            total_cycles <= 0;

            structural_skipped_macs <= 0;

        end

        else begin

            done <= 0;

            if (launch) begin

                step <= 0;

                total_cycles <= 0;

                active_rows <= row_count;

                structural_skipped_macs <=

                    64'd1*M*N*(K-row_count);

                // Completely zero weight matrix

                if (row_count == 0) begin

                    busy <= 0;

                    done <= 1;

                end

                else begin

                    busy <= 1;

                end

            end

            else if (busy) begin

                total_cycles <= total_cycles + 1;

                if (step == active_rows+M+N-3) begin

                    busy <= 0;

                    done <= 1;

                end

                else begin

                    step <= step + 1;

                end

            end

        end

    end

endmodule