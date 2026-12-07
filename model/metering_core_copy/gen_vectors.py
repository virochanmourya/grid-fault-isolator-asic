"""Test-vector generator for the metering core (SPEC section 7).

Each scenario: physical waveforms -> front end (divider, CT, 1.65 V bias, 12-bit
ADC with noise, 8x average, x2) -> raw words -> Teensy frames with timing, drops
and errors -> bit-exact model. The loop is closed on the relay: load current
flows only while the model's relay is closed (the RTL relay is bit-exact with it,
so the stimulus is valid for the RTL). Voltage is open-loop unless a scenario
gives an unloaded value (v_open).

Files in sim/vectors/ (n = index of the last accepted sample, -1 before the
first; t = ns after reset release):
  <test>_cfg.txt  elaboration parameters, bit times, end time
  <test>_in.hex   Teensy link, one line per frame burst, 128-bit word:
                    [127:80] idle ns before the first start bit (from the end of
                             the previous stop bit, or from reset release)
                    [79:76]  number of bytes (1..9), sent back to back
                    [75:72]  flags: bit 0 = last byte has a low stop bit
                    [71:0]   bytes, byte 0 in [71:64]
  <test>_cmd.hex  ESP32 commands, same format, ESP_BIT_NS bit time
  <test>_btn.txt  re-arm button presses: <t_press_ns> <duration_ns>
  <test>_exp.txt  expected events, one per line:
    S n c_v c_ia c_ib y_v y_ia y_ib clip[2:0] drop_n t_ioc req_ioc x_v x_ia x_ib
    B k n rms_v rms_ia rms_ib ioc_thr soc_thr uv_thr ov_thr hys mm_thr
          cnt_soc cnt_mm cnt_uv cnt_ov req[6:0] v_healthy hc dE E
    W j n rms_v rms_ia rms_ib P S E
    F n t from to first latch rc        trip FSM transition
    R n t relay                         relay change
    T n t code                          trip (relay dropped), first fault
    U n t                               debounced button re-arm pulse (input to the FSM)
    L n t link_ok                       link change
    G n t crc|stop|abort|cmd_err        error counted
    C n t op addr data status value     command executed (CRC byte strobe)
    Y n t <9 bytes hex>                 reply, first start bit at t
    X n t event <88 hex digits>         telemetry, first start bit at t
    G n t resync                        SEQ jump > DROP_RESYNC_MAX treated as resync (D30)
    Q n t frames_ok dropped crc_err framing_err cmd_err resync   (end of test)

Usage: python3 model/gen_vectors.py [pkg | all | top | r100 | T02 T05 ...]
  all: T01-T20 at 100 MHz; top: the same at 10 MHz (top_*); r100: randomised-phase T07, T14
  at 100 MHz (r100_*, D34)
Summary: sim/logs/gen_vectors_summary.txt
"""
import math
import os
import random
import sys
import time
import zlib
from bisect import bisect_right
from multiprocessing import Pool

import params as P
from mc_model import Core, amb_before_ns, crc8
from dataclasses import replace as dc_replace

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
VEC_DIR = os.environ.get("MC_VEC_DIR", os.path.join(ROOT, "sim", "vectors"))   # LoRa_Node: env override
SQ2 = math.sqrt(2.0)


# ---------------------------------------------------------------------------
# Front end and plant
# ---------------------------------------------------------------------------

class FrontEnd:
    """Divider, CT, bias, ADC and Teensy averaging. Ratios are the board's
    nominal values (SPEC 4.2) and match the GAIN defaults (checked below);
    Teensy word per SPEC 9.1."""
    V_DIV = (180.0 + 10.0) / 10.0   # 180k/10k divider: secondary V per V at the ADC
    I_TR = 0.1 * 10.0 / (22.0 + 10.0)   # V at the ADC per A: SCT-013-030 x3 (0.1 V/A), 22k/10k divider
    BIAS = 1.65
    VREF = 3.3
    CODES = 4096
    N_AVG = 8
    # 10 ENOB total (SPEC 6.2); the Gaussian part excludes the 12-bit quantisation
    SIG_10 = CODES / 1024 / math.sqrt(12)
    NOISE_DEFAULT = math.sqrt(SIG_10 ** 2 - 1 / 12)

    def __init__(self, rng, noise_lsb, sample_w):
        # the GAIN defaults are these ratios: mV (mA) per count x 65536
        assert round(self.VREF * 1000 * self.V_DIV) == P.RST_GAIN_V
        assert round(self.VREF * 1000 / self.I_TR) == P.RST_GAIN_IA == P.RST_GAIN_IB
        self.rng = rng
        self.sig = noise_lsb
        self.mask = ((1 << sample_w) - 1) << (16 - sample_w)

    def word(self, vadc):
        x = vadc / self.VREF * self.CODES + 0.5
        s = 0
        for _ in range(self.N_AVG):
            code = math.floor(x + self.rng.gauss(0.0, self.sig)) if self.sig else math.floor(x)
            s += min(max(code, 0), self.CODES - 1)
        return (2 * s) & self.mask

    def raws(self, v, ia, ib, dc_counts=0.0):
        d = dc_counts * self.VREF / 65536
        return [self.word(self.BIAS + v / self.V_DIV + d),
                self.word(self.BIAS + ia * self.I_TR + d),
                self.word(self.BIAS + ib * self.I_TR + d)]


class Plant:
    """Measured signals. segs: list of (t_start_s, dict) with keys v (V RMS with
    the relay closed), v_open (V RMS with the relay open, default v), ia, ib
    (A RMS, flow only while closed), th_a, th_b (lag, rad). Later keys override."""

    def __init__(self, segs, f=50.0, phase=0.37, dc=None, override=None):
        base = dict(v=12.0, ia=1.0, ib=None, th_a=0.0, th_b=None)
        self.t = []
        self.s = []
        cur = dict(base)
        for t, d in sorted(segs, key=lambda x: x[0]):
            cur = dict(cur)
            cur.update(d)
            self.t.append(t)
            self.s.append(cur)
        if not self.t or self.t[0] > 0:
            self.t.insert(0, 0.0)
            self.s.insert(0, dict(base))
        for s in self.s:
            s.setdefault("v_open", s["v"])
            if s["ib"] is None:
                s["ib"] = s["ia"]
            if s["th_b"] is None:
                s["th_b"] = s["th_a"]
        self.f = f
        self.phase = phase
        self.dc = dc
        self.override = override

    def seg_i(self, t):
        return bisect_right(self.t, t) - 1

    def seg(self, t):
        return self.s[self.seg_i(t)]

    def at(self, t, relay):
        s = self.seg(t)
        w = 2 * math.pi * self.f * t + self.phase
        vr = s["v"] if relay else s["v_open"]
        ia = s["ia"] if relay else 0.0
        ib = s["ib"] if relay else 0.0
        v = SQ2 * vr * math.sin(w)
        a = SQ2 * ia * math.sin(w - s["th_a"])
        b = SQ2 * ib * math.sin(w - s["th_b"])
        if self.override:
            v, a, b = self.override(t, relay, v, a, b)
        return v, a, b, (self.dc(t) if self.dc else 0.0)


# ---------------------------------------------------------------------------
# Scenario description and timing helpers
# ---------------------------------------------------------------------------

class Scn:
    def __init__(self, name, desc, elab, t_end, plant, noise=FrontEnd.NOISE_DEFAULT,
                 drops=(), fx=None, cmds=(), btns=(), expect=None, ff_check=True, seed=None,
                 seqjumps=None, t0=None, exact_times=False):
        self.name, self.desc, self.e, self.t_end, self.plant = name, desc, elab, t_end, plant
        self.noise = noise
        self.t0 = t0                    # first frame start (ns); None = the D16 lattice
        self.exact_times = exact_times  # commands execute at their t_s, not half-way between frames
        self.drops = set(drops)
        self.seqjumps = seqjumps or {}  # frame k -> extra SEQ advance (valid frame, D30)
        self.fx = fx or {}
        self.cmds = list(cmds)          # (t_s, op, addr, data, kind) kind: ok|badcrc|trunc
        self.btns = list(btns)          # (t_press_s, dur_s)
        self.expect = expect
        self.ff_check = ff_check
        self.seed = zlib.crc32(name.encode()) if seed is None else seed


def esp_bit_ns(e):
    return int(round(1e9 / e.uart_esp_baud))


def frame_valid_off(e):
    return (P.FRAME_LEN - 1) * 10 * e.in_bit_ns + e.in_bit_ns * 19 // 2


def t0_ns(e):
    """First frame start: frame-end strobes sit half-way between the 1 ms ticks'
    lattice points, so no tick is within microseconds of frame processing."""
    g = math.gcd(e.sample_ns, 1_000_000)
    return (g // 2 - frame_valid_off(e)) % g + 4 * g


def t_close_est(e):
    """Relay closes START_DLY healthy blocks after the first window (s)."""
    return (e.n_win + P.RST_START_DLY * e.n_blk) * e.sample_ns * 1e-9


def frame_k(e, t_s):
    """Index of the first frame that starts at or after t_s."""
    return max(0, math.ceil((t_s * 1e9 - t0_ns(e)) / e.sample_ns))


def frame_t(e, k):
    """Start time (s) of frame k."""
    return (t0_ns(e) + k * e.sample_ns) * 1e-9


def blk_end_n(e, b):
    return (b + 1) * e.n_blk - 1


# ---------------------------------------------------------------------------
# Generation (closed loop with the model)
# ---------------------------------------------------------------------------

class Gen:
    pass


def cmd_bytes(op, addr, data, kind):
    b = [P.CMD_SYNC, op, addr] + [(data >> s) & 0xFF for s in (24, 16, 8, 0)]
    b.append(crc8(b))
    if kind == "badcrc":
        b[7] ^= 0x01
    if kind == "trunc":
        b = b[:4]
    return b


def run_scn(sc):
    e = sc.e
    rng = random.Random(sc.seed)
    fe = FrontEnd(rng, sc.noise, e.sample_w)
    core = Core(e, float_twin=True, keep_samples=True)
    ts_ns = e.sample_ns
    bit = e.in_bit_ns
    t0 = t0_ns(e) if sc.t0 is None else sc.t0
    voff = frame_valid_off(e)
    eb = esp_bit_ns(e)

    # ESP32 commands: CRC byte strobe half-way between two frame-end strobes (D16),
    # or at t_s exactly (randomised-phase runs, D34)
    cmd_lines = []
    prev_end = 0
    for t_s, op, addr, data, kind in sorted(sc.cmds, key=lambda c: c[0]):
        if sc.exact_times:
            t_exec = int(round(t_s * 1e9))
        else:
            t_exec = t0 + frame_k(e, t_s) * ts_ns + voff + ts_ns // 2
        bs = cmd_bytes(op, addr, data, kind)
        start = t_exec - (7 * 10 * eb + eb * 19 // 2)
        assert start >= prev_end, "commands overlap"
        cmd_lines.append((start - prev_end, bs, 0))
        for j, b in enumerate(bs):
            core.push_esp_byte(start + j * 10 * eb + eb * 19 // 2, b)
        prev_end = start + len(bs) * 10 * eb
    for t_s, dur in sc.btns:
        core.push_rearm_button(int(t_s * 1e9), int(dur * 1e9))

    g = Gen()
    g.t0, g.voff = t0, voff
    g.attempts = 1
    g.frames = []                       # (k, t_start, t_valid or None, relay, raws, intact)
    g.by_tvalid = {}
    in_lines = []
    prev_end = 0
    seq = 0
    t_end_ns = int(sc.t_end * 1e9)
    k = 0
    while True:
        tk = t0 + k * ts_ns
        if tk + voff > t_end_ns:
            break
        core.advance(tk)
        relay = core.st == P.ST_CLOSED
        if k in sc.drops:
            seq = (seq + 1) & 0xFF
            g.frames.append((k, tk, None, relay, None, False))
            k += 1
            continue
        v, ia, ib, dc = sc.plant.at(tk * 1e-9, relay)
        raws = fe.raws(v, ia, ib, dc)
        if k in sc.seqjumps:
            seq = (seq + sc.seqjumps[k]) & 0xFF
        fb = [P.FRAME_SYNC, seq] + sum(([r >> 8, r & 0xFF] for r in raws), [])
        fb.append(crc8(fb))
        seq = (seq + 1) & 0xFF
        fx = sc.fx.get(k)
        n_send, ferr = P.FRAME_LEN, False
        if fx:
            for bi, bt in fx.get("flip", []):
                fb[bi] ^= 1 << bt
            if "sync" in fx:
                fb[0] = fx["sync"]
            if "a5" in fx:
                fb[fx["a5"]] = 0xA5
            n_send = fx.get("trunc", P.FRAME_LEN)
            ferr = fx.get("badstop", False)
        for j in range(n_send):
            core.push_teensy_byte(tk + j * 10 * bit + bit * 19 // 2, fb[j], ferr and j == n_send - 1)
        in_lines.append((tk - prev_end, fb[:n_send], 1 if ferr else 0))
        prev_end = tk + n_send * 10 * bit
        tv = tk + voff
        g.frames.append((k, tk, tv, relay, raws, not fx))
        g.by_tvalid[tv] = (k, relay, raws, not fx, (v, ia, ib))
        k += 1
    core.finish(t_end_ns)
    g.core = core
    g.cmd_lines, g.in_lines = cmd_lines, in_lines
    return g


def write_files(sc, g):
    e = sc.e
    os.makedirs(VEC_DIR, exist_ok=True)
    base = os.path.join(VEC_DIR, sc.name)

    def hexline(gap, bs, flags):
        assert 0 <= gap < (1 << 48) and 1 <= len(bs) <= 9
        w = gap << 80 | len(bs) << 76 | flags << 72
        for j, b in enumerate(bs):
            w |= b << (64 - 8 * j)
        return "%032x" % w

    with open(base + "_in.hex", "w") as f:
        f.write("\n".join(hexline(*x) for x in g.in_lines) + "\n")
    with open(base + "_cmd.hex", "w") as f:
        f.write("".join(hexline(*x) + "\n" for x in g.cmd_lines))
    with open(base + "_btn.txt", "w") as f:
        f.write("".join("%d %d\n" % (int(t * 1e9), int(d * 1e9)) for t, d in sc.btns))
    with open(base + "_cfg.txt", "w") as f:
        f.write("CLK_HZ %d\nFS_HZ %d\nCYC_LOG2 %d\nWIN_LOG2 %d\nSAMPLE_W %d\nDC_SHIFT %d\n"
                "UART_IN_BAUD %d\nUART_ESP_BAUD %d\nGAP_BITS %d\nDROP_RESYNC_MAX %d\nTEENSY_BIT_NS %d\n"
                "ESP_BIT_NS %d\nT_END_NS %d\n" % (
                    e.clk_hz, e.fs_hz, e.cyc_log2, e.win_log2, e.sample_w, e.dc_shift,
                    e.uart_in_baud, e.uart_esp_baud, e.gap_bits, e.drop_resync_max, e.in_bit_ns,
                    esp_bit_ns(e), int(sc.t_end * 1e9)))
    with open(base + "_exp.txt", "w") as f:
        f.write("# %s: %s\n# format: model/gen_vectors.py docstring\n" % (sc.name, sc.desc))
        f.write("\n".join(g.core.out) + "\n")


# ---------------------------------------------------------------------------
# Checks
# ---------------------------------------------------------------------------

def ck(name, ok, detail=""):
    return (name, bool(ok), detail)


def closed_window(g, w, e):
    """True if the relay was closed for every sample of window w and one plant
    segment covers it (window = the n_win samples ending at w['n'])."""
    s = g.core.samples
    lo = w["n"] - e.n_win + 1
    if lo < 0:
        return False, None
    t_lo, t_hi = s[lo][1], s[w["n"]][1]
    for n in range(lo, w["n"] + 1):
        if not g.by_tvalid[s[n][1]][1]:
            return False, None
    return True, (t_lo - g.voff, t_hi - g.voff)


def acc_checks(sc, g, tol_rms=0.005, tol_p=0.01, tol_s=0.005, t_from=0.0, f_true=None):
    """Window RMS, P and S vs the ideal values of the plant (closed, single-segment
    windows starting after t_from). Returns checks and max errors."""
    e, pl = sc.e, sc.plant
    err = dict(v=0.0, ia=0.0, ib=0.0, p=0.0, s=0.0)
    n_win = 0
    for w in g.core.windows:
        ok, span = closed_window(g, w, e)
        if not ok or span[0] * 1e-9 < t_from:
            continue
        i0, i1 = pl.seg_i(span[0] * 1e-9), pl.seg_i(span[1] * 1e-9)
        if i0 != i1:
            continue
        sg = pl.s[i0]
        vi = [sg["v"] * 1000, sg["ia"] * 1000, sg["ib"] * 1000]
        for ch, key in enumerate(("v", "ia", "ib")):
            if vi[ch] > 0:
                err[key] = max(err[key], abs(w["rms"][ch] / vi[ch] - 1))
        s_id = vi[0] * vi[1]
        p_id = s_id * math.cos(sg["th_a"])
        if s_id > 0:
            err["p"] = max(err["p"], abs(w["P"] - p_id) / abs(p_id))
            err["s"] = max(err["s"], abs(w["S"] / s_id - 1))
        n_win += 1
    out = [ck("windows checked vs ideal", n_win > 0, "%d" % n_win),
           ck("RMS vs ideal <= %.2f %%" % (100 * tol_rms), max(err["v"], err["ia"], err["ib"]) <= tol_rms,
              "V %.4f %%, IA %.4f %%, IB %.4f %%" % (100 * err["v"], 100 * err["ia"], 100 * err["ib"]))]
    if tol_p:
        out.append(ck("P vs ideal <= %.2f %%" % (100 * tol_p), err["p"] <= tol_p, "%.4f %%" % (100 * err["p"])))
    if tol_s:
        out.append(ck("S vs ideal <= %.2f %%" % (100 * tol_s), err["s"] <= tol_s, "%.4f %%" % (100 * err["s"])))
    return out, err


# Core quantisation bounds (SPEC 6.2: 1 mV / 1 mA rounding). Per sample
# |c - c_float| <= 0.5 (rounding) + GAIN/2^16 * (0.5 + 1/16) (rounded old dc and
# its dead zone), with the largest GAIN default (IA/IB 105 600: 1.41 LSB);
# window RMS adds 0.5 for its own rounding.
C_ERR = 0.5 + max(P.RST_GAIN_V, P.RST_GAIN_IA, P.RST_GAIN_IB) / 65536 * (0.5 + 1 / 16)
RMS_ERR = C_ERR + 0.5


def float_checks(g, rel_ps=None):
    """Fixed vs float twin of the same chain: RMS within RMS_ERR LSB, P and S within
    the rounding bound C_ERR*(V+I), E within the sum of the per-block bounds.
    rel_ps: also require |dP|, |dS| <= rel_ps * S for windows with load (T02, T03)."""
    c, e = g.core, g.core.e
    d_rms = d_p = d_s = d_rel = 0.0
    for w in c.windows:
        rv, ri = w["rms_f"][0], w["rms_f"][1]
        for ch in range(3):
            d_rms = max(d_rms, abs(w["rms"][ch] - w["rms_f"][ch]))
        d_p = max(d_p, abs(w["P"] - w["P_f"]) / (C_ERR * (rv + ri + 1) + 0.5))
        d_s = max(d_s, abs(w["S"] - w["S_f"]) / (RMS_ERR * (rv + ri + RMS_ERR)))
        if rel_ps and w["relay"] and ri > 100:
            d_rel = max(d_rel, abs(w["P"] - w["P_f"]) / w["S_f"], abs(w["S"] - w["S_f"]) / w["S_f"])
    for b in c.blocks:
        for ch in range(3):
            d_rms = max(d_rms, abs(b["rms"][ch] - b["rms_f"][ch]))
    e_bound = sum(e.n_blk * (C_ERR * (b["rms_f"][0] + b["rms_f"][1] + 1)) * (1 + b["d"] / e.n_blk) * b["kd"]
                  / (3.6e6 * e.fs_hz) + 2 * b["kd"] * 2.0 ** -P.E_FRAC for b in c.blocks)
    d_e = abs(c.E / (1 << P.E_FRAC) - c.Ef) / max(e_bound, 1e-30)
    out = [ck("fixed vs float RMS <= %.2f LSB" % RMS_ERR, d_rms <= RMS_ERR, "max %.3f LSB" % d_rms),
           ck("fixed vs float P, S within rounding bound", d_p <= 1 and d_s <= 1,
              "P %.2f, S %.2f of bound" % (d_p, d_s)),
           ck("fixed vs float E within rounding bound", d_e <= 1, "%.3f of bound" % d_e)]
    if rel_ps:
        out.append(ck("fixed vs float P, S <= %.2f %% of S (SPEC 6.2)" % (100 * rel_ps), d_rel <= rel_ps,
                      "%.4f %%" % (100 * d_rel)))
    return out, dict(rms=d_rms, p=d_p, s=d_s, e=d_e, rel=d_rel)


def trips_of(g):
    return g.core.trips


def no_trip(g):
    return ck("no trip", not g.core.trips, "%d trips" % len(g.core.trips))


def closed_at(g, t_s):
    """Relay state the plant saw for the first frame at or after t_s."""
    t = t_s * 1e9
    for fr in g.frames:
        if fr[1] >= t:
            return fr[3]
    return None


def sample_at(g, t_s):
    """Index of the first accepted sample whose frame starts at or after t_s."""
    t = t_s * 1e9 + g.voff
    for s in g.core.samples:
        if s[1] >= t:
            return s[0]
    return None


def over_ioc(g, n):
    s = g.core.samples[n]
    blk = n // g.core.e.n_blk
    thr = g.core.blocks[blk - 1]["thr"]["ioc"] if blk > 0 else P.IOC_THR_RST
    return abs(s[2][1]) > thr or bool(s[4] >> 1 & 1)


def transitions(g):
    return [(f[2], f[3]) for f in g.core.fsm_log]


# ---------------------------------------------------------------------------
# Scenarios (SPEC 7 table)
# ---------------------------------------------------------------------------

def t_on(e):
    return t_close_est(e) + 0.3


def mk_T01(e=P.Elab(), name="T01"):
    n_close = e.n_win + P.RST_START_DLY * e.n_blk - 1

    def ex(sc, g):
        fl = g.core.fsm_log
        tr = transitions(g)
        n_cl = [f[0] for f in fl if f[3] == P.ST_CLOSED]
        first_relay = [fr[2] for fr in g.frames if fr[3]]
        return [ck("INIT->WAIT_V at first window end", fl and fl[0][:1] == (e.n_win - 1,)
                   and tr[0] == (P.ST_INIT, P.ST_WAIT_V), str(fl[:1])),
                ck("closes at 16 V unloaded after START_DLY blocks", n_cl[:1] == [n_close],
                   "closed at n=%s, expected %d" % (n_cl[:1], n_close)),
                ck("relay open before that", all(not fr[3] for fr in g.frames if fr[2] and fr[2] <= g.core.samples[n_close][1])),
                ck("12 V loaded: no UV trip", no_trip(g)[1] and g.core.st == P.ST_CLOSED)]
    pl = Plant([(0.0, dict(v=12.0, v_open=16.0, ia=1.0))])   # 16 V / 12 V ASSUMED (SPEC 9.2)
    return Scn(name, "power-up, 16 V unloaded / 12 V loaded, 1 A", e, t_on(e) + 1.0, pl, expect=ex)


def mk_T02(e=P.Elab(), name="T02"):
    def ex(sc, g):
        a, err = acc_checks(sc, g)
        return a + float_checks(g, rel_ps=1e-3)[0][3:] + [no_trip(g), ck("relay closed", g.core.st == P.ST_CLOSED)]
    return Scn(name, "normal 12 V, 1 A, PF 1", e, t_on(e) + 2.0 + e.n_win * e.sample_ns * 2e-9,
               Plant([(0.0, dict(v=12.0, ia=1.0))]), expect=ex)


def mk_T03(e=P.Elab(), name="T03"):
    def ex(sc, g):
        a, err = acc_checks(sc, g)
        return a + float_checks(g, rel_ps=1e-3)[0][3:] + [no_trip(g)]
    return Scn(name, "PF 0.5 lagging, 12 V, 1.75 A", e, t_on(e) + 2.0,
               Plant([(0.0, dict(v=12.0, ia=1.75, th_a=math.pi / 3))]), expect=ex)


def mk_T04(factor, name, e=P.Elab()):
    ts = t_on(e)

    def ex(sc, g):
        if factor < 1.5:
            return [no_trip(g)]
        n0 = sample_at(g, ts)
        b0 = n0 // e.n_blk
        tr = trips_of(g)
        okn = [blk_end_n(e, b0), blk_end_n(e, b0 + 1)]
        return [ck("one SOC trip", len(tr) == 1 and tr[0][2] == P.FC_SOC, str(tr)),
                ck("trip in 1-2 blocks", tr and tr[0][0] in okn, "n=%s, allowed %s" % (tr[0][0] if tr else None, okn)),
                ck("LOCKOUT", g.core.st == P.ST_LOCKOUT)]
    i = factor * P.RST_I_NOM / 1000
    return Scn(name, "overload %.1fx I_NOM" % factor, e, ts + 1.0,
               Plant([(0.0, dict(ia=1.0)), (ts, dict(ia=i))]), expect=ex)


def mk_T05(e=P.Elab(), name="T05", clip=False):
    ts = t_on(e)

    def ex(sc, g):
        c = g.core
        n0 = sample_at(g, ts)
        n_exp = next(n for n in range(n0 + 1, len(c.samples)) if over_ioc(g, n) and over_ioc(g, n - 1))
        tr = trips_of(g)
        out = [ck("one trip, IOC", len(tr) == 1 and tr[0][2] == P.FC_IOC, str(tr)),
               ck("IOC at the 2nd over-threshold sample", tr and tr[0][0] == n_exp,
                  "n=%s expected %d" % (tr[0][0] if tr else None, n_exp)),
               ck("first fault IOC, LOCKOUT", c.first == P.FC_IOC and c.st == P.ST_LOCKOUT),
               ck("UV later in latch only", c.latch >> P.FB_UV & 1 and c.first == P.FC_IOC, "latch=0x%02x" % c.latch)]
        if clip:
            s = c.samples[n_exp]
            out.append(ck("IOC by the clip flag alone", s[4] >> 1 & 1 and abs(s[2][1]) <= c.thr["ioc"],
                          "c_ia=%d thr=%d" % (s[2][1], c.thr["ioc"])))
        return out
    cmds = []
    i_short = 10.0
    if clip:                         # threshold above the ADC rail: only the clip flag can trip
        # IOC_THR = I_NOM 4 A x 16 x sqrt 2 = 90.5 A pk, above the 52.8 A pk rail of IA
        cmds = [(t_close_est(e) - 0.6, P.OP_WRITE, P.A_I_NOM, 4000, "ok"),
                (t_close_est(e) - 0.5, P.OP_WRITE, P.A_IOC_K, 0xFFFF, "ok")]
        i_short = 45.0               # 63.6 A pk, beyond the 52.8 A pk rail (test choice)
    return Scn(name, "short %g A, V collapses to 3 V%s" % (i_short, ", clipped" if clip else ""), e,
               ts + 0.5, Plant([(0.0, dict(ia=1.0)), (ts, dict(v=3.0, ia=i_short))]), cmds=cmds, expect=ex)


def mk_T06(kind, name, e=P.Elab()):
    ts = t_on(e)

    def ex(sc, g):
        if kind != "0.7":
            return [no_trip(g)]
        b0 = sample_at(g, ts) // e.n_blk
        tr = trips_of(g)
        okn = [blk_end_n(e, b0 + 2), blk_end_n(e, b0 + 3)]
        return [ck("one MM trip", len(tr) == 1 and tr[0][2] == P.FC_MM, str(tr)),
                ck("MM after 3-4 blocks", tr and tr[0][0] in okn, "n=%s allowed %s" % (tr[0][0] if tr else None, okn))]
    if kind == "0.7":
        segs = [(0.0, dict(ia=1.0)), (ts, dict(ia=1.0, ib=0.7))]
    elif kind == "0.85":
        segs = [(0.0, dict(ia=1.0)), (ts, dict(ia=1.0, ib=0.85))]
    else:
        segs = [(0.0, dict(ia=0.1)), (ts, dict(ia=0.1, ib=0.0))]
    return Scn(name, "imbalance IB = %s" % ("0, IA = 100 mA" if kind == "floor" else kind + " IA"),
               e, ts + 1.0, Plant(segs), expect=ex)


def mk_sag(v_frac, name, code, e=P.Elab()):
    """4 sags/swells of 0.5 s, 6 s apart: UV/OV, reclose, 4th -> LOCKOUT (T07, T08)."""
    ts = t_on(e)
    v_ev = v_frac * P.RST_V_NOM / 1000
    starts = [ts + 6.0 * i for i in range(4)]
    segs = [(0.0, dict(v=12.0))]
    for s in starts:
        segs += [(s, dict(v=v_ev)), (s + 0.5, dict(v=12.0))]

    def ex(sc, g):
        c = g.core
        tr = trips_of(g)
        out = [ck("4 trips, all %s" % P.FC_NAMES[code], len(tr) == 4 and all(t[2] == code for t in tr), str(tr))]
        for i, s in enumerate(starts[:len(tr)]):
            b0 = sample_at(g, s) // e.n_blk
            okn = [blk_end_n(e, b0 + 4), blk_end_n(e, b0 + 5)]
            out.append(ck("trip %d after 5-6 blocks" % (i + 1), tr[i][0] in okn, "n=%d allowed %s" % (tr[i][0], okn)))
        recl = [f for f in c.fsm_log if f[2] == P.ST_TRIP_AR and f[3] == P.ST_CLOSED]
        out.append(ck("3 recloses", len(recl) == 3, str(len(recl))))
        for i, f in enumerate(recl):
            br = sample_at(g, starts[i] + 0.5) // e.n_blk
            okn = [blk_end_n(e, br + P.RST_RECLOSE_DLY - 1), blk_end_n(e, br + P.RST_RECLOSE_DLY)]
            out.append(ck("reclose %d, %d blocks after recovery" % (i + 1, P.RST_RECLOSE_DLY), f[0] in okn,
                          "n=%d allowed %s, rc=%d" % (f[0], okn, f[6])))
        out.append(ck("4th -> LOCKOUT", c.st == P.ST_LOCKOUT and c.fsm_log[-1][2:4] == (P.ST_CLOSED, P.ST_LOCKOUT)))
        return out
    return Scn(name, "%s to %d %% of V_NOM, 4 times" % ("sag" if v_frac < 1 else "swell", round(100 * v_frac)),
               e, starts[-1] + 1.0, Plant(segs), expect=ex)


def mk_T08b(e=P.Elab(), name="T08b"):
    ts = t_on(e)

    def ex(sc, g):
        return [no_trip(g)]
    return Scn(name, "swell to 120 % of V_NOM, 2 s", e, ts + 2.5,
               Plant([(0.0, dict(v=12.0)), (ts, dict(v=1.2 * P.RST_V_NOM / 1000)), (ts + 2.0, dict(v=12.0))]),
               expect=ex)


def mk_T09(kind, name, e=P.Elab()):
    ts = t_on(e)
    tau = (1 << e.dc_shift) * e.sample_ns * 1e-9
    if kind == "ramp":
        # tracking lag = slope x tau = 120 counts/s x 0.64 s = 77 counts; on IA/IB that is
        # 77 x 1.611 mA = 124 mA DC on 1 A RMS: d^2/2I^2 = 0.77 % (V: 0.002 %). Tolerance 1 %.
        dc = lambda t: 1200.0 * min(max((t - ts) / 10.0, 0.0), 1.0)
        t_end, tol, t_from = ts + 12.0, 0.01, 0.0
    else:
        dc = lambda t: 1000.0 if t >= ts else 0.0
        t_end, tol, t_from = ts + 3 * tau + 1.0, 0.01, ts + 3 * tau

    def ex(sc, g):
        a, err = acc_checks(sc, g, tol_rms=tol, tol_p=0, tol_s=0, t_from=t_from)
        return a + [no_trip(g)]
    return Scn(name, "DC %s on all channels" % ("ramp 1200 counts / 10 s" if kind == "ramp" else "step 1000 counts"),
               e, t_end, Plant([(0.0, dict(ia=1.0))], dc=dc), expect=ex)


def mk_T10(e=P.Elab(), name="T10", n=1_000_000):
    def ex(sc, g):
        return [no_trip(g), ck("%d samples" % n, len(g.core.samples) >= n, str(len(g.core.samples)))]
    return Scn(name, "noise 4 LSB RMS (12-bit ADC), %d samples" % n, e,
               (t0_ns(e) + (n - 1) * e.sample_ns + frame_valid_off(e)) * 1e-9,
               Plant([(0.0, dict(ia=1.0))]), noise=4.0, expect=ex)


def mk_T11(e=P.Elab(), name="T11"):
    def ex(sc, g):
        c = g.core
        z = all(w["rms"] == [0, 0, 0] and w["P"] == 0 and w["S"] == 0 for w in c.windows)
        return [ck("RMS, P, S = 0", z and c.windows), ck("E = 0", c.E == 0 and all(b["E"] == 0 for b in c.blocks)),
                ck("relay never closes", all(f[3] != P.ST_CLOSED for f in c.fsm_log) and c.st == P.ST_WAIT_V),
                ck("UV active, no IOC/SOC/MM", c.req[P.FB_UV] and not any(c.req[b] for b in (P.FB_IOC, P.FB_SOC, P.FB_MM))
                   and all(b["req"] & 0b111 == 0 for b in c.blocks))]
    return Scn(name, "zero input (mid-scale), no noise", e, 2.0,
               Plant([(0.0, dict(v=0.0, ia=0.0))]), noise=0.0, expect=ex)


def mk_T12(e=P.Elab(), name="T12"):
    ts = t_on(e)
    k1, k5, k200 = frame_k(e, ts + 0.2), frame_k(e, ts + 0.5), frame_k(e, ts + 1.0)
    drops = [k1] + list(range(k5, k5 + 5)) + list(range(k200, k200 + 200))

    def ex(sc, g):
        c = g.core
        tr = trips_of(g)
        db = sorted(b["d"] for b in c.blocks if b["d"])
        recl = [f for f in c.fsm_log if f[2] == P.ST_TRIP_AR and f[3] == P.ST_CLOSED]
        p_id = 12.0 * 1.0 * 1e6                                   # uW, plant of this test
        de_err = [abs(b["de"] / (1 << P.E_FRAC) / (p_id * (e.n_blk + b["d"]) / e.fs_hz / 3.6e6) - 1)
                  for b in c.blocks if b["d"]]
        return [ck("DROPPED = 6 (200-frame gap not counted: link lost)", c.dropped == 6, str(c.dropped)),
                ck("blocks with drops: 1 and 5", db == [1, 5], str(db)),
                # vs the ideal plant P: compensation error of the 5-drop block at its phase ~0.42 %
                # + block P noise (10.5 mA per sample at 31.25 mV/A: 0.09 % 1 sigma) x 3 -> 0.75 %
                ck("dE of those blocks = P x (N + drops) x Ts within 0.75 %", de_err and max(de_err) < 0.0075,
                   ", ".join("%.3f %%" % (100 * x) for x in de_err)),
                ck("one LINK trip -> TRIP_AR", len(tr) == 1 and tr[0][2] == P.FC_LINK, str(tr)),
                ck("LINK trip LINK_TO_US after the last frame",
                   tr and abs(tr[0][1] - (g.core.samples[tr[0][0]][1] + P.RST_LINK_TO_US * 1000)) < 1000),
                ck("auto-reclose, CLOSED at the end", len(recl) == 1 and c.st == P.ST_CLOSED)]
    return Scn(name, "dropped frames 1, 5, 200", e, ts + 1.0 + 5.5, Plant([(0.0, dict(ia=1.0))]),
               drops=drops, expect=ex)


def aligned_k(e, drops, t_s, off):
    """First frame at or after t_s that, if accepted, is sample 'off' of its block."""
    k = frame_k(e, t_s)
    while (k - sum(1 for d in drops if d < k)) % e.n_blk != off:
        k += 1
    return k


def mk_T12j(e, name):
    """T20 drops builds (D26, D30): T12's drops (1 frame, a 200-frame link loss) plus, with
    the link up, (B) m_b missing frames and SEQ jumps of 30, 30 and 250 in one block, so
    d_blk saturates and d_blk + drop exceeds 2^CYC_LOG2 + 200, and (C) m_c missing frames
    and a SEQ jump of 220 in one block. Jumps above DROP_RESYNC_MAX are resyncs."""
    ts = t_on(e)
    n = e.n_blk
    # frames that may be missing with the link up: gap < LINK_TO_US - 20 us (ambiguity margin)
    m_max = (P.RST_LINK_TO_US * 1000 - 20_000) // e.sample_ns - 1
    m_b, m_c = min(10, m_max), min(5, m_max)
    drops = [frame_k(e, ts + 0.2)]
    kb = aligned_k(e, drops, ts + 0.4, 2)
    drops += list(range(kb, kb + m_b))
    jumps = {kb + m_b + 2: 30, kb + m_b + 4: 30, kb + m_b + 6: 250}
    kc = aligned_k(e, drops, ts + 0.7, 2)
    drops += list(range(kc, kc + m_c))
    jumps[kc + m_c + 3] = 220
    k200 = frame_k(e, ts + 1.0)
    drops += list(range(k200, k200 + 200))
    big = [j for j in jumps.values() if j > e.drop_resync_max]
    n_drop = 1 + m_b + m_c + sum(j for j in jumps.values() if j <= e.drop_resync_max)
    d_exp = sorted([1, min(m_b + 60 + (250 if e.drop_resync_max >= 250 else 0), n),
                    min(m_c + (220 if e.drop_resync_max >= 220 else 0), n)])
    blk_s = n * e.sample_ns * 1e-9

    def ex(sc, g):
        c = g.core
        tr = trips_of(g)
        db = sorted(b["d"] for b in c.blocks if b["d"])
        recl = [f for f in c.fsm_log if f[2] == P.ST_TRIP_AR and f[3] == P.ST_CLOSED]
        # float twin over the same accepted samples: missing frames inside a 1/2- or 1-cycle
        # block make them span a partial cycle, so the plant's ideal P is not the reference here
        de_err = [abs(b["de"] / (1 << P.E_FRAC) / (b["p_f"] * (e.n_blk + b["d"]) / e.fs_hz / 3.6e6) - 1)
                  for b in c.blocks if b["d"]]
        return [ck("DROPPED = %d (link-loss gap not counted)" % n_drop, c.dropped == n_drop, str(c.dropped)),
                ck("RESYNC = %d (jumps > %d)" % (len(big), e.drop_resync_max), c.resync == len(big), str(c.resync)),
                ck("blocks with drops %s (2^CYC_LOG2 = %d saturates)" % (d_exp, n), db == d_exp, str(db)),
                ck("dE of those blocks = float twin x (1 + d/N) within 0.5 %", de_err and max(de_err) < 0.005,
                   ", ".join("%.3f %%" % (100 * x) for x in de_err)),
                ck("one LINK trip -> TRIP_AR", len(tr) == 1 and tr[0][2] == P.FC_LINK, str(tr)),
                ck("auto-reclose, CLOSED at the end", len(recl) == 1 and c.st == P.ST_CLOSED)]
    return Scn(name, "drops, SEQ jumps 30/30/250 and 220 (resync above %d)" % e.drop_resync_max, e,
               ts + 1.0 + 200 * e.sample_ns * 1e-9 + (P.RST_RECLOSE_DLY + 20) * blk_s + 0.1,
               Plant([(0.0, dict(ia=1.0))]), drops=drops, seqjumps=jumps, expect=ex)


def mk_T13(e=P.Elab(), name="T13"):
    ts = t_on(e)
    ks = [frame_k(e, ts + 0.05 * i) for i in range(7)]
    fx = {ks[0]: dict(flip=[(4, 3)]),
          ks[1]: dict(flip=[(2, 0), (6, 7)]),
          ks[2]: dict(flip=[(1, 1), (3, 2), (7, 5)]),
          ks[3]: dict(sync=0x5A, a5=3),
          ks[4]: dict(trunc=5),
          ks[5]: dict(badstop=True),
          ks[6]: dict(flip=[(8, 0)])}

    def ex(sc, g):
        c = g.core
        acc = {s[1] for s in c.samples}
        intact = all(g.by_tvalid[s[1]][3] and list(s[5]) == g.by_tvalid[s[1]][2] for s in c.samples)
        nxt = all(g.frames[k + 1][2] in acc for k in ks)
        bad = all(g.frames[k][2] not in acc for k in ks)
        a5 = any(0xA5 in [x >> 8 for x in s[5]] + [x & 0xFF for x in s[5]] for s in c.samples)
        return [ck("CRC_ERR = 4", c.crc_err == 4, str(c.crc_err)),
                ck("FRAMING_ERR = 2", c.framing_err == 2, str(c.framing_err)),
                ck("DROPPED = 7", c.dropped == 7, str(c.dropped)),
                ck("bad frames rejected, next frame accepted", bad and nxt),
                ck("only intact samples reach the DSP", intact),
                ck("valid frames with 0xA5 in data accepted", a5),
                no_trip(g)]
    return Scn(name, "bit flips, 0xA5 in data, truncated, bad stop bit", e, ts + 0.6,
               Plant([(0.0, dict(ia=1.0))]), fx=fx, expect=ex)


def safe_press(e, t_s):
    """Press time >= t_s whose debounced pulse window holds no block end."""
    t0, voff = t0_ns(e), frame_valid_off(e)
    t = int(t_s * 1e9)
    while True:
        lo = t + (P.BTN_DEB_MS - 1) * 1_000_000 - 3_000
        hi = t + P.BTN_DEB_MS * 1_000_000 + amb_before_ns(e.clk_hz) + 2_000
        b = math.ceil(((lo - t0 - voff) / e.sample_ns + 1) / e.n_blk) - 1
        if t0 + blk_end_n(e, b) * e.sample_ns + voff > hi:
            return t * 1e-9
        t += 2_000_000


def mk_T14(e=P.Elab(), name="T14"):
    ts = t_on(e)
    i_ov = 1.6 * P.RST_I_NOM / 1000
    segs = [(0.0, dict(ia=1.0)), (ts, dict(ia=i_ov)), (ts + 0.3, dict(ia=1.0)),
            (ts + 3.5, dict(ia=i_ov)), (ts + 3.8, dict(ia=1.0))]
    glitch = safe_press(e, ts + 1.0)
    press = safe_press(e, ts + 1.5)
    btns = [(glitch, 0.001), (press, 0.030)]
    cmds = [(ts + 4.5, P.OP_WRITE, P.A_CMD, 1 << P.CMD_REARM, "ok")]

    def ex(sc, g):
        tr = transitions(g)
        exp = [(0, 1), (1, 2), (2, 4), (4, 1), (1, 2), (2, 4), (4, 1), (1, 2)]
        fl = g.core.fsm_log
        rearm_t = [f[1] for f in fl if f[2] == P.ST_LOCKOUT]
        return [ck("INIT,WAIT_V,CLOSED,LOCKOUT,(glitch ignored),WAIT_V,CLOSED,LOCKOUT,WAIT_V,CLOSED", tr == exp, str(tr)),
                ck("first faults SOC", [t[2] for t in trips_of(g)] == [P.FC_SOC, P.FC_SOC]),
                ck("button re-arm 16 ms after the press", rearm_t and rearm_t[0] == int(press * 1e9) + 16_000_000)]
    return Scn(name, "trip latch, button glitch, button and CMD re-arm", e, ts + 6.0, Plant(segs),
               btns=btns, cmds=cmds, expect=ex)


def cmd_w(t, addr, val):
    return (t, P.OP_WRITE, addr, val, "ok")


def spikes_at(times, amp=8.0, width=2.5):
    """Plant override: amp A instantaneous on IA and IB for 'width' sample periods
    from each time, whatever the relay state (a fault current while open)."""
    ts = 156.25e-6

    def ov(t, relay, v, a, b):
        for t0 in times:
            if t0 <= t < t0 + width * ts:
                return v, amp, amp
        return v, a, b
    return ov


def mk_T14b(e=P.Elab(), name="T14b"):
    """Trip FSM transitions not reached by T01-T19 (SPEC 8 item 13 coverage)."""
    rearm = 1 << P.CMD_REARM
    force = 1 << P.CMD_FORCE_TRIP
    cmds = [cmd_w(0.05, P.A_CTRL, P.RST_CTRL & ~(1 << P.CTRL_AUTO_START)),   # INIT -> LOCKOUT
            cmd_w(0.4, P.A_CMD, rearm), cmd_w(0.8, P.A_CMD, rearm),
            cmd_w(2.2, P.A_CMD, force), cmd_w(2.4, P.A_CMD, rearm),
            cmd_w(4.5, P.A_CMD, force), cmd_w(4.7, P.A_CMD, rearm),
            cmd_w(6.9, P.A_CMD, rearm), cmd_w(8.9, P.A_CMD, rearm),
            cmd_w(10.3, P.A_CMD, force), cmd_w(10.5, P.A_CMD, rearm), cmd_w(10.7, P.A_CMD, force),
            cmd_w(10.9, P.A_CMD, force), cmd_w(11.1, P.A_CMD, rearm | force), cmd_w(11.3, P.A_CMD, rearm),
            cmd_w(12.6, P.A_CTRL, P.RST_CTRL & ~(1 << P.CTRL_AUTO_RECLOSE))]
    segs = [(0.0, dict(ia=1.0))]
    for s in (3.8, 6.0, 8.2, 12.8):
        segs += [(s, dict(v=9.0)), (s + 0.5, dict(v=12.0))]
    W, C, L, A = P.ST_WAIT_V, P.ST_CLOSED, P.ST_LOCKOUT, P.ST_TRIP_AR
    exp = [(P.ST_INIT, L), (L, W), (W, L), (L, W), (W, C), (C, L), (L, W), (W, C), (C, A), (A, L),
           (L, W), (W, C), (C, A), (A, L), (L, W), (W, C), (C, A), (A, W), (W, C), (C, L), (L, W),
           (W, L), (L, W), (W, C), (C, L)]
    first = [P.FC_NONE, P.FC_NONE, P.FC_IOC, P.FC_NONE, P.FC_NONE, P.FC_TEST, P.FC_NONE, P.FC_NONE,
             P.FC_UV, P.FC_UV, P.FC_NONE, P.FC_NONE, P.FC_UV, P.FC_UV, P.FC_NONE, P.FC_NONE, P.FC_UV,
             P.FC_NONE, P.FC_NONE, P.FC_TEST, P.FC_NONE, P.FC_TEST, P.FC_NONE, P.FC_NONE, P.FC_UV]

    def ex(sc, g):
        fl = g.core.fsm_log
        tr = [(f[2], f[3]) for f in fl]
        return [ck("25 transitions as planned", tr == exp, str(tr)),
                ck("first fault after each", [f[4] for f in fl] == first, str([f[4] for f in fl])),
                ck("TRIP_AR -> LOCKOUT keeps UV, adds TEST/IOC to the latch",
                   fl[9][4] == P.FC_UV and fl[9][5] >> P.FB_TEST & 1 and fl[13][5] >> P.FB_IOC & 1)]
    return Scn(name, "trip FSM coverage: AUTO_START 0, hard fault in WAIT_V/TRIP_AR, FORCE_TRIP, "
               "re-arm in TRIP_AR, AUTO_RECLOSE 0", e, 13.6, Plant(segs, override=spikes_at([0.6, 6.7])),
               cmds=cmds, expect=ex, ff_check=False)


def mk_T14c(e=P.Elab(), name="T14c"):
    """rc clears after RC_CLR_BLKS blocks in CLOSED (SPEC 4.8, 60 s)."""
    ts = t_on(e)
    t2 = ts + 0.5 + P.RST_RECLOSE_DLY * e.n_blk * e.sample_ns * 1e-9 + \
        (P.RC_CLR_BLKS + 50) * e.n_blk * e.sample_ns * 1e-9
    segs = [(0.0, dict(ia=1.0)), (ts, dict(v=9.0)), (ts + 0.5, dict(v=12.0)),
            (t2, dict(v=9.0)), (t2 + 0.5, dict(v=12.0))]

    def ex(sc, g):
        fl = [f for f in g.core.fsm_log if f[2] in (P.ST_CLOSED, P.ST_TRIP_AR) and f[3] != P.ST_LOCKOUT]
        rcs = [(f[2], f[3], f[6]) for f in fl]
        C, A = P.ST_CLOSED, P.ST_TRIP_AR
        return [ck("trip rc 0, reclose rc 1, 60 s closed, trip rc 0 (cleared), reclose rc 1",
                   rcs == [(C, A, 0), (A, C, 1), (C, A, 0), (A, C, 1)], str(rcs))]
    return Scn(name, "reclose counter clears after 3000 blocks closed", e,
               t2 + 0.5 + (P.RST_RECLOSE_DLY + 20) * e.n_blk * e.sample_ns * 1e-9, Plant(segs),
               expect=ex, ff_check=False)


def mk_T15(e=P.Elab(), name="T15"):
    ts = t_on(e)
    b_s = math.ceil(frame_k(e, ts) / e.n_blk)
    n_uv = blk_end_n(e, b_s + P.RST_UV_DLY - 1)
    t_sag = frame_t(e, b_s * e.n_blk) - 1e-6
    t_sp0, t_sp1 = frame_t(e, n_uv - 1) - 1e-6, frame_t(e, n_uv) + 1e-6

    def spike(t, relay, v, a, b):
        if relay and t_sp0 <= t <= t_sp1:
            return v, 8.0, 8.0
        return v, a, b

    def ex(sc, g):
        c = g.core
        tr = trips_of(g)
        return [ck("trip at the frame where IOC and UV both qualify", tr and tr[0][0] == n_uv,
                   "n=%s expected %d" % (tr[0][0] if tr else None, n_uv)),
                ck("UV request in the same frame", c.blocks[b_s + P.RST_UV_DLY - 1]["req"] >> P.FB_UV & 1),
                ck("first fault IOC", tr and tr[0][2] == P.FC_IOC),
                ck("latch IOC and UV", c.latch >> P.FB_IOC & 1 and c.latch >> P.FB_UV & 1, "0x%02x" % c.latch)]
    return Scn(name, "IOC and UV qualify in the same frame", e, ts + 0.5,
               Plant([(0.0, dict(ia=1.0)), (t_sag, dict(v=9.0))], override=spike), expect=ex)


def mk_T16(e=P.Elab(), name="T16"):
    tc = t_close_est(e)
    blk_s = e.n_blk * e.sample_ns * 1e-9
    t_demo = tc + 1000 * blk_s + 0.3
    t_stat = t_demo + 50 * blk_s
    t_rst = t_stat + 10 * blk_s
    t_end = t_rst + 30 * blk_s
    cmds = [(t_demo, P.OP_WRITE, P.A_DEMO_K, 1000, "ok"),
            (t_stat, P.OP_READ, P.A_STATUS, 0, "ok"),
            (t_rst, P.OP_WRITE, P.A_CMD, 1 << P.CMD_ENERGY_RST, "ok")]

    def ex(sc, g):
        c = g.core
        kc = next(f[0] for f in c.fsm_log if f[3] == P.ST_CLOSED) // e.n_blk   # block that closed
        b0, b1 = c.blocks[kc + 1], c.blocks[kc + 1000]
        e_fix = (b1["E"] - c.blocks[kc]["E"]) / (1 << P.E_FRAC)
        e_id = 30.0 * 1000 * e.n_blk / e.fs_hz / 3.6           # mWh
        e_fl = b1["E_f"] - c.blocks[kc]["E_f"]
        kd = sample_at(g, t_demo) // e.n_blk + 1
        de1 = sum(b["de"] for b in c.blocks[kd - 41:kd - 1]) / 40
        dek = sum(b["de"] for b in c.blocks[kd + 1:kd + 41]) / 40
        st = [r for r in c.replies if r[2] == P.A_STATUS]
        t_x = [r[1] for r in c.replies if r[2] == P.A_CMD][0]      # ENERGY_RST executed
        kr = next(b["k"] for b in c.blocks if b["t"] > t_x)
        after = [b["E"] for b in c.blocks if b["t"] > t_x]
        return [ck("1000 blocks at 30 W vs ideal <= 0.5 %", abs(e_fix / e_id - 1) <= 0.005,
                   "%.4f mWh vs %.4f (%.4f %%)" % (e_fix, e_id, 100 * (e_fix / e_id - 1))),
                ck("fixed vs float <= 0.01 %", abs(e_fix / e_fl - 1) <= 1e-4, "%.6f %%" % (100 * (e_fix / e_fl - 1))),
                ck("DEMO_K = 1000 -> dE x1000 (+-1 %)", abs(dek / de1 / 1000 - 1) < 0.01, "x%.2f" % (dek / de1)),
                ck("demo flag in STATUS", st and st[0][4] >> P.STB_DEMO & 1),
                ck("ENERGY_RST -> 0, then counts again", after and after[0] > 0 and
                   after[0] <= max(b["de"] for b in c.blocks[kr:kr + 3]) and kr > 0),
                ck("E_SAT clear (saturation: energy_acc unit test)", not c.e_sat)]
    return Scn(name, "energy: 30 W x 1000 blocks, DEMO_K, ENERGY_RST", e, t_end,
               Plant([(0.0, dict(v=15.0, ia=2.0))]), cmds=cmds, expect=ex)


def mk_T17(e=P.Elab(), name="T17"):
    t = 0.3
    cmds = []
    exp = []                            # (index into valid replies, addr, status, value or None)

    def add(op, addr, data=0, kind="ok", st=None, val=None):
        nonlocal t
        cmds.append((t, op, addr, data, kind))
        if kind == "ok" and op in (P.OP_READ, P.OP_WRITE):
            exp.append((addr, st, val))
        t += 0.002
    lto = lambda v: min(max(v, e.link_to_min_us), P.LINK_TO_MAX_US)   # D31 clamp
    for a in list(range(0x00, 0x52)) + [0xFF]:
        if a in P.REGS:
            name_, w, rst, acc = P.REGS[a]
            add(P.OP_READ, a, st=P.RS_OK, val=rst if acc in ("RW", "WO") or name_ == "ID" else None)
        else:
            add(P.OP_READ, a, st=P.RS_BAD_ADDR, val=0)
    add(P.OP_WRITE, P.A_FAULT_EN, 0, st=P.RS_OK, val=0)
    for a, (name_, w, rst, acc) in sorted(P.REGS.items()):
        if acc != "RW" or name_ == "FAULT_EN":
            continue
        m = (1 << w) - 1
        if name_ == "LINK_TO_US":
            m = lto(m)
        add(P.OP_WRITE, a, 0xFFFF_FFFF, st=P.RS_OK, val=m)
        add(P.OP_READ, a, st=P.RS_OK, val=m)
        add(P.OP_WRITE, a, rst, st=P.RS_OK, val=rst)
    # LINK_TO_US range (D31): below / at / above both bounds, read-back of the clamped value
    lo = e.link_to_min_us
    for v in (0, 1, lo - 1, lo, lo + 1, P.LINK_TO_MAX_US - 1, P.LINK_TO_MAX_US, P.LINK_TO_MAX_US + 1, 0x1_0000 + 500):
        add(P.OP_WRITE, P.A_LINK_TO_US, v, st=P.RS_OK, val=lto(v & 0xFFFF))
        add(P.OP_READ, P.A_LINK_TO_US, st=P.RS_OK, val=lto(v & 0xFFFF))
    add(P.OP_WRITE, P.A_LINK_TO_US, P.RST_LINK_TO_US, st=P.RS_OK, val=P.RST_LINK_TO_US)
    add(P.OP_WRITE, P.A_CMD, 0, st=P.RS_OK, val=0)
    add(P.OP_WRITE, P.A_FAULT_EN, 0xFFFF_FFFF, st=P.RS_OK, val=P.RST_FAULT_EN)
    for a in (P.A_ID, P.A_V_RMS, P.A_FRAMES_OK, P.A_STATUS, P.A_RESYNC):
        add(P.OP_WRITE, a, 0x1234, st=P.RS_READ_ONLY, val=0)
    for a in (0x06, 0x21, 0xFF):
        add(P.OP_WRITE, a, 0x1234, st=P.RS_BAD_ADDR, val=0)
    add(P.OP_READ, P.A_ID, kind="badcrc")
    add(0x00, P.A_ID)                   # unknown OP, valid CRC
    add(P.OP_READ, P.A_CMD_ERR, st=P.RS_OK, val=2)
    add(P.OP_READ, P.A_ID, kind="trunc")
    t += 0.012                          # > CMD_GAP_MS: the truncated command is dropped
    add(P.OP_READ, P.A_ID, st=P.RS_OK, val=P.RST_ID)

    def ex(sc, g):
        rep = g.core.replies
        bad = [(i, r, x) for i, (r, x) in enumerate(zip(rep, exp))
               if r[2] != x[0] or r[3] != x[1] or (x[2] is not None and r[4] != x[2])]
        return [ck("one reply per valid command", len(rep) == len(exp), "%d replies, %d expected" % (len(rep), len(exp))),
                ck("reset values, read-back, RO -> 2, unknown -> 1", not bad, str(bad[:3])),
                ck("CMD_ERR = 2", g.core.cmd_err == 2, str(g.core.cmd_err))]
    return Scn(name, "registers: reset values, read-back, RO/unknown, bad CRC", e, t + 0.05,
               Plant([(0.0, dict(ia=1.0))]), cmds=cmds, expect=ex, ff_check=False)


def mk_T18(e=P.Elab(), name="T18"):
    ts = t_on(e)
    t_now = ts + 0.3
    segs = [(0.0, dict(ia=1.0)), (ts + 2.0, dict(ia=1.6 * P.RST_I_NOM / 1000)), (ts + 2.3, dict(ia=1.0))]
    cmds = [(t_now, P.OP_WRITE, P.A_CMD, 1 << P.CMD_TEL_NOW, "ok")]

    def ex(sc, g):
        c = g.core
        pk = c.packets
        win_ns = e.n_win * e.sample_ns
        cmd_t = [r[1] for r in c.replies][0]
        tn = [p for p in pk if p[1] >= cmd_t][:1]
        ev = [p for p in pk if p[2]]
        trip_t = c.trips[0][1] if c.trips else None
        inter = [p for p in pk if not p[2] and p not in tn]
        due_ok = all(0 <= p[1] - (p[1] // 1_000_000_000) * 1_000_000_000 <= win_ns for p in inter)
        crc_ok = all(crc8(p[3][:43]) == p[3][43] for p in pk)
        seq_ok = [p[3][2] for p in pk] == list(range(len(pk)))
        return [ck("interval packets within one window after each %d ms" % P.RST_TEL_INT_MS,
                   len(inter) >= 3 and due_ok, "%d packets" % len(inter)),
                ck("TEL_NOW packet right after the reply (< 5 ms)", tn and 0 < tn[0][1] - cmd_t < 5_000_000),
                ck("trip event packet within 5 ms, event bit", ev and trip_t is not None and
                   0 <= ev[0][1] - trip_t < 5_000_000 and ev[0][3][31] >> P.STB_EVENT & 1),
                ck("TSEQ +1 per packet, CRC ok", seq_ok and crc_ok)]
    return Scn(name, "telemetry: interval, TEL_NOW, trip event", e, ts + 2.8, Plant(segs), cmds=cmds, expect=ex)


def mk_T19(e=P.Elab(), name="T19"):
    def ex(sc, g):
        # 0.49 % ripple (SPEC 6.3) + current noise per window (3 sigma 0.1 % at 31.25 mV/A)
        # + 1 mA rounding (0.05 % at 1 A): 0.64 % -> 0.7 %
        a, err = acc_checks(sc, g, tol_rms=0.007, tol_p=0, tol_s=0)
        return a + [no_trip(g)]
    return Scn(name, "49.5 Hz mains", e, t_on(e) + 4.0, Plant([(0.0, dict(ia=1.0))], f=49.5), expect=ex)


# ---------------------------------------------------------------------------
# Randomised-phase runs at 100 MHz (SPEC 7 R100, D34): T07 and T14 shortened to about
# 1 s by register writes (START_DLY 2, RECLOSE_DLY 5 blocks: test choices). The first
# frame phase, every command time and every button press are random (seeded); a draw
# the model flags as ambiguous is redrawn with the next seed (run_one).
# ---------------------------------------------------------------------------
R100_TRIES = 40


def r100_common(rng, e):
    t0 = 125_000 + rng.randrange(e.sample_ns)          # ns: any phase vs ticks and clock
    jit = lambda t: t + rng.uniform(0.0, 0.02)
    cmds = [cmd_w(jit(0.02), P.A_START_DLY, 2), cmd_w(jit(0.06), P.A_RECLOSE_DLY, 5)]
    return t0, jit, cmds


def mk_r100_T07(seed, e=P.Elab(), name="r100_T07"):
    rng = random.Random(seed)
    t0, jit, cmds = r100_common(rng, e)
    v_ev = 0.70 * P.RST_V_NOM / 1000
    dur, rd = 0.13, 5                                  # sag >= 6 blocks; RECLOSE_DLY written above
    starts = [jit(0.30 + 0.30 * i) for i in range(4)]
    segs = [(0.0, dict(v=12.0))]
    for s in starts:
        segs += [(s, dict(v=v_ev)), (s + dur, dict(v=12.0))]

    def ex(sc, g):
        c = g.core
        tr = trips_of(g)
        out = [ck("4 trips, all UV", len(tr) == 4 and all(t[2] == P.FC_UV for t in tr), str(tr))]
        for i, s in enumerate(starts[:len(tr)]):
            b0 = sample_at(g, s) // e.n_blk
            okn = [blk_end_n(e, b0 + 4), blk_end_n(e, b0 + 5)]
            out.append(ck("trip %d after 5-6 blocks" % (i + 1), tr[i][0] in okn, "n=%d allowed %s" % (tr[i][0], okn)))
        recl = [f for f in c.fsm_log if f[2] == P.ST_TRIP_AR and f[3] == P.ST_CLOSED]
        out.append(ck("3 recloses", len(recl) == 3, str(len(recl))))
        for i, f in enumerate(recl):
            br = sample_at(g, starts[i] + dur) // e.n_blk
            okn = [blk_end_n(e, br + rd - 1), blk_end_n(e, br + rd)]
            out.append(ck("reclose %d, %d blocks after recovery" % (i + 1, rd), f[0] in okn,
                          "n=%d allowed %s, rc=%d" % (f[0], okn, f[6])))
        out.append(ck("4th -> LOCKOUT", c.st == P.ST_LOCKOUT and c.fsm_log[-1][2:4] == (P.ST_CLOSED, P.ST_LOCKOUT)))
        return out
    return Scn(name, "T07 at 100 MHz, random phase [seed %d]" % seed, e, starts[-1] + 0.3, Plant(segs),
               cmds=cmds, expect=ex, seed=seed, t0=t0, exact_times=True)


def mk_r100_T14(seed, e=P.Elab(), name="r100_T14"):
    rng = random.Random(seed)
    t0, jit, cmds = r100_common(rng, e)
    i_ov = 1.6 * P.RST_I_NOM / 1000
    o1, o2 = jit(0.30), jit(0.70)
    segs = [(0.0, dict(ia=1.0)), (o1, dict(ia=i_ov)), (o1 + 0.05, dict(ia=1.0)),
            (o2, dict(ia=i_ov)), (o2 + 0.05, dict(ia=1.0))]
    press = jit(0.50)
    btns = [(jit(0.42), 0.001), (press, 0.030)]
    cmds.append(cmd_w(jit(0.85), P.A_CMD, 1 << P.CMD_REARM))

    def ex(sc, g):
        tr = transitions(g)
        exp = [(0, 1), (1, 2), (2, 4), (4, 1), (1, 2), (2, 4), (4, 1), (1, 2)]
        rearm_t = [f[1] for f in g.core.fsm_log if f[2] == P.ST_LOCKOUT]
        return [ck("INIT,WAIT_V,CLOSED,LOCKOUT,(glitch ignored),WAIT_V,CLOSED,LOCKOUT,WAIT_V,CLOSED", tr == exp, str(tr)),
                ck("first faults SOC", [t[2] for t in trips_of(g)] == [P.FC_SOC, P.FC_SOC]),
                ck("button re-arm 16 ms after the press", rearm_t and rearm_t[0] == int(press * 1e9) + 16_000_000)]
    return Scn(name, "T14 at 100 MHz, random phase [seed %d]" % seed, e, 1.0, Plant(segs), btns=btns, cmds=cmds,
               expect=ex, seed=seed, t0=t0, exact_times=True)


R100 = {"r100_T07": (mk_r100_T07, 7000), "r100_T14": (mk_r100_T14, 14000)}


T20_BUILDS = {
    "clk50": P.Elab(clk_hz=50_000_000),
    "cyc6": P.Elab(cyc_log2=6),
    "cyc8": P.Elab(cyc_log2=8),
    "win7": P.Elab(win_log2=7),
    "win14": P.Elab(win_log2=14),
    "sw12": P.Elab(sample_w=12),
}
# T20 drops builds (D26, D30): CYC_LOG2 5 runs at FS_HZ 1600 so a block is one mains cycle
# (SPEC 3.1; at 6400 S/s a 32-sample block is a quarter cycle and the relay never closes).
T20_DROP_BUILDS = {
    "cyc5": P.Elab(cyc_log2=5, fs_hz=1600),
    "cyc6": P.Elab(cyc_log2=6),
    "cyc5r": P.Elab(cyc_log2=5, fs_hz=1600, drop_resync_max=255),
    "cyc6r": P.Elab(cyc_log2=6, drop_resync_max=255),
}

SCENARIOS = {
    "T01": mk_T01, "T02": mk_T02, "T03": mk_T03,
    "T04a": lambda: mk_T04(1.4, "T04a"), "T04b": lambda: mk_T04(1.6, "T04b"),
    "T05": mk_T05, "T05c": lambda: mk_T05(name="T05c", clip=True),
    "T06a": lambda: mk_T06("0.7", "T06a"), "T06b": lambda: mk_T06("0.85", "T06b"),
    "T06c": lambda: mk_T06("floor", "T06c"),
    "T07": lambda: mk_sag(0.70, "T07", P.FC_UV), "T08a": lambda: mk_sag(1.40, "T08a", P.FC_OV),
    "T08b": mk_T08b,
    "T09a": lambda: mk_T09("ramp", "T09a"), "T09b": lambda: mk_T09("step", "T09b"),
    "T10": mk_T10, "T11": mk_T11, "T12": mk_T12, "T13": mk_T13, "T14": mk_T14, "T15": mk_T15,
    "T14b": mk_T14b, "T14c": mk_T14c,
    "T16": mk_T16, "T17": mk_T17, "T18": mk_T18, "T19": mk_T19,
}
for _b, _e in T20_BUILDS.items():
    for _t, _mk in (("T02", mk_T02), ("T05", mk_T05), ("T16", mk_T16)):
        SCENARIOS["T20_%s_%s" % (_b, _t)] = (lambda mk=_mk, e=_e, n="T20_%s_%s" % (_b, _t): mk(e=e, name=n))
for _b, _e in T20_DROP_BUILDS.items():
    SCENARIOS["T20_%s_T12" % _b] = (lambda e=_e, n="T20_%s_T12" % _b: mk_T12j(e, n))


# Top-level set (metering_core_top_tb): T01-T20 at TOP_CLK_HZ, the slowest legal
# clock, so the long scenarios fit in simulation time. T10 shortened to 2*10^5
# samples. T20_clk50_* keep their 50 MHz vectors.
TOP_CLK_HZ = int(os.environ.get("MC_TOP_CLK_HZ", "10000000"))   # LoRa_Node: env override (25 MHz chip build)


def mk_top(base):
    e = dc_replace(P.Elab(), clk_hz=TOP_CLK_HZ)
    n = "top_" + base
    if base.startswith("T20_"):
        _, b, t = base.split("_")
        if t == "T12":
            return mk_T12j(dc_replace(T20_DROP_BUILDS[b], clk_hz=TOP_CLK_HZ), n)
        mk = {"T02": mk_T02, "T05": mk_T05, "T16": mk_T16}[t]
        return mk(e=dc_replace(T20_BUILDS[b], clk_hz=TOP_CLK_HZ), name=n)
    table = {
        "T01": lambda: mk_T01(e, n), "T02": lambda: mk_T02(e, n), "T03": lambda: mk_T03(e, n),
        "T04a": lambda: mk_T04(1.4, n, e), "T04b": lambda: mk_T04(1.6, n, e),
        "T05": lambda: mk_T05(e, n), "T05c": lambda: mk_T05(e, n, clip=True),
        "T06a": lambda: mk_T06("0.7", n, e), "T06b": lambda: mk_T06("0.85", n, e),
        "T06c": lambda: mk_T06("floor", n, e),
        "T07": lambda: mk_sag(0.70, n, P.FC_UV, e), "T08a": lambda: mk_sag(1.40, n, P.FC_OV, e),
        "T08b": lambda: mk_T08b(e, n), "T09a": lambda: mk_T09("ramp", n, e),
        "T09b": lambda: mk_T09("step", n, e), "T10": lambda: mk_T10(e, n, 200_000),
        "T11": lambda: mk_T11(e, n), "T12": lambda: mk_T12(e, n), "T13": lambda: mk_T13(e, n),
        "T14": lambda: mk_T14(e, n), "T15": lambda: mk_T15(e, n), "T16": lambda: mk_T16(e, n),
        "T17": lambda: mk_T17(e, n), "T18": lambda: mk_T18(e, n), "T19": lambda: mk_T19(e, n),
    }
    return table[base]()


TOP_BASES = ["T01", "T02", "T03", "T04a", "T04b", "T05", "T05c", "T06a", "T06b", "T06c", "T07", "T08a",
             "T08b", "T09a", "T09b", "T10", "T11", "T12", "T13", "T14", "T15", "T16", "T17", "T18", "T19"]
TOP_BASES += ["T20_%s_%s" % (b, t) for b in T20_BUILDS if b != "clk50" for t in ("T02", "T05", "T16")]
TOP_BASES += ["T20_%s_T12" % b for b in T20_DROP_BUILDS]
for _b in TOP_BASES:
    SCENARIOS["top_" + _b] = (lambda b=_b: mk_top(b))


# ---------------------------------------------------------------------------
# Driver
# ---------------------------------------------------------------------------

def run_one(name):
    t_start = time.time()
    try:
        if name in R100:                # D34: redraw while the model flags ambiguous stimuli
            mk, seed0 = R100[name]
            for attempt in range(R100_TRIES):
                sc = mk(seed0 + attempt)
                g = run_scn(sc)
                if not g.core.ambiguous:
                    break
            g.attempts = attempt + 1
            sc.desc += " (draw %d)" % g.attempts
        else:
            sc = SCENARIOS[name]()
            g = run_scn(sc)
        write_files(sc, g)
    except Exception as ex:             # report, keep the other scenarios running
        import traceback
        return dict(name=name, desc="EXCEPTION", n=0, trips=[], ferr={}, head={}, secs=0,
                    de_w=(0, 0, 0), checks=[ck("runs", False, traceback.format_exc(limit=3)[-400:])])
    c = g.core
    checks = [ck("no ambiguous timing", not c.ambiguous, "; ".join(c.ambiguous[:2]))]
    ferr = {}
    if sc.ff_check:
        fc, ferr = float_checks(g)
        checks += fc
    checks += sc.expect(sc, g)
    return dict(name=name, desc=sc.desc, n=len(c.samples), trips=[(t[0], P.FC_NAMES[t[2]]) for t in c.trips],
                checks=checks, ferr=ferr, head=c.fmt.headroom(), secs=time.time() - t_start,
                de_w=(c.fmt.de0_w, c.fmt.de1_w, c.fmt.de2_w))


def gen_pkg():
    """sim/vectors/mc_pkg_exp.txt for tb/mc_pkg_tb.sv."""
    rng = random.Random(1)
    lines = []
    for n in P.PKG_CHECK_NAMES:
        lines.append("K %s %d" % (n, getattr(P, n)))
    for a in sorted(P.REGS):
        name, w, rst, acc = P.REGS[a]
        lines.append("R %02x %d %d %s" % (a, w, rst, acc))
    msgs = [b"123456789", bytes(8), bytes([0xFF] * 8), bytes([0xA5, 0, 0x80, 0, 0x80, 0, 0x80, 0])]
    msgs += [bytes(rng.randrange(256) for _ in range(rng.randint(1, 43))) for _ in range(200)]
    assert crc8(b"123456789") == 0xF4          # CRC-8/SMBUS check value
    for m in msgs:
        lines.append("C %d %02x %s" % (len(m), crc8(m), " ".join("%02x" % b for b in m)))
    lines.append("N %d %d %d" % (len(P.PKG_CHECK_NAMES), len(P.REGS), len(msgs)))
    os.makedirs(VEC_DIR, exist_ok=True)
    with open(os.path.join(VEC_DIR, "mc_pkg_exp.txt"), "w") as f:
        f.write("\n".join(lines) + "\n")


def main(argv):
    if argv == ["pkg"]:
        gen_pkg()
        return 0
    if argv in ([], ["all"]):
        names = [n for n in SCENARIOS if not n.startswith("top_")]
    elif argv == ["top"]:
        names = [n for n in SCENARIOS if n.startswith("top_")]
    elif argv == ["r100"]:
        names = list(R100)
    else:
        names = argv
    gen_pkg()
    with Pool(min(len(names), os.cpu_count() or 1)) as pool:
        res = pool.map(run_one, names, chunksize=1)
    n_fail = 0
    lines = []
    head = {}
    for r in res:
        bad = [c for c in r["checks"] if not c[1]]
        n_fail += bool(bad)
        lines.append("%-4s %-17s %8d samples %5.1f s  %-30s %s" % (
            "PASS" if not bad else "FAIL", r["name"], r["n"], r["secs"],
            ",".join("%s@%d" % (t[1], t[0]) for t in r["trips"])[:30] or "no trip", r["desc"]))
        for c in r["checks"]:
            lines.append("       %s %s%s" % ("ok  " if c[1] else "FAIL", c[0], "  [%s]" % c[2] if c[2] else ""))
        for k, (fmt, used) in r["head"].items():
            if used > head.get(k, ("", 0))[1]:
                head[k] = (fmt, used)
    lines.append("")
    lines.append("Width headroom over all tests (format: max bits used):")
    lines.append("  " + ", ".join("%s %s:%d" % (k, f, u) for k, (f, u) in head.items()))
    lines.append("dE formats at defaults: de0 S%d, after drop compensation S%d, after DEMO_K S%d"
                 % res[0]["de_w"])
    lines.append("%d/%d scenarios pass" % (len(res) - n_fail, len(res)))
    txt = "\n".join(lines)
    log_dir = os.environ.get("MC_LOG_DIR", os.path.join(ROOT, "sim", "logs"))   # LoRa_Node: env override
    os.makedirs(log_dir, exist_ok=True)
    with open(os.path.join(log_dir, "gen_vectors_summary.txt"), "w") as f:
        f.write(txt + "\n")
    print(txt)
    return 1 if n_fail else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
