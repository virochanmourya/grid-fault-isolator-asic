#!/usr/bin/env bash
# Compile (lint), elaborate and run one testbench with Vivado xsim.
# Usage : sim/run_xsim.sh <tb_top> <file.sv>...   (paths relative to the project root)
# (LoRa_Node copy of Metering_Core/sim/run_xsim.sh: include path rtl/include, VEC_DIR = model/,
#  RES_DIR = sim/results/ for RTL-SIM result files)
# Output: tool files in $SIM_OUT/work/<tb_top>[_TAG]/, log in $SIM_OUT/logs/<tb_top>[_TAG].log. SIM_OUT defaults to
#   /tmp/$USER/lora_node_sim (local disk, not a network or Windows share). RTL-SIM result files stay in sim/results/.
# Prints exactly ONE line: "PASS|FAIL <tb_top>[ TAG] (<s> s): <the testbench's PASS/FAIL line, or the reason>".
# Fails on any xvlog/xelab warning or error, on Error/Fatal in the simulation log (a testbench watchdog ends with
#   $fatal), if the testbench does not print PASS, or if xsim runs longer than XSIM_TIMEOUT seconds (default 1800:
#   the wall-clock timeout per test; the whole process group is killed).
# WAVES=1: xelab -debug typical and a waveform database of all signals, $SIM_OUT/work/<tb_top>[_TAG]/<tb_top>.wdb.
#   Otherwise (default) -debug off and no waveforms.
# The body is one function, parsed completely before it runs, so editing this file during a run is safe.
main() {
set -uo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
top="$1"
shift
# XSIM_TAG=<name> keeps parallel runs of one testbench apart (work dir and log)
tag="${XSIM_TAG:+_$XSIM_TAG}"
name="$top${XSIM_TAG:+ $XSIM_TAG}"
out="${SIM_OUT:-/tmp/${USER:-$(id -un)}/lora_node_sim}"
work="$out/work/$top$tag"
log="$out/logs/$top$tag.log"
tmo="${XSIM_TIMEOUT:-1800}"
mkdir -p "$work" "$out/logs" "$root/sim/results"
t0=$(date +%s)
say() { echo "$1 $name ($(( $(date +%s) - t0 )) s): $2"; }

srcs=()
for f in "$@"; do case "$f" in /*) srcs+=("$f") ;; *) srcs+=("$root/$f") ;; esac; done   # absolute paths (PDK models) as given

cd "$work" || { say FAIL "cannot enter $work"; return 2; }
: > "$log"

dbg=off
[ "${WAVES:-0}" = "1" ] && dbg=typical
# XVLOG_ARGS="-d NAME ..." adds compile options (defines, e.g. -d GLS for the gate-level runs)
# shellcheck disable=SC2086
xvlog -sv ${XVLOG_ARGS:-} -i "$root/rtl/include" "${srcs[@]}" >> "$log" 2>&1
rc_vlog=$?
# XELAB_ARGS="-generic_top N=V ..." sets testbench parameters
# shellcheck disable=SC2086
xelab -debug $dbg ${XELAB_ARGS:-} "$top" -s "${top}_snap" >> "$log" 2>&1
rc_elab=$?
# XSIM_WARN_OK=<regex>: compile warnings matching it are not counted (default: every warning counts)
n_warn=$(grep -E '^(WARNING|CRITICAL WARNING)' "$log" | { if [ -n "${XSIM_WARN_OK:-}" ]; then grep -v -E "$XSIM_WARN_OK"; else cat; fi; } | wc -l)
n_lint_err=$(grep -c -E '^ERROR' "$log")

if [ $rc_vlog -ne 0 ] || [ $rc_elab -ne 0 ] || [ "$n_lint_err" -ne 0 ]; then
  say FAIL "compile/elaborate: $(grep -m1 -E '^(ERROR|CRITICAL WARNING|WARNING)' "$log") (log $log)"
  return 1
fi
if [ "$n_warn" -ne 0 ]; then
  say FAIL "$n_warn compile warnings, first: $(grep -m1 -E '^(WARNING|CRITICAL WARNING)' "$log") (log $log)"
  return 1
fi

# XSIM_PLUSARGS="A=1 B=2" adds testbench plusargs (debug runs); VEC_DIR_OVR=<dir> replaces VEC_DIR (generated vectors)
extra=()
for pa in ${XSIM_PLUSARGS:-}; do extra+=(-testplusarg "$pa"); done
if [ "${WAVES:-0}" = "1" ]; then
  printf 'log_wave -recursive *\nrun all\nquit\n' > "$work/waves.tcl"
  run=(-wdb "$work/$top.wdb" -tclbatch "$work/waves.tcl")
else
  run=(-R)
fi
timeout --kill-after=30 "$tmo" xsim "${top}_snap" "${run[@]}" -testplusarg "VEC_DIR=${VEC_DIR_OVR:-$root/model}" \
  -testplusarg "RES_DIR=$root/sim/results" "${extra[@]}" >> "$log" 2>&1
rc_sim=$?
if [ $rc_sim -eq 124 ] || [ $rc_sim -eq 137 ]; then
  say FAIL "timeout: xsim still running after $tmo s, killed (log $log)"
  return 1
fi

tbline=$(grep -E '^(PASS|FAIL)( |$)' "$log" | tail -1)
errline=$(grep -m1 -E '^(Error|Fatal|ERROR)' "$log")
if [ -n "$errline" ] || ! grep -q -E '^PASS( |$)' "$log" || grep -q -E '^FAIL( |$)' "$log"; then
  say FAIL "${errline:-${tbline:-no PASS line}} (log $log)"
  return 1
fi
say PASS "$tbline"
return 0
}
main "$@"
exit $?
