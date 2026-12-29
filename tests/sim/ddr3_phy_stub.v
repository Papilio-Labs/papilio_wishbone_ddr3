// MIT License, Copyright (c) 2026 Papilio Labs
//
// Rule-checking ideal PHY + DDR3 for simulation. Replaces gateware/papilio_ddr3_phy.v (same module name and ports).
// Adapted from sim/ddr3only/stub.v of Papilio-Retrocade/snescore (tag v0.2.0-ddr3-beta.1).
//
// What it does:
//  - holds the memory (a hash table, so the whole 64M word space can be used) and returns BL8 bursts on dout128 the way the
//    real SERDES delivers them: one burst per lane starts at slot SLOT0 / SLOT1 of the capture cycle LAT after the READ and
//    runs into the next cycle; consecutive reads fill consecutive slots;
//  - only returns right data when the read gate position the training sets (rc_val) is inside GATE_LO..GATE_HI for the lane;
//  - checks the DDR3 rules in ps against the commands it sees (slot 1: ACT, PRE, REF; slot 2: READ, WRITE, as in the PHY):
//    tRCD, tRC, tRAS, tRP (after auto precharge), tRRD, tFAW, tWTR, read to write, tRTP, tWR, tRFC, all banks closed for REF,
//    open row at READ/WRITE, ACT on an open bank, and refresh debt (never more than 8 refreshes postponed).
//    Each failure prints "RULE <name>" and counts in rule_errors (a top-level wire the bench reads).
`timescale 1ps/1ps
module papilio_ddr3_phy #(
    parameter ROW_WIDTH = 13, parameter COL_WIDTH = 10, parameter BANK_WIDTH = 3,
    parameter CAS = 6, parameter CWL = 5, parameter MRD = 8, parameter MOD = 12,
    // simulated board
    parameter integer CK_PS    = 2511,
    parameter integer LAT      = 7,        // pclk from the READ edge to the first capture of dout128 (rl = LAT - 6)
    parameter integer SLOT0    = 3,
    parameter integer SLOT1    = 5,
    parameter integer GATE_LO  = 16,
    parameter integer GATE_HI  = 31,
    parameter integer READY_AFTER = 300,   // pclk from resetn to ready
    // device
    parameter integer T_RCD = 13500, T_RP = 13500, T_RAS = 36000, T_RC = 49500, T_RRD = 7500, T_FAW = 45000,
    parameter integer T_WR = 15000, T_WTR = 7500, T_RTP = 7500, T_RFC = 110000, T_REFI = 7800000,
    parameter integer TRACE = 0
)(
    inout [15:0] DDR3_DQ, inout [1:0] DDR3_DQS,
    output [ROW_WIDTH-1:0] DDR3_A, output [BANK_WIDTH-1:0] DDR3_BA,
    output DDR3_nRAS, DDR3_nCAS, DDR3_nWE, DDR3_nCS, DDR3_CK, DDR3_CKE, DDR3_nRESET, output [1:0] DDR3_DM, output DDR3_ODT,
    input pclk, fclk, resetn,
    input [2:0] op, input [BANK_WIDTH-1:0] ba, input [ROW_WIDTH-1:0] a, input [15:0] din, input [1:0] be,
    output reg [127:0] dout128, input flush, output reg ready = 1'b0, output write_level_done,
    output reg [15:0] wstep = 16'd0, input [13:0] rc_val, input rc_load, input stop_en, input [1:0] stop_ph, input adj_hold,
    input dll_hold, input wr_early, input ck_inv, output phy_up, input [7:0] dll_off, output [7:0] dll_step, output [63:0] debug
);
assign {DDR3_DQ, DDR3_DQS, DDR3_A, DDR3_BA, DDR3_nRAS, DDR3_nCAS, DDR3_nWE, DDR3_nCS, DDR3_CK, DDR3_CKE, DDR3_nRESET, DDR3_DM, DDR3_ODT} = 'bz;
assign write_level_done = ready; assign phy_up = ready; assign dll_step = 8'd25; assign debug = 64'd0;

// ---------------------------------------------------------------- memory: open addressing hash, 2^20 entries
localparam HB = 20;
reg [25:0] hk [0:(1<<HB)-1];
reg        hv [0:(1<<HB)-1];
reg [15:0] hd [0:(1<<HB)-1];
integer hi;
initial for (hi = 0; hi < (1<<HB); hi = hi + 1) hv[hi] = 1'b0;
function [HB-1:0] hsl(input [25:0] key);
    reg [31:0] x;
    begin x = ({6'd0, key} ^ ({6'd0, key} >> 11)) * 32'h9E3779B1; hsl = x[31 -: HB]; end
endfunction
reg [HB-1:0] hp;
reg hfound;
task hfind(input [25:0] key);       // leaves hp at the entry or at the free slot
    integer n;
    begin
        hp = hsl(key); hfound = 1'b0;
        for (n = 0; n < (1<<HB) && !hfound; n = n + 1) begin
            if (!hv[hp]) n = (1<<HB);
            else if (hk[hp] == key) hfound = 1'b1;
            else hp = hp + 1'b1;
        end
    end
endtask
function [25:0] mkey(input [2:0] b, input [12:0] r, input [9:0] c); mkey = {r, b, c}; endfunction
reg [15:0] rd_tmp;
reg fault_en = 1'b0; reg [25:0] fault_key = 26'd0;      // bench: flip a bit of this word on every read (key = {row, bank, col})
task mrd(input [25:0] key);
    begin hfind(key); rd_tmp = hfound ? hd[hp] : (key[15:0] ^ 16'hC0DE); if (fault_en && key == fault_key) rd_tmp = rd_tmp ^ 16'h0100; end
endtask
reg [15:0] wr_tmp;
task mwr(input [25:0] key, input [15:0] d, input [1:0] m);
    begin
        hfind(key);
        if (!hfound) begin hv[hp] = 1'b1; hk[hp] = key; hd[hp] = key[15:0] ^ 16'hC0DE; end
        if (m[0]) hd[hp][7:0] = d[7:0];
        if (m[1]) hd[hp][15:8] = d[15:8];
    end
endtask

// ---------------------------------------------------------------- read stream: 8 slots x 2 bytes per capture cycle
reg [7:0] sb0 [0:15][0:7];       // [cycle mod 16][slot]  low lane
reg [7:0] sb1 [0:15][0:7];
integer t = 0, sl, cy;
initial for (cy = 0; cy < 16; cy = cy + 1) for (sl = 0; sl < 8; sl = sl + 1) begin sb0[cy][sl] = 8'h00; sb1[cy][sl] = 8'h00; end

// ---------------------------------------------------------------- rule state (ps)
integer rule_errors = 0;
reg [7:0] opn = 8'd0;
reg [12:0] row [0:7];
longint t_act [0:7], t_free [0:7];       // last ACT; bank usable for ACT again from
longint t_lastact = -1000000000, t_ref = -1000000000, t_wr_end = -1000000000, t_rd = -1000000000;
longint a4 [0:3];                         // times of the last four ACTs
longint tc;                               // time of the command being checked
longint ref_n = 0, t0 = 0; reg t0set = 1'b0;
reg chk_ref = 1'b0;                       // the bench sets this when the start-up is over: refresh debt counts from then on
reg [2:0] b;
integer k;
initial for (k = 0; k < 8; k = k + 1) begin t_act[k] = -1000000000; t_free[k] = -1000000000; row[k] = 0; end
initial for (k = 0; k < 4; k = k + 1) a4[k] = -1000000000;
task err(input [111:0] s);
    begin rule_errors = rule_errors + 1; if (rule_errors < 20) $display("%0t RULE %0s op %b ba %0d", $time, s, op, ba); end
endtask
function longint mx(input longint x, input longint y); mx = x > y ? x : y; endfunction

reg [9:0] col;
reg [25:0] key;
reg [15:0] wd;
integer lane_ok0, lane_ok1, kk, pos, cyc, slt;
reg [15:0] word [0:7];
reg [3:0] rdy_cnt = 0;
integer rdy_t = 0;
reg [13:0] gate = 14'd0;
longint ap_t;

always @(posedge pclk) begin
    t = t + 1;
    if (!resetn) begin ready <= 1'b0; rdy_t = 0; chk_ref = 1'b0; t0set = 1'b0; end
    else begin rdy_t = rdy_t + 1; if (rdy_t == READY_AFTER) begin ready <= 1'b1; wstep <= 16'h1414; end end
    if (rc_load) gate <= rc_val;

    // output of the stream for this cycle
    for (sl = 0; sl < 8; sl = sl + 1) begin
        dout128[127 - 16*sl -: 16] <= {sb1[t % 16][sl], sb0[t % 16][sl]};
        sb0[t % 16][sl] = 8'hEE; sb1[t % 16][sl] = 8'hEE;
    end

    if (op != 3'b111) begin
        // time of the command at the DRAM: ACT, REF, PRE in CK slot 1, READ and WRITE in slot 2
        tc = $time + ((op[2:1] == 2'b10) ? 2 : 1) * CK_PS;
        if (!t0set && chk_ref) begin t0 = tc; t0set = 1'b1; ref_n = 0; end
        if (TRACE) $display("%0t cmd %b ba %0d a %h tc %0d", $time, op, ba, a, tc);
        if (tc < t_ref + T_RFC) err("tRFC");
        if (chk_ref && tc - t0 > 0 && ((tc - t0) / T_REFI) - ref_n > 8) err("REFDEBT");
        case (op)
        3'b011: begin                                   // ACT
            if (opn[ba]) err("ACT-OPEN");
            if (tc < t_free[ba]) err("ACT-tRP/tRC");
            if (tc < t_act[ba] + T_RC) err("tRC");
            if (tc < t_lastact + mx(T_RRD, 4 * CK_PS)) err("tRRD");
            if (tc < a4[3] + T_FAW) err("tFAW");
            for (k = 3; k > 0; k = k - 1) a4[k] = a4[k-1];
            a4[0] = tc; t_lastact = tc; t_act[ba] = tc; row[ba] = a; opn[ba] = 1'b1;
        end
        3'b101, 3'b100: begin                           // READ, WRITE
            if (!opn[ba]) err("RW-CLOSED");
            if (tc < t_act[ba] + T_RCD) err("tRCD");
            key = mkey(ba, row[ba], a[9:0]);
            if (op == 3'b101) begin                     // READ, BL8, A10 = auto precharge
                if (a[12] !== 1'b1) err("READ-BC4");
                if (tc < t_wr_end + mx(T_WTR, 4 * CK_PS)) err("tWTR");
                t_rd = tc;
                for (kk = 0; kk < 8; kk = kk + 1) begin
                    col = {a[9:3], a[2] ^ (kk >= 4), 2'b00} | ((a[1:0] + kk) & 2'd3);   // DDR3 sequential burst: rotate inside the nibble, then the other nibble
                    mrd(mkey(ba, row[ba], col)); word[kk] = rd_tmp;
                end
                // lane bytes into the stream: LAT pclk after this edge, starting at SLOT0 / SLOT1
                for (kk = 0; kk < 8; kk = kk + 1) begin
                    pos = (t + LAT) * 8 + SLOT0 + kk; cyc = pos / 8; slt = pos % 8;
                    sb0[cyc % 16][slt] = (gate[6:0] >= GATE_LO && gate[6:0] <= GATE_HI) ? word[kk][7:0] : ~word[kk][7:0];
                    pos = (t + LAT) * 8 + SLOT1 + kk; cyc = pos / 8; slt = pos % 8;
                    sb1[cyc % 16][slt] = (gate[13:7] >= GATE_LO && gate[13:7] <= GATE_HI) ? word[kk][15:8] : ~word[kk][15:8];
                end
                if (a[10]) begin ap_t = mx(tc + mx(T_RTP, 4 * CK_PS), t_act[ba] + T_RAS); t_free[ba] = ap_t + T_RP; opn[ba] = 1'b0; end
            end else begin                              // WRITE (BC4)
                if (a[12] !== 1'b0) err("WRITE-BL8");
                if (tc < t_rd + 7 * CK_PS) err("RTW");
                mwr(key, din, be);
                t_wr_end = tc + (CWL + 4) * CK_PS;
                if (a[10]) begin ap_t = mx(t_wr_end + T_WR, t_act[ba] + T_RAS); t_free[ba] = ap_t + T_RP; opn[ba] = 1'b0; end
            end
        end
        3'b010: begin                                   // PRECHARGE
            if (a[10]) begin for (k = 0; k < 8; k = k + 1) begin if (opn[k]) begin if (tc < t_act[k] + T_RAS) err("PRE-tRAS"); t_free[k] = tc + T_RP; opn[k] = 1'b0; end end end
            else begin if (opn[ba]) begin if (tc < t_act[ba] + T_RAS) err("PRE-tRAS"); t_free[ba] = tc + T_RP; opn[ba] = 1'b0; end end
        end
        3'b001: begin                                   // REFRESH
            if (opn != 8'd0) err("REF-OPEN");
            for (k = 0; k < 8; k = k + 1) if (tc < t_free[k]) err("REF-BANK");
            t_ref = tc; ref_n = ref_n + 1;
        end
        default: ;
        endcase
    end
end
endmodule
