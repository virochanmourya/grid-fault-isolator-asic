#!/usr/bin/env bash
# LVS of the efuse_bank24 layout extraction (<workdir>/efuse_bank24_ext.spice) against spice/efuse_bank24.spice,
# netgen 1.5 in the LibreLane image with the gf180mcuD setup. Report: <workdir>/lvs.report
set -euo pipefail
L=$(cd "$(dirname "$0")/.." && pwd)
W=$(cd "${1:-/tmp/$USER/efuse_layout}" && pwd)
R=${PDK_ROOT:-/opt/pdk}                    # PDK root (ciel layout), mounted read-only
P=$R/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee
cp "$L/spice/efuse_bank24.spice" "$W/efuse_bank24_sch.spice"
timeout 900 docker run --rm --memory=4g --memory-swap=4g --security-opt label=disable -u "$(id -u):$(id -g)" \
  -v "$W":"$W" -v "$R":"$R":ro -w "$W" ghcr.io/librelane/librelane:3.0.17 \
  netgen -batch lvs "efuse_bank24_ext.spice efuse_bank24" "efuse_bank24_sch.spice efuse_bank24" \
  $P/gf180mcuD/libs.tech/netgen/gf180mcuD_setup.tcl lvs.report > "$W/lvs.log" 2>&1 || true
grep -E 'Circuits match uniquely|Netlists do not match|Final result|Property errors' "$W/lvs.report" | tail -4
