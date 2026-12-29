// MIT License, Copyright (c) 2026 Papilio Labs
//
// Bench for papilio_ddr3_ctrl + papilio_ddr3_init against the rule-checking stub (ddr3_phy_stub.v).
//   NP      number of ports (1 or 4)       RLINE  1: check p_rline as well
//   FIXED   1: ports in separate bank ranges (NP = 4: banks 0-1, 2-3, 4-5, 6-7 as 2-bank ports)
//   OPS     random operations per port     SPARSE 1: random idle gaps between requests
// Checks: training result, data of every read (word and line) against a shadow memory, reads in order, bank range of fixed slots,
// refresh owed never over 8 and no refresh overrun, no DDR3 rule violation in the stub, and a bandwidth measurement.
`timescale 1ps/1ps
`ifndef NP
 `define NP 4
`endif
`ifndef RLINE
 `define RLINE 1
`endif
`ifndef FIXED
 `define FIXED 0
`endif
`ifndef OPS
 `define OPS 2000
`endif
`ifndef SPARSE
 `define SPARSE 0
`endif
`ifndef SEED
 `define SEED 1
`endif
module tb_ddr3_ctrl;
localparam NP = `NP, OPS = `OPS, POOL = 256;
localparam LAT = 7, SLOT0 = 3, SLOT1 = 5;
localparam [7:0]  PNB = `FIXED ? 8'b01_01_01_01 : 8'b11_11_11_11;
localparam [11:0] PLO = `FIXED ? 12'o6420 : 12'o0;

reg pclk = 1'b0, fclk = 1'b0, resetn = 1'b0, lock = 1'b0;
always #5022 pclk = ~pclk;
always #1255 fclk = ~fclk;

reg  [NP-1:0] pv = 0; wire [NP-1:0] pr;
reg  [NP*26-1:0] pa = 0; reg [NP-1:0] pw = 0; reg [NP*2-1:0] pb = 0; reg [NP*16-1:0] pd = 0;
wire [NP-1:0] prv; wire [NP*16-1:0] prd; wire [NP*128-1:0] prl;
wire init_done; wire [2:0] slot0, slot1; wire [1:0] rl; wire [9:0] attempts; wire [3:0] owed, owed_max; wire ref_overrun;
wire timeout, stf;
wire [15:0] DQ; wire [1:0] DQS; wire [13:0] DA; wire [2:0] DBA; wire dnWE, dnRAS, dnCAS, dCK, dnRST, dCKE, dODT; wire [1:0] dDM;

papilio_ddr3_ctrl #(.NPORTS(NP), .RLINE(`RLINE), .PORT_NB(PNB), .PORT_LO(PLO), .USE_PLL(0), .PLL_PROFILE(0)) dut (
    .clk27(1'b0), .resetn(resetn), .fclk_in(fclk), .pclk_in(pclk), .pll_lock_in(lock), .pclk(), .pll_lock(), .retrain(1'b0),
    .p_valid(pv), .p_ready(pr), .p_addr(pa), .p_we(pw), .p_be(pb), .p_wdata(pd), .p_rvalid(prv), .p_rdata(prd), .p_rline(prl),
    .init_done(init_done), .slot0(slot0), .slot1(slot1), .rl(rl), .attempts(attempts), .stop_ph(), .wr_early(), .eye(), .wstep(),
    .phy_ready(), .timeout(timeout), .selftest_fail(stf), .owed(owed), .owed_max(owed_max), .ref_overrun(ref_overrun),
    .DDR3_DQ(DQ), .DDR3_DQS(DQS), .DDR3_A(DA), .DDR3_BA(DBA), .DDR3_nWE(dnWE), .DDR3_nRAS(dnRAS), .DDR3_nCAS(dnCAS), .DDR3_CK(dCK),
    .DDR3_nRESET(dnRST), .DDR3_CKE(dCKE), .DDR3_ODT(dODT), .DDR3_DM(dDM)
);
`ifdef BAD_WTR
defparam dut.WTR_P = `BAD_WTR;        // negative test: the stub has to complain
`endif
defparam dut.u_init.u_ddr3.LAT = LAT;
defparam dut.u_init.u_ddr3.SLOT0 = SLOT0;
defparam dut.u_init.u_ddr3.SLOT1 = SLOT1;

integer errors = 0, nrd = 0, nwr = 0;
integer seed = `SEED;
integer phase = 0;                      // 0 reset, 1 random stress, 2 done
reg [NP-1:0] done = 0;
reg [7:0] bank_seen [0:NP-1];
reg [NP-1:0] active_p = 0;

// fixed slots: every ACT of a port is in the port's own banks (port p: banks 2p and 2p+1), and each port uses both
always @(posedge pclk) if (`FIXED && dut.init_done && dut.pend && dut.pact) begin
    if (dut.s_bk[2:1] !== dut.pp) begin errors = errors + 1; if (errors < 20) $display("%0t port %0d used bank %0d", $time, dut.pp, dut.s_bk); end
    bank_seen[dut.pp] = bank_seen[dut.pp] | (8'd1 << dut.s_bk);
end

function [15:0] junk(input [25:0] A);        // what the stub returns for a word that was never written
    reg [25:0] key;
    begin key = {A[25:13], A[5:3], A[12:6], A[2:0]}; junk = key[15:0] ^ 16'hC0DE; end
endfunction

genvar gi;
generate for (gi = 0; gi < NP; gi = gi + 1) begin : port
    reg [15:0] sh [0:POOL*8-1];                 // shadow words of the pool lines
    reg [25:0] ln [0:POOL-1];                   // line start addresses
    reg [15:0] ew [0:4095];                     // expected reads, in order
    reg [127:0] el [0:4095];
    integer wp = 0, rp = 0;
    integer n, i, j, w, r, gap;
    reg [25:0] ad;
    reg [15:0] dd; reg [1:0] bb; reg [127:0] eline;
    integer s;
    function [25:0] mkaddr(input integer k, input integer rnd);
        reg [25:0] x;
        begin
            x = {rnd[25:3], 3'b000};
            if (`FIXED) begin x[25:12] = 14'd0; x[25:13] = rnd[25:13]; x[2 + 2:0] = 3'b000; end
            mkaddr = x;
        end
    endfunction

    // read side
    always @(posedge pclk) if (prv[gi]) begin
        if (rp == wp) begin errors = errors + 1; $display("%0t port %0d: read data without a read", $time, gi); end
        else begin
            if (prd[16 * gi +: 16] !== ew[rp % 4096]) begin
                errors = errors + 1; if (errors < 20) $display("%0t port %0d: rdata %h want %h", $time, gi, prd[16 * gi +: 16], ew[rp % 4096]);
            end
            if (`RLINE && prl[128 * gi +: 128] !== el[rp % 4096]) begin
                errors = errors + 1; if (errors < 20) $display("%0t port %0d: rline %h want %h", $time, gi, prl[128 * gi +: 128], el[rp % 4096]);
            end
            rp = rp + 1;
        end
    end

    task issue(input [25:0] adr, input we, input [1:0] be, input [15:0] data);
        begin
            #1; pv[gi] = 1'b1; pa[26 * gi +: 26] = adr; pw[gi] = we; pb[2 * gi +: 2] = be; pd[16 * gi +: 16] = data;
            @(posedge pclk);
            while (!pr[gi]) @(posedge pclk);
            #1; pv[gi] = 1'b0;
        end
    endtask

    initial begin : drv
        // wait for init
        wait (phase == 1);
        // pool: random lines, never two the same
        for (i = 0; i < POOL; i = i + 1) begin
            ln[i] = {2'b00, 24'd0};
            r = $random(seed);
            ln[i] = {r[25:3], 3'b000};
            if (NP > 1 && !`FIXED) ln[i][25:24] = gi;
            if (`FIXED) ln[i][25:23] = gi;     // keep the pools apart; the bank bits are the port's own
            for (j = 0; j < i; j = j + 1) if (ln[j] == ln[i]) ln[i] = ln[i] ^ 26'h0800000 ^ {i[9:0], 3'b000};
        end
        // fill
        for (i = 0; i < POOL; i = i + 1) for (j = 0; j < 8; j = j + 1) begin
            r = $random(seed); dd = r[15:0];
            sh[i * 8 + j] = dd; issue(ln[i] + j, 1'b1, 2'b11, dd); nwr = nwr + 1;
        end
        // random mix
        for (n = 0; n < OPS; n = n + 1) begin
            r = $random(seed); i = (r >>> 4) & (POOL - 1); j = (r >>> 12) & 7; w = (r >>> 16) & 15; ad = ln[i] + j;
            if (`SPARSE && w == 15) begin gap = ($random(seed) & 31); repeat (gap) @(posedge pclk); end
            if (w < 7) begin               // read
                for (s = 0; s < 8; s = s + 1) eline[16 * s +: 16] = sh[i * 8 + s];
                ew[wp % 4096] = sh[i * 8 + j]; el[wp % 4096] = eline; wp = wp + 1;
                issue(ad, 1'b0, 2'b00, 16'd0); nrd = nrd + 1;
            end else begin                  // write, any byte enables
                r = $random(seed); dd = r[15:0]; bb = r[17:16];
                if (bb[0]) sh[i * 8 + j][7:0] = dd[7:0];
                if (bb[1]) sh[i * 8 + j][15:8] = dd[15:8];
                issue(ad, 1'b1, bb, dd); nwr = nwr + 1;
            end
        end
        // read every pool word once more
        for (i = 0; i < POOL; i = i + 1) for (j = 0; j < 8; j = j + 1) begin
            for (s = 0; s < 8; s = s + 1) eline[16 * s +: 16] = sh[i * 8 + s];
            ew[wp % 4096] = sh[i * 8 + j]; el[wp % 4096] = eline; wp = wp + 1;
            issue(ln[i] + j, 1'b0, 2'b00, 16'd0); nrd = nrd + 1;
            wait (wp - rp < 3000);
        end
        wait (rp == wp);
        done[gi] = 1'b1;
    end
end endgenerate

// ------------------------------------------------------------ main
integer t_start, k2;
initial begin
    for (k2 = 0; k2 < NP; k2 = k2 + 1) bank_seen[k2] = 8'd0;
    #100000 lock = 1'b1; resetn = 1'b1;
    // the start-up: 65536 pclk reset counter, calibrate, train, self test
    wait (init_done);
    $display("%0t init done: slot0=%0d slot1=%0d rl=%0d attempts=%0d (stub: slots %0d %0d, rl %0d)", $time, slot0, slot1, rl, attempts, SLOT0, SLOT1, LAT - 6);
    if (slot0 !== SLOT0 || slot1 !== SLOT1 || rl !== LAT - 6) begin errors = errors + 1; $display("TRAINING RESULT WRONG"); end
    if (timeout || stf) begin errors = errors + 1; $display("timeout %b selftest_fail %b", timeout, stf); end
    dut.u_init.u_ddr3.chk_ref = 1'b1;
    if (`FIXED) active_p = 0;
    phase = 1; t_start = $time;
    fork : fk
        begin wait (&done); end
        begin #2000000000; $display("TIMEOUT: done=%b", done); errors = errors + 1; end
    join_any
    disable fk;
    $display("%0t random phase done: %0d reads, %0d writes in %0d us", $time, nrd, nwr, ($time - t_start) / 1000000);
    $display("owed_max=%0d overrun=%b rule_errors=%0d", owed_max, ref_overrun, dut.u_init.u_ddr3.rule_errors);
    if (owed_max > 8 || ref_overrun) errors = errors + 1;
    if (dut.u_init.u_ddr3.rule_errors != 0) errors = errors + 1;
    if (`FIXED) for (k2 = 0; k2 < NP; k2 = k2 + 1) if (bank_seen[k2] !== (8'd3 << (2 * k2))) begin errors = errors + 1; $display("port %0d banks seen %b", k2, bank_seen[k2]); end
    if (dut.u_init.u_ddr3.ref_n == 0) begin errors = errors + 1; $display("no refresh seen"); end
    $display("refreshes: %0d", dut.u_init.u_ddr3.ref_n);
    if (errors == 0) $display("PASS tb_ddr3_ctrl NP=%0d RLINE=%0d FIXED=%0d", NP, `RLINE, `FIXED);
    else $display("FAIL tb_ddr3_ctrl: %0d errors", errors);
    $finish;
end
endmodule
