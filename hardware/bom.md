# Bill of materials

The PCB parts come from the board's logical netlist (OrCAD Capture, exported 4 Nov 2026: 61 parts), the same source
as [docs/BOARD_A_PINMAP.md](../docs/BOARD_A_PINMAP.md). Where the board as built differs from the netlist, the
**Notes** column says so and cites the source. Anything not confirmed by a file is marked **to confirm**.

"Docked" means the part plugs into a socket on the PCB; "soldered" means it is soldered to the board.

## On the PCB

| Reference | Part / value | Footprint | Qty | Docked / soldered | Notes |
|---|---|---|---|---|---|
| R_VDIV1 | 150 kΩ fitted (netlist: 180 kΩ) | axial (AXRC05) | 1 | soldered | voltage divider top; 150k fitted, calibration measured on the board ([BOARD_A_PINMAP.md lines 131-143](../docs/BOARD_A_PINMAP.md)) |
| R_VDIV2, R_LDIV2, R_NDIV2, R_LCS1, R_GPD1 | 10 kΩ | axial (AXRC05) | 5 | soldered | R_GPD1 = MOSFET gate pull-down: **to confirm** (netlist 10 kΩ; an earlier report gives 1 kΩ, [BOARD_A_PINMAP.md line 203](../docs/BOARD_A_PINMAP.md)); R_LCS1 serves the empty LoRa sockets |
| R_LDIV1, R_NDIV1 | 22 kΩ | axial (AXRC05) | 2 | soldered | CT signal dividers (with the 10 kΩ to VBIAS) |
| R_BIAS3, R_BIAS4, R_VFILT1, R_LFILT1, R_NFILT1 | 1 kΩ | axial (AXRC05) | 5 | soldered | VBIAS divider (1.65 V) and the anti-alias filters |
| R_G1, R_JA11, R_JA13, R_JA16, R_JA17, R_JA18 | 100 Ω | axial (AXRC05) | 6 | soldered | series resistors on the Pmod JA lines and the MOSFET gate |
| R_LORA_RX1 | 220 Ω | axial (AXRC05) | 0 | not fitted | marked not fitted on the [parts placement drawing](pcb/parts_placement.png) |
| C1, C6 | 100 µF electrolytic | radial (CAP196) | 2 | soldered | 5 V rails |
| C_BIAS4 | 470 µF fitted (netlist: 10 µF) | radial (CAP196) | 1 | soldered | VBIAS decoupling; 470 µF fixes a false CT current from VBIAS ripple ([teensy_frontend.ino line 77](../firmware/teensy/teensy_frontend/teensy_frontend.ino), [parts placement](pcb/parts_placement.png)) |
| C_ESP1 | 10 µF | radial (CAP196) | 1 | soldered | ESP32 dock supply (dock unused in the final design) |
| C_LORA1 | 10 µF | radial (CAP196) | 0 | not fitted | marked not fitted on the [parts placement drawing](pcb/parts_placement.png) |
| C_BIAS3, C_REL_DEC3 | 100 nF | (CAP196) | 2 | soldered | VBIAS and relay-rail decoupling |
| C_VFILT1 | 22 nF | (CAP196) | 1 | soldered | voltage-channel filter: **to confirm** (netlist 22 nF; an earlier report gives 20 nF, [BOARD_A_PINMAP.md line 203](../docs/BOARD_A_PINMAP.md)) |
| C_LFILT1, C_NFILT1 | 33 nF | (CAP196) | 2 | soldered | current-channel filters |
| D2, D4, D_TNSY2, D_FLY1, D_CIA1, D_CIA2, D_CIB1, D_CIB2, D_CV1, D_CV2 | 1N5819 Schottky | DO-204AL (axial) | 10 | soldered | supply OR-ing / blocking (D2, D4, D_TNSY2), relay flyback (D_FLY1), ADC input clamps |
| D3 | 1N5819, or a wire link | DO-204AL | 1 | soldered | **to confirm**: the placement drawing shows a wire link; the fitted part is not recorded ([BOARD_A_PINMAP.md line 201](../docs/BOARD_A_PINMAP.md)) |
| Q1 | IRLZ44N N-channel MOSFET | TO-220 (TO254P1054X469X1930-3) | 1 | soldered | relay coil driver, gate from Pmod JA8 |
| K1 | relay, 5 V DC coil: LeOne SC5SDC (**to confirm**) | SRD-05VDC-SL-C (5 pins) | 1 | soldered | the fitted SC5SDC sits in the SRD-05VDC-SL-C footprint ([BOARD_A_PINMAP.md lines 110-111](../docs/BOARD_A_PINMAP.md)); NC contact not routed |
| F2 | 5×20 mm fuse holder (**to confirm**: Selittel BLX-A or Keystone 4628) with a T2.5 A fuse | FUSE_4628 | 1 | soldered | line fuse; T2.5 A from [DEMO_CHECKLIST.md lines 82-84](../docs/DEMO_CHECKLIST.md) |
| J_AC_IN1, J_LOAD1 | 2-pin screw terminal, 5.08 mm, 10 A (TE 282837-2) | TE_282837-2 | 2 | soldered | 12 V AC in, load out |
| SCT013_L1, SCT013_N1 | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 2 | soldered | the CT leads go straight into these |
| J_EXT_DC1 | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 1 | soldered | 5 V adapter input |
| J_TNSY_L2, J_TNSY_R2 | 14-pin female header | 2.54 mm, 1×14 | 2 | soldered | Teensy 4.0 dock |
| HW_122_L1, HW_122_R1 | 2-pin header for an HW-122 AMS1117-3.3 module (**to confirm**) | 2.54 mm, 1×2 | 2 | soldered | 3.3 V for the PCB's LoRa sockets (+3V3_RF) |
| J_LORA_L1, J_LORA_R1 | 8-pin female header | 2.54 mm, 1×8 | 2 | soldered | LoRa sockets; empty in the final design (the radio is on the Basys) |
| J_ESP_J2, J_ESP_J3 | 15-pin female header | 2.54 mm, 1×15 | 2 | soldered | ESP32 dock; unused in the final design |
| J_PMOD_TOP1, J_PMOD_BOT1 | 6-pin male header | 2.54 mm, 1×6 | 2 | soldered | plug into board A's Pmod JA (JA1-6, JA7-12) |
| J_ADC_IN1 | 6-pin header | 2.54 mm, 1×6 | 1 | soldered | probe header on SIG_V / SIG_IA / SIG_IB |
| JP_NGND1 | 2-pin header + jumper | 2.54 mm, 1×2 | 1 | soldered | ties N to GND |

## Modules and off-board parts

| Item | Part | Qty | Docked / soldered | Notes |
|---|---|---|---|---|
| Sampling front end | Teensy 4.0 | 1 | docked (J_TNSY_L2 / R2) | ADC pins 14-16, TX1 to Pmod JA3 ([WIRING.md](wiring/WIRING.md)) |
| 3.3 V module | HW-122 AMS1117-3.3 (**to confirm**) | 1 | docked (HW_122_L1 / R1) | |
| FPGA boards | Digilent Basys 3 (Artix-7) | 2 | – | board A (with the PCB) and board B |
| Radios | Ra-02 (Semtech SX1278), 433 MHz | 2 | jumper-wired | one per Basys, on Pmod JB (A) / JA (B) |
| Current sensors | SCT-013-030 (YHDC), split core | 2 | screw terminals | line and neutral, load wire 3 turns through each |
| 5 V supply | 5 V DC adapter | 1 | screw terminal | the PCB's only supply |
| Load board | 230 V → 12 V AC 5 A transformer, 10 / 5 / 3.3 / 1 Ω power resistors, switches, 12 V lamp | 1 set | – | [load_board/LOAD_BOARD.md](load_board/LOAD_BOARD.md) |
