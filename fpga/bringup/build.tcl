# build.tcl - non-project Vivado build of basys3_radio_bringup (Basys 3, xc7a35tcpg236-1)
# Run from the project root:  vivado -mode batch -nojournal -nolog -source fpga/bringup/build.tcl -tclargs A|B
#   A = board A (the PCB on Pmod JA, Ra-02 on JB: radio_bringup_A.xdc), B = board B (Ra-02 on JA: radio_bringup.xdc).
#   Same RTL for both; only the radio pins differ. Default B.
# Output: fpga/build/bringup/<A|B>/ (bitstream, utilization, timing, DRC reports). Fails if timing is not met.
set root [file normalize [file join [file dirname [info script]] ../..]]
set board [expr {[llength $argv] > 0 ? [string toupper [lindex $argv 0]] : "B"}]
if {$board ni {A B}} { puts "BUILD FAIL: board must be A or B"; exit 1 }
set xdc  [expr {$board eq "A" ? "radio_bringup_A.xdc" : "radio_bringup.xdc"}]
set out  $root/fpga/build/bringup/$board
file mkdir $out
set_part xc7a35tcpg236-1
read_verilog -sv [list \
  $root/rtl/metering_core_copy/mc_pkg.sv \
  $root/rtl/metering_core_copy/uart_tx.sv \
  $root/rtl/metering_core_copy/uart_rx.sv \
  $root/rtl/sx_spi.sv \
  $root/rtl/sx127x_ctl.sv \
  $root/fpga/bringup/bu_debounce.sv \
  $root/fpga/bringup/bu_seg7.sv \
  $root/fpga/bringup/bu_uart_fmt.sv \
  $root/fpga/bringup/bu_harness.sv \
  $root/fpga/bringup/basys3_radio_bringup.sv]
read_xdc $root/fpga/bringup/$xdc
synth_design -top basys3_radio_bringup -part xc7a35tcpg236-1 -include_dirs $root/rtl/include
opt_design
place_design
route_design
report_utilization    -file $out/utilization.rpt
report_timing_summary -file $out/timing.rpt
report_drc            -file $out/drc.rpt
write_bitstream -force $out/basys3_radio_bringup_$board.bit
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "BUILD DONE: WNS $wns ns, WHS $whs ns, bitstream $out/basys3_radio_bringup_$board.bit"
if {$wns < 0 || $whs < 0} { puts "BUILD FAIL: timing not met"; exit 1 }
