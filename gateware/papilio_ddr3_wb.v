// MIT License, Copyright (c) 2026 Papilio Labs
//
// papilio_ddr3_wb: Wishbone slave for the 128 MB DDR3 of the Tang Primer 20K module, for the ESP32 (papilio_wishbone_bus).
// The register map is the one of papilio_sdram_wb with the DDR3 extras added; it sits in an 8 KB extended-tier slot,
// BASE_ADDR 0xA000 by default so that it sits above the HDMI window (0x2000-0x9FFF) and below the SDRAM library at 0xC000.
//
// Offsets from BASE_ADDR (byte addresses of 32-bit registers):
//   0x00 CSR        read:  [0] init_done  [1] pll_lock  [2] timeout  [3] selftest_fail  [4] phy_ready  [5] ref_overrun
//                   write: [8] retrain (start the training again; DDR3 content is lost)
//   0x04 PAGE       [15:0] page of the window (1024 words each, 65536 pages = 64M words = 128 MB)
//   0x08 DIR_ADDR   [25:0] word address for DIR_DATA
//   0x0C DIR_DATA   write: write the word [15:0] to DIR_ADDR.  read: read the word at DIR_ADDR
//   0x10 VFY_CTRL   write: [7] start, [1:0] pattern (0 walking, 1 address, 2 random, 3 fill)
//                   read:  [9] pass, [8] done, [0] running
//   0x14 VFY_START  [25:0] first word address
//   0x18 VFY_SIZE   [26:0] number of words (0x4000000 = everything)
//   0x1C VFY_FAIL   [25:0] word address of the first failure (read only; valid when done and not pass)
//   0x20 TRAIN0     [2:0] slot0  [5:3] slot1  [7:6] rl  [9:8] stop_ph  [10] wr_early  [25:16] attempts   (read only)
//   0x24 TRAIN1     [15:0] wstep  [22:16] eye (read gate window, quarter CK)                              (read only)
//   0x28 REFRESH    [3:0] owed now  [7:4] most owed at once  [8] overrun                                  (read only)
//   0x2C ID         0xDD300001 (library id, version 0.1)                                                   (read only)
//   0x30 SIZE       number of words, 0x04000000                                                            (read only)
//   0x100..0x10FF   paged window: word i of the page at offset 0x100 + 4 * i. Reads and writes use the low 16 bits.
//                   word address = {PAGE[15:0], i[9:0]}
// Each access to DIR_DATA or the window waits for the DDR3 and is acknowledged when it is done (a write: when the
// controller has taken it). The bus clock is clk; the DDR3 side runs on pclk, so every access crosses the clock domains
// with a toggle handshake. With USE_PLL = 1 the bus clock has to be the 27 MHz oscillator.
`default_nettype none
module papilio_ddr3_wb #(
    parameter BASE_ADDR   = 16'hA000,
    parameter USE_PLL     = 1,
    parameter PLL_PROFILE = 0,
    parameter RL_RETRIES  = 0
) (
    input  wire        clk,              // Wishbone clock (27 MHz) and, with USE_PLL, the PLL reference
    input  wire        rst,

    input  wire [15:0] wb_adr_i,
    input  wire [31:0] wb_dat_i,
    input  wire [3:0]  wb_sel_i,          // not used (32-bit accesses only)
    output reg  [31:0] wb_dat_o,
    input  wire        wb_we_i,
    input  wire        wb_cyc_i,
    input  wire        wb_stb_i,
    output reg         wb_ack_o,

    input  wire        fclk_in,          // USE_PLL = 0
    input  wire        pclk_in,
    input  wire        pll_lock_in,
    output wire        pclk,

    inout  wire [15:0] DDR3_DQ,
    inout  wire [1:0]  DDR3_DQS,
    output wire [13:0] DDR3_A,
    output wire [2:0]  DDR3_BA,
    output wire        DDR3_nWE, DDR3_nRAS, DDR3_nCAS, DDR3_CK, DDR3_nRESET, DDR3_CKE, DDR3_ODT,
    output wire [1:0]  DDR3_DM
);

// ---------------------------------------------------------------- controller, two ports: 0 bus, 1 verify
wire [1:0]  p_valid, p_ready, p_rvalid;
wire [51:0] p_addr;
wire [1:0]  p_we;
wire [3:0]  p_be;
wire [31:0] p_wdata;
wire [31:0] p_rdata;
wire [255:0] p_rline;
wire init_done, pll_lock, phy_ready, timeout, selftest_fail, ref_overrun, wr_early;
wire [2:0] slot0, slot1; wire [1:0] rl, stop_ph; wire [9:0] attempts; wire [6:0] eye; wire [15:0] wstep; wire [3:0] owed, owed_max;
reg  retrain_p = 1'b0;

papilio_ddr3_ctrl #(.NPORTS(2), .RLINE(0), .USE_PLL(USE_PLL), .PLL_PROFILE(PLL_PROFILE), .RL_RETRIES(RL_RETRIES)) u_ctrl (
    .clk27(clk), .resetn(~rst), .fclk_in(fclk_in), .pclk_in(pclk_in), .pll_lock_in(pll_lock_in), .pclk(pclk), .pll_lock(pll_lock),
    .retrain(retrain_p),
    .p_valid(p_valid), .p_ready(p_ready), .p_addr(p_addr), .p_we(p_we), .p_be(p_be), .p_wdata(p_wdata),
    .p_rvalid(p_rvalid), .p_rdata(p_rdata), .p_rline(p_rline),
    .init_done(init_done), .slot0(slot0), .slot1(slot1), .rl(rl), .attempts(attempts), .stop_ph(stop_ph), .wr_early(wr_early),
    .eye(eye), .wstep(wstep), .phy_ready(phy_ready), .timeout(timeout), .selftest_fail(selftest_fail),
    .owed(owed), .owed_max(owed_max), .ref_overrun(ref_overrun),
    .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE), .DDR3_nRAS(DDR3_nRAS),
    .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET), .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
);

// ---------------------------------------------------------------- address decode (bus clock)
wire [15:0] local_addr = wb_adr_i - BASE_ADDR;
wire        in_regs    = local_addr < 16'h0100;
wire        in_window  = local_addr >= 16'h0100 && local_addr < 16'h1100;
wire [3:0]  reg_idx    = local_addr[5:2];
wire [15:0] woff       = local_addr - 16'h0100;
wire        is_dir     = in_regs && local_addr[7:2] == 6'h03;

reg [15:0] page_reg;
reg [25:0] dir_addr;
reg [1:0]  vfy_pat;
reg [25:0] vfy_start_a;
reg [26:0] vfy_size_r;
reg        vfy_tog;
reg        retrain_tog;

// request to the pclk side
reg        req_tog;
reg [25:0] req_addr;
reg [15:0] req_wdata;
reg        req_we;
reg        pending;

// ---------------------------------------------------------------- pclk side
reg rq1 = 1'b0, rq2 = 1'b0, rq3 = 1'b0;
reg vs1 = 1'b0, vs2 = 1'b0, vs3 = 1'b0;
reg rt1 = 1'b0, rt2 = 1'b0, rt3 = 1'b0;
reg ack_tog = 1'b0;
reg [15:0] ack_data;
reg bus_busy = 1'b0, bus_rd_wait = 1'b0;
reg        bv = 1'b0; reg [25:0] ba_ = 26'd0; reg bw = 1'b0; reg [15:0] bd = 16'd0;
reg        vfy_start_p = 1'b0;
reg [3:0]  rt_hold = 4'd0;

always @(posedge pclk) begin
    rq1 <= req_tog;  rq2 <= rq1;  rq3 <= rq2;
    vs1 <= vfy_tog;  vs2 <= vs1;  vs3 <= vs2;
    rt1 <= retrain_tog; rt2 <= rt1; rt3 <= rt2;
    vfy_start_p <= vs2 ^ vs3;
    if (rt2 ^ rt3) rt_hold <= 4'd8; else if (rt_hold != 4'd0) rt_hold <= rt_hold - 4'd1;
    retrain_p <= rt_hold != 4'd0;
    // a request from the bus
    if (rq2 ^ rq3) begin bus_busy <= 1'b1; bv <= 1'b1; ba_ <= req_addr; bw <= req_we; bd <= req_wdata; end
    if (bv && p_ready[0]) begin
        bv <= 1'b0;
        if (bw) begin bus_busy <= 1'b0; ack_tog <= ~ack_tog; end       // posted write: done when the controller has it
        else bus_rd_wait <= 1'b1;
    end
    if (bus_rd_wait && p_rvalid[0]) begin bus_rd_wait <= 1'b0; bus_busy <= 1'b0; ack_data <= p_rdata[15:0]; ack_tog <= ~ack_tog; end
end
assign p_valid[0] = bv;
assign p_addr[25:0] = ba_;
assign p_we[0] = bw;
assign p_be[1:0] = 2'b11;
assign p_wdata[15:0] = bd;

// ---------------------------------------------------------------- verify engine on port 1
wire        v_running, v_done, v_pass;
wire [25:0] v_fail;
papilio_ddr3_verify u_vfy (
    .clk(pclk), .rst(~init_done), .start(vfy_start_p), .pattern(vfy_pat), .start_addr(vfy_start_a), .size(vfy_size_r),
    .running(v_running), .done(v_done), .pass(v_pass), .fail_addr(v_fail),
    .p_valid(p_valid[1]), .p_ready(p_ready[1]), .p_addr(p_addr[51:26]), .p_we(p_we[1]), .p_be(p_be[3:2]),
    .p_wdata(p_wdata[31:16]), .p_rvalid(p_rvalid[1]), .p_rdata(p_rdata[31:16])
);

// ---------------------------------------------------------------- bus clock side
reg ak1 = 1'b0, ak2 = 1'b0, ak3 = 1'b0;
reg id1 = 1'b0, id2 = 1'b0;
reg vr1 = 1'b0, vr2 = 1'b0, vd1 = 1'b0, vd2 = 1'b0, vp1 = 1'b0, vp2 = 1'b0, pl1 = 1'b0, pl2 = 1'b0, ro1 = 1'b0, ro2 = 1'b0;
wire ack_edge = ak2 ^ ak3;
reg [31:0] rd_val;
always @* begin
    case (reg_idx)
        4'h0: rd_val = {26'b0, ro2, phy_ready, selftest_fail, timeout, pl2, id2};
        4'h1: rd_val = {16'b0, page_reg};
        4'h2: rd_val = {6'b0, dir_addr};
        4'h4: rd_val = {22'b0, vp2, vd2, 7'b0, vr2};
        4'h5: rd_val = {6'b0, vfy_start_a};
        4'h6: rd_val = {5'b0, vfy_size_r};
        4'h7: rd_val = {6'b0, v_fail};
        4'h8: rd_val = {6'b0, attempts, 5'b0, wr_early, stop_ph, rl, slot1, slot0};
        4'h9: rd_val = {9'b0, eye, wstep};
        4'hA: rd_val = {23'b0, ref_overrun, owed_max, owed};
        4'hB: rd_val = 32'hDD300001;
        4'hC: rd_val = 32'h04000000;
        default: rd_val = 32'h00000000;
    endcase
end

always @(posedge clk or posedge rst) begin
    if (rst) begin
        ak1 <= 1'b0; ak2 <= 1'b0; ak3 <= 1'b0; id1 <= 1'b0; id2 <= 1'b0; vr1 <= 1'b0; vr2 <= 1'b0; vd1 <= 1'b0; vd2 <= 1'b0;
        vp1 <= 1'b0; vp2 <= 1'b0; pl1 <= 1'b0; pl2 <= 1'b0; ro1 <= 1'b0; ro2 <= 1'b0;
        wb_ack_o <= 1'b0; wb_dat_o <= 32'h0; page_reg <= 16'h0; dir_addr <= 26'h0; vfy_pat <= 2'b0; vfy_start_a <= 26'h0;
        vfy_size_r <= 27'h0; vfy_tog <= 1'b0; retrain_tog <= 1'b0; req_tog <= 1'b0; req_addr <= 26'h0; req_wdata <= 16'h0;
        req_we <= 1'b0; pending <= 1'b0;
    end else begin
        ak1 <= ack_tog; ak2 <= ak1; ak3 <= ak2;
        id1 <= init_done; id2 <= id1; vr1 <= v_running; vr2 <= vr1; vd1 <= v_done; vd2 <= vd1; vp1 <= v_pass; vp2 <= vp1;
        pl1 <= pll_lock; pl2 <= pl1; ro1 <= ref_overrun; ro2 <= ro1;
        wb_ack_o <= 1'b0;

        // the pclk side is done: the data was held there for several bus clocks
        if (ack_edge && pending) begin
            pending <= 1'b0;
            wb_dat_o <= {16'b0, ack_data};
            wb_ack_o <= 1'b1;
        end

        if (wb_cyc_i && wb_stb_i && !wb_ack_o && !pending) begin
            if (is_dir || in_window) begin
                req_addr  <= is_dir ? dir_addr : {page_reg, woff[11:2]};
                req_wdata <= wb_dat_i[15:0];
                req_we    <= wb_we_i;
                pending   <= 1'b1;
                req_tog   <= ~req_tog;
            end else begin
                wb_ack_o <= 1'b1;
                if (!wb_we_i) wb_dat_o <= in_regs ? rd_val : 32'h0;
                else if (in_regs) case (reg_idx)
                    4'h0: if (wb_dat_i[8]) retrain_tog <= ~retrain_tog;
                    4'h1: page_reg <= wb_dat_i[15:0];
                    4'h2: dir_addr <= wb_dat_i[25:0];
                    4'h4: begin vfy_pat <= wb_dat_i[1:0]; if (wb_dat_i[7]) vfy_tog <= ~vfy_tog; end
                    4'h5: vfy_start_a <= wb_dat_i[25:0];
                    4'h6: vfy_size_r <= wb_dat_i[26:0];
                    default: ;
                endcase
            end
        end
    end
end
endmodule
`default_nettype wire
