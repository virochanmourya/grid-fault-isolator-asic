# Task 2: FSK preamble 4 -> 5 bytes (27 Nov 2026)

> **Update 27 Nov 2026 (branch prot-fsm-fix): ADOPTED.** The approved prot_fsm change (option 1 of task3_lockout_offset_analysis.md section 4) was made first, then the 5-byte preamble and the 12 ms FSK / 78 ms SF7 offsets were applied. Results: sim/results/step2_prot_fsm_fix.md. The text below is the earlier analysis.

Status: **tested, NOT adopted (reverted).** The change itself works on hardware, but with it the full regression
fails in one 5-node scenario (node_line_tb N5, "fault after 3, BLOCK lost (1 cp)": opened {2,3} instead of the
expected {2,3,4}). Because of that the uncommitted change was reverted. The patch and its sim outputs are
not included. The committed RTL keeps the 4-byte preamble.

## Change tested

PK_PREAMBLE 4 -> 5 (RegPreambleLsb 0x05), TOA_FSK_BLOCK_US 2080 -> 2240, TOA_FSK_8B_US 2880 -> 3040, model FSK
pre = 5 (lora_pkt_model.py, review_calc.py), meas_turnaround.py frame time. The sim radio model takes the preamble
from the registers. The preamble detector is unchanged (2 bytes, 0xAA). pkt_vectors.hex is unchanged.

## Results

| Item | 4-byte (committed) | 5-byte (tested) | Label |
|---|---|---|---|
| FSK BLOCK, TX request -> received frame | 2.242 ms | 2.402 ms | RTL-SIM |
| FSK 8-byte LOCKOUT, TX request -> received frame | 3.058 ms | 3.218 ms | RTL-SIM |
| FSK BLOCK on air + start-up, slot, W (R = 1 / 2) | 2.145 ms, 8 ms, 36 / 68 ms | 2.305 ms, 8 ms, 36 / 68 ms | MODEL |
| N5 LOCKOUT ACK, fault after pole 1-4 | 25.1-34.1 ms | 25.4-34.4 ms | RTL-SIM |
| N5 first LOCKOUT lost | 52.170 ms | 52.650 ms | RTL-SIM |
| N5 SF6 window / SF7 messages | 97.564 ms | 97.564 ms | RTL-SIM |
| N5 decision times | 44.0 / 84.0 / 94.0 ms | unchanged | RTL-SIM |
| N5 BLOCK lost (1 cp), opened | {2,3,4} | **{2,3}: FAIL** | RTL-SIM |
| 4d FSK, 200 frames each way | 200/200, PER 0.0 % | 200/200, PER 0.0 % | HW-MEASURED |
| FSK TX command -> PacketSent, 16-byte TEST | 4.288 ms | 4.448 ms | HW-MEASURED |
| 4d SF7, 200 frames each way | (26 Nov) 0.0 / 0.5 % | 0.0 / 0.0 %, 51.618 ms | HW-MEASURED |
| Soak, 11 cycles (5-byte build) | - | FSK 4400/4400, SF7 PER 0.09 / 0.18 %, 0 canary events | HW-MEASURED |
| Preamble lock margin (preamble - latest RxReady after preamble start, 585 us HW-MEASURED 26 Nov) | 640 - 585 = 55 us | 800 - 585 = 215 us | CALCULATED |

The lock margin was not measured directly with the 5-byte build: RxReady timing needs measurement mode (SW11 = 1),
and the switches cannot be changed unattended. NOT RUN.

## Why the scenario fails (RTL-SIM DETAIL lines, sim/results/node_line_tb_N5.txt format)

Fault after pole 3; pole 2 loses pole 3's BLOCK; poles 2 and 3 trip at W; LOCKOUT offset 3 ms per turn.
- 4 bytes: pole 2's LOCKOUT (turn 2, +6 ms, 3.06 ms long) collides with pole 3's (turn 3, +9 ms) only at pole 3;
  pole 4 still receives pole 3's LOCKOUT, so pole 4 opens. Pole 2 retries (2 attempts, 52.2 ms). 3 frames lost.
- 5 bytes: pole 2's frame lasts 0.16 ms longer, so it overlaps the start of pole 3's frame at pole 4 too. Pole 3's
  LOCKOUT is lost (1 attempt). Pole 2's retry then reaches pole 3, which goes LOCKED and drops its own retry
  (prot_fsm: a received LOCKOUT sends the pole to LOCKED in any state), so pole 4 never opens. 6 frames lost.
- So this scenario's {2,3,4} rests on how two colliding frames line up. Any change in frame length, start-up time or
  detection skew can flip it. The same prot_fsm behaviour makes Task 3 fail (task3_lockout_offset_analysis.md).

## Decision needed (combined with Task 3)

Recommended: adopt the 5-byte preamble together with the Task 3 offsets (12 ms FSK, 78 ms SF7) AND the prot_fsm
change of task3_lockout_offset_analysis.md option 1 (a pole that tripped selectively completes its own LOCKOUT
downstream even after it receives a LOCKOUT from upstream). Then rerun the regression and both line simulations
once. Without the prot_fsm change, neither the preamble nor the offset can pass the "opened sets unchanged" check.
