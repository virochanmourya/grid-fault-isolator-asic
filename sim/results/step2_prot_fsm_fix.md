# prot_fsm LOCKOUT rule + 5-byte FSK preamble + LOCKOUT offsets (27 Nov 2026, branch prot-fsm-fix)

Fallback: tag `fallback-20261127` (commit 62c71b9: 4-byte preamble, 3 ms offset, proven on hardware). Labels:
RTL-SIM (xsim result files), MODEL (model/lora_pkt_model.py), HW-MEASURED (bench, tools/*.py), CALCULATED.

## 1. Change

- **Rule (approved):** a pole that tripped on its own detection (OPENING or LKO_PEND) and then receives a LOCKOUT
  from its upstream pole ACKs it, stays open, and still sends its own LOCKOUT downstream. Its cause stays SEL
  (or BACKUP). A pole that is already LOCKED stays LOCKED and its cause is unchanged.
- **Guard:** in any other state (BOOT_OPEN, ARMED, FAULT_WIN, BLOCKED) a received LOCKOUT opens the pole: LOCKED,
  cause LKO_RX, ACK. LOCKED never sends a LOCKOUT, and LKO_PEND is reached only from a selective trip, so a pole
  that only received a LOCKOUT never forwards it.
- Small fix with it: the ACK to the upstream pole is not issued on the clock where OPENING -> LKO_PEND takes the
  LOCKOUT's sequence number, so the two frames never share a SEQ (they could only meet with the new rule).
- Then, as tested earlier (Tasks 2 and 3): FSK preamble 4 -> 5 bytes
  (PK_PREAMBLE, TOA_FSK_*), per-turn LOCKOUT offset 3 ms -> 12 ms (FSK) / 78 ms (SF7 messages, SF6 fallback),
  IFS_TURN_FSK_US / IFS_TURN_SF7_US in lora_pkt_defs.vh. W does not change.
- Files: rtl/prot_fsm.sv, rtl/include/lora_pkt_defs.vh, model/lora_pkt_model.py, model/review_calc.py,
  tools/meas_turnaround.py; tests tb/prot_fsm_tb.sv (new), tb/node_line_tb.sv; sim/run_all.sh.
- Edge case kept by the guard: a pole still inside its own window (FAULT_WIN) when the upstream LOCKOUT arrives
  goes LOCKED and drops its own decision. Reaching it needs the upstream pole to trip, wait t_open 15 ms and its
  turn offset (12 ms at turn 1) plus the LOCKOUT time, and still find this pole undecided: a detection skew above
  about 30 ms, outside the 3 ms model assumption. Once the upstream relay opens, this pole's fault current also stops.

## 2. Tests (RTL-SIM)

- **prot_fsm_tb** (new, sim/results/prot_fsm_tb.txt): T1-T6 rule cases (LOCKOUT in OPENING, in LKO_PEND before the
  own LOCKOUT, while waiting for the own ACK + duplicate, after the own trip completed, backup trip, end-of-line
  pole), T7-T10 guard cases (ARMED, BLOCKED, FAULT_WIN, BOOT_OPEN: LOCKED, ACK, no LOCKOUT forwarded in 300 ms).
  New RTL: 10/10 PASS. Pre-fix prot_fsm (HEAD + offset patch only): T1-T6 FAIL (T1-T4: LOCKED at once, own
  LOCKOUT dropped; T5-T6: cause overwritten with LKO_RX), T7-T10 PASS, so the guard behaviour is unchanged.
- **node_line_tb** (N = 2 and 5): new checks in every scenario: every LOCKOUT sender tripped selectively itself and
  got its ACK; every LOCKOUT receiver opened. Over-trip scenarios also check the exact sender / receiver sets.
  New 5-node case "fault after 2, BLOCK lost (1 cp)": poles 1 and 2 trip, pole 3 is locked out, pole 3 sends no
  LOCKOUT, poles 4 and 5 stay closed (no cascade beyond the faulted section 2-3).
- **Regression:** `FULL=1 sim/run_all.sh`, 27 Nov 13:27-13:59: ALL PASS (sx127x_ctl_tb, lora_frame_tb, prot_fsm_tb,
  bringup_tb, node_line_tb N2 and N5, demo_tb, the 4 copied core testbenches, Verilator + Yosys of 13 modules).
  The line simulations were also run once before it, while the new testbench checks were being written (13:23,
  same RTL, PASS).

## 3. Every number that changed

| Item | Before (fallback) | After | Label |
|---|---|---|---|
| FSK BLOCK, tx_go -> rx_done | 2.242 ms | 2.402 ms | RTL-SIM |
| FSK 8-byte LOCKOUT, tx_go -> rx_done | 3.058 ms | 3.218 ms | RTL-SIM |
| FSK BLOCK on air + start-up / slot / W (1, 2 rounds) | 2.145 ms / 8 / 36, 68 ms | 2.305 ms / 8 / 36, 68 ms | MODEL |
| LOCKOUT offset needed (exchange + 3 ms skew + 1 ms) | - | FSK 11.21 -> 12 ms, SF7 77.19 -> 78 ms | MODEL |
| N5 LOCKOUT ACK after relay command, fault after pole 1/2/3/4 | 25.1 / 28.1 / 31.1 / 34.1 ms | 34.4 / 46.4 / 58.4 / 70.4 ms | RTL-SIM |
| N5 skew 0-3 ms; 2 copies; BLOCK lost (2 cp) | 31.1 ms | 58.4 ms | RTL-SIM |
| N5 first LOCKOUT lost (2 attempts) | 52.2 ms | 88.7 ms | RTL-SIM |
| N5 SF6 window, SF7 messages | 97.6 ms | 322.6 ms | RTL-SIM |
| N5 BLOCK lost (1 cp): opened | {2,3,4} (via a collision, pole 2 2 attempts, 3 frames lost) | {2,3,4} (no collision, pole 2 1 attempt ACK 46.4 ms, pole 3 ACK 58.4 ms, 1 frame lost = the forced drop) | RTL-SIM |
| N5 fault after 2, BLOCK lost (1 cp) | (new) | {1,2,3}, ACK 34.4 / 46.4 ms, poles 4, 5 closed | RTL-SIM |
| N2 ACK; lost LOCKOUT; SF7 fallback | 25.1; 46.2; 91.6 ms | 34.4; 64.7; 166.6 ms | RTL-SIM |
| demo_tb D2 ACK after relay command | 25.1 ms | 34.436 ms | RTL-SIM |
| Decision times (W), opened sets of every other scenario | 36 / 44 / 68 / 76 / 84 / 94 ms | unchanged | RTL-SIM |
| FSK TX command -> PacketSent, 16-byte TEST frame | 4.288 ms | 4.448 ms | HW-MEASURED |
| FSK preamble lock margin (preamble - latest RxReady 585 us) | 640 - 585 = 55 us | 800 - 585 = 215 us | CALCULATED (direct measurement needs SW11 = 1: NOT RUN) |
| SF7 TX command -> TxDone (27-byte test frame) | 51.618 ms | 51.618 / 51.619 ms | HW-MEASURED (unchanged) |

## 4. Bitstreams (fpga/build, 0 critical warnings each)

| Bitstream | WNS before | WNS after | WHS after | LUTs after | md5 after |
|---|---|---|---|---|---|
| bring-up A | +1.473 ns | +1.315 ns | +0.019 ns | 2232 | 18ed8794d475b0e1a4366fc954440bc0 |
| bring-up B | +0.927 ns | +1.169 ns | +0.038 ns | 2229 | c3360bfaf0298080caba90310802e025 |
| demo A | +0.617 ns | +0.824 ns | +0.018 ns | 3374 | 2465113de1be8d55b31bdaad3daf3cf9 |
| demo B | +0.778 ns | +0.570 ns | +0.042 ns | 3374 | aebbc12b6721d3f958da32a683ac2ac9 |

The fallback bitstreams are kept in fpga/build/fallback-20261127/ (not committed; md5 in MD5.txt there).

## 5. Hardware, new bring-up build (HW-MEASURED)

- hw_bringup_20261127_1332.md (FSK): 200/200 A->B and B->A, 0 bad payloads; RegPreambleLsb 0x05 on both;
  TX command -> PacketSent 4.448 ms; packet RSSI -27.1 dBm (on B) / -27.0 dBm (on A); idle -100.2 / -101.5 dBm;
  continuous TX rise +67 / +68 dB; canary 0, RX err 0, TX err 0 on both.
- hw_bringup_20261127_1333.md (SF7): 200/200 each way; TX command -> TxDone 51.619 / 51.618 ms; packet RSSI
  -38.2 / -37.8 dBm, last-frame SNR +9.25 dB on both; canary 0.

## 6. Limitation (paper)

An upstream pole that over-trips after a lost BLOCK (pole 2 in "fault after 3, BLOCK lost (1 cp)", pole 1 in
"fault after 2, BLOCK lost (1 cp)") stays open until rearm. A corrective reclose (an ISOLATED message from the
pole that cleared the faulted section) is not implemented.
