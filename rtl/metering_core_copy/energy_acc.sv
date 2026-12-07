// -----------------------------------------------------------------------------
// energy_acc
// Signed energy register, Q40.24 mWh (SPEC 4.6): E = sat64(E + dE) once per
// block, dE already scaled by DEMO_K and drop compensation in dsp_seq.
// Saturation clamps to +-(2^63-1) and sets the sticky E_SAT flag; CMD.ENERGY_RST
// clears both (SPEC 11 D4) and wins over a dE in the same cycle.
//
// Parameters : DE_W   width of dE, signed (mc_pkg::de_w(CYC_LOG2), 55 at default)
// Ports      : clk, rst_n          in  1
//              de_valid            in  1    one-cycle pulse per block
//              de                  in  DE_W  SQ.24 mWh
//              energy_rst          in  1    CMD.ENERGY_RST pulse
//              e                   out 64   SQ40.24 mWh
//              e_sat               out 1    sticky until energy_rst
// Latency    : e updated 1 cycle after de_valid
// Implements : REQ-10
// -----------------------------------------------------------------------------
module energy_acc #(
  parameter int unsigned DE_W = mc_pkg::de_w(mc_pkg::CYC_LOG2_DEFAULT)
) (
  input  logic                          clk,
  input  logic                          rst_n,
  input  logic                          de_valid,
  input  logic signed [DE_W-1:0]        de,
  input  logic                          energy_rst,
  output logic signed [mc_pkg::E_W-1:0] e,
  output logic                          e_sat
);

  localparam int unsigned E_W = mc_pkg::E_W;
  localparam logic signed [E_W:0] SUM_MAX = (E_W + 1)'((65'sd1 <<< (E_W - 1)) - 65'sd1);  // 2^63-1
  localparam logic signed [E_W:0] SUM_MIN = -SUM_MAX;

  logic signed [E_W:0] sum;                                  // S65: no wrap before the clamp
  logic                over, under;

  assign sum   = $signed({e[E_W-1], e}) + $signed({{(E_W + 1 - DE_W){de[DE_W-1]}}, de});
  assign over  = (sum > SUM_MAX);
  assign under = (sum < SUM_MIN);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      e     <= '0;
      e_sat <= 1'b0;
    end else if (energy_rst) begin
      e     <= '0;
      e_sat <= 1'b0;
    end else if (de_valid) begin
      e <= over ? SUM_MAX[E_W-1:0] : (under ? SUM_MIN[E_W-1:0] : sum[E_W-1:0]);
      if (over || under) e_sat <= 1'b1;
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (DE_W >= E_W) $error("energy_acc: DE_W %0d must be below %0d", DE_W, E_W);    // REQ-10
  end

  a_symmetric: assert property (@(posedge clk) disable iff (!rst_n)
    e != {1'b1, {(E_W - 1){1'b0}}})
    else $error("energy_acc: E = -2^63, outside +-(2^63-1)");                         // REQ-10
`endif

endmodule
