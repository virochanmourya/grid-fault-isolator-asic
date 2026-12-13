
#!/usr/bin/env python3
"""Check the three full16 power reports and tabulate totals in watts."""
import argparse
import csv
from math import fsum, isclose
from pathlib import Path

CORNERS = ("nom_tt_025C_3v30", "nom_ss_125C_3v00", "nom_ff_n40C_3v60")
MODES = ("default", "activity")


def totals(path):
    groups = {}
    for line in path.read_text().splitlines():
        fields = line.split()
        if fields and fields[0] in ("Clock", "Pad", "Macro", "Total"):
            groups[fields[0]] = tuple(float(value) for value in fields[1:5])
    if len(groups) != 4:
        raise ValueError(f"Missing power groups: {path}")
    return groups


def instance_power(path, reference):
    values = []
    names = set()
    for line in path.read_text().splitlines()[3:]:
        internal, switching, leakage, total, name = line.split()
        if name in names:
            raise ValueError(f"Duplicate instance {name} in {path}")
        names.add(name)
        values.append((float(internal), float(switching), float(leakage), float(total)))
    aggregate = tuple(fsum(column) for column in zip(*values))
    # The tool accumulates group totals at finite precision. Allow 20 ppm
    # for nonzero totals and 5 nW for very small leakage terms.
    if not all(isclose(total, expected, rel_tol=2e-5, abs_tol=5e-9)
               for total, expected in zip(aggregate, reference)):
        raise ValueError(f"Instance sums disagree with the power groups in {path}")
    return len(names), aggregate[-1]


def coverage(path):
    counts = {}
    for line in path.read_text().splitlines()[:2]:
        group, number = line.split()
        counts[group] = int(number)
    return counts["vcd"], counts["unannotated"]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("reports", type=Path)
    parser.add_argument("summary", type=Path)
    args = parser.parse_args()

    fields = ("corner", "mode", "internal_W", "switching_W", "leakage_W", "total_W",
              "clock_W", "clock_percent", "pad_W", "macro_W", "instances",
              "instance_sum_W", "vcd_pins", "unannotated_pins", "vcd_pin_percent")
    results = []
    for corner in CORNERS:
        for mode in MODES:
            path = args.reports / f"{corner}_{mode}.rpt"
            groups = totals(path)
            internal, switching, leakage, total = groups["Total"]
            clock, pad, macro = (groups[name][3] for name in ("Clock", "Pad", "Macro"))
            suffix = "default_instances" if mode == "default" else "instances"
            n_instances, inst_w = instance_power(args.reports / f"{corner}_{suffix}.rpt", groups["Total"])
            annotated = ("", "", "")
            if mode == "activity":
                vcd, missing = coverage(args.reports / f"{corner}_coverage.rpt")
                if not vcd:
                    raise ValueError(f"VCD did not annotate any pins in {corner}")
                annotated = (vcd, missing, 100 * vcd / (vcd + missing))
            results.append((corner, mode, internal, switching, leakage, total,
                            clock, 100 * clock / total, pad, macro, n_instances, inst_w, *annotated))
    if round(results[0][fields.index("total_W")] * 1000, 2) != 27.85:
        raise ValueError("The typical default baseline did not reproduce 27.85 mW")
    with args.summary.open("w", newline="") as output:
        writer = csv.writer(output, lineterminator="\n")
        writer.writerow(fields)
        writer.writerows(results)


if __name__ == "__main__":
    main()
