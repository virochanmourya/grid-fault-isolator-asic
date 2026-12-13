# Export the placed bounds in DEF database units using the original macro LEFs.
set libs /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.ref
set cells gf180mcu_fd_sc_mcu7t5v0
set io gf180mcu_fd_io
read_lef "$libs/$cells/techlef/${cells}__nom.tlef"
read_lef "$libs/$cells/lef/$cells.lef"
foreach type {in_c in_s bi_t dvdd dvss asig_5p0 brk5 cor fill1 fill5 fill10} {
    read_lef "$libs/$io/lef/${io}__${type}.lef"
}
read_lef /repo/asic/efuse/views/efuse_bank24.lef
read_def /run/final/def/lora_pole_chip.def

proc bounds {box} {
    return [list [$box xMin] [$box yMin] [$box xMax] [$box yMax]]
}
set block [ord::get_db_block]
set out [open /out/geometry.tsv w]
puts $out [join [list dbu_per_um [$block getDbUnitsPerMicron]] \t]
puts $out [join [list die {*}[bounds [$block getDieArea]]] \t]
foreach row [$block getRows] {
    puts $out [join [list row [$row getName] {*}[bounds [$row getBBox]]] \t]
}
foreach inst [$block getInsts] {
    if {[$inst isPlaced]} {
        puts $out [join [list inst [$inst getName] [[$inst getMaster] getName] {*}[bounds [$inst getBBox]]] \t]
    }
}
close $out
