# CT-bypass theft and 1 ohm bolted short on hardware (1 Dec 2026 afternoon, branch hw-theft-short)

Hardware session per docs/DEMO_CHECKLIST.md section 8, with the pass criteria committed before the session (1497c3d).
Board A's own metering core on the real 12 V AC load (sensed path, A SW13 = 0), same demo bitstreams and set-up as the
morning's sensed session (sim/results/sensed_demo_hw_20261201.md). No RTL change, no new simulation.
Operator present throughout.

Labels: HW-MEASURED = board's own microsecond counter via tools/demo_watch.py; HW-OBSERVED = operator (lamp);
DESIGN = RTL parameter / reset value; CALCULATED; NOT RUN / NOT MEASURED.

## Set-up

- Bitstreams fpga/build/demo A / B (md5 2465113d / aebbc12b), reprogrammed 15:44:10-15:44:30 (hw_server restarted, End
  of startup HIGH both) so the session starts from the 6.3 state (relays open until the first rearm).
- 12 V AC transformer to A's PCB. Operator confirmed before AC: primary joints insulated, transformer fixed on its
  switched socket (OFF), load board S4 = S5 = METER, CTs 3 turns, S1 OFF, S2 ON, S3 OFF, PB1 / PB2 released, no laptop USB
  on the Teensy, spare T2.5 A fuse at hand.
- Switches (read back over the UART, SW13 by eye): A pole 1, SW13 = 0, SW9 = 0 (00000000); B pole 2, SW13 = 1, SW10 = 1,
  SW9 = 0 (00100001); FSK, W = 36 ms. Readbacks 15:46:01, 15:50:27, 15:52:08 all as expected.
- Printer `python3 tools/demo_watch.py theft_short_20261201` from 15:44:40 to 15:57; raw logs
  sim/results/hw_logs/watch_theft_short_20261201_A|B.log (+ _printer.out), untracked like the other raw logs.

## Results against the pass criteria (checklist section 8)

| Step | Trials | Pass criterion (fixed before the session) | Result | Verdict |
|---|---|---|---|---|
| Power-up + first rearm (6.3) | 1 | lamp OFF before; ON about 1 s after A's BTNU, at most 3 s | lamp OFF before; B ARMED 15:47:43.3, A ARMED 15:47:45.0 (host); lamp ON about 1 s after A's BTNU (HW-OBSERVED) | PASS |
| T1 neutral bypass (S4 -> BYPASS), S1 ON (10 ohm) | 2 | lamp OFF within about 0.1 s, stays OFF at least 10 s (no auto-reclose); no F / D / B / b / L / l / A line on A or B; S4 -> METER, BTNU on A: lamp ON about 1 s later | 2/2: lamp OFF at once, stayed OFF, ON about 1 s after A's BTNU (HW-OBSERVED); 0 lines of any kind on A and B, including at A's BTNU (prot_fsm already ARMED) (HW-MEASURED) | PASS |
| T2 line-CT bypass (S5 -> BYPASS), S1 ON | 2 | as T1 | 2/2 as T1; 0 lines on A and B (only the 15:50:27 / 15:52:08 readbacks) | PASS |
| T3 bolted short, 1 ohm via PB2 (about 10 A), B SW9 = 0, FSK | 5 | as S2: A one F, D 36.000 ms SEL with BLOCK seen 0, OPENING, L 27.000 ms after the relay command, ACK (1 attempt, LKO_UNVERIFIED); B l, LOCKED; lamp OFF; lamp back ON after the rearm (= F1 intact) | 5/5: decision 36.000 ms 5/5, LOCKOUT 27.000 ms 5/5, ACK 34.586-34.589 ms 1 attempt LKO_UNVERIFIED 5/5, B LOCKED 5/5, one F per trial; lamp OFF and back ON after every rearm (operator "expected results"), so F1 survived all 5 (HW-OBSERVED) | PASS |

Repeated (bounced) trials: none. Retries: none. The stop rule (lamp not back after a rearm) never applied.

Theft trials: the operator's message for T2 trial 1 arrived twice (once before and once after an interrupted reply,
25 s apart, no printer line in between); it was counted as one trial and T2 trial 2 was run separately.

## Per-trial data, T3 and the two unplanned events (HW-MEASURED, from the raw logs)

Decision from the window start (F); LOCKOUT and ACK from the relay command (S line, state OPENING). Host times only for
ordering. Trials 1-5 = T3; E1 / E2 = the unplanned events below. The theft trials produced no lines, so they have no row.

| # | host time | A: F | A: decisions (ms from window start, cause, BLOCK seen) | A: states | A: b rx after A's F (ms) | A: L after relay cmd (ms) | A: ACK (ms, status, attempts) | B: F | B: decisions | B: states | B: l | rearm order (host s after the first F) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 15:52:56 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.586 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +21.1, A +23.3 |
| 2 | 15:53:38 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.587 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +10.0, A +12.3 |
| 3 | 15:54:07 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.587 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +2.9, A +6.1 |
| 4 | 15:54:48 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.587 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +5.2, A +8.4 |
| 5 | 15:55:15 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.589 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +6.9, A +9.2 |
| E1 | 15:56:05 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.586 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | A +10.8, B +12.6 |
| E2 | 15:56:37 | 1 | 36.000 SEL 0 | FAULT_WIN > ARMED | - | - | - | 0 | - | - | 0 | (no rearm: decision -> ARMED) |

## Unplanned events after T3 (during the end-of-session steps)

- **E1, 15:56:05 (accidental real overload).** Before changing the board switches, the operator switched S3 (5 ohm) ON
  by accident; the relay tripped and the lamp went OFF; S3 OFF, then BTNU on B and A (host order A 15:56:16.2, then B
  15:56:17.95; the operator recalls B first), lamp ON. Printer: A window start, decision 36.000 ms SEL (BLOCK seen 0),
  LOCKOUT 27.000 ms, ACK 34.586 ms, B LOCKED: identical to an S1 trial of the morning, i.e. an extra, unplanned sensed
  SOC fault handled correctly. Not counted in the section 8 trials.
- **E2, 15:56:37 (supply switched off with the sensed path on).** The operator then switched the transformer's socket
  OFF while A SW13 was still 0. Printer: A window start, then at W the decision found the over-current gone and returned
  to ARMED (decision 36.000 ms, no relay command, no LOCKOUT, B unchanged). So the collapsing PCB supply briefly looked
  like an over-current to A's core (cause not identifiable on this build: IOC vs SOC and the samples are not in the
  UART; the earlier VBIAS / C_BIAS4 phantom-current finding on the meter is a plausible mechanism, ASSUMED), and the
  persistence check at W rejected it. One occurrence (n = 1): an observation, not a characterised behaviour. A
  supply-off transient longer than W would trip A and send a LOCKOUT to B; NOT MEASURED how long such transients can be.

## Comparison

| Quantity | T3 1 ohm (this session) | S2 3.3 ohm / S1 5 ohm (morning) | Injected (30 Nov) |
|---|---|---|---|
| decision from the window start | 36.000 ms (5/5) | 36.000 ms (10/10) | 36.000 ms |
| relay command -> LOCKOUT sent | 27.000 ms | 27.000 ms | 27.000 ms |
| relay command -> ACK | 34.586-34.589 ms | 34.585-34.588 ms | 34.586 ms |

The fault current (about 10 A vs 3.75 / 2.56 A, CALCULATED) changes only the detection (window start), not the times
after it.

## Deviations, limits and labels

1. **Theft evidence is the lamp only.** MM is a core-local trip (trip_fsm, mc_relay_en) and is not in the UART: no
   mismatch value, direction or trip time is available on this build (18 Nov, original build, showed IA 869 / IB 460 mA
   and IA 80 / IB 718 mA with the direction text). "Lamp OFF at once" is consistent with the CALCULATED 60-80 ms (3
   blocks) but NOT MEASURED. The absence of printer lines (HW-MEASURED) shows that prot_fsm and the radio were not
   involved: no BLOCK / LOCKOUT to B for a theft.
2. **F1 survival** is HW-OBSERVED (lamp back ON after each rearm); F1 was not inspected or measured. The fault duration
   per trial is about 40-45 ms (CALCULATED); the fault current and the clearing time were NOT MEASURED (no scope).
3. **Not run:** the 1 ohm short with B SW9 = 1 (A would wait 471 ms, excluded) or in the SF6 profile.
4. **Rearm order:** B before A in T3 trials 1-5; E1 was rearmed A before B (host order), no effect.

## Board state at the end

- AC OFF (socket, operator ~15:56:37); S1 / S3 OFF; S4 = S5 = METER (BYPASS only during T1 / T2).
- Both boards on USB, demo build (volatile, programmed 15:44), prot_fsm ARMED on both (A after E2's decision, B since
  15:56:17.95). Switches = injected fallback case 2: A SW4 / SW9 / SW13 = 1 (00010000), B SW5 / SW10 / SW13 = 1
  (00100001); readback 15:57:00, A SW13 = 1 confirmed by eye. No rearm after the switch change.
- Printer stopped 15:57; summary A: F 7, D 7, L 6, A 6; B: l 6 (= T3 x 5 + E1, plus E2's window on A).
