// MIT License, Copyright (c) 2026 Papilio Labs
//
// Hardware memory verification for papilio_ddr3_ctrl, runs on pclk and uses one controller port.
// Writes a pattern over a region, then reads it back and compares. Patterns (same numbers as papilio_sdram_verify):
//   0 walking ones      data = 1 << (addr % 16)
//   1 address as data   data = addr[15:0] ^ addr[25:16]   (so that aliasing of the upper address lines shows)
//   2 pseudo random     16-bit LFSR, one step per word from 0xACE1
//   3 fill              data = 0xA5A5
// start is a one-pclk pulse. pattern, start_addr and size must be stable from then on until done.
// fail_addr is the word address of the first word that read back wrong. running falls and done rises together.
`default_nettype none
module papilio_ddr3_verify (
    input  wire        clk,                 // pclk
    input  wire        rst,                 // high: reset
    input  wire        start,
    input  wire [1:0]  pattern,
    input  wire [25:0] start_addr,
    input  wire [26:0] size,                // words, 0 to 64M
    output reg         running,
    output reg         done,
    output reg         pass,
    output reg  [25:0] fail_addr,
    // controller port
    output reg         p_valid,
    input  wire        p_ready,
    output reg  [25:0] p_addr,
    output reg         p_we,
    output wire [1:0]  p_be,
    output reg  [15:0] p_wdata,
    input  wire        p_rvalid,
    input  wire [15:0] p_rdata
);
assign p_be = 2'b11;

localparam [1:0] S_IDLE = 2'd0, S_WR = 2'd1, S_RD = 2'd2;
reg [1:0]  state;
reg [26:0] left_i;                      // words still to issue
reg [26:0] left_r;                      // words still to come back
reg [25:0] raddr;                       // address of the next word to come back
reg [15:0] lfsr_w, lfsr_r;
reg        failed;
reg [1:0]  pat;

function [15:0] gen(input [1:0] pt, input [25:0] ad, input [15:0] lf);
    case (pt)
        2'd0: gen = 16'h0001 << ad[3:0];
        2'd1: gen = ad[15:0] ^ {6'd0, ad[25:16]};
        2'd2: gen = lf;
        default: gen = 16'hA5A5;
    endcase
endfunction
function [15:0] step(input [15:0] lf);
    step = {lf[14:0], lf[15] ^ lf[13] ^ lf[12] ^ lf[10]};
endfunction

wire [15:0] exp_r = gen(pat, raddr, lfsr_r);

always @(posedge clk) begin
    if (rst) begin
        state <= S_IDLE; running <= 1'b0; done <= 1'b0; pass <= 1'b0; fail_addr <= 26'd0; p_valid <= 1'b0; p_we <= 1'b0;
        p_addr <= 26'd0; p_wdata <= 16'd0; failed <= 1'b0; left_i <= 27'd0; left_r <= 27'd0; raddr <= 26'd0;
        lfsr_w <= 16'hACE1; lfsr_r <= 16'hACE1; pat <= 2'd0;
    end else begin
        // reads come back in order: compare them as they arrive
        if (p_rvalid && state != S_IDLE) begin
            if (p_rdata != exp_r && !failed) begin failed <= 1'b1; fail_addr <= raddr; end
            raddr <= raddr + 26'd1; lfsr_r <= step(lfsr_r); left_r <= left_r - 27'd1;
            if (left_r == 27'd1) begin
                state <= S_IDLE; running <= 1'b0; done <= 1'b1;
                pass <= !(failed || p_rdata != exp_r);
            end
        end
        case (state)
        S_IDLE: if (start) begin
            pat <= pattern; running <= 1'b1; done <= 1'b0; pass <= 1'b0; failed <= 1'b0; fail_addr <= 26'd0;
            left_i <= size; left_r <= size; raddr <= start_addr; p_addr <= start_addr; lfsr_w <= 16'hACE1; lfsr_r <= 16'hACE1;
            if (size == 27'd0) begin running <= 1'b0; done <= 1'b1; pass <= 1'b1; end
            else begin state <= S_WR; p_valid <= 1'b1; p_we <= 1'b1; p_wdata <= gen(pattern, start_addr, 16'hACE1); end
        end
        S_WR: if (p_valid && p_ready) begin
            // the word was taken: next one, or switch to reading
            left_i <= left_i - 27'd1;
            if (left_i == 27'd1) begin
                left_i <= left_r; p_addr <= raddr; p_we <= 1'b0; state <= S_RD;       // read pass: raddr is still the start
            end else begin
                p_addr <= p_addr + 26'd1; lfsr_w <= step(lfsr_w); p_wdata <= gen(pat, p_addr + 26'd1, step(lfsr_w));
            end
        end
        S_RD: if (p_valid && p_ready) begin
            left_i <= left_i - 27'd1; p_addr <= p_addr + 26'd1;
            if (left_i == 27'd1) p_valid <= 1'b0;
        end
        default: state <= S_IDLE;
        endcase
    end
end
endmodule
`default_nettype wire
