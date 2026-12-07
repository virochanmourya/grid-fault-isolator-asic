# Task 3: per-turn LOCKOUT offset vs LOCKOUT airtime (27 Nov 2026)

> **Update 27 Nov 2026 (branch prot-fsm-fix): ADOPTED.** The approved prot_fsm change (option 1 of task3_lockout_offset_analysis.md section 4) was made first, then the 5-byte preamble and the 12 ms FSK / 78 ms SF7 offsets were applied. Results: sim/results/step2_prot_fsm_fix.md. The text below is the earlier analysis.

Status: **NOT IMPLEMENTED.** The pre-approval required unchanged opened sets in every 2- and 5-node scenario, and one
5-node scenario changed (see 3). The RTL still uses the per-turn offset of 3 ms (IFS_TURN_US). The tested change (patch and its
sim outputs) is not included.

## 1. Minimum offset (CALCULATED from RTL-SIM frame times, 5-byte FSK preamble)

One turn must hold the LOCKOUT, the 1 ms ACK delay, the ACK, the detection skew between poles that trip together
(3 ms, the model assumption used for the slot) and a margin of at least 1 ms. Frame times are TX command -> rx_done,
from sim/results/sx127x_ctl_tb.txt; both frames are 8 bytes.

| Message profile | LOCKOUT | ACK delay | ACK | Skew | Margin | Minimum | Proposed |
|---|---|---|---|---|---|---|---|
| FSK 50 kb/s, 5 B preamble | 3.218 | 1.000 | 3.218 | 3.0 | 1.0 | 11.44 ms | 12 ms |
| SF7 (SF6 fallback, messages in SF7) | 36.278 | 1.000 | 36.278 | 3.0 | 1.0 | 77.56 ms | 78 ms |

- MODEL check (model/lora_pkt_model.py, time on air + TS_TR): FSK 11.21 ms -> 12, SF7 77.19 ms -> 78.
- HW-derived cross-check, FSK (CALCULATED from HW-MEASURED): LOCKOUT TX command -> PacketSent 3.168 ms
  (4.448 ms for the 27-byte test frame minus 8 bytes x 160 us), PacketSent -> ACK rx_done at the LOCKOUT sender
  about 4.42 ms at the 1 ms ACK delay (hw_turnaround_20261127_0135.md, d = 1000: 5542 us for 26 B, minus 8 B, plus
  the extra preamble byte). Exchange 7.59 ms, so 12 ms leaves 1.41 ms after the 3 ms skew.
- The present 3 ms is shorter than the LOCKOUT alone (3.218 ms), so consecutive turns overlap even with zero skew.
- W does not depend on the offset: the offset only delays the frames sent after the decision.

## 2. Simulations (RTL-SIM, node_line_tb with a new DETAIL line per scenario)

Baseline = canary fix, 4-byte preamble, 3 ms offset. Tested = 5-byte preamble, 12 ms FSK / 78 ms SF7 offset.

| Scenario | Opened (baseline -> tested) | Decision | LOCKOUT ACK after relay command, baseline -> tested |
|---|---|---|---|
| N5 fault after pole 1 / 2 / 3 / 4 | unchanged | 44.0 ms unchanged | 25.1 / 28.1 / 31.1 / 34.1 -> 34.4 / 46.4 / 58.4 / 70.4 ms |
| N5 skew 0-3 ms, 2 copies, BLOCK lost (2 cp) | unchanged | unchanged | 31.1 -> 58.4 ms |
| N5 first LOCKOUT lost (pole 2) | unchanged | unchanged | 52.2 (2 attempts) -> 88.7 ms (2 attempts) |
| N5 SF6 window, SF7 messages | unchanged | 94.0 ms | 97.6 -> 322.6 ms |
| **N5 fault after 3, BLOCK lost (1 cp)** | **{2,3,4} -> {2,3}: FAIL** | over-trip | pole 2: 2 attempts, 52.2 ms -> 1 attempt, 46.4 ms |
| N2 all 7 scenarios | unchanged, PASS | unchanged | 25.1 -> 34.4 ms; lost LOCKOUT 46.2 -> 64.7; SF7 fallback 91.6 -> 166.6 ms |

## 3. Why the "BLOCK lost (1 cp)" scenario changed (the LOCKOUT-collision case)

Fault after pole 3 with pole 2 losing pole 3's BLOCK: poles 2 and 3 both trip at W.
- Baseline (3 ms): pole 2 (turn 2) sends its LOCKOUT at +6 ms; it lasts 3.06 ms and so is still on air when pole 3
  (turn 3) starts its own LOCKOUT at +9 ms. The frames collide (2 frames lost on air), pole 3 misses pole 2's
  LOCKOUT, but its own LOCKOUT reaches pole 4, so pole 4 opens. Pole 2 is recovered by a retry (2 attempts,
  ACK 52.2 ms). The result {2,3,4} depends on this collision.
- Tested (12 ms): no collision (only the forced BLOCK drop is lost). Pole 2's LOCKOUT reaches pole 3 at +24 ms, before
  pole 3's own turn (+36 ms). prot_fsm sends any pole that receives a LOCKOUT to LOCKED "in any state", so pole 3
  drops its pending LOCKOUT to pole 4. Pole 4 stays closed, and the faulted section 3-4 is not locked out from its
  downstream end.
- So the present 3 ms result rests on a collision; with detection skew the baseline can give {2,3} as well (not
  simulated). Item 3 is a latent prot_fsm behaviour, not a timing problem of the new offset.

## 4. Options (decision needed)

1. **Recommended:** offsets 12 ms (FSK) / 78 ms (SF7) **plus** a prot_fsm change: a pole that tripped selectively
   (OPENING / LKO_PEND) and then receives a LOCKOUT from upstream ACKs it, stays open, and still completes its own
   LOCKOUT to its downstream neighbour before going LOCKED. Expected: {2,3,4} without collisions, pole 2 in 1
   attempt. This changes protocol behaviour, so it needs your OK.
2. Keep 3 ms (no change): the ACK-overlap and LOCKOUT-collision issue stays, and the over-trip case still relies on
   a collision plus a retry. The paper sentence "a per-turn offset of 3 ms stopped LOCKOUT retries ... from
   colliding" is then not supported by the RTL-SIM detail (pole 2 needs 2 attempts) and should be reworded.
3. Offsets only, accepting {2,3} in that case: fails the "opened sets unchanged" condition; not recommended.

Effect of option 1 on the paper (RTL-SIM, from 2): Table II ACK column 25.1-34.1 -> 34.4-70.4 ms, skew/two-round rows
31.1 -> 58.4 ms, first LOCKOUT lost 52.2 -> 88.7 ms, SF7 messages 97.6 -> 322.6 ms; decision times and W unchanged.
