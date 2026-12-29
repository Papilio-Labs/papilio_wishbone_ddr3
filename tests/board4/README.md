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
