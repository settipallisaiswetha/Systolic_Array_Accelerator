
`timescale 1ns/1ps

module banked_gemm #(
    parameter M = 8,
    parameter K = 8,
    parameter N = 8,
    parameter TILE = 4,

    parameter AW_A = (M*K > 1) ? $clog2(M*K) : 1,
    parameter AW_B = (K*N > 1) ? $clog2(K*N) : 1,
    parameter AW_C = (M*N > 1) ? $clog2(M*N) : 1
)(
    input wire clk,
    input wire rst,
    input wire start,

    // Host write interface for A
    input wire a_wr_en,
    input wire [AW_A-1:0] a_wr_addr,
    input wire [7:0] a_wr_data,

    // Host write interface for B
    input wire b_wr_en,
    input wire [AW_B-1:0] b_wr_addr,
    input wire [7:0] b_wr_data,

    // Host read interface for C
    input wire c_rd_en,
    input wire [AW_C-1:0] c_rd_addr,
    output wire [31:0] c_rd_data,

    output wire busy,
    output wire done,
    output wire ready,

    // Performance counters
    output reg [31:0] total_cycles,
    output reg [31:0] a_reads,
    output reg [31:0] b_reads,
    output reg [31:0] c_writes
);

    // Number of tiles

    localparam MT = (M + TILE - 1) / TILE;
    localparam KT = (K + TILE - 1) / TILE;
    localparam NT = (N + TILE - 1) / TILE;

    // FSM states

    localparam IDLE         = 4'd0;
    localparam LOAD_REQ     = 4'd1;
    localparam LOAD_CAPTURE = 4'd2;
    localparam START_TILE   = 4'd3;
    localparam WAIT_TILE    = 4'd4;
    localparam ACCUMULATE   = 4'd5;
    localparam NEXT_K       = 4'd6;
    localparam STORE_TILE   = 4'd7;
    localparam NEXT_OUTPUT  = 4'd8;
    localparam DONE         = 4'd9;

    reg [3:0] state;

    // Tile indices

    integer ti, tj, tk;
    integer pos;
    integer i, j;

    integer lane;
    integer a_count;
    integer b_count;

    // Current position within tile

    wire [31:0] row_idx = pos / TILE;
    wire [31:0] col_idx = pos % TILE;

    // Global matrix coordinates

    wire [31:0] a_row = ti*TILE + row_idx;
    wire [31:0] a_col = tk*TILE + col_idx;

    wire [31:0] b_row = tk*TILE + row_idx;
    wire [31:0] b_col = tj*TILE + col_idx;

    wire [31:0] c_row = ti*TILE + row_idx;
    wire [31:0] c_col = tj*TILE + col_idx;

    // Boundary checks

    wire a_valid = (a_row < M) &&
                   (a_col < K);

    wire b_valid = (b_row < K) &&
                   (b_col < N);

    wire c_valid = (c_row < M) &&
                   (c_col < N);

    // Memory address generation

    wire [AW_A-1:0] a_mem_addr =
        a_row*K + a_col;

    wire [AW_B-1:0] b_mem_addr =
        b_row*N + b_col;

    wire [AW_C-1:0] c_mem_addr =
        c_row*N + c_col;

    // Banked memory outputs

    wire [7:0] a_mem_data [0:TILE-1];
    wire [7:0] b_mem_data [0:TILE-1];

    wire [TILE-1:0] a_mem_valid;
    wire [TILE-1:0] b_mem_valid;

    // Memory control signals

    wire a_mem_rd_en =
        (state == LOAD_REQ) && a_valid;

    wire b_mem_rd_en =
        (state == LOAD_REQ) && b_valid;

    wire c_mem_wr_en =
        (state == STORE_TILE) && c_valid;

    // Local tile buffers

    reg [7:0] tile_A [0:TILE-1][0:TILE-1];
    reg [7:0] tile_B [0:TILE-1][0:TILE-1];

    wire [31:0] tile_C [0:TILE-1][0:TILE-1];

    // Partial-sum buffer

    reg [31:0] partial_sum
        [0:TILE-1][0:TILE-1];

    // GEMM engine control

    wire tile_start = (state == START_TILE);
    wire tile_busy;
    wire tile_done;

    assign ready = (state == IDLE);

    assign busy = (state != IDLE) &&
                  (state != DONE);

    assign done = (state == DONE);

    // =====================================
    // Banked scratchpad A
    // =====================================

    banked_scratchpad #(
        .DATA_WIDTH(8),
        .DEPTH(M*K),
        .BANKS(TILE)
    ) mem_A (
        .clk(clk),

        .wr_en(a_wr_en && ready && !rst && !start),
        .wr_addr(a_wr_addr),
        .wr_data(a_wr_data),

        .rd_en(a_mem_rd_en),
        .rd_base_addr(a_mem_addr),

        .rd_data(a_mem_data),
        .rd_valid(a_mem_valid)
    );

    // =====================================
    // Banked scratchpad B
    // =====================================

    banked_scratchpad #(
        .DATA_WIDTH(8),
        .DEPTH(K*N),
        .BANKS(TILE)
    ) mem_B (
        .clk(clk),

        .wr_en(b_wr_en && ready && !rst && !start),
        .wr_addr(b_wr_addr),
        .wr_data(b_wr_data),

        .rd_en(b_mem_rd_en),
        .rd_base_addr(b_mem_addr),

        .rd_data(b_mem_data),
        .rd_valid(b_mem_valid)
    );

    // =====================================
    // Output scratchpad C
    // =====================================

    scratchpad #(
        .DATA_WIDTH(32),
        .DEPTH(M*N)
    ) mem_C (
        .clk(clk),

        .wr_en(c_mem_wr_en),
        .wr_addr(c_mem_addr),
        .wr_data(partial_sum[row_idx][col_idx]),

        .rd_en(c_rd_en && ready && !rst && !start),
        .rd_addr(c_rd_addr),
        .rd_data(c_rd_data)
    );

    // =====================================
    // Physical GEMM engine
    // =====================================

    gemm_controller #(
        .M(TILE),
        .K(TILE),
        .N(TILE)
    ) tile_engine (
        .clk(clk),
        .rst(rst),
        .start(tile_start),

        .A(tile_A),
        .B(tile_B),
        .C(tile_C),

        .busy(tile_busy),
        .done(tile_done)
    );

    // =====================================
    // Useful memory operand counting
    // =====================================

    always @(*) begin

        a_count = 0;
        b_count = 0;

        for (lane = 0; lane < TILE; lane = lane+1)
        begin

            if (a_mem_rd_en &&
                (a_col+lane < K))

                a_count = a_count + 1;

            if (b_mem_rd_en &&
                (b_col+lane < N))

                b_count = b_count + 1;

        end

    end

    // =====================================
    // Main FSM controller
    // =====================================

    always @(posedge clk or posedge rst) begin

        if (rst) begin

            state <= IDLE;

            ti <= 0;
            tj <= 0;
            tk <= 0;
            pos <= 0;

            total_cycles <= 0;
            a_reads <= 0;
            b_reads <= 0;
            c_writes <= 0;

        end

        else begin

            // Performance counters

            if (busy)
                total_cycles <= total_cycles + 1;

            if (a_mem_rd_en)
                a_reads <= a_reads + a_count;

            if (b_mem_rd_en)
                b_reads <= b_reads + b_count;

            if (c_mem_wr_en)
                c_writes <= c_writes + 1;

            case (state)

                // =========================
                // IDLE
                // =========================

                IDLE: begin

                    if (start) begin

                        ti <= 0;
                        tj <= 0;
                        tk <= 0;
                        pos <= 0;

                        total_cycles <= 0;
                        a_reads <= 0;
                        b_reads <= 0;
                        c_writes <= 0;

                        state <= LOAD_REQ;

                    end

                end

                // =========================
                // Request parallel read
                // =========================

                LOAD_REQ: begin

                    state <= LOAD_CAPTURE;

                end

                // =========================
                // Capture complete tile row
                // =========================

                LOAD_CAPTURE: begin

                    for (j = 0; j < TILE; j = j+1)
                    begin

                        // Matrix A

                        if (a_valid &&
                            a_mem_valid[j] &&
                            (a_col+j < K))

                            tile_A[row_idx][j] <=
                                a_mem_data[j];

                        else

                            tile_A[row_idx][j] <= 8'd0;

                        // Matrix B

                        if (b_valid &&
                            b_mem_valid[j] &&
                            (b_col+j < N))

                            tile_B[row_idx][j] <=
                                b_mem_data[j];

                        else

                            tile_B[row_idx][j] <= 8'd0;

                    end

                    // Move to next tile row

                    if (row_idx == TILE-1) begin

                        pos <= 0;
                        state <= START_TILE;

                    end

                    else begin

                        pos <= pos + TILE;
                        state <= LOAD_REQ;

                    end

                end

                // =========================
                // Start GEMM computation
                // =========================

                START_TILE: begin

                    state <= WAIT_TILE;

                end

                // =========================
                // Wait for tile completion
                // =========================

                WAIT_TILE: begin

                    if (tile_done)
                        state <= ACCUMULATE;

                end

                // =========================
                // Partial-sum accumulation
                // =========================

                ACCUMULATE: begin

                    for (i = 0; i < TILE; i = i+1)
                        for (j = 0; j < TILE; j = j+1)
                        begin

                            if (tk == 0)

                                partial_sum[i][j] <=
                                    tile_C[i][j];

                            else

                                partial_sum[i][j] <=
                                    partial_sum[i][j]
                                    + tile_C[i][j];

                        end

                    state <= NEXT_K;

                end

                // =========================
                // Select next K tile
                // =========================

                NEXT_K: begin

                    pos <= 0;

                    if (tk < KT-1) begin

                        tk <= tk + 1;
                        state <= LOAD_REQ;

                    end

                    else begin

                        state <= STORE_TILE;

                    end

                end

                // =========================
                // Store completed output
                // =========================

                STORE_TILE: begin

                    if (pos == TILE*TILE-1) begin

                        pos <= 0;
                        state <= NEXT_OUTPUT;

                    end

                    else

                        pos <= pos + 1;

                end

                // =========================
                // Select next output tile
                // =========================

                NEXT_OUTPUT: begin

                    tk <= 0;
                    pos <= 0;

                    if (tj < NT-1) begin

                        tj <= tj + 1;
                        state <= LOAD_REQ;

                    end

                    else begin

                        tj <= 0;

                        if (ti < MT-1) begin

                            ti <= ti + 1;
                            state <= LOAD_REQ;

                        end

                        else

                            state <= DONE;

                    end

                end

                // =========================
                // Computation complete
                // =========================

                DONE: begin

                    state <= IDLE;

                end

                default: state <= IDLE;

            endcase

        end

    end

endmodule
