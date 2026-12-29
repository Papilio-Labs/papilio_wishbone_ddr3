# Simulation tests (Icarus Verilog)

```
python tests/sim/run_all_sims.py [--quick] [-j N]
```

Icarus Verilog 12 or newer (OSS CAD suite works; on Windows put its `bin` and `lib` on PATH).

The benches run against `ddr3_phy_stub.v`, a stand-in for `papilio_ddr3_phy` with the same ports. It is a hash-table memory
that behaves like the real PHY at its ports (a 16-cycle byte stream, burst order of DDR3, read data wrong when the gate position is
outside the window) and checks the DDR3 command rules in picoseconds: tRCD, tRC, tRP, tRRD, tFAW, tWTR, read-to-write, tRTP, tWR,
tRFC, refresh with banks closed, no ACT on an open bank, no read or write on a closed bank, BC4 for writes, BL8 for reads, tRAS,
and that no more than 8 refreshes are ever postponed. It prints `RULE <name>` for a violation.

| Test | What it does |
|---|---|
| ctrl 1 port, line | random words, byte enables, all banks, in-order reads and 8-word lines, final re-read of the pool |
| ctrl 1 port, no line, sparse | the same without the line output, with idle gaps |
| ctrl 4 ports, line / no line | four ports at once, back to back across banks |
| ctrl 4 ports, fixed bank slots | every port in its own banks (PORT_NB / PORT_LO), a monitor checks it |
| wishbone wrapper | CSR, ID, training registers, direct access, the 1024-word window across pages, 4 verify patterns, a verify that must fail at a given address, size 0, refresh registers, retrain |
| negative | the controller with a too-short write-to-read gap: the stub has to print `RULE tWTR` |

All of them also check that training finds the stub's values (slots 3 and 5, read latency 1).

## Optional: full PHY simulation (local only)

A run with the real PHY needs two files that this repository does not contain and must not contain (their licences are not ours):

1. Gowin's primitive models, `prim_sim.v`, from `<Gowin install>/IDE/simlib/gw2a/prim_sim.v`.
2. A Micron DDR3 model (`ddr3.v` with its parameter file) for the 2 Gb x16 part of the module.

Put them in `tests/sim/vendor/` (ignored by git), and compile them with `gateware/papilio_ddr3_phy.v`, `papilio_ddr3_init.v`,
`papilio_ddr3_pll.v` (set `USE_PLL=0` and drive `fclk_in`/`pclk_in` yourself, the rPLL has no simulation model of its own
that is useful here) and a bench like `tb_ddr3_ctrl.v`. Define `SIM` to enable the PHY's simulation shortcuts. This was not set up in this
first version; the stub is what the tests in this repository use.
