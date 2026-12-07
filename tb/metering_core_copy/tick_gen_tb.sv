// -----------------------------------------------------------------------------
// tick_gen_tb
// Four tick_gen instances at 10, 50, 100 and 200 MHz. Over 10 ms after reset
// release every tick_us must be sampled exactly k us and every tick_ms exactly
// k ms after the release edge, each for one cycle, with no tick in reset.
// Implements : REQ-05, REQ-26 (time base); SPEC 8 item 3
// -----------------------------------------------------------------------------
module tick_gen_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_DUT = 4;
  localparam int unsigned HZ [N_DUT] = '{10_000_000, 50_000_000, 100_000_000, 200_000_000};
  localparam realtime     T_RUN = 10ms + 2us;

  int unsigned n_err;
  int unsigned n_us [N_DUT];
  int unsigned n_ms [N_DUT];
  logic        rst_req;

  initial begin
    n_err   = 0;
    rst_req = 1'b0;
    #1.37us rst_req = 1'b1;        // release away from any clock edge
  end

  for (genvar g = 0; g < N_DUT; g++) begin : g_dut
    localparam realtime T_CLK = 1s / HZ[g];
    logic    clk = 1'b0;
    logic    rst_n = 1'b0;
    logic    tick_us, tick_ms;
    realtime t_rel;
    bit      released = 1'b0;

    always #(T_CLK / 2) clk = ~clk;

    tick_gen #(.CLK_HZ(HZ[g])) dut (.clk(clk), .rst_n(rst_n), .tick_us(tick_us), .tick_ms(tick_ms));

    initial begin
      n_us[g] = 0;
      n_ms[g] = 0;
    end

    always @(posedge clk) begin
      if (rst_n && !released) begin    // first edge with rst_n high = reset release
        released = 1'b1;
        t_rel    = $realtime;
      end
      if (!released && (tick_us || tick_ms)) begin
        $error("%0d Hz: tick during reset", HZ[g]);
        n_err++;
      end
      if (released && $realtime > t_rel && $realtime <= t_rel + 10ms) begin
        if (tick_ms && !tick_us) begin
          $error("%0d Hz: tick_ms without tick_us", HZ[g]);
          n_err++;
        end
        if (tick_us) begin
          n_us[g]++;
          if ($realtime - t_rel != n_us[g] * 1us) begin
            $error("%0d Hz: tick_us #%0d at %t after release", HZ[g], n_us[g], $realtime - t_rel);
            n_err++;
          end
        end
        if (tick_ms) begin
          n_ms[g]++;
          if ($realtime - t_rel != n_ms[g] * 1ms) begin
            $error("%0d Hz: tick_ms #%0d at %t after release", HZ[g], n_ms[g], $realtime - t_rel);
            n_err++;
          end
        end
      end
      rst_n <= rst_req;
    end
  end

  initial begin
    #(T_RUN);
    for (int g = 0; g < N_DUT; g++) begin
      if (n_us[g] != 10_000 || n_ms[g] != 10) begin
        $error("%0d Hz: %0d tick_us, %0d tick_ms in 10 ms", HZ[g], n_us[g], n_ms[g]);
        n_err++;
      end
    end
    if (n_err == 0) $display("PASS tick_gen_tb: 4 clocks x 10 ms, 10000 tick_us and 10 tick_ms each, exact");
    else            $display("FAIL tick_gen_tb: %0d errors", n_err);
    $finish;
  end

endmodule
