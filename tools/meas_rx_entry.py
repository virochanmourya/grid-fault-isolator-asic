#!/usr/bin/env python3
"""
meas_rx_entry.py - FSK RX-entry timing on hardware (bring-up bitstream, measurement mode on SW11).

With SW11 = 1 the controller polls RegOpMode / RegIrqFlags1 / RegImageCal every 20 us after each FSK
RX command and prints one M line per entry (sx127x_ctl meas_rec); the canary only logs (N lines) and
never resets the radio. Set SW11 = 1 on both boards (LD11 on), then:

    python3 tools/meas_rx_entry.py [n]      # n entries per case and board (default 110)

Per board (the other board idles in FSK): case 0 LoRa -> FSK switch (via Sleep), case 1 after
PacketSent (FSK test frames), case 2 FSK -> FSK re-request (via Standby, no Sleep). Case 3 (via Sleep
without a LongRangeMode change: reset / TX-timeout re-init / FIFO flush) is reported when it occurs.
Report: sim/results/hw_rx_entry_<stamp>.md (HW-MEASURED), raw lines in sim/results/hw_logs/.
"""
import os
import statistics as st
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import bringup as bu  # noqa: E402

NEVER = 0x3FFFF
CASES = {0: "LoRa->FSK switch (via Sleep)", 1: "after PacketSent (TX -> RX)",
         2: "via Standby (FSK re-request)", 3: "via Sleep, no LRM change (reset/re-init/flush)"}
FLAG = ["RX reached", "timeout", "ImageCalRunning seen", "regs at reset defaults",
        "regs not as written", "PllLock seen", "ModeReady seen", "RxReady seen"]


def parse_m(s):
    f = bu.fields(s)
    return {"flags": f[0] & 0xFF, "case": (f[0] >> 8) & 3, "br": f[0] >> 16,
            "pll": f[1], "mrdy": f[2], "rrdy": f[3], "img": f[4],
            "pa": f[5] & 0xFF, "irq": (f[5] >> 8) & 0xFF, "opm": f[5] >> 16}


def status(b):
    m = b.mark(); b.cmd("S"); b.wait(m, "V", 1, 2.0)
    f = bu.fields(b.since(m, "V")[-1])
    return {"prof": f[2], "meas": bool(f[3] & 2), "canary": f[5] >> 16, "rxerr": (f[5] >> 8) & 0xFF,
            "txerr": f[5] & 0xFF, "rearm": f[4] >> 16, "txsb": (f[4] >> 8) & 0xFF}


def switch(b, c, tmo=5.0):
    m = b.mark(); b.cmd(c)
    ok = b.wait(m, "P", 1, tmo)
    b.wait(m, "R", 66, 3.0)                    # the harness dumps after every switch
    return ok


def stats(v):
    v = [x for x in v if x != NEVER]
    if not v:
        return "never"
    return f"{min(v)} / {int(st.median(v))} / {max(v)} (n {len(v)})"


def main():
    n = int(sys.argv[1]) if len(sys.argv) > 1 else 110
    boards = bu.open_boards()
    if set(boards) != {"A", "B"}:
        boards = bu.open_boards()
    print("boards:", {k: b.port for k, b in boards.items()})
    if set(boards) != {"A", "B"}:
        sys.exit("need boards A and B")
    s0 = {k: status(b) for k, b in boards.items()}
    if not all(s["meas"] for s in s0.values()):
        sys.exit(f"SW11 (measurement mode) must be 1 on both boards: {s0}")
    for b in boards.values():
        if status(b)["prof"] != 1:
            switch(b, "1")
    r = bu.Report()
    r.h("FSK RX-entry timing (measurement mode, SW11 = 1, canary logs only)")
    r.p("Times in us after the RX command write, from SPI polling every 20 us (resolution one poll, "
        "about 20 us). PllLock / ModeReady / RxReady = first poll that saw the flag in RegIrqFlags1; "
        "done when RxReady and ModeReady are set and RegOpMode = 0x0D, timeout 200 ms. After each "
        "entry RegPaConfig / RegBitrateMsb are read: 0x4F / 0x1A = reset defaults without NRESET.\n")
    r.p("- status before: " + "; ".join(f"{k}: {v}" for k, v in sorted(s0.items())))
    allm = {}
    for k in ("A", "B"):
        b = boards[k]
        other = boards["B" if k == "A" else "A"]
        mk, mo = b.mark(), other.mark()
        t0 = time.time()
        for _ in range(n):                                   # case 0 (and LoRa entries, not measured)
            switch(b, "0"); switch(b, "1")
        b.cmd("R"); time.sleep(0.2)
        mt = b.mark(); b.cmd("T")                            # case 1: 200 FSK frames
        b.wait(mt, "E", 1, 200 * 0.25 + 20)
        for _ in range(n):                                   # case 2
            switch(b, "1")
        time.sleep(0.5)
        ms = [parse_m(x) for x in b.since(mk, "M")]
        allm[k] = ms
        nl = b.since(mk, "N")
        kl = b.since(mk, "K")
        tl = [bu.fields(x) for x in b.since(mt, "T")]
        el = b.since(mt, "E")
        r.h(f"Board {k} ({b.port}), {time.time() - t0:.0f} s")
        r.p("| case | entries | RX reached | timeouts | PllLock us min/typ/max | ModeReady us min/typ/max "
            "| RxReady us min/typ/max | ImageCalRunning seen (last seen, us max) | regs reset-default / not as written |")
        r.p("|---|---|---|---|---|---|---|---|---|")
        for c in (0, 1, 2, 3):
            e = [m for m in ms if m["case"] == c]
            if not e:
                continue
            img = [m for m in e if m["flags"] & 4]
            r.p(f"| {c} {CASES[c]} | {len(e)} | {sum(1 for m in e if m['flags'] & 1)} | "
                f"{sum(1 for m in e if m['flags'] & 2)} | {stats([m['pll'] for m in e])} | "
                f"{stats([m['mrdy'] for m in e])} | {stats([m['rrdy'] for m in e])} | "
                f"{len(img)} ({max((m['img'] for m in img), default='-')}) | "
                f"{sum(1 for m in e if m['flags'] & 8)} / {sum(1 for m in e if m['flags'] & 16)} |")
        to = [m for m in ms if m["flags"] & 2]
        if to:
            seen = {}
            for m in to:
                key = (m["opm"], m["irq"])
                seen[key] = seen.get(key, 0) + 1
            r.p("- state at timeout (RegOpMode, IrqFlags1: count): " +
                ", ".join(f"{o:02X},{i:02X}: {c}" for (o, i), c in sorted(seen.items())))
        bad = [m for m in ms if m["flags"] & 24]
        if bad:
            r.p("- register loss/mismatch entries (PaConfig, BitrateMsb): " +
                ", ".join(f"case {m['case']}: {m['pa']:02X},{m['br']:02X}" for m in bad[:20]))
        r.p(f"- canary mismatches logged (N lines, no reset): {len(nl)}"
            + (f"; first {nl[:5]}" if nl else ""))
        r.p(f"- canary re-inits (K lines, NRESET): {len(kl)} (expected 0 in measurement mode)")
        if tl:
            err = sum(1 for t in tl if t[1])
            us = [t[4] for t in tl if not t[1]]
            r.p(f"- case 1 TX: {len(tl)} frames, {err} without PacketSent"
                + (f", TX cmd -> DIO0 {min(us) / 1000:.3f} / {st.median(us) / 1000:.3f} / "
                   f"{max(us) / 1000:.3f} ms" if us else "") + f"; E line: {el[-1] if el else 'none'}")
        rx = other.since(mo, "X")
        r.p(f"- partner {other.node} received {sum(1 for x in rx if bu.fields(x)[3] == 1)} good / "
            f"{sum(1 for x in rx if bu.fields(x)[3] != 1)} bad frames during this board's run")
    s1 = {k: status(b) for k, b in boards.items()}
    r.p("\n- status after: " + "; ".join(f"{k}: {v}" for k, v in sorted(s1.items())))
    path = os.path.join(bu.RES, f"hw_rx_entry_{bu.STAMP}.md")
    os.makedirs(os.path.join(bu.RES, "hw_logs"), exist_ok=True)
    with open(path, "w") as fh:
        fh.write(f"# FSK RX-entry timing, two Basys 3 + Ra-02 ({time.strftime('%Y-%m-%d %H:%M')})\n\n")
        fh.write("All numbers HW-MEASURED (bring-up bitstream with measurement mode, tools/meas_rx_entry.py).\n")
        fh.write("\n".join(r.out) + "\n")
    for k, b in boards.items():
        with open(os.path.join(bu.RES, "hw_logs", f"{bu.STAMP}_meas_{k}.log"), "w") as fh:
            for t, s in b.lines:
                fh.write(f"{t:.3f} {s}\n")
        b.stop = True
    print(f"\nreport: {path}")


if __name__ == "__main__":
    main()
