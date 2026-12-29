// MIT License, Copyright (c) 2026 Papilio Labs
// Board self-test of papilio_wishbone_ddr3 on the Papilio Retrocade: ddr3_bist_driver (Wishbone master) -> papilio_ddr3_wb (0xA000)
// and papilio_hdmi_wb (0x2000, text) for the result screen.
module top (
    input  wire clk_27mhz,
    output wire       O_tmds_clk_p, O_tmds_clk_n,
    output wire [2:0] O_tmds_data_p, O_tmds_data_n,
    inout  wire [15:0] DDR3_DQ,
    inout  wire [1:0]  DDR3_DQS,
    output wire [13:0] DDR3_A,
    output wire [2:0]  DDR3_BA,
    output wire        DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output wire [1:0]  DDR3_DM
);
    wire clk = clk_27mhz;
    reg [19:0] por = 20'd0;
    reg        rst = 1'b1;
    always @(posedge clk) begin
        if (por != 20'hFFFFF) por <= por + 20'd1; else rst <= 1'b0;
    end

    wire [15:0] adr; wire [31:0] dat_m2s, dat_s_dd, dat_s_hd;
    wire we, cyc, stb, sel_dd, sel_hd, ack_dd, ack_hd;
    wire ack = sel_dd ? ack_dd : ack_hd;
    wire [31:0] dat_s2m = sel_dd ? dat_s_dd : dat_s_hd;

    ddr3_bist_driver u_bist (
        .clk(clk), .rst(rst), .wb_adr(adr), .wb_dat_o(dat_m2s), .wb_dat_i(dat_s2m), .wb_we(we),
        .wb_cyc(cyc), .wb_stb(stb), .sel_ddr3(sel_dd), .sel_hdmi(sel_hd), .wb_ack(ack));

    papilio_ddr3_wb #(.BASE_ADDR(16'hA000)) u_ddr3 (
        .clk(clk), .rst(rst), .wb_adr_i(adr), .wb_dat_i(dat_m2s), .wb_sel_i(4'hF), .wb_dat_o(dat_s_dd), .wb_we_i(we),
        .wb_cyc_i(cyc & sel_dd), .wb_stb_i(stb & sel_dd), .wb_ack_o(ack_dd),
        .fclk_in(1'b0), .pclk_in(1'b0), .pll_lock_in(1'b0), .pclk(),
        .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
        .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM));

    papilio_hdmi_wb #(.BASE_ADDR(16'h2000)) u_hdmi (
        .clk(clk), .rst(rst), .wb_adr_i(adr), .wb_dat_i(dat_m2s), .wb_dat_o(dat_s_hd), .wb_sel_i(4'hF), .wb_we_i(we),
        .wb_cyc_i(cyc & sel_hd), .wb_stb_i(stb & sel_hd), .wb_ack_o(ack_hd),
        .O_tmds_clk_p(O_tmds_clk_p), .O_tmds_clk_n(O_tmds_clk_n), .O_tmds_data_p(O_tmds_data_p), .O_tmds_data_n(O_tmds_data_n));
endmodule
