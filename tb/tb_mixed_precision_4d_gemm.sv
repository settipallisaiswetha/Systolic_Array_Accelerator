`timescale 1ns/1ps

module tb_mixed_precision_4d_gemm;

    parameter M = 8;
    parameter K = 32;
    parameter N = 8;

    parameter TILE = 4;
    parameter LAYERS = 4;
    parameter CLUSTERS = 4;

    parameter TESTS = 100;

    localparam LK = (K+LAYERS-1)/LAYERS;

    localparam MT = (M+TILE-1)/TILE;

    localparam NT = (N+TILE-1)/TILE;

    localparam A_WORDS = LAYERS*M*LK;

    localparam B_WORDS = LAYERS*LK*N;

    localparam AW_A =
        (A_WORDS > 1) ? $clog2(A_WORDS) : 1;

    localparam AW_B =
        (B_WORDS > 1) ? $clog2(B_WORDS) : 1;

    reg clk;
    reg rst;
    reg start;

    reg [CLUSTERS*2-1:0] precision;

    reg [CLUSTERS-1:0] a_wr_en;

    reg [CLUSTERS*AW_A-1:0] a_wr_addr;

    reg [CLUSTERS*16-1:0] a_wr_data;

    reg [CLUSTERS-1:0] b_wr_en;

    reg [CLUSTERS*AW_B-1:0] b_wr_addr;

    reg [CLUSTERS*16-1:0] b_wr_data;

    wire [CLUSTERS*M*N*64-1:0] C;

    wire ready;
    wire busy;
    wire done;

    wire [CLUSTERS-1:0] cluster_done;

    wire [CLUSTERS-1:0] completed_mask;

    wire [31:0] total_cycles;

    wire [CLUSTERS*32-1:0] cluster_cycles;

    integer signed A_ref [0:CLUSTERS*M*K-1];

    integer signed B_ref [0:CLUSTERS*K*N-1];

    integer mode_id [0:CLUSTERS-1];

    reg signed [63:0] golden;

    reg signed [63:0] actual;

    reg [15:0] packed_word;

    integer c;
    integer i;
    integer j;
    integer k;

    integer layer;
    integer q;
    integer lane;

    integer addr;
    integer test_id;

    integer bits;
    integer lanes;

    integer minimum;
    integer maximum;

    integer expected_cycles;
    integer max_cycles;

    integer errors;
    integer timeout;

    // ------------------------------------------------
    // DUT
    // ------------------------------------------------

    mixed_precision_4d_gemm #(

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

        .precision(precision),

        .a_wr_en(a_wr_en),
        .a_wr_addr(a_wr_addr),
        .a_wr_data(a_wr_data),

        .b_wr_en(b_wr_en),
        .b_wr_addr(b_wr_addr),
        .b_wr_data(b_wr_data),

        .C(C),

        .ready(ready),
        .busy(busy),
        .done(done),

        .cluster_done(cluster_done),

        .completed_mask(completed_mask),

        .total_cycles(total_cycles),

        .cluster_cycles(cluster_cycles)

    );

    initial clk = 0;

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Number of bits for each precision mode
    // ------------------------------------------------

    function automatic integer get_bits;

        input integer mode;

        begin

            case (mode)

                0: get_bits = 4;

                1: get_bits = 8;

                default: get_bits = 16;

            endcase

        end

    endfunction

    // ------------------------------------------------
    // Main test
    // ------------------------------------------------

    initial begin

        rst = 1;
        start = 0;

        precision = 0;

        a_wr_en = 0;
        a_wr_addr = 0;
        a_wr_data = 0;

        b_wr_en = 0;
        b_wr_addr = 0;
        b_wr_data = 0;

        errors = 0;

        repeat (5) @(negedge clk);

        rst = 0;

        $display("-----------------------------------");
        $display("MIXED PRECISION 4D GEMM");
        $display("-----------------------------------");

        $display("M = %0d", M);

        $display("K = %0d", K);

        $display("N = %0d", N);

        $display("TILE = %0d", TILE);

        $display("LAYERS = %0d", LAYERS);

        $display("CLUSTERS = %0d", CLUSTERS);

        $display(
            "Total PEs = %0d",
            CLUSTERS*LAYERS*TILE*TILE
        );

        for (test_id = 0;
             test_id < TESTS;
             test_id = test_id + 1) begin

            while (ready !== 1'b1)
                @(negedge clk);

            // ----------------------------------------
            // Generate independent random matrices
            // ----------------------------------------

            for (c = 0; c < CLUSTERS; c = c + 1) begin

                mode_id[c] = (c+test_id)%3;

                precision[c*2 +: 2] = mode_id[c];

                bits = get_bits(mode_id[c]);

                minimum = -(1 << (bits-1));

                maximum = (1 << (bits-1))-1;

                for (i = 0; i < M*K; i = i + 1) begin

                    if (test_id == 0)

                        A_ref[c*M*K+i] = minimum;

                    else

                        A_ref[c*M*K+i] =

                            $urandom_range(
                                maximum-minimum, 0
                            ) + minimum;

                end

                for (i = 0; i < K*N; i = i + 1) begin

                    if (test_id == 0)

                        B_ref[c*K*N+i] = minimum;

                    else

                        B_ref[c*K*N+i] =

                            $urandom_range(
                                maximum-minimum, 0
                            ) + minimum;

                end

            end

            // ----------------------------------------
            // Pack and load matrix A
            // ----------------------------------------

            for (addr = 0; addr < A_WORDS;
                 addr = addr + 1) begin

                @(negedge clk);

                a_wr_en = '1;

                layer = addr/(M*LK);

                i = (addr%(M*LK))/LK;

                q = addr%LK;

                for (c = 0; c < CLUSTERS; c = c + 1)
                begin

                    bits = get_bits(mode_id[c]);

                    lanes = 16/bits;

                    packed_word = 0;

                    for (lane = 0; lane < lanes;
                         lane = lane + 1) begin

                        k = layer*LK+q*lanes+lane;

                        if (q*lanes+lane < LK &&
                            k < K) begin

                            case (bits)

                                4:
                                    packed_word[lane*4 +: 4]
                                        = A_ref[c*M*K+i*K+k];

                                8:
                                    packed_word[lane*8 +: 8]
                                        = A_ref[c*M*K+i*K+k];

                                16:
                                    packed_word
                                        = A_ref[c*M*K+i*K+k];

                            endcase

                        end

                    end

                    a_wr_addr[c*AW_A +: AW_A] = addr;

                    a_wr_data[c*16 +: 16] = packed_word;

                end

            end

            @(negedge clk);

            a_wr_en = 0;

            // ----------------------------------------
            // Pack and load matrix B
            // ----------------------------------------

            for (addr = 0; addr < B_WORDS;
                 addr = addr + 1) begin

                @(negedge clk);

                b_wr_en = '1;

                layer = addr/(LK*N);

                q = (addr%(LK*N))/N;

                j = addr%N;

                for (c = 0; c < CLUSTERS; c = c + 1)
                begin

                    bits = get_bits(mode_id[c]);

                    lanes = 16/bits;

                    packed_word = 0;

                    for (lane = 0; lane < lanes;
                         lane = lane + 1) begin

                        k = layer*LK+q*lanes+lane;

                        if (q*lanes+lane < LK &&
                            k < K) begin

                            case (bits)

                                4:
                                    packed_word[lane*4 +: 4]
                                        = B_ref[c*K*N+k*N+j];

                                8:
                                    packed_word[lane*8 +: 8]
                                        = B_ref[c*K*N+k*N+j];

                                16:
                                    packed_word
                                        = B_ref[c*K*N+k*N+j];

                            endcase

                        end

                    end

                    b_wr_addr[c*AW_B +: AW_B] = addr;

                    b_wr_data[c*16 +: 16] = packed_word;

                end

            end

            @(negedge clk);

            b_wr_en = 0;

            // ----------------------------------------
            // Launch all clusters
            // ----------------------------------------

            start = 1;

            @(negedge clk);

            start = 0;

            // Test precision latching

            precision = '1;

            timeout = 0;

            while (done !== 1'b1 &&
                   timeout < 1000000) begin

                @(negedge clk);

                timeout = timeout + 1;

            end

            if (done !== 1'b1)

                $fatal(1, "Timeout waiting for clusters");

            if (completed_mask !== {CLUSTERS{1'b1}})

                $fatal(1, "Completion mask failure");

            // ----------------------------------------
            // Verify all GEMM results
            // ----------------------------------------

            max_cycles = 0;

            for (c = 0; c < CLUSTERS; c = c + 1)
            begin

                for (i = 0; i < M; i = i + 1) begin

                    for (j = 0; j < N; j = j + 1)
                    begin

                        golden = 0;

                        for (k = 0; k < K; k = k + 1)

                            golden = golden +

                                A_ref[c*M*K+i*K+k] *

                                B_ref[c*K*N+k*N+j];

                        actual = $signed(

                            C[
                                (c*M*N+i*N+j)*64 +: 64
                            ]

                        );

                        if (actual !== golden) begin

                            errors = errors + 1;

                            $display(

                                "ERROR Test=%0d Cluster=%0d C[%0d][%0d] Expected=%0d Got=%0d",

                                test_id,
                                c,
                                i,
                                j,

                                golden,
                                actual

                            );

                        end

                    end

                end

                // ------------------------------------
                // Validate cluster cycle count
                // ------------------------------------

                bits = get_bits(mode_id[c]);

                lanes = 16/bits;

                expected_cycles = MT*NT*(

                    2*((LK+lanes-1)/lanes)

                    + 2*TILE

                    + TILE*TILE

                );

                if (cluster_cycles[c*32 +: 32]
                    !== expected_cycles) begin

                    errors = errors + 1;

                    $display(
                        "Cycle error Cluster=%0d Expected=%0d Got=%0d",

                        c,
                        expected_cycles,
                        cluster_cycles[c*32 +: 32]
                    );

                end

                if (expected_cycles > max_cycles)

                    max_cycles = expected_cycles;

                if (test_id == 0) begin

                    $display(

                        "Cluster %0d: INT%0d, Cycles=%0d",

                        c,

                        bits,

                        cluster_cycles[c*32 +: 32]

                    );

                end

            end

            // One additional batch completion cycle

            if (total_cycles !== (max_cycles+1)) begin

                errors = errors + 1;

                $display(
                    "Batch cycle error Expected=%0d Got=%0d",
                    max_cycles+1,
                    total_cycles
                );

            end

            if (test_id == 0) begin

                $display(
                    "Batch cycles = %0d",
                    total_cycles
                );

            end

            if ((test_id+1)%10 == 0)

                $display(
                    "Completed %0d / %0d tests",
                    test_id+1,
                    TESTS
                );

        end

        $display("-----------------------------------");

        if (errors == 0) begin

            $display("ALL TESTS MATCHED");

            $display(
                "Total GEMM workloads verified = %0d",
                TESTS*CLUSTERS
            );

            $display(
                "MIXED PRECISION 4D VERIFICATION PASSED"
            );

        end

        else

            $fatal(1, "FAILED: %0d errors", errors);

        $display("-----------------------------------");

        $finish;

    end

    initial begin

        #1000000000;

        $fatal(1, "Global watchdog timeout");

    end

endmodule