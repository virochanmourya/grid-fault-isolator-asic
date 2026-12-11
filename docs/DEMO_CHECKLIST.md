# Two-board demo checklist (tools/demo.py), final build (27 Nov 2026; sections 6-7 added 1 Dec 2026)

Build: branch prot-fsm-fix, commit 15afb9d RTL (prot_fsm LOCKOUT rule, 5-byte FSK preamble, LOCKOUT offset 12 ms FSK /
78 ms SF7). Demo bitstreams `fpga/build/demo/A/basys3_lora_node_A.bit` (md5 2465113d...) and
`fpga/build/demo/B/basys3_lora_node_B.bit` (md5 aebbc12b...), WNS +0.824 / +0.570 ns, 0 critical warnings.
Expected values below are RTL-SIM (sim/results/demo_tb.txt, node_line_tb_N2.txt) or taken from RTL parameters (marked).
The demo results go into sim/results/hw_demo_<stamp>.md and are HW-MEASURED only after this run.

## 0. Before programming

1. No soak or other bring-up script running (the demo replaces the bring-up bitstream).
2. Relay side safe: PCB on the 12 V bench supply with the lamp load, NO mains. Teensy powered only for step 6.
3. Wiring (unchanged): A JC1 -> A JC2 and B JC2; GND between A and B (JC5). Board A radio on JB, board B on JA
   (board A's radio is docked on the PCB, reached through its Pmod JB leads: [reading the hardware
   logs](VERIFICATION.md#reading-the-hardware-logs)).
4. **Restart hw_server before programming** (a long-running hw_server lost board A's JTAG on 27 Nov):
   `pkill -x hw_server` (exact process name; program.tcl starts a fresh one).

## 1. Program (JTAG, volatile)

```
cd LoRa_Node
source /tools/Xilinx/2026.1/Vivado/settings64.sh
pkill -x hw_server
vivado -mode batch -nojournal -nolog -source fpga/demo/program.tcl -tclargs A 210183637234A
vivado -mode batch -nojournal -nolog -source fpga/demo/program.tcl -tclargs B 210183637250A
```
Each must print `End of startup status: HIGH` and `PROGRAMMED board A|B`. Board A = USB serial 210183637234 (PCB on
JA), board B = 210183637250. ttyUSB numbers can change: demo.py finds the boards by /dev/serial/by-id. After
programming, the relay stays OPEN (boot-open) until rearm; demo.py sends 'U' itself.

## 2. Switches (both boards)

| Switch | Board A | Board B | Note |
|---|---|---|---|
| SW7:4 POLE_ID | 0001 (pole 1, turn 1) | 0010 (pole 2, turn 2) | |
| SW13 NO_ADC | 1 (strobe cases 1-4) | 1 | A: 0 only for step 6 |
| SW10 EOL | 0 | 1 | B is the end of the line |
| SW11 BLK2X | 0 | 0 | 1 = two BLOCK rounds (W 68 ms), not used |
| SW12 FPROF | 0 | 0 | case 4: 1 on both, then BTND (reset) on both |
| SW8 LOSS | 0 | 0 | case 3: B = 1 |
| SW1:0 channel | 00 | 00 | |
| SW9 SEES_FAULT | per case | per case | |
| SW15, SW14 | 0 | 0 | unused in the demo build |

## 3. Run

`python3 tools/demo.py 20` (20 trials per case). It prompts before each case; set the switches, press Enter. It
triggers the fault with 'F' on board A, rearms both with 'U' after each trial and reads the D/S/B/L/A lines.

| Case | Switches | Expected (each trial) | Expected times |
|---|---|---|---|
| 1 fault beyond B | A SW9 = 1, B SW9 = 1 | B trips (B relay command, LD0 off on B), A BLOCKED, A relay stays CLOSED (lamp ON); no LOCKOUT (B is the end of the line) | decision at W = 36 ms on both (RTL-SIM demo_tb D1) |
| 2 fault between A and B | A SW9 = 1, B SW9 = 0 | A trips: A relay CLICKS OPEN (lamp OFF); A sends LOCKOUT, B goes LOCKED (LD1), B ACKs with status 11 = LKO_UNVERIFIED; 1 attempt | A decision 36 ms; LOCKOUT sent about 27 ms after A's relay command (t_open 15 ms + 1 x 12 ms, RTL parameters); ACK 34.436 ms after the relay command (RTL-SIM demo_tb D2) |
| 3 case 2 + loss | as case 2, B SW8 = 1 | as case 2, but B drops the first LOCKOUT; A retries; ACK after 2 attempts | ACK about 64.65 ms after the relay command, 2 attempts (RTL-SIM node_line_tb N2 "fault 1-2, first LOCKOUT lost"; demo_tb has no loss case) |
| 4 case 1, SF6 window | as case 1, SW12 = 1 on both, then BTND on both | B trips, A BLOCKED, A relay stays CLOSED | decision at W = 76 ms (SF6 window; RTL-SIM node_line_tb N2 SF6/SF7 fallback 75.999 ms) |

After every trial demo.py rearms with 'U': A's relay clicks closed again (lamp ON). Set B SW8 back to 0 after case 3,
and SW12 back to 0 plus BTND on both after case 4.

## 4. Real (sensed) fault

See section 6 (sensed-fault demo, 1 Dec 2026 plan, branch sensed-demo).

## 5. Recording

demo.py writes sim/results/hw_demo_<stamp>.md (decision times, relay command -> ACK, attempts, per case). Those
numbers are HW-MEASURED; compare each with the expected value above and note any case that differs.

## 6. Sensed-fault demo (plan for the hardware session, 1 Dec 2026; branch sensed-demo)

Same demo bitstreams (no RTL change: the sensed path has been in the demo top since 21 Nov). Board A's own metering
core detects a real over-current on the 12 V AC load: CTs -> Teensy (JA3) -> core IOC (2 consecutive samples above
4.276 A peak) or SOC (20 ms block RMS above 1.680 A) -> window -> BLOCK / LOCKOUT as in the paper. Board B has no CTs:
it gets A's sensed fault over the JC wire (B SW9 = 1) or ignores it (B SW9 = 0), so the A-B detection skew is still a few
microseconds, not the field skew. Simulated first: sim/results/sensed_tb_G1.txt, _G2.txt, _G3.txt (RTL-SIM).

### 6.0 Safety (every line must hold before and during the session)

- 230 V side of the 230 V -> 12 V, 5 A isolated transformer: primary joints insulated (heat-shrink / tape), transformer
  secured to the bench, fused, fed from a switched socket. The operator confirms the insulation BEFORE any AC goes on.
- Only 12 V AC on the bench. Shorts only with the push-button PB1, 1 s or less. Hands off the load board while an
  overload or a short is on; the 50 W resistors get hot.
- The 1 ohm bolted short (PB2) is NOT used: F1 (T2.5 A) would carry about 4 x its rating for about 42 ms (FSK) before
  the trip, and the fuse's time at that current is not verified.
- Spare T2.5 A fuse at hand. Switched socket OFF before any rewiring.
- No laptop USB to the Teensy (its VUSB pad is not cut).

### 6.1 Set-up

1. Boards on the laptop USB, plugged in AFTER the desktop login (a board plugged in before the login gets a USB ACL
   for the login screen and hw_server cannot open its JTAG). `pkill -x hw_server`, md5 of both demo bitstreams
   (2465113d A / aebbc12b B), program A and B (section 1).
2. Wiring as on 30 Nov: A Ra-02 on JB, PCB on JA (JA3 = Teensy TX1, JA8 = relay gate); B Ra-02 on JA; A JC1 ->
   breadboard -> A JC2 and B JC2; GND A JC5 - B JC5. Antennas on both. ("A Ra-02 on JB": board A's docked radio
   through its Pmod JB leads, see [reading the hardware logs](VERIFICATION.md#reading-the-hardware-logs).)
3. 12 V AC from the transformer to the PCB. DC does not work for this demo: the CTs give nothing on DC and the core
   reads under-voltage, so A's relay never closes with SW13 = 0.
4. Load board: S4 = S5 = METER, CT leads 3 turns, S1 OFF, S2 ON, S3 OFF, PB1 / PB2 released. The lamp LP1 is outside
   the CTs (the meter never sees its 10-20 mA).
5. Teensy runs its real firmware (if its red LED blinks it is in program mode: power-cycle the PCB). Frames start about
   2 s after power-up.
6. Laptop terminal: `python3 tools/demo_watch.py sensed_<stamp>`. It only listens (it sends 'S' once per board at the
   start). It shows window start (F), decision (D, ms from the window start), prot_fsm state and relay command (S),
   BLOCK, LOCKOUT, ACK. It CANNOT show the Teensy link, the core's own relay state (trip_fsm), IOC vs SOC, or the fault
   inception (this build does not send them; no RTL change was made). Lamp OFF while the last S line of A says
   "relay command CLOSED" = the core holds the relay open (link, voltage, or its 1 s start delay).

### 6.2 Switches (sensed)

| Switch | Board A | Board B |
|---|---|---|
| SW7:4 POLE_ID | 0001 (SW4 = 1) | 0010 (SW5 = 1) |
| SW13 NO_ADC | **0** (sensed path on) | 1 (no Teensy) |
| SW9 SEES_FAULT | 0 (A's window only from its own core) | 0; 1 only in S3 |
| SW10 EOL | 0 | 1 |
| SW8, SW11, SW12, SW14, SW15, SW3:0 | 0 | 0 |

Readback (printer header or 'S'): A pole 1, SW12..SW5 00000000; B pole 2, SW12..SW5 00100001 (00110001 in S3).
SW13, SW14, SW15, SW3:0 are not in the status line: the operator confirms them by eye.

### 6.3 Power-up and first rearm

1. Operator confirms the transformer's primary insulation; then switched socket ON (12 V AC, PCB powered). Lamp OFF.
2. Wait at least 5 s (Teensy boot about 2 s; the core needs the link and its first 160 ms window, then sits in LOCKOUT:
   auto-start is off in lora_pole mode).
3. BTNU on B, then BTNU on A. Expected: B's relay command closes at once; A's lamp ON about 1.01 s (RTL-SIM 1010.9 ms) after A's BTNU
   (core start delay: 50 healthy 20 ms blocks; RTL-SIM sensed_tb G1). Lamp not ON within 3 s: stop (Teensy link or
   voltage; the printer cannot tell which) and use the fallback (section 7).

### 6.4 Steps and pass criteria (fixed before the session)

Every step: the operator sets the switches, says "done", the switches are read back, then "ready" before the run.
Rearm after every trial: BTNU on B, then BTNU on A. Pass for every rearm: the lamp comes back ON (at once after a
prot_fsm trip, because the core's relay stayed closed).

| Step | Action | Pass (every trial) |
|---|---|---|
| S0 healthy | S1 ON (10 ohm, about 1.3 A) for 10 min, then S1 OFF | 0 F / D lines on A and B, lamp ON throughout (operator), 0 trips |
| S1 overload (SOC), 5 trials | B SW9 = 0; S1 OFF; S3 (5 ohm) ON for about 1 s, then OFF | A: F, D 36.000 ms from the window start (cause SEL, BLOCK seen 0), S OPENING, L, A (ACK, LKO_UNVERIFIED); B: l, S LOCKED; lamp OFF in every trial |
| S2 short (IOC), 5 trials | B SW9 = 0; S1, S3 OFF; press PB1 (3.3 ohm) for about 0.5 s (1 s or less) | as S1 |
| S3 beyond B (optional, 5 ohm only), 2 trials | B SW9 = 1 (read back); S1 OFF; S3 ON for about 1.5 s, then OFF | B: F, D 36.000 ms SEL, S LOCKED; A: F, D 36.000 ms with BLOCK seen 1, S BLOCKED (lamp stays ON), then D 471.000 ms cause BACKUP, S OPENING then LOCKED, no L line; lamp OFF about 0.5 s after S3 ON. B SW9 back to 0 after the step |
| S4 link loss (optional), 2 trials | S1 ON; interrupt Teensy TX1 -> JA3 for about 2 s the way it was done on 18 Nov (JA3 pulled and re-inserted; skip S4 if JA3 cannot be reached without unplugging the PCB) | lamp OFF at once; NO printer line on either board (prot_fsm is not involved, no radio message); lamp back ON by itself about 5 s after the link returns (core auto-reclose, RECLOSE_DLY 250 blocks; 18 Nov HW: 4-6 s) |

Short over-currents also trip: the window's persistence check sees the SOC request, which comes from the 20 ms
block RMS and is held for the next block. A 3.3 ohm contact of 8 ms inside one block tripped A at W in RTL-SIM
(sensed_tb G1), one of 2 ms did not;
about 2 ms or less never lifts a block above 1.68 A RMS, about 3 ms or more inside one block does (CALCULATED).
So a bouncing or brushed contact on PB1 / S3 counts as a fault: press it deliberately, once per trial.

Detection delay (inception -> window start), CALCULATED: S1 8-29 ms, S2 0.2-6.8 ms; RTL-SIM: 17.9 ms and 25.9 ms for an inception 2.0 ms and 14.1 ms into a block (S1),
0.25, 3.37 and 6.18 ms for an inception at 90, 0 and 129 deg (S2). The printer has no inception time, so the detection delay is NOT MEASURED on the bench (needs a
scope); the bench criterion is the decision at 36.000 ms from the window start.

Expected times and labels:

| Quantity | Value | Label |
|---|---|---|
| decision from the window start | 36.000 ms | HW-MEASURED (injected, 30 Nov); RTL-SIM sensed (sensed_tb) |
| relay command -> LOCKOUT sent | 27.000 ms | HW-MEASURED (30 Nov) |
| relay command -> ACK | 34.586 ms (HW-MEASURED, 30 Nov); 34.436 ms (RTL-SIM, behavioural radio) | |
| A's backup trip when blocked (S3) | 471 ms from the window start | DESIGN (t_bk = W + 85 + 7 x 50 ms); RTL-SIM sensed_tb G3 |
| A's relay closes after the first rearm | about 1.01 s (RTL-SIM 1010.9 ms) | RTL-SIM sensed_tb G1 |
| relay contacts release after the command | about 5 ms | similar relays, NOT MEASURED |

Recording: the printer's raw logs (sim/results/hw_logs/watch_<stem>_A|B.log) and the operator's lamp per trial go into
sim/results/hw_sensed_<stamp>.md (times HW-MEASURED on the boards' counters, lamp HW-OBSERVED).

## 7. Injected-fault fallback during the sensed session

If the sensed path fails (lamp never ON after the first rearm, no Teensy frames, transformer problem), switch to the
injected demo of 30 Nov without reflashing: A SW13 = 1 (the relay then ignores the core), A SW9 = 1, B SW9 per case
(section 2: case 1 and 4 B SW9 = 1, case 2 and 3 B SW9 = 0), read back, BTNU on B and A (lamp ON at once). Run cases
1-4 with tools/demo_one.py (`DEMO_HOLD_S=3 python3 tools/demo_one.py <case> 10 <report.md>`, section 3). Pass as on
30 Nov: times within 0.5 % of 36.000 / 76.000 ms, 27.000 ms, 34.586 / 64.790 ms; lamp OFF only in cases 2 and 3.
It works with the AC transformer (or a 12 V supply) because with SW13 = 1 the relay ignores the core.

## 8. CT-bypass theft and 1 ohm bolted short (plan for the hardware session, 1 Dec 2026 afternoon; branch hw-theft-short)

Same demo bitstreams, no RTL change, no new simulation: the criteria come from the core's reset values
(DESIGN; the demo build does not override them) and the 18 Nov load test on the original build
(Load_Board_Demo/test_2026-11-16/RESULTS.md, HW-MEASURED there). Set-up, safety (6.0), switches (6.2, sensed: A SW13 = 0,
SW9 = 0; B SW9 = 0), power-up and first rearm (6.3) and the printer as in section 6. Rearm and readback rules as in 6.4.

### 8.1 Theft (CT bypass), core mismatch trip

In lora_pole mode the core's trip_fsm still trips on MM (only IOC / SOC are masked towards it): MM threshold
max(0.20 x IA, 200 mA), persistence 3 blocks (60 ms), a hard fault (LOCKOUT, no auto-reclose) (DESIGN, mc_pkg reset
values). 18 Nov at 10 ohm: neutral bypass IA 869 / IB 460 mA, line-CT bypass IA 80 / IB 718 mA, both MM -> LOCKOUT.
MM is not sent to prot_fsm or the radio and is not in the UART, so the bench evidence is the lamp (HW-OBSERVED) plus the
absence of printer lines (HW-MEASURED).

| Step | Action | Pass (every trial) |
|---|---|---|
| T1 neutral bypass, 2 trials | S1 ON (10 ohm), lamp ON; S4 -> BYPASS | lamp OFF within about 0.1 s (CALCULATED: 3 blocks + the partial first block) and stays OFF at least 10 s (no auto-reclose); no F / D / B / b / L / l / A line on A or B; then S4 -> METER FIRST, then BTNU on A: lamp ON about 1 s later (core start delay, RTL-SIM 1010.9 ms) |
| T2 line-CT bypass, 2 trials | as T1 with S5 -> BYPASS, then S5 -> METER | as T1 |

BTNU while a switch is still in BYPASS restarts the core, which trips again on MM after its start delay: always back to
METER first.

### 8.2 Bolted short, 1 ohm via PB2 (5 trials; run LAST)

About 10 A (CALCULATED 9.7-10.5 A without source impedance), about 4 x F1 (T2.5 A), for about 40-45 ms per trial in
this build (IOC 0.2-2.3 ms + W 36 ms + about 5 ms contact release, CALCULATED). On 18 Nov F1 survived a 1 ohm short, but
that build tripped through the gross guard, which is not active in lora_pole mode (gross trip deferred to W, approved
design). F1's pre-arcing time at 4 x In is NOT verified: F1 is likely but not certain to survive.

Conditions: B SW9 = 0 only (A trips at W; the beyond-B case would hold about 10 A for 471 ms and is excluded); FSK only;
S1 and S3 OFF; one firm PB2 press, 0.5 s or less; spare T2.5 A fuse at hand; hands off the load board.

| Step | Action | Pass (every trial) |
|---|---|---|
| T3 bolted short, 5 trials | press PB2 once (0.5 s or less), release; rearm BTNU on B, then A | as S2: A one F, D 36.000 ms SEL with BLOCK seen 0, OPENING, L 27.000 ms after the relay command, ACK (1 attempt, LKO_UNVERIFIED); B l, LOCKED; lamp OFF; lamp back ON after the rearm (= F1 intact) |

Stop rule: if the lamp does not come back ON after a rearm, socket OFF, check F1, and stop T3 (report; F1 blowing = the
backup protection acted, the printer still records the relay trip).

Recording: printer raw logs sim/results/hw_logs/watch_<stem>_A|B.log, results in sim/results/hw_theft_bolted_20261201.md.
