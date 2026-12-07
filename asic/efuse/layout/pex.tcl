# Extraction with parasitic capacitances (no wire resistance) of efuse_bank24, for spice/pex_read.py.
# Run in the build directory after build.sh: run_magic.sh <workdir> pex.tcl  -> efuse_bank24_pex.spice
addpath $::env(PDKPATH)/libs.ref/gf180mcu_fd_pr/mag
load efuse_bank24
extract all
ext2spice hierarchy on
ext2spice scale off
ext2spice cthresh 0.01
ext2spice -o efuse_bank24_pex.spice
quit -noprompt
