#!/usr/bin/env bash
# Run the LibreLane 3.0.17 Chip flow for lora_pole_chip (GF180MCU gf180mcuD) in the run area on the local disk.
# Usage (from the project root):  asic/gf180_chip/run.sh <run tag> [extra librelane args, e.g. --to OpenROAD.Floorplan]
# Copies the RTL (flat) into $RUN_ROOT/src, merges config.yaml + pads.json into $RUN_ROOT/config.json and runs
#   librelane --docker-no-tty --dockerized --pdk gf180mcuD --run-tag <tag> config.json
# Run directory: $RUN_ROOT/runs/<tag> (RUN_ROOT default /opt/asic/lora_pole_chip). Log: $RUN_ROOT/<tag>.log
set -euo pipefail
cd "$(dirname "$0")/../.."
tag="${1:?run tag}"; shift
RUN_ROOT="${RUN_ROOT:-/opt/asic/lora_pole_chip}"
export PDK_ROOT="${PDK_ROOT:-/opt/pdk}"
# docker wrapper that adds the memory cap (--memory=10g --memory-swap=10g) to every container (docs/REPRODUCE.md, ASIC part)
export LIBRELANE_CONTAINER_ENGINE="${LIBRELANE_CONTAINER_ENGINE:-$HOME/.local/bin/librelane-docker}"
python3 asic/gf180_chip/gen_chip_top.py
mkdir -p "$RUN_ROOT/src/include"
M=rtl/metering_core_copy
cp $M/mc_pkg.sv $M/tick_gen.sv $M/uart_rx.sv $M/uart_tx.sv $M/frame_parser.sv $M/dc_remove.sv $M/mac_serial.sv \
   $M/isqrt_iter.sv $M/dsp_seq.sv $M/energy_acc.sv $M/fault_detect.sv $M/btn_debounce.sv $M/pole_prot.sv \
   $M/trip_fsm.sv $M/cmd_parser.sv $M/reg_file.sv $M/prot_regs.sv $M/telemetry_tx.sv $M/blk_tx.sv \
   $M/metering_core_top.sv rtl/oc_cond.sv rtl/sx_spi.sv rtl/sx127x_ctl.sv rtl/lora_frame_tx.sv rtl/lora_frame_rx.sv \
   rtl/prot_fsm.sv rtl/lora_node.sv fpga/bringup/bu_debounce.sv rtl/chip/chip_uart_fmt.sv rtl/chip/efuse_ctrl.sv \
   rtl/chip/lora_pole_core.sv \
   asic/gf180_chip/src/lora_pole_chip.sv asic/gf180_chip/src/gf180mcu_fd_io_bb.v "$RUN_ROOT/src/"
cp rtl/include/*.vh "$RUN_ROOT/src/include/"
# eFuse macro: GDS of the layout used in run full16 (shipped gzipped: gunzip -k asic/efuse/build13/efuse_bank24.gds.gz;
# md5 in asic/efuse/build13/MD5SUMS) or a fresh build (asic/efuse/layout/build.sh) via EFUSE_GDS; views from asic/efuse/views
EFUSE_GDS="${EFUSE_GDS:-asic/efuse/build13/efuse_bank24.gds}"
[ -f "$EFUSE_GDS" ] || { echo "missing $EFUSE_GDS: gunzip -k asic/efuse/build13/efuse_bank24.gds.gz (or set EFUSE_GDS)"; exit 2; }
mkdir -p "$RUN_ROOT/macros"
cp "$EFUSE_GDS" asic/efuse/views/efuse_bank24.lef asic/efuse/views/efuse_bank24.vh asic/efuse/views/efuse_bank24.lib \
   "$RUN_ROOT/macros/"
md5sum "$EFUSE_GDS" > "$RUN_ROOT/macros/GDS_MD5.txt"
cp asic/gf180_chip/sealring.py asic/gf180_chip/chip.sdc asic/gf180_chip/pdn_cfg_chip.tcl \
   asic/gf180_chip/pad_cfg_chip.tcl "$RUN_ROOT/"
python3 - "$RUN_ROOT" <<'EOF'
import json, sys, yaml
root = sys.argv[1]
cfg = yaml.safe_load(open("asic/gf180_chip/config.yaml"))
cfg.update(json.load(open("asic/gf180_chip/pads.json")))
json.dump(cfg, open(f"{root}/config.json", "w"), indent=2)
EOF
{ git rev-parse --short HEAD 2>/dev/null || echo "no-git (plain folder)"; } > "$RUN_ROOT/src/GIT_HEAD.txt"
git status --porcelain rtl asic fpga >> "$RUN_ROOT/src/GIT_HEAD.txt" 2>/dev/null || true
cd "$RUN_ROOT"
echo "run $tag start $(date '+%F %T') (sources from $(head -1 src/GIT_HEAD.txt))" | tee "$tag.log"
set +e
librelane --docker-no-tty --dockerized --pdk gf180mcuD --run-tag "$tag" "$@" config.json >> "$tag.log" 2>&1
rc=$?
echo "run $tag end $(date '+%F %T') rc=$rc" | tee -a "$tag.log"
exit $rc
