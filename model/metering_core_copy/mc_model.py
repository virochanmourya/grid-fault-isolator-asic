"""Bit-exact reference model of the metering core.

SPEC sections 4 (algorithms), 5 (interfaces) and 4.8 (trip FSM) with Python
ints: explicit shifts, rounding and saturation. Every intermediate value is
checked against its format (class Fmt), so a value that would overflow its RTL
register raises WidthError. A float twin of the DSP chain (same raw input, no
rounding, no saturation) runs alongside for the accuracy checks.

Contract with the RTL (testbenches compare against this model):
- Time t is in ns from reset release. A UART byte arrives at its receiver strobe,
  the middle of the stop bit (start bit edge + 9.5 bit times).
- Frame processing is instantaneous at the strobe of byte 8 here; the RTL takes
  <= ~6.3 us (SPEC 6.4). Any timed event (command, tick, timeout, packet start)
  within [-10 us, +2 us] of a state change is recorded in Core.ambiguous;
  gen_vectors.py rejects such stimuli.
- Order of work inside one accepted frame:
    1. counters, drop count, link_ok := 1
    2. DC removal, calibration, clip flags, IOC timer -> trip FSM
    3. accumulate; at block end: thresholds from the current registers, block
       RMS, MM threshold, SOC/MM/UV/OV counters, v_healthy, energy,
       hc/cc counters -> trip FSM
    4. at window end: window RMS, P, S -> trip FSM -> interval telemetry
- A telemetry packet is a snapshot of the state when its first byte starts.
  The ESP32 transmitter sends queued replies before a queued telemetry packet.

Interpretations where the SPEC is silent are marked ASSUMED and listed in
docs/model_notes.md.
"""
import bisect
import heapq
import math
from collections import deque

import params as P

INF = float("inf")


class WidthError(AssertionError):
    pass


# ---------------------------------------------------------------------------
# Arithmetic helpers (SPEC 4 notation)
# ---------------------------------------------------------------------------

def crc8(data, crc=P.CRC8_INIT):
    """CRC-8, poly 0x07, MSB first, no reflection, no final XOR."""
    for b in data:
        crc ^= b
        for _ in range(8):
            crc = ((crc << 1) ^ P.CRC8_POLY) & 0xFF if crc & 0x80 else (crc << 1) & 0xFF
    return crc


def rnd(x, k):
    """rnd_k(x) = (x + 2^(k-1)) >>> k  (arithmetic shift = floor)."""
    return (x + (1 << (k - 1))) >> k


def sat_s(x, w):
    """sat_W: clamp to +-(2^(W-1) - 1)."""
    m = (1 << (w - 1)) - 1
    return m if x > m else (-m if x < -m else x)


def sat_u(x, w):
    """Unsigned counter saturation at 2^W - 1 (ASSUMED meaning of sat for counters)."""
    m = (1 << w) - 1
    return m if x > m else x


def isqrt_rnd(x):
    """isqrt_iter: r = floor root, result r + (x - r^2 > r) (SPEC 4.4)."""
    r = math.isqrt(x)
    return r + 1 if x - r * r > r else r


def be_bytes(v, n):
    """Big-endian n bytes of the two's complement of v."""
    v &= (1 << (8 * n)) - 1
    return [(v >> (8 * (n - 1 - i))) & 0xFF for i in range(n)]


def prio_code(vec):
    """Priority encoder: lowest bit first, IOC > SOC > MM > UV > OV > LINK > TEST."""
    for b in range(P.N_FAULT):
        if vec >> b & 1:
            return b + 1
    return P.FC_NONE


def amb_before_ns(clk_hz):
    """How long after a frame strobe the RTL may still be processing it: the worst
    frame (SPEC 4.9, <= 630 cycles) plus margin, at least 10 us."""
    return max(10_000, (P.FRAME_CYC_MAX + P.FRAME_CYC_MARGIN) * 1_000_000_000 // clk_hz)


HARD_MASK = (1 << P.FB_IOC) | (1 << P.FB_SOC) | (1 << P.FB_MM) | (1 << P.FB_TEST)


# ---------------------------------------------------------------------------
# Formats of every value (SPEC 4, 6.1)
# ---------------------------------------------------------------------------

class Fmt:
    """Name -> (width, signed). Calling fmt(name, x) checks x and returns it.
    The largest |x| per name is kept for the headroom report."""

    def __init__(self, e):
        c, w = e.cyc_log2, e.win_log2
        bp_max = (1 << c) * ((1 << (P.CAL_W - 1)) - 1) ** 2      # |blk_p| bound
        de0_max = -((-bp_max * e.k_e) >> 32)                      # |floor| bound
        self.de0_w = de0_max.bit_length() + 1
        self.de1_w = (2 * de0_max).bit_length() + 1                # d_blk <= 2^C doubles dE
        self.de2_w = (2 * de0_max * ((1 << P.W_DEMO_K) - 1)).bit_length() + 1
        u, s = False, True
        self.f = {
            "x": (P.RAW_W, u), "y": (P.Y_W, s), "dc": (P.DC_W, u),
            "yg": (P.Y_W + P.GAIN_W, s), "c": (P.CAL_W, s), "t_ioc": (P.T_IOC_W, u),
            "sq": (P.SQ_W, u), "vi": (P.PROD_W, s),
            "blk_sq": (P.blk_sq_w(c), u), "blk_p": (P.blk_p_w(c), s),
            "win_sq": (P.win_sq_w(w), u), "win_p": (P.win_p_w(w), s),
            "rad": (P.RAD_W, u), "rms": (P.RMS_W, u), "P": (P.P_W, s), "S": (P.S_W, u),
            "ioc_p1": (P.W_I_NOM + P.W_K, u), "ioc_p2": (P.SOC_THR_W + P.SQRT2_W, u),
            "ioc_thr": (P.IOC_THR_W, u), "soc_p": (P.W_I_NOM + P.W_K, u),
            "soc_thr": (P.SOC_THR_W, u), "v_p": (P.W_V_NOM + P.W_FRAC, u),
            "vthr": (P.VTHR_W, u), "hys": (P.HYS_W, u),
            "mm_p": (P.RMS_W + P.W_FRAC, u), "mm_thr": (P.MM_THR_W, u),
            "d_blk": (c + 1, u), "de_p": (P.blk_p_w(c) + P.K_E_W, s),
            "de0": (self.de0_w, s), "de_d": (self.de0_w + c + 1, s),
            "de1": (self.de1_w, s), "de2": (self.de2_w, s), "E": (P.E_W, s),
            "fcnt": (P.FCNT_W, u), "hc": (P.HC_W, u), "rc": (P.RC_W, u),
            "cc": (P.RC_CLR_BLKS.bit_length(), u),
        }
        self.mx = {k: 0 for k in self.f}

    def __call__(self, name, x):
        w, sg = self.f[name]
        if sg:
            ok = -(1 << (w - 1)) <= x < (1 << (w - 1))
        else:
            ok = 0 <= x < (1 << w)
        if not ok:
            raise WidthError("%s = %d does not fit %s%d" % (name, x, "S" if sg else "U", w))
        a = -x if x < 0 else x
        if a > self.mx[name]:
            self.mx[name] = a
        return x

    def headroom(self):
        """name -> (format, bits used by the largest |value| seen)."""
        out = {}
        for k, (w, sg) in self.f.items():
            out[k] = ("%s%d" % ("S" if sg else "U", w), self.mx[k].bit_length() + (1 if sg else 0))
        return out


# ---------------------------------------------------------------------------
# Teensy frame parser (SPEC 5.1, REQ-01..04)
# ---------------------------------------------------------------------------

class FrameParser:
    HUNT, COLLECT = 0, 1

    def __init__(self, core):
        self.core = core
        self.bit = core.e.in_bit_ns
        self.gap = core.e.gap_bits
        self.state = self.HUNT
        self.buf = []
        self.t_prev = None                  # last byte strobe; None = idle since reset (ASSUMED)

    def abort_time(self):
        """Idle > GAP_BITS inside a frame aborts it: no strobe for 10+GAP_BITS+1 bit times."""
        if self.state == self.COLLECT and self.gap > 0:
            return self.t_prev + (11 + self.gap) * self.bit
        return None

    def on_abort(self, t):
        self.state = self.HUNT
        self.buf = []
        self.core.count_err("framing_err", t, "abort")

    def on_byte(self, t, b, ferr):
        c = self.core
        span = INF if self.t_prev is None else (t - self.t_prev) / self.bit   # 10 + idle bits
        self.t_prev = t
        if self.gap > 0 and span != INF:
            edge = 11 + self.gap if self.state == self.COLLECT else 10 + self.gap
            if abs(span - edge) < 1.5 and (self.state == self.COLLECT or b == P.FRAME_SYNC):
                c.ambiguous.append("teensy byte at %d: idle %.2f bits near the GAP_BITS edge"
                                   % (t, span - 10))
        if ferr:                            # stop bit low: byte dropped, frame aborted (ASSUMED)
            self.state = self.HUNT
            self.buf = []
            c.count_err("framing_err", t, "stop")
            return
        if self.state == self.COLLECT:
            self.buf.append(b)
            if len(self.buf) == P.FRAME_LEN:
                self.state = self.HUNT
                if crc8(self.buf[:8]) == self.buf[8]:
                    c.frame_ok(t, self.buf)
                else:
                    c.count_err("crc_err", t, "crc")
            return
        if b == P.FRAME_SYNC and (self.gap == 0 or span >= 10 + self.gap):
            self.state = self.COLLECT
            self.buf = [b]


# ---------------------------------------------------------------------------
# ESP32 command parser (SPEC 5.2, REQ-28)
# ---------------------------------------------------------------------------

class CmdParser:
    def __init__(self, core):
        self.core = core
        self.buf = None                     # None = hunting for CMD_SYNC
        self.t_prev = None

    def abort_time(self):
        if self.buf is not None:
            return self.t_prev + P.CMD_GAP_MS * 1_000_000
        return None

    def on_abort(self, t):
        self.buf = None                     # silent abort, no counter (ASSUMED)

    def on_byte(self, t, b, ferr):
        c = self.core
        if self.buf is not None and 9e6 <= t - self.t_prev <= 12e6:
            c.ambiguous.append("command byte at %d: gap near %d ms" % (t, P.CMD_GAP_MS))
        self.t_prev = t
        if ferr:
            self.buf = None                 # no counter for the ESP32 link (ASSUMED)
            return
        if self.buf is None:
            if b == P.CMD_SYNC:
                self.buf = [b]
            return
        self.buf.append(b)
        if len(self.buf) < P.CMD_LEN:
            return
        f, self.buf = self.buf, None
        if crc8(f[:7]) != f[7] or f[1] not in (P.OP_WRITE, P.OP_READ):
            c.cmd_err += 1                  # unknown OP counts as a bad command (ASSUMED)
            c.cmd_err = sat_u(c.cmd_err, P.W_CNT16)
            c.log("G", t, "cmd_err")
            return
        data = (f[3] << 24) | (f[4] << 16) | (f[5] << 8) | f[6]
        c.exec_cmd(t, f[1], f[2], data)


# ---------------------------------------------------------------------------
# The core
# ---------------------------------------------------------------------------

class Core:
    AMB_BEFORE = 10_000                     # ns: RTL frame processing still running
    AMB_AFTER = 2_000                       # ns: byte strobe / tick jitter

    def __init__(self, elab=None, float_twin=True, keep_samples=True):
        self.e = e = elab or P.Elab()
        self.AMB_BEFORE = amb_before_ns(e.clk_hz)
        self.fmt = Fmt(e)
        self.float_twin = float_twin
        self.keep_samples = keep_samples
        self.out = []                       # expected-file lines
        self.ambiguous = []
        self.t = 0
        self.q = []                         # external events: (t, seq, kind, data)
        self.qseq = 0
        self.sc_times = []                  # state-change times (frames, errors)
        self.blk_end_times = []
        self.amb_checks = []                # (t, what, own frame time or None)

        self.r = {v[0]: v[2] for a, v in P.REGS.items() if v[3] != "RO"}
        self.r["CMD"] = 0
        self.parser = FrameParser(self)
        self.cmdp = CmdParser(self)

        # link and counters
        self.link_ok = False
        self.t_last_valid = None
        self.last_seq = 0
        self.frames_ok = 0
        self.dropped = 0
        self.crc_err = 0
        self.framing_err = 0
        self.cmd_err = 0
        self.resync = 0                     # SEQ jumps > DROP_RESYNC_MAX (D30)
        self.overrun = 0                    # dsp_seq overrun count and sticky flag: always 0 here,
        self.ovr_flag = False               # the model has no processing time (REQ-30, D33)

        # DSP state
        self.n_samp = 0
        self.dc = [self.r["OFS_" + ch] << P.DC_FRAC for ch in P.CH_NAMES]
        self.blk_sq = [0, 0, 0]
        self.win_sq = [0, 0, 0]
        self.blk_p = 0
        self.win_p = 0
        self.n_blk = 0
        self.n_win = 0
        self.d_blk = 0
        self.n_blocks = 0
        self.n_windows = 0
        self.E = 0
        self.e_sat = False
        self.rms_b = [0, 0, 0]
        self.rms_w = [0, 0, 0]
        self.p_w = 0
        self.s_w = 0
        self.thr = dict(ioc=P.IOC_THR_RST, soc=P.SOC_THR_RST, uv=P.UV_THR_RST,
                        ov=P.OV_THR_RST, hys=P.HYS_RST, mm=P.RST_MM_FLOOR)
        self.t_ioc = 0
        self.cnt = {P.FB_SOC: 0, P.FB_MM: 0, P.FB_UV: 0, P.FB_OV: 0}
        self.req = [False] * P.N_FAULT
        self.clip_sticky = [False, False, False]
        self.v_healthy = False

        # trip FSM
        self.st = P.ST_INIT
        self.first = P.FC_NONE
        self.latch = 0
        self.rc = 0
        self.hc = 0
        self.cc = 0

        # telemetry and ESP32 transmitter
        self.tseq = 0
        self.ms_cnt = 0
        self.next_tick = 1_000_000
        self.tel_due = False
        self.tel_req = False
        self.tel_req_event = False
        self.tx_q = deque()
        self.tx_busy_until = 0
        self.p_hi = 0
        self.s_hi = 0
        self.e_hi = 0

        # float twin and per-sample record
        self.dcf = [float(v) for v in [self.r["OFS_V"], self.r["OFS_IA"], self.r["OFS_IB"]]]
        self.fb_sq = [0.0] * 3
        self.fw_sq = [0.0] * 3
        self.fb_p = 0.0
        self.fw_p = 0.0
        self.Ef = 0.0
        self.samples = []                   # (n, t, c[3], cf[3], clip, x[3]) if keep_samples
        self.blocks = []                    # dicts, see block_end
        self.windows = []
        self.fsm_log = []                   # (n, t, from, to, first, latch, rc)
        self.trips = []                     # (n, t, code)
        self.packets = []                   # (n, t, event, bytes)
        self.replies = []                   # (n, t, addr, status, data)

    # -- output -------------------------------------------------------------
    def log(self, tag, t, *fields):
        self.out.append(("%s %d %d %s" % (tag, self.n_samp - 1, t, " ".join(str(f) for f in fields))).rstrip())

    def amb_check(self, t, what, own=None, lo=None, hi=None, ref="sc"):
        """Flag later if a state change (ref "sc") or block end (ref "blk") other than
        own lies in [lo, hi], default [t - AMB_BEFORE, t + AMB_AFTER]."""
        lo = t - self.AMB_BEFORE if lo is None else lo
        hi = t + self.AMB_AFTER if hi is None else hi
        self.amb_checks.append((lo, hi, t, what, own, ref))

    # -- event queue ----------------------------------------------------------
    def push(self, t, kind, data=None):
        assert t >= self.t, "event in the past"
        heapq.heappush(self.q, (t, self.qseq, kind, data))
        self.qseq += 1

    def push_teensy_byte(self, t, b, ferr=False):
        self.push(t, "tb", (b, ferr))

    def push_esp_byte(self, t, b, ferr=False):
        self.push(t, "eb", (b, ferr))

    def push_rearm_button(self, t_press, dur):
        """Debounced re-arm: a press >= BTN_DEB_MS gives one pulse BTN_DEB_MS after the
        press edge (ms-tick granularity: [deb-1 ms, deb] in the RTL)."""
        if dur >= P.BTN_DEB_MS * 1_000_000 + 1_000_000:
            self.push(t_press + P.BTN_DEB_MS * 1_000_000, "rearm", t_press)
        else:
            assert dur < (P.BTN_DEB_MS - 1) * 1_000_000, "button press near the debounce time"

    def _next(self):
        best = (INF, 9, None)
        if self.q:
            best = min(best, (self.q[0][0], 0, "q"))
        best = min(best, (self.next_tick, 1, "tick"))
        if self.link_ok:
            best = min(best, (self.t_last_valid + self.r["LINK_TO_US"] * 1000, 2, "link"))
        ta = self.parser.abort_time()
        if ta is not None:
            best = min(best, (ta, 3, "abort"))
        tc = self.cmdp.abort_time()
        if tc is not None:
            best = min(best, (tc, 4, "cmd_abort"))
        if (self.tx_q or self.tel_req) and self.tx_busy_until > self.t:
            best = min(best, (self.tx_busy_until, 5, "tx"))
        return best[0], best[2]

    def advance(self, t_until, inclusive=False):
        """Process every event before t_until (or at it, if inclusive)."""
        while True:
            t, kind = self._next()
            if t > t_until or (t == t_until and not inclusive):
                break
            self.t = t
            if kind == "q":
                _, _, k, data = heapq.heappop(self.q)
                if k == "tb":
                    self.parser.on_byte(t, *data)
                elif k == "eb":
                    self.cmdp.on_byte(t, *data)
                elif k == "rearm":
                    # RTL pulse lands in [press + DEB-1 ms, press + DEB ms]: no block end there
                    self.amb_check(t, "button re-arm", lo=data + (P.BTN_DEB_MS - 1) * 1_000_000
                                   - self.AMB_AFTER, hi=t + self.AMB_BEFORE, ref="blk")
                    self.log("U", t)
                    self.fsm_eval(t, rearm=True)
            elif kind == "tick":
                self.on_tick(t)
            elif kind == "link":
                self.amb_check(t, "link timeout")
                self.link_ok = False
                self.log("L", t, 0)
                self.fsm_eval(t)
            elif kind == "abort":
                self.amb_check(t, "frame gap abort", own=t)
                self.parser.on_abort(t)
            elif kind == "cmd_abort":
                self.cmdp.on_abort(t)
            elif kind == "tx":
                self.tx_kick(t)
        self.t = max(self.t, t_until)

    def finish(self, t_end):
        self.advance(t_end, inclusive=True)
        self.log("Q", t_end, self.frames_ok, self.dropped, self.crc_err, self.framing_err, self.cmd_err,
                 self.resync)
        self.check_ambiguity()

    def check_ambiguity(self):
        for lo, hi, t, what, own, ref in self.amb_checks:
            times = self.sc_times if ref == "sc" else self.blk_end_times
            i = bisect.bisect_left(times, lo)
            while i < len(times) and times[i] <= hi:
                if times[i] != own:
                    self.ambiguous.append("%s at %d is %d ns from a %s at %d"
                                          % (what, t, t - times[i], ref, times[i]))
                    break
                i += 1

    # -- link and counters ------------------------------------------------------
    def count_err(self, name, t, why):
        setattr(self, name, sat_u(getattr(self, name) + 1, P.W_CNT16))
        self.sc_times.append(t)
        self.log("G", t, why)

    def frame_ok(self, t, buf):
        self.sc_times.append(t)
        seq = buf[1]
        drop_n = (seq - self.last_seq - 1) & 0xFF if self.link_ok else 0   # REQ-04
        if drop_n > self.e.drop_resync_max:                                 # resync, not a drop (D30)
            drop_n = 0
            self.resync = sat_u(self.resync + 1, P.W_CNT16)
            self.log("G", t, "resync")
        self.last_seq = seq
        self.dropped = sat_u(self.dropped + drop_n, P.W_CNT16)
        self.frames_ok = (self.frames_ok + 1) & 0xFFFF_FFFF                 # wraps (ASSUMED)
        if not self.link_ok:
            self.log("L", t, 1)
        self.link_ok = True
        self.t_last_valid = t
        mask = ((1 << self.e.sample_w) - 1) << (P.RAW_W - self.e.sample_w)
        x = [((buf[2 + 2 * ch] << 8) | buf[3 + 2 * ch]) & mask for ch in range(P.N_CH)]
        self.on_sample(t, x, drop_n)

    # -- per sample (SPEC 4.1-4.3, 4.7 IOC) ---------------------------------------
    def on_sample(self, t, x, drop_n):
        e, f, r = self.e, self.fmt, self.r
        n = self.n_samp
        self.n_samp += 1
        ctrl = r["CTRL"]
        gains = (r["GAIN_V"], r["GAIN_IA"], r["GAIN_IB"])
        ofs = (r["OFS_V"], r["OFS_IA"], r["OFS_IB"])
        c = [0, 0, 0]
        y = [0, 0, 0]
        clip = [False, False, False]
        for ch in (P.CH_IA, P.CH_V, P.CH_IB):
            xc = f("x", x[ch])
            dc = self.dc[ch]
            y[ch] = f("y", xc - ((dc + (1 << (P.DC_FRAC - 1))) >> P.DC_FRAC))   # old dc
            if ctrl >> (P.CTRL_DC_TRACK_LSB + ch) & 1:
                dc = f("dc", dc + (((xc << P.DC_FRAC) - dc) >> e.dc_shift))
            else:
                dc = ofs[ch] << P.DC_FRAC
            self.dc[ch] = dc
            cr = rnd(f("yg", y[ch] * gains[ch]), P.GAIN_FRAC)
            c[ch] = f("c", sat_s(cr, P.CAL_W))
            hi = xc >> 8
            clip[ch] = c[ch] != cr or hi == 0 or hi == 0xFF                  # REQ-07

        # IOC (REQ-12): timer of consecutive over-threshold samples, UQ16.4 us
        if abs(c[P.CH_IA]) > self.thr["ioc"] or clip[P.CH_IA]:
            self.t_ioc = f("t_ioc", sat_u(self.t_ioc + e.t_s_q4, P.T_IOC_W))
        else:
            self.t_ioc = 0
        # max(.,1): with IOC_DLY_US = 0 the SPEC formula would assert forever (deviation)
        self.req[P.FB_IOC] = self.t_ioc >= max(r["IOC_DLY_US"] << 4, 1)
        self.fsm_eval(t)

        for ch in range(P.N_CH):
            sq = f("sq", c[ch] * c[ch])
            self.blk_sq[ch] = f("blk_sq", self.blk_sq[ch] + sq)
            self.win_sq[ch] = f("win_sq", self.win_sq[ch] + sq)
            self.clip_sticky[ch] |= clip[ch]
        vi = f("vi", c[P.CH_V] * c[P.CH_IA])
        self.blk_p = f("blk_p", self.blk_p + vi)
        self.win_p = f("win_p", self.win_p + vi)
        self.n_blk += 1
        self.n_win += 1
        # SPEC 4.3: drop = min(drop_n + busy_n, 255); busy_n (RTL busy drops, D33) is 0 in the model
        self.d_blk = f("d_blk", min(self.d_blk + drop_n, e.n_blk))
        clip_bits = clip[0] | clip[1] << 1 | clip[2] << 2
        self.out.append("S %d %d %d %d %d %d %d %d %d %d %d %d %d %d" % (
            n, c[0], c[1], c[2], y[0], y[1], y[2], clip_bits, drop_n, self.t_ioc,
            self.req[P.FB_IOC], x[0], x[1], x[2]))

        if self.float_twin:
            cf = [0.0, 0.0, 0.0]
            for ch in range(P.N_CH):
                yf = x[ch] - self.dcf[ch]
                if ctrl >> (P.CTRL_DC_TRACK_LSB + ch) & 1:
                    self.dcf[ch] += (x[ch] - self.dcf[ch]) / (1 << e.dc_shift)
                else:
                    self.dcf[ch] = float(ofs[ch])
                cf[ch] = yf * gains[ch] / (1 << P.GAIN_FRAC)
                self.fb_sq[ch] += cf[ch] * cf[ch]
                self.fw_sq[ch] += cf[ch] * cf[ch]
            self.fb_p += cf[0] * cf[1]
            self.fw_p += cf[0] * cf[1]
        if self.keep_samples:
            self.samples.append((n, t, tuple(c), tuple(cf) if self.float_twin else None, clip_bits,
                                 tuple(x)))

        if self.n_blk == e.n_blk:
            self.block_end(t)
        if self.n_win == e.n_win:
            self.window_end(t)

    # -- block end (SPEC 4.4, 4.6, 4.7) ---------------------------------------------
    def block_end(self, t):
        e, f, r = self.e, self.fmt, self.r
        cl = e.cyc_log2
        ioc = f("ioc_thr", f("ioc_p2", (f("ioc_p1", r["I_NOM"] * r["IOC_K"]) >> P.Q12) * P.SQRT2_Q15) >> P.Q15)
        soc = f("soc_thr", f("soc_p", r["I_NOM"] * r["SOC_K"]) >> P.Q12)
        uv = f("vthr", f("v_p", r["V_NOM"] * r["UV_FRAC"]) >> P.Q15)
        ov = f("vthr", f("v_p", r["V_NOM"] * r["OV_FRAC"]) >> P.Q15)
        hys = f("hys", r["V_NOM"] >> P.HYS_SHIFT)
        rms = [f("rms", isqrt_rnd(f("rad", self.blk_sq[ch] >> cl))) for ch in range(P.N_CH)]
        mm = f("mm_thr", max(f("mm_p", rms[P.CH_IA] * r["MM_FRAC"]) >> P.Q15, r["MM_FLOOR"]))
        cond = {P.FB_SOC: rms[P.CH_IA] > soc,
                P.FB_MM: abs(rms[P.CH_IA] - rms[P.CH_IB]) > mm,
                P.FB_UV: rms[P.CH_V] < uv,
                P.FB_OV: rms[P.CH_V] > ov}
        dly = {P.FB_SOC: r["SOC_DLY"], P.FB_MM: r["MM_DLY"], P.FB_UV: r["UV_DLY"], P.FB_OV: r["OV_DLY"]}
        for k in cond:
            self.cnt[k] = f("fcnt", sat_u(self.cnt[k] + 1, P.FCNT_W)) if cond[k] else 0
            self.req[k] = self.cnt[k] >= max(dly[k], 1)
        self.v_healthy = self.link_ok and uv + hys < rms[P.CH_V] < ov - hys

        # energy (REQ-10)
        de = f("de0", f("de_p", self.blk_p * e.k_e) >> 32)
        if self.d_blk > 0:
            de = f("de1", de + (f("de_d", de * self.d_blk) >> cl))
        de = f("de2", de * max(r["DEMO_K"], 1))
        emax = (1 << (P.E_W - 1)) - 1
        E = self.E + de
        if E > emax or E < -emax:
            E = emax if E > 0 else -emax
            self.e_sat = True
        self.E = f("E", E)

        self.thr = dict(ioc=ioc, soc=soc, uv=uv, ov=ov, hys=hys, mm=mm)
        self.rms_b = rms
        if self.st in (P.ST_WAIT_V, P.ST_TRIP_AR):
            self.hc = f("hc", sat_u(self.hc + 1, P.HC_W)) if self.v_healthy else 0
        else:
            self.hc = 0
        if self.st == P.ST_CLOSED:
            self.cc = f("cc", min(self.cc + 1, P.RC_CLR_BLKS))
            if self.cc == P.RC_CLR_BLKS:
                self.rc = 0

        req_bits = sum(1 << b for b in range(P.N_FAULT) if self.req[b])
        k = self.n_blocks
        self.out.append("B %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d %d" % (
            k, self.n_samp - 1, rms[0], rms[1], rms[2], ioc, soc, uv, ov, hys, mm,
            self.cnt[P.FB_SOC], self.cnt[P.FB_MM], self.cnt[P.FB_UV], self.cnt[P.FB_OV],
            req_bits, int(self.v_healthy), self.hc, de, self.E))
        blk = dict(k=k, n=self.n_samp - 1, t=t, rms=rms, req=req_bits, vh=self.v_healthy,
                   de=de, E=self.E, d=self.d_blk, kd=max(r["DEMO_K"], 1), thr=dict(self.thr))
        if self.float_twin:
            nb = e.n_blk
            blk["rms_f"] = [math.sqrt(v / nb) for v in self.fb_sq]
            blk["p_f"] = self.fb_p / nb
            de_f = self.fb_p / e.fs_hz / 3.6e6 * (1 + self.d_blk / nb) * max(r["DEMO_K"], 1)
            self.Ef += de_f
            blk["E_f"] = self.Ef
            self.fb_sq = [0.0] * 3
            self.fb_p = 0.0
        self.blocks.append(blk)
        self.blk_end_times.append(t)

        self.blk_sq = [0, 0, 0]
        self.blk_p = 0
        self.n_blk = 0
        self.d_blk = 0
        self.n_blocks += 1
        self.fsm_eval(t)

    # -- window end (SPEC 4.4, 4.5) ----------------------------------------------------
    def window_end(self, t):
        e, f = self.e, self.fmt
        wl = e.win_log2
        self.rms_w = [f("rms", isqrt_rnd(f("rad", self.win_sq[ch] >> wl))) for ch in range(P.N_CH)]
        self.p_w = f("P", rnd(self.win_p, wl))
        self.s_w = f("S", self.rms_w[P.CH_V] * self.rms_w[P.CH_IA])
        j = self.n_windows
        self.out.append("W %d %d %d %d %d %d %d %d" % (
            j, self.n_samp - 1, self.rms_w[0], self.rms_w[1], self.rms_w[2], self.p_w, self.s_w, self.E))
        win = dict(j=j, n=self.n_samp - 1, t=t, rms=list(self.rms_w), P=self.p_w, S=self.s_w,
                   E=self.E, relay=self.st == P.ST_CLOSED)
        if self.float_twin:
            nw = e.n_win
            win["rms_f"] = [math.sqrt(v / nw) for v in self.fw_sq]
            win["P_f"] = self.fw_p / nw
            win["S_f"] = win["rms_f"][0] * win["rms_f"][1]
            win["E_f"] = self.Ef
            self.fw_sq = [0.0] * 3
            self.fw_p = 0.0
        self.windows.append(win)
        self.win_sq = [0, 0, 0]
        self.win_p = 0
        self.n_win = 0
        self.n_windows += 1
        self.fsm_eval(t)
        if self.tel_due:                    # REQ-26: first window end after the interval
            self.tel_due = False
            self.tel_request(t, False, own=t)

    # -- trip FSM (SPEC 4.8) ---------------------------------------------------------------
    def req_vec(self):
        v = sum(1 << b for b in range(P.FB_LINK) if self.req[b])
        if not self.link_ok and self.st == P.ST_CLOSED:                      # REQ-17
            v |= 1 << P.FB_LINK
        return v

    def fsm_eval(self, t, rearm=False, force=False):
        """Clock the FSM with constant inputs until it settles (one step = one clock)."""
        for _ in range(64):
            if not self.fsm_step(t, rearm, force):
                return
            rearm = force = False
        raise RuntimeError("trip FSM does not settle")

    def fsm_step(self, t, rearm, force):
        r = self.r
        req_lat = self.req_vec() & r["FAULT_EN"]                            # REQ-18: masked never latch
        req_en = req_lat | (self.req_vec() & 1 << P.FB_LINK)                # REQ-17: LINK always trips (D27)
        hard = req_en & HARD_MASK
        ctrl = r["CTRL"]
        st = nxt = self.st
        first, latch, rc = self.first, self.latch, self.rc
        if force and st != P.ST_INIT:
            nxt = P.ST_LOCKOUT
            latch |= 1 << P.FB_TEST
            if st == P.ST_CLOSED or first == P.FC_NONE:   # a real request in this clock outranks TEST (D8)
                first = prio_code(req_en | 1 << P.FB_TEST)
        elif st == P.ST_INIT:
            if self.link_ok and self.n_windows > 0:
                nxt = P.ST_WAIT_V if ctrl >> P.CTRL_AUTO_START & 1 else P.ST_LOCKOUT
        elif st == P.ST_WAIT_V:
            if hard:
                nxt = P.ST_LOCKOUT
                first = prio_code(hard)
            elif self.hc >= max(r["START_DLY"], 1):         # 0 acts as 1, like the fault delays
                nxt = P.ST_CLOSED
        elif st == P.ST_CLOSED:
            if req_en:
                first = prio_code(req_en)                                     # REQ-21
                ar = (first in P.AR_CODES and ctrl >> P.CTRL_AUTO_RECLOSE & 1
                      and rc < r["RECLOSE_MAX"])                              # REQ-23
                nxt = P.ST_TRIP_AR if ar else P.ST_LOCKOUT
        elif st == P.ST_TRIP_AR:
            if rearm:
                nxt, first, latch, rc = P.ST_WAIT_V, P.FC_NONE, 0, 0          # REQ-24
            elif hard:
                nxt = P.ST_LOCKOUT                                            # REQ-22
            elif self.hc >= max(r["RECLOSE_DLY"], 1):
                nxt = P.ST_CLOSED
                rc = self.fmt("rc", rc + 1)
        elif st == P.ST_LOCKOUT:
            if rearm:
                nxt, first, latch, rc = P.ST_WAIT_V, P.FC_NONE, 0, 0
        latch |= req_lat
        self.first, self.latch, self.rc = first, latch, rc
        if nxt == st:
            return False
        self.st = nxt
        if nxt in (P.ST_WAIT_V, P.ST_TRIP_AR):
            self.hc = 0
        if nxt == P.ST_CLOSED:
            self.cc = 0
        self.log("F", t, st, nxt, first, latch, rc)
        self.fsm_log.append((self.n_samp - 1, t, st, nxt, first, latch, rc))
        if nxt == P.ST_CLOSED or st == P.ST_CLOSED:
            self.log("R", t, int(nxt == P.ST_CLOSED))
        if st == P.ST_CLOSED:                                                 # a trip
            self.log("T", t, first)
            self.trips.append((self.n_samp - 1, t, first))
            self.tel_request(t, True, own=self._own(t))
        return True

    def _own(self, t):
        """Frame time if t is inside the processing of the frame accepted at t."""
        return t if self.sc_times and self.sc_times[-1] == t else None

    # -- registers and commands (SPEC 5.2, 5.3) --------------------------------------------
    def status_word(self, event=False):
        """Telemetry bytes 28-31 (FAULT_ACTIVE, FAULT_LATCH, first/rc, STATUS)."""
        st = (int(self.st == P.ST_CLOSED) << P.STB_RELAY
              | int(self.r["DEMO_K"] > 1) << P.STB_DEMO
              | int(self.link_ok) << P.STB_LINK_OK
              | sum(int(self.clip_sticky[ch]) << (P.STB_CLIP_LSB + ch) for ch in range(P.N_CH))
              | int(self.e_sat) << P.STB_E_SAT
              | int(event) << P.STB_EVENT)
        return [self.req_vec(), self.latch, self.rc << 4 | int(self.ovr_flag) << P.B30_OVR | self.first, st]

    def e_int(self):
        return self.E >> P.E_FRAC           # floor, s40 integer mWh

    def reg_read(self, addr):
        if addr not in P.REGS:
            return P.RS_BAD_ADDR, 0
        name, w, rst, acc = P.REGS[addr]
        if acc == "RW":
            return P.RS_OK, self.r[name]
        if name == "CMD":
            return P.RS_OK, 0               # write-only reads 0 (ASSUMED)
        ro = {
            "ID": P.RST_ID, "V_RMS": self.rms_w[0], "IA_RMS": self.rms_w[1], "IB_RMS": self.rms_w[2],
            "P_HI": self.p_hi, "S_HI": self.s_hi, "E_HI": self.e_hi,
            "FRAMES_OK": self.frames_ok, "DROPPED": self.dropped, "CRC_ERR": self.crc_err,
            "FRAMING_ERR": self.framing_err, "CMD_ERR": self.cmd_err, "OVERRUN": self.overrun,
            "RESYNC": self.resync,
        }
        if name == "P_LO":                  # reading _LO latches _HI
            v = self.p_w & ((1 << 40) - 1)
            self.p_hi = v >> 32
            return P.RS_OK, v & 0xFFFF_FFFF
        if name == "S_LO":
            self.s_hi = self.s_w >> 32
            return P.RS_OK, self.s_w & 0xFFFF_FFFF
        if name == "E_LO":
            v = self.e_int() & ((1 << 48) - 1)
            self.e_hi = v >> 32
            return P.RS_OK, v & 0xFFFF_FFFF
        if name == "STATUS":
            b = self.status_word()
            return P.RS_OK, b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]
        return P.RS_OK, ro[name]

    def reg_write(self, t, addr, data):
        if addr not in P.REGS:
            return P.RS_BAD_ADDR, 0
        name, w, rst, acc = P.REGS[addr]
        if acc == "RO":
            return P.RS_READ_ONLY, 0
        v = data & ((1 << w) - 1)
        if name == "LINK_TO_US":            # clamped to two frame periods .. 10 ms (D31)
            v = min(max(v, self.e.link_to_min_us), P.LINK_TO_MAX_US)
        if name != "CMD":
            self.r[name] = v
        return P.RS_OK, v                   # reply echoes the stored value (ASSUMED)

    def exec_cmd(self, t, op, addr, data):
        self.amb_check(t, "command 0x%02x@0x%02x" % (op, addr))
        if op == P.OP_READ:
            status, val = self.reg_read(addr)
        else:
            status, val = self.reg_write(t, addr, data)
        rep = [P.PKT_SYNC, P.PKT_REPLY, addr, status] + be_bytes(val, 4)
        rep.append(crc8(rep))
        self.log("C", t, op, addr, data, status, val)
        self.replies.append((self.n_samp - 1, t, addr, status, val))
        self.tx_q.append(rep)
        self.tx_kick(t)
        if op == P.OP_WRITE and status == P.RS_OK:
            if addr == P.A_CMD:
                self.do_cmd(t, val)
            else:
                self.fsm_eval(t)            # the RTL FSM sees new FAULT_EN/CTRL/delays at once

    def do_cmd(self, t, v):
        if v >> P.CMD_CNT_RST & 1:
            self.frames_ok = self.dropped = self.crc_err = self.framing_err = self.cmd_err = 0
            self.resync = 0
            self.overrun = 0
            self.ovr_flag = False
        if v >> P.CMD_ENERGY_RST & 1:
            self.E = 0
            self.e_sat = False              # E_SAT cleared with the energy (ASSUMED)
            self.Ef = 0.0
        self.fsm_eval(t, rearm=bool(v >> P.CMD_REARM & 1), force=bool(v >> P.CMD_FORCE_TRIP & 1))
        if v >> P.CMD_TEL_NOW & 1:
            self.tel_request(t, False)

    # -- telemetry and transmitter (SPEC 5.2, REQ-26, REQ-27) ---------------------------
    def on_tick(self, t):
        self.next_tick = t + 1_000_000
        if self.r["TEL_INT_MS"] == 0:
            self.ms_cnt = 0
            return
        self.ms_cnt += 1
        if self.ms_cnt >= self.r["TEL_INT_MS"]:
            self.ms_cnt = 0
            self.tel_due = True
            # the RTL decides at frame arrival (sample_valid), so only strobes next to the tick matter
            self.amb_check(t, "telemetry interval tick", lo=t - self.AMB_AFTER, hi=t + self.AMB_AFTER)

    def tel_request(self, t, event, own=None):
        self.tel_req = True
        self.tel_req_event |= event
        self.tx_kick(t, own)

    def tx_kick(self, t, own=None):
        if t < self.tx_busy_until:
            return
        if self.tx_q:
            pkt = self.tx_q.popleft()
            self.log("Y", t, "".join("%02x" % b for b in pkt))
        elif self.tel_req:
            pkt = self.tel_packet(self.tel_req_event)
            self.amb_check(t, "telemetry snapshot", own if own is not None else self._own(t))
            self.log("X", t, int(self.tel_req_event), "".join("%02x" % b for b in pkt))
            self.packets.append((self.n_samp - 1, t, self.tel_req_event, pkt))
            self.tel_req = False
            self.tel_req_event = False
        else:
            return
        self.tx_busy_until = t + len(pkt) * self.e.esp_byte_ns

    def tel_packet(self, event):
        b = [P.PKT_SYNC, P.PKT_TEL, self.tseq]
        for ch in range(P.N_CH):
            b += be_bytes(self.rms_w[ch], 3)
        b += be_bytes(self.p_w, 5) + be_bytes(self.s_w, 5) + be_bytes(self.e_int(), 6)
        b += self.status_word(event)
        b.append(P.FRAME_VER << 4 | self.st)
        b += be_bytes(self.frames_ok, 4) + be_bytes(self.dropped, 2)
        b += be_bytes(self.crc_err, 2) + be_bytes(self.framing_err, 2)
        b.append(crc8(b))
        assert len(b) == P.TEL_LEN
        self.tseq = (self.tseq + 1) & 0xFF
        self.clip_sticky = [False, False, False]
        return b
