# AI_SKILL.md - papilio_wishbone_ddr3

> General Papilio skills (tools, simulation, Wishbone protocol): `papilio_dev_tools/AI_SKILL.md`.

## Purpose

DDR3 for the Papilio Retrocade (128 MB, 16 bit, Tang Primer 20K module) as a library: PHY with training, controller (use 1 port; 2-4 ports fail on the board, see README Known issues),
Wishbone slave for the ESP32, hardware verify. Use it for frame buffers, capture buffers, and as main memory of ported cores.

## File map

```
gateware/papilio_ddr3_phy.v      PHY (Apache-2.0, nand2mario, changed by Papilio Labs)
gateware/papilio_ddr3_pll.v      rPLL (27 MHz in; 398.25 / 99.56 MHz)
gateware/papilio_ddr3_init.v     PLL + PHY + start-up + training; also the raw mode
gateware/papilio_ddr3_ctrl.v     controller (use 1 port; 2-4 ports fail on the board, see README Known issues), refresh
gateware/papilio_ddr3_verify.v   verify engine
gateware/papilio_ddr3_wb.v       Wishbone wrapper (default 0xA000)
gateware/constraints/*.cst|sdc   pins and timing
src/PapilioDdr3.{h,cpp}          ESP32 API
src/PapilioDdr3OS.{h,cpp}        CLI plugin (ENABLE_PAPILIO_OS)
tests/sim/                       Icarus benches and the PHY stub (run_all_sims.py)
tests/build/build.py             Gowin fit + timing
tests/hw/                        board tests (pio test)
```

## Wiring rules

- The top module must have the 44 DDR3 pins of `papilio_retrocade.cst`; every top-level port needs an IO_LOC.
- The clock input is `clk_27mhz` (pin H11). The PLL is inside the library (`USE_PLL=1`); with `USE_PLL=0` give `fclk_in` (4 x `pclk_in`) and `pll_lock_in`.
- The rPLL and the two clock-gate flops need `INS_LOC` (PLL_L[0], and `u_ddr3/stop_b_s0`, `stop_l_s0` at R28C2). Use the instance path of your design.
- Build with Gowin 1.9.11.03 and set `board_build.verilog_std = sysv2017` in `platformio.ini` (platform-gowin option; the PHY uses SystemVerilog). The open-source flow cannot place OSER8_MEM, IDES8_MEM, DQS and does not know DLL.
- Do not use `$` instance names that include a path different from the .sdc patterns: the .sdc uses `*u_init/g_pll.pll/rpll_inst/CLKOUT` and `*u_ddr3/...`.

## Register map (base 0xA000)

CSR 0x00 (init_done[0], pll_lock[1], timeout[2], selftest_fail[3], phy_ready[4], ref_overrun[5]; write bit 8 = retrain, content lost),
PAGE 0x04, DIR_ADDR 0x08, DIR_DATA 0x0C, VFY_CTRL 0x10 (start[7], pattern[1:0]; pass[9], done[8], running[0]), VFY_START 0x14,
VFY_SIZE 0x18, VFY_FAIL 0x1C, TRAIN0 0x20, TRAIN1 0x24, REFRESH 0x28, ID 0x2C (0xDD300001), SIZE 0x30,
window 0x100..0x10FF (1024 words, stride 4 bytes).

## API (PapilioDdr3)

`begin(timeoutMs)`, `isReady()`, `present()`, `status()`, `retrain()`, `training()`, `refreshOwed(&max)`, `readWord`, `writeWord`,
`readBlock`, `writeBlock`, `fill`, `startVerify`, `verifyRunning`, `verifyPassed`, `verifyFailAddress`, `verify`.
Addresses are 26-bit word addresses (16-bit words). Block calls cross pages by themselves.

## Gotchas

- 16-bit words only; byte enables exist on the controller ports, not on the Wishbone side.
- A read returns after about 7 pclk plus the training's read latency; the controller returns reads in order per port.
- `retrain` clears the memory contents.
- `RLINE=1` costs about 750 LE; use `RLINE=0` if only words are needed.
- Reads need the training to have succeeded: check `init_done`, `timeout`, `selftest_fail` before trusting data.
- The bench board is shared: agree time before loading anything, SRAM only, never flash.

## Tests

`python run_all_tests.py` runs the simulations. The stub PHY in `tests/sim` checks DDR3 command timing rules and prints `RULE <name>`
for a violation; a clean run has none. Anything that changes command spacing in `papilio_ddr3_ctrl.v` has to be re-run against it and
fitted again (`tests/build/build.py core4`): the 4-port build is the one that is tight on pclk.
