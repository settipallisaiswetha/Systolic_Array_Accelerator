`timescale 1ns/1ps

module splitk_3d_banked_gemm #(
    parameter M = 8,
    parameter K = 16,
    parameter N = 8,
    parameter TILE = 4,
    parameter LAYERS = 4,

    parameter AW_A = (M*K > 1) ? $clog2(M*K) : 1,
    parameter AW_B = (K*N > 1) ? $clog2(K*N) : 1,
    parameter AW_C = (M*N > 1) ? $clog2(M*N) : 1
)(
    input wire clk,
    input wire rst,
    input wire start,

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

    output wire ready,
    output wire busy,
    output wire done,

    output reg [31:0] total_cycles,
    output reg [31:0] load_cycles,
    output reg [31:0] compute_cycles,
    output reg [31:0] reduction_cycles,
    output reg [31:0] store_cycles,
    output reg [31:0] overlap_cycles,
    output reg [31:0] compute_stall_cycles,

    output reg [31:0] a_reads,
    output reg [31:0] b_reads,
    output reg [31:0] c_writes
);

    localparam MT = (M+TILE-1)/TILE;
    localparam NT = (N+TILE-1)/TILE;

    localparam GROUPS =
        (K+TILE*LAYERS-1)/(TILE*LAYERS);

    // Local K capacity in each physical layer

    localparam LOCAL_K = GROUPS*TILE;

    localparam DEPTH_A = M*LOCAL_K;
    localparam DEPTH_B = LOCAL_K*N;

    localparam LAW_A =
        (DEPTH_A > 1) ? $clog2(DEPTH_A) : 1;

    localparam LAW_B =
        (DEPTH_B > 1) ? $clog2(DEPTH_B) : 1;

    // FSM states

    localparam IDLE        = 4'd0;
    localparam INIT_OUTPUT = 4'd1;
    localparam WAIT_BUFFER = 4'd2;
    localparam START_GROUP = 4'd3;
    localparam WAIT_GROUP  = 4'd4;
    localparam REDUCE      = 4'd5;
    localparam STORE_TILE  = 4'd6;
    localparam NEXT_OUTPUT = 4'd7;
    localparam DONE        = 4'd8;

    reg [3:0] state;

    reg [1:0] active_mode;

    integer ti, tj;
    integer compute_group;
    integer load_group;

    integer pos;
    integer i, j;

    // =====================================
    // Shared ping-pong buffer ownership
    // =====================================

    reg [1:0] buffer_ready;

    reg compute_buffer;
    reg load_buffer;

    // =====================================
    // Shared pipelined memory loader
    // =====================================

    reg loader_active;

    integer issue_row;
    integer capture_row;

    reg pending_valid;

    wire issue_valid =
        loader_active && (issue_row < TILE);

    // =====================================
    // Host address mapping for matrix A
    // =====================================

    wire [31:0] host_a_row =
        a_wr_addr/K;

    wire [31:0] host_a_k =
        a_wr_addr%K;

    wire [31:0] host_a_layer =
        (host_a_k/TILE)%LAYERS;

    wire [31:0] host_a_local_k =
        (host_a_k/(TILE*LAYERS))*TILE
        + (host_a_k%TILE);

    wire [LAW_A-1:0] host_a_local_addr =
        host_a_row*LOCAL_K
        + host_a_local_k;

    // =====================================
    // Host address mapping for matrix B
    // =====================================

    wire [31:0] host_b_k =
        b_wr_addr/N;

    wire [31:0] host_b_col =
        b_wr_addr%N;

    wire [31:0] host_b_layer =
        (host_b_k/TILE)%LAYERS;

    wire [31:0] host_b_local_k =
        (host_b_k/(TILE*LAYERS))*TILE
        + (host_b_k%TILE);

    wire [LAW_B-1:0] host_b_local_addr =
        host_b_local_k*N
        + host_b_col;

    // =====================================
    // Output scratchpad address
    // =====================================

    wire [31:0] row_idx = pos/TILE;
    wire [31:0] col_idx = pos%TILE;

    wire [31:0] c_row =
        ti*TILE+row_idx;

    wire [31:0] c_col =
        tj*TILE+col_idx;

    wire [AW_C-1:0] c_mem_addr =
        c_row*N+c_col;

    wire c_mem_wr_en =
        (state == STORE_TILE) &&
        (c_row < M) &&
        (c_col < N) &&
        !rst;

    // =====================================
    // Physical layer control
    // =====================================

    wire [LAYERS-1:0] layer_done;
    wire [LAYERS-1:0] layer_busy;

    wire layer_start =
        (state == START_GROUP);

    wire compute_active =
        (state == START_GROUP) ||
        (state == WAIT_GROUP);

    wire [31:0] layer_result
        [0:LAYERS-1][0:TILE-1][0:TILE-1];

    reg [31:0] partial_sum
        [0:TILE-1][0:TILE-1];

    assign ready = (state == IDLE);

    assign busy =
        (state != IDLE) &&
        (state != DONE);

    assign done = (state == DONE);

    // =====================================
    // Generate physical layers
    // =====================================

    genvar z, r, c;

    generate

        for (z = 0; z < LAYERS; z = z+1)
        begin : GEN_LAYER

            // -----------------------------
            // Layer-specific operand buffers
            // -----------------------------

            reg [7:0] buffer_A
                [0:1][0:TILE-1][0:TILE-1];

            reg [7:0] buffer_B
                [0:1][0:TILE-1][0:TILE-1];

            // Global K base for this layer

            wire [31:0] global_k_base =
                (load_group*LAYERS+z)*TILE;

            // Global matrix coordinates

            wire [31:0] a_row =
                ti*TILE+issue_row;

            wire [31:0] b_row =
                global_k_base+issue_row;

            wire [31:0] b_col =
                tj*TILE;

            // Local scratchpad addresses

            wire [LAW_A-1:0] a_mem_addr =
                a_row*LOCAL_K
                + load_group*TILE;

            wire [LAW_B-1:0] b_mem_addr =
                (load_group*TILE+issue_row)*N
                + b_col;

            wire a_mem_rd_en =
                issue_valid &&
                (a_row < M) &&
                (global_k_base < K);

            wire b_mem_rd_en =
                issue_valid &&
                (b_row < K) &&
                (b_col < N);

            // Scratchpad outputs

            wire [7:0] a_mem_data
                [0:TILE-1];

            wire [7:0] b_mem_data
                [0:TILE-1];

            wire [TILE-1:0] a_mem_valid;
            wire [TILE-1:0] b_mem_valid;

            // Boundary masks

            reg [TILE-1:0] a_mask_next;
            reg [TILE-1:0] b_mask_next;

            reg [TILE-1:0] a_mask_reg;
            reg [TILE-1:0] b_mask_reg;

            integer lane;
            integer q;

            // -----------------------------
            // Generate boundary masks
            // -----------------------------

            always @(*) begin

                a_mask_next = 0;
                b_mask_next = 0;

                for (lane = 0; lane < TILE;
                     lane = lane+1)
                begin

                    if (a_mem_rd_en &&
                        global_k_base+lane < K)

                        a_mask_next[lane] = 1;

                    if (b_mem_rd_en &&
                        b_col+lane < N)

                        b_mask_next[lane] = 1;

                end

            end

            // -----------------------------
            // Layer-private scratchpad A
            // -----------------------------

            banked_scratchpad #(
                .DATA_WIDTH(8),
                .DEPTH(DEPTH_A),
                .BANKS(TILE)
            ) mem_A (
                .clk(clk),

                .wr_en(
                    a_wr_en &&
                    ready &&
                    !rst &&
                    !start &&
                    (a_wr_addr < M*K) &&
                    (host_a_layer == z)
                ),

                .wr_addr(host_a_local_addr),
                .wr_data(a_wr_data),

                .rd_en(a_mem_rd_en),
                .rd_base_addr(a_mem_addr),

                .rd_data(a_mem_data),
                .rd_valid(a_mem_valid)
            );

            // -----------------------------
            // Layer-private scratchpad B
            // -----------------------------

            banked_scratchpad #(
                .DATA_WIDTH(8),
                .DEPTH(DEPTH_B),
                .BANKS(TILE)
            ) mem_B (
                .clk(clk),

                .wr_en(
                    b_wr_en &&
                    ready &&
                    !rst &&
                    !start &&
                    (b_wr_addr < K*N) &&
                    (host_b_layer == z)
                ),

                .wr_addr(host_b_local_addr),
                .wr_data(b_wr_data),

                .rd_en(b_mem_rd_en),
                .rd_base_addr(b_mem_addr),

                .rd_data(b_mem_data),
                .rd_valid(b_mem_valid)
            );

            // -----------------------------
            // Pipelined data capture
            // -----------------------------

            always @(posedge clk or posedge rst)
            begin

                if (rst) begin

                    a_mask_reg <= 0;
                    b_mask_reg <= 0;

                end

                else if (loader_active) begin

                    // Capture previous request

                    if (pending_valid) begin

                        for (q = 0; q < TILE; q = q+1)
                        begin

                            if (a_mask_reg[q] &&
                                a_mem_valid[q])

                                buffer_A[load_buffer]
                                    [capture_row][q]
                                    <= a_mem_data[q];

                            else

                                buffer_A[load_buffer]
                                    [capture_row][q]
                                    <= 8'd0;

                            if (b_mask_reg[q] &&
                                b_mem_valid[q])

                                buffer_B[load_buffer]
                                    [capture_row][q]
                                    <= b_mem_data[q];

                            else

                                buffer_B[load_buffer]
                                    [capture_row][q]
                                    <= 8'd0;

                        end

                    end

                    // Save request metadata

                    if (issue_valid) begin

                        a_mask_reg <= a_mask_next;
                        b_mask_reg <= b_mask_next;

                    end

                end

            end

            // -----------------------------
            // Select active compute buffer
            // -----------------------------

            wire [7:0] layer_A
                [0:TILE-1][0:TILE-1];

            wire [7:0] layer_B
                [0:TILE-1][0:TILE-1];

            wire [31:0] layer_C
                [0:TILE-1][0:TILE-1];

            wire [31:0] engine_cycles;

            for (r = 0; r < TILE; r = r+1)
            begin : GEN_ROWS

                for (c = 0; c < TILE; c = c+1)
                begin : GEN_COLS

                    assign layer_A[r][c] =
                        compute_buffer
                        ? buffer_A[1][r][c]
                        : buffer_A[0][r][c];

                    assign layer_B[r][c] =
                        compute_buffer
                        ? buffer_B[1][r][c]
                        : buffer_B[0][r][c];

                    assign layer_result[z][r][c] =
                        layer_C[r][c];

                end

            end

            // -----------------------------
            // Physical compute engine
            // -----------------------------

            multi_dataflow_engine #(
                .TILE(TILE)
            ) engine (
                .clk(clk),
                .rst(rst),
                .start(layer_start),

                .mode(active_mode),

                .A(layer_A),
                .B(layer_B),
                .C(layer_C),

                .busy(layer_busy[z]),
                .done(layer_done[z]),

                .total_cycles(engine_cycles)
            );

        end

    endgenerate

    // =====================================
    // Output scratchpad
    // =====================================

    scratchpad #(
        .DATA_WIDTH(32),
        .DEPTH(M*N)
    ) mem_C (
        .clk(clk),

        .wr_en(c_mem_wr_en),
        .wr_addr(c_mem_addr),

        .wr_data(
            partial_sum[row_idx][col_idx]
        ),

        .rd_en(
            c_rd_en &&
            ready &&
            !rst &&
            !start
        ),

        .rd_addr(c_rd_addr),
        .rd_data(c_rd_data)
    );

    // =====================================
    // Cross-layer reduction network
    // =====================================

    reg [31:0] reduced
        [0:TILE-1][0:TILE-1];

    reg [31:0] sum_work;

    integer rr, cc, ll;

    always @(*) begin

        for (rr = 0; rr < TILE; rr = rr+1)
            for (cc = 0; cc < TILE; cc = cc+1)
            begin

                sum_work = 0;

                for (ll = 0; ll < LAYERS; ll = ll+1)

                    sum_work = sum_work
                        + layer_result[ll][rr][cc];

                reduced[rr][cc] = sum_work;

            end

    end

    // =====================================
    // Useful memory operand counting
    // =====================================

    integer a_count;
    integer b_count;

    integer zz, ln;
    integer global_k;

    always @(*) begin

        a_count = 0;
        b_count = 0;

        for (zz = 0; zz < LAYERS; zz = zz+1)
            for (ln = 0; ln < TILE; ln = ln+1)
            begin

                global_k =
                    (load_group*LAYERS+zz)*TILE;

                if (issue_valid &&
                    ti*TILE+issue_row < M &&
                    global_k+ln < K)

                    a_count = a_count+1;

                if (issue_valid &&
                    global_k+issue_row < K &&
                    tj*TILE+ln < N)

                    b_count = b_count+1;

            end

    end

    // =====================================
    // Main sequential controller
    // =====================================

    always @(posedge clk or posedge rst)
    begin

        if (rst) begin

            state <= IDLE;
            active_mode <= 0;

            ti <= 0;
            tj <= 0;
            pos <= 0;

            compute_group <= 0;
            load_group <= 0;

            compute_buffer <= 0;
            load_buffer <= 0;

            buffer_ready <= 0;

            loader_active <= 0;
            pending_valid <= 0;

            issue_row <= 0;
            capture_row <= 0;

            total_cycles <= 0;
            load_cycles <= 0;
            compute_cycles <= 0;
            reduction_cycles <= 0;
            store_cycles <= 0;
            overlap_cycles <= 0;
            compute_stall_cycles <= 0;

            a_reads <= 0;
            b_reads <= 0;
            c_writes <= 0;

        end

        else begin

            // =================================
            // Performance counters
            // =================================

            if (busy)
                total_cycles <= total_cycles+1;

            if (loader_active)
                load_cycles <= load_cycles+1;

            if (compute_active)
                compute_cycles <= compute_cycles+1;

            if (state == REDUCE)
                reduction_cycles <= reduction_cycles+1;

            if (state == STORE_TILE)
                store_cycles <= store_cycles+1;

            if (loader_active && compute_active)
                overlap_cycles <= overlap_cycles+1;

            if (state == WAIT_BUFFER &&
                !buffer_ready[compute_buffer])

                compute_stall_cycles <=
                    compute_stall_cycles+1;

            if (issue_valid) begin

                a_reads <= a_reads+a_count;
                b_reads <= b_reads+b_count;

            end

            if (c_mem_wr_en)
                c_writes <= c_writes+1;

            // =================================
            // Independent pipelined loader
            // =================================

            if (loader_active) begin

                if (issue_valid) begin

                    capture_row <= issue_row;

                    pending_valid <= 1;

                    issue_row <= issue_row+1;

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
            // Main FSM
            // =================================

            case (state)

                IDLE: begin

                    if (start) begin

                        if (mode == 2'b11)
                            active_mode <= 0;
                        else
                            active_mode <= mode;

                        ti <= 0;
                        tj <= 0;
                        pos <= 0;

                        compute_group <= 0;
                        load_group <= 0;

                        compute_buffer <= 0;
                        load_buffer <= 0;

                        buffer_ready <= 0;

                        loader_active <= 0;
                        pending_valid <= 0;

                        issue_row <= 0;
                        capture_row <= 0;

                        total_cycles <= 0;
                        load_cycles <= 0;
                        compute_cycles <= 0;
                        reduction_cycles <= 0;
                        store_cycles <= 0;
                        overlap_cycles <= 0;
                        compute_stall_cycles <= 0;

                        a_reads <= 0;
                        b_reads <= 0;
                        c_writes <= 0;

                        state <= INIT_OUTPUT;

                    end

                end

                // =============================
                // Load first parallel K group
                // =============================

                INIT_OUTPUT: begin

                    compute_group <= 0;
                    load_group <= 0;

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
                // Wait for operand buffers
                // =============================

                WAIT_BUFFER: begin

                    if (buffer_ready[compute_buffer])

                        state <= START_GROUP;

                end

                // =============================
                // Launch all physical layers
                // and prefetch next K group
                // =============================

                START_GROUP: begin

                    if (compute_group < GROUPS-1)
                    begin

                        load_group <=
                            compute_group+1;

                        load_buffer <=
                            !compute_buffer;

                        buffer_ready[!compute_buffer]
                            <= 1'b0;

                        issue_row <= 0;
                        capture_row <= 0;

                        pending_valid <= 0;
                        loader_active <= 1;

                    end

                    state <= WAIT_GROUP;

                end

                // =============================
                // Wait for all compute layers
                // =============================

                WAIT_GROUP: begin

                    if (&layer_done)

                        state <= REDUCE;

                end

                // =============================
                // Reduce partial outputs
                // =============================

                REDUCE: begin

                    for (i = 0; i < TILE; i = i+1)
                        for (j = 0; j < TILE; j = j+1)
                        begin

                            if (compute_group == 0)

                                partial_sum[i][j]
                                    <= reduced[i][j];

                            else

                                partial_sum[i][j]
                                    <= partial_sum[i][j]
                                    + reduced[i][j];

                        end

                    // Release consumed buffers

                    buffer_ready[compute_buffer]
                        <= 1'b0;

                    if (compute_group < GROUPS-1)
                    begin

                        compute_group <=
                            compute_group+1;

                        compute_buffer <=
                            !compute_buffer;

                        state <= WAIT_BUFFER;

                    end

                    else begin

                        pos <= 0;

                        state <= STORE_TILE;

                    end

                end

                // =============================
                // Store output tile
                // =============================

                STORE_TILE: begin

                    if (pos == TILE*TILE-1)
                    begin

                        pos <= 0;

                        state <= NEXT_OUTPUT;

                    end

                    else

                        pos <= pos+1;

                end

                // =============================
                // Next output tile
                // =============================

                NEXT_OUTPUT: begin

                    pos <= 0;

                    if (tj < NT-1)
                    begin

                        tj <= tj+1;

                        state <= INIT_OUTPUT;

                    end

                    else begin

                        tj <= 0;

                        if (ti < MT-1)
                        begin

                            ti <= ti+1;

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