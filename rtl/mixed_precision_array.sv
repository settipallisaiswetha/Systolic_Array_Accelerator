`timescale 1ns/1ps

module mixed_precision_array #(

    parameter M = 4,
    parameter K = 16,
    parameter N = 4

)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [1:0] precision,

    input wire [M*K*16-1:0] A,
    input wire [K*N*16-1:0] B,

    output wire [M*N*64-1:0] C,

    output wire ready,
    output reg busy,
    output reg done,

    output reg [31:0] total_cycles,
    output reg [31:0] packed_groups

);

    localparam INT4  = 2'b00;
    localparam INT8  = 2'b01;
    localparam INT16 = 2'b10;

    reg [1:0] precision_latched;

    reg [2:0] lanes;
    reg [2:0] last_lanes;

    integer step;

    wire launch;

    assign ready = !busy;
    assign launch = start && ready;

    // Flattened systolic interconnects

    wire [M*N*16-1:0] a_pipe;
    wire [M*N*16-1:0] b_pipe;

    // ------------------------------------------------
    // Processing element array
    // ------------------------------------------------

    genvar r;
    genvar c;

    generate

        for (r = 0; r < M; r = r + 1) begin : ROW

            for (c = 0; c < N; c = c + 1) begin : COL

                localparam integer ROW_ID = r;
                localparam integer COL_ID = c;

                wire [15:0] a_input;
                wire [15:0] b_input;

                wire signed [31:0] group_id;

                wire [2:0] active_lanes;

                // Group reaching this PE in current cycle

                assign group_id =
                    step - ROW_ID - COL_ID;

                // Mask inactive and incomplete groups

                assign active_lanes =

                    (group_id < 0) ? 3'd0 :

                    (group_id >= $signed(packed_groups))
                        ? 3'd0 :

                    (group_id == $signed(packed_groups)-1)
                        ? last_lanes :

                    lanes;

                // ------------------------------------
                // Matrix A moves from left to right
                // ------------------------------------

                if (c == 0) begin : LEFT_EDGE

                    wire signed [31:0] q_a;

                    assign q_a = step - ROW_ID;

                    assign a_input =

                        ((q_a >= 0) &&
                         (q_a < $signed(packed_groups)))

                        ? A[(ROW_ID*K+q_a)*16 +: 16]

                        : 16'd0;

                end

                else begin : FROM_LEFT

                    assign a_input =
                        a_pipe[(r*N+c-1)*16 +: 16];

                end

                // ------------------------------------
                // Matrix B moves from top to bottom
                // ------------------------------------

                if (r == 0) begin : TOP_EDGE

                    wire signed [31:0] q_b;

                    assign q_b = step - COL_ID;

                    assign b_input =

                        ((q_b >= 0) &&
                         (q_b < $signed(packed_groups)))

                        ? B[(q_b*N+COL_ID)*16 +: 16]

                        : 16'd0;

                end

                else begin : FROM_TOP

                    assign b_input =
                        b_pipe[((r-1)*N+c)*16 +: 16];

                end

                // ------------------------------------
                // Mixed-precision processing element
                // ------------------------------------

                mixed_precision_pe pe_inst (

                    .clk(clk),
                    .rst(rst),

                    .clear(launch),
                    .enable(busy),

                    .precision(precision_latched),
                    .valid_lanes(active_lanes),

                    .a_in(a_input),
                    .b_in(b_input),

                    .a_out(
                        a_pipe[(r*N+c)*16 +: 16]
                    ),

                    .b_out(
                        b_pipe[(r*N+c)*16 +: 16]
                    ),

                    .accumulator(
                        C[(r*N+c)*64 +: 64]
                    )

                );

            end

        end

    endgenerate

    // ------------------------------------------------
    // Runtime precision configuration and controller
    // ------------------------------------------------

    always @(posedge clk) begin

        if (rst) begin

            busy <= 0;
            done <= 0;

            step <= 0;
            total_cycles <= 0;
            packed_groups <= 0;

            precision_latched <= INT16;

            lanes <= 1;
            last_lanes <= 1;

        end

        else begin

            done <= 0;

            if (launch) begin

                busy <= 1;

                step <= 0;
                total_cycles <= 0;

                // Latch precision at start

                case (precision)

                    INT4: begin

                        precision_latched <= INT4;

                        lanes <= 4;

                        packed_groups <= (K+3)/4;

                        last_lanes <=
                            (K%4 == 0) ? 4 : K%4;

                    end

                    INT8: begin

                        precision_latched <= INT8;

                        lanes <= 2;

                        packed_groups <= (K+1)/2;

                        last_lanes <=
                            (K%2 == 0) ? 2 : K%2;

                    end

                    default: begin

                        precision_latched <= INT16;

                        lanes <= 1;
                        last_lanes <= 1;

                        packed_groups <= K;

                    end

                endcase

            end

            else if (busy) begin

                total_cycles <= total_cycles + 1;

                if (step == packed_groups+M+N-3) begin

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