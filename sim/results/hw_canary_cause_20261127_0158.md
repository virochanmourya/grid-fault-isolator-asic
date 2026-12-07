# Canary failing rule under periodic FSK traffic (2026-11-27 01:57)

## Summary (cause confirmed)

- All 38 failed checks (19 RX re-sends, 19 re-inits, both boards) are the rule "RSSI identical"; never OpMode, RSSI
  range or register loss. OpMode at the failing check is 0x0D (RX), RegRssiValue 61-65 (-30.5 ... -32.5 dBm), i.e.
  the partner's signal level, not the idle level (about -100 dBm). 0 failed checks in 10 s without traffic.
- The check times are locked to the traffic: every failing check comes exactly 10 000 us after the previous one,
  and 10 016-10 017 us after the board's own tx_done, so the previous check ran 16 us after the echo's PacketSent
  (the check that falls due during the echo TX is deferred to the end of the TX). The failing check is then
  d + 4288 + 10 016 us after the ping's rx_done (16 354 us at d = 2000, 17 354 us at d = 3000), inside the next
  ping on air (20 ms period, frame about 4.2 ms). One check of each pair reads the live ping, and the other one
  (16 us after TX -> RX) reads the same value, so the identical-RSSI count reaches 31/32 and the rule fires.
- Board B shows it too (A pings, B echoes, d = 3000: 11 re-inits in 600 pings); "never on B" on 27 Nov 01:35 was
  by chance. The RX re-send never clears it because the count is not reset by the RX command.
- Inference, not measured: why the read 16 us after TX -> RX equals the ping level (most likely RegRssiValue still
  holds the last value of the previous reception). Only failed checks are logged, so the passing reads are not
  recorded.

HW-MEASURED: bring-up bitstream with the canary diagnostic (C line), normal mode (SW11 = 0), FSK, both boards programmed fresh. Columns: action, rule(s) that failed, RegOpMode, RegRssiValue, identical-RSSI count at this check (rule fires at >= 31), us since the previous check (canary period 10 000 us), us since the last rx_done and the last tx_done of this board ('-' = none for > 1 s).

- status before: A {'prof': 1, 'meas': False, 'canary': 2, 'rxerr': 0, 'txerr': 0, 'rearm': 3, 'txsb': 0}; B {'prof': 1, 'meas': False, 'canary': 0, 'rxerr': 0, 'txerr': 0, 'rearm': 0, 'txsb': 0}
- idle 10 s, board A: 0 failed checks
- idle 10 s, board B: 0 failed checks

## B pings, A echoes, d = 2000 us, 3 x 200 pings

- pings received by A: 596 / 600; echoes received by B: 596
- profile at the end: A 1, B 1 (1 = FSK); profile switches during the run: none
- A (rearm, canary): (3, 2) -> (7, 6); failed checks (C lines): 8; K lines: 4

| action | rule | OpMode | RSSI | same | int us | since rx_done us | since tx_done us |
|---|---|---|---|---|---|---|---|
| RX re-sent | RSSI identical | 0x0D | 60 (-30.0 dBm) | 31 | 10000 | 16354 | 10017 |
| re-init | RSSI identical | 0x0D | 60 (-30.0 dBm) | 32 | 10000 | 16354 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 61 (-30.5 dBm) | 31 | 10000 | 16354 | 10016 |
| re-init | RSSI identical | 0x0D | 61 (-30.5 dBm) | 32 | 10000 | 16354 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 62 (-31.0 dBm) | 31 | 10000 | 16354 | 10016 |
| re-init | RSSI identical | 0x0D | 62 (-31.0 dBm) | 32 | 10000 | 16354 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 62 (-31.0 dBm) | 31 | 10000 | 16355 | 10016 |
| re-init | RSSI identical | 0x0D | 62 (-31.0 dBm) | 32 | 10000 | 16355 | 10017 |

- C/K times (s after start): 1.045 C, 1.045 K, 1.045 C, 3.668 C, 3.749 K, 3.749 C, 10.5 C, 10.5 K, 10.5 C, 12.148 C, 12.148 K, 12.148 C

## B pings, A echoes, d = 3000 us, 3 x 200 pings

- pings received by A: 596 / 600; echoes received by B: 596
- profile at the end: A 1, B 1 (1 = FSK); profile switches during the run: none
- A (rearm, canary): (7, 6) -> (11, 10); failed checks (C lines): 8; K lines: 4

| action | rule | OpMode | RSSI | same | int us | since rx_done us | since tx_done us |
|---|---|---|---|---|---|---|---|
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17355 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17354 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17354 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17354 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17354 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17354 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17354 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17354 | 10016 |

- C/K times (s after start): 6.651 C, 6.731 K, 6.731 C, 8.971 C, 8.971 K, 8.971 C, 10.443 C, 10.523 K, 10.523 C, 11.179 C, 11.179 K, 11.179 C

## A pings, B echoes, d = 3000 us, 3 x 200 pings

- pings received by B: 589 / 600; echoes received by A: 589
- profile at the end: B 1, A 1 (1 = FSK); profile switches during the run: none
- B (rearm, canary): (0, 0) -> (11, 11); failed checks (C lines): 22; K lines: 11

| action | rule | OpMode | RSSI | same | int us | since rx_done us | since tx_done us |
|---|---|---|---|---|---|---|---|
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17352 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17355 | 10017 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17354 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17355 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17352 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17355 | 10017 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17355 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17354 | 10017 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17353 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17355 | 10017 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17355 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17352 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17354 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17353 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17353 | 10017 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17355 | 10017 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17355 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17352 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 65 (-32.5 dBm) | 31 | 10000 | 17352 | 10016 |
| re-init | RSSI identical | 0x0D | 65 (-32.5 dBm) | 32 | 10000 | 17355 | 10016 |
| RX re-sent | RSSI identical | 0x0D | 64 (-32.0 dBm) | 31 | 10000 | 17355 | 10016 |
| re-init | RSSI identical | 0x0D | 64 (-32.0 dBm) | 32 | 10000 | 17352 | 10016 |

- C/K times (s after start): 0.673 C, 0.752 K, 0.752 C, 1.409 C, 1.409 K, 1.409 C, 2.049 C, 2.128 K, 2.128 C, 2.785 C, 2.785 K, 2.785 C, 3.441 C, 3.441 K, 3.441 C, 5.2 C, 5.2 K, 5.2 C, 5.84 C, 5.84 K, 5.84 C, 6.496 C, 6.576 K, 6.576 C, 7.968 C, 8.048 K, 8.048 C, 8.896 C, 8.976 K, 8.976 C, 10.464 C, 10.544 K, 10.544 C
