# Canary failing rule under periodic FSK traffic (2026-11-27 01:53)

> Correction and note (added after the run): this first run used a decoder with the OpMode and RSSI bytes swapped.
> The table's "OpMode 0x48" is RegRssiValue 0x48 (72, -36.0 dBm), and "RSSI 13" is OpMode 0x0D. The rule and
> timing columns are correct. In this run, board A switched profile FSK -> SF6 -> SF7 right after its canary re-init
> (P lines in hw_logs/canary_cause_20261127_0154_A.log, local log). So A was in SF7 for the rest of the run: 0
> frames in the later steps. Cause NOT found: it did not happen again in 0158 (19 re-inits) or on 27 Nov 01:35 (7).
> Open item. Use hw_canary_cause_20261127_0158.md for the results.

HW-MEASURED: bring-up bitstream with the canary diagnostic (C line), normal mode (SW11 = 0), FSK, both boards programmed fresh. Columns: action, rule(s) that failed, RegOpMode, RegRssiValue, identical-RSSI count at this check (rule fires at >= 31), us since the previous check (canary period 10 000 us), us since the last rx_done and the last tx_done of this board ('-' = none for > 1 s).

- status before: A {'prof': 1, 'meas': False, 'canary': 0, 'rxerr': 0, 'txerr': 0, 'rearm': 0, 'txsb': 0}; B {'prof': 1, 'meas': False, 'canary': 0, 'rxerr': 0, 'txerr': 0, 'rearm': 0, 'txsb': 0}
- idle 10 s, board A: 0 failed checks
- idle 10 s, board B: 0 failed checks

## B pings, A echoes, d = 2000 us, 3 x 200 pings

- pings received by A: 33 / 600; echoes received by B: 33
- A (rearm, canary): (0, 0) -> (1, 1); failed checks (C lines): 2; K lines: 1

| action | rule | OpMode | RSSI | same | int us | since rx_done us | since tx_done us |
|---|---|---|---|---|---|---|---|
| RX re-sent | RSSI identical | 0x48 | 13 (-6.5 dBm) | 31 | 10000 | 16354 | 10016 |
| re-init | RSSI identical | 0x48 | 13 (-6.5 dBm) | 32 | 10000 | 16354 | 10016 |

- C/K times (s after start): 0.695 C, 0.695 K, 0.695 C

## B pings, A echoes, d = 3000 us, 3 x 200 pings

- pings received by A: 0 / 600; echoes received by B: 0
- A (rearm, canary): (1, 1) -> (1, 1); failed checks (C lines): 0; K lines: 0

## A pings, B echoes, d = 3000 us, 3 x 200 pings

- pings received by B: 0 / 600; echoes received by A: 0
- B (rearm, canary): (0, 0) -> (0, 0); failed checks (C lines): 0; K lines: 0
