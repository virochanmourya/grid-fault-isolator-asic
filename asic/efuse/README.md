# efuse_bank24: 24-fuse ID bank (GF180MCU), integrated in the signed-off chip (run full16)

**The fuse bank and its read path are verified in simulation; programming is not (it needs silicon).**

**Programming condition:** VPP 5.0 V with VDD >= 3.3 V, or VPP >= 5.15 V (VPP = DVDD5, the supply of the separate
5 V pad section; applied only while programming, open otherwise). The program pulse itself (>= 20 mA, 10 us per fuse)
is ASSUMED: the PDK fuse model is a fixed 200 / 900 ohm resistor, so the blow is not simulated.

Design notes, assumptions, results and the waiver: [DESIGN.md](DESIGN.md). The chip-level story (5 V VPP section,
runs full13-full16, the brk5 filler fix): `sim/results/gf180_chip_stages.md`, section "eFuse VPP section".

## Contents

| Path | What |
|---|---|
| `DESIGN.md` | architecture, ASSUMED program condition, verification targets and results, OFFGRID waiver, VPP and the pad ring |
| `spice/efuse_bank24.spice` | schematic netlist (SPICE simulation and LVS reference) |
| `spice/read_corners.py`, `prog_rx.py`, `pex_read.py` | deck generators + runners (ngspice-41, PDK models): schematic read 270 corners and program 45 corners; program current with the extracted VPP-bus R and C at VPP 5.0 / 5.15 V (45 corners x fuses 0 / 12 / 23 = 135 cases each); post-layout read 9 corners |
| `spice/decks/` | one deck of each kind at the typical corner (27 C, VDD 3.3 V), as written by the generators: schematic read (comparator offset n / p), program on / off, post-layout read, program with the extracted bus at VPP 5.00 and 5.15 V (fuse 0). The other decks differ in the model corner, temperature, VDD and (program) the selected fuse. The schematic read / program decks are from the 4 Dec sweep, which used RB = 96.00 um (the netlist now has the extracted 96.04 um; 3 corners re-run, identical to 1 mV: header of `results/efuse_bank24_spice.txt`); the read decks add the +/-30 mV comparator offset as a source in series with REF (node REFO) |
| `layout/` | layout generator (Magic, PDK device cells): `build.sh <empty dir>` builds the block, `run_lvs.sh`, `pex.tcl`, `add_prbound.py` (PR boundary for the chip flow) |
| `views/` | LEF, liberty (pin capacitances from SPICE, no timing arcs), Verilog header, generator; the behavioural simulation model is `tb/efuse_bank24_model.sv` |
| `build13/` | the layout used in the chip (run full16): `efuse_bank24.gds.gz` (md5 in `MD5SUMS`), extracted netlist `efuse_bank24_ext.spice` (LVS), `efuse_bank24_pex.spice` (with parasitic C), netgen `lvs.report` ("Circuits match uniquely") |
| `results/` | copies of `sim/results/efuse_bank24_{spice,prog_rx,pex,layout}.txt` and `efuse_ctrl_tb.txt` (the digital controller `rtl/chip/efuse_ctrl.sv`, RTL-SIM) |

## Results (labels as in the result files)

- SPICE, schematic: read 270/270 PASS (5 MOS x 3 resistor corners x -40/27/125 C x VDD 3.0/3.3/3.6 V x comparator
  offset +/-30 mV), margin >= 77 mV; program 45/45 PASS, 20.65-23.76 mA at VPP 5.0 V; VPP leakage <= 0.857 uA.
- SPICE with the extracted VPP bus (45 corners x 3 fuses): VPP 5.0 V 131/135 cases >= 20 mA (all corners with VDD >= 3.3 V pass; VDD 3.0 V
  min 19.58 mA), VPP 5.15 V 135/135 (min 20.07 mA): hence the programming condition above.
- Post-layout read (extracted C): 9/9 PASS, smallest margin 77 mV.
- Read current target 0.5 mA +/-20 % NOT MET (0.33-0.73 mA); the read is ratiometric, so the decision is unaffected.
- Layout: Magic DRC 0, netgen LVS unique match (107 devices, 94 nets), KLayout PDK deck OFFGRID only (from the PDK
  efuse cell: waiver), antenna 0.
- In the chip (run full16): GLS CASE=FUSE (max_ss SDF) PASS 6/6, 0 timing-check violations
  (`sim/results/chip_gls_tb_gls_full16_max_fuse.txt`): program through the UART command, verify, fused ID after reset.
