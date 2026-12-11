#!/usr/bin/env python3
"""
demo.py - two-board protection demo over the Basys 3 USB-UARTs (bitstream fpga/demo).

Board A = pole 1 (SW7:4 = 0001), board B = pole 2 (SW7:4 = 0010). Both run the same RTL; board A
(PCB on JA, Ra-02 linked to JB) gets fpga/demo program.tcl -tclargs A <serial>, board B -tclargs B <serial>
(docs/BOARD_A_PINMAP.md). A's JC1 (fault strobe out) is wired to JC2 on both boards (common GND).
The script triggers the fault with 'F' on board A, rearms both boards with 'U' after each trial
and reads the event lines of both boards. These cases drive the relays: run them only with the
relay side of the PCB in a safe state. JC1 also follows board A's own core over-current, so a
real fault on A's PCB (SW13 NO_ADC = 0 on A) reaches B the same way.

    python3 tools/demo.py [trials]          # all cases, default 20 trials each

Cases (the script asks you to set the switches before each one):
  1 fault beyond B : A and B SEES_FAULT (SW9) = 1, B EOL (SW10) = 1 -> B trips at W, A blocked
  2 fault A-B      : A SEES_FAULT = 1, B SEES_FAULT = 0, B EOL = 1 -> A trips, LOCKOUT, B locked
  3 case 2 + loss  : as 2 with B LOSS (SW8) = 1 -> first LOCKOUT dropped, retry ACKed
  4 case 1, SF6    : as 1 with FPROF (SW12) = 1 on both (SF6 window, SF7 messages); press BTND
                     on both after changing FPROF (it is read at reset)
Results: sim/results/hw_demo_<stamp>.md (HW-MEASURED, board-local timers), raw logs in
sim/results/hw_logs/.
"""
import glob
import os
import statistics as st
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from bringup import Board, fields, RES  # noqa: E402

STAMP = time.strftime("%Y%m%d_%H%M")
STATE = {0: "BOOT_OPEN", 1: "ARMED", 2: "FAULT_WIN", 3: "OPENING", 4: "LKO_PEND", 5: "BLOCKED", 6: "LOCKED"}
CASES = [
    ("fault beyond B (B end of line)", "A: SW9=1 SW10=0 SW8=0 SW12=0 | B: SW9=1 SW10=1 SW8=0 SW12=0", "B"),
    ("fault between A and B", "A: SW9=1 SW10=0 SW8=0 | B: SW9=0 SW10=1 SW8=0", "A"),
    ("fault between A and B, B drops every other frame", "as case 2, B: SW8=1", "A"),
    ("fault beyond B, SF6 window / SF7 messages", "as case 1, SW12=1 on both, then BTND on both", "B"),
]


def open_boards():
    boards = {}
    for p in sorted(glob.glob("/dev/ttyUSB*")):
        try:
            b = Board(p)
        except Exception:
            continue
        m = b.mark()
        b.cmd("S")
        if b.wait(m, "V", 1, 1.0):
            f = fields(b.since(m, "V")[-1])
            b.node = {1: "A", 2: "B"}.get(f[2], str(f[2]))
            boards[b.node] = b
        else:
            b.stop = True
    return boards


def trial(boards):
    marks = {n: b.mark() for n, b in boards.items()}
    boards["A"].cmd("F")
    time.sleep(1.2)                                        # window + LOCKOUT/ACK + retries
    out = {}
    for n, b in boards.items():
        ls = b.since(marks[n])
        out[n] = {"D": [fields(s) for s in ls if s[0] == "D"],
                  "A": [fields(s) for s in ls if s[0] == "A"],
                  "L": [fields(s) for s in ls if s[0] == "L"],
                  "l": [fields(s) for s in ls if s[0] == "l"],
                  "S": [fields(s) for s in ls if s[0] == "S"]}
    for b in boards.values():
        b.cmd("U")
    time.sleep(0.3)
    return out


def summarise(name, trip, res, out):
    other = "A" if trip == "B" else "B"
    dec = [r[trip]["D"][0][1] for r in res if r[trip]["D"] and r[trip]["D"][0][2] == 0]
    blk_other = sum(1 for r in res if r[other]["D"] and r[other]["D"][0][3] == 1)
    opened = {n: sum(1 for r in res if any(s[2] == 0 and s[1] in (3, 6) for s in r[n]["S"]) or r[n]["l"])
              for n in ("A", "B")}
    acks = [r[trip]["A"][0] for r in res if r[trip]["A"]]
    out.append(f"\n## {name} ({len(res)} trials)\n")
    out.append(f"- tripping pole {trip}: selective decisions {len(dec)}/{len(res)}"
               + (f", decision time mean {st.mean(dec) / 1000:.3f} ms (min {min(dec) / 1000:.3f}, "
                  f"max {max(dec) / 1000:.3f}), W = {res[0][trip]['D'][0][4] / 1000:.0f} ms" if dec else ""))
    out.append(f"- relay opened in a trial: A {opened['A']}/{len(res)}, B {opened['B']}/{len(res)}")
    if trip == "B":
        out.append(f"- pole A blocked by B's BLOCK (decision with BLOCK seen): {blk_other}/{len(res)}")
    if acks:
        us = [a[1] for a in acks]
        out.append(f"- LOCKOUT ACKed: {len(acks)}/{len(res)}, relay command -> ACK mean {st.mean(us) / 1000:.3f} ms "
                   f"(min {min(us) / 1000:.3f}, max {max(us) / 1000:.3f}), attempts "
                   f"{sorted(set(a[3] for a in acks))}, ACK status {sorted(set(a[2] for a in acks))} "
                   "(11 = LKO_UNVERIFIED)")
    print("\n".join(out[-4:]))


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 20
    boards = open_boards()
    if set(boards) != {"A", "B"}:
        print("need board A (pole 1) and board B (pole 2):", {k: v.port for k, v in boards.items()})
        sys.exit(1)
    out = [f"# Two-board protection demo ({time.strftime('%Y-%m-%d %H:%M')})\n",
           "All numbers are HW-MEASURED with each board's own microsecond counter (fpga/demo, read over "
           "the USB-UART by tools/demo.py). Detection = rising edge of the shared fault strobe (wired, "
           "so the detection skew between the boards is a few ns, not the field skew)."]
    for name, setup, trip in CASES:
        input(f"\n== {name}\n   set: {setup}\n   press Enter when ready (Ctrl-C to stop) ")
        for b in boards.values():
            b.cmd("U")
        time.sleep(0.5)
        res = [trial(boards) for _ in range(n)]
        summarise(name, trip, res, out)
    os.makedirs(os.path.join(RES, "hw_logs"), exist_ok=True)
    path = os.path.join(RES, f"hw_demo_{STAMP}.md")
    with open(path, "w") as fh:
        fh.write("\n".join(out) + "\n")
    for k, b in boards.items():
        with open(os.path.join(RES, "hw_logs", f"demo_{STAMP}_{k}.log"), "w") as fh:
            fh.writelines(f"{t:.3f} {s}\n" for t, s in b.lines)
    print(f"\nreport: {path}")


if __name__ == "__main__":
    main()
