`timescale 1ns/1ps

module tb_systolic_array;

    parameter N = 4;

    logic clk = 0;
    logic rst, en;

    logic [7:0] a_in [0:N-1];
    logic [7:0] b_in [0:N-1];

    wire [31:0] c_out [0:N-1][0:N-1];

    logic [7:0] A [0:N-1][0:N-1];
    logic [7:0] B [0:N-1][0:N-1];

    logic [31:0] expected [0:N-1][0:N-1];

    integer i, j, k, t;

    systolic_array #(
        .ROWS(N),
        .COLS(N)
    ) dut (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a_in),
        .b_in(b_in),
        .c_out(c_out)
    );

    always #5 clk = ~clk;

    initial begin

        $dumpfile("results/systolic_array.vcd");
        $dumpvars(0, tb_systolic_array);

        rst = 1;
        en = 0;

        // Initialize matrices
        for (i = 0; i < N; i = i + 1) begin

            a_in[i] = 0;
            b_in[i] = 0;

            for (j = 0; j < N; j = j + 1) begin
                A[i][j] = i * N + j + 1;
                B[i][j] = i + j + 1;
                expected[i][j] = 0;
            end

        end

        // Calculate reference results
        for (i = 0; i < N; i = i + 1)
            for (j = 0; j < N; j = j + 1)
                for (k = 0; k < N; k = k + 1)
                    expected[i][j] += A[i][k] * B[k][j];

        #10;

        rst = 0;
        en = 1;

        // Automatic input skewing
        for (t = 0; t < 3*N-2; t = t + 1) begin

            for (i = 0; i < N; i = i + 1) begin

                if ((t-i >= 0) && (t-i < N))
                    a_in[i] = A[i][t-i];
                else
                    a_in[i] = 0;

                if ((t-i >= 0) && (t-i < N))
                    b_in[i] = B[t-i][i];
                else
                    b_in[i] = 0;

            end

            #10;

        end

        en = 0;

        $display("Result Matrix:");

        for (i = 0; i < N; i = i + 1) begin
            for (j = 0; j < N; j = j + 1) begin

                $write("%0d ", c_out[i][j]);

                if (c_out[i][j] !== expected[i][j])
                    $fatal(1, "MISMATCH at [%0d][%0d]", i, j);

            end

            $display("");

        end

        $display("ALL MATRIX TESTS PASSED");

        #10;
        $finish;

    end

endmodule