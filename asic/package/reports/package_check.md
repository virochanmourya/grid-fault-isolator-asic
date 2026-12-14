# LTGFI-180 QFN-40 concept verification

**PASS against EUROPRACTICE 2024 standard rules for the dimensions checked, with one marginal item (south-side wire angle). The pad opening is process-dependent for stricter assembly houses.** This is a concept screen using the signed-off die and the viewer model. EUROPRACTICE leaves wire grouping to the assembly house. The two-wire limit was applied to each numbered lead. The concept has five separate stitch sites on one common exposed paddle, so the applicability of that limit to the EP needs an assembler's decision. [EUROPRACTICE, *ASIC Prototype Packaging Design Rules 2024*, PDF p. 1, Table 1 and preceding note][ep1]

## Connectivity

KLayout 0.30.12 read the full16 GDS. The pad cell names were resolved by matching the ordered GDS instances to the signed-off side lists and checking their master cells against both the die pin table and the full16 netlist. Locations are the centres of layer 37/0 openings, relative to the die centre, with +X east and +Y north. The checker matched all 26 signal labels in the GDS to their pad instances and the signed-off logical netlist. Supply assignments were cross-checked against the chip top and power-distribution configuration. [Full16 GDS](../../gf180_chip/signoff/full16/final/gds/lora_pole_chip.gds.gz) · [Full16 netlist](../../gf180_chip/signoff/full16/final/nl/lora_pole_chip.nl.v.gz) · [Pad side lists](../../gf180_chip/pads.json) · [Chip top](../../gf180_chip/src/lora_pole_chip.sv) · [PDN configuration](../../gf180_chip/pdn_cfg_chip.tcl)

| Check | Result | Margin or evidence |
|---|---|---|
| Pad instances and coordinates | PASS | 36 expected openings, 0.000 µm maximum coordinate error against the 1 µm project tolerance (ASSUMED allowance for exchange and rounding) |
| One bond per opening | PASS | 36 of 36, with 31 leads and five EP down-bonds. `u_pad_brk5_a` and `u_pad_brk5_b` have no openings. |
| Signal and supply assignments | PASS | Signal pads agree with the signed-off `.PAD` or `.ASIG5V` net. VDD = DVDD on pins 9, 17, 22 and 39. VPP is pin 12 and isolated DVDD5 is pin 13. |
| NC terminals | PASS | Exactly 1, 10, 20, 21, 29, 30, 31, 32 and 40 |
| Exposed pad | PASS | GND, through five DVSS down-bonds. The chip source ties VSS to DVSS. |

## Bonding rules

EUROPRACTICE's academic prototype service supplies the primary screening limits. The length check uses the actual 3D centreline. The 2.5 mm concept target is a separate 2D span. Pad angle is the top-view direction from the launch to the landing relative to the outward pad normal. The checker imported [the published Draco GLB](../../../docs/chip3d/package.glb) in Blender 5.1.2 and reconstructed each wire from its 41 ring centres. Clearance is the minimum segment distance over 630 wire pairs minus the 25 µm wire diameter. The crossing check projects the same centrelines into the XY plane. Die-edge clearance is measured to the underside of the GLB wire mesh at the vertical plane of the relevant die edge.

| Item | CALCULATED value | Limit and basis | Result and margin |
|---|---:|---|---|
| Die pad opening | 60 × 60 µm, all 36 | Each axis >55 µm, SOURCED [EUROPRACTICE 2024, Table 1, PDF p. 1][ep1] | PASS, +5 µm per axis |
| Minimum centre pitch on die | 103 µm | >65 µm, SOURCED [EUROPRACTICE 2024, Table 1, PDF p. 1][ep1] | PASS, +38 µm |
| Pad pitch vs. tool tip | 103 µm pitch | >95 µm, ASSUMED fine-pitch tip envelope for 25 µm wire. A 95 µm tip is illustrative and falls in a published 91–97 µm range for fine-pitch capillaries. [SPT, *Bonding Capillary*, printed p. 20 / PDF p. 22, bond-pad pitch guide][spt] | PASS for tip envelope, +8 µm. Tool profile, sequence and clearance to formed bonds require vendor review. |
| Maximum 3D wire length, pin 11 | 2.47435 mm | ≤6.0 mm, SOURCED [EUROPRACTICE 2024, Table 1, PDF p. 1][ep1] | PASS, +3.52565 mm |
| Maximum 2D span, pin 11 | 2.41088 mm | ≤2.5 mm, ASSUMED concept routing target to keep spans short | PASS, +0.08912 mm |
| Maximum pad angle, pin 11 | 44.9075° | <45°, SOURCED [EUROPRACTICE 2024, Table 1 and normal-direction guideline, PDF pp. 1, 4–5][epangle] | **PASS, MARGINAL**, +0.0925° |
| Wires per numbered lead and per package | 1 per used lead, 36 total | ≤2 per finger/pad, ≤256 per package, SOURCED [EUROPRACTICE 2024, Table 1, PDF p. 1][ep1] | PASS for leads and total, +1 and +220. EP grouping requires review. |
| QFN die thickness | 0.200 mm | <0.300 mm, SOURCED [EUROPRACTICE 2024, Table 1, PDF p. 1][ep1] | PASS, +0.100 mm |
| Top-view wire crossings | 0, nearest pair 32.92 µm apart | Zero, SOURCED [EUROPRACTICE 2024, guideline 9, PDF p. 4][epangle] | PASS, +32.92 µm projected centreline separation |
| Minimum wire-to-wire clearance | 56.62 µm, pin 12 wire to `u_pad_dvss_vpp` | >0 µm, ASSUMED static non-contact check without a mould-sweep allowance | PASS, +56.62 µm |
| Wire-loop height above die | 121.56–121.59 µm on leads, 61.22 µm on EP | EP loops ≥50 µm lower than lead loops, ASSUMED separation chosen to keep down-bonds low. [Model loop checks](../../../docs/assets/src/blender_package_scene.py) | PASS, +10.34 µm on the minimum height difference |
| Minimum cover to mould top | 398.46 µm | ≥150 µm, SOURCED stack allowance used as a screen from [Alter Technology, ESCCON 2023, QFN stack-up note, PDF p. 10][alter] | PASS, +248.46 µm |
| Minimum underside clearance at die edge | 36.17 µm on an EP down-bond | >0 µm, ASSUMED static die-edge non-contact check | PASS, +36.17 µm |
| Stitch centres beyond die edge | 0.250 mm at all five landings | 0.25–0.40 mm, ASSUMED concept landing band to reach the exposed paddle. [Model landing checks](../../../docs/assets/src/blender_package_scene.py) | PASS, 0.000 mm to lower bound and +0.150 mm to upper bound |
| Stitch footprint inside EP and stitch height | Minimum 0.77678 mm to EP edge, maximum 0.022 µm to EP top | >0 mm inside paddle footprint and ≤5 µm vertical error, ASSUMED static landing and model tolerance | PASS, +0.77678 mm and +4.978 µm |

The 44.9075° angle has about 5.5 µm of one-direction shift allowance before 45° at the nominal landing. Moving the centred south assignment one terminal east would move pins 11–19 to 12–20 and increase the worst angle to 46.590°. Pin 11 has no further west terminal on its side. Moving just the two outermost landing points radially outward by 0.10 mm on their existing leads would reduce the worst angle to 43.278° and keep the maximum projected span at 2.483 mm. That candidate needs an actual bond-finger drawing and a 3D recheck. [Bonding plan](../bonding.json)

### Secondary process comparisons

| Reference and wire | SOURCED limit | Result and margin |
|---|---|---|
| [Alter Technology, ESCCON 2023, QFN rule table, PDF p. 10][alter], 25 µm Au | Opening ≥70 µm, pitch ≥75 µm, 3D wire length 0.5–3.5 mm | **FAIL** on opening, −10 µm per axis. Pitch passes by +28 µm. Length passes with +0.0023 mm to the lower limit and +1.026 mm to the upper limit. |
| [Integra Technologies, *General Guide for Assembly Services*, September 2024, molded QFN/CSBGA production row, printed p. 36 / PDF p. 37][integra], 1.00 mil Au | Opening >50 µm, pitch >60 µm, lead-bond length >0.5 mm and <4.0 mm | PASS, +10 µm per axis, +43 µm pitch, +1.294 mm to minimum and +1.526 mm to maximum lead length |
| [EUROPRACTICE 2024, Table 2, PDF p. 2][ep2], 20 µm Au | Opening ≥46 µm, pitch ≥56 µm, length ≤5.0 mm | PASS as a dimensional screen, +14 µm per axis, +47 µm pitch and +2.526 mm to maximum length |
| [Alter Technology, ESCCON 2023, QFN rule table, PDF p. 10][alter], 20 µm Au | Opening ≥60 µm, pitch ≥60 µm, length 0.5–2.5 mm | PASS as a dimensional screen, zero opening margin, +43 µm pitch, +0.0023 mm to minimum and +0.0257 mm to maximum length |

A house applying Alter's limits would need a different qualified process for the existing die, such as its 20 µm Au option. That option clears Alter's opening limit exactly and clears the EUROPRACTICE Table 2 example by 14 µm per axis. The GF180 I/O library sets this pad opening at 60 × 60 µm. The foundry's §9.1 lists the metal-overlap rule PAD.4. Its §9.2 gives default DRC guidelines and directs the designer to the assembly house for acceptable opening values. [GF180MCU I/O library §2.2][gfio] · [GF180MCU Design Manual §9.1][gfrule] · [GF180MCU Design Manual §9.2][gfguide]

## TI outline comparison

All reference limits are **SOURCED** from TI *Digital Power Controllers*, SLUS868H, Rev. H, PDF p. 79, RHA0040B package outline drawing 4219052/A, June 2016. The check compares the concept dimensions with the outline and confirms the corresponding GLB dimensions to within an ASSUMED 1 µm allowance for mesh quantization. [TI package outline][ti]

| Dimension | Concept / GLB | TI value or range | Result and margin |
|---|---:|---:|---|
| Body, X × Y | 6.00 × 6.00 mm | 5.90–6.10 mm per axis | PASS, 0.10 mm to either bound on each axis |
| Leads and pitch | 40 leads, 10 per side, 0.50 mm | 40 leads, 10 per side, 0.50 mm basic | PASS, pitch agrees within 0.001 mm |
| Terminal length | 0.350 mm | 0.30–0.50 mm | PASS, 0.050 mm to the nearer bound |
| Terminal width | 0.220 mm | 0.17–0.27 mm | PASS, 0.050 mm to the nearer bound |
| Exposed pad, X × Y | 4.15 × 4.15 mm | 4.15 ± 0.10 mm per axis | PASS, 0.10 mm to either bound on each axis |
| Height from seating plane | 0.900 mm | ≤1.00 mm | PASS, 0.100 mm below maximum |

## Electrical budget

For the modelled 25 µm Au wire, assume bulk-gold resistivity of 2.44 × 10⁻⁸ Ω·m at 20 °C. Resistance is $R = \rho \ell / (\pi r^2)$. The inductance estimate uses the 3D path length in the low-frequency straight round wire expression $L \approx (\mu_0 \ell / 2\pi)[\ln(2\ell/r) - 0.75]$. It estimates a single conductor's self-inductance. The VPP stimulus is the eFuse document's ASSUMED 20 mA programming current, so the reported drop is a wire-only calculation. [Wire material and model](../../../docs/PACKAGE.md#3d-renders) · [Rosa and Grover, *Formulas and Tables for the Calculation of Mutual and Self-Inductance*, 1912, eq. 95 and Example 70][rosa] · [eFuse sizing current](../../efuse/DESIGN.md#assumptions-assumed-to-be-replaced-by-foundry-data-before-any-tape-out)

| CALCULATED wire | 3D path | Resistance | Self-inductance | Reactance at 20 MHz | Drop at 20 mA |
|---|---:|---:|---:|---:|---:|
| Longest, `pole_id[0]` to pin 11 | 2.47435 mm | 0.1230 Ω | 2.589 nH | 0.325 Ω | — |
| VPP to pin 12 | 2.30172 mm | 0.1144 Ω | 2.375 nH | 0.298 Ω | 2.29 mV |

The longest wire presents only 0.33 Ω of inductive reactance at the 20 MHz clock fundamental. Fast edges and the package return path still require extracted parasitics. No electrical pass/fail budget was specified for voltage drop or inductance.

## Reproduce

Run the [checker](../check_package.py) from the repository root with the existing KLayout and Blender installations. Its JSON includes one row per die pad and bond wire, measured outline dimensions for each terminal, and the screening results.

```sh
QT_QPA_PLATFORM=offscreen klayout -b -r asic/package/check_package.py \
  -rd blender=/path/to/blender
```

[ep1]: https://europractice-ic.com/wp-content/uploads/2020/06/ASIC_Prototype_Packaging_Design_Rules_2024.pdf#page=1
[ep2]: https://europractice-ic.com/wp-content/uploads/2020/06/ASIC_Prototype_Packaging_Design_Rules_2024.pdf#page=2
[epangle]: https://europractice-ic.com/wp-content/uploads/2020/06/ASIC_Prototype_Packaging_Design_Rules_2024.pdf#page=4
[alter]: https://escies.org/download/webDocumentFile?id=69723#page=10
[integra]: https://www.integra-tech.com/uploads/ac5fe383-8aff-4c4e-9950-a0a1abb8091d/Integra-Assembly-Guidelines-September-2024.pdf#page=37
[spt]: https://www.douyee.com/CMS/Uploads/Files/Catalogues/Bonding_Capillary.pdf#page=22
[gfio]: https://gf180mcu-pdk.readthedocs.io/en/latest/IPs/IO/gf180mcu_fd_io/features.html#cell-dimensions
[gfrule]: https://gf180mcu-pdk.readthedocs.io/en/latest/physical_verification/design_manual/drm_09_1.html
[gfguide]: https://gf180mcu-pdk.readthedocs.io/en/latest/physical_verification/design_manual/drm_09_2.html
[ti]: https://www.ti.com/lit/ds/slus868h/slus868h.pdf#page=79
[rosa]: https://nvlpubs.nist.gov/nistpubs/bulletin/08/nbsbulletinv8n1p1_A2b.pdf#page=159
