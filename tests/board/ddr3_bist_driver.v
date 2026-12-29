// MIT License, Copyright (c) 2026 Papilio Labs
//
// ddr3_bist_driver: board self-test of papilio_ddr3_wb for the Papilio Retrocade. A small Wishbone master (27 MHz) that
//   1. waits for init_done and shows ID, CSR, training and refresh registers,
//   2. tests the address lines and the data lines through the direct port,
//   3. runs the four hardware verify patterns over all 128 MB,
//   4. shows everything as text on papilio_hdmi_wb (read it with a capture of the HDMI output, no ESP firmware needed),
// and starts again. Bus slaves: DDR3 wrapper at 0xA000.., HDMI block at 0x2000.. (sel_* outputs).
`default_nettype none

module ddr3_bist_driver #(
    parameter [26:0] VFY_WORDS = 27'h4000000,        // 64 M words = 128 MB
    parameter [31:0] TIMEOUT_CLKS = 32'd1620000000   // 60 s per verify run
) (
    input  wire        clk,
    input  wire        rst,
    output reg  [15:0] wb_adr,
    output reg  [31:0] wb_dat_o,
    input  wire [31:0] wb_dat_i,
    output reg         wb_we,
    output reg         wb_cyc,
    output reg         wb_stb,
    output wire        sel_ddr3,
    output wire        sel_hdmi,
    input  wire        wb_ack
);

localparam [15:0] A_CSR = 16'hA000, A_DIRA = 16'hA008, A_DIRD = 16'hA00C, A_VCTRL = 16'hA010, A_VSTRT = 16'hA014,
                  A_VSIZE = 16'hA018, A_VFAIL = 16'hA01C, A_TR0 = 16'hA020, A_TR1 = 16'hA024, A_REF = 16'hA028, A_ID = 16'hA02C;
localparam [15:0] A_MODE = 16'h2000, A_ATTR = 16'h2023, A_CX = 16'h2021, A_CY = 16'h2022, A_CHR = 16'h2024, A_CLR = 16'h202A;

assign sel_ddr3 = wb_adr[15];
assign sel_hdmi = ~wb_adr[15];

// results. state code: 0 idle, 1 running, 2 pass, 3 fail
reg [1:0]  st_p0, st_p1, st_p2, st_p3;
reg [25:0] fa_p0, fa_p1, fa_p2, fa_p3;
reg [31:0] v_id, v_csr, v_tr0, v_tr1, v_ref;
reg [25:0] at_ok;
reg [15:0] at_a0, dq_err;
reg [5:0]  ai;
reg [15:0] run_count;
reg        have_regs;
reg [31:0] secs;                 // seconds in the verify run
reg [31:0] sec_cnt;
reg        at_done;

wire all_pass = (st_p0 == 2'd2) && (st_p1 == 2'd2) && (st_p2 == 2'd2) && (st_p3 == 2'd2) && (at_ok == {26{1'b1}}) && (dq_err == 16'd0);
wire any_fail = (st_p0 == 2'd3) || (st_p1 == 2'd3) || (st_p2 == 2'd3) || (st_p3 == 2'd3) || (at_done && at_ok != {26{1'b1}}) || (dq_err != 16'd0);

function [1:0] get_st(input [3:0] p);
    case (p[1:0]) 2'd0: get_st = st_p0; 2'd1: get_st = st_p1; 2'd2: get_st = st_p2; default: get_st = st_p3; endcase
endfunction
function [25:0] get_fa(input [3:0] p);
    case (p[1:0]) 2'd0: get_fa = fa_p0; 2'd1: get_fa = fa_p1; 2'd2: get_fa = fa_p2; default: get_fa = fa_p3; endcase
endfunction
function [7:0] hx(input [3:0] n);
    hx = (n < 4'd10) ? (8'h30 + {4'b0, n}) : (8'h37 + {4'b0, n});
endfunction
function [7:0] at(input [511:0] s, input integer len, input integer c);
    if (c >= 0 && c < len) at = s[8*(len-1-c) +: 8]; else at = 8'h20;
endfunction
function [7:0] hex32(input [31:0] v, input integer k);   // digit k, 0 = most significant of 8
    hex32 = hx(v[4*(7-k) +: 4]);
endfunction

function [7:0] chr(input [3:0] r, input [6:0] cc);
    integer c;
    reg [1:0] s;
    begin
        c = cc; chr = 8'h20;
        case (r)
        4'd0: chr = at("PAPILIO DDR3 BOARD TEST - 128 MB", 32, c);
        4'd1: begin
            chr = at("ID 0X        CSR 0X", 19, c);
            if (c >= 5 && c < 13) chr = hex32(v_id, c - 5);
            if (c >= 19 && c < 27) chr = hex32(v_csr, c - 19);
            if (c >= 28 && c < 40) chr = at(v_csr[0] ? "INIT DONE" : "NOT READY", 9, c - 28);
        end
        4'd2: begin
            chr = at("TRAIN0 0X          TRAIN1 0X", 29, c);
            if (c >= 9 && c < 17) chr = hex32(v_tr0, c - 9);
            if (c >= 29 && c < 37) chr = hex32(v_tr1, c - 29);
        end
        4'd3: begin
            chr = at("REFRESH 0X", 10, c);
            if (c >= 10 && c < 18) chr = hex32(v_ref, c - 10);
            if (c >= 20 && c < 40) chr = at("(OWED, MAX, OVERRUN)", 20, c - 20);
        end
        4'd4: begin
            chr = at("CYCLES", 6, c);
            if (c >= 7 && c < 11) chr = hx(run_count[4*(10-c) +: 4]);
        end
        4'd6: chr = at("PATTERN       RESULT  FIRST FAIL", 32, c);
        4'd7, 4'd8, 4'd9, 4'd10: begin
            s = get_st(r - 4'd7);
            if (c == 0) chr = 8'h30 + (r - 4'd7);
            if (c >= 2 && c < 11) begin
                case (r)
                    4'd7: chr = at("WALKING 1", 9, c - 2);
                    4'd8: chr = at("ADDR=DATA", 9, c - 2);
                    4'd9: chr = at("RANDOM", 6, c - 2);
                    default: chr = at("FILL A5A5", 9, c - 2);
                endcase
            end
            if (c >= 14 && c < 18) begin
                case (s)
                    2'd0: chr = at("....", 4, c - 14);
                    2'd1: chr = at("RUN", 3, c - 14);
                    2'd2: chr = at("PASS", 4, c - 14);
                    default: chr = at("FAIL", 4, c - 14);
                endcase
            end
            if (s == 2'd3) begin
                if (c == 20) chr = "0";
                if (c == 21) chr = "X";
                if (c >= 22 && c < 30) chr = hex32({6'd0, get_fa(r - 4'd7)}, c - 22);
            end
        end
        4'd11: begin
            chr = at("VERIFY SECONDS", 14, c);
            if (c >= 15 && c < 19) chr = hx(secs[4*(18-c) +: 4]);
        end
        4'd12: begin
            chr = at("OVERALL:", 8, c);
            if (c >= 9 && c < 16) begin
                if (all_pass) chr = at("PASS", 4, c - 9);
                else if (any_fail) chr = at("FAIL", 4, c - 9);
                else chr = at("RUNNING", 7, c - 9);
            end
        end
        4'd13: begin
            chr = at("ADDR LINE TEST A0-A25", 21, c);
            if (c >= 24 && c < 50) chr = at_ok[c - 24] ? "." : "X";
        end
        4'd14: begin
            chr = at("ADDR0 READBACK 0X", 17, c);
            if (c >= 17 && c < 21) chr = hx(at_a0[4*(20-c) +: 4]);
        end
        4'd15: begin
            chr = at("DATA LINE ERR MASK 0X", 21, c);
            if (c >= 21 && c < 25) chr = hx(dq_err[4*(24-c) +: 4]);
        end
        default: ;
        endcase
    end
endfunction

function [7:0] row_attr(input [3:0] r);
    reg [1:0] s;
    begin
        row_attr = 8'h0F;
        case (r)
            4'd0: row_attr = 8'h0B;
            4'd7, 4'd8, 4'd9, 4'd10: begin
                s = get_st(r - 4'd7);
                row_attr = (s == 2'd2) ? 8'h0A : (s == 2'd3) ? 8'h0C : (s == 2'd1) ? 8'h0E : 8'h07;
            end
            4'd12: row_attr = all_pass ? 8'h2F : any_fail ? 8'h4F : 8'h0E;
            default: ;
        endcase
    end
endfunction

wire [3:0] pat_i = idx;
function [25:0] at_addr(input [5:0] n);
    at_addr = (n == 6'd0) ? 26'h0 : (26'h1 << (n - 6'd1));
endfunction
function [15:0] at_data(input [5:0] n);
    at_data = 16'h1357 ^ ({10'h0, n} * 16'h0421);
endfunction
function [15:0] dq_data(input [5:0] n);
    dq_data = (n < 6'd16) ? (16'h1 << n) : ~(16'h1 << (n - 6'd16));
endfunction

localparam [5:0]
    S_RST = 0, S_ATTR = 1, S_CLR = 2, S_FIRST = 3, S_POLL_ID = 4, S_POLL_CSR = 5, S_POLL_CHK = 6, S_REGS0 = 7, S_REGS1 = 8,
    S_REGS2 = 9, S_REGSD = 10, S_AT_WA = 11, S_AT_WD = 12, S_AT_WN = 13, S_AT_RA = 14, S_AT_RD = 15, S_AT_RC = 16,
    S_DQ_WA = 17, S_DQ_WD = 18, S_DQ_WN = 19, S_DQ_RA = 20, S_DQ_RD = 21, S_DQ_RC = 22,
    S_NEXT = 23, S_V_START = 24, S_V_SIZE = 25, S_V_GO = 26, S_V_DLY = 27, S_V_RD = 28, S_V_CHK = 29, S_V_FARD = 30, S_V_FIN = 31,
    S_BUS_I = 40, S_BUS_W = 41, S_BUS_G = 42, S_REND = 43, S_REND_A = 44, S_REND_X = 45, S_REND_Y = 46, S_REND_C = 47, S_REND_N = 48;

reg [5:0]  state, bret, rret;
reg [3:0]  idx;
reg [31:0] tmo;
reg [7:0]  dly;
reg [31:0] rd;
reg [3:0]  rrow;
reg [6:0]  rcol;
reg        pass_rd;
reg [25:0] fa_tmp;

task bus(input [15:0] a, input [31:0] d, input w, input [5:0] nxt);
    begin wb_adr <= a; wb_dat_o <= d; wb_we <= w; bret <= nxt; state <= S_BUS_I; end
endtask

always @(posedge clk or posedge rst) begin
    if (rst) begin
        state <= S_RST; bret <= S_RST; rret <= S_RST;
        wb_adr <= 0; wb_dat_o <= 0; wb_we <= 0; wb_cyc <= 0; wb_stb <= 0;
        st_p0 <= 0; st_p1 <= 0; st_p2 <= 0; st_p3 <= 0; fa_p0 <= 0; fa_p1 <= 0; fa_p2 <= 0; fa_p3 <= 0;
        v_id <= 0; v_csr <= 0; v_tr0 <= 0; v_tr1 <= 0; v_ref <= 0;
        at_ok <= 0; at_a0 <= 0; dq_err <= 0; ai <= 0; at_done <= 0; run_count <= 0; have_regs <= 0; secs <= 0; sec_cnt <= 0;
        idx <= 0; tmo <= 0; dly <= 0; rd <= 0; rrow <= 0; rcol <= 0; pass_rd <= 0; fa_tmp <= 0;
    end else begin
        case (state)
        S_BUS_I: begin wb_cyc <= 1; wb_stb <= 1; state <= S_BUS_W; end
        S_BUS_W: if (wb_ack) begin rd <= wb_dat_i; wb_cyc <= 0; wb_stb <= 0; state <= S_BUS_G; end
        S_BUS_G: state <= bret;

        S_REND:   begin rrow <= 0; state <= S_REND_A; end
        S_REND_A: bus(A_ATTR, {24'h0, row_attr(rrow)}, 1, S_REND_X);
        S_REND_X: bus(A_CX, 0, 1, S_REND_Y);
        S_REND_Y: begin rcol <= 0; bus(A_CY, {28'h0, rrow}, 1, S_REND_C); end
        S_REND_C: bus(A_CHR, {24'h0, chr(rrow, rcol)}, 1, S_REND_N);
        S_REND_N: begin
            if (rcol == 7'd63) begin
                if (rrow == 4'd15) state <= rret; else begin rrow <= rrow + 1; state <= S_REND_A; end
            end else begin rcol <= rcol + 1; state <= S_REND_C; end
        end

        S_RST:  bus(A_MODE, 1, 1, S_ATTR);
        S_ATTR: bus(A_ATTR, 32'h0F, 1, S_CLR);
        S_CLR:  bus(A_CLR, 0, 1, S_FIRST);
        S_FIRST: begin rret <= S_POLL_ID; state <= S_REND; end

        // wait for init_done, showing ID and CSR
        S_POLL_ID:  bus(A_ID, 0, 0, S_POLL_CSR);
        S_POLL_CSR: begin v_id <= rd; bus(A_CSR, 0, 0, S_POLL_CHK); end
        S_POLL_CHK: begin
            v_csr <= rd;
            if (rd[0]) state <= S_REGS0;
            else begin rret <= S_POLL_ID; state <= S_REND; end
        end
        S_REGS0: bus(A_TR0, 0, 0, S_REGS1);
        S_REGS1: begin v_tr0 <= rd; bus(A_TR1, 0, 0, S_REGS2); end
        S_REGS2: begin v_tr1 <= rd; bus(A_REF, 0, 0, S_REGSD); end
        S_REGSD: begin
            v_ref <= rd;
            if (!have_regs) begin have_regs <= 1; ai <= 0; state <= S_AT_WA; end
            else begin rret <= S_NEXT; state <= S_REND; end
        end

        // address lines: ai 0 -> address 0, 1..26 -> address 1<<(ai-1)
        S_AT_WA: bus(A_DIRA, {6'h0, at_addr(ai)}, 1, S_AT_WD);
        S_AT_WD: bus(A_DIRD, {16'h0, at_data(ai)}, 1, S_AT_WN);
        S_AT_WN: begin if (ai == 6'd26) begin ai <= 0; state <= S_AT_RA; end else begin ai <= ai + 1; state <= S_AT_WA; end end
        S_AT_RA: bus(A_DIRA, {6'h0, at_addr(ai)}, 1, S_AT_RD);
        S_AT_RD: bus(A_DIRD, 0, 0, S_AT_RC);
        S_AT_RC: begin
            if (ai == 6'd0) at_a0 <= rd[15:0]; else at_ok[ai - 6'd1] <= (rd[15:0] == at_data(ai));
            if (ai == 6'd26) begin ai <= 0; at_done <= 1; state <= S_DQ_WA; end else begin ai <= ai + 1; state <= S_AT_RA; end
        end
        S_DQ_WA: bus(A_DIRA, 32'h0A0000 + {26'h0, ai}, 1, S_DQ_WD);
        S_DQ_WD: bus(A_DIRD, {16'h0, dq_data(ai)}, 1, S_DQ_WN);
        S_DQ_WN: begin if (ai == 6'd31) begin ai <= 0; state <= S_DQ_RA; end else begin ai <= ai + 1; state <= S_DQ_WA; end end
        S_DQ_RA: bus(A_DIRA, 32'h0A0000 + {26'h0, ai}, 1, S_DQ_RD);
        S_DQ_RD: bus(A_DIRD, 0, 0, S_DQ_RC);
        S_DQ_RC: begin
            dq_err <= dq_err | (rd[15:0] ^ dq_data(ai));
            if (ai == 6'd31) begin rret <= S_NEXT; state <= S_REND; end else begin ai <= ai + 1; state <= S_DQ_RA; end
        end

        // verify runs: idx 0..3 = patterns over the whole memory
        S_NEXT: begin
            case (idx[1:0])
                2'd0: begin st_p0 <= 1; fa_p0 <= 0; end
                2'd1: begin st_p1 <= 1; fa_p1 <= 0; end
                2'd2: begin st_p2 <= 1; fa_p2 <= 0; end
                default: begin st_p3 <= 1; fa_p3 <= 0; end
            endcase
            secs <= 0; sec_cnt <= 0;
            rret <= S_V_START; state <= S_REND;
        end
        S_V_START: bus(A_VSTRT, 0, 1, S_V_SIZE);
        S_V_SIZE:  bus(A_VSIZE, {5'h0, VFY_WORDS}, 1, S_V_GO);
        S_V_GO:    begin dly <= 8'd64; tmo <= 0; bus(A_VCTRL, {24'h0, 1'b1, 5'b0, idx[1:0]}, 1, S_V_DLY); end
        S_V_DLY:   begin if (dly == 0) state <= S_V_RD; else dly <= dly - 1; end
        S_V_RD:    begin
            tmo <= tmo + 32'd8;
            if (sec_cnt >= 32'd27000000) begin sec_cnt <= 0; secs <= secs + 1; end else sec_cnt <= sec_cnt + 32'd8;
            bus(A_VCTRL, 0, 0, S_V_CHK);
        end
        S_V_CHK: begin
            if (rd[8]) begin pass_rd <= rd[9]; if (rd[9]) state <= S_V_FIN; else state <= S_V_FARD; end
            else if (tmo > TIMEOUT_CLKS) begin pass_rd <= 0; fa_tmp <= 26'h2EEEEEE; state <= S_V_FIN; end
            else state <= S_V_RD;
        end
        S_V_FARD: bus(A_VFAIL, 0, 0, S_V_FIN);
        S_V_FIN: begin
            case (idx[1:0])
                2'd0: begin st_p0 <= pass_rd ? 2'd2 : 2'd3; if (!pass_rd) fa_p0 <= (fa_tmp == 26'h2EEEEEE) ? fa_tmp : rd[25:0]; end
                2'd1: begin st_p1 <= pass_rd ? 2'd2 : 2'd3; if (!pass_rd) fa_p1 <= (fa_tmp == 26'h2EEEEEE) ? fa_tmp : rd[25:0]; end
                2'd2: begin st_p2 <= pass_rd ? 2'd2 : 2'd3; if (!pass_rd) fa_p2 <= (fa_tmp == 26'h2EEEEEE) ? fa_tmp : rd[25:0]; end
                default: begin st_p3 <= pass_rd ? 2'd2 : 2'd3; if (!pass_rd) fa_p3 <= (fa_tmp == 26'h2EEEEEE) ? fa_tmp : rd[25:0]; end
            endcase
            if (idx == 4'd3) begin idx <= 0; run_count <= run_count + 1; have_regs <= 1; rret <= S_REGS0; end
            else begin idx <= idx + 1; rret <= S_REGS0; end
            state <= S_REND;
        end
        default: state <= S_RST;
        endcase
    end
end

endmodule
`default_nettype wire
