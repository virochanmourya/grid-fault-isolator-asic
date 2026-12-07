// -----------------------------------------------------------------------------
// sim.h
// SIM mode (-DSIM_MODE=1): synthetic V, IA, IB for hardware-in-the-loop fault
// injection ("secondary injection"), set live with text commands on the Teensy's
// USB serial (docs/FAULT_INJECTION_PLAN.md, laptop/fault_injector.py).
// Plain C++11, no Arduino calls: test/run_sim_test.py builds the same code on a PC.
//
// Values are in real units at the transformer side (V rms, A rms). Conversion =
// model/gen_vectors.py FrontEnd without noise: pin = 1.65 V + v / divider (V) or
// 1.65 V + i x 31.25 mV/A (I), code = floor(pin / 3.3 V x 4096 + 0.5) clamped to
// 0..4095, the same code 8 times, raw = 2 x sum. The divider and the CT ratio come
// from the gains the core runs with (GAIN_V = 3300 x divider, GAIN_I = 3300 / (V/A)),
// set with "cal", so the core reads back the injected values before and after a
// calibration.
//
// Commands (one per line, replies "OK ..." / "ERR ..."; "help" lists them):
//   set v=<V> ia=<A> ib=<A> i=<A> ph=<deg> f=<Hz>   any subset, applied together
//   v / ia / ib / i / ph / f <value>                  one value
//   ramp <ms>          0 = step; > 0: later changes ramp linearly over this time
//   frames on|off      off = link loss (SEQ keeps counting)
//   drop <N>           do not send the next N frames (SEQ advances: counted as dropped)
//   cliptest v|ia|ib   over-range one channel on purpose (clip flag); any set ends it
//   cal gv=<GAIN_V> gia=<GAIN_IA> gib=<GAIN_IB> div=19|23
//   normal             SIM_V_NOM_MV, SIM_I_NORMAL_MA on IA and IB, 0 deg, 50 Hz, frames on
//   status, help
// Every change takes effect at the next sample-period (frame) boundary.
// -----------------------------------------------------------------------------
#ifndef MC_SIM_H
#define MC_SIM_H

#include <stddef.h>
#include <stdint.h>

#include "frame.h"

// Boot / "normal" values. SIM_V_NOM_MV must equal firmware/esp32/config.h CFG_CAL_V_NOM
// and SIM_VDIV the divider of CFG_CAL_GAIN_V (test/run_sim_test.py checks both). The
// fault injector sends its own "cal" and "set" on connect; these only cover the time before.
#ifndef SIM_V_NOM_MV
#define SIM_V_NOM_MV     14000    // mV RMS = CFG_CAL_V_NOM. ASSUMED (transformer not measured)
#endif
#ifndef SIM_I_NORMAL_MA
#define SIM_I_NORMAL_MA  1000     // mA RMS normal load, below 0.9 x SOC_THR (1575 mA, demo preset). DEFAULT
#endif
#ifndef SIM_VDIV
#define SIM_VDIV         19       // 180k/10k divider; 23 with the 220k part (GAIN_V 75 900)
#endif

namespace mcsim {

const unsigned N_CH = mcframe::N_CH;
const double   BIAS_V     = 1.65;
const double   VREF_V     = 3.3;
const int      CODES      = 4096;
const int      CODE_MID   = 2048;
// The core flags a sample as clipped when the raw word's top byte is 0x00 or 0xFF
// (dsp_seq clip_rail): ADC code < 16 or > 4079. 2031 codes around 2048.5 stay inside.
const int      PEAK_CODES = 2031;
const double   MARGIN     = 0.9;          // values above 90 % of that peak are refused
const double   CLIP_TEST  = 1.2;          // cliptest: 120 % of the clip-free full scale
const double   F_MIN = 45.0, F_MAX = 65.0, PH_MAX = 360.0;
const uint32_t RAMP_MAX_MS = 60000, DROP_MAX = 255, GAIN_MAX = 524288;
const uint32_t GAIN_V_PER_DIV = 3300;     // GAIN_V = 3300 x divider (SPEC 4.2)
const uint32_t GAIN_I_NOM = 105600;       // 31.25 mV/A
const double   CAL_TOL_V = 0.15, CAL_TOL_I = 0.11;   // plausible calibration range (laptop calib.py)

struct Values {          // at the transformer side
    double v;            // V rms
    double ia, ib;       // A rms
    double ph;           // current lag behind V, degrees (180 = reverse power)
    double f;            // Hz
};

struct Cal {
    uint32_t gv, gia, gib;   // the gains the core runs with (CFG_CAL_GAIN_*)
    unsigned div;            // divider on the board: 19 (180k) or 23 (220k)
};

struct Counters {            // filled by the sketch, shown by "status"
    uint32_t periods, sent, late, missed, busy;
};

struct State {               // owned by the sample ISR
    Cal cal;
    Values cur;              // target values (reached at the end of a ramp)
    Values from;             // values at the start of the active ramp
    uint32_t ramp_ms;        // ramp time for the next change
    uint32_t ramp_n, ramp_k; // samples in the active ramp, samples done
    double fs;               // sample rate, Hz
    double phase;            // V phase, cycles in [0, 1)
    bool frames_on;
    uint32_t drop_left;
    int clip;                // -1, or the channel over-ranged by cliptest
    uint32_t n_off, n_drop;  // frames not sent: frames off, drop
};

struct Update {              // one command's effect, applied at a frame boundary
    bool set_vals; Values vals;
    bool set_ramp; uint32_t ramp_ms;
    bool set_frames; bool frames_on;
    bool set_drop; uint32_t drop;
    bool set_cal; Cal cal;
    int clip;                // -2 = unchanged, -1 = end the clip test, 0..2 = channel
};

void   sim_init(State *s, double fs_hz);          // boot state: normal values, nominal gains
Values sim_normal();
Cal    sim_cal_nominal(unsigned div);

// ADC code (0..4095) of an instantaneous value: volts with GAIN_V gv, amperes with GAIN_I gi.
int    code_v(double v, uint32_t gv);
int    code_i(double i, uint32_t gi);
// Full scale before the clip rail (peak) and the accepted limit (rms), per channel.
double fs_peak_v(const Cal &c);
double fs_peak_i(uint32_t gi);
double limit_rms_v(const Cal &c);
double limit_rms_i(uint32_t gi);

// Parse one command line against a snapshot of the state. Writes the reply (one or
// more lines separated by '\n', no final newline) and returns true when *u holds a
// change to apply with sim_apply at the next frame boundary.
bool   sim_parse(const State &s, const Counters &c, const char *line, Update *u, char *reply, size_t n);
void   sim_apply(State *s, const Update &u);
// One sample period: raw words for V, IA, IB; true = send this frame.
bool   sim_next(State *s, uint16_t raw[N_CH]);

}  // namespace mcsim

#endif
