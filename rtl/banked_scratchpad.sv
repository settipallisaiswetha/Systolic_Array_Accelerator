`timescale 1ns/1ps

module banked_scratchpad #(
    parameter DATA_WIDTH = 8,
    parameter DEPTH = 1024,
    parameter BANKS = 4,

    parameter ADDR_WIDTH =
        (DEPTH > 1) ? $clog2(DEPTH) : 1
)(
    input wire clk,

    // Single host write port
    input wire wr_en,
    input wire [ADDR_WIDTH-1:0] wr_addr,
    input wire [DATA_WIDTH-1:0] wr_data,

    // Parallel read interface
    input wire rd_en,
    input wire [ADDR_WIDTH-1:0] rd_base_addr,

    output wire [DATA_WIDTH-1:0]
        rd_data [0:BANKS-1],

    output reg [BANKS-1:0] rd_valid
);

    localparam BANK_DEPTH =
        (DEPTH + BANKS - 1) / BANKS;

    localparam BANK_ADDR_WIDTH =
        (BANK_DEPTH > 1) ?
        $clog2(BANK_DEPTH) : 1;

    // Individual bank interfaces

    reg bank_rd_en [0:BANKS-1];

    reg [BANK_ADDR_WIDTH-1:0]
        bank_rd_addr [0:BANKS-1];

    wire [DATA_WIDTH-1:0]
        bank_rd_data [0:BANKS-1];

    reg [BANKS-1:0] valid_next;

    integer lane_bank [0:BANKS-1];

    integer lane_bank_reg [0:BANKS-1];

    integer i;
    integer q;
    integer address;
    integer bank_id;

    // Generate independent memory banks

    genvar b;

    generate

        for (b = 0; b < BANKS; b = b+1) begin : BANK

            wire bank_wr_en;

            wire [BANK_ADDR_WIDTH-1:0]
                bank_wr_addr;

            assign bank_wr_en =
                wr_en &&
                (wr_addr < DEPTH) &&
                ((wr_addr % BANKS) == b);

            assign bank_wr_addr =
                wr_addr / BANKS;

            scratchpad #(
                .DATA_WIDTH(DATA_WIDTH),
                .DEPTH(BANK_DEPTH)
            ) bank_mem (
                .clk(clk),

                .wr_en(bank_wr_en),
                .wr_addr(bank_wr_addr),
                .wr_data(wr_data),

                .rd_en(bank_rd_en[b]),
                .rd_addr(bank_rd_addr[b]),
                .rd_data(bank_rd_data[b])
            );

        end

    endgenerate

    // Address generation and bank selection

    always @(*) begin

        valid_next = 0;
        address = 0;
        bank_id = 0;

        for (i = 0; i < BANKS; i = i+1) begin

            bank_rd_en[i] = 0;
            bank_rd_addr[i] = 0;
            lane_bank[i] = 0;

        end

        for (i = 0; i < BANKS; i = i+1) begin

            address = rd_base_addr + i;

            if (rd_en && address < DEPTH) begin

                bank_id = address % BANKS;

                bank_rd_en[bank_id] = 1;

                bank_rd_addr[bank_id] =
                    address / BANKS;

                lane_bank[i] = bank_id;

                valid_next[i] = 1;

            end

        end

    end

    // Register routing information to match
    // synchronous memory read latency

    always @(posedge clk) begin

        rd_valid <= valid_next;

        for (q = 0; q < BANKS; q = q+1)
            lane_bank_reg[q] <= lane_bank[q];

    end

    // Route bank outputs to the correct lanes

    genvar l;

    generate

        for (l = 0; l < BANKS; l = l+1)
        begin : OUTPUT_LANE

            assign rd_data[l] =
                rd_valid[l] ?
                bank_rd_data[lane_bank_reg[l]] :
                {DATA_WIDTH{1'b0}};

        end

    endgenerate

endmodule