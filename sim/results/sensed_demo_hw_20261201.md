# Sensed-fault demo on hardware (1 Dec 2026, branch sensed-demo)

Hardware session per docs/DEMO_CHECKLIST.md section 6 with the pass criteria fixed there before the session (1 Dec
~04:10). Board A's own metering core detects a real over-current on the 12 V AC load (CTs -> Teensy -> JA3 -> core IOC /
SOC -> window -> prot_fsm), instead of the injected strobe of 27 / 30 Nov. Operator present at the bench throughout.

Labels: HW-MEASURED = board's own microsecond counter, read by tools/demo_watch.py over the USB-UART; HW-OBSERVED =
operator (lamp, relay click); RTL-SIM = sim/results/sensed_tb_G1-3.txt; DESIGN = RTL parameter; CALCULATED; NOT RUN /
NOT MEASURED.

## Set-up

- Bitstreams: fpga/build/demo A / B (RTL of tag paper-build-20261127 = paper-final-20261130; sensed-demo has no RTL
  change), md5 2465113d A / aebbc12b B checked, both reprogrammed 11:56:59-11:57:19 (hw_server restarted first; End of
  startup HIGH on both).
- Supply: 230 V -> 12 V isolated transformer (12 V AC) to A's PCB. Operator confirmed before AC: primary joints
  insulated, transformer fixed on the bench, load board S4 = S5 = METER, CT leads 3 turns, S1 OFF, S2 ON, S3 OFF,
  laptop USB not on the Teensy.
- Wiring as on 30 Nov: A Ra-02 on JB, PCB on JA (JA3 = Teensy TX1, JA8 = relay gate); B Ra-02 on JA; A JC1 -> A JC2 and
  B JC2; GND A JC5 - B JC5; FSK 50 kb/s, W = 36 ms on both.
- Switches (checklist 6.2; read back over the UART after every change, SW13 / SW14 / SW15 / SW3:0 confirmed by eye):
  A pole 1, SW13 = 0 (sensed path on), SW9 = 0, SW12..SW5 = 00000000; B pole 2, SW13 = 1, SW10 = 1, SW9 = 0
  (00100001), SW9 = 1 only in S3 (00110001).
- Printer: `python3 tools/demo_watch.py sensed_20261201`, started 11:57:41 and kept running for the whole session;
  raw logs sim/results/hw_logs/watch_sensed_20261201_A|B.log (+ _printer.out), untracked like the other raw logs.
  Switch readbacks during the session: one 'S' byte written to each board's tty; the printer logged the V reply.
- Load currents at about 13 V (CALCULATED, as in sensed_demo_sim_20261201.md): 10 ohm 1.30 A, 5 ohm 2.56 A,
  3.3 ohm 3.75 A RMS; thresholds (DESIGN, build calibration): SOC 1.680 A RMS (20 ms block), IOC 4.276 A peak.
- Rearm after every trial: BTNU on B, then BTNU on A (operator).

## Results against the pass criteria (checklist 6.4)

| Step | Trials | Pass criterion (fixed before the session) | Result | Verdict |
|---|---|---|---|---|
| Power-up + first rearm (6.3) | 1 | lamp OFF before the rearm; A's lamp ON about 1.01 s after A's BTNU, at most 3 s | lamp OFF before (HW-OBSERVED); B ARMED 12:02:46.2, A ARMED 12:02:51.1 (host); lamp ON "soon after" A's BTNU, within 3 s (HW-OBSERVED; the 1.01 s is RTL-SIM, not timed on the bench) | PASS |
| S0 healthy, 10 ohm, 10 min | 1 | 0 F / D lines on A and B, lamp ON throughout, 0 trips | 12:04:49-12:14:49 (600 s): 0 lines of any kind on A and B (HW-MEASURED); lamp ON, no flicker (HW-OBSERVED) | PASS |
| S1 overload 5 ohm (SOC) | 5 | A: F, D 36.000 ms SEL, BLOCK seen 0, OPENING, L, ACK LKO_UNVERIFIED; B: l, LOCKED; lamp OFF | 5/5 as required; decision 36.000 ms 5/5; LOCKOUT 27.000 ms 5/5; ACK 34.585-34.588 ms, 1 attempt, LKO_UNVERIFIED 5/5; B LOCKED 5/5; lamp OFF 5/5, back ON after every rearm 5/5 | PASS |
| S2 short 3.3 ohm via PB1 (IOC) | 5 | as S1 | 5/5 as required; decision 36.000 ms 5/5; LOCKOUT 27.000 ms 5/5; ACK 34.585-34.587 ms, 1 attempt, LKO_UNVERIFIED 5/5; B LOCKED 5/5; lamp OFF 5/5, back ON 5/5 | PASS |
| S3 beyond B, 5 ohm (optional) | 2 | B: F, D 36.000 ms SEL, LOCKED; A: F, D 36.000 ms BLOCK seen 1, BLOCKED (lamp ON), D 471.000 ms BACKUP, OPENING, LOCKED, no L; lamp OFF about 0.5 s after S3 ON | 2/2 as required; B decision 36.000 ms SEL, no LOCKOUT (end of line); A BLOCK received 22.478 / 22.476 ms after its window start, BLOCKED at 36.000 ms, BACKUP at 471.000 ms 2/2, no L line; lamp OFF "after a short delay" 2/2, back ON 2/2 | PASS |
| S4 link loss (optional) | 2 | S1 ON; Teensy TX1 -> JA3 interrupted about 2 s: lamp OFF at once, NO printer line on either board, lamp back ON by itself about 5 s after the link returns (core auto-reclose; 18 Nov HW 4-6 s) | JA3 jumper pulled about 2 s and re-inserted (12:57-13:00, S1 ON): lamp OFF at once 2/2, back ON by itself about 5 s after re-insertion 2/2 (HW-OBSERVED, operator's count); 0 lines on A and B from the 12:57:00 readback to the 13:01:08 readback (HW-MEASURED: raw logs unchanged) | PASS |

Repeated (bounced or brushed) trials: none. Every trial had exactly one window start (F) per board that saw the fault.
No retry was needed in any step.

## Per-trial data (HW-MEASURED, from the raw logs)

Decision times are from the window start (F); LOCKOUT and ACK from the relay command (S line, state OPENING). Host
times are the laptop's (only for ordering and the rearm). Trials 1-5 = S1, 6-10 = S2, 11-12 = S3.

| # | host time | A: F | A: decisions (ms from window start, cause, BLOCK seen) | A: states | A: b rx after A's F (ms) | A: L after relay cmd (ms) | A: ACK (ms, status, attempts) | B: F | B: decisions | B: states | B: l | rearm order (host s after the first F) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 1 | 12:20:59 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.585 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | A +3.7, B +5.5 |
| 2 | 12:22:44 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.586 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | A +5.9, B +30.0 |
| 3 | 12:24:33 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.588 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +6.3, A +9.1 |
| 4 | 12:26:08 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.586 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +9.2, A +14.7 |
| 5 | 12:28:00 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.586 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +3.6, A +6.7 |
| 6 | 12:29:06 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.587 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +7.7, A +10.8 |
| 7 | 12:30:13 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.587 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +2.3, A +4.1 |
| 8 | 12:30:32 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.585 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +4.0, A +5.8 |
| 9 | 12:30:57 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.587 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +3.3, A +5.2 |
| 10 | 12:31:27 | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LKO_PEND/open > LOCKED/open > ARMED | - | 27.000 (att 1) | 34.587 LKO_UNVERIFIED 1 | 0 | - | LOCKED/open > ARMED | 1 | B +7.2, A +9.0 |
| 11 | 12:32:43 | 1 | 36.000 SEL 1; 471.000 BACKUP 1 | FAULT_WIN > BLOCKED > OPENING/open > LOCKED/open > ARMED | 22.478 | - | - | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LOCKED/open > ARMED | 0 | B +12.0, A +14.2 |
| 12 | 12:33:26 | 1 | 36.000 BACKUP 1; 471.000 BACKUP 1 | FAULT_WIN > BLOCKED > OPENING/open > LOCKED/open > ARMED | 22.476 | - | - | 1 | 36.000 SEL 0 | FAULT_WIN > OPENING/open > LOCKED/open > ARMED | 0 | B +7.9, A +9.8 |

Operator (HW-OBSERVED), every trial: S1 and S2 lamp OFF on the fault, back ON after the rearm (in S1 trial 4 the operator
noted the lamp stayed OFF after B's BTNU and came ON with A's: expected, B drives no load). S3: lamp OFF after a short
delay (visibly later than in S1 / S2), back ON after the rearm.

## Printer excerpts

S1 trial 1 (5 ohm; printer seconds since start, board counter in us):
```
 1414.230 A  t  4062867 us  WINDOW START (over-current level rose: core IOC/SOC, or JC2 strobe if SW9 = 1)
 1414.330 A  t  4074867 us  BLOCK sent (to the upstream pole)
 1414.330 A  t  4098867 us  DECISION 36.000 ms from window start (36.000 ms after F), cause SEL (selective), BLOCK seen 0, W 36 ms
 1414.330 A  t  4098867 us  state OPENING, relay command OPEN
 1414.330 A  t  4113867 us  state LKO_PEND, relay command OPEN
 1414.330 A  t  4125867 us  LOCKOUT sent, attempt 1, 27.000 ms after the relay command
 1414.330 A  t  4133452 us  state LOCKED, relay command OPEN
 1414.330 A  t  4133452 us  ACK received 34.585 ms after the relay command, status LKO_UNVERIFIED, attempts 1
 1414.368 B  t 10476507 us  state LOCKED, relay command OPEN
 1414.368 B  t 10476507 us  LOCKOUT received (from the upstream pole)
```
S2 trial 1 (3.3 ohm via PB1): identical sequence, decision 36.000 ms, LOCKOUT 27.000 ms, ACK 34.587 ms (B's LOCKED line
reached the laptop before A's decision line: USB batching only, the board counters give the order).

S3 trial 1 (5 ohm, B SW9 = 1):
```
 2118.961 B  t 10448078 us  WINDOW START (over-current level rose: core IOC/SOC, or JC2 strobe if SW9 = 1)
 2118.961 B  t 10468078 us  BLOCK sent (to the upstream pole)
 2118.961 B  t 10484078 us  DECISION 36.000 ms from window start (36.000 ms after F), cause SEL (selective), BLOCK seen 0, W 36 ms
 2118.961 B  t 10484078 us  state OPENING, relay command OPEN
 2118.961 B  t 10499078 us  state LOCKED, relay command OPEN
 2118.980 A  t  4103368 us  WINDOW START (over-current level rose: core IOC/SOC, or JC2 strobe if SW9 = 1)
 2118.980 A  t  4115368 us  BLOCK sent (to the upstream pole)
 2118.980 A  t  4125846 us  BLOCK received (from the downstream pole)
 2118.980 A  t  4139368 us  DECISION 36.000 ms from window start (36.000 ms after F), cause SEL (selective), BLOCK seen 1, W 36 ms
 2118.980 A  t  4139368 us  state BLOCKED, relay command CLOSED
 2119.481 A  t  4574368 us  DECISION 471.000 ms from window start (471.000 ms after F), cause BACKUP, BLOCK seen 1, W 36 ms
 2119.481 A  t  4574368 us  state OPENING, relay command OPEN
 2119.481 A  t  4589368 us  state LOCKED, relay command OPEN
```

## Comparison with simulation and the injected runs

| Quantity | Sensed, HW (this session) | Injected, HW (30 Nov) | RTL-SIM (sensed_tb) |
|---|---|---|---|
| decision from the window start | 36.000 ms in all 14 decisions at W (A 12, B 2) | 36.000 ms | 36.000 ms |
| relay command -> LOCKOUT sent | 27.000 ms (10/10) | 27.000 ms | DESIGN 27 ms |
| relay command -> ACK | 34.585-34.588 ms, 1 attempt (10/10) | 34.586 ms | 34.436 ms (behavioural radio) |
| A's backup trip when blocked | 471.000 ms (2/2) | - | 471.000 ms |

Sensed and injected give the same times: the window start is the only thing that changed, and everything after it is the
same prot_fsm and radio path.

## Deviations and findings

1. **Cause field of a blocked decision is stale (reporting only).** In S3, A's 36 ms decision (BLOCK seen 1, state
   BLOCKED) printed cause SEL in trial 1 and BACKUP in trial 2. prot_fsm writes `cause` only on a trip
   (rtl/prot_fsm.sv:238 SEL, :252 BACKUP); a decision that ends in ARMED or BLOCKED reports the cause of the previous
   trip (S2 trial 5 SEL before S3 trial 1; S3 trial 1 BACKUP before trial 2). The state line (BLOCKED) and BLOCK seen
   are correct; the checklist criterion does not use the cause of a blocked decision. Not changed (no RTL change in this
   session); demo_watch.py and readers of the D line should ignore the cause unless the next S line is OPENING.
2. **Rearm order.** S1 trials 1 and 2 were rearmed A first, then B (host order; checklist: B, then A). No effect: B has
   no load and A's lamp came back ON at A's BTNU. Trials 3-12 used B, then A.
3. **Operator observation (S3).** The lamp went OFF visibly later in S3 than in S1: designed (A blocked by B, backup
   trip at 471 ms instead of a selective trip at 36 ms; on a real line B's opening would clear the fault and A would
   return to ARMED without tripping).
4. **Printer line order.** Lines of A and B can reach the laptop out of order by up to about 0.1 s (FTDI latency / USB
   batching); all times above come from the boards' counters, never from host times.
5. **Not measured on the bench:** detection delay (inception -> window start; the printer has no inception time, needs
   a scope); IOC vs SOC per trial (not in the UART); A's relay close time after the first rearm (lamp ON "soon after",
   RTL-SIM 1010.9 ms); relay contact release (about 5 ms, NOT MEASURED).
6. **Not run:** the 1 ohm bolted short (PB2), excluded by the plan (F1 T2.5 A margin not verified).
   The CT bypass (S4 / S5 -> BYPASS, the 16-18 Nov mismatch case) is not part of section 6: S4 = S5 = METER for the
   whole session (never switched).
7. **S4 timing** is the operator's count (about 5 s); the printer cannot show the link or the core's relay, so the
   link-loss trip and the reclose are HW-OBSERVED only. The RTL-SIM relay opening 1.999 ms after the last frame
   (sensed_tb G2) is not measured on the bench.
8. **Pause.** 12:35-12:57 the operator paused (socket state during the pause not logged); 0 lines on either board in
   that time, readback after it unchanged.

## Regression (FULL=1 on sensed-demo)

`FULL=1 bash sim/run_all.sh` on sensed-demo = 2ffe29b (no RTL change), run in the background during the session,
1 Dec 11:55:45-14:26:04 (150 min), SIM_OUT /tmp/$USER/lora_node_sim_full_20261201: **ALL PASS, 27/27** (RTL-SIM / lint),
exit code 0. This is the first complete FULL=1 with the revised sensed_tb G1 (2 ms / 8 ms transient cases).

| Group | Checks | Result |
|---|---|---|
| xsim testbenches | sx127x_ctl_tb (153 s), lora_frame_tb (9 s), prot_fsm_tb (16 s), bringup_tb (522 s), node_line_tb N2 (87 s) / N5 (333 s), demo_tb (2066 s) | 7/7 PASS |
| sensed_tb (in parallel) | G1 (4900 s), G2 (4758 s), G3 (5355 s) | 3/3 PASS |
| copied metering-core testbenches | pole_prot_tb (543 checks), prot_link_tb (210 checks), pole_top_tb (26 checks), basys3_top_tb | 4/4 PASS |
| lint (Verilator -Wall + Yosys check, no latches; LibreLane 3.0.17 container) | sx_spi, sx127x_ctl, lora_frame_tx, lora_frame_rx, prot_fsm, lora_node, oc_cond, bu_debounce, bu_seg7, bu_harness, bu_uart_fmt, basys3_radio_bringup, basys3_lora_node | 13/13 PASS |

The regenerated RTL-SIM result files in sim/results/ (incl. sensed_tb_G1-3.txt) are identical to the committed ones
(git status clean after the run).

## Board state at the end

- AC OFF (socket OFF, operator 13:01); S1 OFF, S3 OFF.
- Both boards on USB, demo build (volatile, programmed 11:57), prot_fsm ARMED on both (last S lines), no rearm pressed
  after the S4 step.
- Switches for the injected fallback (checklist section 7, case 2 = the 30 Nov end state): A SW4 = 1, SW9 = 1, SW13 = 1
  (relay ignores the core); B SW5 = 1, SW10 = 1, SW13 = 1. Readback 13:01:08: A pole 1, SW12..SW5 00010000; B pole 2,
  00100001; FSK, W 36 ms, radio_ok 1 on both. A SW13 = 1 confirmed by eye.
- Printer stopped 13:01 (Ctrl-C equivalent); summary A: F 12, D 14, L 10, A 10, b 2; B: F 2, D 2, l 10.
