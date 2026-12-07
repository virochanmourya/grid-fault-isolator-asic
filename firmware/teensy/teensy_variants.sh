# -----------------------------------------------------------------------------
# teensy_variants.sh  (sourced, not run)
# The one place for the Teensy board, core and the eight build variants of NOTES.md section 8.
# Sourced by build_teensy.sh (compile) and laptop/bringup/flash_teensy.sh (compile + upload),
# so the flags cannot drift apart.
# teensy_board_defs is the board's own value from teensy:avr 1.62.0 boards.txt
# (teensy40.build.flags.defs); the variant options are appended to it through build.flags.defs.
# -----------------------------------------------------------------------------
# shellcheck shell=bash
# shellcheck disable=SC2034   # the variables are used by the scripts that source this file
teensy_fqbn="teensy:avr:teensy40"
teensy_core="teensy:avr@1.62.0"
teensy_board_defs="-D__IMXRT1062__ -DTEENSYDUINO=160"
teensy_build_subdir="test/build"          # relative to firmware/teensy; build path = <that>/teensy_build_<variant>
declare -gA teensy_extra=(
    [default]=""
    [tp]="-DTEST_PATTERN=1"
    [dbg]="-DDEBUG_USB=1"
    [tpdbg]="-DTEST_PATTERN=1 -DDEBUG_USB=1"
    [w12dbg]="-DSAMPLE_W=12 -DDEBUG_USB=1"
    [sim]="-DSIM_MODE=1"
    [simdbg]="-DSIM_MODE=1 -DDEBUG_USB=1"
    [sim23]="-DSIM_MODE=1 -DSIM_VDIV=23"
)
teensy_order=(default tp dbg tpdbg w12dbg sim simdbg sim23)
