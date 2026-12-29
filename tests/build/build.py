#!/usr/bin/env python3
"""Gowin build of a fit-test top of papilio_wishbone_ddr3 (Gowin EDA 1.9.11.03, gw_sh). Prints LE / registers / BSRAM / PLL / Fmax.

  python tests/build/build.py raw                  papilio_ddr3_init alone (PHY + PLL + training)
  python tests/build/build.py core1 [--noline]     PHY + init + 1 port (RLINE=1, or --noline: RLINE=0)
  python tests/build/build.py core4 [--noline]     PHY + init + 4 ports
  options: --profile 1 (345.6 / 86.4 MHz PLL), --place N --route N (Gowin place_option / route_option), --out DIR

The Wishbone wrapper build uses the papilio-project-template, see tests/build/README.md.
Needs the Gowin IDE (default C:/Gowin/Gowin_V1.9.11.03_Education_x64, or set GOWIN_HOME). The open-source flow cannot
build this PHY (see the README of the library).
"""
import argparse, os, re, shutil, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
GW = os.path.join(ROOT, "gateware")

PINS = '''IO_LOC "clk_27mhz" H11;
IO_PORT "clk_27mhz" IO_TYPE=LVCMOS33 PULL_MODE=NONE BANK_VCCIO=3.3;
IO_LOC "led" C11;
IO_PORT "led" IO_TYPE=LVCMOS33 PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;
INS_LOC "%s" PLL_L[0];
'''


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cfg", choices=["raw", "core1", "core4", "wb"])
    ap.add_argument("--noline", action="store_true")
    ap.add_argument("--profile", type=int, default=0)
    ap.add_argument("--place", type=int, default=0)
    ap.add_argument("--route", type=int, default=0)
    ap.add_argument("--out", default=None)
    ap.add_argument("--gateloc", default="R28C2", help="slice for the two clock-gate enable flops, e.g. R28C1")
    a = ap.parse_args()
    home = os.environ.get("GOWIN_HOME", "C:/Gowin/Gowin_V1.9.11.03_Education_x64")
    gw_sh = os.path.join(home, "IDE", "bin", "gw_sh.exe")
    name = a.cfg + ("_noline" if a.noline else "") + (f"_p{a.profile}" if a.profile else "") + (f"_pl{a.place}{a.route}" if a.place or a.route else "") + ("_g" + a.gateloc if a.gateloc else "")
    out = os.path.abspath(a.out or os.path.join(HERE, "out", name))
    shutil.rmtree(out, ignore_errors=True)
    os.makedirs(out)
    top = {"raw": "fit_raw", "wb": "top"}.get(a.cfg, "fit_top")
    srcname = {"raw": "fit_raw", "wb": "fit_wb"}.get(a.cfg, "fit_top")
    src = open(os.path.join(HERE, srcname + ".v"), encoding="utf-8").read()
    if top == "fit_top":
        src = src.replace("parameter NP = 1", "parameter NP = %d" % (4 if a.cfg == "core4" else 1))
        src = src.replace("parameter RLINE = 1", "parameter RLINE = %d" % (0 if a.noline else 1))
    open(os.path.join(out, top + ".v"), "w", encoding="utf-8").write(src)
    # the PLL profile and the instance path of the PLL
    pll = open(os.path.join(GW, "papilio_ddr3_pll.v"), encoding="utf-8").read()
    pll = pll.replace("parameter PROFILE = 0", "parameter PROFILE = %d" % a.profile)
    open(os.path.join(out, "papilio_ddr3_pll.v"), "w", encoding="utf-8").write(pll)
    pre = {"raw": "", "wb": "u_ddr3/u_ctrl/"}.get(a.cfg, "u_ctrl/")
    path = pre + "u_init/g_pll.pll/rpll_inst"
    cst = open(os.path.join(GW, "constraints", "papilio_retrocade.cst"), encoding="utf-8").read() + PINS % path
    tpl = os.environ.get("PAPILIO_TEMPLATE", "C:/development/papilio-project-template")
    busdir = os.path.join(tpl, ".pio", "libdeps", "esp32", "papilio_wishbone_bus", "gateware")
    if a.cfg == "wb":     # the SPI pins of the template (clk_27mhz and led are already in PINS; no led here)
        cst = cst.replace('IO_LOC "led" C11;\nIO_PORT "led" IO_TYPE=LVCMOS33 PULL_MODE=NONE DRIVE=4 BANK_VCCIO=3.3;\n', "")
        base = open(os.path.join(tpl, "fpga", "constraints", "papilio_retrocade_base.cst"), encoding="utf-8").read()
        cst += "".join(l + "\n" for l in base.splitlines() if l.startswith(("IO_LOC \"spi", "IO_PORT \"spi")))
    if a.gateloc:
        base = pre + "u_init/u_ddr3"
        cst += 'INS_LOC "%s/stop_b_s0" %s[0][A];\nINS_LOC "%s/stop_l_s0" %s[0][B];\n' % (base, a.gateloc, base, a.gateloc)
    open(os.path.join(out, "fit.cst"), "w", encoding="utf-8").write(cst)
    sdc = open(os.path.join(GW, "constraints", "papilio_retrocade.sdc"), encoding="utf-8").read()
    if a.profile == 1:
        sdc = sdc.replace("-multiply_by 59 -divide_by 4", "-multiply_by 64 -divide_by 5")
    open(os.path.join(out, "fit.sdc"), "w", encoding="utf-8").write(sdc)
    files = [os.path.join(out, top + ".v"), os.path.join(out, "papilio_ddr3_pll.v")] + \
            [os.path.join(GW, f) for f in ("papilio_ddr3_phy.v", "papilio_ddr3_init.v")]
    if a.cfg != "raw":
        files.append(os.path.join(GW, "papilio_ddr3_ctrl.v"))
    if a.cfg == "wb":
        files += [os.path.join(GW, "papilio_ddr3_wb.v"), os.path.join(GW, "papilio_ddr3_verify.v")]
        spidir = os.path.join(os.path.dirname(os.path.dirname(busdir)), "papilio_spi_slave", "gateware")
        for f in ("fifo_sync.v", "spi_slave.v", "spi_slave_fifo.v"):
            shutil.copy(os.path.join(spidir, f), os.path.join(out, f))
            files.append(os.path.join(out, f))
        for f in sorted(os.listdir(busdir)):      # copies: the template names an instance "interconnect", a SystemVerilog keyword
            if f.endswith((".v", ".vh")):
                t = open(os.path.join(busdir, f), encoding="utf-8").read()
                open(os.path.join(out, f), "w", encoding="utf-8").write(re.sub(r"\) interconnect \(", ") bus_ic (", t))
                if f.endswith(".v"):
                    files.append(os.path.join(out, f))
    tcl = ["set_device GW2A-LV18PG256C8/I7 -device_version C"]
    tcl += ['add_file -type verilog "%s"' % f.replace("\\", "/") for f in files]
    tcl += ['add_file -type cst "%s"' % os.path.join(out, "fit.cst").replace("\\", "/"),
            'add_file -type sdc "%s"' % os.path.join(out, "fit.sdc").replace("\\", "/"),
            "set_option -top_module %s" % top, "set_option -verilog_std %s" % "sysv2017",
            "set_option -output_base_name fit", "set_option -include_path \"%s\"" % out.replace("\\", "/"), "set_option -use_mspi_as_gpio 1", "set_option -use_sspi_as_gpio 1",
            "set_option -use_i2c_as_gpio 1", "set_option -use_cpu_as_gpio 1"]
    if a.place or a.route:
        tcl += ["set_option -place_option %d" % a.place, "set_option -route_option %d" % a.route]
    tcl += ["run all", "exit"]
    open(os.path.join(out, "build.tcl"), "w").write("\n".join(tcl) + "\n")
    r = subprocess.run([gw_sh, "build.tcl"], cwd=out, capture_output=True, text=True)
    open(os.path.join(out, "gw_sh.log"), "w", encoding="utf-8").write(r.stdout + r.stderr)
    print(report(out, name))
    return 0


def clean(path):
    import html
    t = open(path, encoding="utf-8", errors="replace").read()
    t = re.sub(r"<style.*?</style>", " ", t, flags=re.S)
    t = html.unescape(re.sub(r"<[^>]+>", "\n", t))
    return [l.strip() for l in t.splitlines() if l.strip()]


def table(lines, key, last_header, ncols):
    """rows of ncols cells after the header cell last_header that follows the line key"""
    i = lines.index(key)
    i = lines.index(last_header, i) + 1
    rows = []
    while i + ncols <= len(lines) and lines[i].isdigit():
        rows.append(lines[i:i + ncols]); i += ncols
    return rows


def report(out, name):
    pnr = os.path.join(out, "impl", "pnr")
    rpt = os.path.join(pnr, "fit.rpt.txt")
    if not os.path.exists(rpt):
        return f"{name}: no report (see {out}/gw_sh.log)"
    t = open(rpt, encoding="utf-8", errors="replace").read()
    def row(key):
        m = re.search(r"^\s*" + re.escape(key) + r"\s*\|\s*([^|\n]*?)\s*\|", t, re.M)
        return m.group(1) if m else "?"
    res = {"LUT+ALU (LE)": row("--LUT,ALU,ROM16"), "registers": row("Register"), "BSRAM": row("BSRAM"), "rPLL": row("rPLL"),
           "DSP": row("DSP")}
    L = ["== " + name] + [f"   {k}: {v}" for k, v in res.items()]
    tr = os.path.join(pnr, "fit_tr_content.html")
    if os.path.exists(tr):
        ln = clean(tr)
        fm = table(ln, "Max Frequency Summary:", "Entity", 6)
        L.append("   Fmax: " + "; ".join(f"{r[1]} {r[3]} (needs {r[2]})" for r in fm))
        for key in ("Setup Paths Table", "Hold Paths Table"):
            rows = table(ln, key, "Data Delay", 9)
            bad = [r for r in rows if float(r[1]) < 0]
            L.append(f"   {key.split()[0]} violations among the {len(rows)} worst paths: {len(bad)}" +
                     "".join(f"\n      {r[1]} ns  {r[2]} -> {r[3]}  ({r[4]} -> {r[5]})" for r in bad))
    return "\n".join(L)


if __name__ == "__main__":
    sys.exit(main())
