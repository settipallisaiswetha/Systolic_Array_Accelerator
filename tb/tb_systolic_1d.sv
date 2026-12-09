`timescale 1ns/1ps

module tb_systolic_1d;

    logic clk = 0;
    logic rst, en;

    logic [7:0] a_in, b0, b1;
    logic [31:0] acc0, acc1;

    systolic_1d dut (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a_in),
        .b0(b0),
        .b1(b1),
        .acc0(acc0),
        .acc1(acc1)
    );

    always #5 clk = ~clk;

    initial begin

        $dumpfile("results/systolic_1d.vcd");
        $dumpvars(0, tb_systolic_1d);

        rst = 1;
        en = 0;
        a_in = 0;
        b0 = 0;
        b1 = 0;

        #10;

        rst = 0;
        en = 1;

        // Cycle 1
        a_in = 2;
        b0 = 1;
        b1 = 0;
        #10;

        // Cycle 2
        a_in = 3;
        b0 = 3;
        b1 = 2;
        #10;

        // Cycle 3
        a_in = 0;
        b0 = 0;
        b1 = 4;
        #10;

        en = 0;

        $display("PE0 result = %0d", acc0);
        $display("PE1 result = %0d", acc1);

        if (acc0 !== 32'd11 || acc1 !== 32'd16)
            $fatal(1, "TEST FAILED");

        $display("1D SYSTOLIC ARRAY TEST PASSED");

        #10;
        $finish;

    end

endmodule