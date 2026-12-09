`timescale 1ns/1ps

module double_buffered_gemm #(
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

    input wire a_wr_en,
    input wire [AW_A-1:0] a_wr_addr,
    input wire [7:0] a_wr_data,

    input wire b_wr_en,
    input wire [AW_B-1:0] b_wr_addr,
    input wire [7:0] b_wr_data,

    input wire c_rd_en,
    input wire [AW_C-1:0] c_rd_addr,
    output wire [31:0] c_rd_data,

    output wire ready,
    output wire busy,
    output wire done,

    output reg [31:0] total_cycles,
    output reg [31:0] a_reads,
    output reg [31:0] b_reads,
    output reg [31:0] c_writes,

    output reg [31:0] load_cycles,
    output reg [31:0] compute_cycles,
    output reg [31:0] store_cycles,
    output reg [31:0] overlap_cycles,
    output reg [31:0] compute_stall_cycles
);

    localparam MT = (M+TILE-1)/TILE;
    localparam KT = (K+TILE-1)/TILE;
    localparam NT = (N+TILE-1)/TILE;

    // Main controller states

    localparam IDLE        = 4'd0;
    localparam INIT_OUTPUT = 4'd1;
    localparam WAIT_BUFFER = 4'd2;
    localparam START_TILE  = 4'd3;
    localparam WAIT_TILE   = 4'd4;
    localparam ACCUMULATE  = 4'd5;
    localparam STORE_TILE  = 4'd6;
    localparam NEXT_OUTPUT = 4'd7;
    localparam DONE        = 4'd8;

    reg [3:0] state;

    // Output tile indices

    integer ti, tj;
    integer compute_k;
    integer load_k;
    integer pos;

    integer i, j, lane;

    // =====================================
    // Ping-pong operand buffers
    // =====================================

    reg [7:0] buffer_A
        [0:1][0:TILE-1][0:TILE-1];

    reg [7:0] buffer_B
        [0:1][0:TILE-1][0:TILE-1];

    reg [1:0] buffer_ready;

    reg compute_buffer;
    reg load_buffer;

    // =====================================
    // Independent memory loader
    // =====================================

    reg loader_active;

    integer issue_row;
    integer capture_row;

    reg pending_valid;

    reg [TILE-1:0] a_mask_reg;
    reg [TILE-1:0] b_mask_reg;

    reg [TILE-1:0] a_mask_next;
    reg [TILE-1:0] b_mask_next;

    integer a_count;
    integer b_count;

    wire issue_valid =
        loader_active && (issue_row < TILE);

    // =====================================
    // Memory address generation
    // =====================================

    wire [31:0] a_row =
        ti*TILE + issue_row;

    wire [31:0] a_col =
        load_k*TILE;

    wire [31:0] b_row =
        load_k*TILE + issue_row;

    wire [31:0] b_col =
        tj*TILE;

    wire a_valid =
        (a_row < M) && (a_col < K);

    wire b_valid =
        (b_row < K) && (b_col < N);

    wire [AW_A-1:0] a_mem_addr =
        a_row*K + a_col;

    wire [AW_B-1:0] b_mem_addr =
        b_row*N + b_col;

    wire a_mem_rd_en =
        issue_valid && a_valid;

    wire b_mem_rd_en =
        issue_valid && b_valid;

    // =====================================
    // Output memory address generation
    // =====================================

    wire [31:0] row_idx = pos/TILE;
    wire [31:0] col_idx = pos%TILE;

    wire [31:0] c_row =
        ti*TILE + row_idx;

    wire [31:0] c_col =
        tj*TILE + col_idx;

    wire c_valid =
        (c_row < M) && (c_col < N);

    wire [AW_C-1:0] c_mem_addr =
        c_row*N + c_col;

    wire c_mem_wr_en =
        (state == STORE_TILE) && c_valid;

    // =====================================
    // Memory data signals
    // =====================================

    wire [7:0] a_mem_data [0:TILE-1];
    wire [7:0] b_mem_data [0:TILE-1];

    wire [TILE-1:0] a_mem_valid;
    wire [TILE-1:0] b_mem_valid;

    // =====================================
    // GEMM engine input and output
    // =====================================

    wire [7:0] tile_A
        [0:TILE-1][0:TILE-1];

    wire [7:0] tile_B
        [0:TILE-1][0:TILE-1];

    wire [31:0] tile_C
        [0:TILE-1][0:TILE-1];

    reg [31:0] partial_sum
        [0:TILE-1][0:TILE-1];

    wire tile_start = (state == START_TILE);

    wire tile_busy;
    wire tile_done;

    wire compute_active =
        (state == START_TILE) ||
        (state == WAIT_TILE);

    assign ready = (state == IDLE);

    assign busy =
        (state != IDLE) &&
        (state != DONE);

    assign done = (state == DONE);

    // Select the active compute buffer

    genvar r, c;

    generate
        for (r = 0; r < TILE; r = r+1)
        begin : GEN_ROWS

            for (c = 0; c < TILE; c = c+1)
            begin : GEN_COLS

                assign tile_A[r][c] =
                    buffer_A[compute_buffer][r][c];

                assign tile_B[r][c] =
                    buffer_B[compute_buffer][r][c];

            end

        end
    endgenerate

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
    // Physical systolic GEMM engine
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
    // Boundary masks and operand counters
    // =====================================

    always @(*) begin

        a_mask_next = 0;
        b_mask_next = 0;

        a_count = 0;
        b_count = 0;

        for (lane = 0; lane < TILE; lane = lane+1)
        begin

            if (a_mem_rd_en &&
                (a_col+lane < K)) begin

                a_mask_next[lane] = 1'b1;
                a_count = a_count + 1;

            end

            if (b_mem_rd_en &&
                (b_col+lane < N)) begin

                b_mask_next[lane] = 1'b1;
                b_count = b_count + 1;

            end

        end

    end

    // =====================================
    // Main sequential controller
    // =====================================

    always @(posedge clk or posedge rst) begin

        if (rst) begin

            state <= IDLE;

            ti <= 0;
            tj <= 0;
            pos <= 0;

            compute_k <= 0;
            load_k <= 0;

            compute_buffer <= 0;
            load_buffer <= 0;

            buffer_ready <= 0;

            loader_active <= 0;

            issue_row <= 0;
            capture_row <= 0;

            pending_valid <= 0;

            a_mask_reg <= 0;
            b_mask_reg <= 0;

            total_cycles <= 0;

            a_reads <= 0;
            b_reads <= 0;
            c_writes <= 0;

            load_cycles <= 0;
            compute_cycles <= 0;
            store_cycles <= 0;
            overlap_cycles <= 0;
            compute_stall_cycles <= 0;

        end

        else begin

            // =================================
            // Performance counters
            // =================================

            if (busy)
                total_cycles <= total_cycles + 1;

            if (loader_active)
                load_cycles <= load_cycles + 1;

            if (compute_active)
                compute_cycles <= compute_cycles + 1;

            if (state == STORE_TILE)
                store_cycles <= store_cycles + 1;

            if (loader_active && compute_active)
                overlap_cycles <= overlap_cycles + 1;

            if (state == WAIT_BUFFER &&
                !buffer_ready[compute_buffer])

                compute_stall_cycles <=
                    compute_stall_cycles + 1;

            if (a_mem_rd_en)
                a_reads <= a_reads + a_count;

            if (b_mem_rd_en)
                b_reads <= b_reads + b_count;

            if (c_mem_wr_en)
                c_writes <= c_writes + 1;

            // =================================
            // Independent pipelined loader
            // =================================

            if (loader_active) begin

                // Capture previously requested row

                if (pending_valid) begin

                    for (j = 0; j < TILE; j = j+1)
                    begin

                        if (a_mask_reg[j] &&
                            a_mem_valid[j])

                            buffer_A[load_buffer]
                                [capture_row][j]
                                <= a_mem_data[j];

                        else

                            buffer_A[load_buffer]
                                [capture_row][j]
                                <= 8'd0;

                        if (b_mask_reg[j] &&
                            b_mem_valid[j])

                            buffer_B[load_buffer]
                                [capture_row][j]
                                <= b_mem_data[j];

                        else

                            buffer_B[load_buffer]
                                [capture_row][j]
                                <= 8'd0;

                    end

                end

                // Issue next memory request

                if (issue_valid) begin

                    capture_row <= issue_row;

                    a_mask_reg <= a_mask_next;
                    b_mask_reg <= b_mask_next;

                    pending_valid <= 1;

                    issue_row <= issue_row + 1;

                end

                else begin

                    pending_valid <= 0;

                    // Final pipeline drain

                    if (pending_valid) begin

                        buffer_ready[load_buffer]
                            <= 1'b1;

                        loader_active <= 0;

                        issue_row <= 0;

                    end

                end

            end

            // =================================
            // Compute controller FSM
            // =================================

            case (state)

                IDLE: begin

                    if (start) begin

                        ti <= 0;
                        tj <= 0;
                        pos <= 0;

                        compute_k <= 0;
                        load_k <= 0;

                        compute_buffer <= 0;
                        load_buffer <= 0;

                        buffer_ready <= 0;
                        loader_active <= 0;
                        pending_valid <= 0;

                        total_cycles <= 0;

                        a_reads <= 0;
                        b_reads <= 0;
                        c_writes <= 0;

                        load_cycles <= 0;
                        compute_cycles <= 0;
                        store_cycles <= 0;
                        overlap_cycles <= 0;
                        compute_stall_cycles <= 0;

                        state <= INIT_OUTPUT;

                    end

                end

                // =============================
                // Load first K tile
                // =============================

                INIT_OUTPUT: begin

                    compute_k <= 0;
                    load_k <= 0;

                    compute_buffer <= 0;
                    load_buffer <= 0;

                    buffer_ready <= 0;

                    issue_row <= 0;
                    capture_row <= 0;

                    pending_valid <= 0;

                    loader_active <= 1;

                    state <= WAIT_BUFFER;

                end

                // =============================
                // Wait until operands are ready
                // =============================

                WAIT_BUFFER: begin

                    if (buffer_ready[compute_buffer])
                        state <= START_TILE;

                end

                // =============================
                // Start computation and prefetch
                // =============================

                START_TILE: begin

                    // Prefetch next K tile into
                    // the opposite buffer

                    if (compute_k < KT-1) begin

                        load_k <= compute_k + 1;

                        load_buffer <= ~compute_buffer;

                        buffer_ready[~compute_buffer]
                            <= 1'b0;

                        issue_row <= 0;
                        capture_row <= 0;

                        pending_valid <= 0;

                        loader_active <= 1;

                    end

                    state <= WAIT_TILE;

                end

                // =============================
                // Computation and loading overlap
                // =============================

                WAIT_TILE: begin

                    if (tile_done)
                        state <= ACCUMULATE;

                end

                // =============================
                // Accumulate partial results
                // =============================

                ACCUMULATE: begin

                    for (i = 0; i < TILE; i = i+1)
                        for (j = 0; j < TILE; j = j+1)
                        begin

                            if (compute_k == 0)

                                partial_sum[i][j]
                                    <= tile_C[i][j];

                            else

                                partial_sum[i][j]
                                    <= partial_sum[i][j]
                                    + tile_C[i][j];

                        end

                    // Release consumed buffer

                    buffer_ready[compute_buffer]
                        <= 1'b0;

                    if (compute_k < KT-1) begin

                        compute_k <= compute_k + 1;

                        // Ping-pong buffer switch

                        compute_buffer <=
                            ~compute_buffer;

                        state <= WAIT_BUFFER;

                    end

                    else begin

                        pos <= 0;

                        state <= STORE_TILE;

                    end

                end

                // =============================
                // Store completed output tile
                // =============================

                STORE_TILE: begin

                    if (pos == TILE*TILE-1) begin

                        pos <= 0;

                        state <= NEXT_OUTPUT;

                    end

                    else

                        pos <= pos + 1;

                end

                // =============================
                // Select next output tile
                // =============================

                NEXT_OUTPUT: begin

                    pos <= 0;

                    if (tj < NT-1) begin

                        tj <= tj + 1;

                        state <= INIT_OUTPUT;

                    end

                    else begin

                        tj <= 0;

                        if (ti < MT-1) begin

                            ti <= ti + 1;

                            state <= INIT_OUTPUT;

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