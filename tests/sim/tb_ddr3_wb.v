// MIT License, Copyright (c) 2026 Papilio Labs
//
// Bench for papilio_ddr3_wb (Wishbone wrapper) against the rule-checking stub: CSR, ID, training result registers, direct
// access, paged window (all 1024 words of a page, page change), hardware verify with all four patterns, a verify that has
// to fail at a given address, retrain, and the stub's rule counter at the end.
`timescale 1ps/1ps
module tb_ddr3_wb;
localparam BASE = 16'hA000;
reg clk = 1'b0, rst = 1'b1;
always #18518 clk = ~clk;                                  // 27 MHz bus clock
reg pclk = 1'b0, fclk = 1'b0, lock = 1'b0;
always #5022 pclk = ~pclk;
always #1255 fclk = ~fclk;

reg [15:0] adr = 0; reg [31:0] dat = 0; reg we = 0, cyc = 0, stb = 0; wire [31:0] dato; wire ack;
wire [15:0] DQ; wire [1:0] DQS; wire [13:0] DA; wire [2:0] DBA; wire a1, a2, a3, a4, a5, a6, a7; wire [1:0] dm;

papilio_ddr3_wb #(.BASE_ADDR(BASE), .USE_PLL(0)) dut (
    .clk(clk), .rst(rst), .wb_adr_i(adr), .wb_dat_i(dat), .wb_sel_i(4'hF), .wb_dat_o(dato), .wb_we_i(we), .wb_cyc_i(cyc), .wb_stb_i(stb), .wb_ack_o(ack),
    .fclk_in(fclk), .pclk_in(pclk), .pll_lock_in(lock), .pclk(),
    .DDR3_DQ(DQ), .DDR3_DQS(DQS), .DDR3_A(DA), .DDR3_BA(DBA), .DDR3_nWE(a1), .DDR3_nRAS(a2), .DDR3_nCAS(a3), .DDR3_CK(a4),
    .DDR3_nRESET(a5), .DDR3_CKE(a6), .DDR3_ODT(a7), .DDR3_DM(dm)
);
defparam dut.u_ctrl.u_init.u_ddr3.LAT = 7;
defparam dut.u_ctrl.u_init.u_ddr3.SLOT0 = 3;
defparam dut.u_ctrl.u_init.u_ddr3.SLOT1 = 5;

integer errors = 0;
reg [31:0] rv;
task wbw(input [15:0] off, input [31:0] d);
    integer to;
    begin
        @(posedge clk); #1; adr = BASE + off; dat = d; we = 1; cyc = 1; stb = 1;
        to = 0; @(posedge clk);
        while (!ack && to < 200000) begin @(posedge clk); to = to + 1; end
        if (to >= 200000) begin errors = errors + 1; $display("%0t write timeout %h", $time, off); end
        #1; cyc = 0; stb = 0; we = 0;
    end
endtask
task wbr(input [15:0] off);
    integer to;
    begin
        @(posedge clk); #1; adr = BASE + off; we = 0; cyc = 1; stb = 1;
        to = 0; @(posedge clk);
        while (!ack && to < 200000) begin @(posedge clk); to = to + 1; end
        if (to >= 200000) begin errors = errors + 1; $display("%0t read timeout %h", $time, off); end
        rv = dato; #1; cyc = 0; stb = 0;
    end
endtask
task chk(input [255:0] what, input [31:0] got, input [31:0] want);
    begin if (got !== want) begin errors = errors + 1; $display("%0t %0s: got %h want %h", $time, what, got, want); end end
endtask

function [25:0] keyof(input [25:0] A); keyof = {A[25:13], A[5:3], A[12:6], A[2:0]}; endfunction
integer i, p, n;
reg [31:0] r;
initial begin
    #200000 rst = 1'b0; lock = 1'b1;
    // before init_done: CSR is readable
    wbr(16'h0000); chk("csr early init_done", rv[0], 1'b0);
    wbr(16'h002C); chk("ID", rv, 32'hDD300001);
    wbr(16'h0030); chk("SIZE", rv, 32'h04000000);
    n = 0; rv = 0;
    while (!rv[0] && n < 5000) begin #2000000; wbr(16'h0000); n = n + 1; end
    chk("init_done", rv[0], 1'b1);
    chk("csr bits", rv[5:0] & 6'b111101, 6'b010001);        // phy_ready, init_done; no timeout, no selftest fail, no overrun
    wbr(16'h0020); chk("TRAIN0 slot0", rv[2:0], 3); chk("TRAIN0 slot1", rv[5:3], 5); chk("TRAIN0 rl", rv[7:6], 1);
    wbr(16'h0024); chk("TRAIN1 wstep", rv[15:0], 16'h1414);
    dut.u_ctrl.u_init.u_ddr3.chk_ref = 1'b1;
    // direct access
    wbw(16'h0008, 26'h123456); wbw(16'h000C, 32'hBEEF);
    wbw(16'h0008, 26'h3FFFFFF); wbw(16'h000C, 32'h1234);
    wbw(16'h0008, 26'h123456); wbr(16'h000C); chk("direct 1", rv, 32'h0000BEEF);
    wbw(16'h0008, 26'h3FFFFFF); wbr(16'h000C); chk("direct 2 (last word)", rv, 32'h00001234);
    wbr(16'h0008); chk("DIR_ADDR", rv, 26'h3FFFFFF);
    // window: a whole page, then another page, then the first again
    for (p = 0; p < 3; p = p + 1) begin
        wbw(16'h0004, (p == 0) ? 16'd5 : (p == 1) ? 16'd65535 : 16'd5);
        if (p < 2) for (i = 0; i < 1024; i = i + 1) wbw(16'h0100 + 4 * i, 32'hFFFF0000 | ((i * 37 + p * 1000) & 16'hFFFF));
        else for (i = 0; i < 1024; i = i + 1) begin
            wbr(16'h0100 + 4 * i); chk("window page 5", rv, (i * 37) & 16'hFFFF);
        end
    end
    wbw(16'h0004, 16'd65535); wbr(16'h0100 + 4 * 1023); chk("last word of last page", rv, (1023 * 37 + 1000) & 16'hFFFF);
    wbw(16'h0008, 26'h3FFFC00 + 1023); wbr(16'h000C); chk("window = direct (last page)", rv, (1023 * 37 + 1000) & 16'hFFFF);
    // hardware verify, four patterns
    for (p = 0; p < 4; p = p + 1) begin
        wbw(16'h0014, 26'h0000100 * (p + 1)); wbw(16'h0018, 3000 + p); wbw(16'h0010, 32'h80 | p);
        n = 0; rv = 1;
        while (rv[0] && n < 2000) begin #200000; wbr(16'h0010); n = n + 1; end
        chk("verify done", rv[8], 1'b1); chk("verify pass", rv[9], 1'b1); chk("verify running", rv[0], 1'b0);
    end
    // a verify that must fail: the word at 0x2000123 reads wrong
    dut.u_ctrl.u_init.u_ddr3.fault_key = keyof(26'h2000123); dut.u_ctrl.u_init.u_ddr3.fault_en = 1'b1;
    wbw(16'h0014, 26'h2000000); wbw(16'h0018, 1000); wbw(16'h0010, 32'h80 | 1);
    n = 0; rv = 1;
    while (rv[0] && n < 2000) begin #200000; wbr(16'h0010); n = n + 1; end
    chk("failing verify done", rv[8], 1'b1); chk("failing verify pass bit", rv[9], 1'b0);
    wbr(16'h001C); chk("fail address", rv, 26'h2000123);
    dut.u_ctrl.u_init.u_ddr3.fault_en = 1'b0;
    // a verify of size 0 is done and passes at once
    wbw(16'h0018, 0); wbw(16'h0010, 32'h80); #500000; wbr(16'h0010); chk("size 0", rv[9:8], 2'b11);
    // refresh bookkeeping
    wbr(16'h0028); chk("refresh overrun", rv[8], 1'b0); if (rv[7:4] > 8) begin errors = errors + 1; $display("owed_max %0d", rv[7:4]); end
    // retrain: init_done drops and comes back, with the same result
    wbw(16'h0000, 32'h100);
    #1000000; wbr(16'h0000); chk("retrain drops init_done", rv[0], 1'b0);
    n = 0; rv = 0;
    while (!rv[0] && n < 5000) begin #2000000; wbr(16'h0000); n = n + 1; end
    chk("init_done after retrain", rv[0], 1'b1);
    dut.u_ctrl.u_init.u_ddr3.chk_ref = 1'b1;
    wbr(16'h0020); chk("TRAIN0 after retrain slot0", rv[2:0], 3);
    wbw(16'h0008, 26'h77); wbw(16'h000C, 32'h4321); wbr(16'h000C); chk("access after retrain", rv, 32'h4321);
    if (dut.u_ctrl.u_init.u_ddr3.rule_errors != 0) begin errors = errors + 1; $display("rule errors: %0d", dut.u_ctrl.u_init.u_ddr3.rule_errors); end
    if (errors == 0) $display("PASS tb_ddr3_wb"); else $display("FAIL tb_ddr3_wb: %0d errors", errors);
    $finish;
end
initial begin #3000000000000 $display("FAIL tb_ddr3_wb: global timeout"); $finish; end
endmodule
