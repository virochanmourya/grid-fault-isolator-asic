# Full16 power and thermal analysis

This analysis uses the signed-off LTGFI-180 layout and the [QFN-40 package concept](PACKAGE.md). The chip has not been fabricated. Power is calculated from the netlist and Liberty models, and temperature is estimated with a package proxy.

## Activity-annotated power

The [short two-chip gate-level test](../asic/thermal/reports/gls_g4.txt) exercises reset release, normal Teensy sampling, and a BLOCK radio frame sent by node B and decoded by node A. The CALCULATED simulation window is 27.350 ms. The VCD captures node A, including its pad ring, at a 1 ps timescale and a 50 ns clock period. Vivado XSim 2026.1 ran without SDF or specify timing, so delay-induced glitches are excluded. The behavioural radio, neighbouring chip, and the board’s own dissipation are outside the die power reported here.

OpenSTA 2.7.0 in LibreLane 3.0.17 reads the full16 netlist, resolved SDC, nominal-RC SPEF, and the corner-specific core and IO Liberty libraries. The same nominal RC is used at each process, voltage and temperature point. Direct VCD annotation covers 84,426 of 86,033 pins (CALCULATED, 98.13%). The flow, input fingerprints, and report definitions are recorded with the archived power results. [Reproduction and input provenance](../asic/thermal/README.md) · [Power and coverage summary](../asic/thermal/reports/summary.csv)

All values below are CALCULATED in milliwatts. Clock power forms part of the total.

| Sign-off corner | Activity | Internal | Switching | Leakage | Total | Clock network |
|---|---|---:|---:|---:|---:|---:|
| tt, 25 °C | Default | 21.32815 | 6.51919 | 0.003141 | 27.85048 | 13.04592 |
| tt, 25 °C | VCD | 21.33353 | 6.55561 | 0.003188 | 27.89233 | 13.04592 |
| ss, 125 °C | Default | 17.92112 | 5.39071 | 0.026817 | 23.33865 | 10.70046 |
| ss, 125 °C | VCD | 17.92487 | 5.42126 | 0.026861 | 23.37299 | 10.70046 |
| ff, −40 °C | Default | 25.79529 | 7.81783 | 0.003708 | 33.61683 | 16.07515 |
| ff, −40 °C | VCD | 25.78702 | 7.86121 | 0.003760 | 33.65199 | 16.07515 |

## Where the power goes

At the typical corner, the clock network accounts for about 47% of total power, and OpenSTA's Clock and Sequential groups together account for about 99% in both modes (CALCULATED). The clock tree drives all 3,420 flops every cycle. Their mean observed Q activity was 0.0042 binary transitions per cycle, and 1,842 of 3,420 (53.86%) had no observed binary transition in the window. That zero-transition count includes 41 outputs that stayed in an unknown simulation state. [Reset-held control and flop activity](../asic/thermal/reports/reset_control.md)

Holding reset asserted for 100 µs reduced switching outside the Clock group by 69.47% with the same clock rate and direct VCD coverage (CALCULATED). This confirms that the VCD data changes the power estimate. Clock gating for idle blocks and a slower clock for logic that mostly waits are possible next optimisations. Both options remain unimplemented.

## Junction temperature estimate

The thermal proxy is the Texas Instruments UCD3028 in its RHA package. The datasheet's thermal-information table gives a SOURCED junction-to-ambient resistance of **29.4 °C/W** and junction-to-top characterization parameter of **0.2 °C/W**. Footnotes 2 and 5 identify the simulated JEDEC JESD51-7 high-K board and JESD51-2A natural-convection conditions. TI identifies this board as the four-layer 2s2p test configuration. The matching SOURCED RHA0040B outline shows the 6 × 6 mm body, 40 terminals at 0.50 mm pitch, and nominal 4.15 mm square exposed thermal pad. [TI Digital Power Controllers, SLUS868H, p. 20](https://www.ti.com/lit/ds/symlink/ucd3040.pdf#page=20) · [TI drawing 4219052/A, PDF p. 79](https://www.ti.com/lit/ds/symlink/ucd3040.pdf#page=79) · [TI Semiconductor and IC Package Thermal Metrics, SPRA953D, §1.2 and Table 3-1](https://www.ti.com/lit/an/spra953d/spra953d.pdf#page=3)

The CALCULATED estimate is $T_j = T_a + P\,\theta_{JA}$. It uses the highest reported VCD power, ff at 33.65199 mW, as the conservative power input for every ambient and shows tt at 27.89233 mW beside it. The activity runs use nominal parasitics; the sign-off max_ff corner (maximum parasitics) reports 34.097 mW with default activity, which would raise every junction estimate by 0.013 K (71.00 °C at 70 °C ambient). The 125 °C comparison point is the hottest sign-off temperature, as recorded in the ss report names. Its margin is a comparison with the analysed corner temperature. The SOURCED 29.4 °C/W is a JEDEC 2s2p proxy for package comparison. This die and its intended board have no measured junction-to-ambient resistance. [Sign-off STA reports](../asic/gf180_chip/signoff/full16/reports/sta/)

| Ambient (ASSUMED) | ff bound Tj | ff margin to 125 °C | Typical Tj | Typical margin to 125 °C |
|---|---:|---:|---:|---:|
| 25 °C, lab | 25.99 °C | 99.01 °C | 25.82 °C | 99.18 °C |
| 45 °C, hot day | 45.99 °C | 79.01 °C | 45.82 °C | 79.18 °C |
| 70 °C, sun-exposed pole enclosure | 70.99 °C | 54.01 °C | 70.82 °C | 54.18 °C |

At high ambient, the chip is thermally closer to the hot ss corner than to ff at −40 °C. The ss result of 23.37299 mW gives a 0.69 °C rise with the same package proxy (CALCULATED), about 0.30 °C below the ff bound. The corners also differ in process and supply voltage, so this comparison does not interpolate power as a function of temperature alone.

## Die temperature map

OpenROAD revision `dcf36133a3` reads the final DEF with the original PDK LEFs and the eFuse macro LEF. It exports the die boundary, the standard-cell row envelope, and every placed instance's bounding box. The floorplan is tiled using the inner pad-ring edges, the two south VPP break cells, the eFuse footprint, and a 32 × 32 base core grid (ASSUMED resolution, approximately 35 µm per tile). It cuts intersecting tiles around the macro, merges the two 0.96 µm slivers into the south periphery, and assigns each instance by the centre of its placed bounding box. All 71,860 instance rows joined, and the 1,018 blocks cover 4.004001 mm², exactly the 2.001 × 2.001 mm DEF die area (CALCULATED). [Floorplan and power map](../asic/thermal/model/full16.flp) · [Geometry and conservation checks](../asic/thermal/model/mapping.json)

Each block sums the CALCULATED ff VCD instance powers. The raw sum is 33.65214048 mW. A uniform factor of 0.9999954973 brings it to the OpenSTA grouped total of 33.65198895 mW while retaining the spatial distribution. IO-cell power is 0.14526 mW after normalization. The trace includes the macro's reported idle power. The macro Liberty does not characterize internal and leakage power, and the scenario does not program the fuses. [Per-block powers](../asic/thermal/model/blocks.csv) · [Power trace](../asic/thermal/model/full16_ff.ptrace)

The stack represents heat flowing through silicon, die attach and the exposed pad toward an effective board boundary. The board region is a homogeneous local proxy for copper, vias and dielectric. The package reference sets the target for the fitted boundary. [Layer file](../asic/thermal/model/stack.lcf) · [Solver inputs](../asic/thermal/model/hotspot.config) · [HotSpot layer-file specification](https://github.com/uvahotspot/HotSpot/wiki/File-Types#layer-configuration-file-lcf)

| Layer or setting | Input | Basis |
|---|---|---|
| Silicon | 200 µm thick, 130 W/(m·K), 1.63 MJ/(m³·K) | ASSUMED nominal thinned silicon and effective bulk properties |
| Die attach | 20 µm thick, 1.5 W/(m·K), 1.80 MJ/(m³·K) | ASSUMED concept thickness and effective adhesive properties |
| Exposed pad | 4.15 mm square, 160 µm thick, 385 W/(m·K), 3.45 MJ/(m³·K) | SOURCED nominal outline side, ASSUMED concept lead-frame thickness and copper properties |
| Effective board | 12 mm square, 1.60 mm thick, 8 W/(m·K), 1.80 MJ/(m³·K) | ASSUMED local spreading region and homogenized properties |
| Convection and grid | 343.15 K ambient, fitted boundary 16.299018 K/W, 256 × 256 solver grid | ASSUMED enclosure case and grid resolution. Boundary is CALCULATED from the fit |

HotSpot appends the exposed pad (`s_spreader`, `t_spreader`) and effective board (`s_sink`, `t_sink`) after the silicon and die-attach layers in the LCF. The fit varies only `r_convec`. All layer geometry and material properties are held fixed. [Final configuration](../asic/thermal/model/hotspot.config) · [Calibration history](../asic/thermal/reports/hotspot_calibration.csv)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/chip_thermal_map.png">
    <img src="assets/chip_thermal_map_light.png" alt="Calculated die temperature at 70 degrees Celsius ambient, with a mean of 70.989, a peak of 71.067 and a minimum of 70.941 degrees Celsius. The interpolated map includes labelled isotherms and a peak marker near the centre of the digital core." width="92%">
  </picture>
</p>

| CALCULATED result at 70 °C ambient | Value |
|---|---:|
| Area-weighted mean silicon temperature | 70.989 °C |
| Peak silicon temperature | 71.067 °C |
| Minimum silicon temperature | 70.941 °C |
| Peak-to-minimum difference | 0.127 K |
| Maximum local gradient on the reported grid | 0.232 K/mm |
| Mean rise from HotSpot | 0.989366 K |
| Target rise from power × θJA | 0.989368 K |
| Difference from the rise target | −0.000205% |

The 256 × 256 HotSpot grid has 7.82 µm cells and records temperatures to six decimal places in kelvin. The peak is in `core_r16_c18` at die coordinates (1.083, 1.004) mm from the southwest origin. The local gradient is the largest finite-difference slope magnitude on the solver grid. The plot interpolates the grid for display and marks the hottest solver cell. The mean-rise agreement is a calibration check. Independent package validation would require thermal measurements or a detailed model of the actual assembly. [Calculated grid in kelvin](../asic/thermal/reports/hotspot_die_grid_K.csv) · [Grid summary and coordinates](../asic/thermal/reports/hotspot_summary.json)

### Reproduce the die map

Build HotSpot with the [steady-grid precision patch](../asic/thermal/README.md#hotspot-steady-grid-precision) before running the solver wrapper.

```sh
run_dir=/path/to/full16
bash asic/thermal/extract_geometry.sh "$run_dir" .notes/thermal/geometry
python3 asic/thermal/build_floorplan.py .notes/thermal/geometry/geometry.tsv asic/thermal/model
python3 asic/thermal/run_hotspot.py --fit --output .notes/thermal/hotspot/check
python3 asic/thermal/plot_thermal.py
```

The die-map run used the bundled HotSpot solver built from upstream revision [`f18831e`](https://github.com/uvahotspot/HotSpot/tree/f18831e48cef5d62580585cca0d7fab6c71bc3cc). Running the solver wrapper without `--fit` uses the stored calibrated boundary. The figure generator uses the archived silicon grid and summary. The archived grid lists rows from north to south and temperatures in kelvin.

The model is an engineering estimate for one scenario using zero-delay simulated activity, an unmeasured package resistance and assumed assembly properties. A production electrothermal study could use Cadence Voltus and Celsius, Ansys RedHawk-SC Electrothermal, or a package and enclosure model in Icepak or Simcenter Flotherm.
