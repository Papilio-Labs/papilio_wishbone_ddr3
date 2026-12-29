// MIT License, Copyright (c) 2026 Papilio Labs
// Fit-test tops for Gowin builds of papilio_ddr3_ctrl / papilio_ddr3_init. Not for the board: a small traffic generator keeps the
// ports and the read data alive so that the synthesis cannot remove them. Select with -top and the macros in the build script.
module fit_top #(
    parameter NP = 1,
    parameter RLINE = 1
) (
    input  wire clk_27mhz,
    output wire led,
    inout  wire [15:0] DDR3_DQ,
    inout  wire [1:0]  DDR3_DQS,
    output wire [13:0] DDR3_A,
    output wire [2:0]  DDR3_BA,
    output wire        DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output wire [1:0]  DDR3_DM
);
wire pclk, init_done;
wire [NP-1:0] pv, pr, prv;
wire [NP*26-1:0] pa; wire [NP-1:0] pw; wire [NP*2-1:0] pb; wire [NP*16-1:0] pd, prd; wire [NP*128-1:0] prl;
papilio_ddr3_ctrl #(.NPORTS(NP), .RLINE(RLINE)) u_ctrl (
    .clk27(clk_27mhz), .resetn(1'b1), .fclk_in(1'b0), .pclk_in(1'b0), .pll_lock_in(1'b0), .pclk(pclk), .pll_lock(), .retrain(1'b0),
    .p_valid(pv), .p_ready(pr), .p_addr(pa), .p_we(pw), .p_be(pb), .p_wdata(pd), .p_rvalid(prv), .p_rdata(prd), .p_rline(prl),
    .init_done(init_done), .slot0(), .slot1(), .rl(), .attempts(), .stop_ph(), .wr_early(), .eye(), .wstep(), .phy_ready(),
    .timeout(), .selftest_fail(), .owed(), .owed_max(), .ref_overrun(),
    .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
    .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
);
// traffic: a random read or write per port, as fast as the port takes it
reg [31:0] lf [0:NP-1];
reg [15:0] chk = 16'd0;
genvar g;
generate for (g = 0; g < NP; g = g + 1) begin : tg
    reg v = 1'b0; reg [25:0] a = 26'd0; reg w = 1'b0; reg [15:0] d = 16'd0;
    reg [31:0] l = 32'hACE1 + g;
    always @(posedge pclk) if (init_done && (!v || pr[g])) begin
        v <= 1'b1; l <= {l[30:0], l[31] ^ l[21] ^ l[1] ^ l[0]};
        a <= l[25:0]; w <= l[26]; d <= l[15:0];
    end
    assign pv[g] = v; assign pa[26 * g +: 26] = a; assign pw[g] = w; assign pb[2 * g +: 2] = 2'b11; assign pd[16 * g +: 16] = d;
end endgenerate
wire [15:0] lx = (RLINE != 0) ? (prl[127:112] ^ prl[111:96] ^ prl[95:80] ^ prl[79:64] ^ prl[63:48] ^ prl[47:32] ^ prl[31:16] ^ prl[15:0]) : 16'd0;
always @(posedge pclk) if (|prv) chk <= chk ^ prd[15:0] ^ lx ^ prd[16 * (NP - 1) +: 16];
assign led = ^chk;
endmodule
