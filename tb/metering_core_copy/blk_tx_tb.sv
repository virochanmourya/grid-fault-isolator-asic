// -----------------------------------------------------------------------------
// blk_tx_tb
// blk_tx between a telemetry_tx-like byte source and uart_tx (115200 at 10 MHz);
// the line is decoded by uart_rx. The decoded stream is split by the ESP32 rule
// of SPEC 5.2 (after every byte: last 6 bytes = 0x5A, 0x13/0x14, NODE_ID, 2
// bytes, good CRC-8 -> short packet, removed); what is left must equal the
// source bytes exactly.
// C1 no request: tel_ready = tx_ready, tx_start = tel_start, tx_data = tel_data
//    every cycle; line = source.
// C2 BLK while a 44-byte packet is on the line: inserted after the byte in
//    progress (wait <= 10*DIV + 2 cycles), fields, CRC, BSEQ.
// C3 BLK on an idle line: first byte to uart_tx 2 cycles after the request.
// C4 BLK and REC in the same clock: BLK first, then REC, then the source.
// C5 two BLK requests while one waits: one packet, newest FLAGS; BSEQ +1 per packet.
// Implements : REQ-32, REQ-33, REQ-40
// -----------------------------------------------------------------------------
module blk_tx_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned CLK_HZ = 10_000_000;
  localparam int unsigned BAUD   = 115_200;
  localparam int unsigned DIV    = (CLK_HZ + BAUD / 2) / BAUD;
  localparam logic [7:0]  NODE   = 8'hB7;

  logic clk = 1'b0, rst_n = 1'b0;
  always #50 clk = ~clk;

  logic       blk_req = 0, rec_req = 0;
  logic [7:0] blk_flags = 0, rec_byte = 0, rec_ffrc = 0;
  logic       tel_start, tel_ready, tx_ready, tx_start, tx_busy, tx, blk_sent;
  logic [7:0] tel_data, tx_data, rx_data;
  logic       rx_valid, rx_ferr;

  // telemetry_tx-like source: sends src[] when tel_ready, as telemetry_tx's byte_go. Its
  // state is copied from the queue on the falling edge (xsim does not re-evaluate a
  // continuous assignment when a queue element changes).
  byte unsigned src [$], all_src [$];
  int unsigned  src_idx = 0;
  bit           src_on = 0;
  logic         src_act = 1'b0;
  logic [7:0]   src_cur = 8'h00;
  assign tel_start = src_act && tel_ready;
  assign tel_data  = src_cur;
  always @(posedge clk) if (tel_start) src_idx <= src_idx + 1;
  always @(negedge clk) begin
    src_act <= src_on && (src_idx < src.size());
    src_cur <= (src_idx < src.size()) ? src[src_idx] : 8'h00;
  end

  blk_tx dut (.clk, .rst_n, .blk_req, .blk_flags, .rec_req, .rec_byte, .rec_ffrc, .node_id(NODE),
              .tel_start, .tel_data, .tel_ready, .tx_ready, .tx_start, .tx_data, .blk_sent);
  uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_tx (.clk, .rst_n, .data(tx_data), .start(tx_start), .ready(tx_ready),
                                                .busy(tx_busy), .tx);
  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_rx (.clk, .rst_n, .rx(tx), .data(rx_data), .valid(rx_valid), .ferr(rx_ferr));

  // ---- line decoder with the ESP32 short-packet rule ----
  byte unsigned line [$], rest [$];
  byte unsigned spk [$][6];
  longint cyc = 0;
  longint blk_go [$];                                      // cycles of tx_start of a short packet byte 0
  int unsigned n_err = 0, n_chk = 0;
  longint t_req;

  function automatic bit is_short(input byte unsigned b [$]);
    logic [7:0] c;
    int n = b.size();
    if (n < 6) return 0;
    if (b[n-6] != PKT_SYNC || !(b[n-5] inside {PKT_BLK, PKT_REC}) || b[n-4] != NODE) return 0;
    c = CRC8_INIT;
    for (int i = n - 6; i < n - 1; i++) c = crc8(c, b[i]);
    return c == b[n-1];
  endfunction

  always @(posedge clk) begin
    cyc++;
    if (rx_valid) begin
      byte unsigned p [6];
      line.push_back(rx_data);
      rest.push_back(rx_data);
      if (is_short(rest)) begin
        for (int i = 0; i < 6; i++) p[i] = rest[rest.size() - 6 + i];
        spk.push_back(p);
        repeat (6) void'(rest.pop_back());
      end
    end
    if (rx_ferr) begin n_err++; $error("framing error on the line"); end
    if (dut.start_pkt) blk_go.push_back(cyc + 1);           // byte 0 handed to uart_tx next cycle
  end

  // C1: pass-through every cycle while no short packet is pending or active
  always @(posedge clk) if (rst_n && !dut.act_q && !dut.blk_pend_q && !dut.rec_pend_q) begin
    if (tel_ready !== tx_ready || tx_start !== tel_start || (tel_start && tx_data !== tel_data)) begin
      n_err++; $error("pass-through differs (tel_ready %b tx_ready %b)", tel_ready, tx_ready);
    end
  end

  task automatic chk(input bit ok, input string msg);
    n_chk++;
    if (!ok) begin n_err++; $error("%s", msg); end
  endtask

  task automatic clocks(input int n);
    repeat (n) @(negedge clk);
  endtask

  task automatic load(input int n);
    src.delete(); src_idx = 0;
    src.push_back(PKT_SYNC); src.push_back(PKT_TEL);
    for (int i = 2; i < n; i++) src.push_back(byte'($urandom));
    foreach (src[i]) all_src.push_back(src[i]);
    clocks(1);
  endtask

  // poll: xsim does not wake a wait() on an expression with a queue method
  task automatic drain();
    while (!(src_idx == src.size() && !dut.act_q && !dut.blk_pend_q && !dut.rec_pend_q)) clocks(1);
    clocks(12 * DIV);
  endtask

  task automatic until_idx(input int unsigned n);
    while (src_idx != n) clocks(1);
  endtask

  task automatic until_go(input int unsigned n);
    while (blk_go.size() != n) clocks(1);
  endtask

  task automatic chk_stream(input string name);
    chk(rest.size() == all_src.size(), $sformatf("%s: %0d bytes left after stripping, source %0d", name, rest.size(),
        all_src.size()));
    for (int i = 0; i < rest.size() && i < all_src.size(); i++)
      if (rest[i] != all_src[i]) begin chk(0, $sformatf("%s: byte %0d %h, source %h", name, i, rest[i], all_src[i])); break; end
  endtask

  task automatic chk_spk(input int k, input byte unsigned typ, input byte unsigned b3, input byte unsigned b4, input string name);
    chk(spk.size() > k, $sformatf("%s: short packet %0d missing", name, k));
    if (spk.size() > k)
      chk(spk[k][1] == typ && spk[k][3] == b3 && spk[k][4] == b4,
          $sformatf("%s: packet %0d = %h %h %h %h %h %h", name, k, spk[k][0], spk[k][1], spk[k][2], spk[k][3], spk[k][4], spk[k][5]));
  endtask

  task automatic reset_all();
    @(negedge clk); rst_n = 0; src_on = 0; clocks(5); rst_n = 1;
    line.delete(); rest.delete(); spk.delete(); blk_go.delete(); all_src.delete(); src.delete(); src_idx = 0;
    clocks(5);
  endtask

  initial begin
    // C1
    reset_all();
    load(44); src_on = 1; drain();
    load(9); drain();
    chk_stream("C1");
    chk(line.size() == 9 + 44 && spk.size() == 0, "C1: line not equal to the source");

    // C2: BLK while byte 10 of a telemetry packet is on the line
    reset_all();
    load(44); src_on = 1;
    until_idx(10); clocks(3);
    blk_flags = 8'h09; blk_req = 1; clocks(1); blk_req = 0;
    t_req = cyc;
    until_go(1);
    chk(blk_go[0] - t_req <= 10 * DIV + 2, $sformatf("C2: BLK waited %0d cycles (> one byte)", blk_go[0] - t_req));
    $display("C2: BLK latency request -> uart_tx %0d cycles (%0.1f us at 10 MHz)", blk_go[0] - t_req,
             (blk_go[0] - t_req) / 10.0);
    drain();
    chk_stream("C2");
    chk_spk(0, PKT_BLK, 8'd0, 8'h09, "C2");
    chk(line.size() == 50 && line[10] == PKT_SYNC && line[11] == PKT_BLK, "C2: BLK not after byte 10");

    // C3: idle line, request -> byte 0 handed over 2 cycles later
    reset_all();
    @(negedge clk); blk_flags = 8'h05; blk_req = 1;
    t_req = cyc + 1;                                        // clock in which blk_req is high
    clocks(1); blk_req = 0;
    until_go(1);
    chk(blk_go[0] - t_req == 2, $sformatf("C3: idle BLK after %0d cycles, expected 2", blk_go[0] - t_req));
    drain();
    chk_spk(0, PKT_BLK, 8'd0, 8'h05, "C3");

    // C4: BLK and REC together while a reply-size packet streams: BLK, REC, then the rest
    reset_all();
    load(9); src_on = 1;
    until_idx(3); clocks(2);
    blk_flags = 8'h03; rec_byte = 8'h1B; rec_ffrc = 8'h31; blk_req = 1; rec_req = 1; clocks(1);
    blk_req = 0; rec_req = 0;
    drain();
    chk_stream("C4");
    chk_spk(0, PKT_BLK, 8'd0, 8'h03, "C4");
    chk_spk(1, PKT_REC, 8'h1B, 8'h31, "C4");
    chk(line.size() == 21 && line[3] == PKT_SYNC && line[9] == PKT_SYNC && line[10] == PKT_REC, "C4: order");

    // C5: two requests while waiting merge; BSEQ counts packets (0, 1)
    reset_all();
    load(44); src_on = 1;
    until_idx(5); clocks(2);
    blk_flags = 8'h01; blk_req = 1; clocks(1); blk_req = 0; clocks(3);
    blk_flags = 8'h09; blk_req = 1; clocks(1); blk_req = 0;
    until_idx(20); clocks(2);
    blk_flags = 8'h0B; blk_req = 1; clocks(1); blk_req = 0;
    drain();
    chk_stream("C5");
    chk(spk.size() == 2, $sformatf("C5: %0d short packets, expected 2", spk.size()));
    chk_spk(0, PKT_BLK, 8'd0, 8'h09, "C5");
    chk_spk(1, PKT_BLK, 8'd1, 8'h0B, "C5");

    $display("%s blk_tx_tb: %0d checks, %0d errors (C1-C5)", (n_err == 0) ? "PASS" : "FAIL", n_chk, n_err);
    $finish;
  end

  initial begin
    #500ms;
    $error("blk_tx_tb: timeout");
    $finish;
  end

endmodule
