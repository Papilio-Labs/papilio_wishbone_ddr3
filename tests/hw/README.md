# Hardware tests - papilio_wishbone_ddr3

These tests need the board: a Papilio Retrocade with a bitstream that contains `papilio_ddr3_wb` at 0xA000, loaded into the
FPGA SRAM (never flash it for these tests), and the ESP32 on USB.

```powershell
cd tests/hw
pio test -e esp32
```

| Test | What it shows |
|---|---|
| `test_ddr3_present_and_ready` | ID register reads 0xDD300001, init_done within 2 s, no training timeout or self-test failure |
| `test_ddr3_training_sane` | the training result registers hold plausible values and the read gate window has a width |
| `test_ddr3_write_read` | single words, including the last word of the 128 MB |
| `test_ddr3_fill` | fill and spot check |
| `test_ddr3_block_across_pages` | 2100 words across page borders through the paged window |
| `test_ddr3_banks_and_rows` | one word in each bank and in far rows |
| `test_ddr3_hw_verify_small` | the four hardware verify patterns on 64 K words each |
| `test_ddr3_hw_verify_full` | address-as-data over all 128 MB |
| `test_ddr3_refresh_never_behind` | refresh owed counter never above 8 |
| `test_ddr3_retrain_keeps_working` | retrain then write and read |

The bench board is shared: agree the time with whoever else is using it first.
