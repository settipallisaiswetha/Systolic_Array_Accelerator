`timescale 1ns/1ps

module mac (
    input wire clk,
    input wire rst,
    input wire en,

    input wire signed [7:0] a,
    input wire signed [7:0] b,

    output reg signed [31:0] acc
);

    wire signed [15:0] product;
    wire signed [31:0] extended_product;

    // Signed multiplication
    assign product = a * b;

    // Sign extension from 16 bits to 32 bits
    assign extended_product =
        {{16{product[15]}}, product};

    // Signed accumulation
    always @(posedge clk or posedge rst) begin

        if (rst)
            acc <= 32'sd0;

        else if (en)
            acc <= acc + extended_product;

    end

endmodule