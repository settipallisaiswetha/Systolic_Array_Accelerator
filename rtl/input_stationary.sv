`timescale 1ns/1ps

module input_stationary #(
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
    integer i, j, k;
    integer r, c;

    // Stationary input registers

    reg [7:0] inputs [0:M-1][0:K-1];

    // Weight matrix storage

    reg [7:0] B_reg [0:K-1][0:N-1];

    // Vertical weight pipeline

    reg [7:0] b_pipe [0:M-1][0:K-1];

    // Horizontal partial-sum pipeline

    reg [31:0] psum_pipe [0:M-1][0:K-1];

    reg [7:0] b_input [0:M-1][0:K-1];

    reg [31:0] psum_input [0:M-1][0:K-1];

    reg [31:0] psum_next [0:M-1][0:K-1];

    assign busy = (state == COMPUTE);
    assign done = (state == DONE);

    // =====================================
    // Signed multiply-accumulate function
    // =====================================

    function automatic [31:0] signed_mac;

        input [7:0] a;
        input [7:0] b;
        input [31:0] psum;

        reg signed [15:0] product;
        reg signed [31:0] extended_product;

        begin

            product = $signed(a) * $signed(b);

            extended_product = product;

            signed_mac =
                $signed(psum) + extended_product;

        end

    endfunction

    // =====================================
    // Input stationary PE array
    // =====================================

    always @(*) begin

        for (r = 0; r < M; r = r+1)
            for (c = 0; c < K; c = c+1)
            begin

                // Weight injection and movement

                if (r == 0) begin

                    if (cycle >= c &&
                        cycle-c < N)

                        b_input[r][c] =
                            B_reg[c][cycle-c];

                    else

                        b_input[r][c] = 8'd0;

                end

                else begin

                    b_input[r][c] =
                        b_pipe[r-1][c];

                end

                // Partial-sum movement

                if (c == 0)

                    psum_input[r][c] = 32'd0;

                else

                    psum_input[r][c] =
                        psum_pipe[r][c-1];

                // Signed MAC operation

                psum_next[r][c] = signed_mac(
                    inputs[r][c],
                    b_input[r][c],
                    psum_input[r][c]
                );

            end

    end

    // =====================================
    // Main sequential controller
    // =====================================

    always @(posedge clk or posedge rst) begin

        if (rst) begin

            state <= IDLE;

            cycle <= 0;
            total_cycles <= 0;

            for (i = 0; i < M; i = i+1)
                for (k = 0; k < K; k = k+1)
                begin

                    inputs[i][k] <= 0;
                    b_pipe[i][k] <= 0;
                    psum_pipe[i][k] <= 0;

                end

            for (k = 0; k < K; k = k+1)
                for (j = 0; j < N; j = j+1)

                    B_reg[k][j] <= 0;

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1)

                    C[i][j] <= 0;

        end

        else begin

            case (state)

                // =========================
                // Preload operands
                // =========================

                IDLE: begin

                    if (start) begin

                        cycle <= 0;
                        total_cycles <= 0;

                        // Store weight matrix

                        for (k = 0; k < K; k = k+1)
                            for (j = 0; j < N; j = j+1)

                                B_reg[k][j] <= B[k][j];

                        // Preload stationary inputs

                        for (i = 0; i < M; i = i+1)
                            for (k = 0; k < K; k = k+1)
                            begin

                                inputs[i][k] <= A[i][k];

                                b_pipe[i][k] <= 0;

                                psum_pipe[i][k] <= 0;

                            end

                        // Clear output matrix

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

                    for (i = 0; i < M; i = i+1)
                        for (k = 0; k < K; k = k+1)
                        begin

                            // Move weights downward

                            b_pipe[i][k] <=
                                b_input[i][k];

                            // Move partial sums right

                            psum_pipe[i][k] <=
                                psum_next[i][k];

                        end

                    // Capture completed outputs
                    // from the rightmost PE column

                    for (i = 0; i < M; i = i+1)
                    begin

                        if (cycle >= K-1+i &&
                            cycle-(K-1+i) < N)

                            C[i][cycle-(K-1+i)]
                                <= psum_next[i][K-1];

                    end

                    if (cycle == COMPUTE_CYCLES-1)

                        state <= DONE;

                    else

                        cycle <= cycle+1;

                end

                // =========================
                // Computation complete
                // =========================

                DONE: begin

                    state <= IDLE;

                end

                default: state <= IDLE;

            endcase

        end

    end

endmodule