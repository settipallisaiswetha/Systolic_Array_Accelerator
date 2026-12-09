`timescale 1ns/1ps

module tb_signed;

    parameter N = 4;
    parameter NUM_TESTS = 1000;

    reg clk;
    reg rst;
    reg start;
reg [7:0] A [0:N-1][0:N-1];
reg [7:0] B [0:N-1][0:N-1];

wire [31:0] C [0:N-1][0:N-1];

    reg signed [31:0] expected [0:N-1][0:N-1];

    wire busy;
    wire done;

    integer i, j, k;
    integer test;
    integer passed;

    integer signed a_value;
    integer signed b_value;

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

                        // Minimum × Minimum
                        0: begin
                            A[i][j] = -128;
                            B[i][j] = -128;
                        end

                        // Minimum × Maximum
                        1: begin
                            A[i][j] = -128;
                            B[i][j] = 127;
                        end

                        // Maximum × Maximum
                        2: begin
                            A[i][j] = 127;
                            B[i][j] = 127;
                        end

                        // Zero matrix
                        3: begin
                            A[i][j] = 0;
                            B[i][j] = -128;
                        end

                        // Identity matrix
                        4: begin
                            A[i][j] =
                                $urandom_range(255, 0);

                            B[i][j] =
                                (i == j) ? 1 : 0;
                        end

                        // Random signed values
                        default: begin

                            A[i][j] =
                                $urandom_range(255, 0);

                            B[i][j] =
                                $urandom_range(255, 0);

                        end

                    endcase

                end
            end

            // Golden reference model
            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    expected[i][j] = 0;

                    for (k = 0; k < N; k = k+1) begin

                        a_value = $signed(A[i][k]);
                        b_value = $signed(B[k][j]);

                        expected[i][j] =
                            expected[i][j] +
                            a_value * b_value;

                    end
                end
            end

            // Start accelerator
            @(negedge clk);
            start = 1;

            @(negedge clk);
            start = 0;

            // Wait for completion
            wait(done == 1);
            @(negedge clk);

            // Verify all output elements
            for (i = 0; i < N; i = i+1) begin
                for (j = 0; j < N; j = j+1) begin

                    if (C[i][j] !== expected[i][j]) begin

                        $display("TEST %0d FAILED", test+1);

                        $display("Position C[%0d][%0d]",
                                 i, j);

                        $display("Expected: %0d",
                                 $signed(expected[i][j]));

                        $display("Actual: %0d",
                                 $signed(C[i][j]));

                        $fatal(1, "Signed verification failed");

                    end

                end
            end

            passed = passed + 1;

            if (test < 5)
                $display("Directed test %0d PASSED",
                         test+1);

            if ((passed % 100) == 0)
                $display("Passed %0d tests", passed);

            wait(done == 0);

        end

        $display("==============================");
        $display("SIGNED INT8 VERIFICATION COMPLETE");
        $display("Total Tests : %0d", NUM_TESTS);
        $display("Passed      : %0d", passed);
        $display("Failed      : %0d", NUM_TESTS-passed);
        $display("==============================");

        $finish;

    end

    // Timeout protection
    initial begin

        #(NUM_TESTS * (3*N + 10) * 10 + 1000);

        $fatal(1, "Simulation timeout");

    end

endmodule