# Component list (as built)

Every part of board A's metering PCB, with the value actually fitted. The references and the footprints come from the
board's netlist (OrCAD Capture, 4 Nov 2026: 61 parts). Every pad and its net are listed in
[`docs/assets/src/data/pcb_pins.csv`](../docs/assets/src/data/pcb_pins.csv). Where the board as built differs from the
netlist, the **Value** column gives the fitted value (marked *as built*); the netlist value and the source are in
[README.md, "As built"](README.md#as-built). Anything no file confirms is marked **to confirm**.

Where each part goes: the [assembly and wiring drawing](wiring/WIRING.md) (parts side, with a 1:1 printable PDF).

**Status:** *fitted* = soldered to the board; *docked* = a module plugged into sockets on the board; *empty* = the
header or socket is fitted but nothing is plugged in; *not fitted* = the holes stay empty.

## On the PCB

| Reference | Value (as built) | Part | Footprint | Qty | Status | Notes |
|---|---|---|---|---|---|---|
| R_VDIV1 | **150 kΩ** (as built) | resistor, axial | AXRC05 | 1 | fitted | voltage divider top, L_FUSED to N_VDIV; the voltage gain is calibrated on the board |
| R_VDIV2, R_LDIV2, R_NDIV2 | 10 kΩ | resistor, axial | AXRC05 | 3 | fitted | divider bottoms, to VBIAS |
| R_LCS1 | 10 kΩ | resistor, axial | AXRC05 | 1 | fitted | NSS pull-up for the (empty) LoRa sockets; fit it before the sockets, it sits under them |
| R_GPD1 | **1 kΩ** (as built) | resistor, axial | AXRC05 | 1 | fitted | Q1 gate pull-down: keeps the relay off while JA8 is not driven |
| R_LDIV1, R_NDIV1 | 22 kΩ | resistor, axial | AXRC05 | 2 | fitted | CT signal dividers (with the 10 kΩ to VBIAS) |
| R_BIAS3, R_BIAS4 | 1 kΩ | resistor, axial | AXRC05 | 2 | fitted | VBIAS divider: 1.65 V from the Teensy's 3.3 V |
| R_VFILT1, R_LFILT1, R_NFILT1 | 1 kΩ | resistor, axial | AXRC05 | 3 | fitted | anti-alias filters of the three ADC channels |
| R_G1, R_JA13, R_JA16 | 100 Ω | resistor, axial | AXRC05 | 3 | fitted | Q1 gate; Pmod JA3 (Teensy TX1); Pmod JA8 (relay gate) |
| R_JA11, R_JA17, R_JA18 | 100 Ω | resistor, axial | AXRC05 | 3 | fitted | Pmod JA1, JA9, JA10: routed to the Teensy RX1 and the ESP32 dock, unused |
| R_LORA_RX1 | – | resistor, axial | AXRC05 | 0 | **not fitted** | |
| C1, C6 | 100 µF | electrolytic capacitor | CAP196 (radial) | 2 | fitted | +5V_IN and +5V_RELAY; + = pin 1 (square pad) |
| C_BIAS4 | **470 µF**, ≥ 6.3 V (as built) | electrolytic capacitor | CAP196 (radial) | 1 | fitted | VBIAS decoupling; **+ to VBIAS** (pin 1, square pad). 470 µF removes a false CT current from VBIAS ripple |
| C_ESP1 | 10 µF | electrolytic capacitor | CAP196 (radial) | 1 | fitted | ESP32 dock supply (dock unused); + = pin 1 |
| C_LORA1 | – | electrolytic capacitor | CAP196 (radial) | 0 | **not fitted** | its pin 1 hole carries wire W2 |
| C_BIAS3, C_REL_DEC3 | 100 nF | capacitor | CAP196 | 2 | fitted | VBIAS and relay-rail decoupling |
| C_VFILT1 | **20 nF** (as built) | capacitor | CAP196 | 1 | fitted | voltage-channel filter |
| C_LFILT1, C_NFILT1 | 33 nF | capacitor | CAP196 | 2 | fitted | current-channel filters |
| D2, D4, D_TNSY2 | 1N5819 | Schottky diode | DO-204AL (axial) | 3 | fitted | 5 V OR-ing: adapter (D2), relay rail (D4), Teensy VIN (D_TNSY2). Band = cathode = pin 2 |
| D_FLY1 | 1N5819 | Schottky diode | DO-204AL (axial) | 1 | fitted | relay coil flyback, cathode to +5V_RELAY |
| D_CIA1, D_CIA2, D_CIB1, D_CIB2, D_CV1, D_CV2 | 1N5819 | Schottky diode | DO-204AL (axial) | 6 | fitted | ADC input clamps to +3V3_TNSY and GND |
| D3 | wire link: **to confirm** | wire link | DO-204AL holes | 1 | fitted | +5V_PRI to +5V_IN. The 12 Nov 2026 placement drawing (PCB project files, not in this repository) shows a wire link; [BOARD_A_PINMAP.md lines 201-202](../docs/BOARD_A_PINMAP.md) calls the fitted part unknown |
| Q1 | IRLZ44N | N-channel MOSFET | TO-220 (TO254P1054X469X1930-3) | 1 | fitted | relay coil driver; metal tab to the right, printed face towards K1 |
| K1 | LeOne SC5SDC, 5 V DC coil (as built) | relay | 5-pin relay footprint | 1 | fitted | COM = L after the fuse, NO = L out; NC is not routed |
| F2 | 5×20 mm fuse holder (**to confirm**) with a T2.5 A fuse | fuse holder + fuse | FUSE_4628 | 1 | fitted | line fuse. Holder: the Datasheets folder holds the BLX-A; the footprint is Keystone 4628 |
| J_AC_IN1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 1 | fitted | 12 V AC in: pin 1 L, pin 2 N |
| J_LOAD1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 1 | fitted | to the load board: pin 1 L out (K1 NO), pin 2 N |
| J_EXT_DC1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 1 | fitted | 5 V adapter: pin 1 +5 V, pin 2 GND |
| SCT013_L1, SCT013_N1 | – | 2-pin screw terminal, 5.08 mm (TE 282837-2) | TE_282837-2 | 2 | fitted | the CT leads go straight in (no 3.5 mm jack): pin 1 tip, pin 2 sleeve (VBIAS) |
| J_TNSY_L2, J_TNSY_R2 | – | 14-pin female header | 2.54 mm, 1×14 | 2 | fitted | Teensy 4.0 dock |
| HW_122_L1, HW_122_R1 | – | 2-pin header | 2.54 mm, 1×2 | 2 | fitted | dock of the HW-122 3.3 V module (L1 in, R1 out) |
| J_LORA_L1, J_LORA_R1 | – | 8-pin female header | 2.54 mm, 1×8 | 2 | empty | LoRa sockets; the Ra-02 is wired to the Basys instead |
| J_ESP_J2, J_ESP_J3 | – | 15-pin female header | 2.54 mm, 1×15 | 2 | empty | ESP32 dock, unused in the final build |
| J_PMOD_TOP1, J_PMOD_BOT1 | – | 6-pin male header | 2.54 mm, 1×6 | 2 | fitted | wired pin by pin to board A's Pmod JA (TOP1 = JA1-6, BOT1 = JA7-12) |
| J_ADC_IN1 | – | 6-pin header | 2.54 mm, 1×6 | 1 | fitted | probe header: SIG_V, SIG_IA, SIG_IB, GND |
| JP_NGND1 | jumper ON | 2-pin header + jumper | 2.54 mm, 1×2 | 1 | fitted | ties N to GND: 12 V tests only, take it off for any mains test |
| W1 | – | insulated wire, copper side | – | 1 | fitted | not in the netlist: J_TNSY_R2 pin 3 (Teensy 3.3 V) to D_CIB1 pin 2 |
| W2 | – | insulated wire, copper side | – | 1 | fitted | not in the netlist: HW_122_R1 pin 1 to the empty C_LORA1 pin 1 hole |

## Modules and off-board parts

| Item | Part | Qty | Status | Notes |
|---|---|---|---|---|
| Sampling front end | Teensy 4.0 | 1 | docked (J_TNSY_L2 / J_TNSY_R2) | USB end towards the board's bottom edge; ADC pins 14-16, TX1 to Pmod JA3 |
| 3.3 V module | HW-122 (AMS1117-3.3) | 1 | docked (HW_122_L1 / HW_122_R1): **to confirm** | feeds only the LoRa sockets, which are empty in the final build |
| ESP32 dev board | – | 0 | not fitted | the dock stays empty |
| FPGA boards | Digilent Basys 3 (Artix-7) | 2 | – | board A (with the PCB) and board B |
| Radios | Ra-02 (Semtech SX1278), 433 MHz, with antenna | 2 | jumper-wired | board A: Pmod JB; board B: Pmod JA ([WIRING.md, step 1](wiring/WIRING.md#step-1-ra-02-radios-to-the-basys-3-boards)) |
| Current transformers | SCT-013-030 (YHDC), split core | 2 | screw terminals | line CT → SCT013_L1, neutral CT → SCT013_N1; load wire 3 turns through each; lead colours **to confirm** |
| 5 V supply | 5 V DC adapter | 1 | screw terminal | J_EXT_DC1; the PCB's only supply |
| Load board | 230 V → 12 V AC 5 A transformer, 10 / 5 / 3.3 / 1 Ω power resistors, switches, 12 V lamp | 1 set | – | [load_board/LOAD_BOARD.md](load_board/LOAD_BOARD.md) |
| Jumper wires | – | – | – | 8 per radio ([step 1](wiring/WIRING.md#step-1-ra-02-radios-to-the-basys-3-boards)), the Pmod JA wires ([step 3](wiring/WIRING.md#step-3-pcb-to-board-a-pmod-ja)), the fault-detect and ground wires ([step 2](wiring/WIRING.md#step-2-fault-detect-wire-and-common-ground)) |

The ZMPT101B voltage sensor is not used: the voltage is sensed with the resistive divider R_VDIV1 / R_VDIV2, and the
netlist has no footprint for it.
