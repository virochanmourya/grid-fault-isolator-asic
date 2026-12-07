// -----------------------------------------------------------------------------
// tick_gen
// 1 us and 1 ms strobes from the system clock. Link timeout, telemetry interval,
// command gap and button debounce count these strobes, so only this module
// depends on CLK_HZ for time.
//
// Parameters : CLK_HZ   clock frequency, multiple of 1 MHz (10 M .. 200 M)
// Ports      : clk, rst_n          in  1
//              tick_us             out 1    one-cycle pulse every 1 us
//              tick_ms             out 1    one-cycle pulse every 1 ms, on a tick_us
// Latency    : first tick_us CLK_HZ/1e6 cycles after reset release, first tick_ms
//              1 ms after reset release (SPEC 11 D14)
// Implements : REQ-05, REQ-24, REQ-26 (time base)
// -----------------------------------------------------------------------------
module tick_gen #(
  parameter int unsigned CLK_HZ = mc_pkg::CLK_HZ_DEFAULT
) (
  input  logic clk,
  input  logic rst_n,
  output logic tick_us,
  output logic tick_ms
);

  localparam int unsigned US_DIV = CLK_HZ / 1_000_000;   // cycles per us
  localparam int unsigned MS_DIV = 1000;                 // us per ms
  localparam int unsigned US_W   = $clog2(US_DIV);
  localparam int unsigned MS_W   = $clog2(MS_DIV);

  localparam logic [US_W-1:0] US_LAST = US_W'(US_DIV - 1);
  localparam logic [MS_W-1:0] MS_LAST = MS_W'(MS_DIV - 1);
  localparam logic [US_W-1:0] US_ONE  = US_W'(1);
  localparam logic [MS_W-1:0] MS_ONE  = MS_W'(1);

  logic [US_W-1:0] us_cnt_q;
  logic [MS_W-1:0] ms_cnt_q;
  logic            us_end;

  assign us_end = (us_cnt_q == US_LAST);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      us_cnt_q <= '0;
      ms_cnt_q <= '0;
      tick_us  <= 1'b0;
      tick_ms  <= 1'b0;
    end else begin
      tick_us <= us_end;
      tick_ms <= us_end && (ms_cnt_q == MS_LAST);
      if (us_end) begin
        us_cnt_q <= '0;
        ms_cnt_q <= (ms_cnt_q == MS_LAST) ? '0 : ms_cnt_q + MS_ONE;
      end else begin
        us_cnt_q <= us_cnt_q + US_ONE;
      end
    end
  end

`ifndef SYNTHESIS
  // The divider is exact only for a whole number of cycles per us.
  initial begin
    if (CLK_HZ % 1_000_000 != 0 || CLK_HZ < 10_000_000 || CLK_HZ > 200_000_000)
      $error("tick_gen: CLK_HZ %0d not a multiple of 1 MHz in 10-200 MHz", CLK_HZ);  // REQ-05
  end
`endif

endmodule
