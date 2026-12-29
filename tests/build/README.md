# Fit and timing builds

`build.py` builds small test tops with Gowin EDA 1.9.11.03 (`gw_sh`, the Education edition is enough) for the GW2A-18C of the
Papilio Retrocade and prints LE, registers, BSRAM, rPLL and Fmax from the timing report.

```
python tests/build/build.py raw                  PHY + PLL + start-up and training (papilio_ddr3_init), the raw mode
python tests/build/build.py core1 [--noline]     + the 1-port controller (RLINE=1, or --noline for RLINE=0)
python tests/build/build.py core4 [--noline]     + 4 ports
python tests/build/build.py wb                   papilio_ddr3_wb inside the papilio-project-template bus (needs the template's
                                                 .pio/libdeps: papilio_wishbone_bus and papilio_spi_slave; PAPILIO_TEMPLATE)
options: --profile 1 (345.6 / 86.4 MHz PLL), --place N --route N, --gateloc R28C2, --out DIR
```

The tops are only for measuring: `fit_top.v` has a small LFSR traffic generator per port so that nothing is optimised away,
so its numbers are a few LE above the library alone. `fit_raw.v` has a keep-alive command generator.

## Why the build is not the open-source flow

The open-source flow (Yosys + nextpnr-himbaechel, platform-gowin 1.3.0) cannot build this PHY. nextpnr stops with
"Unable to place cell, no BELs remaining" for OSER8_MEM, IDES8_MEM and DQS, and Yosys does not know the DLL primitive.
OSER8 and DHCEN do place. Until those primitives are supported, the library needs the Gowin flow.

## Two constraints the build adds

- `INS_LOC ".../g_pll.pll/rpll_inst" PLL_L[0]`: the PLL placement changes the leveling timing, so it is pinned.
- `INS_LOC ".../u_ddr3/stop_b_s0" R28C2[0][A]` and `.../stop_l_s0 ... R28C2[0][B]`: the two flip-flops that enable the DDR3 clock
  gates (DHCEN CE). They only change while the DDR3 clock is stopped at start-up, but the router put them far from the gates
  and missed timing by 0.2 to 0.4 ns. In R28C2 they are next to the gates and the check passes (ck Fmax 484 MHz for 398 MHz).
  Put the same two lines in your project's .cst, with your own instance path.
