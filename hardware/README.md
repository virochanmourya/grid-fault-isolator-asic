# Hardware

Board A's smart-meter PCB, its wiring to the two Basys 3 boards, the parts list and the 12 V AC load board.
How the hardware was tested and what it measured: [docs/HARDWARE.md](../docs/HARDWARE.md).

| Folder / file | What is in it |
|---|---|
| [pcb/](pcb/README.md) | The Gerber and drill files used to mill the board, the net map and the parts placement |
| [3d/](3d/README.md) | The 3D model built from those files: KiCad 10 project, STEP, GLB and STL, the renders and the [interactive 3D viewer](https://virochanmourya.github.io/grid-fault-isolator-asic/pcb3d/) |
| [wiring/](wiring/WIRING.md) | The assembly and wiring drawing (parts side, with a 1:1 printable PDF), the connections step by step with every pin table, the checks before power-on, and the system overview |
| [bom.md](bom.md) | The component list as built: reference, value, part, footprint, quantity, fitted / not fitted / docked |
| [load_board/](load_board/LOAD_BOARD.md) | The 12 V AC load board, its switch settings per test, and the safety rules |

**Build and wire it yourself:** [assembly and wiring drawing](wiring/WIRING.md) · [component list](bom.md) · [Gerbers](pcb/)

Schematic: to be added.

Licence: the PCB design files in [pcb/](pcb/README.md) are under CERN-OHL-P v2 ([LICENSE](LICENSE)); everything else, here and in the rest of the repository, is under Apache-2.0 ([../LICENSE](../LICENSE)).

## The board

- **Size and build:** 130.0 × 100.0 mm (from the outline Gerber), single-sided bare laminate, no soldermask, with the copper on the bottom,
  through-hole parts only, no vias.
- **Milling:** isolation-milled on a Roland SRM-20: a 0.2 mm engraving bit cuts a groove around each net; every hole
  was drilled with the 0.8 mm bit first and the larger holes opened up afterwards (hole sizes in
  [pcb/README.md](pcb/README.md#copper-and-drill-rules-from-the-files)).
- **Clearance rule:** at least 0.6 mm copper to copper, and 1.0 mm to the 12 V nets and to the board edge (copper file
  header).
- **Docked (in sockets):** the Teensy 4.0 sampling front end, the HW-122 3.3 V module, and board A's Ra-02 radio
  breakout (LoRa sockets). No ESP32 is fitted: its dock carries board A's radio leads from Pmod JB (see "As built").
- **Soldered:** every resistor, capacitor and diode, the IRLZ44N relay driver, the relay, the fuse holder, the screw
  terminals and the headers. Full list: [bom.md](bom.md).
- **Connections:** the board's two Pmod headers are wired pin by pin to board A's Pmod JA; JA3 carries the Teensy's
  frames to the FPGA and JA8 drives the relay. The two CTs go straight into the screw terminals SCT013_L1 /
  SCT013_N1 (no 3.5 mm jacks). Details: [wiring/WIRING.md](wiring/WIRING.md).

## As built

Differences between the board as built and the netlist it was milled from. This table is the one place that keeps the
netlist values; every drawing and list shows the fitted values (the drawing generator overrides the netlist with them):

| Item | Design (netlist) | As built | Source |
|---|---|---|---|
| R_VDIV1 (voltage divider top) | 180 kΩ | **150 kΩ**; the voltage gain is calibrated on the board (GAIN_V 57 248) | [BOARD_A_PINMAP.md lines 133-145](../docs/BOARD_A_PINMAP.md) |
| C_BIAS4 (VBIAS decoupling) | 10 µF | **470 µF**: fixes a false CT current caused by VBIAS ripple | [teensy_frontend.ino line 77](../firmware/teensy/teensy_frontend/teensy_frontend.ino); the 12 Nov 2026 placement drawing (PCB project files, not in this repository) |
| C_VFILT1 (voltage-channel filter) | 22 nF | **20 nF** | builder's as-built record (10 Dec 2026) |
| R_GPD1 (Q1 gate pull-down) | 10 kΩ | **1 kΩ** | builder's as-built record (10 Dec 2026) |
| C_LORA1, R_LORA_RX1 | 10 µF, 220 Ω | **not fitted** | the 12 Nov 2026 placement drawing (PCB project files, not in this repository) (grey = not fitted) |
| Relay K1 | SRD-05VDC-SL-C footprint | a leOne SC5-S-DC5V (5 V DC coil) in that footprint | builder's as-built record; [BOARD_A_PINMAP.md lines 112-113](../docs/BOARD_A_PINMAP.md) |
| Fuse holder F2 | Keystone 4628 | T2.5 A time-lag fuse (5x20 mm) in a 6.3 A / 250 V-rated **BLX-A** holder, fitted in the 4628 footprint (size mismatch) | builder's as-built record (10 Dec 2026) |
| Wires W1, W2 | – | two insulated wires on the copper side close the only two gaps in the copper (+3V3_TNSY, +3V3_RF) | the board's assembly notes; checked against the copper by [make_assembly.py](../docs/assets/src/make_assembly.py) |
| ESP32 dock and LoRa sockets | ESP32 bridges the radio | **no ESP32**: the RTL drives the Ra-02 directly. The Ra-02 stays docked in the LoRa sockets; six jumper leads from board A's Pmod JB plug into the ESP32 dock, whose tracks run to the radio ([wiring map](wiring/basys_pcb_map_light.png)) | [README, design evolution](../README.md#how-it-works); [FPGA_GUIDE.md section 6.1](../docs/FPGA_GUIDE.md#61-radios) |

Checked on the board (10 Dec 2026), the same as the netlist: C1 and C6 100 µF and C_ESP1 10 µF (electrolytic),
C_BIAS3 and C_REL_DEC3 100 nF (ceramic), D3 1N5819 (a diode, band on its pin 2 pad, +5V_IN), and the HW-122 3.3 V module
is docked. CT leads: SCT013_L1 white on pin 1, red on pin 2; SCT013_N1 red on pin 1, white on pin 2.

## Bring-up checklist

1. **Visual and continuity check**, board unpowered: no copper bridges between neighbouring tracks or pads, every
   hole inside its pad, no tracks cut by the milling. With a multimeter, check the 5 V input, the relay rail and GND
   for shorts, and that each Pmod JA pin reaches the net in [WIRING.md](wiring/WIRING.md#step-3-pcb-to-board-a-pmod-ja).
   The netlist is the logical one, not read from the copper, so check the copper by continuity
   ([BOARD_A_PINMAP.md lines 205-206](../docs/BOARD_A_PINMAP.md)).
2. **Rails:** with only the 5 V adapter connected (no AC, no Basys), measure the relay rail +5V_RELAY after D4 and the
   3.3 V rail. Expect a little under 5 V on +5V_RELAY: it comes through a Schottky diode
   ([WIRING.md, step 7](wiring/WIRING.md#step-7-5-v-adapter-j_ext_dc1)).
3. **Power-up order** for a session: desktop login first, then the boards' USB; program both boards; check the radio;
   then the 12 V supply or the switched AC socket ([FPGA_GUIDE.md section 7](../docs/FPGA_GUIDE.md#7-power-up-order)).
   No laptop USB on the Teensy ([DEMO_CHECKLIST.md line 87](../docs/DEMO_CHECKLIST.md)).
4. **JA8 relay-gate check:** the bring-up build leaves Pmod JA unconstrained, so it never drives the relay gate; the
   pull-down R_GPD1 (1 kΩ as built) keeps Q1 off ([BOARD_A_PINMAP.md lines 80-81](../docs/BOARD_A_PINMAP.md)). With the demo build the
   relay is open after programming (lamp OFF) and closes at the first rearm, BTNU
   ([FPGA_GUIDE.md section 7](../docs/FPGA_GUIDE.md#7-power-up-order)).
5. **Radio check:** program the bring-up build on both boards, check RegVersion = 0x12 on the display or the V line,
   then run `python3 tools/bringup.py all` ([BOARD_A_PINMAP.md lines 197-201](../docs/BOARD_A_PINMAP.md)). In the
   demo build, LD8 (radio OK) must be on for both boards ([FPGA_GUIDE.md section 7](../docs/FPGA_GUIDE.md#7-power-up-order)).

## Lessons learned

- **Clearance.** The copper was laid out to a 0.6 mm minimum gap copper to copper, with 1.0 mm to the 12 V nets and
  the board edge, to suit isolation milling with the 0.2 mm bit (copper file header).
- **One drill size.** The lab drills with a 0.8 mm bit, so every hole was bored at 0.8 mm first and the larger ones
  opened afterwards; the resistor holes are 0.8 mm although the footprint says 0.711 mm (drill file comments).
- **One 5 V supply.** The Teensy's USB 5 V must not reach the board's 5 V rails, and its VUSB pad is not cut. Schottky
  diodes separate the rails (D_TNSY2 into the Teensy's VIN, D4 into the relay rail), the board is fed from one
  external 5 V adapter, and the Teensy is never on a laptop's USB during the tests
  ([WIRING.md, step 7](wiring/WIRING.md#step-7-5-v-adapter-j_ext_dc1)); [DEMO_CHECKLIST.md line 87](../docs/DEMO_CHECKLIST.md)).
- **VBIAS ripple.** With 10 µF on VBIAS, the 50 Hz ripple from the voltage divider showed up on both CT channels as
  a false current. C_BIAS4 = 470 µF removes it; the Teensy waits 2 s after boot for VBIAS to settle before sending
  frames ([teensy_frontend.ino lines 76-79](../firmware/teensy/teensy_frontend/teensy_frontend.ino)).
- **Jumper-lead radio link.** Board A's radio leads are touch-sensitive: radio re-inits were seen only while the jumpers
  were handled. Keep hands off the leads during a run; a soldered harness or a Pmod adapter would fix it
  ([FPGA_GUIDE.md section 6.1](../docs/FPGA_GUIDE.md#61-radios)).

## Datasheets

Manufacturers' pages, or a seller's datasheet where the maker publishes none online (links only; no datasheet files
are kept in this repository).

| Part | Link |
|---|---|
| Teensy 4.0 (PJRC) | https://www.pjrc.com/store/teensy40.html |
| SX1278 (Semtech), on the Ra-02 module | https://www.semtech.com/products/wireless-rf/lora-connect/sx1278 |
| Ra-02 module (Ai-Thinker) | https://docs.ai-thinker.com/en/lora/ |
| SCT-013-030 current transformer (YHDC) | http://en.yhdc.com/ |
| IRLZ44N MOSFET (Infineon) | https://www.infineon.com/part/IRLZ44N |
| 1N5819 Schottky diode (onsemi, 1N5817-1N5819 series) | https://www.onsemi.com/products/discrete-power-modules/schottky-diodes-schottky-rectifiers/1n5819 |
| Basys 3 (Digilent) | [Basys 3 reference manual (PDF)](https://digilent.com/reference/_media/basys3:basys3_rm.pdf) |
| Relay K1 (leOne SC5-S-DC5V, 5 V DC coil) | https://5.imimg.com/data5/SELLER/Doc/2026/1/578342789/JL/KV/OV/258597000/leone-sc5-s-sugar-cube-relay.pdf (LeOne SC5-S datasheet, uploaded by a seller) |
| 3.3 V module (HW-122, AMS1117-3.3) | https://ekostra.com/product/ams1117-3-3v-power-module-board-hw-122/ (seller's product page) |
| BLX-A 5×20 mm fuse holder (Selittel) | https://en.selittel.com/products/cartridge-fuses-holder/blx-a |

The ZMPT101B voltage sensor is not used: the voltage is sensed with the resistive divider R_VDIV1 / R_VDIV2.
