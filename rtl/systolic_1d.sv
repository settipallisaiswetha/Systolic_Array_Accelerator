module systolic_1d (
    input logic clk,
    input logic rst,
    input logic en,

    input logic [7:0] a_in,
    input logic [7:0] b0,
    input logic [7:0] b1,

    output logic [31:0] acc0,
    output logic [31:0] acc1
);

    logic [7:0] a_link;

    // Processing Element 0
    pe pe0 (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a_in),
        .b_in(b0),
        .a_out(a_link),
        .b_out(),
        .acc(acc0)
    );

    // Processing Element 1
    pe pe1 (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a_link),
        .b_in(b1),
        .a_out(),
        .b_out(),
        .acc(acc1)
    );

endmodule