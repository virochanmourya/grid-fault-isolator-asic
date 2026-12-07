#!/usr/bin/env python3
"""stage_metrics.py - key numbers of a LibreLane Chip-flow run, per physical-design stage (for gf180_chip_stages.md).

Reads the metrics LibreLane stores in each step's state_out.json (cumulative: a key keeps the value of the last step
that wrote it) right after the step that ends each stage, so every number is the tool's own (CALCULATED).
Note: before sign-off, only the default corner is re-analysed (mid-PnR STA); other corners still hold pre-PnR values
and are not printed before the sign-off stage.

Usage: stage_metrics.py <run dir> [stage]   stages: synthesis floorplan placement cts routing signoff
"""
import glob
import json
import os
import sys

run = sys.argv[1]
only = sys.argv[2] if len(sys.argv) > 2 else None


def step_dir(name):
    """last step directory whose name ends with -<name> (lower case LibreLane step id)"""
    c = sorted(glob.glob(os.path.join(run, f"[0-9]*-{name}")), key=lambda p: int(os.path.basename(p).split("-")[0]))
    return c[-1] if c else None


def metrics(name):
    d = step_dir(name)
    if not d or not os.path.exists(os.path.join(d, "state_out.json")):
        return None, {}
    return os.path.basename(d), json.load(open(os.path.join(d, "state_out.json"))).get("metrics", {})


def show(title, name, keys, corner_keys=()):
    d, m = metrics(name)
    print(f"## {title} (after step {d})")
    if not m:
        print("  (step not run)")
        return
    for k in keys:
        if k in m:
            v = m[k]
            print(f"  {k} = {round(v, 3) if isinstance(v, float) else v}")
    for ck in corner_keys:
        rows = sorted((k, v) for k, v in m.items() if k.startswith(ck + "__corner:"))
        for k, v in rows:
            print(f"  {k} = {round(v, 3) if isinstance(v, float) else v}")


stages = {
    "synthesis": ("Synthesis", "yosys-synthesis",
                  ["design__instance__count", "design__instance__area", "design__instance_unmapped__count",
                   "design__inferred_latch__count", "synthesis__check_error__count"], ()),
    "synthesis_sta": ("Pre-PnR STA (ideal clock)", "openroad-staprepnr",
                      ["timing__setup__ws", "timing__hold__ws"], ("timing__setup__ws", "timing__hold__ws")),
    "floorplan": ("Floorplan + pad ring + PDN", "openroad-generatepdn",
                  ["design__die__bbox", "design__core__bbox", "design__die__area", "design__core__area",
                   "design__rows", "design__sites", "design__instance__count__padcells",
                   "design__instance__count__class:tap_cell", "design__instance__count__class:endcap_cell",
                   "design__power_grid_violation__count"], ()),
    "placement": ("Placement (global, design repair, detailed)", "openroad-detailedplacement",
                  ["design__instance__count__stdcell", "design__instance__area__stdcell",
                   "design__instance__utilization", "design__instance__count__class:timing_repair_buffer",
                   "design__instance__displacement__max", "design__instance__displacement__mean",
                   "timing__setup__ws", "timing__hold__ws", "design__max_slew_violation__count",
                   "design__max_fanout_violation__count", "design__max_cap_violation__count"], ()),
    "cts": ("CTS + post-CTS timing repair", "openroad-resizertimingpostcts",
            ["design__instance__count__class:clock_buffer", "design__instance__count__class:clock_inverter",
             "clock__skew__worst_setup", "clock__skew__worst_hold", "timing__setup__ws", "timing__hold__ws",
             "timing__setup_vio__count", "timing__hold_vio__count",
             "design__instance__count__setup_buffer", "design__instance__count__hold_buffer"], ()),
    "routing": ("Routing (global + detailed, antenna repair)", "openroad-detailedrouting",
                ["global_route__wirelength", "route__wirelength", "route__wirelength__estimated", "route__vias",
                 "route__drc_errors", "route__drc_errors__iter:0", "route__antenna_violation__count",
                 "antenna_diodes_count", "route__net"], ()),
}

for key, (title, name, keys, ck) in stages.items():
    if only and not key.startswith(only):
        continue
    show(title, name, keys, ck)

if not only or only == "signoff":
    d = os.path.join(run, "final", "metrics.json")
    print("## Sign-off (final/metrics.json)")
    if not os.path.exists(d):
        print("  (no final metrics)")
    else:
        m = json.load(open(d))
        for k in sorted(m):
            if any(s in k for s in ("timing__setup__ws__corner", "timing__hold__ws__corner",
                                    "timing__setup_vio__count__corner", "timing__hold_vio__count__corner",
                                    "magic__drc_error__count", "klayout__drc_error__count", "design__lvs_error",
                                    "antenna__violating", "route__drc_errors", "design__max_slew_violation__count",
                                    "design__max_cap_violation__count", "design__max_fanout_violation__count",
                                    "power__total", "ir__drop", "design__xor_difference", "design__instance__utilization",
                                    "route__wirelength", "design__instance__count", "magic__illegal_overlap",
                                    "design__disconnected_pin", "design__power_grid_violation")):
                v = m[k]
                if "__corner:" in k and "__count" not in k and not k.startswith("timing"):
                    continue
                print(f"  {k} = {round(v, 3) if isinstance(v, float) else v}")
