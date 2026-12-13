# Capture the receiving chip's flat nets, including pads, without recursively
# dumping the standard-cell models or the testbench's transmitting chip.
current_scope /chip_tb/u_chip0/u_n
open_vcd chip_a.vcd
log_vcd -level 1
run all
close_vcd
quit
