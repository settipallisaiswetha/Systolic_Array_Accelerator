`timescale 1ns/1ps

module weight_stationary #(
    parameter M = 4,
    parameter K = 4,
    parameter N = 4
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [7:0] A [0:M-1][0:K-1],
    input wire [7:0] B [0:K-1][0:N-1],

    output reg [31:0] C [0:M-1][0:N-1],

    output wire busy,
    output wire done,

    output reg [31:0] total_cycles
);

    localparam IDLE    = 2'd0;
    localparam COMPUTE = 2'd1;
    localparam DONE    = 2'd2;

    localparam COMPUTE_CYCLES = M+K+N-2;

    reg [1:0] state;

    integer cycle;
    integer i, k, j;

    // Input matrix storage

    reg signed [7:0] A_reg
        [0:M-1][0:K-1];

    // Stationary weight registers

    reg signed [7:0] weights
        [0:K-1][0:N-1];

    // Horizontal activation movement

    reg signed [7:0] a_pipe
        [0:K-1][0:N-1];

    // Vertical partial-sum movement

    reg signed [31:0] psum_pipe
        [0:K-1][0:N-1];

    // Combinational PE inputs

    wire signed [7:0] a_input
        [0:K-1][0:N-1];

    wire signed [31:0] psum_input
        [0:K-1][0:N-1];

    wire signed [15:0] product
        [0:K-1][0:N-1];

    wire signed [31:0] psum_next
        [0:K-1][0:N-1];

    assign busy = (state == COMPUTE);
    assign done = (state == DONE);

    // =====================================
    // Weight stationary PE array
    // =====================================

    genvar r, c;

    generate

        for (r = 0; r < K; r = r+1)
        begin : GEN_ROWS

            for (c = 0; c < N; c = c+1)
            begin : GEN_COLS

                // Activation injection and movement

                if (c == 0) begin

                    assign a_input[r][c] =
                        (cycle >= r &&
                         cycle-r < M)
                        ? A_reg[cycle-r][r]
                        : 8'sd0;

                end

                else begin

                    assign a_input[r][c] =
                        a_pipe[r][c-1];

                end

                // Partial-sum movement

                if (r == 0) begin

                    assign psum_input[r][c] =
                        32'sd0;

                end

                else begin

                    assign psum_input[r][c] =
                        psum_pipe[r-1][c];

                end

                // Signed multiplication

                assign product[r][c] =
                    a_input[r][c] *
                    weights[r][c];

                // Multiply and accumulate

                assign psum_next[r][c] =
                    psum_input[r][c] +
                    {{16{product[r][c][15]}},
                     product[r][c]};

            end

        end

    endgenerate

    // =====================================
    // Main sequential controller
    // =====================================

    always @(posedge clk or posedge rst) begin

        if (rst) begin

            state <= IDLE;
            cycle <= 0;
            total_cycles <= 0;

            for (k = 0; k < K; k = k+1)
                for (j = 0; j < N; j = j+1)
                begin

                    weights[k][j] <= 0;
                    a_pipe[k][j] <= 0;
                    psum_pipe[k][j] <= 0;

                end

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1)
                    C[i][j] <= 0;

        end

        else begin

            case (state)

                // =========================
                // Preload stationary weights
                // =========================

                IDLE: begin

                    if (start) begin

                        cycle <= 0;
                        total_cycles <= 0;

                        for (i = 0; i < M; i = i+1)
                            for (k = 0; k < K; k = k+1)

                                A_reg[i][k] <= A[i][k];

                        for (k = 0; k < K; k = k+1)
                            for (j = 0; j < N; j = j+1)
                            begin

                                weights[k][j] <= B[k][j];

                                a_pipe[k][j] <= 0;

                                psum_pipe[k][j] <= 0;

                            end

                        for (i = 0; i < M; i = i+1)
                            for (j = 0; j < N; j = j+1)

                                C[i][j] <= 0;

                        state <= COMPUTE;

                    end

                end

                // =========================
                // Systolic computation
                // =========================

                COMPUTE: begin

                    total_cycles <= total_cycles+1;

                    for (k = 0; k < K; k = k+1)
                        for (j = 0; j < N; j = j+1)
                        begin

                            // Move activation right

                            a_pipe[k][j] <=
                                a_input[k][j];

                            // Move partial sum down

                            psum_pipe[k][j] <=
                                psum_next[k][j];

                        end

                    // Capture completed outputs
                    // from the bottom PE row

                    for (j = 0; j < N; j = j+1)
                    begin

                        if (cycle >= K-1+j &&
                            cycle-(K-1+j) < M)

                            C[cycle-(K-1+j)][j]
                                <= psum_next[K-1][j];

                    end

                    if (cycle == COMPUTE_CYCLES-1)

                        state <= DONE;

                    else

                        cycle <= cycle+1;

                end

                DONE: begin

                    state <= IDLE;

                end

                default: state <= IDLE;

            endcase

        end

    end

endmodule