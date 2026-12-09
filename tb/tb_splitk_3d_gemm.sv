`timescale 1ns/1ps

module tb_splitk_3d_gemm;

    parameter M = 8;
    parameter K = 16;
    parameter N = 8;

    parameter TILE = 4;
    parameter LAYERS = 4;

    parameter NUM_TESTS = 100;

    localparam MT = (M+TILE-1)/TILE;
    localparam KT = (K+TILE-1)/TILE;
    localparam NT = (N+TILE-1)/TILE;

    localparam GROUP_COUNT =
        MT*NT*((KT+LAYERS-1)/LAYERS);

    localparam EXPECTED_CYCLES =
        GROUP_COUNT*(3*TILE+1);

    // Clock and control signals

    reg clk = 0;
    reg rst = 1;
    reg start = 0;

    always #5 clk = ~clk;

    // Input matrices

    reg [7:0] A [0:M-1][0:K-1];

    reg [7:0] B [0:K-1][0:N-1];

    // Output matrix

    wire [31:0] C [0:M-1][0:N-1];

    // Golden reference matrix

    reg signed [31:0] golden
        [0:M-1][0:N-1];

    // Status signals

    wire ready;
    wire busy;
    wire done;

    // Performance counters

    wire [31:0] total_cycles;

    wire [31:0] reduction_cycles;

    wire [31:0] groups_executed;

    integer i, j, k;
    integer t;
    integer passed;

    integer signed av;
    integer signed bv;

    real utilization;
    real throughput;
    real ideal_baseline;

    // =====================================
    // Device under test
    // =====================================

    splitk_3d_gemm #(
        .M(M),
        .K(K),
        .N(N),

        .TILE(TILE),
        .LAYERS(LAYERS)

    ) dut (
        .clk(clk),
        .rst(rst),
        .start(start),

        .A(A),
        .B(B),
        .C(C),

        .ready(ready),
        .busy(busy),
        .done(done),

        .total_cycles(total_cycles),

        .reduction_cycles(
            reduction_cycles
        ),

        .groups_executed(
            groups_executed
        )
    );

    // =====================================
    // Test operand generation
    // =====================================

    function automatic [7:0] operand;

        input integer test;

        begin

            case (test)

                0: operand = 8'd1;

                1: operand = 8'd0;

                2: operand = 8'h80;

                3: operand = 8'h7F;

                default:

                    operand =
                        $urandom_range(255,0);

            endcase

        end

    endfunction

    // =====================================
    // Main verification
    // =====================================

    initial begin

        passed = 0;

        repeat (2) @(negedge clk);

        rst = 0;

        for (t = 0;
             t < NUM_TESTS;
             t = t+1)
        begin

            wait(ready === 1'b1);

            @(negedge clk);

            // =============================
            // Generate matrix A
            // =============================

            for (i = 0; i < M; i = i+1)
                for (k = 0; k < K; k = k+1)

                    A[i][k] = operand(t);

            // =============================
            // Generate matrix B
            // =============================

            for (k = 0; k < K; k = k+1)
                for (j = 0; j < N; j = j+1)

                    B[k][j] = operand(t);

            // =============================
            // Golden reference GEMM
            // =============================

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1)
                begin

                    golden[i][j] = 0;

                    for (k = 0; k < K; k = k+1)
                    begin

                        av = $signed(A[i][k]);

                        bv = $signed(B[k][j]);

                        golden[i][j] =
                            golden[i][j]+av*bv;

                    end

                end

            // =============================
            // Start accelerator
            // =============================

            start = 1;

            @(negedge clk);

            start = 0;

            wait(done === 1'b1);

            #1;

            // =============================
            // Verify output matrix
            // =============================

            if (t == 0)

                $display("First output matrix:");

            for (i = 0; i < M; i = i+1)
            begin

                for (j = 0; j < N; j = j+1)
                begin

                    if (C[i][j] !== golden[i][j])
                    begin

                        $display(
                            "TEST %0d FAILED",t+1
                        );

                        $display(
                            "C[%0d][%0d]",i,j
                        );

                        $display(
                            "Expected = %0d",
                            $signed(golden[i][j])
                        );

                        $display(
                            "Actual = %0d",
                            $signed(C[i][j])
                        );

                        $fatal(
                            1,
                            "3D Split-K GEMM mismatch"
                        );

                    end

                    if (t == 0)

                        $write(
                            "%0d ",
                            $signed(C[i][j])
                        );

                end

                if (t == 0)

                    $display("");

            end

            // =============================
            // Verify group count
            // =============================

            if (groups_executed !== GROUP_COUNT)

                $fatal(1,"Group count mismatch");

            // =============================
            // Verify reduction cycles
            // =============================

            if (reduction_cycles !== GROUP_COUNT)

                $fatal(1,"Reduction count mismatch");

            // =============================
            // Verify total execution cycles
            // =============================

            if (total_cycles !== EXPECTED_CYCLES)
            begin

                $display(
                    "Expected cycles = %0d",
                    EXPECTED_CYCLES
                );

                $display(
                    "Actual cycles = %0d",
                    total_cycles
                );

                $fatal(1,"Cycle count mismatch");

            end

            passed = passed+1;

            if (passed%10 == 0)

                $display(
                    "Passed %0d tests",passed
                );

        end

        // =================================
        // Performance calculations
        // =================================

        utilization =
            (100.0*M*K*N) /
            (TILE*TILE*LAYERS*total_cycles);

        throughput =
            (2.0*M*K*N) /
            (10.0*total_cycles);

        ideal_baseline =
            1.0*MT*NT*KT*(3*TILE+1);

        // =================================
        // Final results
        // =================================

        $display("================================");

        $display("3D SPLIT-K GEMM VERIFIED");

        $display("================================");

        $display("M = %0d",M);

        $display("K = %0d",K);

        $display("N = %0d",N);

        $display("Tile size = %0d",TILE);

        $display("Physical layers = %0d",LAYERS);

        $display(
            "Physical PEs = %0d",
            TILE*TILE*LAYERS
        );

        $display(
            "Parallel groups = %0d",
            groups_executed
        );

        $display(
            "Scheduled layer tiles = %0d",
            groups_executed*LAYERS
        );

        $display(
            "Useful layer tiles = %0d",
            MT*KT*NT
        );

        $display("================================");

        $display("PERFORMANCE STATISTICS");

        $display("================================");

        $display(
            "Processing cycles = %0d",
            total_cycles
        );

        $display(
            "Reduction cycles = %0d",
            reduction_cycles
        );

        $display(
            "Useful MACs = %0d",
            M*K*N
        );

        $display(
            "PE utilization = %0.2f%%",
            utilization
        );

        $display(
            "Throughput at 100 MHz = %0.4f GOPS",
            throughput
        );

        $display(
            "Speedup vs modeled one layer = %0.2fx",
            ideal_baseline/total_cycles
        );

        $display("================================");

        $display("VERIFICATION RESULTS");

        $display("================================");

        $display("Total tests = %0d",NUM_TESTS);

        $display("Passed = %0d",passed);

        $display("Failed = %0d",NUM_TESTS-passed);

        $display("ALL TESTS PASSED");

        $display("================================");

        $finish;

    end

    // =====================================
    // Timeout protection
    // =====================================

    initial begin

        #1000000000;

        $fatal(1,"Simulation timeout");

    end

endmodule