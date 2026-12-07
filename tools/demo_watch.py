#!/usr/bin/env python3
"""demo_watch.py - passive event printer for the two-board demo (bitstream fpga/demo), for the sensed-fault demo.

Listens to both boards' USB-UARTs and prints every event line as it arrives, decoded, with the board's own
microsecond timestamp and times relative to the event that started it. It never injects a fault and never rearms:
the only byte it sends is 'S' (status request) once per board at the start, to identify the boards and print
their switch settings. Rearm with BTNU on the boards.

What the demo build sends (fpga/demo/basys3_lora_node.sv), and therefore all this script can show:
  V radio_ok prof pole cfg W_us     status: pole id, SW12..SW5, radio ok, radio profile, window W
  F t                               window start (rising edge of the over-current level: the board's own metering
                                    core IOC/SOC request, or the JC2 strobe when SEES_FAULT = 1; the line does not
                                    say which)
  D t dec_us cause blk_seen W_us    decision at W (or backup trip): dec_us is measured from the window start
  S t state relay                   protection state change (prot_fsm) and the RELAY COMMAND of prot_fsm
  B / b t                           BLOCK sent / received
  L t attempt / l t                 LOCKOUT sent / received
  A t ack_us status attempts        ACK received for our LOCKOUT (ack_us from the relay command)
NOT sent by this build (no RTL change was made to add them): the Teensy link state (frames on JA3), the metering
core's own relay state (trip_fsm: UV / OV / MM / LINK trips, the 1 s start delay after a rearm), which detector
fired (IOC or SOC) and the fault inception time. Board A's relay output is relay command AND core relay: if the
lamp is OFF while the last S line says "relay command CLOSED", the core opened the relay (or is still in its 1 s
start delay). The detection delay (inception -> window start) cannot be measured with this script.

    python3 tools/demo_watch.py [log stem]     # Ctrl-C to stop; prints a per-board summary
Raw lines (host time, line) go to sim/results/hw_logs/watch_<stem>_<A|B>.log (default stem: date_time).
"""
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import demo as dm  # noqa: E402
from bringup import fields, RES  # noqa: E402

STATE = dm.STATE
CAUSE = {0: "SEL (selective)", 1: "BACKUP", 2: "CMD", 3: "TEST", 4: "LKO_RX", 5: "SOTF"}
ACK = {0: "OK", 1: "OK_DUP", 11: "LKO_UNVERIFIED"}
PROF = {0: "LoRa SF7", 1: "FSK 50 kb/s", 2: "LoRa SF6"}
WRAP = 1 << 24                                   # 24-bit microsecond counters


def dt_ms(t_now, t_ref):
    return ((t_now - t_ref) % WRAP) / 1000.0


def main():
    stem = sys.argv[1] if len(sys.argv) > 1 else time.strftime("%Y%m%d_%H%M%S")
    bs = dm.open_boards()
    if not bs:
        print("no demo board answers 'S' on /dev/ttyUSB* (demo bitstream loaded? USB plugged in after login?)")
        return 1
    print(f"boards: {', '.join(f'{n} = {b.port}' for n, b in sorted(bs.items()))}")
    for n, b in sorted(bs.items()):
        f = fields(b.since(0, "V")[-1])
        c = f[3]
        print(f"  {n}: pole {f[2]}, radio_ok {f[0]}, profile {PROF.get(f[1], f[1])}, W {f[4] / 1000:.0f} ms, "
              f"SW12 {c >> 7 & 1} SW11 {c >> 6 & 1} SW10 {c >> 5 & 1} SW9 {c >> 4 & 1} SW8 {c >> 3 & 1} "
              f"SW7:5 {c & 7:03b} (SW13 NO_ADC and SW4 are not in the status line: check them by eye)")
    print("NOT shown (not sent by this build): Teensy link, the core's relay state, IOC vs SOC, fault inception.")
    print("Lamp OFF while the last S line says 'relay command CLOSED' = the metering core holds the relay open.")
    print("listening (Ctrl-C to stop) ...")
    os.makedirs(os.path.join(RES, "hw_logs"), exist_ok=True)
    logs = {n: open(os.path.join(RES, "hw_logs", f"watch_{stem}_{n}.log"), "w") for n in bs}
    pos = {n: b.mark() for n, b in bs.items()}
    ref = {n: {"F": None, "cmd": None} for n in bs}
    count = {n: {} for n in bs}
    t_start = time.time()
    try:
        while True:
            for n, b in sorted(bs.items()):
                with b.lock:
                    new = b.lines[pos[n]:]
                pos[n] += len(new)
                for t_host, s in new:
                    logs[n].write(f"{t_host:.3f} {s}\n")
                    logs[n].flush()
                    tag = s[0]
                    count[n][tag] = count[n].get(tag, 0) + 1
                    try:
                        f = fields(s)
                    except ValueError:
                        print(f"{t_host - t_start:9.3f} {n}  ?? {s}")
                        continue
                    r = ref[n]
                    if tag == "F":
                        r["F"] = f[0]
                        txt = "WINDOW START (over-current level rose: core IOC/SOC, or JC2 strobe if SW9 = 1)"
                    elif tag == "D":
                        since = f" ({dt_ms(f[0], r['F']):.3f} ms after F)" if r["F"] is not None else ""
                        txt = (f"DECISION {f[1] / 1000:.3f} ms from window start{since}, cause {CAUSE.get(f[2], f[2])}, "
                               f"BLOCK seen {f[3]}, W {f[4] / 1000:.0f} ms (next S line: ARMED = fault gone, "
                               f"BLOCKED = blocked, OPENING = trip)")
                    elif tag == "S":
                        st, rc = f[1], f[2]
                        if st == 3:
                            r["cmd"] = f[0]
                        txt = f"state {STATE.get(st, st)}, relay command {'CLOSED' if rc else 'OPEN'}"
                    elif tag == "B":
                        txt = "BLOCK sent (to the upstream pole)"
                    elif tag == "b":
                        txt = "BLOCK received (from the downstream pole)"
                    elif tag == "L":
                        since = f", {dt_ms(f[0], r['cmd']):.3f} ms after the relay command" if r["cmd"] is not None else ""
                        txt = f"LOCKOUT sent, attempt {f[1]}{since}"
                    elif tag == "l":
                        txt = "LOCKOUT received (from the upstream pole)"
                    elif tag == "A":
                        txt = (f"ACK received {f[1] / 1000:.3f} ms after the relay command, status "
                               f"{ACK.get(f[2], f[2])}, attempts {f[3]}")
                    elif tag == "V":
                        txt = (f"status: pole {f[2]}, radio_ok {f[0]}, profile {PROF.get(f[1], f[1])}, "
                               f"W {f[4] / 1000:.0f} ms, SW12..SW5 {f[3]:08b}")
                    else:
                        txt = s
                    tb = f"t {f[0]:>8} us" if tag != "V" else " " * 13
                    print(f"{t_host - t_start:9.3f} {n}  {tb}  {txt}", flush=True)
            time.sleep(0.02)
    except KeyboardInterrupt:
        pass
    finally:
        for b in bs.values():
            b.stop = True
        for fh in logs.values():
            fh.close()
    print("\nsummary (lines per tag):")
    for n in sorted(count):
        print(f"  {n}: " + ", ".join(f"{k} {v}" for k, v in sorted(count[n].items())))
    print(f"raw logs: {os.path.join(RES, 'hw_logs', f'watch_{stem}_<A|B>.log')}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
