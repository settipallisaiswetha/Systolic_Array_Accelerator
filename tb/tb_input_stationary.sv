`timescale 1ns/1ps

module tb_input_stationary;

    parameter M = 4;
    parameter K = 4;
    parameter N = 4;
    parameter NUM_TESTS = 1000;

    reg clk;
    reg rst;
    reg start;

    reg [7:0] A [0:M-1][0:K-1];
    reg [7:0] B [0:K-1][0:N-1];

    wire [31:0] C [0:M-1][0:N-1];

    reg signed [31:0] expected
        [0:M-1][0:N-1];

    wire busy;
    wire done;

    wire [31:0] total_cycles;

    integer i, j, k;
    integer test;
    integer passed;

    integer signed av;
    integer signed bv;

    real utilization;
    real throughput_gops;

    // =====================================
    // Device under test
    // =====================================

    input_stationary #(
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
        .done(done),

        .total_cycles(total_cycles)
    );

    // 100 MHz clock

    initial clk = 0;

    always #5 clk = ~clk;

    // =====================================
    // Main verification
    // =====================================

    initial begin

        rst = 1;
        start = 0;
        passed = 0;

        #10;
        rst = 0;

        for (test = 0;
             test < NUM_TESTS;
             test = test+1)
        begin

            @(negedge clk);

            // Generate matrix A

            for (i = 0; i < M; i = i+1)
                for (k = 0; k < K; k = k+1)
                begin

                    if (test == 0)

                        A[i][k] = i*K+k+1;

                    else if (test == 1)

                        A[i][k] = 0;

                    else if (test == 2)

                        A[i][k] = 8'h80;

                    else if (test == 3)

                        A[i][k] = 8'h7F;

                    else

                        A[i][k] =
                            $urandom_range(255,0);

                end

            // Generate matrix B

            for (k = 0; k < K; k = k+1)
                for (j = 0; j < N; j = j+1)
                begin

                    if (test == 0)

                        B[k][j] = k*N+j+1;

                    else if (test == 1)

                        B[k][j] = 0;

                    else if (test == 2)

                        B[k][j] = 8'h80;

                    else if (test == 3)

                        B[k][j] = 8'h7F;

                    else

                        B[k][j] =
                            $urandom_range(255,0);

                end

            // Golden reference calculation

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1)
                begin

                    expected[i][j] = 0;

                    for (k = 0; k < K; k = k+1)
                    begin

                        av = $signed(A[i][k]);
                        bv = $signed(B[k][j]);

                        expected[i][j] =
                            expected[i][j]+av*bv;

                    end

                end

            // Start computation

            start = 1;

            @(negedge clk);
            start = 0;

            wait(done == 1);

            #1;

            // Verify output matrix

            if (test == 0)
                $display("First output matrix:");

            for (i = 0; i < M; i = i+1)
            begin

                for (j = 0; j < N; j = j+1)
                begin

                    if (C[i][j] !== expected[i][j])
                    begin

                        $display("TEST %0d FAILED",
                                 test+1);

                        $display("C[%0d][%0d]",i,j);

                        $display("Expected = %0d",
                            $signed(expected[i][j]));

                        $display("Actual = %0d",
                            $signed(C[i][j]));

                        $fatal(1,
                            "Input stationary mismatch");

                    end

                    if (test == 0)

                        $write("%0d ",
                               $signed(C[i][j]));

                end

                if (test == 0)
                    $display("");

            end

            // Verify cycle count

            if (total_cycles !== M+K+N-2)

                $fatal(1,"Cycle count mismatch");

            passed = passed+1;

            if (passed % 100 == 0)

                $display("Passed %0d tests",passed);

            wait(done == 0);

        end

        // =====================================
        // Performance calculations
        // =====================================

        utilization =
            (100.0*M*K*N) /
            (M*K*total_cycles);

        throughput_gops =
            (2.0*M*K*N) /
            (total_cycles*10.0);

        $display("================================");

        $display("INPUT STATIONARY VERIFIED");

        $display("================================");

        $display("M = %0d",M);
        $display("K = %0d",K);
        $display("N = %0d",N);

        $display("Physical PEs = %0d",M*K);

        $display("Stationary inputs = %0d",M*K);

        $display("Input reuse factor = %0d",N);

        $display("Useful MACs = %0d",M*K*N);

        $display("Compute cycles = %0d",
                 total_cycles);

        $display("PE utilization = %0.2f%%",
                 utilization);

        $display("Compute throughput = %0.4f GOPS",
                 throughput_gops);

        $display("================================");

        $display("Total tests = %0d",NUM_TESTS);

        $display("Passed = %0d",passed);

        $display("Failed = %0d",NUM_TESTS-passed);

        $display("ALL TESTS PASSED");

        $display("================================");

        $finish;

    end

    // Timeout protection

    initial begin

        #100000000;

        $fatal(1,"Simulation timeout");

    end

endmodule