# LoRa pole node: FPGA demonstrator and GF180 chip

An RTL-only protection node for low-tension distribution poles. Each pole has a metering and protection core
(current / voltage from CTs and a divider via a Teensy front end, IOC / SOC fault detection, relay control) and a LoRa
node core that drives an SX1278 (Ra-02) radio directly over SPI. When a fault is detected, the poles exchange BLOCK,
LOCKOUT and ACK messages with their neighbours on a dedicated FSK channel, so that only the pole nearest the fault
opens its relay (selective trip), the pole downstream locks out, and an upstream pole trips only as backup. House
and controller traffic uses LoRa SF7.

The same RTL exists in two forms:

- **FPGA part:** two Basys 3 boards (pole 1 = board A with the smart-meter PCB and relay, pole 2 = board B), tested
  on hardware: injected faults, real sensed faults on a 12 V AC load, CT-bypass theft and a 1 ohm bolted short.
- **ASIC part:** the same pole node as a GF180MCU chip (`lora_pole_chip`, 2.001 x 2.001 mm, 20 MHz, gf180mcu_fd_io
  pad ring) with a 24-fuse eFuse ID bank (`efuse_bank24`, own layout) fed from a separate 5 V VPP pad section, taken
  through the LibreLane 3.0.17 flow to a signed-off GDS (run full16). Run full12 is the earlier sign-off of the same
  chip without the fuse bank; its results are kept for comparison.

## Folder map

| Folder | Contents |
|---|---|
| `rtl/` | Synthesisable SystemVerilog shared by the FPGA and ASIC parts: radio controller (`sx_spi`, `sx127x_ctl`), frame TX/RX, protection FSM (`prot_fsm`), node core (`lora_node`), over-current conditioning (`oc_cond`) |
| `rtl/include/` | `lora_pkt_defs.vh`: packet format, radio registers and profiles, state and cause codes |
| `rtl/metering_core_copy/` | Metering and protection core (copy of the Metering_Core project; changes in `docs/PROVENANCE.md`) |
| `rtl/chip/` | ASIC-only: chip core `lora_pole_core` (straps instead of switches, async-assert reset, 20 MHz), its status UART formatter `chip_uart_fmt` and the eFuse controller `efuse_ctrl` (reads the bank at reset; intact fuses -> the straps are used; programming only by a UART 'P' command sequence) |
| `fpga/bringup/`, `fpga/demo/` | Basys 3 top levels, XDC per board (A / B), `build.tcl`, `program.tcl`. `fpga/bringup/bu_*.sv` are also used by the demo top and the chip core |
| `fpga/bitstreams/` | The four hardware-tested bitstreams (bring-up / demo x board A / B) with timing, utilization and DRC reports, build logs and `MD5SUMS` |
| `fpga/metering_core_copy/` | Original metering-core Basys 3 top (reference) |
| `asic/gf180_chip/` | Chip flow: `config.yaml` (run full16), `chip.sdc`, `pdn_cfg_chip.tcl` (incl. the VPP / DVDD5 special nets), `pad_cfg_chip.tcl` (pad ring incl. the 5 V section and the filler reorder next to each brk5), `pads.json`, `gen_chip_top.py` (generates `src/lora_pole_chip.sv` and `pin_table.md`), `run.sh`, `stage_metrics.py`, `render.py`, `sealring.py`, `klayout_drc.sh` (full KLayout DRC with the PDK deck), `brk5_fill_strip.py` (filler-order strip test, result `sim/results/brk5_fill_strip.txt`) |
| `asic/gf180_chip/signoff/full16/` | **Signed-off chip** (with the eFuse bank): GDS, final netlist and min/max SDF (gzipped, `MD5SUMS`), `metrics.json/.csv`, layout render, sign-off reports (STA per corner, Magic DRC, Netgen LVS, antenna, IR drop, KLayout full DRC) |
| `asic/gf180_chip/signoff/full12/` | Earlier sign-off without the fuse bank, same contents (plus the CUP.3 check of the bare PDK pad cells) |
| `asic/efuse/` | eFuse ID bank: `README.md` (programming condition, contents, results), `DESIGN.md`, schematic and extracted netlists, SPICE deck generators and example decks, layout generator, LEF / liberty views, the layout used in the chip (`build13/`, gzipped) |
| `firmware/` | Teensy 4.0 front-end sketch that feeds the metering core on board A (`firmware/README.md`) |
| `tb/` | Self-checking testbenches, the behavioural SX127x radio model and the behavioural eFuse bank model (`efuse_bank24_model.sv`) |
| `model/` | Python packet / timing model and test vectors; metering-core model copy (vector generator) |
| `sim/` | `run_all.sh` (regression), `run_xsim.sh` (one testbench), `check_rtl.sh` (lint), `run_core_copy.sh`, `run_mc_top.sh`, `gls/` (gate-level simulation), `results/` (all result files) |
| `tools/` | Host tools over the Basys 3 USB-UARTs: `demo.py`, `demo_one.py`, `demo_watch.py`, `bringup.py`, `bringup_stage_d.py`, `soak.py`, `soak_watch.py`, `rearm_check.py`, `recovery_check.py`, measurement scripts |
| `docs/` | `FPGA_GUIDE.md` (operating guide), `DEMO_CHECKLIST.md`, `BOARD_A_PINMAP.md`, `HW_FINDINGS.md`, `PROVENANCE.md`, `spec_v0.2_README.md` |

## Requirements and environment variables

| Tool | Used for | Variable |
|---|---|---|
| Vivado 2026.1 (xsim, synthesis, hw_server) | FPGA build / flash, every simulation | `XILINX_VIVADO` = the Vivado install folder holding `settings64.sh` (scripts source it when set; otherwise vivado / xsim must be on PATH) |
| Docker image `ghcr.io/librelane/librelane:3.0.17` | lint (Verilator 5.044, Yosys 0.62), GF180 synthesis checks, the chip flow | - |
| GF180MCU PDK, open_pdks 54435919 (gf180mcuD), via ciel | chip flow, gate-level sim cell models, KLayout layer colours | `PDK_ROOT` (default `/opt/pdk`) |
| LibreLane container wrapper with a memory cap | chip flow (`asic/gf180_chip/run.sh`) | `LIBRELANE_CONTAINER_ENGINE` (default `$HOME/.local/bin/librelane-docker`: a `docker` wrapper adding `--memory=10g --memory-swap=10g`). Without such a wrapper, set it to `docker` |
| Python 3 (pyserial for the host tools, PyYAML for `run.sh`) | tools, models, flow config | - |
| KLayout (optional) | viewing the GDS, `render.py` | - |

Other variables: `SIM_OUT` (simulation work and logs, default `/tmp/$USER/lora_node_sim`), `RUN_ROOT` (chip-flow run
area, default `/opt/asic/lora_pole_chip`), `LORA_BIT_SRC=build` (program a fresh build instead of the shipped
bitstreams), `LORA_SPEC_DIR` (packet model for `model/review_calc.py`, default `model/spec_v0.2`). Every command below runs from this folder (the project root).

## FPGA part

Operating the boards (switches, buttons, LEDs, pinouts, wiring, every demo case, common problems):
**`docs/FPGA_GUIDE.md`**.

Flash the tested bitstreams (JTAG, volatile):

```
source "$XILINX_VIVADO/settings64.sh"
(cd fpga/bitstreams && md5sum -c MD5SUMS)
pkill -x hw_server
vivado -mode batch -nojournal -nolog -source fpga/demo/program.tcl -tclargs A <serial of board A>
vivado -mode batch -nojournal -nolog -source fpga/demo/program.tcl -tclargs B <serial of board B>
```

Rebuild (writes `fpga/build/<bringup|demo>/<A|B>/`, fails if timing is not met; program it with `LORA_BIT_SRC=build`):

```
vivado -mode batch -nojournal -nolog -source fpga/demo/build.tcl    -tclargs A    # B; fpga/bringup/build.tcl likewise
```

The shipped bitstreams (timing from their reports, Vivado 2026.1, 100 MHz):

| Bitstream | md5 | WNS / WHS (ns) | Slice LUTs |
|---|---|---|---|
| bring-up A | 18ed8794d475b0e1a4366fc954440bc0 | +1.315 / +0.019 | 2232 |
| bring-up B | c3360bfaf0298080caba90310802e025 | +1.169 / +0.038 | 2229 |
| demo A | 2465113de1be8d55b31bdaad3daf3cf9 | +0.824 / +0.018 | 3374 |
| demo B | aebbc12b6721d3f958da32a683ac2ac9 | +0.570 / +0.042 | 3374 |

Every `.sv`, `.vh` and `.xdc` file under `rtl/` and `fpga/` is byte-identical to the hardware-tested source (the
bitstreams were built from it on 27 Nov 2026 and are the ones used in every hardware session listed below). Only
the four Tcl scripts differ: `fpga/{bringup,demo}/build.tcl` (comments: "project root") and
`fpga/{bringup,demo}/program.tcl` (comments, and the default bitstream folder `fpga/bitstreams/` with
`LORA_BIT_SRC=build` for `fpga/build/`).

## Simulation and lint

```
bash sim/run_all.sh                 # regression without demo_tb / sensed_tb: unit TBs, 2- and 5-node line sims, core-copy TBs, lint
FULL=1 bash sim/run_all.sh          # + demo_tb and sensed_tb G1-G3 (about 2.5 h)
bash sim/run_xsim.sh prot_fsm_tb rtl/prot_fsm.sv tb/prot_fsm_tb.sv         # one testbench, one result line
bash sim/check_rtl.sh all           # Verilator -Wall + Yosys latch check of the 13 FPGA-side modules (Docker)
bash sim/check_rtl.sh chip_uart_fmt; bash sim/check_rtl.sh lora_pole_core  # the chip modules ('all' skips rtl/chip/)
MC_CLK_HZ=20000000 MC_VEC=<vector dir> bash sim/run_mc_top.sh 6             # metering-core T01-T20 at the chip clock (hours)
```

Every script prints one PASS / FAIL line per test; result files (RTL-SIM) are written to `sim/results/`. Vectors for
`run_mc_top.sh` come from `MC_VEC_DIR=<dir> MC_LOG_DIR=<dir> MC_TOP_CLK_HZ=20000000 python3
model/metering_core_copy/gen_vectors.py top` (`sim/run_mc_top.sh:2-9`).

## ASIC part (GF180MCU, LibreLane 3.0.17)

Run the flow (about 20 min, peak about 2 GiB in the container; run one heavy job at a time):

```
systemd-run --user --scope -p MemoryMax=10G -p MemorySwapMax=0 nice -n 10 asic/gf180_chip/run.sh <run tag>
```

`run.sh` regenerates the pad-ring top (`gen_chip_top.py`), copies the RTL flat into `$RUN_ROOT/src`, merges
`config.yaml` + `pads.json` and runs `librelane --dockerized --pdk gf180mcuD`. The run lands in
`$RUN_ROOT/runs/<tag>`, the console log in `$RUN_ROOT/<tag>.log`. Per-stage numbers: `python3
asic/gf180_chip/stage_metrics.py <run dir>`. Pin list: `asic/gf180_chip/pin_table.md`. The whole design history,
the numbers per stage and the accepted residuals: `sim/results/gf180_chip_stages.md`.

The flow needs the eFuse macro GDS: `gunzip -k asic/efuse/build13/efuse_bank24.gds.gz` once (or set `EFUSE_GDS` to a
fresh build from `asic/efuse/layout/build.sh`).

Signed-off results (run full16) are in `asic/gf180_chip/signoff/full16/` (run full12, the earlier chip without the
fuse bank, in `signoff/full12/`, same layout):

```
cd asic/gf180_chip/signoff/full16/final && gunzip -k gds/*.gz nl/*.gz sdf/*/*.gz && md5sum -c ../MD5SUMS   # 8 x OK
klayout gds/lora_pole_chip.gds
```

Gate-level simulation of the signed-off netlist from this folder (after the `gunzip -k` above; one chip about
50 min for FUSE, 15 min for BOOT, 40 min for IOCW per corner; the two-chip case about 1 h 55 min per corner; 10 GiB
memory cap recommended, one run at a time):

```
bash sim/gls/run_gls.sh asic/gf180_chip/signoff/full16 max chip_gls FUSE     # one chip: min | max, BOOT | IOCW | FUSE
bash sim/gls/run_gls.sh asic/gf180_chip/signoff/full16 max chip_tb 4         # two chips (tb/chip_tb.sv group 4)
```

The run writes `sim/results/chip_gls_tb_gls_full16_<corner>_<case>.txt` / `chip_tb_G4_gls_full16_<corner>.txt`, i.e.
it overwrites the shipped GLS result of the same case: copy those files first if you want to compare.

### 5 V VPP section and the eFuse bank

The fuse bank needs about 5 V on VPP to program, and a 5 V pad on the 3.3 V ring would forward-bias the pad's ESD diode
into the 3.3 V supply. So the south side of the ring has its own section `brk5 | dvss | asig_5p0 (vpp_PAD) | dvdd
(DVDD5) | brk5`: the break cells cut DVDD, DVSS and VDD (VSS runs through), so DVDD5 is an isolated 5 V net and the
core supplies are unchanged. **Programming condition: VPP 5.0 V with VDD >= 3.3 V, or VPP >= 5.15 V** (VPP = DVDD5,
one supply, applied only while programming; VPP open while reading). Details: `asic/efuse/README.md`,
`asic/efuse/DESIGN.md` ("VPP and the pad ring"), stages log "eFuse VPP section".

**The fuse bank and its read path are verified in simulation; programming is not (it needs silicon).**

### Waivers (sign-off, full16)

| Item | Where | Why accepted |
|---|---|---|
| KLayout CUP.3: 464 items | inside the unmodified gf180mcu_fd_io pad cells (the bare PDK cells give 87 each, `signoff/full12/reports/klayout_drc/pdk_pad_cells_cup3/`) | foundry cells, not drawn here |
| KLayout OFFGRID: 348 items | the PDK efuse cell (y coordinates on a 0.001 um grid; the bare cell gives 68) and the bank's metal-1 joins to its pads | foundry cell; to be replaced by the foundry's (or a re-gridded) cell before any tape-out |
| Max slew: 7 pad PAD pins vs 1.0 ns (ASSUMED 10 pF board load), 1 core net +2.1 % at max_ss | STA | no bi_t pad setting meets 1.0 ns at 10 pF; core net within the 3.0 ns limit's margin (stages log, Stage 6) |
| Max fanout 75 | clock-tree buffers and input pads | CTS leaf buffers and pad Y pins (stages log) |

`docs/DEMO_CHECKLIST.md` is kept as used in the hardware sessions; it still says `cd LoRa_Node` and
`fpga/build/...` (the development repository): run from this folder, bitstreams in `fpga/bitstreams/`
(`docs/FPGA_GUIDE.md` section 10).

## Verification status

Labels: **HW-MEASURED** (board counters / instruments), **HW-OBSERVED** (operator), **RTL-SIM** (xsim on RTL),
**GLS** (xsim on the signed-off netlist with SDF), **SIGN-OFF** (flow sign-off checks), **NOT RUN**.

| Item | Result | Label | Evidence |
|---|---|---|---|
| Radio bring-up: RegVersion 0x12, FSK 200/200 and SF7 200/200 frames each way | PASS | HW-MEASURED | `sim/results/hw_bringup_20261127_1332.md`, `_1333.md`, `hw_verify_20261130_summary.md` |
| 2 h soak, final build: FSK 0 / 28 200 lost each way, SF7 0.057 / 0.124 %, 0 radio re-inits | PASS | HW-MEASURED | `sim/results/hw_soak_20261127_1459.md` |
| Injected demo cases 1-4 (decision 36.000 / 76.000 ms, LOCKOUT 27.000 ms, ACK 34.586 / 64.790 ms), lamp per trial | PASS (20 + 10 trials per case) | HW-MEASURED / HW-OBSERVED | `sim/results/hw_demo_20261127_final.md`, `hw_demo_20261130_relay.md` |
| Rearm, reset and recovery | PASS | HW-MEASURED | `sim/results/hw_verify_20261130_summary.md`, `hw_recovery_20261130_2330.md` |
| Sensed fault on 12 V AC: S0 healthy, S1 SOC 5/5, S2 IOC 5/5, S3 beyond B 2/2, S4 link loss 2/2 | PASS | HW-MEASURED / HW-OBSERVED | `sim/results/sensed_demo_hw_20261201.md` |
| CT-bypass theft T1 / T2 2/2 each, 1 ohm bolted short 5/5 | PASS | HW-MEASURED / HW-OBSERVED | `sim/results/hw_theft_bolted_20261201.md` |
| Full FPGA regression `FULL=1 sim/run_all.sh`: 27/27 (7 xsim runs incl. demo_tb, sensed_tb G1-G3, 4 core-copy TBs, lint of 13 modules) | PASS (1 Dec 2026, same RTL) | RTL-SIM | `sim/results/sensed_demo_hw_20261201.md:146` |
| The same `FULL=1` regression run from this folder: 27/27, 85 min; every result file in `sim/results/` rewritten byte-identically; lint of the chip modules `chip_uart_fmt`, `efuse_ctrl`, `lora_pole_core` clean | PASS (5 Dec 2026) | RTL-SIM | this README |
| Rebuild of the 4 bitstreams from this folder (`fpga/build/`): WNS / WHS and LUTs as in the table above, 0 critical warnings; the files differ from the tested ones only in the header build date / time (configuration data after the sync word byte-identical, same SW_CRC) | PASS (5 Dec 2026) | Vivado 2026.1 | this README |
| Chip core at 20 MHz: chip_tb G1-G4, chip_gls_tb on the RTL pad-ring top (default / BOOT / IOCW / IOC / SOC / FUSE), efuse_ctrl_tb, prot_fsm_tb | PASS | RTL-SIM | `sim/results/chip_tb_G*.txt`, `chip_gls_tb_rtl*.txt`, `efuse_ctrl_tb.txt`, `prot_fsm_tb_20MHz.txt` |
| Metering core T01-T20 at 20 MHz | 45/45 PASS | RTL-SIM | `sim/results/mc_top_T01-T20_20MHz.txt` |
| **Chip sign-off, run full16 (with the eFuse bank)**: setup / hold met in all 9 corners (worst +5.181 ns max_ss / +0.149 ns max_ff), Magic DRC 0, illegal overlap 0, LVS unique (vpp_PAD port, DVDD5 its own net), KLayout XOR 0, antenna 0, route DRC 0, IR drop 0.20 / 0.33 mV (VDD / VSS); 34 875 standard cells, 34.1 mW (nom_tt) | CLEAN | SIGN-OFF | `asic/gf180_chip/signoff/full16/reports/`, `sim/results/gf180_chip_stages.md` ("eFuse VPP section") |
| Chip residuals, full16: 9 max-slew pins (7 pad PAD pins vs 1.0 ns, 1 core net +2.1 % at max_ss), 75 max-fanout warnings (clock buffers, input pads) | ACCEPTED (waiver) | SIGN-OFF | stages log (Stage 6, "eFuse VPP section") |
| KLayout full DRC with the PDK deck, full16: main = 464 CUP.3 (PDK pad cells) + 348 OFFGRID (PDK efuse cell), both waived; density 0; antenna 0 | CLEAN except the waived PDK cells | SIGN-OFF | `asic/gf180_chip/signoff/full16/reports/klayout_drc/`, stages log |
| Gate-level sim of full16, one chip, CASE=FUSE (program through the UART, verify, fused ID after reset), SDF max_ss | 6/6 PASS, 0 timing-check violations | GLS | `sim/results/chip_gls_tb_gls_full16_max_fuse.txt` |
| Gate-level sim of full16, two chips (`tb/chip_tb.sv` group 4: poles 0x57 / 0x58, fault beyond B, B's BLOCK sent over the air model and received by A during its window; fuse bank idle, VPP 0, IDs from the straps), SDF max_ss and min_ff on both chips | 2/2 PASS, 0 timing-check violations; every line as RTL-SIM except A's BLOCK-received time stamp +1 us (26397 vs 26396 us) | GLS | `sim/results/chip_tb_G4_gls_full16_{max,min}.txt`, `chip_tb_G4.txt` (RTL-SIM), stages log "Two-chip gate-level simulation" |
| eFuse bank, SPICE: read 270/270 corners, program 45/45 (20.65-23.76 mA at VPP 5.0 V), post-layout read 9/9; with the extracted VPP bus: VPP 5.0 V 131/135 cases >= 20 mA (all with VDD >= 3.3 V), 5.15 V 135/135 | PASS (read-current target 0.5 mA +/-20 % not met: 0.33-0.73 mA, ratiometric read) | SPICE | `asic/efuse/README.md`, `sim/results/efuse_bank24_*.txt` |
| eFuse bank layout: Magic DRC 0, netgen LVS unique (107 devices, 94 nets), KLayout OFFGRID only (PDK efuse cell), antenna 0 | CLEAN (waiver) | SIGN-OFF | `sim/results/efuse_bank24_layout.txt`, `asic/efuse/build13/lvs.report` |
| eFuse programming (the fuse blow) | needs silicon | NOT RUN | `asic/efuse/DESIGN.md` (ASSUMED program pulse) |
| Earlier chip, run full12 (no fuse bank): setup / hold 9 corners (+5.136 / +0.127 ns), Magic DRC 0, LVS 0, antenna 0, PDN 0, XOR 0, IR 0.30 mV; KLayout only CUP.3 (377, pad cells); GLS BOOT / IOCW max_ss + min_ff 4/4 PASS, 0 timing-check violations | CLEAN | SIGN-OFF / GLS | `asic/gf180_chip/signoff/full12/`, `sim/results/chip_gls_tb_gls_full12_*.txt`, stages log Stages 6-7 |
| Chip silicon | not fabricated | NOT RUN | - |

Limitations recorded in the result files: the metering data does not leave the chip (telemetry UART not bonded);
the demo switches are tied off in the chip; the two-board demo's fault is injected (cases 1-4) or sensed on board A
and copied to B over a wire, so the A-B detection skew is not the field skew; antennas were about 60 cm apart (no
range claim).

## Provenance

This folder was assembled on 4 Dec 2026 and updated on 5 Dec 2026 (chip = run full16 with the eFuse bank) from the
project's development repository:

- FPGA part, shared RTL, host tools and FPGA results: branch `main` at commit 5b7636d (tag paper-final-20261130 plus
  the sensed-demo and theft / bolted-short results), RTL unchanged since commit 15afb9d (the bitstream build).
- ASIC part: tag `gf180-signoff-full16` (commit ca809f7, branch gf180-efuse-vpp5) plus the next commit 4b3e1f7, which
  only touches the gate-level harness and its results (`sim/gls/gen_gls_wrap.py`, `sim/gls/run_gls.sh`,
  `sim/gls/sdf_multi.py`, `tb/chip_tb.sv`: group 4 and the chips outside the generate block, RTL G1-G3 results
  byte-identical; `sim/results/chip_tb_G4*.txt`, a section of `gf180_chip_stages.md`). Besides the chip files, only
  testbenches, simulation scripts, `model/metering_core_copy/gen_vectors.py` (optional overrides) and
  `docs/PROVENANCE.md` differ from `main`; none of them is read by the FPGA builds.
- The sources of run full16 are identical to `rtl/`, `fpga/bringup/bu_debounce.sv`, `asic/gf180_chip/src/` and
  `asic/efuse/views/` here (the macro GDS: `asic/efuse/build13/MD5SUMS` = the md5 the flow recorded).
- Not included: raw hardware logs (`sim/results/hw_logs/`) and paper diffs. Run full12 (the earlier sign-off, tag
  `gf180-signoff-full12`, no fuse bank) is kept in `asic/gf180_chip/signoff/full12/` with its results.
- Changes made while assembling (scripts and docs only, no RTL, XDC or testbench change; an empty
  `sim/results/hw_logs/` is provided for the host tools' raw logs): tool paths through
  `XILINX_VIVADO` / `PDK_ROOT` / `LIBRELANE_CONTAINER_ENGINE` / `LORA_SPEC_DIR`; `program.tcl` loads
  `fpga/bitstreams/` by default; `run.sh` works without git and takes the shipped eFuse macro GDS by default; comments now say
  "project root"; absolute paths in the shipped Vivado reports replaced by `<project>`. Result files in
  `sim/results/` keep their numbers and verdicts (they may name the development repository).
- Added for the published repository: `firmware/teensy/` (the front-end sketch, unchanged; its `default` build gives the
  image used on the board, sha256 90b8e87e...) and `model/spec_v0.2/` (packet model used by `model/review_calc.py`).
