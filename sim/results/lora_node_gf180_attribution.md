# lora_node GF180 synthesis: 6780 vs 8836 cells, and what the number includes (27 Nov 2026)

Yosys 0.62 (LibreLane 3.0.17 image), gf180mcu_fd_sc_mcu7t5v0 tt 25 C 5.0 V (open_pdks 54435919), synthesis only, same
script as sim/check_rtl.sh gf180 (synth; dfflibmap; abc; opt_clean; stat -liberty). "21 Nov" = commit 69d0a42 RTL,
"final" = tag paper-build-20261127 RTL (identical rtl/ at main). All numbers are synthesis results (no place and route).

## 1. Per module, hierarchical synthesis (the method of the 6780 and 8836 reports)

| Module | Cells 21 Nov | Cells final | Change | Area 21 Nov (um2) | Area final (um2) |
|---|---|---|---|---|---|
| sx127x_ctl (radio controller) | 2054 | 3970 | +1916 | 48 593 | 96 064 |
| prot_fsm | 2858 | 3003 | +145 | 66 032 | 68 723 |
| lora_frame_rx | 1075 | 1075 | 0 | 30 096 | 30 096 |
| lora_frame_tx | 244 | 244 | 0 | 4 426 | 4 426 |
| sx_spi | 196 | 196 | 0 | 4 897 | 4 897 |
| lora_node (glue) | 353 | 348 | -5 | 8 322 | 8 539 |
| **Total** | **6780** | **8836** | **+2056** | **162 366** | **212 746** |

Hierarchical synthesis keeps every port of sx127x_ctl, so logic that lora_node ties off or leaves unconnected is not
removed: the 8836 includes all bring-up and debug logic of the radio controller.

## 2. Flattened synthesis (lora_node as instantiated: bring-up inputs tied off, debug outputs unconnected)

| RTL | Cells | Area (um2) | Flip-flops |
|---|---|---|---|
| 21 Nov | 4515 | 110 522 | - |
| final | **5365** | **129 919** | 836 |

## 3. Bring-up-only logic and whether it survives

| Logic (added 26-27 Nov for the hardware bring-up) | Where | Gate in lora_node | Hierarchical | Flattened |
|---|---|---|---|---|
| Measurement mode: RX-entry record meas_rec (144 bits), RxTrigger A/B (meas_rxcfg), TX via Standby (meas_txsb) | sx127x_ctl | inputs tied to 0 | kept | record, A/B and Standby paths removed; about 28 flip-flops of the measurement poll sequencer (ms_t0, ms_opm, ms_irq) remain, because synthesis does not remove the unreachable states |
| Canary diagnostics cn_log / cn_val / cn_fail / cn_frec | sx127x_ctl | outputs unconnected | kept | outputs removed; the canary's own registers (cn_opm_q, cn_pa_q, cn_rssi_q, ...) stay: they are the production canary |
| Re-send and TX-Standby counters cnt_rearm, cnt_txsb; TX diagnostics tx_irq, tx_opm; cnt_tx_err; RegVersion register | sx127x_ctl | outputs unconnected | kept | removed (0 flip-flops) |
| Debug register read port (dbg_*) | sx127x_ctl | dbg_go tied to 0 | kept | removed |
| cnt_canary, cnt_rx_err | sx127x_ctl | lora_node outputs (status) | kept | kept (8 flip-flops each), production status |
| Turnaround echo tool, W/U/G switch logging, UART report lines | fpga/bringup/bu_harness | not in lora_node | - | - |

None of it is parameter-gated (no MEAS_EN-style parameter); a production configuration without the measurement
sequencer needs an RTL parameter (not done: no RTL changes in this step).

The remaining growth of the flattened core (+850 cells) is functional: FSK canary rules (RSSI liveness, activity
tracking, re-init deferral), FSK TX Standby/ModeReady confirmation, the TX-path fix, and the prot_fsm LOCKOUT rule and
per-profile offsets (prot_fsm +145 cells in hierarchical synthesis), plus the residual measurement sequencer above.

## 4. Recommendation

Cite the flattened number, since it is the node core as the demo instantiates it, and say what it includes:
"The node core (radio controller with its health check, frame filter and protection state machine) synthesises to
5365 GF180MCU cells, 0.130 mm², with the bring-up inputs tied off (Yosys, synthesis only)."
The hierarchical 8836 cells / 0.213 mm² stays in sim/results/lora_node_gf180_synth.txt as the upper bound with all
debug ports kept.
