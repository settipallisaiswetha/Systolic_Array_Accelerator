`timescale 1ns/1ps

module systolic_controller #(
    parameter N = 4
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [7:0] A [0:N-1][0:N-1],
    input wire [7:0] B [0:N-1][0:N-1],

    output wire [31:0] C [0:N-1][0:N-1],

    output wire busy,
    output wire done
);

    // FSM states
    localparam IDLE    = 2'b00;
    localparam CLEAR   = 2'b01;
    localparam COMPUTE = 2'b10;
    localparam DONE    = 2'b11;

    reg [1:0] state;

    localparam TOTAL_CYCLES = 3*N - 2;

    reg [$clog2(TOTAL_CYCLES+1)-1:0] cycle;

    // Internal matrix storage
    reg [7:0] A_reg [0:N-1][0:N-1];
    reg [7:0] B_reg [0:N-1][0:N-1];

    // Systolic array inputs
    reg [7:0] a_in [0:N-1];
    reg [7:0] b_in [0:N-1];

    wire array_rst;
    wire array_en;

    integer i, j;
    integer r;

    assign busy = (state == CLEAR) ||
                  (state == COMPUTE);

    assign done = (state == DONE);

    assign array_rst = rst || (state == CLEAR);
    assign array_en  = (state == COMPUTE);

    // Instantiate our existing systolic array
    systolic_array #(
        .ROWS(N),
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

                        // Store input matrices
                        for (i = 0; i < N; i = i+1)
                            for (j = 0; j < N; j = j+1) begin
                                A_reg[i][j] <= A[i][j];
                                B_reg[i][j] <= B[i][j];
                            end

                        state <= CLEAR;
                    end
                end

                CLEAR: begin
                    cycle <= 0;
                    state <= COMPUTE;
                end

                COMPUTE: begin

                    if (cycle == TOTAL_CYCLES - 1)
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

        for (r = 0; r < N; r = r+1) begin

            a_in[r] = 0;
            b_in[r] = 0;

            if (state == COMPUTE) begin

                if ((cycle >= r) && (cycle < r+N)) begin

                    a_in[r] = A_reg[r][cycle-r];
                    b_in[r] = B_reg[cycle-r][r];

                end
            end
        end
    end

endmodule