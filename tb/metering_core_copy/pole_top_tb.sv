// -----------------------------------------------------------------------------
// pole_top_tb
// metering_core_top, pins only, for the pole role (SPEC 4.10, 7 T-B1..T-B11,
// T-REG). The model has no pole role, so this testbench has its own plant and
// ESP32 and checks directed expectations:
//   plant  : Teensy frames at FS_HZ, 1 Mbaud: V = 14 V RMS (70 % with a sag), IA =
//            IB = 1 A load, a sine fault (or a DC step, T-B11) instead while
//            fault_on; current only while relay_en = 1
//   ESP32  : commands and block-in frames on esp_rx; esp_tx decoded bit by bit
//            with start-bit times; BLK/REC packets stripped by the SPEC 5.2 rule
//            (last 6 bytes, own NODE_ID, CRC) and every remaining byte must form a
//            telemetry or reply packet with a good CRC (no junk)
// Detection time t_d = the clock edge that ends pole_prot's detection clock
// (hierarchical probe); trip time = relay_en falling. Selected by +CASE=<id>:
// REG B1 B2 B3 B4 B4b B5 B6 B7 B8 B9a B9b B9c B10a B10b B11.
// Implements : REQ-22, REQ-31..REQ-42 (T-B1..T-B11, T-REG)
// -----------------------------------------------------------------------------
module pole_top_tb #(
  parameter int unsigned CLK_HZ = 10_000_000
);
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam realtime     T_CLK  = 1s / CLK_HZ;
  localparam int unsigned T_DIV  = CLK_HZ / UART_IN_BAUD_DEFAULT;
  localparam int unsigned E_DIV  = (CLK_HZ + UART_ESP_BAUD_DEFAULT / 2) / UART_ESP_BAUD_DEFAULT;
  localparam realtime     T_BIT  = T_DIV * T_CLK;
  localparam realtime     E_BIT  = E_DIV * T_CLK;
  localparam realtime     E_BYTE = 10 * E_BIT;
  localparam realtime     T_SMP  = 1s / FS_HZ_DEFAULT;
  localparam realtime     LAT_MAX = E_BYTE + 4 * T_CLK;       // REQ-33
  localparam logic [7:0]  NODE   = 8'h5C;
  localparam real         PI     = 3.141592653589793;
  localparam real         IOC_MA = 6187.0;                     // IOC_THR at reset, peak mA
  localparam logic [7:0]  RA [10] = '{8'h60, 8'h61, 8'h62, 8'h63, 8'h64, 8'h65, 8'h66, 8'h67, 8'h68, 8'h69};
  localparam int unsigned RR [10] = '{0, 0, 1, 100, 1000, 500, 50, 8192, 500, 20};   // SPEC 5.3

  string case_id;
  logic clk = 1'b0, rst_n = 1'b0;
  logic teensy_rx = 1'b1, esp_rx = 1'b1, rearm_btn_n = 1'b1;
  logic esp_tx, relay_en, trip_led;

  always #(T_CLK / 2) clk = ~clk;

  metering_core_top #(.CLK_HZ(CLK_HZ)) dut (
    .clk, .rst_n, .teensy_rx, .esp_rx, .esp_tx, .rearm_btn_n, .relay_en, .trip_led,
    .lora_pole(1'b0), .remote_lko(1'b0), .ioc_req(), .oc_req());

  int unsigned n_err = 0, n_chk = 0;
  task automatic chk(input bit ok, input string msg);
    n_chk++;
    if (!ok) begin n_err++; $error("%s: %s", case_id, msg); end
  endtask

  function automatic real fabs(input real x);
    return (x < 0.0) ? -x : x;
  endfunction

  function automatic string ms(input realtime t);
    return $sformatf("%0.4f ms", t / 1ms);
  endfunction

  // ---------------------------------------------------------------------------------------
  // plant
  // ---------------------------------------------------------------------------------------
  real v_rms = 14.0, sag_k = 0.7, i_load = 1.0, i_fault = 5.0, i_dc = 0.0;
  bit  fault_on = 0, sag_on = 0, sag_with_fault = 0;
  int unsigned n_smp = 0;
  realtime smp_t [$];                                       // frame end times
  real     smp_ia [$];                                      // IA sent, mA (instantaneous)

  function automatic logic [15:0] raw16(input real counts);
    real r = 32768.0 + counts;
    if (r < 0.0) r = 0.0;
    if (r > 65535.0) r = 65535.0;
    return 16'($rtoi(r + 0.5));
  endfunction

  task automatic t_byte(input logic [7:0] b);
    teensy_rx = 1'b0; #(T_BIT);
    for (int i = 0; i < 8; i++) begin teensy_rx = b[i]; #(T_BIT); end
    teensy_rx = 1'b1; #(T_BIT);
  endtask

  initial begin : plant
    realtime t_next;
    logic [7:0] f [9];
    logic [7:0] c;
    real ph, v_mv, ia_ma, vk;
    @(posedge rst_n);
    #(20us);
    t_next = $realtime;
    forever begin
      ph = 2.0 * PI * 50.0 * ($realtime / 1s);
      vk = (sag_on || (sag_with_fault && fault_on && relay_en)) ? sag_k : 1.0;
      v_mv = 1000.0 * v_rms * vk * $sqrt(2.0) * $sin(ph);
      if (relay_en !== 1'b1)  ia_ma = 0.0;
      else if (fault_on)      ia_ma = 1000.0 * (i_fault * $sqrt(2.0) * $sin(ph) + i_dc);
      else                    ia_ma = 1000.0 * i_load * $sqrt(2.0) * $sin(ph);
      f[0] = 8'hA5; f[1] = 8'(n_smp);
      {f[2], f[3]} = raw16(v_mv * 65536.0 / real'(RST_GAIN_V));      // core units -> counts with
      {f[4], f[5]} = raw16(ia_ma * 65536.0 / real'(RST_GAIN_IA));    // the GAIN reset values
      {f[6], f[7]} = {f[4], f[5]};
      c = CRC8_INIT;
      for (int i = 0; i < 8; i++) c = crc8(c, f[i]);
      f[8] = c;
      foreach (f[i]) t_byte(f[i]);
      smp_t.push_back($realtime); smp_ia.push_back(ia_ma); n_smp++;
      t_next += T_SMP;
      #(t_next - $realtime);
    end
  end

  // ---------------------------------------------------------------------------------------
  // ESP32: transmitter (commands, block-in) and receiver (packets, BLK/REC stripped)
  // ---------------------------------------------------------------------------------------
  semaphore esp_sem = new(1);

  task automatic e_byte(input logic [7:0] b);
    esp_rx = 1'b0; #(E_BIT);
    for (int i = 0; i < 8; i++) begin esp_rx = b[i]; #(E_BIT); end
    esp_rx = 1'b1; #(E_BIT);
  endtask

  task automatic e_frame(input logic [7:0] op, input logic [7:0] addr, input logic [31:0] data, input bit bad_crc = 0);
    logic [7:0] b [8];
    logic [7:0] c;
    b = '{CMD_SYNC, op, addr, data[31:24], data[23:16], data[15:8], data[7:0], 8'h00};
    c = CRC8_INIT;
    for (int i = 0; i < 7; i++) c = crc8(c, b[i]);
    b[7] = bad_crc ? ~c : c;
    esp_sem.get(1);
    foreach (b[i]) e_byte(b[i]);
    esp_sem.put(1);
  endtask

  typedef struct { realtime t; logic [7:0] typ, b2, b3, b4; } spk_t;   // bytes 1-4: type, NODE_ID, BSEQ/REC, FLAGS/FFRC
  typedef struct { realtime t0, t1; logic [7:0] b [44]; } tel_t;
  typedef struct { realtime t0; logic [7:0] addr, st; logic [31:0] d; } rep_t;
  spk_t        spk [$];
  tel_t        tels [$];
  rep_t        reps [$];
  logic [7:0]  rest [$];
  realtime     rest_t [$];
  int unsigned n_junk = 0, n_bytes = 0;

  function automatic logic [7:0] crc_of(input int n);       // CRC of rest[0 .. n-1]
    logic [7:0] c = CRC8_INIT;
    for (int i = 0; i < n; i++) c = crc8(c, rest[i]);
    return c;
  endfunction

  task automatic on_byte(input logic [7:0] b, input realtime t0);
    int n;
    logic [7:0] c;
    n_bytes++;
    rest.push_back(b); rest_t.push_back(t0);
    n = rest.size();
    if (n >= 6 && rest[n-6] == PKT_SYNC && rest[n-5] inside {PKT_BLK, PKT_REC} && rest[n-4] == NODE) begin
      c = CRC8_INIT;
      for (int i = n - 6; i < n - 1; i++) c = crc8(c, rest[i]);
      if (c == rest[n-1]) begin
        spk.push_back('{rest_t[n-6], rest[n-5], rest[n-4], rest[n-3], rest[n-2]});
        repeat (6) begin void'(rest.pop_back()); void'(rest_t.pop_back()); end
      end
    end
    forever begin                                           // packets at the head
      int len;
      if (rest.size() == 0) break;
      if (rest[0] != PKT_SYNC) begin n_junk++; void'(rest.pop_front()); void'(rest_t.pop_front()); continue; end
      if (rest.size() < 2) break;
      // a BLK/REC at the head waits for its 6th byte (the tail rule above takes it then)
      len = (rest[1] == PKT_TEL) ? TEL_LEN : ((rest[1] == PKT_REPLY) ? REPLY_LEN :
            ((rest[1] inside {PKT_BLK, PKT_REC}) ? SPKT_LEN : 0));
      if (len == 0) begin n_junk++; void'(rest.pop_front()); void'(rest_t.pop_front()); continue; end
      if (rest.size() < len) break;
      if (crc_of(len - 1) != rest[len-1]) begin n_junk++; void'(rest.pop_front()); void'(rest_t.pop_front()); continue; end
      if (len == SPKT_LEN) begin n_junk++; void'(rest.pop_front()); void'(rest_t.pop_front()); continue; end
      if (len == TEL_LEN) begin
        tel_t p;
        p.t0 = rest_t[0]; p.t1 = rest_t[len-1];
        for (int i = 0; i < TEL_LEN; i++) p.b[i] = rest[i];
        tels.push_back(p);
      end else begin
        reps.push_back('{rest_t[0], rest[2], rest[3], {rest[4], rest[5], rest[6], rest[7]}});
      end
      repeat (len) begin void'(rest.pop_front()); void'(rest_t.pop_front()); end
    end
  endtask

  initial begin : esp_rx_decoder
    logic [7:0] b;
    realtime t0;
    @(posedge rst_n);
    #(1us);
    forever begin
      @(negedge esp_tx);
      t0 = $realtime;
      #(1.5 * E_BIT);
      for (int i = 0; i < 8; i++) begin b[i] = esp_tx; #(E_BIT); end
      if (esp_tx !== 1'b1) begin n_err++; $error("%s: esp_tx stop bit low", case_id); end
      on_byte(b, t0);
    end
  end

  // command with its reply (polling: xsim does not wake a wait() on a queue size)
  task automatic cmd(input logic [7:0] op, input logic [7:0] addr, input logic [31:0] data,
                     output logic [7:0] st, output logic [31:0] rd);
    int unsigned n0 = reps.size();
    realtime t_lim;
    e_frame(op, addr, data);
    t_lim = $realtime + 5ms;
    while (reps.size() == n0 && $realtime < t_lim) #(10us);
    if (reps.size() == n0) begin chk(0, $sformatf("no reply to %h %h", op, addr)); st = 8'hFF; rd = '0; end
    else begin st = reps[n0].st; rd = reps[n0].d; chk(reps[n0].addr == addr, "reply address"); end
  endtask

  task automatic wr(input logic [7:0] addr, input logic [31:0] data);
    logic [7:0] st; logic [31:0] rd;
    cmd(OP_WRITE, addr, data, st, rd);
    chk(st == RS_OK, $sformatf("write %h status %0d", addr, st));
  endtask

  task automatic rd(input logic [7:0] addr, output logic [31:0] v);
    logic [7:0] st;
    cmd(OP_READ, addr, 0, st, v);
    chk(st == RS_OK, $sformatf("read %h status %0d", addr, st));
  endtask

  task automatic block_in(input bit bad = 0);
    e_frame(OP_BLOCK, 8'h21, 32'h0, bad);
  endtask

  // ---------------------------------------------------------------------------------------
  // monitors
  // ---------------------------------------------------------------------------------------
  realtime det_t [$], fall_t [$], rise_t [$], ioc_t [$], brx_t [$], ep_end_t [$];
  int unsigned trip_ff [$], trip_rc [$], trip_path [$];
  bit uv_req_seen = 0;
  bit pend_path = 0;

  always @(posedge clk) if (rst_n) begin
    if (dut.u_pole.start) det_t.push_back($realtime);
    if (dut.u_fault.req_ioc_q === 1'b0 && dut.u_fault.t_next >= dut.u_fault.t_lim && dut.u_fault.ia_valid)
      ioc_t.push_back($realtime);                                    // IOC request rises at this edge
    if (dut.blk_rx) brx_t.push_back($realtime);
    if (dut.u_pole.ep_q && dut.u_pole.done) ep_end_t.push_back($realtime);
    if (dut.req[FB_UV]) uv_req_seen = 1;
    if (pend_path) begin trip_path.push_back(dut.u_pole.rec_byte[2:0]); pend_path = 0; end
    if (dut.trip_evt) begin trip_ff.push_back(dut.first_fault); trip_rc.push_back(dut.rc); pend_path = 1; end
  end
  always @(negedge relay_en) if (rst_n) fall_t.push_back($realtime);
  always @(posedge relay_en) if (rst_n) rise_t.push_back($realtime);

  // REQ-20 / REQ-35 at the pins
  a_lockout_open: assert property (@(posedge clk) disable iff (!rst_n) dut.state == ST_LOCKOUT |-> !relay_en)
    else $error("relay closed in LOCKOUT");                                          // REQ-20
  a_backup_opens: assert property (@(posedge clk) disable iff (!rst_n)
    dut.role_pole && dut.u_pole.ep_q && dut.state == ST_CLOSED && dut.u_pole.el_q >= dut.t_backup_ms |=> !relay_en)
    else $error("backup time reached, relay still closed");                          // REQ-35

  // ---------------------------------------------------------------------------------------
  // helpers
  // ---------------------------------------------------------------------------------------
  task automatic wait_q(ref realtime q [$], input int unsigned n, input realtime lim, input string what);
    realtime t_lim = $realtime + lim;
    while (q.size() < n && $realtime < t_lim) #(1us);
    chk(q.size() >= n, $sformatf("timeout waiting for %s", what));
  endtask

  task automatic boot(input bit pole);
    #(2us); rst_n = 1'b1;
    #(100us);
    wr(A_START_DLY, 2);
    if (pole) begin
      wr(A_ROLE, 1);
      wr(A_NODE_ID, NODE);
    end
    wait_q(rise_t, 1, 1s, "relay close");
    #(100ms);
  endtask

  // relay fall at T ms after t_d (decision within one us tick, relay one clock later)
  task automatic chk_trip_at(input realtime t_d, input real t_ms, input int k = 0);
    realtime d;
    chk(fall_t.size() > k, $sformatf("trip %0d missing", k));
    if (fall_t.size() > k) begin
      d = fall_t[k] - t_d;
      chk(d >= t_ms * 1ms - 1us && d <= t_ms * 1ms + 3 * T_CLK,
          $sformatf("trip %0d at %s after detection, expected %0.1f ms", k, ms(d), t_ms));
    end
  endtask

  function automatic int n_spk(input logic [7:0] typ);
    int n = 0;
    foreach (spk[i]) if (spk[i].typ == typ) n++;
    return n;
  endfunction

  function automatic spk_t nth_spk(input logic [7:0] typ, input int k);
    int n = 0;
    foreach (spk[i]) if (spk[i].typ == typ) begin if (n == k) return spk[i]; n++; end
    return '{0, 0, 0, 0, 0};
  endfunction

  task automatic chk_rec(input int k, input logic [7:0] rec, input logic [7:0] ffrc);
    spk_t r = nth_spk(PKT_REC, k);
    chk(n_spk(PKT_REC) > k && r.b3 == rec && r.b4 == ffrc, $sformatf("REC %0d = %h %h, expected %h %h", k, r.b3, r.b4, rec, ffrc));
  endtask

  task automatic chk_pstatus(input int path, input bit bsent, input bit brcvd);
    logic [31:0] v;
    rd(A_PSTATUS, v);
    chk(v[7:0] == NODE && v[8] && v[18:16] == path && v[19] == bsent && v[20] == brcvd,
        $sformatf("PSTATUS %h: path %0d sent %b rcvd %b, expected %0d %b %b", v, v[18:16], v[19], v[20], path, bsent, brcvd));
  endtask

  // blocks every 50 ms from t_d + 30 ms while the relay is closed (and n_max frames)
  task automatic blocks_from(input realtime t_d, input int n_max = 1000);
    #(t_d + 30ms - $realtime);
    for (int i = 0; i < n_max && relay_en; i++) begin
      block_in();
      #(t_d + 30ms + (i + 1) * 50ms - $realtime);
    end
  endtask

  task automatic chk_blk0(input realtime t_d);
    spk_t b = nth_spk(PKT_BLK, 0);
    chk(n_spk(PKT_BLK) > 0, "no BLK packet");
    if (n_spk(PKT_BLK) > 0) begin
      chk(b.t - t_d >= 0 && b.t - t_d <= LAT_MAX, $sformatf("first BLK %0.2f us after detection (max %0.2f)",
          (b.t - t_d) / 1us, LAT_MAX / 1us));
      chk(b.b2 == NODE && b.b3 == 8'd0 && b.b4[BF_IOC] && !b.b4[BF_REFRESH],
          $sformatf("first BLK NODE %h BSEQ %0d FLAGS %h", b.b2, b.b3, b.b4));
      $display("%s: BLK latency detection -> first start bit %0.2f us", case_id, (b.t - t_d) / 1us);
    end
  endtask

  task automatic wrap_up();
    #(20ms);
    chk(n_junk == 0, $sformatf("%0d undecodable bytes on esp_tx", n_junk));
    $display("%s pole_top_tb %s: %0d checks, %0d errors; %0d trips, %0d BLK, %0d REC, %0d telemetry, %0d replies, %0d bytes",
             (n_err == 0) ? "PASS" : "FAIL", case_id, n_chk, n_err, fall_t.size(), n_spk(PKT_BLK), n_spk(PKT_REC),
             tels.size(), reps.size(), n_bytes);
    $finish;
  endtask

  // ---------------------------------------------------------------------------------------
  // cases
  // ---------------------------------------------------------------------------------------
  initial begin : cases
    realtime t_d, t_off, t_b;
    logic [31:0] v;
    logic [7:0] st;
    spk_t b;
    int it, k_lo, k_hi;
    if (!$value$plusargs("CASE=%s", case_id)) case_id = "B1";

    case (case_id)
      "REG": begin
        boot(0);
        foreach (RA[i]) begin rd(RA[i], v); chk(v == RR[i], $sformatf("reset %h = %0d, expected %0d", RA[i], v, RR[i])); end
        for (int a = 8'h6C; a <= 8'h6E; a++) begin rd(a, v); chk(v == 0, $sformatf("reset %h = %h", a, v)); end
        wr(A_NODE_ID, 32'h1A5); rd(A_NODE_ID, v); chk(v == 32'hA5, "NODE_ID mask");
        cmd(OP_WRITE, A_PSTATUS, 1, st, v); chk(st == RS_READ_ONLY && v == 0, "PSTATUS write not refused");
        rd(A_ID, v); chk(v == RST_ID, "ID");
        chk(n_spk(PKT_BLK) + n_spk(PKT_REC) == 0 && relay_en, "CONSUMER: short packet or trip");
      end

      "B1", "B3", "B4", "B4b", "B7": begin
        boot(1);
        if (case_id == "B4b") wr(A_BLK_HOLD_MS, 50);
        fault_on = 1;
        wait_q(det_t, 1, 50ms, "detection");
        t_d = det_t[0];
        case (case_id)
          "B3": begin #(t_d + 150ms - $realtime); block_in(); end
          "B4", "B4b": begin #(t_d + 30ms - $realtime); block_in(); end
          "B7": begin #(t_d + 30ms - $realtime); block_in(1); end
          default: ;
        endcase
        wait_q(fall_t, 1, 1.2s, "trip");
        #(60ms);
        if (case_id == "B4") chk_trip_at(t_d, 1000.0); else chk_trip_at(t_d, 100.0);
        chk(dut.state == ST_LOCKOUT && dut.first_fault == FC_IOC, "not LOCKOUT with IOC");
        chk_blk0(t_d);
        case (case_id)
          "B1": begin
            chk(n_spk(PKT_BLK) == 3, $sformatf("%0d BLK, expected 3 (0, 50, 100 ms)", n_spk(PKT_BLK)));
            for (int k = 1; k < 3 && k < n_spk(PKT_BLK); k++) begin
              b = nth_spk(PKT_BLK, k);
              chk(b.t - t_d >= k * 50ms - 1us && b.t - t_d <= k * 50ms + LAT_MAX,
                  $sformatf("BLK %0d at %s", k, ms(b.t - t_d)));
              chk(b.b3 == 8'(k) && b.b4[BF_REFRESH] && b.b4[BF_IOC], $sformatf("BLK %0d BSEQ %0d FLAGS %h", k, b.b3, b.b4));
            end
            chk_rec(0, 8'h0A, 8'h01);
            chk(tels.size() > 0 && tels[$].b[31][STB_EVENT] && tels[$].t0 > fall_t[0], "no event telemetry after the trip");
            chk_pstatus(TP_WAIT, 1, 0);
          end
          "B3": begin
            rd(A_BLK_CNT, v); chk(v[15:0] == 1, $sformatf("BLK_CNT rx %0d", v[15:0]));
            chk_rec(0, 8'h0A, 8'h01);
            chk(fall_t.size() == 1, "late block changed the relay");
          end
          "B4": begin
            chk(brx_t.size() == 1 && fall_t[0] - brx_t[0] > 500ms, "trip at the block expiry");
            chk_rec(0, 8'h1B, 8'h01);
          end
          "B4b": chk_rec(0, 8'h1A, 8'h01);
          "B7": begin
            rd(A_CMD_ERR, v); chk(v == 1, $sformatf("CMD_ERR %0d", v));
            rd(A_BLK_ERR, v); chk(v == 1, $sformatf("BLK_ERR %0d", v));
            rd(A_BLK_CNT, v); chk(v[15:0] == 0, $sformatf("BLK_CNT rx %0d", v[15:0]));
            chk(brx_t.size() == 0, "bad-CRC block accepted");
            chk_rec(0, 8'h0A, 8'h01);
          end
          default: ;
        endcase
      end

      "B2", "B9a": begin
        boot(1);
        sag_with_fault = (case_id == "B9a");
        fault_on = 1;
        wait_q(det_t, 1, 50ms, "detection");
        t_d = det_t[0];
        fork
          blocks_from(t_d);
          wait_q(fall_t, 1, 1.2s, "trip");
        join_any
        disable fork;
        #(60ms);
        chk_trip_at(t_d, 1000.0);
        chk(dut.first_fault == FC_IOC, $sformatf("first fault %0d, expected IOC", dut.first_fault));
        chk_rec(0, 8'h1B, 8'h01);
        chk_pstatus(TP_BACKUP, 1, 1);
        rd(A_BLK_CNT, v);
        chk(v[15:0] >= 19, $sformatf("BLK_CNT rx %0d", v[15:0]));
        if (case_id == "B9a") chk(uv_req_seen, "UV condition never present (sag too small)");
      end

      "B5": begin
        boot(1);
        fault_on = 1;
        wait_q(det_t, 1, 50ms, "detection");
        t_d = det_t[0];
        #(t_d + 20ms - $realtime);
        fault_on = 0; t_off = $realtime;
        #(300ms);
        chk(fall_t.size() == 0 && relay_en, "tripped after the overcurrent cleared");
        chk(ep_end_t.size() == 1 && ep_end_t[0] - t_off <= 61ms, "episode not cancelled within 2 blocks + OC_DROP_MS");
        if (ep_end_t.size() == 1) $display("%s: cancel %s after the fault current stopped", case_id, ms(ep_end_t[0] - t_off));
        chk(n_spk(PKT_BLK) inside {[1:2]} && n_spk(PKT_REC) == 0, $sformatf("%0d BLK, %0d REC", n_spk(PKT_BLK), n_spk(PKT_REC)));
        chk_blk0(t_d);
        rd(A_PSTATUS, v); chk(v[9] == 0 && v[18:16] == 0, $sformatf("PSTATUS %h after the cancel", v));
      end

      "B6": begin
        boot(1);
        i_fault = 10.0;                                      // 14.1 A peak > IOC_ABS_THR 12.374 A
        while (fabs($sin(2.0 * PI * 50.0 * ($realtime / 1s))) < 0.97) #(10us);
        fault_on = 1;                                        // near a peak: both IOC samples above the limit
        wait_q(det_t, 1, 50ms, "detection");
        t_d = det_t[0];
        #(60ms);
        chk(fall_t.size() == 1 && fall_t[0] == t_d, "gross fault did not trip in the detection clock");
        chk(ioc_t.size() > 0 && t_d - ioc_t[0] == T_CLK, "detection not one clock after the IOC request (as CONSUMER)");
        chk_blk0(t_d);
        b = nth_spk(PKT_BLK, 0);
        chk(b.b4[BF_ABS], $sformatf("BLK FLAGS %h without ABS", b.b4));
        chk(tels.size() > 0 && tels[$].b[31][STB_EVENT] && tels[$].t0 > b.t, "event telemetry not after the BLK");
        chk_rec(0, 8'h0C, 8'h01);
      end

      "B8": begin
        boot(0);
        wr(A_PCTRL, 3);                                      // OC_RECLOSE_EN: no effect in CONSUMER
        block_in();
        #(1ms);
        rd(A_BLK_CNT, v); chk(v[15:0] == 1, "block not counted");
        rd(A_PSTATUS, v); chk(v[10] == 0 && v[8] == 0, $sformatf("CONSUMER PSTATUS %h: block valid or POLE", v));
        fault_on = 1;
        wait_q(fall_t, 1, 50ms, "trip");
        #(60ms);
        chk(ioc_t.size() > 0 && fall_t[0] - ioc_t[0] == T_CLK, "trip not one clock after the IOC request");
        // 2nd consecutive sample above IOC_THR, TB side, +-30 mA for rounding and the DC estimate ripple
        k_lo = -1; k_hi = -1;
        for (int i = 1; i < smp_ia.size(); i++) begin
          if (k_lo < 0 && fabs(smp_ia[i]) > IOC_MA - 30.0 && fabs(smp_ia[i-1]) > IOC_MA - 30.0) k_lo = i;
          if (k_hi < 0 && fabs(smp_ia[i]) > IOC_MA + 30.0 && fabs(smp_ia[i-1]) > IOC_MA + 30.0) k_hi = i;
        end
        chk(k_lo >= 0 && k_hi >= 0 && fall_t[0] > smp_t[k_lo] && fall_t[0] < smp_t[k_hi] + 10us,
            $sformatf("trip at %s, 2nd sample above IOC_THR ended between %s and %s", ms(fall_t[0]), ms(smp_t[k_lo]),
                      ms(smp_t[k_hi])));
        if (k_lo >= 0) $display("%s: CONSUMER trip %0.2f us after the end of the 2nd frame above IOC_THR", case_id,
                                (fall_t[0] - smp_t[k_lo]) / 1us);
        chk(dut.state == ST_LOCKOUT && dut.first_fault == FC_IOC && det_t.size() == 0, "CONSUMER: not LOCKOUT / episode");
        chk(n_spk(PKT_BLK) + n_spk(PKT_REC) == 0, "CONSUMER sent BLK/REC");
        rd(A_PSTATUS, v); chk(v[18:16] == TP_INSTANT && v[19] == 0, $sformatf("CONSUMER PSTATUS %h", v));
      end

      "B9b": begin
        boot(1);
        sag_on = 1; t_off = $realtime;
        wait_q(fall_t, 1, 400ms, "UV trip");
        #(20ms);
        // UV_DLY = 5 block ends: 4-5 blocks after a sag that starts inside a block (as v0.5, T07)
        chk(fall_t[0] - t_off >= 80ms && fall_t[0] - t_off <= 125ms, $sformatf("UV trip %s after the sag", ms(fall_t[0] - t_off)));
        chk(dut.state == ST_TRIP_AR && dut.first_fault == FC_UV, "not TRIP_AR with UV");
        chk(n_spk(PKT_BLK) == 0, "BLK without overcurrent");
        chk_rec(0, 8'h00, 8'h04);
      end

      "B9c": begin
        boot(1);
        block_in();
        wait_q(brx_t, 1, 2ms, "block arrival");
        t_b = brx_t[0];
        sag_on = 1;
        wait_q(fall_t, 1, 700ms, "UV trip");
        #(20ms);
        chk(fall_t[0] - t_b >= 500ms - 1us && fall_t[0] - t_b <= 500ms + 3 * T_CLK,
            $sformatf("UV trip %s after the block (expected at its expiry, 500 ms)", ms(fall_t[0] - t_b)));
        chk(dut.first_fault == FC_UV, "first fault not UV");
      end

      "B10a": begin
        boot(1);
        wr(A_PCTRL, 3);
        wr(A_RECLOSE_DLY, 10);
        fault_on = 1;
        wait_q(det_t, 1, 50ms, "detection");
        t_d = det_t[0];
        wait_q(fall_t, 4, 3s, "4 trips");
        #(300ms);
        chk(fall_t.size() == 4 && rise_t.size() == 4, $sformatf("%0d trips, %0d closes (expected 4, 1 + 3)", fall_t.size(), rise_t.size()));
        chk_trip_at(t_d, 100.0);
        for (int k = 1; k < 4 && k < fall_t.size(); k++) begin
          chk(rise_t[k] - fall_t[k-1] >= 200ms, $sformatf("dead time %0d = %s < RECLOSE_DLY", k, ms(rise_t[k] - fall_t[k-1])));
          chk(fall_t[k] - rise_t[k] <= 15ms, $sformatf("re-trip %0d %s after the reclose (not instant)", k, ms(fall_t[k] - rise_t[k])));
          $display("%s: reclose %0d after %s dead time, re-trip %s later", case_id, k, ms(rise_t[k] - fall_t[k-1]),
                   ms(fall_t[k] - rise_t[k]));
        end
        chk(trip_path.size() == 4 && trip_path[0] == TP_WAIT && trip_path[1] == TP_INSTANT && trip_path[2] == TP_INSTANT &&
            trip_path[3] == TP_INSTANT, "trip paths");
        chk(dut.state == ST_LOCKOUT && dut.rc == 3 && dut.first_fault == FC_IOC, "not LOCKOUT, rc 3, IOC");
        for (int k = 0; k < 4; k++) chk_rec(k, (k == 0) ? 8'h0A : 8'h09, {4'(k), 4'h1});
        // manual re-arm still clears the lockout
        fault_on = 0;
        wr(A_CMD, 1 << CMD_REARM);
        #(10ms);
        chk(dut.state == ST_WAIT_V && dut.rc == 0, "re-arm did not clear the lockout");
      end

      "B10b": begin
        boot(1);
        wr(A_PCTRL, 3);
        wr(A_RECLOSE_DLY, 10);
        fault_on = 1;
        wait_q(det_t, 1, 50ms, "detection");
        t_d = det_t[0];
        wait_q(fall_t, 1, 150ms, "trip");
        fault_on = 0;
        wait_q(rise_t, 2, 500ms, "reclose");
        #(1000ms);
        chk(relay_en && fall_t.size() == 1 && dut.rc == 1 && dut.state == ST_CLOSED, "transient fault: not closed with rc 1");
        chk_trip_at(t_d, 100.0);
        fault_on = 1;                                        // after the post-close window
        wait_q(det_t, 2, 50ms, "second detection");
        wait_q(fall_t, 2, 150ms, "second trip");
        #(20ms);
        chk_trip_at(det_t[1], 100.0, 1);
        chk(trip_path.size() == 2 && trip_path[1] == TP_WAIT && dut.state == ST_TRIP_AR, "after the PCW: not T_WAIT / TRIP_AR");
      end

      "B11": begin
        boot(1);
        wr(A_TEL_INT_MS, 0);
        #(5ms);
        e_frame(OP_WRITE, A_CMD, 1 << CMD_TEL_NOW);         // telemetry 1 (after its reply)
        while (dut.u_tel.tx_q != 2'd1) #(1us);               // telemetry 1 on the line
        #(200us);
        e_frame(OP_WRITE, A_CMD, 1 << CMD_TEL_NOW);         // telemetry 2 pending
        e_frame(OP_READ, A_ID, 0);                          // a reply queued
        i_fault = i_load; i_dc = 8.0; fault_on = 1;         // DC step: IOC at the 2nd sample
        wait_q(det_t, 1, 2ms, "detection");
        t_d = det_t[0];
        chk(dut.u_tel.tx_q == 2'd1 && dut.u_tel.tel_req_q && dut.u_tel.rq_n_q != 0,
            "setup: at the detection telemetry 1 not on the line, or telemetry 2 / reply not queued");
        #(20ms);
        chk_blk0(t_d);
        begin
          b = nth_spk(PKT_BLK, 0);
          it = -1;
          foreach (tels[i]) if (tels[i].t0 < b.t && tels[i].t1 > b.t) it = i;
          chk(it >= 0, "BLK not inside a telemetry packet (or that packet broken)");
          chk(tels.size() >= 2 && tels[$].t0 > b.t && reps.size() >= 3 && reps[$].t0 > b.t,
              "queued telemetry / reply not after the BLK");
          if (it >= 0) $display("%s: BLK inserted %0d bytes into telemetry %0d; latency %0.2f us (one byte = %0.2f us)",
                                case_id, $rtoi((b.t - tels[it].t0) / E_BYTE), it, (b.t - t_d) / 1us, E_BYTE / 1us);
        end
      end

      default: chk(0, $sformatf("unknown CASE %s", case_id));
    endcase
    wrap_up();
  end

  initial begin
    #(6s);
    $error("pole_top_tb: timeout");
    $finish;
  end

endmodule
