# build.tcl - non-project Vivado build of basys3_lora_node (two-board protection demo) (Basys 3, xc7a35tcpg236-1)
# Run from the project root:  vivado -mode batch -nojournal -nolog -source fpga/demo/build.tcl -tclargs A|B
#   A = board A (the PCB on Pmod JA, Ra-02 on JB: lora_node_demo_A.xdc), B = board B (Ra-02 on JA: lora_node_demo.xdc).
#   Same RTL for both; only the radio pins differ. Default B.
# Output: fpga/build/demo/<A|B>/ (bitstream, utilization, timing, DRC reports). Fails if timing is not met.
set root [file normalize [file join [file dirname [info script]] ../..]]
set board [expr {[llength $argv] > 0 ? [string toupper [lindex $argv 0]] : "B"}]
if {$board ni {A B}} { puts "BUILD FAIL: board must be A or B"; exit 1 }
set xdc  [expr {$board eq "A" ? "lora_node_demo_A.xdc" : "lora_node_demo.xdc"}]
set out  $root/fpga/build/demo/$board
file mkdir $out
set_part xc7a35tcpg236-1
read_verilog -sv [list \
  $root/rtl/metering_core_copy/mc_pkg.sv \
  $root/rtl/metering_core_copy/tick_gen.sv \
  $root/rtl/metering_core_copy/uart_rx.sv \
  $root/rtl/metering_core_copy/uart_tx.sv \
  $root/rtl/metering_core_copy/frame_parser.sv \
  $root/rtl/metering_core_copy/dc_remove.sv \
  $root/rtl/metering_core_copy/mac_serial.sv \
  $root/rtl/metering_core_copy/isqrt_iter.sv \
  $root/rtl/metering_core_copy/dsp_seq.sv \
  $root/rtl/metering_core_copy/energy_acc.sv \
  $root/rtl/metering_core_copy/fault_detect.sv \
  $root/rtl/metering_core_copy/btn_debounce.sv \
  $root/rtl/metering_core_copy/pole_prot.sv \
  $root/rtl/metering_core_copy/trip_fsm.sv \
  $root/rtl/metering_core_copy/cmd_parser.sv \
  $root/rtl/metering_core_copy/reg_file.sv \
  $root/rtl/metering_core_copy/prot_regs.sv \
  $root/rtl/metering_core_copy/telemetry_tx.sv \
  $root/rtl/metering_core_copy/blk_tx.sv \
  $root/rtl/metering_core_copy/metering_core_top.sv \
  $root/rtl/oc_cond.sv \
  $root/rtl/sx_spi.sv \
  $root/rtl/sx127x_ctl.sv \
  $root/fpga/bringup/bu_debounce.sv \
  $root/fpga/bringup/bu_seg7.sv \
  $root/fpga/bringup/bu_uart_fmt.sv \
  $root/rtl/lora_frame_tx.sv \
  $root/rtl/lora_frame_rx.sv \
  $root/rtl/prot_fsm.sv \
  $root/rtl/lora_node.sv \
  $root/fpga/demo/basys3_lora_node.sv]
read_xdc $root/fpga/demo/$xdc
synth_design -top basys3_lora_node -part xc7a35tcpg236-1 -include_dirs $root/rtl/include
opt_design
place_design
route_design
report_utilization    -file $out/utilization.rpt
report_timing_summary -file $out/timing.rpt
report_drc            -file $out/drc.rpt
write_bitstream -force $out/basys3_lora_node_$board.bit
set wns [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "BUILD DONE: WNS $wns ns, WHS $whs ns, bitstream $out/basys3_lora_node_$board.bit"
if {$wns < 0 || $whs < 0} { puts "BUILD FAIL: timing not met"; exit 1 }
