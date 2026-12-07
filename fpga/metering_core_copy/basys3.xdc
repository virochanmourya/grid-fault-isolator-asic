## -----------------------------------------------------------------------------
## basys3.xdc: constraints for basys3_top on the Digilent Basys 3 (xc7a35tcpg236-1)
## Pins from Datasheets/basys3_rm.pdf (Fig. 16, Table 6). Only Pmod JA is used off
## the board, 3.3 V LVCMOS. No XADC, no other Pmod. JA1 (J1, Teensy RX1), JA2 (L2),
## JA4 (G2) and JA7 (H1) are left unconstrained, so they get the unused-pin
## pull-down below.
## -----------------------------------------------------------------------------

## ---- configuration -----------------------------------------------------------
## Bank 0 runs at 3.3 V on the Basys 3, so CFGBVS = VCCO and CONFIG_VOLTAGE = 3.3.
set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
## Unused I/O get a weak pull-down after configuration (not during it: see
## fpga/README.md, power-up safety).
set_property BITSTREAM.CONFIG.UNUSEDPIN Pulldown [current_design]

## ---- QSPI flash (NOT used: program over JTAG only) ----------------------------
## To make a bitstream that boots from the on-board S25FL032 flash (JP1 = QSPI):
## uncomment these three lines, rebuild, set -interface SPIx4 in the write_cfgmem
## line of fpga/build.tcl, then write the .bin with the hardware manager.
## Check the flash marking first: newer boards may carry a different part.
# set_property CONFIG_MODE SPIx4 [current_design]
# set_property BITSTREAM.CONFIG.SPI_BUSWIDTH 4 [current_design]
# set_property BITSTREAM.CONFIG.CONFIGRATE 33 [current_design]

## ---- clock: 100 MHz oscillator on W5 (MRCC, bank 34) ---------------------------
set_property -dict {PACKAGE_PIN W5 IOSTANDARD LVCMOS33} [get_ports clk]
create_clock -name sys_clk -period 10.000 -waveform {0.000 5.000} [get_ports clk]

## ---- buttons (1 = pressed, on-board) -------------------------------------------
## BTNC = reset (asynchronous assert, 2-flop release). BTNU = re-arm (core debounce).
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports btn_c]
set_property -dict {PACKAGE_PIN T18 IOSTANDARD LVCMOS33} [get_ports btn_u]

## ---- Pmod JA (each line has 100 ohm in series on our board) ---------------------
## JA3  = J2  TEENSY_TX     -> teensy_rx (in, 1 Mbaud; core uart_rx has a 2-FF synchroniser)
## JA10 = G3  FPGA_UART_RX  -> esp_rx    (in, from ESP32 TX2 / GPIO17, 115200)
## JA9  = H2  FPGA_UART_TX  <- esp_tx    (out, to ESP32 RX2 / GPIO16, idle high)
## JA8  = K2  RELAY_EN_FPGA <- relay_en  (out, IRLZ44N gate via 100 ohm, 10k pull-down)
## Inputs get a weak pull-up so an unplugged UART line reads idle (high), not noise.
## Outputs: 8 mA, slow slew (ASSUMED; enough for a 1k-2.2k gate pull-down, see README).
set_property -dict {PACKAGE_PIN J2 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports teensy_rx]
set_property -dict {PACKAGE_PIN G3 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports esp_rx]
set_property -dict {PACKAGE_PIN H2 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports esp_tx]
set_property -dict {PACKAGE_PIN K2 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports relay_en]

## ---- LEDs (1 = lit, on-board) ----------------------------------------------------
## LD0      heartbeat (0.34 s on / 0.34 s off; off while in reset)
## LD1      relay_en pin                     LD2  trip_led (TRIP_AR or LOCKOUT)
## LD3      Teensy line activity (steady while frames flow)
## LD4      ESP32 -> FPGA activity           LD5  FPGA -> ESP32 activity
## From the last good telemetry packet (decoded from esp_tx, CRC checked):
## LD6      link_ok; cleared after 2.7 s without a good packet
## LD7      toggles on every good telemetry packet (about 1 s); when it stops,
##          LD8-LD15 are the last known values
## LD10:8   first fault code: 1 IOC 2 SOC 3 MM 4 UV 5 OV 6 LINK 7 TEST
## LD11     clip on any channel (ADC at full scale)
## LD15:12  trip FSM state: 0 INIT 1 WAIT_V 2 CLOSED 3 TRIP_AR 4 LOCKOUT
set_property -dict {PACKAGE_PIN U16 IOSTANDARD LVCMOS33} [get_ports {led[0]}]
set_property -dict {PACKAGE_PIN E19 IOSTANDARD LVCMOS33} [get_ports {led[1]}]
set_property -dict {PACKAGE_PIN U19 IOSTANDARD LVCMOS33} [get_ports {led[2]}]
set_property -dict {PACKAGE_PIN V19 IOSTANDARD LVCMOS33} [get_ports {led[3]}]
set_property -dict {PACKAGE_PIN W18 IOSTANDARD LVCMOS33} [get_ports {led[4]}]
set_property -dict {PACKAGE_PIN U15 IOSTANDARD LVCMOS33} [get_ports {led[5]}]
set_property -dict {PACKAGE_PIN U14 IOSTANDARD LVCMOS33} [get_ports {led[6]}]
set_property -dict {PACKAGE_PIN V14 IOSTANDARD LVCMOS33} [get_ports {led[7]}]
set_property -dict {PACKAGE_PIN V13 IOSTANDARD LVCMOS33} [get_ports {led[8]}]
set_property -dict {PACKAGE_PIN V3  IOSTANDARD LVCMOS33} [get_ports {led[9]}]
set_property -dict {PACKAGE_PIN W3  IOSTANDARD LVCMOS33} [get_ports {led[10]}]
set_property -dict {PACKAGE_PIN U3  IOSTANDARD LVCMOS33} [get_ports {led[11]}]
set_property -dict {PACKAGE_PIN P3  IOSTANDARD LVCMOS33} [get_ports {led[12]}]
set_property -dict {PACKAGE_PIN N3  IOSTANDARD LVCMOS33} [get_ports {led[13]}]
set_property -dict {PACKAGE_PIN P1  IOSTANDARD LVCMOS33} [get_ports {led[14]}]
set_property -dict {PACKAGE_PIN L1  IOSTANDARD LVCMOS33} [get_ports {led[15]}]

## ---- seven-segment display: held off (active low) ---------------------------------
set_property -dict {PACKAGE_PIN U2 IOSTANDARD LVCMOS33} [get_ports {an[0]}]
set_property -dict {PACKAGE_PIN U4 IOSTANDARD LVCMOS33} [get_ports {an[1]}]
set_property -dict {PACKAGE_PIN V4 IOSTANDARD LVCMOS33} [get_ports {an[2]}]
set_property -dict {PACKAGE_PIN W4 IOSTANDARD LVCMOS33} [get_ports {an[3]}]
set_property -dict {PACKAGE_PIN W7 IOSTANDARD LVCMOS33} [get_ports {seg[0]}]
set_property -dict {PACKAGE_PIN W6 IOSTANDARD LVCMOS33} [get_ports {seg[1]}]
set_property -dict {PACKAGE_PIN U8 IOSTANDARD LVCMOS33} [get_ports {seg[2]}]
set_property -dict {PACKAGE_PIN V8 IOSTANDARD LVCMOS33} [get_ports {seg[3]}]
set_property -dict {PACKAGE_PIN U5 IOSTANDARD LVCMOS33} [get_ports {seg[4]}]
set_property -dict {PACKAGE_PIN V5 IOSTANDARD LVCMOS33} [get_ports {seg[5]}]
set_property -dict {PACKAGE_PIN U7 IOSTANDARD LVCMOS33} [get_ports {seg[6]}]
set_property -dict {PACKAGE_PIN V7 IOSTANDARD LVCMOS33} [get_ports dp]

## ---- asynchronous I/O timing ---------------------------------------------------------
## All inputs are asynchronous (UARTs, buttons) and pass through 2-FF synchronisers;
## all outputs go to asynchronous receivers (UARTs at <= 1 Mbaud, gate driver, LEDs).
## So no input/output delay is set and these paths are excluded from timing.
set_false_path -from [get_ports {btn_c btn_u teensy_rx esp_rx}]
set_false_path -to   [get_ports {esp_tx relay_en led[*] an[*] seg[*] dp}]

## ---- synchroniser flops: keep them together and out of shift registers ---------------
## Wrapper: reset release, and the LED-monitor synchronisers on teensy_rx / esp_rx /
## esp_tx. Synthesis merges the core's uart_rx synchronisers (rx_meta_q, rx_s_q,
## rx_prev_q: same input, same reset value) into these, so they cover the core too.
## Core: the re-arm button debounce.
set_property ASYNC_REG TRUE [get_cells {rst_meta_q_reg rst_n_q_reg}]
set_property ASYNC_REG TRUE [get_cells {{mon_meta_q_reg[*]} {mon_s_q_reg[*]}}]
set_property ASYNC_REG TRUE [get_cells -hierarchical {btn_meta_q_reg btn_s_q_reg}]
