
`timescale 1ns/1ps

module tb_banked_gemm;

    parameter M = 8;
    parameter K = 8;
    parameter N = 8;
    parameter TILE = 4;
    parameter NUM_TESTS = 100;

    localparam AW_A = (M*K > 1) ? $clog2(M*K) : 1;
    localparam AW_B = (K*N > 1) ? $clog2(K*N) : 1;
    localparam AW_C = (M*N > 1) ? $clog2(M*N) : 1;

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

    wire [31:0] total_cycles;
    wire [31:0] a_reads;
    wire [31:0] b_reads;
    wire [31:0] c_writes;

    reg [7:0] A [0:M-1][0:K-1];
    reg [7:0] B [0:K-1][0:N-1];

    reg signed [31:0] expected [0:M-1][0:N-1];

    integer i, j, k;
    integer test;
    integer passed;

    integer signed av;
    integer signed bv;

    real utilization;
    real arithmetic_intensity;
    real latency_ns;
    real throughput_gops;

    integer memory_bytes;

    // Device under test

    banked_gemm #(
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

        .busy(busy),
        .done(done),
        .ready(ready),

        .total_cycles(total_cycles),
        .a_reads(a_reads),
        .b_reads(b_reads),
        .c_writes(c_writes)
    );

    // Clock generation: 100 MHz

    initial clk = 0;
    always #5 clk = ~clk;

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
             test = test+1) begin

            wait(ready == 1);

            // Generate and write matrix A

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < K; j = j+1) begin

                    if (test == 0)
                        A[i][j] = 1;
                    else if (test == 1)
                        A[i][j] = 0;
                    else if (test == 2)
                        A[i][j] = 8'h80;
                    else if (test == 3)
                        A[i][j] = 8'h7F;
                    else
                        A[i][j] = $urandom_range(255, 0);

                    @(negedge clk);

                    a_wr_en = 1;
                    a_wr_addr = i*K+j;
                    a_wr_data = A[i][j];

                end

            @(negedge clk);
            a_wr_en = 0;

            // Generate and write matrix B

            for (i = 0; i < K; i = i+1)
                for (j = 0; j < N; j = j+1) begin

                    if (test == 0)
                        B[i][j] = 1;
                    else if (test == 1)
                        B[i][j] = 0;
                    else if (test == 2)
                        B[i][j] = 8'h80;
                    else if (test == 3)
                        B[i][j] = 8'h7F;
                    else
                        B[i][j] = $urandom_range(255, 0);

                    @(negedge clk);

                    b_wr_en = 1;
                    b_wr_addr = i*N+j;
                    b_wr_data = B[i][j];

                end

            @(negedge clk);
            b_wr_en = 0;

            // Golden reference matrix multiplication

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1) begin

                    expected[i][j] = 0;

                    for (k = 0; k < K; k = k+1) begin

                        av = $signed(A[i][k]);
                        bv = $signed(B[k][j]);

                        expected[i][j] =
                            expected[i][j] + av*bv;

                    end

                end

            // Start accelerator

            @(negedge clk);
            start = 1;

            @(negedge clk);
            start = 0;

            wait(done == 1);
            wait(ready == 1);

            // Read and verify output matrix

            if (test == 0)
                $display("First output matrix:");

            for (i = 0; i < M; i = i+1) begin

                for (j = 0; j < N; j = j+1) begin

                    @(negedge clk);

                    c_rd_en = 1;
                    c_rd_addr = i*N+j;

                    @(posedge clk);
                    #1;

                    if (c_rd_data !== expected[i][j]) begin

                        $display("TEST %0d FAILED", test+1);

                        $display("C[%0d][%0d]", i, j);

                        $display("Expected = %0d",
                                 $signed(expected[i][j]));

                        $display("Actual = %0d",
                                 $signed(c_rd_data));

                        $fatal(1, "Banked GEMM mismatch");

                    end

                    if (test == 0)
                        $write("%0d ", $signed(c_rd_data));

                end

                if (test == 0)
                    $display("");

            end

            @(negedge clk);
            c_rd_en = 0;

            // Verify memory access counters

            if (a_reads !==
                M*K*((N+TILE-1)/TILE))
                $fatal(1, "A read count mismatch");

            if (b_reads !==
                K*N*((M+TILE-1)/TILE))
                $fatal(1, "B read count mismatch");

            if (c_writes !== M*N)
                $fatal(1, "C write count mismatch");

            passed = passed + 1;

            if (passed % 10 == 0)
                $display("Passed %0d tests", passed);

        end

        // Performance calculations

        memory_bytes =
            a_reads + b_reads + 4*c_writes;

        utilization =
            (100.0*M*K*N) /
            (TILE*TILE*total_cycles);

        arithmetic_intensity =
            (1.0*M*K*N) / memory_bytes;

        latency_ns = total_cycles*10.0;

        throughput_gops =
            (2.0*M*K*N) / latency_ns;

        // Final results

        $display("================================");
        $display("BANKED GEMM VERIFIED");
        $display("================================");

        $display("M = %0d", M);
        $display("K = %0d", K);
        $display("N = %0d", N);
        $display("Tile size = %0d", TILE);

        $display("Physical PEs = %0d", TILE*TILE);

        $display("Banks per input memory = %0d", TILE);

        $display("Total input memory banks = %0d", 2*TILE);

        $display("Tile operations = %0d",
                 ((M+TILE-1)/TILE) *
                 ((K+TILE-1)/TILE) *
                 ((N+TILE-1)/TILE));

        $display("================================");
        $display("PERFORMANCE STATISTICS");
        $display("================================");

        $display("Processing cycles = %0d", total_cycles);

        $display("Processing latency = %0.2f ns",
                 latency_ns);

        $display("A useful operand reads = %0d", a_reads);

        $display("B useful operand reads = %0d", b_reads);

        $display("C memory writes = %0d", c_writes);

        $display("Useful MACs = %0d", M*K*N);

        $display("Useful memory traffic = %0d bytes",
                 memory_bytes);

        $display("Peak input bandwidth = %0d B/cycle",
                 2*TILE);

        $display("PE utilization = %0.2f%%",
                 utilization);

        $display("Useful arithmetic intensity = %0.2f MAC/byte",
                 arithmetic_intensity);

        $display("Effective throughput = %0.4f GOPS",
                 throughput_gops);

        $display("================================");
        $display("VERIFICATION RESULTS");
        $display("================================");

        $display("Total tests = %0d", NUM_TESTS);
        $display("Passed = %0d", passed);
        $display("Failed = %0d", NUM_TESTS-passed);

        $display("ALL TESTS PASSED");
        $display("================================");

        $finish;

    end

    // Timeout protection

    initial begin

        #100000000;

        $fatal(1, "Simulation timeout");

    end

endmodule
