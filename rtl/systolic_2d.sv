module systolic_2d (
    input logic clk,
    input logic rst,
    input logic en,

    input logic [7:0] a0, a1,
    input logic [7:0] b0, b1,

    output logic [31:0] c00, c01,
    output logic [31:0] c10, c11
);

    // Horizontal interconnections
    logic [7:0] a_link_0;
    logic [7:0] a_link_1;

    // Vertical interconnections
    logic [7:0] b_link_0;
    logic [7:0] b_link_1;

    // Top-left PE
    pe pe00 (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a0),
        .b_in(b0),
        .a_out(a_link_0),
        .b_out(b_link_0),
        .acc(c00)
    );

    // Top-right PE
    pe pe01 (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a_link_0),
        .b_in(b1),
        .a_out(),
        .b_out(b_link_1),
        .acc(c01)
    );

    // Bottom-left PE
    pe pe10 (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a1),
        .b_in(b_link_0),
        .a_out(a_link_1),
        .b_out(),
        .acc(c10)
    );

    // Bottom-right PE
    pe pe11 (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a_link_1),
        .b_in(b_link_1),
        .a_out(),
        .b_out(),
        .acc(c11)
    );

endmodule