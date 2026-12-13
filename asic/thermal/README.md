# Full16 activity power

This analysis uses the signed-off GF180 chip netlist and the short two-node gate-level regression in [`tb/chip_tb.sv`](../../tb/chip_tb.sv). The testbench exercises reset release, Teensy sampling under healthy load, and a BLOCK frame transmitted by node B and decoded by node A during a fault window. The VCD covers node A at `chip_tb/u_chip0/u_n`. It includes the pad ring and the chip core. The behavioural radio, testbench stimulus, and neighbouring chip are outside the reported die power.

Vivado XSim runs with specify blocks disabled and without SDF. The result includes functional transitions from this scenario. Delay-induced glitches, normal long-duration operation after the start-up delay, and eFuse programming activity are outside the window. The existing macro Liberty has signal timing and capacitance for STA but no characterised eFuse internal and leakage power. The VCD therefore does not establish that the macro's real idle power is zero.

OpenSTA runs in the local LibreLane image used for sign-off. Each analysis reads the same nominal-RC SPEF and resolved SDC from the original run, the associated GF180 standard-cell and IO Liberty files, and the repository's eFuse macro Liberty. Nominal RC is held fixed across the three process, voltage, and temperature combinations. The IO Liberty voltages differ slightly from core voltages at ss and ff, following the original flow. Each corner is calculated first with the tool's default activity and then with the same VCD. The `Clock` group is the clock network reported by OpenSTA. Flip-flop internal power remains in `Sequential`.

The simulator records flat net transitions. OpenSTA 2.7.0 looked up VCD variable names as pins in a diagnostic run. The alias script adds leaf-pin declarations from the linked netlist's pin-to-net map and reuses the recorded event identifiers. It preserves the waveform event stream. Top-level vectors stay in native form. Coverage is the percentage of pins directly assigned VCD activity by `report_activity_annotation`. OpenSTA still propagates activity where applicable. Physical supply pins and some unconnected pins appear in the tool's denominator.

## Reproduce

Run from the repository root with the original full16 run directory, its nominated PDK, Vivado tools, and the locally available LibreLane image. The compressed netlist is read from the committed sign-off evidence. The extracted SPEF and resolved SDC come from the original run and are identified in the report. Use an ignored scratch directory with space for the waveform and its copy.

```sh
run_dir=/path/to/full16
work=.notes/thermal
bash asic/thermal/run_gls.sh "$work/gls"
bash asic/thermal/run_power.sh "$run_dir" "$work/sta"
python3 asic/thermal/alias_vcd.py "$work/gls/chip_a.vcd" "$work/sta/pin_nets.tsv" "$work/sta/chip_a_pins.vcd"
bash asic/thermal/run_power.sh "$run_dir" "$work/sta" chip_a_pins.vcd
python3 asic/thermal/summarize_power.py "$work/sta" "$work/sta/summary.csv"
```

All power outputs are CALCULATED. The summary and raw reports use watts. The compressed instance reports retain the OpenSTA names and all instances, including physical-only cells with zero reported power.

## Recorded run

- [Gate-level regression output](reports/gls_g4.txt). Vivado XSim 2026.1 finished the CALCULATED 27.350 ms window in about 10 min 18 s of elapsed simulation wall time. It verified the BLOCK transmission and reception. The last VCD timestamp was 27.349976 ms.
- [Power and coverage summary](reports/summary.csv). OpenSTA 2.7.0 reproduced the typical default total of 27.85 mW (CALCULATED), rounded to two decimal places as in the main README. Direct VCD activity covered 84,426 of 86,033 reported pins (CALCULATED, 98.13%) at all three nominal-RC corners. The unannotated set includes 1,368 pins named for supply rails.
- [Input fingerprints](reports/inputs.sha256). The nominal SPEF and resolved SDC are original full16 run files. The committed netlist matched the original run's final netlist byte for byte after decompression.

## HotSpot steady-grid precision

The die map uses HotSpot upstream revision `f18831e48cef5d62580585cca0d7fab6c71bc3cc` with the local [precision patch](hotspot_precision.patch). In `temperature_grid.c` line 1287, `dump_steady_temp_grid` changes the temperature format from `%.2f` to `%.6f`.

```diff
-          fprintf(fp, "%d\t%.2f\n", i*model->cols+j,
+          fprintf(fp, "%d\t%.6f\n", i*model->cols+j,
```

From this repository's root, apply the patch to a clean HotSpot source tree at that revision and rebuild the bundled solver.

```sh
hotspot_dir="$HOME/tools/HotSpot"
git -C "$hotspot_dir" apply "$PWD/asic/thermal/hotspot_precision.patch"
make -C "$hotspot_dir" hotspot
```

The patch preserves more digits in the steady-state grid output. The solver equations and convergence criteria are unchanged. The wrapper requires the higher-precision output and archives six decimal places in the silicon grid. [Die-map reproduction commands](../../docs/THERMAL.md#reproduce-the-die-map)
