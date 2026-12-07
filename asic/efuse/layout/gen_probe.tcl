# Generate the devices of one fuse tile and write them out, to see their size and terminal geometry.
box 0um 0um 0um 0um
load gen_probe -force
box position 0um 0um
magic::gencell gf180mcu::nfet_06v0 xmp w 20 l 0.7 m 1 nf 10
box position 40um 0um
magic::gencell gf180mcu::nfet_06v0 xms w 20 l 0.7 m 1 nf 1
box position 60um 0um
magic::gencell gf180mcu::ppolyf_u xrr w 2 l 2.6 m 1
foreach c [cellname list allcells] { puts "CELL $c" }
select top cell
puts "TOPBOX [box values]"
writeall force
quit -noprompt
