`timescale 1ns/1ps

module gemm_controller #(
    parameter M = 2,
    parameter K = 4,
    parameter N = 3
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [7:0] A [0:M-1][0:K-1],
    input wire [7:0] B [0:K-1][0:N-1],

    output wire [31:0] C [0:M-1][0:N-1],

    output wire busy,
    output wire done
);

    // FSM states
    localparam IDLE    = 2'b00;
    localparam CLEAR   = 2'b01;
    localparam COMPUTE = 2'b10;
    localparam DONE    = 2'b11;

    localparam TOTAL_CYCLES = M + K + N - 2;

    reg [1:0] state;

    reg [$clog2(TOTAL_CYCLES+1)-1:0] cycle;

    // Internal matrix registers
    reg [7:0] A_reg [0:M-1][0:K-1];
    reg [7:0] B_reg [0:K-1][0:N-1];

    // Systolic array inputs
    reg [7:0] a_in [0:M-1];
    reg [7:0] b_in [0:N-1];

    wire array_rst;
    wire array_en;

    integer i, j;
    integer r, c;

    assign busy = (state == CLEAR) ||
                  (state == COMPUTE);

    assign done = (state == DONE);

    assign array_rst = rst || (state == CLEAR);
    assign array_en = (state == COMPUTE);

    // Rectangular systolic array
    systolic_array #(
        .ROWS(M),
        .COLS(N)
    ) array_inst (
        .clk(clk),
        .rst(array_rst),
        .en(array_en),
        .a_in(a_in),
        .b_in(b_in),
        .c_out(C)
    );

    // FSM controller
    always @(posedge clk or posedge rst) begin

        if (rst) begin

            state <= IDLE;
            cycle <= 0;

        end

        else begin

            case (state)

                IDLE: begin

                    cycle <= 0;

                    if (start) begin

                        // Load matrix A
                        for (i = 0; i < M; i = i+1)
                            for (j = 0; j < K; j = j+1)
                                A_reg[i][j] <= A[i][j];

                        // Load matrix B
                        for (i = 0; i < K; i = i+1)
                            for (j = 0; j < N; j = j+1)
                                B_reg[i][j] <= B[i][j];

                        state <= CLEAR;

                    end
                end

                CLEAR: begin

                    cycle <= 0;
                    state <= COMPUTE;

                end

                COMPUTE: begin

                    if (cycle == TOTAL_CYCLES-1)
                        state <= DONE;

                    else
                        cycle <= cycle + 1;

                end

                DONE: begin

                    state <= IDLE;

                end

                default: state <= IDLE;

            endcase

        end
    end

    // Automatic input scheduling
    always @(*) begin

        // Schedule matrix A
        for (r = 0; r < M; r = r+1) begin

            a_in[r] = 0;

            if (state == COMPUTE) begin

                if ((cycle >= r) &&
                    (cycle < r+K))

                    a_in[r] = A_reg[r][cycle-r];

            end

        end

        // Schedule matrix B
        for (c = 0; c < N; c = c+1) begin

            b_in[c] = 0;

            if (state == COMPUTE) begin

                if ((cycle >= c) &&
                    (cycle < c+K))

                    b_in[c] = B_reg[cycle-c][c];

            end

        end
    end

endmodule