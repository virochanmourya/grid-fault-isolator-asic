# FPGA operating guide: two Basys 3 pole nodes (bring-up and demo builds)

This guide is written so that someone new can program the two boards and run every demo case with it alone. The
source of truth is the RTL top level and the XDC constraint files; every claim names the line it comes from as
`file:line` (paths from the project root). Bench procedures and expected times come from `docs/DEMO_CHECKLIST.md`
and the hardware result files in `sim/results/`. Where this guide and the checklist differ, the RTL/XDC wins; the
differences found are listed in section 10.

Labels for numbers: HW-MEASURED (board's own microsecond counter), HW-OBSERVED (operator), RTL-SIM, DESIGN (RTL
parameter), CALCULATED.

Contents: 1 Hardware, 2 Builds and flashing, 3 Demo build controls, 4 Bring-up build controls, 5 Pmod pinouts,
6 Wiring, 7 Power-up order, 8 Demo cases step by step, 9 Common problems, 10 Differences found while cross-checking.

---

## 1. Hardware

| Item | Board A | Board B |
|---|---|---|
| FPGA board | Basys 3 (xc7a35tcpg236-1), 100 MHz clock on W5 (`fpga/demo/lora_node_demo_A.xdc:26-27`) | Basys 3, same (`fpga/demo/lora_node_demo.xdc:25-26`) |
| Radio | Ra-02 (SX1278) docked on the PCB; six jumper leads from **Pmod JB** to the PCB's ESP32 dock sockets, which are tracked to the radio (`fpga/demo/lora_node_demo_A.xdc:29-35`, `hardware/wiring/WIRING.md` step 1) | Ra-02 jumper-wired to **Pmod JA** (`fpga/demo/lora_node_demo.xdc:28-34`) |
| Smart-meter PCB | plugged into **Pmod JA** (JA3 = Teensy TX1, JA8 = relay MOSFET gate) (`fpga/demo/lora_node_demo_A.xdc:19-21`, `docs/BOARD_A_PINMAP.md:44-57`) | none |
| Role in the demo | pole 1 (upstream) | pole 2 (end of line) |
| USB serial (JTAG target) | 210183637234 (`docs/DEMO_CHECKLIST.md:25,28`) | 210183637250 (`docs/DEMO_CHECKLIST.md:26,28`) |

The same RTL runs on both boards. Only the six radio pins differ between the A and B constraint files
(`fpga/demo/lora_node_demo_A.xdc:1-3`, `fpga/bringup/radio_bringup_A.xdc:1-3`).

## 2. Builds and flashing

### 2.1 The four bitstreams

| Build | Top level | Board A | Board B | Purpose |
|---|---|---|---|---|
| bring-up | `basys3_radio_bringup` (`fpga/bringup/basys3_radio_bringup.sv:21`) | `fpga/bitstreams/bringup/A/basys3_radio_bringup_A.bit` | `fpga/bitstreams/bringup/B/basys3_radio_bringup_B.bit` | radio link tests: RegVersion, frames, RSSI, profile switch, soak (`fpga/bringup/basys3_radio_bringup.sv:2-19`) |
| demo | `basys3_lora_node` (`fpga/demo/basys3_lora_node.sv:39`) | `fpga/bitstreams/demo/A/basys3_lora_node_A.bit` | `fpga/bitstreams/demo/B/basys3_lora_node_B.bit` | protection demo: metering core + LoRa node, relay, fault strobe (`fpga/demo/basys3_lora_node.sv:2-37`) |

These four files are the hardware-tested bitstreams (built 27 Nov 2026 from the RTL in this repository; every `.sv`, `.vh` and
`.xdc` file in `rtl/` and `fpga/` is identical to that source, only the build / program Tcl scripts were edited:
comments and the default bitstream folder). md5 in `fpga/bitstreams/MD5SUMS`; each folder also holds the timing, utilization and DRC reports
and the build log. Check the md5 before flashing (`docs/DEMO_CHECKLIST.md:4-5`):

```
(cd fpga/bitstreams && md5sum -c MD5SUMS)
```

The A and B files are NOT interchangeable: the radio is on a different Pmod (section 5). A board-B bitstream on board A
damages nothing but the radio does not work (`docs/BOARD_A_PINMAP.md:70-73`).

### 2.2 Flashing (JTAG, volatile)

Programming is over JTAG into the FPGA only (volatile): a power cycle loses the design and the board loads whatever
is in its flash (`fpga/demo/program.tcl:1-2`). Reprogram after every power cycle.

```
# from the project root; XILINX_VIVADO = the Vivado 2026.1 install folder (the one holding settings64.sh)
source "$XILINX_VIVADO/settings64.sh"
pkill -x hw_server                                                                      # always (section 9.2)
vivado -mode batch -nojournal -nolog -source fpga/demo/program.tcl -tclargs list          # prints the JTAG targets
vivado -mode batch -nojournal -nolog -source fpga/demo/program.tcl -tclargs A 210183637234A
vivado -mode batch -nojournal -nolog -source fpga/demo/program.tcl -tclargs B 210183637250A
```

- Bring-up build: the same commands with `fpga/bringup/program.tcl` (`fpga/bringup/program.tcl:1-12`).
- With two boards connected the serial must be given; without it the script refuses (`fpga/demo/program.tcl:6-7`).
- Each call must print `End of startup status: HIGH` and `PROGRAMMED board A|B` (`docs/DEMO_CHECKLIST.md:28`).
- By default `program.tcl` loads the tested files from `fpga/bitstreams/`. `LORA_BIT_SRC=build` loads a fresh build
  from `fpga/build/` instead (`fpga/demo/program.tcl:11-14`).
- After programming the demo build, the relay stays OPEN (boot-open) until a rearm (`docs/DEMO_CHECKLIST.md:29-30`;
  reset state BOOT_OPEN with relay_close = 0, `rtl/prot_fsm.sv:178`).

### 2.3 Rebuilding (optional)

```
vivado -mode batch -nojournal -nolog -source fpga/demo/build.tcl    -tclargs A     # or B
vivado -mode batch -nojournal -nolog -source fpga/bringup/build.tcl -tclargs A     # or B
```

Output in `fpga/build/<demo|bringup>/<A|B>/`; the build fails if timing is not met (`fpga/demo/build.tcl:5`). A
rebuild never gives the same md5 (the bitstream carries a build date); compare timing and utilization with the reports
in `fpga/bitstreams/` instead.

## 3. Demo build (`basys3_lora_node`): switches, buttons, LEDs, display, UART

Clock 100 MHz (`fpga/demo/basys3_lora_node.sv:40`). Switches and buttons are synchronised and debounced
(`fpga/demo/basys3_lora_node.sv:94-102`).

### 3.1 Switches

`cfg_s1` below is `{SW12..SW8, SW7..SW5}` through a 2-FF synchroniser (`fpga/demo/basys3_lora_node.sv:99-100`). It
is reported as the `cfg` field of the V status line (`fpga/demo/basys3_lora_node.sv:235`), read MSB first as
SW12..SW5.

| Switch | Name | Function and values | Source |
|---|---|---|---|
| SW0, SW1 | CHAN | channel n = SW1:0: LoRa 433.175 + 0.2 n MHz; FSK / SF6 on channel n + 4. Demo: 00 | `basys3_lora_node.sv:21,177` |
| SW2, SW3 | - | unused | `basys3_lora_node.sv:272` (`sw_l[7:2]` unused; the pole ID comes from the raw SW7:4) |
| SW4-SW7 | POLE_ID | pole number 1-15, SW7 = MSB. Upstream pole = id - 1, downstream = id + 1, turn = id mod 4. Demo: A 0001, B 0010 | `basys3_lora_node.sv:18,111,176-177` |
| SW8 | LOSS | 1 = this board drops every other received frame (loss test, case 3 on B) | `basys3_lora_node.sv:19,114,178` |
| SW9 | SEES_FAULT | 1 = this board takes the JC2 fault strobe as its own fault detection | `basys3_lora_node.sv:14-15,19,113,152` |
| SW10 | EOL | 1 = end of line, no downstream pole (B in the demo) | `basys3_lora_node.sv:19,112,176-177` |
| SW11 | BLK2X | 1 = two BLOCK rounds (W 68 ms FSK / 148 ms SF6). Demo: 0. **In the bring-up build SW11 is the measurement mode** (section 4) | `basys3_lora_node.sv:16,20,115` |
| SW12 | FPROF | 0 = window and messages in FSK 50 kb/s (W 36 ms); 1 = fallback: BLOCK in LoRa SF6, LOCKOUT/ACK in LoRa SF7 (W 76 ms). Press BTND after changing it | `basys3_lora_node.sv:16,20,116`, `rtl/lora_node.sv:5-6,87-88`, `docs/DEMO_CHECKLIST.md:40` |
| SW13 | NO_ADC | 1 = no Teensy / metering core on this board: the relay follows the LoRa protection only and the fault comes from the strobe. 0 = board A's metering core is in the path (sensed demo) | `basys3_lora_node.sv:9-10,22,136,151,188` |
| SW14, SW15 | - | unused in the demo build (SW15 is the node select of the bring-up build; leaving it at 1 on B does nothing here) | `basys3_lora_node.sv:272`, `docs/DEMO_CHECKLIST.md:44` |

W (decision time from the window start) is 36 / 68 / 76 / 148 ms for FSK / FSK + BLK2X / SF6 / SF6 + BLK2X
(`fpga/demo/basys3_lora_node.sv:16`; SF6 values `rtl/include/lora_pkt_defs.vh:417-418`). It is reported in the V and
D lines (`basys3_lora_node.sv:235,238`).

### 3.2 Buttons

| Button | Function | Source |
|---|---|---|
| BTNC | fault strobe: a 100 ms pulse on JC1 (same as UART 'F') | `basys3_lora_node.sv:12,118-129` |
| BTNU | rearm: closes the relay command from BOOT_OPEN / LOCKED (same as UART 'U'), and the metering core's rearm button (board A) | `basys3_lora_node.sv:23,147,170`, `rtl/prot_fsm.sv:74` |
| BTNL | print one V status line (same as UART 'S') | `basys3_lora_node.sv:23,214` |
| BTND | reset: holds the design in reset while pressed, releases 255 clocks after it is let go; the relay opens (boot-open) until the next rearm | `basys3_lora_node.sv:24,80-91`, `rtl/prot_fsm.sv:178` |
| BTNR | not used (not constrained in the demo XDC) | `fpga/demo/lora_node_demo.xdc:49-53` |

The UART 'U' command also holds the metering core's rearm input for 40 ms, like a button press
(`basys3_lora_node.sv:135-142`).

### 3.3 LEDs

The LED vector is assigned in `fpga/demo/basys3_lora_node.sv:268-269`. "Pulse" LEDs are stretched to 2^23 clocks =
about 84 ms (CALCULATED from the 23-bit counters, `basys3_lora_node.sv:257-266`).

| LED | Meaning |
|---|---|
| LD0 | relay command of the protection FSM: 1 = closed. On board A with SW13 = 0 the real relay also needs the metering core's own relay enable (`relay_en = relay_close && (no_adc || mc_relay_en)`, `basys3_lora_node.sv:188`), so LD0 can be on with the relay open |
| LD1 | pole LOCKED (state 6) |
| LD2 | fault level present (over-current level used by the window: strobe with SW9 = 1, or board A's core IOC/SOC) (`oc_level`, `basys3_lora_node.sv:150-152`) |
| LD3 | BLOCK received (pulse) |
| LD4 | BLOCK sent (pulse) |
| LD5 | LOCKOUT sent (pulse) |
| LD6 | LOCKOUT received (pulse) |
| LD7 | ACK received (pulse) |
| LD8 | radio OK (initialised) |
| LD9 | BLOCK seen at the last decision |
| LD10-LD11 | radio profile now in use, LD11:10 = 0 SF7, 1 FSK, 2 SF6 (`rtl/include/lora_pkt_defs.vh:447`) |
| LD12-LD14 | protection state, LD14:12 = 0 BOOT_OPEN, 1 ARMED, 2 FAULT_WIN, 3 OPENING, 4 LKO_PEND, 5 BLOCKED, 6 LOCKED (`rtl/prot_fsm.sv:121-122`) |
| LD15 | always off |

Typical: after programming LD8 on, LD14:12 = 000 (BOOT_OPEN), LD0 off; after a rearm LD12 on (ARMED) and LD0 on.

### 3.4 Seven-segment display

Four hex digits, left to right: **pole ID | state | LOCKOUT result | cause**, with the decimal point after the state
digit (`basys3_lora_node.sv:254-255`; digit order: value[15:12] is the leftmost digit, `fpga/bringup/bu_seg7.sv:22-27`
and an[0] on pin U2, `fpga/demo/lora_node_demo.xdc:100-103`, which is the rightmost digit on the Basys 3: Basys 3
reference manual, not from this project's files).

| Digit | Values |
|---|---|
| pole ID | SW7:4 |
| state | as LD14:12 above |
| LOCKOUT result (lko_st) | 0 none, 1 ACKed, 2 NAK, 3 timeout, 4 relay fail (`rtl/include/lora_pkt_defs.vh:286-287`) |
| cause | 0 SEL (selective), 1 BACKUP, 2 CMD, 3 TEST, 4 LKO_RX, 5 SOTF, 6 ISO_CONFLICT, 7 REBOOT_SEL, 8 OUT_OPEN (`rtl/include/lora_pkt_defs.vh:281-284`). Only written on a trip: after a blocked (no-trip) decision it still shows the previous trip's cause (`sim/results/sensed_demo_hw_20261201.md:118-123`) |

### 3.5 UART (USB-UART, 115200 8N1)

Pins: RsRx B18 (PC -> FPGA), RsTx A18 (`fpga/demo/lora_node_demo.xdc:45-47`). Lines and commands as in
`fpga/demo/basys3_lora_node.sv:29-37` (fields in hex, t = the board's microsecond counter):

| Line | Meaning |
|---|---|
| `V radio_ok prof pole cfg W_us` | status (after radio init, on 'S' or BTNL); cfg = SW12..SW5 |
| `F t` | window start (fault level rose) |
| `D t dec_us cause blk_seen W_us` | decision (trip or no trip), dec_us from the window start |
| `S t state relay` | protection state change and relay command |
| `B t` / `b t` | BLOCK sent / received |
| `L t attempt` / `l t` | LOCKOUT sent / received |
| `A t ack_us status attempts` | ACK received for our LOCKOUT; status 11 = LKO_UNVERIFIED, 1 = OK_DUP, 0 = OK (`rtl/include/lora_pkt_defs.vh:268-275`) |

Commands: `F` fault strobe, `U` rearm, `S` status (`basys3_lora_node.sv:37`). The host tools (`tools/demo.py`,
`tools/demo_one.py`, `tools/demo_watch.py`) find the boards by sending `S` to every `/dev/ttyUSB*` and reading the pole
ID from the V line (`tools/demo.py:43-58`), so the pole switches must be set (A = 1, B = 2) before a tool starts.

## 4. Bring-up build (`basys3_radio_bringup`): switches, buttons, LEDs, display

Used for the radio tests (`tools/bringup.py`, `tools/bringup_stage_d.py`, `tools/soak.py`). No relay, no metering
core, no fault strobe: the XDC has no relay_en / JC pins (`fpga/bringup/radio_bringup.xdc:27-44`), and on board A Pmod
JA is left unconstrained so the relay MOSFET stays off (`fpga/bringup/radio_bringup_A.xdc:18-21`).

### 4.1 Switches (`fpga/bringup/basys3_radio_bringup.sv:7-12`)

| Switch | Function | Values | Source |
|---|---|---|---|
| SW0, SW1 | radio profile | 00 LoRa SF7, 01 FSK 50 kb/s, 10 LoRa SF6 (11 boots as SF7); a change re-applies the profile | `basys3_radio_bringup.sv:8-9,120,83-92` |
| SW2, SW3 | channel n | LoRa 433.175 + 0.2 n MHz, FSK / SF6 on n + 4 | `basys3_radio_bringup.sv:8-9,126` |
| SW4-SW10 | register peek address | used only when SW13:12 = 11 | `basys3_radio_bringup.sv:12,152,180` |
| SW11 | measurement mode | 1 = FSK RX-entry timing and canary logs only, no re-init (LD11 on). **In the demo build SW11 is BLK2X** | `basys3_radio_bringup.sv:10,135,161` |
| SW12, SW13 | display select | 00 version / profile / node, 01 frames received OK, 10 last packet RSSI / live RSSI, 11 register peek | `basys3_radio_bringup.sv:11-12,174-182` |
| SW14 | - | unused | `basys3_radio_bringup.sv:203-204` |
| SW15 | node | 0 = A (pole 1), 1 = B (pole 2). Set before programming / reset | `basys3_radio_bringup.sv:7,79-81` |

For `tools/bringup.py`: SW15 = 0 on A and 1 on B, SW1:0 = 00, SW3:2 = 00 on both (`tools/bringup.py:12`).

### 4.2 Buttons (`fpga/bringup/basys3_radio_bringup.sv:13-14,74-75,151`)

| Button | Function |
|---|---|
| BTNC | test: send 200 frames (UART `T`) |
| BTNU | continuous TX on/off (UART `C`) |
| BTNL | register dump (UART `D`) |
| BTNR | clear counters (UART `R`) |
| BTND | reset (`basys3_radio_bringup.sv:58-69`) |

UART commands and line formats are listed in `fpga/bringup/bu_harness.sv:3-44` (status `S`, profile `0/1/2`, RSSI
monitor `M`, echo / turnaround `e`, `f`-`m`, and others).

### 4.3 LEDs (`fpga/bringup/basys3_radio_bringup.sv:199-200`)

| LED | Meaning |
|---|---|
| LD0 | init OK (RegVersion read 0x12) |
| LD1 | radio ready |
| LD2 | frame sent (pulse, about 84 ms) |
| LD3 | frame received (pulse) |
| LD4 | a bad frame was seen since the last clear |
| LD5 | a canary re-init was seen |
| LD6 | a TX error was seen |
| LD7 | DIO0 level |
| LD8-LD9 | profile now in use (0 SF7, 1 FSK, 2 SF6) |
| LD10 | always off |
| LD11 | measurement mode (SW11) |
| LD12 | test running |
| LD13 | RSSI monitor on |
| LD14 | continuous TX on |
| LD15 | node B |

### 4.4 Display (`fpga/bringup/basys3_radio_bringup.sv:174-184`)

SW13:12 = 00: two digits RegVersion (expect `12`), then the profile digit, then `A` or `b` for the node; 01: frames
received OK (16-bit hex); 10: last packet RSSI | live RSSI (raw register values); 11: peek address | value.

## 5. Pmod pinouts

Pmod pins 5 and 11 are GND, 6 and 12 are 3.3 V on every Pmod (`fpga/demo/lora_node_demo.xdc:12-13,18-19`).
`BITSTREAM.CONFIG.UNUSEDPIN Pulldown`: every unconstrained pin has a weak pull-down (`fpga/demo/lora_node_demo.xdc:23`).

### 5.1 Board B (`fpga/demo/lora_node_demo.xdc`, `fpga/bringup/radio_bringup.xdc`)

| Pmod pin | FPGA | Demo build | Bring-up build |
|---|---|---|---|
| JA1 | J1 | Ra-02 NSS (out) | same |
| JA2 | L2 | Ra-02 MOSI (out) | same |
| JA3 | J2 | teensy_rx, pull-up; leave open on B | not used |
| JA4 | G2 | Ra-02 SCK (out) | same |
| JA7 | H1 | Ra-02 MISO (in, pull-up) | same |
| JA8 | K2 | relay_en (out); nothing connected on B | not used |
| JA9 | H2 | Ra-02 RESET (out) | same |
| JA10 | G3 | Ra-02 DIO0 (in, pull-down) | same |
| JA5 / JA6 | - | Ra-02 GND / 3.3 V | same |
| JB | - | not used | not used |
| JC1 | K17 | strobe_out (unused on B unless B is the strobe source) | not used |
| JC2 | M18 | strobe_in (pull-down), from A's JC1 | not used |
| JC5 | - | GND to board A's JC5 | - |

Sources: `fpga/demo/lora_node_demo.xdc:7-19,28-43`; `fpga/bringup/radio_bringup.xdc:27-33`.

### 5.2 Board A (`fpga/demo/lora_node_demo_A.xdc`, `fpga/bringup/radio_bringup_A.xdc`)

| Pmod pin | FPGA | Demo build | Bring-up build |
|---|---|---|---|
| JB1 | A14 | Ra-02 NSS (out) | same |
| JB2 | A16 | Ra-02 MOSI (out) | same |
| JB4 | B16 | Ra-02 SCK (out) | same |
| JB7 | A15 | Ra-02 MISO (in, pull-up) | same |
| JB9 | C15 | Ra-02 RESET (out) | same |
| JB10 | C16 | Ra-02 DIO0 (in, pull-down) | same |
| JB5 / JB6 | - | not wired as built (radio GND through JA5 / JA11, 3.3 V from the PCB's HW-122) | same |
| JB3, JB8 | B15, A17 | not used | not used |
| JA (PCB) | - | JA3 (J2) = Teensy TX1 -> teensy_rx (pull-up); JA8 (K2) = relay_en -> Q1 gate; other JA pins unconstrained | JA completely unconstrained: the relay gate stays off (R_GPD1 pull-down on the PCB, 1 k as built) |
| JC1 | K17 | strobe_out: 100 ms test pulse (BTNC / 'F') OR board A's own core over-current held 20 ms | not used |
| JC2 | M18 | strobe_in (pull-down) | not used |
| JC5 | - | GND to board B's JC5 | - |

Sources: `fpga/demo/lora_node_demo_A.xdc:5-21,29-44`; `fpga/bringup/radio_bringup_A.xdc:5-21,29-35`;
`fpga/demo/basys3_lora_node.sv:153-160` (JC1 content). The PCB-side meaning of every JA pin is in
`docs/BOARD_A_PINMAP.md:44-64`.

## 6. Wiring

### 6.1 Radios
- Board B: Ra-02 breakout on JA with 8 jumpers: NSS JA1, MOSI JA2, SCK JA4, MISO JA7, RESET JA9, DIO0 JA10, GND JA5,
  3.3 V JA6 (`docs/BOARD_A_PINMAP.md:101-102`).
- Board A (as built): the Ra-02 breakout is docked in the PCB's LoRa sockets, powered by the PCB's HW-122 3.3 V module
  (so the PCB's 5 V adapter must be on), with no ESP32 fitted. The PCB tracks the radio to the ESP32 dock, not to the
  Basys (`docs/BOARD_A_PINMAP.md:25-29`), so six jumper leads run from Pmod JB to the dock sockets: NSS JB1 → J_ESP_J3.8,
  MOSI JB2 → J_ESP_J3.1, SCK JB4 → J_ESP_J3.7, MISO JB7 → J_ESP_J3.6, RESET JB9 → J_ESP_J2.11, DIO0 JB10 → J_ESP_J2.9
  (`docs/BOARD_A_PINMAP.md:183-191`, option 2). Ground is common through JA5 / JA11. Colours and drawing:
  `hardware/wiring/basys_pcb_map_light.png`.
- Antennas on both radios. Bench used: antennas about 60 cm apart on one table (`sim/results/hw_soak_20261127_1459.md:169`),
  TX power +2 dBm (`sim/results/hw_bringup_20261126_summary.md:5`).
- Board A's jumper wiring is touch-sensitive: radio re-inits were seen only while the jumpers were handled
  (`sim/results/hw_canary_listen_20261127_2040.md`). Do not touch the harness during a run.

### 6.2 Fault-copy wire and ground
- Board A JC1 -> board A JC2 AND board B JC2 (a breadboard row works); GND A JC5 - B JC5
  (`docs/DEMO_CHECKLIST.md:13-15,94-96`; `fpga/demo/lora_node_demo.xdc:38-40`). A's strobe input is not part of its
  JC1 output, so the A JC1 -> A JC2 loop cannot latch (`fpga/demo/basys3_lora_node.sv:153-155`).
- Whether a board acts on the wire is set by its SW9 (SEES_FAULT).

### 6.3 Smart-meter PCB on board A
- The PCB's two 6-pin headers (JA1-6 and JA7-12) are wired pin by pin to board A's Pmod JA (`docs/BOARD_A_PINMAP.md:44`).
- JA3: Teensy TX1 -> FPGA (1 Mbaud frames to the metering core); JA8: FPGA -> 100 R -> 100 R -> IRLZ44N gate, 1 k
  pull-down (R_GPD1, as built); the relay (leOne SC5-S-DC5V, 5 V coil) switches the load; no contact feedback (`docs/BOARD_A_PINMAP.md:48-57,110-120`; `fpga/demo/lora_node_demo_A.xdc:19-21`).
- Assembly, every connection pin by pin and the checks before power-on: `hardware/wiring/WIRING.md`.
- No laptop USB on the Teensy (`docs/DEMO_CHECKLIST.md:87`).

### 6.4 Load board and supply
- Injected-fault demo (cases 1-4): 12 V bench supply with the lamp load on the PCB relay, no mains
  (`docs/DEMO_CHECKLIST.md:12`).
- Sensed demo, theft and bolted short: 12 V AC from the isolated 230 V -> 12 V transformer to the PCB (DC does not work:
  the CTs give nothing and the core reads under-voltage) (`docs/DEMO_CHECKLIST.md:97-98`). Load board: S4 = S5 = METER,
  CT leads 3 turns, S1 OFF, S2 ON, S3 OFF, PB1 / PB2 released; lamp LP1 outside the CTs (`docs/DEMO_CHECKLIST.md:99-100`).
  Load switches: S1 10 ohm (about 1.3 A, healthy), S3 5 ohm (overload), PB1 3.3 ohm (short), PB2 1 ohm (bolted short),
  S4 / S5 METER or BYPASS (theft) (`docs/DEMO_CHECKLIST.md:139-143,195-196,213`).
- Safety (must hold before AC goes on): transformer primary insulated and secured, fused, on a switched socket; only
  12 V AC on the bench; hands off the load board during an overload; spare T2.5 A fuse at hand; socket OFF before any
  rewiring (`docs/DEMO_CHECKLIST.md:78-87`).

## 7. Power-up order

1. Log in to the desktop FIRST, then plug both boards' USB cables in (section 9.1).
2. `pkill -x hw_server`, check the md5s, program A and B (section 2.2). Relay open after programming; lamp OFF.
3. Check: LD8 (radio OK) on both boards; `S` / BTNL gives a V line with radio_ok 1, the right pole and the expected
   cfg (section 8.1).
4. Injected cases: switch the 12 V bench supply on. Sensed cases: the operator confirms the transformer insulation,
   then the switched socket ON, then wait at least 5 s (Teensy boot about 2 s, then the core's first window)
   (`docs/DEMO_CHECKLIST.md:124-126`).
5. First rearm: BTNU on B, then BTNU on A (`docs/DEMO_CHECKLIST.md:127`). With A SW13 = 1 the lamp comes on at once;
   with A SW13 = 0 (sensed) about 1.01 s after A's BTNU (RTL-SIM 1010.9 ms, core start delay), at most 3 s
   (`docs/DEMO_CHECKLIST.md:127-129`).

Power-down (operator practice, not from a result file): socket / 12 V supply OFF first (the checklists end every
session with "AC OFF" / supply off while the boards are still powered, `sim/results/hw_verify_20261130_summary.md:35-36`),
then USB.

## 8. Demo cases, step by step (demo build on both boards)

### 8.1 Base switch settings and readback

| Switch | Board A | Board B |
|---|---|---|
| SW7:4 POLE_ID | 0001 (SW4 = 1) | 0010 (SW5 = 1) |
| SW13 NO_ADC | 1 for injected cases; 0 for sensed / theft / bolted | 1 always (no Teensy) |
| SW10 EOL | 0 | 1 |
| SW11 BLK2X, SW12 FPROF, SW8 LOSS | 0 | 0 |
| SW1:0 channel, SW3:2, SW14, SW15 | 0 | 0 (SW15 may be left at 1) |
| SW9 SEES_FAULT | per case | per case |

Source: `docs/DEMO_CHECKLIST.md:32-44,109-120`. After setting switches, read them back with `S` (or BTNL) and check the
V line: A `pole 1, SW12..SW5 0001_0000` in the injected cases (SW9 = 1), B `pole 2, 0011_0001` (SW10 + SW9 + SW5) or
`0010_0001` (SW9 = 0) (`sim/results/hw_demo_20261130_relay.md:11`, `docs/DEMO_CHECKLIST.md:119`). SW13, SW14, SW15 and
SW3:0 are not in the V line: confirm them by eye (`docs/DEMO_CHECKLIST.md:120`). Read back before every run: board A's
SW4 had an intermittent contact on the bench (operator note, 27 Nov; not in a result file).

### 8.2 Injected cases 1-4 (A SW13 = 1, B SW13 = 1, 12 V bench supply)

Fault source: 'F' on board A (or A's BTNC) puts a 100 ms pulse on A's JC1, which reaches both boards' JC2
(`fpga/demo/basys3_lora_node.sv:12-16`). Run all cases with `python3 tools/demo.py 20`, which prompts for the switches
before each case, or one case at a time with `python3 tools/demo_one.py <case 1-4> <trials> <report.md>`
(`DEMO_HOLD_S=3` gives the operator time to see the lamp) (`docs/DEMO_CHECKLIST.md:48-49,174`). Both tools trigger with
'F' and rearm both boards with 'U' after each trial (`tools/demo.py:61-75`).

| Case | Set (from the base) | Expected per trial | Times (HW-MEASURED 30 Nov, `sim/results/hw_verify_20261130_summary.md:14`) |
|---|---|---|---|
| 1 fault beyond B | A SW9 = 1, B SW9 = 1 | B trips (B's LD0 off), A BLOCKED, A's relay stays closed: **lamp ON**; no LOCKOUT (B is the end of the line) | B decision 36.000 ms; A blocked 10/10 |
| 2 fault between A and B | A SW9 = 1, B SW9 = 0 | A trips: relay clicks open, **lamp OFF**; A sends LOCKOUT, B goes LOCKED (B's LD1 on), B ACKs with status 11 (LKO_UNVERIFIED), 1 attempt | A decision 36.000 ms; relay command -> LOCKOUT 27.000 ms; -> ACK 34.586 ms |
| 3 case 2 + loss | as case 2, then B SW8 = 1 | as case 2, but B drops the first LOCKOUT (no `l` line on B); A retries; ACK after 2 attempts (status 1 = OK_DUP); **lamp OFF** | ACK 64.790 ms, 2 attempts (`sim/results/hw_demo_20261130_relay.md:59-60`) |
| 4 case 1 in the SF6 window | as case 1, SW12 = 1 on BOTH, then BTND on both (relays open: rearm) | B trips, A BLOCKED, **lamp ON** | B decision 76.000 ms |

Case table source: `docs/DEMO_CHECKLIST.md:51-56`. After case 3: B SW8 back to 0. After case 4: SW12 back to 0 on both,
then BTND on both, then rearm (`docs/DEMO_CHECKLIST.md:58-59`). Manual run without the tools: set the switches, rearm
(BTNU on B, then A; lamp ON), press BTNC on A once, watch LEDs / display, rearm again.

### 8.3 Sensed fault S0-S4 (A SW13 = 0, A SW9 = 0, B SW9 = 0; 12 V AC transformer)

Board A's own metering core detects the over-current (CTs -> Teensy -> JA3 -> core IOC / SOC) and starts the window
(`docs/DEMO_CHECKLIST.md:72-76`; `fpga/demo/basys3_lora_node.sv:150-152`); A's JC1 copies the fault to B
(`fpga/demo/basys3_lora_node.sv:153-160`). Run the passive printer `python3 tools/demo_watch.py sensed_<stamp>`
(it never injects or rearms; rearm with BTNU, B then A) (`docs/DEMO_CHECKLIST.md:103-108`). Power-up and first rearm as in
section 7. Rearm after every trial: BTNU on B, then BTNU on A; the lamp must come back ON (`docs/DEMO_CHECKLIST.md:133-135`).

| Step | Action | Expected (every trial) |
|---|---|---|
| S0 healthy | S1 ON (10 ohm, about 1.3 A) for 10 min, then S1 OFF | no F / D lines, lamp ON throughout, no trip |
| S1 overload (SOC), 5 trials | S1 OFF; S3 (5 ohm) ON about 1 s, then OFF | A: F, D 36.000 ms cause SEL, BLOCK seen 0, S OPENING, L, A (ACK, LKO_UNVERIFIED); B: l, S LOCKED; **lamp OFF** |
| S2 short (IOC), 5 trials | S1, S3 OFF; press PB1 (3.3 ohm) about 0.5 s (1 s or less) | as S1 |
| S3 beyond B, 2 trials | B SW9 = 1 (read back); S1 OFF; S3 ON about 1.5 s, then OFF | B: D 36.000 ms SEL, LOCKED; A: D 36.000 ms with BLOCK seen 1, BLOCKED (lamp stays ON), then backup D 471.000 ms, OPENING then LOCKED, no L line; lamp OFF about 0.5 s after S3 ON. Then B SW9 back to 0 |
| S4 link loss, 2 trials | S1 ON; pull the Teensy TX1 -> JA3 link for about 2 s | lamp OFF at once; no printer line on either board; lamp back ON by itself about 5 s after the link returns |

Source: `docs/DEMO_CHECKLIST.md:137-143`. HW result: every step PASS (`sim/results/sensed_demo_hw_20261201.md`).
Press PB1 / S3 deliberately once per trial: a contact of about 3 ms or more inside one 20 ms block counts as a fault
(`docs/DEMO_CHECKLIST.md:145-149`). The printer cannot show the Teensy link, IOC vs SOC, or the core's own relay
state (`docs/DEMO_CHECKLIST.md:104-108`).

### 8.4 Theft (CT bypass) T1 / T2 (sensed switches as 8.3, S1 ON)

| Step | Action | Expected |
|---|---|---|
| T1 neutral bypass, 2 trials | S1 ON (lamp ON); S4 -> BYPASS | lamp OFF within about 0.1 s, stays OFF at least 10 s; NO printer line on A or B (the core trips locally on the current mismatch; nothing goes over the radio). Then S4 -> METER FIRST, then BTNU on A: lamp ON about 1 s later |
| T2 line-CT bypass, 2 trials | as T1 with S5 -> BYPASS, then S5 -> METER | as T1 |

Source: `docs/DEMO_CHECKLIST.md:185-199`. BTNU while S4 or S5 is still in BYPASS restarts the core, which trips again
after its start delay: always switch back to METER first. HW result: 2/2 each PASS
(`sim/results/hw_theft_bolted_20261201.md:28-29`).

### 8.5 Bolted short T3 (1 ohm via PB2, run LAST)

Conditions: sensed switches (A SW13 = 0, A SW9 = 0, B SW9 = 0), FSK only, S1 and S3 OFF, spare T2.5 A fuse at hand,
hands off the load board. Press PB2 once, firmly, 0.5 s or less, release; rearm BTNU on B, then on A.
Expected: as S2 (A: D 36.000 ms SEL, L 27.000 ms after the relay command, ACK 1 attempt LKO_UNVERIFIED; B LOCKED);
lamp OFF; lamp back ON after the rearm (= fuse F1 intact). Stop rule: lamp does not come back ON after a rearm ->
socket OFF, check F1, stop. Never run the beyond-B variant with 1 ohm (about 10 A for 471 ms).
Source: `docs/DEMO_CHECKLIST.md:201-216`. HW result: 5/5 PASS (`sim/results/hw_theft_bolted_20261201.md:30`).

### 8.6 Rearm

- BTNU (or UART 'U') on B first, then on A (`docs/DEMO_CHECKLIST.md:127,134`). Rearm closes the relay command from
  BOOT_OPEN or LOCKED (`rtl/prot_fsm.sv:74`); on board A it is also the metering core's rearm button
  (`fpga/demo/basys3_lora_node.sv:147`).
- After a prot_fsm trip the lamp comes back at once (A's core relay stayed closed) (`docs/DEMO_CHECKLIST.md:134-135`).
- After a core trip (theft, link loss) or the first rearm with A SW13 = 0 the lamp comes back about 1 s after A's BTNU
  (core start delay) (`docs/DEMO_CHECKLIST.md:127-128,195`).
- HW: rearm 'U' -> ARMED within 99 ms (host-side upper bound); a new fault 278-642 us after ARMED was handled normally
  (`sim/results/hw_verify_20261130_summary.md:15`).

### 8.7 Reset

- BTND on a board resets it: relay opens (boot-open, lamp OFF on A), counters clear, radio re-initialises, a new V line
  is printed after init (`fpga/demo/basys3_lora_node.sv:80-91,214`; `rtl/prot_fsm.sv:178`). Rearm afterwards.
- Required after changing SW12 (FPROF) (`docs/DEMO_CHECKLIST.md:40,59`). Recommended after changing the pole switches.
- HW: lamp OFF on A's BTND and during A's JTAG reprogramming until the next rearm, no flicker
  (`sim/results/hw_verify_20261130_summary.md:15`).

## 9. Common problems

### 9.1 Vivado / hw_server does not see a board that is plugged in
A board plugged in BEFORE the desktop login gets a USB access rule for the login screen's user, so hw_server cannot
open its JTAG (the UART still works). Fix: unplug and re-plug that board's USB after logging in
(`docs/DEMO_CHECKLIST.md:91-92`; `sim/results/hw_verify_20261130_summary.md:23-25`).

### 9.2 Programming fails or a board is missing in `-tclargs list`
Restart hw_server before every programming session: `pkill -x hw_server` (program.tcl starts a fresh one). A
long-running hw_server lost board A's JTAG on 27 Nov (`docs/DEMO_CHECKLIST.md:16-17`).

### 9.3 Board silent after a power cycle
The design is volatile (`fpga/demo/program.tcl:1-2`): after any power cycle the board runs its flash image, not this
design (no V line on 'S'). Reprogram (section 2.2).

### 9.4 Lamp stays OFF after a rearm
Check in this order:
1. Was board A rearmed? B's BTNU alone does nothing to the lamp: B drives no load
   (`sim/results/sensed_demo_hw_20261201.md:65-67`).
2. A SW13 = 0 (sensed): the core needs about 1 s after A's BTNU (start delay); wait 3 s
   (`docs/DEMO_CHECKLIST.md:127-129`).
3. A SW13 = 0 but the core cannot close: no Teensy frames (Teensy red LED blinking = program mode: power-cycle the
   PCB), or a DC supply instead of 12 V AC (core reads under-voltage), or S4 / S5 left in BYPASS
   (`docs/DEMO_CHECKLIST.md:97-98,101-102,198-199`). LD0 on with the lamp OFF means exactly this: the protection FSM's
   command is closed but the core holds the relay open (`fpga/demo/basys3_lora_node.sv:188`;
   `docs/DEMO_CHECKLIST.md:106-108`). Fallback: A SW13 = 1 (relay ignores the core) and run the injected cases
   (`docs/DEMO_CHECKLIST.md:169-176`).
4. After BTND or reprogramming, the relay is open until a rearm (section 8.7).
5. After a bolted short: fuse F1 may have blown (`docs/DEMO_CHECKLIST.md:215-216`).

### 9.5 Tool finds only one board / wrong board
The tools identify boards by the pole ID in the V line (`tools/demo.py:43-58`): set SW7:4 (A 0001, B 0010) before
starting. `/dev/ttyUSB*` numbers change on re-plug; the tools do not depend on them.

### 9.6 Wrong cause on a blocked decision
A D line with BLOCK seen = 1 (no trip) shows the previous trip's cause; trust the S line (state BLOCKED) and BLOCK seen
(`sim/results/sensed_demo_hw_20261201.md:118-123`).

### 9.7 Radio re-inits on board A
Handling board A's JB jumpers or antenna can make the radio re-initialise (the canary recovers it without a reflash);
none were seen in hands-off runs (`sim/results/hw_canary_listen_20261127_2040.md`). The demo build does not report the
canary count; use the bring-up build to check (`fpga/demo/basys3_lora_node.sv:272`, `cnt_canary` unused).

### 9.8 SW11 means different things
SW11 = BLK2X in the demo build (W 68 ms) but measurement mode in the bring-up build. Keep it 0 for the demo
(`fpga/demo/basys3_lora_node.sv:20`; `fpga/bringup/basys3_radio_bringup.sv:10`).

## 10. Differences found while cross-checking (RTL/XDC vs comments and the checklist)

| # | Where | Difference | Which is right |
|---|---|---|---|
| 1 | `fpga/demo/basys3_lora_node.sv:27` header says "LD15:12 protection state" | the assignment puts a constant 0 on LD15 and the 3-bit state on LD14:12 (`basys3_lora_node.sv:268`) | the assignment: LD14:12 = state, LD15 off |
| 2 | `docs/DEMO_CHECKLIST.md:53-54` "LD0 off on B", "relay CLICKS OPEN" | LD0 is the protection FSM's relay command; the real relay output on A also needs the core's enable when SW13 = 0 (`basys3_lora_node.sv:188`) | both hold in the injected cases (SW13 = 1); in sensed cases LD0 can be on with the relay open |
| 3 | `docs/DEMO_CHECKLIST.md:55` case 3 gives no ACK status | HW gives status 1 (OK_DUP) in case 3 (`sim/results/hw_demo_20261130_relay.md:59-60`) | HW: OK_DUP. The LOSS switch drops frames after the receive filter, whose duplicate table already holds the first LOCKOUT, so A's retry arrives as a duplicate: B ACKs OK_DUP and prints no `l` line in case 3. In RTL-SIM the loss is on air and the ACK is LKO_UNVERIFIED (`sim/results/hw_demo_20261127_final.md:145-150`) |
| 4 | `docs/DEMO_CHECKLIST.md:2` names `fpga/build/demo/...` | the tested files are shipped in `fpga/bitstreams/` (same md5) | this folder: `fpga/bitstreams/` |
| 5 | `docs/DEMO_CHECKLIST.md:22` `cd LoRa_Node` | this folder is the project root | run every command from the project root |
| 6 | `docs/DEMO_CHECKLIST.md:44` lists SW15, SW14 only as unused | SW2 and SW3 are unused too (`basys3_lora_node.sv:272`) | RTL |
