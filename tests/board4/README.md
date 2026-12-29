# Board test of the 4-port controller

`top.v`: `papilio_ddr3_ctrl` with 4 ports (RLINE=0), one traffic generator and checker per port (`ddr3_mp_gen.v`), result as text on HDMI (`mp_view.v`, needs
papilio_wishbone_hdmi like `tests/board`). Build: `python tests/board4/build.py`, load `out/impl/pnr/top.bin` into the FPGA SRAM.

Each port owns 2^20 words spread over rows, columns and banks. It first writes a hash of the address to all of them (SWEEP), then runs
random reads (checked, in order), full-width writes and writes with random byte enables of the same value (RAND). Everything runs at
the highest rate the controller gives. The screen shows per port the state, operations, reads checked, errors and the first failing address, and
the refresh owed counters and overrun flag.

`tb_mp.v` is the same top without HDMI against the simulation stub (short sweep):
`iverilog -g2012 -o tb_mp.vvp tb_mp.v ddr3_mp_gen.v ../sim/ddr3_phy_stub.v ../../gateware/papilio_ddr3_{init,pll,ctrl}.v && vvp tb_mp.vvp`.

Fixed priority by port number means port 0 gets most of the bandwidth and port 3 the least when all four run flat out.

## Status (2026-12-28): open problem on the board

Simulation passes (stub PHY, 4 ports, rule monitor). On the board the 4-port test fails, while a single port passes
(port 0 alone, mode 3: about 277M reads, 0 errors, 0 spurious returns).

Observed with several ports active (reads only, `--mode 0`, 2 or 4 ports): a port with a lower number issues about 13 reads
(its limit of 12 outstanding), gets none or one of them back, and another port shows the same number as "SPUR" (read data
it never asked for). That port's FIFO is then shifted for good, so every later read of it mismatches. This points at the
returned read being routed to the wrong port (tag or valid path), or at a lost return, only when several ports are active.
A minimum read-to-read gap (`RDG_P`, tried 3..8) does not change it. Full-width byte enables only (mode 2) fail the same way.

The experiments `RDG_P` (minimum read-to-read gap) and `dbg_rdi` (one-hot port of each READ command issued, with `debug/top_rdcount.v` showing the count per port in the FIRST FAIL column) are on the branch `feature/4port-debug`, not in the release, to tell "issued for the wrong port" from "returned to the wrong port".
That build could not be read: the HDMI capture showed No Video for it and, later, for the known good build too, so the board
or capture chain had changed. Next step: load `debug/top_rdcount.v` once video is back.

### Debug build result (4 ports, mode 3, `debug/top_rdcount.v`, after ~62 s)

FIRST FAIL column = READ commands issued for that port by the controller (`dbg_rdi`).

| Port | READs issued | returned to it (READS + SPUR) | errors |
|---|---|---|---|
| 0 | 0x30 (48) | 0x2B + 2 = 45 | 0x2B |
| 1 | 0x20 (32) | 0x1A + 4 = 30 | 0x1A |
| 2 | 0x10 (16) | 0x0C + 0xA = 22 | 0x0C |
| 3 | 0x11 (17) | 5 + 0xB = 16 | 5 |

Issued total 113 = returned total 113: no read return is lost, and the returns are mostly routed to the right port, but a few
reach another port (port 2 got 6 more than it issued) and every returned read that was counted has wrong data. Each port stops
issuing reads at a multiple of 16 (the generator's 4-bit FIFO pointer wraps and blocks reads until the missing returns arrive).
So the generator stall is a consequence; the cause is wrong data (and some wrong tags) once reads of different ports are in
flight together. Single port is clean. Suspects: DQS gate / read capture of the PHY when other commands (ACT, WRITE to
other banks) go out inside the read latency window; the tag-to-data alignment for commands close together.
Reads-only with 2 ports (`--mode 0 --en 3`, also with `--rdg 8`) fails the same way, so it is not the write turnaround.
