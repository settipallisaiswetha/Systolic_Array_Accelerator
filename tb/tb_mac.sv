`timescale 1ns/1ps

module tb_mac;

    logic clk = 0;
    logic rst;
    logic en;
    logic [7:0] a, b;
    logic [31:0] acc;

    // Instantiate MAC unit
    mac dut (
        .clk(clk),
        .rst(rst),
        .en(en),
        .a(a),
        .b(b),
        .acc(acc)
    );

    // Generate clock: period = 10 ns
    always #5 clk = ~clk;

    initial begin

        // Generate waveform file
        $dumpfile("results/mac.vcd");
        $dumpvars(0, tb_mac);

        // Reset
        rst = 1;
        en = 0;
        a = 0;
        b = 0;

        #10;
        rst = 0;
        en = 1;

        // First operation
        a = 3;
        b = 4;
        #10;

        // Second operation
        a = 5;
        b = 2;
        #10;

        // Third operation
        a = 2;
        b = 6;
        #10;

        en = 0;

        $display("Final accumulator = %0d", acc);

        if (acc == 32'd34)
            $display("TEST PASSED");
        else
            $fatal(1, "TEST FAILED");

        #10;
        $finish;

    end

endmodule