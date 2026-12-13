#!/usr/bin/env bash
# Run the existing short two-chip gate-level case on the signed-off netlist.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
work="${1:?usage: bash asic/thermal/run_gls.sh WORK_DIR [PDK_ROOT]}"
mkdir -p "$work"
work="$(cd "$work" && pwd)"
pdk="${2:-${PDK_ROOT:-/opt/pdk}}/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.ref"
cells="$pdk/gf180mcu_fd_sc_mcu7t5v0/verilog"
signoff="$root/asic/gf180_chip/signoff/full16"
cd "$work"
gzip -cd "$signoff/final/nl/lora_pole_chip.nl.v.gz" > lora_pole_chip.nl.v
python3 "$root/sim/gls/gen_gls_wrap.py" lora_pole_chip.nl.v core_gls.sv > probe_map.txt
xvlog -sv -d GLS -d CHIP_TB_GROUP=4 -i "$root/rtl/include" \
    "$root/rtl/metering_core_copy/mc_pkg.sv" lora_pole_chip.nl.v \
    "$cells/primitives.v" "$cells/gf180mcu_fd_sc_mcu7t5v0.v" "$pdk/gf180mcu_fd_io/verilog/gf180mcu_fd_io.v" \
    "$root/tb/efuse_bank24_model.sv" core_gls.sv "$root/tb/sx127x_model.sv" "$root/tb/chip_tb.sv" > compile.log 2>&1
xelab -debug typical -nospecify chip_tb -s thermal_activity > elaborate.log 2>&1
timeout --kill-after=15s 27m xsim thermal_activity -tclbatch "$root/asic/thermal/capture_activity.tcl" \
    -testplusarg "RES_DIR=$work" -testplusarg TAG=full16_zero_delay \
    -testplusarg PROGRESS_MS=1 > simulate.log 2>&1
grep -E '^PASS chip_tb' simulate.log
test -s chip_a.vcd
