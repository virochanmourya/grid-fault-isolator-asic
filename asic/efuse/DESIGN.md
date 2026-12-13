# efuse_bank24: 24-fuse ID bank for the GF180 pole-node chip (eFuse pass 2)

Status (5 Dec 2026): read path and program path verified in SPICE (schematic, 270 read + 45 program corners, all
PASS; post-layout read 9/9 PASS); layout done (asic/efuse/layout): Magic DRC 0, netgen LVS unique match, KLayout PDK
deck clean except OFFGRID of the PDK efuse cell itself (waiver below), antenna 0. Integrated in the chip and signed
off (run full16, branch gf180-efuse-vpp5, tag gf180-signoff-full16): the 5 V program supply reaches the bank through
a separate 5 V pad section (option A, see "VPP and the pad ring"). Programming condition: VPP 5.0 V with
VDD >= 3.3 V, or VPP >= 5.15 V.
Digital controller rtl/chip/efuse_ctrl.sv (RTL-SIM PASS with a behavioural bank, tb/efuse_ctrl_tb.sv).
Wording for the report: "the fuse bank and its read path are verified in simulation; programming is not (it needs
silicon)."

## What the PDK gives (gf180mcuD, open_pdks 54435919)

- eFuse device `efuse` (gf180mcu_fd_pr): fixed layout `efuse_cell`, 11.28 x 4.38 um, poly link, terminals `in` / `out`
  on Metal1; DRC rule deck `efuse.drc`, LVS extraction `efuse_*.lvs`; SPICE model `efuse` in sm141064.ngspice:
  a resistor of 200 ohm (intact, maximum spec) or 900 ohm (programmed, minimum end-of-life value), parameter pblow.
- Not in the open PDK: a fuse array macro, the program condition (current, voltage, pulse width) and read circuits.

## Assumptions (ASSUMED, to be replaced by foundry data before any tape-out)

| Item | Value | Why |
|---|---|---|
| Program voltage on VPP | 5.0 V, external pad, applied only while programming | 6 V devices are available; typical 180 nm poly eFuse |
| Program current through the fuse | >= 20 mA | typical poly eFuse blow current (10-30 mA); not in the PDK |
| Program pulse | 10 us per fuse (T_PGM_US in efuse_ctrl) | typical 1-100 us range |
| Read current | 0.5 mA, 2 us per bit | 1/40 of the program current: no read disturb |
| Intact / programmed resistance | <= 200 ohm / >= 900 ohm | PDK SPICE model limits |

## Architecture (one sense amplifier, 24-way read multiplexer)

```
VPP pad ──┬───────────────┬─── ... ───┐            (5 V only while programming; open otherwise)
          │               │           │
        [F0]            [F1]   ...  [F23]          PDK efuse cells, `in` on the VPP bus
          │ A0            │ A1        │ A23
   MP0 ───┤        MP1 ───┤           ...          program NMOS nfet_06v0, W = 200 um, gate = pgm_sel[i] (3.3 V)
          │ (to VSS)      │
   MS0 ───┴──┐     MS1 ───┴──┐                     read select switches (nfet_06v0), gate = rd_sel[i]
             └───────────────┴──── SNS ── I_rd 0.5 mA (PMOS source, on with rd_en) ── comparator (+)
VPP bus ── MRG (nfet_06v0, gate rd_en) ── VSS      grounds the fuse bus while reading
REF: I_rd copy ── MSR (dummy select, on) ── R_ref 450 ohm (ppolyf) ── MRGR (dummy of MRG) ── VSS  -> comparator (-)
comparator: PMOS-input clocked latch (strobe rd_latch), output q = 1 when V(SNS) > V(REF) (fuse programmed)
```

V(SNS) = I_rd x (R_fuse + R_MS + R_MRG + bus), V(REF) = I_rd x (R_ref + R_MSR + R_MRGR): the switch resistances appear
on both sides. At 0.5 mA (CALCULATED): intact 200 ohm -> 0.10 V, reference 450 ohm -> 0.225 V, programmed 900 ohm ->
0.45 V, plus about the same switch drop on both inputs. Margins 0.125 V / 0.225 V against comparator offset (target
3 sigma < 30 mV) and current-copy mismatch (target < 5 %).

Sequential read: the controller selects one bit (rd_sel one-hot), waits 2 us, strobes rd_latch, samples q; 24 bits
in about 60 us after reset. (The present efuse_ctrl reads all bits in parallel: to be changed to this sequence
together with the macro; its unit test then uses a per-bit behavioural model.)

Program NMOS sizing (CALCULATED from the assumptions, to be checked in SPICE): 20 mA at Vds <= 1 V with Vgs = 3.3 V
on a 6 V NMOS: about 100-150 uA/um in the linear region -> W >= 200 um (10 fingers x 20 um, L = 0.7 um minimum for
nfet_06v0). Fuse drop at 20 mA: 4 V (200 ohm) -> VPP 5 V leaves about 1 V for the NMOS.

## Verification targets (fixed before simulation)

1. SPICE (ngspice, PDK models sm141064, corners typical / ss / ff (MOS) x res corners, -40 / 27 / 125 C):
   fuse 200 ohm reads 0 and 900 ohm reads 1 in every corner, with the comparator offset included as a Monte Carlo
   or as +/-30 mV worst case; read current 0.5 mA +/-20 %.
2. Program path (SPICE): with VPP 5 V and pgm_sel high, fuse current >= 20 mA in every corner (intact 200 ohm);
   with pgm_sel low, leakage < 1 uA. (The blow itself is not modelled: programming is NOT verified.)
3. Layout: KLayout PDK DRC clean; LVS (PDK KLayout deck) clean against the schematic netlist.
4. Wording for the report: "the fuse bank and its read path are verified in simulation; programming is not (it needs
   silicon)."

## Layout tooling (1 Dec 2026 evening, probes only)

- The PDK's KLayout PCells need gdsfactory + numpy (not in the host KLayout Python nor in the LibreLane image): not
  used (not installed).
- Magic 8.3.623 in the LibreLane image has the GF180 device generators (gf180mcuD.tcl: nfet_06v0, nfet_03v3,
  pfet_03v3, ppolyf_u, ...) and the efuse cell (libs.ref/gf180mcu_fd_pr/mag/efuse_cell.mag): usable without any
  install. Run headless: `magic -dnull -noconsole -rcfile <pdk>/libs.tech/magic/gf180mcuD.magicrc <script.tcl>` with
  PDK_ROOT=<ciel version dir> and PDK=gf180mcuD; `magic::gencell gf180mcu::nfet_06v0 <name> w 20 l 0.7 m 1 nf 10`
  (parameters as separate words). Probe: one nfet_06v0 + efuse_cell, Magic DRC 0.
- Generated nfet_06v0 w 20 nf 10: 13.9 x 22.1 um with its own guard ring; 11 source/drain metal-1 columns at a 1.22 um
  pitch (units 5 nm, magscale 1 10); one gate contact per finger at top and bottom, not strapped; no terminal labels.
  Open layout task: strap the 10 gate pads (metal-1 gap to the S/D columns only 0.175 um -> metal 2 over via1 or a
  poly bar), strap S and D columns with metal 2, then the tile, the bus straps, the sense block, DRC (Magic + KLayout
  deck) and LVS (netgen against spice/efuse_bank24.spice).
- ngspice still needed for the read-path simulation (installed later the same day: ngspice-41, see Results).

## Results (4 Dec 2026; numbers in sim/results/efuse_bank24_spice.txt, efuse_bank24_pex.txt, efuse_bank24_layout.txt)

Sizing as built (spice/efuse_bank24.spice): R_ref ppolyf_u 2 x 2.15 um = 447 ohm typical (370 res_ff / 525 res_ss);
bias RB ppolyf_u serpentine 4 x 24.95 um (Magic extracts 96.04 um) -> I_rd 0.49 mA typical.

| Target (fixed before simulation) | Result (SPICE) |
|---|---|
| 1. 200 ohm reads 0, 900 ohm reads 1, every corner, +/-30 mV comparator offset | 270/270 PASS (MOS tt/ss/ff/fs/sf x res tt/ss/ff x -40/27/125 C x VDD 3.0/3.3/3.6 V x offset +/-30 mV); margin before offset >= 77 mV (intact) / 128 mV (programmed) |
| 1. read current 0.5 mA +/-20 % | NOT MET: 0.33-0.73 mA (90 of 270 corners outside 0.4-0.6 mA). The bias is a poly resistor (+/-20 % process) under VDD - Vsg (+/-10 % supply); the read is ratiometric (SNS and REF from the same mirror), so the decision is unaffected; read disturb: 0.73 mA = 1/28 of the 20 mA program current |
| 2. program current >= 20 mA, intact fuse, VPP 5.0 V | 45/45 PASS: 20.65-23.76 mA, program NMOS Vds <= 0.87 V |
| 2. VPP leakage, all PGM low, < 1 uA | PASS: max 0.857 uA (ff, 125 C) |
| post-layout (extracted C) read, 9 corners | 9/9 PASS, smallest margin 77 mV (ss MOS, res_ff, 125 C, 3.0 V, intact fuse) |
| 3. layout DRC / LVS | Magic DRC 0; netgen LVS unique match (107 devices, 94 nets); KLayout PDK deck: OFFGRID only, from the PDK efuse cell (waiver); antenna 0 |

Assumed programming pulse (sizes the 6 V NMOS; ASSUMED, not in the PDK): VPP 5.0 V, >= 20 mA through the intact
200 ohm fuse, 10 us per fuse (efuse_ctrl T_PGM_US), one fuse at a time, 10 us gap. MP = nfet_06v0 10 x 20 um / 0.7 um
gives 20.65 mA at ss / 125 C / VDD 3.0 V (gate drive = VDD). The blow itself (current density, time, final
resistance) is not modelled: the PDK model only switches 200 -> 900 ohm.

Findings on the way (each one fixed, details in the [stages log](../../sim/results/gf180_chip_stages.md)):
- sa_cmp polarity: the first netlist comment had the comparator reversed, so the bank read INVERTED (intact = 1).
  Found only after the simulator time step was fixed: with ngspice's default maximum step (tstop/50) the integrator
  damps the latch regeneration and the outputs sit at the metastable point; at 0.5 ns the decision race is resolved
  wrongly in some corners. 0.1 ns and 0.05 ns give identical results (checked on 10 extreme cases).
- Magic: 'gds write' or 'drc check' before 'extract' stops the ppolyf_u resistors from being extracted (LVS: 0 vs 2).
- PDK generators: minimum-length 3.3 V devices with contacts on 100 % of the width violate M1.2a (Magic); PMOS with
  one uncontacted gate end violate NP.12 / PP.3cii (KLayout): diffcov 80 and gate contacts at both PMOS ends.

OFFGRID waiver: the PDK efuse cell (libs.ref/gf180mcu_fd_pr/gds/efuse.gds) has its y coordinates on a 0.001 um grid
(0.001 um off the 0.005 um manufacturing grid); the KLayout deck on the unmodified cell alone gives 68 OFFGRID items.
In the block the same cell gives those items plus 288 metal-1 OFFGRID vertices where the block's wires join the
cell's off-grid pads. To be fixed by the foundry cell (or a re-gridded copy) before any tape-out.

## VPP and the pad ring (decision A, 4 Dec 2026)

The PDK's analog pad gf180mcu_fd_io__asig_5p0 (the only pad that passes a supply to the core) has ESD diodes
ASIG5V -> DVDD and DVSS -> ASIG5V. The chip has one 3.3 V IO ring (DVDD = VDD = 3.3 V), so a 5 V VPP on that pad
forward-biases the diode to DVDD: VPP is clamped near 4 V and the program current flows into the 3.3 V supply.
Options: (A) a separate 5 V IO power segment for VPP (brk5 break cells, its own DVDD pad at 5 V); (B) VPP on an
asig_5p0 pad at <= 3.3 V: program current 14.1-15.7 mA (SPICE, 4 corners) instead of >= 20 mA; (C) no chip
integration: full12 stays the signed-off chip, the bank is a verified stand-alone macro. Note for (B) and (A): VPP
must be left open (not tied to a supply) while reading, because MRG grounds the fuse bus during every read.

Decision (4 Dec 2026): (A), with a limit of 3 flow runs or about 24 h, else (C). Note on (B): its 14.1-15.7 mA
was a schematic number (ideal wiring); the R-extracted path below would give less.

### A: a separate 5 V IO power section (branch gf180-efuse-vpp5)

South side, from the west: pole_id[0] | brk5 | dvss | asig_5p0 (vpp_PAD) | dvdd (DVDD5) | brk5 | pole_id[1..3] |
dvdd_s | pole_id[4..5] | dvss_s. Facts it rests on (PDK GDS / LEF / CDL, checked 4 Dec 2026):
- brk5 (and brk2) carry only the VSS rail (M3-M5): DVDD, DVSS and VDD are cut. A flattened metal-only connectivity
  check of the section (KLayout) gives one isolated net DVDD + VDD rows (owned by the section's dvdd pad, net DVDD5)
  and DVSS = VSS, so the core rails VDD / VSS of the chip are unchanged (the 3.3 V ring becomes a "C").
- asig_5p0 has diodes DVSS -> DVDD, DVSS -> ASIG5V, ASIG5V -> DVDD and a capacitor, nothing to VDD / VSS: with
  DVDD = DVDD5 = the programming supply, VPP at 5 V does not forward-bias anything. The dvdd / dvss pads hold an
  RC-triggered clamp DVDD-DVSS only. The pad liberty has 5.0 V corners; the 6 V devices of the bank take 5 V.
- Programming: VPP and DVDD5 come from the same 5 V supply (ASSUMED; one bench supply on both bond pads), applied
  only while programming. Reading: VPP must be open (MRG grounds the fuse bus). Power-up / power-down with the 3.3 V
  chip on and the section at 0 V is safe: no diode from the 3.3 V rails into the section (brk5 cuts every rail but
  VSS), and the 6 V program NMOS gates are driven from VDD (3.3 V) by the core, so a PGM line can only conduct
  when the core drives it; with VPP open nothing flows.
- Gate drive of the program NMOS: 3.3 V core logic (VDD 3.0-3.6 V) on a 6 V NMOS whose drain sits at about
  1 V during the pulse: enough (see prog_rx below), and no level shifter is needed.

Layout changes to the bank for the chip (layout/gen_layout.py; block 772.94 x 61.99 um, Magic DRC 0, LVS unique,
107 devices): the array starts at x 50 um, a VSS feed column (metal 2-4, x 1-46 um) and a metal 2-4 VPP plate
along the block's top edge, metal-2 A plates and via-1 columns per tile (lower path resistance), a metal-4 VDD
strip for the chip's metal-5 grid. Views for the flow: views/gen_views.py (LEF with a metal-4 obstruction over the
analog periphery, Verilog black box, Liberty with pin capacitances from SPICE and no arcs, tb behavioural model);
layout/add_prbound.py adds the PR boundary (GDS 0/0) that LibreLane's stream-out needs.

Chip integration (asic/gf180_chip): the macro u_efuse is placed flipped (FS) at (565.5, 442) um, its VPP plate and
VSS feed on the core edge right above the section; two metal-2 special wires (pdn_cfg_chip.tcl) join the asig_5p0
ASIG5V strips (x 669.34-713.66 um) and the dvss pad's core-side DVSS pins (x 566.5-611.5) to the macro edge
(y 376 -> 442 um, abutting the macro pins), about 0.13 ohm each (ESTIMATED, 0.09 ohm/sq). LibreLane needed three
script changes: pad_cfg_chip.tcl puts the VDD pins of the section's pads and 24 fillers on DVDD5 before
connect_by_abutment (the standard-cell rule '.*' / VDD had put them on VDD), and places the vpp_PAD terminal on
metal 2 (-allow_non_top_layer: asig_5p0 has no metal-5 shape on its pin); pdn_cfg_chip.tcl draws the straps.

Program path with wiring resistance (spice/prog_rx.py on the R+C extraction of the flattened block, layout/
rx_extract.sh; pad and strap resistances 1.2 ohm VPP / 0.5 ohm VSS ESTIMATED; MOS 5 corners x 3 temperatures x
VDD 3.0 / 3.3 / 3.6 V, fuses 0 / 12 / 23; numbers in sim/results/efuse_bank24_prog_rx.txt):
- VPP 5.00 V at the pad: 131/135 >= 20 mA (19.58-22.55 mA); every case with VDD >= 3.3 V passes (min 20.21 mA);
  the 4 misses are VDD 3.0 V corners (min 19.58 mA, -2.1 %).
- VPP 5.15 V at the pad: 135/135 (min 20.07 mA).
- The rest of the loss sits in the PDK fuse cell's own head / contact resistance (5.4 ohm 'in' side, about 3.4 ohm
  'out' side, included in the extraction; the 200 ohm model value may already contain it, so this is conservative).
Programming condition (written into the chip notes): VPP = DVDD5 = 5.0 V with VDD >= 3.3 V, or VPP >= 5.15 V
(5.0 V +3 %) at any VDD in 3.0-3.6 V. Both inside the 6 V device rating.

Result (limit agreed before starting: 3 flow runs, full13-full15, 4 Dec 2026; a 4th run, full16, added on
5 Dec; history in sim/results/gf180_chip_stages.md, "eFuse VPP section"):
- full13: stopped at step 31 (detailed placement check: the metal-2 straps reached 1 um into the macro); fixed by
  ending them at the macro edge.
- full14: placed and routed; stream-out needed the macro's PR boundary (fixed, add_prbound.py, run resumed from
  Magic.StreamOut); Magic DRC 439 + illegal overlap 282, all where pdngen ran the core ring's west metal-4 leg into
  the first south pad (dvdd_s, x 415); fixed by the south pad order (pole_id[0] first, dvdd_s at x 1202).
- full15: everything clean except 2 x KLayout M1.2b ("space to wide metal 1", 0.3 um) at x 513.4 and 855.4 um,
  y 94.4 um, in the fill5 filler 3 um west of each brk5 (place_io_fill fills a 28 um gap largest-first:
  fill10 fill10 fill5 fill1 fill1 fill1 | brk5); not on the waiver list, so the 3-run limit ended with option C.
- full16 (the added run): the order was reproduced on a strip of PDK pad cells with the same deck (1 x
  M1.2b at the same spot) and four other orders were clean; pad_cfg_chip.tcl now moves the fill5 against the brk5
  (fill1 fill1 fill1 fill5 | brk5): same gaps, same pad positions. Result: Magic DRC 0, illegal overlap 0, LVS unique
  (vpp_PAD a top-level port, DVDD5 a separate net), XOR 0, antenna 0, route DRC 0, setup / hold met in 9 corners
  (worst +5.18 / +0.149 ns), IR drop 0.20 / 0.33 mV (VDD / VSS); KLayout PDK deck: main = CUP.3 (pad cells) and
  OFFGRID (PDK efuse cell) only, both waived; density 0; antenna 0. Signed off: tag gf180-signoff-full16.
  full12 (tag gf180-signoff-full12, no fuse bank) stays as the earlier sign-off.
