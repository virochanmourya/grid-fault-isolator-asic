# Board A pin map (Basys 3 + the real PCB) and board B

Written 21 Nov 2026 from the PCB files, which are read-only. The rows below come from the netlist and
the assembly documents of the board as milled. Source key:

| Key | Source file (PCB project files, not part of this repository) |
|---|---|
| NET | `Layout/pstxnet.dat` (logical netlist; v5 = v4 tracks, "no netlist change", RM) |
| PRT / CHP | `Layout/pstxprt.dat`, `Layout/pstchip.dat` (parts, values) |
| PT | `PCB_FINAL_2026-11-04/2_PAPER_TEST_and_PREVIEW/PAPER_TEST_and_ASSEMBLY_MAP_v3.pdf` (page) |
| RM | `PCB_FINAL_2026-11-04/1_SEND_TO_LAB_v5_2026-11-12_BIGPADS/README_FOR_LAB.txt` |
| ASM | `PCB_FINAL_2026-11-04/4_NOTES/ASSEMBLY_NOTES.txt` |
| F1/F2/F5 | `PCB_FINAL_2026-11-04/5_REPORT_FIGURES/Fig1/Fig2/Fig5*.svg` |
| XDC-PL | the metering-core project's Basys 3 constraints, `fpga/basys3.xdc` (the bitstream used with this PCB on 18 Nov) |
| BRM | Basys 3 reference manual (`Datasheets/basys3_rm.pdf`, Table 6): the Pmod pin to FPGA pin table matched for all 40 pins |

`Schematic_PDF/` (26 Oct) is older than the layout and disagrees with it in several places (relay DK2a-5V,
Q1 AO3400A, Teensy TX on JA4, R_VDIV1 10k). Wherever they differ, the layout and the PCB_FINAL files are
used, because they describe the board as milled.

## Answers

**a) Where the radio, the Teensy UART and the relay gate go on the PCB**

- **Ra-02 SPI, RESET, DIO0:** on the PCB these go to the ESP32 dock only; no radio net reaches a Pmod header pin.
  As built, the Ra-02 breakout is docked in the LoRa sockets, no ESP32 is fitted, and board A's Pmod JB reaches the
  radio by six jumper leads plugged into the dock sockets (option 2 below).
  - The PCB has no Ra-02 footprint. It has two 8-pin "LoRa skt" sockets (J_LORA_L1, J_LORA_R1) for the
    Ra-02 breakout.
- **Teensy TX1:** goes to JA3 through 100 Ω.
- **Relay MOSFET gate:** driven from JA8.

| Ra-02 signal | Socket pin | Net | Goes to (NET, PT p.5) |
|---|---|---|---|
| NSS | J_LORA_R1.2 | LORA_CS_N | ESP32 dock J_ESP_J3.8 (GPIO5); R_LCS1 10k pull-up to +3V3_RF |
| MOSI | J_LORA_R1.3 | LORA_MOSI | J_ESP_J3.1 (GPIO23) |
| MISO | J_LORA_R1.4 | LORA_MISO | J_ESP_J3.6 (GPIO19) |
| SCK | J_LORA_R1.5 | LORA_SCLK | J_ESP_J3.7 (GPIO18) |
| RESET | J_LORA_L1.4 | LORA_RST_N | J_ESP_J2.11 (GPIO14) |
| DIO0 | J_LORA_L1.5 | LORA_DIO0 | J_ESP_J2.9 (GPIO26) |
| 3V3 | J_LORA_L1.3 | +3V3_RF | HW-122 3.3 V module fed from +5V_IN (not from the Basys) |
| GND | L1.1, L1.2, R1.1 | GND | PCB GND |

The PCB plugs into **Pmod JA** through two 6-pin rows: J_PMOD_TOP1 = JA1–6 and J_PMOD_BOT1 = JA7–12.

| Pmod | FPGA | PCB net / path |
|---|---|---|
| JA1 | J1 | N_JA1 → R_JA11 100 Ω → LINK_0 → Teensy RX1 (pin 0) (routed, unused) |
| JA2 | L2 | not connected |
| JA3 | J2 | N_JA3 → R_JA13 100 Ω → TEENSY_TX → Teensy TX1 (pin 1) |
| JA4 | G2 | not connected |
| JA5, JA11 | – | GND |
| JA6, JA12 | – | 3.3 V pins: not connected on the PCB |
| JA7 | H1 | not connected |
| JA8 | K2 | N_JA8 → R_JA16 100 Ω → RELAY_EN_FPGA → R_G1 100 Ω → Q1 (IRLZ44N) gate; R_GPD1 gate to GND (1 kΩ as built) |
| JA9 | H2 | N_JA9 → R_JA17 → FPGA_UART_TX → ESP32 dock J_ESP_J3.10 (RX2) |
| JA10 | G3 | N_JA10 → R_JA18 → FPGA_UART_RX → ESP32 dock J_ESP_J3.9 (TX2) |

Nothing on the PCB connects to JB, JC or JXADC. The metering-core XDC (XDC-PL) agrees with this board:
- teensy_rx = J2 (JA3);
- relay_en = K2 (JA8);
- esp_rx = G3 (JA10);
- esp_tx = H2 (JA9);
- JA1 is left unconstrained.

**b) Do the XDCs match? No. Fix: a board-A XDC with the radio on Pmod JB, plus jumper wires**

- **What matched:** the board-A map assumed until now matched the PCB only for the Teensy (JA3) and the
  relay (JA8).
- **What didn't:** it put the Ra-02 on JA1/2/4/7/9/10. On the PCB those pins are Teensy RX1, three
  unconnected pins and the ESP32 UART.
- **Risk if the old bitstream were loaded on board A anyway:** nothing would be damaged. JA1 would drive
  the Teensy's unused RX1 through 100 Ω and JA9 would drive the empty dock. But the radio would not work.
- **The fix** needs no PCB change and no RTL change:
  - `fpga/bringup/radio_bringup_A.xdc` and `fpga/demo/lora_node_demo_A.xdc` are the board-A XDCs. They have
    the same ports and the same RTL as board B; only the six Ra-02 pins move to **Pmod JB**, at the same
    pin positions as board B's JA harness.
  - All PCB-side JA pins except JA3 and JA8 are left unconstrained (weak pull-down after configuration, as
    in XDC-PL).
  - The bring-up XDC for board A leaves JA completely unconstrained, so the bring-up never drives the relay
    gate (the 10k pull-down keeps Q1 off).
  - `fpga/*/build.tcl -tclargs A|B` builds `fpga/build/<bringup|demo>/<A|B>/*_<A|B>.bit`.
  - `fpga/*/program.tcl -tclargs A|B [serial]` programs one board and refuses if two boards are connected
    and no serial is given. `-tclargs list` prints the serials.

Board A FPGA-side map (lora_node_demo_A.xdc):

| Port | Pmod | FPGA | Connection |
|---|---|---|---|
| ra_nss | JB1 | A14 | jumper lead to J_ESP_J3.8 (dock) → J_LORA_R1.2, the docked Ra-02's NSS |
| ra_mosi | JB2 | A16 | jumper lead to J_ESP_J3.1 (dock) → J_LORA_R1.3, the docked Ra-02's MOSI |
| ra_sck | JB4 | B16 | jumper lead to J_ESP_J3.7 (dock) → J_LORA_R1.5, the docked Ra-02's SCK |
| ra_miso | JB7 | A15 | jumper lead to J_ESP_J3.6 (dock) → J_LORA_R1.4, the docked Ra-02's MISO (weak pull-up) |
| ra_nreset | JB9 | C15 | jumper lead to J_ESP_J2.11 (dock) → J_LORA_L1.4, the docked Ra-02's RESET |
| ra_dio0 | JB10 | C16 | jumper lead to J_ESP_J2.9 (dock) → J_LORA_L1.5, the docked Ra-02's DIO0 (weak pull-down) |
| teensy_rx | JA3 | J2 | through the PCB (Teensy TX1) |
| relay_en | JA8 | K2 | through the PCB (Q1 gate) |
| strobe_out | JC1 | K17 | wire to A JC2 and B JC2 |
| strobe_in | JC2 | M18 | from A JC1 |

Board B (no PCB) keeps the plain map: `radio_bringup.xdc` and `lora_node_demo.xdc`, with the Ra-02 on JA1 NSS,
JA2 MOSI, JA4 SCK, JA7 MISO, JA9 RESET and JA10 DIO0, JA5 GND and JA6 3.3 V. JA3 and JA8 are left open.

Both boards run the same node logic: the same RTL and the same top-level ports. Only the radio pin
constraints differ. JC1 now carries the 'F'/BTNC test pulse **or** the board's own metering-core
over-current (IOC or SOC request, held 20 ms). So board A hands a wired copy of its real fault
(Teensy → PCB → core) to board B. A's own strobe input is not part of JC1, so wiring A's JC1 to A's JC2
cannot latch. This is checked in demo_tb case D3.

**c) Relay: 5 pins, the NC contact is not routed**

- **Part in the PCB files:** the footprint is SRD-05VDC-SL-C (K1), with 5 pins: A1, A2, COM, NO, NC (PRT, CHP, NET).
  - "LeOne SC5SDC" is not named in any PCB, layout or schematic file. The fitted SC5SDC sits in this footprint.
- **NC pin:** K1.NC is in no net, so it is not routed anywhere (NET, PT p.5 "NC net –").
- **Other pins:**
  - COM = L_FUSED (fuse output);
  - NO = L_OUT → load terminal J_LOAD1.1;
  - A1 = +5V_RELAY;
  - A2 = Q1 drain, with a flyback diode.
- **Consequence:** the board has no contact feedback.

**d) Voltage divider: on the LINE side of the relay contacts**

- **Values in the files** (as built: R_VDIV1 150 kΩ, C_VFILT1 20 nF; [hardware/README.md](../hardware/README.md#as-built)): R_VDIV1 = 180 kΩ from L_FUSED to N_VDIV, and R_VDIV2 = 10 kΩ from N_VDIV to VBIAS (1.65 V).
- **Filter:** R_VFILT1 1 kΩ and C_VFILT1 22 nF take SIG_V to the Teensy's pin 14 (A0): V sense (NET, PT p.4, F1). The CT channels: SIG_IA (line CT SCT013_L1) to pin 15 (A1): I line, SIG_IB (neutral CT SCT013_N1) to pin 16 (A2): I neutral.
- **Location:** L_FUSED is the fuse output, which is also relay COM. So the voltage is sensed before the relay
  and stays visible when the relay is open.
- **Consequences:**
  - A pole cannot prove from voltage that its own relay opened.
  - With no NC feedback either, a LOCKOUT ACK is honestly reported as LKO_UNVERIFIED, and the demo top ties
    `open_evid` to 0.

## R_VDIV1 = 150k (fitted) vs 180k (files), and the calibration

- **Where the two values appear:**
  - 180k: the PCB files (PRT, NET, PT, ASM "CHANGE 5 Nov", F1 "div 19").
  - 150k: the bench notes of 18 Nov and the 21 Nov statement.
  - PT p.4 also says "180k not in your kit: buy (or 220k + recalibrate)".
  - **This document takes 150k as fitted.**
- **The calibration that is actually used was measured on the real board:**
  - GAIN_V = 57 248, from 13.67 V in and 0.788 V at SIG_V − VBIAS, a ratio of 1 : 17.35 (Fluke 15B+, 18 Nov).
  - It depends on whatever is fitted, not on the drawing.
  - Nominal values for comparison: 150k/10k is 1 : 16 (GAIN_V 52 800) and 180k/10k is 1 : 19 (62 700).
  - The measured ratio is 8.4 % above the 150k nominal. The cause is not known (open question: an ohmmeter
    reading of R_VDIV1 and R_VDIV2 with the board unpowered would settle it).
- **Constants in LoRa_Node that assume 180k (flagged, left as they are):**
  - `rtl/metering_core_copy/mc_pkg.sv` `RST_GAIN_V = 62 700` ("180k/10k divider (19:1)");
  - `model/metering_core_copy/params.py` `RST_GAIN_V = 62_700`;
  - `model/metering_core_copy/gen_vectors.py` `V_DIV = (180 + 10) / 10`.

  These are the core's reset value and the generator of the copied regression vectors. Changing them would
  break those vectors.
- **How the board build gets the right values:**
  - Until now no ESP32 wrote the calibration, so the demo bitstream ran on these 180k reset values. It also
    ran on reset protection settings (I_NOM 1.75 A, IOC ×2.5).
  - From 21 Nov the demo top passes the 18 Nov values as the core's reset values. They go through the new
    `RV_*` parameters of `metering_core_top` / `reg_file` / `prot_regs`, whose defaults are unchanged. The
    values are the 18 Nov calibration (`CAL_GAIN_*` and `PRE_*` parameters of `fpga/demo/basys3_lora_node.sv`):

    | Value | Setting |
    |---|---|
    | GAIN_V | 57 248 |
    | GAIN_IA | 100 837 |
    | GAIN_IB | 100 265 |
    | I_NOM | 1120 mA (SOC 1.68 A) |
    | IOC_K | 2.7 (IOC 4.28 A pk) |
    | IOC_ABS_K | 1.5 |

  - V_NOM, UV and OV in that config are the reset values already.
  - demo_tb checks these reset values on board A.

## Physical wiring

As built (11 Dec 2026): **option 2** below. The full lead list with colours: [Basys 3 → PCB wiring
map](../hardware/wiring/basys_pcb_map_light.png) and [WIRING.md, step 1](../hardware/wiring/WIRING.md#step-1-radio-links-to-the-basys-3-boards).

1. **Board A Ra-02 to Pmod JB.** Two ways were considered.
   - **Option 1: use the same harness as board B.**
     - Take the Ra-02 breakout out of the PCB's LoRa sockets and wire it with 8 jumpers to board A's JB:
       NSS → JB1, MOSI → JB2, SCK → JB4, MISO → JB7, RESET → JB9, DIO0 → JB10, GND → JB5, 3.3 V → JB6.
     - Advantages: it does not need the PCB's 5 V input or the HW-122 regulator, and it avoids reading
       ESP32-dock pin numbers.
   - **Option 2 (as built): leave the breakout in the PCB socket and wire from the ESP32 dock sockets (no ESP32).**
     - This is the as-built wiring, used for every bench run (26-30 Nov and the demo).
     - Wires: J_ESP_J3.8 → JB1 (NSS), J_ESP_J3.1 → JB2 (MOSI), J_ESP_J3.7 → JB4 (SCK), J_ESP_J3.6 → JB7 (MISO),
       J_ESP_J2.11 → JB9 (RESET), J_ESP_J2.9 → JB10 (DIO0).
     - No power wires: the radio then runs from the PCB's +3V3_RF, so the PCB 5 V input must be on. GND is
       common through JA5/JA11.
     - The ESP32 must be out of the dock. Check each dock pin by continuity to the LoRa socket pin first:
       the dock numbering here comes from the netlist, not from the copper.
2. **Fault strobe.**
   - Board A JC1 → board A JC2 and → board B JC2.
   - GND between the boards: JC5 or JC11 of A to JC5 or JC11 of B.
   - Both boards on the same laptop USB also share ground, but add the wire.
3. **Board B:** Ra-02 on JA as before (table above). Nothing on JA3 or JA8.

After the wiring:
- program bring-up A on board A and bring-up B on board B (`program.tcl -tclargs list`, then `A <serial>` and
  `B <serial>`);
- check the 7-segment / V line RegVersion = 0x12 on both;
- then run `python3 tools/bringup.py all`.

## Caveats

- **Netlist, not copper:** NET is the logical netlist exported on 4 Nov, not parsed from the copper. RM says
  v5 has the same tracks as v4, but the copper itself was not checked here.
- **D3:** fitted as a 1N5819 diode (checked on the board, 10 Dec 2026). It affects +5V_IN only, not the rows above.
- **Schematic differences:** Report 01 gives R_GPD1 = 1 kΩ and C_VFILT1 = 20 nF. The PCB files give 10 kΩ and 22 nF.
  As built (10 Dec 2026): 1 kΩ and 20 nF ([hardware/README.md](../hardware/README.md#as-built)).
