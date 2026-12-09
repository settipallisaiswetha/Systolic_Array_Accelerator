`timescale 1ns/1ps

module multi_dataflow_engine #(
    parameter TILE = 4
)(
    input wire clk,
    input wire rst,
    input wire start,

    input wire [1:0] mode,

    input wire [7:0] A [0:TILE-1][0:TILE-1],
    input wire [7:0] B [0:TILE-1][0:TILE-1],

    output reg [31:0] C [0:TILE-1][0:TILE-1],

    output wire busy,
    output wire done,

    output reg [31:0] total_cycles
);

    // Dataflow modes

    localparam OS = 2'b00;
    localparam WS = 2'b01;
    localparam IS = 2'b10;

    // FSM states

    localparam IDLE    = 2'd0;
    localparam COMPUTE = 2'd1;
    localparam DONE    = 2'd2;

    localparam COMPUTE_CYCLES = 3*TILE-2;

    reg [1:0] state;
    reg [1:0] active_mode;

    integer cycle;
    integer i, j;
    integer r, c;

    // Operand storage

    reg [7:0] A_reg [0:TILE-1][0:TILE-1];
    reg [7:0] B_reg [0:TILE-1][0:TILE-1];

    // Shared pipeline registers

    reg [7:0] a_pipe [0:TILE-1][0:TILE-1];
    reg [7:0] b_pipe [0:TILE-1][0:TILE-1];

    reg [31:0] psum_pipe
        [0:TILE-1][0:TILE-1];

    // Configurable PE inputs

    reg [7:0] a_input [0:TILE-1][0:TILE-1];
    reg [7:0] b_input [0:TILE-1][0:TILE-1];

    reg [31:0] psum_input
        [0:TILE-1][0:TILE-1];

    reg [31:0] psum_next
        [0:TILE-1][0:TILE-1];

    assign busy = (state == COMPUTE);
    assign done = (state == DONE);

    // =====================================
    // Shared signed MAC function
    // =====================================

    function automatic [31:0] signed_mac;

        input [7:0] a;
        input [7:0] b;
        input [31:0] psum;

        reg signed [15:0] product;
        reg signed [31:0] extended_product;

        begin

            product = $signed(a)*$signed(b);

            extended_product = product;

            signed_mac =
                $signed(psum)+extended_product;

        end

    endfunction

    // =====================================
    // Configurable PE routing
    // =====================================

    always @(*) begin

        for (r = 0; r < TILE; r = r+1)
            for (c = 0; c < TILE; c = c+1)
            begin

                a_input[r][c] = 0;
                b_input[r][c] = 0;
                psum_input[r][c] = 0;

                case (active_mode)

                    // =====================
                    // OUTPUT STATIONARY
                    // =====================

                    OS: begin

                        // A moves right

                        if (c == 0) begin

                            if (cycle >= r &&
                                cycle-r < TILE)

                                a_input[r][c] =
                                    A_reg[r][cycle-r];

                        end

                        else

                            a_input[r][c] =
                                a_pipe[r][c-1];

                        // B moves down

                        if (r == 0) begin

                            if (cycle >= c &&
                                cycle-c < TILE)

                                b_input[r][c] =
                                    B_reg[cycle-c][c];

                        end

                        else

                            b_input[r][c] =
                                b_pipe[r-1][c];

                        // Partial sum stays local

                        psum_input[r][c] =
                            psum_pipe[r][c];

                    end

                    // =====================
                    // WEIGHT STATIONARY
                    // =====================

                    WS: begin

                        // A moves right

                        if (c == 0) begin

                            if (cycle >= r &&
                                cycle-r < TILE)

                                a_input[r][c] =
                                    A_reg[cycle-r][r];

                        end

                        else

                            a_input[r][c] =
                                a_pipe[r][c-1];

                        // B remains stationary

                        b_input[r][c] =
                            B_reg[r][c];

                        // Partial sum moves down

                        if (r > 0)

                            psum_input[r][c] =
                                psum_pipe[r-1][c];

                    end

                    // =====================
                    // INPUT STATIONARY
                    // =====================

                    IS: begin

                        // A remains stationary

                        a_input[r][c] =
                            A_reg[r][c];

                        // B moves down

                        if (r == 0) begin

                            if (cycle >= c &&
                                cycle-c < TILE)

                                b_input[r][c] =
                                    B_reg[c][cycle-c];

                        end

                        else

                            b_input[r][c] =
                                b_pipe[r-1][c];

                        // Partial sum moves right

                        if (c > 0)

                            psum_input[r][c] =
                                psum_pipe[r][c-1];

                    end

                    default: begin

                        a_input[r][c] = 0;
                        b_input[r][c] = 0;
                        psum_input[r][c] = 0;

                    end

                endcase

                // One shared MAC per PE

                psum_next[r][c] = signed_mac(
                    a_input[r][c],
                    b_input[r][c],
                    psum_input[r][c]
                );

            end

    end

    // =====================================
    // Sequential controller
    // =====================================

    always @(posedge clk or posedge rst) begin

        if (rst) begin

            state <= IDLE;
            active_mode <= OS;
            cycle <= 0;
            total_cycles <= 0;

            for (i = 0; i < TILE; i = i+1)
                for (j = 0; j < TILE; j = j+1)
                begin

                    A_reg[i][j] <= 0;
                    B_reg[i][j] <= 0;

                    a_pipe[i][j] <= 0;
                    b_pipe[i][j] <= 0;

                    psum_pipe[i][j] <= 0;
                    C[i][j] <= 0;

                end

        end

        else begin

            case (state)

                IDLE: begin

                    if (start) begin

                        // Latch selected dataflow

                        if (mode == 2'b11)
                            active_mode <= OS;
                        else
                            active_mode <= mode;

                        cycle <= 0;
                        total_cycles <= 0;

                        // Preload matrices

                        for (i = 0; i < TILE; i = i+1)
                            for (j = 0; j < TILE; j = j+1)
                            begin

                                A_reg[i][j] <= A[i][j];
                                B_reg[i][j] <= B[i][j];

                                a_pipe[i][j] <= 0;
                                b_pipe[i][j] <= 0;

                                psum_pipe[i][j] <= 0;
                                C[i][j] <= 0;

                            end

                        state <= COMPUTE;

                    end

                end

                COMPUTE: begin

                    total_cycles <= total_cycles+1;

                    // Advance all PE pipelines

                    for (i = 0; i < TILE; i = i+1)
                        for (j = 0; j < TILE; j = j+1)
                        begin

                            a_pipe[i][j] <=
                                a_input[i][j];

                            b_pipe[i][j] <=
                                b_input[i][j];

                            psum_pipe[i][j] <=
                                psum_next[i][j];

                        end

                    // =====================
                    // OS output collection
                    // =====================

                    if (active_mode == OS) begin

                        if (cycle ==
                            COMPUTE_CYCLES-1)

                            for (i = 0; i < TILE; i = i+1)
                                for (j = 0; j < TILE; j = j+1)

                                    C[i][j] <=
                                        psum_next[i][j];

                    end

                    // =====================
                    // WS output collection
                    // =====================

                    else if (active_mode == WS) begin

                        for (j = 0; j < TILE; j = j+1)
                        begin

                            if (cycle >= TILE-1+j &&
                                cycle-(TILE-1+j) < TILE)

                                C[cycle-(TILE-1+j)][j]
                                    <= psum_next[TILE-1][j];

                        end

                    end

                    // =====================
                    // IS output collection
                    // =====================

                    else if (active_mode == IS) begin

                        for (i = 0; i < TILE; i = i+1)
                        begin

                            if (cycle >= TILE-1+i &&
                                cycle-(TILE-1+i) < TILE)

                                C[i][cycle-(TILE-1+i)]
                                    <= psum_next[i][TILE-1];

                        end

                    end

                    // Completion

                    if (cycle == COMPUTE_CYCLES-1)

                        state <= DONE;

                    else

                        cycle <= cycle+1;

                end

                DONE: begin

                    state <= IDLE;

                end

                default: state <= IDLE;

            endcase

        end

    end

endmodule