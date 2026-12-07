// -----------------------------------------------------------------------------
// pole_prot_tb
// pole_prot + trip_fsm + tick_gen at 10 MHz, requests driven directly (the
// fault_detect outputs), every row of SPEC 4.10 at its exact boundary. Times are
// counted in clocks from the detection clock (dut start): one ms = 10 000 clocks,
// a decision may lie up to one us tick (10 clocks) before the nominal time (the
// first us tick after the detection counts a whole us, D39).
// Cases: U1 CONSUMER pass-through (random), U2 T_WAIT + refresh, U3 backup with
// refreshed blocks, U4 block expiry after T_WAIT, U5 expiry before T_WAIT, U6
// block before the detection, U7 late block, U8 cancel + new episode, U9 IOC gaps
// shorter than OC_DROP_MS, U10 gross guard (above / at / clip), U11 IOC_ABS_THR
// vs reference (random), U12 SOC path, U13 T_WAIT 0 and T_BACKUP < T_WAIT, U14
// refresh 0 and hold 0, U15 BLK_EN 0, U16 UV hold-off (episode, block), U17 OC
// reclose shots + stale requests (U1b: CONSUMER never recloses OC), U18 PCW expiry,
// U20 role change mid-episode, U21 POLE outside CLOSED (hard lockout).
// Implements : REQ-22, REQ-31, REQ-32, REQ-34..REQ-38, REQ-40..REQ-42
// -----------------------------------------------------------------------------
module pole_prot_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned CLK_HZ = 10_000_000;
  localparam longint      MS     = 10_000;                 // clocks per ms
  localparam longint      US     = 10;                     // clocks per us

  logic clk = 1'b0, rst_n = 1'b0;
  always #50 clk = ~clk;

  logic tick_us, tick_ms;
  tick_gen #(.CLK_HZ(CLK_HZ)) u_tick (.clk, .rst_n, .tick_us, .tick_ms);

  // registers and inputs
  logic                   role_pole = 1'b1, blk_en = 1'b1, oc_reclose_en = 1'b0;
  logic [W_MS-1:0]        t_wait_ms, t_backup_ms, blk_hold_ms, blk_refresh_ms, pcw_ms, oc_drop_ms;
  logic [W_K-1:0]         ioc_abs_k;
  logic [1:0]             oc_en = 2'b11;
  logic                   ia_valid = 1'b0, clip_ia = 1'b0;
  logic signed [CAL_W-1:0] c_ia = '0;
  logic [IOC_THR_W-1:0]   ioc_thr = IOC_THR_W'(IOC_THR_RST);
  logic [4:0]             req_lo = '0;                     // IOC..OV
  logic [N_FAULT-1:0]     req, req_fsm, latch;
  logic                   blk_rx = 1'b0;
  logic [7:0]             blk_src = 8'h00;
  logic                   oc_ar, blk_tx_req, rec_tx_req;
  logic [7:0]             blk_flags, rec_byte, last_src;
  logic [N_PST-1:0]       pst;
  // trip_fsm
  logic                   auto_reclose = 1'b1, link_ok = 1'b1, win_done = 1'b0, blk_done = 1'b0, v_healthy = 1'b1;
  logic [W_START_DLY-1:0] start_dly = 16'd1;
  logic [W_RECLOSE_DLY-1:0] reclose_dly = 16'd2;
  logic [RC_W-1:0]        reclose_max = 4'd3;
  logic                   rearm = 1'b0, force_trip = 1'b0;
  trip_state_t            state;
  logic                   relay_closed, relay_en, trip_led, trip_evt;
  fault_code_t            first_fault;
  logic [RC_W-1:0]        rc;

  assign req = {1'b0, !link_ok && relay_closed, req_lo};

  pole_prot dut (
    .clk, .rst_n, .tick_us, .tick_ms, .role_pole, .blk_en, .oc_reclose_en, .t_wait_ms, .t_backup_ms,
    .blk_hold_ms, .blk_refresh_ms, .pcw_ms, .oc_drop_ms, .ioc_abs_k, .oc_en, .ia_valid, .c_ia, .clip_ia,
    .ioc_thr, .req, .state, .trip_evt, .blk_rx, .blk_src, .req_fsm, .oc_ar, .blk_tx_req, .blk_flags,
    .rec_tx_req, .rec_byte, .pst, .last_src);

  trip_fsm u_fsm (
    .clk, .rst_n, .req(req_fsm), .fault_en(RST_FAULT_EN), .auto_start(1'b1), .auto_reclose, .oc_ar,
    .link_ok, .win_done, .blk_done, .v_healthy, .start_dly, .reclose_dly, .reclose_max, .rearm, .force_trip, .remote_lko(1'b0),
    .state, .relay_closed, .relay_en, .trip_led, .first_fault, .latch, .rc, .trip_evt);

  // ---- monitors (clock counter, detection, BLK, trips) ----
  longint cyc = 0, t_det = -1;
  longint blk_t [$];
  logic [7:0] blk_f [$];
  longint trip_t [$];
  int unsigned trip_ff [$], trip_path [$], trip_rec [$], trip_to [$];
  int unsigned n_rec = 0, n_err = 0, n_chk = 0;
  bit pend_rec = 0;
  longint t_ref;                                           // start of a measured interval

  always @(posedge clk) begin
    cyc++;
    if (rst_n) begin
      if (dut.start) t_det = cyc;
      if (blk_tx_req) begin blk_t.push_back(cyc); blk_f.push_back(blk_flags); end
      if (trip_evt) begin
        trip_t.push_back(cyc); trip_ff.push_back(first_fault); trip_to.push_back(state);
        pend_rec = 1;
      end else if (pend_rec) begin                         // record latched at the trip_evt clock
        trip_rec.push_back(rec_byte); trip_path.push_back(rec_byte[2:0]); pend_rec = 0;
      end
      if (rec_tx_req) n_rec++;
      if (relay_en && state == ST_LOCKOUT) begin $error("relay closed in LOCKOUT"); n_err++; end
    end
  end

  task automatic chk(input bit ok, input string msg);
    n_chk++;
    if (!ok) begin n_err++; $error("%s", msg); end
  endtask

  // a decision at d clocks after the detection, nominal n ms: d in [n ms - 1 us, n ms + 2 clocks]
  task automatic chk_ms(input string what, input longint d, input longint n);
    chk(d >= n * MS - US && d <= n * MS + 2, $sformatf("%s at %0d clocks after detection, expected %0d ms", what, d, n));
  endtask

  task automatic clocks(input longint n);
    repeat (n) @(negedge clk);
  endtask

  task automatic wait_ms(input longint n);
    clocks(n * MS);
  endtask

  task automatic set_defaults();
    role_pole = 1'b1; blk_en = 1'b1; oc_reclose_en = 1'b0; oc_en = 2'b11;
    t_wait_ms = RST_T_WAIT_MS; t_backup_ms = RST_T_BACKUP_MS; blk_hold_ms = RST_BLK_HOLD_MS;
    blk_refresh_ms = RST_BLK_REFRESH_MS; pcw_ms = RST_PCW_MS; oc_drop_ms = RST_OC_DROP_MS;
    ioc_abs_k = RST_IOC_ABS_K; ioc_thr = IOC_THR_W'(IOC_THR_RST);
    req_lo = '0; ia_valid = 0; c_ia = '0; clip_ia = 0; blk_rx = 0; blk_src = 0;
    auto_reclose = 1; link_ok = 1; v_healthy = 1; start_dly = 1; reclose_dly = 2; reclose_max = 3;
    rearm = 0; force_trip = 0; win_done = 0; blk_done = 0;
  endtask

  // reset, then INIT -> WAIT_V -> CLOSED (one window, one healthy block)
  task automatic restart(input string name);
    $display("---- %s", name);
    @(negedge clk);
    rst_n = 1'b0;
    set_defaults();
    clocks(4);
    rst_n = 1'b1;
    blk_t.delete(); blk_f.delete(); trip_t.delete(); trip_ff.delete(); trip_path.delete();
    trip_rec.delete(); trip_to.delete(); n_rec = 0; t_det = -1; pend_rec = 0;
    clocks(20);
    win_done = 1; clocks(1); win_done = 0; clocks(2);
    blk_done = 1; clocks(1); blk_done = 0; clocks(3);
    chk(state == ST_CLOSED && relay_en, $sformatf("%s: relay not CLOSED after start-up (state %0d)", name, state));
  endtask

  task automatic healthy_blocks(input int unsigned n);
    repeat (n) begin blk_done = 1; clocks(1); blk_done = 0; clocks(5); end
  endtask

  task automatic block_in(input logic [7:0] src);
    blk_src = src; blk_rx = 1; clocks(1); blk_rx = 0;
  endtask

  // one IA sample: c_ia, clip, IOC request level after it (as fault_detect: same clock)
  task automatic sample(input int c, input bit clip, input bit ioc);
    c_ia = CAL_W'(c); clip_ia = clip; ia_valid = 1; clocks(1);
    ia_valid = 0; req_lo[FB_IOC] = ioc;
  endtask

  function automatic longint since_det(input longint t);
    return t - t_det;
  endfunction

  // ---- cases ----
  initial begin
    set_defaults();
    clocks(5);

    // U1: CONSUMER, random requests pass unchanged (SVA a_consumer_pass) and IOC trips in the same clock
    restart("U1 CONSUMER pass-through");
    role_pole = 1'b0;
    for (int i = 0; i < 20000; i++) begin
      @(negedge clk);
      req_lo = 5'($urandom) & 5'b11010;                    // SOC, UV, OV toggling; IOC below
      blk_rx = ($urandom_range(0, 99) == 0);
      chk(req_fsm == req, "U1: req_fsm != req");
      if (state != ST_CLOSED) break;
    end
    restart("U1b CONSUMER IOC trips at once, no BLK");
    role_pole = 1'b0;
    oc_reclose_en = 1'b1;                                  // REQ-22: no effect in CONSUMER
    @(negedge clk); req_lo[FB_IOC] = 1;
    @(negedge clk);
    chk(state == ST_LOCKOUT && !relay_en, "U1b: CONSUMER IOC did not lock out in one clock");
    clocks(10);
    chk(blk_t.size() == 0 && n_rec == 0, "U1b: BLK/REC issued in CONSUMER");
    chk(trip_path.size() == 1 && trip_path[0] == TP_INSTANT, "U1b: path not INSTANT");

    // U2: no block: BLK at detection (flags IOC), refresh 50, 100; trip at T_WAIT
    restart("U2 T_WAIT");
    req_lo[FB_IOC] = 1;
    wait_ms(150);
    chk(trip_t.size() == 1, $sformatf("U2: %0d trips", trip_t.size()));
    chk_ms("U2 trip", since_det(trip_t[0]) - 1, 100);
    chk(blk_t.size() == 3, $sformatf("U2: %0d BLK issued, expected 3 (0, 50, 100 ms)", blk_t.size()));
    if (blk_t.size() == 3) begin
      chk(since_det(blk_t[0]) == 1, "U2: first BLK not 1 clock after the detection");
      chk(blk_f[0] == 8'h01 && blk_f[1] == 8'h09, $sformatf("U2: BLK flags %h %h", blk_f[0], blk_f[1]));
      chk_ms("U2 refresh 1", since_det(blk_t[1]) - 1, 50);
      chk_ms("U2 refresh 2", since_det(blk_t[2]) - 1, 100);
    end
    chk(first_fault == FC_IOC && state == ST_LOCKOUT, "U2: not LOCKOUT with IOC");
    chk(trip_rec.size() == 1 && trip_rec[0] == 8'h0A, $sformatf("U2: record %h, expected 0A (T_WAIT, BLK)", trip_rec[0]));
    chk(n_rec == 1, "U2: REC not issued once");

    // U3: block at 30 ms, refreshed every 50 ms: no trip at T_WAIT, trip at T_BACKUP
    restart("U3 backup");
    req_lo[FB_IOC] = 1;
    clocks(1);
    wait_ms(30); block_in(8'h21);
    for (int k = 0; k < 22 && trip_t.size() == 0; k++) begin
      chk(k > 0 || pst[PST_BV], "U3: block not valid");
      wait_ms(50); block_in(8'h21);
      if (k == 1) chk(pst[PST_BK] && relay_en, "U3: not in backup mode / tripped at T_WAIT");
    end
    chk(trip_t.size() == 1, "U3: no single trip");
    if (trip_t.size() == 1) chk_ms("U3 trip", since_det(trip_t[0]) - 1, 1000);
    chk(trip_rec.size() == 1 && trip_rec[0] == 8'h1B, $sformatf("U3: record %h, expected 1B", trip_rec[0]));
    chk(last_src == 8'h21, "U3: last_src");

    // U4: one block at 30 ms (expires 530 ms), backup entered at 100 ms: trip at 1000 ms
    restart("U4 expiry after T_WAIT");
    req_lo[FB_IOC] = 1;
    clocks(1);
    wait_ms(30); block_in(8'h22);
    t_ref = cyc;
    wait (!pst[PST_BV]);
    chk((cyc - t_ref) >= 500 * MS - US && (cyc - t_ref) <= 500 * MS + 2,
        $sformatf("U4: block valid for %0d clocks", cyc - t_ref));
    chk(relay_en && pst[PST_BK], "U4: tripped at block expiry");
    wait_ms(500);
    chk(trip_t.size() == 1, "U4: no trip");
    if (trip_t.size() == 1) chk_ms("U4 trip", since_det(trip_t[0]) - 1, 1000);
    chk(trip_path.size() == 1 && trip_path[0] == TP_BACKUP, "U4: path not BACKUP");

    // U5: hold 50 ms: block 30-80 ms, gone at T_WAIT -> trip at T_WAIT, block seen
    restart("U5 expiry before T_WAIT");
    blk_hold_ms = 16'd50;
    req_lo[FB_IOC] = 1;
    clocks(1);
    wait_ms(30); block_in(8'h23);
    wait_ms(100);
    chk(trip_t.size() == 1, "U5: no trip");
    if (trip_t.size() == 1) chk_ms("U5 trip", since_det(trip_t[0]) - 1, 100);
    chk(trip_rec.size() == 1 && trip_rec[0] == 8'h1A, $sformatf("U5: record %h, expected 1A", trip_rec[0]));

    // U6: block 20 ms before the detection, valid at T_WAIT -> backup
    restart("U6 block before the detection");
    block_in(8'h24);
    wait_ms(20);
    req_lo[FB_IOC] = 1;
    wait_ms(1010);
    chk(trip_t.size() == 1, "U6: no trip");
    if (trip_t.size() == 1) chk_ms("U6 trip", since_det(trip_t[0]) - 1, 1000);

    // U7: first block at 150 ms: trip already at 100 ms, record block-seen 0
    restart("U7 late block");
    req_lo[FB_IOC] = 1;
    clocks(1);
    wait_ms(150); block_in(8'h25);
    clocks(10);
    chk(trip_t.size() == 1 && state == ST_LOCKOUT, "U7: not one trip");
    if (trip_t.size() == 1) chk_ms("U7 trip", since_det(trip_t[0]) - 1, 100);
    chk(trip_rec.size() == 1 && trip_rec[0] == 8'h0A, $sformatf("U7: record %h, expected 0A", trip_rec[0]));

    // U8: OC for 50 ms: BLK at 0 and 50, cancel 19-20 ms after, no trip; new episode restarts el
    restart("U8 cancel");
    req_lo[FB_IOC] = 1;
    clocks(1);
    wait_ms(50); clocks(5);
    req_lo[FB_IOC] = 0; t_ref = cyc;
    wait (!pst[PST_EP]);
    chk((cyc - t_ref) > 19 * MS && (cyc - t_ref) <= 20 * MS + 2, $sformatf("U8: cancel %0d clocks after OC", cyc - t_ref));
    wait_ms(200);
    chk(trip_t.size() == 0 && relay_en, "U8: tripped");
    chk(blk_t.size() == 2, $sformatf("U8: %0d BLK, expected 2", blk_t.size()));
    req_lo[FB_IOC] = 1;
    wait_ms(120);
    chk(trip_t.size() == 1, "U8: second episode did not trip");
    if (trip_t.size() == 1) chk_ms("U8 second episode trip", since_det(trip_t[0]) - 1, 100);

    // U9: IOC request 2 ms on / 8 ms off (half-cycle peaks): one episode, trip at 100 ms
    restart("U9 IOC gaps");
    fork
      begin : toggle
        forever begin req_lo[FB_IOC] = 1; clocks(2 * MS); req_lo[FB_IOC] = 0; clocks(8 * MS); end
      end
      begin wait_ms(130); disable toggle; end
    join
    req_lo[FB_IOC] = 0;
    chk(trip_t.size() == 1, "U9: no trip");
    if (trip_t.size() == 1) chk_ms("U9 trip", since_det(trip_t[0]) - 1, 100);

    // U10: gross: |c_ia| = 12375 > 12374 -> trip in the detection clock, BLK flag ABS
    restart("U10 gross");
    sample(12374, 0, 1);                                   // at the limit: not gross
    clocks(1);
    chk(relay_en, "U10: tripped at |c_ia| = IOC_ABS_THR");
    sample(-12375, 0, 1);
    chk(state == ST_LOCKOUT || state == ST_CLOSED, "U10");
    clocks(1);
    chk(!relay_en, "U10: no immediate trip above IOC_ABS_THR");
    clocks(5);
    chk(trip_t.size() == 1, "U10: not one trip");
    chk(trip_path.size() == 1 && trip_path[0] == TP_ABS, "U10: path not ABS");
    chk(blk_t.size() >= 1, "U10: no BLK on a gross fault");
    restart("U10b gross by clip");
    sample(100, 1, 1);
    clocks(1);
    chk(!relay_en, "U10b: clipped IA sample did not trip at once");
    clocks(5);
    chk(blk_t.size() == 1 && blk_f[0] == 8'h05, $sformatf("U10b: BLK flags %h, expected 05", blk_f[0]));

    // U11: IOC_ABS_THR = (IOC_THR * IOC_ABS_K) >> 12, random operands
    restart("U11 IOC_ABS_THR");
    for (int i = 0; i < 400; i++) begin
      longint unsigned a, k;
      a = (i < 4) ? ((i % 2) ? (1 << IOC_THR_W) - 1 : 0) : $urandom_range(0, (1 << IOC_THR_W) - 1);
      k = (i < 4) ? ((i < 2) ? 16'hFFFF : 0) : $urandom_range(0, 16'hFFFF);
      @(negedge clk); ioc_thr = a; ioc_abs_k = k;
      clocks(40);
      chk(dut.abs_thr_q == ((a * k) >> Q12), $sformatf("U11: %0d * %0d -> %0d, expected %0d", a, k,
          dut.abs_thr_q, (a * k) >> Q12));
    end

    // U12: SOC only -> first fault SOC at T_WAIT, BLK flags SOC
    restart("U12 SOC");
    req_lo[FB_SOC] = 1;
    wait_ms(110);
    chk(trip_t.size() == 1 && trip_ff[0] == FC_SOC, "U12: no SOC trip");
    if (trip_t.size() == 1) chk_ms("U12 trip", since_det(trip_t[0]) - 1, 100);
    chk(blk_f.size() > 0 && blk_f[0] == 8'h02, "U12: BLK flags");

    // U13: T_WAIT 0 -> trip in the detection clock; T_BACKUP 40 < T_WAIT 100 -> trip at 40, BACKUP
    restart("U13 T_WAIT 0");
    t_wait_ms = 0;
    req_lo[FB_IOC] = 1;
    clocks(3);
    chk(trip_t.size() == 1 && since_det(trip_t[0]) == 1, "U13: T_WAIT 0 did not trip at the detection");
    chk(blk_t.size() == 1, "U13: no BLK");
    restart("U13b T_BACKUP < T_WAIT");
    t_backup_ms = 40;
    req_lo[FB_IOC] = 1;
    wait_ms(50);
    chk(trip_t.size() == 1, "U13b: no trip");
    if (trip_t.size() == 1) chk_ms("U13b trip", since_det(trip_t[0]) - 1, 40);
    chk(trip_path.size() == 1 && trip_path[0] == TP_BACKUP, "U13b: path");

    // U14: refresh 0 -> one BLK; hold 0 -> block never valid
    restart("U14 refresh 0, hold 0");
    blk_refresh_ms = 0; blk_hold_ms = 0;
    req_lo[FB_IOC] = 1;
    wait_ms(30); block_in(8'h26);
    clocks(2);
    chk(!pst[PST_BV], "U14: block valid with BLK_HOLD_MS 0");
    wait_ms(80);
    chk(blk_t.size() == 1, $sformatf("U14: %0d BLK with refresh 0", blk_t.size()));
    chk(trip_t.size() == 1, "U14: no trip at T_WAIT");

    // U15: BLK_EN 0 -> no BLK, block ignored, trip at T_WAIT
    restart("U15 BLK_EN 0");
    blk_en = 0;
    req_lo[FB_IOC] = 1;
    clocks(1);
    wait_ms(30); block_in(8'h27);
    wait_ms(80);
    chk(blk_t.size() == 0, "U15: BLK with BLK_EN 0");
    chk(trip_t.size() == 1, "U15: no trip");
    if (trip_t.size() == 1) chk_ms("U15 trip", since_det(trip_t[0]) - 1, 100);
    chk(trip_rec[0] == 8'h02, $sformatf("U15: record %h, expected 02", trip_rec[0]));

    // U16: UV hidden while the episode runs, passes after the cancel; then hidden by a block alone
    restart("U16 UV hold-off");
    req_lo[FB_IOC] = 1; req_lo[FB_UV] = 1;
    wait_ms(40);
    chk(relay_en && !req_fsm[FB_UV] && pst[PST_UVH], "U16: UV not held during the episode");
    req_lo[FB_IOC] = 0;
    wait_ms(25);
    chk(!relay_en && trip_t.size() == 1 && trip_ff[0] == FC_UV && state == ST_TRIP_AR,
        "U16: UV did not trip after the episode");
    chk(trip_path.size() == 1 && trip_path[0] == TP_NONE, "U16: UV trip path not NONE");
    restart("U16b UV hold-off by a block");
    block_in(8'h28); req_lo[FB_UV] = 1;
    t_ref = cyc;
    wait (!relay_en);
    chk((cyc - t_ref) >= 500 * MS - US && (cyc - t_ref) <= 500 * MS + 3,
        $sformatf("U16b: UV tripped %0d clocks after the block", cyc - t_ref));

    // U17: OC reclose, persistent fault: T_WAIT, then 3 instant re-trips in the PCW, LOCKOUT
    restart("U17 OC reclose");
    oc_reclose_en = 1;
    req_lo[FB_IOC] = 1;
    for (int shot = 0; shot <= 3; shot++) begin
      wait (!relay_en);
      clocks(2);
      chk(state == (shot < 3 ? ST_TRIP_AR : ST_LOCKOUT), $sformatf("U17: state %0d after trip %0d", state, shot));
      clocks(1500); req_lo[FB_IOC] = 0;                    // stale IOC 150 us after the trip
      req_lo[FB_SOC] = 1; clocks(2 * MS); req_lo[FB_SOC] = 0;   // stale SOC until the block end
      chk(state == (shot < 3 ? ST_TRIP_AR : ST_LOCKOUT), $sformatf("U17: stale requests changed state %0d", state));
      if (shot == 3) break;
      healthy_blocks(2);                                   // RECLOSE_DLY block ends: not enough for OC (D48)
      chk(state == ST_TRIP_AR, "U17: OC reclosed after RECLOSE_DLY block ends (needs + 1)");
      healthy_blocks(1);
      chk(state == ST_CLOSED && relay_en && rc == RC_W'(shot + 1), $sformatf("U17: no reclose %0d (rc %0d)", shot, rc));
      chk(pst[PST_PCW], "U17: PCW not open after the reclose");
      clocks(3125);                                        // 2nd sample above IOC_THR after the close
      req_lo[FB_IOC] = 1;
      clocks(2);
      chk(!relay_en, $sformatf("U17: re-trip %0d in the PCW not instant", shot + 1));
    end
    chk(trip_path.size() == 4 && trip_path[0] == TP_WAIT && trip_path[1] == TP_INSTANT &&
        trip_path[3] == TP_INSTANT, "U17: paths");
    chk(first_fault == FC_IOC && rc == 3, "U17: first fault / rc");
    req_lo = '0;
    rearm = 1; clocks(1); rearm = 0; clocks(2);
    chk(state == ST_WAIT_V && rc == 0, "U17: re-arm did not clear LOCKOUT");

    // U18: after the PCW (500 ms) an OC uses T_WAIT again
    restart("U18 PCW expiry");
    oc_reclose_en = 1;
    req_lo[FB_IOC] = 1;
    wait (!relay_en);
    clocks(2); req_lo[FB_IOC] = 0;
    wait_ms(30);
    healthy_blocks(3);
    chk(state == ST_CLOSED && pst[PST_PCW], "U18: no reclose");
    t_ref = cyc;
    wait (!pst[PST_PCW]);
    chk((cyc - t_ref) > 499 * MS - 40 && (cyc - t_ref) <= 500 * MS + 2, $sformatf("U18: PCW %0d clocks", cyc - t_ref));
    clocks(10);
    req_lo[FB_IOC] = 1;
    wait_ms(105);
    chk(trip_t.size() == 2, "U18: second trip missing");
    if (trip_t.size() == 2) chk_ms("U18 trip after PCW", since_det(trip_t[1]) - 1, 100);
    chk(trip_path.size() == 2 && trip_path[1] == TP_WAIT, "U18: path not T_WAIT");

    // U20: role change mid-episode: episode cleared, pass-through at once
    restart("U20 role change");
    req_lo[FB_IOC] = 1;
    wait_ms(30);
    chk(relay_en && pst[PST_EP], "U20: episode not running");
    role_pole = 0;
    clocks(2);
    chk(!relay_en && !pst[PST_EP], "U20: CONSUMER did not trip at once");

    // U21: POLE, IOC in WAIT_V passes through (hard -> LOCKOUT, D40)
    restart("U21 POLE outside CLOSED");
    rearm = 0; force_trip = 1; clocks(1); force_trip = 0; clocks(2);
    rearm = 1; clocks(1); rearm = 0; clocks(2);
    chk(state == ST_WAIT_V, "U21: not WAIT_V");
    req_lo[FB_IOC] = 1;
    clocks(2);
    chk(state == ST_LOCKOUT && first_fault == FC_IOC, "U21: IOC in WAIT_V did not lock out");

    $display("%s pole_prot_tb: %0d checks, %0d errors (U1-U21)", (n_err == 0) ? "PASS" : "FAIL", n_chk, n_err);
    $finish;
  end

  // SPEC 4.10 / REQ-35, REQ-20: a block never suppresses the backup trip; relay open in LOCKOUT
  a_lockout_open: assert property (@(posedge clk) disable iff (!rst_n) state == ST_LOCKOUT |-> !relay_en)
    else $error("relay closed in LOCKOUT");                                              // REQ-20
  a_backup_opens: assert property (@(posedge clk) disable iff (!rst_n)
    role_pole && dut.ep_q && state == ST_CLOSED && dut.el_q >= t_backup_ms |=> !relay_en)
    else $error("backup time reached, relay still closed");                              // REQ-35

  initial begin
    #20s;
    $error("pole_prot_tb: timeout");
    $finish;
  end

endmodule
