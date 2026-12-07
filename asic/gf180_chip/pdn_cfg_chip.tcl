# pdn_cfg_chip.tcl - PDN_CFG for lora_pole_chip: LibreLane 3.0.17 scripts/openroad/common/pdn_cfg.tcl, unchanged except
# the core-ring block (marked lora_pole_chip): the ring connects to the pads' Metal2 core-side supply pins.
# Copyright 2025 LibreLane Contributors
#
# Adapted from OpenLane
#
# Copyright 2020-2022 Efabless Corporation
#
# Licensed under the Apache License, Version 2.0 (the "License");
# you may not use this file except in compliance with the License.
# You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
# Unless required by applicable law or agreed to in writing, software
# distributed under the License is distributed on an "AS IS" BASIS,
# WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
# See the License for the specific language governing permissions and
# limitations under the License.

source $::env(SCRIPTS_DIR)/openroad/common/io.tcl
source $::env(SCRIPTS_DIR)/openroad/common/set_global_connections.tcl
set_global_connections

set secondary []
foreach vdd $::env(VDD_NETS) gnd $::env(GND_NETS) {
    if { $vdd != $::env(VDD_NET)} {
        lappend secondary $vdd

        set db_net [[ord::get_db_block] findNet $vdd]
        if {$db_net == "NULL"} {
            set net [odb::dbNet_create [ord::get_db_block] $vdd]
            $net setSpecial
            $net setSigType "POWER"
        }
    }

    if { $gnd != $::env(GND_NET)} {
        lappend secondary $gnd

        set db_net [[ord::get_db_block] findNet $gnd]
        if {$db_net == "NULL"} {
            set net [odb::dbNet_create [ord::get_db_block] $gnd]
            $net setSpecial
            $net setSigType "GROUND"
        }
    }
}

set_voltage_domain -name CORE -power $::env(VDD_NET) -ground $::env(GND_NET) \
    -secondary_power $secondary



if { $::env(PDN_MULTILAYER) == 1 } {

    set arg_list [list]
    if { $::env(PDN_ENABLE_PINS) } {
        lappend arg_list -pins "$::env(PDN_VERTICAL_LAYER) $::env(PDN_HORIZONTAL_LAYER)"
    }

    define_pdn_grid \
        -name stdcell_grid \
        -starts_with POWER \
        -voltage_domain CORE \
        {*}$arg_list

    set arg_list [list]
    append_if_equals arg_list PDN_EXTEND_TO "core_ring" -extend_to_core_ring
    append_if_equals arg_list PDN_EXTEND_TO "boundary" -extend_to_boundary

    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $::env(PDN_VERTICAL_LAYER) \
        -width $::env(PDN_VWIDTH) \
        -pitch $::env(PDN_VPITCH) \
        -offset $::env(PDN_VOFFSET) \
        -spacing $::env(PDN_VSPACING) \
        -starts_with POWER \
        {*}$arg_list

    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $::env(PDN_HORIZONTAL_LAYER) \
        -width $::env(PDN_HWIDTH) \
        -pitch $::env(PDN_HPITCH) \
        -offset $::env(PDN_HOFFSET) \
        -spacing $::env(PDN_HSPACING) \
        -starts_with POWER \
        {*}$arg_list

    add_pdn_connect \
        -grid stdcell_grid \
        -layers "$::env(PDN_VERTICAL_LAYER) $::env(PDN_HORIZONTAL_LAYER)"
} else {

    set arg_list [list]
    if { $::env(PDN_ENABLE_PINS) } {
        lappend arg_list -pins "$::env(PDN_VERTICAL_LAYER)"
    }

    define_pdn_grid \
        -name stdcell_grid \
        -starts_with POWER \
        -voltage_domain CORE \
        {*}$arg_list

    set arg_list [list]
    append_if_equals arg_list PDN_EXTEND_TO "core_ring" -extend_to_core_ring
    append_if_equals arg_list PDN_EXTEND_TO "boundary" -extend_to_boundary

    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $::env(PDN_VERTICAL_LAYER) \
        -width $::env(PDN_VWIDTH) \
        -pitch $::env(PDN_VPITCH) \
        -offset $::env(PDN_VOFFSET) \
        -spacing $::env(PDN_VSPACING) \
        -starts_with POWER \
        {*}$arg_list
}

# Adds the standard cell rails if enabled.
if { $::env(PDN_ENABLE_RAILS) == 1 } {
    add_pdn_stripe \
        -grid stdcell_grid \
        -layer $::env(PDN_RAIL_LAYER) \
        -width $::env(PDN_RAIL_WIDTH) \
        -followpins

    add_pdn_connect \
        -grid stdcell_grid \
        -layers "$::env(PDN_RAIL_LAYER) $::env(PDN_VERTICAL_LAYER)"
}


# Adds the core ring if enabled.
if { $::env(PDN_CORE_RING) == 1 } {
    if { $::env(PDN_MULTILAYER) == 1 } {
        set arg_list [list]
        append_if_flag arg_list PDN_CORE_RING_ALLOW_OUT_OF_DIE -allow_out_of_die
        append_if_flag arg_list PDN_CORE_RING_CONNECT_TO_PADS -connect_to_pads
        lappend arg_list -connect_to_pad_layers Metal2
        append_if_equals arg_list PDN_EXTEND_TO "boundary" -extend_to_boundary

        set pdn_core_vertical_layer $::env(PDN_VERTICAL_LAYER)
        set pdn_core_horizontal_layer $::env(PDN_HORIZONTAL_LAYER)

        if { [info exists ::env(PDN_CORE_VERTICAL_LAYER)] } {
            set pdn_core_vertical_layer $::env(PDN_CORE_VERTICAL_LAYER)
        }

        if { [info exists ::env(PDN_CORE_HORIZONTAL_LAYER)] } {
            set pdn_core_horizontal_layer $::env(PDN_CORE_HORIZONTAL_LAYER)
        }

        add_pdn_ring \
            -grid stdcell_grid \
            -layers "$pdn_core_vertical_layer $pdn_core_horizontal_layer" \
            -widths "$::env(PDN_CORE_RING_VWIDTH) $::env(PDN_CORE_RING_HWIDTH)" \
            -spacings "$::env(PDN_CORE_RING_VSPACING) $::env(PDN_CORE_RING_HSPACING)" \
            -core_offset "$::env(PDN_CORE_RING_VOFFSET) $::env(PDN_CORE_RING_HOFFSET)" \
            {*}$arg_list

        # lora_pole_chip: the gf180mcu_fd_io power pads expose their core-side DVDD / DVSS pins on Metal2 at the
        # inner pad edge; pdngen draws the pad straps on Metal2 and needs a via rule from Metal2 to both ring
        # layers, otherwise the straps are trimmed and the core ring floats (run full2: PSM-0069 on VDD and VSS).
        add_pdn_connect -grid stdcell_grid -layers "Metal2 $pdn_core_vertical_layer"
        add_pdn_connect -grid stdcell_grid -layers "Metal2 $pdn_core_horizontal_layer"

        if { [info exists ::env(PDN_CORE_VERTICAL_LAYER)] } {
            add_pdn_connect \
                -grid stdcell_grid \
                -layers "$::env(PDN_CORE_VERTICAL_LAYER) $::env(PDN_HORIZONTAL_LAYER)"
        }

        if { [info exists ::env(PDN_CORE_HORIZONTAL_LAYER)] } {
            add_pdn_connect \
                -grid stdcell_grid \
                -layers "$::env(PDN_CORE_HORIZONTAL_LAYER) $::env(PDN_VERTICAL_LAYER)"
        }

        if { [info exists ::env(PDN_CORE_VERTICAL_LAYER)] && [info exists ::env(PDN_CORE_HORIZONTAL_LAYER)] } {
            add_pdn_connect \
                -grid stdcell_grid \
                -layers "$::env(PDN_CORE_VERTICAL_LAYER) $::env(PDN_CORE_HORIZONTAL_LAYER)"
        }

    } else {
        throw APPLICATION "PDN_CORE_RING cannot be used when PDN_MULTILAYER is set to false."
    }
}

define_pdn_grid \
    -macro \
    -default \
    -name macro \
    -starts_with POWER \
    -halo "$::env(PDN_HORIZONTAL_HALO) $::env(PDN_VERTICAL_HALO)"

add_pdn_connect \
    -grid macro \
    -layers "$::env(PDN_VERTICAL_LAYER) $::env(PDN_HORIZONTAL_LAYER)"

# ---- lora_pole_chip, eFuse VPP section (branch gf180-efuse-vpp5, 4 Dec 2026) ----
# pdngen is wrapped: before the grid, the supply pins of the 5 V section pads (brk5 | dvss | asig_5p0 | dvdd | brk5)
# are put on DVDD5 (set_global_connections above adds '.*' / VDD for the cell supply pin VDD, which also matches the
# pads' VDD pins); after the grid, two metal-2 special wires join the pads to the macro u_efuse (placed FS, its VPP
# plate and VSS feed at its bottom edge):
#   VPP strap: over the asig_5p0 ASIG5V pin strips (x span of the pin), from the pad's inner edge to the macro edge,
#              abutting the macro's VPP pin (which starts at that edge). A 1 um overlap into the macro failed DPL's
#              'blocked layers' check on u_efuse (run full13; checked on its GPL database with the straps trimmed).
#              Net vpp_PAD is made special so the signal router leaves it alone (no thin wire in parallel; the
#              strap is the connection; LVS checks it).
#   VSS strap: block x 1-46 (the VSS feed column) from the dvss pad's inner edge (its core-side DVSS pins) to the macro
#              edge, abutting the macro's VSS pin.
#   Program current 20 mA: metal 2 0.09 ohm/sq, 66 um long -> about 0.13 ohm per strap.
set ::efuse_dvdd5_pins {u_pad_vpp DVDD u_pad_vpp VDD u_pad_dvss_vpp DVDD u_pad_dvss_vpp VDD u_pad_dvdd_vpp DVDD}
proc efuse_fix_dvdd5 {} {
    set block [ord::get_db_block]
    set net [$block findNet DVDD5]
    if { $net == "NULL" } {
        set net [odb::dbNet_create $block DVDD5]
    }
    $net setSpecial
    $net setSigType POWER
    foreach {iname pname} $::efuse_dvdd5_pins {
        set inst [$block findInst $iname]
        if { $inst == "NULL" } { puts stderr "\[ERROR\] efuse: no instance $iname"; exit_unless_gui 1 }
        set it [$inst findITerm $pname]
        set old [$it getNet]
        if { $old != "NULL" && [$old getName] != "DVDD5" } {
            puts "\[INFO\] efuse: $iname/$pname was on [$old getName], moved to DVDD5"
            $it disconnect
        }
        if { [$it getNet] == "NULL" } { $it connect $net }
    }
}
proc efuse_strap {net_name x1 y1 x2 y2} {
    set block [ord::get_db_block]
    set net [$block findNet $net_name]
    if { $net == "NULL" } { puts stderr "\[ERROR\] efuse: no net $net_name"; exit_unless_gui 1 }
    set layer [[ord::get_db_tech] findLayer Metal2]
    set sw [odb::dbSWire_create $net ROUTED]
    odb::dbSBox_create $sw $layer $x1 $y1 $x2 $y2 STRIPE
    set u [$block getDbUnitsPerMicron]
    puts [format "\[INFO\] efuse: metal-2 strap %s x %.3f-%.3f y %.3f-%.3f um" $net_name \
        [expr {double($x1) / $u}] [expr {double($x2) / $u}] [expr {double($y1) / $u}] [expr {double($y2) / $u}]]
}
rename pdngen _pdngen_orig
proc pdngen {args} {
    if { [catch {
        foreach gc [[ord::get_db_block] getGlobalConnects] {
            puts "\[INFO\] efuse: global connect inst '[$gc getInstPattern]' pin '[$gc getPinPattern]' -> [[$gc getNet] getName]"
        }
    } e] } { puts "\[INFO\] efuse: global connect list not available ($e)" }
    efuse_fix_dvdd5
    _pdngen_orig {*}$args
    efuse_fix_dvdd5
    set block [ord::get_db_block]
    set u [$block getDbUnitsPerMicron]
    set mac [[$block findInst u_efuse] getBBox]
    set vpp [$block findInst u_pad_vpp]
    set pin [[$vpp findITerm ASIG5V] getBBox]
    set pad_top [[$vpp getBBox] yMax]
    efuse_strap vpp_PAD [$pin xMin] $pad_top [$pin xMax] [$mac yMin]
    [$block findNet vpp_PAD] setSpecial
    set dvss_top [[[$block findInst u_pad_dvss_vpp] getBBox] yMax]
    set vss [[[$block findInst u_pad_dvss_vpp] findITerm DVSS] getNet]
    efuse_strap [$vss getName] [expr {[$mac xMin] + $u}] $dvss_top [expr {[$mac xMin] + 46 * $u}] \
        [$mac yMin]
    foreach iname {u_pad_vpp u_pad_dvss_vpp u_pad_dvdd_vpp u_pad_brk5_a u_efuse} {
        set s ""
        foreach it [[$block findInst $iname] getITerms] {
            set n [$it getNet]
            append s " [[$it getMTerm] getName]=[expr {$n == "NULL" ? "-" : [$n getName]}]"
        }
        puts "\[INFO\] efuse: $iname$s"
    }
}
