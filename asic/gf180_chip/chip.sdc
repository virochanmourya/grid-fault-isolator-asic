# chip.sdc - timing constraints of the pad-ring chip lora_pole_chip (GF180MCU, 25 MHz), for PnR and sign-off STA
# (PNR_SDC_FILE / SIGNOFF_SDC_FILE). Replaces LibreLane's generic base.sdc, which is written for a macro: it drives
# every input with a standard inverter (into a 3.2 pF pad PAD pin: 76 ns slew, 45 ns delay before the pad switches;
# run full2: recovery WNS -97 ns on the reset pad path, resizer crash RSZ-2008 on u_pad_rst_n/Y). The board side is
# ASSUMED: 1 ns edges at the PAD pins (the pad library's PAD max_transition) and 10 pF per output (pad PAD
# max_capacitance 50 pF). Same clock uncertainty, transition, IO delay (20 % of the period)
# and derate (5 %) as base.sdc.

set period $::env(CLOCK_PERIOD)
create_clock -name clk_PAD -period $period [get_ports clk_PAD]
set_clock_uncertainty $::env(CLOCK_UNCERTAINTY_CONSTRAINT) [get_clocks clk_PAD]
set_clock_transition $::env(CLOCK_TRANSITION_CONSTRAINT) [get_clocks clk_PAD]

set in_ports [get_ports {rst_n_PAD rearm_btn_n_PAD teensy_rx_PAD uart_rx_PAD pole_id_PAD[*] eol_PAD chan_PAD[*] sx_miso_PAD sx_dio0_PAD}]
set out_ports [get_ports {uart_tx_PAD trip_led_PAD relay_en_PAD sx_nss_PAD sx_sck_PAD sx_mosi_PAD sx_nreset_PAD}]
set io_dly [expr {$period * $::env(IO_DELAY_CONSTRAINT) / 100.0}]

# board edges at the pads (ASSUMED)
set_input_transition 1.0 [get_ports clk_PAD]
set_input_transition 1.0 $in_ports
set_load 10.0 $out_ports

# data inputs and outputs timed against the chip clock (conservative: the inputs are asynchronous to it and are
# synchronised inside; the SPI MISO is sampled several clocks after the SCK edge the chip itself makes)
set_input_delay $io_dly -clock clk_PAD $in_ports
set_output_delay $io_dly -clock clk_PAD $out_ports

# rst_n: the only asynchronous-clear pins of the chip are the 11 flip-flops of the reset generator (2-flip-flop
# synchroniser rs, hold counter por, rstn; rtl/chip/lora_pole_core.sv:69-75), all cleared from the rst_n pad; the core
# flip-flops use rstn as a synchronous reset (setup/hold paths). rst_n is NOT false-pathed: it keeps the 20 % input
# delay, so STA reports recovery / removal checks on those 11 RN pins. In silicon the release is asynchronous: the
# synchroniser resolves it, and por / rstn hold D = 0 until rs[1] rises, so a late release cannot change them.

# electrical limits for the core cells (as base.sdc)
set_max_fanout $::env(MAX_FANOUT_CONSTRAINT) [current_design]
set_max_transition $::env(MAX_TRANSITION_CONSTRAINT) [current_design]

set_timing_derate -early [expr {1 - $::env(TIME_DERATING_CONSTRAINT) / 100.0}]
set_timing_derate -late [expr {1 + $::env(TIME_DERATING_CONSTRAINT) / 100.0}]
