`timescale 1ns/1ps

module sparse_pe (
    input wire clk,
    input wire rst,
    input wire clear,
    input wire enable,
    input wire valid,

    input wire signed [7:0] a_in,
    input wire signed [7:0] b_in,

    output reg signed [7:0] a_out,
    output reg signed [7:0] b_out,

    output reg signed [63:0] accumulator,

    output reg [31:0] executed_macs,
    output reg [31:0] skipped_macs
);

    wire signed [15:0] product;

    // Operand isolation for zero-valued operands

    wire nonzero;

    assign nonzero =
        valid && (a_in != 0) && (b_in != 0);

    wire signed [7:0] mac_a;
    wire signed [7:0] mac_b;

    assign mac_a = nonzero ? a_in : 8'sd0;
    assign mac_b = nonzero ? b_in : 8'sd0;

    assign product = mac_a * mac_b;

    always @(posedge clk) begin

        if (rst || clear) begin

            a_out <= 0;
            b_out <= 0;

            accumulator <= 0;

            executed_macs <= 0;
            skipped_macs <= 0;

        end

        else if (enable) begin

            // Forward data through systolic array

            a_out <= a_in;
            b_out <= b_in;

            if (valid) begin

                if (nonzero) begin

                    accumulator <= accumulator + product;

                    executed_macs <= executed_macs + 1;

                end

                else begin

                    // Skip unnecessary multiplication

                    skipped_macs <= skipped_macs + 1;

                end

            end

        end

    end

endmodule