#!/usr/bin/env bash
# R+C extraction of efuse_bank24 for spice/prog_rx.py: rebuilds the block from <builddir>/efuse_bank24.tcl in
# <outdir> with the VPP / VSS port labels moved to where the chip straps land (VPP: x 104-148 um on the top edge,
# above the asig_5p0 pad; VSS: top of the feed column), flattens it and runs Magic extresist.
# Usage: rx_extract.sh <builddir> <outdir>   -> <outdir>/efuse_rx.spice
set -euo pipefail
L=$(cd "$(dirname "$0")" && pwd); B=$(cd "$1" && pwd); O=$2
rm -rf "$O"; mkdir -p "$O"; O=$(cd "$O" && pwd)
cp "$B"/*.mag "$O/"; rm -f "$O/efuse_bank24.mag"
python3 - "$B/efuse_bank24.tcl" "$O/rx_build.tcl" <<'PY'
import re, sys
out = []
for l in open(sys.argv[1]).read().splitlines():
    if "label VSS c metal4" in l or "label VSS c metal3" in l:
        continue
    if "label VPP c metal2" in l:
        l = re.sub(r"^box [^;]*;", "box 104.0um 60.99um 148.0um 61.99um;", l)
    out.append(l)
s = "\n".join(out)
s = s[:s.index("select top cell")]
s += """select top cell
save efuse_bank24
flatten efuse_flat
load efuse_flat
select top cell
extract do resistance
extract all
ext2sim labels on
ext2sim
extresist tolerance 1
extresist all
ext2spice lvs
ext2spice cthresh 0.01
ext2spice extresist on
ext2spice -o efuse_rx.spice
quit -noprompt
"""
open(sys.argv[2], "w").write(s)
PY
"$L/run_magic.sh" "$O" rx_build.tcl > "$O/rx.log" 2>&1
grep '^port "V' "$O/efuse_flat.ext"
