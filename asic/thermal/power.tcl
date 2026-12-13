# Use the three nominal-RC corners from the full16 post-route STA step.
set corner $::env(POWER_CORNER)
set configs [dict create \
    nom_tt_025C_3v30 {tt_025C_3v30 tt_025C_3v30} \
    nom_ss_125C_3v00 {ss_125C_3v00 ss_125C_2v97} \
    nom_ff_n40C_3v60 {ff_n40C_3v60 ff_n40C_3v63}]
lassign [dict get $configs $corner] core io
set libs /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.ref
set cell gf180mcu_fd_sc_mcu7t5v0
set pad gf180mcu_fd_io
define_corners $corner
read_liberty -corner $corner "$libs/$cell/lib/${cell}__${core}.lib"
read_liberty -corner $corner "$libs/$pad/lib/${pad}__${io}.lib"
read_liberty -corner $corner /repo/asic/efuse/views/efuse_bank24.lib
read_verilog /repo/asic/gf180_chip/signoff/full16/final/nl/lora_pole_chip.nl.v.gz
link_design lora_pole_chip
read_sdc /full16/final/sdc/lora_pole_chip.sdc
set_propagated_clock [all_clocks]
read_spef -corner $corner /full16/final/spef/nom/lora_pole_chip.nom.spef

set cells [get_cells *]
report_power -corner $corner -digits 9 > "/out/${corner}_default.rpt"
report_power -corner $corner -digits 9 -instances $cells > "/out/${corner}_default_instances.rpt"
if {$corner eq "nom_tt_025C_3v30" && $::env(POWER_VCD) eq ""} {
    set out [open /out/pin_nets.tsv w]
    foreach pin [get_pins -hierarchical *] {
        set nets [get_nets -quiet -of_objects $pin]
        if {[llength $nets] == 1 && [lindex $nets 0] ne "NULL"} {
            puts $out "[get_full_name $pin]	[get_full_name [lindex $nets 0]]"
        }
    }
    close $out
}
if {[info exists ::env(POWER_VCD)] && $::env(POWER_VCD) ne ""} {
    read_vcd -scope chip_tb/u_chip0/u_n "/out/$::env(POWER_VCD)"
    report_activity_annotation -report_unannotated > "/out/${corner}_coverage.rpt"
    report_power -corner $corner -digits 9 > "/out/${corner}_activity.rpt"
    report_power -corner $corner -digits 9 -instances $cells > "/out/${corner}_instances.rpt"
}
