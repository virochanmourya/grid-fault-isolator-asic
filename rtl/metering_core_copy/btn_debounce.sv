// -----------------------------------------------------------------------------
// btn_debounce
// Re-arm button: 2-FF synchroniser, then one pulse when the button has been
// held for DEB_MS consecutive ms ticks (SPEC 11 D15: 15-16 ms after the press
// edge, since the first tick comes 0-1 ms after it). Any release restarts the
// count, so contact bounce and glitches shorter than DEB_MS-1 ms give nothing.
// One pulse per press: the button must be released before it can fire again.
//
// Parameters : DEB_MS   debounce time in ms ticks (default BTN_DEB_MS = 16)
// Ports      : clk, rst_n          in  1
//              btn_n               in  1    asynchronous, active low
//              tick_ms             in  1    from tick_gen
//              rearm               out 1    one-cycle pulse
// Latency    : DEB_MS-1 .. DEB_MS ms after the press edge, + 3 cycles
// Implements : REQ-24
// -----------------------------------------------------------------------------
module btn_debounce #(
  parameter int unsigned DEB_MS = mc_pkg::BTN_DEB_MS
) (
  input  logic clk,
  input  logic rst_n,
  input  logic btn_n,
  input  logic tick_ms,
  output logic rearm
);

  localparam int unsigned CNT_W = $clog2(DEB_MS + 1);
  localparam logic [CNT_W-1:0] CNT_FIRE = CNT_W'(DEB_MS);
  localparam logic [CNT_W-1:0] CNT_ONE  = CNT_W'(1);

  logic             btn_meta_q, btn_s_q;                    // synchronised, 1 = pressed
  logic [CNT_W-1:0] cnt_q;                                  // ms held, stops at DEB_MS

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      btn_meta_q <= 1'b0;
      btn_s_q    <= 1'b0;
    end else begin
      btn_meta_q <= !btn_n;
      btn_s_q    <= btn_meta_q;
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cnt_q <= '0;
      rearm <= 1'b0;
    end else begin
      rearm <= 1'b0;
      if (!btn_s_q) begin
        cnt_q <= '0;
      end else if (tick_ms && cnt_q != CNT_FIRE) begin
        cnt_q <= cnt_q + CNT_ONE;
        rearm <= (cnt_q + CNT_ONE == CNT_FIRE);
      end
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (DEB_MS < 2) $error("btn_debounce: DEB_MS %0d < 2", DEB_MS);                  // REQ-24
  end

  a_one_pulse: assert property (@(posedge clk) disable iff (!rst_n) rearm |=> !rearm)
    else $error("btn_debounce: re-arm longer than one cycle");                        // REQ-24
`endif

endmodule
