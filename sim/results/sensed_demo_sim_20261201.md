# Sensed-fault path of the demo build: simulation results (1 Dec 2026, branch sensed-demo)

RTL-SIM (Vivado xsim 2026.1). Testbench tb/sensed_tb.sv; raw result lines in sim/results/sensed_tb_G1.txt, _G2.txt,
_G3.txt. RTL = tag paper-final-20261130 (no RTL change). For a later paper pass; the paper stays as tagged.

Set-up: two complete demo tops (fpga/demo/basys3_lora_node.sv with the build's parameters: real-PCB calibration GAIN_V
57 248, GAIN_IA 100 837, GAIN_IB 100 265, preset I_NOM 1120 mA, IOC_K 2.7, so SOC 1.680 A RMS and IOC 4.276 A peak),
behavioural radios on one air bus. Board A SW13 (NO_ADC) = 0: Teensy frames on JA3 (frame task of basys3_top_tb: 9 B,
CRC-8, 1 Mbaud, 6400 frames/s), V 13.4 V RMS, IA = IB = load current in phase with V while A's relay contacts are closed
(contacts 10 ms operate / 5 ms release, ASSUMED). Board B NO_ADC = 1, pole 2, EOL; A's JC1 to JC2 of both boards.
Load currents (mid values of the 18 Nov table at about 13 V, CALCULATED): 10 ohm 1.30 A, 5 ohm 2.56 A, 3.3 ohm 3.75 A RMS.
Inception = the first Teensy sample with the new current (a real inception lies 0-156 us earlier).

## Results per case (RTL-SIM)

| Case | Inception -> window start | Window start -> decision | Inception -> relay command | Relay command -> ACK | Result |
|---|---|---|---|---|---|
| First rearm (power-up) | - | - | A's relay closes 1010.938 ms after 'U' (core START_DLY, 50 healthy blocks); B's at once | - | PASS |
| Healthy 10 ohm, 300 ms | no window | - | - | - | PASS (0 IOC/SOC requests) |
| Noise: 40 single-sample spikes at +/-4490 mA (1.05 x IOC threshold), 2 per block, 400 ms | no window | - | - | - | PASS (0 requests) |
| IOC 3.3 ohm, inception at 90 deg | 0.246 ms | 36.000 ms | 36.246 ms | 34.436 ms, 1 attempt, LKO_UNVERIFIED | PASS: A open, B locked |
| IOC 3.3 ohm, inception at 0 deg | 3.371 ms | 36.000 ms | 39.371 ms | 34.436 ms | PASS |
| IOC 3.3 ohm, inception at 129 deg (worst phase) | 6.184 ms | 36.000 ms | 42.183 ms | 34.436 ms | PASS |
| SOC 5 ohm, inception 2.0 ms into a 20 ms block | 17.907 ms | 36.000 ms | 53.906 ms | 34.436 ms | PASS (no IOC request) |
| SOC 5 ohm, inception 14.1 ms into a block | 25.875 ms | 36.000 ms | 61.875 ms | 34.436 ms | PASS (no IOC request) |
| Beyond B, 5 ohm persisting (B SEES_FAULT = 1) | 17.907 ms (B's window 30 ns after A's, JC wire) | B: SEL at 36.000 ms; A: BLOCKED at W, BACKUP at 471.000 ms | A: 488.906 ms (backup) | no LOCKOUT after a backup trip | PASS |
| Link loss (frames stop, healthy load) | no window | - | A's relay opens 1.999 ms after the last frame (core LINK -> TRIP_AR); prot_fsm stays ARMED, no radio message, B unchanged | - | PASS; reclose after 5 s NOT RUN |
| Short transient: 3.3 ohm for 2 ms from 90 deg | 0.246 ms (IOC) | 36.000 ms: fault gone -> ARMED | no relay command, no LOCKOUT | - | PASS (no SOC request) |
| Short transient: 3.3 ohm for 8 ms inside one 20 ms block | 3.059 ms (IOC) | 36.000 ms: trip (SOC request held the level) | 39.058 ms | 34.436 ms | PASS (designed: trips via SOC) |

Calculated ranges (scope of 1 Dec): IOC 0.2-6.8 ms and SOC 8-29 ms from inception to window start; every RTL-SIM value
is inside them (IOC 0.246 / 3.371 / 6.184 ms; SOC 17.907 / 25.875 ms). The decision from the window start is 36.000 ms
in every sensed case, as with the injected strobe (HW-MEASURED 30 Nov). The ACK time 34.436 ms is the behavioural-radio
value (demo_tb gives the same); on hardware it was 34.586 ms (30 Nov).

## Short transients and the SOC block (why an 8 ms contact trips)

The first run (1 Dec ~02:07) expected "a 3.3 ohm contact of 8 ms does not trip" and failed: A tripped at W. Cause: the
persistence check at W uses the over-current level oc_level = IOC request OR SOC request (held 20 ms). The SOC request
comes from the 20 ms block RMS and stays set until the next block is evaluated; 8 ms of 3.75 A inside one 128-sample
block gives a block RMS of 2.07 A or more at any phase (> 1.68 A), so the level is still high at W. That is the designed
behaviour of the copied SOC detector (SOC_DLY = 1 block), not a fault in the sensed path. Decision (1 Dec): replace
the case by two (RTL-SIM, rerun ~02:43-04:03, PASS):
- 2 ms from 90 deg: IOC opens the window (0.246 ms), no SOC request (block RMS at most 1.59 A even with the burst at the
  peak, CALCULATED), level gone at W -> ARMED, no trip;
- 8 ms placed inside one block: IOC opens the window (3.059 ms), SOC request at the block end, trip at W (designed).
Burst of 3.75 A starting at the peak (CALCULATED on the same sample grid): 2.0 ms -> block RMS 1.59 A (no SOC);
3.1 ms or more inside one block -> 1.82 A and above (SOC); split evenly over two blocks even 8 ms stays below 1.68 A.
So a 3-8 ms high-current contact trips or not depending on the block alignment; 2 ms or less never trips. It matters
for inrush-type transients and for bouncing contacts in the demo.

## What the bench printer can show (tools/demo_watch.py, no RTL change)

From the existing UART lines: window start (F), decision with dec_us from the window start, cause and BLOCK seen (D),
prot_fsm state and relay command (S), BLOCK sent / received, LOCKOUT sent / received, ACK (time, status, attempts),
status (pole, SW12..SW5, radio, profile, W). Not available without an RTL change: Teensy link up/down, the metering
core's relay state (trip_fsm), IOC vs SOC, fault inception (so the detection delay is not measurable on the bench).

## Candidate paper text for a later pass (not applied)

"In RTL simulation with Teensy frames on the real calibration, a 3.3 ohm fault started the window 0.2-6.2 ms after
inception and a 5 ohm overload 17.9-25.9 ms after, and the decision followed 36.000 ms later in every case (RTL-SIM)."
Plus the bench result of the sensed session (lamp per trial, HW-OBSERVED; decision times HW-MEASURED), if it passes.
