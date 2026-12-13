#!/usr/bin/env bash
# Run the signed-off flow's OpenSTA image using only local inputs.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
final="${1:?usage: bash asic/thermal/run_power.sh FULL16_RUN WORK_DIR [VCD_FILENAME]}"
work="${2:?missing working directory}"
vcd="${3:-}"
mkdir -p "$work"
work="$(cd "$work" && pwd -P)"
final="$(cd "$final" && pwd -P)"
pdk="$(cd "${PDK_ROOT:-/opt/pdk}" && pwd -P)"
for corner in nom_tt_025C_3v30 nom_ss_125C_3v00 nom_ff_n40C_3v60; do
    docker run --rm --pull=never --network none --user "$(id -u):$(id -g)" \
        --mount "type=bind,source=$root,target=/repo,readonly" \
        --mount "type=bind,source=$final,target=/full16,readonly" \
        --mount "type=bind,source=$pdk,target=/opt/pdk,readonly" \
        --mount "type=bind,source=$work,target=/out" \
        --workdir /out -e "POWER_CORNER=$corner" -e "POWER_VCD=$vcd" \
        --entrypoint sta ghcr.io/librelane/librelane:3.0.17 \
        -no_init -exit /repo/asic/thermal/power.tcl > "$work/$corner.log" 2>&1
    cat "$work/${corner}_default.rpt"
done
