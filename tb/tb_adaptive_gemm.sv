`timescale 1ns/1ps

module tb_adaptive_gemm;

    parameter MAX_M = 12;
    parameter MAX_K = 12;
    parameter MAX_N = 12;

    parameter TILE = 4;

    parameter TESTS = 100;

    reg clk;
    reg rst;
    reg start;

    reg [31:0] m_dim;
    reg [31:0] k_dim;
    reg [31:0] n_dim;

    reg [1:0] requested_mode;

    reg [MAX_M*MAX_K*8-1:0] A;

    reg [MAX_K*MAX_N*8-1:0] B;

    wire [MAX_M*MAX_N*64-1:0] C;

    wire ready;
    wire busy;
    wire done;

    wire [1:0] selected_mode;

    wire [63:0] os_cost;
    wire [63:0] ws_cost;
    wire [63:0] is_cost;

    wire [63:0] estimated_cost;

    wire [31:0] total_cycles;

    wire [31:0] a_load_cycles;
    wire [31:0] b_load_cycles;

    wire [63:0] a_reads;
    wire [63:0] b_reads;

    wire [63:0] c_reads;
    wire [63:0] c_writes;

    wire [63:0] actual_traffic;

    integer signed A_ref [0:MAX_M*MAX_K-1];

    integer signed B_ref [0:MAX_K*MAX_N-1];

    integer i;
    integer j;
    integer k;

    integer test_id;
    integer mode;

    integer errors;

    integer os_selected;
    integer ws_selected;
    integer is_selected;

    // ------------------------------------------------
    // DUT
    // ------------------------------------------------

    adaptive_gemm #(

        .MAX_M(MAX_M),
        .MAX_K(MAX_K),
        .MAX_N(MAX_N),

        .TILE(TILE)

    ) dut (

        .clk(clk),
        .rst(rst),
        .start(start),

        .m_dim(m_dim),
        .k_dim(k_dim),
        .n_dim(n_dim),

        .requested_mode(requested_mode),

        .A(A),
        .B(B),
        .C(C),

        .ready(ready),
        .busy(busy),
        .done(done),

        .selected_mode(selected_mode),

        .os_cost(os_cost),
        .ws_cost(ws_cost),
        .is_cost(is_cost),

        .estimated_cost(estimated_cost),

        .total_cycles(total_cycles),

        .a_load_cycles(a_load_cycles),
        .b_load_cycles(b_load_cycles),

        .a_reads(a_reads),
        .b_reads(b_reads),

        .c_reads(c_reads),
        .c_writes(c_writes),

        .actual_traffic(actual_traffic)

    );

    initial clk = 0;

    always #5 clk = ~clk;

    // ------------------------------------------------
    // Print dataflow name
    // ------------------------------------------------

    function automatic [15:0] mode_name;

        input [1:0] value;

        begin

            case (value)

                0: mode_name = "OS";

                1: mode_name = "WS";

                2: mode_name = "IS";

                default: mode_name = "AU";

            endcase

        end

    endfunction

    // ------------------------------------------------
    // Execute one scheduling mode
    // ------------------------------------------------

    task automatic run_mode;

        input integer requested;

        integer mt;
        integer kt;
        integer nt;

        integer r;
        integer col;
        integer kk;

        integer expected_mode;

        integer timeout;

        integer expected_a_cycles;
        integer expected_b_cycles;
        integer expected_cycles;

        reg [63:0] expected_a;
        reg [63:0] expected_b;
        reg [63:0] expected_cr;
        reg [63:0] expected_cw;

        reg [63:0] cost_os;
        reg [63:0] cost_ws;
        reg [63:0] cost_is;

        reg [63:0] expected_traffic;

        reg signed [63:0] golden;
        reg signed [63:0] actual;

        begin

            @(negedge clk);

            while (ready !== 1'b1)

                @(negedge clk);

            requested_mode = requested;

            mt = (m_dim+TILE-1)/TILE;

            kt = (k_dim+TILE-1)/TILE;

            nt = (n_dim+TILE-1)/TILE;

            // ----------------------------------------
            // Independent traffic estimates
            // ----------------------------------------

            cost_os =

                64'd1*m_dim*k_dim*nt

                + 64'd1*k_dim*n_dim*mt

                + 64'd8*m_dim*n_dim;

            cost_ws =

                64'd1*m_dim*k_dim*nt

                + 64'd1*k_dim*n_dim

                + 64'd8*m_dim*n_dim*(2*kt-1);

            cost_is =

                64'd1*m_dim*k_dim

                + 64'd1*k_dim*n_dim*mt

                + 64'd8*m_dim*n_dim*(2*kt-1);

            if (requested == 3) begin

                if (cost_os <= cost_ws &&
                    cost_os <= cost_is)

                    expected_mode = 0;

                else if (cost_ws <= cost_is)

                    expected_mode = 1;

                else

                    expected_mode = 2;

            end

            else

                expected_mode = requested;

            // ----------------------------------------
            // Expected actual traffic and cycles
            // ----------------------------------------

            expected_a = 64'd1*m_dim*k_dim*nt;

            expected_b = 64'd1*k_dim*n_dim*mt;

            expected_cr = 0;

            expected_cw = 64'd1*m_dim*n_dim;

            expected_a_cycles = mt*kt*nt*TILE;

            expected_b_cycles = mt*kt*nt*TILE;

            if (expected_mode == 1) begin

                expected_b = 64'd1*k_dim*n_dim;

                expected_b_cycles = nt*kt*TILE;

            end

            if (expected_mode == 2) begin

                expected_a = 64'd1*m_dim*k_dim;

                expected_a_cycles = mt*kt*TILE;

            end

            if (expected_mode != 0) begin

                expected_cr =

                    64'd1*m_dim*n_dim*(kt-1);

                expected_cw =

                    64'd1*m_dim*n_dim*kt;

            end

            expected_traffic =

                expected_a + expected_b

                + 8*(expected_cr+expected_cw);

            expected_cycles =

                expected_a_cycles

                + expected_b_cycles

                + mt*kt*nt*(3*TILE+2);

            // ----------------------------------------
            // Launch accelerator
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

                $fatal(1, "Simulation timeout");

            // ----------------------------------------
            // Verify selected mode
            // ----------------------------------------

            if (selected_mode !== expected_mode[1:0])
            begin

                errors = errors+1;

                $display("DATAFLOW SELECTION ERROR");

            end

            if (os_cost !== cost_os ||

                ws_cost !== cost_ws ||

                is_cost !== cost_is) begin

                errors = errors+1;

                $display("TRAFFIC ESTIMATION ERROR");

            end

            // ----------------------------------------
            // Verify matrix multiplication
            // ----------------------------------------

            for (r = 0; r < m_dim; r = r + 1)
            begin

                for (col = 0; col < n_dim;
                     col = col + 1) begin

                    golden = 0;

                    for (kk = 0; kk < k_dim;
                         kk = kk + 1)

                        golden = golden +

                            A_ref[r*k_dim+kk]

                            * B_ref[kk*n_dim+col];

                    actual = $signed(

                        C[(r*n_dim+col)*64 +: 64]

                    );

                    if (actual !== golden) begin

                        errors = errors+1;

                        $display(

                            "ERROR Test=%0d Mode=%0d C[%0d][%0d] Expected=%0d Got=%0d",

                            test_id,

                            expected_mode,

                            r,
                            col,

                            golden,
                            actual

                        );

                    end

                end

            end

            // ----------------------------------------
            // Verify memory traffic counters
            // ----------------------------------------

            if (a_reads !== expected_a ||

                b_reads !== expected_b ||

                c_reads !== expected_cr ||

                c_writes !== expected_cw) begin

                errors = errors+1;

                $display("MEMORY COUNTER ERROR");

            end

            if (actual_traffic !== expected_traffic ||

                estimated_cost !== expected_traffic)
            begin

                errors = errors+1;

                $display("TOTAL TRAFFIC ERROR");

            end

            // ----------------------------------------
            // Verify cycle counters
            // ----------------------------------------

            if (a_load_cycles !== expected_a_cycles ||

                b_load_cycles !== expected_b_cycles ||

                total_cycles !== expected_cycles) begin

                errors = errors+1;

                $display(

                    "CYCLE ERROR Expected=%0d Got=%0d",

                    expected_cycles,
                    total_cycles

                );

            end

            // Count automatic selections

            if (requested == 3) begin

                case (selected_mode)

                    0: os_selected = os_selected+1;

                    1: ws_selected = ws_selected+1;

                    2: is_selected = is_selected+1;

                endcase

            end

            // Display initial directed workloads

            if (test_id < 3) begin

                $display(

                    "Request=%0d Selected=%s Traffic=%0d bytes Cycles=%0d",

                    requested,

                    mode_name(selected_mode),

                    actual_traffic,

                    total_cycles

                );

            end

        end

    endtask

    // ------------------------------------------------
    // Main verification
    // ------------------------------------------------

    initial begin

        rst = 1;
        start = 0;

        requested_mode = 3;

        m_dim = 1;
        k_dim = 1;
        n_dim = 1;

        A = 0;
        B = 0;

        errors = 0;

        os_selected = 0;
        ws_selected = 0;
        is_selected = 0;

        repeat (5) @(negedge clk);

        rst = 0;

        $display("-----------------------------------");

        $display("ADAPTIVE DATAFLOW GEMM");

        $display("-----------------------------------");

        for (test_id = 0;
             test_id < TESTS;
             test_id = test_id + 1) begin

            // ----------------------------------------
            // Directed workloads
            // ----------------------------------------

            case (test_id)

                // Favors output stationary

                0: begin

                    m_dim = MAX_M;
                    k_dim = MAX_K;
                    n_dim = MAX_N;

                end

                // Favors weight stationary

                1: begin

                    m_dim = MAX_M;

                    k_dim = (TILE < MAX_K)
                            ? TILE : MAX_K;

                    n_dim = (TILE < MAX_N)
                            ? TILE : MAX_N;

                end

                // Favors input stationary

                2: begin

                    m_dim = (TILE < MAX_M)
                            ? TILE : MAX_M;

                    k_dim = (TILE < MAX_K)
                            ? TILE : MAX_K;

                    n_dim = MAX_N;

                end

                // Random rectangular workloads

                default: begin

                    m_dim = $urandom_range(MAX_M,1);

                    k_dim = $urandom_range(MAX_K,1);

                    n_dim = $urandom_range(MAX_N,1);

                end

            endcase

            // ----------------------------------------
            // Generate signed INT8 matrices
            // ----------------------------------------

            A = 0;
            B = 0;

            for (i = 0; i < m_dim*k_dim;
                 i = i + 1) begin

                A_ref[i] =

                    $urandom_range(255,0)-128;

                A[i*8 +: 8] = A_ref[i];

            end

            for (i = 0; i < k_dim*n_dim;
                 i = i + 1) begin

                B_ref[i] =

                    $urandom_range(255,0)-128;

                B[i*8 +: 8] = B_ref[i];

            end

            if (test_id < 3) begin

                $display("-----------------------------------");

                $display(

                    "Workload M=%0d K=%0d N=%0d",

                    m_dim,
                    k_dim,
                    n_dim

                );

            end

            // Execute identical workload in:
            // OS, WS, IS and AUTO

            for (mode = 0; mode < 4;
                 mode = mode + 1)

                run_mode(mode);

            if ((test_id+1)%10 == 0)

                $display(

                    "Completed %0d / %0d workloads",

                    test_id+1,

                    TESTS

                );

        end

        $display("-----------------------------------");

        $display("AUTOMATIC SCHEDULER STATISTICS");

        $display("OS selected = %0d",os_selected);

        $display("WS selected = %0d",ws_selected);

        $display("IS selected = %0d",is_selected);

        $display("-----------------------------------");

        if (errors == 0) begin

            $display("ALL TESTS MATCHED");

            $display(

                "Total GEMM executions = %0d",

                TESTS*4

            );

            $display("ADAPTIVE DATAFLOW VERIFICATION PASSED");

        end

        else

            $fatal(1, "FAILED: %0d errors",errors);

        $finish;

    end

    initial begin

        #1000000000;

        $fatal(1, "Global watchdog timeout");

    end

endmodule