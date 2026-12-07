#!/usr/bin/env bash
# Full regression: every xsim testbench, then Verilator -Wall + Yosys latch check of every RTL module.
# Usage: sim/run_all.sh            (needs Vivado 2026.1 settings and Docker with the LibreLane image)
# bringup_tb (two full boards, ~1 s simulated) takes about 4 minutes; FULL=1 adds demo_tb (~13-20 min) and the
# three sensed_tb groups (sensed-fault path with Teensy frames, run in parallel; SENSED_TIMEOUT, default 7200 s).
# Output: one line per test (PASS|FAIL, name, seconds, the testbench's own result line), then ALL PASS or
#   SOME CHECKS FAILED. Logs and xsim work files go to $SIM_OUT (default /tmp/$USER/lora_node_sim), RTL-SIM
#   result files to sim/results/. Timeouts per test: XSIM_TIMEOUT (default 1800 s), demo_tb DEMO_TIMEOUT
#   (default 3600 s), lint LINT_TIMEOUT per container call (default 600 s). WAVES=1 keeps waveforms.
main() {
  set -uo pipefail
  cd "$(dirname "$0")/.." || exit 2
  # shellcheck disable=SC1091
  # Vivado 2026.1: XILINX_VIVADO = the Vivado install folder (the one holding settings64.sh); skipped when unset
  # (then vivado/xsim must already be on PATH)
  if [ -n "${XILINX_VIVADO:-}" ]; then source "$XILINX_VIVADO/settings64.sh" > /dev/null 2>&1 || true; fi
  rc=0
  # testbench top : files (relative to the project root)
  TBS=(
    "sx127x_ctl_tb:rtl/sx_spi.sv rtl/sx127x_ctl.sv tb/sx127x_model.sv tb/sx127x_ctl_tb.sv"
    "lora_frame_tb:rtl/lora_frame_tx.sv rtl/lora_frame_rx.sv tb/lora_frame_tb.sv"
    "prot_fsm_tb:rtl/prot_fsm.sv tb/prot_fsm_tb.sv"
    "bringup_tb:rtl/metering_core_copy/mc_pkg.sv rtl/metering_core_copy/uart_tx.sv rtl/metering_core_copy/uart_rx.sv rtl/sx_spi.sv rtl/sx127x_ctl.sv fpga/bringup/bu_debounce.sv fpga/bringup/bu_seg7.sv fpga/bringup/bu_uart_fmt.sv fpga/bringup/bu_harness.sv fpga/bringup/basys3_radio_bringup.sv tb/sx127x_model.sv tb/bringup_tb.sv"
  )
  for t in "${TBS[@]}"; do
    top=${t%%:*}; files=${t#*:}
    # shellcheck disable=SC2086
    bash sim/run_xsim.sh "$top" $files || rc=1
  done
  # line simulations: 2 and 5 pole nodes on one air bus
  LINE="rtl/sx_spi.sv rtl/sx127x_ctl.sv rtl/lora_frame_tx.sv rtl/lora_frame_rx.sv rtl/prot_fsm.sv rtl/lora_node.sv tb/sx127x_model.sv tb/node_line_tb.sv"
  # shellcheck disable=SC2086
  XSIM_TAG=N2 XELAB_ARGS="-generic_top N=2" bash sim/run_xsim.sh node_line_tb $LINE || rc=1
  # shellcheck disable=SC2086
  XSIM_TAG=N5 bash sim/run_xsim.sh node_line_tb $LINE || rc=1
  # two-board demo top with the metering core (about 13 minutes): only with FULL=1
  if [ "${FULL:-0}" = "1" ]; then
    M=rtl/metering_core_copy
    DEMO="$M/mc_pkg.sv $M/tick_gen.sv $M/uart_rx.sv $M/uart_tx.sv $M/frame_parser.sv $M/dc_remove.sv $M/mac_serial.sv $M/isqrt_iter.sv $M/dsp_seq.sv $M/energy_acc.sv $M/fault_detect.sv $M/btn_debounce.sv $M/pole_prot.sv $M/trip_fsm.sv $M/cmd_parser.sv $M/reg_file.sv $M/prot_regs.sv $M/telemetry_tx.sv $M/blk_tx.sv $M/metering_core_top.sv rtl/oc_cond.sv rtl/sx_spi.sv rtl/sx127x_ctl.sv rtl/lora_frame_tx.sv rtl/lora_frame_rx.sv rtl/prot_fsm.sv rtl/lora_node.sv fpga/bringup/bu_debounce.sv fpga/bringup/bu_seg7.sv fpga/bringup/bu_uart_fmt.sv fpga/demo/basys3_lora_node.sv tb/sx127x_model.sv tb/demo_tb.sv"
    # shellcheck disable=SC2086
    XSIM_TIMEOUT="${DEMO_TIMEOUT:-3600}" bash sim/run_xsim.sh demo_tb $DEMO || rc=1
    # sensed-fault path (board A with Teensy frames, SW13 = 0): three case groups of sensed_tb in parallel
    SENSED="${DEMO% tb/demo_tb.sv} tb/sensed_tb.sv"
    pids=()
    for g in 1 2 3; do
      # shellcheck disable=SC2086
      XSIM_TIMEOUT="${SENSED_TIMEOUT:-7200}" XSIM_TAG=G$g XELAB_ARGS="-generic_top GROUP=$g" \
        bash sim/run_xsim.sh sensed_tb $SENSED &
      pids+=($!)
    done
    for p in "${pids[@]}"; do wait "$p" || rc=1; done
  fi
  # copied metering-core testbenches for the modules changed in LoRa_Node (a few minutes)
  bash sim/run_core_copy.sh || rc=1
  bash sim/check_rtl.sh all || rc=1
  if [ $rc -eq 0 ]; then echo "ALL PASS"; else echo "SOME CHECKS FAILED"; fi
  return $rc
}
# the whole script is parsed before it runs, so editing it during a run is safe
main "$@"
exit $?
