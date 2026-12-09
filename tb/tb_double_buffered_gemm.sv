`timescale 1ns/1ps

module tb_double_buffered_gemm;

    parameter M = 8;
    parameter K = 8;
    parameter N = 8;
    parameter TILE = 4;
    parameter NUM_TESTS = 100;

    localparam AW_A =
        (M*K > 1) ? $clog2(M*K) : 1;

    localparam AW_B =
        (K*N > 1) ? $clog2(K*N) : 1;

    localparam AW_C =
        (M*N > 1) ? $clog2(M*N) : 1;

    localparam MT = (M+TILE-1)/TILE;
    localparam KT = (K+TILE-1)/TILE;
    localparam NT = (N+TILE-1)/TILE;

    localparam TILE_OPS = MT*KT*NT;

    reg clk;
    reg rst;
    reg start;

    reg a_wr_en;
    reg [AW_A-1:0] a_wr_addr;
    reg [7:0] a_wr_data;

    reg b_wr_en;
    reg [AW_B-1:0] b_wr_addr;
    reg [7:0] b_wr_data;

    reg c_rd_en;
    reg [AW_C-1:0] c_rd_addr;

    wire [31:0] c_rd_data;

    wire ready;
    wire busy;
    wire done;

    // Performance counters

    wire [31:0] total_cycles;
    wire [31:0] a_reads;
    wire [31:0] b_reads;
    wire [31:0] c_writes;

    wire [31:0] load_cycles;
    wire [31:0] compute_cycles;
    wire [31:0] store_cycles;
    wire [31:0] overlap_cycles;
    wire [31:0] compute_stall_cycles;

    // Reference matrices

    reg [7:0] A [0:M-1][0:K-1];
    reg [7:0] B [0:K-1][0:N-1];

    reg signed [31:0] expected
        [0:M-1][0:N-1];

    integer i, j, k;
    integer test;
    integer passed;

    integer signed av;
    integer signed bv;

    integer memory_bytes;
    integer overhead_cycles;

    real utilization;
    real arithmetic_intensity;
    real latency_ns;
    real throughput_gops;
    real hidden_loading_percent;

    // =====================================
    // Device under test
    // =====================================

    double_buffered_gemm #(
        .M(M),
        .K(K),
        .N(N),
        .TILE(TILE)
    ) dut (
        .clk(clk),
        .rst(rst),
        .start(start),

        .a_wr_en(a_wr_en),
        .a_wr_addr(a_wr_addr),
        .a_wr_data(a_wr_data),

        .b_wr_en(b_wr_en),
        .b_wr_addr(b_wr_addr),
        .b_wr_data(b_wr_data),

        .c_rd_en(c_rd_en),
        .c_rd_addr(c_rd_addr),
        .c_rd_data(c_rd_data),

        .ready(ready),
        .busy(busy),
        .done(done),

        .total_cycles(total_cycles),
        .a_reads(a_reads),
        .b_reads(b_reads),
        .c_writes(c_writes),

        .load_cycles(load_cycles),
        .compute_cycles(compute_cycles),
        .store_cycles(store_cycles),

        .overlap_cycles(overlap_cycles),

        .compute_stall_cycles(
            compute_stall_cycles
        )
    );

    // =====================================
    // Clock generation: 100 MHz
    // =====================================

    initial clk = 0;

    always #5 clk = ~clk;

    // =====================================
    // Buffer ownership verification
    // =====================================

    always @(posedge clk) begin

        if (!rst && busy) begin

            if (dut.loader_active &&
                dut.compute_active &&
                (dut.load_buffer ==
                 dut.compute_buffer))

                $fatal(1, "Buffer ownership conflict");

            if (dut.tile_start &&
                !dut.buffer_ready[dut.compute_buffer])

                $fatal(1, "Compute started before buffer ready");

        end

    end

    // =====================================
    // Main verification
    // =====================================

    initial begin

        rst = 1;
        start = 0;

        a_wr_en = 0;
        a_wr_addr = 0;
        a_wr_data = 0;

        b_wr_en = 0;
        b_wr_addr = 0;
        b_wr_data = 0;

        c_rd_en = 0;
        c_rd_addr = 0;

        passed = 0;

        #10;
        rst = 0;

        for (test = 0;
             test < NUM_TESTS;
             test = test+1)
        begin

            wait(ready == 1);

            // =============================
            // Generate and write matrix A
            // =============================

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < K; j = j+1)
                begin

                    if (test == 0)
                        A[i][j] = 1;

                    else if (test == 1)
                        A[i][j] = 0;

                    else if (test == 2)
                        A[i][j] = 8'h80;

                    else if (test == 3)
                        A[i][j] = 8'h7F;

                    else

                        A[i][j] =
                            $urandom_range(255, 0);

                    @(negedge clk);

                    a_wr_en = 1;
                    a_wr_addr = i*K+j;
                    a_wr_data = A[i][j];

                end

            @(negedge clk);
            a_wr_en = 0;

            // =============================
            // Generate and write matrix B
            // =============================

            for (i = 0; i < K; i = i+1)
                for (j = 0; j < N; j = j+1)
                begin

                    if (test == 0)
                        B[i][j] = 1;

                    else if (test == 1)
                        B[i][j] = 0;

                    else if (test == 2)
                        B[i][j] = 8'h80;

                    else if (test == 3)
                        B[i][j] = 8'h7F;

                    else

                        B[i][j] =
                            $urandom_range(255, 0);

                    @(negedge clk);

                    b_wr_en = 1;
                    b_wr_addr = i*N+j;
                    b_wr_data = B[i][j];

                end

            @(negedge clk);
            b_wr_en = 0;

            // =============================
            // Golden reference calculation
            // =============================

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1)
                begin

                    expected[i][j] = 0;

                    for (k = 0; k < K; k = k+1)
                    begin

                        av = $signed(A[i][k]);
                        bv = $signed(B[k][j]);

                        expected[i][j] =
                            expected[i][j] + av*bv;

                    end

                end

            // =============================
            // Start accelerator
            // =============================

            @(negedge clk);
            start = 1;

            @(negedge clk);
            start = 0;

            wait(done == 1);
            wait(ready == 1);

            // =============================
            // Verify output matrix
            // =============================

            if (test == 0)
                $display("First output matrix:");

            for (i = 0; i < M; i = i+1)
            begin

                for (j = 0; j < N; j = j+1)
                begin

                    @(negedge clk);

                    c_rd_en = 1;
                    c_rd_addr = i*N+j;

                    @(posedge clk);
                    #1;

                    if (c_rd_data !== expected[i][j])
                    begin

                        $display("TEST %0d FAILED",
                                 test+1);

                        $display("C[%0d][%0d]", i, j);

                        $display("Expected = %0d",
                            $signed(expected[i][j]));

                        $display("Actual = %0d",
                            $signed(c_rd_data));

                        $fatal(1, "Double buffered GEMM mismatch");

                    end

                    if (test == 0)

                        $write("%0d ",
                               $signed(c_rd_data));

                end

                if (test == 0)
                    $display("");

            end

            @(negedge clk);
            c_rd_en = 0;

            // =============================
            // Verify memory counters
            // =============================

            if (a_reads !== M*K*NT)
                $fatal(1, "A read count mismatch");

            if (b_reads !== K*N*MT)
                $fatal(1, "B read count mismatch");

            if (c_writes !== M*N)
                $fatal(1, "C write count mismatch");

            // =============================
            // Verify pipeline loading
            // =============================

            if (load_cycles !== TILE_OPS*(TILE+1))

                $fatal(1, "Load cycle mismatch");

            if (store_cycles !== MT*NT*TILE*TILE)

                $fatal(1, "Store cycle mismatch");

            // =============================
            // Verify actual concurrency
            // =============================

            if (KT > 1 && overlap_cycles == 0)

                $fatal(1, "No loading-computation overlap");

            if (KT == 1 && overlap_cycles != 0)

                $fatal(1, "Unexpected overlap");

            if (overlap_cycles > load_cycles ||
                overlap_cycles > compute_cycles)

                $fatal(1, "Invalid overlap count");

            if (total_cycles <
                load_cycles + compute_cycles
                + store_cycles - overlap_cycles)

                $fatal(1, "Invalid cycle breakdown");

            passed = passed + 1;

            if (passed % 10 == 0)

                $display("Passed %0d tests", passed);

        end

        // =================================
        // Performance calculations
        // =================================

        memory_bytes =
            a_reads + b_reads + 4*c_writes;

        overhead_cycles =
            total_cycles
            - load_cycles
            - compute_cycles
            - store_cycles
            + overlap_cycles;

        utilization =
            (100.0*M*K*N) /
            (TILE*TILE*total_cycles);

        arithmetic_intensity =
            (1.0*M*K*N) / memory_bytes;

        latency_ns =
            total_cycles*10.0;

        throughput_gops =
            (2.0*M*K*N) / latency_ns;

        hidden_loading_percent =
            (100.0*overlap_cycles) /
            load_cycles;

        // =================================
        // Final verification results
        // =================================

        $display("================================");
        $display("DOUBLE BUFFERED GEMM VERIFIED");
        $display("================================");

        $display("M = %0d", M);
        $display("K = %0d", K);
        $display("N = %0d", N);

        $display("Tile size = %0d", TILE);

        $display("Physical PEs = %0d",
                 TILE*TILE);

        $display("Total input banks = %0d",
                 2*TILE);

        $display("Tile operations = %0d",
                 TILE_OPS);

        $display("Operand buffer sets = 2");

        $display("Operand buffer capacity = %0d bytes",
                 4*TILE*TILE);

        $display("================================");
        $display("CYCLE BREAKDOWN");
        $display("================================");

        $display("Total processing cycles = %0d",
                 total_cycles);

        $display("Memory loading cycles = %0d",
                 load_cycles);

        $display("GEMM engine cycles = %0d",
                 compute_cycles);

        $display("Output storing cycles = %0d",
                 store_cycles);

        $display("Overlapping cycles = %0d",
                 overlap_cycles);

        $display("Compute stall cycles = %0d",
                 compute_stall_cycles);

        $display("Other controller cycles = %0d",
                 overhead_cycles);

        $display("Hidden loading cycles = %0.2f%%",
                 hidden_loading_percent);

        $display("================================");
        $display("MEMORY STATISTICS");
        $display("================================");

        $display("A useful reads = %0d",
                 a_reads);

        $display("B useful reads = %0d",
                 b_reads);

        $display("C memory writes = %0d",
                 c_writes);

        $display("Useful memory traffic = %0d bytes",
                 memory_bytes);

        $display("Peak input bandwidth = %0d B/cycle",
                 2*TILE);

        $display("================================");
        $display("PERFORMANCE STATISTICS");
        $display("================================");

        $display("Useful MACs = %0d",
                 M*K*N);

        $display("Processing latency = %0.2f ns",
                 latency_ns);

        $display("PE utilization = %0.2f%%",
                 utilization);

        $display("Arithmetic intensity = %0.2f MAC/byte",
                 arithmetic_intensity);

        $display("Effective throughput = %0.4f GOPS",
                 throughput_gops);

        $display("================================");
        $display("VERIFICATION RESULTS");
        $display("================================");

        $display("Total tests = %0d", NUM_TESTS);

        $display("Passed = %0d", passed);

        $display("Failed = %0d",
                 NUM_TESTS-passed);

        $display("ALL TESTS PASSED");
        $display("================================");

        $finish;

    end

    // =====================================
    // Timeout protection
    // =====================================

    initial begin

        #100000000;

        $fatal(1, "Simulation timeout");

    end

endmodule