#!/usr/bin/env bash
# Gate-level simulation (GLS) of the GF180 chip netlist with SDF back-annotation, Vivado xsim 2026.1.
# Usage (from the project root):
#   sim/gls/run_gls.sh <run dir> <min|max> chip_gls [BOOT|IOCW|FUSE|IOC|SOC]   one chip, tb/chip_gls_tb.sv (BOOT / IOCW:
#     short gate-level cases, < 25 ms simulated; IOC / SOC: 1.45 s metering cases, days at gate level)
#   sim/gls/run_gls.sh <run dir> <min|max> chip_tb <group>      two chips, tb/chip_tb.sv -d GLS through the wrapper
#     (group 4: the short two-chip case, about 30 ms simulated; groups 1-3 need the 1 s core start delay: days)
# <run dir>: LibreLane run, e.g. $RUN_ROOT/runs/full16, or the shipped copy asic/gf180_chip/signoff/full16 (or full12)
#   after gunzip -k of its final/nl and final/sdf files (final/nl + final/sdf are used).
# Corners: min = min_ff_n40C_3v60 SDF with -sdfmin, max = max_ss_125C_3v00 SDF with -sdfmax (every timing check on).
# Result: sim/results/<tb>_<tag>.txt, tag gls_<run>_<corner>[_case] (first line labelled GLS), one stdout line from run_xsim.sh, plus the count of
# SDF timing-check violations in the log (any violation = FAIL).
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
run="${1:?run dir}"; corner="${2:?min|max}"; tb="${3:?chip_gls|chip_tb}"; arg="${4:-}"
case "$corner" in
  min) sdfc=min_ff_n40C_3v60; sdfopt=-sdfmin ;;
  max) sdfc=max_ss_125C_3v00; sdfopt=-sdfmax ;;
  *) echo "corner must be min or max"; exit 2 ;;
esac
nl="$run/final/nl/lora_pole_chip.nl.v"
sdf="$run/final/sdf/$sdfc/lora_pole_chip__$sdfc.sdf"
[ -f "$nl" ] && [ -f "$sdf" ] || { echo "FAIL: missing $nl or $sdf"; exit 2; }
P=${PDK_ROOT:-/opt/pdk}/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.ref
pads="$P/gf180mcu_fd_io/verilog/gf180mcu_fd_io.v"
out="/tmp/$USER/gls/$(basename "$run")"
mkdir -p "$out/gen"
# SDF: the xsim 2026.1 SDF parser rejects COND expressions (XSIM 43-3221 / 43-3224 on OpenSTA's
# (COND A1===1'b1 && A2===1'b1 (IOPATH ...))). sim/gls/sdf_nocond.py drops the state-dependent entries; the
# unconditional IOPATH OpenSTA writes for each arc (worst case over its conditions, per corner) then annotates every
# specify path between the two ports. Timing checks are all kept. Written to $out/gen (atomic rename: the min and max
# runs may start together).
sdf_x="$out/gen/lora_pole_chip__${sdfc}_nocond.sdf"
python3 sim/gls/sdf_nocond.py "$sdf" "$sdf_x.$$" && mv -f "$sdf_x.$$" "$sdf_x" || { echo "FAIL: sdf_nocond"; exit 2; }
sdf="$sdf_x"
cells="$P/gf180mcu_fd_sc_mcu7t5v0/verilog/primitives.v $P/gf180mcu_fd_sc_mcu7t5v0/verilog/gf180mcu_fd_sc_mcu7t5v0.v"
# wall-clock limit per run: 2 h by default (short cases only; about 2.8 wall-min per simulated ms with SDF)
export SIM_OUT="$out" XSIM_TIMEOUT="${XSIM_TIMEOUT:-7200}"
# accepted compile warnings: unconnected pad supply pins (no power pins in nl.v), the unused input path Y of the
# output-only bi_t pads, and the outputs Z / ZN of the CTS dummy loads (clkload*, no fanout by design)
export XSIM_WARN_OK="${XSIM_WARN_OK:-port '(DVDD|DVSS|VDD|VSS|Y|Z|ZN)' remains unconnected}"
# Vivado 2026.1: XILINX_VIVADO = the Vivado install folder (holding settings64.sh); unset = xsim already on PATH
if [ -n "${XILINX_VIVADO:-}" ]; then source "$XILINX_VIVADO/settings64.sh" >/dev/null 2>&1; fi
if [ "$tb" = chip_gls ]; then
  tag="gls_$(basename "$run")_${corner}${arg:+_$(echo "$arg" | tr 'A-Z' 'a-z')}"
  export XSIM_TAG="$tag" XSIM_PLUSARGS="TAG=$tag PROGRESS_MS=${PROGRESS_MS:-1}${arg:+ CASE=$arg}"
  export XELAB_ARGS="$sdfopt /chip_gls_tb/u_chip=$sdf"
  export XVLOG_ARGS="-d GLS"                     # internal nets by their flat netlist names (CASE=BOOT / IOCW)
  # tb/efuse_bank24_model.sv: behavioural model of the analog eFuse macro u_efuse (black box in the netlist)
  nice -n 10 bash sim/run_xsim.sh chip_gls_tb rtl/metering_core_copy/mc_pkg.sv $nl $cells $pads tb/efuse_bank24_model.sv tb/sx127x_model.sv tb/chip_gls_tb.sv
elif [ "$tb" = chip_tb ]; then
  g="${arg:?group}"
  tag="gls_$(basename "$run")_${corner}"
  wrap="$out/lora_pole_core_gls.sv"
  python3 sim/gls/gen_gls_wrap.py "$nl" "$wrap" > "$out/probe_map_$tag.txt" || exit 2
  export XSIM_TAG="G${g}_$tag" XSIM_PLUSARGS="TAG=$tag WATCHDOG_S=10 PROGRESS_MS=${PROGRESS_MS:-10}"
  # SDF on both chips: xsim applies only one -sdfmin / -sdfmax / -sdftyp option and annotates nothing below a generate
  # scope or below a top whose parameter is set by -generic_top (it reports success in every case; see
  # sim/gls/sdf_multi.py). So: one SDF with the chip netlist's CELL entries once per chip, paths u_chip<n>/u_n/...,
  # annotated at the top root /chip_tb; chip_tb's GROUP comes from the define CHIP_TB_GROUP, not from -generic_top.
  sdf_m="$out/gen/lora_pole_chip__${sdfc}_nocond_2chips.sdf"
  python3 sim/gls/sdf_multi.py "$sdf" "$sdf_m.$$" u_chip0/u_n u_chip1/u_n && mv -f "$sdf_m.$$" "$sdf_m" || { echo "FAIL: sdf_multi"; exit 2; }
  export XVLOG_ARGS="-d GLS -d CHIP_TB_GROUP=$g"
  export XELAB_ARGS="$sdfopt /chip_tb=$sdf_m"
  # chip netlists with the eFuse bank (u_efuse, black box in nl.v): its behavioural model, fuses intact
  fmodel=""; grep -q "efuse_bank24 u_efuse" "$nl" && fmodel=tb/efuse_bank24_model.sv
  nice -n 10 bash sim/run_xsim.sh chip_tb rtl/metering_core_copy/mc_pkg.sv $nl $cells $pads $fmodel "$wrap" tb/sx127x_model.sv tb/chip_tb.sv
else
  echo "unknown tb $tb"; exit 2
fi
rc=$?
log="$out/logs/${tb/chip_gls/chip_gls_tb}_${XSIM_TAG}.log"
nviol=$(grep -c -i "timing violation\|\$setup\|\$hold\|\$recovery\|\$removal\|\$width" "$log" 2>/dev/null)
echo "timing-check violations in $log: ${nviol:-?}"
[ "${nviol:-1}" = 0 ] || rc=1
exit $rc
