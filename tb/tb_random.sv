`timescale 1ns/1ps

module tb_random;

    parameter N = 4;
    parameter NUM_TESTS = 1000;

    reg clk;
    reg rst;
    reg start;

    reg [7:0] A [0:N-1][0:N-1];
    reg [7:0] B [0:N-1][0:N-1];

    wire [31:0] C [0:N-1][0:N-1];

    wire busy;
    wire done;

    reg [31:0] expected [0:N-1][0:N-1];

    integer i, j, k;
    integer test;
    integer passed;

    // Design Under Test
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

    // Clock generation
    initial clk = 0;
    always #5 clk = ~clk;

    initial begin

        rst = 1;
        start = 0;
        passed = 0;

        #10;
        rst = 0;

        for (test = 0; test < NUM_TESTS; test = test+1) begin

            // Generate input matrices
            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    case (test)

                        // Zero matrix test
                        0: begin
                            A[i][j] = 0;
                            B[i][j] = 0;
                        end

                        // Maximum unsigned value test
                        1: begin
                            A[i][j] = 255;
                            B[i][j] = 255;
                        end

                        // Identity matrix test
                        2: begin
                            A[i][j] = $urandom_range(255, 0);
                            B[i][j] = (i == j) ? 1 : 0;
                        end

                        // Random matrix tests
                        default: begin
                            A[i][j] = $urandom_range(255, 0);
                            B[i][j] = $urandom_range(255, 0);
                        end

                    endcase

                end
            end

            // Golden reference model
            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    expected[i][j] = 0;

                    for (k = 0; k < N; k = k+1) begin

                        expected[i][j] =
                            expected[i][j] +
                            A[i][k] * B[k][j];

                    end
                end
            end

            // Start hardware accelerator
            @(negedge clk);
            start = 1;

            @(negedge clk);
            start = 0;

            // Wait for computation
            wait(done == 1);
            @(negedge clk);

            // Compare hardware and reference results
            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    if (C[i][j] !== expected[i][j]) begin

                        $display("TEST %0d FAILED", test+1);
                        $display("Position: C[%0d][%0d]", i, j);
                        $display("Expected: %0d", expected[i][j]);
                        $display("Actual:   %0d", C[i][j]);

                        $fatal(1, "Verification failed");

                    end

                end
            end

            passed = passed + 1;

            if ((passed % 100) == 0)
                $display("Passed %0d tests", passed);

            wait(done == 0);

        end

        $display("==============================");
        $display("RANDOMIZED VERIFICATION COMPLETE");
        $display("Total Tests : %0d", NUM_TESTS);
        $display("Passed      : %0d", passed);
        $display("Failed      : %0d", NUM_TESTS-passed);
        $display("==============================");

        $finish;

    end

    // Simulation timeout protection
    initial begin
        #(NUM_TESTS * (3*N + 10) * 10 + 1000);
        $fatal(1, "Simulation timeout");
    end

endmodule