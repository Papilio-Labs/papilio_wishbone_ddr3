# Gateware

| File | Module | Role |
|---|---|---|
| `papilio_ddr3_wb.v` | `papilio_ddr3_wb` | Wishbone slave (extended tier, default 0xA000, 8 KB): CSR, training and refresh registers, direct access, 1024-word paged window, hardware verify. Clock crossing with toggle handshakes. |
| `papilio_ddr3_ctrl.v` | `papilio_ddr3_ctrl` | 1 port validated on the board (2 to 4 ports pass simulation, fail on the board: see the main README), on pclk, closed page with auto precharge, refresh with an owed counter, in-order reads, optional 8-word line |
| `papilio_ddr3_verify.v` | `papilio_ddr3_verify` | verify engine on one controller port |
| `papilio_ddr3_init.v` | `papilio_ddr3_init` | PLL, reset, DDR3 start-up and read training around the PHY. Also the "raw mode": use it alone and drive `u_op`, `u_ba`, `u_a`, `u_din`, `u_be` yourself |
| `papilio_ddr3_phy.v` | `papilio_ddr3_phy` | the PHY (Apache-2.0, nand2mario, changed by Papilio Labs) |
| `papilio_ddr3_pll.v` | `papilio_ddr3_pll` | rPLL, profile 0: 27 MHz x 59/4 = 398.25 MHz and 99.56 MHz; profile 1: x 64/5 = 345.6 and 86.4 MHz |
| `constraints/papilio_retrocade.cst` | | the 44 DDR3 pins of the module |
| `constraints/papilio_retrocade.sdc` | | clocks, multicycle paths for the clock gates and DQS hold, static paths |

## Controller ports

Per port (index `i`; the buses of all ports are concatenated): `p_valid[i]`, `p_ready[i]`, `p_addr[26*i +: 26]` (word address),
`p_we[i]`, `p_be[2*i +: 2]`, `p_wdata[16*i +: 16]`. A request is taken when `p_valid & p_ready`; `p_ready` is low while the
port's previous request is not yet issued. Reads come back as `p_rvalid[i]` with `p_rdata` (and `p_rline`, the 8-word line with RLINE=1, word k at bits `[16k+15:16k]`; one shared bus, valid while `p_rvalid[i]` is high),
in order for each port. Port 0 has the highest priority.

Address map of the 26-bit word address: `[2:0]` column low, `[5:3]` bank, `[12:6]` column high, `[25:13]` row.
Eight consecutive words are one burst, consecutive bursts go to consecutive banks.

Fixed bank slots (`PORT_NB`, `PORT_LO`): a port can be limited to a range of banks, for example four ports with two banks each.
Ports in different banks overlap their accesses; two ports in the same bank take turns. The controller closes the page after
every access, so the gain is a guaranteed share of banks and no bank conflicts between ports, not row hits. The address of such a port is
`[2:0]` column low, then its bank bits, 7 bits column high, 13 bits row.

## Timing

Command gaps are derived from `CK_PS` (clock period in ps, 2511 for profile 0) and the device times in ps (`T_RCD_PS` and so on, defaults for a
-15E class DDR3). Override with the `*_P` parameters in pclk. The start-up commands use their own fixed gaps.

## Notes

- The PHY keeps its `$display` lines and `ifdef SIM` shortcuts; they are ignored in synthesis.
- The build needs the Gowin flow (see `tests/build/README.md`).
