# -----------------------------------------------------------------------------
# program_jtag.tcl: load fpga/build/basys3_top.bit into the Basys 3 over USB-JTAG
# (port J4 "PROG"). Volatile: the design is lost at power-off. Does NOT touch
# the QSPI flash.
# Usage (from Metering_Core/, board on USB, powered):
#   vivado -mode batch -nojournal -nolog -source fpga/program_jtag.tcl
# -----------------------------------------------------------------------------
set bit [file normalize [file join [file dirname [info script]] build basys3_top.bit]]
if {![file exists $bit]} { error "no bitstream: $bit (run fpga/build.tcl first)" }

open_hw_manager
connect_hw_server -allow_non_jtag
open_hw_target
set dev [lindex [get_hw_devices xc7a35t*] 0]
if {$dev eq ""} { error "no xc7a35t on the JTAG chain: check the USB cable and the power switch" }
current_hw_device $dev
refresh_hw_device -update_hw_probes false $dev
set_property PROGRAM.FILE $bit $dev
set_property PROBES.FILE {} $dev
program_hw_devices $dev
refresh_hw_device -update_hw_probes false $dev
puts "PROGRAMMED $dev with $bit"
close_hw_target
disconnect_hw_server
close_hw_manager
