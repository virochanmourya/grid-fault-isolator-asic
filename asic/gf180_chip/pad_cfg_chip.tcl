# pad_cfg_chip.tcl - PAD_CFG for lora_pole_chip: LibreLane 3.0.17 scripts/openroad/common/pad_cfg.tcl, unchanged except
# the blocks marked lora_pole_chip (filler order west of brk5; before connect_by_abutment; place_io_terminals for asig_5p0) (eFuse VPP section, branch gf180-efuse-vpp5, 4 Dec 2026).
# Copyright 2025 LibreLane Contributors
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

source $::env(SCRIPTS_DIR)/openroad/common/set_global_connections.tcl
set_global_connections

puts "\[INFO\] Generating padring…"

set block [ord::get_db_block]
set units [$block getDefUnits]

# Pad Placement Algorithm
#
# For all sides:
#
# 1. Sum up all pad widths for the side
# 2. If that value is larger than the side, throw an error
# 3. Subtract that value from the side width
# 4. Divide this value with the number of pads for this side + 1
# 5. Round this value to the minimum site width (this is the spacing between pads)
# 6. Multiply this value with the number of pads for this side minus one, subtract this value from the side width
# 7. Divide this value by two, this is the spacing from pads to corners
# 8. Throw an error if this spacing is not a multiple of the minimum site width

set DIE_HEIGHT [expr {[lindex $::env(DIE_AREA) 3] - [lindex $::env(DIE_AREA) 1]}]
set DIE_WIDTH [expr {[lindex $::env(DIE_AREA) 2] - [lindex $::env(DIE_AREA) 0]}]

# Get pad and corner site
set pad_site [pad::find_site $::env(PAD_SITE_NAME)]
set pad_corner_site [pad::find_site $::env(PAD_CORNER_SITE_NAME)]

if { $pad_site == "NULL" } {
    puts stderr "\[ERROR\] No pad site $::env(PAD_SITE_NAME) found."
    exit 1
}

if { $pad_corner_site == "NULL" } {
    puts stderr "\[ERROR\] No pad corner site $::env(PAD_CORNER_SITE_NAME) found."
    exit 1
}

if { [$pad_site getClass] != "PAD" } {
    puts stderr "\[ERROR\] Wrong class for pad site $::env(PAD_SITE_NAME): [$pad_site getClass] (expected PAD)."
    exit 1
}

if { [$pad_corner_site getClass] != "PAD" } {
    puts stderr "\[ERROR\] Wrong class for pad corner site $::env(PAD_CORNER_SITE_NAME): [$pad_corner_site getClass] (expected PAD)."
    exit 1
}

set pad_site_width [expr double([$pad_site getWidth]) / $units]
set pad_site_height [expr double([$pad_site getHeight]) / $units]

set pad_corner_site_width [expr double([$pad_corner_site getWidth]) / $units]
set pad_corner_site_height [expr double([$pad_corner_site getHeight]) / $units]

puts "\[INFO\] $::env(PAD_SITE_NAME): $pad_site_width μm by $pad_site_height μm"
puts "\[INFO\] $::env(PAD_CORNER_SITE_NAME): $pad_corner_site_width μm by $pad_corner_site_height μm"

# Make IO sites
make_io_sites \
    -horizontal_site $::env(PAD_SITE_NAME) \
    -vertical_site $::env(PAD_SITE_NAME) \
    -corner_site $::env(PAD_CORNER_SITE_NAME) \
    -offset $::env(PAD_EDGE_SPACING)

set sides {PAD_SOUTH PAD_EAST PAD_NORTH PAD_WEST}
set vertical_sides [list PAD_EAST PAD_WEST]
set horizontal_sides [list PAD_SOUTH PAD_NORTH]
set row_names [dict create PAD_SOUTH IO_SOUTH PAD_EAST IO_EAST PAD_NORTH IO_NORTH PAD_WEST IO_WEST]

foreach side $sides {
    puts "Placing pads for $side…"
    set sum_of_cell_widths 0
    
    foreach inst_name $::env($side) {
        if { [set inst [$block findInst $inst_name]] == "NULL" } {
            puts stderr "\[ERROR\] No instance $inst_name found."
            exit 1
        }
        set master_name [[$inst getMaster] getName]
        
        # Convert to micrometer
        set width  [expr [[$inst getMaster] getWidth] / $units]
        set height [expr [[$inst getMaster] getHeight] / $units]
        
        puts "$master_name: $width $height"
        incr sum_of_cell_widths $width
    }

    puts "The sum of cell widths for $side: $sum_of_cell_widths"
    
    # Get the available space for the side
    set side_width 0
    if {[lsearch -exact $horizontal_sides $side] >= 0} {
        set horizontal_side_width [expr ($DIE_WIDTH - $::env(PAD_EDGE_SPACING) * 2 - $pad_corner_site_width * 2)]
        puts "horizontal_side_width: $horizontal_side_width"
        set side_width $horizontal_side_width
    }
    if {[lsearch -exact $vertical_sides $side] >= 0} {
        set vertical_side_width [expr ($DIE_HEIGHT - $::env(PAD_EDGE_SPACING) * 2 - $pad_corner_site_height * 2)]
        puts "vertical_side_width: $vertical_side_width"
        set side_width $vertical_side_width
    }
    
    if {$sum_of_cell_widths > $side_width} {
        puts "\[Error\] Sum of cell widths for $side is larger than the width of this side."
        exit 1
    }

    set space_for_fill [expr $side_width - $sum_of_cell_widths]
    puts "space_for_fill: $space_for_fill"

    set space_between_pads [expr $space_for_fill / ([llength $::env($side)] + 1)]
    puts "space_between_pads: $space_between_pads"
    
    # Round to minimum site width (min. filler)
    set space_between_pads_min_filler [expr round(floor($space_between_pads / $pad_site_width) * $pad_site_width * 1000) / 1000]
    puts "space_between_pads_min_filler: $space_between_pads_min_filler"

    # The spacing for the pads on the side (the remaining space)
    set space_side [expr round(($space_for_fill - $space_between_pads_min_filler * ([llength $::env($side)] - 1)) / 2 * 1000) / 1000]
    
    if { $space_side != round(floor($space_side / $pad_site_width) * $pad_site_width * 1000) / 1000 } {
        puts "\[Error\] The remaining area for the pads on the side ($space_side) is not divisible by the minimum site width (minimum filler: $pad_site_width)."
        exit 1
    }
    
    # Get the start position for each side
    set cur_pos 0.0
    if {[lsearch -exact $horizontal_sides $side] >= 0} {
        set cur_pos [expr $cur_pos + $space_side + $::env(PAD_EDGE_SPACING) + $pad_corner_site_width]
    }
    if {[lsearch -exact $vertical_sides $side] >= 0} {
        set cur_pos [expr $cur_pos + $space_side + $::env(PAD_EDGE_SPACING) + $pad_corner_site_height]
    }
    
    # For all instances
    foreach inst_name $::env($side) {
        if { [set inst [$block findInst $inst_name]] == "NULL" } {
            puts stderr "\[ERROR\] No instance $instance_name found."
            exit 1
        }
        set master_name [[$inst getMaster] getName]
        
        # Convert to micrometer
        set width  [expr [[$inst getMaster] getWidth] / $units]
        set height [expr [[$inst getMaster] getHeight] / $units]
        
        # Place the pads        
        place_pad -row [dict get $row_names $side] -location $cur_pos $inst_name -master $master_name
        
        # Increment current position
        set cur_pos [expr $cur_pos + $space_between_pads_min_filler + $width]
    }
}

puts "\[INFO\] Placing corner cells…"

# Place corner cells
place_corners $::env(PAD_CORNER)

puts "\[INFO\] Placing filler cells…"

# Place filler cells
place_io_fill -row IO_NORTH {*}$::env(PAD_FILLERS)
place_io_fill -row IO_SOUTH {*}$::env(PAD_FILLERS)
place_io_fill -row IO_WEST {*}$::env(PAD_FILLERS)
place_io_fill -row IO_EAST {*}$::env(PAD_FILLERS)

# lora_pole_chip: filler order west of each brk5 (full16, 5 Dec 2026). place_io_fill fills a gap largest-first, so a
# 28 um gap ends in fill5 | fill1 | fill1 | fill1 | brk5; that order gives one KLayout M1.2b item per brk5 in the fill5
# (0.045 um step in the merged substrate-tie metal 1, run full15 at x 513.4 / 855.4 um). Reproduced on a strip of PDK
# cells; fill1 x3 | fill5 | brk5 (same gap, same pad positions) is clean. So: when a brk5 has a run of fill1 directly
# west of it with a fill5 directly west of that run, move the fill5 against the brk5 and the fill1 run 5 um west.
# BEGIN brk5_fill_swap
set fs_u [$block getDbUnitsPerMicron]
set fs_n 0
foreach brk [$block getInsts] {
    if { [[$brk getMaster] getName] != "gf180mcu_fd_io__brk5" } { continue }
    set bb [$brk getBBox]
    set fs_y [$bb yMin]
    set fs_at [dict create]
    foreach inst [$block getInsts] {
        set ib [$inst getBBox]
        if { [$ib yMin] == $fs_y && [$ib yMax] == [$bb yMax] } { dict set fs_at [$ib xMax] $inst }
    }
    set x [$bb xMin]
    set ones {}
    while { [dict exists $fs_at $x] && [[[dict get $fs_at $x] getMaster] getName] == "gf180mcu_fd_io__fill1" } {
        set f [dict get $fs_at $x]
        lappend ones $f
        set x [[$f getBBox] xMin]
    }
    if { [llength $ones] == 0 || ![dict exists $fs_at $x] } { continue }
    set f5 [dict get $fs_at $x]
    if { [[$f5 getMaster] getName] != "gf180mcu_fd_io__fill5" } { continue }
    set x5 [[$f5 getBBox] xMin]
    set w5 [expr {[[$f5 getBBox] xMax] - $x5}]
    set loc [$f5 getLocation]
    set st [$f5 getPlacementStatus]
    $f5 setPlacementStatus PLACED
    $f5 setLocation [expr {[lindex $loc 0] + ([$bb xMin] - $w5 - $x5)}] [lindex $loc 1]
    $f5 setPlacementStatus $st
    set nx $x5
    foreach f [lreverse $ones] {
        set ob [$f getBBox]
        set loc [$f getLocation]
        set st [$f getPlacementStatus]
        $f setPlacementStatus PLACED
        $f setLocation [expr {[lindex $loc 0] + ($nx - [$ob xMin])}] [lindex $loc 1]
        $f setPlacementStatus $st
        set nx [expr {$nx + [$ob xMax] - [$ob xMin]}]
    }
    incr fs_n
    puts "\[INFO\] brk5 fill: [$brk getName]: [$f5 getName] moved from x [expr {$x5 / double($fs_u)}] against the brk5, [llength $ones] fill1 moved 5 um west"
}
puts "\[INFO\] brk5 fill: $fs_n filler runs reordered"
# END brk5_fill_swap

puts "\[INFO\] Connecting ring signals…"

# lora_pole_chip: the 5 V VPP section on the south side (brk5 u_pad_brk5_a ... brk5 u_pad_brk5_b). brk5 cuts DVDD,
# DVSS and VDD; inside the section the VDD rail rows belong to the section's dvdd pad (net DVDD5). The cell rule
# '.*' / VDD -> VDD (set_global_connections) has put every VDD pin on VDD, including the section's fillers and pads,
# and connect_by_abutment then stops with PAD-0002 (VDD touching DVDD5; probe1, 4 Dec 2026). Move the VDD pins of
# every pad-ring instance strictly between the two brk5 cells to DVDD5 first; abutment then checks the section.
set efuse_net [$block findNet DVDD5]
if { $efuse_net == "NULL" } {
    puts stderr "\[ERROR\] efuse: net DVDD5 not found (Odb.SetPowerConnections should have created it)"
    exit 1
}
set efuse_x1 [[[$block findInst u_pad_brk5_a] getBBox] xMax]
set efuse_x2 [[[$block findInst u_pad_brk5_b] getBBox] xMin]
set efuse_ymax [[[$block findInst u_pad_brk5_a] getBBox] yMax]
set efuse_n 0
foreach inst [$block getInsts] {
    set bb [$inst getBBox]
    if { [$bb xMin] >= $efuse_x1 && [$bb xMax] <= $efuse_x2 && [$bb yMax] <= $efuse_ymax } {
        set it [$inst findITerm VDD]
        if { $it == "NULL" } { continue }
        if { [$it getNet] != "NULL" } { $it disconnect }
        $it connect $efuse_net
        incr efuse_n
        puts "\[INFO\] efuse: [$inst getName] ([[$inst getMaster] getName]) VDD -> DVDD5"
    }
}
puts "\[INFO\] efuse: $efuse_n VDD pins in the VPP section moved to DVDD5"

# Connect the ring signals
connect_by_abutment

# Place bondpads (if needed)
if { [info exists ::env(PAD_BONDPAD_NAME)] } {
    puts "\[INFO\] Placing bondpads…"
    
    foreach side $sides {
        foreach inst_name $::env($side) {
            if { [set inst [$block findInst $inst_name]] == "NULL" } {
                puts stderr "\[ERROR\] No instance $inst_name found."
                exit 1
            }
            set master_name [[$inst getMaster] getName]

            dict for {master_regex offset} $::env(PAD_BONDPAD_OFFSETS) {
                set offset_x [lindex $offset 0]
                set offset_y [lindex $offset 1]
                
                if {[regexp $master_regex $master_name match]} {
                    puts "\[INFO\] Placing bondpad $::env(PAD_BONDPAD_NAME) for $inst_name of type $master_name at offset ($offset_x, $offset_y)…"
                    place_bondpad -bond $::env(PAD_BONDPAD_NAME) $inst_name -offset [list $offset_x $offset_y]
                }
            }
        }
    }
}

# Place io terminals (if needed)
if { [info exists ::env(PAD_PLACE_IO_TERMINALS)] } {
    puts "\[INFO\] Placing I/O terminals…"
    
    foreach side $sides {
        foreach inst_name $::env($side) {
            if { [set inst [$block findInst $inst_name]] == "NULL" } {
                puts stderr "\[ERROR\] No instance $inst_name found."
                exit 1
            }
            set master_name [[$inst getMaster] getName]
    
            # Try to find the master in PAD_PLACE_IO_TERMINALS
            foreach master_pin $::env(PAD_PLACE_IO_TERMINALS) {
            
                # Split the master name and the pin name
                set parts [split $master_pin /]
                set check_master_name [lindex $parts 0]
                set pin_name [lindex $parts 1]
                
                # Found a match, place the terminal
                if {$master_name == $check_master_name} {
                    # lora_pole_chip: the asig_5p0 analog pin ASIG5V has metal-2 shapes only in the LEF (no bond-pad
                    # metal 5 as in_c / bi_t PAD): place the vpp_PAD terminal on its top available layer
                    if {$master_name == "gf180mcu_fd_io__asig_5p0"} {
                        place_io_terminals $inst_name/$pin_name -allow_non_top_layer
                    } else {
                        place_io_terminals $inst_name/$pin_name
                    }
                    break
                }
            }
        }
    }
}

# Remove io rows to avoid causing confusion with the other tools
puts "\[INFO\] Removing I/O rows…"
remove_io_rows
