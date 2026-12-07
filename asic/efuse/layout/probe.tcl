# Magic probe: one nfet_06v0 from the PDK generator + the PDK efuse cell; DRC count.
set P $::env(PDKP)
load probe -force
magic::gencell gf180mcu::nfet_06v0 xmp w 20 l 0.7 m 1 nf 1
select cell xmp
move to 0um 0um
getcell efuse_cell
select cell [lindex [cellname list childinst probe] end]
move to 0um 30um
select top cell
drc check
drc catchup
puts "DRC_COUNT [drc list count total]"
puts "BBOX [box values]"
save probe
quit -noprompt
