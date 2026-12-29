// MIT License, Copyright (c) 2026 Papilio Labs
//
// Reference clock generator for the Tang Primer 20K module (GW2A-18C), 27 MHz in.
//   PROFILE 0 (default): fclk = 27 * 59 / 4 = 398.25 MHz (tCK 2.511 ns), pclk = fclk / 4 = 99.56 MHz
//                        (DDR3-800 needs tCK >= 2.5 ns, so 400.0 MHz is the limit; 398.25 MHz is the nearest rPLL ratio below it)
//   PROFILE 1:           fclk = 27 * 64 / 5 = 345.6 MHz (tCK 2.894 ns), pclk = 86.4 MHz. This is the clock the SNES core ran on the bench.
// Written for this library, not an export of the Gowin IP generator. A core with its own PLL can leave this out
// (papilio_ddr3_init has USE_PLL = 0 and takes fclk and pclk as inputs).
module papilio_ddr3_pll #(
    parameter PROFILE = 0
) (
    input  wire clkin,      // 27 MHz
    output wire fclk,       // CK x 1 (the DDR3 clock rate), drives the SERDES
    output wire pclk,       // fclk / 4
    output wire lock
);
localparam integer IDIV = (PROFILE == 0) ? 3  : 4;     // value - 1
localparam integer FBDIV = (PROFILE == 0) ? 58 : 63;   // value - 1
wire gw_gnd = 1'b0;
rPLL #(
    .FCLKIN("27"), .DEVICE("GW2A-18C"),
    .IDIV_SEL(IDIV), .FBDIV_SEL(FBDIV), .ODIV_SEL(2),
    .DYN_IDIV_SEL("false"), .DYN_FBDIV_SEL("false"), .DYN_ODIV_SEL("false"),
    .DYN_SDIV_SEL(4),               // clkoutd = clkout / 4
    .PSDA_SEL("0100"), .DYN_DA_EN("false"), .DUTYDA_SEL("1000"),
    .CLKOUT_FT_DIR(1'b1), .CLKOUTP_FT_DIR(1'b1), .CLKOUT_DLY_STEP(0), .CLKOUTP_DLY_STEP(0),
    .CLKFB_SEL("internal"), .CLKOUT_BYPASS("false"), .CLKOUTP_BYPASS("false"), .CLKOUTD_BYPASS("false"),
    .CLKOUTD_SRC("CLKOUT"), .CLKOUTD3_SRC("CLKOUT")
) rpll_inst (
    .CLKOUT(fclk), .LOCK(lock), .CLKOUTP(), .CLKOUTD(pclk), .CLKOUTD3(),
    .RESET(gw_gnd), .RESET_P(gw_gnd), .CLKIN(clkin), .CLKFB(gw_gnd),
    .FBDSEL({6{gw_gnd}}), .IDSEL({6{gw_gnd}}), .ODSEL({6{gw_gnd}}),
    .PSDA({4{gw_gnd}}), .DUTYDA({4{gw_gnd}}), .FDLY({4{gw_gnd}})
);
endmodule
