// -----------------------------------------------------------------------------
// frame.cpp
// Frame packing, CRC-8 and the test-pattern generator (see frame.h). No Arduino
// calls: the same file builds for the Teensy and for the host test.
// -----------------------------------------------------------------------------
#include "frame.h"

#include <math.h>

namespace mcframe {

// Bitwise, same algorithm as model/mc_model.py crc8(): MSB first, no
// reflection, no final XOR. 8 bytes x 8 steps is well under 1 us on the Teensy.
uint8_t crc8(const uint8_t *data, size_t n, uint8_t crc)
{
    for (size_t i = 0; i < n; ++i) {
        crc ^= data[i];
        for (int b = 0; b < 8; ++b)
            crc = (crc & 0x80u) ? (uint8_t)((crc << 1) ^ CRC8_POLY) : (uint8_t)(crc << 1);
    }
    return crc;
}

uint16_t field_mask(unsigned sample_w)
{
    return (uint16_t)(((1u << sample_w) - 1u) << (RAW_W - sample_w));
}

uint16_t word_from_sum(uint32_t sum)
{
    return (uint16_t)(sum << WORD_SHIFT);
}

void pack(uint8_t out[FRAME_LEN], uint8_t seq, const uint16_t raw[N_CH], unsigned sample_w)
{
    const uint16_t m = field_mask(sample_w);
    out[0] = FRAME_SYNC;
    out[1] = seq;
    for (unsigned ch = 0; ch < N_CH; ++ch) {
        const uint16_t r = (uint16_t)(raw[ch] & m);
        out[2 + 2 * ch] = (uint8_t)(r >> 8);       // big-endian
        out[3 + 2 * ch] = (uint8_t)(r & 0xFFu);
    }
    out[FRAME_LEN - 1] = crc8(out, FRAME_LEN - 1);
}

bool unpack(const uint8_t in[FRAME_LEN], uint8_t *seq, uint16_t raw[N_CH])
{
    if (in[0] != FRAME_SYNC || crc8(in, FRAME_LEN - 1) != in[FRAME_LEN - 1])
        return false;
    *seq = in[1];
    for (unsigned ch = 0; ch < N_CH; ++ch)
        raw[ch] = (uint16_t)((in[2 + 2 * ch] << 8) | in[3 + 2 * ch]);
    return true;
}

static const double TWO_POW_32 = 4294967296.0;
static const double PI_D = 3.14159265358979323846;

static uint32_t cycles_q32(double cycles)
{
    double c = cycles - floor(cycles);                 // wrap to [0, 1)
    return (uint32_t)(uint64_t)floor(c * TWO_POW_32 + 0.5);
}

void sine_init(SineGen *g, double f_hz, double fs_hz,
               const double amp_word[N_CH], const double lag_deg[N_CH])
{
    g->phase = 0;
    g->step = cycles_q32(f_hz / fs_hz);
    for (unsigned ch = 0; ch < N_CH; ++ch) {
        g->amp_sum[ch] = (float)(amp_word[ch] / (double)(1u << WORD_SHIFT));
        g->lag[ch] = cycles_q32(lag_deg[ch] / 360.0);
    }
}

void sine_next(SineGen *g, uint16_t raw[N_CH])
{
    const float rad_per_q32 = (float)(2.0 * PI_D / TWO_POW_32);
    for (unsigned ch = 0; ch < N_CH; ++ch) {
        const uint32_t ph = g->phase - g->lag[ch];          // wraps mod 2^32
        // signed phase in (-0.5, 0.5] cycles keeps sinf's argument small
        const float x = (float)(int32_t)ph * rad_per_q32;
        long s = (long)SUM_MID + lroundf(g->amp_sum[ch] * sinf(x));
        if (s < 0) s = 0;
        if (s > (long)SUM_MAX) s = (long)SUM_MAX;
        raw[ch] = word_from_sum((uint32_t)s);
    }
    g->phase += g->step;
}

}  // namespace mcframe
