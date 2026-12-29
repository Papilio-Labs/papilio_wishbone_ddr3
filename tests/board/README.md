# Board self-test (no ESP firmware needed)

A bitstream that tests the DDR3 by itself and shows the result as text on the HDMI output: `ddr3_bist_driver.v` is a small Wishbone master
that talks to `papilio_ddr3_wb` (0xA000) and to the `papilio_hdmi_wb` text block (0x2000, from papilio_wishbone_hdmi, not in this repository).

It shows: ID and CSR, training registers, refresh registers, an address-line test (A0-A25), a data-line test (16 lines), and the four
hardware verify patterns over all 128 MB, then repeats. `OVERALL` turns green when all pass.

```
python tests/board/build.py            # HDMI=<papilio_wishbone_hdmi/gateware> if it is not in the default place
```

Load `tests/board/out/impl/pnr/top.bin` into the FPGA SRAM (loader: `flash_device_ota ... fpga_target=sram`), then look at the HDMI output.
`results/board_test_2026-12-28.png` is the first run (see the README for the numbers).

Reading the screen: `TRAIN0` and `TRAIN1` are the raw registers (decode in the main README). The seconds counter is not accurate (cosmetic).
Some text columns are misaligned: that is the row text of the driver, not the DDR3.
