# Hardware: the two-board bench

What was tested on real hardware, what was measured, and the 2 h radio soak. Every number comes from a result file
in [`sim/results/`](../sim/results/); the file for each test is listed in
[VERIFICATION.md](VERIFICATION.md#hardware-tests).

## The bench

Two Basys 3 boards, each with an SX1278 (Ra-02) module, run the same RTL. Board A carries the metering PCB (CTs,
voltage divider, Teensy front end, relay driving a 12 V lamp load), with its Ra-02 docked on the PCB and linked to the
FPGA by jumper leads; board B is the downstream pole, its Ra-02 wired straight to its Pmod JA.

`J_ADC_IN1` is a test header that exposes the V-sense and the two current-sense voltages for calibrating the gains with probe leads.

<!-- PHOTO: two-board bench setup (both Basys 3 boards, Ra-02 modules, load board with the lamp) -->

## The load board

The sensed-fault, theft and bolted-short tests ran on a load board at **12 V AC, not mains**:

- a 230 V → 12 V, 5 A isolation transformer feeds board A's metering PCB (DC does not work: the CTs give nothing);
- power resistors are switched through the real CTs and voltage divider: S1 10 Ω (about 1.3 A, healthy), S3 5 Ω
  (overload), PB1 3.3 Ω (short), PB2 1 Ω (bolted short, about 10 A);
- S4 / S5 route the current through the meter or around it (CT-bypass theft);
- a 12 V lamp outside the CTs shows whether the relay is closed.

The injected-fault cases 1-4 ran from a 12 V bench supply with the same lamp on the relay. Switch settings and the
safety rules used on the bench: [FPGA_GUIDE.md](FPGA_GUIDE.md#64-load-board-and-supply).

<!-- PHOTO: load board with lamp -->

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/pcb_copper.png">
    <img src="assets/pcb_copper_light.png" alt="Copper side of the smart-meter PCB as milled, viewed from below, 130 by 100 millimetres, rendered from the lab Gerber files" width="80%">
  </picture>
</p>

**Build and wire it yourself:** [assembly and wiring drawing](../hardware/wiring/WIRING.md) ·
[Basys 3 → PCB wiring map](../hardware/wiring/basys_pcb_map_light.png) ([PDF](../hardware/wiring/basys_pcb_map_print.pdf)) ·
[component list](../hardware/bom.md) · [Gerbers](../hardware/pcb/)

The PCB's Gerber files, the assembly and wiring drawing with every pin table, the component list and the load board:
[hardware/](../hardware/README.md). Wiring, switches, power-up order and every test step by step: [FPGA_GUIDE.md](FPGA_GUIDE.md). Which PCB net reaches
which FPGA pin: [BOARD_A_PINMAP.md](BOARD_A_PINMAP.md). The checklists used in the sessions:
[DEMO_CHECKLIST.md](DEMO_CHECKLIST.md).

## Measured timings

Measured with the boards' microsecond counters (HW-MEASURED). The decision, LOCKOUT and backup times were the same
in every trial; the ACK times are means, which varied by a few microseconds (34.585-34.589 ms).

| What | Time | Result file |
|---|---|---|
| Selective trip decision, after detection | **36.000 ms** (76.000 ms with the SF6 fallback window) | [`hw_demo_20261127_final.md`](../sim/results/hw_demo_20261127_final.md) |
| LOCKOUT sent, after the trip | 27.000 ms | [`hw_demo_20261127_final.md`](../sim/results/hw_demo_20261127_final.md) |
| LOCKOUT acknowledged, after the trip | **34.586 ms**, first attempt (64.790 ms with every other frame dropped) | [`hw_demo_20261127_final.md`](../sim/results/hw_demo_20261127_final.md), [`hw_demo_20261130_relay.md`](../sim/results/hw_demo_20261130_relay.md) |
| Backup trip (pole blocked, fault persists) | **471.000 ms** | [`sensed_demo_hw_20261201.md`](../sim/results/sensed_demo_hw_20261201.md) |

How these times follow from the radio settings: [HOW_IT_WORKS.md](HOW_IT_WORKS.md#tdma-window).

## Tests

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/hw_tests.png">
    <img src="assets/hw_tests_light.png" alt="Hardware tests: trials passed per case" width="88%">
  </picture>
</p>

- **Injected faults**, four cases × (20 + 10) trials: fault beyond B, fault between A and B, the same with every other
  frame dropped (the LOCKOUT is retried and ACKed at 64.790 ms), and the SF6 fallback window (76.000 ms).
- **Sensed faults on 12 V AC** through the real CTs: healthy for 10 min (no trips), sustained over-current (SOC) 5/5,
  instantaneous over-current (IOC) 5/5, fault beyond B with a backup trip 2/2, meter-link loss 2/2.
- **1 Ω bolted short** (about 10 A) 5/5, tripped selectively with the board fuse intact.
- **CT-bypass theft** on the neutral CT and on the line CT, 2/2 each: the meter opens the relay and stays open.
- **Rearm, reset and recovery** on both boards, and boot-open: the relay stays open after any reset until rearmed.

Every trial passed.

## Radio soak

<p align="center">
  <img src="assets/soak.png" alt="Two-hour radio soak: frames lost per channel" width="88%">
</p>

The 2 h soak ran on the shipped bring-up bitstreams: 141 cycles of 200 frames per channel and direction. The FSK
protection channel lost nothing (0 of 28 200 frames each way); LoRa SF7 lost 0.057 % and 0.124 %, with no radio
re-initialisation. Result file: [`hw_soak_20261127_1459.md`](../sim/results/hw_soak_20261127_1459.md).
"Ra-02 on JB" in the bench logs means board A's docked radio reached through its Pmod JB leads:
[reading the hardware logs](VERIFICATION.md#reading-the-hardware-logs).

## Limits of the bench

- On the bench only board A has sensors (PCB, CTs, Teensy), so A's fault-detect signal is wired to board B to
  stand in for B's own CTs; every protection message (BLOCK, LOCKOUT, ACK) between the poles goes over the radio.
  Because both boards see the fault at the same instant, the detection skew is not that of a real line.
- The antennas were about 60 cm apart on one table; no range claim is made.

Radio behaviour that showed up only on hardware, and the fixes: [HW_FINDINGS.md](HW_FINDINGS.md).
