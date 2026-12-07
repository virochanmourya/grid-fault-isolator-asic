// -----------------------------------------------------------------------------
// dc_remove
// Shift-based IIR DC estimate per channel, one shared datapath (SPEC 4.1):
//   y  = x - ((dc + 2^15) >> 16)                      uses the old dc
//   dc = DC_TRACK[ch] ? dc + (({x,16'b0} - dc) >>> DC_SHIFT) : {OFS_ch, 16'b0}
// dc is a convex mix of values in [0, 65535*2^16], so it never overflows. It
// resets to {OFS reset value, 16'b0} (SPEC REQ-06: seeds from OFS at reset).
//
// Parameters : DC_SHIFT  time constant 2^DC_SHIFT samples (8..14)
// Ports      : clk, rst_n          in  1
//              en                  in  1    process one channel this cycle
//              ch                  in  2    CH_V, CH_IA, CH_IB (mc_pkg)
//              x                   in  16   UQ16.0 raw, left-justified
//              dc_track            in  3    CTRL.DC_TRACK, bit ch
//              ofs                 in  3x16 OFS_V/IA/IB, raw counts
//              y                   out 17   S17.0 counts, held until the next en
//              y_valid             out 1    one-cycle pulse, cycle after en
// Latency    : 1 cycle per channel
// Implements : REQ-06
// -----------------------------------------------------------------------------
module dc_remove #(
  parameter int unsigned DC_SHIFT = mc_pkg::DC_SHIFT_DEFAULT
) (
  input  logic                                          clk,
  input  logic                                          rst_n,
  input  logic                                          en,
  input  logic [1:0]                                    ch,
  input  logic [mc_pkg::RAW_W-1:0]                      x,
  input  logic [mc_pkg::N_CH-1:0]                       dc_track,
  input  logic [mc_pkg::N_CH-1:0][mc_pkg::RAW_W-1:0]    ofs,
  output logic signed [mc_pkg::Y_W-1:0]                 y,
  output logic                                          y_valid
);

  localparam int unsigned RAW_W   = mc_pkg::RAW_W;
  localparam int unsigned DC_FRAC = mc_pkg::DC_FRAC;
  localparam int unsigned DC_W    = mc_pkg::DC_W;           // UQ16.16
  localparam int unsigned N_CH    = mc_pkg::N_CH;

  logic [N_CH-1:0][DC_W-1:0] dc_q;

  logic [DC_W-1:0]          dc_sel, dc_new;
  logic [RAW_W-1:0]         dc_rnd;
  logic signed [DC_W:0]     diff;                           // {x,16'b0} - dc, S33
  logic signed [DC_W:0]     step;
  logic signed [DC_W+1:0]   dc_upd;                         // S34, value in [0, 2^32)
  logic signed [RAW_W:0]    y_calc;

  assign dc_sel = dc_q[ch];
  // (dc + 2^15) >> 16; dc <= 65535*2^16, so the increment never carries out
  assign dc_rnd = dc_sel[DC_W-1:DC_FRAC] + {{(RAW_W-1){1'b0}}, dc_sel[DC_FRAC-1]};
  assign y_calc = $signed({1'b0, x}) - $signed({1'b0, dc_rnd});
  assign diff   = $signed({1'b0, x, {DC_FRAC{1'b0}}}) - $signed({1'b0, dc_sel});
  assign step   = diff >>> DC_SHIFT;
  assign dc_upd = $signed({2'b00, dc_sel}) + $signed({step[DC_W], step});
  assign dc_new = dc_track[ch] ? dc_upd[DC_W-1:0] : {ofs[ch], {DC_FRAC{1'b0}}};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      dc_q[mc_pkg::CH_V]  <= {mc_pkg::RST_OFS_V,  {DC_FRAC{1'b0}}};
      dc_q[mc_pkg::CH_IA] <= {mc_pkg::RST_OFS_IA, {DC_FRAC{1'b0}}};
      dc_q[mc_pkg::CH_IB] <= {mc_pkg::RST_OFS_IB, {DC_FRAC{1'b0}}};
      y       <= '0;
      y_valid <= 1'b0;
    end else begin
      y_valid <= en;
      if (en) begin
        y        <= y_calc;
        dc_q[ch] <= dc_new;
      end
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (DC_SHIFT < 8 || DC_SHIFT > 14) $error("dc_remove: DC_SHIFT %0d outside 8..14", DC_SHIFT);  // REQ-06
  end

  a_ch_range: assert property (@(posedge clk) disable iff (!rst_n) en |-> ch < 2'(N_CH))
    else $error("dc_remove: channel %0d", ch);                                       // REQ-06
  a_no_overflow: assert property (@(posedge clk) disable iff (!rst_n)
    en && dc_track[ch] |-> !dc_upd[DC_W+1] && !dc_upd[DC_W])
    else $error("dc_remove: dc out of [0, 2^32)");                                   // REQ-06
`endif

endmodule
