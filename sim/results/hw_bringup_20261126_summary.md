# Two-board radio bring-up, 26 Nov 2026: summary

Bitstreams: fpga/build/bringup/A/basys3_radio_bringup_A.bit (board A, serial 210183637234, Ra-02 on JB) and
.../B/basys3_radio_bringup_B.bit (board B, serial 210183637250, Ra-02 on JA). RTL at commit d4bc794.
Switches: A SW15 = 0, B SW15 = 1, SW1:0 = 00, SW3:2 = 00 (channel 0). TX +2 dBm (PA_BOOST). Bench, antennas fitted.
Raw per-run reports: hw_bringup_20261126_2051 (status), _2052 (SF7 dump), _2057 (4b/4c), _2058 (SF7 frames),
_2059 (FSK); raw UART lines in hw_logs/20261126_*.

| Stage | Result | Label |
|---|---|---|
| 4a RegVersion + register read-back (SF7) | PASS: 0x12 on both; config identical (OpMode 0x8D, Frf 6C4B33 = 433.175 MHz, PaConfig 0x80, ModemCfg 72/74/04, sync 0x12); only live registers differ | HW-MEASURED |
| 4b TX-only, SF7, continuous 3 s | PASS: A 57 / B 57 TxDone on DIO0, 0 TX errors, 0 canary re-inits | HW-MEASURED |
| 4c live RSSI, SF7 | PASS: idle A -106.5 / B -109.0 dBm; other board TX: A -47.0 / B -48.0 dBm (+59.5 / +61.0 dB) | HW-MEASURED |
| 4d SF7, 200 frames A->B | PASS: 200/200 TxDone, IrqFlags TxDone 200/200, OpMode 0x89 200/200; TX cmd->DIO0 51.618 ms (51.617-51.619); PER 0.0 %; pkt RSSI -59.3 dBm (-64..-54); last-frame SNR +9.50 dB | HW-MEASURED |
| 4d SF7, 200 frames B->A | PASS: 200/200 TxDone; TX cmd->DIO0 51.618 ms (51.615-51.619); PER 0.5 % (1 lost, 0 bad payload, 0 CRC err); pkt RSSI -58.8 dBm (-62..-57); last-frame SNR +9.75 dB | HW-MEASURED |
| 4d FSK, 200 frames A->B | FAIL: test timed out, 101 TX attempts, 86 without PacketSent; B received 15/200 (PER 92.5 %); TX cmd->DIO0 4.286 ms when it worked | FAIL |
| 4d FSK, 200 frames B->A | FAIL (not a clean run: A was still in its timed-out test): 197/200 PacketSent, A 0 good / 11 bad | FAIL |
| 4e SF7 <-> FSK switch timing | NOT RUN (stopped at the first FAIL) | NOT RUN |

SNR is RegPktSnrValue (0x19) read once after each run (last frame only); the harness does not log per-frame SNR.

## FSK failure: what was measured

- Canary re-inits jump right after the SF7 -> FSK switch, before any traffic: A 0 -> 30, B 0 -> 24 within ~0.3 s,
  then ~50/s (every 10 ms check fails), until the board receives its first FSK frame; then FSK idle is stable
  (OpMode 0x0D, IrqFlags1 0xDA = ModeReady/RxReady/PllLock, canary constant for 5 s).
- During A->B, every frame B received correctly is followed by one canary re-init on A (the transmitter).
- Reproduced on B alone (A quiet, no traffic for 3 s): switch B to SF7 and back to FSK -> canary 228 -> 255
  (saturated) in 0.5 s. Register reads in IDLE during the storm: RegOpMode 0x09 (Standby), IrqFlags1 0x10
  (PllLock, ModeReady = 0), then RegOpMode 0x0C (FSRX, never written by the RTL), IrqFlags1 0x18 (ModeReady = 0).
- So the radio accepts the FSK RX request but does not reach RX within the 10 ms canary period; the canary
  then resets the radio and the slow entry restarts. LoRa SF7 at the same TX power: 0 canary events, 0 TX errors.
- FSK configuration read back correct on both boards: 50 kb/s (0x0280), Fdev 25 kHz (0x019A), 433.975 MHz
  (Frf 6C7E66 = channel 0 + 4), RxBw 0x0A, preamble 4 B, sync 3 B 2D D4 4C, variable length + CRC, PaConfig 0x80.
