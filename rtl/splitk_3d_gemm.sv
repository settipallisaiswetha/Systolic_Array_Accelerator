`timescale 1ns/1ps

module splitk_3d_gemm #(
    parameter M = 8,
    parameter K = 16,
    parameter N = 8,
    parameter TILE = 4,
    parameter LAYERS = 4
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [7:0] A [0:M-1][0:K-1],
    input wire [7:0] B [0:K-1][0:N-1],

    output reg [31:0] C [0:M-1][0:N-1],

    output wire ready,
    output wire busy,
    output wire done,

    output reg [31:0] total_cycles,
    output reg [31:0] reduction_cycles,
    output reg [31:0] groups_executed
);

    // Number of output tiles

    localparam MT = (M+TILE-1)/TILE;
    localparam NT = (N+TILE-1)/TILE;

    // Number of parallel K groups

    localparam GROUPS =
        (K+TILE*LAYERS-1)/(TILE*LAYERS);

    // FSM states

    localparam IDLE        = 3'd0;
    localparam START_GROUP = 3'd1;
    localparam WAIT_GROUP  = 3'd2;
    localparam REDUCE      = 3'd3;
    localparam DONE        = 3'd4;

    reg [2:0] state;

    integer ti, tj, kg;
    integer i, j, k;

    // =====================================
    // Input matrix storage
    // =====================================

    reg [7:0] A_hold [0:M-1][0:K-1];

    reg [7:0] B_hold [0:K-1][0:N-1];

    // =====================================
    // Layer control signals
    // =====================================

    wire [LAYERS-1:0] layer_done;

    wire [LAYERS-1:0] layer_busy;

    wire layer_start =
        (state == START_GROUP);

    // Partial output from each layer

    wire [31:0] layer_result
        [0:LAYERS-1][0:TILE-1][0:TILE-1];

    assign ready = (state == IDLE);

    assign busy =
        (state != IDLE && state != DONE);

    assign done = (state == DONE);

    // =====================================
    // Generate physical 2D systolic layers
    // =====================================

    genvar z, r, c;

    generate

        for (z = 0; z < LAYERS; z = z+1)
        begin : GEN_LAYER

            // Local operands for each layer

            reg [7:0] layer_A
                [0:TILE-1][0:TILE-1];

            reg [7:0] layer_B
                [0:TILE-1][0:TILE-1];

            wire [31:0] layer_C
                [0:TILE-1][0:TILE-1];

            wire [31:0] engine_cycles;

            integer x, y, base_k;

            // =============================
            // Split-K operand distribution
            // =============================

            always @(*) begin

                base_k =
                    (kg*LAYERS+z)*TILE;

                for (x = 0; x < TILE; x = x+1)
                    for (y = 0; y < TILE; y = y+1)
                    begin

                        layer_A[x][y] = 0;
                        layer_B[x][y] = 0;

                        // Matrix A boundary checks

                        if (ti*TILE+x < M &&
                            base_k+y < K)

                            layer_A[x][y] =
                                A_hold[ti*TILE+x]
                                      [base_k+y];

                        // Matrix B boundary checks

                        if (base_k+x < K &&
                            tj*TILE+y < N)

                            layer_B[x][y] =
                                B_hold[base_k+x]
                                      [tj*TILE+y];

                    end

            end

            // =============================
            // Physical systolic engine
            // =============================

            multi_dataflow_engine #(
                .TILE(TILE)
            ) engine (
                .clk(clk),
                .rst(rst),

                .start(layer_start),

                // Output stationary mode

                .mode(2'b00),

                .A(layer_A),
                .B(layer_B),
                .C(layer_C),

                .busy(layer_busy[z]),
                .done(layer_done[z]),

                .total_cycles(engine_cycles)
            );

            // Connect layer outputs

            for (r = 0; r < TILE; r = r+1)
            begin : GEN_R

                for (c = 0; c < TILE; c = c+1)
                begin : GEN_C

                    assign layer_result[z][r][c]
                        = layer_C[r][c];

                end

            end

        end

    endgenerate

    // =====================================
    // Partial-sum reduction network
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

                // Sum outputs from all layers

                for (ll = 0; ll < LAYERS; ll = ll+1)

                    sum_work = sum_work
                        + layer_result[ll][rr][cc];

                reduced[rr][cc] = sum_work;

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
            kg <= 0;

            total_cycles <= 0;
            reduction_cycles <= 0;
            groups_executed <= 0;

            for (i = 0; i < M; i = i+1)
                for (j = 0; j < N; j = j+1)

                    C[i][j] <= 0;

        end

        else begin

            // Performance counter

            if (busy)

                total_cycles <= total_cycles+1;

            case (state)

                // =========================
                // IDLE
                // =========================

                IDLE: begin

                    if (start) begin

                        // Store matrix A

                        for (i = 0; i < M; i = i+1)
                            for (k = 0; k < K; k = k+1)

                                A_hold[i][k] <= A[i][k];

                        // Store matrix B

                        for (k = 0; k < K; k = k+1)
                            for (j = 0; j < N; j = j+1)

                                B_hold[k][j] <= B[k][j];

                        // Clear output matrix

                        for (i = 0; i < M; i = i+1)
                            for (j = 0; j < N; j = j+1)

                                C[i][j] <= 0;

                        ti <= 0;
                        tj <= 0;
                        kg <= 0;

                        total_cycles <= 0;
                        reduction_cycles <= 0;
                        groups_executed <= 0;

                        state <= START_GROUP;

                    end

                end

                // =========================
                // Start all physical layers
                // =========================

                START_GROUP: begin

                    state <= WAIT_GROUP;

                end

                // =========================
                // Wait for all layers
                // =========================

                WAIT_GROUP: begin

                    if (&layer_done)

                        state <= REDUCE;

                end

                // =========================
                // Partial-sum reduction
                // =========================

                REDUCE: begin

                    reduction_cycles <=
                        reduction_cycles+1;

                    groups_executed <=
                        groups_executed+1;

                    for (i = 0; i < TILE; i = i+1)
                        for (j = 0; j < TILE; j = j+1)
                        begin

                            if (ti*TILE+i < M &&
                                tj*TILE+j < N)
                            begin

                                if (kg == 0)

                                    C[ti*TILE+i][tj*TILE+j]
                                        <= reduced[i][j];

                                else

                                    C[ti*TILE+i][tj*TILE+j]
                                        <=
                                    C[ti*TILE+i][tj*TILE+j]
                                        + reduced[i][j];

                            end

                        end

                    // Select next K group

                    if (kg < GROUPS-1) begin

                        kg <= kg+1;

                        state <= START_GROUP;

                    end

                    else begin

                        kg <= 0;

                        // Next output column tile

                        if (tj < NT-1) begin

                            tj <= tj+1;

                            state <= START_GROUP;

                        end

                        // Next output row tile

                        else if (ti < MT-1) begin

                            tj <= 0;

                            ti <= ti+1;

                            state <= START_GROUP;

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