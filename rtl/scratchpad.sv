`timescale 1ns/1ps

module scratchpad #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH = 1024,
    parameter ADDR_WIDTH =
        (DEPTH > 1) ? $clog2(DEPTH) : 1
)(
    input wire clk,

    // Write port
    input wire wr_en,
    input wire [ADDR_WIDTH-1:0] wr_addr,
    input wire [DATA_WIDTH-1:0] wr_data,

    // Read port
    input wire rd_en,
    input wire [ADDR_WIDTH-1:0] rd_addr,
    output reg [DATA_WIDTH-1:0] rd_data
);

    // Memory storage
    reg [DATA_WIDTH-1:0] mem [0:DEPTH-1];

    always @(posedge clk) begin

        // Write operation
        if (wr_en && wr_addr < DEPTH)
            mem[wr_addr] <= wr_data;

        // Synchronous read operation
        if (rd_en && rd_addr < DEPTH)
            rd_data <= mem[rd_addr];

    end

endmodule