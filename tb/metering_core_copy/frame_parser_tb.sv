// -----------------------------------------------------------------------------
// frame_parser_tb
// tick_gen -> uart_rx -> frame_parser, driven at bit level from the model's
// Teensy streams: T13 (bit flips, 0xA5 in data, truncated frame, low stop bit)
// at 100 MHz, T12 (drops of 1, 5 and 200 frames, link loss) at 10 MHz, and the
// T20 drops build CYC_LOG2 6 at 10 MHz with DROP_RESYNC_MAX 32 and 255 (SEQ jumps
// of 30, 250, 220 with the link up: resync or counted, D30).
// Compared with <test>_exp.txt: every accepted frame (raw V/IA/IB, drop_n) in
// order, sample_valid within 1 us of the model's byte-8 strobe, every link_ok
// change (value, time within the tick tolerance), final counters (Q line).
// Implements : REQ-01..REQ-05; SPEC 8 item 6
// -----------------------------------------------------------------------------
module frame_parser_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_RUN = 4;
  localparam string       TESTS  [N_RUN] = '{"T13", "T12", "top_T20_cyc6_T12", "top_T20_cyc6r_T12"};
  localparam int unsigned RUN_HZ [N_RUN] = '{100_000_000, 10_000_000, 10_000_000, 10_000_000};
  localparam int unsigned RUN_RS [N_RUN] = '{DROP_RESYNC_MAX_DEFAULT, DROP_RESYNC_MAX_DEFAULT,
                                             DROP_RESYNC_MAX_DEFAULT, 255};

  int unsigned n_err;
  bit          done [N_RUN];
  string       vec_dir;

  initial begin
    n_err = 0;
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
  end

  for (genvar g = 0; g < N_RUN; g++) begin : g_run
    localparam realtime T_CLK = 1s / RUN_HZ[g];

    logic        clk = 1'b0;
    logic        rst_n = 1'b0;
    logic        rx = 1'b1;
    logic        tick_us, tick_ms;
    logic [7:0]  rx_data;
    logic        rx_valid, rx_ferr;
    logic        sample_valid, link_ok;
    logic [N_CH-1:0][RAW_W-1:0] raw;
    logic [7:0]  drop_n;
    logic [31:0] frames_ok;
    logic [15:0] dropped, crc_err, framing_err, resync;

    // expected events
    typedef struct { int unsigned x [3]; int unsigned drop; } smp_t;
    typedef struct { longint t; int unsigned ok; } lnk_t;
    smp_t        exp_s [$];
    lnk_t        exp_l [$];
    longint      q_cnt [5], q_cmd;
    int unsigned n_g_crc = 0, n_g_fe = 0;
    realtime     t_rel, t_strobe = 0;
    longint      t_end_ns;
    int unsigned bit_ns;
    int unsigned n_smp = 0, n_lnk = 0;
    bit          active = 1'b0;

    always #(T_CLK / 2) clk = ~clk;

    tick_gen #(.CLK_HZ(RUN_HZ[g])) u_tick (.clk(clk), .rst_n(rst_n), .tick_us(tick_us), .tick_ms(tick_ms));
    uart_rx #(.CLK_HZ(RUN_HZ[g])) u_rx (.clk(clk), .rst_n(rst_n), .rx(rx), .data(rx_data),
                                         .valid(rx_valid), .ferr(rx_ferr));
    frame_parser #(.CLK_HZ(RUN_HZ[g]), .DROP_RESYNC_MAX(RUN_RS[g])) dut (
      .clk(clk), .rst_n(rst_n), .rx_data(rx_data), .rx_valid(rx_valid), .rx_ferr(rx_ferr),
      .tick_us(tick_us), .link_to_us(RST_LINK_TO_US), .cnt_rst(1'b0),
      .sample_valid(sample_valid), .raw(raw), .drop_n(drop_n), .link_ok(link_ok),
      .frames_ok(frames_ok), .dropped(dropped), .crc_err(crc_err), .framing_err(framing_err),
      .resync(resync));

    task automatic load_exp();
      int fd, r;
      string tag, rest, kind;
      longint n, t, v [14];
      fd = $fopen({vec_dir, "/", TESTS[g], "_exp.txt"}, "r");
      if (fd == 0) $fatal(1, "cannot open %s_exp.txt", TESTS[g]);
      while ($fscanf(fd, "%s", tag) == 1) begin
        if (tag == "S") begin
          smp_t s;
          for (int i = 0; i < 14; i++) r = $fscanf(fd, "%d", v[i]);
          s.x[0] = v[11];
          s.x[1] = v[12];
          s.x[2] = v[13];
          s.drop = v[8];
          exp_s.push_back(s);
        end else if (tag == "L") begin
          lnk_t l;
          r = $fscanf(fd, "%d %d %d", n, l.t, l.ok);
          exp_l.push_back(l);
        end else if (tag == "G") begin
          r = $fscanf(fd, "%d %d %s", n, t, kind);
          if (kind == "crc") n_g_crc++;
          else if (kind == "stop" || kind == "abort") n_g_fe++;
        end else if (tag == "Q") begin   // frames_ok dropped crc_err framing_err cmd_err resync
          r = $fscanf(fd, "%d %d %d %d %d %d %d %d", n, t, q_cnt[0], q_cnt[1], q_cnt[2], q_cnt[3], q_cmd,
                      q_cnt[4]);
        end else begin
          r = $fgets(rest, fd);
        end
      end
      $fclose(fd);
    endtask

    task automatic load_cfg();
      int fd, r;
      string key;
      longint val;
      fd = $fopen({vec_dir, "/", TESTS[g], "_cfg.txt"}, "r");
      if (fd == 0) $fatal(1, "cannot open %s_cfg.txt", TESTS[g]);
      while ($fscanf(fd, "%s %d", key, val) == 2) begin
        if (key == "T_END_NS") t_end_ns = val;
        if (key == "TEENSY_BIT_NS") bit_ns = val;
      end
      $fclose(fd);
    endtask

    // accepted frames, in order
    always @(posedge sample_valid) begin
      realtime t;
      t = $realtime;
      @(negedge clk);
      if (active) begin
        if (exp_s.size() == 0) begin
          $error("%s: frame accepted, model has none", TESTS[g]);
          n_err++;
        end else begin
          smp_t s;
          s = exp_s.pop_front();
          if (raw[0] != s.x[0] || raw[1] != s.x[1] || raw[2] != s.x[2] || drop_n != s.drop) begin
            $error("%s: sample %0d raw %0d %0d %0d drop %0d, model %0d %0d %0d drop %0d", TESTS[g],
                   n_smp, raw[0], raw[1], raw[2], drop_n, s.x[0], s.x[1], s.x[2], s.drop);
            n_err++;
          end
          if (t - t_strobe < 0 || t - t_strobe > 1us) begin
            $error("%s: sample %0d at %t, %t after the model strobe", TESTS[g], n_smp, t, t - t_strobe);
            n_err++;
          end
        end
        n_smp++;
      end
    end

    // link changes: up <= 1 us after the strobe; down within the 1 us tick (+ sync)
    always @(link_ok) begin
      if (active && rst_n && ($realtime - t_rel) <= t_end_ns * 1ns) begin
        if (exp_l.size() == 0) begin
          $error("%s: link_ok -> %b, model has no change", TESTS[g], link_ok);
          n_err++;
        end else begin
          lnk_t l;
          realtime d;
          l = exp_l.pop_front();
          d = ($realtime - t_rel) - l.t * 1ns;
          if (link_ok !== 1'(l.ok) || d < -1.5us || d > 1us) begin
            $error("%s: link_ok -> %b at %t (model %0d at %0d ns, diff %t)", TESTS[g], link_ok,
                   $realtime - t_rel, l.ok, l.t, d);
            n_err++;
          end
        end
        n_lnk++;
      end
    end

    initial begin
      int fd, r;
      logic [127:0] w;
      longint gap;
      int unsigned nb;
      done[g] = 1'b0;
      load_cfg();
      load_exp();
      repeat (5) @(posedge clk);
      rst_n <= 1'b1;
      @(posedge clk);
      t_rel  = $realtime - T_CLK;               // first edge with rst_n high
      active = 1'b1;
      fd = $fopen({vec_dir, "/", TESTS[g], "_in.hex"}, "r");
      if (fd == 0) $fatal(1, "cannot open %s_in.hex", TESTS[g]);
      #(t_rel - $realtime);                     // time 0 of the stream = reset release
      while ($fscanf(fd, "%h", w) == 1) begin
        gap = w[127:80];
        nb  = w[79:76];
        #(gap * 1ns);
        for (int j = 0; j < nb; j++) begin
          logic [7:0] b;
          b  = w[71 - 8 * j -: 8];
          rx = 1'b0;
          #(bit_ns * 1ns);
          for (int i = 0; i < 8; i++) begin
            rx = b[i];
            #(bit_ns * 1ns);
          end
          rx = !(w[72] && j == nb - 1);         // flag bit 0: low stop bit on the last byte
          if (j == nb - 1) t_strobe = $realtime + bit_ns * 0.5ns;
          #(bit_ns * 1ns);
          rx = 1'b1;
        end
      end
      $fclose(fd);
      #(t_rel + t_end_ns * 1ns - $realtime);
      active = 1'b0;
      if (exp_s.size() != 0 || exp_l.size() != 0) begin
        $error("%s: %0d frames and %0d link changes of the model not seen", TESTS[g], exp_s.size(),
               exp_l.size());
        n_err++;
      end
      if (frames_ok != q_cnt[0] || dropped != q_cnt[1] || crc_err != q_cnt[2] || framing_err != q_cnt[3]
          || resync != q_cnt[4] || crc_err != n_g_crc || framing_err != n_g_fe) begin
        $error("%s: counters ok/drop/crc/ferr/resync %0d/%0d/%0d/%0d/%0d, model %0d/%0d/%0d/%0d/%0d", TESTS[g],
               frames_ok, dropped, crc_err, framing_err, resync, q_cnt[0], q_cnt[1], q_cnt[2], q_cnt[3], q_cnt[4]);
        n_err++;
      end
      $display("%s @ %0d MHz, DROP_RESYNC_MAX %0d: %0d frames, %0d link changes, FRAMES_OK %0d DROPPED %0d CRC_ERR %0d FRAMING_ERR %0d RESYNC %0d",
               TESTS[g], RUN_HZ[g] / 1_000_000, RUN_RS[g], n_smp, n_lnk, frames_ok, dropped, crc_err, framing_err,
               resync);
      done[g] = 1'b1;
    end
  end

  initial begin
    wait (done[0] && done[1] && done[2] && done[3]);
    if (n_err == 0) $display("PASS frame_parser_tb: T13, T12, T20 cyc6/cyc6r T12 match the model frame by frame");
    else            $display("FAIL frame_parser_tb: %0d errors", n_err);
    $finish;
  end

endmodule
