# Limitations and next steps

What the design does not do yet, why, and what would fix it. The short list is in the
[top-level README](../README.md#limitations-and-next-steps).

**Grid behaviour:** [Second fault on a back-fed line](#second-fault-on-a-back-fed-line) ·
[Restoring healthy sections](#restoring-healthy-sections) · [Two sources in parallel](#two-sources-in-parallel)
<br>**Test coverage:** [One board with sensors](#one-board-with-sensors) · [Radio range](#radio-range)
<br>**Hardware:** [Power supply](#power-supply) · [Board revision](#board-revision)
<br>**Chip:** [Not fabricated](#not-fabricated) · [Telemetry](#telemetry)

## Grid behaviour

### Second fault on a back-fed line

**Limitation.** After the utility feeds healthy sections from the other end through a tie switch, a second fault on those
sections may not be cut in the right place. The wrong poles can trip, including poles of the neighbouring feeder (for
example its end pole), and healthy customers on both feeders go dark.

**Why.** Node roles are fixed: upstream = pole - 1, downstream = pole + 1
([lora_pole_core.sv line 157](../rtl/chip/lora_pole_core.sv), [lora_frame_rx.sv line 12](../rtl/lora_frame_rx.sv)).
With the power flowing the other way:

- The BLOCK from the node nearest the fault is dropped at stage F5, which accepts a BLOCK only from a downstream pole
  ([lora_frame_rx.sv lines 12, 85, 112-113](../rtl/lora_frame_rx.sv)).
- The wrong node trips, and its LOCKOUT goes to its fixed downstream neighbour, away from the fault
  ([prot_fsm.sv line 277](../rtl/prot_fsm.sv)).

The [interactive demo](https://virochanmourya.github.io/grid-fault-isolator-asic/demo/) shows this case and marks where
the line should have been cut.

**Next step.** Direction-aware coordination: swap the upstream and downstream roles on a tie-close command, or use
directional overcurrent sensing.

### Restoring healthy sections

**Limitation.** The nodes isolate the fault; they do not restore supply past it. Closing the tie switch is a utility
action, and as built only the end section comes back after it.

**Why.** Each pole senses voltage only on its input side, before its relay
([BOARD_A_PINMAP.md line 126](BOARD_A_PINMAP.md)), and re-closes only after healthy voltage there
([trip_fsm.sv lines 128, 177-179](../rtl/metering_core_copy/trip_fsm.sv)). When the line is fed from the other end, the
poles beyond the end section see no voltage on their input side and stay open.

**Next step: a control-centre close command (future work).** A new radio command would let the control centre close
non-locked poles after a tie closes, restoring healthy sections one by one up to the locked-out pole. Locked-out poles
would still need an operator to press the rearm button on the PCB.

- Today's RTL accepts only BLOCK, LOCKOUT, ACK, EVENT and TEST ([lora_frame_rx.sv line 8](../rtl/lora_frame_rx.sv)).
- The v0.2 spec already reserved a tie-close request, TIE_REQ (0x04), sent by the pole below the fault to a tie node
  ([lora_pkt_defs.vh lines 110, 197](../rtl/include/lora_pkt_defs.vh),
  [lora_pkt_model.py lines 260-264](../model/spec_v0.2/lora_pkt_model.py)). The RTL does not implement it.
- The v0.2 spec also defines a CMD frame (0x13) with an OP_RELAY_CLOSE opcode
  ([lora_pkt_defs.vh lines 122, 289](../rtl/include/lora_pkt_defs.vh)), the spec's slot for a remote relay close. The RTL
  does not implement it either.

### Two sources in parallel

**Limitation.** After a local rearm, a far pole can auto re-close into a section that a tie still feeds, which puts two
transformers in parallel. The RTL has no check against this, so the utility must open the tie first.

**Next step.** A voltage / sync check before an auto re-close.

## Test coverage

### One board with sensors

**Limitation.** On the bench only board A has sensors (PCB, CTs, Teensy), so A's fault-detect signal is wired to board B
to stand in for B's own CTs. Because both boards see the fault at the same instant, the detection skew is not that of a
real line. Every protection message (BLOCK, LOCKOUT, ACK) between the poles goes over the radio.

**Next step.** Two independently sensing poles.

### Radio range

**Limitation.** The antennas were about 60 cm apart on one table; no range claim is made.

**Next step.** A line-of-sight test between poles.

## Hardware

### Power supply

**Limitation.** The bench board runs from one 5 V adapter, the PCB's only supply
([WIRING.md line 256](../hardware/wiring/WIRING.md), [bom.md line 65](../hardware/bom.md)). The relay coil rail +5V_RELAY
is fed through D4 from the same +5V_IN as the electronics
([WIRING.md lines 260-261](../hardware/wiring/WIRING.md)), so a node powers down completely with its supply.

**Next step: a PCB redesign with two separate supplies (future work).**

- **Relay coil:** line-fed 230 V AC to 5 V DC adapters power only the coil, from whichever side of the contact is live
  (e.g. one adapter on each side). A relay then fails open when both sides of its contact lose line power, and a pole can
  be closed from the tie side during restoration.
- **ICs and radio:** a battery/inverter backup powers only the ICs and the communication module, so nodes keep messaging
  and hold their lockout state during a power cut.

The interactive demo simulates this field design together with the RTL's protection logic.

### Board revision

**Limitation.** The PCB still carries the dock of an earlier ESP32 version, reused to reach the radio.

**Next step.** Drop the ESP32 dock, C_ESP1 and the FPGA-to-ESP32 UART resistors (R_JA17, R_JA18), and route the radio to a
Pmod header.

## Chip

### Not fabricated

**Limitation.** The chip is signed off, not fabricated. eFuse programming needs silicon to verify.

**Next step.** The KLayout OFFGRID waiver needs the foundry's (or a re-gridded) fuse cell before any tape-out
([SILICON.md](SILICON.md#accepted-waivers)).

### Telemetry

**Limitation.** The metering data does not leave the chip (the telemetry UART is not bonded out), and the demo switches
are tied off.
