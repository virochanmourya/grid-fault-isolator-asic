#!/usr/bin/env bash
# Build the efuse_bank24 layout from scratch in <workdir> (default /tmp/$USER/efuse_layout):
# phase 1 (Magic device cells) -> geometry (KLayout) -> phase 2 (gen_layout.py -> Magic: place, route, DRC, GDS,
# extraction) -> PR boundary (add_prbound.py). Logs: <workdir>/p1.log, magic.log. Every run starts from an empty directory.
set -euo pipefail
L=$(cd "$(dirname "$0")" && pwd)
W=${1:-/tmp/$USER/efuse_layout}
rm -rf "$W"; mkdir -p "$W"
cp "$L/devices.tcl" "$W/"
"$L/run_magic.sh" "$W" devices.tcl > "$W/p1.log" 2>&1
W=$W klayout -b -r "$L/dev_geom.py" > /dev/null
python3 "$L/gen_layout.py" "$W/devgeom.json" "$W/efuse_bank24.tcl"
"$L/run_magic.sh" "$W" efuse_bank24.tcl > "$W/magic.log" 2>&1
grep -E '^DRC_TOTAL|^BBOX' "$W/magic.log"
# PR boundary (GDS 0/0) for the chip flow's Magic.StreamOut, size from Magic's BBOX (0.005 um units); copy without it kept
read -r _ _ _ BX BY < <(grep '^BBOX' "$W/magic.log")
cp "$W/efuse_bank24.gds" "$W/efuse_bank24.noprb.gds"
GDS="$W/efuse_bank24.gds" W=$(python3 -c "print($BX*0.005)") H=$(python3 -c "print($BY*0.005)") klayout -b -r "$L/add_prbound.py"
