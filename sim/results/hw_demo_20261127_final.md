# Two-board protection demo (2026-11-27 18:23), demo bitstreams of tag paper-build-20261127 (md5 2465113d A / aebbc12b B)

All numbers are HW-MEASURED with each board's own microsecond counter (fpga/demo, read over the USB-UART by tools/demo_one.py, which runs the trials of tools/demo.py one case at a time). Detection = rising edge of the shared fault strobe (wired, so the detection skew between the boards is a few ns, not the field skew). No load was connected: board A was not plugged into the load board (operator, 27 Nov), so "relay opened" means the relay command (protection state OPENING / LOCKED and the relay output), not a measured relay or lamp operation. Bench: antennas about 60 cm apart on one table, +2 dBm. Switches were read back from both boards before and after every case (board A's SW4 has an intermittent contact; it read 1 throughout all four cases).

## Case 1: fault beyond B (B end of line) (20 trials)

- tripping pole B: selective decisions 20/20, decision time mean 36.000 ms (min 36.000, max 36.000), W = 36 ms
- relay opened in a trial: A 0/20, B 20/20
- pole A blocked by B's BLOCK (decision with BLOCK seen): 20/20
- switches: A: SW9=1 SW10=0 SW8=0 SW12=0 | B: SW9=1 SW10=1 SW8=0 SW12=0
- status read back before: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00110001, radio_ok 1, profile 1, W 36000 us'}; after: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00110001, radio_ok 1, profile 1, W 36000 us'}

| trial | B decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 36.000 | 0 | 0 | - | - | - | - |
| 2 | 36.000 | 0 | 0 | - | - | - | - |
| 3 | 36.000 | 0 | 0 | - | - | - | - |
| 4 | 36.000 | 0 | 0 | - | - | - | - |
| 5 | 36.000 | 0 | 0 | - | - | - | - |
| 6 | 36.000 | 0 | 0 | - | - | - | - |
| 7 | 36.000 | 0 | 0 | - | - | - | - |
| 8 | 36.000 | 0 | 0 | - | - | - | - |
| 9 | 36.000 | 0 | 0 | - | - | - | - |
| 10 | 36.000 | 0 | 0 | - | - | - | - |
| 11 | 36.000 | 0 | 0 | - | - | - | - |
| 12 | 36.000 | 0 | 0 | - | - | - | - |
| 13 | 36.000 | 0 | 0 | - | - | - | - |
| 14 | 36.000 | 0 | 0 | - | - | - | - |
| 15 | 36.000 | 0 | 0 | - | - | - | - |
| 16 | 36.000 | 0 | 0 | - | - | - | - |
| 17 | 36.000 | 0 | 0 | - | - | - | - |
| 18 | 36.000 | 0 | 0 | - | - | - | - |
| 19 | 36.000 | 0 | 0 | - | - | - | - |
| 20 | 36.000 | 0 | 0 | - | - | - | - |

## Case 2: fault between A and B (20 trials)

- tripping pole A: selective decisions 20/20, decision time mean 36.000 ms (min 36.000, max 36.000), W = 36 ms
- relay opened in a trial: A 20/20, B 20/20
- LOCKOUT ACKed: 20/20, relay command -> ACK mean 34.586 ms (min 34.585, max 34.589), attempts [1], ACK status [11] (11 = LKO_UNVERIFIED)
- relay command -> first LOCKOUT sent: mean 27.000 ms (min 27.000, max 27.000)
- switches: A: SW9=1 SW10=0 SW8=0 | B: SW9=0 SW10=1 SW8=0
- status read back before: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00100001, radio_ok 1, profile 1, W 36000 us'}; after: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00100001, radio_ok 1, profile 1, W 36000 us'}

| trial | A decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 2 | 36.000 | 0 | 0 | 27.000 | 34.589 | 1 | 11 |
| 3 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 4 | 36.000 | 0 | 0 | 27.000 | 34.588 | 1 | 11 |
| 5 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 6 | 36.000 | 0 | 0 | 27.000 | 34.587 | 1 | 11 |
| 7 | 36.000 | 0 | 0 | 27.000 | 34.587 | 1 | 11 |
| 8 | 36.000 | 0 | 0 | 27.000 | 34.587 | 1 | 11 |
| 9 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 10 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 11 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |
| 12 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 13 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 14 | 36.000 | 0 | 0 | 27.000 | 34.587 | 1 | 11 |
| 15 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 16 | 36.000 | 0 | 0 | 27.000 | 34.586 | 1 | 11 |
| 17 | 36.000 | 0 | 0 | 27.000 | 34.587 | 1 | 11 |
| 18 | 36.000 | 0 | 0 | 27.000 | 34.587 | 1 | 11 |
| 19 | 36.000 | 0 | 0 | 27.000 | 34.587 | 1 | 11 |
| 20 | 36.000 | 0 | 0 | 27.000 | 34.585 | 1 | 11 |

## Case 3: fault between A and B, B drops every other frame (20 trials)

- tripping pole A: selective decisions 20/20, decision time mean 36.000 ms (min 36.000, max 36.000), W = 36 ms
- relay opened in a trial: A 20/20, B 20/20
- LOCKOUT ACKed: 20/20, relay command -> ACK mean 64.790 ms (min 64.787, max 64.793), attempts [2], ACK status [1] (11 = LKO_UNVERIFIED)
- relay command -> first LOCKOUT sent: mean 27.000 ms (min 27.000, max 27.000)
- switches: as case 2, B: SW8=1
- status read back before: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00101001, radio_ok 1, profile 1, W 36000 us'}; after: {'A': 'pole 1, SW12..SW5 00010000, radio_ok 1, profile 1, W 36000 us', 'B': 'pole 2, SW12..SW5 00101001, radio_ok 1, profile 1, W 36000 us'}

| trial | A decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 36.000 | 0 | 0 | 27.000 | 64.792 | 2 | 1 |
| 2 | 36.000 | 0 | 0 | 27.000 | 64.788 | 2 | 1 |
| 3 | 36.000 | 0 | 0 | 27.000 | 64.789 | 2 | 1 |
| 4 | 36.000 | 0 | 0 | 27.000 | 64.791 | 2 | 1 |
| 5 | 36.000 | 0 | 0 | 27.000 | 64.790 | 2 | 1 |
| 6 | 36.000 | 0 | 0 | 27.000 | 64.789 | 2 | 1 |
| 7 | 36.000 | 0 | 0 | 27.000 | 64.788 | 2 | 1 |
| 8 | 36.000 | 0 | 0 | 27.000 | 64.791 | 2 | 1 |
| 9 | 36.000 | 0 | 0 | 27.000 | 64.787 | 2 | 1 |
| 10 | 36.000 | 0 | 0 | 27.000 | 64.791 | 2 | 1 |
| 11 | 36.000 | 0 | 0 | 27.000 | 64.791 | 2 | 1 |
| 12 | 36.000 | 0 | 0 | 27.000 | 64.793 | 2 | 1 |
| 13 | 36.000 | 0 | 0 | 27.000 | 64.788 | 2 | 1 |
| 14 | 36.000 | 0 | 0 | 27.000 | 64.789 | 2 | 1 |
| 15 | 36.000 | 0 | 0 | 27.000 | 64.792 | 2 | 1 |
| 16 | 36.000 | 0 | 0 | 27.000 | 64.789 | 2 | 1 |
| 17 | 36.000 | 0 | 0 | 27.000 | 64.790 | 2 | 1 |
| 18 | 36.000 | 0 | 0 | 27.000 | 64.792 | 2 | 1 |
| 19 | 36.000 | 0 | 0 | 27.000 | 64.789 | 2 | 1 |
| 20 | 36.000 | 0 | 0 | 27.000 | 64.792 | 2 | 1 |

## Case 4: fault beyond B, SF6 window / SF7 messages (20 trials)

- tripping pole B: selective decisions 20/20, decision time mean 76.000 ms (min 76.000, max 76.000), W = 76 ms
- relay opened in a trial: A 0/20, B 20/20
- pole A blocked by B's BLOCK (decision with BLOCK seen): 20/20
- switches: as case 1, SW12=1 on both, then BTND on both
- status read back before: {'A': 'pole 1, SW12..SW5 10010000, radio_ok 1, profile 0, W 76000 us', 'B': 'pole 2, SW12..SW5 10110001, radio_ok 1, profile 0, W 76000 us'}; after: {'A': 'pole 1, SW12..SW5 10010000, radio_ok 1, profile 0, W 76000 us', 'B': 'pole 2, SW12..SW5 10110001, radio_ok 1, profile 0, W 76000 us'}

| trial | B decision (ms) | cause | BLOCK seen | relay cmd -> LOCKOUT sent (ms) | relay cmd -> ACK (ms) | attempts | ACK status |
|---|---|---|---|---|---|---|---|
| 1 | 76.000 | 0 | 0 | - | - | - | - |
| 2 | 76.000 | 0 | 0 | - | - | - | - |
| 3 | 76.000 | 0 | 0 | - | - | - | - |
| 4 | 76.000 | 0 | 0 | - | - | - | - |
| 5 | 76.000 | 0 | 0 | - | - | - | - |
| 6 | 76.000 | 0 | 0 | - | - | - | - |
| 7 | 76.000 | 0 | 0 | - | - | - | - |
| 8 | 76.000 | 0 | 0 | - | - | - | - |
| 9 | 76.000 | 0 | 0 | - | - | - | - |
| 10 | 76.000 | 0 | 0 | - | - | - | - |
| 11 | 76.000 | 0 | 0 | - | - | - | - |
| 12 | 76.000 | 0 | 0 | - | - | - | - |
| 13 | 76.000 | 0 | 0 | - | - | - | - |
| 14 | 76.000 | 0 | 0 | - | - | - | - |
| 15 | 76.000 | 0 | 0 | - | - | - | - |
| 16 | 76.000 | 0 | 0 | - | - | - | - |
| 17 | 76.000 | 0 | 0 | - | - | - | - |
| 18 | 76.000 | 0 | 0 | - | - | - | - |
| 19 | 76.000 | 0 | 0 | - | - | - | - |
| 20 | 76.000 | 0 | 0 | - | - | - | - |

## Comparison with RTL-SIM (added after the run)

| Case | Quantity | HW-MEASURED (20 trials) | RTL-SIM | Difference |
|---|---|---|---|---|
| 1 fault beyond B | B decision | 36.000 ms, 20/20 selective; A blocked 20/20; A relay command closed 20/20 | 36 ms (demo_tb D1, W) | 0 % |
| 2 fault between A and B | A decision | 36.000 ms, 20/20 | 36 ms | 0 % |
| 2 | relay command -> LOCKOUT sent | 27.000 ms | 27 ms (t_open 15 ms + turn 1 x 12 ms, RTL parameters) | 0 % |
| 2 | relay command -> ACK | 34.586 ms mean (34.585-34.589), 1 attempt, status 11 (LKO_UNVERIFIED) | 34.436 ms (demo_tb D2) | +0.150 ms (+0.4 %) |
| 3 case 2 + B LOSS | relay command -> ACK | 64.790 ms mean (64.787-64.793), 2 attempts, status 1 (OK_DUP) | 64.650 ms, 2 attempts, status 11 (node_line_tb N2 "first LOCKOUT lost") | +0.140 ms (+0.2 %) |
| 4 SF6 window, SF7 messages | B decision | 76.000 ms, 20/20; A blocked 20/20 | 75.999 ms (node_line_tb N2 SF6/SF7 fallback) | 0 % |

All differences are below 10 %. The ACK times are 0.14-0.15 ms longer on hardware than in RTL-SIM (two frames:
LOCKOUT and ACK); not investigated further.

Case 3 ACK status: the demo LOSS switch (lora_node loss_alt) drops every other frame AFTER the receive filter
(lora_frame_rx), whose duplicate table has already recorded the first LOCKOUT's SEQ. A's retry therefore reaches B
as a duplicate: B goes LOCKED, ACKs OK_DUP, and logs no "LOCKOUT received" event (0 l lines in case 3 against 20 in
case 2; raw logs hw_logs/demo_hw_demo_20261127_final_case*_B.log). In RTL-SIM the first LOCKOUT is lost on air
(sx127x_model drop_next), so the retry is new and is ACKed LKO_UNVERIFIED. This is a property of the demo's loss
injection point, not of a loss on air; decision time, attempts and the ACK time match RTL-SIM.
