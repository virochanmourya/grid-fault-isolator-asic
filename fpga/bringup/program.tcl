# program.tcl - load the bringup bitstream of ONE board (A or B) over JTAG (volatile: a power cycle
# restores whatever is in the board's flash). Board A (PCB on JA, Ra-02 on JB) and board B (Ra-02 on JA)
# have different pin constraints, so each board gets its own bitstream. Run from the project root:
#   vivado -mode batch -nojournal -nolog -source fpga/bringup/program.tcl -tclargs list
#   vivado -mode batch -nojournal -nolog -source fpga/bringup/program.tcl -tclargs A [<serial>]
#   vivado -mode batch -nojournal -nolog -source fpga/bringup/program.tcl -tclargs B [<serial>]
# 'list' prints the JTAG targets (the serial is the tail of the name). Without a serial the script
# programs only if exactly one board is connected; with two boards, give the serial.
set mode [expr {[llength $argv] > 0 ? [string toupper [lindex $argv 0]] : ""}]
if {$mode ni {A B LIST}} { puts "PROGRAM FAIL: first argument must be A, B or list"; exit 1 }
# Default: the hardware-tested bitstream shipped in fpga/bitstreams/bringup/<A|B>/ (md5 in fpga/bitstreams/MD5SUMS).
# LORA_BIT_SRC=build programs a fresh build from fpga/build/bringup/<A|B>/ (build.tcl output) instead.
set bdir [expr {[info exists ::env(LORA_BIT_SRC)] && $::env(LORA_BIT_SRC) eq "build" ? "../build" : "../bitstreams"}]
set bit [file normalize [file join [file dirname [info script]] $bdir/bringup/$mode/basys3_radio_bringup_$mode.bit]]
set sel [lrange $argv 1 end]
open_hw_manager
connect_hw_server
if {$mode eq "LIST"} { foreach t [get_hw_targets] { puts "TARGET $t" }; exit 0 }
if {![file exists $bit]} { puts "PROGRAM FAIL: $bit not built"; exit 1 }
if {[llength $sel] == 0 && [llength [get_hw_targets]] != 1} {
  puts "PROGRAM FAIL: [llength [get_hw_targets]] boards connected; give the serial of board $mode (-tclargs list)"; exit 1
}
set n 0
foreach t [get_hw_targets] {
  if {[llength $sel] > 0} {
    set hit 0
    foreach s $sel { if {[string first $s $t] >= 0} { set hit 1 } }
    if {!$hit} { continue }
  }
  open_hw_target $t
  set dev [lindex [get_hw_devices xc7a35t*] 0]
  current_hw_device $dev
  set_property PROGRAM.FILE $bit $dev
  program_hw_devices $dev
  puts "PROGRAMMED board $mode: $t with [file tail $bit]"
  close_hw_target
  incr n
}
puts "PROGRAM DONE: $n board(s)"
