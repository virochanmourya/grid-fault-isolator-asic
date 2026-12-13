"""Charts for the README. Every number is read from a result file in this repository
(or, where noted, copied verbatim from one with its file:line).

    python3 docs/assets/src/charts.py            (run from the repository root)

Use --theme light to generate the three README chart variants.
"""
import argparse
import json, re, sys, os
import numpy as np
import matplotlib.pyplot as plt
from matplotlib.patches import FancyBboxPatch
sys.path.insert(0, os.path.dirname(__file__))
from style import THEMES, save, setup, themed_path
import matplotlib as _mpl

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "../../.."))
OUT = os.path.join(ROOT, "docs/assets")

# --------------------------------------------------------------------------------------------
def signoff(theme="dark"):
    palette = THEMES[theme]
    m = json.load(open(f"{ROOT}/asic/gf180_chip/signoff/full16/metrics.json"))
    corners = [f"{p}_{c}" for c in ("ss_125C_3v00", "tt_025C_3v30", "ff_n40C_3v60") for p in ("min", "nom", "max")]
    setup_ws = [m[f"timing__setup__ws__corner:{c}"] for c in corners]
    hold_ws = [m[f"timing__hold__ws__corner:{c}"] for c in corners]
    fig = plt.figure(figsize=(12.8, 5.6))
    gs = fig.add_gridspec(1, 3, width_ratios=[1.35, 1.35, 1], wspace=0.42, left=0.11, right=0.97, top=0.80, bottom=0.12)
    fig.text(0.03, 0.93, "GF180MCU sign-off: run full16 at 20 MHz", fontsize=20.9, weight="semibold", color=palette.text)
    fig.text(0.03, 0.875, "Worst slack per STA corner (ns); all 9 corners positive. Source: asic/gf180_chip/signoff/full16/metrics.json",
             fontsize=14.4, color=palette.muted)
    labels = [c.replace("_125C_3v00", " 125°C").replace("_025C_3v30", " 25°C").replace("_n40C_3v60", " -40°C") for c in corners]
    for k, (vals, title, worst_fn) in enumerate([(setup_ws, "Setup slack", min), (hold_ws, "Hold slack", min)]):
        ax = fig.add_subplot(gs[0, k])
        y = np.arange(len(corners))[::-1]
        w = worst_fn(vals)
        cols = [palette.warm if v == w else palette.accent for v in vals]
        ax.barh(y, vals, height=0.62, color=cols)
        for yi, v in zip(y, vals):
            ax.text(v + max(vals) * 0.02, yi, f"+{v:.3f}", va="center", fontsize=13.1, color=palette.text if v == w else palette.muted)
        ax.set_yticks(y, labels if k == 0 else [""] * len(y), fontsize=13.1)
        ax.set_xlim(0, max(vals) * 1.28)
        ax.set_title(title, pad=10)
        ax.tick_params(axis="y", length=0)
        ax.spines["left"].set_visible(False)
        ax.xaxis.grid(True); ax.set_axisbelow(True)
        ax.set_xlabel("ns")
    ax = fig.add_subplot(gs[0, 2]); ax.axis("off")
    ax.set_title("Clean checks", pad=10)
    checks = [
        ("Magic DRC", f"{m['magic__drc_error__count']}"),
        ("LVS", f"{m['design__lvs_error__count']} errors"),
        ("Antenna", f"{m['antenna__violating__nets']} nets"),
        ("GDS XOR", f"{m['design__xor_difference__count']}"),
        ("Route DRC", f"{m['route__drc_errors']}"),
        ("IR drop", f"{m['design_powergrid__drop__worst__net:VDD']*1e3:.2f}/{m['design_powergrid__drop__worst__net:VSS']*1e3:.2f} mV"),
    ]
    for i, (name, val) in enumerate(checks):
        yy = 0.97 - i * 0.158
        ax.add_patch(FancyBboxPatch((0.0, yy - 0.115), 1.0, 0.13, boxstyle="round,pad=0,rounding_size=0.03",
                                    transform=ax.transAxes, facecolor=palette.panel, edgecolor=palette.border, linewidth=1))
        ax.text(0.06, yy - 0.05, "✓", transform=ax.transAxes, color=palette.accent, fontsize=16.5, va="center", weight="bold")
        ax.text(0.17, yy - 0.05, name, transform=ax.transAxes, color=palette.text, fontsize=13.5, va="center")
        ax.text(0.95, yy - 0.05, val, transform=ax.transAxes, color=palette.muted, fontsize=12.5, va="center", ha="right")
    save(fig, themed_path(f"{OUT}/chip_signoff.png", theme))

# --------------------------------------------------------------------------------------------
def soak(theme="dark"):
    palette = THEMES[theme]
    src = f"{ROOT}/sim/results/hw_soak_20261127_1459.md"
    rows, summ = [], {}
    for line in open(src):
        m = re.match(r"\| (\d+) \| ([\d.]+) \| (\d+) \| (\d+) \| (\d+) \| (\d+) \|", line)
        if m: rows.append([float(g) for g in m.groups()])
        m = re.match(r"\| (FSK|SF7) (A->B|B->A) \| (\d+) \| (\d+) \| ([\d.]+) % \|", line)
        if m: summ[f"{m.group(1)} {m.group(2)}"] = (int(m.group(3)), int(m.group(4)), m.group(5))
    r = np.array(rows)
    t = r[:, 1]
    fig = plt.figure(figsize=(12.8, 5.4))
    gs = fig.add_gridspec(1, 2, width_ratios=[1.7, 1], wspace=0.25, left=0.07, right=0.97, top=0.78, bottom=0.14)
    fig.text(0.03, 0.92, "2-hour radio soak: two Basys 3 boards + SX1278 (Ra-02)", fontsize=20.9, weight="semibold")
    fig.text(0.03, 0.86, f"{len(r)} cycles in {t[-1]:.1f} min; each cycle sends 200 frames per channel per direction. "
             "Source: sim/results/hw_soak_20261127_1459.md", fontsize=14.4, color=palette.muted)
    ax = fig.add_subplot(gs[0, 0])
    series = [("FSK A->B", 2, palette.accent, "-"), ("FSK B->A", 3, palette.accent, (0, (4, 2))), ("SF7 A->B", 4, palette.cool, "-"), ("SF7 B->A", 5, palette.cool, (0, (4, 2)))]
    for name, col, c, ls in series:
        lost = np.cumsum(200 - r[:, col])
        ax.step(t, lost, where="post", color=c, lw=2, ls=ls)
        if not name.startswith("FSK"):
            ax.text(t[-1] + 1.5, lost[-1], name.replace("->", "→"), color=palette.text, fontsize=13.1, va="center")
    ax.text(t[-1] + 1.5, 0.6, "FSK, both\ndirections", color=palette.text, fontsize=13.1, va="bottom")
    ax.set_xlim(0, t[-1] + 16); ax.set_ylim(-1, 40)
    ax.set_xlabel("minutes"); ax.set_ylabel("cumulative frames lost")
    ax.yaxis.grid(True); ax.set_axisbelow(True)
    ax.set_title("Frames lost over time (FSK protection channel: none)", pad=10)
    ax = fig.add_subplot(gs[0, 1]); ax.axis("off"); ax.set_title("Totals", pad=10)
    ax.text(0.02, 0.9, "link", color=palette.muted, fontsize=13.8, transform=ax.transAxes)
    ax.text(0.56, 0.9, "sent", color=palette.muted, fontsize=13.8, transform=ax.transAxes, ha="right")
    ax.text(0.70, 0.9, "lost", color=palette.muted, fontsize=13.8, transform=ax.transAxes, ha="right")
    ax.text(0.98, 0.9, "PER", color=palette.muted, fontsize=13.8, transform=ax.transAxes, ha="right")
    for i, (name, col, c, ls) in enumerate(series):
        sent, good, per = summ[name]
        y = 0.74 - i * 0.17
        ax.plot([0.02, 0.07], [y + 0.012] * 2, color=c, lw=3, ls=ls, transform=ax.transAxes)
        ax.text(0.10, y, name.replace("->", "→"), fontsize=13.5, transform=ax.transAxes)
        ax.text(0.56, y, f"{sent:,}".replace(",", " "), fontsize=13.5, transform=ax.transAxes, ha="right")
        ax.text(0.70, y, f"{sent - good}", fontsize=13.5, transform=ax.transAxes, ha="right", color=palette.accent if sent == good else palette.text)
        ax.text(0.99, y, f"{per} %", fontsize=13.5, transform=ax.transAxes, ha="right")
    ax.text(0.02, 0.02, "0 radio re-inits on either board", color=palette.muted, fontsize=13.8, transform=ax.transAxes)
    save(fig, themed_path(f"{OUT}/soak.png", theme))

# --------------------------------------------------------------------------------------------
# Measured times (HW-MEASURED, each board's microsecond counter), copied verbatim:
W_FSK = 36.000      # decision, sim/results/hw_demo_20261127_final.md:38 (case 2) and :7 (case 1)
W_SF6 = 76.000      # decision with the SF6 fallback window, hw_demo_20261127_final.md:102
LKO = 27.000        # relay command -> first LOCKOUT sent, hw_demo_20261127_final.md:41
ACK = 34.586        # relay command -> ACK received, hw_demo_20261127_final.md:40
BLK_RX = 22.478     # A receives B's BLOCK, ms after A's window start, sensed_demo_hw_20261201.md:39
BACKUP = 471.000    # A's backup trip when blocked and the fault persists, sensed_demo_hw_20261201.md:39

def timeline(theme="dark"):
    palette = THEMES[theme]
    fig = plt.figure(figsize=(12.8, 7.6))
    fig.text(0.03, 0.945, "How a fault is isolated: neighbour poles talk over a 50 kb/s FSK channel", fontsize=20.9, weight="semibold")
    fig.text(0.03, 0.905, "Measured on two Basys 3 boards, ms after fault detection. "
             "Sources: hw_demo_20261127_final.md, sensed_demo_hw_20261201.md", fontsize=13.8, color=palette.muted)
    panels = [fig.add_axes([0.12, 0.52, 0.85, 0.29]), fig.add_axes([0.12, 0.09, 0.85, 0.29])]
    titles = ["①  Fault between pole A and pole B  →  A trips, B is locked out",
              "②  Fault beyond pole B  →  B trips, A is blocked (backup only)"]
    for ax, title in zip(panels, titles):
        ax.set_xlim(-4, 92); ax.set_ylim(-0.75, 1.6)
        ax.set_yticks([1, 0], ["Pole A\n(upstream)", "Pole B\n(downstream)"], fontsize=15, color=palette.text)
        ax.tick_params(axis="y", length=0)
        ax.spines["left"].set_visible(False)
        ax.set_title(title, pad=10, fontsize=15.4)
        for y in (0, 1): ax.axhline(y, color=palette.border, lw=1.2, zorder=0)
        ax.set_xticks([0, 20, 40, 60, 80])
        ax.set_xlabel("ms after detection", fontsize=13.8)

    def window(ax, y, w=W_FSK):
        ax.add_patch(FancyBboxPatch((0, y - 0.13), w, 0.26, boxstyle="round,pad=0,rounding_size=0.6",
                                    facecolor=palette.cool, alpha=0.16, edgecolor=palette.cool, lw=1, zorder=1))
        ax.text(w / 2, y, f"listen window W = {w:.0f} ms", color=palette.muted, fontsize=12.5, ha="center", va="center", zorder=2)
    def dot(ax, x, y, color):
        ax.plot([x], [y], "o", ms=10, color=color, mec=palette.bg, mew=2, zorder=5)
    def lab(ax, x, y, text, ha="center", va="top", color=palette.text, weight="semibold"):
        ax.text(x, y, text, color=color, fontsize=13.5, ha=ha, va=va, weight=weight, zorder=6)
    def arrow(ax, x0, y0, x1, y1, color):
        ax.annotate("", xy=(x1, y1), xytext=(x0, y0), zorder=4,
                    arrowprops=dict(arrowstyle="-|>", color=color, lw=2, mutation_scale=16, shrinkA=6, shrinkB=6))

    # ① A detects, no BLOCK from B within W -> selective trip, LOCKOUT to B, ACK back
    ax = panels[0]
    window(ax, 1)
    dot(ax, 0, 1, palette.warm); lab(ax, 0, 0.78, "fault\ndetected")
    dot(ax, W_FSK, 1, palette.warm); lab(ax, W_FSK, 0.78, f"trip at {W_FSK:.3f}\n(no BLOCK heard)")
    t_l, t_a = W_FSK + LKO, W_FSK + ACK
    dot(ax, t_l, 1, palette.accent); dot(ax, t_a, 1, palette.accent)
    arrow(ax, t_l, 1, t_l + 2.2, 0, palette.accent); arrow(ax, t_a - 2.2, 0, t_a, 1, palette.accent)
    dot(ax, t_l + 2.2, 0, palette.accent)
    lab(ax, t_l - 0.8, 1.13, f"LOCKOUT sent\n+{LKO:.3f}", ha="right", va="bottom")
    lab(ax, t_a + 0.8, 1.13, f"ACK received\n+{ACK:.3f}", ha="left", va="bottom")
    lab(ax, t_l + 2.2, -0.2, "B opens and locks out", ha="center")
    lab(ax, 0, -0.55, "B sees no fault current (the fault is upstream of it).  LOCKOUT and ACK times are measured from the trip.",
        ha="left", color=palette.muted, weight="normal")

    # ② both detect, B sends BLOCK upstream, B trips, A is blocked; A trips only as backup
    ax = panels[1]
    window(ax, 1); window(ax, 0)
    dot(ax, 0, 1, palette.warm); dot(ax, 0, 0, palette.warm)
    lab(ax, -0.8, 1.17, "fault detected", va="bottom", ha="left")
    lab(ax, -0.8, -0.2, "fault detected", ha="left")
    arrow(ax, BLK_RX - 2.6, 0, BLK_RX, 1, palette.cool); dot(ax, BLK_RX, 1, palette.cool)
    lab(ax, BLK_RX, 1.17, f"BLOCK heard {BLK_RX:.3f}", va="bottom")
    dot(ax, W_FSK, 1, palette.cool); lab(ax, W_FSK + 1.2, 0.78, "blocked: stays closed", ha="left")
    dot(ax, W_FSK, 0, palette.warm); lab(ax, W_FSK + 1.2, -0.2, f"trip at {W_FSK:.3f}", ha="left")
    ax.text(91, 1.0, f"backup trip at {BACKUP:.0f} ms,\nonly if B fails to clear  →", color=palette.text, fontsize=13.5,
            ha="right", va="center", bbox=dict(boxstyle="round,pad=0.45", fc=palette.panel, ec=palette.border), zorder=6)
    lab(ax, 0, -0.55, f"With the SF6 fallback profile the window is {W_SF6:.0f} ms (decision {W_SF6:.3f} ms in 20/20 trials).",
        ha="left", color=palette.muted, weight="normal")
    save(fig, themed_path(f"{OUT}/protection_timeline.png", theme))

# --------------------------------------------------------------------------------------------
# Trials per hardware case: (label, passed, run, source file:line). Copied verbatim.
HW = [
 ("Injected faults: 2 boards, wired fault strobe", [
   ("Case 1  fault beyond B", 30, 30, "20/20 + 10/10", "hw_demo_20261127_final.md:7 (20) + hw_demo_20261130_relay.md:7 (10)"),
   ("Case 2  fault between A and B", 30, 30, "20/20 + 10/10", "hw_demo_20261127_final.md:38 (20) + hw_demo_20261130_relay.md:28 (10)"),
   ("Case 3  case 2 + every other frame dropped", 30, 30, "20/20 + 10/10", "hw_demo_20261127_final.md:70 (20) + hw_demo_20261130_relay.md:50 (10)"),
   ("Case 4  SF6 fallback window", 30, 30, "20/20 + 10/10", "hw_demo_20261127_final.md:102 (20) + hw_demo_20261130_relay.md:72 (10)"),
   ("Rearm after trip (relay + lamp)", 5, 5, "5/5", "hw_demo_20261130_relay.md:121"),
 ]),
 ("Sensed on 12 V AC: real currents through the CTs", [
   ("S1  overload (SOC), 5 Ω", 5, 5, "5/5", "sensed_demo_hw_20261201.md:37"),
   ("S2  short (IOC), 3.3 Ω", 5, 5, "5/5", "sensed_demo_hw_20261201.md:38"),
   ("S3  fault beyond B → backup", 2, 2, "2/2", "sensed_demo_hw_20261201.md:39"),
   ("S4  meter link loss", 2, 2, "2/2", "sensed_demo_hw_20261201.md:40"),
   ("1 Ω bolted short (≈10 A), fuse held", 5, 5, "5/5", "hw_theft_bolted_20261201.md:30"),
   ("CT-bypass theft, neutral CT", 2, 2, "2/2", "hw_theft_bolted_20261201.md:28"),
   ("CT-bypass theft, line CT", 2, 2, "2/2", "hw_theft_bolted_20261201.md:29"),
 ]),
]

def hwtests(theme="dark"):
    palette = THEMES[theme]
    rows = []
    for g, items in HW:
        rows.append(("H", g)); rows += [("R",) + it for it in items]
    n = len(rows); H_IN = 0.40 * n + 1.7
    fig = plt.figure(figsize=(12.8, H_IN))
    fig.text(0.03, 1 - 0.42 / H_IN, "Hardware tests: every trial passed", fontsize=20.9, weight="semibold")
    fig.text(0.03, 1 - 0.76 / H_IN, "One square per trial (board counters; lamp observed). "
             "Sources: sim/results/hw_demo_*, sensed_demo_hw_*, hw_theft_bolted_*", fontsize=13.8, color=palette.muted)
    ax = fig.add_axes([0.40, 0.04, 0.55, 1 - 1.15 / H_IN - 0.04])
    ax.set_xlim(-0.2, 34); ax.set_ylim(n - 0.5, -0.6); ax.axis("off")
    for i, r in enumerate(rows):
        if r[0] == "H":
            ax.annotate(r[1].upper(), xy=(0, i + 0.1), xytext=(0.03 * 12.8 * 72, 0), xycoords=("figure fraction", "data"),
                        textcoords="offset points", color=palette.muted, fontsize=13.1, weight="semibold", ha="left", va="center")
            continue
        _, label, ok, run, txt, src = r
        ax.annotate(label, xy=(0, i), xytext=(0.045 * 12.8 * 72, 0), xycoords=("figure fraction", "data"),
                    textcoords="offset points", color=palette.text, fontsize=15, ha="left", va="center")
        for k in range(run):
            ax.add_patch(FancyBboxPatch((k + 0.1, i - 0.28), 0.8, 0.56, boxstyle="round,pad=0,rounding_size=0.12",
                                        fc=palette.accent if k < ok else palette.warm, ec="none"))
        ax.text(run + 0.5, i, txt, color=palette.text, fontsize=14.4, va="center", ha="left")
    save(fig, themed_path(f"{OUT}/hw_tests.png", theme))

if __name__ == "__main__":
    commands = {"signoff": signoff, "soak": soak, "hwtests": hwtests, "timeline": timeline}
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--theme", choices=THEMES, default="dark")
    parser.add_argument("charts", nargs="*", metavar="CHART",
                        help="signoff, soak, hwtests or timeline (default: all README charts)")
    args = parser.parse_args()
    invalid = set(args.charts) - commands.keys()
    if invalid:
        parser.error(f"unknown charts: {', '.join(sorted(invalid))}")
    setup(args.theme)
    _mpl.rcParams.update({'xtick.labelsize': 15, 'ytick.labelsize': 15, 'axes.labelsize': 14.5, 'axes.titlesize': 17})
    selected = args.charts or [name for name in commands if name != "soak" or args.theme == "dark"]
    for name in selected:
        commands[name](args.theme)
