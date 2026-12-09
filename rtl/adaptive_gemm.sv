`timescale 1ns/1ps

module adaptive_gemm #(

    parameter MAX_M = 12,
    parameter MAX_K = 12,
    parameter MAX_N = 12,

    parameter TILE = 4

)(
    input wire clk,
    input wire rst,
    input wire start,

    // Runtime matrix dimensions

    input wire [31:0] m_dim,
    input wire [31:0] k_dim,
    input wire [31:0] n_dim,

    input wire [1:0] requested_mode,

    // Signed INT8 matrices

    input wire [MAX_M*MAX_K*8-1:0] A,

    input wire [MAX_K*MAX_N*8-1:0] B,

    output reg [MAX_M*MAX_N*64-1:0] C,

    output wire ready,
    output wire busy,
    output reg done,

    output reg [1:0] selected_mode,

    output wire [63:0] os_cost,
    output wire [63:0] ws_cost,
    output wire [63:0] is_cost,

    output wire [63:0] estimated_cost,

    // Performance counters

    output reg [31:0] total_cycles,

    output reg [31:0] a_load_cycles,
    output reg [31:0] b_load_cycles,

    output reg [63:0] a_reads,
    output reg [63:0] b_reads,

    output reg [63:0] c_reads,
    output reg [63:0] c_writes,

    output wire [63:0] actual_traffic

);

    localparam OS = 2'b00;
    localparam WS = 2'b01;
    localparam IS = 2'b10;

    localparam IDLE   = 3'd0;
    localparam PREP   = 3'd1;
    localparam LOAD_A = 3'd2;
    localparam LOAD_B = 3'd3;
    localparam LAUNCH = 3'd4;
    localparam WAIT_C = 3'd5;
    localparam COMMIT = 3'd6;

    reg [2:0] state;

    integer m_q;
    integer k_q;
    integer n_q;

    integer mt;
    integer kt;
    integer nt;

    integer tm;
    integer tk;
    integer tn;

    integer load_index;

    integer i;
    integer j;

    reg [63:0] result_value;

    // ------------------------------------------------
    // Scheduler
    // ------------------------------------------------

    wire [1:0] scheduler_mode;

    dataflow_scheduler #(
        .TILE(TILE)
    ) scheduler_inst (

        .M(m_dim),
        .K(k_dim),
        .N(n_dim),

        .requested_mode(requested_mode),

        .selected_mode(scheduler_mode),

        .os_cost(os_cost),
        .ws_cost(ws_cost),
        .is_cost(is_cost),

        .selected_cost(estimated_cost)

    );

    assign ready = (state == IDLE);

    assign busy = (state != IDLE);

    assign actual_traffic =

        a_reads + b_reads +

        8*(c_reads+c_writes);

    // ------------------------------------------------
    // Valid tile dimensions
    // ------------------------------------------------

    wire [31:0] valid_m;
    wire [31:0] valid_k;
    wire [31:0] valid_n;

    assign valid_m =

        (m_q-tm*TILE < TILE)

        ? m_q-tm*TILE : TILE;

    assign valid_k =

        (k_q-tk*TILE < TILE)

        ? k_q-tk*TILE : TILE;

    assign valid_n =

        (n_q-tn*TILE < TILE)

        ? n_q-tn*TILE : TILE;

    // ------------------------------------------------
    // Operand tile reuse
    // ------------------------------------------------

    wire reuse_a;
    wire reuse_b;

    assign reuse_a =

        (selected_mode == IS) && (tn != 0);

    assign reuse_b =

        (selected_mode == WS) && (tm != 0);

    // ------------------------------------------------
    // Tile buffers
    // ------------------------------------------------

    reg [TILE*TILE*16-1:0] A_tile;

    reg [TILE*TILE*16-1:0] B_tile;

    reg [TILE*TILE*64-1:0] partial_tile;

    wire [TILE*TILE*64-1:0] C_tile;

    wire engine_start;
    wire engine_done;

    assign engine_start = (state == LAUNCH);

    // Sign extension of INT8 operands

    function automatic [15:0] read_a;

        input integer index;

        reg signed [7:0] value;

        begin

            value = A[index*8 +: 8];

            read_a = {{8{value[7]}},value};

        end

    endfunction

    function automatic [15:0] read_b;

        input integer index;

        reg signed [7:0] value;

        begin

            value = B[index*8 +: 8];

            read_b = {{8{value[7]}},value};

        end

    endfunction

    // ------------------------------------------------
    // Existing systolic computation engine
    // ------------------------------------------------

    mixed_precision_array #(

        .M(TILE),
        .K(TILE),
        .N(TILE)

    ) engine (

        .clk(clk),
        .rst(rst),

        .start(engine_start),

        // One sign-extended INT8 operand
        // per 16-bit word

        .precision(2'b10),

        .A(A_tile),
        .B(B_tile),

        .C(C_tile),

        .ready(),
        .busy(),

        .done(engine_done),

        .total_cycles(),
        .packed_groups()

    );

    // ------------------------------------------------
    // Adaptive GEMM controller
    // ------------------------------------------------

    always @(posedge clk) begin

        if (rst) begin

            state <= IDLE;

            done <= 0;

            selected_mode <= OS;

            m_q <= 0;
            k_q <= 0;
            n_q <= 0;

            mt <= 0;
            kt <= 0;
            nt <= 0;

            tm <= 0;
            tk <= 0;
            tn <= 0;

            load_index <= 0;

            A_tile <= 0;
            B_tile <= 0;
            partial_tile <= 0;

            C <= 0;

            total_cycles <= 0;

            a_load_cycles <= 0;
            b_load_cycles <= 0;

            a_reads <= 0;
            b_reads <= 0;

            c_reads <= 0;
            c_writes <= 0;

        end

        else begin

            done <= 0;

            if (state != IDLE)

                total_cycles <= total_cycles + 1;

            case (state)

                // ------------------------------------
                // Accept new workload
                // ------------------------------------

                IDLE: begin

                    if (start &&

                        m_dim > 0 &&
                        k_dim > 0 &&
                        n_dim > 0 &&

                        m_dim <= MAX_M &&
                        k_dim <= MAX_K &&
                        n_dim <= MAX_N) begin

                        selected_mode <= scheduler_mode;

                        m_q <= m_dim;
                        k_q <= k_dim;
                        n_q <= n_dim;

                        mt <= (m_dim+TILE-1)/TILE;

                        kt <= (k_dim+TILE-1)/TILE;

                        nt <= (n_dim+TILE-1)/TILE;

                        tm <= 0;
                        tk <= 0;
                        tn <= 0;

                        load_index <= 0;

                        C <= 0;

                        partial_tile <= 0;

                        total_cycles <= 0;

                        a_load_cycles <= 0;
                        b_load_cycles <= 0;

                        a_reads <= 0;
                        b_reads <= 0;

                        c_reads <= 0;
                        c_writes <= 0;

                        state <= PREP;

                    end

                end

                // ------------------------------------
                // Determine required tile loads
                // ------------------------------------

                PREP: begin

                    load_index <= 0;

                    if (!reuse_a)

                        state <= LOAD_A;

                    else if (!reuse_b)

                        state <= LOAD_B;

                    else

                        state <= LAUNCH;

                end

                // ------------------------------------
                // Load activation tile
                // ------------------------------------

                LOAD_A: begin

                    a_load_cycles <= a_load_cycles + 1;

                    for (i = 0; i < TILE; i = i + 1)
                    begin

                        if (i < valid_m &&
                            load_index < valid_k)

                            A_tile[
                                (i*TILE+load_index)*16
                                +: 16
                            ] <= read_a(

                                (tm*TILE+i)*k_q

                                + tk*TILE+load_index

                            );

                        else

                            A_tile[
                                (i*TILE+load_index)*16
                                +: 16
                            ] <= 0;

                    end

                    if (load_index < valid_k)

                        a_reads <= a_reads + valid_m;

                    if (load_index == TILE-1) begin

                        load_index <= 0;

                        if (!reuse_b)

                            state <= LOAD_B;

                        else

                            state <= LAUNCH;

                    end

                    else

                        load_index <= load_index + 1;

                end

                // ------------------------------------
                // Load weight tile
                // ------------------------------------

                LOAD_B: begin

                    b_load_cycles <= b_load_cycles + 1;

                    for (j = 0; j < TILE; j = j + 1)
                    begin

                        if (j < valid_n &&
                            load_index < valid_k)

                            B_tile[
                                (load_index*TILE+j)*16
                                +: 16
                            ] <= read_b(

                                (tk*TILE+load_index)*n_q

                                + tn*TILE+j

                            );

                        else

                            B_tile[
                                (load_index*TILE+j)*16
                                +: 16
                            ] <= 0;

                    end

                    if (load_index < valid_k)

                        b_reads <= b_reads + valid_n;

                    if (load_index == TILE-1) begin

                        load_index <= 0;

                        state <= LAUNCH;

                    end

                    else

                        load_index <= load_index + 1;

                end

                // ------------------------------------
                // Execute systolic tile GEMM
                // ------------------------------------

                LAUNCH: begin

                    state <= WAIT_C;

                end

                WAIT_C: begin

                    if (engine_done)

                        state <= COMMIT;

                end

                // ------------------------------------
                // Accumulate and store partial sums
                // ------------------------------------

                COMMIT: begin

                    for (i = 0; i < TILE; i = i + 1)
                    begin

                        for (j = 0; j < TILE; j = j + 1)
                        begin

                            if (i < valid_m &&
                                j < valid_n) begin

                                result_value =

                                    C_tile[
                                        (i*TILE+j)*64
                                        +: 64
                                    ];

                                if (tk != 0) begin

                                    if (selected_mode == OS)

                                        result_value =

                                            result_value +

                                            partial_tile[
                                                (i*TILE+j)*64
                                                +: 64
                                            ];

                                    else

                                        result_value =

                                            result_value +

                                            C[
                                                (
                                                    (tm*TILE+i)*n_q

                                                    + tn*TILE+j

                                                )*64 +: 64
                                            ];

                                end

                                if (selected_mode == OS &&
                                    tk != kt-1)

                                    partial_tile[
                                        (i*TILE+j)*64
                                        +: 64
                                    ] <= result_value;

                                else

                                    C[
                                        (
                                            (tm*TILE+i)*n_q

                                            + tn*TILE+j

                                        )*64 +: 64
                                    ] <= result_value;

                            end

                        end

                    end

                    // -------------------------------
                    // Memory traffic accounting
                    // -------------------------------

                    if (selected_mode == OS) begin

                        if (tk == kt-1)

                            c_writes <=

                                c_writes + valid_m*valid_n;

                    end

                    else begin

                        if (tk != 0)

                            c_reads <=

                                c_reads + valid_m*valid_n;

                        c_writes <=

                            c_writes + valid_m*valid_n;

                    end

                    // -------------------------------
                    // Schedule next tile
                    // -------------------------------

                    state <= PREP;

                    case (selected_mode)

                        // OS: M -> N -> K

                        OS: begin

                            if (tk < kt-1)

                                tk <= tk+1;

                            else begin

                                tk <= 0;

                                if (tn < nt-1)

                                    tn <= tn+1;

                                else begin

                                    tn <= 0;

                                    if (tm < mt-1)

                                        tm <= tm+1;

                                    else begin

                                        state <= IDLE;

                                        done <= 1;

                                    end

                                end

                            end

                        end

                        // WS: N -> K -> M

                        WS: begin

                            if (tm < mt-1)

                                tm <= tm+1;

                            else begin

                                tm <= 0;

                                if (tk < kt-1)

                                    tk <= tk+1;

                                else begin

                                    tk <= 0;

                                    if (tn < nt-1)

                                        tn <= tn+1;

                                    else begin

                                        state <= IDLE;

                                        done <= 1;

                                    end

                                end

                            end

                        end

                        // IS: M -> K -> N

                        IS: begin

                            if (tn < nt-1)

                                tn <= tn+1;

                            else begin

                                tn <= 0;

                                if (tk < kt-1)

                                    tk <= tk+1;

                                else begin

                                    tk <= 0;

                                    if (tm < mt-1)

                                        tm <= tm+1;

                                    else begin

                                        state <= IDLE;

                                        done <= 1;

                                    end

                                end

                            end

                        end

                        default:
                            state <= IDLE;

                    endcase

                end

                default:
                    state <= IDLE;

            endcase

        end

    end

endmodule