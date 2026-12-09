module systolic_array #(
    parameter ROWS = 4,
    parameter COLS = 4
)(
    input logic clk,
    input logic rst,
    input logic en,

    input wire [7:0] a_in [0:ROWS-1],
    input wire [7:0] b_in [0:COLS-1],

    output wire [31:0] c_out [0:ROWS-1][0:COLS-1]
);

    // Horizontal interconnections
    wire [7:0] a_link [0:ROWS-1][0:COLS];

    // Vertical interconnections
    wire [7:0] b_link [0:ROWS][0:COLS-1];

    genvar i, j;

    generate

        // Connect external A inputs
        for (i = 0; i < ROWS; i = i + 1) begin : A_INPUT
            assign a_link[i][0] = a_in[i];
        end

        // Connect external B inputs
        for (j = 0; j < COLS; j = j + 1) begin : B_INPUT
            assign b_link[0][j] = b_in[j];
        end

        // Generate the processing elements
        for (i = 0; i < ROWS; i = i + 1) begin : ROW
            for (j = 0; j < COLS; j = j + 1) begin : COL

                pe pe_inst (
                    .clk(clk),
                    .rst(rst),
                    .en(en),

                    .a_in(a_link[i][j]),
                    .b_in(b_link[i][j]),

                    .a_out(a_link[i][j+1]),
                    .b_out(b_link[i+1][j]),

                    .acc(c_out[i][j])
                );

            end
        end

    endgenerate

endmodule