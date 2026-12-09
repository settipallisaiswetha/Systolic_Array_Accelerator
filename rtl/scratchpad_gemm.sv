`timescale 1ns/1ps

module scratchpad_gemm #(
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

    integer ti, tj, tk;
    integer pos;
    integer i, j;

    // Current position within a tile
    wire [31:0] row_idx = pos / TILE;
    wire [31:0] col_idx = pos % TILE;

    // Global matrix coordinates
    wire [31:0] a_row = ti*TILE + row_idx;
    wire [31:0] a_col = tk*TILE + col_idx;

    wire [31:0] b_row = tk*TILE + row_idx;
    wire [31:0] b_col = tj*TILE + col_idx;

    wire [31:0] c_row = ti*TILE + row_idx;
    wire [31:0] c_col = tj*TILE + col_idx;

    // Boundary checks for zero padding
    wire a_valid = (a_row < M) &&
                   (a_col < K);

    wire b_valid = (b_row < K) &&
                   (b_col < N);

    wire c_valid = (c_row < M) &&
                   (c_col < N);

    // Generated memory addresses
    wire [AW_A-1:0] a_mem_addr =
        a_row*K + a_col;

    wire [AW_B-1:0] b_mem_addr =
        b_row*N + b_col;

    wire [AW_C-1:0] c_mem_addr =
        c_row*N + c_col;

    wire [7:0] a_mem_data;
    wire [7:0] b_mem_data;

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

    // Accumulated output tile
    reg [31:0] partial_sum [0:TILE-1][0:TILE-1];

    wire tile_start = (state == START_TILE);
    wire tile_busy;
    wire tile_done;

    assign ready = (state == IDLE);

    assign busy = (state != IDLE) &&
                  (state != DONE);

    assign done = (state == DONE);

    // Scratchpad A
    scratchpad #(
        .DATA_WIDTH(8),
        .DEPTH(M*K)
    ) mem_A (
        .clk(clk),
        .wr_en(a_wr_en && ready && !rst && !start),
        .wr_addr(a_wr_addr),
        .wr_data(a_wr_data),
        .rd_en(a_mem_rd_en),
        .rd_addr(a_mem_addr),
        .rd_data(a_mem_data)
    );

    // Scratchpad B
    scratchpad #(
        .DATA_WIDTH(8),
        .DEPTH(K*N)
    ) mem_B (
        .clk(clk),
        .wr_en(b_wr_en && ready && !rst && !start),
        .wr_addr(b_wr_addr),
        .wr_data(b_wr_data),
        .rd_en(b_mem_rd_en),
        .rd_addr(b_mem_addr),
        .rd_data(b_mem_data)
    );

    // Scratchpad C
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

    // Existing GEMM computation engine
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

    // Main controller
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
                a_reads <= a_reads + 1;

            if (b_mem_rd_en)
                b_reads <= b_reads + 1;

            if (c_mem_wr_en)
                c_writes <= c_writes + 1;

            case (state)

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

                // Request synchronous memory read
                LOAD_REQ: begin

                    state <= LOAD_CAPTURE;

                end

                // Capture data after memory read
                LOAD_CAPTURE: begin

                    tile_A[row_idx][col_idx] <=
                        a_valid ? a_mem_data : 8'd0;

                    tile_B[row_idx][col_idx] <=
                        b_valid ? b_mem_data : 8'd0;

                    if (pos == TILE*TILE-1) begin

                        pos <= 0;
                        state <= START_TILE;

                    end

                    else begin

                        pos <= pos + 1;
                        state <= LOAD_REQ;

                    end

                end

                START_TILE: begin

                    state <= WAIT_TILE;

                end

                WAIT_TILE: begin

                    if (tile_done)
                        state <= ACCUMULATE;

                end

                ACCUMULATE: begin

                    for (i = 0; i < TILE; i = i+1)
                        for (j = 0; j < TILE; j = j+1) begin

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

                // Write one output element per cycle
                STORE_TILE: begin

                    if (pos == TILE*TILE-1) begin

                        pos <= 0;
                        state <= NEXT_OUTPUT;

                    end

                    else
                        pos <= pos + 1;

                end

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

                DONE: begin

                    state <= IDLE;

                end

                default: state <= IDLE;

            endcase

        end
    end

endmodule