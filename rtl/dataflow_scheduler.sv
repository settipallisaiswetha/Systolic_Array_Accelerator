`timescale 1ns/1ps

module dataflow_scheduler #(
    parameter TILE = 4
)(
    input wire [31:0] M,
    input wire [31:0] K,
    input wire [31:0] N,

    // 00 = OS
    // 01 = WS
    // 10 = IS
    // 11 = AUTO

    input wire [1:0] requested_mode,

    output reg [1:0] selected_mode,

    output reg [63:0] os_cost,
    output reg [63:0] ws_cost,
    output reg [63:0] is_cost,

    output reg [63:0] selected_cost
);

    localparam OS   = 2'b00;
    localparam WS   = 2'b01;
    localparam IS   = 2'b10;
    localparam AUTO = 2'b11;

    reg [63:0] mt;
    reg [63:0] kt;
    reg [63:0] nt;

    reg [63:0] a_size;
    reg [63:0] b_size;
    reg [63:0] c_size;

    always @(*) begin

        mt = (M+TILE-1)/TILE;
        kt = (K+TILE-1)/TILE;
        nt = (N+TILE-1)/TILE;

        a_size = 64'd1*M*K;
        b_size = 64'd1*K*N;
        c_size = 64'd1*M*N;

        // Output-stationary traffic

        os_cost = a_size*nt
                + b_size*mt
                + 8*c_size;

        // Weight-stationary traffic

        ws_cost = a_size*nt
                + b_size
                + 8*c_size*(2*kt-1);

        // Input-stationary traffic

        is_cost = a_size
                + b_size*mt
                + 8*c_size*(2*kt-1);

        // Automatic selection

        if (requested_mode == AUTO) begin

            if (os_cost <= ws_cost &&
                os_cost <= is_cost)

                selected_mode = OS;

            else if (ws_cost <= is_cost)

                selected_mode = WS;

            else

                selected_mode = IS;

        end

        else begin

            selected_mode = requested_mode;

        end

        case (selected_mode)

            OS: selected_cost = os_cost;

            WS: selected_cost = ws_cost;

            IS: selected_cost = is_cost;

            default: selected_cost = os_cost;

        endcase

    end

endmodule