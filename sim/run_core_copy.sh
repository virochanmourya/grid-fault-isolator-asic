#!/usr/bin/env bash
# Copied metering-core testbenches that need no generated vectors and cover the modules changed
# in LoRa_Node (trip_fsm remote_lko, metering_core_top lora_pole, reg_file / prot_regs reset
# parameters). Each must still pass with the default parameters (= the original behaviour).
# Usage: bash sim/run_core_copy.sh      (from the project root, Vivado settings64.sh sourced)
# One line per testbench (sim/run_xsim.sh); exit 0 only if all pass. The copies are unchanged, so they keep
# their own end-of-test handling; the per-test timeout (XSIM_TIMEOUT) covers a hang.
set -uo pipefail
cd "$(dirname "$0")/.."
M=rtl/metering_core_copy
CORE="$M/mc_pkg.sv $M/tick_gen.sv $M/uart_rx.sv $M/uart_tx.sv $M/frame_parser.sv $M/dc_remove.sv $M/mac_serial.sv $M/isqrt_iter.sv $M/dsp_seq.sv $M/energy_acc.sv $M/fault_detect.sv $M/btn_debounce.sv $M/pole_prot.sv $M/trip_fsm.sv $M/cmd_parser.sv $M/reg_file.sv $M/prot_regs.sv $M/telemetry_tx.sv $M/blk_tx.sv $M/metering_core_top.sv"
rc=0
for t in pole_prot_tb prot_link_tb pole_top_tb; do
  bash sim/run_xsim.sh "$t" $CORE "tb/metering_core_copy/$t.sv" || rc=1
done
bash sim/run_xsim.sh basys3_top_tb $CORE fpga/metering_core_copy/basys3_top.sv tb/metering_core_copy/basys3_top_tb.sv || rc=1
exit $rc
