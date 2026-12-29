#!/usr/bin/env python3
"""
run_all_tests.py - top-level test runner for papilio_wishbone_ddr3
Runs the simulation tests (Icarus Verilog). The Gowin build and the hardware tests need tools and a board:
see tests/build/README.md and tests/hw/README.md.
"""

import subprocess
import sys
import os

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
SIM_RUNNER = os.path.join(SCRIPT_DIR, "tests", "sim", "run_all_sims.py")


def section(title):
    print(f"\n{'=' * 60}\n  {title}\n{'=' * 60}")


def run_sims(extra):
    section("Simulation tests (Icarus Verilog)")
    if not os.path.exists(SIM_RUNNER):
        print(f"  ERROR: sim runner not found at {SIM_RUNNER}")
        return False
    return subprocess.run([sys.executable, SIM_RUNNER] + extra, cwd=os.path.dirname(SIM_RUNNER)).returncode == 0


def main():
    print("papilio_wishbone_ddr3 - full test suite")
    print(f"Library root: {SCRIPT_DIR}")
    results = {"simulation": run_sims(sys.argv[1:])}     # e.g. --quick -j 4

    section("Build and hardware tests")
    print("  Fit and timing (Gowin EDA 1.9.11.03):  python tests/build/build.py core1|core4|wb")
    print("  Hardware (board, SRAM load only):      cd tests/hw && pio test -e esp32")
    print("  (not run by this script)")

    section("Summary")
    ok = True
    for name, passed in results.items():
        print(f"  {'PASS' if passed else 'FAIL'}  {name}")
        ok = ok and passed
    print("\nAll automated tests passed." if ok else "\nSome tests FAILED.")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
