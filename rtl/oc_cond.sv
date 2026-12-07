// -----------------------------------------------------------------------------
// oc_cond
// Over-current conditioning between the metering core's fault_detect and prot_fsm.
//   oc_level  = (ioc_req | oc_req | ext_level), held for T_HOLD_US after it drops. The IOC
//               request follows the sample magnitude and drops near every zero crossing, so
//               the hold (one mains cycle, as OC_DROP_MS in the original pole_prot) bridges
//               the gaps; the persistence check at W and the "fault gone" timer use this level.
//   ioc_start = one-clock pulse when oc_level rises: the window start. For a fault above the
//               IOC threshold this is the first IOC sample (sample-level, about 0.3 ms after
//               inception); an over-current seen only by the RMS check (SOC) starts the window
//               at its block end (up to one 20 ms block later: degraded TDMA alignment).
// ext_level is an already synchronised external fault level (the demo fault strobe).
// -----------------------------------------------------------------------------
module oc_cond #(
  parameter int unsigned CLK_HZ    = 100_000_000,
  parameter int unsigned T_HOLD_US = 20000
) (
  input  logic clk,
  input  logic rst_n,
  input  logic ioc_req,
  input  logic oc_req,
  input  logic ext_level,
  output logic ioc_start,
  output logic oc_level
);
  localparam int unsigned HOLD = CLK_HZ / 1_000_000 * T_HOLD_US;
  localparam int unsigned HW   = $clog2(HOLD + 1);

  logic [HW-1:0] hold;
  logic          any, lvl_q;
  assign any      = ioc_req | oc_req | ext_level;
  assign oc_level = any || (hold != '0);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      hold <= '0; lvl_q <= 1'b0; ioc_start <= 1'b0;
    end else begin
      lvl_q     <= oc_level;
      ioc_start <= oc_level && !lvl_q;
      if (any)               hold <= HW'(HOLD);
      else if (hold != '0)   hold <= hold - HW'(1);
    end
  end
endmodule
