// Sim of the board test (top.v minus HDMI): four ddr3_mp_gen on papilio_ddr3_ctrl against the rule-checking stub, short sweep.
`timescale 1ps/1ps
module tb_mp;
reg pclk = 0, fclk = 0, resetn = 0, lock = 0;
always #5022 pclk = ~pclk;
always #1255 fclk = ~fclk;
wire [3:0] pv, pr, prv, pw; wire [103:0] pa; wire [7:0] pb; wire [63:0] pd, prd;
wire init_done, ref_overrun; wire [3:0] owed, owed_max;
wire [15:0] DQ; wire [1:0] DQS; wire [13:0] DA; wire [2:0] DBA; wire dnWE, dnRAS, dnCAS, dCK, dnRST, dCKE, dODT; wire [1:0] dDM;
papilio_ddr3_ctrl #(.NPORTS(4), .RLINE(0), .USE_PLL(0)) dut (
    .clk27(1'b0), .resetn(resetn), .fclk_in(fclk), .pclk_in(pclk), .pll_lock_in(lock), .pclk(), .pll_lock(), .retrain(1'b0),
    .p_valid(pv), .p_ready(pr), .p_addr(pa), .p_we(pw), .p_be(pb), .p_wdata(pd), .p_rvalid(prv), .p_rdata(prd), .p_rline(),
    .init_done(init_done), .slot0(), .slot1(), .rl(), .attempts(), .stop_ph(), .wr_early(), .eye(), .wstep(), .phy_ready(), .timeout(), .selftest_fail(),
    .owed(owed), .owed_max(owed_max), .ref_overrun(ref_overrun),
    .DDR3_DQ(DQ), .DDR3_DQS(DQS), .DDR3_A(DA), .DDR3_BA(DBA), .DDR3_nWE(dnWE), .DDR3_nRAS(dnRAS), .DDR3_nCAS(dnCAS), .DDR3_CK(dCK),
    .DDR3_nRESET(dnRST), .DDR3_CKE(dCKE), .DDR3_ODT(dODT), .DDR3_DM(dDM));
defparam dut.u_init.u_ddr3.LAT = 7;
defparam dut.u_init.u_ddr3.SLOT0 = 3;
defparam dut.u_init.u_ddr3.SLOT1 = 5;
wire [3:0] g_rand; wire [127:0] g_ops, g_reads; wire [63:0] g_errs; wire [103:0] g_ferr;
genvar i;
generate for (i = 0; i < 4; i = i + 1) begin : g
    ddr3_mp_gen #(.PORT(i), .SWEEP_MAX(20'd2047)) u_gen (
        .clk(pclk), .run(init_done), .valid(pv[i]), .ready(pr[i]), .addr(pa[26*i +: 26]), .we(pw[i]), .be(pb[2*i +: 2]),
        .wdata(pd[16*i +: 16]), .rvalid(prv[i]), .rdata(prd[16*i +: 16]), .in_rand(g_rand[i]), .ops(g_ops[32*i +: 32]),
        .reads(g_reads[32*i +: 32]), .errs(g_errs[16*i +: 16]), .ferr(g_ferr[26*i +: 26]));
end endgenerate
initial begin
    #100000 lock = 1'b1; resetn = 1'b1;
    wait (init_done);
    dut.u_init.u_ddr3.chk_ref = 1'b1;
    #3000000000;
    $display("rand=%b ops=%0d %0d %0d %0d reads=%0d %0d %0d %0d errs=%0d %0d %0d %0d", g_rand, g_ops[31:0], g_ops[63:32], g_ops[95:64], g_ops[127:96],
        g_reads[31:0], g_reads[63:32], g_reads[95:64], g_reads[127:96], g_errs[15:0], g_errs[31:16], g_errs[47:32], g_errs[63:48]);
    $display("owed_max=%0d overrun=%b rule_errors=%0d", owed_max, ref_overrun, dut.u_init.u_ddr3.rule_errors);
    if (&g_rand && g_errs == 0 && g_reads[31:0] > 1000 && !ref_overrun && dut.u_init.u_ddr3.rule_errors == 0) $display("PASS tb_mp"); else $display("FAIL tb_mp");
    $finish;
end
endmodule
