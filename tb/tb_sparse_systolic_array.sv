`timescale 1ns/1ps

module tb_sparse_systolic_array;

    parameter M = 4;
    parameter K = 16;
    parameter N = 4;

    parameter TESTS = 100;

    localparam IDX_W =
        (K > 1) ? $clog2(K) : 1;

    localparam CNT_W = $clog2(K+1);

    reg clk;
    reg rst;
    reg start;

    reg [M*K*8-1:0] A;

    reg [K*N*8-1:0] B_values;

    reg [K*IDX_W-1:0] row_indices;

    reg [CNT_W-1:0] row_count;

    wire [M*N*64-1:0] C;

    wire ready;
    wire busy;
    wire done;

    wire [31:0] total_cycles;

    wire [63:0] executed_macs;

    wire [63:0] zero_skipped_macs;

    wire [63:0] structural_skipped_macs;

    wire [63:0] total_skipped_macs;

    integer signed A_ref [0:M*K-1];

    integer signed B_ref [0:K*N-1];

    integer i;
    integer j;
    integer k;

    integer test_id;
    integer scenario;

    integer errors;

    integer dense_cycles;
    integer sparse_cycles;

    integer nonzero_rows;

    integer keep_row;

    integer row_nonzero;

    real speedup;

    // ------------------------------------------------
    // DUT
    // ------------------------------------------------

    sparse_systolic_array #(

        .M(M),
        .K(K),
        .N(N)

    ) dut (

        .clk(clk),
        .rst(rst),
        .start(start),

        .A(A),

        .B_values(B_values),

        .row_indices(row_indices),

        .row_count(row_count),

        .C(C),

        .ready(ready),
        .busy(busy),
        .done(done),

        .total_cycles(total_cycles),

        .executed_macs(executed_macs),

        .zero_skipped_macs(zero_skipped_macs),

        .structural_skipped_macs(
            structural_skipped_macs
        ),

        .total_skipped_macs(total_skipped_macs)

    );

    initial clk = 0;

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Generate a nonzero signed INT8 value
    // ------------------------------------------------

    function automatic integer nonzero_random;

        integer value;

        begin

            value = $urandom_range(255, 0) - 128;

            if (value == 0)
                value = 1;

            nonzero_random = value;

        end

    endfunction

    // ------------------------------------------------
    // Execute and verify one GEMM
    // compress = 0: dense execution
    // compress = 1: sparse execution
    // ------------------------------------------------

    task automatic run_gemm;

        input integer compress;

        output integer cycles_result;

        integer r;
        integer col;
        integer kk;

        integer q;
        integer has_nonzero;

        integer timeout;

        integer expected_cycles;

        reg signed [63:0] golden;

        reg signed [63:0] actual;

        reg [63:0] expected_executed;

        reg [63:0] expected_zero_skipped;

        reg [63:0] expected_structural;

        begin

            @(negedge clk);

            while (ready !== 1'b1)
                @(negedge clk);

            A = 0;

            B_values = 0;

            row_indices = 0;

            row_count = 0;

            // ----------------------------------------
            // Load dense A
            // ----------------------------------------

            for (r = 0; r < M; r = r + 1) begin

                for (kk = 0; kk < K; kk = kk + 1)

                    A[(r*K+kk)*8 +: 8] =

                        A_ref[r*K+kk];

            end

            // ----------------------------------------
            // Compress all-zero rows of B
            // ----------------------------------------

            q = 0;

            for (kk = 0; kk < K; kk = kk + 1) begin

                has_nonzero = 0;

                for (col = 0; col < N;
                     col = col + 1) begin

                    if (B_ref[kk*N+col] != 0)

                        has_nonzero = 1;

                end

                if (!compress || has_nonzero) begin

                    row_indices[q*IDX_W +: IDX_W] = kk;

                    for (col = 0; col < N;
                         col = col + 1) begin

                        B_values[(q*N+col)*8 +: 8] =

                            B_ref[kk*N+col];

                    end

                    q = q + 1;

                end

            end

            row_count = q;

            // ----------------------------------------
            // Expected number of executed MACs
            // ----------------------------------------

            expected_executed = 0;

            for (r = 0; r < M; r = r + 1) begin

                for (col = 0; col < N;
                     col = col + 1) begin

                    for (kk = 0; kk < K;
                         kk = kk + 1) begin

                        if (A_ref[r*K+kk] != 0 &&

                            B_ref[kk*N+col] != 0)

                            expected_executed =
                                expected_executed + 1;

                    end

                end

            end

            expected_structural =

                64'd1*M*N*(K-q);

            expected_zero_skipped =

                64'd1*M*N*q - expected_executed;

            if (q == 0)

                expected_cycles = 0;

            else

                expected_cycles = q+M+N-2;

            // ----------------------------------------
            // Launch
            // ----------------------------------------

            start = 1;

            @(negedge clk);

            start = 0;

            timeout = 0;

            while (done !== 1'b1 &&
                   timeout < 100000) begin

                @(negedge clk);

                timeout = timeout + 1;

            end

            if (done !== 1'b1)

                $fatal(1, "Simulation timeout");

            cycles_result = total_cycles;

            // ----------------------------------------
            // Verify every matrix element
            // ----------------------------------------

            for (r = 0; r < M; r = r + 1) begin

                for (col = 0; col < N;
                     col = col + 1) begin

                    golden = 0;

                    for (kk = 0; kk < K;
                         kk = kk + 1) begin

                        golden = golden +

                            A_ref[r*K+kk] *

                            B_ref[kk*N+col];

                    end

                    actual = $signed(

                        C[(r*N+col)*64 +: 64]

                    );

                    if (actual !== golden) begin

                        errors = errors + 1;

                        $display(

                            "ERROR Test=%0d Compress=%0d C[%0d][%0d] Expected=%0d Got=%0d",

                            test_id,
                            compress,
                            r,
                            col,

                            golden,
                            actual

                        );

                    end

                end

            end

            // ----------------------------------------
            // Verify performance counters
            // ----------------------------------------

            if (total_cycles !== expected_cycles) begin

                errors = errors + 1;

                $display(
                    "Cycle error: Expected=%0d Got=%0d",

                    expected_cycles,
                    total_cycles
                );

            end

            if (executed_macs !== expected_executed) begin

                errors = errors + 1;

                $display("Executed MAC counter error");

            end

            if (zero_skipped_macs
                !== expected_zero_skipped) begin

                errors = errors + 1;

                $display("Zero-skipped MAC counter error");

            end

            if (structural_skipped_macs
                !== expected_structural) begin

                errors = errors + 1;

                $display("Structural skip counter error");

            end

            if ((executed_macs + total_skipped_macs)

                !== (64'd1*M*N*K)) begin

                errors = errors + 1;

                $display("MAC accounting error");

            end

        end

    endtask

    // ------------------------------------------------
    // Main test
    // ------------------------------------------------

    initial begin

        rst = 1;

        start = 0;

        A = 0;

        B_values = 0;

        row_indices = 0;

        row_count = 0;

        errors = 0;

        repeat (5) @(negedge clk);

        rst = 0;

        $display("----------------------------------");

        $display("SPARSE SYSTOLIC ARRAY");

        $display("----------------------------------");

        $display("M = %0d", M);

        $display("K = %0d", K);

        $display("N = %0d", N);

        $display("Total PEs = %0d", M*N);

        for (test_id = 0;
             test_id < TESTS;
             test_id = test_id + 1) begin

            scenario = test_id % 6;

            // ----------------------------------------
            // Generate activation matrix
            // ----------------------------------------

            for (i = 0; i < M*K; i = i + 1) begin

                if (scenario == 0)

                    A_ref[i] = nonzero_random();

                else if ($urandom_range(3,0) == 0)

                    A_ref[i] = 0;

                else

                    A_ref[i] = nonzero_random();

            end

            // ----------------------------------------
            // Generate different sparsity patterns
            // ----------------------------------------

            for (k = 0; k < K; k = k + 1) begin

                case (scenario)

                    0:
                        keep_row = 1;

                    1:
                        keep_row = (k%2 == 0);

                    2:
                        keep_row = (k%4 == 0);

                    3:
                        keep_row = 0;

                    4:
                        keep_row = 1;

                    default:
                        keep_row = $urandom_range(1,0);

                endcase

                for (j = 0; j < N; j = j + 1) begin

                    if (!keep_row)

                        B_ref[k*N+j] = 0;

                    else if (

                        scenario == 4 &&

                        j != 0 &&

                        $urandom_range(1,0) == 0

                    )

                        B_ref[k*N+j] = 0;

                    else

                        B_ref[k*N+j] = nonzero_random();

                end

            end

            // Count nonzero weight rows

            nonzero_rows = 0;

            for (k = 0; k < K; k = k + 1) begin

                row_nonzero = 0;

                for (j = 0; j < N; j = j + 1) begin

                    if (B_ref[k*N+j] != 0)

                        row_nonzero = 1;

                end

                nonzero_rows =
                    nonzero_rows + row_nonzero;

            end

            // ----------------------------------------
            // Compare dense and compressed execution
            // using identical matrices
            // ----------------------------------------

            run_gemm(0, dense_cycles);

            run_gemm(1, sparse_cycles);

            if (sparse_cycles != 0)

                speedup =
                    (1.0*dense_cycles)/sparse_cycles;

            else

                speedup = 0;

            // Display each type of sparsity

            if (test_id < 6) begin

                $display("----------------------------------");

                $display("Scenario = %0d", scenario);

                $display(
                    "Nonzero rows = %0d / %0d",
                    nonzero_rows,
                    K
                );

                $display(
                    "Row sparsity = %0.2f%%",
                    100.0*(K-nonzero_rows)/K
                );

                $display(
                    "Dense cycles = %0d",
                    dense_cycles
                );

                $display(
                    "Sparse cycles = %0d",
                    sparse_cycles
                );

                if (sparse_cycles != 0)

                    $display(
                        "Compute speedup = %0.2fx",
                        speedup
                    );

                else

                    $display(
                        "All-zero matrix: computation bypassed"
                    );

                $display(
                    "Executed MACs = %0d",
                    executed_macs
                );

                $display(
                    "Zero-skipped MACs = %0d",
                    zero_skipped_macs
                );

                $display(
                    "Structural skips = %0d",
                    structural_skipped_macs
                );

                $display(
                    "Total skipped MACs = %0d",
                    total_skipped_macs
                );

            end

            if ((test_id+1)%10 == 0)

                $display(
                    "Completed %0d / %0d tests",

                    test_id+1,

                    TESTS
                );

        end

        $display("----------------------------------");

        if (errors == 0) begin

            $display("ALL TESTS MATCHED");

            $display(
                "Total GEMM executions = %0d",
                TESTS*2
            );

            $display("SPARSE VERIFICATION PASSED");

        end

        else

            $fatal(1, "FAILED: %0d errors", errors);

        $display("----------------------------------");

        $finish;

    end

    // Global simulation watchdog

    initial begin

        #1000000000;

        $fatal(1, "Global watchdog timeout");

    end

endmodule