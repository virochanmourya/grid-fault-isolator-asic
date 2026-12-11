#!/usr/bin/env python3
"""
bringup.py - two-board radio bring-up over the Basys 3 USB-UARTs (no ESP32, FPGA only).

Both boards run fpga/bringup (basys3_radio_bringup), same RTL. Board A (the PCB on Pmod JA; its Ra-02
docked on the PCB, linked to JB by jumper leads) gets the _A bitstream, board B (Ra-02 on JA) the _B one (docs/BOARD_A_PINMAP.md):

    vivado -mode batch -nojournal -nolog -source fpga/bringup/program.tcl -tclargs list
    vivado -mode batch -nojournal -nolog -source fpga/bringup/program.tcl -tclargs A <serial of A>
    vivado -mode batch -nojournal -nolog -source fpga/bringup/program.tcl -tclargs B <serial of B>

Set SW15 = 0 on board A and SW15 = 1 on board B, SW1:0 = 00 and SW3:2 = 00 on both, then:

    python3 tools/bringup.py all            # full sequence, report in sim/results/
    python3 tools/bringup.py status|dump|switch
    python3 tools/bringup.py rssi  sf7|fsk  A|B     # B|A listens, A|B transmits continuously
    python3 tools/bringup.py test  sf7|fsk  A|B     # 200 frames from A|B

Sequence of 'all' (order chosen so each step isolates one thing):
  1. status: RegVersion on both boards (expect 0x12)
  2. register read-back of both boards in SF7, compared register by register
  3. TX check + RSSI check in SF7: one board transmits continuously, the other reads the live
     RSSI (RegRssiValue) before and during the transmission, both directions
  4. 200 SF7 frames A->B and B->A (T lines: TxDone/IrqFlags/OpMode, X lines: decode)
  5. SF7 <-> FSK switch timing on hardware (10 switches per board)
  6. read-back in FSK, RSSI check and 200 FSK frames each way
Every number goes to sim/results/hw_bringup_<stamp>.md (HW-MEASURED), raw lines to
sim/results/hw_logs/.
"""
import glob
import os
import statistics as st
import sys
import threading
import time

import serial

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RES = os.path.join(ROOT, "sim", "results")
STAMP = time.strftime("%Y%m%d_%H%M")
PROF = {"sf7": "0", "fsk": "1", "sf6": "2"}
PNAME = {0: "LoRa SF7", 1: "FSK 50 kb/s", 2: "LoRa SF6"}
N_TEST = 200


class Board:
    def __init__(self, port):
        self.port = port
        self.ser = serial.Serial(port, 115200, timeout=0.1)
        self.lines = []                     # (t, text)
        self.lock = threading.Lock()
        self.node = None
        self.meas = False
        self.stop = False
        self.th = threading.Thread(target=self._rx, daemon=True)
        self.th.start()

    def _rx(self):
        buf = b""
        while not self.stop:
            buf += self.ser.read(256)
            while b"\n" in buf:
                ln, buf = buf.split(b"\n", 1)
                s = ln.decode("ascii", "replace").strip()
                if s:
                    with self.lock:
                        self.lines.append((time.time(), s))

    def cmd(self, c):
        self.ser.write(c.encode())
        self.ser.flush()

    def mark(self):
        with self.lock:
            return len(self.lines)

    def since(self, m, tag=None):
        with self.lock:
            ls = [s for _, s in self.lines[m:]]
        return [s for s in ls if tag is None or s[0] == tag]

    def wait(self, m, tag, n=1, tmo=10.0):
        t0 = time.time()
        while time.time() - t0 < tmo:
            if len(self.since(m, tag)) >= n:
                return True
            time.sleep(0.05)
        return False


def fields(s):
    return [int(x, 16) for x in s.split()[1:]]


def lora_dbm(v):
    return -164 + v                         # SX1278 LF port (433 MHz band), RegRssiValue / PktRssiValue


def fsk_dbm(v):
    return -v / 2.0                         # FSK RegRssiValue


def open_boards():
    ports = sorted(glob.glob("/dev/ttyUSB*"))
    boards = {}
    for p in ports:
        try:
            b = Board(p)
        except serial.SerialException:
            continue
        m = b.mark()
        b.cmd("S")
        if b.wait(m, "V", 1, 1.0):
            f = fields(b.since(m, "V")[-1])
            b.node = "B" if f[3] & 1 else "A"       # bit 1 = measurement mode (SW11)
            b.meas = bool(f[3] & 2)
            boards[b.node] = b
        else:
            b.stop = True
            b.ser.close()
    return boards


class Report:
    def __init__(self):
        self.out = []

    def h(self, s):
        self.out.append(f"\n## {s}\n")
        print(f"\n== {s}")

    def p(self, s):
        self.out.append(s)
        print(s)

    def save(self, boards):
        os.makedirs(os.path.join(RES, "hw_logs"), exist_ok=True)
        path = os.path.join(RES, f"hw_bringup_{STAMP}.md")
        with open(path, "w") as fh:
            fh.write(f"# Radio bring-up, two Basys 3 + Ra-02 ({time.strftime('%Y-%m-%d %H:%M')})\n\n")
            fh.write("All numbers in this file are HW-MEASURED (bitstream fpga/bringup, read over the "
                     "USB-UART by tools/bringup.py). RSSI in dBm uses the SX1278 LF-port formulas "
                     "(LoRa: -164 + value; FSK: -value/2).\n")
            fh.write("\n".join(self.out) + "\n")
        for n, b in boards.items():
            with open(os.path.join(RES, "hw_logs", f"{STAMP}_{n}.log"), "w") as fh:
                for t, s in b.lines:
                    fh.write(f"{t:.3f} {s}\n")
        print(f"\nreport: {path}")


def set_prof(boards, prof):
    for b in boards.values():
        m = b.mark()
        b.cmd(PROF[prof])
        b.wait(m, "P", 1, 5.0)
        b.wait(m, "R", 66, 5.0)


def do_status(r, boards):
    r.h("RegVersion and status (V lines)")
    for n in sorted(boards):
        b = boards[n]
        m = b.mark()
        b.cmd("S")
        b.wait(m, "V", 1, 2.0)
        f = fields(b.since(m, "V")[-1])
        r.p(f"- board {n} ({b.port}): RegVersion 0x{f[0]:02X} ({'OK' if f[0] == 0x12 else 'WRONG'}), "
            f"init_ok {f[1]}, profile {PNAME.get(f[2], f[2])}, channel {f[4] & 3}, RX re-sends {f[4] >> 16}, FSK TX Standby re-writes {(f[4] >> 8) & 0xFF}, "
            f"canary re-inits {f[5] >> 16}, LoRa RX errors {(f[5] >> 8) & 0xFF}, TX errors {f[5] & 0xFF}")


def do_dump(r, boards, label):
    r.h(f"Register read-back after init/switch ({label}), 0x01-0x42")
    regs = {}
    for n, b in boards.items():
        m = b.mark()
        b.cmd("D")
        b.wait(m, "R", 66, 5.0)
        regs[n] = {f[0]: f[1] for f in map(fields, b.since(m, "R")[-66:])}
    diff = [a for a in range(1, 0x43) if regs.get("A", {}).get(a) != regs.get("B", {}).get(a)]
    r.p("| reg | A | B |\n|---|---|---|")
    for a in range(1, 0x43):
        va, vb = regs.get("A", {}).get(a), regs.get("B", {}).get(a)
        mark = " **differs**" if a in diff else ""
        r.p(f"| 0x{a:02X} | {'' if va is None else f'{va:02X}'} | {'' if vb is None else f'{vb:02X}'}{mark} |")
    r.p(f"\nDifferences between the boards: {len(diff)} "
        f"({', '.join(f'0x{a:02X}' for a in diff) if diff else 'none'}). Live registers such as RSSI, "
        "IRQ flags and FIFO pointers can differ legitimately.")


def do_rssi(r, boards, prof, tx):
    rx = "B" if tx == "A" else "A"
    conv = fsk_dbm if prof == "fsk" else lora_dbm
    r.h(f"TX radiates / RX hears: live RSSI on {rx} while {tx} transmits continuously ({PNAME[int(PROF[prof])]})")
    b_rx, b_tx = boards[rx], boards[tx]
    m = b_rx.mark()
    b_rx.cmd("M")
    b_rx.wait(m, "Q", 2, 6.0)
    base = [fields(s) for s in b_rx.since(m, "Q")]
    mt = b_tx.mark()
    m2 = b_rx.mark()
    b_tx.cmd("C")
    b_rx.wait(m2, "Q", 3, 8.0)
    b_tx.cmd("C")
    b_tx.wait(mt, "E", 1, 3.0)
    on = [fields(s) for s in b_rx.since(m2, "Q")][1:]
    b_rx.cmd("M")
    e = fields(b_tx.since(mt, "E")[-1]) if b_tx.since(mt, "E") else None
    if base and on:
        ba = st.mean(q[2] for q in base)
        oa = st.mean(q[2] for q in on)
        r.p(f"- idle: avg {conv(ba):.1f} dBm (raw {ba:.0f}), max {conv(max(q[1] for q in base)):.1f} dBm")
        r.p(f"- {tx} transmitting: avg {conv(oa):.1f} dBm (raw {oa:.0f}), "
            f"min {conv(min(q[0] for q in on)):.1f}, max {conv(max(q[1] for q in on)):.1f} dBm")
        r.p(f"- rise: {conv(oa) - conv(ba):+.1f} dB "
            f"({'TX is radiating on the receiver channel' if conv(oa) - conv(ba) > 10 else 'NO clear rise'})")
    else:
        r.p("- no RSSI samples received")
    if e:
        r.p(f"- {tx} continuous TX: {e[0]} frames done, {e[1]} TX errors (no TxDone within 250 ms)")


def do_test(r, boards, prof, tx):
    rx = "B" if tx == "A" else "A"
    r.h(f"{N_TEST} frames {tx} -> {rx}, {PNAME[int(PROF[prof])]}")
    for b in boards.values():
        b.cmd("R")
    time.sleep(0.2)
    mt, mr = boards[tx].mark(), boards[rx].mark()
    boards[tx].cmd("T")
    per = {"sf7": 0.1, "fsk": 0.02, "sf6": 0.04}[prof]
    ok = boards[tx].wait(mt, "E", 1, N_TEST * per * 3 + 10)
    time.sleep(0.5)
    tl = [fields(s) for s in boards[tx].since(mt, "T")]
    xl = [fields(s) for s in boards[rx].since(mr, "X")]
    good = {x[0] for x in xl if x[3] == 1}
    bad = [x for x in xl if x[3] != 1]
    tx_err = sum(1 for t in tl if t[1])
    irq_ok = sum(1 for t in tl if not t[1] and (t[2] & 0x08))
    opm_exp = 0x0B if prof == "fsk" else 0x89
    opm_ok = sum(1 for t in tl if not t[1] and t[3] == opm_exp)
    us = [t[4] for t in tl if not t[1]]
    conv = fsk_dbm if prof == "fsk" else lora_dbm
    r.p(f"- test finished: {'yes' if ok else 'NO (timeout)'}")
    r.p(f"- TX ({tx}): {len(tl)} frames, {tx_err} without TxDone/PacketSent; IrqFlags bit 3 set in "
        f"{irq_ok}/{len(tl) - tx_err}; RegOpMode = 0x{opm_exp:02X} in {opm_ok}/{len(tl) - tx_err}")
    if us:
        r.p(f"- TX command -> DIO0: mean {st.mean(us) / 1000:.3f} ms, min {min(us) / 1000:.3f}, "
            f"max {max(us) / 1000:.3f} ms (start-up + time on air)")
    r.p(f"- RX ({rx}): {len(good)} distinct frames received with a correct payload, {len(bad)} with a bad "
        f"payload, lost {N_TEST - len(good)} of {N_TEST} ({100.0 * (N_TEST - len(good)) / N_TEST:.1f} %)")
    if xl:
        rs = [x[1] for x in xl if x[3] == 1]
        if rs:
            r.p(f"- packet RSSI on {rx}: mean {conv(st.mean(rs)):.1f} dBm "
                f"(min {conv(min(rs)):.1f}, max {conv(max(rs)):.1f})")
    if boards[rx].since(mr, "E"):
        pass


def do_switch(r, boards):
    r.h("Profile switch on hardware: prof_go -> radio ready again (P lines)")
    for n in sorted(boards):
        b = boards[n]
        t = {"sf7->fsk": [], "fsk->sf7": []}
        for _ in range(10):
            for to, key in (("1", "sf7->fsk"), ("0", "fsk->sf7")):
                m = b.mark()
                b.cmd(to)
                if b.wait(m, "P", 1, 3.0):
                    t[key].append(fields(b.since(m, "P")[0])[1])
                b.wait(m, "R", 66, 3.0)
        for k, v in t.items():
            if v:
                r.p(f"- board {n} {k}: {len(v)} switches, mean {st.mean(v):.0f} us, min {min(v)}, max {max(v)} us")


def main():
    what = sys.argv[1] if len(sys.argv) > 1 else "all"
    boards = open_boards()
    print("boards:", {n: b.port for n, b in boards.items()})
    if set(boards) != {"A", "B"}:
        print("need board A (SW15 = 0) and board B (SW15 = 1) on the USB-UARTs")
        sys.exit(1)
    r = Report()
    try:
        if what == "status":
            do_status(r, boards)
        elif what == "dump":
            do_dump(r, boards, "current profile")
        elif what == "switch":
            do_switch(r, boards)
        elif what in ("rssi", "test"):
            prof, tx = sys.argv[2], sys.argv[3]
            set_prof(boards, prof)
            (do_rssi if what == "rssi" else do_test)(r, boards, prof, tx)
        else:
            do_status(r, boards)
            set_prof(boards, "sf7")
            do_dump(r, boards, "LoRa SF7")
            for tx in ("A", "B"):
                do_rssi(r, boards, "sf7", tx)
            for tx in ("A", "B"):
                do_test(r, boards, "sf7", tx)
            do_switch(r, boards)
            set_prof(boards, "fsk")
            do_dump(r, boards, "FSK")
            for tx in ("A", "B"):
                do_rssi(r, boards, "fsk", tx)
            for tx in ("A", "B"):
                do_test(r, boards, "fsk", tx)
            do_status(r, boards)
    finally:
        r.save(boards)
        for b in boards.values():
            b.stop = True


if __name__ == "__main__":
    main()
