// MIT License, Copyright (c) 2026 Papilio Labs
// mp_view: shows the status of the 4-port test as text on papilio_hdmi_wb (27 MHz master, HDMI block only).
`default_nettype none
module mp_view (
    input  wire        clk,
    input  wire        rst,
    // status, already in the clk domain (a snapshot that changes a few times per second)
    input  wire [3:0]  p_rand,
    input  wire [127:0] p_ops,
    input  wire [127:0] p_reads,
    input  wire [63:0]  p_errs,
    input  wire [63:0]  p_spur,
    input  wire [103:0] p_ferr,
    input  wire        init_done,
    input  wire [2:0]  slot0, slot1,
    input  wire [1:0]  rl,
    input  wire [3:0]  owed, owed_max,
    input  wire        overrun,
    input  wire        pll_lock,
    output reg  [15:0] wb_adr,
    output reg  [31:0] wb_dat_o,
    output reg         wb_we,
    output reg         wb_cyc,
    output reg         wb_stb,
    input  wire [31:0] wb_dat_i,
    input  wire        wb_ack
);
localparam [15:0] A_MODE = 16'h2000, A_ATTR = 16'h2023, A_CX = 16'h2021, A_CY = 16'h2022, A_CHR = 16'h2024, A_CLR = 16'h202A;

reg [31:0] secs, sec_cnt;
always @(posedge clk) begin
    if (rst) begin secs <= 0; sec_cnt <= 0; end
    else if (sec_cnt == 32'd26999999) begin sec_cnt <= 0; secs <= secs + 1; end
    else sec_cnt <= sec_cnt + 1;
end

wire any_err = (|p_errs) || overrun;
wire all_rand = &p_rand;

function [7:0] hx(input [3:0] n);
    hx = (n < 4'd10) ? (8'h30 + {4'b0, n}) : (8'h37 + {4'b0, n});
endfunction
function [7:0] at(input [511:0] s, input integer len, input integer c);
    if (c >= 0 && c < len) at = s[8*(len-1-c) +: 8]; else at = 8'h20;
endfunction
function [7:0] hexn(input [31:0] v, input integer digits, input integer k);   // digit k of 'digits', 0 = most significant
    hexn = hx(v[4*(digits-1-k) +: 4]);
endfunction

function [7:0] chr(input [3:0] r, input [6:0] cc);
    integer c, p;
    reg [31:0] v;
    begin
        c = cc; chr = 8'h20; p = r - 6;
        case (r)
        4'd0: chr = at("PAPILIO DDR3 4-PORT BOARD TEST", 30, c);
        4'd1: begin
            chr = at("INIT   PLL   SLOT0   SLOT1   RL", 31, c);
            if (c == 5) chr = init_done ? "Y" : "N";
            if (c == 11) chr = pll_lock ? "Y" : "N";
            if (c == 19) chr = hx({1'b0, slot0});
            if (c == 27) chr = hx({1'b0, slot1});
            if (c == 31) chr = hx({2'b0, rl});
        end
        4'd2: begin
            chr = at("REFRESH OWED   MAX   OVERRUN", 28, c);
            if (c == 13) chr = hx(owed);
            if (c == 19) chr = hx(owed_max);
            if (c == 28) chr = overrun ? "Y" : "N";
        end
        4'd3: begin
            chr = at("UPTIME SEC 0X", 13, c);
            if (c >= 13 && c < 21) chr = hexn(secs, 8, c - 13);
        end
        4'd5: chr = at("PORT STATE  OPS       READS     ERRORS SPUR FIRST FAIL", 54, c);
        4'd6, 4'd7, 4'd8, 4'd9: begin
            if (c == 0) chr = 8'h30 + p;
            if (c >= 5 && c < 10) chr = p_rand[p] ? at("RAND", 4, c - 5) : at("SWEEP", 5, c - 5);
            if (c >= 12 && c < 20) chr = hexn(p_ops[32*p +: 32], 8, c - 12);
            if (c >= 22 && c < 30) chr = hexn(p_reads[32*p +: 32], 8, c - 22);
            if (c >= 32 && c < 36) chr = hexn({16'd0, p_errs[16*p +: 16]}, 4, c - 32);
            if (c >= 39 && c < 43) chr = hexn({16'd0, p_spur[16*p +: 16]}, 4, c - 39);
            if (p_errs[16*p +: 16] != 16'd0 && c >= 45 && c < 52) chr = hexn({6'd0, p_ferr[26*p +: 26]}, 7, c - 45);
        end
        4'd11: begin
            chr = at("OVERALL:", 8, c);
            if (c >= 9 && c < 20) begin
                if (any_err) chr = at("FAIL", 4, c - 9);
                else if (all_rand && init_done) chr = at("PASS SO FAR", 11, c - 9);
                else chr = at("RUNNING", 7, c - 9);
            end
        end
        default: ;
        endcase
    end
endfunction

function [7:0] row_attr(input [3:0] r);
    begin
        row_attr = 8'h0F;
        case (r)
            4'd0: row_attr = 8'h0B;
            4'd11: row_attr = any_err ? 8'h4F : (all_rand && init_done) ? 8'h2F : 8'h0E;
            4'd6, 4'd7, 4'd8, 4'd9: row_attr = (p_errs[16*(r-6) +: 16] != 0) ? 8'h0C : p_rand[r-6] ? 8'h0A : 8'h0E;
            default: ;
        endcase
    end
endfunction

localparam [3:0] S_RST = 0, S_ATTR = 1, S_CLR = 2, S_REND = 3, S_REND_A = 4, S_REND_X = 5, S_REND_Y = 6, S_REND_C = 7, S_REND_N = 8,
                 S_BUS_I = 9, S_BUS_W = 10, S_BUS_G = 11;
reg [3:0] state, bret;
reg [3:0] rrow;
reg [6:0] rcol;

task bus(input [15:0] a, input [31:0] d, input [3:0] nxt);
    begin wb_adr <= a; wb_dat_o <= d; wb_we <= 1; bret <= nxt; state <= S_BUS_I; end
endtask

always @(posedge clk) begin
    if (rst) begin
        state <= S_RST; bret <= S_RST; wb_adr <= 0; wb_dat_o <= 0; wb_we <= 0; wb_cyc <= 0; wb_stb <= 0; rrow <= 0; rcol <= 0;
    end else case (state)
        S_BUS_I: begin wb_cyc <= 1; wb_stb <= 1; state <= S_BUS_W; end
        S_BUS_W: if (wb_ack) begin wb_cyc <= 0; wb_stb <= 0; state <= S_BUS_G; end
        S_BUS_G: state <= bret;
        S_RST:  bus(A_MODE, 1, S_ATTR);
        S_ATTR: bus(A_ATTR, 32'h0F, S_CLR);
        S_CLR:  bus(A_CLR, 0, S_REND);
        S_REND:   begin rrow <= 0; state <= S_REND_A; end
        S_REND_A: bus(A_ATTR, {24'h0, row_attr(rrow)}, S_REND_X);
        S_REND_X: bus(A_CX, 0, S_REND_Y);
        S_REND_Y: begin rcol <= 0; bus(A_CY, {28'h0, rrow}, S_REND_C); end
        S_REND_C: bus(A_CHR, {24'h0, chr(rrow, rcol)}, S_REND_N);
        S_REND_N: begin
            if (rcol == 7'd63) begin
                if (rrow == 4'd15) state <= S_REND; else begin rrow <= rrow + 1; state <= S_REND_A; end
            end else begin rcol <= rcol + 1; state <= S_REND_C; end
        end
        default: state <= S_RST;
    endcase
end
endmodule
`default_nettype wire
