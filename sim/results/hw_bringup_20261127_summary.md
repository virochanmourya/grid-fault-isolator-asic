# Two-board radio bring-up, 27 Nov 2026: FSK rerun after the canary / TX-path fix

Bitstreams: fpga/build/bringup/{A,B}/basys3_radio_bringup_{A,B}.bit built from commit cf2e2a6 (canary fix, FSK TX
Standby confirm). Boards, switches and placement as on 26 Nov (hw_bringup_20261126_summary.md), with SW11 = 0
(normal controller, canary active). Supply voltages NOT MEASURED (no meter). SF7 results of 26 Nov stand unchanged.

| Stage | Result | Label |
|---|---|---|
| 4d FSK, register dump | Same FSK configuration on both boards; RegOpMode 0x0C (receive wait state, see docs/HW_FINDINGS.md 1); only live registers differ (0x11, 0x1D, 0x1E) | HW-MEASURED |
| 4d FSK, live RSSI | idle A -101.5 / B -97.5 dBm; other board continuous TX: A -41.8 / B -42.2 dBm (+59.8 / +55.2 dB); 822 / 812 frames, 0 TX errors | HW-MEASURED |
| 4d FSK, 200 frames A->B | PASS: 200/200 PacketSent, OpMode 0x0B 200/200; TX cmd->DIO0 4.288 ms (4.288-4.289); PER 0.0 % (0 bad payload); pkt RSSI -38.3 dBm (-37.0..-39.0) | HW-MEASURED |
| 4d FSK, 200 frames B->A | PASS: 200/200 PacketSent; TX cmd->DIO0 4.288 ms (4.285-4.289); PER 0.0 %; pkt RSSI -38.4 dBm (-37.5..-40.0) | HW-MEASURED |
| 4d canary | 0 re-inits on either board over the whole 4d run (26 Nov: 30 / 24 within 0.3 s, then about 50/s) | HW-MEASURED |
| 4e SF7 <-> FSK switch | PASS: SF7->FSK 850 us (9 switches per board, the first command was a no-op since the board was already in FSK, logged as 0), FSK->SF7 835-836 us (10 per board); RTL-SIM 0.849 / 0.835 ms | HW-MEASURED |

Raw reports: hw_bringup_20261127_0134.md (4d FSK and 4e), hw_turnaround_20261127_0135.md (echo test, normal mode).
The "RX err 2 / 3" in the status lines is the LoRa CRC/header error counter; it was already non-zero before the FSK
run started (SF7 idle) and did not change during it.

## FSK TX -> RX turnaround, normal mode (hw_turnaround_20261127_0135.md)

- d = 0 (echo TX requested at the echo board's rx_done) now works: 200/200 echoes in both directions (26 Nov,
  before the TX-path fix: 0/200, every echo TX without PacketSent). The echo preamble then starts about 449 us after
  the pinger's PacketSent (calc), and the pinger receives it.
- A pings / B echoes: 200/200 at every d = 0, 250, 500, 750, 1000, 1500, 2000, 3000 us.
- B pings / A echoes: 200/200 at d = 0 ... 1500 us; d = 2000: 195/200, d = 3000: 198/200. The missing frames are
  pings that A did not receive (pings received by A = 195 / 198), each one at an A canary re-init (7 K lines,
  cnt_rearm 7, cnt_canary 7). Not a turnaround failure; see "Canary false trigger" below.
- Echo PacketSent -> echo rx_done grew by 7 us against 26 Nov (e.g. d = 1000: 5535 -> 5542 us), the two read-backs
  of the Standby confirm, as in RTL-SIM (+7 us).

## FSK TX Standby confirm: re-writes per TX type (tools/meas_txsb.py, both boards freshly programmed)

| TX type | frames | Standby re-writes (cnt_txsb) |
|---|---|---|
| test frames from the RX wait state (A, B silent) | 200 | 0 |
| echo replies at d = 1000 us (B, from RX after a received frame) | 200 | 0 |
| pings while echoes come back (A) | 200 | 0 |
| continuous TX, back-to-back (A) | 306 | 255 (counter saturated) |

So on the protocol path (every frame starts from RX) the Standby confirm passes at the first read; only TX -> TX
back-to-back needs re-writes. The counter reading 255 in the earlier status lines comes from the 4d continuous-TX
step. HW-MEASURED.

## Canary false trigger on board A under periodic traffic (open, not fixed)

tools/meas_canary_echo.py, freshly programmed boards, normal mode:

| run | pings received by echo board / 200 | echo board (rearm, canary) before -> after |
|---|---|---|
| B pings, A echoes, d = 1500 | 200 | (0, 0) -> (0, 0) |
| B pings, A echoes, d = 2000 | 200 | (0, 0) -> (0, 0) |
| B pings, A echoes, d = 3000 | 199 | (0, 0) -> (1, 1), K line 0.74 s after the start |
| A pings, B echoes, d = 1500 / 2000 / 3000 | 200 / 200 / 200 | B (0, 0) -> (0, 0) |

The 0135 run (5 K lines at d = 2000, 2 at d = 3000) gave K lines 0.67-0.68 s apart, i.e. 32-34 traffic periods of
20 ms. Every RX re-send was followed by a re-init at the next check (rearm = canary), so re-sending RX did not clear
the condition. Seen only on A as the echo board with d >= 2000 us; never on B, never without periodic traffic, never
during 4d.

Likely cause (inference, not yet confirmed by a log of the failing check): the canary runs only when the controller
is idle, so with 20 ms periodic traffic and d >= 2000 us the check deferred by the echo TX locks to the same point in
each traffic period; the reads of RegRssiValue are then not independent, and the "same value 32 checks in a row"
rule (N = 32, sized from independent reads, hw_rssi_jitter_20261126_2239.md) can fire. The K line logs only the
count, so the failing condition (RSSI stuck, RSSI out of range or OpMode) is not recorded. HW-MEASURED: the counts
and times above; the cause is not measured.
