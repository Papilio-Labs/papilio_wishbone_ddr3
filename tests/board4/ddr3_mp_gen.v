// MIT License, Copyright (c) 2026 Papilio Labs
//
// ddr3_mp_gen: traffic generator and checker for one port of papilio_ddr3_ctrl (board test of the multi-port controller).
// The port owns a region of 2^20 words spread over rows, columns and banks (addr = {PORT, k[19:8], 4'b0, k[7:0]}).
// SWEEP: writes hash(address) to every word of the region. RAND: random reads (checked, in order), full-width writes of the same
// hash and writes with random byte enables of the same hash (the bytes that are not written keep the same value, so the
// content never changes), all at the maximum rate the controller gives.
`default_nettype none
module ddr3_mp_gen #(
    parameter [1:0] PORT = 0,
    parameter [19:0] SWEEP_MAX = 20'hFFFFF,
    parameter MODE = 3,                 // bit 0: random byte enables in writes, bit 1: writes in the random phase
    parameter ENABLE = 1                // 0: the port stays idle
) (
    input  wire        clk,                // pclk
    input  wire        run,                // init_done
    output reg         valid,
    input  wire        ready,
    output reg  [25:0] addr,
    output reg         we,
    output reg  [1:0]  be,
    output reg  [15:0] wdata,
    input  wire        rvalid,
    input  wire [15:0] rdata,
    output reg         in_rand,            // sweep done
    output reg  [31:0] ops,
    output reg  [31:0] reads,
    output reg  [15:0] errs,
    output reg  [15:0] spur,            // read data that nobody asked for
    output reg  [25:0] ferr
);
function [15:0] hash(input [25:0] a);
    hash = {a[7:0], a[15:8]} ^ {a[25:16], a[21:16]} ^ 16'h5A3C ^ {a[3:0], a[25:14]} ^ {a[12:0], a[25:23]};
endfunction
function [25:0] kaddr(input [19:0] k);
    kaddr = {PORT, k[19:8], 4'b0000, k[7:0]};
endfunction

reg [19:0] k;
reg [31:0] r;
reg [25:0] qa [0:15];
reg [3:0]  wp, rp;
wire [4:0] outst = {1'b0, wp} - {1'b0, rp};

wire accepted = valid && ready;
initial begin valid = 0; in_rand = 0; ops = 0; reads = 0; errs = 0; spur = 0; ferr = 0; k = 0; wp = 0; rp = 0; r = 32'hACE1ACE1 ^ {30'd0, PORT}; end

wire [19:0] kk = r[19:0] & SWEEP_MAX;      // SWEEP_MAX is 2^n - 1
wire [1:0]  opc = r[21:20];
wire        is_rd = !opc[1] || !MODE[1];

always @(posedge clk) begin
    r <= {r[30:0], r[31] ^ r[21] ^ r[1] ^ r[0]};
    if (!run || !ENABLE) begin
        valid <= 0; k <= 0; in_rand <= 0; wp <= 0; rp <= 0;
    end else begin
        if (accepted) begin
            ops <= ops + 1;
            if (!we) begin qa[wp] <= addr; wp <= wp + 1; end
        end
        if (!valid || accepted) begin
            if (!in_rand) begin
                valid <= 1; addr <= kaddr(k); we <= 1; be <= 2'b11; wdata <= hash(kaddr(k));
                if (accepted) begin
                    if (k == SWEEP_MAX) begin in_rand <= 1; valid <= 0; end
                    else begin k <= k + 1; addr <= kaddr(k + 20'd1); wdata <= hash(kaddr(k + 20'd1)); end
                end else k <= k;
            end else if (!is_rd || outst < 5'd12) begin
                valid <= 1; addr <= kaddr(kk); wdata <= hash(kaddr(kk));
                we <= !is_rd; be <= (opc == 2'd3 && MODE[0]) ? r[23:22] : 2'b11;
            end else valid <= 0;
        end
        if (rvalid && outst == 5'd0) begin
            if (spur != 16'hFFFF) spur <= spur + 1;
        end else if (rvalid) begin
            reads <= reads + 1;
            rp <= rp + 1;
            if (rdata !== hash(qa[rp])) begin
                if (errs == 0) ferr <= qa[rp];
                if (errs != 16'hFFFF) errs <= errs + 1;
            end
        end
    end
end
endmodule
`default_nettype wire
