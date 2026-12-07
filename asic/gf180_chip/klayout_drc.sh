#!/usr/bin/env bash
# Full KLayout DRC with the gf180mcuD PDK deck (open_pdks 54435919), assembled as its run_drc.py does (run_drc.py needs
# the docopt and klayout Python modules, not on this host): main = main.drc + every rule table except antenna /
# density + tail.drc; density = main.drc + density.drc + tail.drc; antenna.drc standalone (own layout source).
# Variant D (5 metal layers, 11 kA top metal, MIM option B), FEOL + BEOL + connectivity + off-grid, deep mode.
# Usage: klayout_drc.sh <gds> <topcell> <outdir> [decks, default "main density antenna"] [threads, default 4]
# Run it in a memory-capped scope (systemd-run --user --scope -p MemoryMax=6G -p MemorySwapMax=0 nice -n 10 ...).
# Output: <outdir>/<top>_<deck>.lyrdb, <deck>.log / .time, done.txt (one line per deck: rc, items, peak, wall).
set -uo pipefail
G=$(readlink -f "$1"); TOP=$2; O=$3; DECKS=${4:-main density antenna}; THR=${5:-4}
D=${PDK_ROOT:-/opt/pdk}/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/klayout/tech/drc/rule_decks
mkdir -p "$O"; cd "$O" || exit 2
cp $D/layers_def.drc .
: > done.txt
tables=$(ls $D/*.drc | xargs -n1 basename | grep -v -E 'antenna|density|main|layers_def|tail')
cat $D/main.drc $(for t in $tables; do echo $D/$t; done) $D/tail.drc > main.drc
cat $D/main.drc $D/density.drc $D/tail.drc > density.drc
cp $D/antenna.drc antenna.drc
sw="-rd input=$G -rd topcell=$TOP -rd thr=$THR -rd run_mode=deep -rd metal_top=11K -rd mim_option=B -rd metal_level=5LM -rd feol=true -rd beol=true -rd offgrid=true -rd conn_drc=true -rd split_deep=false -rd slow_via=false -rd verbose=false"
for deck in $DECKS; do
  dens=false; [ "$deck" = density ] && dens=true
  echo "$(date +%T) start $deck" >> done.txt
  /usr/bin/time -v timeout 14400 klayout -b -r $deck.drc $sw -rd density=$dens -rd table_name=$deck \
    -rd report="$O/${TOP}_$deck.lyrdb" > $deck.log 2> $deck.time
  rc=$?
  echo "$(date +%T) end $deck rc=$rc items=$(grep -c '<item>' ${TOP}_$deck.lyrdb 2>/dev/null) rules=$(grep -c 'Executing rule' $deck.log) peakKB=$(grep 'Maximum resident' $deck.time | awk '{print $NF}') wall=$(grep 'Elapsed (wall' $deck.time | awk '{print $NF}')" >> done.txt
done
echo ALLDONE >> done.txt
