# Detection skew: where it comes from, and a BLOCK-repeat fix (scope only) (27 Nov 2026)

Analysis only: no RTL was changed. Labels: CALCULATED (from the RTL constants below), RTL-SIM (xsim result files).
Related: skew_sweep_N5.md (tolerance 5 ms, RTL-SIM).

## 1. How a pole detects a fault (Metering_Core/rtl/fault_detect.sv, read-only; LoRa_Node's copy is identical)

| Item | Value | Source |
|---|---|---|
| Sample rate | 6400 S/s, T_S = 156.25 us (Teensy 4.0, frames over UART at 1 Mbaud, one sample per frame) | mc_pkg FS_HZ_DEFAULT, UART_IN_BAUD_DEFAULT |
| IOC (instantaneous) | per sample: consecutive samples with \|i_A\| > IOC_THR (or clipped) accumulate time; request when it reaches IOC_DLY_US = 300 us, i.e. the 2nd consecutive sample above | fault_detect.sv, RST_IOC_DLY_US |
| IOC threshold | IOC_THR = I_NOM x IOC_K x sqrt(2): demo build 1120 mA x 2.7 x 1.414 = 4.28 A peak | demo top PRE_I_NOM, PRE_IOC_K |
| SOC (sustained) | per 20 ms block (128 samples = one 50 Hz cycle): block RMS of i_A > SOC_THR = I_NOM x 1.5 = 1.68 A, request after SOC_DLY = 1 block | fault_detect.sv, RST_SOC_K, RST_SOC_DLY, docs/RTL_FEATURES.md |
| Window start (LoRa_Node) | oc_cond: the rising edge of (IOC request OR SOC request OR demo strobe) starts prot_fsm's window | rtl/oc_cond.sv |

The Teensies and their block counters are not synchronised between poles, and each pole has its own calibration.
In a radial feeder every pole upstream of the fault carries the same fault current, plus the load current of the
laterals between it and the fault, so the detected currents differ by those load currents and the calibration error.

## 2. Worst-case detection-time difference between two poles (CALCULATED)

| Case | Mechanism | Worst-case difference |
|---|---|---|
| Both poles above IOC, current well above the threshold | sampling phase: up to one sample | 0.16 ms |
| Both above IOC, current near the threshold, gain mismatch d (calibration, load current) | the first crossing of the threshold moves towards the peak: delta t = (pi/2 - asin(1/(1+d))) / omega, about sqrt(2d) / omega | d = 5 %: 1.0 ms; d = 10 %: 1.4 ms (+ 0.16 ms sampling) |
| One pole above IOC, the other only above SOC (current between 1.68 A RMS and 4.28 A peak at that pole) | IOC after about 0.3 ms; SOC at the end of the first block whose RMS exceeds the threshold: a fault that starts just after a block boundary fails the partial block, so up to 2 blocks | up to about 40 ms |
| Both only above SOC | the block boundaries of the two poles are not aligned | up to 20 ms |
| Reference: demo bench | both boards take the same wired strobe edge | a few ns (not the field skew) |

So the 5 ms tolerance (RTL-SIM) covers faults that every pole sees above the IOC threshold (difference about 1.6 ms
at 10 % mismatch); a fault near or below the IOC threshold at any pole (high-impedance faults, the 4.28 A peak
threshold against a 1.68 A RMS SOC threshold) can give 20-40 ms of skew and breaks the slot alignment. The measured
current error of the PCB chain (+4.5 % at 0.8 A, paper VI-C) is inside the 10 % assumed above.

## 3. What goes wrong above 5 ms (RTL-SIM, skew_sweep_N5.md)

Half-duplex: when the upstream pole's own BLOCK slot falls on the downstream pole's BLOCK (skew within one BLOCK
airtime of the 8 ms slot spacing, i.e. 5.6-10.4 ms CALCULATED; sweep: wrong at 6-10 ms), the upstream pole is
transmitting and misses the BLOCK, trips, and poles further up can miss theirs by collision. Effect: upstream poles
over-trip (selectivity lost), the fault is still cleared, every LOCKOUT is sent only by a pole that tripped, and no
pole beyond the faulted section opens (no downstream cascade). A second CALCULATED window, where pole 1's BLOCK
collides with pole 3's at pole 2, is 13.6-18.4 ms; the coarse sweep (10, 20 ms) did not sample it.

## 4. BLOCK-repeat fix: scope (not implemented)

**Equal spacing does not help (RTL-SIM).** BLK2X already sends a second copy one round (N_T x S = 40 ms) later; with
it the sweep still fails at 6-10 ms (skew_sweep_N5.md, "2 copies"). The reason: both neighbours' copies move by the
same spacing, so if the first copies overlap, the second copies overlap too. A repeat must be spaced differently
for neighbouring turns.

| Option | Change | W (5 turns) | Expected tolerance (CALCULATED) |
|---|---|---|---|
| R1: repeat d > airtime, same d for all poles | as asked; equivalent to BLK2X with a shorter d | +d + 2.4 ms | no gain for the half-duplex case (RTL-SIM evidence above) |
| R2: repeat at d_k = d0 + turn_k x delta, delta >= 2 x airtime (about 5 ms) | second copy inside the window, spacing grows with the turn | about 69 ms (W + d0 + (N_T - 1) delta + airtime) | half-duplex windows of copy 1 covered by copy 2; then limited by the pole-3-late arrival bound (BLOCK before the upstream W: about 13 ms) |
| **R3 (recommended): second round in reversed turn order** (BLK2X with turn' = N_T - 1 - turn in round 2) | 3-5 lines in prot_fsm (next_c uses turn' when r_i = 1) | 84 ms (= today's BLK2X) | the half-duplex window is at s in (S - a, S + a) in round 1 and at s in (-S - a, -S + a) in round 2: disjoint, so one copy always survives it; the same holds for the pole-1 collision window. Bound by the arrival before W (about 50 ms) and by collisions with other poles not analysed here: estimate 10-20 ms, needs RTL-SIM |

**RTL-SIM check:** not possible without an RTL change. The BLOCK schedule is inside prot_fsm (next_c); the
testbench can only change detection times, turns and losses. The only testbench-side evidence is the BLK2X result.

**Lines touched (R3):**
- rtl/prot_fsm.sv: next_c (turn' for round 2), comment block, about 5 lines;
- rtl/lora_node.sv / fpga/demo/basys3_lora_node.sv: none if R3 replaces BLK2X; a spare switch if it is selectable;
- model/lora_pkt_model.py: no W change (two rounds as BLK2X);
- R2 instead: prot_fsm copy counter and per-turn spacing (about 20 lines), lora_pkt_defs.vh spacing constants,
  model window and slot (W grows), tab:prof and eq:w in the paper.

**Tests:**
- prot_fsm_tb: a new test for the round-2 slot time per turn (and R2: both copies' times);
- node_line_tb: the four skew patterns rerun (0-50 ms, 1 ms steps 1-19 ms), plus a new scenario "poles 1-2 late
  8 ms, 2 rounds" expecting {3,4};
- demo_tb: unchanged (BLK2X case not in it; one run as regression).

**Re-verify cost (from today's run times):**
- FULL=1 regression 33 min;
- sweeps 2 x 12 min (in parallel);
- 4 bitstreams about 4 min;
- 4d FSK + SF7 about 3 min;
- 2 h soak;
- demo about 20 min with the operator;
- paper Table II two-round rows.

About 3.5-4 h of wall time, 1 h of it attended. Added airtime per detecting pole: one more BLOCK (2.4 ms RTL-SIM);
decision at W = 84 ms instead of 44 ms when the second round is used.
