# Load board (12 V AC)

The sensed-fault, theft and bolted-short tests ran on this load board at **12 V AC, not mains**. It makes real
currents through board A's metering PCB: through the real current transformers (CTs) and the voltage divider.

> **Safety.** Tests at 12 V AC only; mains never reaches the PCB in these tests. Before any AC goes on: the
> transformer's 230 V primary joints insulated (heat-shrink / tape), the transformer fixed to the bench, fused, and
> fed from a switched socket; the operator confirms the insulation first. Hands off the load board while an overload
> or a short is on (the 50 W resistors get hot). Spare T2.5 A fuse at hand; switched socket OFF before any rewiring.
> No laptop USB on the Teensy during the tests. Source: [DEMO_CHECKLIST.md lines 78-87](../../docs/DEMO_CHECKLIST.md).

## What is on it

Sources: [HARDWARE.md, "The load board"](../../docs/HARDWARE.md#the-load-board),
[FPGA_GUIDE.md section 6.4](../../docs/FPGA_GUIDE.md#64-load-board-and-supply).

| Part | Role |
|---|---|
| 230 V → 12 V AC, 5 A isolation transformer | the only AC source; feeds the PCB's J_AC_IN1 (DC does not work: the CTs give nothing on DC) |
| S1 + 10 Ω | normal load, about 1.3 A (healthy) |
| S3 + 5 Ω | overload |
| PB1 + 3.3 Ω | short (push-button, 1 s or less) |
| PB2 + 1 Ω | bolted short, about 10 A (push-button, run last) |
| S4 / S5 | route the neutral / line current through its CT (METER) or around it (BYPASS: theft) |
| Lamp LP1 (12 V) | shows the relay state; wired **outside** the CTs, so the meter never counts its current |
| 2 × SCT-013-030 | clip-on CTs, the load wire through each 3 times |

## Diagrams

<p align="center">
  <img src="load_board_connection_diagram.png" alt="Load board connection diagram: the feed from the PCB through the CTs and the theft switches, the indicator lamp outside the CTs, and the load branches between L_BUS and N_BUS with their switches and power resistors" width="100%">
  <br><sub>Connection diagram (logical layout, not to scale).</sub>
</p>

<p align="center">
  <img src="connector_strip_12way.png" alt="12-way connector strip: which wire goes on every back and front screw, with the check list before power-on" width="100%">
  <br><sub>The 12-way connector strip: what goes on every screw.</sub>
</p>

Both drawings refer to a drill and wiring sheet for hole positions and cable routes on the mounting plate; that
sheet is not included here.

## Switch settings per test

Base setting for every sensed test: S4 = S5 = METER, CT leads 3 turns, S1 OFF, S2 ON, S3 OFF, PB1 / PB2 released
(DEMO_CHECKLIST.md line 99). The injected-fault cases 1-4 do not use the load board: they ran from a 12 V bench supply
with the lamp on the relay (FPGA_GUIDE.md section 6.4).

| Test | Switches | Expected |
|---|---|---|
| S0 healthy | S1 ON (10 Ω) for 10 min, then OFF | no trip, lamp ON throughout |
| S1 overload | S3 ON (5 Ω) about 1 s, then OFF | board A trips (36.000 ms decision), B locked out, lamp OFF |
| S2 short | press PB1 (3.3 Ω) about 0.5 s | as S1 |
| S3 fault beyond B (optional) | B SW9 = 1; S3 ON about 1.5 s | B trips, A blocked; A opens as backup at 471.000 ms |
| T1 / T2 theft | S1 ON, then S4 (neutral) or S5 (line) → BYPASS | lamp OFF within about 0.1 s, no protection message |
| T3 bolted short (last) | press PB2 (1 Ω) once, 0.5 s or less | as S2 |

Source: [DEMO_CHECKLIST.md](../../docs/DEMO_CHECKLIST.md) (sensed session, theft, bolted short) and
[FPGA_GUIDE.md sections 8.3-8.5](../../docs/FPGA_GUIDE.md#83-sensed-fault-s0-s4-a-sw13--0-a-sw9--0-b-sw9--0-12-v-ac-transformer).
Results of every trial: [VERIFICATION.md](../../docs/VERIFICATION.md#hardware-tests).
