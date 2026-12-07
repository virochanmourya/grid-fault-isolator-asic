// -----------------------------------------------------------------------------
// uart_tx_tb
// Loopback uart_tx -> uart_rx at 115200 baud (ESP32) and 1 Mbaud, 100 MHz.
// 10^4 random bytes each: half streamed (start held, a new byte the cycle
// 'ready' rises), half with random idle gaps. Checks every byte, no ferr, the
// load-to-load period = 10*DIV cycles exactly when streaming, tx in every
// cycle of every character, and tx high in reset and idle.
// Implements : REQ-26, REQ-28; SPEC 8 item 5
// -----------------------------------------------------------------------------
module uart_tx_tb;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned N_CFG = 2;
  localparam int unsigned CLK_HZ = 100_000_000;
  localparam int unsigned CFG_BAUD [N_CFG] = '{115_200, 1_000_000};
  localparam int unsigned N_BYTES = 10_000;
  localparam realtime     T_CLK = 10ns;

  int unsigned n_err;
  int unsigned n_rx [N_CFG];
  int unsigned n_per [N_CFG];
  bit          done [N_CFG];

  initial n_err = 0;

  for (genvar g = 0; g < N_CFG; g++) begin : g_cfg
    localparam int unsigned DIV = (CLK_HZ + CFG_BAUD[g] / 2) / CFG_BAUD[g];

    logic       clk = 1'b0;
    logic       rst_n = 1'b0;
    logic [7:0] tx_data;
    logic       start = 1'b0;
    logic       ready, busy, tx;
    logic [7:0] rx_data;
    logic       rx_valid, rx_ferr;
    logic [7:0] exp_q[$];
    bit         streaming = 1'b0;
    longint     cyc = 0;

    always #(T_CLK / 2) clk = ~clk;

    uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(CFG_BAUD[g])) dut (
      .clk(clk), .rst_n(rst_n), .data(tx_data), .start(start), .ready(ready), .busy(busy), .tx(tx));
    uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(CFG_BAUD[g])) mon (
      .clk(clk), .rst_n(rst_n), .rx(tx), .data(rx_data), .valid(rx_valid), .ferr(rx_ferr));

    logic [9:0] frame_bits;                  // {stop, data, start} of the last load
    longint     t_load = -1;
    int unsigned rst_cyc = 0;

    always @(posedge clk) begin
      cyc++;
      if (!rst_n) rst_cyc++;
      if (!rst_n && rst_cyc > 1 && tx !== 1'b1) begin   // after the first reset edge
        $error("cfg %0d: tx not high in reset", g);
        n_err++;
      end
      if (rst_n && rx_valid) begin
        logic [7:0] e;
        e = exp_q.pop_front();
        if (rx_data !== e) begin
          $error("cfg %0d: byte %02h, expected %02h", g, rx_data, e);
          n_err++;
        end
        n_rx[g]++;
      end
      if (rst_n && rx_ferr) begin
        $error("cfg %0d: framing error", g);
        n_err++;
      end
      // waveform: m cycles after a load, tx carries bit (m-1)/DIV of the frame
      if (rst_n && t_load >= 0) begin
        longint m;
        m = cyc - t_load;
        if (m >= 1 && m <= 10 * DIV && tx !== frame_bits[(m - 1) / DIV]) begin
          $error("cfg %0d: tx=%b at cycle %0d of a character, expected %b", g, tx, m,
                 frame_bits[(m - 1) / DIV]);
          n_err++;
        end
        if (m > 10 * DIV && tx !== 1'b1) begin
          $error("cfg %0d: tx low after the stop bit", g);
          n_err++;
        end
      end
      // load at this edge (pre-edge start/ready): streamed loads 10*DIV apart
      if (rst_n && start && ready) begin
        if (streaming && t_load >= 0) begin
          n_per[g]++;
          if (cyc - t_load != 10 * DIV) begin
            $error("cfg %0d: loads %0d cycles apart while streaming, expected %0d", g,
                   cyc - t_load, 10 * DIV);
            n_err++;
          end
        end
        t_load     = cyc;
        frame_bits = {1'b1, tx_data, 1'b0};
      end
    end

    initial begin
      n_rx[g]  = 0;
      n_per[g] = 0;
      done[g]  = 1'b0;
      repeat (20) @(posedge clk);
      rst_n <= 1'b1;
      repeat (3 * DIV) @(posedge clk);
      // Stimulus changes on the falling edge, where 'ready' is stable for the
      // next rising edge; start is high only in cycles with ready (protocol).
      // Streamed half: a new byte in every cycle that ready is high.
      streaming = 1'b1;
      for (int k = 0; k < N_BYTES / 2; k++) begin
        @(negedge clk);
        while (!ready) @(negedge clk);
        tx_data = 8'($urandom);
        start   = 1'b1;
        exp_q.push_back(tx_data);
        @(negedge clk);
        start   = 1'b0;
      end
      while (busy) @(negedge clk);
      streaming = 1'b0;
      // gapped half: random idle 0..25 bits between characters
      for (int k = 0; k < N_BYTES / 2; k++) begin
        repeat ($urandom_range(25 * DIV)) @(negedge clk);
        while (!ready) @(negedge clk);
        tx_data = 8'($urandom);
        start   = 1'b1;
        exp_q.push_back(tx_data);
        @(negedge clk);
        start   = 1'b0;
      end
      repeat (12 * DIV) @(posedge clk);
      if (exp_q.size() != 0 || tx !== 1'b1 || busy) begin
        $error("cfg %0d: %0d bytes lost, tx=%b busy=%b at the end", g, exp_q.size(), tx, busy);
        n_err++;
      end
      done[g] = 1'b1;
    end
  end

  initial begin
    wait (done[0] && done[1]);
    for (int g = 0; g < N_CFG; g++)
      $display("cfg %0d: %0d baud: %0d bytes looped back, %0d streamed periods checked", g,
               CFG_BAUD[g], n_rx[g], n_per[g]);
    if (n_err == 0) $display("PASS uart_tx_tb: %0d bytes, 0 mismatches, period exact", n_rx[0] + n_rx[1]);
    else            $display("FAIL uart_tx_tb: %0d errors", n_err);
    $finish;
  end

endmodule
