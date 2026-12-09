`timescale 1ns/1ps

module tb_pe;

    logic clk = 0;
    logic rst;
    logic en;

    logic [7:0] a_in, b_in;
    logic [7:0] a_out, b_out;
    logic [31:0] acc;

    // Instantiate Processing Element
    pe dut (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a_in(a_in),
        .b_in(b_in),
        .a_out(a_out),
        .b_out(b_out),
        .acc(acc)
    );

    // Clock generation
    always #5 clk = ~clk;

    initial begin

        $dumpfile("results/pe.vcd");
        $dumpvars(0, tb_pe);

        // Reset
        rst = 1;
        en = 0;
        a_in = 0;
        b_in = 0;

        #10;

        if (acc !== 32'd0 ||
            a_out !== 8'd0 ||
            b_out !== 8'd0)
            $fatal(1, "RESET FAILED");

        rst = 0;
        en = 1;

        // Test 1
        a_in = 3;
        b_in = 4;
        #10;

        if (acc !== 32'd12 ||
            a_out !== 8'd3 ||
            b_out !== 8'd4)
            $fatal(1, "TEST 1 FAILED");

        $display("TEST 1 PASSED: acc = %0d", acc);

        // Test 2
        a_in = 5;
        b_in = 2;
        #10;

        if (acc !== 32'd22 ||
            a_out !== 8'd5 ||
            b_out !== 8'd2)
            $fatal(1, "TEST 2 FAILED");

        $display("TEST 2 PASSED: acc = %0d", acc);

        // Test 3
        a_in = 2;
        b_in = 6;
        #10;

        if (acc !== 32'd34 ||
            a_out !== 8'd2 ||
            b_out !== 8'd6)
            $fatal(1, "TEST 3 FAILED");

        $display("TEST 3 PASSED: acc = %0d", acc);

        // Test 4: Disable PE
        en = 0;
        a_in = 10;
        b_in = 10;
        #10;

        if (acc !== 32'd34 ||
            a_out !== 8'd2 ||
            b_out !== 8'd6)
            $fatal(1, "ENABLE TEST FAILED");

        $display("TEST 4 PASSED: PE holds previous values");

        $display("ALL PE TESTS PASSED");

        $finish;

    end

endmodule