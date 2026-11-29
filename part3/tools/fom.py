#!/usr/bin/env python3
"""Compute the Part 3 figure of merit from a test log and a synthesis folder.

    FoM = (cycles_int8 + cycles_int16 + cycles_int32 [x] period)^2.3
          x Area(um^2) x (Switching + Leakage power, mW) x 1e-15

Usage (on caddy):
    python3 tools/fom.py --tests equivalence_testing/tests.log \
                         --synth unoptimized_verilog/synth
    python3 tools/fom.py --cycles 16458 8266 4170 --synth unoptimized_verilog/synth_cg

The clock period is read from the synthesis run (results.txt), so the FoM
always uses the period that run actually closed at. The run is flagged
invalid if it never got a DC-Expert license, has zero area, or misses timing.
"""
import argparse
import re
import sys
from pathlib import Path

TO_MW = {"pW": 1e-9, "nW": 1e-6, "uW": 1e-3, "mW": 1.0, "W": 1e3}


def last_cycles(log_text):
    found = [int(n) for n in re.findall(r"Computation took (\d+) clock cycles", log_text)]
    if len(found) < 3:
        sys.exit(f"Expected 3 'Computation took' lines in the test log, found {len(found)}")
    return found[-3:]


def power_mw(report, label):
    m = re.search(label + r"\s*=\s*([-\d.eE+]+)\s*(pW|nW|uW|mW|W)\b", report)
    if not m:
        sys.exit(f"'{label}' not found in power_report")
    return float(m.group(1)) * TO_MW[m.group(2)]


def power_groups(report):
    """Return {group: FoM power in mW} from the Power Group table."""
    total = re.search(r"^Total\s+\S+\s+(\w+)\s+\S+\s+(\w+)\s+\S+\s+(\w+)", report, re.M)
    if not total:
        return {}
    sw_unit, lk_unit = total.group(2), total.group(3)
    groups = {}
    for name in ("clock_network", "register", "combinational", "sequential", "black_box", "memory", "io_pad"):
        m = re.search(rf"^{name}\s+(\S+)\s+(\S+)\s+(\S+)\s+(\S+)", report, re.M)
        if m:
            groups[name] = float(m.group(2)) * TO_MW[sw_unit] + float(m.group(3)) * TO_MW[lk_unit]
    return groups


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--tests", type=Path, help="equivalence test log (make test |& tee <file>)")
    ap.add_argument("--cycles", type=int, nargs=3, metavar=("INT8", "INT16", "INT32"),
                    help="cycle counts, instead of --tests")
    ap.add_argument("--synth", type=Path, required=True, help="synthesis folder with reports/")
    ap.add_argument("--period", type=float, help="override the clock period (ns)")
    args = ap.parse_args()

    if args.cycles:
        cycles = args.cycles
    elif args.tests:
        log = args.tests.read_text(errors="replace")
        if "Test FAILED" in log:
            print("!! The test log contains 'Test FAILED' - this design is not valid")
        cycles = last_cycles(log)
    else:
        sys.exit("Give --tests or --cycles")

    reports = args.synth / "reports"
    area_rep = (reports / "area_report").read_text(errors="replace")
    power_rep = (reports / "power_report").read_text(errors="replace")
    timing_rep = (reports / "timing_report_maxsm").read_text(errors="replace")
    compile_log = (args.synth / "compile.log").read_text(errors="replace")

    period = args.period
    if period is None:
        results = (args.synth / "results.txt").read_text(errors="replace").split()
        period = float(results[0].rstrip(";"))

    area = float(re.search(r"Total cell area:\s*([\d.]+)", area_rep).group(1))
    sw = power_mw(power_rep, "Net Switching Power")
    lk = power_mw(power_rep, "Cell Leakage Power")
    slack_m = re.search(r"slack \((\w+)\)\s+(-?[\d.]+)", timing_rep)
    slack_state, slack = slack_m.group(1), float(slack_m.group(2))

    problems = []
    if "DC-Expert license acquired" not in compile_log and "SEC-50" in compile_log:
        problems.append("compile_ultra never got a DC-Expert license")
    if area <= 0:
        problems.append("area is 0 (design was not mapped)")
    if slack_state != "MET" or slack < 0:
        problems.append(f"timing not met (slack {slack_state} {slack})")
    errors = [l for l in compile_log.splitlines()
              if re.match(r"\s*Error", l) and "SEC-50" not in l]
    if errors:
        problems.append(f"{len(errors)} error line(s) in compile.log, e.g. {errors[0].strip()}")

    time_ns = sum(cycles) * period
    power = sw + lk
    fom = time_ns ** 2.3 * area * power * 1e-15

    print(f"cycles int8/int16/int32 : {cycles[0]} / {cycles[1]} / {cycles[2]}  (total {sum(cycles)})")
    print(f"clock period            : {period} ns  -> time {time_ns:,.0f} ns")
    print(f"slack                   : {slack_state} {slack}")
    print(f"area                    : {area:,.0f} um^2")
    print(f"power (sw + leak)       : {sw:.3f} + {lk:.3f} = {power:.3f} mW")
    groups = power_groups(power_rep)
    if groups:
        print("power by group (sw+leak):")
        for k, v in sorted(groups.items(), key=lambda kv: -kv[1]):
            if v > 0:
                print(f"    {k:<14} {v:8.3f} mW  ({100 * v / power:4.1f}%)")
    print(f"FoM                     : {fom:,.1f}")
    if problems:
        print("!! NOT A VALID RESULT: " + "; ".join(problems))


if __name__ == "__main__":
    main()
