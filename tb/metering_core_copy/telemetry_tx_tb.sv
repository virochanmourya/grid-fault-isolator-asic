// -----------------------------------------------------------------------------
// telemetry_tx_tb
// telemetry_tx -> uart_tx -> uart_rx (line monitor), tick_gen, 100 MHz, 1 Mbaud
// (the packet logic does not depend on the bit rate). All snapshot inputs change
// at random every clock; every packet on the line must equal a reference packet
// built here from the inputs at its start cycle (SPEC 5.2, REQ-27: coherent), with
// a valid CRC and TSEQ +1. Directed:
//  - interval: TEL_INT_MS = 7, windows every 2.5 ms: one packet per interval, at
//    the first window end whose frame arrived after it (REQ-26)
//  - TEL_NOW together with a reply: reply first, then telemetry
//  - trip event merged with a pending interval request: one packet, event bit set
//  - 3 replies in one cycle burst: sent in order, back to back
//  - clip flags sticky until a snapshot, also in status_word
// Implements : REQ-26, REQ-27, REQ-28; SPEC 8 item 16
// -----------------------------------------------------------------------------
module telemetry_tx_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned BAUD = 1_000_000;
  localparam int unsigned DIV  = 100;

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        tick_us, tick_ms;
  logic [15:0] tel_int_ms = 16'd0;
  logic        sample_valid = 1'b0, win_valid = 1'b0, trip_evt = 1'b0, tel_now = 1'b0, rep_valid = 1'b0;
  logic [7:0]  rep_addr = '0, rep_status = '0;
  logic [31:0] rep_data = '0;
  logic [N_CH-1:0][RMS_W-1:0] rms_w;
  logic signed [P_W-1:0]      p;
  logic [S_W-1:0]             s;
  logic signed [39:0]         e_int;
  logic [6:0]  fault_active, latch;
  logic [2:0]  first_fault, state;
  logic [3:0]  rc;
  logic        ovr_flag, relay_closed, link_ok, e_sat, smp_valid = 1'b0;
  logic [15:0] demo_k, dropped, crc_err, framing_err;
  logic [31:0] frames_ok;
  logic [2:0]  clip = '0;
  logic        tx_ready, tx_start, tx_busy, tx;
  logic [7:0]  tx_data;
  logic [31:0] status_word;
  logic [7:0]  rx_data;
  logic        rx_valid, rx_ferr;

  int unsigned n_err = 0, n_tel = 0, n_rep = 0, n_evt = 0;
  bit          randomize_inputs = 1'b1;

  always #5 clk = ~clk;

  tick_gen u_tick (.clk(clk), .rst_n(rst_n), .tick_us(tick_us), .tick_ms(tick_ms));
  telemetry_tx dut (
    .clk(clk), .rst_n(rst_n), .tick_ms(tick_ms), .tel_int_ms(tel_int_ms), .sample_valid(sample_valid), .win_valid(win_valid),
    .trip_evt(trip_evt), .tel_now(tel_now), .rep_valid(rep_valid), .rep_addr(rep_addr),
    .rep_status(rep_status), .rep_data(rep_data), .rms_w(rms_w), .p(p), .s(s), .e_int(e_int),
    .fault_active(fault_active), .latch(latch), .first_fault(first_fault), .rc(rc), .ovr_flag(ovr_flag),
    .relay_closed(relay_closed), .demo_k(demo_k), .link_ok(link_ok), .e_sat(e_sat), .state(state),
    .smp_valid(smp_valid), .clip(clip), .frames_ok(frames_ok), .dropped(dropped), .crc_err(crc_err),
    .framing_err(framing_err), .tx_ready(tx_ready), .tx_start(tx_start), .tx_data(tx_data),
    .status_word(status_word));
  uart_tx #(.BAUD(BAUD)) u_tx (.clk(clk), .rst_n(rst_n), .data(tx_data), .start(tx_start), .ready(tx_ready),
                               .busy(tx_busy), .tx(tx));
  uart_rx #(.BAUD(BAUD)) u_mon (.clk(clk), .rst_n(rst_n), .rx(tx), .data(rx_data), .valid(rx_valid),
                                .ferr(rx_ferr));

  // random live values, every clock
  always @(negedge clk) begin
    if (randomize_inputs) begin
      rms_w        = {20'($urandom), 20'($urandom), 20'($urandom)};
      p            = 39'({$urandom, $urandom});
      s            = 38'({$urandom, $urandom});
      e_int        = 40'({$urandom, $urandom});
      fault_active = 7'($urandom); latch = 7'($urandom); first_fault = 3'($urandom);
      rc           = 4'($urandom); ovr_flag = 1'($urandom); relay_closed = 1'($urandom);
      link_ok      = 1'($urandom); e_sat = 1'($urandom); state = 3'($urandom_range(4));
      demo_k       = 16'($urandom_range(3)); frames_ok = $urandom; dropped = 16'($urandom);
      crc_err      = 16'($urandom); framing_err = 16'($urandom);
    end
  end

  // reference packets, built from the inputs in the start cycle
  typedef struct { int unsigned len; logic [7:0] b [TEL_LEN]; } pkt_t;
  pkt_t        exp_pkts [$];
  logic [7:0]  tseq_ref = 8'd0;
  logic [2:0]  clip_ref = '0;

  function automatic void add_crc(ref pkt_t x);
    logic [7:0] c;
    c = CRC8_INIT;
    for (int i = 0; i < x.len - 1; i++) c = crc8(c, x.b[i]);
    x.b[x.len - 1] = c;
  endfunction

  always @(posedge clk) begin
    // pre-edge values on both sides
    if (rst_n && status_word !== {1'b0, fault_active, 1'b0, latch, rc, ovr_flag, first_fault,
                                  1'b0, e_sat, clip_ref, link_ok, demo_k > 16'd1, relay_closed}) begin
      $error("status_word %08h", status_word);
      n_err++;
    end
    if (rst_n && dut.start_tel) begin
      pkt_t x;
      logic [39:0] p40, s40;
      logic [47:0] e48;
      p40 = 40'(p); s40 = 40'(s); e48 = 48'(e_int);
      x.len = TEL_LEN;
      x.b[0] = PKT_SYNC; x.b[1] = PKT_TEL; x.b[2] = tseq_ref;
      for (int ch = 0; ch < N_CH; ch++) begin
        x.b[3 + 3 * ch] = {4'b0000, rms_w[ch][19:16]};
        x.b[4 + 3 * ch] = rms_w[ch][15:8];
        x.b[5 + 3 * ch] = rms_w[ch][7:0];
      end
      for (int k = 0; k < 5; k++) begin
        x.b[12 + k] = p40[8 * (4 - k) +: 8];
        x.b[17 + k] = s40[8 * (4 - k) +: 8];
      end
      for (int k = 0; k < 6; k++) x.b[22 + k] = e48[8 * (5 - k) +: 8];
      x.b[28] = {1'b0, fault_active};
      x.b[29] = {1'b0, latch};
      x.b[30] = {rc, ovr_flag, first_fault};
      x.b[31] = {dut.tel_evt_q, e_sat, clip_ref[2], clip_ref[1], clip_ref[0], link_ok, demo_k > 16'd1, relay_closed};
      x.b[32] = {4'(FRAME_VER), 1'b0, state};
      for (int k = 0; k < 4; k++) x.b[33 + k] = frames_ok[8 * (3 - k) +: 8];
      x.b[37] = dropped[15:8];     x.b[38] = dropped[7:0];
      x.b[39] = crc_err[15:8];     x.b[40] = crc_err[7:0];
      x.b[41] = framing_err[15:8]; x.b[42] = framing_err[7:0];
      add_crc(x);
      exp_pkts.push_back(x);
      tseq_ref++;
      clip_ref = smp_valid ? clip : 3'b000;
      if (dut.tel_evt_q) n_evt++;
    end else if (rst_n && smp_valid) begin
      clip_ref |= clip;
    end
    if (rst_n && dut.start_rep) begin
      pkt_t x;
      x.len = REPLY_LEN;
      x.b[0] = PKT_SYNC; x.b[1] = PKT_REPLY;
      for (int k = 0; k < 6; k++) x.b[2 + k] = dut.rq_q[0][8 * (5 - k) +: 8];
      add_crc(x);
      exp_pkts.push_back(x);
    end
  end

  // bytes on the line, packet by packet
  int unsigned got_n = 0;
  always @(posedge clk) begin
    if (rst_n && rx_valid) begin
      if (exp_pkts.size() == 0) begin
        $error("byte %02h on the line, no packet expected", rx_data);
        n_err++;
      end else begin
        if (rx_data !== exp_pkts[0].b[got_n]) begin
          $error("packet %0d byte %0d: %02h, expected %02h", n_tel + n_rep, got_n, rx_data, exp_pkts[0].b[got_n]);
          n_err++;
        end
        got_n++;
        if (got_n == exp_pkts[0].len) begin
          if (got_n == TEL_LEN) n_tel++; else n_rep++;
          void'(exp_pkts.pop_front());
          got_n = 0;
        end
      end
    end
    if (rst_n && rx_ferr) begin $error("framing error on the line"); n_err++; end
  end

  task automatic pulse(ref logic sig);
    @(negedge clk);
    sig = 1'b1;
    @(negedge clk);
    sig = 1'b0;
  endtask

  // a window-end frame: accepted, then its window committed 600 cycles later
  task automatic window();
    pulse(sample_valid);
    repeat (600) @(negedge clk);
    pulse(win_valid);
  endtask

  task automatic wait_idle();
    do @(negedge clk); while (dut.tx_q != 0 || tx_busy || exp_pkts.size() != 0 || dut.tel_req_q || dut.rq_n_q != 0);
  endtask

  initial begin
    realtime t_due, t_pkt;
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
    // interval: TEL_INT_MS = 7, windows every 2.5 ms
    tel_int_ms = 16'd7;
    fork
      repeat (24) begin #2.5ms; window(); end
      begin
        int unsigned n0;
        n0 = n_tel;
        #60.1ms;
        // ticks at k*1 ms after release: due at 7, 14, ..., 56 ms -> 8 packets
        if (n_tel - n0 < 7 || n_tel - n0 > 8) begin
          $error("interval: %0d packets in 60 ms, expected 8", n_tel - n0);
          n_err++;
        end
      end
    join
    tel_int_ms = 16'd0;
    wait_idle();
    // TEL_NOW and a reply in the same cycle: reply first
    @(negedge clk);
    rep_addr = A_STATUS; rep_status = RS_OK; rep_data = 32'hDEAD_BEEF;
    rep_valid = 1'b1; tel_now = 1'b1;
    @(negedge clk);
    rep_valid = 1'b0; tel_now = 1'b0;
    wait (exp_pkts.size() != 0);
    if (exp_pkts[0].len != REPLY_LEN) begin $error("TEL_NOW before the reply"); n_err++; end
    wait_idle();
    // trip event while an interval packet is pending and the line is busy
    tel_int_ms = 16'd1;
    pulse(tel_now);                              // occupies the line for ~440 us
    #(1.2ms);
    window();                                    // due -> interval request (pending)
    pulse(trip_evt);                             // merges: one packet with the event bit
    tel_int_ms = 16'd0;
    wait_idle();
    if (n_evt != 1) begin $error("event packets %0d, expected 1", n_evt); n_err++; end
    // three replies in a burst
    for (int k = 0; k < 3; k++) begin
      @(negedge clk);
      rep_addr = 8'(k); rep_status = 8'(k); rep_data = $urandom;
      rep_valid = 1'b1;
      @(negedge clk);
      rep_valid = 1'b0;
    end
    wait_idle();
    // clip flags: sticky until the next snapshot
    @(negedge clk);
    clip = 3'b101; smp_valid = 1'b1;
    @(negedge clk);
    smp_valid = 1'b0; clip = 3'b000;
    repeat (10) @(negedge clk);
    pulse(tel_now);
    wait_idle();
    pulse(tel_now);                              // flags cleared by the previous snapshot
    wait_idle();
    if (n_err == 0) $display("PASS telemetry_tx_tb: %0d telemetry packets and %0d replies = reference, coherent snapshots, %0d event packet",
                             n_tel, n_rep, n_evt);
    else            $display("FAIL telemetry_tx_tb: %0d errors", n_err);
    $finish;
  end

endmodule
