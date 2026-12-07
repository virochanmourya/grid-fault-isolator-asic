// -----------------------------------------------------------------------------
// uart_rx_tb
// Three receivers: 1 Mbaud at 100 MHz and 50 MHz (Teensy) and 115200 at
// 100 MHz (ESP32). Random bytes with random idle gaps (often none) at -2 %, 0
// and +2 % baud error must all arrive, in order, with no ferr. Then: low stop
// bits give ferr and no byte; a 0.3-bit glitch gives nothing; a 20-bit break
// gives one ferr; the receiver resynchronises after each.
// Implements : REQ-01; SPEC 8 item 4
// -----------------------------------------------------------------------------
module uart_rx_tb;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned N_CFG = 3;
  localparam int unsigned CFG_CLK  [N_CFG] = '{100_000_000, 50_000_000, 100_000_000};
  localparam int unsigned CFG_BAUD [N_CFG] = '{1_000_000, 1_000_000, 115_200};
  localparam int unsigned CFG_N    [N_CFG] = '{10_000, 10_000, 1_000};   // bytes per error
  localparam real         ERRS [3] = '{-0.02, 0.0, 0.02};

  int unsigned n_err;
  int unsigned n_bytes [N_CFG];
  int unsigned n_ferr  [N_CFG];
  bit          done    [N_CFG];

  initial n_err = 0;

  for (genvar g = 0; g < N_CFG; g++) begin : g_cfg
    localparam realtime T_CLK = 1s / CFG_CLK[g];
    localparam realtime T_BIT = 1s / CFG_BAUD[g];

    logic       clk = 1'b0;
    logic       rst_n = 1'b0;
    logic       rx = 1'b1;
    logic [7:0] data;
    logic       valid, ferr;
    logic [7:0] exp_q[$];
    int unsigned exp_ferr = 0;

    always #(T_CLK / 2) clk = ~clk;

    uart_rx #(.CLK_HZ(CFG_CLK[g]), .BAUD(CFG_BAUD[g])) dut (
      .clk(clk), .rst_n(rst_n), .rx(rx), .data(data), .valid(valid), .ferr(ferr));

    always @(posedge clk) begin
      if (rst_n && valid) begin
        if (exp_q.size() == 0) begin
          $error("cfg %0d: unexpected byte %02h", g, data);
          n_err++;
        end else begin
          logic [7:0] e;
          e = exp_q.pop_front();
          if (data !== e) begin
            $error("cfg %0d: byte %02h, expected %02h", g, data, e);
            n_err++;
          end
        end
        n_bytes[g]++;
      end
      if (rst_n && ferr) n_ferr[g]++;
    end

    // One 8N1 character; stop_low drives the stop bit low (framing error)
    task automatic send(input logic [7:0] b, input real err, input bit stop_low);
      realtime tb;
      tb = T_BIT * (1.0 + err);
      rx = 1'b0;
      #(tb);
      for (int i = 0; i < 8; i++) begin
        rx = b[i];
        #(tb);
      end
      rx = !stop_low;
      #(tb);
      rx = 1'b1;
    endtask

    task automatic wait_empty();
      #(12 * T_BIT);
      if (exp_q.size() != 0) begin
        $error("cfg %0d: %0d bytes lost", g, exp_q.size());
        n_err++;
        exp_q.delete();
      end
    endtask

    initial begin
      logic [7:0] b;
      n_bytes[g] = 0;
      n_ferr[g]  = 0;
      done[g]    = 1'b0;
      #(10 * T_CLK + 0.3 * T_CLK * g);
      @(posedge clk) rst_n <= 1'b1;
      #(3 * T_BIT);
      // random traffic at -2 %, 0, +2 %; idle 0..3 bits (0 for 40 %)
      foreach (ERRS[e]) begin
        for (int k = 0; k < CFG_N[g]; k++) begin
          b = 8'($urandom);
          exp_q.push_back(b);
          send(b, ERRS[e], 1'b0);
          if ($urandom_range(9) >= 4) #(T_BIT * $urandom_range(300) / 100.0);
        end
        wait_empty();
      end
      // low stop bits: ferr, no byte, next byte fine
      for (int k = 0; k < 20; k++) begin
        send(8'($urandom), ERRS[k % 3], 1'b1);
        exp_ferr++;
        #(T_BIT);
        b = 8'($urandom);
        exp_q.push_back(b);
        send(b, ERRS[k % 3], 1'b0);
      end
      wait_empty();
      // glitch of 0.3 bit: nothing
      rx = 1'b0;
      #(0.3 * T_BIT);
      rx = 1'b1;
      #(12 * T_BIT);
      // break of 20 bits: one ferr, then recovery
      rx = 1'b0;
      #(20 * T_BIT);
      rx = 1'b1;
      exp_ferr++;
      #(2 * T_BIT);
      b = 8'h5A;
      exp_q.push_back(b);
      send(b, 0.0, 1'b0);
      wait_empty();
      if (n_ferr[g] != exp_ferr) begin
        $error("cfg %0d: %0d ferr, expected %0d", g, n_ferr[g], exp_ferr);
        n_err++;
      end
      done[g] = 1'b1;
    end
  end

  initial begin
    wait (done[0] && done[1] && done[2]);
    for (int g = 0; g < N_CFG; g++)
      $display("cfg %0d: %0d MHz, %0d baud: %0d bytes, %0d ferr", g, CFG_CLK[g] / 1_000_000,
               CFG_BAUD[g], n_bytes[g], n_ferr[g]);
    if (n_err == 0) $display("PASS uart_rx_tb: %0d bytes, %0d framing errors, 0 mismatches",
                             n_bytes[0] + n_bytes[1] + n_bytes[2], n_ferr[0] + n_ferr[1] + n_ferr[2]);
    else            $display("FAIL uart_rx_tb: %0d errors", n_err);
    $finish;
  end

endmodule
