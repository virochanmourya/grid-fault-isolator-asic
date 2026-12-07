#!/usr/bin/env bash
# -----------------------------------------------------------------------------
# build_teensy.sh  (Linux)
# Compile teensy_frontend for the Teensy 4.0 with arduino-cli, the eight
# variants of NOTES.md section 8, each with --warnings all:
#   default, TEST_PATTERN, DEBUG_USB, TEST_PATTERN + DEBUG_USB, SAMPLE_W 12 + DEBUG_USB,
#   SIM_MODE, SIM_MODE + DEBUG_USB, SIM_MODE with the 220k divider (SIM_VDIV 23)
# Options go in through build.flags.defs; its first part is the board's own
# value from teensy:avr 1.62.0 boards.txt (teensy40.build.flags.defs).
# Needs: arduino-cli, core teensy:avr@1.62.0 (SETUP_ARDUINO_LINUX.md in ../esp32).
# Usage:  ./build_teensy.sh            (all eight)
#         ./build_teensy.sh tp         (one variant: default tp dbg tpdbg w12dbg sim simdbg sim23)
# Logs:   test/build/compile_teensy_<variant>.log
# -----------------------------------------------------------------------------
set -u
here="$(cd "$(dirname "$0")" && pwd)"
sketch="$here/teensy_frontend"
# board, core and the variant flags: teensy_variants.sh (shared with laptop/bringup/flash_teensy.sh)
. "$here/teensy_variants.sh"
fqbn="$teensy_fqbn"
board_defs="$teensy_board_defs"
logdir="$here/$teensy_build_subdir"
mkdir -p "$logdir"

if ! command -v arduino-cli >/dev/null 2>&1; then
    echo "RESULT: NOT RUN - arduino-cli not found on PATH"
    exit 2
fi

order=("${teensy_order[@]}")
[ $# -gt 0 ] && order=("$@")

arduino-cli version
arduino-cli core list | grep -E '^ID|teensy'

fail=0
for v in "${order[@]}"; do
    if [ -z "${teensy_extra[$v]+x}" ]; then
        echo "unknown variant '$v' (default tp dbg tpdbg w12dbg sim simdbg sim23)"
        exit 2
    fi
    log="$logdir/compile_teensy_$v.log"
    defs="$board_defs ${teensy_extra[$v]}"
    echo "arduino-cli compile --fqbn $fqbn --warnings all --build-property \"build.flags.defs=$defs\" $sketch" | tee "$log"
    arduino-cli compile --fqbn "$fqbn" --warnings all --build-property "build.flags.defs=$defs" \
        --build-path "$logdir/teensy_build_$v" "$sketch" >> "$log" 2>&1
    rc=$?
    warn=$(grep -c 'warning:' "$log")
    mem=$(grep -E '^ *(FLASH|RAM1|RAM2):' "$log" | tr -s ' ' | tr '\n' ';')
    if [ "$rc" -eq 0 ]; then
        echo "RESULT $v: compile PASS, $warn warning lines; $mem"
    else
        echo "RESULT $v: compile FAIL, exit code $rc (log $log)"
        tail -20 "$log"
        fail=1
    fi
done
exit "$fail"
