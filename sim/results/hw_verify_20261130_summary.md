# Re-verification of tag paper-build-20261127 after a 3-day rewire (30 Nov 23:10 - 1 Dec 00:15, 2026)

Build: tag paper-build-20261127 (RTL unchanged since 15afb9d). Bitstreams checked by md5 before every flash: bring-up
A 18ed8794 / B c3360bfa, demo A 2465113d / B aebbc12b. Bench: board A Ra-02 on JB (jumpers), PCB on JA (JA3 = Teensy
TX1, JA8 = relay gate); board B Ra-02 on JA; fault copy A JC1 -> breadboard -> A JC2 + B JC2, GND A JC5 - B JC5;
antennas on both (distance not re-measured after the rewire); load board with the 12 V lamp on A's PCB relay; 12 V bench
supply (no mains). Pass criteria: those fixed on 27 Nov plus the lamp per trial (mismatch = FAIL).
Labels: HW-MEASURED (board counters / host times), HW-OBSERVED (operator), NOT RUN.

| Step | Result | Key numbers | File |
|---|---|---|---|
| 1 Cold start, bring-up build | PASS (with a logged deviation) | RegVersion 0x12 both, init_ok 1; FSK 200/200 each way, idle RSSI -103.2 (B) / -97.2 (A) dBm, packet -34.1 / -34.0 dBm, TX 4.448 ms; SF7 run 1 199/200 each way (lost seq 77 A->B, seq 187 B->A, mid-run, no bad payload, RX err 0, SNR +9.75 / +9.50 dB) = FAIL on "200/200", ONE retry 200/200 each way, TX 51.618 ms; canary / RX err / TX err 0 on both | hw_bringup_20261130_2319.md, _2320.md, _2321.md |
| 2 Recovery (BTND while the other board pings, FSK) | PASS | reset of B: link back 601 ms after the last echo (B V line 315 ms after it, first echo 286 ms after the V line); reset of A (retry): 601 ms (292 + 309 ms); 0 canary re-inits, no K lines, watcher not reset, no reflash | hw_recovery_20261130_2330.md |
| 3 Demo cases 1-4 x 10, lamp | PASS | every time equal to 27 Nov to 0.0 %: case 1 B 36.000 ms, A blocked 10/10; case 2 A 36.000 ms, LOCKOUT 27.000 ms, ACK 34.586 ms (1 att, LKO_UNVERIFIED); case 3 ACK 64.790 ms (2 att, OK_DUP); case 4 B 76.000 ms, A blocked 10/10. Lamp as expected in 40/40 trials (HW-OBSERVED) | hw_demo_20261130_relay.md |
| 4 Rearm after a case-2 trip; reset / reflash fail-safe | PASS | lamp back ON 5/5; host 'U' -> ARMED A mean 72.6 ms (max 98.9), B 62.0 ms (max 98.4) (upper bounds, USB-UART included); next injected fault taken 278-642 us after A's ARMED, window normal (36.000 ms, ACK 34.585-34.587 ms). Lamp OFF on BTND of A and OFF from the start of A's JTAG reprogramming until the next rearm, no flicker (HW-OBSERVED) | hw_demo_20261130_relay.md |

Comparison with 27 Nov (hw_demo_20261127_final.md, 20 trials per case): decision 36.000 / 76.000 ms (same), relay
command -> LOCKOUT 27.000 ms (same), ACK 34.586 ms (same mean; 30 Nov range 34.585-34.588), forced-loss ACK 64.790 ms
(same mean; range 64.788-64.792). All differences 0.0 % (criterion 0.5 %).

## Events and deviations (all logged when they happened)

- Board B's JTAG was not visible at first: B had been plugged in before the desktop login, so its USB device node
  carried an ACL for the login screen's user, not the session user (UART still worked through the dialout group).
  Re-plugging B's USB fixed it. Board A was programmed normally.
- SF7 4d first run 199/200 each way (above). Accepted as a logged deviation after a single retry.
  Across the night 2 of 800 SF7 frames were lost (0.25 %); the 27 Nov soak gave 0.057 / 0.124 %.
- Step 2 reset of A, first run: the tool reported 0 echoes and "link NOT back" for the whole run, because the watcher
  (B) was still in echo mode from the previous run and answered A's echoes instead of logging them. Raw logs show the
  link was up (A sent 2834 echoes; B received 1448 frames from A; 500 ms gap around A's reset). Tool fixed
  (tools/recovery_check.py switches the watcher's echo off and reports it) and the run repeated (601 ms, PASS).
- Between the two step-2 runs the operator pressed BTND on board A by accident (counters cleared, seen at the readback).
- Mains power cut (~23:45) before step 3: the 12 V supply could not be switched on; the laptop was then put to sleep to
  save its battery, so both boards were reprogrammed (demo build, md5 checked) at 23:48 before step 3.
- Final state: both boards in the demo build, ARMED (relay command closed; lamp was ON), switches in case 2 (A SW4, SW9,
  SW13 = 1; B SW5, SW10, SW13 = 1; the rest 0); 12 V supply switched off by the operator after the lamp was seen ON.
