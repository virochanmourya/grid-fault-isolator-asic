# Silicon: the GF180MCU chip

`lora_pole_chip` is the pole node taken from RTL to a signed-off layout (GDS). This page covers the sign-off
results, the eFuse ID bank and its 5 V VPP pad section, an unstyled KLayout view, the accepted waivers, and what is
not yet verified. How to re-run the flow: [REPRODUCE.md](REPRODUCE.md#asic-part-gf180mcu-librelane-3017).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/chip_layout.png">
    <img src="assets/chip_layout_light.png" alt="lora_pole_chip layout with the core, pad ring, eFuse bank and 5 V VPP section labelled, and a 30 by 30 micrometre inset of the core showing standard cells and routing" width="100%">
  </picture>
</p>

## The chip

Built with the open-source LibreLane 3.0.17 flow on the GF180MCU PDK: 2.001 × 2.001 mm, 20 MHz, 34 875 standard
cells, 27.85 mW at the typical corner with default activity, and a 3.3 V `gf180mcu_fd_io` pad ring. It uses the
protection, radio and metering logic of the FPGA build with straps in place of the board switches. Pin list: [pin_table.md](../asic/gf180_chip/pin_table.md).

The [LTGFI-180 package concept](PACKAGE.md) shows a QFN-40 pinout, the bonding geometry and the 3D viewer.
The [thermal analysis](THERMAL.md) covers activity-annotated power, the package junction estimate and the die temperature map.

## Sign-off (run full16)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/chip_signoff.png">
    <img src="assets/chip_signoff_light.png" alt="Sign-off: setup and hold slack for all nine corners, and clean checks" width="92%">
  </picture>
</p>

| Check | Result |
|---|---|
| Timing at 20 MHz | **9 / 9** corners met; worst setup **+5.181 ns**, worst hold **+0.149 ns** |
| Magic DRC, antenna, KLayout XOR | 0, 0, 0 |
| LVS | clean |
| IR drop | 0.20 mV (VDD), 0.33 mV (VSS) |
| Gate-level simulation with SDF | 6 / 6 (fuse program and read) and 2 / 2 (two chips exchanging a BLOCK), 0 timing violations |

Reports: [`asic/gf180_chip/signoff/full16/reports/`](../asic/gf180_chip/signoff/full16/reports/). Every stage of
the physical design, with its numbers, problems and fixes:
[gf180_chip_stages.md](../sim/results/gf180_chip_stages.md). All rows with their evidence files:
[VERIFICATION.md](VERIFICATION.md#chip-sign-off).

## The eFuse ID bank

Each chip needs a unique pole ID, so the design has its own 24-fuse bank (`efuse_bank24`, own layout around the PDK
fuse cell), read at reset and programmed only through a UART command sequence.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/chip_efuse_bank.png">
    <img src="assets/chip_efuse_bank_light.png" alt="eFuse ID bank: 24 fuses inside the core" width="92%">
  </picture>
</p>

**The 5 V VPP section.** Blowing a fuse needs about 5 V on VPP, and a 5 V pin on a 3.3 V pad ring would forward-bias
the pad's ESD diode into the 3.3 V supply. So the south side of the ring has its own section,
`brk5 | DVSS | VPP | DVDD5 | brk5`: the break cells cut the ring supplies and leave an isolated 5 V net for VPP.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/chip_vpp_section.png">
    <img src="assets/chip_vpp_section_light.png" alt="5 V VPP pad section: brk5, DVSS, VPP, DVDD5, brk5" width="56%">
  </picture>
</p>

Programming condition, SPICE and layout results: [REPRODUCE.md](REPRODUCE.md#5-v-vpp-section-and-the-efuse-bank),
[asic/efuse/README.md](../asic/efuse/README.md), [asic/efuse/DESIGN.md](../asic/efuse/DESIGN.md),
[VERIFICATION.md](VERIFICATION.md#efuse-id-bank).

## Unstyled KLayout view

For comparison with the styled figure above: a plain KLayout batch screenshot of the whole chip, with the PDK's
`gf180mcu.lyp` layer colours as shipped, full hierarchy and KLayout's default view settings; no compositing,
recolouring or sharpening. Script: [render_chip_raw.py](assets/src/render_chip_raw.py).

<p align="center">
  <img src="assets/chip_layout_klayout.png" alt="Unstyled KLayout view of lora_pole_chip with the GF180MCU PDK layer properties, full hierarchy" width="80%">
</p>

## Accepted waivers

- KLayout CUP.3 (464) inside the unmodified `gf180mcu_fd_io` pad cells, and OFFGRID (348) in the PDK eFuse cell:
  foundry cells, not drawn here.
- Max slew on 7 output pads against an assumed 10 pF board load, one core net +2.1 % at the slow corner; 75 max-fanout
  warnings on clock-tree buffers and input pads.

Details: [REPRODUCE.md](REPRODUCE.md#waivers-sign-off-full16) and
[gf180_chip_stages.md](../sim/results/gf180_chip_stages.md).

## Status

The chip is signed off, not fabricated: no silicon exists. The fuse bank and its read path are verified in SPICE,
layout checks and gate-level simulation, but programming (the fuse blow itself) is not verified; that needs silicon.
The KLayout OFFGRID waiver needs the foundry's (or a re-gridded) fuse cell before any tape-out.
