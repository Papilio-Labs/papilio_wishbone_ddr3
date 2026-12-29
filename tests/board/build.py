#!/usr/bin/env python3
"""Build the DDR3 board self-test bitstream (Gowin EDA 1.9.11.03). Needs papilio_wishbone_hdmi (HDMI text block):
   HDMI=<dir of its gateware> python tests/board/build.py   (default C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware)
Output: tests/board/out/impl/pnr/top.bin (load into FPGA SRAM)."""
import os, re, shutil, subprocess, sys
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
GW = os.path.join(ROOT, "gateware")
HDMI = os.environ.get("HDMI", "C:/development/dev_wishbone_bus/libs/papilio_wishbone_hdmi/gateware")
home = os.environ.get("GOWIN_HOME", "C:/Gowin/Gowin_V1.9.11.03_Education_x64")
out = os.path.join(HERE, "out")
shutil.rmtree(out, onerror=lambda fn, p, e: (os.chmod(p, 0o700), fn(p)) if os.path.exists(p) else None); os.makedirs(out)
cst = open(os.path.join(GW, "constraints", "papilio_retrocade.cst"), encoding="utf-8").read()
cst += 'IO_LOC "clk_27mhz" H11;\nIO_PORT "clk_27mhz" IO_TYPE=LVCMOS33 PULL_MODE=NONE;\n'
cst += "".join(l + "\n" for l in """IO_LOC "O_tmds_clk_p" P6,T6;
IO_PORT "O_tmds_clk_p" IO_TYPE=LVCMOS33D PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "O_tmds_data_p[0]" M6,T8;
IO_PORT "O_tmds_data_p[0]" IO_TYPE=LVCMOS33D PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "O_tmds_data_p[1]" T11,P11;
IO_PORT "O_tmds_data_p[1]" IO_TYPE=LVCMOS33D PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
IO_LOC "O_tmds_data_p[2]" T12,R11;
IO_PORT "O_tmds_data_p[2]" IO_TYPE=LVCMOS33D PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;""".splitlines())
b = "u_ddr3/u_ctrl/u_init"
cst += 'INS_LOC "%s/g_pll.pll/rpll_inst" PLL_L[0];\nINS_LOC "%s/u_ddr3/stop_b_s0" R28C2[0][A];\nINS_LOC "%s/u_ddr3/stop_l_s0" R28C2[0][B];\n' % (b, b, b)
open(os.path.join(out, "top.cst"), "w").write(cst)
shutil.copy(os.path.join(GW, "constraints", "papilio_retrocade.sdc"), os.path.join(out, "top.sdc"))
files = [os.path.join(HERE, f) for f in ("top.v", "ddr3_bist_driver.v")] + [os.path.join(GW, f) for f in
    ("papilio_ddr3_phy.v", "papilio_ddr3_pll.v", "papilio_ddr3_init.v", "papilio_ddr3_ctrl.v", "papilio_ddr3_verify.v", "papilio_ddr3_wb.v")]
for f in "papilio_hdmi_wb video_top_modular hdmi_phy_720p hdmi_timing wb_video_testpattern wb_video_text wb_video_framebuffer testpattern TMDS_rPLL simple_hdmi_tx tmds_encoder framebuffer_ram char_ram_8x8".split():
    p = os.path.join(HDMI, f + ".v")
    if os.path.exists(p): files.append(p)
tcl = ["set_device GW2A-LV18PG256C8/I7 -device_version C"] + ['add_file -type verilog "%s"' % f.replace("\\", "/") for f in files]
tcl += ['add_file -type cst "%s"' % os.path.join(out, "top.cst").replace("\\", "/"), 'add_file -type sdc "%s"' % os.path.join(out, "top.sdc").replace("\\", "/"),
        "set_option -output_base_name top", "set_option -top_module top", "set_option -verilog_std sysv2017", "set_option -bit_format bin"]
tcl += ["set_option -use_%s_as_gpio 1" % o for o in "mspi sspi ready done i2c cpu".split()] + ["run all", "exit"]
open(os.path.join(out, "build.tcl"), "w").write("\n".join(tcl) + "\n")
r = subprocess.run([os.path.join(home, "IDE", "bin", "gw_sh.exe"), "build.tcl"], cwd=out, capture_output=True, text=True)
open(os.path.join(out, "gw_sh.log"), "w", encoding="utf-8").write(r.stdout + r.stderr)
print("ERRORS:", [l for l in (r.stdout + r.stderr).splitlines() if "ERROR" in l][:6])
print(os.path.exists(os.path.join(out, "impl", "pnr", "top.bin")) and "bitstream ok" or "no bitstream")
