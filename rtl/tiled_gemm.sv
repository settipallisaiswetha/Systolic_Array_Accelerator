`timescale 1ns/1ps

module tiled_gemm #(
    parameter M = 8,
    parameter K = 8,
    parameter N = 8,
    parameter TILE = 4
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [7:0] A [0:M-1][0:K-1],
    input wire [7:0] B [0:K-1][0:N-1],

    output reg [31:0] C [0:M-1][0:N-1],

    output wire busy,
    output wire done
);

    // Number of tiles along each dimension

    localparam MT = (M + TILE - 1) / TILE;
    localparam KT = (K + TILE - 1) / TILE;
    localparam NT = (N + TILE - 1) / TILE;

    // FSM states

    localparam IDLE       = 3'd0;
    localparam LOAD_TILE  = 3'd1;
    localparam START_TILE = 3'd2;
    localparam WAIT_TILE  = 3'd3;
    localparam ACCUMULATE = 3'd4;
    localparam NEXT_TILE  = 3'd5;
    localparam DONE       = 3'd6;

    reg [2:0] state;

    // Tile indices

    integer ti, tj, tk;

    integer i, j;

    // Internal input storage

    reg [7:0] A_reg [0:M-1][0:K-1];
    reg [7:0] B_reg [0:K-1][0:N-1];

    // Tile buffers

    reg [7:0] tile_A [0:TILE-1][0:TILE-1];
    reg [7:0] tile_B [0:TILE-1][0:TILE-1];

    wire [31:0] tile_C [0:TILE-1][0:TILE-1];

    wire tile_start;
    wire tile_busy;
    wire tile_done;

    assign busy = (state != IDLE) &&
                  (state != DONE);

    assign done = (state == DONE);

    assign tile_start = (state == START_TILE);

    // Reuse existing GEMM accelerator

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

    // Main tiling FSM

    always @(posedge clk or posedge rst) begin

        if (rst) begin

            state <= IDLE;

            ti <= 0;
            tj <= 0;
            tk <= 0;

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1)
                    C[i][j] <= 0;

        end

        else begin

            case (state)

                IDLE: begin

                    if (start) begin

                        ti <= 0;
                        tj <= 0;
                        tk <= 0;

                        // Store input matrix A

                        for (i = 0; i < M; i = i+1)
                            for (j = 0; j < K; j = j+1)
                                A_reg[i][j] <= A[i][j];

                        // Store input matrix B

                        for (i = 0; i < K; i = i+1)
                            for (j = 0; j < N; j = j+1)
                                B_reg[i][j] <= B[i][j];

                        // Clear output matrix

                        for (i = 0; i < M; i = i+1)
                            for (j = 0; j < N; j = j+1)
                                C[i][j] <= 0;

                        state <= LOAD_TILE;

                    end
                end

                LOAD_TILE: begin

                    for (i = 0; i < TILE; i = i+1) begin
                        for (j = 0; j < TILE; j = j+1) begin

                            // Extract tile A

                            if ((ti*TILE+i < M) &&
                                (tk*TILE+j < K))

                                tile_A[i][j] <=
                                    A_reg[ti*TILE+i][tk*TILE+j];

                            else
                                tile_A[i][j] <= 0;

                            // Extract tile B

                            if ((tk*TILE+i < K) &&
                                (tj*TILE+j < N))

                                tile_B[i][j] <=
                                    B_reg[tk*TILE+i][tj*TILE+j];

                            else
                                tile_B[i][j] <= 0;

                        end
                    end

                    state <= START_TILE;

                end

                START_TILE: begin

                    state <= WAIT_TILE;

                end

                WAIT_TILE: begin

                    if (tile_done)
                        state <= ACCUMULATE;

                end

                ACCUMULATE: begin

                    // Accumulate partial results

                    for (i = 0; i < TILE; i = i+1) begin
                        for (j = 0; j < TILE; j = j+1) begin

                            if ((ti*TILE+i < M) &&
                                (tj*TILE+j < N))

                                C[ti*TILE+i][tj*TILE+j] <=
                                    C[ti*TILE+i][tj*TILE+j]
                                    + tile_C[i][j];

                        end
                    end

                    state <= NEXT_TILE;

                end

                NEXT_TILE: begin

                    if (tk < KT-1) begin

                        tk <= tk + 1;
                        state <= LOAD_TILE;

                    end

                    else begin

                        tk <= 0;

                        if (tj < NT-1) begin

                            tj <= tj + 1;
                            state <= LOAD_TILE;

                        end

                        else begin

                            tj <= 0;

                            if (ti < MT-1) begin

                                ti <= ti + 1;
                                state <= LOAD_TILE;

                            end

                            else
                                state <= DONE;

                        end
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