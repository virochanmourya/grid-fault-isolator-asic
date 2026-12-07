// Black-box port declarations of the gf180mcu_fd_io pad cells used by lora_pole_chip (LibreLane lint and
// synthesis only; the PDK behavioural models use switch primitives that Verilator does not support).
// Ports and order as in the PDK model libs.ref/gf180mcu_fd_io/verilog/gf180mcu_fd_io.v (open_pdks 54435919).
(* blackbox *)
module gf180mcu_fd_io__in_c (PU, PD, PAD, Y, DVDD, DVSS, VDD, VSS);
  input PU; input PD; inout PAD; output Y; inout DVDD; inout DVSS; inout VDD; inout VSS;
endmodule
(* blackbox *)
module gf180mcu_fd_io__in_s (PU, PD, PAD, Y, DVDD, DVSS, VDD, VSS);
  input PU; input PD; inout PAD; output Y; inout DVDD; inout DVSS; inout VDD; inout VSS;
endmodule
(* blackbox *)
module gf180mcu_fd_io__bi_t (CS, SL, IE, OE, PU, PD, A, PDRV0, PDRV1, PAD, Y, DVDD, DVSS, VDD, VSS);
  input CS; input SL; input IE; input OE; input PU; input PD; input A; input PDRV0; input PDRV1;
  inout PAD; output Y; inout DVDD; inout DVSS; inout VDD; inout VSS;
endmodule
(* blackbox *)
module gf180mcu_fd_io__dvdd (DVDD, DVSS, VSS);
  inout DVDD; inout DVSS; inout VSS;
endmodule
(* blackbox *)
module gf180mcu_fd_io__dvss (DVDD, DVSS, VDD);
  inout DVDD; inout DVSS; inout VDD;
endmodule
(* blackbox *)
module gf180mcu_fd_io__asig_5p0 (ASIG5V, DVDD, DVSS, VDD, VSS);
  inout ASIG5V; inout DVDD; inout DVSS; inout VDD; inout VSS;
endmodule
(* blackbox *)
module gf180mcu_fd_io__brk5 (VSS);
  inout VSS;
endmodule
