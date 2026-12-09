`timescale 1ns/1ps

module mixed_precision_splitk_gemm #(
    parameter M = 8,
    parameter K = 32,
    parameter N = 8,
    parameter TILE = 4,
    parameter LAYERS = 4,

    parameter LK = (K+LAYERS-1)/LAYERS,

    parameter AW_A = (LAYERS*M*LK > 1)
                     ? $clog2(LAYERS*M*LK) : 1,

    parameter AW_B = (LAYERS*LK*N > 1)
                     ? $clog2(LAYERS*LK*N) : 1
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [1:0] precision,

    input wire a_wr_en,
    input wire [AW_A-1:0] a_wr_addr,
    input wire [15:0] a_wr_data,

    input wire b_wr_en,
    input wire [AW_B-1:0] b_wr_addr,
    input wire [15:0] b_wr_data,

    output reg [M*N*64-1:0] C,

    output wire ready,
    output wire busy,
    output reg done,

    output reg [31:0] total_cycles,
    output reg [31:0] load_cycles,
    output reg [31:0] compute_cycles,
    output reg [31:0] store_cycles
);

    localparam MT = (M+TILE-1)/TILE;
    localparam NT = (N+TILE-1)/TILE;

    localparam IDLE   = 3'd0;
    localparam LOAD   = 3'd1;
    localparam LAUNCH = 3'd2;
    localparam WAIT_C = 3'd3;
    localparam STORE  = 3'd4;

    reg [2:0] state;

    reg [1:0] precision_latched;

    integer tile_row;
    integer tile_col;

    integer group_id;
    integer groups;

    integer store_idx;

    wire engine_start;

    wire [LAYERS-1:0] layer_done;

    wire [LAYERS*TILE*TILE*64-1:0] layer_results;

    assign ready = (state == IDLE);
    assign busy  = (state != IDLE);

    assign engine_start = (state == LAUNCH);

    // ------------------------------------------------
    // Host address decoding
    // ------------------------------------------------

    wire [31:0] a_layer;
    wire [31:0] a_row;
    wire [31:0] a_group;

    wire [31:0] b_layer;
    wire [31:0] b_col;
    wire [31:0] b_group;

    assign a_layer = a_wr_addr / (M*LK);

    assign a_row =
        (a_wr_addr % (M*LK)) / LK;

    assign a_group = a_wr_addr % LK;

    assign b_layer = b_wr_addr / (LK*N);

    assign b_group =
        (b_wr_addr % (LK*N)) / N;

    assign b_col = b_wr_addr % N;

    // ------------------------------------------------
    // Parallel Split-K layers
    // ------------------------------------------------

    genvar z;
    genvar bank;

    generate

        for (z = 0; z < LAYERS; z = z + 1)
        begin : GEN_LAYER

            reg [TILE*LK*16-1:0] A_tile;

            reg [LK*TILE*16-1:0] B_tile;

            wire [TILE*16-1:0] a_words;
            wire [TILE*16-1:0] b_words;

            // ----------------------------------------
            // Independent banks for every layer
            // ----------------------------------------

            for (bank = 0; bank < TILE;
                 bank = bank + 1)
            begin : GEN_BANK

                reg [15:0] a_mem [0:MT*LK-1];

                reg [15:0] b_mem [0:NT*LK-1];

                always @(posedge clk) begin

                    if (!rst && ready &&
                        a_wr_en &&
                        a_layer == z &&
                        a_row % TILE == bank) begin

                        a_mem[
                            (a_row/TILE)*LK+a_group
                        ] <= a_wr_data;

                    end

                    if (!rst && ready &&
                        b_wr_en &&
                        b_layer == z &&
                        b_col % TILE == bank) begin

                        b_mem[
                            (b_col/TILE)*LK+b_group
                        ] <= b_wr_data;

                    end

                end

                assign a_words[bank*16 +: 16] =

                    (state == LOAD &&
                     tile_row*TILE+bank < M)

                    ? a_mem[tile_row*LK+group_id]

                    : 16'd0;

                assign b_words[bank*16 +: 16] =

                    (state == LOAD &&
                     tile_col*TILE+bank < N)

                    ? b_mem[tile_col*LK+group_id]

                    : 16'd0;

            end

            // ----------------------------------------
            // Load one packed group per cycle
            // ----------------------------------------

            integer p;

            always @(posedge clk) begin

                if (rst) begin

                    A_tile <= 0;
                    B_tile <= 0;

                end

                else if (state == LOAD) begin

                    for (p = 0; p < TILE; p = p + 1) begin

                        A_tile[
                            (p*LK+group_id)*16 +: 16
                        ] <= a_words[p*16 +: 16];

                        B_tile[
                            (group_id*TILE+p)*16 +: 16
                        ] <= b_words[p*16 +: 16];

                    end

                end

            end

            // ----------------------------------------
            // Mixed-precision systolic engine
            // ----------------------------------------

            mixed_precision_array #(
                .M(TILE),
                .K(LK),
                .N(TILE)
            ) engine (

                .clk(clk),
                .rst(rst),

                .start(engine_start),

                .precision(precision_latched),

                .A(A_tile),
                .B(B_tile),

                .C(
                    layer_results[
                        z*TILE*TILE*64 +: TILE*TILE*64
                    ]
                ),

                .ready(),
                .busy(),

                .done(layer_done[z]),

                .total_cycles(),
                .packed_groups()

            );

        end

    endgenerate

    // ------------------------------------------------
    // Signed 64-bit Split-K reduction
    // ------------------------------------------------

    reg signed [63:0] reduced_sum;

    integer l;

    always @(*) begin

        reduced_sum = 0;

        for (l = 0; l < LAYERS; l = l + 1)

            reduced_sum = reduced_sum +

                $signed(
                    layer_results[
                        (l*TILE*TILE+store_idx)*64 +: 64
                    ]
                );

    end

    wire [31:0] output_row;
    wire [31:0] output_col;

    assign output_row =
        tile_row*TILE + store_idx/TILE;

    assign output_col =
        tile_col*TILE + store_idx%TILE;

    // ------------------------------------------------
    // GEMM controller
    // ------------------------------------------------

    always @(posedge clk) begin

        if (rst) begin

            state <= IDLE;

            done <= 0;

            precision_latched <= 0;

            tile_row <= 0;
            tile_col <= 0;

            group_id <= 0;
            groups <= 1;

            store_idx <= 0;

            C <= 0;

            total_cycles <= 0;
            load_cycles <= 0;
            compute_cycles <= 0;
            store_cycles <= 0;

        end

        else begin

            done <= 0;

            if (state != IDLE)
                total_cycles <= total_cycles + 1;

            case (state)

                IDLE: begin

                    if (start) begin

                        precision_latched <= precision;

                        case (precision)

                            2'b00:
                                groups <= (LK+3)/4;

                            2'b01:
                                groups <= (LK+1)/2;

                            default:
                                groups <= LK;

                        endcase

                        tile_row <= 0;
                        tile_col <= 0;

                        group_id <= 0;
                        store_idx <= 0;

                        C <= 0;

                        total_cycles <= 0;
                        load_cycles <= 0;
                        compute_cycles <= 0;
                        store_cycles <= 0;

                        state <= LOAD;

                    end

                end

                LOAD: begin

                    load_cycles <= load_cycles + 1;

                    if (group_id == groups-1) begin

                        group_id <= 0;
                        state <= LAUNCH;

                    end

                    else

                        group_id <= group_id + 1;

                end

                LAUNCH: begin

                    compute_cycles <= compute_cycles + 1;

                    state <= WAIT_C;

                end

                WAIT_C: begin

                    compute_cycles <= compute_cycles + 1;

                    if (&layer_done) begin

                        store_idx <= 0;

                        state <= STORE;

                    end

                end

                STORE: begin

                    store_cycles <= store_cycles + 1;

                    if (output_row < M &&
                        output_col < N) begin

                        C[
                            (output_row*N+output_col)*64 +: 64
                        ] <= reduced_sum;

                    end

                    if (store_idx == TILE*TILE-1) begin

                        store_idx <= 0;
                        group_id <= 0;

                        if (tile_col == NT-1) begin

                            tile_col <= 0;

                            if (tile_row == MT-1) begin

                                state <= IDLE;

                                done <= 1;

                            end

                            else begin

                                tile_row <= tile_row + 1;

                                state <= LOAD;

                            end

                        end

                        else begin

                            tile_col <= tile_col + 1;

                            state <= LOAD;

                        end

                    end

                    else

                        store_idx <= store_idx + 1;

                end

                default:
                    state <= IDLE;

            endcase

        end

    end

endmodule