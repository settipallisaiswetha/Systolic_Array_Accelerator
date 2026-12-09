`timescale 1ns/1ps

module tb_clustered_4d_gemm;

    parameter M = 8;
    parameter K = 16;
    parameter N = 8;
    parameter TILE = 4;
    parameter LAYERS = 4;
    parameter CLUSTERS = 4;
    parameter TESTS = 100;

    localparam AW_A = (M*K > 1) ? $clog2(M*K) : 1;
    localparam AW_B = (K*N > 1) ? $clog2(K*N) : 1;
    localparam AW_C = (M*N > 1) ? $clog2(M*N) : 1;

    reg clk;
    reg rst;
    reg start;

    reg [2*CLUSTERS-1:0] mode;

    reg [CLUSTERS-1:0] a_wr_en;
    reg [CLUSTERS*AW_A-1:0] a_wr_addr;
    reg [CLUSTERS*8-1:0] a_wr_data;

    reg [CLUSTERS-1:0] b_wr_en;
    reg [CLUSTERS*AW_B-1:0] b_wr_addr;
    reg [CLUSTERS*8-1:0] b_wr_data;

    reg [CLUSTERS-1:0] c_rd_en;
    reg [CLUSTERS*AW_C-1:0] c_rd_addr;

    wire [CLUSTERS*32-1:0] c_rd_data;

    wire ready;
    wire busy;
    wire done;

    wire [CLUSTERS-1:0] cluster_done;

    wire [31:0] total_cycles;
    wire [63:0] aggregate_cycles;
    wire [63:0] total_a_reads;
    wire [63:0] total_b_reads;
    wire [63:0] total_c_writes;

    // Independent matrices for each cluster

    reg signed [7:0] A [0:CLUSTERS-1][0:M*K-1];
    reg signed [7:0] B [0:CLUSTERS-1][0:K*N-1];

    reg signed [31:0] golden
        [0:CLUSTERS-1][0:M*N-1];

    integer c;
    integer i;
    integer j;
    integer k;
    integer addr;
    integer test_id;
    integer errors;
    integer timeout;

    integer signed accumulator;
    integer signed actual;

    real speedup;
    real throughput;
    real utilization;

    localparam PE_COUNT =
        CLUSTERS * LAYERS * TILE * TILE;

    // ------------------------------------------------
    // DUT
    // ------------------------------------------------

    clustered_4d_gemm #(
        .M(M),
        .K(K),
        .N(N),
        .TILE(TILE),
        .LAYERS(LAYERS),
        .CLUSTERS(CLUSTERS)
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
        .cluster_done(cluster_done),

        .total_cycles(total_cycles),
        .aggregate_cycles(aggregate_cycles),
        .total_a_reads(total_a_reads),
        .total_b_reads(total_b_reads),
        .total_c_writes(total_c_writes)
    );

    // ------------------------------------------------
    // Clock generation
    // ------------------------------------------------

    initial clk = 0;

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Golden reference MAC
    // ------------------------------------------------

    function automatic signed [31:0] signed_mac;
        input signed [31:0] acc;
        input signed [7:0] x;
        input signed [7:0] y;

        reg signed [15:0] product;

        begin
            product = x * y;
            signed_mac = acc + product;
        end
    endfunction

    // ------------------------------------------------
    // Main verification
    // ------------------------------------------------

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

        errors = 0;

        repeat (5) @(negedge clk);
        rst = 0;

        $display("----------------------------------------");
        $display("LOGICAL 4D SYSTOLIC ARRAY");
        $display("----------------------------------------");

        $display("M        = %0d", M);
        $display("K        = %0d", K);
        $display("N        = %0d", N);
        $display("TILE     = %0d", TILE);
        $display("LAYERS   = %0d", LAYERS);
        $display("CLUSTERS = %0d", CLUSTERS);
        $display("Total PEs = %0d", PE_COUNT);

        for (test_id = 0;
             test_id < TESTS;
             test_id = test_id + 1) begin

            while (ready !== 1'b1)
                @(negedge clk);

            // ----------------------------------------
            // Generate independent random matrices
            // ----------------------------------------

            for (c = 0; c < CLUSTERS; c = c + 1) begin

                for (i = 0; i < M*K; i = i + 1)
                    A[c][i] = $urandom_range(255, 0) - 128;

                for (i = 0; i < K*N; i = i + 1)
                    B[c][i] = $urandom_range(255, 0) - 128;

            end

            // ----------------------------------------
            // Software golden reference
            // ----------------------------------------

            for (c = 0; c < CLUSTERS; c = c + 1) begin
                for (i = 0; i < M; i = i + 1) begin
                    for (j = 0; j < N; j = j + 1) begin

                        accumulator = 0;

                        for (k = 0; k < K; k = k + 1)
                            accumulator = signed_mac(
                                accumulator,
                                A[c][i*K+k],
                                B[c][k*N+j]
                            );

                        golden[c][i*N+j] = accumulator;

                    end
                end
            end

            // ----------------------------------------
            // Load matrix A into all clusters
            // ----------------------------------------

            for (addr = 0; addr < M*K; addr = addr + 1) begin

                @(negedge clk);

                a_wr_en = {CLUSTERS{1'b1}};

                for (c = 0; c < CLUSTERS; c = c + 1) begin

                    a_wr_addr[c*AW_A +: AW_A] = addr;

                    a_wr_data[c*8 +: 8] = A[c][addr];

                end

            end

            @(negedge clk);
            a_wr_en = 0;

            // ----------------------------------------
            // Load matrix B into all clusters
            // ----------------------------------------

            for (addr = 0; addr < K*N; addr = addr + 1) begin

                @(negedge clk);

                b_wr_en = {CLUSTERS{1'b1}};

                for (c = 0; c < CLUSTERS; c = c + 1) begin

                    b_wr_addr[c*AW_B +: AW_B] = addr;

                    b_wr_data[c*8 +: 8] = B[c][addr];

                end

            end

            @(negedge clk);
            b_wr_en = 0;

            // ----------------------------------------
            // Assign different dataflow modes
            // ----------------------------------------

            for (c = 0; c < CLUSTERS; c = c + 1)

                mode[c*2 +: 2] = (c + test_id) % 3;

            // ----------------------------------------
            // Launch all clusters simultaneously
            // ----------------------------------------

            start = 1;

            @(negedge clk);

            start = 0;

            timeout = 0;

            while (done !== 1'b1 &&
                   timeout < 1000000) begin

                @(negedge clk);
                timeout = timeout + 1;

            end

            if (done !== 1'b1)
                $fatal(1, "Timeout waiting for clusters");

            // Wait until host interface is ready
            while (ready !== 1'b1)
                @(negedge clk);

            // ----------------------------------------
            // Read and verify every output
            // ----------------------------------------

            for (addr = 0; addr < M*N; addr = addr + 1) begin

                @(negedge clk);

                c_rd_en = {CLUSTERS{1'b1}};

                for (c = 0; c < CLUSTERS; c = c + 1)

                    c_rd_addr[c*AW_C +: AW_C] = addr;

                @(posedge clk);
                #1;

                for (c = 0; c < CLUSTERS; c = c + 1) begin

                    actual = $signed(
                        c_rd_data[c*32 +: 32]
                    );

                    if (actual !== golden[c][addr]) begin

                        errors = errors + 1;

                        $display(
                            "ERROR: Test=%0d Cluster=%0d Addr=%0d Expected=%0d Got=%0d",
                            test_id,
                            c,
                            addr,
                            golden[c][addr],
                            actual
                        );

                    end

                end

            end

            @(negedge clk);
            c_rd_en = 0;

            // ----------------------------------------
            // Performance statistics
            // ----------------------------------------

            if (total_cycles != 0) begin

                speedup =
                    (1.0 * aggregate_cycles) /
                    total_cycles;

                throughput =
                    (1.0 * CLUSTERS * M * K * N) /
                    total_cycles;

                utilization =
                    (100.0 * throughput) /
                    PE_COUNT;

            end
            else begin
                speedup = 0;
                throughput = 0;
                utilization = 0;
            end

            if (test_id == 0) begin

                $display("----------------------------------------");

                $display(
                    "Parallel cycles       = %0d",
                    total_cycles
                );

                $display(
                    "Serial baseline cycles = %0d",
                    aggregate_cycles
                );

                $display(
                    "Speedup               = %0.2fx",
                    speedup
                );

                $display(
                    "Throughput            = %0.2f MACs/cycle",
                    throughput
                );

                $display(
                    "PE utilization        = %0.2f%%",
                    utilization
                );

                $display(
                    "Total A reads         = %0d",
                    total_a_reads
                );

                $display(
                    "Total B reads         = %0d",
                    total_b_reads
                );

                $display(
                    "Total C writes        = %0d",
                    total_c_writes
                );

                $display("----------------------------------------");

            end

            if ((test_id + 1) % 10 == 0)
                $display(
                    "Completed %0d / %0d tests",
                    test_id + 1,
                    TESTS
                );

        end

        $display("----------------------------------------");

        if (errors == 0) begin

            $display("ALL TESTS MATCHED");

            $display(
                "Verified GEMM workloads = %0d",
                TESTS * CLUSTERS
            );

            $display("LOGICAL 4D VERIFICATION PASSED");

        end
        else begin

            $fatal(1, "FAILED: %0d errors", errors);

        end

        $display("----------------------------------------");

        $finish;

    end

    // Global simulation watchdog
    initial begin
        #1000000000;
        $fatal(1, "Simulation watchdog timeout");
    end

endmodule