`timescale 1ns/1ps

module tb_banked_scratchpad;

    parameter DATA_WIDTH = 8;
    parameter DEPTH = 1024;
    parameter BANKS = 4;

    localparam ADDR_WIDTH =
        (DEPTH > 1) ? $clog2(DEPTH) : 1;

    reg clk;

    reg wr_en;
    reg [ADDR_WIDTH-1:0] wr_addr;
    reg [DATA_WIDTH-1:0] wr_data;

    reg rd_en;
    reg [ADDR_WIDTH-1:0] rd_base_addr;

    wire [DATA_WIDTH-1:0]
        rd_data [0:BANKS-1];

    wire [BANKS-1:0] rd_valid;

    reg [DATA_WIDTH-1:0]
        expected [0:DEPTH-1];

    integer i, j;
    integer addr;

    integer checked_values;
    integer read_requests;

    banked_scratchpad #(
        .DATA_WIDTH(DATA_WIDTH),
        .DEPTH(DEPTH),
        .BANKS(BANKS)
    ) dut (
        .clk(clk),
        .wr_en(wr_en),
        .wr_addr(wr_addr),
        .wr_data(wr_data),
        .rd_en(rd_en),
        .rd_base_addr(rd_base_addr),
        .rd_data(rd_data),
        .rd_valid(rd_valid)
    );

    // Clock generation
    initial clk = 0;
    always #5 clk = ~clk;

    initial begin

        wr_en = 0;
        wr_addr = 0;
        wr_data = 0;

        rd_en = 0;
        rd_base_addr = 0;

        checked_values = 0;
        read_requests = 0;

        // Initialize every memory location

        for (i = 0; i < DEPTH; i = i+1) begin

            @(negedge clk);

            wr_en = 1;
            wr_addr = i;
            wr_data = $urandom;

            expected[i] = wr_data;

        end

        @(negedge clk);
        wr_en = 0;

        $display("Memory initialization complete");

        // Test every possible base address

        for (i = 0; i < DEPTH; i = i+1) begin

            @(negedge clk);

            rd_en = 1;
            rd_base_addr = i;

            @(posedge clk);
            #1;

            read_requests = read_requests + 1;

            for (j = 0; j < BANKS; j = j+1)
            begin

                addr = i+j;

                if (addr < DEPTH) begin

                    if (rd_valid[j] !== 1'b1)
                        $fatal(1, "Valid bit error");

                    if (rd_data[j] !== expected[addr])
                    begin

                        $display("Address = %0d", addr);

                        $display("Expected = %0d",
                                 expected[addr]);

                        $display("Actual = %0d",
                                 rd_data[j]);

                        $fatal(1, "Memory mismatch");

                    end

                    checked_values =
                        checked_values + 1;

                end

                else begin

                    if (rd_valid[j] !== 1'b0)
                        $fatal(1, "Boundary error");

                    if (rd_data[j] !== 0)
                        $fatal(1, "Invalid lane error");

                end

            end

            if ((i+1) % 256 == 0)
                $display("Verified %0d read requests",
                         i+1);

        end

        // Check disabled reads

        @(negedge clk);
        rd_en = 0;

        @(posedge clk);
        #1;

        if (rd_valid !== 0)
            $fatal(1, "Read enable error");

        $display("Read enable test PASSED");
        $display("Boundary tests PASSED");
        $display("Unaligned reads PASSED");

        $display("==============================");

        $display("BANKED SCRATCHPAD VERIFIED");

        $display("Number of banks = %0d", BANKS);

        $display("Memory depth = %0d", DEPTH);

        $display("Read requests = %0d",
                 read_requests);

        $display("Values verified = %0d",
                 checked_values);

        $display("Peak bandwidth = %0d bytes/cycle",
                 BANKS*DATA_WIDTH/8);

        $display("ALL TESTS PASSED");

        $display("==============================");

        $finish;

    end

    initial begin

        #1000000;

        $fatal(1, "Simulation timeout");

    end

endmodule