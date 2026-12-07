# Phase 1 of the efuse_bank24 layout: one Magic cell per device type (PDK generators), saved as .mag and .gds.
# b = gate contacts at the bottom (bit array, gates strapped below the ring), t = at the top (periphery row).
# full_metal 0: the guard ring has metal 1 only on its contacted sides, so pins can leave across the other sides.
addpath $::env(PDKPATH)/libs.ref/gf180mcu_fd_pr/mag
proc mk {name args} {
  load $name -force
  box values 0 0 0 0
  eval magic::gencell $args
  save $name
  gds write $name.gds
}
mk dv_first gf180mcu::nfet_03v3 x w 1 l 0.28 m 1 nf 1
set b {full_metal 0 topc 0 botc 1}
set t {full_metal 0 topc 1 botc 0}
# minimum-length (0.28 um) 3.3 V devices: contacts on 80 % of the width; at 100 % the generator's top gate pad is
# 0.21 um (diagonal) from the source/drain metal (Magic M1.2a)
set t28 {full_metal 0 topc 1 botc 0 diffcov 80}
# PMOS: gate contacts at both ends. With one end uncontacted the generator puts the N+ ring tap within 0.32 um
# of the P-channel poly end (KLayout PDK deck NP.12 / PP.3cii, 4 Dec 2026)
set tp {full_metal 0 topc 1 botc 1 diffcov 80}
mk dv_mp   gf180mcu::nfet_06v0 x w 20 l 0.7 m 1 nf 10 {*}$b
mk dv_ms   gf180mcu::nfet_06v0 x w 20 l 0.7 m 1 nf 1 {*}$b
mk dv_mrg  gf180mcu::nfet_06v0 x w 20 l 0.7 m 1 nf 5 {*}$b
mk dv_msr  gf180mcu::nfet_06v0 x w 20 l 0.7 m 1 nf 1 {*}$t
mk dv_mrgr gf180mcu::nfet_06v0 x w 20 l 0.7 m 1 nf 5 {*}$t
mk dv_rref gf180mcu::ppolyf_u x w 2 l 2.15 m 1 nx 1 full_metal 0
mk dv_rb   gf180mcu::ppolyf_u x w 2 l 24.95 m 1 nx 4 snake 1 full_metal 0
mk dv_p10  gf180mcu::pfet_03v3 x w 10 l 1 m 1 nf 1 {*}$tp
mk dv_p10x5 gf180mcu::pfet_03v3 x w 10 l 1 m 1 nf 5 {*}$tp
mk dv_p8   gf180mcu::pfet_03v3 x w 8 l 0.5 m 1 nf 1 {*}$tp
mk dv_p4   gf180mcu::pfet_03v3 x w 4 l 0.28 m 1 nf 1 {*}$tp
mk dv_p2   gf180mcu::pfet_03v3 x w 2 l 0.28 m 1 nf 1 {*}$tp
mk dv_n4   gf180mcu::nfet_03v3 x w 4 l 0.28 m 1 nf 1 {*}$t28
mk dv_n2   gf180mcu::nfet_03v3 x w 2 l 0.28 m 1 nf 1 {*}$t28
mk dv_n1   gf180mcu::nfet_03v3 x w 1 l 0.28 m 1 nf 1 {*}$t28
load dv_fuse -force
box values 0 0 0 0
getcell efuse_cell
save dv_fuse
gds write dv_fuse.gds
writeall force
quit -noprompt
