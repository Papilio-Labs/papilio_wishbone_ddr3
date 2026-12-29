// MIT License, Copyright (c) 2026 Papilio Labs
// Fit-test top for raw mode: papilio_ddr3_init alone (PHY + PLL + training + self test), user port idle apart from a keep-alive read.
module fit_raw (
    input  wire clk_27mhz,
    output wire led,
    inout  wire [15:0] DDR3_DQ,
    inout  wire [1:0]  DDR3_DQS,
    output wire [13:0] DDR3_A,
    output wire [2:0]  DDR3_BA,
    output wire        DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output wire [1:0]  DDR3_DM
);
wire pclk, init_done, rd_valid; wire [15:0] rd_word; wire [4:0] rd_tag; wire [127:0] d128;
wire [2:0] s0, s1; wire [1:0] rl; wire [9:0] att;
reg [15:0] cnt = 16'd0;
always @(posedge pclk) cnt <= cnt + 16'd1;
papilio_ddr3_init u_init (
    .clk27(clk_27mhz), .resetn(1'b1), .fclk_in(1'b0), .pclk_in(1'b0), .pll_lock_in(1'b0), .pclk(pclk), .pll_lock(), .retrain(1'b0),
    .u_op(cnt[15:5] == 11'd0 && cnt[4:3] == 2'd0 ? (cnt[2:0] == 3'd0 ? 3'b011 : cnt[2:0] == 3'd3 ? 3'b101 : 3'b111) : 3'b111),
    .u_ba(3'd1), .u_a(cnt[2:0] == 3'd3 ? 13'h1400 : 13'd5), .u_din(cnt), .u_be(2'b11), .u_tag(5'd0),
    .rd_valid(rd_valid), .rd_tag(rd_tag), .rd_word(rd_word), .rd_dout128(d128),
    .init_done(init_done), .slot0(s0), .slot1(s1), .rl(rl), .attempts(att), .stop_ph(), .wr_early(), .eye(), .wstep(), .phy_ready(),
    .timeout(), .selftest_fail(),
    .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
    .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
);
reg [15:0] chk = 16'd0;
always @(posedge pclk) if (rd_valid) chk <= chk ^ rd_word ^ d128[15:0] ^ {s0, s1, rl, att[6:0]};
assign led = ^chk;
endmodule
