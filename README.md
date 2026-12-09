<p align="center">
  <img src="docs/assets/banner.png" alt="LoRa Pole Node: selective fault isolation for low-voltage distribution poles, with the GF180MCU chip layout" width="100%">
</p>

<p align="center">
  <img alt="RTL: SystemVerilog" src="https://img.shields.io/badge/RTL-SystemVerilog-2fbfae?style=flat-square&labelColor=161b22">
  <img alt="PDK: GF180MCU" src="https://img.shields.io/badge/PDK-GF180MCU-2fbfae?style=flat-square&labelColor=161b22">
  <img alt="Flow: LibreLane 3.0.17" src="https://img.shields.io/badge/flow-LibreLane%203.0.17-2fbfae?style=flat-square&labelColor=161b22">
  <img alt="Vivado 2026.1" src="https://img.shields.io/badge/Vivado-2026.1-8b949e?style=flat-square&labelColor=161b22">
  <img alt="FPGA: Basys 3" src="https://img.shields.io/badge/FPGA-Basys%203-8b949e?style=flat-square&labelColor=161b22">
  <img alt="Radio: SX1278" src="https://img.shields.io/badge/radio-SX1278-8b949e?style=flat-square&labelColor=161b22">
  <a href="docs/VERIFICATION.md"><img alt="sign-off: clean" src="https://img.shields.io/badge/sign--off-clean-2fbfae?style=flat-square&labelColor=161b22"></a>
  <a href="docs/VERIFICATION.md"><img alt="HW-tested" src="https://img.shields.io/badge/HW-tested-2fbfae?style=flat-square&labelColor=161b22"></a>
  <a href="LICENSE"><img alt="Licence: MIT" src="https://img.shields.io/badge/licence-MIT-8b949e?style=flat-square&labelColor=161b22"></a>
</p>

**A protection node for low-voltage distribution poles, written as RTL.** When a line fault happens, neighbouring
poles exchange a few radio messages so that only the pole nearest the fault opens its relay; the decision comes
36 ms after the fault is detected.
The same SystemVerilog runs on two FPGA boards tested on real hardware, and is signed off as a GF180MCU chip.

## The problem

On a low-tension (LT) distribution feeder, one fault (a fallen conductor, a short at a service connection) usually
trips the protection at the transformer, and every customer on the feeder loses supply. Finding the faulted span is
then slow and manual: a crew patrols the line pole by pole. Isolating only the faulted section, automatically, needs
each pole to know whether the fault is in front of it or behind it, and that needs the poles to talk to each other.

## What it does

- **Measures and detects at every pole.** Current transformers and a voltage divider feed a Teensy 4.0 ADC front end
  (6400 samples/s); the metering core computes RMS, power and energy, and flags instantaneous over-current (IOC, two
  consecutive samples over the threshold) and sustained over-current (SOC, one 20 ms RMS block).
- **Decides who trips, by radio.** Every pole that sees the fault opens a 36 ms TDMA window and sends a BLOCK to its
  upstream neighbour. A pole that hears no BLOCK from downstream is the one nearest the fault: it trips.
- **Isolates both sides of the fault.** The tripping pole sends a LOCKOUT downstream; that pole opens, stays locked
  out and acknowledges. Upstream poles stay closed and trip only as backup (471 ms) if the nearest pole fails.
- **Drives the radio from RTL.** `sx127x_ctl` talks to the SX1278 (Ra-02) over SPI: FSK at 50 kb/s for protection,
  LoRa SF7 for meter and controller traffic, an SF6 / SF7 fallback profile, and self-checks that re-initialise the
  radio if it loses its registers.
- **Is one design in two forms:** two Basys 3 boards with a real metering PCB and relay, and a 2.001 × 2.001 mm
  GF180MCU chip with its own 24-fuse eFuse ID bank.

<!-- GIF: docs/assets/demo.gif — the trip moment on the two-board bench (15-30 s, about 12 fps) -->

## Highlights

| | Result | How it was measured |
|---|---|---|
| Selective trip decision | **36.000 ms** after detection, in every trial (76.000 ms with the SF6 fallback window) | HW-MEASURED, board µs counters |
| LOCKOUT acknowledged | **34.586 ms** after the trip, first attempt | HW-MEASURED |
| Backup trip (pole blocked, fault persists) | **471.000 ms** | HW-MEASURED |
| Protection radio link, 2 h soak | **0 of 28 200** FSK frames lost, each way | HW-MEASURED |
| Hardware fault tests | **every trial passed**: injected, sensed SOC / IOC on 12 V AC, 1 Ω bolted short, CT-bypass theft, link loss | HW-MEASURED / HW-OBSERVED |
| RTL regression | **27 / 27** PASS (unit, 2- and 5-node line, sensed, lint) | RTL-SIM |
| Chip timing at 20 MHz | **9 / 9** corners met; worst setup **+5.181 ns**, worst hold **+0.149 ns** | SIGN-OFF |
| Chip physical checks | DRC **0**, LVS **clean**, antenna **0**, XOR **0**, IR drop **0.20 mV** | SIGN-OFF |

The evidence file behind each result is listed in [docs/VERIFICATION.md](docs/VERIFICATION.md).

## How it works

```mermaid
flowchart LR
    TE["CTs + divider<br/>Teensy 4.0 ADC<br/>6400 samples/s"] -- "UART" --> MC
    subgraph RTL["Pole node RTL (Basys 3 or GF180MCU chip)"]
        MC["Metering core<br/>RMS, energy<br/>IOC / SOC"] --> PF["Protection<br/>FSM"]
        PF <--> LN["LoRa node<br/>core, TDMA"]
        LN <--> SX["sx127x_ctl<br/>SPI driver"]
    end
    PF --> RL["Relay"]
    SX <--> RF["SX1278<br/>radio"]
    RF <-. "BLOCK<br/>LOCKOUT<br/>ACK" .-> NB["Neighbour<br/>poles"]
    classDef accent fill:#2fbfae,stroke:#2fbfae,color:#0d1117
    class PF,LN accent
```

**Selective trip.** A fault current flows through every pole between the transformer and the fault, and through none
beyond it. Each pole that sees it listens for 36 ms, in TDMA slots, for a BLOCK from its downstream neighbour; the
pole that hears none is the last one before the fault, and it trips.

```mermaid
flowchart LR
    TX["Feeder<br/>transformer"] --- U["Upstream pole<br/>BLOCKED: stays closed"]
    U --- A["Pole A<br/>TRIPS"]
    A --- F{{"fault"}}
    F --- B["Pole B<br/>LOCKED OUT"]
    B --- H["Rest of the line"]
    A -. "BLOCK" .-> U
    A -. "LOCKOUT" .-> B
    classDef trip fill:#f0883e,stroke:#f0883e,color:#0d1117
    classDef lock fill:#2fbfae,stroke:#2fbfae,color:#0d1117
    classDef fault fill:#0d1117,stroke:#f0883e,color:#f0883e
    class A trip
    class B lock
    class F fault
```

**Lockout.** The tripping pole then sends a LOCKOUT to its downstream neighbour, which opens and stays open until it
is rearmed, so the faulted span is cut off from both sides. A pole that only received a LOCKOUT never forwards it.
**Backup trip.** An upstream pole that heard a BLOCK stays closed, but if the fault is still there after its backup
time (471 ms on the bench) it trips anyway.

```mermaid
sequenceDiagram
    participant U as Upstream pole
    participant A as Pole A
    participant B as Pole B (downstream)
    Note over U,B: Fault between A and B: U and A carry the fault current, B does not
    A->>U: BLOCK (in A's TDMA slot)
    Note over U: BLOCK heard: stays closed, backup trip only if the fault persists
    Note over A: no BLOCK from B within W = 36 ms: trip at 36.000 ms
    A->>B: LOCKOUT (27.000 ms after the trip)
    Note over B: relay opens, locked out until rearm
    B-->>A: ACK (A receives it 34.586 ms after the trip)
```

<p align="center">
  <img src="docs/assets/protection_timeline.png" alt="Measured protection timeline for the two fault positions" width="92%">
</p>

The figure shows the two cases measured on the two-board bench: a fault between the poles (A trips, B is locked out),
and a fault beyond B (B trips, A is blocked and trips only as backup). The LOCKOUT is delayed by the relay's release
time plus a per-pole turn offset, so that poles that trip together do not transmit at the same moment.

## Hardware

Two Basys 3 boards, each with an SX1278 (Ra-02) module, run the same RTL. Board A carries the metering PCB (CTs,
voltage divider, Teensy front end, relay driving a 12 V lamp load); board B is the downstream pole.

<!-- PHOTO: two-board bench setup (both Basys 3 boards, Ra-02 modules, load board with the lamp) -->
<!-- PHOTO: populated PCB -->

<p align="center">
  <img src="docs/assets/pcb_copper.png" alt="Copper side of the smart-meter PCB, rendered from the v5 Gerber files" width="80%">
</p>

<p align="center">
  <img src="docs/assets/hw_tests.png" alt="Hardware tests: trials passed per case" width="88%">
</p>

Tested on hardware:

- **Injected faults**, four cases × (20 + 10) trials: fault beyond B, fault between A and B, the same with every other
  frame dropped (the LOCKOUT is retried and ACKed at 64.790 ms), and the SF6 fallback window (76.000 ms).
- **Sensed faults on 12 V AC** through the real CTs: healthy for 10 min (no trips), sustained over-current (SOC) 5/5,
  instantaneous over-current (IOC) 5/5, fault beyond B with a backup trip 2/2, meter-link loss 2/2.
- **1 Ω bolted short** (about 10 A) 5/5, tripped selectively with the board fuse intact.
- **CT-bypass theft** on the neutral CT and on the line CT, 2/2 each: the meter opens the relay and stays open.
- **Rearm, reset and recovery** on both boards, and boot-open: the relay stays open after any reset until rearmed.

<p align="center">
  <img src="docs/assets/soak.png" alt="Two-hour radio soak: frames lost per channel" width="88%">
</p>

The 2 h soak ran on the shipped bring-up bitstreams: 141 cycles of 200 frames per channel and direction. The FSK
protection channel lost nothing; LoRa SF7 lost 0.057 % and 0.124 %, with no radio re-initialisation.

## Silicon (GF180MCU)

<p align="center">
  <img src="docs/assets/chip_layout.png" alt="lora_pole_chip layout with the core, pad ring, eFuse bank and 5 V VPP section labelled" width="78%">
</p>

`lora_pole_chip` is the same pole node, taken from RTL to a signed-off GDS with the open-source LibreLane 3.0.17 flow
on the GF180MCU PDK: 2.001 × 2.001 mm, 20 MHz, 34 875 standard cells, 34.1 mW (typical corner), a 3.3 V
`gf180mcu_fd_io` pad ring, and the protection, radio and metering logic of the FPGA build with straps in place of the
board switches.

<p align="center">
  <img src="docs/assets/chip_signoff.png" alt="Sign-off: setup and hold slack for all nine corners, and clean checks" width="92%">
</p>

**The eFuse ID bank.** Each chip needs a unique pole ID, so the design has its own 24-fuse bank (`efuse_bank24`, own
layout around the PDK fuse cell), read at reset and programmed only through a UART command sequence. Blowing a fuse
needs about 5 V on VPP, and a 5 V pin on a 3.3 V pad ring would forward-bias the pad's ESD diode into the 3.3 V
supply. So the south side of the ring has its own section, `brk5 | DVSS | VPP | DVDD5 | brk5`: the break cells cut
the ring supplies and leave an isolated 5 V net for VPP.

<p align="center">
  <img src="docs/assets/chip_vpp_section.png" alt="5 V VPP pad section: brk5, DVSS, VPP, DVDD5, brk5" width="56%">
</p>
<p align="center">
  <img src="docs/assets/chip_efuse_bank.png" alt="eFuse ID bank: 24 fuses inside the core" width="92%">
</p>

**Status, honestly.** The chip is signed off, not fabricated: no silicon exists. The fuse bank and its read path are
verified in SPICE, layout checks and gate-level simulation, but programming (the fuse blow itself) is not verified;
that needs silicon.

<details>
<summary>Accepted waivers in the sign-off</summary>

- KLayout CUP.3 (464) inside the unmodified `gf180mcu_fd_io` pad cells, and OFFGRID (348) in the PDK eFuse cell:
  foundry cells, not drawn here.
- Max slew on 7 output pads against an assumed 10 pF board load, one core net +2.1 % at the slow corner; 75 max-fanout
  warnings on clock-tree buffers and input pads.

Details: [docs/REPRODUCE.md](docs/REPRODUCE.md#waivers-sign-off-full16) and
[sim/results/gf180_chip_stages.md](sim/results/gf180_chip_stages.md).
</details>

## Verification

| What | Result | Label |
|---|---|---|
| Radio link, FSK and SF7, 200 frames each way | 200 / 200 | HW-MEASURED |
| Injected protection cases 1-4 | 20 + 10 trials per case, all PASS | HW-MEASURED / HW-OBSERVED |
| Sensed faults, bolted short, CT-bypass theft (12 V AC) | all PASS | HW-MEASURED / HW-OBSERVED |
| FPGA regression `FULL=1 sim/run_all.sh` | 27 / 27 PASS | RTL-SIM |
| Metering core at the chip clock (T01-T20) | 45 / 45 PASS | RTL-SIM |
| Chip sign-off, run full16: timing, DRC, LVS, antenna, XOR, IR drop | clean | SIGN-OFF |
| Gate-level sim of the signed-off netlist (fuse program + read; two chips exchanging a BLOCK) | 6 / 6 and 2 / 2 PASS, 0 timing violations | GLS |
| eFuse programming on silicon | needs silicon | NOT RUN |

Labels: HW-MEASURED (board counters, instruments), HW-OBSERVED (operator), RTL-SIM (xsim on RTL), GLS (xsim on the
signed-off netlist with SDF), SIGN-OFF (flow checks). The full table, with the evidence file for every row:
**[docs/VERIFICATION.md](docs/VERIFICATION.md)**.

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
docs/      guides, verification table, reproduction steps, README figures
```

## Tech stack

SystemVerilog · AMD Vivado 2026.1 (synthesis, xsim) · Verilator 5.044 and Yosys 0.62 (lint) · LibreLane 3.0.17
(OpenROAD, Magic, Netgen, KLayout) · GF180MCU PDK · ngspice · Python (host tools, models) · Teensy 4.0 · SX1278 /
Ra-02 · Basys 3 (Artix-7)

## Reproduce it

```
bash sim/run_all.sh                                        # RTL regression + lint
vivado -mode batch -source fpga/demo/build.tcl -tclargs A  # demo bitstream, board A
asic/gf180_chip/run.sh <run tag>                           # GF180 chip flow
```

Requirements, environment variables, flashing, gate-level simulation and the shipped bitstream checksums:
**[docs/REPRODUCE.md](docs/REPRODUCE.md)**. Operating the boards: [docs/FPGA_GUIDE.md](docs/FPGA_GUIDE.md).
All documents: [docs/README.md](docs/README.md).

## Limitations and next steps

- **Field skew.** On the bench the fault is injected on both boards by one wire, or sensed on board A and copied to
  B, so the detection skew between poles is not the skew of a real line. Next: two independently sensing poles.
- **Range.** The antennas were about 60 cm apart on one table; no range claim is made. Next: a line-of-sight test
  between poles.
- **Telemetry.** The metering data does not leave the chip (the telemetry UART is not bonded out), and the demo
  switches are tied off.
- **Silicon.** Signed off, not fabricated; eFuse programming needs silicon to verify. The KLayout OFFGRID waiver needs
  the foundry's (or a re-gridded) fuse cell before any tape-out.

## Author

**Virochana N Mourya** · [LinkedIn](https://www.linkedin.com/in/virochanmourya)

## Licence

MIT, see [LICENSE](LICENSE). The chip files contain GF180MCU PDK cells under the Apache License 2.0; see
[NOTICE](NOTICE).
