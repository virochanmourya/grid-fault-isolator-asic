# Verification status

Every result in the project, with its label and the file that holds the evidence. The headline numbers on the
[top-level README](../README.md) are taken from these files. How to re-run each check: [REPRODUCE.md](REPRODUCE.md).

Labels: **HW-MEASURED** (board counters / instruments), **HW-OBSERVED** (operator), **RTL-SIM** (xsim on RTL),
**GLS** (xsim on the signed-off netlist with SDF), **SIGN-OFF** (flow sign-off checks), **NOT RUN**.

Sections: [Hardware tests](#hardware-tests) · [Radio soak](#radio-soak) · [RTL simulation](#rtl-simulation) · [FPGA builds](#fpga-builds) · [Chip sign-off](#chip-sign-off) · [Gate-level simulation](#gate-level-simulation) · [eFuse ID bank](#efuse-id-bank) · [Silicon](#silicon) · [Limitations](#limitations)

### Reading the hardware logs

"Ra-02 on JB" / "jumpers on JB" in [`hw_bringup_20261126_summary.md`](../sim/results/hw_bringup_20261126_summary.md),
[`hw_soak_20261127_0342.md`](../sim/results/hw_soak_20261127_0342.md) and
[`hw_verify_20261130_summary.md`](../sim/results/hw_verify_20261130_summary.md) is bench shorthand. Board A's Ra-02 was
docked on the PCB (J_LORA_L1/R1, 3.3 V from the HW-122 module) throughout, and six Pmod JB leads went to the ESP32 dock
sockets, which the PCB tracks to the radio. JB carried no 3.3 V or GND lead: "3.3 V, GND" in the 03:42 checklist means
the radio's supply and ground on the PCB. Wiring: [WIRING.md, step 1](../hardware/wiring/WIRING.md#step-1-radio-links-to-the-basys-3-boards)
and the [Basys 3 → PCB map](../hardware/wiring/basys_pcb_map_light.png).

## Hardware tests

On the two Basys 3 boards with SX1278 radios; board A with the metering PCB.

| Item | Result | Label | Evidence |
|---|---|---|---|
| Radio bring-up: RegVersion 0x12, FSK 200/200 and SF7 200/200 frames each way | PASS | HW-MEASURED | `sim/results/hw_bringup_20261127_1332.md`, `hw_bringup_20261127_1333.md`, `hw_verify_20261130_summary.md` |
| Injected demo cases 1-4 (decision 36.000 / 76.000 ms, LOCKOUT 27.000 ms, ACK 34.586 / 64.790 ms), lamp per trial | PASS (20 + 10 trials per case) | HW-MEASURED / HW-OBSERVED | `sim/results/hw_demo_20261127_final.md`, `hw_demo_20261130_relay.md` |
| Rearm, reset and recovery | PASS | HW-MEASURED | `sim/results/hw_verify_20261130_summary.md`, `hw_recovery_20261130_2330.md` |
| Sensed fault on 12 V AC: S0 healthy, S1 SOC 5/5, S2 IOC 5/5, S3 beyond B 2/2, S4 link loss 2/2 | PASS | HW-MEASURED / HW-OBSERVED | `sim/results/sensed_demo_hw_20261201.md` |
| CT-bypass theft T1 / T2 2/2 each, 1 ohm bolted short 5/5 | PASS | HW-MEASURED / HW-OBSERVED | `sim/results/hw_theft_bolted_20261201.md` |

## Radio soak

| Item | Result | Label | Evidence |
|---|---|---|---|
| 2 h soak, shipped bring-up bitstreams: FSK 0 / 28 200 lost each way, SF7 0.057 / 0.124 %, 0 radio re-inits | PASS | HW-MEASURED | `sim/results/hw_soak_20261127_1459.md` |

## RTL simulation

| Item | Result | Label | Evidence |
|---|---|---|---|
| Full FPGA regression `FULL=1 sim/run_all.sh`: 27/27 (7 xsim runs incl. demo_tb, sensed_tb G1-G3, 4 core-copy TBs, lint of 13 modules) | PASS (1 Dec 2026, same RTL) | RTL-SIM | `sim/results/sensed_demo_hw_20261201.md:146` |
| The same `FULL=1` regression run from this repository: 27/27, 85 min; every result file in `sim/results/` rewritten byte-identically; lint of the chip modules `chip_uart_fmt`, `efuse_ctrl`, `lora_pole_core` clean | PASS (5 Dec 2026) | RTL-SIM | release check while assembling this repository (no separate log) |
| Chip core at 20 MHz: chip_tb G1-G4, chip_gls_tb on the RTL pad-ring top (default / BOOT / IOCW / IOC / SOC / FUSE), efuse_ctrl_tb, prot_fsm_tb | PASS | RTL-SIM | `sim/results/chip_tb_G*.txt`, `chip_gls_tb_rtl*.txt`, `efuse_ctrl_tb.txt`, `prot_fsm_tb_20MHz.txt` |
| Metering core T01-T20 at 20 MHz | 45/45 PASS | RTL-SIM | `sim/results/mc_top_T01-T20_20MHz.txt` |

## FPGA builds

| Item | Result | Label | Evidence |
|---|---|---|---|
| Rebuild of the 4 bitstreams from this repository (`fpga/build/`): WNS / WHS and LUTs as in the bitstream table of [REPRODUCE.md](REPRODUCE.md), 0 critical warnings; the files differ from the tested ones only in the header build date / time (configuration data after the sync word byte-identical, same SW_CRC) | PASS (5 Dec 2026) | Vivado 2026.1 | release check while assembling this repository (no separate log) |

## Chip sign-off

| Item | Result | Label | Evidence |
|---|---|---|---|
| **Chip sign-off, run full16 (with the eFuse bank)**: setup / hold met in all 9 corners (worst +5.181 ns max_ss / +0.149 ns min_ff; `metrics.json` lines 70-71), Magic DRC 0, illegal overlap 0, LVS unique (vpp_PAD port, DVDD5 its own net), KLayout XOR 0, antenna 0, route DRC 0, IR drop 0.20 / 0.33 mV (VDD / VSS); 34 875 standard cells, 27.85 mW (nom_tt, default activity) | CLEAN | SIGN-OFF | `asic/gf180_chip/signoff/full16/reports/`, `sim/results/gf180_chip_stages.md` ("eFuse VPP section") |
| Chip residuals, full16: 9 max-slew pins (7 pad PAD pins vs 1.0 ns, 1 core net +2.1 % at max_ss), 75 max-fanout warnings (clock buffers, input pads) | ACCEPTED (waiver) | SIGN-OFF | stages log (Stage 6, "eFuse VPP section") |
| KLayout full DRC with the PDK deck, full16: main = 464 CUP.3 (PDK pad cells) + 348 OFFGRID (PDK efuse cell), both waived; density 0; antenna 0 | CLEAN except the waived PDK cells | SIGN-OFF | `asic/gf180_chip/signoff/full16/reports/klayout_drc/`, stages log |
| Earlier chip, run full12 (no fuse bank): setup / hold 9 corners (+5.136 / +0.127 ns), Magic DRC 0, LVS 0, antenna 0, PDN 0, XOR 0, IR 0.30 mV; KLayout only CUP.3 (377, pad cells); GLS BOOT / IOCW max_ss + min_ff 4/4 PASS, 0 timing-check violations | CLEAN | SIGN-OFF / GLS | `asic/gf180_chip/signoff/full12/`, `sim/results/chip_gls_tb_gls_full12_*.txt`, stages log Stages 6-7 |

## Gate-level simulation

The signed-off netlist simulated with its SDF timing.

| Item | Result | Label | Evidence |
|---|---|---|---|
| Gate-level sim of full16, one chip, CASE=FUSE (program through the UART, verify, fused ID after reset), SDF max_ss | 6/6 PASS, 0 timing-check violations | GLS | `sim/results/chip_gls_tb_gls_full16_max_fuse.txt` |
| Gate-level sim of full16, two chips (`tb/chip_tb.sv` group 4: poles 0x57 / 0x58, fault beyond B, B's BLOCK sent over the air model and received by A during its window; fuse bank idle, VPP 0, IDs from the straps), SDF max_ss and min_ff on both chips | 2/2 PASS, 0 timing-check violations; every line as RTL-SIM except A's BLOCK-received time stamp +1 us (26397 vs 26396 us) | GLS | `sim/results/chip_tb_G4_gls_full16_{max,min}.txt`, `chip_tb_G4.txt` (RTL-SIM), stages log "Two-chip gate-level simulation" |

## eFuse ID bank

| Item | Result | Label | Evidence |
|---|---|---|---|
| eFuse bank, SPICE: read 270/270 corners, program 45/45 (20.65-23.76 mA at VPP 5.0 V), post-layout read 9/9; with the extracted VPP bus: VPP 5.0 V 131/135 cases >= 20 mA (all with VDD >= 3.3 V), 5.15 V 135/135 | PASS (read-current target 0.5 mA +/-20 % not met: 0.33-0.73 mA, ratiometric read) | SPICE | `asic/efuse/README.md`, `sim/results/efuse_bank24_*.txt` |
| eFuse bank layout: Magic DRC 0, netgen LVS unique (107 devices, 94 nets), KLayout OFFGRID only (PDK efuse cell), antenna 0 | CLEAN (waiver) | SIGN-OFF | `sim/results/efuse_bank24_layout.txt`, `asic/efuse/build13/lvs.report` |
| eFuse programming (the fuse blow) | needs silicon | NOT RUN | `asic/efuse/DESIGN.md` (ASSUMED program pulse) |

## Silicon

| Item | Result | Label | Evidence |
|---|---|---|---|
| Chip silicon | not fabricated | NOT RUN | - |

## Limitations

Limitations recorded in the result files: the metering data does not leave the chip (telemetry UART not bonded);
the demo switches are tied off in the chip; antennas were about 60 cm apart (no
range claim).

On the bench only board A has sensors (PCB, CTs, Teensy), so A's fault-detect signal is wired to board B to
stand in for B's own CTs; every protection message (BLOCK, LOCKOUT, ACK) between the poles goes over the radio.
Because both boards see the fault at the same instant, the detection skew is not that of a real line.
