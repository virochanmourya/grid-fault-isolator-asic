# Two-board protection demo (2026-11-30 23:51), demo bitstreams of tag paper-build-20261127 (md5 2465113d A / aebbc12b B)

All numbers are HW-MEASURED with each board's own microsecond counter (fpga/demo, read over the USB-UART by tools/demo_one.py, which runs the trials of tools/demo.py one case at a time). Detection = rising edge of the shared fault strobe (wired, so the detection skew between the boards is a few ns, not the field skew). Load: 12 V bench supply with the lamp (no mains). Re-verification on 30 Nov 2026 after a 3-day rewire, demo bitstreams of tag paper-build-20261127 (md5 2465113d A / aebbc12b B): board A's PCB on JA (JA3 = Teensy TX1, JA8 = relay gate), load board with the 12 V lamp on the PCB relay, 12 V bench supply (no mains); A SW13 = 1 (NO_ADC, injected fault). Board A's lamp per trial reported by the operator (HW-OBSERVED); DEMO_HOLD_S = 3 s after each rearm.

## Case 1: fault beyond B (B end of line) (10 trials)

- tripping pole B: selective decisions 10/10, decision time mean 36.000 ms (min 36.000, max 36.000), W = 36 ms
- relay opened in a trial: A 0/10, B 10/10
- pole A blocked by B's BLOCK (decision with BLOCK seen): 10/10
- switches: A: SW9=1 SW10=0 SW8=0 SW12=0 | B: SW9=1 SW10=1 SW8=0 SW12=0
- status read back before: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00110001, radio_ok 1, profile 1, W 36000 us'}; after: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00110001, radio_ok 1, profile 1, W 36000 us'}

| trial | B decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 36.000 | 0 | 0 | - | - | - | - |
| 2 | 36.000 | 0 | 0 | - | - | - | - |
| 3 | 36.000 | 0 | 0 | - | - | - | - |
| 4 | 36.000 | 0 | 0 | - | - | - | - |
| 5 | 36.000 | 0 | 0 | - | - | - | - |
| 6 | 36.000 | 0 | 0 | - | - | - | - |
| 7 | 36.000 | 0 | 0 | - | - | - | - |
| 8 | 36.000 | 0 | 0 | - | - | - | - |
| 9 | 36.000 | 0 | 0 | - | - | - | - |
| 10 | 36.000 | 0 | 0 | - | - | - | - |

## Case 2: fault between A and B (10 trials)

- tripping pole A: selective decisions 10/10, decision time mean 36.000 ms (min 36.000, max 36.000), W = 36 ms
- relay opened in a trial: A 10/10, B 10/10
- LOCKOUT ACKed: 10/10, relay command -> ACK mean 34.586 ms (min 34.585, max 34.588), attempts [1], ACK status [11] (11 = LKO_UNVERIFIED)
- relay command -> first LOCKOUT sent: mean 27.000 ms (min 27.000, max 27.000)
- switches: A: SW9=1 SW10=0 SW8=0 | B: SW9=0 SW10=1 SW8=0
- status read back before: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00100001, radio_ok 1, profile 1, W 36000 us'}; after: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00100001, radio_ok 1, profile 1, W 36000 us'}

| trial | A decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 2 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 3 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 4 | 36.000 | 0 | 0 | 27.000 | 34.588 | 1 | 11 |
| 5 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 6 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 7 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 8 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 9 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 10 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |

## Case 3: fault between A and B, B drops every other frame (10 trials)

- tripping pole A: selective decisions 10/10, decision time mean 36.000 ms (min 36.000, max 36.000), W = 36 ms
- relay opened in a trial: A 10/10, B 10/10
- LOCKOUT ACKed: 10/10, relay command -> ACK mean 64.790 ms (min 64.788, max 64.792), attempts [2], ACK status [1] (11 = LKO_UNVERIFIED)
- relay command -> first LOCKOUT sent: mean 27.000 ms (min 27.000, max 27.000)
- switches: as case 2, B: SW8=1
- status read back before: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00101001, radio_ok 1, profile 1, W 36000 us'}; after: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00101001, radio_ok 1, profile 1, W 36000 us'}

| trial | A decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 36.000 | 0 | 0 | 27.000 | 64.791 | 2 | 1 |
| 2 | 36.000 | 0 | 0 | 27.000 | 64.792 | 2 | 1 |
| 3 | 36.000 | 0 | 0 | 27.000 | 64.791 | 2 | 1 |
| 4 | 36.000 | 0 | 0 | 27.000 | 64.792 | 2 | 1 |
| 5 | 36.000 | 0 | 0 | 27.000 | 64.788 | 2 | 1 |
| 6 | 36.000 | 0 | 0 | 27.000 | 64.788 | 2 | 1 |
| 7 | 36.000 | 0 | 0 | 27.000 | 64.789 | 2 | 1 |
| 8 | 36.000 | 0 | 0 | 27.000 | 64.789 | 2 | 1 |
| 9 | 36.000 | 0 | 0 | 27.000 | 64.790 | 2 | 1 |
| 10 | 36.000 | 0 | 0 | 27.000 | 64.792 | 2 | 1 |

## Case 4: fault beyond B, SF6 window / SF7 messages (10 trials)

- tripping pole B: selective decisions 10/10, decision time mean 76.000 ms (min 76.000, max 76.000), W = 76 ms
- relay opened in a trial: A 0/10, B 10/10
- pole A blocked by B's BLOCK (decision with BLOCK seen): 10/10
- switches: as case 1, SW12=1 on both, then BTND on both
- status read back before: {'A': 'pole 1, SW12..SW5 10010000, radio_ok 1, profile 0, W 76000 us', 'B': 'pole 2, SW12..SW5 10110001, radio_ok 1, profile 0, W 76000 us'}; after: {'A': 'pole 1, SW12..SW5 10010000, radio_ok 1, profile 0, W 76000 us', 'B': 'pole 2, SW12..SW5 10110001, radio_ok 1, profile 0, W 76000 us'}

| trial | B decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 76.000 | 0 | 0 | - | - | - | - |
| 2 | 76.000 | 0 | 0 | - | - | - | - |
| 3 | 76.000 | 0 | 0 | - | - | - | - |
| 4 | 76.000 | 0 | 0 | - | - | - | - |
| 5 | 76.000 | 0 | 0 | - | - | - | - |
| 6 | 76.000 | 0 | 0 | - | - | - | - |
| 7 | 76.000 | 0 | 0 | - | - | - | - |
| 8 | 76.000 | 0 | 0 | - | - | - | - |
| 9 | 76.000 | 0 | 0 | - | - | - | - |
| 10 | 76.000 | 0 | 0 | - | - | - | - |

## Rearm check: case 2, fault between A and B, lamp on A's relay (2026-12-01 00:09), 5 trials

HW-MEASURED, demo bitstreams of tag paper-build-20261127 (md5 2465113d A / aebbc12b B), fault injected ('F' on A -> JC1 strobe -> JC2 of both boards; SW13 = 1 on both, the PCB does not sense). States: 1 ARMED, 6 LOCKED. Host latency = 'U' written -> S line ARMED (relay command closed) received, includes the USB-UART path. 'U' and 'F' are sent back to back to A; 'ARMED -> F edge' is on A's own microsecond counter.

- switches read back before: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00100001, radio_ok 1, profile 1, W 36000 us'}; after: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00100001, radio_ok 1, profile 1, W 36000 us'}
- host 'U' -> ARMED: A mean 72.6 ms (max 98.9), B mean 62.0 ms (max 98.4)
- A: ARMED -> next fault edge taken: 278-642 us

| trial | A / B state after trip | A decision (ms) | host U->ARMED B (ms) | host U->ARMED A (ms) | A ARMED -> F edge (us) | A decision after rearm (ms) | ACK after rearm (ms) | A state after |
|---|---|---|---|---|---|---|---|---|
| 1 | 6 / 6 | 36.000 | 98.4 | 98.9 | 278 | 36.000 | 34.585 (1 att) | 6 |
| 2 | 6 / 6 | 36.000 | 6.8 | 56.3 | 477 | 36.000 | 34.587 (1 att) | 6 |
| 3 | 6 / 6 | 36.000 | 63.4 | 63.3 | 625 | 36.000 | 34.587 (1 att) | 6 |
| 4 | 6 / 6 | 36.000 | 68.2 | 69.7 | 642 | 36.000 | 34.587 (1 att) | 6 |
| 5 | 6 / 6 | 36.000 | 73.0 | 74.6 | 295 | 36.000 | 34.587 (1 att) | 6 |

## Operator observations: board A's lamp (HW-OBSERVED, reported by the operator per case; no instrument)

Load: lamp on the PCB relay of board A (JA8 = relay MOSFET gate), 12 V bench supply switched on by the operator at
~23:50 on 30 Nov after both boards were programmed; switched off at ~00:14 on 1 Dec after the final rearm. Each trial
holds the rearmed state for DEMO_HOLD_S = 3 s so that the operator can count the lamp per trial.

| Run | Expected lamp | Observed lamp | Result |
|---|---|---|---|
| 12 V switched on after programming (before any rearm) | OFF (boot-open) | OFF | as expected |
| Case 1, 10 trials (fault beyond B) | ON throughout | ON throughout, never OFF after the first rearm (0 of 10) | PASS |
| Case 2, 10 trials (fault between A and B) | OFF in every trial, ON after each rearm | 10 OFF blinks, ON at the end | PASS |
| Case 3, 10 trials (case 2, B drops every other frame) | as case 2 | 10 OFF blinks, ON at the end | PASS |
| BTND (reset) on board A with the lamp ON, before case 4 | OFF (boot-open after reset) | OFF | as expected |
| Case 4, 10 trials (fault beyond B, SF6 window) | ON throughout | ON in all 10 | PASS |
| Rearm check, 5 trials (case 2) | OFF at the trip, ON after the final rearm of each trial | 5 OFF blinks, 5 short flickers (the rearm followed at once by a new injected fault: the relay closes and A trips again 36 ms later), ON again in 5 of 5 | PASS |
| JTAG reprogramming of board A (same demo bitstream) with the lamp ON, 1 Dec 00:11:48-00:11:58 | relay open during configuration and after start-up | OFF the moment programming started, stayed OFF through configuration and after start-up, no flicker | fail-safe |
| Rearm ('U') after the reprogramming, 00:12:47 | ON | ON | as expected |

Lamp matched the expected state in all 40 demo trials (OFF only in cases 2 and 3) and in 5 of 5 rearm trials. Relay
timing is not measured: times above are relay COMMAND times on the FPGA's counter; the SC5SDC itself is not timed (10 ms
operate and 5 ms release are datasheet values of similar relays).
