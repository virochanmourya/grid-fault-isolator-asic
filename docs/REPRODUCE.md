# Reproduce: build, flash, simulate and run the chip flow

Everything needed to rebuild and re-check the project from this repository. The project overview is in the
[top-level README](../README.md); the full evidence table is in [VERIFICATION.md](VERIFICATION.md). Every command
below runs from the repository root.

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
bitstreams), `LORA_SPEC_DIR` (packet model for `model/review_calc.py`, default `model/spec_v0.2`). Every command below runs from the repository root.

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

Gate-level simulation of the signed-off netlist (after the `gunzip -k` above; one chip about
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

`docs/DEMO_CHECKLIST.md` is kept exactly as used in the hardware sessions, so it still says `cd LoRa_Node` and
`fpga/build/...`: run its commands from the repository root, with the bitstreams in `fpga/bitstreams/`
(`docs/FPGA_GUIDE.md` section 10).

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
| `hardware/` | The metering PCB: Gerber and drill files, wiring diagram and pin tables, parts list, load board (`hardware/README.md`) |
| `tb/` | Self-checking testbenches, the behavioural SX127x radio model and the behavioural eFuse bank model (`efuse_bank24_model.sv`) |
| `model/` | Python packet / timing model and test vectors; metering-core model copy (vector generator) |
| `sim/` | `run_all.sh` (regression), `run_xsim.sh` (one testbench), `check_rtl.sh` (lint), `run_core_copy.sh`, `run_mc_top.sh`, `gls/` (gate-level simulation), `results/` (all result files; `results/archive/` holds uncited repeat bring-up runs) |
| `tools/` | Host tools over the Basys 3 USB-UARTs: `demo.py`, `demo_one.py`, `demo_watch.py`, `bringup.py`, `bringup_stage_d.py`, `soak.py`, `soak_watch.py`, `rearm_check.py`, `recovery_check.py`, measurement scripts |
| `docs/` | `REPRODUCE.md` (this file), `VERIFICATION.md`, `FPGA_GUIDE.md` (operating guide), `DEMO_CHECKLIST.md`, `BOARD_A_PINMAP.md`, `HW_FINDINGS.md`, `PROVENANCE.md`, `spec_v0.2_README.md`, `assets/` (README figures and the scripts that make them); index: `docs/README.md` |

## Provenance

This repository was assembled from the project's development history on 4-5 Dec 2026:

- Every `.sv`, `.vh` and `.xdc` file under `rtl/` and `fpga/` is byte-identical to the source the four
  hardware-tested bitstreams were built from (27 Nov 2026); those bitstreams are the ones used in every hardware session
  in [VERIFICATION.md](VERIFICATION.md).
- The chip sources of the signed-off run full16 are identical to `rtl/`, `fpga/bringup/bu_debounce.sv`,
  `asic/gf180_chip/src/` and `asic/efuse/views/` here (the macro GDS: `asic/efuse/build13/MD5SUMS` = the md5 the flow
  recorded). Run full12, the earlier sign-off without the fuse bank, is kept in `asic/gf180_chip/signoff/full12/`.
- Changes made while assembling touch scripts and docs only (no RTL, XDC or testbench change): tool paths through
  `XILINX_VIVADO` / `PDK_ROOT` / `LIBRELANE_CONTAINER_ENGINE` / `LORA_SPEC_DIR`; `program.tcl` loads
  `fpga/bitstreams/` by default; `run.sh` takes the shipped eFuse macro GDS by default; absolute paths in the shipped
  Vivado reports replaced by `<project>`. Result files in `sim/results/` keep their numbers and verdicts; some still
  name the development tree's tags or paths.
- Not included: the raw hardware logs (`sim/results/hw_logs/` is left empty for the host tools).
- Added later: `firmware/teensy/` (the front-end sketch, unchanged; its `default` build gives the image used on the
  board, sha256 90b8e87e...), `model/spec_v0.2/` (packet model used by `model/review_calc.py`) and the README figures
  in `docs/assets/` (generated by the scripts in `docs/assets/src/`).
- Files copied from the metering-core project and the packet spec, with every change: [PROVENANCE.md](PROVENANCE.md).
