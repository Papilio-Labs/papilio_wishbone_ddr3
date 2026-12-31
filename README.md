# papilio_wishbone_ddr3

DDR3 memory for the Papilio Retrocade: the 128 MB DDR3 of the Tang Primer 20K module, as a Papilio library. It has the DDR3 PHY
with its start-up and read training, a controller with 1 port (2 to 4 ports are experimental, see Known issues), a Wishbone slave for the ESP32, a hardware memory test, an
ESP32 API and a Papilio OS command line.

**Status: version 0.1.0, first release. Simulated, fitted with the Gowin tools, and run on a Papilio Retrocade (2026-12-28).**

Board results (SRAM load, no flash): training found slots 6/6, read latency 1, no retries; address lines A0-A25 and the 16 data lines
good; all four hardware verify patterns pass over the full 128 MB, repeatedly (4 cycles in `tests/board`); refresh never more than 7 behind,
no overrun. The ESP32 API and the Papilio OS commands `ddr3 status`, `train`, `train retrain`, `read`, `write`, `fill`, `dump`, `verify` and
`tutorial` were run through the template bus, including blocks across page borders, a retrain, and a full 128 MB verify in 11.3 s.
Not yet tested on the board: long soak runs, the unit tests in `tests/hw` (the CLI covers the same calls).

## Pieces

| Layer | Files | Use it when |
|---|---|---|
| Raw mode | `papilio_ddr3_init` (PLL, PHY, training) | you bring your own scheduler (a core that needs its own access pattern) |
| Controller | `papilio_ddr3_ctrl` (1 port validated, 2 to 4 experimental) | a core needs DDR3 as a RAM with valid/ready ports |
| Wishbone | `papilio_ddr3_wb` | the ESP32 should read and write it, or test it |
| ESP32 | `PapilioDdr3`, `PapilioDdr3OS` | C++ API and the `ddr3` command line |

The memory is 64 M words of 16 bits (26-bit word address). The controller uses a closed page: each access opens a row, reads or
writes, and closes it with auto precharge. It refreshes by itself and never lets more than 8 refreshes pile up. It uses no block RAM.

## Quick start (Wishbone, ESP32)

1. Add the library next to the others in `platformio.ini`, build with Gowin EDA and turn on SystemVerilog (the PHY uses
   `typedef` and type casts), then copy the pin and timing constraints `gateware/constraints/papilio_retrocade.cst` and `.sdc`
   into `fpga/constraints/` (the clock port must be called `clk_27mhz`):

```ini
[env:fpga]
platform = https://github.com/Papilio-Labs/platform-gowin.git
board = papilio_retrocade_fpga
framework = hdl
lib_deps =
    https://github.com/Papilio-Labs/papilio_wishbone_bus.git     ; the version with the u_interconnect instance name
    https://github.com/Papilio-Labs/papilio_wishbone_ddr3.git
board_build.fpga_toolchain = gowin
board_build.verilog_std = sysv2017       ; needs a platform-gowin with this option (after v1.4.0)
```
2. In `top.v`, give the memory pins to the top module and connect the wrapper to the extended tier:

```verilog
`EXT_CONNECT(papilio_ddr3_wb #(.BASE_ADDR(16'hA000)), u_ddr3),
    .fclk_in(1'b0), .pclk_in(1'b0), .pll_lock_in(1'b0), .pclk(),
    .DDR3_DQ(DDR3_DQ), .DDR3_DQS(DDR3_DQS), .DDR3_A(DDR3_A), .DDR3_BA(DDR3_BA), .DDR3_nWE(DDR3_nWE),
    .DDR3_nRAS(DDR3_nRAS), .DDR3_nCAS(DDR3_nCAS), .DDR3_CK(DDR3_CK), .DDR3_nRESET(DDR3_nRESET),
    .DDR3_CKE(DDR3_CKE), .DDR3_ODT(DDR3_ODT), .DDR3_DM(DDR3_DM)
);
```

3. Pin the PLL and the two clock-gate flops next to the DHCEN cells (two `INS_LOC` lines, see `tests/build/README.md`
   and the comments in the .cst).
4. In the firmware:

```cpp
PapilioDdr3 ddr3(0xA000);
ddr3.begin();                       // waits for the start-up and training (about 40 ms)
ddr3.writeWord(0x1000, 0xBEEF);
uint16_t v = ddr3.readWord(0x1000);
bool ok = ddr3.verify(DDR3_PAT_ADDR, 0, DDR3_TOTAL_WORDS);   // the FPGA tests all 128 MB by itself
```

With Papilio OS: `ddr3 status`, `ddr3 train`, `ddr3 read <addr>`, `ddr3 write <addr> <data>`, `ddr3 fill <addr> <count> <value>`,
`ddr3 dump <addr> [count]`, `ddr3 verify [walking|addr|random|fill] [start] [size]`, `ddr3 verifystart ...`, `ddr3 verifyresult`,
`ddr3 tutorial`. The example is `examples/Ddr3CLI`.

**For AI and automation (Papilio OS 0.4.0 machine mode):** the commands print through `PapilioOS.out()`, so their output comes
back in the reply, and they publish argument specs and read-only flags, so the Papilio Loader MCP shows them as `ddr3_status`,
`ddr3_read`, `ddr3_write`, ... tools. Addresses and data are hex. `tutorial` is hidden from machines. A machine call must answer
within a few seconds, so for long runs use `ddr3 verifystart [pattern] [start] [size]` (returns at once) and poll
`ddr3 verifyresult` (running, PASS, or FAIL with the first failing address) instead of `ddr3 verify`, which waits.

A full 128 MB verify takes about 12 s, so over the MCP start it with `ddr3 verifystart addr` and poll `ddr3 verifyresult`.

## Use in a core (controller)

```verilog
papilio_ddr3_ctrl #(.NPORTS(1), .RLINE(0)) u_ddr3 (
    .clk27(clk_27mhz), .resetn(1'b1), .fclk_in(1'b0), .pclk_in(1'b0), .pll_lock_in(1'b0), .pclk(pclk), .pll_lock(),
    .retrain(1'b0),
    .p_valid(v), .p_ready(r), .p_addr(addr), .p_we(we), .p_be(be), .p_wdata(wd), .p_rvalid(rv), .p_rdata(rd), .p_rline(),
    .init_done(init_done), /* training and status outputs: see gateware/README.md */
    .DDR3_DQ(...), ...
);
```

Your logic runs on `pclk` (99.56 MHz). See `gateware/README.md` for the ports, the address map, the bank slots and the timing.

## Register map (Wishbone, base 0xA000, 8 KB)

| Offset | Register | Contents |
|---|---|---|
| 0x00 | CSR | read: [0] init_done, [1] pll_lock, [2] timeout, [3] selftest_fail, [4] phy_ready, [5] ref_overrun. write: [8] retrain (DDR3 content is lost) |
| 0x04 | PAGE | [15:0] page of the window (1024 words per page) |
| 0x08 | DIR_ADDR | [25:0] direct word address |
| 0x0C | DIR_DATA | read: reads the DDR3 at DIR_ADDR. write: writes it |
| 0x10 | VFY_CTRL | write [7] start, [1:0] pattern; read [9] pass, [8] done, [0] running |
| 0x14 | VFY_START | [25:0] |
| 0x18 | VFY_SIZE | [26:0] words (0 passes at once) |
| 0x1C | VFY_FAIL | [25:0] first failing word address |
| 0x20 | TRAIN0 | [2:0] slot0, [5:3] slot1, [7:6] read latency, [9:8] stop phase, [10] write early, [25:16] retries |
| 0x24 | TRAIN1 | [15:0] write step, [22:16] eye width |
| 0x28 | REFRESH | [3:0] owed now, [7:4] most owed, [8] overrun |
| 0x2C | ID | 0xDD300001 |
| 0x30 | SIZE | 0x04000000 words |
| 0x100 to 0x10FF | window | 1024 words (one per 4 bytes) of the page in PAGE |

The register layout up to 0x1C is the one of `papilio_wishbone_sdram`, so code for one works for the other with other sizes.
Differences: 26-bit addresses, 16-bit PAGE, a window that really has all 1024 words, and the extra registers from 0x20.

## Resources and timing (Gowin GW2A-18C, Gowin EDA 1.9.11.03)

Clocks: 27 MHz in, DDR3 clock 398.25 MHz (27 x 59/4), `pclk` 99.56 MHz. The exact 400 / 100 MHz cannot be made from 27 MHz with
the PLL's dividers. Profile 1 (27 x 64/5 = 345.6 MHz, 86.4 MHz) is there as a fall-back if a board does not close timing at 398 MHz.

| Build | LE | Registers | BSRAM | rPLL | pclk Fmax (needs 99.56) | DDR3 clock Fmax (needs 398.25) | Violations |
|---|---|---|---|---|---|---|---|
| raw: PHY + init | 1131 | 732 | 0 | 1 | 112.0 | 483.7 | 0 |
| 1 port, no line (RLINE=0) | 1292 | 869 | 0 | 1 | 107.8 | 483.7 | 0 |
| 1 port, 8-word line (RLINE=1) | 2034 | 1015 | 0 | 1 | 115.8 | 483.7 | 0 |
| 4 ports, no line | 1447 | 1084 | 0 | 1 | 107.8 | 483.7 | 0 |
| 4 ports, line | 2214 | 1242 | 0 | 1 | 105.1 | 475.0 | 0 |
| Wishbone wrapper in the template bus | 2914 | 1867 | 2 | 1 | 111.5 | 483.7 | 0 |

LE is LUT + ALU. The test tops include a small traffic generator per port, so the library alone is a little smaller.
The 2 BSRAM of the last build are the SPI bridge's FIFO from the template, not the DDR3 library. The line output (`RLINE=1`)
costs about 750 LE and 150 registers more than the same port without it: use `RLINE=0` unless the core needs a whole line.
The measuring tops and the commands are in `tests/build`.

The clock-gate enables (`stop_b`, `stop_l`) change only while the DDR3 clock is stopped at start-up. Without placing them
next to the gates (`INS_LOC`, `tests/build/README.md`) the router misses that check by 0.2 to 0.4 ns; with the two lines it has margin.

## Known issues

**Several ports active at the same time do not work on the board yet.** `papilio_ddr3_ctrl` with `NPORTS` of 2 to 4 passes the
simulation (a PHY stand-in that checks the DDR3 timing rules) and fits with timing met, but on the Retrocade, with two or more
traffic generators reading at once, returned reads carry wrong data and a few reach the wrong port. One port alone is clean
(about 277M reads, 0 errors). It is not read spacing (a minimum gap between reads did not change it) and not write turnaround
(reads-only fails too). The suspects are the PHY's read capture when other commands go out inside a read's latency window, and
the tag-to-data alignment. The experiments and numbers are in `tests/board4/README.md`. The branch `feature/4port-debug` has a build that
counts the READs issued per port.

What this means for use:
- Use `papilio_ddr3_ctrl` with `NPORTS(1)`, or the raw mode (`papilio_ddr3_init`) with your own scheduler.
- `papilio_ddr3_wb` uses two ports internally (bus window and verify engine). Everything above was run with one of them busy
  at a time (the ESP32 API, the CLI and a verify run one after the other). Using the window while a verify runs is not tested.

## Toolchain

The library builds with Gowin EDA 1.9.11.03 (the Education edition is enough) and needs `board_build.verilog_std = sysv2017` in
the project's `platformio.ini` (platform-gowin, see its README), because the PHY is SystemVerilog in `.v` files. A fresh
papilio-project-template project with this library, `fpga_toolchain = gowin` and that setting builds a bitstream. **It does not build with the open-source flow
(Yosys + nextpnr-himbaechel, platform-gowin 1.3.0):** nextpnr cannot place OSER8_MEM, IDES8_MEM and DQS, and Yosys does not know DLL.
This was tried; details in `tests/build/README.md`.

## Tests

```
python run_all_tests.py             # simulation (Icarus Verilog), --quick for the short run
python tests/build/build.py core1   # fit and timing with Gowin
cd tests/hw && pio test -e esp32    # on the board: later
```

Simulation uses a PHY stand-in that checks the DDR3 command timing rules (`tests/sim/README.md`): random words and byte enables
on 1 and 4 ports (against the stand-in only), all banks, in-order reads, refresh never more than 8 behind, the Wishbone window and the verify engine.
It does not test the PHY itself, which comes from a design that runs on the board.

## Licence

- All files of this library are MIT (`LICENSE`, Copyright (c) 2026 Papilio Labs), except the PHY.
- `gateware/papilio_ddr3_phy.v` is based on the DDR3 PHY of nand2mario/ddr3-tang-primer-20k, **Apache-2.0**, changed by Papilio Labs
  (the header says so). `LICENSE-APACHE-2.0` is its licence text and `NOTICE` names the source. The DDR3 pin list in
  `papilio_retrocade.cst` also comes from that project. `papilio_ddr3_init.v` follows its start-up and training sequence.
- If you ship a bitstream that contains the PHY, the Apache-2.0 conditions (licence text, NOTICE) apply to that part.
- The optional full-PHY simulation needs Gowin's `prim_sim.v` and a Micron DDR3 model. They are not in this repository and
  must not be added to it.
