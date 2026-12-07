// -----------------------------------------------------------------------------
// sim.cpp
// SIM mode: command parser, unit conversion and waveform generation (see sim.h).
// No Arduino calls: the same file builds for the Teensy and for the host test.
// -----------------------------------------------------------------------------
#include "sim.h"

#include <ctype.h>
#include <math.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

namespace mcsim {

static const double PI_D = 3.14159265358979323846;
static const double SQRT2 = 1.4142135623730951;
static const char *const CH_NAME[3] = {"v", "ia", "ib"};

// ---- conversion (gen_vectors.py FrontEnd.word with no noise) ----------------------
static int code_of(double vadc)
{
    const double x = vadc / VREF_V * CODES + 0.5;
    long c = (long)floor(x);
    if (c < 0) c = 0;
    if (c > CODES - 1) c = CODES - 1;
    return (int)c;
}

// V: the pin sees v / divider, divider = GAIN_V / 3300 (19.0 exactly for 62 700)
int code_v(double v, uint32_t gv) { return code_of(BIAS_V + v / ((double)gv / GAIN_V_PER_DIV)); }
// I: the pin sees i x (3300 / GAIN_I) V/A (0.03125 exactly for 105 600)
int code_i(double i, uint32_t gi) { return code_of(BIAS_V + i * ((double)GAIN_V_PER_DIV / gi)); }

static uint16_t raw_of_code(int code)
{
    return mcframe::word_from_sum((uint32_t)code * mcframe::N_AVG);
}

double fs_peak_v(const Cal &c) { return PEAK_CODES * (VREF_V / CODES) * ((double)c.gv / GAIN_V_PER_DIV); }
double fs_peak_i(uint32_t gi) { return PEAK_CODES * (VREF_V / CODES) / ((double)GAIN_V_PER_DIV / gi); }
double limit_rms_v(const Cal &c) { return MARGIN * fs_peak_v(c) / SQRT2; }
double limit_rms_i(uint32_t gi) { return MARGIN * fs_peak_i(gi) / SQRT2; }

// ---- state ------------------------------------------------------------------------
Values sim_normal()
{
    Values v;
    v.v = SIM_V_NOM_MV / 1000.0;
    v.ia = v.ib = SIM_I_NORMAL_MA / 1000.0;
    v.ph = 0.0;
    v.f = 50.0;
    return v;
}

Cal sim_cal_nominal(unsigned div)
{
    Cal c;
    c.gv = GAIN_V_PER_DIV * div;
    c.gia = c.gib = GAIN_I_NOM;
    c.div = div;
    return c;
}

void sim_init(State *s, double fs_hz)
{
    s->cal = sim_cal_nominal(SIM_VDIV);
    s->cur = s->from = sim_normal();
    s->ramp_ms = s->ramp_n = s->ramp_k = 0;
    s->fs = fs_hz;
    s->phase = 0.0;
    s->frames_on = true;
    s->drop_left = 0;
    s->clip = -1;
    s->n_off = s->n_drop = 0;
}

static Values lerp(const Values &a, const Values &b, double t)
{
    Values r;
    r.v = a.v + (b.v - a.v) * t;
    r.ia = a.ia + (b.ia - a.ia) * t;
    r.ib = a.ib + (b.ib - a.ib) * t;
    r.ph = a.ph + (b.ph - a.ph) * t;
    r.f = a.f + (b.f - a.f) * t;
    return r;
}

// values of the current sample (inside a ramp: interpolated)
static Values now_values(const State &s)
{
    if (s.ramp_k < s.ramp_n) return lerp(s.from, s.cur, (double)s.ramp_k / s.ramp_n);
    return s.cur;
}

void sim_apply(State *s, const Update &u)
{
    if (u.set_cal) s->cal = u.cal;
    if (u.set_ramp) s->ramp_ms = u.ramp_ms;
    if (u.set_vals) {
        const uint32_t n = (uint32_t)floor(s->ramp_ms * s->fs / 1000.0 + 0.5);
        if (n > 0) {
            s->from = now_values(*s);
            s->ramp_n = n;
            s->ramp_k = 0;
        } else {
            s->ramp_n = s->ramp_k = 0;
        }
        s->cur = u.vals;
    }
    if (u.clip >= -1) s->clip = u.clip;
    if (u.set_frames) s->frames_on = u.frames_on;
    if (u.set_drop) s->drop_left = u.drop;
}

bool sim_next(State *s, uint16_t raw[N_CH])
{
    Values v = s->cur;
    if (s->ramp_k < s->ramp_n) {
        ++s->ramp_k;
        v = lerp(s->from, s->cur, (double)s->ramp_k / s->ramp_n);
    }
    const double th = 2.0 * PI_D * s->phase;
    const double ti = 2.0 * PI_D * (s->phase - v.ph / 360.0);
    raw[mcframe::CH_V] = raw_of_code(code_v(v.v * SQRT2 * sin(th), s->cal.gv));
    raw[mcframe::CH_IA] = raw_of_code(code_i(v.ia * SQRT2 * sin(ti), s->cal.gia));
    raw[mcframe::CH_IB] = raw_of_code(code_i(v.ib * SQRT2 * sin(ti), s->cal.gib));
    s->phase += v.f / s->fs;
    s->phase -= floor(s->phase);
    if (!s->frames_on) {
        ++s->n_off;
        return false;
    }
    if (s->drop_left > 0) {
        --s->drop_left;
        ++s->n_drop;
        return false;
    }
    return true;
}

// ---- parser -----------------------------------------------------------------------
struct Out {
    char *p;
    size_t n, len;
    void f(const char *fmt, ...)
    {
        if (len + 1 >= n) return;
        va_list ap;
        va_start(ap, fmt);
        const int k = vsnprintf(p + len, n - len, fmt, ap);
        va_end(ap);
        if (k > 0) len += ((size_t)k < n - len) ? (size_t)k : n - len - 1;
    }
};

static bool num(const char *t, double *out)
{
    char *end = 0;
    const double x = strtod(t, &end);
    if (end == t || *end != '\0' || !(x == x) || x > 1e9 || x < -1e9) return false;
    *out = x;
    return true;
}

static bool unum(const char *t, uint32_t *out)
{
    double x;
    if (!num(t, &x) || x < 0 || x != floor(x) || x > 4e9) return false;
    *out = (uint32_t)x;
    return true;
}

static bool range_ok(const Values &v, const Cal &c, Out &o)
{
    const double lv = limit_rms_v(c), lia = limit_rms_i(c.gia), lib = limit_rms_i(c.gib);
    if (v.v < 0 || v.ia < 0 || v.ib < 0) {
        o.f("ERR rms values must be >= 0 (use ph=180 for reverse power)");
        return false;
    }
    if (v.v > lv) {
        o.f("ERR v %.3f V rms > limit %.3f V rms (ADC full scale %.2f V rms before the clip rail, "
            "%d %% margin, divider %.2f); use 'cliptest v' to over-range on purpose",
            v.v, lv, fs_peak_v(c) / SQRT2, (int)((1.0 - MARGIN) * 100 + 0.5), (double)c.gv / GAIN_V_PER_DIV);
        return false;
    }
    if (v.ia > lia || v.ib > lib) {
        const bool a = v.ia > lia;
        o.f("ERR %s %.3f A rms > limit %.3f A rms (%.2f A peak; ADC full scale %.2f A peak before the clip "
            "rail, %d %% margin); use 'cliptest %s' to over-range on purpose",
            a ? "ia" : "ib", a ? v.ia : v.ib, a ? lia : lib, (a ? lia : lib) * SQRT2,
            fs_peak_i(a ? c.gia : c.gib), (int)((1.0 - MARGIN) * 100 + 0.5), a ? "ia" : "ib");
        return false;
    }
    if (v.f < F_MIN || v.f > F_MAX) {
        o.f("ERR f %.2f Hz outside %.0f..%.0f Hz", v.f, F_MIN, F_MAX);
        return false;
    }
    if (v.ph < -PH_MAX || v.ph > PH_MAX) {
        o.f("ERR ph %.1f deg outside -%.0f..%.0f", v.ph, PH_MAX, PH_MAX);
        return false;
    }
    return true;
}

static void echo_vals(Out &o, const char *what, const Values &v)
{
    o.f("OK %s v=%.3f ia=%.3f ib=%.3f ph=%.1f f=%.2f", what, v.v, v.ia, v.ib, v.ph, v.f);
}

static void help(Out &o)
{
    o.f("OK help (SIM mode; values at the transformer side; changes apply at the next frame)\n"
        "set v=<V rms> ia=<A rms> ib=<A rms> i=<A rms, both> ph=<deg, I lag> f=<Hz>   any subset\n"
        "v|ia|ib|i|ph|f <value>      one value\n"
        "ramp <ms>                   0 = step, else later changes ramp over this time\n"
        "frames on|off               off = link loss, SEQ keeps counting\n"
        "drop <N>                    skip the next N frames (1..%u), counted as dropped\n"
        "cliptest v|ia|ib            over-range one channel on purpose; any set ends it\n"
        "cal gv=<GAIN_V> gia=<GAIN_IA> gib=<GAIN_IB> div=19|23   the core's gains\n"
        "normal                      %.3f V, %.3f A, 0 deg, 50 Hz, frames on\n"
        "status, help", (unsigned)DROP_MAX, SIM_V_NOM_MV / 1000.0, SIM_I_NORMAL_MA / 1000.0);
}

static int pct(int codes) { return (int)(100.0 * codes / PEAK_CODES + 0.5); }

static void status(Out &o, const State &s, const Counters &c)
{
    const Values &v = s.cur;
    const int pv = code_v(v.v * SQRT2, s.cal.gv) - CODE_MID;
    const int pa = code_i(v.ia * SQRT2, s.cal.gia) - CODE_MID;
    const int pb = code_i(v.ib * SQRT2, s.cal.gib) - CODE_MID;
    const double p = v.v * v.ia * cos(v.ph * PI_D / 180.0);
    o.f("OK status\n");
    o.f("mode SIM  frames %s  drop_left %u  ramp %u ms%s  cliptest %s\n", s.frames_on ? "on" : "off",
        (unsigned)s.drop_left, (unsigned)s.ramp_ms, s.ramp_k < s.ramp_n ? " (ramping)" : "",
        s.clip < 0 ? "none" : CH_NAME[s.clip]);
    o.f("set  v=%.3f ia=%.3f ib=%.3f ph=%.1f f=%.2f\n", v.v, v.ia, v.ib, v.ph, v.f);
    o.f("cal  gv=%u gia=%u gib=%u div=%u\n", (unsigned)s.cal.gv, (unsigned)s.cal.gia, (unsigned)s.cal.gib,
        s.cal.div);
    o.f("adc  peak codes v %d ia %d ib %d of %d clip-free (%d %% / %d %% / %d %%); limits v %.3f V rms, "
        "i %.3f A rms\n", pv, pa, pb, PEAK_CODES, pct(pv), pct(pa), pct(pb), limit_rms_v(s.cal),
        limit_rms_i(s.cal.gia));
    o.f("expect core readback V %.3f V  IA %.3f A  IB %.3f A  P %.3f W  PF %.3f%s\n", v.v, v.ia, v.ib, p,
        (v.ia > 0 && v.v > 0) ? cos(v.ph * PI_D / 180.0) : 0.0, s.clip < 0 ? "" : "  (clip test: not exact)");
    o.f("count periods %u sent %u off %u dropped %u late %u missed %u busy %u", (unsigned)c.periods,
        (unsigned)c.sent, (unsigned)s.n_off, (unsigned)s.n_drop, (unsigned)c.late, (unsigned)c.missed,
        (unsigned)c.busy);
}

static void clear(Update *u)
{
    memset(u, 0, sizeof *u);
    u->clip = -2;
}

bool sim_parse(const State &s, const Counters &c, const char *line, Update *u, char *reply, size_t n)
{
    Out o = {reply, n, 0};
    if (n) reply[0] = '\0';
    clear(u);
    // lower-case copy, split on blanks
    char buf[160];
    size_t k = 0;
    for (; line[k] && k < sizeof buf - 1; ++k) buf[k] = (char)tolower((unsigned char)line[k]);
    buf[k] = '\0';
    if (line[k]) {
        o.f("ERR line too long (max %u characters)", (unsigned)(sizeof buf - 1));
        return false;
    }
    char *tok[12];
    int nt = 0;
    for (char *p = buf; *p && nt < 12;) {
        while (*p == ' ' || *p == '\t') ++p;
        if (!*p) break;
        tok[nt++] = p;
        while (*p && *p != ' ' && *p != '\t') ++p;
        if (*p) *p++ = '\0';
    }
    if (nt == 0) {
        o.f("ERR empty line (help)");
        return false;
    }
    const char *cmd = tok[0];

    if (!strcmp(cmd, "help")) { help(o); return false; }
    if (!strcmp(cmd, "status")) { status(o, s, c); return false; }

    if (!strcmp(cmd, "normal")) {
        if (nt != 1) { o.f("ERR normal takes no argument"); return false; }
        u->set_vals = true;
        u->vals = sim_normal();
        if (!range_ok(u->vals, s.cal, o)) { clear(u); return false; }
        u->set_frames = true;
        u->frames_on = true;
        u->set_drop = true;
        u->drop = 0;
        u->clip = -1;
        echo_vals(o, "normal", u->vals);
        return true;
    }

    // set, and the one-value shortcuts
    static const char *const KEYS[6] = {"v", "ia", "ib", "i", "ph", "f"};
    int key = -1;
    for (int i = 0; i < 6; ++i)
        if (!strcmp(cmd, KEYS[i])) key = i;
    if (!strcmp(cmd, "set") || key >= 0) {
        Values v = s.cur;
        if (s.clip >= 0) {                                    // leaving the clip test: back in range
            const Values nv = sim_normal();
            if (s.clip == 0) v.v = nv.v;
            if (s.clip == 1) v.ia = nv.ia;
            if (s.clip == 2) v.ib = nv.ib;
        }
        int pairs = 0;
        const int t_end = key >= 0 ? 1 : nt;                  // a shortcut has one value
        for (int t = (key >= 0 ? 0 : 1); t < t_end; ++t) {
            char name[8];
            const char *val;
            if (key >= 0) {
                if (nt != 2) { o.f("ERR usage: %s <value>", KEYS[key]); return false; }
                snprintf(name, sizeof name, "%s", KEYS[key]);
                val = tok[1];
            } else {
                char *eq = strchr(tok[t], '=');
                if (!eq || eq == tok[t] || (size_t)(eq - tok[t]) >= sizeof name) {
                    o.f("ERR expected key=value, got '%s'", tok[t]);
                    return false;
                }
                memcpy(name, tok[t], (size_t)(eq - tok[t]));
                name[eq - tok[t]] = '\0';
                val = eq + 1;
            }
            double x;
            if (!num(val, &x)) { o.f("ERR not a number: '%s'", val); return false; }
            if (!strcmp(name, "v")) v.v = x;
            else if (!strcmp(name, "ia")) v.ia = x;
            else if (!strcmp(name, "ib")) v.ib = x;
            else if (!strcmp(name, "i")) v.ia = v.ib = x;
            else if (!strcmp(name, "ph")) v.ph = x;
            else if (!strcmp(name, "f")) v.f = x;
            else { o.f("ERR unknown key '%s' (v ia ib i ph f)", name); return false; }
            ++pairs;
        }
        if (!pairs) { o.f("ERR usage: set v=<V> ia=<A> ib=<A> i=<A> ph=<deg> f=<Hz>"); return false; }
        if (!range_ok(v, s.cal, o)) return false;
        u->set_vals = true;
        u->vals = v;
        u->clip = -1;
        echo_vals(o, "set", v);
        return true;
    }

    if (!strcmp(cmd, "ramp")) {
        uint32_t ms;
        if (nt != 2 || !unum(tok[1], &ms) || ms > RAMP_MAX_MS) {
            o.f("ERR usage: ramp <ms>, 0..%u", (unsigned)RAMP_MAX_MS);
            return false;
        }
        u->set_ramp = true;
        u->ramp_ms = ms;
        o.f("OK ramp=%u ms%s", (unsigned)ms, ms ? " (later changes ramp)" : " (step)");
        return true;
    }

    if (!strcmp(cmd, "frames")) {
        if (nt != 2 || (strcmp(tok[1], "on") && strcmp(tok[1], "off"))) {
            o.f("ERR usage: frames on|off");
            return false;
        }
        u->set_frames = true;
        u->frames_on = !strcmp(tok[1], "on");
        o.f("OK frames=%s", u->frames_on ? "on" : "off");
        return true;
    }

    if (!strcmp(cmd, "drop")) {
        uint32_t d;
        if (nt != 2 || !unum(tok[1], &d) || d < 1 || d > DROP_MAX) {
            o.f("ERR usage: drop <N>, 1..%u", (unsigned)DROP_MAX);
            return false;
        }
        u->set_drop = true;
        u->drop = d;
        o.f("OK drop=%u", (unsigned)d);
        return true;
    }

    if (!strcmp(cmd, "cliptest")) {
        int ch = -1;
        for (int i = 0; nt == 2 && i < 3; ++i)
            if (!strcmp(tok[1], CH_NAME[i])) ch = i;
        if (ch < 0) { o.f("ERR usage: cliptest v|ia|ib"); return false; }
        Values v = s.cur;
        double x;
        if (ch == 0) x = v.v = CLIP_TEST * fs_peak_v(s.cal) / SQRT2;
        else if (ch == 1) x = v.ia = CLIP_TEST * fs_peak_i(s.cal.gia) / SQRT2;
        else x = v.ib = CLIP_TEST * fs_peak_i(s.cal.gib) / SQRT2;
        u->set_vals = true;
        u->vals = v;
        u->clip = ch;
        o.f("OK cliptest %s=%.3f %s rms (%d %% of full scale, over range on purpose: clip flag%s); "
            "any set or normal ends it", CH_NAME[ch], x, ch ? "A" : "V", (int)(CLIP_TEST * 100 + 0.5),
            ch == 1 ? "; an IA clip also counts as IOC" : "");
        return true;
    }

    if (!strcmp(cmd, "cal")) {
        Cal cal = s.cal;
        bool have[4] = {false, false, false, false};
        for (int t = 1; t < nt; ++t) {
            char *eq = strchr(tok[t], '=');
            uint32_t x;
            if (!eq || !unum(eq + 1, &x)) { o.f("ERR expected key=integer, got '%s'", tok[t]); return false; }
            *eq = '\0';
            if (!strcmp(tok[t], "gv")) { cal.gv = x; have[0] = true; }
            else if (!strcmp(tok[t], "gia")) { cal.gia = x; have[1] = true; }
            else if (!strcmp(tok[t], "gib")) { cal.gib = x; have[2] = true; }
            else if (!strcmp(tok[t], "div")) { cal.div = x; have[3] = true; }
            else { o.f("ERR unknown key '%s' (gv gia gib div)", tok[t]); return false; }
        }
        if (!(have[0] && have[1] && have[2] && have[3])) {
            o.f("ERR usage: cal gv=<GAIN_V> gia=<GAIN_IA> gib=<GAIN_IB> div=19|23");
            return false;
        }
        if (cal.div != 19 && cal.div != 23) { o.f("ERR div must be 19 (180k) or 23 (220k)"); return false; }
        const uint32_t g[3] = {cal.gv, cal.gia, cal.gib};
        const double nom[3] = {(double)GAIN_V_PER_DIV * cal.div, (double)GAIN_I_NOM, (double)GAIN_I_NOM};
        const double tol[3] = {CAL_TOL_V, CAL_TOL_I, CAL_TOL_I};
        for (int i = 0; i < 3; ++i) {
            if (g[i] < 1 || g[i] > GAIN_MAX || fabs(g[i] / nom[i] - 1.0) > tol[i]) {
                o.f("ERR %s %u is not a plausible calibration (nominal %.0f +-%d %% for div %u)",
                    i == 0 ? "gv" : (i == 1 ? "gia" : "gib"), (unsigned)g[i], nom[i], (int)(tol[i] * 100 + 0.5),
                    cal.div);
                return false;
            }
        }
        if (s.clip < 0 && !range_ok(s.cur, cal, o)) return false;
        u->set_cal = true;
        u->cal = cal;
        o.f("OK cal gv=%u gia=%u gib=%u div=%u (limits v %.3f V rms, i %.3f A rms)", (unsigned)cal.gv,
            (unsigned)cal.gia, (unsigned)cal.gib, cal.div, limit_rms_v(cal), limit_rms_i(cal.gia));
        return true;
    }

    o.f("ERR unknown command '%s' (help)", cmd);
    return false;
}

}  // namespace mcsim
