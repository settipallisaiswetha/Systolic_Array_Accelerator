module pe (
    input logic clk,
    input logic rst,
    input logic en,

    input logic [7:0] a_in,
    input logic [7:0] b_in,

    output logic [7:0] a_out,
    output logic [7:0] b_out,
    output logic [31:0] acc
);

    // Instantiate our existing MAC unit
    mac mac_unit (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a(a_in),
        .b(b_in),
        .acc(acc)
    );

    // Forwarding registers
    always_ff @(posedge clk or posedge rst) begin

        if (rst) begin
            a_out <= 8'b0;
            b_out <= 8'b0;
        end

        else if (en) begin
            a_out <= a_in;
            b_out <= b_in;
        end

    end

endmodule