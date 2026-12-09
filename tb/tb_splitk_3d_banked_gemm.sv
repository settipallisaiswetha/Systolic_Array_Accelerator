`timescale 1ns/1ps

module tb_splitk_3d_banked_gemm;

    parameter M = 8;
    parameter K = 16;
    parameter N = 8;

    parameter TILE = 4;
    parameter LAYERS = 4;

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

    localparam GROUPS =
        (KT+LAYERS-1)/LAYERS;

    localparam TOTAL_GROUPS =
        MT*NT*GROUPS;

    localparam EXPECTED_LOAD =
        TOTAL_GROUPS*(TILE+1);

    localparam EXPECTED_COMPUTE =
        TOTAL_GROUPS*3*TILE;

    localparam EXPECTED_STORE =
        MT*NT*TILE*TILE;

    localparam EXPECTED_OVERLAP =
        MT*NT*(GROUPS-1)*(TILE+1);

    localparam EXPECTED_TOTAL =
        MT*NT*(
            TILE+3
            + GROUPS*(3*TILE+2)
            + TILE*TILE
        );

    localparam BASELINE_CYCLES =
        MT*NT*(
            TILE+3
            + KT*(3*TILE+2)
            + TILE*TILE
        );

    // Clock and control signals

    reg clk;
    reg rst;
    reg start;

    reg [1:0] mode;

    // Matrix A host interface

    reg a_wr_en;
    reg [AW_A-1:0] a_wr_addr;
    reg [7:0] a_wr_data;

    // Matrix B host interface

    reg b_wr_en;
    reg [AW_B-1:0] b_wr_addr;
    reg [7:0] b_wr_data;

    // Matrix C host interface

    reg c_rd_en;
    reg [AW_C-1:0] c_rd_addr;

    wire [31:0] c_rd_data;

    // Status signals

    wire ready;
    wire busy;
    wire done;

    // Performance counters

    wire [31:0] total_cycles;
    wire [31:0] load_cycles;
    wire [31:0] compute_cycles;
    wire [31:0] reduction_cycles;
    wire [31:0] store_cycles;
    wire [31:0] overlap_cycles;
    wire [31:0] compute_stall_cycles;

    wire [31:0] a_reads;
    wire [31:0] b_reads;
    wire [31:0] c_writes;

    // Reference matrices

    reg [7:0] A [0:M-1][0:K-1];

    reg [7:0] B [0:K-1][0:N-1];

    reg signed [31:0] expected
        [0:M-1][0:N-1];

    integer i, j, k;
    integer test;
    integer d;

    integer passed [0:2];

    integer signed av;
    integer signed bv;

    integer memory_bytes;
    integer overhead_cycles;

    real utilization;
    real throughput;
    real speedup;
    real arithmetic_intensity;
    real hidden_loading;

    // =====================================
    // Device under test
    // =====================================

    splitk_3d_banked_gemm #(
        .M(M),
        .K(K),
        .N(N),

        .TILE(TILE),
        .LAYERS(LAYERS)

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
        .load_cycles(load_cycles),
        .compute_cycles(compute_cycles),

        .reduction_cycles(
            reduction_cycles
        ),

        .store_cycles(store_cycles),
        .overlap_cycles(overlap_cycles),

        .compute_stall_cycles(
            compute_stall_cycles
        ),

        .a_reads(a_reads),
        .b_reads(b_reads),
        .c_writes(c_writes)
    );

    // 100 MHz clock

    initial clk = 0;

    always #5 clk = ~clk;

    // =====================================
    // Test operand generation
    // =====================================

    function automatic [7:0] operand;

        input integer test_number;

        begin

            case (test_number)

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
    // Buffer ownership verification
    // =====================================

    always @(posedge clk) begin

        if (!rst && busy) begin

            if (dut.loader_active &&
                dut.compute_active &&
                dut.load_buffer ==
                dut.compute_buffer)

                $fatal(1,
                    "Buffer ownership conflict");

            if (dut.layer_start &&
                !dut.buffer_ready[dut.compute_buffer])

                $fatal(1,
                    "Compute buffer not ready");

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

        for (d = 0; d < 3; d = d+1)

            passed[d] = 0;

        repeat (2) @(negedge clk);

        rst = 0;

        for (test = 0;
             test < NUM_TESTS;
             test = test+1)
        begin

            wait(ready === 1'b1);

            // =============================
            // Generate and write matrix A
            // =============================

            for (i = 0; i < M; i = i+1)
                for (k = 0; k < K; k = k+1)
                begin

                    A[i][k] = operand(test);

                    @(negedge clk);

                    a_wr_en = 1;
                    a_wr_addr = i*K+k;
                    a_wr_data = A[i][k];

                end

            @(negedge clk);

            a_wr_en = 0;

            // =============================
            // Generate and write matrix B
            // =============================

            for (k = 0; k < K; k = k+1)
                for (j = 0; j < N; j = j+1)
                begin

                    B[k][j] = operand(test);

                    @(negedge clk);

                    b_wr_en = 1;
                    b_wr_addr = k*N+j;
                    b_wr_data = B[k][j];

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
            // Verify all three dataflows
            // =============================

            for (d = 0; d < 3; d = d+1)
            begin

                wait(ready === 1'b1);

                @(negedge clk);

                mode = d[1:0];

                start = 1;

                @(negedge clk);

                start = 0;

                // Verify dataflow mode latching

                mode = 2'b11;

                wait(done === 1'b1);

                wait(ready === 1'b1);

                if (dut.active_mode !== d[1:0])

                    $fatal(1,
                        "Mode latching failed");

                // =========================
                // Verify output matrix
                // =========================

                if (test == 0 && d == 0)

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

                            $display("Mode = %0d",d);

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
                                "3D banked GEMM mismatch");

                        end

                        if (test == 0 && d == 0)

                            $write(
                                "%0d ",
                                $signed(c_rd_data)
                            );

                    end

                    if (test == 0 && d == 0)

                        $display("");

                end

                @(negedge clk);

                c_rd_en = 0;

                // =========================
                // Verify useful memory reads
                // =========================

                if (a_reads !== M*K*NT)

                    $fatal(1,
                        "A read count mismatch");

                if (b_reads !== K*N*MT)

                    $fatal(1,
                        "B read count mismatch");

                if (c_writes !== M*N)

                    $fatal(1,
                        "C write count mismatch");

                // =========================
                // Verify cycle counts
                // =========================

                if (load_cycles !== EXPECTED_LOAD)

                    $fatal(1,
                        "Loading cycle mismatch");

                if (compute_cycles !== EXPECTED_COMPUTE)

                    $fatal(1,
                        "Compute cycle mismatch");

                if (reduction_cycles !== TOTAL_GROUPS)

                    $fatal(1,
                        "Reduction cycle mismatch");

                if (store_cycles !== EXPECTED_STORE)

                    $fatal(1,
                        "Store cycle mismatch");

                if (overlap_cycles !== EXPECTED_OVERLAP)

                    $fatal(1,
                        "Overlap cycle mismatch");

                if (total_cycles !== EXPECTED_TOTAL)
                begin

                    $display(
                        "Expected cycles = %0d",
                        EXPECTED_TOTAL
                    );

                    $display(
                        "Actual cycles = %0d",
                        total_cycles
                    );

                    $fatal(1,
                        "Total cycle mismatch");

                end

                passed[d] = passed[d]+1;

            end

            if ((test+1)%10 == 0)

                $display(
                    "Passed %0d tests in each mode",
                    test+1
                );

        end

        // =================================
        // Performance calculations
        // =================================

        memory_bytes =
            a_reads+b_reads+4*c_writes;

        overhead_cycles =
            total_cycles
            - load_cycles
            - compute_cycles
            - reduction_cycles
            - store_cycles
            + overlap_cycles;

        utilization =
            (100.0*M*K*N) /
            (TILE*TILE*LAYERS*total_cycles);

        throughput =
            (2.0*M*K*N) /
            (10.0*total_cycles);

        arithmetic_intensity =
            (1.0*M*K*N)/memory_bytes;

        speedup =
            (1.0*BASELINE_CYCLES)/total_cycles;

        hidden_loading =
            (100.0*overlap_cycles)/load_cycles;

        // =================================
        // Final results
        // =================================

        $display("================================");

        $display("3D BANKED GEMM VERIFIED");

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
            "Total input banks = %0d",
            2*TILE*LAYERS
        );

        $display(
            "Parallel groups = %0d",
            TOTAL_GROUPS
        );

        $display(
            "Operand buffer capacity = %0d bytes",
            4*TILE*TILE*LAYERS
        );

        $display("================================");

        $display("CYCLE BREAKDOWN");

        $display("================================");

        $display(
            "Total processing cycles = %0d",
            total_cycles
        );

        $display(
            "Memory loading cycles = %0d",
            load_cycles
        );

        $display(
            "Compute controller cycles = %0d",
            compute_cycles
        );

        $display(
            "Reduction cycles = %0d",
            reduction_cycles
        );

        $display(
            "Store cycles = %0d",
            store_cycles
        );

        $display(
            "Overlap cycles = %0d",
            overlap_cycles
        );

        $display(
            "Compute stall cycles = %0d",
            compute_stall_cycles
        );

        $display(
            "Controller overhead = %0d",
            overhead_cycles
        );

        $display(
            "Hidden loading = %0.2f%%",
            hidden_loading
        );

        $display("================================");

        $display("MEMORY STATISTICS");

        $display("================================");

        $display("A useful reads = %0d",a_reads);

        $display("B useful reads = %0d",b_reads);

        $display("C writes = %0d",c_writes);

        $display(
            "Useful memory traffic = %0d bytes",
            memory_bytes
        );

        $display(
            "Peak input bandwidth = %0d B/cycle",
            2*TILE*LAYERS
        );

        $display("================================");

        $display("PERFORMANCE STATISTICS");

        $display("================================");

        $display("Useful MACs = %0d",M*K*N);

        $display(
            "PE utilization = %0.2f%%",
            utilization
        );

        $display(
            "Throughput = %0.4f GOPS",
            throughput
        );

        $display(
            "Arithmetic intensity = %0.2f MAC/byte",
            arithmetic_intensity
        );

        $display(
            "Speedup vs modeled one layer = %0.2fx",
            speedup
        );

        $display("================================");

        $display("VERIFICATION RESULTS");

        $display("================================");

        $display(
            "Output Stationary passed = %0d",
            passed[0]
        );

        $display(
            "Weight Stationary passed = %0d",
            passed[1]
        );

        $display(
            "Input Stationary passed = %0d",
            passed[2]
        );

        $display(
            "Total tests = %0d",
            3*NUM_TESTS
        );

        $display(
            "Total passed = %0d",
            passed[0]+passed[1]+passed[2]
        );

        $display(
            "Total failed = %0d",
            3*NUM_TESTS
            - passed[0]-passed[1]-passed[2]
        );

        $display("ALL TESTS PASSED");

        $display("================================");

        $finish;

    end

    // Timeout protection

    initial begin

        #1000000000;

        $fatal(1,"Simulation timeout");

    end

endmodule