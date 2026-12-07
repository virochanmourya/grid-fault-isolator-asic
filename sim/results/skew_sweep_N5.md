# Detection-skew sweep, 5-node line, "fault after 3" cases (RTL-SIM, 27 Nov 2026)

Source: node_line_tb with SWEEP = 1-4 (testbench parameter only; RTL = commit 15afb9d), files
node_line_tb_N5_skew1.txt (pole 3 late, 0-50 ms), _skew2.txt (poles 1 and 2 late, 0-50 ms), _skew3.txt / _skew4.txt
(the same patterns at 1-9 ms). Fixed skew per pattern; a pole whose detection time falls after the fault current has
stopped (10 ms after a relay opens, ASSUMED) never detects. SET OK = the opened set without skew.

## Testbench bug found and fixed first

The random skew of the regression scenario "fault after 3, skew 0-3 ms" was scaled as microseconds: since 21 Nov it
simulated 0-3 **us**, not 0-3 ms. Fixed (skew in ms). With a real 0-3 ms skew the scenario still passes: opened {3,4},
pole 3's decision 46.336 ms after inception (its own W 44 ms plus its 2.3 ms skew; was 44.002 ms), LOCKOUT ACK
58.442 ms after the relay command (unchanged).

## Result: largest skew with the correct opened set (every point from 0 up to it correct)

| Case (W) | Pole 3 late | Poles 1-2 late |
|---|---|---|
| fault after 3 (44 ms) | 10 ms (wrong from 20: {2,3}) | 5 ms (wrong 6-10: {1,2,3,4}; correct again 20-50) |
| 2 copies (84 ms) | 20 ms (wrong at 25, 30: {2,3}; correct 35-50) | 5 ms (wrong 6-10; correct 20-50) |
| BLOCK lost, 1 copy (44 ms; expected over-trip {2,3,4}) | 10 ms (from 20: {2,3}) | 5 ms (6-10: {1,2,3,4}; from 20: {3,4}, see below) |
| BLOCK lost, 2 copies (84 ms) | 20 ms (wrong at 25, 30; correct 35-50) | 5 ms (wrong 6-10; correct 20-50) |
| SF6 window, SF7 messages (94 ms) | 20 ms (wrong from 25: {2,3}) | 5 ms (6: {2,3,4}, 7-10: {1,2,3,4}; correct 20-50) |

**Skew tolerance: 5 ms** in every "fault after 3" case and both patterns (the slot assumes 3 ms). Sweep grid: 0-10 ms
in 1 ms steps, then 20, 25, 30, 35, 40, 45, 50 ms.

## Mechanisms

- Poles 1-2 late by 6-10 ms: the TDMA slots no longer line up. Pole 2's own BLOCK slot (its detection + 20 ms) falls
  on pole 3's BLOCK (pole 3's detection + 28 ms), so pole 2 is transmitting and misses it (half-duplex), and frames
  collide at pole 1 (5 frames lost on air at 6 ms). Poles 1 and 2 over-trip. Every pole that tripped still ACKs its
  upstream LOCKOUT and locks out its own downstream neighbour (pole 2 and pole 3 received theirs in LKO_PEND), pole 4
  forwards nothing and pole 5 stays closed: the LOCKOUT rule and guard hold, no cascade beyond the faulted section.
- Pole 3 late by more than about 13 ms (1 copy): its BLOCK (pole 3's detection + 30.4 ms) reaches pole 2 after pole
  2's decision at 44 ms, so pole 2 trips. Pole 3's fault current then stops before its own decision, so pole 3 goes
  ARMED, and pole 2's LOCKOUT finds it ARMED: LOCKED, nothing forwarded, pole 4 stays closed: {2,3}. From 45 ms the
  LOCKOUT finds pole 3 still inside its window (FAULT_WIN): the same result, pinned by prot_fsm_tb T11.
- 2 copies, pole 3 late 25-30 ms: pole 3's first copy lands on pole 1's second-copy slot or pole 2's own second-copy
  slot, the second copy comes after pole 2's W (84 ms): {2,3}. At 35-50 ms the first copy falls in a free slot.
- BLOCK lost (1 copy), poles 1-2 late by 20 ms or more: pole 2 still loses the first-round BLOCK, but pole 3 trips at
  44 ms and the current stops before pole 2's own decision, so the expected over-trip does not happen: {3,4} (the
  selective result; marked SET WRONG only against the over-trip expectation).

Labels: all RTL-SIM (behavioural SX127x, one collision domain, no capture effect); the 13 ms and 30.4 ms figures are
CALCULATED from the slot timing (T0 4 ms, slot 8 ms, turn 3, BLOCK 2.4 ms).
