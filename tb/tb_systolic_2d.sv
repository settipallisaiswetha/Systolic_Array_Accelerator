`timescale 1ns/1ps

module tb_systolic_2d;

    logic clk = 0;
    logic rst, en;

    logic [7:0] a0, a1;
    logic [7:0] b0, b1;

    logic [31:0] c00, c01;
    logic [31:0] c10, c11;

    systolic_2d dut (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a0(a0),
        .a1(a1),
        .b0(b0),
        .b1(b1),
        .c00(c00),
        .c01(c01),
        .c10(c10),
        .c11(c11)
    );

    always #5 clk = ~clk;

    initial begin

        $dumpfile("results/systolic_2d.vcd");
        $dumpvars(0, tb_systolic_2d);

        // Reset
        rst = 1;
        en = 0;
        a0 = 0;
        a1 = 0;
        b0 = 0;
        b1 = 0;

        #10;

        rst = 0;
        en = 1;

        // Cycle 1
        a0 = 2;
        a1 = 0;
        b0 = 1;
        b1 = 0;
        #10;

        // Cycle 2
        a0 = 3;
        a1 = 4;
        b0 = 3;
        b1 = 2;
        #10;

        // Cycle 3
        a0 = 0;
        a1 = 5;
        b0 = 0;
        b1 = 4;
        #10;

        // Cycle 4: Drain pipeline
        a0 = 0;
        a1 = 0;
        b0 = 0;
        b1 = 0;
        #10;

        en = 0;

        $display("Result Matrix:");
        $display("%0d %0d", c00, c01);
        $display("%0d %0d", c10, c11);

        if (c00 !== 32'd11 ||
            c01 !== 32'd16 ||
            c10 !== 32'd19 ||
            c11 !== 32'd28)
            $fatal(1, "TEST FAILED");

        $display("2D SYSTOLIC ARRAY TEST PASSED");

        #10;
        $finish;

    end

endmodule