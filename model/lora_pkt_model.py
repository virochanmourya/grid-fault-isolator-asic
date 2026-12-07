#!/usr/bin/env python3
"""
lora_pkt_model.py - golden model for the LT-grid LoRa node packet format, spec v0.3
(LoRa_Node copy of the v0.2 model; v0.2 frames are unchanged, v0.3 adds the section marked v0.3)

  * bit-exact packers for every message type (FIFO bytes; the SX127x adds the PHY
    header and the 16-bit payload CRC)
  * Semtech LoRa time-on-air for both radio profiles
  * TDMA window derivation
  * the 16-byte non-volatile protection record (pack/unpack, CRC-8/0x07, ping-pong)
  * a small channel-access engine (priority IFS + CAD) that computes the spec's
    timelines (a)..(e)
  * power budgets: holdup capacitor, Li-ion, supercap

Run:  python3 -I lora_pkt_model.py             (everything)
      python3 -I lora_pkt_model.py --vectors   (also writes pkt_vectors.hex)
"""
import math
import sys

# ----------------------------------------------------------------------------
# Radio profiles and time on air
# ----------------------------------------------------------------------------
PROFILES = {
    "P-NORM":  dict(sf=7, bw=125e3, cr=1, ih=0, crc=1, npre=8, de=0),
    "P-FAULT": dict(sf=6, bw=125e3, cr=1, ih=1, crc=1, npre=6, de=0),
    "SF7-EXPL-BLOCK": dict(sf=7, bw=125e3, cr=1, ih=0, crc=1, npre=8, de=0),
}


def toa(pl, sf, bw, cr, ih, crc, npre, de):
    tsym = (2 ** sf) / bw
    n_pl = 8 + max(math.ceil((8 * pl - 4 * sf + 28 + 16 * crc - 20 * ih) / (4 * (sf - 2 * de))) * (cr + 4), 0)
    return n_pl, ((npre + 4.25) * tsym + n_pl * tsym) * 1e3


def toa_p(pl, prof="P-NORM"):
    if prof == "P-FSK":                       # v0.3: FSK has no symbols; frame time only
        return 0, fsk_toa_ms(pl)
    return toa(pl, **PROFILES[prof])


def toa_ms(pl, prof="P-NORM"):
    return toa_p(pl, prof)[1]

# ----------------------------------------------------------------------------
# Codes (must match lora_pkt_defs.vh)
# ----------------------------------------------------------------------------
T = dict(BLOCK=0x01, LOCKOUT=0x02, TRIP=0x03, TIE_REQ=0x04, ACK=0x05, ISOLATED=0x06, BF_REQ=0x07,
         METER_RPT=0x08, POLE_RPT=0x09, EVENT=0x0A, ANNOUNCE=0x0B, CFG_DATA=0x0C,
         BEACON=0x10, CFG_WRITE=0x11, CFG_READ=0x12, CMD=0x13)
F_ACKREQ, F_RETX, F_MIC = 0x4, 0x2, 0x1
ADDR_LCU, ADDR_UNCONF, ADDR_BCAST = 0x000, 0xFFD, 0xFFF

# ACK status (4 bits, v0.2)
ST = dict(OK=0, OK_DUP=1, NAK_PARAM=2, NAK_STATE=3, NAK_STORE=4, NAK_AUTH=5, BUSY=6,
          ISO_CONFIRMED=7, RECLOSING=8, ISO_CONFLICT=9, NO_RECLOSE=10, LKO_UNVERIFIED=11)
# relay open-state evidence (4 bits)
EVID = dict(CMD_ONLY=0, AUX=1, FORCE_GUIDED=2, I0_VLIVE=3, FAILED=0xF)
# trip / open cause (4 bits)
CAUSE = dict(SEL=0, BACKUP=1, CMD=2, TEST=3, LKO_RX=4, SOTF=5, ISO_CONFLICT=6, REBOOT_SEL=7)


def addr(pole, sub=0):
    return (pole << 4) | sub


def b0(typ, flags):
    return ((typ & 0x1F) << 3) | (flags & 0x7)


def hdr(typ, flags, group, src, dst, seq):
    return bytes([b0(typ, flags), group & 0xFF, (src >> 4) & 0xFF,
                  ((src & 0xF) << 4) | ((dst >> 8) & 0xF), dst & 0xFF, seq & 0xFF])


def u16(v): return (v & 0xFFFF).to_bytes(2, "big")
def u24(v): return (v & 0xFFFFFF).to_bytes(3, "big")
def u32(v): return (v & 0xFFFFFFFF).to_bytes(4, "big")
def u48(v): return (v & 0xFFFFFFFFFFFF).to_bytes(6, "big")


def block(group, src_pole, copy2=False):
    return bytes([b0(T["BLOCK"], F_RETX if copy2 else 0), group, src_pole])


def lockout(g, src, dst, seq, evt, cause):
    return hdr(T["LOCKOUT"], F_ACKREQ, g, src, dst, seq) + bytes([evt, (cause & 0xF) << 4])


def isolated(g, src, dst, seq, evt, evidence, cause):
    """v0.2: tripped pole -> its upstream, after its own relay is confirmed open."""
    return hdr(T["ISOLATED"], F_ACKREQ, g, src, dst, seq) + bytes([evt, ((evidence & 0xF) << 4) | (cause & 0xF)])


def bf_req(g, src, dst, seq, evt, evidence):
    """Phase 2: 'my relay failed to open - trip if you still see fault current'."""
    return hdr(T["BF_REQ"], F_ACKREQ, g, src, dst, seq) + bytes([evt, ((evidence & 0xF) << 4) | CAUSE["SEL"]])


def tie_req(g, src, dst, seq, evt, t_pole, evidence):
    """v0.2: 9 bytes, carries D's relay evidence."""
    return hdr(T["TIE_REQ"], F_ACKREQ, g, src, dst, seq) + bytes([evt, t_pole, (evidence & 0xF) << 4])


def ack(g, src, dst, seq, acked_seq, acked_type, status):
    """v0.2: byte 7 = STATUS[7:4] | ACKED_TYPE[3:0]."""
    return hdr(T["ACK"], 0, g, src, dst, seq) + bytes([acked_seq, ((status & 0xF) << 4) | (acked_type & 0xF)])


def trip(g, src, seq, evt, cause, lko_st, i_pk_a, t_dec_ms, lko_pole, flt_ph, blk_rx, v_min_pct, dur_ms):
    return hdr(T["TRIP"], F_ACKREQ, g, src, ADDR_LCU, seq) + bytes([evt, ((cause & 0xF) << 4) | (lko_st & 0xF)]) + \
        u16(i_pk_a) + bytes([min(t_dec_ms // 2, 255), lko_pole, ((flt_ph & 0xF) << 4) | (blk_rx & 0xF),
                             v_min_pct, min(dur_ms // 10, 255)])


def meter_common(e_imp, e_exp, v01, i10ma, pf100, stat):
    return u32(e_imp) + u24(e_exp) + u16(v01) + u16(i10ma) + bytes([pf100 & 0xFF, stat])


def meter_rpt(g, src, seq, *a):
    return hdr(T["METER_RPT"], 0, g, src, ADDR_LCU, seq) + meter_common(*a)


def pole_rpt(g, src, seq, e_imp, e_exp, v01, i10ma, pf100, stat, pstat, rssi_up, rssi_dn, i_max_a, fcnt, tcnt):
    return hdr(T["POLE_RPT"], 0, g, src, ADDR_LCU, seq) + meter_common(e_imp, e_exp, v01, i10ma, pf100, stat) + \
        bytes([pstat, rssi_up, rssi_dn]) + u16(i_max_a) + bytes([fcnt, tcnt])


def event(g, src, seq, code, arg, stat, age_ms, ackreq=True):
    return hdr(T["EVENT"], F_ACKREQ if ackreq else 0, g, src, ADDR_LCU, seq) + bytes([code]) + u16(arg) + \
        bytes([stat]) + u16(min(age_ms // 100, 0xFFFF))


def announce(g, src, seq, serial, ver, caps, state):
    return hdr(T["ANNOUNCE"], F_ACKREQ, g, src, ADDR_LCU, seq) + u48(serial) + bytes([ver, caps, state])


def cfg_write(g, dst, seq, serial, reg, data, commit=False):
    return hdr(T["CFG_WRITE"], F_ACKREQ, g, ADDR_LCU, dst, seq) + u48(serial) + \
        bytes([reg, (0x80 if commit else 0) | len(data)]) + bytes(data)


def cmd(g, dst, seq, opcode, arg16, ser_chk):
    return hdr(T["CMD"], F_ACKREQ, g, ADDR_LCU, dst, seq) + bytes([opcode]) + u16(arg16) + bytes([ser_chk])

# ----------------------------------------------------------------------------
# Non-volatile protection record (16 bytes, two ping-pong slots)
# ----------------------------------------------------------------------------
def crc8(data, poly=0x07, init=0x00):
    c = init
    for b in data:
        c ^= b
        for _ in range(8):
            c = ((c << 1) ^ poly) & 0xFF if c & 0x80 else (c << 1) & 0xFF
    return c


PST = dict(ARMED=0, FAULT_WIN=1, DECIDE=2, OPENING=3, RECOVER_WIN=4, TRIPPED=5, RECLOSE_WAIT=6, SOTF=7,
           LOCKED=8, BLOCKED=9, LKO_RX=10, OUTAGE=11, OUT_OPEN=12, RESTORE=13, BACKUP_ONLY=14, BOOT=15)


def prec(wseq, pstate, saw, blk, tripped, reclosed, locked, lko_pend, iso_pend, iso_wait, tie_pend,
         restore_pend, rebooted, decided, evt, cause, lko_st, lko_from=(0, 0), iso_src=(0, 0), i_pk=0, epoch_min=0):
    b = bytearray(16)
    b[0] = 0x5A
    b[1] = wseq & 0xFF
    b[2] = ((pstate & 0xF) << 4) | (saw << 3) | (blk << 2) | (tripped << 1) | reclosed
    b[3] = (locked << 7) | (lko_pend << 6) | (iso_pend << 5) | (iso_wait << 4) | (tie_pend << 3) | \
           (restore_pend << 2) | (rebooted << 1) | decided
    b[4] = evt & 0xFF
    b[5] = ((cause & 0xF) << 4) | (lko_st & 0xF)
    b[6], b[7] = lko_from
    b[8], b[9] = iso_src
    b[10:12] = u16(i_pk)
    b[12:14] = u16(epoch_min)
    b[14] = 0
    b[15] = crc8(b[:15])
    return bytes(b)


def prec_newest(slot_a, slot_b):
    """Return the valid slot with the newest WSEQ (serial-number arithmetic), or None."""
    def ok(s):
        return s is not None and s[0] == 0x5A and crc8(s[:15]) == s[15]
    va, vb = ok(slot_a), ok(slot_b)
    if va and vb:
        return slot_a if ((slot_a[1] - slot_b[1]) & 0xFF) in range(1, 128) else slot_b
    return slot_a if va else (slot_b if vb else None)

# ----------------------------------------------------------------------------
# Channel-access engine (priority IFS + turn offset + CAD), all nodes in range
# ----------------------------------------------------------------------------
IFS_BASE = dict(ACK=2.0, LOCKOUT=6.0, BF_REQ=6.0, ISOLATED=18.0, TIE_REQ=30.0, TRIP=42.0, EVENT=60.0)
IFS_TURN_MS = 3.0
T_CAD_MS = 1.3          # SX127x CAD at SF7/125 kHz, about (2^SF + 32)/BW
T_ACK_DLY = 2.0
T_NV_WRITE = 0.5        # 16-byte FRAM write at 400 kHz I2C (0.43 ms) rounded up
T_RLY_OPEN = 15.0       # command -> current interrupted / feedback stable (release + next zero), ASSUMED
T_RLY_CLOSE = 10.0      # command -> contacts closed (operate time), ASSUMED
LEN = dict(LOCKOUT=8, ISOLATED=8, BF_REQ=8, ACK=8, TIE_REQ=9, TRIP=15, EVENT=12)


class Channel:
    def __init__(self, free_at):
        self.free = free_at
        self.log = []

    def send(self, who, kind, ready, turn=0, note=""):
        """Contended frame: waits IFS(kind, turn) of idle air, then CAD, then TX."""
        start = max(ready, self.free + IFS_BASE[kind] + IFS_TURN_MS * turn) + T_CAD_MS
        end = start + toa_ms(LEN[kind])
        self.log.append((start, end, who, kind, note))
        self.free = end
        return end

    def ack(self, who, rx_done, note=""):
        start = rx_done + T_ACK_DLY
        end = start + toa_ms(LEN["ACK"])
        self.log.append((start, end, who, "ACK", note))
        self.free = end
        return end


def window(n_turns=4, rounds=1, prof="P-FAULT", pl=3, skew=3.0, turn=0.5, margin=2.0, t0=4.0):
    ta = toa_ms(pl, prof)
    slot = math.ceil(ta + skew + turn + margin)
    return dict(airtime=ta, slot=slot, guard=slot - ta, t0=t0, W=t0 + rounds * n_turns * slot)


def block_slots(n_turns, rounds, slot, t0, ta, turns):
    """turns: {pole: turn}. returns list of (start, end, pole, slot index)."""
    out = []
    for r in range(rounds):
        for p, tn in turns.items():
            s = t0 + (r * n_turns + tn) * slot
            out.append((s, s + ta, p, r * n_turns + tn))
    return sorted(out)


def fmt(log):
    return "\n".join(f"  {s:8.1f} - {e:8.1f}  {who:>10s}  {kind:9s} {note}" for s, e, who, kind, note in log)


def timelines():
    w = window()
    W, ta = w["W"], w["airtime"]
    turns = {1: 1, 2: 2, 3: 3, 4: 0}          # LINE mode, pole k -> k mod 4; pole 5 sees no fault
    slots = block_slots(4, 1, w["slot"], w["t0"], ta, turns)
    last_blk = max(e for _, e, _, _ in slots)
    res = {}

    # (a) normal selective trip, fault between pole 4 and 5
    ch = Channel(last_blk)
    dec = W
    cmd_t = dec + T_NV_WRITE
    clear = cmd_t + T_RLY_OPEN
    e_lko = ch.send("4", "LOCKOUT", cmd_t, turn=0, note="4->5")
    e_ack1 = ch.ack("5", e_lko, "5->4 OK")
    d_fb = e_lko + T_NV_WRITE + T_RLY_OPEN
    e_iso = ch.send("4", "ISOLATED", clear, turn=0, note="4->3 evidence AUX/I0_VLIVE")
    e_ack2 = ch.ack("3", e_iso, "3->4 ISO_CONFIRMED")
    e_tie = ch.send("5", "TIE_REQ", d_fb, turn=1, note="5->tie")
    e_ack3 = ch.ack("tie", e_tie, "tie->5 OK")
    e_trip = ch.send("4", "TRIP", cmd_t, turn=0, note="4->LCU")
    e_ack4 = ch.ack("LCU", e_trip, "LCU->4 OK")
    tie_close = max(e_tie, clear + 500) + T_RLY_CLOSE
    res["a"] = dict(W=W, decide=dec, relay_cmd=cmd_t, cleared=clear, tie_closed=tie_close, log=ch.log, slots=slots)

    # (b) pole 4's BLOCK lost at pole 3: poles 3 and 4 trip, 4's ISOLATED makes 3 reclose
    ch = Channel(last_blk)
    e_lko4 = ch.send("4", "LOCKOUT", cmd_t, turn=0, note="4->5")
    e_a = ch.ack("5", e_lko4, "5->4 OK")
    e_lko3 = ch.send("3", "LOCKOUT", cmd_t, turn=3, note="3->4")
    e_b = ch.ack("4", e_lko3, "4->3 OK (already open)")
    e_iso = ch.send("4", "ISOLATED", clear, turn=0, note="4->3")
    e_c = ch.ack("3", e_iso, "3->4 RECLOSING")
    recl_cmd = e_iso + 100.0                   # T_RECL_DLY
    reclosed = recl_cmd + T_RLY_CLOSE
    d_fb = e_lko4 + T_NV_WRITE + T_RLY_OPEN
    e_tie = ch.send("5", "TIE_REQ", d_fb, turn=1, note="5->tie")
    e_d = ch.ack("tie", e_tie, "tie->5 OK")
    e_t4 = ch.send("4", "TRIP", cmd_t, turn=0, note="4->LCU")
    e_e = ch.ack("LCU", e_t4, "LCU->4")
    e_t3 = ch.send("3", "TRIP", cmd_t, turn=3, note="3->LCU (then EVENT RECLOSED)")
    e_f = ch.ack("LCU", e_t3, "LCU->3")
    res["b"] = dict(cleared=clear, reclosed=reclosed, sotf_end=reclosed + 500, outage_3_4=reclosed - clear,
                    tie_closed=max(e_tie, clear + 500) + T_RLY_CLOSE, log=ch.log)

    # (c) pole 4 relay welded; pole 3 blocked. MVP: command-only evidence -> ISO_CONFLICT -> 3 trips
    ch = Channel(last_blk)
    e_lko4 = ch.send("4", "LOCKOUT", cmd_t, turn=0, note="4->5")
    ch.ack("5", e_lko4, "5->4 OK")
    e_iso = ch.send("4", "ISOLATED", clear, turn=0, note="4->3 evidence CMD_ONLY (false)")
    ch.ack("3", e_iso, "3->4 ISO_CONFLICT")
    trip3 = e_iso + T_NV_WRITE
    clear3 = trip3 + T_RLY_OPEN
    e_l3 = ch.send("3", "LOCKOUT", trip3, turn=3, note="3->4")
    ch.ack("4", e_l3, "4->3 OK")
    e_i3 = ch.send("3", "ISOLATED", clear3, turn=3, note="3->2")
    ch.ack("2", e_i3, "2->3 ISO_CONFIRMED")
    d_fb = e_lko4 + T_NV_WRITE + T_RLY_OPEN
    e_tie = ch.send("5", "TIE_REQ", d_fb, turn=1, note="5->tie")
    ch.ack("tie", e_tie, "tie->5 OK")
    tbk = dict(base=200, step=50, nmax=5)
    t_bk3 = tbk["base"] + (tbk["nmax"] - 3) * tbk["step"]
    res["c"] = dict(cleared_radio=clear3, cleared_timer=t_bk3 + T_NV_WRITE + T_RLY_OPEN, t_bk3=t_bk3,
                    t_bk=[(k, tbk["base"] + (tbk["nmax"] - k) * tbk["step"]) for k in range(1, 6)], log=ch.log)

    # (e) T = pole 4 resets 3.5 ms after its relay command (record 2 already written)
    t_reset = cmd_t + 3.5
    t_up = t_reset + 5.0                       # supply back (UPS gap) -> POR release
    boot = 0.005 + (3 + 32) * 9 / 400e3 * 1e3 + (3 + 64) * 9 / 400e3 * 1e3 + 5.0 + 0.2  # eFuse, NV, cfg, radio
    ready = t_up + boot
    ch = Channel(last_blk)                     # LOCKOUT in flight at reset is cut when the radio is reset
    e_l = ch.send("4", "LOCKOUT", ready, turn=0, note="4->5 (resumed from record)")
    ch.ack("5", e_l, "5->4 OK")
    e_i = ch.send("4", "ISOLATED", ready, turn=0, note="4->3 (resumed)")
    e_k = ch.ack("3", e_i, "3->4 ISO_CONFIRMED")
    res["e"] = dict(t_reset=t_reset, t_up=t_up, boot=boot, ready=ready, resolved=e_k + T_NV_WRITE, log=ch.log)
    return w, res

# ----------------------------------------------------------------------------
# Power budgets
# ----------------------------------------------------------------------------
def budgets():
    out = {}
    # holdup capacitor C = I * t_gap / dV
    for name, i_a in (("demo (Basys 3 + radio + relay)", 0.5), ("ASIC node (radio TX + relay + logic)", 0.2)):
        for gap in (5e-3, 10e-3, 20e-3):
            out[(name, gap)] = i_a * gap / 0.5 * 1e3   # mF for 0.5 V droop
    # battery: 18650 2500 mAh, 3.6 V nominal, 80 % usable, 85 % boost
    e_wh = 2.5 * 3.6 * 0.80 * 0.85
    p = dict(asic_logic=0.050, radio_rx=0.055, relay_hold=0.400, basys3=1.75)
    asic_with = p["asic_logic"] + p["radio_rx"] + p["relay_hold"]
    asic_wo = p["asic_logic"] + p["radio_rx"]
    demo = p["basys3"] + p["radio_rx"] + p["relay_hold"]
    prot_j = 20 * 0.05 * 0.6          # 20 frames x 50 ms x 0.6 W at 5 V (TX +17 dBm)
    out["battery"] = dict(e_wh=e_wh, asic_with=asic_with, asic_wo=asic_wo, demo=demo,
                          h_asic_with=e_wh / asic_with, h_asic_wo=e_wh / asic_wo, h_demo=e_wh / demo,
                          prot_j=prot_j, prot_mwh=prot_j / 3.6)
    # supercap for 10 s: E = 1/2 C (V1^2 - V2^2) * eta, 5.0 V -> 2.0 V through buck-boost
    e_latch = asic_wo * 10 + prot_j + 2 * 5 * 0.15 * 0.02
    e_nonlatch = e_latch + p["relay_hold"] * 10
    k = 0.5 * (5.0 ** 2 - 2.0 ** 2) * 0.85
    out["supercap"] = dict(e_latch=e_latch, e_nonlatch=e_nonlatch, c_latch=e_latch / k, c_nonlatch=e_nonlatch / k)
    # NV write times
    out["nv"] = dict(fram_16=(3 + 16) * 9 / 400e3 * 1e3, ee_8page=2 * 5.0 + (3 + 16) * 9 / 400e3 * 1e3,
                     ee_16page=5.0 + (3 + 16) * 9 / 400e3 * 1e3, ee_life_days_1s=1e6 / 86400)
    return out

# ----------------------------------------------------------------------------
# Examples (v0.2 scenario: fault between pole 4 and pole 5; up = pole 3; tie = 0x0C)
# ----------------------------------------------------------------------------
G = 0x21
P3, P4, P5, TIE = addr(3), addr(4), addr(5), addr(0x0C)
H43 = addr(4, 3)
SER5 = 0x0004A3_1B7C9E


def examples():
    return [
        ("BLOCK pole 4 -> upstream (single copy)",          block(G, 4), "P-FAULT"),
        ("LOCKOUT 4 -> 5, EVT 3, cause SEL",                 lockout(G, P4, P5, 0x37, 0x03, CAUSE["SEL"]), "P-NORM"),
        ("ACK 5 -> 4 of LOCKOUT, OK (aux contact)",          ack(G, P5, P4, 0x52, 0x37, T["LOCKOUT"], ST["OK"]), "P-NORM"),
        ("ACK 5 -> 4 of LOCKOUT, LKO_UNVERIFIED (demo)",     ack(G, P5, P4, 0x52, 0x37, T["LOCKOUT"], ST["LKO_UNVERIFIED"]), "P-NORM"),
        ("ISOLATED 4 -> 3, EVT 3, evidence AUX, cause SEL",  isolated(G, P4, P3, 0x38, 0x03, EVID["AUX"], CAUSE["SEL"]), "P-NORM"),
        ("ACK 3 -> 4 of ISOLATED, ISO_CONFIRMED",            ack(G, P3, P4, 0x71, 0x38, T["ISOLATED"], ST["ISO_CONFIRMED"]), "P-NORM"),
        ("ACK 3 -> 4 of ISOLATED, RECLOSING",                ack(G, P3, P4, 0x71, 0x38, T["ISOLATED"], ST["RECLOSING"]), "P-NORM"),
        ("ACK 3 -> 4 of ISOLATED, ISO_CONFLICT",             ack(G, P3, P4, 0x71, 0x38, T["ISOLATED"], ST["ISO_CONFLICT"]), "P-NORM"),
        ("BF_REQ 4 -> 3 (phase 2), evidence FAILED",         bf_req(G, P4, P3, 0x39, 0x03, EVID["FAILED"]), "P-NORM"),
        ("TIE_REQ 5 -> tie, EVT 3, T = 4, evidence AUX",     tie_req(G, P5, TIE, 0x53, 0x03, 4, EVID["AUX"]), "P-NORM"),
        ("TRIP 4 -> LCU",                                    trip(G, P4, 0x3A, 0x03, CAUSE["SEL"], 1, 1840, 76, 5, 0b1000, 0, 22, 90), "P-NORM"),
        ("EVENT 3 -> LCU, RECLOSED (ARG = DN pole 4)",       event(G, P3, 0x72, 0x26, 0x0004, 0x80, 300), "P-NORM"),
        ("EVENT 3 -> LCU, SKEW_MEAS vs DN pole 4: +0.40 ms",  event(G, P3, 0x73, 0x33, (4 << 8) | (8 & 0xFF), 0x80, 0), "P-NORM"),
        ("EVENT 4 -> LCU, NV_RECOVERED",                     event(G, P4, 0x3B, 0x34, 0x0003, 0x40, 0), "P-NORM"),
        ("METER_RPT house 4.3 -> LCU",                       meter_rpt(G, H43, 0x9C, 1234567, 45210, 2318, 412, 96, 0x80), "P-NORM"),
        ("CMD LCU -> 5: CLR_LOCKOUT",                        cmd(G, P5, 0x42, 0x03, 0x0000, SER5 & 0xFF), "P-NORM"),
    ]


# ----------------------------------------------------------------------------
# v0.3 (LoRa_Node, 21 Nov 2026): FSK protection profile, TEST frame, scaling
# ----------------------------------------------------------------------------
# P-FSK: 50 kb/s, Fdev 25.024 kHz, preamble 5 B (27 Nov: was 4), sync 3 B, length byte, CRC-16 (radio adds all
# but the payload). TS_TR = 5 us + 1.25 PaRamp + Tbit/2 (SX127x datasheet 4.2.5.1, PaRamp 40 us).
FSK = dict(br=50e3, pre=5, sync=3, lenb=1, crc=2, paramp_us=40.0)
T["TEST"] = 0x1F
EV = dict(POWER_FAIL=0x10, POWER_RESTORE=0x11, LOCKED_OUT=0x25, ON_BATTERY=0x35,
          SUPPLY_LOST=0x37, SUPPLY_BACK=0x38)   # v0.3: pole on UPS reports its supply side dead / back


def fsk_toa_ms(pl, br=FSK["br"]):
    return (FSK["pre"] + FSK["sync"] + FSK["lenb"] + pl + FSK["crc"]) * 8 / br * 1e3


def fsk_ts_tr_ms(br=FSK["br"]):
    return (5.0 + 1.25 * FSK["paramp_us"] + 0.5e6 / br) / 1e3


def test_frame(group, src_pole, seq):
    """Bring-up TEST frame (16 B), as sent by fpga/bringup/bu_harness.sv."""
    s = seq & 0xFF
    return bytes([b0(T["TEST"], 0), group, src_pole, 0x0F, 0xFF, s, (seq >> 8) & 0xFF, s]) + \
        bytes((((s + 59 * k) & 0xFF) ^ 0xA5) for k in range(8))


def test_frame_sf6(seq):
    """Bring-up TEST frame in SF6 implicit mode (PL 3)."""
    return bytes([b0(T["TEST"], 0), seq & 0xFF, (seq & 0xFF) ^ 0x5A])


def block_airtime_ms(prof):
    """BLOCK (PL 3) time used for slot sizing: LoRa time on air, or FSK frame + TX start-up."""
    if prof == "P-FSK":
        return fsk_toa_ms(3) + fsk_ts_tr_ms()
    return toa_ms(3, prof)


def window_v03(prof, n_turns=4, rounds=1, skew=3.0, turn=0.5, margin=2.0, t0=4.0):
    ta = block_airtime_ms(prof)
    slot = math.ceil(ta + skew + turn + margin)
    return dict(prof=prof, airtime=ta, slot=slot, W=t0 + rounds * n_turns * slot)


def scaling(t_min=20.0, cti=50.0, t_relay=15.0, ns=(2, 3, 5, 10, 25)):
    """Worst clearing time vs number of poles: definite-time grading vs blocking (MODEL, assumptions)."""
    rows = []
    for n in ns:
        graded = t_min + (n - 1) * cti + t_relay
        rows.append(dict(n=n, graded=graded,
                         sf6_1=window_v03("P-FAULT", rounds=1)["W"] + t_relay,
                         fsk_1=window_v03("P-FSK", rounds=1)["W"] + t_relay,
                         fsk_2=window_v03("P-FSK", rounds=2)["W"] + t_relay))
    return rows


def lko_turn_offset(prof, ack_dly=1.0, skew=3.0, margin=1.0):
    """v0.3 per-turn LOCKOUT offset: LOCKOUT + ACK delay + ACK (8-byte frames, time on air + TX start-up) +
    detection skew + margin (MODEL; the RTL constants use the RTL-SIM TX command -> rx_done times)."""
    t8 = fsk_toa_ms(8) + fsk_ts_tr_ms() if prof == "P-FSK" else toa_ms(8, prof)
    need = 2 * t8 + ack_dly + skew + margin
    return dict(frame=t8, exchange=2 * t8 + ack_dly, need=need, offset=math.ceil(need))


def backup_base(W, t_relay=15.0, t_cancel=60.0, margin=10.0):
    """Earliest safe backup base: the blocked pole must outlast W + relay + episode cancel (SOC 40 + drop 20)."""
    return W + t_relay + t_cancel + margin


def examples_v03():
    return [
        ("TEST pole 1 seq 0 (bring-up)",                     test_frame(G, 1, 0), "P-NORM"),
        ("TEST pole 2 seq 0x1234 (bring-up)",                test_frame(G, 2, 0x1234), "P-NORM"),
        ("TEST SF6 seq 0xC7 (bring-up)",                     test_frame_sf6(0xC7), "P-FAULT"),
        ("ACK 5 -> 4 of LOCKOUT, OK_DUP",                    ack(G, P5, P4, 0x53, 0x37, T["LOCKOUT"], ST["OK_DUP"]), "P-FSK"),
        ("EVENT 5 -> LCU, SUPPLY_LOST (ARG = UP pole 4)",    event(G, P5, 0x54, EV["SUPPLY_LOST"], 0x0004, 0x00, 0), "P-NORM"),
        ("BLOCK pole 5 -> upstream (FSK, protection channel)", block(G, 5), "P-FSK"),
        ("LOCKOUT 4 -> 5 (FSK, protection channel)",         lockout(G, P4, P5, 0x38, 0x04, CAUSE["SEL"]), "P-FSK"),
    ]


def main_v03():
    print("\n=== v0.3: BLOCK slot sizing per profile (skew 3 ms, turnaround 0.5, margin 2, T0 4, 4 turns) ===")
    for prof in ("SF7-EXPL-BLOCK", "P-FAULT", "P-FSK"):
        w1, w2 = window_v03(prof, rounds=1), window_v03(prof, rounds=2)
        print(f"{prof:15s} BLOCK {w1['airtime']:7.3f} ms  slot {w1['slot']:3d}  W1 {w1['W']:5.0f}  W2 {w2['W']:5.0f} ms")
    print(f"FSK frame times: BLOCK {fsk_toa_ms(3):.3f} ms, 8-B {fsk_toa_ms(8):.3f} ms, 16-B TEST {fsk_toa_ms(16):.3f} ms; "
          f"TS_TR {fsk_ts_tr_ms() * 1e3:.0f} us")
    print(f"SF7 16-B TEST {toa_ms(16):.3f} ms; SF6 3-B TEST {toa_ms(3, 'P-FAULT'):.3f} ms")
    print("\n=== v0.3: worst clearing time vs poles (t_min 20, CTI 50, relay 15 ms; ASSUMPTIONS) ===")
    print("  N | graded | SF6 1 copy | FSK 1 copy | FSK 2 copies   (ms)")
    for r in scaling():
        print(f"{r['n']:3d} | {r['graded']:6.0f} | {r['sf6_1']:10.0f} | {r['fsk_1']:10.0f} | {r['fsk_2']:12.0f}")
    print("\n=== v0.3: backup base check (W + relay 15 + cancel 60 + margin 10) ===")
    for prof, r in (("P-FAULT", 1), ("P-FAULT", 2), ("P-FSK", 1), ("P-FSK", 2)):
        W = window_v03(prof, rounds=r)["W"]
        print(f"{prof:8s} R={r}: W {W:4.0f} ms -> backup base >= {backup_base(W):4.0f} ms")
    print("\n=== v0.3: per-turn LOCKOUT offset needed (LOCKOUT + 1 ms + ACK + skew 3 + margin 1; MODEL; RTL: IFS_TURN_FSK_US 12 ms, IFS_TURN_SF7_US 78 ms) ===")
    for prof in ("P-FSK", "P-NORM"):
        o = lko_turn_offset(prof)
        print(f"{prof:8s} 8-B frame {o['frame']:7.3f} ms, exchange {o['exchange']:7.3f} ms, need {o['need']:7.3f} ms "
              f"-> offset {o['offset']} ms")
    print("\n=== v0.3 frames ===")
    for name, fr, prof in examples_v03():
        n, t = toa_p(len(fr), prof)
        print(f"{name[:52]:52s} {prof:8s} PL={len(fr):2d} {t:7.3f} ms | {fr.hex(' ').upper()}")


def main():
    print("=== v0.2 frames ===")
    for name, fr, prof in examples():
        n, t = toa_p(len(fr), prof)
        print(f"{name[:52]:52s} {prof:8s} PL={len(fr):2d} syms={n:2d} {t:7.3f} ms | {fr.hex(' ').upper()}")

    print("\n=== Windows ===")
    for nt in (4, 6):
        for r in (1, 2):
            w = window(nt, r)
            print(f"SF6 NT={nt} R={r}: slot {w['slot']} guard {w['guard']:.3f} W {w['W']:.0f} ms")
    for r in (1, 2):
        w = window(4, r, "SF7-EXPL-BLOCK")
        print(f"SF7 NT=4 R={r}: slot {w['slot']} W {w['W']:.0f} ms")

    w, res = timelines()
    for k in "abce":
        print(f"\n=== timeline ({k}) ===")
        print({kk: (round(v, 1) if isinstance(v, float) else v) for kk, v in res[k].items() if kk not in ("log", "slots", "t_bk")})
        if k == "c":
            print("backup grading:", res[k]["t_bk"])
        print(fmt(res[k]["log"]))
    print("BLOCK slots:", [(round(s, 1), round(e, 1), p, i) for s, e, p, i in res["a"]["slots"]])

    print("\n=== Budgets ===")
    for k, v in budgets().items():
        print(k, v)

    print("\n=== NV record examples ===")
    r1 = prec(1, PST["FAULT_WIN"], 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, i_pk=1840)
    r2 = prec(2, PST["OPENING"], 1, 0, 1, 0, 1, 1, 1, 0, 0, 0, 0, 1, 3, CAUSE["SEL"], 0, i_pk=1840)
    print("W1", r1.hex(" ").upper())
    print("W2", r2.hex(" ").upper())
    assert prec_newest(r1, r2) == r2 and prec_newest(r2, r1) == r2
    torn = bytearray(r2); torn[9] ^= 0xFF
    assert prec_newest(r1, bytes(torn)) == r1
    print("ping-pong selection + torn-write fallback: OK")

    main_v03()

    if "--vectors" in sys.argv:
        with open("pkt_vectors.hex", "w") as fh:
            for name, fr, prof in examples():
                fh.write(f"// {name} [{prof}] PL={len(fr)}\n{len(fr):02X} {fr.hex(' ').upper()}\n")
            fh.write(f"// NV record W1\n10 {r1.hex(' ').upper()}\n// NV record W2\n10 {r2.hex(' ').upper()}\n")
            for name, fr, prof in examples_v03():
                fh.write(f"// v0.3 {name} [{prof}] PL={len(fr)}\n{len(fr):02X} {fr.hex(' ').upper()}\n")
        print("wrote pkt_vectors.hex")


if __name__ == "__main__":
    main()
