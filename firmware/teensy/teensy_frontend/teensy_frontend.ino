// -----------------------------------------------------------------------------
// teensy_frontend
// Teensy 4.0 front end of the metering core: samples V, IA, IB at FS_HZ with 8x
// oversampling and sends one 9-byte frame per sample period on Serial1 TX
// (pin 1, UART_IN_BAUD 8N1) to the FPGA input teensy_rx (SPEC 5.1).
//
// Timing: IntervalTimer (PIT, 24 MHz crystal clock) fires every 1/FS_HZ s. Its
// ISR runs one conversion burst on ADC1 and ADC2 together (12 rounds, schedule
// below), packs the frame and queues it on Serial1. The frame goes out on the
// wire right after the ISR, so the idle time between frames is the period minus
// the 90 us frame (66 us at 6.4 kS/s, SPEC 5.1 asks for >= 30 bit times).
// loop() only blinks the LED and, with DEBUG_USB, prints statistics.
// Start-up: the first frame leaves BOOT_SETTLE_MS (2 s) after power-up, so the
// analog bias VBIAS has settled (LED on steady until then).
// SIM_MODE (fault-injection demo): synthetic V, IA, IB instead of the ADC, set live
// with text commands on USB serial (sim.h; laptop/fault_injector.py).
//
// Pins: SIG_V 14/A0, SIG_IA 15/A1, SIG_IB 16/A2 (1.65 V bias, 0-3.3 V);
//       Serial1 TX 1 -> FPGA; pin 0 (RX1) goes to an undriven spare FPGA pin:
//       INPUT_DISABLE, receiver off, never an output; LED 13 heartbeat.
// Details, timing budget and open questions: ../NOTES.md
// -----------------------------------------------------------------------------
#include <ADC.h>
#include <IntervalTimer.h>

#include "frame.h"
#include "sim.h"

// ---- Build options -----------------------------------------------------------
#ifndef TEST_PATTERN
#define TEST_PATTERN 0      // 1 = synthetic sines instead of ADC data (bring-up)
#endif
#ifndef DEBUG_USB
#define DEBUG_USB 0         // 1 = about once per second, statistics on USB Serial
#endif
#ifndef SIM_MODE
#define SIM_MODE 0          // 1 = fault-injection SIM mode: commands on USB Serial (sim.h)
#endif
#if SIM_MODE && TEST_PATTERN
#error "SIM_MODE and TEST_PATTERN are separate builds: set only one"
#endif

// ---- Must match the FPGA build (SPEC 3.1) -------------------------------------
#ifndef FS_HZ
#define FS_HZ 6400          // S/s per channel
#endif
#ifndef SAMPLE_W
#define SAMPLE_W 16         // raw field width, top bits of the 16-bit field
#endif
#ifndef UART_IN_BAUD
#define UART_IN_BAUD 1000000
#endif

// ---- Test pattern (TEST_PATTERN = 1) -------------------------------------------
// Amplitudes in core units; counts = RMS * sqrt(2) * 65536 / GAIN with the
// GAIN reset values (SPEC 4.2, 5.3), so the core reports these values unchanged.
#define TP_FREQ_HZ     50.0      // mains frequency (FS_HZ = 50 * 2^CYC_LOG2)
#define TP_V_RMS_MV    14000.0   // V_NOM reset value (SPEC 5.3)
#define TP_IA_RMS_MA   1000.0    // T02 normal load (SPEC 7)
#define TP_IB_RMS_MA   1000.0
#define TP_IA_LAG_DEG  0.0       // current lag behind V; 60 = PF 0.5 lagging
#define TP_IB_LAG_DEG  0.0
#define TP_GAIN_V      62700.0   // UQ8.16, mV per count x 65536 (SPEC 5.3 GAIN_V)
#define TP_GAIN_I      105600.0  // UQ8.16, mA per count x 65536 (SPEC 5.3 GAIN_IA/IB: 31.25 mV/A at the ADC)

// ---- Firmware tunables (DEFAULT) -------------------------------------------------
#define ADC_CONV_SPEED  ADC_CONVERSION_SPEED::HIGH_SPEED   // ADCK = 150 MHz / 4 = 37.5 MHz
// Slowest sample time (long sample + 25 ADCK): the pins are fed through ~3 kOhm
// (unbuffered RC filter). Burst estimate 12 x ~2.1 us = ~25 us < 40 us (NOTES 4.1).
#define ADC_SAMP_SPEED  ADC_SAMPLING_SPEED::VERY_LOW_SPEED
#define PIT_PRIORITY    16      // above systick (32), Serial1 (64) and USB
#define LATE_TOL_NS     2000    // period start more than this off nominal = late
#define CONV_TIMEOUT_NS 20000   // one ADC round longer than this = ADC error
#define BURST_WARN_US   40      // DEBUG_USB warns above these (ISR limit 66 us, NOTES 4.1)
#define ISR_WARN_US     60
// No frames until this long after power-up (millis() since reset), in every mode:
// VBIAS (1k/1k, C_BIAS4 470 uF, tau 0.24 s) must settle first, or the core sees a
// large DC error, raises IOC/SOC and locks out in WAIT_V. Model + RTL check of
// 5 Nov 2026 (tools/scenarios/README.md): 2.0 s clean, 1.0 s is the edge at 470 uF.
#ifndef BOOT_SETTLE_MS
#define BOOT_SETTLE_MS  2000    // DEFAULT
#endif

using namespace mcframe;

static_assert(FS_HZ >= 1600 && FS_HZ <= 25600, "FS_HZ outside SPEC 3.1 range");
static_assert(24000000 % FS_HZ == 0, "PIT (24 MHz) cannot make 1/FS_HZ exactly");
static_assert(SAMPLE_W >= 8 && SAMPLE_W <= 16, "SAMPLE_W outside SPEC 3.1 range");
// 9 bytes x 10 bits plus >= 30 idle bit times (SPEC 5.1) per sample period
static_assert((long long)(FRAME_LEN * 10 + 30) * FS_HZ <= UART_IN_BAUD,
              "frame plus idle gap does not fit in one sample period");
static_assert((uint64_t)FS_HZ * 65535u <= 0xFFFFFFFFu, "1 s of DEBUG_USB sums overflows u32");
static_assert(BOOT_SETTLE_MS >= 0 && BOOT_SETTLE_MS <= 10000, "BOOT_SETTLE_MS outside 0..10000 ms");

const uint8_t PIN_V   = 14;   // A0
const uint8_t PIN_IA  = 15;   // A1
const uint8_t PIN_IB  = 16;   // A2
const uint8_t PIN_LED = 13;
const uint8_t PIN_CH[N_CH] = {PIN_V, PIN_IA, PIN_IB};

// ---- Conversion schedule ----------------------------------------------------------
// 12 rounds; in each, ADC1 (adc0) and ADC2 (adc1) start together on two different
// channels. Every channel gets 8 readings, 4 on each ADC, and the mean round
// index of its readings is 5.5 for all three channels. The averaged reading of a
// channel is the signal at the mean time of its readings, so the three channels
// share one effective sampling instant (skew 0 by construction), and the
// ADC1->ADC2 start offset inside a round cancels (4 + 4 per channel).
struct Round {
    uint8_t a1;   // channel converted on ADC1
    uint8_t a2;   // channel converted on ADC2
};
const unsigned N_ROUNDS = N_CH * N_AVG / 2;
constexpr Round SCHED[N_ROUNDS] = {
    {CH_IA, CH_IB}, {CH_IB, CH_V}, {CH_V, CH_IA}, {CH_IA, CH_V},
    {CH_V, CH_IB},  {CH_IB, CH_IA}, {CH_IA, CH_IB}, {CH_IB, CH_V},
    {CH_V, CH_IA},  {CH_IA, CH_V},  {CH_V, CH_IB},  {CH_IB, CH_IA},
};

// ---- State shared with the ISR -----------------------------------------------------
// (all types sit above the first function: the .ino prototype generator inserts
// its prototypes there)
ADC *adc = new ADC();
IntervalTimer sample_timer;

static uint8_t  seq_q;                 // SEQ of the next frame, starts at 0
static uint32_t nominal_cyc;           // CPU cycles per sample period
static uint32_t late_tol_cyc;
static uint32_t conv_timeout_cyc;
static uint32_t last_entry_cyc;
static bool     have_last;
static int      tx_free_idle;          // Serial1.availableForWrite() when empty

// cumulative since boot, written by the ISR only
static volatile uint32_t n_periods;    // ISR runs (= sample periods)
static volatile uint32_t n_sent;       // frames queued on Serial1
static volatile uint32_t n_late;       // period start off nominal by > LATE_TOL_NS
static volatile uint32_t n_missed;     // whole periods without an ISR run
static volatile uint32_t n_busy;       // line not idle at queue time: frame skipped
static volatile uint32_t n_adc_err;    // ADC round timed out: frame skipped

#if TEST_PATTERN
static SineGen sine;
#endif
#if SIM_MODE
// The ISR owns sim; loop() parses a command against a copy and hands the change over in
// sim_pend, which the ISR applies at the start of the next sample period (frame boundary).
static mcsim::State  sim;
static mcsim::Update sim_pend;
static volatile bool sim_pend_ready;
#endif

#if DEBUG_USB
struct Stats {
    uint32_t n;
    uint16_t min[N_CH], max[N_CH];
    uint32_t sum[N_CH];
    uint32_t isr_max_cyc;
    uint32_t burst_max_cyc;            // first ADC start to last result, max over the window
    uint32_t round_cyc[N_ROUNDS];      // last period: start of each round, from ISR entry
    uint32_t periods, sent, late, missed, busy, adc_err;   // cumulative copies
};
static Stats acc;                      // ISR only
static Stats pub;                      // handed to loop() while pub_ready
static volatile bool pub_ready;
#endif

constexpr bool sched_ok()
{
    for (unsigned ch = 0; ch < N_CH; ++ch) {
        unsigned n1 = 0, n2 = 0, idx = 0;
        for (unsigned r = 0; r < N_ROUNDS; ++r) {
            if (SCHED[r].a1 == SCHED[r].a2) return false;
            if (SCHED[r].a1 == ch) { ++n1; idx += r; }
            if (SCHED[r].a2 == ch) { ++n2; idx += r; }
        }
        // 4 + 4 readings, index sum 44 = 8 x 5.5 (centre of rounds 0..11)
        if (n1 != N_AVG / 2 || n2 != N_AVG / 2 || 2 * idx != N_AVG * (N_ROUNDS - 1)) return false;
    }
    return true;
}
static_assert(sched_ok(), "conversion schedule is not balanced");

#if DEBUG_USB
static void stats_reset(Stats *s)
{
    s->n = 0;
    s->isr_max_cyc = 0;
    s->burst_max_cyc = 0;
    for (unsigned ch = 0; ch < N_CH; ++ch) {
        s->min[ch] = 0xFFFF;
        s->max[ch] = 0;
        s->sum[ch] = 0;
    }
}
#endif

static inline bool tx_idle()
{
    // software ring empty and LPUART6 (Serial1) shift register done
    return Serial1.availableForWrite() == tx_free_idle && (LPUART6_STAT & LPUART_STAT_TC);
}

// ---- Sample-period ISR ---------------------------------------------------------------
static void sample_isr()
{
    const uint32_t t_entry = ARM_DWT_CYCCNT;
    if (have_last) {
        const uint32_t d = t_entry - last_entry_cyc;
        const uint32_t dev = d > nominal_cyc ? d - nominal_cyc : nominal_cyc - d;
        if (dev > late_tol_cyc) ++n_late;
        if (d > nominal_cyc + nominal_cyc / 2) n_missed += (d + nominal_cyc / 2) / nominal_cyc - 1;
    }
    last_entry_cyc = t_entry;
    have_last = true;
    ++n_periods;

    uint16_t raw[N_CH];
    bool ok = true;
#if SIM_MODE
    if (sim_pend_ready) {
        mcsim::sim_apply(&sim, sim_pend);
        sim_pend_ready = false;
    }
    const bool sim_send = mcsim::sim_next(&sim, raw);      // false: frames off or drop
#elif TEST_PATTERN
    sine_next(&sine, raw);
#else
    uint32_t sum[N_CH] = {0, 0, 0};
    for (unsigned r = 0; r < N_ROUNDS; ++r) {
#if DEBUG_USB
        acc.round_cyc[r] = ARM_DWT_CYCCNT - t_entry;
#endif
        adc->adc0->startReadFast(PIN_CH[SCHED[r].a1]);
        adc->adc1->startReadFast(PIN_CH[SCHED[r].a2]);
        const uint32_t t_round = ARM_DWT_CYCCNT;
        while (!(adc->adc0->isComplete() && adc->adc1->isComplete())) {
            if (ARM_DWT_CYCCNT - t_round > conv_timeout_cyc) {
                ok = false;
                break;
            }
        }
        sum[SCHED[r].a1] += (uint16_t)adc->adc0->readSingle();
        sum[SCHED[r].a2] += (uint16_t)adc->adc1->readSingle();
    }
#if DEBUG_USB
    const uint32_t t_burst = ARM_DWT_CYCCNT - t_entry - acc.round_cyc[0];
    if (t_burst > acc.burst_max_cyc) acc.burst_max_cyc = t_burst;
#endif
    for (unsigned ch = 0; ch < N_CH; ++ch)
        raw[ch] = word_from_sum(sum[ch]);
#endif

    // A frame that cannot keep the idle gap, or holds a bad reading, is not
    // sent; SEQ still advances, so the core counts it as dropped (REQ-04) and
    // compensates the energy (REQ-10).
    if (!ok) {
        ++n_adc_err;
#if SIM_MODE
    } else if (!sim_send) {
        // SIM "frames off" / "drop": not sent, SEQ still advances
#endif
    } else if (!tx_idle()) {
        ++n_busy;
    } else {
        uint8_t f[FRAME_LEN];
        pack(f, seq_q, raw, SAMPLE_W);
        Serial1.write(f, FRAME_LEN);
        ++n_sent;
    }
    ++seq_q;

#if DEBUG_USB
    const uint16_t m = field_mask(SAMPLE_W);
    for (unsigned ch = 0; ch < N_CH; ++ch) {
        const uint16_t x = (uint16_t)(raw[ch] & m);    // value as sent
        if (x < acc.min[ch]) acc.min[ch] = x;
        if (x > acc.max[ch]) acc.max[ch] = x;
        acc.sum[ch] += x;
    }
    ++acc.n;
    const uint32_t t_isr = ARM_DWT_CYCCNT - t_entry;
    if (t_isr > acc.isr_max_cyc) acc.isr_max_cyc = t_isr;
    if (acc.n >= (uint32_t)FS_HZ) {
        if (!pub_ready) {                              // else loop() is late: skip
            acc.periods = n_periods;
            acc.sent = n_sent;
            acc.late = n_late;
            acc.missed = n_missed;
            acc.busy = n_busy;
            acc.adc_err = n_adc_err;
            pub = acc;
            __asm__ volatile("" ::: "memory");
            pub_ready = true;
        }
        stats_reset(&acc);
    }
#endif
}

// ---- Setup ----------------------------------------------------------------------------
static void halt_blink(uint32_t ms)
{
    for (;;) {
        digitalWriteFast(PIN_LED, !digitalReadFast(PIN_LED));
        delay(ms);
    }
}

#if !TEST_PATTERN
static bool adc_setup()
{
    ADC_Module *mods[2] = {adc->adc0, adc->adc1};
    for (ADC_Module *m : mods) {
        m->setAveraging(1);                 // no hardware averaging: 8 single readings
        m->setResolution(ADC_BITS);
        m->setConversionSpeed(ADC_CONV_SPEED);
        m->setSamplingSpeed(ADC_SAMP_SPEED);
        m->wait_for_cal();
        m->singleMode();
        for (unsigned ch = 0; ch < N_CH; ++ch)
            if (!m->checkPin(PIN_CH[ch])) return false;
        if (m->fail_flag != ADC_Error::ADC_ERROR::CLEAR) return false;
    }
    return true;
}
#endif

void setup()
{
    pinMode(PIN_LED, OUTPUT);
    for (unsigned ch = 0; ch < N_CH; ++ch)
        pinMode(PIN_CH[ch], INPUT_DISABLE);   // analog: no keeper, no pull

    // TX on pin 1. begin() also makes pin 0 the RX input with a pull-up; nothing
    // drives that FPGA line, so pin 0 becomes a plain input with no pull/keeper
    // (never an output), and the unused receiver is switched off so the now
    // unconnected RX input cannot raise interrupts.
    Serial1.begin(UART_IN_BAUD, SERIAL_8N1);
    pinMode(0, INPUT_DISABLE);
    LPUART6_CTRL &= ~(LPUART_CTRL_RE | LPUART_CTRL_RIE | LPUART_CTRL_ILIE);
    tx_free_idle = Serial1.availableForWrite();

#if DEBUG_USB || SIM_MODE
    Serial.begin(115200);                     // USB: rate is ignored
#endif
#if DEBUG_USB
    stats_reset(&acc);
#endif
#if SIM_MODE
    mcsim::sim_init(&sim, FS_HZ);             // boot state = the normal scenario
#endif

    nominal_cyc = F_CPU_ACTUAL / FS_HZ;
    late_tol_cyc = (uint32_t)((uint64_t)F_CPU_ACTUAL * LATE_TOL_NS / 1000000000u);
    conv_timeout_cyc = (uint32_t)((uint64_t)F_CPU_ACTUAL * CONV_TIMEOUT_NS / 1000000000u);

#if TEST_PATTERN
    const double k = 1.4142135623730951 * 65536.0;
    const double amp[N_CH] = {TP_V_RMS_MV * k / TP_GAIN_V, TP_IA_RMS_MA * k / TP_GAIN_I,
                              TP_IB_RMS_MA * k / TP_GAIN_I};
    const double lag[N_CH] = {0.0, TP_IA_LAG_DEG, TP_IB_LAG_DEG};
    sine_init(&sine, TP_FREQ_HZ, FS_HZ, amp, lag);
#else
    if (!adc_setup()) halt_blink(50);         // no frames: the core sees link loss
#endif

    // VBIAS settle time (BOOT_SETTLE_MS above): LED on steady, no frames yet.
    digitalWriteFast(PIN_LED, HIGH);
    while (millis() < (uint32_t)BOOT_SETTLE_MS) {
    }

    sample_timer.priority(PIT_PRIORITY);
    if (!sample_timer.begin(sample_isr, 1000000.0f / FS_HZ)) halt_blink(50);
}

#if SIM_MODE
// One SIM command line from USB: parse against a copy of the ISR's state, hand the
// change to the ISR (applied at the next frame boundary), print the reply.
static void sim_line(const char *line)
{
    static char reply[1400];
    while (sim_pend_ready) {                  // the previous change is applied within one period
    }
    mcsim::Counters c = {n_periods, n_sent, n_late, n_missed, n_busy};
    noInterrupts();
    const mcsim::State snap = sim;
    interrupts();
    mcsim::Update u;
    if (mcsim::sim_parse(snap, c, line, &u, reply, sizeof reply)) {
        noInterrupts();
        sim_pend = u;
        sim_pend_ready = true;
        interrupts();
    }
    Serial.print(reply);
    Serial.print('\n');
}
#endif

// ---- Loop: heartbeat, SIM commands and debug output -----------------------------------
void loop()
{
    // LED toggles every half second of sent frames (1 Hz); 4 Hz in TEST_PATTERN, 2 Hz in SIM.
    static uint32_t led_next = 0;
    const uint32_t half = TEST_PATTERN ? FS_HZ / 8 : (SIM_MODE ? FS_HZ / 4 : FS_HZ / 2);
    if ((int32_t)(n_sent - led_next) >= 0) {
        led_next = n_sent + half;
        digitalWriteFast(PIN_LED, !digitalReadFast(PIN_LED));
    }

#if SIM_MODE
    static char line[160];
    static size_t len = 0;
    static bool too_long = false;
    while (Serial.available() > 0) {
        const int ch = Serial.read();
        if (ch == '\r' || ch == '\n') {
            if (too_long) Serial.print("ERR line too long\n");
            else if (len) {
                line[len] = '\0';
                sim_line(line);
            }
            len = 0;
            too_long = false;
        } else if (len < sizeof line - 1) {
            line[len++] = (char)ch;
        } else {
            too_long = true;
        }
    }
#endif

#if DEBUG_USB && !SIM_MODE                    // SIM mode: "status" instead of the periodic print
    if (pub_ready) {
        static Stats s;
        static Stats prev;
        s = pub;
        __asm__ volatile("" ::: "memory");
        pub_ready = false;
        if (Serial) {
            const double cyc_us = F_CPU_ACTUAL / 1e6;
            Serial.printf("t=%lus frames=%lu late=%lu missed=%lu busy=%lu adc_err=%lu"
                          " (totals %lu/%lu/%lu/%lu/%lu) isr_max=%.2fus%s\n",
                          (unsigned long)(s.periods / FS_HZ),
                          (unsigned long)(s.sent - prev.sent),
                          (unsigned long)(s.late - prev.late),
                          (unsigned long)(s.missed - prev.missed),
                          (unsigned long)(s.busy - prev.busy),
                          (unsigned long)(s.adc_err - prev.adc_err),
                          (unsigned long)s.late, (unsigned long)s.missed,
                          (unsigned long)s.busy, (unsigned long)s.adc_err,
                          (unsigned long)s.sent, s.isr_max_cyc / cyc_us,
                          TEST_PATTERN ? " TEST_PATTERN" : "");
            static const char *const name[N_CH] = {"V ", "IA", "IB"};
            for (unsigned ch = 0; ch < N_CH; ++ch)
                Serial.printf("  %s min %5u max %5u mean %8.1f\n", name[ch], s.min[ch], s.max[ch],
                              (double)s.sum[ch] / s.n);
#if !TEST_PATTERN
            // centroid of each channel's round start times; ADC1/ADC2 offset cancels
            double c[N_CH] = {0, 0, 0};
            for (unsigned r = 0; r < N_ROUNDS; ++r) {
                c[SCHED[r].a1] += s.round_cyc[r];
                c[SCHED[r].a2] += s.round_cyc[r];
            }
            const double ns_ia = (c[CH_IA] - c[CH_V]) / N_AVG / cyc_us * 1e3;
            const double ns_ib = (c[CH_IB] - c[CH_V]) / N_AVG / cyc_us * 1e3;
            Serial.printf("  burst max %.2fus  skew IA-V %+.1fns IB-V %+.1fns"
                          " (IA-V %.4f deg at 50 Hz)\n",
                          s.burst_max_cyc / cyc_us, ns_ia, ns_ib, ns_ia * 1e-9 * 50.0 * 360.0);
            if (s.burst_max_cyc / cyc_us > BURST_WARN_US)
                Serial.printf("  WARNING: burst max %.2fus > %dus\n", s.burst_max_cyc / cyc_us,
                              BURST_WARN_US);
#endif
            if (s.isr_max_cyc / cyc_us > ISR_WARN_US)
                Serial.printf("  WARNING: isr_max %.2fus > %dus\n", s.isr_max_cyc / cyc_us,
                              ISR_WARN_US);
        }
        prev = s;
    }
#endif
}
