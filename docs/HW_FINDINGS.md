# Hardware findings (two Basys 3 + Ra-02 bring-up)

Facts found on the real radios that the behavioural model (tb/sx127x_model.sv) did not show. Every number here is
HW-MEASURED and comes from the file named with it. Datasheet: Semtech SX1276/77/78/79, Rev. 4, March 2015.

## 1. FSK receive under RxTrigger = 110 (PreambleDetect): OpMode reads FSRx (0x0C), ModeReady = 0

- Setting: RegRxConfig = 0x0E (AgcAutoOn = 1, AfcAutoOn = 0, Restart bits 0, RxTrigger = 110), written only in the
  profile table before the RX command; RegSeqConfig1 = 0x00, sequencer never started.
- Observed (sim/results/hw_rx_entry_20261126_2147.md, 840 entries on two boards): after the FSK RX command
  (RegOpMode written 0x0D) the radio reads RegOpMode = 0x0C (FSRx) and RegIrqFlags1 = 0x18 (PllLock, Rssi);
  ModeReady and RxReady stay 0 until the first frame arrives (200 ms timeout, no traffic). PllLock is set 46 us after
  the command via Sleep or Standby and 7 us after PacketSent. After a frame RegOpMode reads 0x0D, IrqFlags1 0xDA.
- The radio receives in this state: 200/200 FSK frames each way, 0 bad (same file, measurement build).
- A/B (sim/results/hw_rxtrig_ab_20261126_2216.md): RxTrigger 000 or 001 instead of 110 gives RegOpMode 0x0D with
  ModeReady = RxReady 306 us after the RX command (366 us after PacketSent; 001 up to 766 us), every entry; with 110
  the wait state is reached every entry. Packet RSSI at the bench: -29.5/-29.9 dBm (110) vs -41.7..-42.0 dBm
  (000/001), same placement.
- RegRssiValue is live in the 0x0C state: about -101 dBm with the partner silent (single reads -111 to -95 dBm),
  -31 dBm while the partner sends LoRa SF6 on the same channel; the state stays 0x0C (no FSK preamble).
- Datasheet: RxReady is "Set in Rx mode, after RSSI, AGC and AFC" (RegIrqFlags1, p. 104) and with RxTrigger = 110
  the AGC is triggered by PreambleDetect (Table 24, p. 60), so RxReady = 0 before a preamble is documented.
  The datasheet does not document that RegOpMode reads FSRx and ModeReady stays 0 meanwhile (RegOpMode p. 93,
  ModeReady p. 104: "Rx: RSSI sampling starts").
- Model: the behavioural radio entered RX at once, so the RTL canary (RegOpMode must read RX) passed in RTL-SIM and
  reset the real radio every 10 ms in FSK (bring-up 4d FAIL, sim/results/hw_bringup_20261126_summary.md).
- Decision (26 Nov): keep RxTrigger 110 (AGC on the real signal, strongest for the nearest pole). The canary
  accepts 0x0C or 0x0D in FSK with an RSSI liveness check.

## 2. Canary rule (fix, 26 Nov)

- FSK: RegOpMode 0x0C or 0x0D counts as receiving; LoRa: 0x8D. Liveness (FSK): RegRssiValue is dead if it reads
  >= -20 dBm (raw < 40) or 0xFF, or the same value 32 checks in a row (320 ms at the 10 ms canary period).
- N = 32 from sim/results/hw_rssi_jitter_20261126_2239.md (500 single reads per case and board): repeat rate of
  consecutive reads 0.05-0.10 with the partner silent, 0.43 under a steady strong carrier (worst case). With 0.43
  and one check per 10 ms: 0.43^31 = 4e-12 per check, about one false trigger per 26 years per board (calculation,
  assumes independent reads).
- Action: register loss (RegPaConfig, or FSK RegBitrateMsb / LoRa RegModemConfig2 not as written) -> NRESET re-init
  at once; mode not receiving or RSSI dead -> RX command sent again, NRESET re-init only if the next check still
  fails, deferred while prot_fsm.busy (protection window, ACK expected, TDMA turn, frame in flight) is set.

## 3. FSK TX started right after a reception (TX-path fix, 26 Nov)

- sim/results/hw_turnaround_20261126_2302.md: an FSK TX requested < 250 us after rx_done (echo d = 0) never gave
  PacketSent (every attempt, both boards); from d = 250 us on, 200/200. The only RX-triggered TX in the protocol is
  the ACK (1 ms), but a trip-triggered frame can land within 250 us of a reception by chance.
- Fix: after the Standby command the controller reads RegOpMode and RegIrqFlags1 and re-writes Standby every 20 us
  until Standby with ModeReady is read (at most 2 ms) before loading the FIFO; re-writes are counted (cnt_txsb).
  The cause inside the radio is not identified (likely the automatic receiver restart after the FIFO is emptied,
  AutoRestartRxMode = 01, datasheet 4.2.7.2 p. 60, but not proven); the d = 0 echo test is the check.

## 4. FSK TX -> RX turnaround (sim/results/hw_turnaround_20261126_2302.md)

- 200/200 echoes at every d >= 250 us, both directions; TX -> Standby -> RX gives the same as TX -> RX (no Standby
  step added). The echo preamble started about 585 us after the pinger's PacketSent at d = 250 us (calculation from
  the measured PacketSent -> echo rx_done) and about 1335 us at the 1 ms ACK delay.
- RxReady (AGC done) came 265-585 us after the calculated preamble start, preamble 640 us (4 B), detector 2 B.
- Preamble 4 -> 5 B (27 Nov, branch prot-fsm-fix): the preamble lasts 800 us, so the lock margin over the latest
  RxReady measured above (585 us) grows from 55 us to 215 us (CALCULATED; not measured directly with the 5 B build,
  that needs SW11 = 1). 4d on the 5 B build: FSK 200/200 each way, TX command -> PacketSent 4.448 ms (16-byte
  TEST), RegPreambleLsb 0x05 (HW-MEASURED, hw_bringup_20261127_1332.md).
- Model: receiver deaf for 570 us after PacketSent (the earliest preamble start measured to be caught; a bound).

## 5. Canary false trigger under periodic traffic (sim/results/hw_canary_cause_20261127_0158.md)

- Under 20 ms pings with the echo at d >= 2000 us, the "identical RSSI" rule fires on the echo board (both boards).
  The check that falls due during the echo TX runs 16 us after PacketSent, and the next one 10 ms later lands
  inside the next ping. Both read the partner's level (-30.5 ... -32.5 dBm, steady on the bench), so the reads are
  not independent: the N = 32 sizing (item 2) assumed independent reads. HW-MEASURED: rule, OpMode 0x0D, RSSI
  values and check timing from the C lines. The equal value at the read 16 us after TX -> RX is inferred.

- Fix (27 Nov): any radio activity since the last check clears the identical-RSSI count: a frame received (FSK
  good frame or bad length; LoRa also with a CRC/header error), a TX finished, or an RX command other than the
  canary's own re-send. After a re-send for identical RSSI, the next check must read a different value or see
  activity, otherwise it fails again, so a frozen receiver still escalates to a re-init (unchanged). FSK frames with
  a bad CRC never reach the controller (no PayloadReady), so they cannot count. RTL-SIM: sx127x_ctl_tb T12 (steady
  RSSI 0x48 at every read: no action with traffic; with no traffic 1 re-send, then a re-init). The ac3d152
  controller fails T12a (1 re-init, a frame delayed to 8.3 ms).
