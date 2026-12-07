| Side | Pos | Pad instance | Cell | Signal | Dir | Pull |
|---|---|---|---|---|---|---|
| WEST | 1 | u_pad_dvdd_w | gf180mcu_fd_io__dvdd | DVDD = VDD 3.3 V | power | - |
| WEST | 2 | u_pad_clk | gf180mcu_fd_io__in_s | clk | in (Schmitt) | - |
| WEST | 3 | u_pad_rst_n | gf180mcu_fd_io__in_s | rst_n | in (Schmitt) | PU |
| WEST | 4 | u_pad_rearm_btn_n | gf180mcu_fd_io__in_s | rearm_btn_n | in (Schmitt) | PU |
| WEST | 5 | u_pad_teensy_rx | gf180mcu_fd_io__in_c | teensy_rx | in | PU |
| WEST | 6 | u_pad_uart_rx | gf180mcu_fd_io__in_c | uart_rx | in | PU |
| WEST | 7 | u_pad_uart_tx | gf180mcu_fd_io__bi_t | uart_tx | out (16 mA, fast) | - |
| WEST | 8 | u_pad_trip_led | gf180mcu_fd_io__bi_t | trip_led | out (16 mA, fast) | - |
| WEST | 9 | u_pad_dvss_w | gf180mcu_fd_io__dvss | DVSS = VSS 0 V | ground | - |
| SOUTH | 1 | u_pad_pole_id0 | gf180mcu_fd_io__in_c | pole_id[0] | in | PD |
| SOUTH | 2 | u_pad_brk5_a | gf180mcu_fd_io__brk5 | cuts DVDD/DVSS/VDD, VSS through | ring break | - |
| SOUTH | 3 | u_pad_dvss_vpp | gf180mcu_fd_io__dvss | DVSS = VSS 0 V (VPP section) | ground | - |
| SOUTH | 4 | u_pad_vpp | gf180mcu_fd_io__asig_5p0 | VPP = programming supply (5 V ASSUMED) | analog (VPP) | - |
| SOUTH | 5 | u_pad_dvdd_vpp | gf180mcu_fd_io__dvdd | DVDD5 = programming supply (5 V ASSUMED) | power (VPP section) | - |
| SOUTH | 6 | u_pad_brk5_b | gf180mcu_fd_io__brk5 | cuts DVDD/DVSS/VDD, VSS through | ring break | - |
| SOUTH | 7 | u_pad_pole_id1 | gf180mcu_fd_io__in_c | pole_id[1] | in | PD |
| SOUTH | 8 | u_pad_pole_id2 | gf180mcu_fd_io__in_c | pole_id[2] | in | PD |
| SOUTH | 9 | u_pad_pole_id3 | gf180mcu_fd_io__in_c | pole_id[3] | in | PD |
| SOUTH | 10 | u_pad_dvdd_s | gf180mcu_fd_io__dvdd | DVDD = VDD 3.3 V | power | - |
| SOUTH | 11 | u_pad_pole_id4 | gf180mcu_fd_io__in_c | pole_id[4] | in | PD |
| SOUTH | 12 | u_pad_pole_id5 | gf180mcu_fd_io__in_c | pole_id[5] | in | PD |
| SOUTH | 13 | u_pad_dvss_s | gf180mcu_fd_io__dvss | DVSS = VSS 0 V | ground | - |
| EAST | 1 | u_pad_dvdd_e | gf180mcu_fd_io__dvdd | DVDD = VDD 3.3 V | power | - |
| EAST | 2 | u_pad_pole_id6 | gf180mcu_fd_io__in_c | pole_id[6] | in | PD |
| EAST | 3 | u_pad_pole_id7 | gf180mcu_fd_io__in_c | pole_id[7] | in | PD |
| EAST | 4 | u_pad_eol | gf180mcu_fd_io__in_c | eol | in | PD |
| EAST | 5 | u_pad_chan0 | gf180mcu_fd_io__in_c | chan[0] | in | PD |
| EAST | 6 | u_pad_chan1 | gf180mcu_fd_io__in_c | chan[1] | in | PD |
| EAST | 7 | u_pad_relay_en | gf180mcu_fd_io__bi_t | relay_en | out (16 mA, fast) | - |
| EAST | 8 | u_pad_dvss_e | gf180mcu_fd_io__dvss | DVSS = VSS 0 V | ground | - |
| NORTH | 1 | u_pad_dvdd_n | gf180mcu_fd_io__dvdd | DVDD = VDD 3.3 V | power | - |
| NORTH | 2 | u_pad_sx_nss | gf180mcu_fd_io__bi_t | sx_nss | out (16 mA, fast) | - |
| NORTH | 3 | u_pad_sx_sck | gf180mcu_fd_io__bi_t | sx_sck | out (16 mA, fast) | - |
| NORTH | 4 | u_pad_sx_mosi | gf180mcu_fd_io__bi_t | sx_mosi | out (16 mA, fast) | - |
| NORTH | 5 | u_pad_sx_miso | gf180mcu_fd_io__in_c | sx_miso | in | PD |
| NORTH | 6 | u_pad_sx_nreset | gf180mcu_fd_io__bi_t | sx_nreset | out (16 mA, fast) | - |
| NORTH | 7 | u_pad_sx_dio0 | gf180mcu_fd_io__in_c | sx_dio0 | in | PD |
| NORTH | 8 | u_pad_dvss_n | gf180mcu_fd_io__dvss | DVSS = VSS 0 V | ground | - |
