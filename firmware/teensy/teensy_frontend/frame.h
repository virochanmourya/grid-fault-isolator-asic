// -----------------------------------------------------------------------------
// frame.h
// Teensy -> core frame v1 (SPEC 5.1) and the test-pattern generator. Plain
// C++11, no Arduino calls, so test/host_frame_test.cpp builds the same code on
// a PC and checks it against model/params.py and model/mc_model.py.
//
// Frame (9 bytes): 0xA5, SEQ, V, IA, IB (u16 big-endian, raw in the top
// SAMPLE_W bits, low 16-SAMPLE_W bits 0), CRC-8 (poly 0x07, init 0x00, MSB
// first, no reflection, no final XOR) over bytes 0-7.
//
// Raw word (SPEC 9.1, 6.1, 4.2): 2 x (sum of 8 12-bit readings), 0..65520,
// 1 count = 3.3 V / 65536 at the ADC pin, 1.65 V bias = 32768.
// -----------------------------------------------------------------------------
#ifndef MC_FRAME_H
#define MC_FRAME_H

#include <stddef.h>
#include <stdint.h>

namespace mcframe {

const uint8_t  FRAME_SYNC = 0xA5;      // sync = frame version 1
const size_t   FRAME_LEN  = 9;
const uint8_t  CRC8_POLY  = 0x07;
const uint8_t  CRC8_INIT  = 0x00;
const unsigned N_CH       = 3;         // V, IA, IB (frame order)
const unsigned CH_V = 0, CH_IA = 1, CH_IB = 2;

const unsigned RAW_W      = 16;        // field width on the wire
const unsigned ADC_BITS   = 12;        // Teensy 4.0 ADC resolution
const unsigned N_AVG_LOG2 = 3;         // 8 readings per channel per frame
const unsigned N_AVG      = 1u << N_AVG_LOG2;
// sum of N_AVG readings is ADC_BITS + N_AVG_LOG2 = 15 bits; x2 fills UQ16
const unsigned WORD_SHIFT = RAW_W - ADC_BITS - N_AVG_LOG2;
const uint32_t SUM_MAX    = N_AVG * ((1u << ADC_BITS) - 1u);   // 32760
const uint32_t SUM_MID    = N_AVG << (ADC_BITS - 1);           // 16384 -> word 32768

uint8_t crc8(const uint8_t *data, size_t n, uint8_t crc = CRC8_INIT);

// Mask that keeps the top sample_w bits of a 16-bit field (sample_w 8..16).
uint16_t field_mask(unsigned sample_w);

// 16-bit raw word from the sum of N_AVG ADC readings (sum <= SUM_MAX).
uint16_t word_from_sum(uint32_t sum);

// Build one frame. raw[] are 16-bit words; the low 16-sample_w bits are cleared.
void pack(uint8_t out[FRAME_LEN], uint8_t seq, const uint16_t raw[N_CH], unsigned sample_w);

// Check sync and CRC of a received frame and extract its fields.
bool unpack(const uint8_t in[FRAME_LEN], uint8_t *seq, uint16_t raw[N_CH]);

// Synthetic sine waves for bring-up without the analog board (TEST_PATTERN).
// Each channel: SUM_MID + amp*sin(2*pi*f*n/fs - lag), in ADC-sum counts,
// clamped to 0..SUM_MAX and converted with word_from_sum, so every word is one
// the ADC path could produce.
struct SineGen {
    uint32_t phase;            // UQ0.32 cycles of the fundamental
    uint32_t step;             // round(f / fs * 2^32)
    float    amp_sum[N_CH];    // peak amplitude, ADC-sum counts (= word counts / 2^WORD_SHIFT)
    uint32_t lag[N_CH];        // UQ0.32 cycles, positive = lagging
};

// amp_word: peak amplitude in 16-bit word counts; lag_deg: lag behind phase 0.
void sine_init(SineGen *g, double f_hz, double fs_hz,
               const double amp_word[N_CH], const double lag_deg[N_CH]);
// Words for the current sample, then advance one sample.
void sine_next(SineGen *g, uint16_t raw[N_CH]);

}  // namespace mcframe

#endif
