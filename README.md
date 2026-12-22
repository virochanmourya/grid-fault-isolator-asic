<a id="readme-top"></a>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner.png">
    <img src="docs/assets/banner_light.png" alt="Low-Tension Grid Fault Isolator ASIC: selective fault isolation for low-voltage distribution poles, with the GF180MCU chip layout" width="100%">
  </picture>
</p>

<p align="center">
  <img alt="RTL: SystemVerilog" src="https://img.shields.io/badge/RTL-SystemVerilog-2fbfae?style=flat-square&labelColor=161b22">
  <img alt="PDK: GF180MCU" src="https://img.shields.io/badge/PDK-GF180MCU-2fbfae?style=flat-square&labelColor=161b22">
  <img alt="Flow: LibreLane 3.0.17" src="https://img.shields.io/badge/flow-LibreLane%203.0.17-2fbfae?style=flat-square&labelColor=161b22">
  <a href="docs/VERIFICATION.md"><img alt="HW-tested" src="https://img.shields.io/badge/HW-tested-2fbfae?style=flat-square&labelColor=161b22"></a>
  <a href="LICENSE"><img alt="Licence: Apache-2.0" src="https://img.shields.io/badge/licence-Apache--2.0-8b949e?style=flat-square&labelColor=161b22"></a>
</p>

<p align="center"><b>Click a card to jump to that section</b></p>

<p align="center">
  <a href="#how-it-works"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/readme/nav_how_it_works.png"><source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/nav_how_it_works.webp"><img src="docs/assets/readme/nav_how_it_works_light.webp" alt="Go to: How it works (poles, radio, 36 ms trip)" width="32%"></picture></a>
  <a href="#physical-design-the-gf180mcu-chip"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/readme/nav_physical_design.png"><source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/nav_physical_design.webp"><img src="docs/assets/readme/nav_physical_design_light.webp" alt="Go to: Physical design (GF180 chip, RTL to GDSII)" width="32%"></picture></a>
  <a href="#pcb-and-hardware"><picture><source media="(prefers-reduced-motion: reduce)" srcset="docs/assets/readme/nav_pcb.png"><source media="(prefers-color-scheme: dark)" srcset="docs/assets/readme/nav_pcb.webp"><img src="docs/assets/readme/nav_pcb_light.webp" alt="Go to: PCB and hardware (board, FPGA tests, 3D view)" width="32%"></picture></a>
</p>

When a wire faults on a street's power line today, the protection at the transformer cuts the whole line, and a
crew searches for the fault pole by pole. Here, a small node on each pole measures the current, the poles agree by
radio within 36 ms which one should cut the power, and only the two poles at the fault open: the line stays on up
to the fault instead of going dark from the transformer.

**It is also an energy meter.** The same node measures power and energy, detects when someone bypasses the meter to steal
power, and cuts the supply. [See how it works and when it trips](#energy-metering-and-theft-detection).

The node is written in SystemVerilog, tested on two FPGA boards with a real metering PCB, and signed off as a
GF180MCU chip.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/concept_dark.png">
    <img src="docs/assets/concept_light.png" alt="Today one fault darkens the whole line; with smart poles the two poles next to the fault agree by radio, one trips, the next locks out, and the line stays on up to the fault; re-feeding the spans past it from a second supply, as in the grid demo: closing the tie is a utility action, and the pole CLOSE command is future work, not in the RTL" width="100%">
  </picture>
</p>

<p align="center">
  <b>36 ms</b> trip decision &nbsp;·&nbsp; <b>0 / 28 200</b> protection frames lost in 2 h &nbsp;·&nbsp;
  <b>9 / 9</b> timing corners met &nbsp;·&nbsp; <b>2.0 × 2.0 mm</b> chip
</p>

## The problem

On a low-voltage (LT) distribution line, one fault (a fallen wire, a short at a house connection) usually trips the
protection at the transformer, and every customer on the line loses power. Finding the faulted span is then slow and
manual: a crew patrols the line pole by pole. To cut off only the faulted section, automatically, each pole has to
know whether the fault is in front of it or behind it, and for that the poles have to talk to each other.

## What it does

- **Measures at every pole.** Current sensors and a voltage divider are sampled 6400 times a second. The node
  works out current, power and energy, and spots over-current: a sudden spike, or a current that stays too high for
  20 ms.
- **Decides by radio which pole cuts the power.** Each pole that sees the fault tells the pole before it "the fault
  is past me, stay on" (a BLOCK message). The pole that hears no BLOCK from further down the line is the one closest
  to the fault: it opens its relay, the switch that cuts the power.
- **Cuts the fault off from both sides.** That pole tells the next pole down to open too (a LOCKOUT); it opens, stays
  open and confirms. Poles further up stay on, and open only as a backup (after 471 ms) if the nearest pole fails.
- **Doubles as an energy meter.** The same node measures power and energy. If someone bypasses the meter to steal power,
  it detects that and cuts the supply.
- **Runs its own radio.** The design drives an off-the-shelf LoRa (long-range) radio module directly: a fast mode for protection
  messages, a long-range mode for meter traffic, and a reset if the radio ever loses its settings.
- **Is one design in two forms:** two FPGA boards with a real metering PCB and relay, and a 2.0 × 2.0 mm chip with
  its own built-in ID.

## Where it's useful

Intended uses; so far the node has been tested on a bench only.

- **Low-voltage distribution lines**, so that a fault opens only the poles next to it instead of the whole line.
- **Faster fault finding** for utilities: the pole that opened marks where the fault is.
- **Energy metering at every pole**, from the same measurements the protection uses.
- **Theft detection:** current drawn around the meter's sensor is detected, and the supply is cut.
- **Campus and microgrid networks** that run their own low-voltage lines.
- **A small single-chip node for many poles**, each chip with its own ID burned into tiny on-chip fuses.

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## How it works

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/architecture_dark.png">
    <img src="docs/assets/architecture_light.png" alt="Four steps: 1 Sense current and voltage, 2 Detect over-current or theft, 3 Agree with the neighbour poles by radio (BLOCK, LOCKOUT, ACK) in 36 ms, 4 Isolate: the relay opens. The same SystemVerilog runs on two Basys 3 FPGA boards and as a GF180MCU chip" width="100%">
  </picture>
</p>

**Selective trip.** A fault current flows through every pole between the transformer and the fault, and through none
beyond it. Each pole that sees it listens for 36 ms, in turns, for a BLOCK from its downstream neighbour; the pole
that hears none is the last one before the fault, and it trips.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/protection_timeline.png">
    <img src="docs/assets/protection_timeline_light.png" alt="Measured protection timeline for the two fault positions" width="92%">
  </picture>
</p>

The figure shows the two cases measured on the two-board bench: a fault between the poles (A trips, B is locked out),
and a fault beyond B (B trips, A is blocked and trips only as backup).

**Design evolution.** The RTL now handles message framing (`lora_frame_tx`, `lora_frame_rx`), CRC checking and radio
control (`sx127x_ctl`), and retries (`lora_node`). The radio and protection path runs without a processor on both
the FPGA and the chip. The Teensy is the only microcontroller left, and it samples the sensors.
[Before and after](docs/HOW_IT_WORKS.md#design-evolution).

**Read more →** [docs/HOW_IT_WORKS.md](docs/HOW_IT_WORKS.md): the block diagram of a pole node, the message
sequence, the radio settings and the timing of the 36 ms window.

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## Energy metering and theft detection

**The node that protects the line is also an energy meter.** The same board and the same RTL do both jobs.

- **Metering:** it samples voltage and current 6400 times a second, works out voltage, current and power every 20 ms, and
  adds the energy up over time.
- **Theft detection:** one sensor measures the current going out on the line, a second measures the current coming back
  on the neutral. Normally they match. If someone wires around the meter to steal power, they stop matching.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/theft_detection_dark.png">
    <img src="docs/assets/theft_detection_light.png" alt="Left, normal use: the line and neutral sensors see the same current, so the power stays on. Right, meter bypassed: the line sensor reads 869 mA and the neutral sensor 460 mA, a difference of 409 mA, so the relay opens" width="92%">
  </picture>
  <br><sub>The bypass readings (869 mA and 460 mA) are from the 12 V bench, 18 Nov 2026.</sub>
</p>

### When it counts as theft

The supply is cut when the two currents differ by more than the threshold, for long enough:

| Setting | Default value |
|---|---|
| **Threshold** | **20 % of the line current, or 200 mA, whichever is larger** |
| **How long it must last** | **60 ms** (3 readings of 20 ms in a row) |
| **What happens** | The relay opens and stays open until someone rearms it on site |

The 60 ms wait and the 200 mA minimum keep short spikes and small sensor errors from cutting the power. All three numbers
are registers in the metering core, not fixed logic.

| Line current | Difference needed to trip |
|---|---|
| 0.5 A | 200 mA |
| 1 A | 200 mA |
| 5 A | 1 A |
| 10 A | 2 A |

**Tested on the bench:** bypassing the neutral sensor and bypassing the line sensor were each tried twice at 12 V AC. The
relay opened and stayed open all 4 times ([results](sim/results/hw_theft_bolted_20261201.md)).

**What it does not catch:** a theft too small to pass the threshold, a bypass around both sensors at once, or physical
tampering such as opening the case or using a magnet. A theft trip is local: it is not reported to other poles or to the utility yet.

**Where it is in the RTL:** [fault_detect.sv](rtl/metering_core_copy/fault_detect.sv) (line and neutral comparison),
[mc_pkg.sv](rtl/metering_core_copy/mc_pkg.sv) (default values, lines 258-260),
[energy_acc.sv](rtl/metering_core_copy/energy_acc.sv) (energy counter).

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## Interactive grid demo

<p align="center">
  <a href="https://virochanmourya.github.io/grid-fault-isolator-asic/demo/"><img alt="Try the interactive grid demo" src="https://img.shields.io/badge/%E2%96%B6%20Try%20the%20interactive%20grid%20demo-2fbfae?style=for-the-badge"></a>
  <br>
  <sub>Drop a tree on a line and watch the pole nodes isolate it, in slow motion. The protection logic and timings are the RTL's (the same RTL runs on the FPGA boards and the GF180 chip): trip at 36 ms, LOCKOUT 27 ms later, ACK 34.586 ms after the trip, backup trip at 471 ms (timings for TDMA turn 1). The power model is the intended field design (future work), closing a tie switch is a utility action, and the control-centre CLOSE command is future work (a new radio command, not in the RTL).</sub>
</p>

<p align="center">
  <a href="https://virochanmourya.github.io/grid-fault-isolator-asic/demo/">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/assets/grid_demo.png">
      <img src="docs/assets/grid_demo_light.png" alt="Screenshot of the interactive grid demo 72 ms into a fault on S9: P9 tripped 36 ms after its window start (flag TRIP 36.155 ms) and sent its LOCKOUT; P10 locked out by that LOCKOUT (flag LOCKED OUT), its ACK on the way back to P9; P10, P11 and P12 open with no line power on either side of their relays, nodes on battery (field design, future work); P7 and P8 flagged BLOCKED and still closed, feeding S7 and S8 from TR-B; the control-centre box notes that the tie is a utility action and the pole CLOSE is future work" width="92%">
    </picture>
  </a>
</p>

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## Physical design: the GF180MCU chip

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chip_layout.png">
    <img src="docs/assets/chip_layout_light.png" alt="lora_pole_chip layout with the core, pad ring, eFuse bank and 5 V VPP section labelled, and a 30 by 30 micrometre inset of the core showing standard cells and routing" width="100%">
  </picture>
  <br>
  <sub>Rendered from the signed-off GDS with KLayout (full hierarchy); colours adapted from the GF180 PDK for contrast. <a href="docs/SILICON.md#unstyled-klayout-view">Unstyled view</a> · <a href="docs/assets/src/render_chip.py">script</a></sub>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chip_efuse_bank.png">
    <img src="docs/assets/chip_efuse_bank_light.png" alt="eFuse ID bank: 24 fuses inside the core, shown in two halves" width="92%">
  </picture>
  <br>
  <sub>The eFuse ID bank: 24 one-time fuses that hold the chip's pole ID, so every pole on the line has its own address.</sub>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chip_vpp_section.png">
    <img src="docs/assets/chip_vpp_section_light.png" alt="5 V VPP pad section: brk5, DVSS, VPP, DVDD5, brk5" width="56%">
  </picture>
  <br>
  <sub>The 5 V VPP pad section: break cells isolate the 5 V fuse-programming supply from the 3.3 V pad ring.</sub>
</p>

`lora_pole_chip` is the same pole node, taken all the way to a finished chip layout with the open-source LibreLane
3.0.17 flow on the GF180MCU process: 2.001 × 2.001 mm, 20 MHz, 34 875 standard cells. It passes every sign-off
check, with a few accepted waivers listed in [docs/SILICON.md](docs/SILICON.md#accepted-waivers).

### Sign-off at a glance

| Sign-off (run full16) | Result |
|---|---|
| Die size | 2.001 × 2.001 mm |
| Standard-cell count | 34 875 |
| Clock frequency | 20 MHz |
| Worst setup / hold slack | +5.181 ns / +0.149 ns, timing met in 9 / 9 corners |
| Clock skew (typical corner) | 0.669 ns (rising edges), 0.753 ns (falling edges) |
| Power, default activity (typical) | 27.85 mW |
| Power, simulated activity (typical) | [27.89 mW](docs/THERMAL.md#activity-annotated-power) |
| Junction temperature (estimate, 70 °C ambient) | [70.99 °C, ff power bound](docs/THERMAL.md#junction-temperature-estimate) |
| Worst IR drop (typical corner, vectorless) | 0.20 mV on VDD, 0.33 mV on VSS |
| DRC / LVS / antenna / XOR | 0 / clean / 0 / 0, with the [documented waivers](docs/SILICON.md#accepted-waivers) |

See [every PD stage with its numbers, problems and fixes](sim/results/gf180_chip_stages.md).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chip_signoff.png">
    <img src="docs/assets/chip_signoff_light.png" alt="Sign-off: setup and hold slack for all nine corners, and clean checks" width="92%">
  </picture>
</p>

**How hot does it get?** I replayed a 27.35 ms gate-level simulation of the signed-off chip through OpenSTA to get
power from real switching activity (27.89 mW, typical corner), then modelled the die and package in HotSpot. Inside a
sun-heated pole box at 70 °C, the junction settles at about 71 °C, far below the 125 °C corner that timing was closed
at, and the whole die varies by only 0.13 K. About 47 % of the power goes to the clock network, so clock gating is
the next optimisation.

<p align="center">
  <a href="docs/THERMAL.md">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="docs/assets/chip_thermal_map.png">
      <img src="docs/assets/chip_thermal_map_light.png" alt="Calculated die temperature at 70 °C ambient: peak 71.067 °C near the centre of the digital core, minimum 70.941 °C, a 0.127 K spread; click for the full thermal analysis" width="92%">
    </picture>
  </a>
  <br><sub>Calculated die temperature at 70 °C ambient (estimate from a package proxy; chip not fabricated). Click the map for the full thermal analysis.</sub>
</p>

<p align="center"><b><a href="docs/THERMAL.md">Thermal analysis →</a></b> method, inputs and results · model files and scripts: <a href="asic/thermal/">asic/thermal/</a></p>

**A built-in ID for every chip.** Every pole needs its own address. The chip carries a bank of 24 eFuses, tiny links
that are blown once and stay blown, holding that ID. The ID is read at every reset and can be written only through
a deliberate command sequence on the serial port. Blowing a fuse needs 5 V, so the chip has a separate, isolated 5 V
pad section for it.

**Project status.** The chip is signed off, not fabricated: no silicon exists. The fuse bank and its read path are
verified in SPICE, layout checks and gate-level simulation, but programming (the fuse blow itself) is not verified;
that needs silicon.

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

### Package (concept): LTGFI-180, QFN-40

<p align="center">
  <a href="https://virochanmourya.github.io/grid-fault-isolator-asic/chip3d/"><img src="docs/assets/readme/chip_package_hero_3d_link.png" alt="LTGFI-180 in a black QFN-40 package with its top marking and pin-one dot. Click to open the interactive 3D model." width="92%"></a>
  <br><sub>Concept package render: chip signed off, not fabricated.</sub>
  <br><sub>Click the image for the interactive 3D model.</sub>
</p>

<p align="center">
  <a href="docs/assets/chip_package_cutaway.png"><img src="docs/assets/chip_package_cutaway.png" alt="Package cutaway showing the die, gold bond wires, perimeter leads and exposed ground pad" width="49%"></a>
  <a href="docs/assets/chip_package_bottom.png"><img src="docs/assets/chip_package_bottom.png" alt="Package underside showing the perimeter leads and the square exposed pad" width="49%"></a>
  <br><sub>Concept package renders: chip signed off, not fabricated. Click a picture to open it full size.</sub>
</p>

LTGFI-180 is the package concept for `lora_pole_chip`, a 6 × 6 mm QFN-40 with 0.5 mm lead pitch. The five DVSS
pads are down-bonded to the exposed pad (GND), and the 31 perimeter lead bonds have no crossings in top view.

<p align="center"><a href="https://virochanmourya.github.io/grid-fault-isolator-asic/chip3d/"><b>Rotate the package in 3D →</b></a> (tap a pin for its signal) · Pinout, bonding plan and geometry in <a href="docs/PACKAGE.md">docs/PACKAGE.md</a></p>

**Read more →** [docs/SILICON.md](docs/SILICON.md): sign-off numbers, the eFuse bank and its 5 V pad section, and the
accepted waivers.

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## PCB and hardware

Two Basys 3 FPGA boards, each with an SX1278 LoRa radio, run the same design. Board A carries the metering PCB
(current sensors, voltage divider, a Teensy sampling front end and a relay switching a 12 V lamp); board B is the
next pole down the line. Every hardware test passed: injected and sensed faults, a 1 Ω bolted short, meter-bypass
theft and loss of the meter link.

**Tested on a load board at 12 V AC, not mains.** A 230 V → 12 V AC isolation transformer feeds board A's metering
PCB. Power resistors switched through the real current sensors (CTs) and voltage divider make the real
over-currents, a 1 Ω bolted short (about 10 A) and CT-bypass theft; a 12 V lamp shows whether the relay is closed.

<p align="center">
  <picture><source media="(prefers-color-scheme: dark)" srcset="docs/assets/pcb_photos.webp"><img src="docs/assets/pcb_photos_light.webp" alt="Three photos of board A as built: the whole board from above with the Teensy 4.0 and the Ra-02 radio docked; a close-up of the relay, fuse holder and screw terminal; a close-up of the docked Teensy and Ra-02" width="92%"></picture>
  <br><sub>Board A as built (photos, background replaced). Top: the whole board with the Teensy and the radio docked. Bottom: the relay and fuse; the Teensy 4.0 and the Ra-02 LoRa radio.</sub>
</p>

<p align="center">
  <a href="https://virochanmourya.github.io/grid-fault-isolator-asic/pcb3d/"><img src="docs/assets/pcb_3d_turntable.gif" alt="The metering PCB model turning once around, 3D render from the design files. Click to open the interactive 3D model." width="60%"></a>
  <br><a href="https://virochanmourya.github.io/grid-fault-isolator-asic/pcb3d/"><b>Rotate the board in 3D →</b></a> (tap a part for its value, type and rating) · 3D files and close-ups: <a href="hardware/3d/">hardware/3d/</a> (KiCad project, Blender scene, STEP, GLB, STL)
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/pcb_copper.png">
    <img src="docs/assets/pcb_copper_light.png" alt="Copper side of the smart-meter PCB as milled, viewed from below, 130 by 100 millimetres, rendered from the lab Gerber files" width="45%">
  </picture>
  <a href="docs/assets/pcb_3d_annotated_kicad.png"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/pcb_3d_annotated_kicad.png">
    <img src="docs/assets/pcb_3d_annotated_kicad_light.png" alt="Assembly reference: KiCad 3D render of the metering PCB from the parts side with a callout for every part, colour-coded by type (electrolytic and ceramic capacitors, resistors, diodes, fuse, relay, MOSFET, modules, connectors), each with its reference and fitted value" width="53%">
  </picture></a>
  <br><sub>Left: the copper side as milled. Right: assembly reference, every part with its fitted value (KiCad 3D render from the design files; click for full size).</sub>
</p>

**Why there's an empty ESP32 dock.** The PCB was designed and milled for a version that used an ESP32 to run the radio.
Moving the radio into the RTL came later and took the processor out of the protection path. Instead of milling a new
board, the dock was reused: six jumper leads from the FPGA plug into it, and its tracks carry SPI, reset and DIO0
to the Ra-02.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/assets/hw_tests.png">
    <img src="docs/assets/hw_tests_light.png" alt="Hardware tests: trials passed per case" width="88%">
  </picture>
</p>

<p align="center">
  <a href="hardware/wiring/WIRING.md"><picture>
    <source media="(prefers-color-scheme: dark)" srcset="hardware/wiring/assembly_parts_side_thumb.png">
    <img src="hardware/wiring/assembly_parts_side_thumb_light.png" alt="Assembly and wiring drawing of the metering PCB, parts side: every part in place with its reference and as-built value; opens the step-by-step wiring guide" width="380">
  </picture></a>
</p>

**Build and wire it yourself:** [assembly and wiring drawing](hardware/wiring/WIRING.md) · [component list](hardware/bom.md) · [Gerbers](hardware/pcb/)

**Read more →** [docs/HARDWARE.md](docs/HARDWARE.md): the load board, every test case, the measured timings and the 2 h radio soak.
The board itself: [hardware/](hardware/README.md) (Gerber files, assembly and wiring drawing, pin tables, component list, load board).

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## Verification

Every number on this page comes from a result file in the repository. On the boards, [every hardware test
passed](docs/VERIFICATION.md#hardware-tests) and the [2 h radio soak](sim/results/hw_soak_20261127_1459.md) lost 0
of 28 200 protection frames each way. In simulation, the [RTL regression](docs/VERIFICATION.md#rtl-simulation)
passes 27 / 27, and the [signed-off netlist](docs/VERIFICATION.md#gate-level-simulation) passes its gate-level tests
with 0 timing violations. The chip's [sign-off reports](asic/gf180_chip/signoff/full16/reports/) show timing met in
all 9 corners and clean DRC, LVS and antenna checks. The one thing not verified is eFuse programming, which needs
silicon. Every result with its evidence file: **[docs/VERIFICATION.md](docs/VERIFICATION.md)**.

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## Repository layout

```
rtl/       shared SystemVerilog: radio driver, frames, protection FSM, node core,
           metering-core copy, chip-only core
fpga/      Basys 3 tops, constraints, build scripts, the 4 hardware-tested bitstreams
asic/      GF180 chip flow, signed-off results, eFuse bank (SPICE, layout, views)
tb/        self-checking testbenches, SX127x radio model, eFuse model
sim/       regression, lint and gate-level scripts; results/ = every result file
tools/     Python host tools over the boards' USB-UARTs (demo, soak, bring-up)
model/     Python packet / timing model and test vectors
firmware/  Teensy 4.0 front-end sketch
hardware/  metering PCB: Gerber files, assembly and wiring drawing, component list, load board
docs/      how it works, hardware, silicon, verification, reproduction, README figures
```

## Tech stack

SystemVerilog · AMD Vivado 2026.1 (synthesis, xsim) · Verilator 5.044 and Yosys 0.62 (lint) · LibreLane 3.0.17
(OpenROAD, Magic, Netgen, KLayout) · GF180MCU PDK · ngspice · Python (host tools, models) · Teensy 4.0 · SX1278 /
Ra-02 · Basys 3 (Artix-7) · KiCad 10 · Blender 5.1.2 (Cycles) · pcb2blender 2.17.5

## Reproduce it

```
bash sim/run_all.sh                                        # RTL regression + lint
vivado -mode batch -source fpga/demo/build.tcl -tclargs A  # demo bitstream, board A
asic/gf180_chip/run.sh <run tag>                           # GF180 chip flow
```

Requirements, environment variables, flashing, gate-level simulation and the shipped bitstream checksums:
**[docs/REPRODUCE.md](docs/REPRODUCE.md)**. Operating the boards: [docs/FPGA_GUIDE.md](docs/FPGA_GUIDE.md).
All documents: [docs/README.md](docs/README.md).

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## Limitations and next steps

What the design does not do yet. Each item links to the reason and the planned fix.

- [**A second fault on a back-fed line**](docs/LIMITATIONS.md#second-fault-on-a-back-fed-line) can trip the wrong poles, because each
  node's upstream and downstream roles are fixed.
- [**Power past the fault**](docs/LIMITATIONS.md#restoring-healthy-sections) is not restored by the nodes. It needs a utility tie switch,
  and a remote close command that is future work.
- [**Two transformers can end up in parallel**](docs/LIMITATIONS.md#two-sources-in-parallel) after a local rearm: there is no voltage or
  sync check before a relay re-closes.
- [**A stuck relay opens too many poles**](docs/LIMITATIONS.md#backup-trip-timing): the backup time is graded the wrong way, so all
  poles above the stuck one open together instead of only the next one.
- [**Longer lines and weak faults**](docs/LIMITATIONS.md#pole-coordination) can open more poles than needed: poles 1 and 5 share a radio
  time slot, and the slots tolerate only about 5.6 ms of difference in detection time.
- [**Radio messages are not signed**](docs/LIMITATIONS.md#unsigned-radio-messages), so a forged message could open a healthy pole. This
  version is for the lab only.
- [**Only one board has sensors**](docs/LIMITATIONS.md#one-board-with-sensors), so the second board gets its fault signal by wire. All
  protection messages still go by radio.
- [**Radio range is untested**](docs/LIMITATIONS.md#radio-range): the antennas were about 60 cm apart on the bench.
- [**One supply feeds everything**](docs/LIMITATIONS.md#power-supply), so a node goes down in a power cut. A field version needs battery
  backup and a line-fed relay coil.
- [**The chip is not fabricated**](docs/LIMITATIONS.md#not-fabricated), so eFuse programming is unverified, and one waiver must be cleared
  before tape-out.
- [**Metering data stays on the chip**](docs/LIMITATIONS.md#telemetry): the telemetry UART is not bonded out.

**Read more →** [docs/LIMITATIONS.md](docs/LIMITATIONS.md): every limitation with its cause in the RTL or hardware, and
the next step.

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>

## Author

**Virochana N Mourya** · [LinkedIn](https://www.linkedin.com/in/virochanmourya) · open to physical design internships

This began as a final-year group project at BMS College of Engineering, Bengaluru. The RTL, the FPGA bring-up, the
GF180MCU physical design, the metering PCB and the documentation in this repository are my work.

## Acknowledgements

Thanks to the people who helped with this project:
- [**Vineeth H M**](https://www.linkedin.com/in/vineeth-h-m-041754366/), for his help with the hardware

## Licence

Apache-2.0, see [LICENSE](LICENSE). The PCB design files in [hardware/pcb/](hardware/pcb/README.md) are under
CERN-OHL-P-2.0, see [hardware/LICENSE](hardware/LICENSE). The chip files contain GF180MCU PDK cells, also under the
Apache License 2.0; see [NOTICE](NOTICE).

<p align="right"><a href="#readme-top"><img src="docs/assets/readme/back_to_top.png" alt="Back to top" width="130"></a></p>
