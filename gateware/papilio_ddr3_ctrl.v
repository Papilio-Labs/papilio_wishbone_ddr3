// MIT License, Copyright (c) 2026 Papilio Labs
//
// papilio_ddr3_ctrl: multi-port DDR3 controller for the 128 MB DDR3 of the Tang Primer 20K module (Papilio Retrocade).
// PLL, PHY and training (papilio_ddr3_init) are inside. No block RAM.
//
// Ports (1 to 4), all on pclk (output pclk; 99.56 MHz with the reference PLL):
//   p_valid / p_ready   a request is taken when both are high. A port holds one request at a time; p_ready goes low until
//                       the access has been issued to the DDR3 (writes are posted: p_ready returns when the WRITE command is out).
//   p_addr[25:0]        word address (16-bit words, 64M words = 128 MB), mapped (all banks):
//                         [2:0] column low, [5:3] bank, [12:6] column high, [25:13] row
//                       so the 8 words of one burst line are next to each other and consecutive lines go to consecutive banks.
//   p_we, p_be[1:0], p_wdata[15:0]   write, byte enables, data
//   p_rvalid[i]         one pclk per read: the data of that port's oldest read. Reads of one port come back in order.
//   p_rdata[15:0]       the word that was asked for (valid with p_rvalid; the same bus for all ports)
//   p_rline[127:0]      RLINE = 1: the whole 8-word line the word is in, word k of the line at bits [16k+15:16k], k = address[2:0] of
//                       the line start. RLINE = 0: not built (zero).
//
// Arbitration: fixed priority by port number (port 0 first), one command per pclk. A port may be restricted to a range of banks
// ("fixed slots"): PORT_NB gives 2 bits per port, the log2 of the number of banks it uses (0: one bank ... 3: all 8, the default),
// PORT_LO gives 3 bits per port, the first bank (a multiple of the number of banks). Such a port has the address layout
//     [2:0] column low, [2+NB:3] bank (NB bits, inside its range), then 7 bits column high, then 13 bits row,
// the address bits above that are ignored. Ports in different banks overlap their accesses; two ports in the same bank take turns.
//
// Closed page: every ACT is followed by one READ or WRITE with auto precharge. Refresh: a counter of owed refreshes (one per tREFI);
// a refresh goes out when every port is idle, and is forced when 7 are owed, so that never more than 8 are postponed.
//
// All gaps between commands are derived from CK_PS (the real tCK in ps) and typical DDR3-1333H-class timings of the 1 Gbit part;
// they can be overridden with the T_* parameters (ps) or the *_P parameters (pclk, 0 = derive).
//
// Reads and the training: see papilio_ddr3_init.v.
`timescale 1ps / 1ps
module papilio_ddr3_ctrl #(
    parameter NPORTS      = 1,               // 1 to 4
    parameter RLINE       = 1,               // 1: build p_rline (about 400 LE and 256 registers more)
    parameter [7:0]  PORT_NB = 8'b11_11_11_11,    // per port: log2 of the number of banks it uses
    parameter [11:0] PORT_LO = 12'o0000,          // per port: first bank (3 bits)
    parameter USE_PLL     = 1,
    parameter PLL_PROFILE = 0,               // 0: 398.25 / 99.56 MHz, 1: 345.6 / 86.4 MHz
    parameter CK_PS       = (PLL_PROFILE == 0) ? 2511 : 2894,
    parameter RL_RETRIES  = 0,
    // device timings in ps
    parameter T_RCD_PS    = 13500,
    parameter T_RC_PS     = 49500,
    parameter T_RP_PS     = 13500,
    parameter T_WR_PS     = 15000,
    parameter T_WTR_PS    = 7500,
    parameter T_RTP_PS    = 7500,
    parameter T_RFC_PS    = 110000,
    parameter T_FAW_PS    = 45000,
    parameter T_REFI_PS   = 7500000,         // 7.8 us less some margin
    // gaps in pclk between commands on the op port, 0 = derive from the times above
    parameter RCD_P  = 0,                    // ACT -> READ/WRITE, same bank
    parameter RC_P   = 0,                    // ACT -> ACT, same bank
    parameter RD2ACT_P = 0,                  // READ -> ACT, same bank
    parameter WR2ACT_P = 0,                  // WRITE -> ACT, same bank
    parameter RDG_P  = 0,                    // READ -> READ (any bank): minimum gap in pclk, 0 = no limit beyond 1
    parameter WTR_P  = 0,                    // WRITE -> READ
    parameter RTW_P  = 2,                    // READ -> WRITE
    parameter RFC_P  = 0,                    // REFRESH -> any command
    parameter FAW_P  = 0                     // no more than 4 ACT in any FAW_P pclk
) (
    input  wire clk27,
    input  wire resetn,
    input  wire fclk_in,
    input  wire pclk_in,
    input  wire pll_lock_in,
    output wire pclk,
    output wire pll_lock,
    input  wire retrain,                     // pulse: train again (all content is lost)

    input  wire [NPORTS-1:0]     p_valid,
    output wire [NPORTS-1:0]     p_ready,
    input  wire [NPORTS*26-1:0]  p_addr,
    input  wire [NPORTS-1:0]     p_we,
    input  wire [NPORTS*2-1:0]   p_be,
    input  wire [NPORTS*16-1:0]  p_wdata,
    output reg  [NPORTS-1:0]     p_rvalid,
    output wire [NPORTS*16-1:0]  p_rdata,
    output wire [NPORTS*128-1:0] p_rline,

    // status
    output wire        init_done,
    output wire [2:0]  slot0, slot1,
    output wire [1:0]  rl,
    output wire [9:0]  attempts,
    output wire [1:0]  stop_ph,
    output wire        wr_early,
    output wire [6:0]  eye,
    output wire [15:0] wstep,
    output wire        phy_ready,
    output wire        timeout, selftest_fail,
    output reg  [3:0]  owed,                 // refreshes owed now
    output reg  [3:0]  owed_max,             // most that were owed at once (8 is the limit)
    output reg [NPORTS-1:0] dbg_rdi,     // debug: one pclk per READ command, one-hot port it was issued for
    output reg         ref_overrun,          // sticky: more than 8 were owed. Must never be set

    inout  wire [15:0] DDR3_DQ,
    inout  wire [1:0]  DDR3_DQS,
    output wire [13:0] DDR3_A,
    output wire [2:0]  DDR3_BA,
    output wire        DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output wire [1:0]  DDR3_DM
);

// ---------------------------------------------------------------- timing, in pclk
function integer cdiv(input integer a, input integer b); cdiv = (a + b - 1) / b; endfunction
function integer imax(input integer a, input integer b); imax = a > b ? a : b; endfunction
localparam integer P_PS = 4 * CK_PS;
// slot 1 -> slot 2 of a later pclk is 4g + 1 tCK. Slot 2 -> slot 1 is 4g - 1 tCK. Same slot: 4g tCK.
localparam integer RCD_D   = imax(1, cdiv(T_RCD_PS - CK_PS, P_PS));
localparam integer RC_D    = imax(3, cdiv(T_RC_PS, P_PS));
localparam integer RD2A_D  = imax(3, cdiv(cdiv(imax(4 * CK_PS, T_RTP_PS) + T_RP_PS, CK_PS) + 1, 4));
localparam integer WR2A_D  = imax(6, cdiv(cdiv(9 * CK_PS + T_WR_PS + T_RP_PS, CK_PS) + 1, 4));
localparam integer WTR_D   = imax(4, cdiv(9 * CK_PS + imax(4 * CK_PS, T_WTR_PS), 4 * CK_PS));
localparam integer RFC_D   = cdiv(T_RFC_PS, P_PS);
localparam integer FAW_D   = imax(4, cdiv(T_FAW_PS, P_PS));
localparam integer L_RCD   = RCD_P    != 0 ? RCD_P    : RCD_D;
localparam integer L_RC    = imax(L_RCD + 1, RC_P != 0 ? RC_P : RC_D);
localparam integer L_RD2A  = RD2ACT_P != 0 ? RD2ACT_P : RD2A_D;
localparam integer L_WR2A  = WR2ACT_P != 0 ? WR2ACT_P : WR2A_D;
localparam integer L_WTR   = WTR_P    != 0 ? WTR_P    : WTR_D;
localparam integer L_RFC   = RFC_P    != 0 ? RFC_P    : RFC_D;
localparam integer L_FAW   = FAW_P    != 0 ? FAW_P    : FAW_D;
localparam integer REFI_N  = T_REFI_PS / P_PS;
localparam integer URGENT  = 7;
localparam [2:0] NOP = 3'b111, ACT = 3'b011, RD = 3'b101, WR = 3'b100, REF = 3'b001;

// ---------------------------------------------------------------- init, PHY
reg  [2:0]  op_r = NOP, ba_r = 3'd0;
reg  [12:0] a_r = 13'd0;
reg  [15:0] din_r = 16'd0;
reg  [1:0]  be_r = 2'd0;
reg  [4:0]  tag_r = 5'd0;
wire        rd_valid;
wire [4:0]  rd_tag;
wire [15:0] rd_word;
wire [127:0] rd_dout128;

papilio_ddr3_init #(.USE_PLL(USE_PLL), .PLL_PROFILE(PLL_PROFILE), .TAG_W(5), .RL_RETRIES(RL_RETRIES)) u_init (
    .clk27(clk27), .resetn(resetn), .fclk_in(fclk_in), .pclk_in(pclk_in), .pll_lock_in(pll_lock_in),
    .pclk(pclk), .pll_lock(pll_lock), .retrain(retrain),
    .u_op(op_r), .u_ba(ba_r), .u_a(a_r), .u_din(din_r), .u_be(be_r), .u_tag(tag_r),
    .rd_valid(rd_valid), .rd_tag(rd_tag), .rd_word(rd_word), .rd_dout128(rd_dout128),
    .init_done(init_done), .slot0(slot0), .slot1(slot1), .rl(rl), .attempts(attempts), .stop_ph(stop_ph), .wr_early(wr_early),
    .eye(eye), .wstep(wstep), .phy_ready(phy_ready), .timeout(timeout), .selftest_fail(selftest_fail),
    .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
    .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
);

// ---------------------------------------------------------------- port registers
localparam [1:0] S_IDLE = 2'd0, S_ACT = 2'd1, S_RW = 2'd2;
reg [1:0]  st   [0:NPORTS-1];
reg [2:0]  r_bk [0:NPORTS-1];
reg [12:0] r_row[0:NPORTS-1];
reg [9:0]  r_col[0:NPORTS-1];
reg        r_we [0:NPORTS-1];
reg [1:0]  r_be [0:NPORTS-1];
reg [15:0] r_wd [0:NPORTS-1];

wire [2:0]  d_bk [0:NPORTS-1];
wire [12:0] d_row[0:NPORTS-1];
wire [9:0]  d_col[0:NPORTS-1];
genvar gp;
generate for (gp = 0; gp < NPORTS; gp = gp + 1) begin : g_dec
    localparam integer NB = (PORT_NB >> (2 * gp)) & 3;
    localparam [2:0] LO = (PORT_LO >> (3 * gp)) & 7;
    wire [25:0] a = p_addr[26 * gp +: 26];
    wire [2:0] boff = (NB == 0) ? 3'd0 : (a[5:3] & ((3'd1 << NB) - 3'd1));
    assign d_bk[gp]  = LO | boff;
    assign d_col[gp] = {a[(3 + NB) +: 7], a[2:0]};
    assign d_row[gp] = a[(10 + NB) +: 13];
    assign p_ready[gp] = (st[gp] == S_IDLE) && init_done;
end endgenerate

// ---------------------------------------------------------------- bank and global timers
reg [7:0] bopen = 8'd0;
reg [3:0] bt [0:7];                     // pclk until an ACT may go (closed bank), or an access may go (open bank: up to RC - RCD)
reg [3:0] wtr = 4'd0, rtw = 4'd0, rfc = 4'd0, rdg = 4'd0;
reg [L_FAW+8:0] hist = 0;               // an ACT went out n+1 pclk ago
reg [15:0] rtim = 16'd0;
integer k, ki, kf, kc, ks;

wire [31:0] bt_all = {bt[7], bt[6], bt[5], bt[4], bt[3], bt[2], bt[1], bt[0]};
wire closed = (bopen == 8'd0) && (bt_all == 32'd0);
wire [NPORTS-1:0] pidle;
genvar gq;
generate for (gq = 0; gq < NPORTS; gq = gq + 1) begin : g_idle
    assign pidle[gq] = (st[gq] == S_IDLE) && !p_valid[gq];
end endgenerate
wire idle_all = &pidle;
wire urgent = owed >= URGENT;
reg pend = 1'b0;                        // a command was chosen last pclk and goes out now (second stage keeps pclk fast)
reg pact = 1'b0;
reg [1:0] pp = 2'd0;
wire do_ref = init_done && !pend && owed != 4'd0 && closed && rfc == 4'd0 && (urgent || idle_all);
// ACTs in the last FAW-1 pclk
function [3:0] popc(input [L_FAW+8:0] h);
    integer n;
    begin popc = 4'd0; for (n = 0; n < L_FAW - 1; n = n + 1) popc = popc + h[n]; end
endfunction
wire [3:0] nact = popc(hist);
wire act_gate = rfc == 4'd0 && !urgent && nact < 4'd4;

// ---------------------------------------------------------------- arbitration
wire [NPORTS-1:0] can_act, can_rw;
wire [NPORTS+0:0] chain_v;
wire [NPORTS+0:0] chain_a;
wire [2*(NPORTS+1)-1:0] chain_p;
assign chain_v[NPORTS] = 1'b0; assign chain_a[NPORTS] = 1'b0; assign chain_p[2*NPORTS +: 2] = 2'd0;
generate for (gq = 0; gq < NPORTS; gq = gq + 1) begin : g_can
    assign can_act[gq] = (st[gq] == S_ACT) && !bopen[r_bk[gq]] && bt[r_bk[gq]] == 4'd0 && act_gate;
    assign can_rw[gq]  = (st[gq] == S_RW) && bt[r_bk[gq]] <= (L_RC - L_RCD) && rfc == 4'd0 &&
                         (r_we[gq] ? rtw == 4'd0 : (wtr == 4'd0 && rdg == 4'd0));
    wire c = can_act[gq] | can_rw[gq];
    assign chain_v[gq] = c | chain_v[gq + 1];
    assign chain_a[gq] = c ? can_act[gq] : chain_a[gq + 1];
    assign chain_p[2 * gq +: 2] = c ? gq[1:0] : chain_p[2 * (gq + 1) +: 2];
end endgenerate
wire sel_v = chain_v[0], sel_act = chain_a[0];
wire [1:0] sel_p = chain_p[1:0];
wire sel_go = sel_v && !pend && !do_ref;   // one choice at a time, so the timers are up to date at the next choice

// ---------------------------------------------------------------- command out
wire [2:0] s_bk  = r_bk[pp];
wire [9:0] s_col = r_col[pp];
wire       s_we  = r_we[pp];
wire [9:0] s_rcol = (RLINE != 0) ? {s_col[9:3], 3'b000} : s_col;
reg [3:0] btn;
always @(posedge pclk) begin
    op_r <= NOP;
    pend <= 1'b0;
    dbg_rdi <= {NPORTS{1'b0}};
    if (sel_go) begin pend <= 1'b1; pact <= sel_act; pp <= sel_p; end
    for (k = 0; k < NPORTS; k = k + 1) if (p_valid[k] && p_ready[k]) begin
        st[k] <= S_ACT; r_bk[k] <= d_bk[k]; r_row[k] <= d_row[k]; r_col[k] <= d_col[k];
        r_we[k] <= p_we[k]; r_be[k] <= p_be[2 * k +: 2]; r_wd[k] <= p_wdata[16 * k +: 16];
    end
    // timers
    for (k = 0; k < 8; k = k + 1) if (bt[k] != 4'd0) bt[k] <= bt[k] - 4'd1;
    if (wtr != 4'd0) wtr <= wtr - 4'd1;
    if (rdg != 4'd0) rdg <= rdg - 4'd1;
    if (rtw != 4'd0) rtw <= rtw - 4'd1;
    if (rfc != 4'd0) rfc <= rfc - 4'd1;
    hist <= {hist[L_FAW+7:0], 1'b0};

    if (!init_done) begin
        for (k = 0; k < NPORTS; k = k + 1) st[k] <= S_IDLE;
        pend <= 1'b0;
        bopen <= 8'd0; rdg <= 4'd0; wtr <= 4'd0; rtw <= 4'd0; rfc <= 4'd0; hist <= 0;
        for (k = 0; k < 8; k = k + 1) bt[k] <= 4'd0;
    end else if (do_ref) begin
        op_r <= REF; a_r <= 13'd0; ba_r <= 3'd0;
        rfc <= L_RFC - 1;
    end else if (pend) begin
        ba_r <= s_bk;
        if (pact) begin
            op_r <= ACT; a_r <= r_row[pp];
            st[pp] <= S_RW; bopen[s_bk] <= 1'b1; bt[s_bk] <= L_RC - 1; hist[0] <= 1'b1;
        end else begin
            st[pp] <= S_IDLE; bopen[s_bk] <= 1'b0;
            din_r <= r_wd[pp]; be_r <= r_be[pp];
            if (s_we) begin
                op_r <= WR; a_r <= {2'b00, 1'b1, s_col};            // A12 = 0 (BC4), A10 = 1 (auto precharge)
                wtr <= L_WTR - 1;
                btn = L_WR2A - 1;
            end else begin
                op_r <= RD; a_r <= {2'b10, 1'b1, s_rcol};           // A12 = 1 (BL8), A10 = 1
                rtw <= RTW_P - 1;
                if (RDG_P > 1) rdg <= RDG_P - 1;
                btn = L_RD2A - 1;
            end
            tag_r <= {pp, s_col[2:0]};
            if (!s_we) dbg_rdi[pp] <= 1'b1;
            if (bt[s_bk] > btn + 4'd1) bt[s_bk] <= bt[s_bk] - 4'd1; else bt[s_bk] <= btn;
        end
    end

    // refresh bookkeeping
    if (!init_done) begin
        owed <= 4'd0; owed_max <= 4'd0; ref_overrun <= 1'b0; rtim <= REFI_N;
    end else begin
        rtim <= rtim - 16'd1;
        if (rtim == 16'd1) begin
            rtim <= REFI_N;
            if (!(do_ref)) begin owed <= owed + 4'd1; if (owed == 4'd8) ref_overrun <= 1'b1; end
        end else if (do_ref) owed <= owed - 4'd1;
        if (owed > owed_max) owed_max <= owed;
    end
end

// ---------------------------------------------------------------- read data
reg [15:0] rdata_r = 16'd0;
reg [127:0] rline_r = 128'd0;
generate if (RLINE == 0) begin : g_rd0
    always @(posedge pclk) begin
        p_rvalid <= {NPORTS{1'b0}};
        if (rd_valid) begin rdata_r <= rd_word; p_rvalid[rd_tag[4:3]] <= 1'b1; end
    end
end else begin : g_rd1
    // The line is complete one pclk after the first capture: the 8 words of a lane start at its slot and run up to 7 slots on.
    reg [127:0] cap0;
    reg v1 = 1'b0; reg [4:0] t1;
    wire [7:0] w0 [0:15];
    wire [7:0] w1 [0:15];
    genvar gs;
    for (gs = 0; gs < 16; gs = gs + 1) begin : g_w
        if (gs < 8) begin
            assign w0[gs] = cap0[127 - 16 * gs - 8 -: 8];
            assign w1[gs] = cap0[127 - 16 * gs -: 8];
        end else begin
            assign w0[gs] = rd_dout128[127 - 16 * (gs - 8) - 8 -: 8];
            assign w1[gs] = rd_dout128[127 - 16 * (gs - 8) -: 8];
        end
    end
    wire [127:0] ln;
    for (gs = 0; gs < 8; gs = gs + 1) begin : g_ln
        assign ln[16 * gs +: 16] = {w1[slot1 + gs], w0[slot0 + gs]};
    end
    always @(posedge pclk) begin
        p_rvalid <= {NPORTS{1'b0}};
        cap0 <= rd_dout128; v1 <= rd_valid; t1 <= rd_tag;
        if (v1) begin
            rline_r <= ln; rdata_r <= ln[16 * t1[2:0] +: 16]; p_rvalid[t1[4:3]] <= 1'b1;
        end
    end
end endgenerate
generate for (gp = 0; gp < NPORTS; gp = gp + 1) begin : g_out
    assign p_rdata[16 * gp +: 16] = rdata_r;
    assign p_rline[128 * gp +: 128] = (RLINE != 0) ? rline_r : 128'd0;
end endgenerate

initial begin
    for (k = 0; k < NPORTS; k = k + 1) begin st[k] = S_IDLE; r_bk[k] = 0; r_row[k] = 0; r_col[k] = 0; r_we[k] = 0; r_be[k] = 0; r_wd[k] = 0; end
    for (k = 0; k < 8; k = k + 1) bt[k] = 0;
    dbg_rdi = 0; owed = 0; owed_max = 0; ref_overrun = 0; p_rvalid = 0;
end
endmodule
