# -----------------------------------------------------------------------------
# build.tcl: Vivado batch flow for basys3_top (Basys 3, xc7a35tcpg236-1, 100 MHz)
# Usage (from Metering_Core/):
#   vivado -mode batch -source fpga/build.tcl -log fpga/build/vivado.log -journal fpga/build/vivado.jou
# Outputs in fpga/build/ (git-ignored): checkpoints, reports, basys3_top.bit,
# basys3_top.bin (QSPI image, written but NOT flashed), build_summary.txt.
# Non-project mode: no .xpr, nothing outside fpga/build/.
# -----------------------------------------------------------------------------
set root [file normalize [file join [file dirname [info script]] ..]]
set out  [file join $root fpga build]
set part xc7a35tcpg236-1
set top  basys3_top
file mkdir $out
cd $out

# Core files in dependency order (same list as sim/top_files.txt, without the testbench)
set rtl {mc_pkg tick_gen uart_rx uart_tx frame_parser dc_remove mac_serial isqrt_iter dsp_seq
         energy_acc fault_detect btn_debounce pole_prot trip_fsm cmd_parser reg_file prot_regs
         telemetry_tx blk_tx metering_core_top}
set srcs {}
foreach m $rtl { lappend srcs [file join $root rtl $m.sv] }
lappend srcs [file join $root fpga $top.sv]

set_part $part
read_verilog -sv $srcs
read_xdc [file join $root fpga basys3.xdc]

# ---- synthesis ----
synth_design -top $top -part $part
write_checkpoint -force post_synth.dcp
report_utilization -file utilization_synth.rpt
report_timing_summary -max_paths 10 -file timing_synth.rpt

# ---- implementation ----
opt_design
place_design
phys_opt_design
route_design
write_checkpoint -force post_route.dcp

# ---- reports ----
report_timing_summary -max_paths 10 -report_unconstrained -file timing_summary.rpt
report_utilization -file utilization.rpt
report_utilization -hierarchical -file utilization_hier.rpt
report_drc -file drc.rpt
report_methodology -file methodology.rpt
report_cdc -details -file cdc.rpt
report_io -file io.rpt
report_power -file power.rpt
report_clock_utilization -file clock_utilization.rpt

# ---- bitstream (JTAG) and QSPI image (not flashed) ----
write_bitstream -force $top.bit
# S25FL032 = 32 Mbit = 4 MB. SPIx1 matches the bitstream as built (QSPI options are
# commented out in basys3.xdc); use SPIx4 only after enabling them.
write_cfgmem -force -format bin -interface SPIx1 -size 4 -loadbit "up 0x0 $top.bit" -file $top.bin

# ---- one-line summary for the progress log ----
# WNS TNS ... WHS THS: the row of numbers two lines under the "WNS(ns)" header
set lines [split [report_timing_summary -no_header -no_detailed_paths -return_string] "\n"]
set i [lsearch -regexp $lines {^\s*WNS\(ns\)}]
set row [regexp -all -inline {\S+} [lindex $lines [expr {$i + 2}]]]
lassign [list [lindex $row 0] [lindex $row 1] [lindex $row 4] [lindex $row 5]] wns tns whs ths
set fh [open build_summary.txt w]
puts $fh "part $part top $top clock 100 MHz"
puts $fh [format "WNS %.3f ns  TNS %.3f ns  WHS %.3f ns  THS %.3f ns" $wns $tns $whs $ths]
puts $fh "messages: grep -E '^(CRITICAL WARNING|WARNING|ERROR)' fpga/build/vivado.log"
close $fh
puts "BUILD DONE: [file join $out $top.bit]"
