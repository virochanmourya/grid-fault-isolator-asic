# Component list (as built)

Every part of board A's metering PCB, with the value actually fitted. The references and the footprints come from the
board's netlist (OrCAD Capture, 4 Nov 2026: 61 parts). Every pad and its net are listed in
[`docs/assets/src/data/pcb_pins.csv`](../docs/assets/src/data/pcb_pins.csv). Where the board as built differs from the
netlist, the **Value** column gives the fitted value (marked *as built*); the netlist value and the source are in
[README.md, "As built"](README.md#as-built).

Where each part goes: the [assembly and wiring drawing](wiring/WIRING.md) (parts side, with a 1:1 printable PDF).

**Status:** *fitted* = soldered to the board; *docked* = a module plugged into sockets on the board; *empty* = the
header or socket is fitted but nothing is plugged in; *not fitted* = the holes stay empty.

## On the PCB

| Reference | Value (as built) | Part | Footprint | Qty | Status | Notes |
|---|---|---|---|---|---|---|
| R_VDIV1 | **150 kΩ** (as built) | resistor, axial | AXRC05 | 1 | fitted | voltage divider top, L_FUSED to N_VDIV; the voltage gain is calibrated on the board |
| R_VDIV2, R_LDIV2, R_NDIV2 | 10 kΩ | resistor, axial | AXRC05 | 3 | fitted | divider bottoms, to VBIAS |
| R_LCS1 | 10 kΩ | resistor, axial | AXRC05 | 1 | fitted | NSS pull-up of the docked Ra-02 (+3V3_RF); fit it before the LoRa sockets, it sits under them |
| R_GPD1 | **1 kΩ** (as built) | resistor, axial | AXRC05 | 1 | fitted | Q1 gate pull-down: keeps the relay off while JA8 is not driven |
| R_LDIV1, R_NDIV1 | 22 kΩ | resistor, axial | AXRC05 | 2 | fitted | CT signal dividers (with the 10 kΩ to VBIAS) |
| R_BIAS3, R_BIAS4 | 1 kΩ | resistor, axial | AXRC05 | 2 | fitted | VBIAS divider: 1.65 V from the Teensy's 3.3 V |
| R_VFILT1, R_LFILT1, R_NFILT1 | 1 kΩ | resistor, axial | AXRC05 | 3 | fitted | anti-alias filters of the three ADC channels |
| R_G1, R_JA13, R_JA16 | 100 Ω | resistor, axial | AXRC05 | 3 | fitted | Q1 gate; Pmod JA3 (Teensy TX1); Pmod JA8 (relay gate) |
| R_JA11, R_JA17, R_JA18 | 100 Ω | resistor, axial | AXRC05 | 3 | fitted | Pmod JA1, JA9, JA10: routed to the Teensy RX1 and the ESP32 dock's UART pins, unused (no lead on JA1, JA9, JA10) |
| R_LORA_RX1 | – | resistor, axial | AXRC05 | 0 | **not fitted** | |
| C1, C6 | 100 µF | electrolytic capacitor | CAP196 (radial) | 2 | fitted | +5V_IN (C1) and +5V_RELAY (C6); + = pin 1 (square pad). Checked on the board |
| C_BIAS4 | **470 µF**, ≥ 6.3 V (as built) | electrolytic capacitor | CAP196 (radial) | 1 | fitted | VBIAS decoupling; **+ to VBIAS** (pin 1, square pad). 470 µF removes a false CT current from VBIAS ripple |
| C_ESP1 | 10 µF | electrolytic capacitor | CAP196 (radial) | 1 | fitted | +5V_IN at the ESP32 dock (no ESP32 fitted); + = pin 1 (square pad). Checked on the board |
| C_LORA1 | – | electrolytic capacitor | CAP196 (radial) | 0 | **not fitted** | its pin 1 hole carries wire W2 |
| C_BIAS3, C_REL_DEC3 | 100 nF | ceramic capacitor (non-polar) | CAP196 | 2 | fitted | VBIAS and relay-rail decoupling. Checked on the board |
| C_VFILT1 | **20 nF** (as built) | capacitor | CAP196 | 1 | fitted | voltage-channel filter |
| C_LFILT1, C_NFILT1 | 33 nF | capacitor | CAP196 | 2 | fitted | current-channel filters |
| D2, D3, D4, D_TNSY2 | 1N5819 | Schottky diode | DO-204AL (axial) | 4 | fitted | 5 V path: adapter (D2, then D3 to +5V_IN), relay rail (D4), Teensy VIN (D_TNSY2). Band = cathode = pin 2 (round pad) |
| D_FLY1 | 1N5819 | Schottky diode | DO-204AL (axial) | 1 | fitted | relay coil flyback, cathode to +5V_RELAY |
| D_CIA1, D_CIA2, D_CIB1, D_CIB2, D_CV1, D_CV2 | 1N5819 | Schottky diode | DO-204AL (axial) | 6 | fitted | ADC input clamps to +3V3_TNSY and GND |
| Q1 | IRLZ44N | N-channel MOSFET | TO-220 (TO254P1054X469X1930-3) | 1 | fitted | relay coil driver; metal tab to the right, printed face towards K1 |
| K1 | leOne SC5-S-DC5V, 5 V DC coil (as built) | relay | 5-pin relay footprint | 1 | fitted | COM = L after the fuse, NO = L out; NC is not routed |
| F2 | T2.5 A time-lag fuse (5x20 mm) in a 6.3 A / 250 V-rated BLX-A holder (Selittel, as built) | fuse holder + fuse | FUSE_4628 (Keystone 4628) | 1 | fitted | line fuse. The BLX-A sits in the board's Keystone 4628 footprint (size mismatch with the BLX-A's own pattern) |
| J_AC_IN1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 1 | fitted | 12 V AC in: pin 1 L, pin 2 N |
| J_LOAD1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 1 | fitted | to the load board: pin 1 L out (K1 NO), pin 2 N |
| J_EXT_DC1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 1 | fitted | 5 V adapter: pin 1 +5 V, pin 2 GND |
| SCT013_L1, SCT013_N1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 2 | fitted | the CT leads go straight in (no 3.5 mm jack). SCT013_L1: white on pin 1 (CT_L_RAW), red on pin 2 (VBIAS); SCT013_N1: red on pin 1 (CT_N_RAW), white on pin 2 (VBIAS) |
| J_TNSY_L2, J_TNSY_R2 | – | 14-pin female header | 2.54 mm, 1×14 | 2 | fitted | Teensy 4.0 dock |
| HW_122_L1, HW_122_R1 | – | 2-pin header | 2.54 mm, 1×2 | 2 | fitted | dock of the HW-122 3.3 V module (L1 in, R1 out) |
| J_LORA_L1, J_LORA_R1 | – | 8-pin female header | 2.54 mm, 1×8 | 2 | fitted | LoRa sockets: the Ra-02 breakout is docked in them |
| J_ESP_J2, J_ESP_J3 | – | 15-pin female header | 2.54 mm, 1×15 | 2 | fitted, no ESP32 | ESP32 dock: board A's six radio leads from Pmod JB plug in here ([step 1](wiring/WIRING.md#step-1-radio-links-to-the-basys-3-boards)) |
| J_PMOD_TOP1, J_PMOD_BOT1 | – | 6-pin female header | 2.54 mm, 1×6 | 2 | fitted | to board A's Pmod JA by male jumper leads (TOP1 = JA1-6: JA3, JA5; BOT1 = JA7-12: JA8, JA11) |
| J_ADC_IN1 | – | 6-pin header | 2.54 mm, 1×6 | 1 | fitted | probe header: SIG_V (V sense), SIG_IA (I line), SIG_IB (I neutral), GND |
| JP_NGND1 | jumper ON | 2-pin header + black 2.54 mm shunt | 2.54 mm, 1×2 | 1 | fitted | ties N to GND: 12 V tests only, take it off for any mains test |
| W1 | – | insulated wire, copper side | – | 1 | fitted | not in the netlist: J_TNSY_R2 pin 3 (Teensy 3.3 V) to D_CIB1 pin 2 |
| W2 | – | insulated wire, copper side | – | 1 | fitted | not in the netlist: HW_122_R1 pin 1 to the empty C_LORA1 pin 1 hole |

## Modules and off-board parts

| Item | Part | Qty | Status | Notes |
|---|---|---|---|---|
| Sampling front end | Teensy 4.0 | 1 | docked (J_TNSY_L2 / J_TNSY_R2) | USB end towards the board's bottom edge; pin 14 (A0): V sense, pin 15 (A1): I line, pin 16 (A2): I neutral; TX1 to Pmod JA3 |
| 3.3 V module | HW-122 (AMS1117-3.3) | 1 | docked (HW_122_L1 / HW_122_R1) | fitted; feeds +3V3_RF: the docked Ra-02 |
| ESP32 dev board | – | 0 | not fitted | its dock carries board A's radio leads instead |
| FPGA boards | Digilent Basys 3 (Artix-7) | 2 | – | board A (with the PCB) and board B |
| Radios | Ra-02 (Semtech SX1278) on a breakout, 433 MHz, antenna on the IPEX connector | 2 | – | board A: docked in J_LORA_L1 / J_LORA_R1, leads from Pmod JB to the ESP32 dock; board B: wired to its Pmod JA ([WIRING.md, step 1](wiring/WIRING.md#step-1-radio-links-to-the-basys-3-boards)) |
| Current transformers | SCT-013-030 (YHDC), split core | 2 | screw terminals | line CT → SCT013_L1, neutral CT → SCT013_N1; load wire 3 turns through each; lead colours in the SCT013 row above |
| 5 V supply | 5 V DC adapter | 1 | screw terminal | J_EXT_DC1; the PCB's only supply |
| Load board | 230 V → 12 V AC 5 A transformer, 10 / 5 / 3.3 / 1 Ω power resistors, switches, 12 V lamp | 1 set | – | [load_board/LOAD_BOARD.md](load_board/LOAD_BOARD.md) |
| Jumper wires | Dupont, black housings (male at the PCB) | – | – | board A: 6 radio leads (Pmod JB → ESP32 dock) and 4 Pmod JA leads; board B: 8 to its radio ([step 1](wiring/WIRING.md#step-1-radio-links-to-the-basys-3-boards)); the Pmod JA leads ([step 3](wiring/WIRING.md#step-3-pcb-to-board-a-pmod-ja)), the fault-detect and ground wires ([step 2](wiring/WIRING.md#step-2-fault-detect-wire-and-common-ground)) |

The ZMPT101B voltage sensor is not used: the voltage is sensed with the resistive divider R_VDIV1 / R_VDIV2, and the
netlist has no footprint for it.
