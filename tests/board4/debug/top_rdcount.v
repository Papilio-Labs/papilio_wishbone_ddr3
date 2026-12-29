// MIT License, Copyright (c) 2026 Papilio Labs
// Board test of the 4-port controller: four traffic generators (ddr3_mp_gen) on papilio_ddr3_ctrl (NPORTS=4), result as text on HDMI.
module top #(parameter RDG = 0, parameter MODE = 3, parameter [3:0] EN = 4'b1111) (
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
    always @(posedge clk) begin if (por != 20'hFFFFF) por <= por + 20'd1; else rst <= 1'b0; end

    wire pclk, pll_lock, init_done;
    wire [3:0]  pv, pr, prv;
    wire [103:0] pa;
    wire [3:0]  pw;
    wire [7:0]  pb;
    wire [63:0] pd;
    wire [63:0] prd;
    wire [2:0] slot0, slot1; wire [1:0] rl;
    wire [3:0] dbg_rdi; wire [3:0] owed, owed_max; wire ref_overrun;

    papilio_ddr3_ctrl #(.NPORTS(4), .RLINE(0), .RDG_P(RDG)) u_ctrl (
        .clk27(clk), .resetn(1'b1), .fclk_in(1'b0), .pclk_in(1'b0), .pll_lock_in(1'b0), .pclk(pclk), .pll_lock(pll_lock), .retrain(1'b0),
        .p_valid(pv), .p_ready(pr), .p_addr(pa), .p_we(pw), .p_be(pb), .p_wdata(pd), .p_rvalid(prv), .p_rdata(prd), .p_rline(),
        .init_done(init_done), .slot0(slot0), .slot1(slot1), .rl(rl), .attempts(), .stop_ph(), .wr_early(), .eye(), .wstep(),
        .phy_ready(), .timeout(), .selftest_fail(), .dbg_rdi(dbg_rdi), .owed(owed), .owed_max(owed_max), .ref_overrun(ref_overrun),
        .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
        .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM));

    reg [25:0] rdc [0:3];
    integer q;
    initial for (q = 0; q < 4; q = q + 1) rdc[q] = 0;
    always @(posedge pclk) for (q = 0; q < 4; q = q + 1) if (dbg_rdi[q]) rdc[q] <= rdc[q] + 1;
    wire [103:0] dbg_c = {rdc[3], rdc[2], rdc[1], rdc[0]};
    wire [3:0] g_rand;
    wire [127:0] g_ops, g_reads;
    wire [63:0]  g_errs, g_spur;
    wire [103:0] g_ferr;
    genvar i;
    generate for (i = 0; i < 4; i = i + 1) begin : g
        ddr3_mp_gen #(.PORT(i), .MODE(MODE), .ENABLE(EN[i])) u_gen (
            .clk(pclk), .run(init_done), .valid(pv[i]), .ready(pr[i]), .addr(pa[26*i +: 26]), .we(pw[i]), .be(pb[2*i +: 2]),
            .wdata(pd[16*i +: 16]), .rvalid(prv[i]), .rdata(prd[16*i +: 16]), .in_rand(g_rand[i]), .ops(g_ops[32*i +: 32]),
            .reads(g_reads[32*i +: 32]), .errs(g_errs[16*i +: 16]), .spur(g_spur[16*i +: 16]), .ferr(g_ferr[26*i +: 26]));
    end endgenerate

    // snapshot every 2^22 pclk (about 40 ms), then two flip-flops into the 27 MHz domain
    localparam W = 4 + 128 + 128 + 64 + 64 + 104 + 1 + 3 + 3 + 2 + 4 + 4 + 1 + 1;
    reg [21:0] snap_cnt = 0;
    reg [W-1:0] snap = 0, s1 = 0, s2 = 0;
    always @(posedge pclk) begin
        snap_cnt <= snap_cnt + 1;
        if (snap_cnt == 0) snap <= {g_rand, g_ops, g_reads, g_errs, g_spur, dbg_c, init_done, slot0, slot1, rl, owed, owed_max, ref_overrun, pll_lock};
    end
    always @(posedge clk) begin s1 <= snap; s2 <= s1; end
    wire [3:0] v_rand; wire [127:0] v_ops, v_reads; wire [63:0] v_errs, v_spur; wire [103:0] v_ferr;
    wire v_init, v_over, v_lock; wire [2:0] v_s0, v_s1; wire [1:0] v_rl; wire [3:0] v_owed, v_max;
    assign {v_rand, v_ops, v_reads, v_errs, v_spur, v_ferr, v_init, v_s0, v_s1, v_rl, v_owed, v_max, v_over, v_lock} = s2;

    wire [15:0] adr; wire [31:0] dat_m2s, dat_s2m; wire we, cyc, stb, ack;
    mp_view u_view (
        .clk(clk), .rst(rst), .p_rand(v_rand), .p_ops(v_ops), .p_reads(v_reads), .p_errs(v_errs), .p_spur(v_spur), .p_ferr(v_ferr), .init_done(v_init),
        .slot0(v_s0), .slot1(v_s1), .rl(v_rl), .owed(v_owed), .owed_max(v_max), .overrun(v_over), .pll_lock(v_lock),
        .wb_adr(adr), .wb_dat_o(dat_m2s), .wb_we(we), .wb_cyc(cyc), .wb_stb(stb), .wb_dat_i(dat_s2m), .wb_ack(ack));

    papilio_hdmi_wb #(.BASE_ADDR(16'h2000)) u_hdmi (
        .clk(clk), .rst(rst), .wb_adr_i(adr), .wb_dat_i(dat_m2s), .wb_dat_o(dat_s2m), .wb_sel_i(4'hF), .wb_we_i(we),
        .wb_cyc_i(cyc), .wb_stb_i(stb), .wb_ack_o(ack),
        .O_tmds_clk_p(O_tmds_clk_p), .O_tmds_clk_n(O_tmds_clk_n), .O_tmds_data_p(O_tmds_data_p), .O_tmds_data_n(O_tmds_data_n));
endmodule
