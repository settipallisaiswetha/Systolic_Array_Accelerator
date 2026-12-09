`timescale 1ns/1ps

module tb_mixed_precision_array;

    parameter M = 4;
    parameter K = 16;
    parameter N = 4;

    parameter TESTS = 100;

    reg clk;
    reg rst;
    reg start;

    reg [1:0] precision;

    reg [M*K*16-1:0] A;
    reg [K*N*16-1:0] B;

    wire [M*N*64-1:0] C;

    wire ready;
    wire busy;
    wire done;

    wire [31:0] total_cycles;
    wire [31:0] packed_groups;

    integer signed A_scalar [0:M*K-1];
    integer signed B_scalar [0:K*N-1];

    reg signed [63:0] golden [0:M*N-1];

    reg signed [63:0] expected;
    reg signed [63:0] actual;

    integer i;
    integer j;
    integer k;
    integer q;
    integer lane;

    integer mode_id;
    integer test_id;

    integer bits;
    integer lanes;

    integer minimum;
    integer maximum;

    integer errors;
    integer timeout;

    integer expected_cycles;
    integer expected_groups;

    real throughput;
    real utilization;

    // ------------------------------------------------
    // DUT
    // ------------------------------------------------

    mixed_precision_array #(

        .M(M),
        .K(K),
        .N(N)

    ) dut (

        .clk(clk),
        .rst(rst),
        .start(start),

        .precision(precision),

        .A(A),
        .B(B),
        .C(C),

        .ready(ready),
        .busy(busy),
        .done(done),

        .total_cycles(total_cycles),
        .packed_groups(packed_groups)

    );

    initial clk = 0;

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Main test
    // ------------------------------------------------

    initial begin

        rst = 1;
        start = 0;
        precision = 0;

        A = 0;
        B = 0;

        errors = 0;

        repeat (5) @(negedge clk);

        rst = 0;

        $display("-----------------------------------");
        $display("MIXED PRECISION SYSTOLIC ARRAY");
        $display("-----------------------------------");

        $display("M = %0d", M);
        $display("K = %0d", K);
        $display("N = %0d", N);

        $display("Number of PEs = %0d", M*N);

        // Test all three precision modes

        for (mode_id = 0;
             mode_id < 3;
             mode_id = mode_id + 1) begin

            case (mode_id)

                0: begin

                    bits = 4;
                    lanes = 4;

                    minimum = -8;
                    maximum = 7;

                end

                1: begin

                    bits = 8;
                    lanes = 2;

                    minimum = -128;
                    maximum = 127;

                end

                2: begin

                    bits = 16;
                    lanes = 1;

                    minimum = -32768;
                    maximum = 32767;

                end

            endcase

            expected_groups = (K+lanes-1)/lanes;

            expected_cycles =
                expected_groups + M + N - 2;

            $display("-----------------------------------");
            $display("Testing INT%0d mode", bits);

            for (test_id = 0;
                 test_id < TESTS;
                 test_id = test_id + 1) begin

                @(negedge clk);

                precision = mode_id;

                // Fill unused packed lanes with ones.
                // This checks that padding is ignored.

                A = '1;
                B = '1;

                // ------------------------------------
                // Generate random signed matrix A
                // ------------------------------------

                for (i = 0; i < M; i = i + 1) begin

                    for (k = 0; k < K; k = k + 1) begin

                        if (test_id == 0)

                            A_scalar[i*K+k] = minimum;

                        else if (test_id == 1)

                            A_scalar[i*K+k] = maximum;

                        else

                            A_scalar[i*K+k] =
                                $urandom_range(
                                    maximum-minimum,
                                    0
                                ) + minimum;

                        q = k / lanes;
                        lane = k % lanes;

                        case (mode_id)

                            0:
                                A[(i*K+q)*16+lane*4 +: 4]
                                    = A_scalar[i*K+k];

                            1:
                                A[(i*K+q)*16+lane*8 +: 8]
                                    = A_scalar[i*K+k];

                            2:
                                A[(i*K+q)*16 +: 16]
                                    = A_scalar[i*K+k];

                        endcase

                    end

                end

                // ------------------------------------
                // Generate random signed matrix B
                // ------------------------------------

                for (k = 0; k < K; k = k + 1) begin

                    for (j = 0; j < N; j = j + 1) begin

                        if (test_id == 0)

                            B_scalar[k*N+j] = minimum;

                        else if (test_id == 1)

                            B_scalar[k*N+j] = minimum;

                        else

                            B_scalar[k*N+j] =
                                $urandom_range(
                                    maximum-minimum,
                                    0
                                ) + minimum;

                        q = k / lanes;
                        lane = k % lanes;

                        case (mode_id)

                            0:
                                B[(q*N+j)*16+lane*4 +: 4]
                                    = B_scalar[k*N+j];

                            1:
                                B[(q*N+j)*16+lane*8 +: 8]
                                    = B_scalar[k*N+j];

                            2:
                                B[(q*N+j)*16 +: 16]
                                    = B_scalar[k*N+j];

                        endcase

                    end

                end

                // ------------------------------------
                // Software golden reference
                // ------------------------------------

                for (i = 0; i < M; i = i + 1) begin

                    for (j = 0; j < N; j = j + 1) begin

                        expected = 0;

                        for (k = 0; k < K; k = k + 1)

                            expected = expected +

                                A_scalar[i*K+k] *
                                B_scalar[k*N+j];

                        golden[i*N+j] = expected;

                    end

                end

                // ------------------------------------
                // Start accelerator
                // ------------------------------------

                while (ready !== 1'b1)
                    @(negedge clk);

                start = 1;

                @(negedge clk);

                start = 0;

                // Deliberately change external mode.
                // DUT must retain the original mode.

                precision = 2'b11;

                timeout = 0;

                while (done !== 1'b1 &&
                       timeout < 100000) begin

                    @(negedge clk);

                    timeout = timeout + 1;

                end

                if (done !== 1'b1)

                    $fatal(1, "Simulation timeout");

                // ------------------------------------
                // Verify all output matrix elements
                // ------------------------------------

                for (i = 0; i < M; i = i + 1) begin

                    for (j = 0; j < N; j = j + 1) begin

                        actual = $signed(
                            C[(i*N+j)*64 +: 64]
                        );

                        if (actual !== golden[i*N+j]) begin

                            errors = errors + 1;

                            $display(
                                "ERROR INT%0d Test=%0d C[%0d][%0d] Expected=%0d Got=%0d",

                                bits,
                                test_id,
                                i,
                                j,

                                golden[i*N+j],
                                actual
                            );

                        end

                    end

                end

                // Verify cycle count

                if (total_cycles !== expected_cycles) begin

                    errors = errors + 1;

                    $display(
                        "CYCLE ERROR: Expected=%0d Got=%0d",

                        expected_cycles,
                        total_cycles
                    );

                end

                // Verify packed group count

                if (packed_groups !== expected_groups) begin

                    errors = errors + 1;

                    $display("PACKED GROUP ERROR");

                end

            end

            // ----------------------------------------
            // Performance calculation
            // ----------------------------------------

            throughput =
                (1.0*M*K*N) / total_cycles;

            utilization =
                (100.0*throughput) / (M*N*lanes);

            $display("Precision          = INT%0d", bits);

            $display("Tests completed    = %0d", TESTS);

            $display("MACs per PE/cycle  = %0d", lanes);

            $display("Packed groups      = %0d", packed_groups);

            $display("Total cycles       = %0d", total_cycles);

            $display(
                "Throughput         = %0.2f MACs/cycle",
                throughput
            );

            $display(
                "PE utilization     = %0.2f%%",
                utilization
            );

        end

        $display("-----------------------------------");

        if (errors == 0) begin

            $display("ALL TESTS MATCHED");

            $display(
                "Total workloads verified = %0d",
                TESTS*3
            );

            $display("MIXED PRECISION VERIFICATION PASSED");

        end

        else begin

            $fatal(1, "FAILED: %0d errors", errors);

        end

        $display("-----------------------------------");

        $finish;

    end

    // Global watchdog

    initial begin

        #1000000000;

        $fatal(1, "Global simulation timeout");

    end

endmodule