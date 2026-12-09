`timescale 1ns/1ps
module multi_dataflow_gemm #(
    parameter M = 8, K = 8, N = 8, TILE = 4,
    parameter AW_A = (M*K > 1) ? $clog2(M*K) : 1,
    parameter AW_B = (K*N > 1) ? $clog2(K*N) : 1,
    parameter AW_C = (M*N > 1) ? $clog2(M*N) : 1
)(
    input wire clk, rst, start,
    input wire [1:0] mode,
    input wire a_wr_en,
    input wire [AW_A-1:0] a_wr_addr,
    input wire [7:0] a_wr_data,
    input wire b_wr_en,
    input wire [AW_B-1:0] b_wr_addr,
    input wire [7:0] b_wr_data,
    input wire c_rd_en,
    input wire [AW_C-1:0] c_rd_addr,
    output wire [31:0] c_rd_data,
    output wire ready, busy, done,
    output reg [31:0] total_cycles, a_reads, b_reads, c_writes,
    output reg [31:0] load_cycles, compute_cycles, store_cycles,
    output reg [31:0] overlap_cycles, compute_stall_cycles
);
    localparam MT = (M+TILE-1)/TILE;
    localparam KT = (K+TILE-1)/TILE;
    localparam NT = (N+TILE-1)/TILE;
    localparam IDLE=4'd0, INIT_OUTPUT=4'd1, WAIT_BUFFER=4'd2,
               START_TILE=4'd3, WAIT_TILE=4'd4, ACCUMULATE=4'd5,
               STORE_TILE=4'd6, NEXT_OUTPUT=4'd7, DONE=4'd8;
    reg [3:0] state;
    reg [1:0] active_mode;
    integer ti, tj, compute_k, load_k, pos;
    integer i, j, lane;

    // Ping-pong buffers and independent synchronous read pipeline.
    reg [7:0] buffer_A [0:1][0:TILE-1][0:TILE-1];
    reg [7:0] buffer_B [0:1][0:TILE-1][0:TILE-1];
    reg [1:0] buffer_ready;
    reg compute_buffer, load_buffer, loader_active, pending_valid;
    integer issue_row, capture_row;
    reg [TILE-1:0] a_mask_reg, b_mask_reg, a_mask_next, b_mask_next;
    integer a_count, b_count;
    wire issue_valid = loader_active && (issue_row < TILE);

    wire [31:0] a_row = ti*TILE + issue_row;
    wire [31:0] a_col = load_k*TILE;
    wire [31:0] b_row = load_k*TILE + issue_row;
    wire [31:0] b_col = tj*TILE;
    wire [AW_A-1:0] a_mem_addr = a_row*K + a_col;
    wire [AW_B-1:0] b_mem_addr = b_row*N + b_col;
    wire a_mem_rd_en = issue_valid && (a_row < M) && (a_col < K);
    wire b_mem_rd_en = issue_valid && (b_row < K) && (b_col < N);

    wire [31:0] row_idx = pos/TILE;
    wire [31:0] col_idx = pos%TILE;
    wire [31:0] c_row = ti*TILE+row_idx;
    wire [31:0] c_col = tj*TILE+col_idx;
    wire [AW_C-1:0] c_mem_addr = c_row*N+c_col;
    wire c_mem_wr_en = (state == STORE_TILE) && (c_row < M) && (c_col < N);

    wire [7:0] a_mem_data [0:TILE-1];
    wire [7:0] b_mem_data [0:TILE-1];
    wire [TILE-1:0] a_mem_valid, b_mem_valid;
    wire [7:0] tile_A [0:TILE-1][0:TILE-1];
    wire [7:0] tile_B [0:TILE-1][0:TILE-1];
    wire [31:0] tile_C [0:TILE-1][0:TILE-1];
    reg [31:0] partial_sum [0:TILE-1][0:TILE-1];
    wire tile_start = (state == START_TILE);
    wire tile_busy, tile_done;
    wire [31:0] tile_compute_cycles;
    wire compute_active = (state == START_TILE) || (state == WAIT_TILE);
    assign ready = (state == IDLE);
    assign busy = (state != IDLE) && (state != DONE);
    assign done = (state == DONE);

    genvar r, c;
    generate
        for (r=0; r<TILE; r=r+1) begin : GEN_ROWS
            for (c=0; c<TILE; c=c+1) begin : GEN_COLS
                assign tile_A[r][c] = compute_buffer ? buffer_A[1][r][c] : buffer_A[0][r][c];
                assign tile_B[r][c] = compute_buffer ? buffer_B[1][r][c] : buffer_B[0][r][c];
            end
        end
    endgenerate

    banked_scratchpad #(.DATA_WIDTH(8), .DEPTH(M*K), .BANKS(TILE)) mem_A (
        .clk(clk), .wr_en(a_wr_en && ready && !rst && !start),
        .wr_addr(a_wr_addr), .wr_data(a_wr_data), .rd_en(a_mem_rd_en),
        .rd_base_addr(a_mem_addr), .rd_data(a_mem_data), .rd_valid(a_mem_valid)
    );
    banked_scratchpad #(.DATA_WIDTH(8), .DEPTH(K*N), .BANKS(TILE)) mem_B (
        .clk(clk), .wr_en(b_wr_en && ready && !rst && !start),
        .wr_addr(b_wr_addr), .wr_data(b_wr_data), .rd_en(b_mem_rd_en),
        .rd_base_addr(b_mem_addr), .rd_data(b_mem_data), .rd_valid(b_mem_valid)
    );
    scratchpad #(.DATA_WIDTH(32), .DEPTH(M*N)) mem_C (
        .clk(clk), .wr_en(c_mem_wr_en && !rst), .wr_addr(c_mem_addr),
        .wr_data(partial_sum[row_idx][col_idx]),
        .rd_en(c_rd_en && ready && !rst && !start),
        .rd_addr(c_rd_addr), .rd_data(c_rd_data)
    );
    multi_dataflow_engine #(.TILE(TILE)) tile_engine (
        .clk(clk), .rst(rst), .start(tile_start), .mode(active_mode),
        .A(tile_A), .B(tile_B), .C(tile_C),
        .busy(tile_busy), .done(tile_done), .total_cycles(tile_compute_cycles)
    );

    always @(*) begin
        a_mask_next = 0; b_mask_next = 0;
        a_count = 0; b_count = 0;
        for (lane=0; lane<TILE; lane=lane+1) begin
            if (a_mem_rd_en && (a_col+lane < K)) begin
                a_mask_next[lane] = 1'b1; a_count = a_count+1;
            end
            if (b_mem_rd_en && (b_col+lane < N)) begin
                b_mask_next[lane] = 1'b1; b_count = b_count+1;
            end
        end
    end

    always @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE; active_mode <= 0;
            ti <= 0; tj <= 0; pos <= 0;
            compute_k <= 0; load_k <= 0;
            compute_buffer <= 0; load_buffer <= 0;
            buffer_ready <= 0; loader_active <= 0; pending_valid <= 0;
            issue_row <= 0; capture_row <= 0;
            a_mask_reg <= 0; b_mask_reg <= 0;
            total_cycles <= 0; a_reads <= 0; b_reads <= 0; c_writes <= 0;
            load_cycles <= 0; compute_cycles <= 0; store_cycles <= 0;
            overlap_cycles <= 0; compute_stall_cycles <= 0;
        end else begin
            if (busy) total_cycles <= total_cycles+1;
            if (loader_active) load_cycles <= load_cycles+1;
            if (compute_active) compute_cycles <= compute_cycles+1;
            if (state == STORE_TILE) store_cycles <= store_cycles+1;
            if (loader_active && compute_active) overlap_cycles <= overlap_cycles+1;
            if (state == WAIT_BUFFER && !buffer_ready[compute_buffer])
                compute_stall_cycles <= compute_stall_cycles+1;
            if (a_mem_rd_en) a_reads <= a_reads+a_count;
            if (b_mem_rd_en) b_reads <= b_reads+b_count;
            if (c_mem_wr_en) c_writes <= c_writes+1;

            // Capture a previous request while issuing the next row.
            if (loader_active) begin
                if (pending_valid) begin
                    for (j=0; j<TILE; j=j+1) begin
                        if (a_mask_reg[j] && a_mem_valid[j])
                            buffer_A[load_buffer][capture_row][j] <= a_mem_data[j];
                        else buffer_A[load_buffer][capture_row][j] <= 0;
                        if (b_mask_reg[j] && b_mem_valid[j])
                            buffer_B[load_buffer][capture_row][j] <= b_mem_data[j];
                        else buffer_B[load_buffer][capture_row][j] <= 0;
                    end
                end
                if (issue_valid) begin
                    capture_row <= issue_row;
                    a_mask_reg <= a_mask_next; b_mask_reg <= b_mask_next;
                    pending_valid <= 1;
                    issue_row <= issue_row+1;
                end else begin
                    pending_valid <= 0;
                    if (pending_valid) begin
                        buffer_ready[load_buffer] <= 1;
                        loader_active <= 0; issue_row <= 0;
                    end
                end
            end

            case (state)
                IDLE: if (start) begin
                    active_mode <= (mode == 2'b11) ? 2'b00 : mode;
                    ti <= 0; tj <= 0; pos <= 0;
                    compute_k <= 0; load_k <= 0;
                    compute_buffer <= 0; load_buffer <= 0;
                    buffer_ready <= 0; loader_active <= 0; pending_valid <= 0;
                    issue_row <= 0; capture_row <= 0;
                    total_cycles <= 0; a_reads <= 0; b_reads <= 0; c_writes <= 0;
                    load_cycles <= 0; compute_cycles <= 0; store_cycles <= 0;
                    overlap_cycles <= 0; compute_stall_cycles <= 0;
                    state <= INIT_OUTPUT;
                end
                INIT_OUTPUT: begin
                    compute_k <= 0; load_k <= 0;
                    compute_buffer <= 0; load_buffer <= 0;
                    buffer_ready <= 0;
                    issue_row <= 0; capture_row <= 0; pending_valid <= 0;
                    loader_active <= 1; state <= WAIT_BUFFER;
                end
                WAIT_BUFFER: if (buffer_ready[compute_buffer]) state <= START_TILE;
                START_TILE: begin
                    if (compute_k < KT-1) begin
                        load_k <= compute_k+1;
                        load_buffer <= !compute_buffer;
                        buffer_ready[!compute_buffer] <= 0;
                        issue_row <= 0; capture_row <= 0; pending_valid <= 0;
                        loader_active <= 1;
                    end
                    state <= WAIT_TILE;
                end
                WAIT_TILE: if (tile_done) state <= ACCUMULATE;
                ACCUMULATE: begin
                    for (i=0; i<TILE; i=i+1)
                        for (j=0; j<TILE; j=j+1)
                            if (compute_k == 0) partial_sum[i][j] <= tile_C[i][j];
                            else partial_sum[i][j] <= partial_sum[i][j]+tile_C[i][j];
                    buffer_ready[compute_buffer] <= 0;
                    if (compute_k < KT-1) begin
                        compute_k <= compute_k+1;
                        compute_buffer <= !compute_buffer;
                        state <= WAIT_BUFFER;
                    end else begin
                        pos <= 0; state <= STORE_TILE;
                    end
                end
                STORE_TILE: if (pos == TILE*TILE-1) begin
                    pos <= 0; state <= NEXT_OUTPUT;
                end else pos <= pos+1;
                NEXT_OUTPUT: begin
                    pos <= 0;
                    if (tj < NT-1) begin
                        tj <= tj+1; state <= INIT_OUTPUT;
                    end else begin
                        tj <= 0;
                        if (ti < MT-1) begin
                            ti <= ti+1; state <= INIT_OUTPUT;
                        end else state <= DONE;
                    end
                end
                DONE: state <= IDLE;
                default: state <= IDLE;
            endcase
        end
    end
endmodule
