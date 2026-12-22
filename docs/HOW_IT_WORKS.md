# How it works

How one pole node is built, how the poles decide by radio which one trips, and the radio settings behind the
36 ms decision. The short version is on the [top-level README](../README.md#how-it-works).

## The pole node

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

- **Measuring.** Current transformers (CTs) and a voltage divider feed a Teensy 4.0 ADC front end (6400 samples/s),
  which sends the samples to the RTL over a UART. The metering core computes RMS, power and energy, and flags
  instantaneous over-current (IOC, two consecutive samples over the threshold) and sustained over-current (SOC, one
  20 ms RMS block).
- **Deciding.** The protection FSM opens the relay; the LoRa node core builds, sends and filters the frames and runs
  the TDMA window.
- **Talking.** `sx127x_ctl` drives the SX1278 (Ra-02) radio module over SPI.

## Selective trip, lockout and backup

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

The LOCKOUT is delayed by the relay's release time plus a per-pole turn offset, so that poles that trip together do
not transmit at the same moment. The measured timeline for both fault positions is in
[HARDWARE.md](HARDWARE.md#measured-timings).

## Radio profiles

One SX1278 per pole, switched between two modems by `sx127x_ctl`:

| Traffic | Profile | Channel |
|---|---|---|
| Protection window, BLOCK, LOCKOUT, ACK (default) | FSK, 50 kb/s | n + 4 |
| Fallback (switch SW12): BLOCK | LoRa SF6 | n + 4 |
| Fallback: LOCKOUT, ACK | LoRa SF7 | n |
| Meter and controller traffic | LoRa SF7 | n |

Channel n is set by two switches: LoRa 433.175 + 0.2 n MHz, and the FSK / SF6 protection channel on n + 4
([FPGA_GUIDE.md](FPGA_GUIDE.md#31-switches)). The fast FSK profile gives the 36 ms window; with the SF6
fallback the window is 76 ms. Sources: `rtl/lora_node.sv` (header), `fpga/demo/basys3_lora_node.sv`.

**Self-checks.** The node re-reads the radio's key registers periodically; if the radio has lost them it is reset and
re-initialised. Why this check exists, and the other radio behaviour found only on hardware:
[HW_FINDINGS.md](HW_FINDINGS.md).

## TDMA window

Every pole that sees the fault opens the same decision window, W = t0 + turns × slot, and sends its BLOCK in its own
slot so that two poles never transmit at once (`rtl/lora_node.sv`, lines 5-12; `rtl/include/lora_pkt_defs.vh`):

| Setting | FSK (default) | SF6 fallback |
|---|---|---|
| t0 | 4 ms | 4 ms |
| Turns | 4 | 4 |
| Slot | 8 ms | 18 ms |
| W, one BLOCK round | **36 ms** | **76 ms** |
| W, two BLOCK rounds (BLK2X) | 68 ms | 148 ms |
| LOCKOUT turn offset | 12 ms | 78 ms (SF7) |

A slot is the BLOCK frame's own time on air plus 3 ms of detection skew between poles, 0.5 ms radio turnaround
and 2 ms margin, rounded up to whole milliseconds (`window_v03` in `model/lora_pkt_model.py`).

The backup time is W + 85 ms + (8 - min(pos, 8)) × 50 ms ([lora_node.sv, lines 93-94](../rtl/lora_node.sv)). The FPGA
and chip builds use pos = 0 for the last pole and pos = 1 for every other pole, so every pole that can be blocked waits
the same 471 ms. This grading is wrong for a line with more than one pole above the fault:
[Backup trip timing](LIMITATIONS.md#backup-trip-timing).

The slots tolerate only a limited detection skew, and four turns repeat on a line of five or more poles:
[Poles that detect at different times](LIMITATIONS.md#poles-that-detect-at-different-times) ·
[Lines of five or more poles](LIMITATIONS.md#lines-of-five-or-more-poles).

## Design evolution

The first version used an ESP32 microcontroller as a bridge between the FPGA and the radio. The metering PCB still
has its dock, wired to the PCB's own Ra-02 sockets. As built, board A's Ra-02 sits in those sockets with no ESP32, and
six jumper leads from the FPGA's Pmod JB plug into the dock in its place ([BOARD_A_PINMAP.md](BOARD_A_PINMAP.md),
[FPGA_GUIDE.md](FPGA_GUIDE.md#61-radios)). The radio side then
moved into the RTL:

| | First version | Now |
|---|---|---|
| Radio control (SPI, reset, profiles, receive) | ESP32 on the PCB's dock, linked to the FPGA by a UART | `sx127x_ctl` drives the SX1278 over SPI |
| Building and parsing frames | ESP32 firmware | `lora_frame_tx`, `lora_frame_rx` (BLOCK, LOCKOUT, ACK, EVENT, TEST) |
| CRC | ESP32 firmware | the radio's CRC is switched on; `sx127x_ctl` drops and counts frames with a bad CRC |
| ACK, timeout, retries | ESP32 firmware | `lora_node`: ACK timeout 15 ms (FSK) / 60 ms (SF7), 3 retries |
| Protection decision | `pole_prot` in the metering core: a fixed wait, BLOCKs repeated | `prot_fsm` with the TDMA window of `lora_node` (one BLOCK per turn) |
| Processor in the radio and protection path | the ESP32 | none |

The metering core (from the earlier metering project, see [PROVENANCE.md](PROVENANCE.md)) still measures and detects;
the only microcontroller left is the Teensy that samples the sensors. Radio behaviour that the move to RTL had to
handle on real hardware: [HW_FINDINGS.md](HW_FINDINGS.md).

## Packet spec

The over-the-air frames follow the project's packet spec v0.3 (v0.2 support files and the Python packet / timing
model: [spec_v0.2_README.md](spec_v0.2_README.md), `model/`).
