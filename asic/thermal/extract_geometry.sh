#!/usr/bin/env bash
# Recreate the geometry table from the original run's final DEF.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd -P)"
run="$(cd "${1:?usage: bash asic/thermal/extract_geometry.sh FULL16_RUN WORK_DIR}" && pwd -P)"
out="${2:?missing working directory}"
pdk="$(cd "${PDK_ROOT:-/opt/pdk}" && pwd -P)"
mkdir -p "$out"
out="$(cd "$out" && pwd -P)"
docker run --rm --pull=never --network none --user "$(id -u):$(id -g)" \
    --mount "type=bind,source=$root,target=/repo,readonly" \
    --mount "type=bind,source=$run,target=/run,readonly" \
    --mount "type=bind,source=$pdk,target=/opt/pdk,readonly" \
    --mount "type=bind,source=$out,target=/out" \
    --workdir /out --entrypoint openroad ghcr.io/librelane/librelane:3.0.17 \
    -no_init -exit /repo/asic/thermal/read_geometry.tcl
