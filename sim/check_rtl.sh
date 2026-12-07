#!/usr/bin/env bash
# Verilator lint and Yosys latch check of rtl/ modules, in the openlane2 image.
# (LoRa_Node copy of Metering_Core/sim/check_rtl.sh: LoRa_Node module table, include path rtl/include,
#  LibreLane 3.0.17 image instead of openlane2:2.3.10, PDK_ROOT=/opt/pdk, 'gf180 <module>' synthesis mode)
# Usage : sim/check_rtl.sh gf180 <module>                       gf180 synthesis-only report (hierarchical)
#         SYNTH_FLAT=1 sim/check_rtl.sh gf180 <module>          flattened: tied-off inputs and unconnected
#                                                               outputs of submodules are optimised away
# Usage : sim/check_rtl.sh <module> [extra rtl files...]   one module
#         sim/check_rtl.sh all                              every module below
# A module is rtl/<module>.sv, or fpga/<module>.sv for board wrappers (basys3_top).
# Logs  : $SIM_OUT/logs/<module>_verilator.log, _yosys.log (SIM_OUT default /tmp/$USER/lora_node_sim)
# Prints ONE line per module (Verilator and Yosys together). Each container call is limited to LINT_TIMEOUT s
# (default 600). Exit 0 only if Verilator gives no warning and Yosys passes (for every module).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
logd="${SIM_OUT:-/tmp/${USER:-$(id -un)}/lora_node_sim}/logs"
ltmo="${LINT_TIMEOUT:-600}"
img=ghcr.io/librelane/librelane:3.0.17                     # LibreLane container (Verilator 5.044, Yosys 0.62)
pdk_root=${PDK_ROOT:-/opt/pdk}
# GF180 synthesis (synthesis only): the gf180mcu version pinned by LibreLane 3.0.17
gf180_lib=$pdk_root/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.ref/gf180mcu_fd_sc_mcu7t5v0/lib/gf180mcu_fd_sc_mcu7t5v0__tt_025C_5v00.lib
dock() {   # run a command in the LibreLane image with the repo and the PDK (read-only) mounted
  timeout --kill-after=30 "$ltmo" docker run --rm --security-opt label=disable -u "$(id -u):$(id -g)" -v "$PWD":"$PWD" \
    -v "$pdk_root":"$pdk_root":ro -w "$PWD" $img "$@"
}

# module -> extra rtl files it instantiates
declare -A EXTRA=(
  [sx_spi]=""
  [sx127x_ctl]="rtl/sx_spi.sv"
  [lora_frame_tx]="" [lora_frame_rx]="" [prot_fsm]=""
  [lora_node]="rtl/sx_spi.sv rtl/sx127x_ctl.sv rtl/lora_frame_tx.sv rtl/lora_frame_rx.sv rtl/prot_fsm.sv"
  [bu_debounce]="" [bu_seg7]="" [bu_harness]=""
  [bu_uart_fmt]="rtl/metering_core_copy/mc_pkg.sv rtl/metering_core_copy/uart_tx.sv"
  [oc_cond]=""
  [basys3_lora_node]="rtl/metering_core_copy/mc_pkg.sv rtl/metering_core_copy/tick_gen.sv rtl/metering_core_copy/uart_rx.sv rtl/metering_core_copy/uart_tx.sv rtl/metering_core_copy/frame_parser.sv rtl/metering_core_copy/dc_remove.sv rtl/metering_core_copy/mac_serial.sv rtl/metering_core_copy/isqrt_iter.sv rtl/metering_core_copy/dsp_seq.sv rtl/metering_core_copy/energy_acc.sv rtl/metering_core_copy/fault_detect.sv rtl/metering_core_copy/btn_debounce.sv rtl/metering_core_copy/pole_prot.sv rtl/metering_core_copy/trip_fsm.sv rtl/metering_core_copy/cmd_parser.sv rtl/metering_core_copy/reg_file.sv rtl/metering_core_copy/prot_regs.sv rtl/metering_core_copy/telemetry_tx.sv rtl/metering_core_copy/blk_tx.sv rtl/metering_core_copy/metering_core_top.sv rtl/oc_cond.sv rtl/sx_spi.sv rtl/sx127x_ctl.sv rtl/lora_frame_tx.sv rtl/lora_frame_rx.sv rtl/prot_fsm.sv rtl/lora_node.sv fpga/bringup/bu_debounce.sv fpga/bringup/bu_seg7.sv fpga/bringup/bu_uart_fmt.sv"
  [chip_uart_fmt]="rtl/metering_core_copy/mc_pkg.sv rtl/metering_core_copy/uart_tx.sv"
  [efuse_ctrl]="rtl/metering_core_copy/mc_pkg.sv"
  [lora_pole_core]="rtl/metering_core_copy/mc_pkg.sv rtl/metering_core_copy/tick_gen.sv rtl/metering_core_copy/uart_rx.sv rtl/metering_core_copy/uart_tx.sv rtl/metering_core_copy/frame_parser.sv rtl/metering_core_copy/dc_remove.sv rtl/metering_core_copy/mac_serial.sv rtl/metering_core_copy/isqrt_iter.sv rtl/metering_core_copy/dsp_seq.sv rtl/metering_core_copy/energy_acc.sv rtl/metering_core_copy/fault_detect.sv rtl/metering_core_copy/btn_debounce.sv rtl/metering_core_copy/pole_prot.sv rtl/metering_core_copy/trip_fsm.sv rtl/metering_core_copy/cmd_parser.sv rtl/metering_core_copy/reg_file.sv rtl/metering_core_copy/prot_regs.sv rtl/metering_core_copy/telemetry_tx.sv rtl/metering_core_copy/blk_tx.sv rtl/metering_core_copy/metering_core_top.sv rtl/oc_cond.sv rtl/sx_spi.sv rtl/sx127x_ctl.sv rtl/lora_frame_tx.sv rtl/lora_frame_rx.sv rtl/prot_fsm.sv rtl/lora_node.sv fpga/bringup/bu_debounce.sv rtl/chip/chip_uart_fmt.sv rtl/chip/efuse_ctrl.sv"
  [basys3_radio_bringup]="rtl/metering_core_copy/mc_pkg.sv rtl/metering_core_copy/uart_tx.sv rtl/metering_core_copy/uart_rx.sv rtl/sx_spi.sv rtl/sx127x_ctl.sv fpga/bringup/bu_debounce.sv fpga/bringup/bu_seg7.sv fpga/bringup/bu_uart_fmt.sv fpga/bringup/bu_harness.sv"
)
ORDER="sx_spi sx127x_ctl lora_frame_tx lora_frame_rx prot_fsm lora_node oc_cond bu_debounce bu_seg7 bu_harness bu_uart_fmt basys3_radio_bringup basys3_lora_node chip_uart_fmt lora_pole_core efuse_ctrl"

check() {
  local mod="$1"
  shift
  local src="rtl/$mod.sv"
  [ -f "$src" ] || src="fpga/$mod.sv"
  [ -f "$src" ] || src="fpga/bringup/$mod.sv"
  [ -f "$src" ] || src="fpga/demo/$mod.sv"
  [ -f "$src" ] || src="rtl/chip/$mod.sv"
  local files="$* $src"
  local vlog="$logd/${mod}_verilator.log"
  local ylog="$logd/${mod}_yosys.log"
  local t0
  t0=$(date +%s)
  mkdir -p "$logd"
  dock \
    verilator --lint-only -Wall -Irtl/include --top-module "$mod" $files > "$vlog" 2>&1
  local rc_v=$?
  dock \
    yosys -p "read_verilog -sv -I rtl/include $files; hierarchy -check -top $mod; proc; check -assert; select -assert-none t:\$dlatch t:\$adlatch t:\$dlatchsr t:\$sr" > "$ylog" 2>&1
  local rc_y=$?
  local n_vw
  n_vw=$(grep -c -E '%(Warning|Error)' "$vlog")
  local dt=$(( $(date +%s) - t0 ))
  if [ $rc_v -eq 0 ] && [ "$n_vw" -eq 0 ] && [ $rc_y -eq 0 ]; then
    echo "PASS lint $mod ($dt s): Verilator -Wall clean, Yosys check + no latches"
    return 0
  fi
  local why=""
  [ $rc_v -eq 124 ] || [ $rc_y -eq 124 ] && why="timeout after $ltmo s; "
  [ $rc_v -ne 0 ] || [ "$n_vw" -ne 0 ] && why="${why}Verilator rc=$rc_v, $n_vw messages, first: $(grep -m1 -E '%(Warning|Error)' "$vlog"); "
  [ $rc_y -ne 0 ] && why="${why}Yosys rc=$rc_y, first: $(grep -m1 -E -i 'error|warning|assert' "$ylog"); "
  echo "FAIL lint $mod ($dt s): ${why}logs $vlog $ylog"
  return 1
}

# gf180 <module>: Yosys synthesis to gf180mcu_fd_sc_mcu7t5v0 (tt 25C 5.0 V), cell/area report in sim/results/
synth_gf180() {
  local mod="$1"
  shift
  local src="rtl/$mod.sv"
  [ -f "$src" ] || src="rtl/chip/$mod.sv"
  local files="$* $src"
  local flat="" sfx=""
  if [ "${SYNTH_FLAT:-0}" = "1" ]; then flat="-flatten"; sfx="_flat"; fi
  local rep="sim/results/${mod}_gf180_synth${sfx}.txt"
  mkdir -p sim/results "$logd"
  dock yosys -p "read_verilog -sv -I rtl/include $files; synth $flat -top $mod; dfflibmap -liberty $gf180_lib; abc -liberty $gf180_lib; opt_clean; tee -o $rep.tmp stat -liberty $gf180_lib" \
    > "$logd/${mod}_gf180_synth${sfx}.log" 2>&1 || { echo "FAIL gf180 synth $mod"; return 1; }
  { echo "# SYNTHESIS ONLY (no place and route): Yosys 0.62 in $img${flat:+, flattened (synth -flatten)}"
    echo "# library gf180mcu_fd_sc_mcu7t5v0__tt_025C_5v00 (open_pdks 54435919), module $mod"
    cat "$rep.tmp"; } > "$rep"
  rm -f "$rep.tmp"
  local cells area
  cells=$(awk '/=== design hierarchy ===/{h=1} {if ($NF=="cells") c=$1} END{print c}' "$rep")
  area=$(grep -E "Chip area for (top )?module" "$rep" | tail -1 | awk '{print $NF}')
  echo "PASS gf180 synth $mod: $cells cells, $area um^2 (synthesis only)"
}

if [ "${1:-}" = "gf180" ]; then
  shift
  mod="$1"
  shift
  if [ $# -eq 0 ] && [ -n "${EXTRA[$mod]+x}" ]; then set -- ${EXTRA[$mod]}; fi
  synth_gf180 "$mod" "$@"
  exit $?
fi

if [ "$1" = "all" ]; then
  rc=0
  for m in $ORDER; do
    if [ -f "rtl/$m.sv" ] || [ -f "fpga/$m.sv" ] || [ -f "fpga/bringup/$m.sv" ] || [ -f "fpga/demo/$m.sv" ]; then check "$m" ${EXTRA[$m]} || rc=1; fi
  done
  exit $rc
fi
mod="$1"
shift
if [ $# -eq 0 ] && [ -n "${EXTRA[$mod]+x}" ]; then set -- ${EXTRA[$mod]}; fi
check "$mod" "$@"
