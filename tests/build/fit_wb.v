// Fit test of papilio_ddr3_wb inside the papilio-project-template bus (single extended-tier device, 0xA000).
module top (
    input  wire clk_27mhz,
    input  wire spi_sclk, input wire spi_mosi, output wire spi_miso, input wire spi_cs_n,
    inout  wire [15:0] DDR3_DQ, inout wire [1:0] DDR3_DQS,
    output wire [13:0] DDR3_A, output wire [2:0] DDR3_BA,
    output wire DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output wire [1:0] DDR3_DM
);
    wire clk = clk_27mhz;
    localparam NUM_SLOTS = 1;
    wire rst;
    `include "pwb_bus_wires.vh"
    pwb_wb_system #(.NUM_SLOTS(NUM_SLOTS)) bus (
        .clk(clk), .rst_o(rst), .spi_sclk(spi_sclk), .spi_mosi(spi_mosi), .spi_miso(spi_miso), .spi_cs_n(spi_cs_n),
        `PWB_SLOT_PORTS
        ,`PWB_EXT_PORTS
    );
    `SLOT_CONNECT(0, wb_register_block, slot0_sys));
    `EXT_CONNECT(papilio_ddr3_wb #(.BASE_ADDR(16'hA000)), u_ddr3),
        .fclk_in(1'b0), .pclk_in(1'b0), .pll_lock_in(1'b0), .pclk(),
        .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
        .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
    );
endmodule

// Stand-in for the template's slot 0 block (one read/write register), so the fit test stands alone.
module wb_register_block (
    input wire clk, input wire rst, input wire [15:0] wb_adr_i, input wire [31:0] wb_dat_i, output reg [31:0] wb_dat_o,
    input wire [3:0] wb_sel_i, input wire wb_we_i, input wire wb_cyc_i, input wire wb_stb_i, output reg wb_ack_o
);
    always @(posedge clk) begin
        wb_ack_o <= wb_cyc_i && wb_stb_i && !wb_ack_o;
        if (wb_cyc_i && wb_stb_i && wb_we_i) wb_dat_o <= wb_dat_i;
    end
endmodule
