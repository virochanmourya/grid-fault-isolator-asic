# LTGFI-180 · QFN-40 package concept

**Concept package render: chip signed off, not fabricated.**

[Open the 3D package viewer](https://virochanmourya.github.io/grid-fault-isolator-asic/chip3d/) · [Viewer files](chip3d/) · [Complete pin and bond tables](../asic/package/pinout.md)

## Why QFN-40

The 2.001 × 2.001 mm die has 36 bond-pad openings. Five DVSS pads go to the exposed pad (EP), leaving 31 connections to perimeter leads. The 6 × 6 mm QFN-40 fits ten leads per side at 0.50 mm pitch and leaves nine unconnected (NC). Keeping each perimeter bond on its original side of the die avoids crossings in the projected layout and limits the longest projected span to 2.411 mm. The moulded lead-frame construction is a cost consideration because it can use a standard package outline and avoid a separate laminate package substrate. Assembly cost depends on the vendor and production volume. [GDS-derived bonding data](../asic/package/bonding.json) · [Concept dimensions and sources](../asic/package/pinout.md#concept-dimensions)

## Ground and pinout

The substrate is at VSS. Five DVSS down-bonds connect it to the common exposed pad, which is designated GND in the package pinout. The EP provides a ground landing for the west, south, east, north and VPP-section returns. VPP and DVDD5 remain separate programming-supply leads on pins 12 and 13. The 5 V programming condition still needs verification on silicon. [Pin table](../asic/gf180_chip/pin_table.md) · [VPP section](SILICON.md#the-efuse-id-bank) · [Down-bond assignments](../asic/package/pinout.md#package-pins)

The pinout is shown from the top. Pin 1 is at the upper end of the west edge, and numbering proceeds counter-clockwise.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../asic/package/pinout_dark.svg">
  <img src="../asic/package/pinout_light.svg" alt="LTGFI-180 QFN-40 top-view pinout. Concept package render: chip signed off, not fabricated.">
</picture>

[Full package pinout with signal directions and NCs](../asic/package/pinout.md#package-pins) · [Dark pinout](../asic/package/pinout_dark.svg)

## Bonding geometry

The table gives the longest and steepest projected bonds by die side. Length is the straight top-view span from the die pad centre to the lead tip or the EP landing. Angle is measured from the outward pad normal. The projected-length design target is 2.5 mm. The EUROPRACTICE standard-service angle limit is under 45°. [All 36 wire lengths and angles](../asic/package/pinout.md#wire-geometry)

| Die side | Lead bonds | EP down-bonds | Max span (mm) | Max angle | Screening flags |
|---|---:|---:|---:|---:|---|
| South | 9 | 2 | 2.411 | 44.91° | 0 |
| West | 8 | 1 | 2.181 | 38.48° | 0 |
| East | 7 | 1 | 2.110 | 35.97° | 0 |
| North | 7 | 1 | 2.110 | 35.97° | 0 |

**The south angle passes with 0.09° of nominal margin.** The pin 11 bond from `pole_id[0]` reaches 44.91° with 0.35 mm terminals, leaving 0.09° to the screening limit. The same assignment reaches 45.76° with the 0.40 mm reference terminal and exceeds the limit. Both use the terminal inner-edge centre as the landing proxy. The 2D check leaves assembly tolerance, loop shape and wire sweep for vendor review. [Stage 1 baseline and geometry](../asic/package/bonding.json)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../asic/package/bonding_dark.svg">
  <img src="../asic/package/bonding_light.svg" alt="Bonding diagram over the GDS die with 31 lead bonds and five DVSS down-bonds. Concept package render: chip signed off, not fabricated.">
</picture>

[Dark bonding diagram](../asic/package/bonding_dark.svg) · [Diagram generator](assets/src/make_package_diagrams.py)

## 3D renders

The [interactive viewer](https://virochanmourya.github.io/grid-fault-isolator-asic/chip3d/) has 40 pin hotspots and an exposed-pad hotspot. Select the exposed pad to hide the mould and see the five low DVSS loops and their stitch bonds. The cutaway uses the top-metal image from the real full16 GDS. The model uses 25 µm gold wire and a 20 µm die-attach layer on the EP. The five stitch centres are 0.25 mm beyond the corresponding die edges, at the Stage 1 coordinates. The scene uses a 0.90 mm overall height within the 1.00 mm maximum of the dimensional example. [Blender scene](assets/src/blender_package_scene.py) · [Height reference, drawing 4219052/A](https://www.ti.com/lit/ds/slvs760c/slvs760c.pdf#page=39)

| View | Full-resolution render |
|---|---|
| Hero with LTGFI-180 marking and pin-1 dot | ![LTGFI-180 QFN-40 concept package with the modelled top marking and pin-1 dot](assets/chip_package_hero.png) |
| Bottom with tinned leads and 4.15 mm EP | ![LTGFI-180 QFN-40 concept package underside with its leads and exposed pad](assets/chip_package_bottom.png) |
| Cutaway with the GDS die, 31 lead bonds and five EP down-bonds | ![LTGFI-180 cutaway showing the die, lead bonds and exposed-pad down-bonds](assets/chip_package_cutaway.png) |

## Verification

The concept passes the selected EUROPRACTICE 2024 standard-service checks for 25 µm Au wire. The signed-off die geometry and netlist agree with the 36 bond assignments. The 3D model has a minimum wire clearance of 56.6 µm across all 630 pairs and no projected centreline crossings. The TI RHA0040B outline comparison passes, and the VPP wire's calculated drop is 2.29 mV at 20 mA. [Verification report and checker](../asic/package/reports/package_check.md)

Pin 11 is marginal at 44.9075° from the outward pad normal. The 60 × 60 µm opening passes EUROPRACTICE and Integra's published examples, and is 10 µm below Alter's minimum per axis for 25 µm wire. A 20 µm Au process is a dimensional option for a stricter assembly house. [Bonding-rule limits and margins](../asic/package/reports/package_check.md#bonding-rules)

### Not verified

- Wire sweep and mould flow during encapsulation
- The assembly house's design rules, capillary access and approval of the five EP stitch sites on the shared paddle
- Extracted package parasitics and thermal cycling

## What a real build would change

- Use the assembly vendor's actual lead-frame and bond-finger drawing to select landing points and check bond-footprint size, wire clearance, wire sweep, die attach and exposed-pad construction. Recheck pin 11 against the vendor's angle and tolerance rules.
- Specify and validate wire alloy, diameter, loop heights and mould clearance for each bond family. Check down-bond clearance over the die edge and the five EP landings. [Illustrative scene dimensions and loops](assets/src/blender_package_scene.py)
- Extract package parasitics for signal pins and the supply/return path. Include them in I/O timing checks with the board loads and in power-integrity checks for supply drop, simultaneous switching and ground bounce. The [full16 sign-off](SILICON.md#sign-off-run-full16) covers the die layout.
