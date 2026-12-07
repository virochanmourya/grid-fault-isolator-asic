# GF180 pole-node chip: physical-design stages (lora_pole_chip, branch gf180-chip)

One section per stage, appended as the flow runs: what the stage did, key numbers, what broke and how it was
fixed, and interview points. Labels: CALCULATED (tool or formula), RTL-SIM, DESIGN (a chosen value), ASSUMED.

Design: `lora_pole_chip` = gf180mcu_fd_io pad ring (33 pads) around `lora_pole_core` (metering and protection
core copy in lora_pole mode + LoRa node core + status UART), rtl/chip/ and asic/gf180_chip/.
PDK: GF180MCU gf180mcuD (open_pdks 54435919, 5 metal layers), standard cells gf180mcu_fd_sc_mcu7t5v0 (7-track,
site 0.56 x 3.92 um), pads gf180mcu_fd_io. Flow: LibreLane 3.0.17 `Chip` flow (Classic + pad ring, seal ring,
filler, density), Docker image ghcr.io/librelane/librelane:3.0.17. Run area /opt/asic/lora_pole_chip (not in git).
Constraints (DESIGN): clock 20 MHz (50 ns; 25 MHz until 3 Dec 2026, see Stage 0 and the sign-off stage) on clk_PAD through the Schmitt input pad, one 3.3 V supply for IO and
core (fd_io pads short the IO and core rings), STA in 9 corners = {min, nom, max} RC x {tt 25 C 3.30 V,
ss 125 C 3.00 V, ff -40 C 3.60 V} (pads: tt 3.30 V, ss 2.97 V, ff 3.63 V), every corner counts for violations.

## Stage 0: RTL and verification at 25 MHz, then 20 MHz (before any layout)

What was done: a chip core `lora_pole_core` (rtl/chip/) built from the verified FPGA demo top: same metering core
copy (lora_pole mode), over-current conditioning, LoRa node core and status UART; FPGA-only parts removed; clock
25 MHz (CLK_HZ), SPI clock 4.17 MHz (SPI_DIV 3, radio maximum 10 MHz); reset from a pad, asserted asynchronously and
released synchronously; node ID and line set-up from strap pins (pole_id 8 bits = the frames' POLE field, eol,
chan); status UART at 115 200 baud with a ready handshake to a 4-deep event FIFO (each entry 155 flip-flops).
Then the pad-ring top `lora_pole_chip` is generated from one pad table (asic/gf180_chip/gen_chip_top.py).

Results (RTL-SIM / lint), all before the floorplan:
- Lint: Verilator -Wall 0 warnings and Yosys (no latches) for lora_pole_core, chip_uart_fmt (and efuse_ctrl).
- Metering core T01-T20 top-level regression at 25 MHz: 45/45 PASS (RTL-SIM), sim/results/mc_top_T01-T20_25MHz.txt (vectors regenerated at 25 MHz by the model copy; the
  T20 50 MHz build is not part of this set).
- LoRa node core at 25 MHz: prot_fsm_tb PASS (result identical to 4 MHz); node_line_tb N2 and N5 PASS (same opened sets
  as at 20 MHz in every case; decisions 36.000 / 44.000 ms; LOCKOUT ACK 34.462 ms, 20 us later than at 20 MHz / SPI 5 MHz).
- Chip core (two chips, both sensing, line model) chip_tb G1-G3 PASS: start-up with 8-bit IDs (0x01/0x02, 0x81/0x82),
  button rearm, healthy load / noise / 2 ms transient without trip, IOC (window 0.247-6.185 ms) and SOC (17.921 /
  25.889 ms) faults tripping at W = 36.000 ms with LOCKOUT ACK 34.462 ms, link loss (relay open 1.999 ms after the last
  frame), fault beyond B cleared by B (A blocked, never opens), B stuck (A backup at 471.000 ms).
- chip_gls_tb on the RTL chip top with the PDK pad models: PASS (RTL-SIM, sim/results/chip_gls_tb_rtl.txt; the gate-level run comes after sign-off).

Clock change to 20 MHz (3 Dec 2026): the 25 MHz layouts failed setup at the ss corner (125 C, 3.0 V) by up to 2.36 ns
on single-cycle metering-DSP paths after every repair (runs full6, full7; see the sign-off stage). Decision: 20 MHz
(CLK_HZ 20 MHz, SPI_DIV 2: SCK 5 MHz, the FPGA node's set-up; CLOCK_PERIOD 50 ns). Everything re-verified at 20 MHz
before the next layout (RTL-SIM, all PASS; 25 MHz results kept as *_25MHz.txt):
- Metering core T01-T20: 45/45 PASS, sim/results/mc_top_T01-T20_20MHz.txt; every test's summary counters identical
  to the 25 MHz run (vectors regenerated at 20 MHz).
- prot_fsm_tb at 20 MHz: identical to 4 MHz and 25 MHz (sim/results/prot_fsm_tb_20MHz.txt).
- chip_tb G1-G3: same opened sets and decisions in every case, times within 5 us of 25 MHz (first rearm 1010.957 ms,
  IOC 90 deg window 0.247 ms, SOC 17.925 / 25.894 ms, decision 36.000 ms); LOCKOUT ACK 34.442 ms (34.462 ms at 25 MHz:
  SPI 5 MHz instead of 4.17 MHz).
- chip_gls_tb default / BOOT / IOCW / IOC / SOC on the RTL chip top: PASS (RegVersion read 6.216 ms, first status line
  9.520 ms; IOCW: window 4.956 ms after a 270 deg inception, BLOCK issued 3.999 ms / TX write 4.027 ms / radio in TX
  4.152 ms after the window start).

What broke and the fixes (all found by the testbenches before layout):
1. My CLK_HZ parameter changed only the DUT in prot_fsm_tb / node_line_tb (hard-coded TB clocks): one 25 MHz "PASS" was
   in fact a 20 MHz clock. Fix: TB clock from CLK_HZ; rerun.
2. Result-file names built with `?:` between two $sformatf inside $fopen: xsim lost the directory, no file written.
   Fix: if/else on a string variable.
3. My start-up check expected the FSK profile in the first status line; the node is in LoRa SF7 at radio_ok
   (FSK is the protection window's). Fix: not checked at start-up.
4. RTL: the core reset `rstn` was asserted only at the first clock edge, so it was X until then; three uart_rx
   assertions fired at 21 ns in the pad-level test. Fix: asynchronous assert from the pad, synchronous release
   (2 flip-flops + 255 clocks), the textbook reset synchroniser; re-verified (lint, chip_tb G1-G3).

Interview points:
- Q: Why change the clock to 25 MHz, and what must you re-verify? A: GF180 cells are slower than sky130 (the sky130
  core had +0.144 ns at 50 MHz); every clock-derived constant (UART dividers, microsecond timers, SPI divider, debounce)
  scales with CLK_HZ, so the whole regression is rerun at the new clock, including vectors that encode the clock.
- Q: Timing failed by 2.4 ns at one corner: why lower the clock instead of pipelining? A: Pipelining the DSP changes
  its latency and needs the metering model, vectors and all 45 tests re-derived; the protection timing has ms
  budgets, so 20 MHz costs nothing functionally (decisions still at 36.000 ms) and is re-verified by rerunning the
  same regression. Pipelining is the right fix only when the frequency is a requirement.
- Q: Asynchronous or synchronous reset? A: Assert asynchronously (works without a clock, no X window), release
  synchronously through a 2-flip-flop synchroniser so every flip-flop leaves reset on the same edge (no recovery /
  removal violations); STA checks recovery/removal on the asynchronous pins.
- Q: How do you know the testbench is right? A: Self-checking testbenches with fixed pass criteria, plus negative
  checks (a deliberately wrong expectation must fail) - here the hard-coded clock showed that a PASS can be wrong:
  the parameter must reach both the DUT and the stimulus.

## Stage 1: Synthesis (Yosys via LibreLane; numbers from the signed-off run full12, 3 Dec 2026)

What it did: Verilator lint of the whole chip (pads as port-only black boxes), Yosys read of the SystemVerilog,
elaboration, generic synthesis, flip-flop and logic mapping to the mcu7t5v0 cells (ABC), tie cells for the
constant pad controls; then checks (unmapped cells, combinational loops, assign statements, latches) and a
first static timing analysis with ideal clocks (OpenROAD.STAPrePNR).

Key numbers (CALCULATED, tool; run full12: 20 MHz, SYNTH_STRATEGY "DELAY 4", async-assert reset, sources 557a3e2):
- 21 703 cell instances, 1.382 mm2 including 33 pads (bi_t 7, in_c 15, in_s 3, dvdd 4, dvss 4 = 0.866 mm2 of pads);
  standard cells about 0.516 mm2; 3138 flip-flops (3127 dffq_1 + 11 dffrnq_1 = the reset generator: 2-flop
  synchroniser + power-on counter, the only flops with an asynchronous pin); 0 latches, 0 unmapped cells.
- Pre-layout STA (ideal clock, no buffering yet): hold met in all corners (worst +0.181 ns, nom_ff); setup worst
  +14.70 ns (nom_ss), +32.65 ns (nom_tt), +36.61 ns (nom_ff); 2110 max-slew violations (no buffer trees yet).
- History: synth2 (1 Dec, 25 MHz, AREA 0, reset asserted on a clock edge): 17 730 cells, 1.312 mm2, setup -606 ns
  at ss pre-layout (one X1 flop driving the 1511-load reset net). full5 / full6 (async-assert reset, AREA 0): 17 780
  cells, 1.313 mm2. full7 (SYNTH_STRATEGY "DELAY 4", timing-driven mapping to close the ss corner): 21 565 cells,
  1.375 mm2, i.e. +3785 cells for speed. full12 (20 MHz, SPI_DIV 2): 21 703 cells.

What broke and the fix:
1. Lint stopped the first run (synth1): Verilator cannot read the PDK pad models (Verilog-1995 switch primitives
   `rnmos`). Fix: a port-only black-box file for the 5 pad types (asic/gf180_chip/src/gf180mcu_fd_io_bb.v) as
   PAD_VERILOG_MODELS; the real models stay for gate-level simulation.
2. The setup "violations" are not logic paths: the worst path is the core reset `u_core.rstn`, one flip-flop
   driving 1511 loads (slew 307 ns), then an inverter driving 554 loads. Expected before placement: no buffer
   tree exists yet. The resizer (repair_design) after global placement builds buffer trees for high-fanout nets.

Interview points:
- Q: Why is pre-placement STA so bad, and do you trust it? A: Before placement there are no buffers and no wire
  parasitics; a 1500-fanout reset net driven by a single X1 flop gives a 300 ns slew. Pre-PnR STA is a sanity
  check (unconstrained paths, hold, clock definition), not a sign-off number. The real check is after CTS and
  after routing with extracted parasitics.
- Q: Why a black-box model for the pads? A: Hard macros (pads, SRAMs) enter synthesis as black boxes: only their
  ports and directions matter; their timing comes from the liberty file and their geometry from the LEF/GDS.
- Q: How do you check for latches? A: Yosys `proc` reports every process; LibreLane's checker fails on any
  `$dlatch`; here 0 latches (also checked by the repository lint: Yosys `select -assert-none t:$dlatch`).

## Wire RC calibration for the resizer estimates (LAYERS_RC, before run full11, 3 Dec 2026)

Why: run full8 (20 MHz) met setup and hold in all 9 corners, but after routing 96 core nets broke the 3.0 ns max
slew at the ss corners (353 pins at max_ss, 139 nom_ss, 72 min_ss, 2 max_tt, 0 ff; median 9 % over the limit,
worst 6.04 ns = +101 % on an aoi22_1). They are not high-fanout nets (48 have fanout 1, the largest 10 = the
fanout limit), not clock or reset nets, and not very long (HPWL 100-744 um, median 210 um). Every driver is a
weak X1 cell (dffq_1, aoi22_1, aoi21_1, nand2_1, ...). The driver cells are the same from the post-placement
repair (step 31) to the end, and the nets are unchanged after the post-global-route repair (step 40), which
loads all 9 corners (max_ss defined first) and uses the same 3.0 ns limit (chip.sdc set_max_transition): repair
judged them clean on its ESTIMATED wire parasitics. Raising the repair slew margin from 30 % to 60 % instead
(runs full9 / full10) never got past the first 1000 nets of repair_design and ran out of memory (12 GiB peak).

Root cause (CALCULATED): with LAYERS_RC unset, the estimates use the tech-LEF wire RC, which has only an area
capacitance term (CPERSQDIST x width, no EDGECAPACITANCE): Metal2 0.084, Metal3 0.078, Metal4 0.078, Metal5
0.017 fF/um. The routed extraction (OpenRCX with the gf180mcuD nom/min/max rules: area + fringe + coupling) is
about 2x higher on Metal2-4 and about 10x higher on Metal5. 21 of the 96 violating nets run mostly on Metal5,
although only 159 of the 23 073 signal nets use Metal5 at all.

Derivation (CALCULATED, run full8, scratch scripts not included, method reproducible from final/def and
final/spef): for every routed signal net the routed length per layer (DEF wire segments, um, Manhattan between
consecutive points; RECT patches and vias not counted as length) and the via count; from each SPEF corner the
net's total capacitance (*D_NET total) and the sum of its resistors. Least-squares fit over the 8673 nets with
>= 20 um of routing and no Metal1 wire: C_net = sum_layer c_layer x L_layer + c_via x N_via (same form for R).

| Corner | C Metal2 / 3 / 4 / 5 (fF/um) | R Metal2 / 3 / 4 / 5 (ohm/um) | C per via (fF) | R per via (ohm) | Median C error |
|---|---|---|---|---|---|
| nom | 0.1544 / 0.1559 / 0.1369 / 0.1638 | 0.3264 / 0.3220 / 0.3211 / 0.1355 | 0.116 | 4.57 | 10.3 % |
| min | 0.1376 / 0.1395 / 0.1242 / 0.1490 | 0.2757 / 0.2720 / 0.2712 / 0.1129 | 0.097 | 4.56 | 9.6 % |
| max | 0.1749 / 0.1753 / 0.1524 / 0.1808 | 0.3772 / 0.3721 / 0.3711 / 0.1581 | 0.139 | 4.59 | 11.1 % |
| tech LEF (before) | 0.0840 / 0.0784 / 0.0776 / 0.0173 | 0.3214 / 0.3214 / 0.3214 / 0.1364 | - | - | - |

Check of the method: the fitted nom resistances reproduce the tech LEF (RPERSQ / width) within 1.6 %, so the
length extraction is right and only the capacitance was off. LAYERS_RC in asic/gf180_chip/config.yaml (DESIGN):
"nom_*", "min_*", "max_*" = the fitted C and R above (units ohm/um and pF/um, as OpenROAD's set_layer_rc takes
them with the mcu7t5v0 liberty units, verified against est::dblayer_wire_rc), Metal1 = the LEF value (no signal
routing on Metal1). The via terms are not used by the estimator (they are a small part of the total: ~6 vias x
0.12 fF per net). Slew margin back at 30 %; fanout and wire-length limits unchanged.

Interview points:
- Q: Your design passed repair but failed slew after routing. Why? A: Placement-stage repair works on estimated
  parasitics; if the per-layer RC used for the estimate is lower than the extracted RC, repair under-fixes. Here
  the tech LEF carried only area capacitance (no fringe or coupling), 2x low on the thin layers and 10x low on
  the thick top metal. The fix is correlation: calibrate the estimator's per-layer RC to the sign-off extraction,
  not a bigger margin everywhere (that only hides the miscorrelation and here blew up memory).
- Q: How did you calibrate? A: Regress each routed net's extracted total C (and R) on its routed length per layer
  and via count over thousands of nets, per extraction corner. Validate: the fitted R reproduced the LEF sheet
  resistance, the C fit has ~10 % median error; then rerun and compare post-route violations.
- Q: Why did the long nets on Metal5 suffer most? A: Metal5 is the thick top metal: low resistance, but its LEF
  capacitance (0.017 fF/um) was 10x below the extracted 0.16-0.18 fF/um, so the estimate saw almost no load on
  those wires and kept X1 drivers on 200-600 um Metal5 runs.

## Stage 2: Floorplan, pad ring and power grid (run full12)

What it did: die and core outline, standard-cell rows, the gf180mcu_fd_io pad ring (33 pads from
asic/gf180_chip/gen_chip_top.py: 25 signal + 4 DVDD + 4 DVSS, pad fillers, 4 corner cells), tap and endcap cells,
then the core power grid (Metal4 / Metal5 stripes + core ring, connected to the pads' Metal2 supply pins by
asic/gf180_chip/pdn_cfg_chip.tcl).

Key numbers (CALCULATED, tool): die 2001 x 2001 um (4.004 mm2, pad-limited), core 442.4-1558.5 x 443.0-1556.2 um =
1.2425 mm2, 284 rows, 566 012 sites, 323 pad-ring instances (33 pads, 290 pad fillers), 8012 tap cells, 568 row
endcaps, PDN check (PSM) 0 unconnected shapes on VDD / VSS.

What broke and the fix (earlier runs): full1 GPL-0326 "toplevel port is not placed" (pad terminals) ->
PAD_PLACE_IO_TERMINALS for in_c / in_s / bi_t /PAD; full2 PSM-0069: core ring not connected to the pads (their
core-side supply pins are Metal2; no Metal2 connect) -> pdn_cfg_chip.tcl with -connect_to_pad_layers Metal2;
full5 / full6 Magic DRC 136-154 + illegal overlap 192: the first core VDD Metal4 stripe was stretched into the
south / north DVDD pads -> PDN_VOFFSET 36, then 97 (no stripe crosses a DVDD / DVSS pad x-span); full7 on: DRC 0.

Interview points:
- Q: Pad-limited vs core-limited die? A: 33 pads of 75 um pitch + 355 um corners fix a 2.0 mm die; the logic needs
  about 0.64 mm2 of the 1.24 mm2 core, so the core is not the limit. A smaller core would not shrink the die.
- Q: How does the core grid get power from the pads? A: The pad cells bring VDD/VSS to their core-facing edge on
  Metal2; the core ring and stripes must be connected to those pins explicitly (here an extra pdngen connect);
  the PDN checker (PSM) proves every stripe reaches a pad.
- Q: Why did a power stripe cause DRC errors? A: The stripe generator extends a stripe to the nearest
  same-net shape: the first VDD stripe ran into a DVDD pad's internal metal (Magic DRC + overlap). Offsetting the
  first stripe so no stripe crosses a supply pad fixed it without touching the pad.

## Stage 3: Placement and design repair (run full12)

What it did: global placement (pads fixed), mid-PnR STA, design repair after global placement (repair_design:
slew, capacitance, fanout, with the calibrated LAYERS_RC wire estimates, 30 % slew / cap margin), then detailed
placement (legal rows, no overlaps).

Key numbers (CALCULATED, tool): before repair (step 30, tt, estimated parasitics) 6579 max-slew violations (full8
with the tech-LEF RC: 3860). repair_design found 5216 slew violations (full8 3684): 5209 cells resized, 2723
buffers in 2516 nets (full8: 3677 resized, 1082 buffers), 4 min 05 s, 759 MiB peak. After detailed placement:
standard-cell area 1.228 mm2 incl. the 4 pad corners (0.504 mm2), i.e. logic + tap + endcap utilisation of the
core 58.3 % (full8 51.7 %). Note: LibreLane's design__instance__utilization (0.989 here, 1.026 final) counts the
four 355 x 355 um pad corner cells as "endcap" core cells; without them the final core utilisation is 62.0 %.

What broke and the fix: runs full9 / full10 (slew margin 60 % on the tech-LEF RC) never got past the first 1000
nets of repair_design and ran out of memory (12 GiB, the second froze the laptop). Root cause of the slew problem
was the estimate, not the margin: see "Wire RC calibration" above.

Interview points:
- Q: What does repair_design fix, and what does repair_timing fix? A: repair_design fixes electrical rules (max
  slew, max cap, max fanout, long wires) by resizing and buffering, independent of timing slack; repair_timing
  then fixes setup / hold slack. Electrical repair first, because timing on nets with illegal slews is not trusted.
- Q: Why did better wire estimates make placement bigger (+2700 buffers)? A: The estimator now sees realistic
  wire capacitance (2x on Metal2-4, 10x on Metal5), so more X1 drivers are flagged and upsized or buffered. The
  area moves earlier in the flow instead of showing up as post-route violations.

## Stage 4: Clock tree synthesis and post-CTS repair (run full12)

What it did: CTS (TritonCTS, clkbuf_2/4/8, root clkbuf_16) from clk_PAD through the Schmitt pad, then timing
repair over all 9 corners with the propagated clock (setup margin 5 ns, hold repair).

Key numbers (CALCULATED, tool): 562 clock buffers + 71 clock inverters (full8 361 + 65: CTS also uses the
calibrated clock-wire RC), worst skew 0.583 ns (setup view), post-CTS tt setup +25.33 ns, hold +0.460 ns,
12 setup buffers, 0 hold buffers.

Interview points:
- Q: Why did the clock tree grow with the RC calibration? A: CTS sizes buffers for the clock-wire load and the
  slew target; with ~2x the wire capacitance each buffer drives fewer sinks: 562 instead of 361 buffers, and the
  max-fanout warnings on clock buffers fell from 209 to 58.
- Q: Hold at ff with 0 hold buffers? A: The flops' clock-to-Q plus the shortest data paths exceed the hold time
  plus skew at every corner (worst +0.127 ns at max_ff after routing), so no delay had to be inserted.

## Stage 5: Routing (run full12)

What it did: global routing (guides), post-GRT design repair and timing repair (with GRT parasitics and the
calibrated per-layer RC), antenna repair (diodes), detailed routing (TritonRoute, 5 metal layers), then RC
extraction (OpenRCX nom/min/max).

Key numbers (CALCULATED, tool): post-GRT repair 33 s; global-route guide length 1.784 m; detailed-route wire
length 1.222 m (full8 1.166 m), 153 178 vias, route DRC 4 after iteration 0 -> 0 after iteration 3; antenna
violations 0 (8 diodes); detailed routing peak memory 1.9 GiB (32 threads).

What broke and the fix (earlier runs): full5 -11.9 ns setup at max_ss after routing although placement-stage
repair reached +0.12 ns -> post-GRT design and timing repair on, 5 ns setup margin; full8 360 core slew
violations at ss after routing -> LAYERS_RC (full12: 4 pins left).

Interview points:
- Q: Why repair again after global routing? A: GRT knows each net's layers and detours, so its parasitics are much
  closer to the final extraction than Steiner estimates; one more design and timing repair there catches what
  routing adds, before detailed routing locks the wires.
- Q: What is an antenna violation? A: During manufacturing a long metal wire connected only to a gate collects
  charge and can break the thin gate oxide; fixes are diodes or a jumper to a higher layer. Here 8 diodes.

## Stage 6: Sign-off (run full12 = SIGNED-OFF RUN, 3 Dec 2026 23:20-23:40, sources 557a3e2)

What it did: STA in 9 corners with the extracted parasitics (OpenSTA), IR drop (vectorless, nom_tt), Magic DRC
(full GDS), Magic illegal-overlap check, KLayout XOR (Magic vs KLayout stream-out), Magic extraction + Netgen LVS
against the powered netlist, antenna check, disconnected-pin check.

Per corner, run full8 (tech-LEF RC, 4 mA pads) vs run full12 (LAYERS_RC, 16 mA fast pads), CALCULATED. Slew
columns: total violating pins (pad-related = PAD pins, top ports, pad A inputs; core; worst core slew):

| Corner | full8 setup / hold (ns) | full8 slew total (pad, core; worst core ns) | full12 setup / hold (ns) | full12 slew total (pad, core; worst core ns) |
|---|---|---|---|---|
| nom_tt_025C_3v30 | +25.855 / +0.520 | 14 (14, 0; 0.00) | +27.735 / +0.448 | 7 (7, 0; 0.00) |
| nom_ss_125C_3v00 | +2.952 / +1.346 | 153 (21, 132; 5.44) | +5.906 / +1.207 | 9 (7, 2; 3.10) |
| nom_ff_n40C_3v60 | +31.298 / +0.171 | 14 (14, 0; 0.00) | +33.006 / +0.129 | 0 (0, 0; 0.00) |
| min_tt_025C_3v30 | +25.973 / +0.518 | 14 (14, 0; 0.00) | +28.043 / +0.450 | 7 (7, 0; 0.00) |
| min_ss_125C_3v00 | +3.625 / +1.344 | 86 (21, 65; 4.91) | +6.549 / +1.212 | 9 (7, 2; 3.08) |
| min_ff_n40C_3v60 | +31.372 / +0.170 | 14 (14, 0; 0.00) | +33.096 / +0.130 | 0 (0, 0; 0.00) |
| max_tt_025C_3v30 | +25.717 / +0.521 | 16 (14, 2; 3.12) | +27.336 / +0.445 | 7 (7, 0; 0.00) |
| max_ss_125C_3v00 | +2.145 / +1.349 | 374 (21, 353; 6.04) | +5.136 / +1.201 | 11 (7, 4; 3.14) |
| max_ff_n40C_3v60 | +31.210 / +0.172 | 14 (14, 0; 0.00) | +32.900 / +0.127 | 0 (0, 0; 0.00) |

| Check | full8 | full12 |
|---|---|---|
| Setup / hold violations (9 corners) | 0 / 0 | 0 / 0 |
| Worst setup / hold slack | +2.145 (max_ss) / +0.170 (min_ff) ns | +5.136 (max_ss) / +0.127 (max_ff) ns |
| Max slew violations (pins, worst corner max_ss) | 374 (21 pad-related, 353 core = 96 nets) | 11 (7 PAD pins, 4 core = 2 nets) |
| Max fanout violations | 214 (209 clock buffers, 5 input pads) | 63 (58 clock buffers, 5 input pads) |
| Max cap violations | 0 | 0 |
| Magic DRC / illegal overlap / KLayout XOR | 0 / 0 / 0 | 0 / 0 / 0 |
| LVS (Netgen) errors | 0 | 0 |
| Antenna violating nets / route DRC | 0 / 0 | 0 / 0 |
| PDN unconnected / disconnected pins | 0 / 0 | 0 / 0 |
| IR drop worst VDD (nom_tt, vectorless) | 0.20 mV | 0.30 mV (VSS 0.15 mV) |
| Standard cells / logic utilisation of the core | 31 832 / 54.3 % | 33 783 / 62.0 % |
| Timing-repair buffers / clock buffers | 1135 / 361 | 2888 / 562 |
| Power (nom_tt, vectorless) | 28.8 mW | 32.1 mW |
| Flow peak memory (container) | about 1-2 GiB | 1.9 GiB (detailed routing) |

Verdict (rule: cleaner than full8 and still timing-clean): full12 is the signed-off run. Setup and hold are
met in all 9 corners, Magic DRC, LVS, antenna and the PDN are clean, and the max-slew list shrank from 374 to 11.
KLayout DRC / density / antenna were skipped inside the flow (LibreLane 3.0.17 has no KLayout runsets for
gf180mcuD); they were run afterwards with the PDK deck, see "KLayout full DRC" below.

Accepted residuals (documented, not fixed):
1. Two core nets at the ss corners: _21286_/ZN (oai33_4) 3.136 ns at max_ss (+4.5 % over 3.0 ns; 3.105 nom_ss)
   and _28136_/ZN (nor3_1) 3.057 ns at max_ss (+1.9 %); both are three-PMOS-stack gates. Timing includes these
   slews (setup +5.1 ns at max_ss), and both are far inside the library's own characterised max_transition at ss
   (15.6 ns), so no table is extrapolated. Clean at tt and ff.
2. 63 max-fanout warnings: 58 clock-tree buffers (fanout up to 16 vs the 10 set for data nets: CTS chooses its own
   clustering, and their slews and the clock skew are clean) and 5 input pads' Y pins (fanout up to 11).

WAIVER: output pad PAD pins vs the 1.0 ns max_transition (7 pins: uart_tx, trip_led, relay_en, sx_nss, sx_sck,
sx_mosi, sx_nreset). The gf180mcu_fd_io__bi_t PAD pin carries max_transition 1.0 ns in every corner. With the
board load ASSUMED at 10 pF per output, no bi_t drive setting meets it (liberty, 10 pF + 3.1 pF pad capacitance,
1 ns input edge): 4 mA slow 5.62 ns tt / 10.23 ns ss, 8 mA fast 2.63 / 4.76, 12 mA fast 1.80 / 3.27, 16 mA fast
1.39 / 2.54 ns. The chip uses 16 mA fast (the strongest setting; it also meets the 3.0 ns limit on the top-level
ports in every corner and cut the pad delay A -> PAD at 10 pF from 6.2 to 3.7 ns at tt, 11.5 to 6.6 ns at ss); ff corner: no violation. The pad's
delay and transition tables cover loads up to 33 pF, so the 10 pF timing is inside the characterised range and
the STA numbers stand. The real edge rate at the pins depends on the board (trace length, the SX1278 / Teensy
input capacitance, any series resistor), which is not modelled here; the 10 pF is an assumption, not a
measurement. Not checked: simultaneous-switching noise of the 16 mA fast outputs (at most 3 SPI outputs switch
together, at 5 MHz).

Interview points:
- Q: What does "sign-off clean" mean here? A: Setup and hold met in every PVT x RC corner on extracted parasitics,
  DRC clean on the final GDS, LVS clean (layout netlist = synthesised netlist), antenna clean, the power grid
  connected and IR drop small, and every remaining warning either fixed or written down with a reason.
- Q: How do you justify waiving an IO slew violation? A: Show the limit cannot be met by any option of the cell at
  the assumed load, show the timing tables are not extrapolated, state the load as an assumption, and list what
  the board must provide. A waiver is a written argument, not a silence.
- Q: Why not just raise the slew margin until the violations disappear? A: Tried (60 %): it over-repairs on wrong
  parasitics and here made repair_design run out of memory. Fixing the estimate (RC correlation) cut the
  violations from 374 to 11 at a normal 30 % margin.

## Run history (CALCULATED unless noted; run area /opt/asic/lora_pole_chip/runs)

| Run | What changed | Result |
|---|---|---|
| full1 | first Chip-flow run (25 MHz) | GPL-0326: pad terminals not placed -> PAD_PLACE_IO_TERMINALS |
| full2 | pad terminals | RSZ-2008 (base.sdc drives the reset pad PAD with an inverter into 3.2 pF), PDN PSM-0069 -> chip.sdc, pdn_cfg_chip.tcl |
| full3 / full4 | chip.sdc, PDN connect | routed clean; bi_t Y pins flagged disconnected -> IGNORE_DISCONNECTED_MODULES; full4 stopped (same gap) |
| full5 | all fixes | Magic DRC 136 + overlap 192 (stripe into DVDD pads), LVS 51 (case-only net names merged), setup -11.9 ns max_ss after routing |
| full6 | PDN_VOFFSET 36, *_rx rename, post-GRT repair | LVS / antenna / hold clean; setup max_ss -2.29 ns; DRC 154 |
| full7 | PDN_VOFFSET 97, DELAY 4 synthesis | DRC / LVS clean; setup ss -2.36 ns on single-cycle DSP paths -> clock 20 MHz |
| full8 | 20 MHz | timing clean in 9 corners; 374 max slew (353 core at ss), 214 max fanout |
| full9 / full10 | slew margin 60 % | repair_design out of memory (12 GiB; full10 froze the laptop) -> abandoned, margin back to 30 % |
| full11 | LAYERS_RC + 16 mA fast pads | killed at 4 min by the session's own watchdog (false stall: it read the step log, which is only written at the end); not a flow result |
| full12 | = full11 | SIGNED OFF (this stage) |
| full13 | eFuse VPP section + macro (branch gf180-efuse-vpp5) | DPL-0010 blocked layers on u_efuse at step 31 (metal-2 straps 1 um into the macro) -> straps end at the macro edge |
| full14 | strap fix | routed, timing clean; stream-out: macro GDS without PR boundary -> add_prbound.py, resumed from Magic.StreamOut; Magic DRC 439 + overlap 282 (ring leg into dvdd_s) -> south pad order |
| full15 | south pad order | Magic / LVS / XOR / antenna / timing clean; KLayout main: 2 x M1.2b (fill next to brk5) not waived -> option C at the 3-run limit |
| full16 | fill5 moved against each brk5 (added 4th run) | SIGNED OFF with the eFuse bank (tag gf180-signoff-full16): KLayout main = waived classes only |

## Stage 7: Gate-level simulation of the signed-off netlist (run full12, 4 Dec 2026 23:44-01:37)

What it did: Vivado xsim 2026.1 on full12's final netlist (final/nl) with the gf180mcu_fd_sc_mcu7t5v0 and
gf180mcu_fd_io Verilog models, SDF back-annotation from STA (max = max_ss_125C_3v00 with -sdfmax, min =
min_ff_n40C_3v60 with -sdfmin; COND entries removed by sim/gls/sdf_nocond.py, unconditional worst-case IOPATHs and
every timing check kept), testbench tb/chip_gls_tb.sv at the pins (sim/gls/run_gls.sh). One run at a time, each in a
10 GiB memory-capped scope, nice 10, 2 h limit.

| Case (what it checks) | Corner | Result | Wall time | Timing-check violations |
|---|---|---|---|---|
| BOOT: reset, healthy Teensy frames, SPI RegVersion read at the pads, link_ok, first status line (9.5 ms) | max | PASS | 997 s | 0 |
| BOOT | min | PASS | 942 s | 0 |
| IOCW: rearm button, IOC 3.3 ohm fault at 270 deg, window start, 'F' line, BLOCK TX at the SPI pads (24.2 ms) | max | PASS | 2394 s | 0 |
| IOCW | min | PASS | 2401 s | 0 |

Result files (GLS): sim/results/chip_gls_tb_gls_full12_{max,min}_{boot,iocw}.txt. Every measured time and decoded
byte is identical to the RTL simulation of the pad-ring top (chip_gls_tb_rtl_boot.txt / _iocw.txt), e.g. IOCW
window start 4.956 ms after inception, BLOCK issued 3.999 ms / TX register write at the pads 4.027 ms / radio in TX
4.152 ms after the window start; BOOT RegVersion and the first status line as in the RTL file. Gate delays are well
inside one 50 ns clock, so the clocked observations do not move. Long behaviour (1.45 s metering cases, the 45-case
metering regression, the two-chip line) is covered by RTL simulation plus STA, not by GLS (about 2.8 wall-min per
simulated ms with SDF).

Interview points:
- Q: What does GLS add after STA and LVS? A: It checks things STA and LVS cannot: reset and X-propagation
  through the real netlist (no RTL-only initial values), the tie-cell and pad connections, and that the timing
  checks (setup / hold / recovery / removal of every flop, with SDF delays) never fire on real stimulus.
- Q: Why only short cases? A: Gate-level simulation with SDF runs ~1000x slower than RTL here; the cases are picked
  to cover reset, every interface at the pins (UART in and out, SPI to the radio, button, relay path) and one full
  fault-to-radio sequence, while long functional coverage stays at RTL.

## KLayout full DRC with the PDK deck (run full12 GDS, 4 Dec 2026 01:47-02:01)

What it did: the gf180mcuD KLayout rule deck (open_pdks 54435919, libs.tech/klayout/tech/drc), assembled exactly
as its run_drc.py does (run_drc.py itself needs the docopt and klayout Python modules, not installed on the host):
main deck = main.drc + all 62 rule tables except antenna / density + tail.drc, then density.drc, then antenna.drc
(standalone, it declares its own layout source). Variant D (5 metal layers, 11 kA top metal, MIM option B), FEOL +
BEOL + connectivity + off-grid checks on, deep (hierarchical) mode, 4 threads, KLayout 0.30.12, input = the
sign-off GDS final/gds/lora_pole_chip.gds (Magic stream-out, 14.8 M polygons). One deck at a time, 6 GiB cap.

| Deck | Rules executed | Violations | Wall time | Peak memory |
|---|---|---|---|---|
| main (62 tables: COMP, poly, contacts, metals 1-5, vias, wells, implants, ESD, MIM, resistors, dummy fill, ...) | 558 | 377, all CUP.3 | 11 min 03 s | 2.4 GB |
| density | 9 | 0 | 16 s | 0.9 GB |
| antenna | 11 | 0 | 1 min 44 s | 1.1 GB |

The 377 CUP.3 items ("minimum space of the metal line used for bond pads (slots): 1 um", a circuit-under-pad rule
on the slotted metal under each bond pad) all lie inside the foundry pad cells, none in the core or in the flow's
own routing: 58 in Bondpad_5LM, 29 each in the in_c / in_s / bi_t cell definitions, and 232 reported at top level
= 29 in each of the 8 DVDD / DVSS pads (checked against the pad placements in the DEF: 232 of 232 inside a power
pad). Check of the cause: the same CUP deck on the UNMODIFIED PDK cells (libs.ref/gf180mcu_fd_io/gds) gives 87
CUP.3 items for each of dvdd, dvss, in_c, in_s and bi_t (58 in Bondpad_5LM + 29 in the pad). So the items come
with the foundry IO library as drawn; nothing in this chip can or should change them. Recorded as a PDK pad-cell
waiver (to be confirmed with the foundry / shuttle precheck before any tape-out). Everything else in the deck,
including density and antenna, is clean. Reports: /opt/asic/lora_pole_chip/drc_klayout_full12/*.lyrdb (not in git).

Interview points:
- Q: Magic DRC said 0 and KLayout found 377: which is right? A: Both: different decks check different rule sets.
  The KLayout deck includes the CUP (circuit-under-pad) rules, which Magic's deck does not. Then you localise each
  violation: here all of them sit inside the unmodified foundry pad cells, and running the deck on those cells
  alone reproduces them, so they belong to the IO library, not to the design.
- Q: Why deep mode? A: Hierarchical checking evaluates each cell once instead of 14.8 M flattened polygons: the
  full deck ran in 11 minutes at 2.4 GB, which fits a laptop.

## eFuse block efuse_bank24 (24-fuse ID bank): SPICE, layout, DRC / LVS (4 Dec 2026 02:10-03:25)

What it is: 24 PDK eFuse cells (poly link, 200 ohm intact / 900 ohm programmed in the PDK model), one 6 V program
NMOS per fuse (nfet_06v0 10 x 20 um / 0.7 um) between the fuse and VSS, one 6 V read switch per fuse onto a shared
sense node SNS, a 0.5 mA PMOS current mirror into SNS and into a 450 ohm poly reference (REF), a clocked PMOS-input
StrongARM comparator and an SR latch (Q = 1: selected fuse programmed). The fuse bus (VPP) is grounded by MRG while
reading. Design note asic/efuse/DESIGN.md; controller rtl/chip/efuse_ctrl.sv (RTL-SIM PASS, now at 20 MHz).
Tools: ngspice-41 (conda-forge, installed in ~/.local/opt/ngspice, no sudo) with the PDK models sm141064;
Magic 8.3.623 / netgen in the LibreLane image; KLayout 0.30.12 with the PDK deck.

| Check (SPICE unless noted) | Corners | Result |
|---|---|---|
| Read 200 ohm -> 0, 900 ohm -> 1, Q flips both ways, comparator offset +/-30 mV | MOS 5 x res 3 x temp 3 x VDD 3 x offset 2 = 270 | 270/270 PASS |
| Read margin before offset (SNS - REF at the strobe) | 270 | >= 77 mV (intact) / >= 128 mV (programmed) |
| Read current (target 0.5 mA +/-20 %) | 270 | 0.33-0.73 mA: target NOT met (ratiometric read, decision unaffected) |
| VDD current while reading | 270 | 0.73-1.59 mA |
| Program current, VPP 5.0 V ASSUMED, intact fuse (target >= 20 mA) | MOS 5 x temp 3 x VDD 3 = 45 | 20.65-23.76 mA, program NMOS Vds <= 0.87 V: PASS |
| VPP leakage, every PGM low (target < 1 uA) | 45 | max 0.857 uA: PASS |
| Post-layout read (extracted capacitances), 9 corners | typ, ss/ff x hot/cold, fs, sf, skewed res | 9/9 PASS, smallest margin 77 mV |
| Layout (722.9 x 61.8 um), Magic DRC | - | 0 |
| LVS (netgen, gf180mcuD setup) | - | unique match, 107 devices, 94 nets |
| KLayout PDK deck (main 558 rules, antenna) | - | OFFGRID only, from the PDK efuse cell (waiver); antenna 0 |

Results files: sim/results/efuse_bank24_spice.txt (every corner), efuse_bank24_pex.txt, efuse_bank24_layout.txt.
Programming itself is not verified: the PDK model only switches the resistance; the blow (current density, pulse,
post-blow resistance distribution) needs silicon. Assumed pulse: VPP 5.0 V, >= 20 mA, 10 us per fuse, one at a time.
Wording: "the fuse bank and its read path are verified in simulation; programming is not (it needs silicon)."

What broke and how it was fixed:
- The bank read every fuse INVERTED. Root cause: the comparator's polarity comment was reversed when the netlist
  was written (OUTA rises when INA > INB, not <), so SNS and REF went to the wrong inputs. It hid behind a
  simulator artefact: with ngspice's default maximum step (tstop/50 = 0.2 us) the latch never regenerated (both
  outputs at the 1.33 V metastable point), and at 0.5 ns the decision race went either way. With 0.1 ns (equal to
  0.05 ns on 10 extreme cases) the comparator is consistent, the polarity error shows, and the input swap fixes it.
  A standalone comparator test with ideal DC inputs settled the polarity in every corner.
- Reference and bias sized from simulation: 2 x 2.15 um reference = 447 ohm typical (370 / 525 at the resistor
  corners, always between 200 and 900 ohm); bias resistor as a 4-leg serpentine (4 x 24.95 um, Magic extracts
  96.04 um) for 0.49 mA typical.
- Layout: Magic placed cells by bounding box, which differs from the GDS box by 0.08 um (placement now by origin,
  'getcell ... child 0 0'); a stale block in the build directory doubled every instance (build now starts from an
  empty directory); 'gds write' or 'drc check' before 'extract' made Magic drop the poly resistors (LVS 0 vs 2:
  extraction now runs first); PDK generator cells needed options: minimum-length 3.3 V devices with diffusion
  contacts on 80 % of the width (gate pad 0.21 um from the source / drain metal otherwise, M1.2a), PMOS with gate
  contacts at both ends (an uncontacted end puts the N+ well tap within 0.32 um of the P-channel poly end, NP.12).
- OFFGRID: the PDK fuse cell is drawn on a 0.001 um grid; the deck flags it alone (68 items) and where the block's
  wires join its pads (288). Waived as a PDK-cell defect, to be fixed by the foundry cell before any tape-out.

Integration status (02:10-03:25): NOT in the chip (the attempt that followed: "eFuse VPP section" below). The PDK's only analog pad (gf180mcu_fd_io__asig_5p0) has an ESD diode from the
pad to DVDD; on this chip's single 3.3 V IO ring a 5 V VPP would be clamped near 4 V into the 3.3 V supply.
At VPP = 3.3 V the program current is 14.1-15.7 mA (SPICE, 4 corners), below the assumed 20 mA. Open decision:
 separate 5 V IO segment, VPP at 3.3 V, or bank as a stand-alone macro (full12 stays the signed-off chip).

Interview points:
- Q: How do you read a fuse with a 200 / 900 ohm window robustly? A: One current mirror feeds both the fuse and a
  450 ohm reference, so the comparison is ratiometric: the mirror current varies 0.33-0.73 mA over corners but the
  decision does not; the switch resistance appears in both branches (dummy switches in the reference branch).
  The reference itself moves +/-17 % with the poly corner, still 1.7x from either fuse state.
- Q: Your comparator worked in one corner and failed in another - what was it? A: First the simulator: a latch is
  an unstable equilibrium, and an implicit integrator with a step much longer than the regeneration time damps the
  unstable mode, so the outputs sit at the metastable point. Bound the time step, check convergence by halving it.
  Then the real bug (input polarity) became visible; a standalone DC-input test fixed the truth table.
- Q: Why are the program devices 6 V NMOS? A: They see VPP (5 V assumed) on the drain while off, and 20 mA must
  flow at Vds < 1 V with only the 3.3 V logic level on the gate: 10 fingers x 20 um gives 20.65 mA worst case.
- Q: DRC clean in Magic but not in KLayout? A: Different decks: KLayout's PDK deck has rules Magic's tech file
  does not (NP.12, CUP, OFFGRID). The fix was in how the PDK generator cells were configured, not in hand edits.

## eFuse VPP section: option A (branch gf180-efuse-vpp5, 4 Dec 2026 19:40 - 5 Dec 2026 ~01:40)

Decision: (A) a separate 5 V IO power section for VPP, limited to 3 flow runs (full13-full15) or about 24 h,
fallback (C). full12 and its tag stay untouched; work on branch gf180-efuse-vpp5 from 41a025b.

What was done:
- Feasibility from the PDK files, no flow run: brk5 / brk2 pass only VSS (DVDD, DVSS, VDD cut); in the fd_io cells
  the dvdd pad's DVDD pin owns the VDD rail rows and the dvss pad's DVSS pin the VSS rows; asig_5p0's CDL has
  diodes DVSS->DVDD, DVSS->ASIG5V, ASIG5V->DVDD and a capacitor, nothing to VDD / VSS. So a section
  brk5 | dvss | asig_5p0 | dvdd | brk5 has its own DVDD (+ its VDD rows) = DVDD5, while DVSS = VSS: the core rails
  are unchanged (a KLayout metal-only connectivity check of the flattened section confirmed one isolated net).
- Macro rework for the chip (block 772.94 x 61.99 um; Magic DRC 0, LVS unique 107 devices): VPP plate and VSS feed on
  one edge, VDD metal-4 strip for the chip grid, lower-resistance tile wiring. Program path on the R+C extraction
  with pad / strap resistance (ESTIMATED 1.2 / 0.5 ohm): VPP 5.00 V 131/135 >= 20 mA (all VDD >= 3.3 V cases pass,
  min 20.21 mA; VDD 3.0 V min 19.58 mA), VPP 5.15 V 135/135 (min 20.07 mA) (CALCULATED, SPICE).
- RTL: efuse_ctrl in lora_pole_core between the straps and the node (intact fuses -> straps, so every existing
  result is byte-identical: chip_tb G1-G3, chip_gls_tb default / BOOT / IOCW, RTL-SIM); new 'E' status line; 'U' /
  'S' / 'E' ignored inside a 'P' sequence (efuse_ctrl.seq_open). New chip_gls_tb CASE=FUSE (RTL-SIM PASS, 6 checks):
  program through the UART pad, masking of 0x53 / 0x55 pole bytes, fused ID after a reset.
- Flow: macro u_efuse placed FS at (565.5, 442) um over the section; two metal-2 special wires pad -> macro
  (pdn_cfg_chip.tcl); pad_cfg_chip.tcl (copy of LibreLane's) moves the section's VDD pins to DVDD5 before
  connect_by_abutment and places the vpp_PAD terminal on metal 2.

Probes (partial runs to a named step, not counted as flow runs): probe1 to GeneratePDN found, one at a time: an
unknown config key (halo already defaults to 10 um), missing Liberty thresholds in the macro .lib, the cell rule
'.*' / VDD -> VDD grabbing the section pads' VDD pins before Odb.SetPowerConnections (fix: leave those pins out of
the Verilog, move them in the PAD_CFG / PDN scripts; later global_connect calls are not forced, so the move
sticks), PAD-0002 on the section fillers (same cause), and PAD-0120 (asig_5p0 pin has no metal-5 shape). probe2
(to step 31) confirmed the strap fix, probe3 (to GeneratePDN) the pad order.

Sign-off numbers, run full16 = SIGNED-OFF RUN with the eFuse bank (CALCULATED, tool; full12 for comparison; full15
gave the same numbers except KLayout main, see below):

| Check | full12 (signed off, no fuse bank) | full16 (signed off, option A) |
|---|---|---|
| Setup / hold violations (9 corners) | 0 / 0 | 0 / 0 |
| Worst setup / hold slack | +5.136 / +0.127 ns | +5.181 (max_ss) / +0.149 (max_ff) ns |
| Max slew (max_ss) | 11 (7 PAD waiver, 2 core nets) | 9 (7 PAD waiver, 1 core net: _22855_/ZN 3.064 ns, +2.1 %) |
| Max fanout | 63 (58 clock buffers, 5 input pads) | 75 (clock buffers and input pads) |
| Magic DRC / illegal overlap / XOR | 0 / 0 / 0 | 0 / 0 / 0 |
| LVS | unique | unique; vpp_PAD top-level port, DVDD5 its own net (section pads + 24 fillers) |
| Antenna / route DRC | 0 / 0 | 0 / 0 |
| IR drop worst VDD / VSS (nom_tt, vectorless) | 0.30 / 0.15 mV | 0.20 / 0.33 mV |
| Standard cells / power (nom_tt) | 33 783 / 32.1 mW | 34 875 / 34.1 mW |
| KLayout main / density / antenna | 377 CUP.3 (waiver) / 0 / 0 | 464 CUP.3 + 348 efuse OFFGRID (waivers) / 0 / 0 (full15: + 2 M1.2b) |
| Flow peak memory (container) | 1.9 GiB | 2.7 GiB (full16; full15 2.0, full14 2.7) |

full15: 2 x M1.2b ("space to wide metal 1", 0.3 um) at x 513.4 and 855.4 um, y 94.4 um, in the fill5 3 um west of
each brk5: a 0.045 um corner step in the merged substrate-tie metal 1. place_io_fill fills each 28 um gap
largest-first (fill10 fill10 fill5 fill1 fill1 fill1 | brk5); full12 has no brk5 and no such item. Not on the agreed
waiver list (CUP.3, efuse OFFGRID), so full15 was not clean and the 3-run limit ended with option C (full12 stayed
signed off). One more run was then added (5 Dec 2026).
Fix before full16, checked without a flow run: strips of PDK pad cells (in_c | west fillers | brk5 | fillers | dvss)
through the same KLayout main deck: the full15 order gives exactly the one M1.2b at the same spot (strip x 98.385 =
chip x 513.385); fill1 x3 | fill5 | brk5, fill10 x3 | brk5, fill10 x2 + fill1 x3 | brk5 and fill5 fill1 x3 fill10 x2 |
brk5 are clean. Chosen: fill5 against the brk5 (same gaps, same pad positions, so the PDN, macro and straps stay
where they were); pad_cfg_chip.tcl reorders the fillers after place_io_fill (FIRM status released for the move and
restored), tested on the full15 database first. full16: the 2 items are gone; timing, LVS and DRC as full15
(routing differs by 14 vias / 25 um of wire).

Gate-level simulation of full16, the signed-off run (GLS, max_ss_125C_3v00 SDF,
sim/results/chip_gls_tb_gls_full16_max_fuse.txt): chip_gls_tb CASE=FUSE PASS, 6/6 checks, 0 SDF timing-check
violations, 28.5 ms simulated in 51 min; the six UART lines are identical to full15 and to RTL-SIM.

Gate-level simulation of full15 (GLS, max_ss_125C_3v00 SDF, sim/results/chip_gls_tb_gls_full15_max_fuse.txt):
chip_gls_tb CASE=FUSE PASS, 6/6 checks, the same six UART lines as RTL-SIM, 0 SDF timing-check violations, 28.5 ms
simulated in 48 min. The analog macro is the behavioural model tb/efuse_bank24_model.sv (black box in the netlist).

Interview points:
- Q: Why can't a 5 V program supply come in through an ordinary 3.3 V analog pad? A: The pad's ESD diode from the
  pad to its own DVDD rail turns on above about DVDD + 0.6 V: on a 3.3 V ring the pad clamps near 4 V and the
  program current flows into the 3.3 V supply instead of the fuse. The diode is not a defect: every pad needs a
  path for ESD current to a rail; the question is which rail.
- Q: What is a multi-supply pad ring? A: The IO ring is split into sections by break cells; each section has its
  own power pads and so its own DVDD. Ground usually stays common (here brk5 keeps VSS), so signals between
  sections and the core share a reference. The 5 V section's DVDD is the programming supply, so its ESD diodes
  point to 5 V, not 3.3 V.
- Q: What do break cells cut? A: Read it from the cell, not the name: here brk5 and brk2 cut DVDD, DVSS and VDD and
  keep VSS (checked in the GDS and with a connectivity extraction), and in this library the dvdd pad's DVDD pin also
  owns the VDD rail rows, so the section's VDD rows belong to DVDD5 too: every pad in the section had to have its
  VDD pin on DVDD5, which the flow's default "every VDD pin to VDD" rule broke twice.
- Q: Power sequencing with two supplies? A: With the 3.3 V chip on and the 5 V section at 0 V nothing conducts: no
  rail of the core touches the section except VSS; the program NMOS gates are driven by the core at 3.3 V, and
  with VPP open there is no current path. VPP must be open while reading (the read grounds the fuse bus).
- Q: Why did the run fail on DRC in pad cells you did not draw? A: Cells are clean alone; abutment creates new
  geometry. Moving the first south pad under the core ring's leg let the PDN generator drop a via stack into the
  pad (439 errors), and fillers next to a break cell formed a wide metal-1 area with a tiny step (2 errors). Check
  the merged layout, not the cells.
- Q: Why stop with 2 DRC items left after 3 runs? A: The limit and the waiver list were agreed before starting;
  a sign-off that moves its own goalposts is not a sign-off. The fix was known and small, and spending a 4th run
  was the owner's call; the owner authorized it the next day.
- Q: How do you fix a DRC error in cells you cannot edit? A: Change how they are put together. Reproduce it on the
  smallest layout that shows it (here 15 PDK pad cells in a row, 35 s per deck run instead of 11 min for the chip),
  try the arrangements the flow could produce, and pick the one that moves nothing else (filler order inside the
  same gap: pads, power grid and macro unchanged).

## Two-chip gate-level simulation of full16 (chip_tb group 4, 5 Dec 2026 01:45-06:14)

What it did: two copies of full16's final netlist (pads, core, eFuse macro model) on one behavioural air bus,
tb/chip_tb.sv through the sim/gls wrapper (sim/gls/gen_gls_wrap.py, now with the RTL core's fuse ports: VPP tied to 0
as on the board outside programming, fuse bank idle with every fuse intact, so the IDs come from the straps), SDF
max_ss_125C_3v00 (-sdfmax) and min_ff_n40C_3v60 (-sdfmin) on both chips, every timing check on, one run at a time in
an 8 GiB memory-capped scope, nice 10.

New short case, group 4 (chip_tb groups 1-3 start with the cores' 1 s START_DLY and run 1.5-3 s: about 5 wall-min
per simulated ms for two chips, i.e. days): poles 0x57 / 0x58 (B on turn 0, its BLOCK slot at T0 = 4 ms after its
window start), both rearm buttons pressed 12 ms right after the reset (prot_fsm ARMED), line contacts held closed from
t = 0 (the core relays stay open: START_DLY not simulated), then a 3.3 ohm fault beyond B from 270 deg: both chips open
a window, B sends its BLOCK over the air model, A receives it during its window ('b' line). Ends there (about 27 ms);
the decisions at W (B SEL, A BLOCKED) and everything later are covered by group 3 at RTL.

| Check | RTL-SIM | GLS max_ss | GLS min_ff |
|---|---|---|---|
| status lines (radio_ok 1, poles 0x57 / 0x58 from the straps, cfg 0x00 / 0x20, W 36000 us) | PASS | PASS | PASS |
| 'S' line ARMED after the button, both chips (chip time) | 10086 us | 10086 us | 10086 us |
| inception -> window start, A / B | 4.956 / 4.956 ms | 4.956 / 4.956 ms | 4.956 / 4.956 ms |
| B's window start -> radio model in TX | 4.152 ms | 4.152 ms | 4.152 ms |
| B's 'F' -> 'B' line (BLOCK sent) | 4000 us | 4000 us | 4000 us |
| B's 'B' -> A's 'b' line (BLOCK received), chip time | 2404 us | 2405 us | 2405 us |
| end state: A and B in FAULT_WIN, relays open, no D / L lines | PASS | PASS | PASS |
| SDF timing-check violations | - | 0 | 0 |
| wall time | 12 s | 6674 s | 6829 s |

Result files: sim/results/chip_tb_G4.txt (RTL-SIM), chip_tb_G4_gls_full16_{max,min}.txt (GLS). Every line is
identical to RTL-SIM except A's 'b' time stamp, at both corners (26397 vs 26396 us chip time; the min and max files have identical bodies): the BLOCK reception reaches A
through asynchronous inputs (DIO0 / MISO, retimed to the falling clock edge by the wrapper, then the chip's
synchronisers) and the pad / gate delays; the reception event moved across one tick of the 1 us chip-time counter
(not traced further; every ms-resolution time is identical). Comparison with full12: no two-chip GLS was ever run on
full12 (Stage 7: one chip, BOOT / IOCW); the shared measurements agree: window start 4.956 ms after inception and the
radio in TX 4.152 ms after the window start, as in full12's IOCW at both corners.

Harness fixes found on the way (sim/gls/run_gls.sh, sim/gls/sdf_multi.py, tb/chip_tb.sv): Vivado xsim 2026.1 reports
"SDF backannotation was successful" in every one of these cases but annotates nothing: a second -sdfmax option (in fact
an error, 43-3984); a root path through a generate scope (chip_tb had the chips in g_b[i]); -sdfmax for one chip plus
-sdftyp for the other (only the first is applied); any root below a top whose parameter is set with -generic_top;
one merged SDF with DIVIDER '.'. What works: one SDF at the top root with each chip's CELL entries prefixed
u_chip<n>/u_n/ and DIVIDER '/'. Test used for each variant: an instance without annotation keeps the cell models'
1 ns default hold limits and fails them at the first clock edge (26 ns), so 0 violations = annotated (checked on
the real netlist; small toy designs were not annotated by xsim in any form). So chip_tb now instantiates the two chips
outside the generate block (u_chip0 / u_chip1; RTL results G1-G4 byte-identical) and takes GROUP from the define
CHIP_TB_GROUP in gate-level runs.

Interview points:
- Q: How do you know the SDF was applied? A: Not from the tool's message: here it said "successful" for five
  variants that annotated nothing. Check an effect: a delay at a pin, or (cheapest) that the unannotated default
  timing checks do not fire. One quick run per variant on the real netlist settled it.
- Q: Why a special short case for two chips? A: Gate level is about 1000x slower than RTL and two chips double it;
  the full protection cases start with a 1 s start-up delay. The short case keeps what only a two-chip netlist run
  can show (one chip's radio output decoded by the other chip's netlist) and leaves the long behaviour to RTL + STA.
