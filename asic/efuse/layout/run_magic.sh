#!/usr/bin/env bash
# Run a Magic Tcl script headless in the LibreLane image (Magic 8.3.623, gf180mcuD tech), 4 GiB cap, in directory $1.
# Usage: run_magic.sh <workdir> <script.tcl>
set -euo pipefail
W=$(cd "$1" && pwd); S=$2
R=${PDK_ROOT:-/opt/pdk}                    # PDK root (ciel layout), mounted read-only
P=$R/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee
exec timeout 1800 docker run --rm --memory=4g --memory-swap=4g --cpu-shares=512 --security-opt label=disable \
  -u "$(id -u):$(id -g)" -v "$W":"$W" -v "$R":"$R":ro -w "$W" \
  -e PDK_ROOT=$P -e PDK=gf180mcuD -e PDKPATH=$P/gf180mcuD ghcr.io/librelane/librelane:3.0.17 \
  magic -dnull -noconsole -rcfile $P/gf180mcuD/libs.tech/magic/gf180mcuD.magicrc "$S"
