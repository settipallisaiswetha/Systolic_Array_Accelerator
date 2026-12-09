`timescale 1ns/1ps

module tb_multi_dataflow_gemm;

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

    reg clk;
    reg rst;
    reg start;

    reg [1:0] mode;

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

    wire [31:0] total_cycles;
    wire [31:0] a_reads;
    wire [31:0] b_reads;
    wire [31:0] c_writes;

    wire [31:0] load_cycles;
    wire [31:0] compute_cycles;
    wire [31:0] store_cycles;
    wire [31:0] overlap_cycles;
    wire [31:0] compute_stall_cycles;

    reg [7:0] A [0:M-1][0:K-1];
    reg [7:0] B [0:K-1][0:N-1];

    reg signed [31:0] expected
        [0:M-1][0:N-1];

    integer i, j, k;
    integer test;
    integer d;

    integer signed av;
    integer signed bv;

    integer passed [0:2];
    integer cycle_stats [0:2];
    integer overlap_stats [0:2];

    real utilization;
    real throughput;

    // =====================================
    // Device under test
    // =====================================

    multi_dataflow_gemm #(
        .M(M),
        .K(K),
        .N(N),
        .TILE(TILE)
    ) dut (
        .clk(clk),
        .rst(rst),
        .start(start),
        .mode(mode),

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

    // Clock generation: 100 MHz

    initial clk = 0;

    always #5 clk = ~clk;

    // =====================================
    // Buffer ownership verification
    // =====================================

    always @(posedge clk) begin

        if (!rst && busy) begin

            if (dut.loader_active &&
                dut.compute_active &&
                dut.load_buffer ==
                dut.compute_buffer)

                $fatal(1, "Buffer ownership conflict");

            if (dut.tile_start &&
                !dut.buffer_ready[dut.compute_buffer])

                $fatal(1, "Buffer not ready");

        end

    end

    // =====================================
    // Main verification
    // =====================================

    initial begin

        rst = 1;
        start = 0;
        mode = 0;

        a_wr_en = 0;
        a_wr_addr = 0;
        a_wr_data = 0;

        b_wr_en = 0;
        b_wr_addr = 0;
        b_wr_data = 0;

        c_rd_en = 0;
        c_rd_addr = 0;

        for (d = 0; d < 3; d = d+1) begin

            passed[d] = 0;
            cycle_stats[d] = 0;
            overlap_stats[d] = 0;

        end

        #10;
        rst = 0;

        for (test = 0;
             test < NUM_TESTS;
             test = test+1)
        begin

            wait(ready == 1);

            // =============================
            // Generate and load matrix A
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
                            $urandom_range(255,0);

                    @(negedge clk);

                    a_wr_en = 1;
                    a_wr_addr = i*K+j;
                    a_wr_data = A[i][j];

                end

            @(negedge clk);
            a_wr_en = 0;

            // =============================
            // Generate and load matrix B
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
                            $urandom_range(255,0);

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
                            expected[i][j]+av*bv;

                    end

                end

            // =============================
            // Execute all three dataflows
            // =============================

            for (d = 0; d < 3; d = d+1)
            begin

                wait(ready == 1);

                @(negedge clk);

                mode = d[1:0];
                start = 1;

                @(negedge clk);

                start = 0;

                // Change the external mode during
                // execution to verify mode latching.

                mode = 2'b11;

                wait(done == 1);
                wait(ready == 1);

                if (dut.active_mode !== d[1:0])
                    $fatal(1, "Mode latching failed");

                // =========================
                // Verify output matrix
                // =========================

                for (i = 0; i < M; i = i+1)
                    for (j = 0; j < N; j = j+1)
                    begin

                        @(negedge clk);

                        c_rd_en = 1;
                        c_rd_addr = i*N+j;

                        @(posedge clk);

                        #1;

                        if (c_rd_data !== expected[i][j])
                        begin

                            $display(
                                "Mode = %0d",d
                            );

                            $display(
                                "Test = %0d",test+1
                            );

                            $display(
                                "C[%0d][%0d]",i,j
                            );

                            $display(
                                "Expected = %0d",
                                $signed(expected[i][j])
                            );

                            $display(
                                "Actual = %0d",
                                $signed(c_rd_data)
                            );

                            $fatal(1,
                                "Dataflow mismatch");

                        end

                    end

                @(negedge clk);

                c_rd_en = 0;

                // =========================
                // Verify memory counters
                // =========================

                if (a_reads !== M*K*NT)
                    $fatal(1, "A read mismatch");

                if (b_reads !== K*N*MT)
                    $fatal(1, "B read mismatch");

                if (c_writes !== M*N)
                    $fatal(1, "C write mismatch");

                if (load_cycles !==
                    MT*KT*NT*(TILE+1))

                    $fatal(1, "Load cycle mismatch");

                if (store_cycles !==
                    MT*NT*TILE*TILE)

                    $fatal(1, "Store cycle mismatch");

                if (KT > 1 && overlap_cycles == 0)
                    $fatal(1, "No memory-compute overlap");

                if (KT == 1 && overlap_cycles != 0)
                    $fatal(1, "Unexpected overlap");

                if (overlap_cycles > load_cycles ||
                    overlap_cycles > compute_cycles)

                    $fatal(1, "Invalid overlap");

                // Save performance statistics

                cycle_stats[d] = total_cycles;

                overlap_stats[d] = overlap_cycles;

                passed[d] = passed[d]+1;

            end

            // Equal tile sizes and same scheduling
            // produce equal cycles in this design.

            if (cycle_stats[0] != cycle_stats[1] ||
                cycle_stats[1] != cycle_stats[2])

                $fatal(1, "Dataflow cycle mismatch");

            if ((test+1)%10 == 0)

                $display(
                    "Passed %0d tests in each mode",
                    test+1
                );

        end

        // =================================
        // Performance summary
        // =================================

        $display("================================");
        $display("MULTI DATAFLOW GEMM VERIFIED");
        $display("================================");

        $display("M = %0d",M);
        $display("K = %0d",K);
        $display("N = %0d",N);

        $display("Tile size = %0d",TILE);

        $display("Physical PEs = %0d",
            TILE*TILE);

        $display("Useful MACs = %0d",M*K*N);

        $display("Total input banks = %0d",
            2*TILE);

        for (d = 0; d < 3; d = d+1)
        begin

            utilization =
                (100.0*M*K*N) /
                (TILE*TILE*cycle_stats[d]);

            throughput =
                (2.0*M*K*N) /
                (cycle_stats[d]*10.0);

            $display("============================");

            case (d)

                0: $display("OUTPUT STATIONARY");
                1: $display("WEIGHT STATIONARY");
                2: $display("INPUT STATIONARY");

            endcase

            $display("Processing cycles = %0d",
                cycle_stats[d]);

            $display("Overlapping cycles = %0d",
                overlap_stats[d]);

            $display("PE utilization = %0.2f%%",
                utilization);

            $display("Throughput = %0.4f GOPS",
                throughput);

            $display("Passed = %0d",passed[d]);

            $display("Failed = %0d",
                NUM_TESTS-passed[d]);

        end

        $display("================================");

        $display("Total tests = %0d",
            3*NUM_TESTS);

        $display("Total passed = %0d",
            passed[0]+passed[1]+passed[2]);

        $display("ALL DATAFLOWS VERIFIED");

        $display("================================");

        $finish;

    end

    // Timeout protection

    initial begin

        #1000000000;

        $fatal(1, "Simulation timeout");

    end

endmodule