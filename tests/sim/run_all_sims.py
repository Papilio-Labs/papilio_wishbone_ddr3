#!/usr/bin/env python3
"""Run all simulations of papilio_wishbone_ddr3 with Icarus Verilog (iverilog and vvp on PATH; the OSS CAD Suite one is fine).

  python tests/sim/run_all_sims.py            all configurations
  python tests/sim/run_all_sims.py -j 4       four at a time (default: number of CPUs, at most 4)
  python tests/sim/run_all_sims.py --quick    fewer operations per port

Every bench ends with a line "PASS ..." or "FAIL ...". The negative test builds the controller with a command gap that is
too short and passes only if the DDR3 rule checker in the stub complains.
Gowin's primitive models (prim_sim.v) and the Micron DDR3 model are NOT part of this repository (licences); a local full-PHY
run is described in tests/sim/README.md.
"""
import argparse, concurrent.futures, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
GW = os.path.join(HERE, "..", "..", "gateware")
CTRL_SRC = ["ddr3_phy_stub.v"] + [os.path.join(GW, f) for f in
            ("papilio_ddr3_init.v", "papilio_ddr3_ctrl.v", "papilio_ddr3_pll.v")]
WB_SRC = CTRL_SRC + [os.path.join(GW, f) for f in ("papilio_ddr3_verify.v", "papilio_ddr3_wb.v")]


def configs(ops):
    c = []
    c.append(("ctrl 1 port, line", "tb_ddr3_ctrl", CTRL_SRC, ["-DNP=1", "-DRLINE=1", f"-DOPS={ops}"], "PASS"))
    c.append(("ctrl 1 port, no line, sparse", "tb_ddr3_ctrl", CTRL_SRC, ["-DNP=1", "-DRLINE=0", "-DSPARSE=1", f"-DOPS={ops}"], "PASS"))
    c.append(("ctrl 4 ports, line", "tb_ddr3_ctrl", CTRL_SRC, ["-DNP=4", "-DRLINE=1", f"-DOPS={ops}"], "PASS"))
    c.append(("ctrl 4 ports, no line, sparse", "tb_ddr3_ctrl", CTRL_SRC, ["-DNP=4", "-DRLINE=0", "-DSPARSE=1", f"-DOPS={ops}"], "PASS"))
    c.append(("ctrl 4 ports, fixed bank slots", "tb_ddr3_ctrl", CTRL_SRC, ["-DNP=4", "-DRLINE=1", "-DFIXED=1", f"-DOPS={ops}"], "PASS"))
    c.append(("wishbone wrapper", "tb_ddr3_wb", WB_SRC, [], "PASS"))
    c.append(("negative: WRITE to READ too close", "tb_ddr3_ctrl", CTRL_SRC, ["-DNP=4", "-DBAD_WTR=1", "-DOPS=200"], "RULE tWTR"))
    return c


def run(cfg, tmp):
    name, top, srcs, defs, expect = cfg
    out = os.path.join(tmp, name.replace(" ", "_").replace(",", "") + ".vvp")
    cmd = ["iverilog", "-g2012", "-s", top, "-o", out] + defs + [os.path.join(HERE, top + ".v")] + \
          [s if os.path.isabs(s) else os.path.join(HERE, s) for s in srcs]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        return name, False, r.stderr[-800:]
    r = subprocess.run(["vvp", out], capture_output=True, text=True, timeout=3600)
    text = r.stdout + r.stderr
    ok = expect in text and ("FAIL" not in text or expect.startswith("RULE"))
    if expect.startswith("RULE"):
        ok = expect in text
    last = [l for l in text.splitlines() if l.startswith(("PASS", "FAIL")) or "RULE" in l]
    return name, ok, (last[-1] if last else text[-400:])


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-j", type=int, default=min(4, os.cpu_count() or 1))
    ap.add_argument("--quick", action="store_true")
    a = ap.parse_args()
    for t in ("iverilog", "vvp"):
        if not shutil.which(t):
            sys.exit(f"{t} not found on PATH (install Icarus Verilog or use the OSS CAD Suite)")
    ops = 300 if a.quick else 1500
    bad = 0
    with tempfile.TemporaryDirectory() as tmp, concurrent.futures.ThreadPoolExecutor(a.j) as ex:
        for name, ok, msg in ex.map(lambda c: run(c, tmp), configs(ops)):
            print(f"{'ok  ' if ok else 'FAIL'} {name}: {msg}")
            bad += not ok
    print("ALL SIMULATIONS PASSED" if not bad else f"{bad} SIMULATION(S) FAILED")
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
