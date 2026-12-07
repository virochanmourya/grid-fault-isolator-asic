## basys3_lora_node (two-board protection demo), BOARD B (no PCB, Ra-02 jumper-wired to JA): Basys 3 (xc7a35tcpg236-1) constraints
## Board A (PCB on JA, Ra-02 on JB) uses lora_node_demo_A.xdc: same RTL, other radio pins.
## Same pins as fpga/bringup/radio_bringup.xdc, plus JA8 relay driver and JC1/JC2 fault strobe.
## Ra-02 (SX1278) on Pmod JA, 3.3 V. JA3 (J2) and JA8 (K2) are left free for the Teensy and
## the relay driver of the integrated design (Metering_Core fpga/README.md pin table).
##
##   Pmod JA pin  FPGA  Ra-02 signal  dir (FPGA)
##   JA1  (1)     J1    NSS           out
##   JA2  (2)     L2    MOSI          out
##   JA3  (3)     J2    Teensy TX1 (board A, through 100 R); leave open on board B
##   JA4  (4)     G2    SCK           out
##   GND  (5)     -     GND
##   VCC  (6)     -     3.3V
##   JA7  (7)     H1    MISO          in, weak pull-up (no radio -> RegVersion reads FF)
##   JA8  (8)     K2    relay driver (relay_en)
##   JA9  (9)     H2    RESET (NRESET) out
##   JA10 (10)    G3    DIO0          in, weak pull-down
##   GND  (11)    -     GND
##   VCC  (12)    -     3.3V

set_property CFGBVS VCCO [current_design]
set_property CONFIG_VOLTAGE 3.3 [current_design]
set_property BITSTREAM.CONFIG.UNUSEDPIN Pulldown [current_design]

set_property -dict {PACKAGE_PIN W5 IOSTANDARD LVCMOS33} [get_ports clk]
create_clock -name sys_clk -period 10.000 -waveform {0.000 5.000} [get_ports clk]

## Ra-02 on Pmod JA
set_property -dict {PACKAGE_PIN J1 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports ra_nss]
set_property -dict {PACKAGE_PIN L2 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports ra_mosi]
set_property -dict {PACKAGE_PIN G2 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports ra_sck]
set_property -dict {PACKAGE_PIN H1 IOSTANDARD LVCMOS33 PULLTYPE PULLUP}   [get_ports ra_miso]
set_property -dict {PACKAGE_PIN H2 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports ra_nreset]
set_property -dict {PACKAGE_PIN G3 IOSTANDARD LVCMOS33 PULLTYPE PULLDOWN} [get_ports ra_dio0]

## Relay driver (as Metering_Core: JA8 -> 100 R -> MOSFET gate, 10 k to GND), 0 in reset
set_property -dict {PACKAGE_PIN K2 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports relay_en]
## Fault strobe: JC1 out (100 ms pulse), JC2 in. Wire ONE board's JC1 to JC2 of both boards.
set_property -dict {PACKAGE_PIN K17 IOSTANDARD LVCMOS33 DRIVE 8 SLEW SLOW} [get_ports strobe_out]
set_property -dict {PACKAGE_PIN M18 IOSTANDARD LVCMOS33 PULLTYPE PULLDOWN} [get_ports strobe_in]

## Teensy 4.0 TX1 -> JA3 (through 100 R), 1 Mbaud frames to the metering core (board A)
set_property -dict {PACKAGE_PIN J2 IOSTANDARD LVCMOS33 PULLTYPE PULLUP} [get_ports teensy_rx]

## USB-UART (FTDI): RsRx = PC -> FPGA, RsTx = FPGA -> PC
set_property -dict {PACKAGE_PIN B18 IOSTANDARD LVCMOS33} [get_ports uart_rxd]
set_property -dict {PACKAGE_PIN A18 IOSTANDARD LVCMOS33} [get_ports uart_txd]

## Buttons
set_property -dict {PACKAGE_PIN U18 IOSTANDARD LVCMOS33} [get_ports btn_c]
set_property -dict {PACKAGE_PIN T18 IOSTANDARD LVCMOS33} [get_ports btn_u]
set_property -dict {PACKAGE_PIN W19 IOSTANDARD LVCMOS33} [get_ports btn_l]
set_property -dict {PACKAGE_PIN U17 IOSTANDARD LVCMOS33} [get_ports btn_d]

## Switches
set_property -dict {PACKAGE_PIN V17 IOSTANDARD LVCMOS33} [get_ports {sw[0]}]
set_property -dict {PACKAGE_PIN V16 IOSTANDARD LVCMOS33} [get_ports {sw[1]}]
set_property -dict {PACKAGE_PIN W16 IOSTANDARD LVCMOS33} [get_ports {sw[2]}]
set_property -dict {PACKAGE_PIN W17 IOSTANDARD LVCMOS33} [get_ports {sw[3]}]
set_property -dict {PACKAGE_PIN W15 IOSTANDARD LVCMOS33} [get_ports {sw[4]}]
set_property -dict {PACKAGE_PIN V15 IOSTANDARD LVCMOS33} [get_ports {sw[5]}]
set_property -dict {PACKAGE_PIN W14 IOSTANDARD LVCMOS33} [get_ports {sw[6]}]
set_property -dict {PACKAGE_PIN W13 IOSTANDARD LVCMOS33} [get_ports {sw[7]}]
set_property -dict {PACKAGE_PIN V2  IOSTANDARD LVCMOS33} [get_ports {sw[8]}]
set_property -dict {PACKAGE_PIN T3  IOSTANDARD LVCMOS33} [get_ports {sw[9]}]
set_property -dict {PACKAGE_PIN T2  IOSTANDARD LVCMOS33} [get_ports {sw[10]}]
set_property -dict {PACKAGE_PIN R3  IOSTANDARD LVCMOS33} [get_ports {sw[11]}]
set_property -dict {PACKAGE_PIN W2  IOSTANDARD LVCMOS33} [get_ports {sw[12]}]
set_property -dict {PACKAGE_PIN U1  IOSTANDARD LVCMOS33} [get_ports {sw[13]}]
set_property -dict {PACKAGE_PIN T1  IOSTANDARD LVCMOS33} [get_ports {sw[14]}]
set_property -dict {PACKAGE_PIN R2  IOSTANDARD LVCMOS33} [get_ports {sw[15]}]

## LEDs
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

## 7-segment display
set_property -dict {PACKAGE_PIN W7 IOSTANDARD LVCMOS33} [get_ports {seg[0]}]
set_property -dict {PACKAGE_PIN W6 IOSTANDARD LVCMOS33} [get_ports {seg[1]}]
set_property -dict {PACKAGE_PIN U8 IOSTANDARD LVCMOS33} [get_ports {seg[2]}]
set_property -dict {PACKAGE_PIN V8 IOSTANDARD LVCMOS33} [get_ports {seg[3]}]
set_property -dict {PACKAGE_PIN U5 IOSTANDARD LVCMOS33} [get_ports {seg[4]}]
set_property -dict {PACKAGE_PIN V5 IOSTANDARD LVCMOS33} [get_ports {seg[5]}]
set_property -dict {PACKAGE_PIN U7 IOSTANDARD LVCMOS33} [get_ports {seg[6]}]
set_property -dict {PACKAGE_PIN V7 IOSTANDARD LVCMOS33} [get_ports dp]
set_property -dict {PACKAGE_PIN U2 IOSTANDARD LVCMOS33} [get_ports {an[0]}]
set_property -dict {PACKAGE_PIN U4 IOSTANDARD LVCMOS33} [get_ports {an[1]}]
set_property -dict {PACKAGE_PIN V4 IOSTANDARD LVCMOS33} [get_ports {an[2]}]
set_property -dict {PACKAGE_PIN W4 IOSTANDARD LVCMOS33} [get_ports {an[3]}]

## Asynchronous I/O: synchronised in the design (DIO0 2-FF, buttons/switches debounced, UART
## 2-FF). SPI is slow (SCK 5 MHz from a 100 MHz clock, MISO sampled 100 ns after SCK falls).
set_false_path -from [get_ports {btn_* sw[*] uart_rxd ra_miso ra_dio0 strobe_in teensy_rx}]
set_false_path -to   [get_ports {led[*] seg[*] dp an[*] uart_txd ra_nss ra_sck ra_mosi ra_nreset relay_en strobe_out}]
