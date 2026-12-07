#!/usr/bin/env bash
# Metering-core top-level regression T01-T20 at the chip clock (LoRa_Node copy of
# Metering_Core/sim/run_top.sh, 1 Dec 2026): the LoRa_Node core copy (rtl/metering_core_copy, lora_pole = 0)
# with tb/metering_core_copy/metering_core_top_tb.sv on vectors made at MC_CLK_HZ by the model copy:
#   MC_VEC_DIR=<dir> MC_LOG_DIR=<dir> MC_TOP_CLK_HZ=20000000 python3 model/metering_core_copy/gen_vectors.py top
# Same list as the original minus the T20 clk50 builds (50 MHz vectors) and the R100 runs.
# Usage : MC_CLK_HZ=20000000 MC_VEC=<vector dir> sim/run_mc_top.sh [N parallel] [test ...]
# Output: one line per test in $SIM_OUT/mc_top_results.txt and the count of PASS lines;
#         SIM_OUT default /tmp/$USER/mc20/sim, XSIM_TIMEOUT default 14400 s per test.
cd "$(dirname "$0")/.." || exit 2
par="${1:-8}"
shift || true
clk="${MC_CLK_HZ:-20000000}"   # chip clock (3 Dec 2026: 20 MHz; the 25 MHz run is in mc_top_T01-T20_25MHz.txt)
export VEC_DIR_OVR="${MC_VEC:?set MC_VEC to the vector directory}"
export SIM_OUT="${SIM_OUT:-/tmp/$USER/mc20/sim}"
export XSIM_TIMEOUT="${XSIM_TIMEOUT:-14400}"
mkdir -p "$SIM_OUT/logs"
M=rtl/metering_core_copy
files="$M/mc_pkg.sv $M/tick_gen.sv $M/uart_rx.sv $M/uart_tx.sv $M/frame_parser.sv $M/dc_remove.sv $M/mac_serial.sv $M/isqrt_iter.sv $M/dsp_seq.sv $M/energy_acc.sv $M/fault_detect.sv $M/btn_debounce.sv $M/pole_prot.sv $M/trip_fsm.sv $M/cmd_parser.sv $M/reg_file.sv $M/prot_regs.sv $M/telemetry_tx.sv $M/blk_tx.sv $M/metering_core_top.sv tb/metering_core_copy/metering_core_top_tb.sv"
g="-generic_top CLK_HZ=$clk"
list=()
for t in T01 T02 T03 T04a T04b T05 T05c T06a T06b T06c T07 T08a T08b T09a T09b T10 T11 T12 T13 T14 T15 T16 T17 T18 T19; do
  list+=("$t|top_$t|$g|")
done
list+=("T01e|top_T01|$g|EARLY_RST")
for b in cyc6:CYC_LOG2=6 cyc8:CYC_LOG2=8 win7:WIN_LOG2=7 win14:WIN_LOG2=14 sw12:SAMPLE_W=12; do
  for t in T02 T05 T16; do list+=("T20_${b%%:*}_$t|top_T20_${b%%:*}_$t|$g -generic_top ${b#*:}|"); done
done
for b in "cyc5:-generic_top CYC_LOG2=5 -generic_top FS_HZ=1600" "cyc6:-generic_top CYC_LOG2=6" \
         "cyc5r:-generic_top CYC_LOG2=5 -generic_top FS_HZ=1600 -generic_top DROP_RESYNC_MAX=255" \
         "cyc6r:-generic_top CYC_LOG2=6 -generic_top DROP_RESYNC_MAX=255"; do
  list+=("T20_${b%%:*}_T12|top_T20_${b%%:*}_T12|$g ${b#*:}|")
done
if [ $# -gt 0 ]; then
  sel=(); for e in "${list[@]}"; do for w in "$@"; do [ "${e%%|*}" = "$w" ] && sel+=("$e"); done; done; list=("${sel[@]}")
fi
run1() {
  IFS='|' read -r tag vec gen extra <<< "$1"
  local t0; t0=$(date +%s)
  XSIM_TAG="$tag" XELAB_ARGS="$gen" XSIM_PLUSARGS="TEST=$vec $extra" bash sim/run_xsim.sh metering_core_top_tb $2 \
    > "$SIM_OUT/logs/mc_top_$tag.result" 2>&1
  r=$(grep -E '^(PASS|FAIL) metering_core_top_tb' "$SIM_OUT/logs/mc_top_$tag.result" | head -1)
  s=$(grep -E "^$vec:" "$SIM_OUT/logs/metering_core_top_tb_$tag.log" | head -1)
  echo "$tag: ${r:-FAIL (no result)} | ${s#*: } | $(( $(date +%s) - t0 )) s"
}
export -f run1
printf '%s\n' "${list[@]}" | xargs -P "$par" -I{} bash -c 'run1 "$@"' _ {} "$files" | sort > "$SIM_OUT/mc_top_results.txt"
echo "$(grep -c ': PASS' "$SIM_OUT/mc_top_results.txt") of ${#list[@]} PASS (CLK_HZ $clk)"
