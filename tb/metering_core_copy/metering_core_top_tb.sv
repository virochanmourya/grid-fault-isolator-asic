// -----------------------------------------------------------------------------
// metering_core_top_tb
// The whole core against the model, pins only for the stimulus: teensy_rx from
// <test>_in.hex, esp_rx from <test>_cmd.hex, rearm_btn_n from <test>_btn.txt,
// inputs X while in reset (T01). Every model event of <test>_exp.txt is compared
// in order with the RTL:
//   S  c[3], clip, raw x[3], drop_n        B  block RMS, 6 thresholds, counters,
//   W  window RMS, P, S, E                    requests, v_healthy, hc, dE, E
//   F  FSM transitions    R  relay_en pin    T  trips (first fault)
//   L  link_ok            C  executed commands (reply fields)   U  button re-arm
//   X/Y every telemetry / reply packet decoded from esp_tx (bytes, start time)
//   Q  final counters
// Timed events must lie in [model t - 2 us, model t + PROC] (PROC = RTL worst
// frame processing + margin at this clock); re-arm pulses up to 1 ms early
// (ms ticks). relay_en = 0 in reset and before the first clock edge (REQ-20).
// T01e (+EARLY_RST, SPEC 5.4 / D28): the board reset is released before the
// clock starts; the core's rst_n comes from an async-assert / sync-deassert
// synchroniser (the wrapper, modelled here). Checked: relay_en = 0 before any
// clock edge, core rst_n low for >= 2 edges, relay_q = 0 at the first edge with
// rst_n high.
// Plusargs: +TEST=<vector base> (required), +STOP_NS=<ns> to stop early, +EARLY_RST.
// Implements : REQ-01..REQ-30; SPEC 8 item 17 (T01-T20)
// -----------------------------------------------------------------------------
module metering_core_top_tb #(
  parameter int unsigned CLK_HZ   = 10_000_000,
  parameter int unsigned FS_HZ    = mc_pkg::FS_HZ_DEFAULT,
  parameter int unsigned CYC_LOG2 = mc_pkg::CYC_LOG2_DEFAULT,
  parameter int unsigned WIN_LOG2 = mc_pkg::WIN_LOG2_DEFAULT,
  parameter int unsigned SAMPLE_W = mc_pkg::SAMPLE_W_DEFAULT,
  parameter int unsigned DROP_RESYNC_MAX = mc_pkg::DROP_RESYNC_MAX_DEFAULT
);
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam realtime T_CLK   = 1s / CLK_HZ;
  localparam realtime PROC    = 700 * T_CLK + 20us;          // RTL latency allowed after the model time
  localparam realtime T_BRD_REL = 500ns;                     // T01e: board reset released ...
  localparam realtime T_CLK_ON  = 2us;                       // ... before the clock starts
  localparam int unsigned MAXP = 25;                         // error prints

  bit   early_rst = $test$plusargs("EARLY_RST");
  logic clk = 1'b0;
  logic rst_n = 1'b0;                                        // board reset (T01e) or the core's rst_n
  logic [1:0] rst_sync = 2'b00;                              // wrapper synchroniser (T01e)
  logic core_rst_n;
  bit   clk_on = 1'b0, edge_seen = 1'b0;
  int unsigned n_rst_edges = 0;
  logic teensy_rx = 1'bx, esp_rx = 1'bx, rearm_btn_n = 1'bx;
  logic esp_tx, relay_en, trip_led;

  initial begin
    if (early_rst) #(T_CLK_ON);                              // PLL not locked yet: no edges
    clk_on = 1'b1;
    forever #(T_CLK / 2) clk = ~clk;
  end

  always @(posedge clk or negedge rst_n) begin               // async assert, sync release (SPEC 5.4)
    if (!rst_n) rst_sync <= 2'b00;
    else        rst_sync <= {rst_sync[0], 1'b1};
  end
  assign core_rst_n = early_rst ? rst_sync[1] : rst_n;

  metering_core_top #(.CLK_HZ(CLK_HZ), .FS_HZ(FS_HZ), .CYC_LOG2(CYC_LOG2), .WIN_LOG2(WIN_LOG2),
                      .SAMPLE_W(SAMPLE_W), .DROP_RESYNC_MAX(DROP_RESYNC_MAX)) dut (
    .clk(clk), .rst_n(core_rst_n), .teensy_rx(teensy_rx), .esp_rx(esp_rx), .esp_tx(esp_tx),
    .rearm_btn_n(rearm_btn_n), .relay_en(relay_en), .trip_led(trip_led), .lora_pole(1'b0), .remote_lko(1'b0), .ioc_req(), .oc_req());

  // ESP32 side: decode esp_tx with a receiver of the same divider
  logic [7:0] m_data;
  logic       m_valid, m_ferr;
  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(UART_ESP_BAUD_DEFAULT)) u_mon (
    .clk(clk), .rst_n(core_rst_n), .rx(esp_tx), .data(m_data), .valid(m_valid), .ferr(m_ferr));

  // ---- expected events --------------------------------------------------------------------
  typedef struct { longint t; longint f [20]; bit wide; } ev_t;
  typedef struct { longint t; int unsigned nb; logic [TEL_LEN*8-1:0] b; } pk_t;   // byte i in b[8*i +: 8]
  ev_t exp_s [$], exp_b [$], exp_w [$], exp_f [$], exp_r [$], exp_t [$], exp_l [$], exp_c [$], exp_u [$];
  pk_t exp_p [$];
  longint q_cnt [6];
  bit     have_q = 1'b0;

  string   test, vec_dir;
  longint  stop_ns, t_end_ns;
  int unsigned teensy_bit_ns, esp_bit_ns;
  realtime t_rel;
  bit      running = 1'b0;
  int unsigned n_err = 0;
  int unsigned ok_s = 0, ok_b = 0, ok_w = 0, ok_f = 0, ok_r = 0, ok_t = 0, ok_l = 0, ok_c = 0, ok_u = 0, ok_x = 0, ok_y = 0;

  function automatic longint now_ns();
    return longint'(($realtime - t_rel) / 1ns);
  endfunction

  task automatic fail(input string msg);
    n_err++;
    if (n_err <= MAXP) $error("%s: %s", test, msg);
  endtask

  task automatic load_exp();
    int fd, r;
    string tag, rest, hx;
    longint v [20];
    longint last_u = -1;
    fd = $fopen({vec_dir, "/", test, "_exp.txt"}, "r");
    if (fd == 0) $fatal(1, "cannot open %s_exp.txt", test);
    while ($fscanf(fd, "%s", tag) == 1) begin
      ev_t e;
      e.t = 0;
      e.wide = 1'b0;
      case (tag)
        "S": begin for (int i = 0; i < 14; i++) r = $fscanf(fd, "%d", e.f[i]); exp_s.push_back(e); end
        "B": begin for (int i = 0; i < 20; i++) r = $fscanf(fd, "%d", e.f[i]); exp_b.push_back(e); end
        "W": begin for (int i = 0; i < 8; i++)  r = $fscanf(fd, "%d", e.f[i]); exp_w.push_back(e); end
        "F": begin
          for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);
          e.t = v[1];
          for (int i = 0; i < 5; i++) e.f[i] = v[2 + i];
          e.wide = (v[1] == last_u);                       // caused by a button re-arm
          exp_f.push_back(e);
        end
        "R": begin r = $fscanf(fd, "%d %d %d", v[0], e.t, e.f[0]); e.wide = (e.t == last_u); exp_r.push_back(e); end
        "T": begin r = $fscanf(fd, "%d %d %d", v[0], e.t, e.f[0]); exp_t.push_back(e); end
        "L": begin r = $fscanf(fd, "%d %d %d", v[0], e.t, e.f[0]); exp_l.push_back(e); end
        "U": begin r = $fscanf(fd, "%d %d", v[0], e.t); last_u = e.t; exp_u.push_back(e); end
        "C": begin
          for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);
          e.t = v[1]; e.f[0] = v[3]; e.f[1] = v[5]; e.f[2] = v[6];
          exp_c.push_back(e);
        end
        "X", "Y": begin
          pk_t k;
          r = $fscanf(fd, "%d %d", v[0], k.t);
          if (tag == "X") r = $fscanf(fd, "%d", v[1]);
          r = $fscanf(fd, "%s", hx);
          k.nb = hx.len() / 2;
          k.b = '0;
          for (int i = 0; i < k.nb; i++) k.b[8 * i +: 8] = 8'(hx.substr(2 * i, 2 * i + 1).atohex());
          exp_p.push_back(k);
        end
        "Q": begin
          r = $fscanf(fd, "%d %d %d %d %d %d %d %d", v[0], v[1], q_cnt[0], q_cnt[1], q_cnt[2], q_cnt[3], q_cnt[4],
                      q_cnt[5]);
          have_q = 1'b1;
        end
        default: r = $fgets(rest, fd);
      endcase
    end
    $fclose(fd);
  endtask

  task automatic load_cfg();
    int fd;
    string key;
    longint val;
    fd = $fopen({vec_dir, "/", test, "_cfg.txt"}, "r");
    if (fd == 0) $fatal(1, "cannot open %s_cfg.txt", test);
    while ($fscanf(fd, "%s %d", key, val) == 2) begin
      if (key == "T_END_NS") t_end_ns = val;
      if (key == "TEENSY_BIT_NS") teensy_bit_ns = val;
      if (key == "ESP_BIT_NS") esp_bit_ns = val;
      if (key == "CLK_HZ" && val != CLK_HZ) $fatal(1, "%s vectors are for %0d Hz, testbench runs %0d Hz", test, val, CLK_HZ);
      if ((key == "FS_HZ" && val != FS_HZ) || (key == "CYC_LOG2" && val != CYC_LOG2) ||
          (key == "WIN_LOG2" && val != WIN_LOG2) || (key == "SAMPLE_W" && val != SAMPLE_W) ||
          (key == "DROP_RESYNC_MAX" && val != DROP_RESYNC_MAX))
        $fatal(1, "%s vectors have %s %0d, the testbench build differs", test, key, val);
    end
    $fclose(fd);
  endtask

  // timed check: RTL at now, model at t
  task automatic chk_time(input string what, input longint t, input bit wide);
    realtime d;
    d = (now_ns() - t) * 1ns;
    if (d < (wide ? -1.1ms : -2us) || d > PROC) fail($sformatf("%s at %0d ns, model %0d ns", what, now_ns(), t));
  endtask

  function automatic bit in_window(input longint t);
    return t < stop_ns - longint'(PROC / 1ns);
  endfunction

  // ---- RTL monitors -------------------------------------------------------------------------
  int unsigned ix_s = 0, ic_s = 0;

  always @(posedge clk) if (running) begin
    // frames: raw words and drop count (frame_parser)
    if (dut.sample_valid) begin
      if (ix_s >= exp_s.size()) fail("frame accepted beyond the model");
      else if (dut.raw[CH_V] != exp_s[ix_s].f[11] || dut.raw[CH_IA] != exp_s[ix_s].f[12] ||
               dut.raw[CH_IB] != exp_s[ix_s].f[13] || dut.drop_n != exp_s[ix_s].f[8])
        fail($sformatf("frame %0d raw/drop differ", ix_s));
      ix_s++;
    end
    // samples (dsp_seq)
    if (dut.smp_valid) begin
      if (ic_s >= exp_s.size()) fail("sample beyond the model");
      else if ($signed(dut.c[CH_V]) != exp_s[ic_s].f[1] || $signed(dut.c[CH_IA]) != exp_s[ic_s].f[2] ||
               $signed(dut.c[CH_IB]) != exp_s[ic_s].f[3] || dut.clip != 3'(exp_s[ic_s].f[7]))
        fail($sformatf("sample %0d: c %0d %0d %0d clip %b, model %0d %0d %0d %0d", ic_s, $signed(dut.c[CH_V]),
             $signed(dut.c[CH_IA]), $signed(dut.c[CH_IB]), dut.clip, exp_s[ic_s].f[1], exp_s[ic_s].f[2],
             exp_s[ic_s].f[3], exp_s[ic_s].f[7]));
      ic_s++;
      ok_s++;
    end
    // blocks: requests, v_healthy, E updated in the blk_done cycle
    if (dut.blk_done) begin
      if (exp_b.size() == 0) fail("block beyond the model");
      else begin
        ev_t x;
        logic [4:0] rq;
        x = exp_b.pop_front();
        rq = dut.req[4:0];
        if (dut.rms_b[CH_V] != x.f[2] || dut.rms_b[CH_IA] != x.f[3] || dut.rms_b[CH_IB] != x.f[4] ||
            dut.ioc_thr != x.f[5] || dut.soc_thr != x.f[6] || dut.uv_thr != x.f[7] || dut.ov_thr != x.f[8] ||
            dut.hys != x.f[9] || dut.mm_thr != x.f[10] || dut.u_fault.cnt_q[0] != x.f[11] ||
            dut.u_fault.cnt_q[1] != x.f[12] || dut.u_fault.cnt_q[2] != x.f[13] || dut.u_fault.cnt_q[3] != x.f[14] ||
            rq != 5'(x.f[15]) || dut.v_healthy != x.f[16][0] || dut.u_fsm.hc_c != x.f[17] ||
            dut.de != x.f[18] || dut.e != x.f[19])
          fail($sformatf("block %0d differs: rms %0d %0d %0d req %b vh %b hc %0d dE %0d E %0d, model rms %0d %0d %0d req %b vh %0d hc %0d dE %0d E %0d",
               x.f[0], dut.rms_b[CH_V], dut.rms_b[CH_IA], dut.rms_b[CH_IB], rq, dut.v_healthy, dut.u_fsm.hc_c, dut.de,
               dut.e, x.f[2], x.f[3], x.f[4], 5'(x.f[15]), x.f[16], x.f[17], x.f[18], x.f[19]));
        ok_b++;
      end
    end
    // windows
    if (dut.win_valid) begin
      if (exp_w.size() == 0) fail("window beyond the model");
      else begin
        ev_t x;
        x = exp_w.pop_front();
        if (dut.rms_w[CH_V] != x.f[2] || dut.rms_w[CH_IA] != x.f[3] || dut.rms_w[CH_IB] != x.f[4] ||
            dut.p != x.f[5] || dut.s != x.f[6] || dut.e != x.f[7])
          fail($sformatf("window %0d differs: rms %0d %0d %0d P %0d S %0d E %0d, model %0d %0d %0d %0d %0d %0d",
               x.f[0], dut.rms_w[CH_V], dut.rms_w[CH_IA], dut.rms_w[CH_IB], dut.p, dut.s, dut.e,
               x.f[2], x.f[3], x.f[4], x.f[5], x.f[6], x.f[7]));
        ok_w++;
      end
    end
    // FSM transitions
    if (dut.u_fsm.st_d != dut.u_fsm.st_q) begin
      if (exp_f.size() == 0) fail($sformatf("FSM %0d->%0d beyond the model", dut.u_fsm.st_q, dut.u_fsm.st_d));
      else begin
        ev_t x;
        x = exp_f.pop_front();
        if (dut.u_fsm.st_q != x.f[0] || dut.u_fsm.st_d != x.f[1] || dut.u_fsm.first_d != x.f[2] ||
            dut.u_fsm.latch_d != x.f[3] || dut.u_fsm.rc_d != x.f[4])
          fail($sformatf("FSM %0d->%0d first %0d latch %02h rc %0d, model %0d->%0d %0d %02h %0d", dut.u_fsm.st_q,
               dut.u_fsm.st_d, dut.u_fsm.first_d, dut.u_fsm.latch_d, dut.u_fsm.rc_d, x.f[0], x.f[1], x.f[2],
               x.f[3], x.f[4]));
        chk_time("FSM transition", x.t, x.wide);
        ok_f++;
      end
    end
    // trips
    if (dut.trip_evt) begin
      if (exp_t.size() == 0) fail("trip beyond the model");
      else begin
        ev_t x;
        x = exp_t.pop_front();
        if (dut.first_fault != x.f[0]) fail($sformatf("trip code %0d, model %0d", dut.first_fault, x.f[0]));
        chk_time("trip", x.t, 1'b0);
        ok_t++;
      end
    end
    // executed commands
    if (dut.rep_valid) begin
      if (exp_c.size() == 0) fail("command beyond the model");
      else begin
        ev_t x;
        x = exp_c.pop_front();
        if (dut.rep_addr != x.f[0] || dut.rep_status != x.f[1] || dut.rep_data != 32'(x.f[2]))
          fail($sformatf("command addr %02h: status %0d data %08h, model %0d %08h", dut.rep_addr, dut.rep_status,
               dut.rep_data, x.f[1], 32'(x.f[2])));
        chk_time("command", x.t, 1'b0);
        ok_c++;
      end
    end
    // debounced button re-arm
    if (dut.btn_rearm) begin
      if (exp_u.size() == 0) fail("re-arm beyond the model");
      else begin
        ev_t x;
        x = exp_u.pop_front();
        chk_time("button re-arm", x.t, 1'b1);
        ok_u++;
      end
    end
  end

  // relay and link changes (levels)
  always @(relay_en) if (running && core_rst_n) begin
    if (exp_r.size() == 0) fail("relay change beyond the model");
    else begin
      ev_t x;
      x = exp_r.pop_front();
      if (relay_en !== x.f[0][0]) fail($sformatf("relay_en %b, model %0d", relay_en, x.f[0]));
      chk_time("relay change", x.t, x.wide);
      ok_r++;
    end
  end
  always @(dut.link_ok) if (running && core_rst_n) begin
    if (exp_l.size() == 0) fail("link change beyond the model");
    else begin
      ev_t x;
      x = exp_l.pop_front();
      if (dut.link_ok !== x.f[0][0]) fail($sformatf("link_ok %b, model %0d", dut.link_ok, x.f[0]));
      chk_time("link change", x.t, 1'b0);
      ok_l++;
    end
  end

  // packets on esp_tx
  localparam longint STROBE_NS = longint'(9.5 * ((CLK_HZ + UART_ESP_BAUD_DEFAULT / 2) / UART_ESP_BAUD_DEFAULT) * (T_CLK / 1ns));
  logic [TEL_LEN*8-1:0] pk = '0;
  int unsigned          pk_n = 0;
  longint               pk_start = 0;
  always @(posedge clk) if (running && m_valid) begin
    if (pk_n == 0) pk_start = now_ns() - STROBE_NS;
    pk[8 * pk_n +: 8] = m_data;
    pk_n++;
    if ((pk_n == REPLY_LEN && pk[15:8] == PKT_REPLY) || pk_n == TEL_LEN) begin
      if (exp_p.size() == 0) fail("packet beyond the model");
      else begin
        pk_t k;
        longint d;
        k = exp_p.pop_front();
        if (k.nb != pk_n) fail($sformatf("packet of %0d bytes, model %0d", pk_n, k.nb));
        else if (pk != k.b) begin                     // both zero beyond the packet
          for (int i = 0; i < pk_n; i++) if (pk[8 * i +: 8] != k.b[8 * i +: 8]) begin
            fail($sformatf("packet (type %02h) byte %0d: %02h, model %02h", pk[15:8], i, pk[8 * i +: 8], k.b[8 * i +: 8]));
            break;
          end
        end
        d = pk_start - k.t;
        if (d < -2000 || d > longint'((PROC + 20us) / 1ns)) fail($sformatf("packet start %0d ns, model %0d ns", pk_start, k.t));
        if (pk[15:8] == PKT_TEL) ok_x++; else ok_y++;
      end
      pk_n = 0;
      pk = '0;
    end
  end
  always @(posedge clk) if (running && m_ferr) fail("framing error on esp_tx");

  // ---- stimulus -------------------------------------------------------------------------------
  task automatic drive_bytes(ref logic line, input string file, input int unsigned bit_ns);
    int fh;
    logic [127:0] w;
    fh = $fopen(file, "r");
    if (fh == 0) return;
    while ($fscanf(fh, "%h", w) == 1) begin
      #(longint'(w[127:80]) * 1ns);
      for (int j = 0; j < w[79:76]; j++) begin
        logic [7:0] b;
        b = w[71 - 8 * j -: 8];
        line = 1'b0;
        #(bit_ns * 1ns);
        for (int i = 0; i < 8; i++) begin
          line = b[i];
          #(bit_ns * 1ns);
        end
        line = !(w[72] && j == w[79:76] - 1);
        #(bit_ns * 1ns);
        line = 1'b1;
      end
    end
    $fclose(fh);
  endtask

  task automatic drive_button();
    int fh;
    longint tp, dur;
    fh = $fopen({vec_dir, "/", test, "_btn.txt"}, "r");
    if (fh == 0) return;
    while ($fscanf(fh, "%d %d", tp, dur) == 2) begin
      #((t_rel + tp * 1ns) - $realtime);
      rearm_btn_n = 1'b0;
      #(dur * 1ns);
      rearm_btn_n = 1'b1;
    end
    $fclose(fh);
  endtask

  // REQ-20: relay off before the first clock edge and throughout reset
  initial begin
    #1;
    if (relay_en !== 1'b0) fail("relay_en not 0 before the first clock edge");
  end
  always @(posedge clk) if (!core_rst_n && relay_en !== 1'b0) fail("relay_en not 0 in reset");
  // T01e (D28): no clock edge yet -> relay_en stays 0 whatever the board reset does
  always @(relay_en or rst_n or clk_on) if (!edge_seen && $realtime >= 1ns && relay_en !== 1'b0)
    fail($sformatf("relay_en %b before the first clock edge (board rst_n %b)", relay_en, rst_n));
  always @(posedge clk) begin
    if (!edge_seen && relay_en !== 1'b0) fail("relay_en not 0 at the first clock edge");
    edge_seen <= 1'b1;
    if (!core_rst_n) n_rst_edges++;
  end

  initial begin
    if (!$value$plusargs("TEST=%s", test)) $fatal(1, "+TEST=<vector base> missing");
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
    load_cfg();
    if (!$value$plusargs("STOP_NS=%d", stop_ns)) stop_ns = t_end_ns;
    load_exp();
    if (early_rst) begin                           // T01e: board reset released before the clock runs
      #(T_BRD_REL);
      if (clk_on) $fatal(1, "T01e: clock already running at the board reset release");
      teensy_rx = 1'b1;
      esp_rx = 1'b1;
      rearm_btn_n = 1'b1;
      rst_n = 1'b1;
      wait (core_rst_n === 1'b1);
      @(posedge clk);
      if (n_rst_edges < 2) fail($sformatf("core rst_n low for %0d clock edges, SPEC 5.4 needs >= 2", n_rst_edges));
      if (dut.u_fsm.relay_closed !== 1'b0) fail($sformatf("relay_q %b at the first edge with rst_n high", dut.u_fsm.relay_closed));
      $display("T01e: board reset released at %0d ns, clock from %0d ns, core rst_n low for %0d edges, relay_en 0 throughout",
               longint'(T_BRD_REL / 1ns), longint'(T_CLK_ON / 1ns), n_rst_edges);
    end else begin
      repeat (20) @(posedge clk);                  // reset held with X on the inputs (T01)
      teensy_rx = 1'b1;
      esp_rx = 1'b1;
      rearm_btn_n = 1'b1;
      repeat (3) @(posedge clk);
      @(negedge clk);
      rst_n = 1'b1;
      @(posedge clk);
    end
    t_rel = $realtime;                             // first edge with rst_n high = model time 0
    running = 1'b1;
    fork
      begin #(t_rel - $realtime); drive_bytes(teensy_rx, {vec_dir, "/", test, "_in.hex"}, teensy_bit_ns); end
      begin #(t_rel - $realtime); drive_bytes(esp_rx, {vec_dir, "/", test, "_cmd.hex"}, esp_bit_ns); end
      drive_button();
    join_none
    // full runs: let the RTL finish the last frame the model took at T_END
    #((t_rel + stop_ns * 1ns + (stop_ns == t_end_ns ? PROC : 0.0)) - $realtime);
    running = 1'b0;
    // what the model still expects inside the run
    foreach (exp_f[i]) if (in_window(exp_f[i].t)) begin fail($sformatf("FSM %0d->%0d at %0d ns not seen", exp_f[i].f[0], exp_f[i].f[1], exp_f[i].t)); break; end
    foreach (exp_r[i]) if (in_window(exp_r[i].t)) begin fail("relay change not seen"); break; end
    foreach (exp_t[i]) if (in_window(exp_t[i].t)) begin fail("trip not seen"); break; end
    foreach (exp_l[i]) if (in_window(exp_l[i].t)) begin fail("link change not seen"); break; end
    foreach (exp_c[i]) if (in_window(exp_c[i].t)) begin fail("command not seen"); break; end
    foreach (exp_u[i]) if (in_window(exp_u[i].t)) begin fail("re-arm not seen"); break; end
    foreach (exp_p[i]) if (in_window(exp_p[i].t + 5_000_000)) begin fail("packet not seen"); break; end
    if (stop_ns == t_end_ns) begin
      if (ic_s != exp_s.size() || exp_b.size() != 0 || exp_w.size() != 0)
        fail($sformatf("samples %0d of %0d, %0d blocks and %0d windows not seen", ic_s, exp_s.size(),
             exp_b.size(), exp_w.size()));
      if (have_q && (dut.frames_ok != q_cnt[0] || dut.dropped != q_cnt[1] || dut.crc_err != q_cnt[2] ||
                     dut.framing_err != q_cnt[3] || dut.cmd_err != q_cnt[4] || dut.resync != q_cnt[5]))
        fail($sformatf("counters %0d/%0d/%0d/%0d/%0d/%0d, model %0d/%0d/%0d/%0d/%0d/%0d", dut.frames_ok, dut.dropped,
             dut.crc_err, dut.framing_err, dut.cmd_err, dut.resync, q_cnt[0], q_cnt[1], q_cnt[2], q_cnt[3],
             q_cnt[4], q_cnt[5]));
    end
    $display("%s: %0d samples, %0d blocks, %0d windows, %0d transitions, %0d relay, %0d trips, %0d link, %0d commands, %0d re-arms, %0d telemetry, %0d replies%s",
             test, ok_s, ok_b, ok_w, ok_f, ok_r, ok_t, ok_l, ok_c, ok_u, ok_x, ok_y, stop_ns == t_end_ns ? "" : $sformatf(" (stopped at %0d ms)", stop_ns / 1_000_000));
    if (n_err == 0) $display("PASS metering_core_top_tb %s", test);
    else            $display("FAIL metering_core_top_tb %s: %0d errors", test, n_err);
    $finish;
  end

endmodule
