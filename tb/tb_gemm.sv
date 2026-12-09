`timescale 1ns/1ps

module tb_gemm;

    parameter M = 2;
    parameter K = 4;
    parameter N = 3;

    parameter NUM_TESTS = 1000;

    reg clk;
    reg rst;
    reg start;

    reg [7:0] A [0:M-1][0:K-1];
    reg [7:0] B [0:K-1][0:N-1];

    wire [31:0] C [0:M-1][0:N-1];

    reg signed [31:0] expected [0:M-1][0:N-1];

    wire busy;
    wire done;

    integer i, j, k;
    integer test, passed;

    integer signed a_value;
    integer signed b_value;

    gemm_controller #(
        .M(M),
        .K(K),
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

    initial clk = 0;
    always #5 clk = ~clk;

    initial begin

        rst = 1;
        start = 0;
        passed = 0;

        #10;
        rst = 0;

        for (test = 0;
             test < NUM_TESTS;
             test = test+1) begin

            // Generate matrix A
            for (i = 0; i < M; i = i+1) begin
                for (j = 0; j < K; j = j+1) begin

                    if (test == 0)
                        A[i][j] = i*K+j+1;

                    else
                        A[i][j] =
                            $urandom_range(255, 0);

                end
            end

            // Generate matrix B
            for (i = 0; i < K; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    if (test == 0)
                        B[i][j] = i*N+j+1;

                    else
                        B[i][j] =
                            $urandom_range(255, 0);

                end
            end

            // Golden reference model
            for (i = 0; i < M; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    expected[i][j] = 0;

                    for (k = 0; k < K; k = k+1) begin

                        a_value = $signed(A[i][k]);
                        b_value = $signed(B[k][j]);

                        expected[i][j] =
                            expected[i][j] +
                            a_value*b_value;

                    end
                end
            end

            // Start accelerator
            @(negedge clk);
            start = 1;

            @(negedge clk);
            start = 0;

            wait(done == 1);
            @(negedge clk);

            // Verify results
            for (i = 0; i < M; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    if (C[i][j] !== expected[i][j]) begin

                        $display("TEST %0d FAILED",
                                 test+1);

                        $display("C[%0d][%0d]", i, j);

                        $display("Expected: %0d",
                                 expected[i][j]);

                        $display("Actual: %0d",
                                 $signed(C[i][j]));

                        $fatal(1, "GEMM mismatch");

                    end

                end
            end

            // Print first output matrix
            if (test == 0) begin

                $display("First GEMM result:");

                for (i = 0; i < M; i = i+1) begin

                    for (j = 0; j < N; j = j+1)
                        $write("%0d ",
                               $signed(C[i][j]));

                    $display("");

                end
            end

            passed = passed + 1;

            if (passed % 100 == 0)
                $display("Passed %0d tests", passed);

            wait(done == 0);

        end

        $display("==============================");
        $display("RECTANGULAR GEMM VERIFIED");
        $display("M = %0d", M);
        $display("K = %0d", K);
        $display("N = %0d", N);
        $display("Processing Elements = %0d", M*N);
        $display("Compute Cycles = %0d", M+K+N-2);
        $display("Total Tests = %0d", NUM_TESTS);
        $display("Passed = %0d", passed);
        $display("Failed = %0d", NUM_TESTS-passed);
        $display("==============================");

        $finish;

    end

    // Timeout protection
    initial begin

        #(NUM_TESTS*(M+K+N+10)*10+1000);

        $fatal(1, "Simulation timeout");

    end

endmodule