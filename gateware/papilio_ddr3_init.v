// MIT License, Copyright (c) 2026 Papilio Labs
//
// papilio_ddr3_init: clock, reset, PHY and start-up training for the 128 MB DDR3 of the Tang Primer 20K module.
// This is also the "raw mode" of the library: a core with its own scheduler (like the SNES core) uses this module
// alone and gives its own commands on the u_* port once init_done is high.
//
// The training and self test come from the SNES DDR3 bring-up in Papilio-Retrocade/snescore (tag v0.2.0-ddr3-beta.1),
// made generic here: no core signals, the results are exported.
//
// Start-up, after the PLL has locked and the reset counter has run out:
//   calibrate (PHY: reset, mode registers, ZQ, write leveling)  ->  read training  ->  self test  ->  init_done
//   Read training: eight words are written once. For every read-gate position (quarter CK steps) and read latency they
//   are read with gaps of 0, 1, 2 and 6 pclk and a write in the longest gap, without clearing the FIFO in between.
//   A position is right for a byte lane if one burst slot returned the right word all eight times (then exactly four
//   strobes got through for every burst). The widest run wins; its centre is the gate position.
//   Self test: 32 words in each of the 8 banks (every row and column address line on its own, then a scatter),
//   written one by one, written again with all byte-enable combinations, and read back in pairs from different banks.
//   If anything fails the whole thing starts again with another clock phase for the SERDES start (stop_ph) and
//   another write-data timing (wr_early). attempts counts the tries. There is no give-up: init_done stays low.
//
// Reading in run mode: put a READ on u_op (A12 = 1 for BL8, A10 = 1 to close the bank afterwards) together with a tag on
// u_tag. 7 + rl pclk later rd_valid is high for one pclk with the same tag, rd_word is the word of the requested column
// (the first word of the burst) and rd_dout128 is the raw 8 slots (for the rest of the burst; see the README).
//
// Commands are taken on the pclk edge. The gaps that have to be kept between them are in papilio_ddr3_phy.v, and
// papilio_ddr3_ctrl.v keeps them for you.
`timescale 1ps / 1ps
module papilio_ddr3_init #(
    parameter USE_PLL     = 1,      // 1: build the reference PLL from clk27 (papilio_ddr3_pll); 0: fclk_in, pclk_in, pll_lock_in
    parameter PLL_PROFILE = 0,      // 0: 398.25 / 99.56 MHz, 1: 345.6 / 86.4 MHz
    parameter TAG_W       = 5,      // width of the tag that travels with a read
    parameter RCD_B       = 2,      // pclk from ACT to READ/WRITE in the start-up commands (1 is 5 tCK, too short for tRCD at 400 MHz)
    parameter RL_RETRIES  = 0       // up to this many extra tries to find a read latency of 0 or 1 (rl[1] = 0); 0: take the first try that passes
) (
    input  wire clk27,
    input  wire resetn,
    input  wire fclk_in,            // USE_PLL = 0: your own clocks. fclk = 4 x pclk, from the same PLL
    input  wire pclk_in,
    input  wire pll_lock_in,
    output wire pclk,
    output wire pll_lock,

    input  wire retrain,            // pulse (any length) in the pclk domain: forget the training and start again (DDR3 content is lost)

    // Command port of the user logic, taken while init_done is high. One command per pclk: {RAS#,CAS#,WE#}
    // 011 ACT, 101 READ, 100 WRITE, 001 REFRESH, 010 PRECHARGE, 111 none.
    input  wire [2:0]  u_op,
    input  wire [2:0]  u_ba,
    input  wire [12:0] u_a,         // ACT: row. READ: A12 = 1 (BL8), A10 = auto precharge, A9..A0 column. WRITE: A12 = 0 (BC4), A10, column
    input  wire [15:0] u_din,       // with WRITE: one word, to column u_a[9:0]
    input  wire [1:0]  u_be,        // with WRITE: byte enables
    input  wire [TAG_W-1:0] u_tag,  // with READ

    // Read data
    output wire             rd_valid,
    output wire [TAG_W-1:0] rd_tag,
    output wire [15:0]      rd_word,
    output wire [127:0]     rd_dout128,   // slot 0 in the top 16 bits. Valid when rd_valid is high

    // Training results
    output reg         init_done,
    output reg  [2:0]  slot0,       // burst slot of the first word, low byte lane
    output reg  [2:0]  slot1,       // and high byte lane
    output reg  [1:0]  rl,          // read latency adjustment: data is rd_valid 7 + rl pclk after the READ
    output reg  [9:0]  attempts,    // failed tries so far (saturates)
    output reg  [1:0]  stop_ph,     // clock phase of the SERDES start that worked
    output reg         wr_early,    // write-data timing that worked
    output wire [6:0]  eye,         // width of the read-gate window, in quarter CK
    output wire [15:0] wstep,       // write leveling result (8 bits per DQS)
    output wire        phy_ready,   // PHY start-up and write leveling done
    output reg         timeout,     // write leveling did not finish (the last try)
    output reg         selftest_fail, // the last try failed the self test

    // DDR3 pins
    inout  wire [15:0] DDR3_DQ,
    inout  wire [1:0]  DDR3_DQS,
    output wire [13:0] DDR3_A,
    output wire [2:0]  DDR3_BA,
    output wire        DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output wire [1:0]  DDR3_DM
);

// ---------------------------------------------------------------- clocks and reset
wire fclk;
generate if (USE_PLL) begin : g_pll
    papilio_ddr3_pll #(.PROFILE(PLL_PROFILE)) pll (.clkin(clk27), .fclk(fclk), .pclk(pclk), .lock(pll_lock));
end else begin : g_nopll
    assign fclk = fclk_in; assign pclk = pclk_in; assign pll_lock = pll_lock_in;
end endgenerate

reg [15:0] rstcnt = 16'd0;
always @(posedge pclk or negedge pll_lock) begin
    if (!pll_lock) rstcnt <= 16'd0;
    else if (rstcnt != 16'hFFFF) rstcnt <= rstcnt + 16'd1;
end
reg ddr_resetn = 1'b0;
reg retrain_q = 1'b0;
always @(posedge pclk) begin
    ddr_resetn <= (rstcnt == 16'hFFFF) & resetn;
    retrain_q  <= retrain;
end
wire rst_all = !ddr_resetn || retrain_q;

// ---------------------------------------------------------------- PHY
localparam [2:0] NOP = 3'b111, ACT = 3'b011, RD = 3'b101, WR = 3'b100, REF = 3'b001, PRE = 3'b010;
wire  [2:0] op, ba;
wire [12:0] a;
wire [15:0] din;
wire  [1:0] be;
wire [127:0] dout128;
reg [13:0] rc_val = 14'd0;
reg rc_load = 1'b0, bflush = 1'b0;
reg ctl_resetn = 1'b0;
assign DDR3_A[13] = 1'b0;

// boot commands (registered), and the user's
reg [2:0] bop, bba; reg [12:0] ba13; reg [15:0] bdin; reg [1:0] bbe;
reg btv = 1'b0; reg [2:0] btag = 3'd0;
assign op  = init_done ? u_op  : bop;
assign ba  = init_done ? u_ba  : bba;
assign a   = init_done ? u_a   : ba13;
assign din = init_done ? u_din : bdin;
assign be  = init_done ? u_be  : bbe;

papilio_ddr3_phy #(.ROW_WIDTH(13), .COL_WIDTH(10)) u_ddr3 (
    .pclk(pclk), .fclk(fclk), .resetn(ctl_resetn),
    .op(op), .ba(ba), .a(a), .din(din), .be(be), .dout128(dout128), .flush(bflush), .ready(phy_ready),
    .write_level_done(), .wstep(wstep), .rc_val(rc_val), .rc_load(rc_load), .adj_hold(1'b1), .dll_hold(1'b0),
    .stop_en(1'b1), .stop_ph(stop_ph), .ck_inv(1'b0), .wr_early(wr_early), .phy_up(), .dll_off(8'd0), .dll_step(), .debug(),
    .DDR3_nRESET(DDR3_nRESET), .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A[12:0]),
    .DDR3_BA(DDR3_BA), .DDR3_nCS(), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
    .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
);

// ---------------------------------------------------------------- read path
// The training finds the burst slot of the first word for each byte lane and rl, the pclk from the READ command to the
// edge that captures the word, less 7.
wire [15:0] slotw[0:7];
genvar gi;
generate for (gi = 0; gi < 8; gi = gi + 1) begin : g_slot
    assign slotw[gi] = dout128[127 - 16 * gi -: 16];
end endgenerate
wire [7:0] d0 = slotw[slot0][7:0];
wire [7:0] d1 = slotw[slot1][15:8];
reg [9:0] tv = 10'd0;                   // a READ went out n+1 pclk ago
reg [TAG_W-1:0] tg[0:9];                // and its tag
wire tag_v = init_done ? (u_op == RD) : btv;
wire [TAG_W-1:0] tag = init_done ? u_tag : {{(TAG_W > 3 ? TAG_W - 3 : 0){1'b0}}, btag};
integer i;
always @(posedge pclk) begin
    tv <= {tv[8:0], tag_v};
    tg[0] <= tag;
    for (i = 1; i < 10; i = i + 1) tg[i] <= tg[i-1];
end
wire       rv = tv[4'd6 + rl];
wire [TAG_W-1:0] rg = tg[4'd6 + rl];
assign rd_valid = rv && init_done;
assign rd_tag = rg;
assign rd_word = {d1, d0};
assign rd_dout128 = dout128;

// ---------------------------------------------------------------- boot: calibrate, train, self test, retry
localparam [3:0] B_RST = 4'd0, B_CAL = 4'd1, B_TW = 4'd2, B_TL = 4'd3, B_TS = 4'd4, B_TC = 4'd5, B_TE = 4'd6, B_TF = 4'd7,
                 B_WR = 4'd8, B_RD = 4'd9, B_DR = 4'd10, B_END = 4'd11, B_RUN = 4'd12;
reg [3:0] bs = B_RST;
reg [20:0] bt = 21'd0;
initial begin init_done = 1'b0; attempts = 10'd0; stop_ph = 2'd0; wr_early = 1'b1; slot0 = 3'd0; slot1 = 3'd0; rl = 2'd0; timeout = 1'b0; selftest_fail = 1'b0; end

localparam [6:0] GP_FIRST = 7'd0, GP_LAST = 7'd47;
localparam [1:0] RL_FIRST = 2'd0;
reg [6:0] gp = 7'd0;
reg [2:0] tw = 3'd0;
reg [7:0] tok0 = 8'd0, tok1 = 8'd0;
reg [127:0] cap; reg cap_v = 1'b0; reg [2:0] cap_g;
reg tv0 = 1'b0, tv1 = 1'b0;
reg [2:0] ts0 = 3'd0, ts1 = 3'd0, ls0 = 3'd0, ls1 = 3'd0, bs0 = 3'd0, bs1 = 3'd0;
reg [6:0] run0 = 7'd0, run1 = 7'd0, best0 = 7'd0, best1 = 7'd0, end0 = 7'd0, end1 = 7'd0;
reg [6:0] topq = 7'd0, top0 = 7'd0, top1 = 7'd0;
reg [13:0] top_rc = 14'd0; reg [5:0] top_slot = 6'd0; reg [1:0] top_rl = 2'd0;
assign eye = topq;
function [15:0] tpat(input [2:0] n);
    tpat = {~n, 1'b0, n, 1'b1, n ^ 3'd5, n, ~n[1:0]} ^ 16'h2996;
endfunction
function [2:0] first(input [7:0] v);
    first = v[0] ? 3'd0 : v[1] ? 3'd1 : v[2] ? 3'd2 : v[3] ? 3'd3 : v[4] ? 3'd4 : v[5] ? 3'd5 : v[6] ? 3'd6 : 3'd7;
endfunction
wire [6:0] nrun0 = (run0 != 7'd0 && ts0 == ls0) ? run0 + 7'd1 : 7'd1;
wire [6:0] nrun1 = (run1 != 7'd0 && ts1 == ls1) ? run1 + 7'd1 : 7'd1;
wire [6:0] bestm = best0 < best1 ? best0 : best1;
wire [6:0] ctr0 = end0 - best0[6:1], ctr1 = end1 - best1[6:1];
wire [15:0] cap_e = tpat(cap_g);
// The last word of the burst sits one slot before the first, one pclk later. It is there only if all four strobes got through.
reg capl_v = 1'b0; reg [2:0] capl_g; reg [15:0] capl_7;
wire [15:0] cap_l = tpat({~capl_g[2], capl_g[1:0] + 2'd3});

reg [8:0] bn = 9'd0;                    // {second write pass, word}
reg [2:0] bc = 3'd0;
reg [7:0] rn = 8'd0;                    // word expected next
reg [15:0] berr = 16'd0, bbad = 16'd0;
reg bto = 1'b0;
wire [4:0] bk = bn[7:3];
wire [12:0] brow = bk < 5'd13 ? 13'd1 << bk : bk <= 5'd23 ? 13'd0 : {bk, ~bk, bk[2:0]};
wire  [9:0] bcol = bk < 5'd13 || bk == 5'd23 ? 10'd0 : bk < 5'd23 ? 10'd1 << (bk - 5'd13) : {~bk, bk};
function [15:0] bpat(input [7:0] n, input s);
    bpat = {n, ~n} ^ 16'h5A3C ^ {16{s}} ^ {4{n[3:0]}};
endfunction
function [1:0] bmask(input [7:0] n); bmask = n[1:0] ^ n[4:3]; endfunction
wire [1:0] rmask = bmask(rn);
wire [15:0] rx0 = bpat(rn, 1'b0), rx1 = bpat(rn, 1'b1);
wire [15:0] rx = {rmask[1] ? rx1[15:8] : rx0[15:8], rmask[0] ? rx1[7:0] : rx0[7:0]};
reg [15:0] rxq, rdq; reg rdv = 1'b0;

integer t;
always @(posedge pclk) begin
    bop <= NOP; btv <= 1'b0; rc_load <= 1'b0; bbe <= 2'b11; bflush <= 1'b0;
    // After the gate has moved: one read that nobody looks at closes a gate that the last position left open. Then clear the FIFOs.
    if (bs == B_TL || bs == B_TF) begin
        bba <= 3'd7; ba13 <= 13'h0AAA;
        if (bt == 21'd24) bop <= ACT;
        if (bt == 21'd28) begin bop <= RD; ba13 <= 13'h1000; end
        if (bt == 21'd40) begin bop <= PRE; ba13 <= 13'h0400; end
        if (bt == 21'd44 || bt == 21'd45) bflush <= 1'b1;
    end
    cap <= dout128; cap_v <= rv; cap_g <= rg[2:0]; capl_v <= cap_v; capl_g <= cap_g; capl_7 <= cap[15:0];
    if (cap_v && bs == B_TS) for (t = 0; t < 8; t = t + 1) begin
        if (cap[127 - 16 * t - 8 -: 8] != cap_e[7:0])  tok0[t] <= 1'b0;
        if (cap[127 - 16 * t -: 8]     != cap_e[15:8]) tok1[t] <= 1'b0;
    end
    if (capl_v && bs == B_TS) begin
        if (capl_7[7:0]  != cap_l[7:0])  tok0[0] <= 1'b0;
        if (capl_7[15:8] != cap_l[15:8]) tok1[0] <= 1'b0;
        for (t = 1; t < 8; t = t + 1) begin
            if (cap[127 - 16 * (t - 1) - 8 -: 8] != cap_l[7:0])  tok0[t] <= 1'b0;
            if (cap[127 - 16 * (t - 1) -: 8]     != cap_l[15:8]) tok1[t] <= 1'b0;
        end
    end
    rdv <= 1'b0;
    if (rv && (bs == B_RD || bs == B_DR)) begin rdq <= {d1, d0}; rxq <= rx; rdv <= 1'b1; rn <= rn + 8'd1; end
    if (rdv && rdq != rxq) begin berr <= (&berr) ? berr : berr + 16'd1; bbad <= bbad | (rdq ^ rxq); end

    if (rst_all) begin
        bs <= B_RST; bt <= 21'd0; ctl_resetn <= 1'b0; init_done <= 1'b0; attempts <= 10'd0; stop_ph <= 2'd0; wr_early <= 1'b1;
    end else begin
        bt <= bt + 21'd1;
        case (bs)
        B_RST: begin
            ctl_resetn <= 1'b0; berr <= 16'd0; bbad <= 16'd0; bto <= 1'b0; tw <= 3'd0; bn <= 9'd0; bc <= 3'd0; rn <= 8'd0;
            topq <= 7'd0; top0 <= 7'd0; top1 <= 7'd0; rl <= RL_FIRST; gp <= GP_FIRST;
            run0 <= 7'd0; run1 <= 7'd0; best0 <= 7'd0; best1 <= 7'd0;
            if (bt[8]) begin ctl_resetn <= 1'b1; bt <= 21'd0; bs <= B_CAL; end
        end
        B_CAL: begin
            if (bt[4] && phy_ready) begin bs <= B_TW; bt <= 21'd0; end
            else if (bt[20]) begin bto <= 1'b1; bs <= B_END; end        // write leveling is stuck
        end
        B_TW: begin                     // write the eight training words, 8 pclk each
            bba <= 3'd7; ba13 <= bt[0] ? {10'b0000000001, tw} & 13'h03FF : 13'h0AAA; bdin <= tpat(tw);
            if (bt[2:0] == 3'd0) bop <= ACT;
            if (bt[2:0] == RCD_B) begin bop <= WR; ba13 <= {3'b001, 7'd1, tw}; end
            if (bt[2:0] == 3'd7) begin tw <= tw + 3'd1; if (tw == 3'd7) begin bs <= B_TL; bt <= 21'd0; end end
        end
        B_TL: begin                     // move the gate; the PHY holds the DQS blocks and this clears the FIFOs
            tok0 <= 8'hFF; tok1 <= 8'hFF; tw <= 3'd0;
            if (bt == 21'd0) begin rc_val <= {gp, gp}; rc_load <= 1'b1; end
            if (bt == 21'd56) begin bs <= B_TS; bt <= 21'd0; end
        end
        B_TS: begin                     // READs 0, 1, 2, 4, 5, 8, 15 and 16 pclk after the first, and a WRITE at 10
            bba <= 3'd7; ba13 <= 13'h0AAA;
            if (bt[5:0] == 6'd0) bop <= ACT;
            if (bt[5:0] == 6'd4 || bt[5:0] == 6'd5 || bt[5:0] == 6'd6 || bt[5:0] == 6'd8 || bt[5:0] == 6'd9 ||
                bt[5:0] == 6'd12 || bt[5:0] == 6'd19 || bt[5:0] == 6'd20) begin
                bop <= RD; btv <= 1'b1; btag <= tw; ba13 <= {3'b100, 7'd1, tw}; tw <= tw + 3'd1;
            end
            // The same word again. A gate that does not close after the read before it lets a strobe of this write through.
            if (bt[5:0] == 6'd14) begin bop <= WR; ba13 <= {3'b000, 7'd1, 3'd0}; bdin <= tpat(3'd0); end
            if (bt[5:0] == 6'd26) begin bop <= PRE; ba13 <= 13'h0400; end
            if (bt[5:0] == 6'd40) begin bs <= B_TC; bt <= 21'd0; end
        end
        B_TC: begin
            case (bt[1:0])
            2'd0: begin tv0 <= |tok0; tv1 <= |tok1; ts0 <= first(tok0); ts1 <= first(tok1); end
            2'd1: begin
                run0 <= tv0 ? nrun0 : 7'd0; run1 <= tv1 ? nrun1 : 7'd0; ls0 <= ts0; ls1 <= ts1;
                if (tv0 && nrun0 > best0) begin best0 <= nrun0; end0 <= gp; bs0 <= ts0; end
                if (tv1 && nrun1 > best1) begin best1 <= nrun1; end1 <= gp; bs1 <= ts1; end
            end
            default: begin
                bt <= 21'd0; gp <= gp + 7'd1; bs <= (gp == GP_LAST) ? B_TE : B_TL;
            end
            endcase
        end
        B_TE: begin                     // one latency done: keep it if it is the best so far
            if (bestm > topq) begin
                topq <= bestm; top0 <= best0; top1 <= best1; top_rc <= {ctr1, ctr0}; top_slot <= {bs1, bs0}; top_rl <= rl;
            end
            run0 <= 7'd0; run1 <= 7'd0; best0 <= 7'd0; best1 <= 7'd0; gp <= GP_FIRST; bt <= 21'd0;
            rl <= rl + 2'd1;
            bs <= (rl == 2'd3) ? B_TF : B_TL;
        end
        B_TF: begin
            {slot1, slot0} <= top_slot; rl <= top_rl; rc_val <= top_rc;
            if (bt == 21'd0) rc_load <= 1'b1;
            if (topq == 7'd0) begin berr <= 16'hFFFF; bs <= B_END; end       // no position is right for both lanes
            else if (bt == 21'd56) begin bs <= B_WR; bt <= 21'd0; end
        end
        B_WR: begin                     // self test writes, 8 pclk each
            bc <= bc + 3'd1; bba <= bn[2:0]; ba13 <= brow;
            bdin <= bpat(bn[7:0], bn[8]); bbe <= bn[8] ? bmask(bn[7:0]) : 2'b11;
            if (bc == 3'd0) bop <= ACT;
            if (bc == RCD_B) begin bop <= WR; ba13 <= {3'b001, bcol}; end
            if (bc == 3'd7) begin bn <= bn + 9'd1; if (&bn) begin bs <= B_RD; bc <= 3'd0; end end
        end
        B_RD: begin                     // ACT n, ACT n+1, READ n, READ n+1
            bc <= {1'b0, bc[1:0] + 2'd1}; bba <= bn[2:0]; ba13 <= bc[1] ? {3'b101, bcol} : brow;
            bop <= bc[1] ? RD : ACT; btv <= bc[1];
            bn[0] <= ~bn[0];
            if (bc[1:0] == 2'd3) begin bn <= bn + 9'd1; if (&bn[7:0]) begin bs <= B_DR; bt <= 21'd0; end end
        end
        B_DR: if (bt[4]) bs <= B_END;
        B_END: begin
            bt <= 21'd0;
            timeout <= bto; selftest_fail <= (berr != 16'd0);
            // The second byte lane of a core that needs its data early is in time only with rl 0 or 1: look for a clock phase
            // that gives that before taking a later one (RL_RETRIES tries at most). Cores that do not mind leave RL_RETRIES at 0.
            if (!bto && berr == 16'd0 && (!top_rl[1] || attempts >= RL_RETRIES)) begin init_done <= 1'b1; bs <= B_RUN; end
            else begin
                attempts <= (&attempts) ? attempts : attempts + 10'd1;
                {stop_ph, wr_early} <= {stop_ph, wr_early} - 3'd1;
                bs <= B_RST;
            end
        end
        default: ;                      // B_RUN
        endcase
    end
end
endmodule
