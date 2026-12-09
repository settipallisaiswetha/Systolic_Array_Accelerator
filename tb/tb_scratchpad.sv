`timescale 1ns/1ps

module tb_scratchpad;

    parameter DATA_WIDTH = 8;
    parameter DEPTH = 1024;
    parameter ADDR_WIDTH = $clog2(DEPTH);

    reg clk;

    reg wr_en;
    reg [ADDR_WIDTH-1:0] wr_addr;
    reg [DATA_WIDTH-1:0] wr_data;

    reg rd_en;
    reg [ADDR_WIDTH-1:0] rd_addr;
    wire [DATA_WIDTH-1:0] rd_data;

    reg [DATA_WIDTH-1:0] expected [0:DEPTH-1];

    integer i;
    integer passed;

    scratchpad #(
        .DATA_WIDTH(DATA_WIDTH),
        .DEPTH(DEPTH)
    ) dut (
        .clk(clk),
        .wr_en(wr_en),
        .wr_addr(wr_addr),
        .wr_data(wr_data),
        .rd_en(rd_en),
        .rd_addr(rd_addr),
        .rd_data(rd_data)
    );

    // Clock generation
    initial clk = 0;
    always #5 clk = ~clk;

    initial begin

        wr_en = 0;
        wr_addr = 0;
        wr_data = 0;

        rd_en = 0;
        rd_addr = 0;

        passed = 0;

        // Write random data to every memory location

        for (i = 0; i < DEPTH; i = i+1) begin

            @(negedge clk);

            wr_en = 1;
            wr_addr = i;
            wr_data = $urandom_range(255, 0);

            expected[i] = wr_data;

        end

        @(negedge clk);
        wr_en = 0;

        $display("Memory write operations completed");

        // Read and verify every memory location

        for (i = 0; i < DEPTH; i = i+1) begin

            @(negedge clk);

            rd_en = 1;
            rd_addr = i;

            @(posedge clk);
            #1;

            if (rd_data !== expected[i]) begin

                $display("ERROR at address %0d", i);

                $display("Expected = %0d",
                         expected[i]);

                $display("Actual = %0d",
                         rd_data);

                $fatal(1, "Memory mismatch");

            end

            passed = passed + 1;

            if ((passed % 256) == 0)
                $display("Verified %0d addresses",
                         passed);

        end

        // Simultaneous read and write to same address

        @(negedge clk);

        wr_en = 1;
        wr_addr = 0;
        wr_data = expected[0] ^ 8'hFF;

        rd_en = 1;
        rd_addr = 0;

        @(posedge clk);
        #1;

        if (rd_data !== expected[0])
            $fatal(1, "Old data read failed");

        expected[0] = wr_data;

        @(negedge clk);

        wr_en = 0;

        @(posedge clk);
        #1;

        if (rd_data !== expected[0])
            $fatal(1, "Updated data read failed");

        $display("Simultaneous read/write test PASSED");

        // Verify read-enable behavior

        @(negedge clk);

        rd_en = 0;
        rd_addr = 1;

        @(posedge clk);
        #1;

        if (rd_data !== expected[0])
            $fatal(1, "Read enable test failed");

        $display("Read enable test PASSED");

        $display("==============================");
        $display("SCRATCHPAD VERIFICATION COMPLETE");
        $display("Data width = %0d bits", DATA_WIDTH);
        $display("Memory depth = %0d", DEPTH);
        $display("Address width = %0d bits", ADDR_WIDTH);
        $display("Addresses verified = %0d", passed);
        $display("ALL SCRATCHPAD TESTS PASSED");
        $display("==============================");

        $finish;

    end

    initial begin
        #1000000;
        $fatal(1, "Simulation timeout");
    end

endmodule