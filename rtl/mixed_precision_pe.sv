`timescale 1ns/1ps

module mixed_precision_pe (
    input wire clk,
    input wire rst,
    input wire clear,
    input wire enable,

    input wire [1:0] precision,
    input wire [2:0] valid_lanes,

    input wire [15:0] a_in,
    input wire [15:0] b_in,

    output reg [15:0] a_out,
    output reg [15:0] b_out,

    output reg signed [63:0] accumulator
);

    localparam INT4  = 2'b00;
    localparam INT8  = 2'b01;
    localparam INT16 = 2'b10;

    function automatic signed [63:0] packed_mac;

        input [15:0] a;
        input [15:0] b;
        input [1:0] mode;
        input [2:0] lanes;

        reg signed [3:0] a4;
        reg signed [3:0] b4;

        reg signed [7:0] a8;
        reg signed [7:0] b8;

        reg signed [15:0] a16;
        reg signed [15:0] b16;

        reg signed [7:0] product4;
        reg signed [15:0] product8;
        reg signed [31:0] product16;

        reg signed [63:0] sum;

        integer l;

        begin

            sum = 0;

            case (mode)

                // Four signed INT4 multiplications

                INT4: begin

                    for (l = 0; l < 4; l = l + 1) begin

                        if (l < lanes) begin

                            a4 = a[l*4 +: 4];
                            b4 = b[l*4 +: 4];

                            product4 = a4 * b4;

                            sum = sum + product4;

                        end

                    end

                end

                // Two signed INT8 multiplications

                INT8: begin

                    for (l = 0; l < 2; l = l + 1) begin

                        if (l < lanes) begin

                            a8 = a[l*8 +: 8];
                            b8 = b[l*8 +: 8];

                            product8 = a8 * b8;

                            sum = sum + product8;

                        end

                    end

                end

                // One signed INT16 multiplication

                default: begin

                    if (lanes != 0) begin

                        a16 = a;
                        b16 = b;

                        product16 = a16 * b16;

                        sum = sum + product16;

                    end

                end

            endcase

            packed_mac = sum;

        end

    endfunction

    always @(posedge clk) begin

        if (rst || clear) begin

            a_out <= 0;
            b_out <= 0;
            accumulator <= 0;

        end

        else if (enable) begin

            // Systolic data propagation

            a_out <= a_in;
            b_out <= b_in;

            // Packed multiply-accumulate

            accumulator <= accumulator +
                packed_mac(
                    a_in,
                    b_in,
                    precision,
                    valid_lanes
                );

        end

    end

endmodule