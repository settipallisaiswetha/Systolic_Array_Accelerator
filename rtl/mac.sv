module mac (
    input logic clk,
    input logic rst,
    input logic en,

    input logic [7:0] a,
    input logic [7:0] b,

    output logic [31:0] acc
);

    logic [15:0] product;

    // Combinational multiplication
    assign product = a * b;

    // Sequential accumulation
    always_ff @(posedge clk or posedge rst) begin
        if (rst)
            acc <= 32'b0;
        else if (en)
            acc <= acc + {16'b0, product};
    end

endmodule