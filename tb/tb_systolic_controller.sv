`timescale 1ns/1ps

module tb_systolic_controller;

    parameter N = 4;

    reg clk;
    reg rst;
    reg start;

    reg [7:0] A [0:N-1][0:N-1];
    reg [7:0] B [0:N-1][0:N-1];

    wire [31:0] C [0:N-1][0:N-1];

    wire busy;
    wire done;

    integer expected [0:N-1][0:N-1];

    integer i, j, k;
    integer job;

    systolic_controller #(
        .N(N)
    ) dut (
        .clk(clk),
        .rst(rst),
        .start(start),
        .A(A),
        .B(B),
        .C(C),
        .busy(busy),
        .done(done)
    );

    // 10 ns clock period
    initial clk = 0;
    always #5 clk = ~clk;

    initial begin

        $dumpfile("results/controller.vcd");
        $dumpvars(0, tb_systolic_controller);

        rst = 1;
        start = 0;

        #10;
        rst = 0;

        // Test two consecutive matrix operations
        for (job = 0; job < 2; job = job+1) begin

            // Initialize matrices
            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    A[i][j] = i*N + j + 1 + job;
                    B[i][j] = i + j + 1;

                end
            end

            // Calculate reference result
            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    expected[i][j] = 0;

                    for (k = 0; k < N; k = k+1)
                        expected[i][j] =
                            expected[i][j] +
                            A[i][k]*B[k][j];

                end
            end

            // Start accelerator
            @(negedge clk);
            start = 1;

            @(negedge clk);
            start = 0;

            // Wait until hardware finishes
            wait(done == 1);
            @(negedge clk);

            $display("Test %0d:", job+1);

            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    $write("%0d ", C[i][j]);

                    if (C[i][j] !== expected[i][j])
                        $fatal(1, "Mismatch at C[%0d][%0d]", i, j);

                end

                $display("");
            end

            $display("TEST PASSED");

            wait(done == 0);

        end

        $display("ALL CONTROLLER TESTS PASSED");

        #20;
        $finish;

    end

    // Timeout protection
    initial begin
        #2000;
        $fatal(1, "Simulation timeout");
    end

endmodule