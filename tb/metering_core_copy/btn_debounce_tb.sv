// -----------------------------------------------------------------------------
// btn_debounce_tb
// tick_gen (10 MHz) -> btn_debounce. Every pulse must be one cycle long and lie
// 15..16 ms (+ sync) after the last press edge (SPEC 11 D15). Cases: 1 ms
// glitches (none), 20 ms presses at random tick phases (one each), a bouncing
// press (one), a 500 ms hold (one), 14.5 ms presses (none), 16.2 ms presses
// (one each), a bouncing release (none).
// Implements : REQ-24; SPEC 8 item 14
// -----------------------------------------------------------------------------
module btn_debounce_tb;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned CLK_HZ = 10_000_000;
  localparam realtime     T_CLK = 1s / CLK_HZ;

  logic    clk = 1'b0;
  logic    rst_n = 1'b0;
  logic    btn_n = 1'b1;
  logic    tick_us, tick_ms, rearm;
  realtime t_press;                       // last press (falling) edge
  int unsigned n_err = 0, n_pulse = 0, n_exp = 0, n_case = 0;

  always #(T_CLK / 2) clk = ~clk;

  tick_gen #(.CLK_HZ(CLK_HZ)) u_tick (.clk(clk), .rst_n(rst_n), .tick_us(tick_us), .tick_ms(tick_ms));
  btn_debounce dut (.clk(clk), .rst_n(rst_n), .btn_n(btn_n), .tick_ms(tick_ms), .rearm(rearm));

  always @(negedge btn_n) t_press = $realtime;

  always @(posedge clk) begin
    if (rearm) begin
      realtime d;
      d = $realtime - t_press;
      n_pulse++;
      if (d < 15ms || d > 16ms + 4 * T_CLK) begin
        $error("pulse %0d at %t after the press edge", n_pulse, d);
        n_err++;
      end
    end
  end

  logic rearm_d = 1'b0;
  always @(posedge clk) begin
    if (rearm && rearm_d) begin
      $error("pulse longer than one cycle");
      n_err++;
    end
    rearm_d <= rearm;
  end

  // press for 'held' after an optional bounce, then release
  task automatic press(input realtime held, input int unsigned bounces, input int unsigned pulses);
    int unsigned n_before;
    n_before = n_pulse;
    #($urandom_range(999) * 1us);                   // random phase against tick_ms
    repeat (bounces) begin
      btn_n = 1'b0;
      #(300us);
      btn_n = 1'b1;
      #(100us);
    end
    btn_n = 1'b0;
    #(held);
    btn_n = 1'b1;
    #(25ms);
    n_case++;
    n_exp += pulses;
    if (n_pulse - n_before != pulses) begin
      $error("case %0d (held %t, %0d bounces): %0d pulses, expected %0d", n_case, held, bounces,
             n_pulse - n_before, pulses);
      n_err++;
    end
  endtask

  initial begin
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
    #(2ms);
    repeat (10) press(1ms, 0, 0);                   // glitches
    repeat (20) press(20ms, 0, 1);                  // clean presses
    repeat (5)  press(30ms, 6, 1);                  // bouncing press
    press(500ms, 0, 1);                             // long hold: one pulse only
    repeat (10) press(14.5ms, 0, 0);                // too short
    repeat (10) press(16.2ms, 0, 1);                // just long enough
    repeat (5)  press(10ms, 4, 0);                  // bouncing release-like burst
    if (n_err == 0) $display("PASS btn_debounce_tb: %0d cases, %0d pulses (%0d expected), all 15-16 ms after the press",
                             n_case, n_pulse, n_exp);
    else            $display("FAIL btn_debounce_tb: %0d errors", n_err);
    $finish;
  end

endmodule
