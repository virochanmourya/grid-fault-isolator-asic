// -----------------------------------------------------------------------------
// prot_fsm_tb
// Unit test of prot_fsm for a LOCKOUT received from the upstream pole (rule of 27 Nov 2026):
//   RULE  a pole that tripped on its own detection (OPENING / LKO_PEND) and then receives a
//         LOCKOUT ACKs it, stays open, and still sends its own LOCKOUT downstream
//   GUARD a pole that only received a LOCKOUT (no own trip) goes LOCKED and never forwards it
// The radio is a stub: every tx_go is logged and answered by tx_done after TXD_US. Received
// messages are driven directly (msg_valid). Pole 3 of a line: up_pole 2, dn_pole 4, turn 3 of
// 5, one round: W = 4 + 5 x 8 = 44 ms, LOCKOUT offset 3 x IFS_TURN_FSK_US after OPENING.
//   T1  RULE, LOCKOUT in OPENING
//   T2  RULE, LOCKOUT in LKO_PEND before the own LOCKOUT
//   T3  RULE, LOCKOUT in LKO_PEND while waiting for the own ACK, then a duplicate (OK_DUP)
//   T4  own trip completed (LOCKED), then a new LOCKOUT: ACK, cause stays SEL, nothing sent
//   T5  backup trip (OPENING, cause BACKUP) + LOCKOUT: ACK, LOCKED, no LOCKOUT (backup never sends)
//   T6  end-of-line pole (dn_en 0) tripped + LOCKOUT: ACK, LOCKED, no LOCKOUT
//   T7  GUARD, LOCKOUT in ARMED
//   T8  GUARD, LOCKOUT in BLOCKED (own detection, blocked by downstream, no own trip)
//   T9  GUARD, LOCKOUT in FAULT_WIN (own detection, decision pending)
//   T10 GUARD, LOCKOUT in BOOT_OPEN
//   T11 PINNED: late detection (skew above the sweep threshold): pole still in its window, its fault current
//       already gone (the upstream pole opened), then the upstream LOCKOUT: LOCKED, no decision, nothing forwarded
// In every GUARD case the pole must stay LOCKED and send no LOCKOUT for 300 ms.
// Results: $RES_DIR/prot_fsm_tb.txt (RTL-SIM).
// -----------------------------------------------------------------------------
module prot_fsm_tb #(parameter int CLK_HZ = 4_000_000);   // 1 Dec 2026: CLK_HZ a parameter (chip: 25 MHz)

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam int TXD_US = 3200;                      // stub: tx_go -> tx_done (about an 8-byte FSK frame)
  localparam logic [2:0] Q_BOOT_OPEN = 3'd0, Q_ARMED = 3'd1, Q_FAULT_WIN = 3'd2, Q_OPENING = 3'd3,
                         Q_LKO_PEND = 3'd4, Q_BLOCKED = 3'd5, Q_LOCKED = 3'd6;
  localparam logic [2:0] K_BLOCK = 3'd0, K_LOCKOUT = 3'd1, K_ACK = 3'd2;
  localparam logic [7:0] UP = 8'd2, DN = 8'd4;
  localparam int TURN = 3;

  logic clk = 1'b0, rst_n = 1'b0;
  always #(1.0e9 / (2.0 * CLK_HZ)) clk = ~clk;          // 125 ns at the default 4 MHz

  logic        dn_en = 1'b1;
  logic        ioc_start = 1'b0, oc_level = 1'b0, rearm = 1'b0;
  logic        tx_done = 1'b0;
  logic        msg_valid = 1'b0, msg_dup = 1'b0;
  logic [4:0]  msg_type = '0;
  logic [7:0]  msg_seq = '0, msg_b6 = '0, msg_b7 = '0;
  logic        relay_close, prof_go, tx_go, f_retx, ev_decide, blk_seen, ev_blk_tx, ev_blk_rx;
  logic        ev_lko_tx, ev_lko_rx, ev_ack_rx, busy;
  logic [1:0]  prof_req;
  logic [2:0]  f_kind, state;
  logic [11:0] f_dst;
  logic [7:0]  f_seq, f_a0, f_a1, evt_id;
  logic [3:0]  f_status, cause, lko_st, ack_status, retries;
  logic [19:0] dec_us, ack_us;

  prot_fsm #(.CLK_HZ(CLK_HZ)) dut (
    .clk(clk), .rst_n(rst_n),
    .up_pole(UP), .dn_pole(DN), .dn_en(dn_en), .turn(4'(TURN)), .n_turns(4'd5), .rounds(2'd1),
    .t0_us(16'd4000), .slot_us(16'd8000), .t_bk_us(20'd100000), .t_drop_us(16'd20000),
    .t_open_us(16'd15000), .t_ack_to_us(16'd15000), .t_ack_dly_us(16'd1000), .n_retry(4'd3),
    .gross_ovr(1'b0), .prof_win(PROF_FSK), .prof_msg(PROF_FSK),
    .ioc_start(ioc_start), .oc_level(oc_level), .gross(1'b0), .open_evid(1'b0), .rearm(rearm),
    .relay_close(relay_close),
    .prof_req(prof_req), .prof_go(prof_go), .prof_cur(PROF_FSK), .radio_ready(1'b1),
    .tx_go(tx_go), .tx_done(tx_done), .tx_err(1'b0),
    .f_kind(f_kind), .f_retx(f_retx), .f_dst(f_dst), .f_seq(f_seq), .f_a0(f_a0), .f_a1(f_a1),
    .f_status(f_status),
    .msg_valid(msg_valid), .msg_type(msg_type), .msg_seq(msg_seq), .msg_dup(msg_dup),
    .msg_b6(msg_b6), .msg_b7(msg_b7),
    .state(state), .ev_decide(ev_decide), .dec_us(dec_us), .cause(cause), .blk_seen(blk_seen),
    .ev_blk_tx(ev_blk_tx), .ev_blk_rx(ev_blk_rx), .ev_lko_tx(ev_lko_tx), .ev_lko_rx(ev_lko_rx),
    .ev_ack_rx(ev_ack_rx), .ack_us(ack_us), .lko_st(lko_st), .ack_status(ack_status),
    .evt_id(evt_id), .retries(retries), .busy(busy));

  // ---- radio stub and frame log ----
  int      n_blk, n_lko, n_ack;
  realtime t_lko [$], t_ack [$], t_lko_done;
  logic [7:0] lko_seq_q [$], ack_seq_q [$], ack_a0_q [$];
  logic [3:0] ack_st_q [$];
  int      txc = 0;
  always @(posedge clk) begin
    tx_done <= 1'b0;
    if (tx_go) begin
      txc = TXD_US * (CLK_HZ / 1_000_000);
      case (f_kind)
        K_BLOCK:   n_blk++;
        K_LOCKOUT: begin
          n_lko++; t_lko.push_back($realtime); lko_seq_q.push_back(f_seq);
          if (f_dst != {DN, 4'h0}) fail($sformatf("LOCKOUT to %03h, expected %03h", f_dst, {DN, 4'h0}));
        end
        K_ACK: begin
          n_ack++; t_ack.push_back($realtime); ack_seq_q.push_back(f_seq); ack_a0_q.push_back(f_a0);
          ack_st_q.push_back(f_status);
          if (f_dst != {UP, 4'h0}) fail($sformatf("ACK to %03h, expected %03h", f_dst, {UP, 4'h0}));
        end
        default: fail($sformatf("unknown frame kind %0d", f_kind));
      endcase
    end else if (txc > 0) begin
      txc--;
      if (txc == 0) begin tx_done <= 1'b1; if (f_kind == K_LOCKOUT) t_lko_done = $realtime; end
    end
  end

  int n_dec = 0;                                     // decisions (ev_decide) since start()
  always @(posedge clk) if (ev_decide) n_dec++;

  // relay watch: once a trip or LOCKOUT opened the pole it must stay open until rearm
  bit watch_open = 0;
  always @(posedge clk) if (watch_open && relay_close) fail("relay closed while it must stay open");

  int errors = 0, fres;
  string res_dir, cur;
  task automatic fail(string m);
    errors++;
    $display("FAIL-CHECK %s: %s", cur, m);
  endtask

  task automatic wait_us(real us);
    #(us * 1.0e3);
  endtask

  task automatic wait_state(logic [2:0] s, real max_us);
    realtime t_end;
    t_end = $realtime + max_us * 1.0e3;
    while (state != s && $realtime < t_end) @(posedge clk);
    if (state != s) fail($sformatf("state %0d not reached in %0.0f us (state %0d)", s, max_us, state));
  endtask

  task automatic wait_lko(int n, real max_us);       // n own LOCKOUT frames sent, then its TxDone
    realtime t_end;
    t_end = $realtime + max_us * 1.0e3;
    while (n_lko < n && $realtime < t_end) @(posedge clk);
    if (n_lko < n) begin fail($sformatf("own LOCKOUT %0d not sent within %0.0f us", n, max_us)); return; end
  endtask

  task automatic wait_lko_done(real max_us);
    realtime t_end;
    t_end = $realtime + max_us * 1.0e3;
    @(posedge clk);
    while (!tx_done && $realtime < t_end) @(posedge clk);
  endtask

  task automatic rx(logic [4:0] typ, logic [7:0] seq, bit dup, logic [7:0] b6, logic [7:0] b7);
    @(posedge clk);
    msg_valid <= 1'b1; msg_type <= typ; msg_seq <= seq; msg_dup <= dup; msg_b6 <= b6; msg_b7 <= b7;
    @(posedge clk);
    msg_valid <= 1'b0;
  endtask

  task automatic rx_lockout(logic [7:0] seq, bit dup);
    rx(T_LOCKOUT, seq, dup, 8'h00, 8'h00);
  endtask

  task automatic rx_ack_for_own(logic [7:0] seq);    // ACK from the downstream pole, LKO_UNVERIFIED
    rx(T_ACK, 8'h50, 1'b0, seq, {4'd11, T_LOCKOUT[3:0]});
  endtask

  task automatic start(string name, bit eol);
    cur = name; watch_open = 0; dn_en = !eol; txc = 0;
    ioc_start = 1'b0; oc_level = 1'b0; rearm = 1'b0;
    rst_n = 1'b0; repeat (8) @(posedge clk); rst_n = 1'b1;
    n_blk = 0; n_lko = 0; n_ack = 0; n_dec = 0;
    t_lko.delete(); t_ack.delete(); lko_seq_q.delete(); ack_seq_q.delete(); ack_a0_q.delete(); ack_st_q.delete();
    repeat (8) @(posedge clk);
  endtask

  task automatic do_rearm();
    @(posedge clk); rearm <= 1'b1; @(posedge clk); rearm <= 1'b0;
    repeat (4) @(posedge clk);
    if (state != Q_ARMED || !relay_close) fail("not ARMED and closed after rearm");
  endtask

  task automatic fault();                             // instantaneous detector + persistent fault
    @(posedge clk); ioc_start <= 1'b1; oc_level <= 1'b1; @(posedge clk); ioc_start <= 1'b0;
  endtask

  // the selective trip of pole 3 (no BLOCK seen) up to OPENING
  task automatic trip_to_opening();
    do_rearm(); fault();
    wait_state(Q_OPENING, 50000.0);
    watch_open = 1;
    if (cause != CAUSE_SEL) fail($sformatf("cause %0d at the trip, expected SEL", cause));
  endtask

  task automatic expect_ack(int idx, logic [7:0] for_seq, logic [3:0] st);
    if (n_ack <= idx) begin fail($sformatf("ACK %0d to the upstream pole not sent", idx)); return; end
    if (ack_a0_q[idx] != for_seq || ack_st_q[idx] != st)
      fail($sformatf("ACK %0d for SEQ %02h status %0d, expected SEQ %02h status %0d", idx, ack_a0_q[idx],
                     ack_st_q[idx], for_seq, st));
  endtask

  task automatic guard_hold(string what);
    realtime t0;
    t0 = $realtime;
    while ($realtime - t0 < 300.0e6) begin
      @(posedge clk);
      if (state != Q_LOCKED) begin fail($sformatf("%s: left LOCKED (state %0d)", what, state)); break; end
    end
    if (n_lko != 0) fail($sformatf("%s: %0d LOCKOUT frame(s) sent; a pole without its own trip must not forward", what, n_lko));
    if (cause != CAUSE_LKO_RX) fail($sformatf("%s: cause %0d, expected LKO_RX", what, cause));
  endtask

  task automatic report(string res);
    $fdisplay(fres, "RTL-SIM %-58s | %s", cur, res);
    $display("%s: %s", cur, res);
  endtask

  // sim-time watchdog: ends the run with $fatal (counted as a failure by run_xsim.sh); +WATCHDOG_S=<s> overrides
  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 20.0e9 / 1.0e9;
    #(wd_s * 1.0e9);
    $fatal(1, "prot_fsm_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    realtime t_pend, t_rx;
    int e0;
    if (!$value$plusargs("RES_DIR=%s", res_dir)) res_dir = ".";
    begin
      string fname;                      // if/else, not ?: (xsim drops res_dir in a ?: of two $sformatf)
      if (CLK_HZ == 4_000_000) fname = $sformatf("%s/prot_fsm_tb.txt", res_dir);
      else                     fname = $sformatf("%s/prot_fsm_tb_%0dMHz.txt", res_dir, CLK_HZ / 1_000_000);
      fres = $fopen(fname, "w");
    end
    $fdisplay(fres, "# prot_fsm_tb (RTL-SIM): LOCKOUT received from the upstream pole, per state. Pole 3: up 2, dn 4,");
    $fdisplay(fres, "# turn %0d of 5, W 44 ms, t_open 15 ms, LOCKOUT offset %0d ms (turn x IFS_TURN_FSK_US), ACK delay 1 ms,", TURN, TURN * IFS_TURN_FSK_US / 1000);
    $fdisplay(fres, "# radio stub: tx_done %0d us after tx_go. Times from the event named in each line.", TXD_US);

    // T1 RULE: LOCKOUT in OPENING
    e0 = errors;
    start("T1 RULE: tripped pole gets LOCKOUT in OPENING", 0);
    trip_to_opening();
    wait_us(5000.0);
    t_rx = $realtime; rx_lockout(8'h21, 1'b0);
    wait_us(10.0);
    if (state != Q_OPENING) fail($sformatf("state %0d after the LOCKOUT, expected OPENING (kept)", state));
    if (cause != CAUSE_SEL) fail($sformatf("cause %0d after the LOCKOUT, expected SEL", cause));
    wait_state(Q_LKO_PEND, 15000.0); t_pend = $realtime;
    expect_ack(0, 8'h21, 4'd11);
    wait_lko(1, 60000.0);
    if (($realtime - t_pend) / 1.0e3 < TURN * IFS_TURN_FSK_US - 5 || ($realtime - t_pend) / 1.0e3 > TURN * IFS_TURN_FSK_US + 5)
      fail($sformatf("own LOCKOUT %0.1f us after LKO_PEND, expected %0d", ($realtime - t_pend) / 1.0e3, TURN * IFS_TURN_FSK_US));
    if (lko_seq_q.size() && ack_seq_q.size() && lko_seq_q[0] == ack_seq_q[0]) fail("own LOCKOUT reuses the SEQ of the ACK");
    wait_us(TXD_US + 4000.0);
    rx_ack_for_own(lko_seq_q.size() ? lko_seq_q[0] : 8'hFF);
    wait_us(10.0);
    if (state != Q_LOCKED || lko_st != 4'd1 || cause != CAUSE_SEL)
      fail($sformatf("after own ACK: state %0d lko_st %0d cause %0d, expected LOCKED / 1 / SEL", state, lko_st, cause));
    wait_us(50000.0);
    if (n_lko != 1 || n_ack != 1) fail($sformatf("%0d LOCKOUT / %0d ACK frames, expected 1 / 1", n_lko, n_ack));
    report($sformatf("%s: ACK %0.3f ms after the LOCKOUT, stayed OPENING, own LOCKOUT %0.3f ms after LKO_PEND (1 attempt), ACKed -> LOCKED, cause SEL",
                     (errors == e0) ? "PASS" : "FAIL", t_ack.size() ? (t_ack[0] - t_rx) / 1.0e6 : -1.0,
                     t_lko.size() ? (t_lko[0] - t_pend) / 1.0e6 : -1.0));

    // T2 RULE: LOCKOUT in LKO_PEND before the own LOCKOUT
    e0 = errors;
    start("T2 RULE: tripped pole gets LOCKOUT in LKO_PEND (before own LOCKOUT)", 0);
    trip_to_opening();
    wait_state(Q_LKO_PEND, 16000.0); t_pend = $realtime;
    wait_us(10000.0);
    t_rx = $realtime; rx_lockout(8'h22, 1'b0);
    wait_us(10.0);
    if (state != Q_LKO_PEND) fail($sformatf("state %0d after the LOCKOUT, expected LKO_PEND (kept)", state));
    wait_us(2000.0);
    expect_ack(0, 8'h22, 4'd11);
    wait_lko(1, 60000.0);
    if (($realtime - t_pend) / 1.0e3 > TURN * IFS_TURN_FSK_US + 5)
      fail($sformatf("own LOCKOUT %0.1f us after LKO_PEND", ($realtime - t_pend) / 1.0e3));
    wait_us(TXD_US + 4000.0);
    rx_ack_for_own(lko_seq_q.size() ? lko_seq_q[0] : 8'hFF);
    wait_us(10.0);
    if (state != Q_LOCKED || lko_st != 4'd1 || cause != CAUSE_SEL)
      fail($sformatf("after own ACK: state %0d lko_st %0d cause %0d", state, lko_st, cause));
    wait_us(50000.0);
    if (n_lko != 1 || n_ack != 1) fail($sformatf("%0d LOCKOUT / %0d ACK frames, expected 1 / 1", n_lko, n_ack));
    report($sformatf("%s: ACK %0.3f ms after the LOCKOUT, own LOCKOUT %0.3f ms after LKO_PEND (1 attempt), ACKed -> LOCKED, cause SEL",
                     (errors == e0) ? "PASS" : "FAIL", t_ack.size() ? (t_ack[0] - t_rx) / 1.0e6 : -1.0,
                     t_lko.size() ? (t_lko[0] - t_pend) / 1.0e6 : -1.0));

    // T3 RULE: LOCKOUT in LKO_PEND while waiting for the own ACK, then a duplicate
    e0 = errors;
    start("T3 RULE: tripped pole gets LOCKOUT while waiting for own ACK, + dup", 0);
    trip_to_opening();
    wait_lko(1, 60000.0);
    wait_lko_done(4000.0);
    wait_us(500.0);
    t_rx = $realtime; rx_lockout(8'h23, 1'b0);
    wait_us(3000.0);
    rx_lockout(8'h23, 1'b1);                           // retry of the same LOCKOUT (our ACK lost)
    wait_us(10.0);
    if (state != Q_LKO_PEND) fail($sformatf("state %0d, expected LKO_PEND (kept)", state));
    wait_us(TXD_US + 2000.0);
    expect_ack(0, 8'h23, 4'd11);
    expect_ack(1, 8'h23, 4'd1);
    rx_ack_for_own(lko_seq_q.size() ? lko_seq_q[0] : 8'hFF);
    wait_us(10.0);
    if (state != Q_LOCKED || lko_st != 4'd1 || cause != CAUSE_SEL)
      fail($sformatf("after own ACK: state %0d lko_st %0d cause %0d", state, lko_st, cause));
    wait_us(80000.0);
    if (n_lko != 1 || n_ack != 2) fail($sformatf("%0d LOCKOUT / %0d ACK frames, expected 1 / 2", n_lko, n_ack));
    report($sformatf("%s: ACK OK/LKO_UNVERIFIED then OK_DUP for the duplicate, own LOCKOUT ACKed (1 attempt) -> LOCKED, cause SEL",
                     (errors == e0) ? "PASS" : "FAIL"));

    // T4 own trip completed, then a new LOCKOUT
    e0 = errors;
    start("T4 own trip done (LOCKED), then a LOCKOUT", 0);
    trip_to_opening();
    wait_lko(1, 60000.0); wait_lko_done(4000.0); wait_us(4000.0);
    rx_ack_for_own(lko_seq_q.size() ? lko_seq_q[0] : 8'hFF);
    wait_us(10.0);
    if (state != Q_LOCKED) fail("not LOCKED after own ACK");
    wait_us(5000.0);
    rx_lockout(8'h24, 1'b0);
    wait_us(5000.0);
    expect_ack(0, 8'h24, 4'd11);
    wait_us(100000.0);
    if (state != Q_LOCKED || cause != CAUSE_SEL || n_lko != 1)
      fail($sformatf("state %0d cause %0d LOCKOUT frames %0d, expected LOCKED / SEL / 1", state, cause, n_lko));
    report($sformatf("%s: ACK sent, stays LOCKED, cause stays SEL, no further LOCKOUT", (errors == e0) ? "PASS" : "FAIL"));

    // T5 backup trip + LOCKOUT
    e0 = errors;
    start("T5 backup trip (cause BACKUP) gets LOCKOUT in OPENING", 0);
    do_rearm(); fault();
    wait_us(10000.0);
    rx(T_BLOCK, 8'h00, 1'b0, 8'h00, 8'h00);
    wait_state(Q_BLOCKED, 40000.0);
    wait_state(Q_OPENING, 70000.0);
    watch_open = 1;
    if (cause != CAUSE_BACKUP) fail($sformatf("cause %0d, expected BACKUP", cause));
    wait_us(5000.0);
    rx_lockout(8'h25, 1'b0);
    wait_us(3000.0);
    expect_ack(0, 8'h25, 4'd11);
    wait_us(150000.0);
    if (state != Q_LOCKED || cause != CAUSE_BACKUP || n_lko != 0)
      fail($sformatf("state %0d cause %0d LOCKOUT frames %0d, expected LOCKED / BACKUP / 0", state, cause, n_lko));
    report($sformatf("%s: ACK sent, LOCKED after t_open, cause BACKUP, no LOCKOUT", (errors == e0) ? "PASS" : "FAIL"));

    // T6 end-of-line pole tripped + LOCKOUT
    e0 = errors;
    start("T6 end-of-line pole (dn_en 0) tripped gets LOCKOUT in OPENING", 1);
    trip_to_opening();
    wait_us(5000.0);
    rx_lockout(8'h26, 1'b0);
    wait_us(3000.0);
    expect_ack(0, 8'h26, 4'd11);
    wait_us(150000.0);
    if (state != Q_LOCKED || cause != CAUSE_SEL || n_lko != 0)
      fail($sformatf("state %0d cause %0d LOCKOUT frames %0d, expected LOCKED / SEL / 0", state, cause, n_lko));
    report($sformatf("%s: ACK sent, LOCKED after t_open, cause SEL, no LOCKOUT (end of line)", (errors == e0) ? "PASS" : "FAIL"));

    // T7 GUARD: ARMED
    e0 = errors;
    start("T7 GUARD: LOCKOUT in ARMED (no own detection)", 0);
    do_rearm();
    rx_lockout(8'h27, 1'b0);
    wait_us(1.0);
    watch_open = 1;
    if (state != Q_LOCKED) fail($sformatf("state %0d, expected LOCKED", state));
    wait_us(3000.0);
    expect_ack(0, 8'h27, 4'd11);
    guard_hold("ARMED");
    report($sformatf("%s: LOCKED, ACK sent, cause LKO_RX, no LOCKOUT forwarded in 300 ms", (errors == e0) ? "PASS" : "FAIL"));

    // T8 GUARD: BLOCKED
    e0 = errors;
    start("T8 GUARD: LOCKOUT in BLOCKED (own detection, no own trip)", 0);
    do_rearm(); fault();
    wait_us(10000.0);
    rx(T_BLOCK, 8'h00, 1'b0, 8'h00, 8'h00);
    wait_state(Q_BLOCKED, 40000.0);
    wait_us(5000.0);
    rx_lockout(8'h28, 1'b0);
    wait_us(1.0);
    watch_open = 1;
    if (state != Q_LOCKED) fail($sformatf("state %0d, expected LOCKED", state));
    wait_us(3000.0);
    expect_ack(0, 8'h28, 4'd11);
    guard_hold("BLOCKED");
    report($sformatf("%s: LOCKED, ACK sent, cause LKO_RX, no backup trip, no LOCKOUT forwarded in 300 ms", (errors == e0) ? "PASS" : "FAIL"));

    // T9 GUARD: FAULT_WIN
    e0 = errors;
    start("T9 GUARD: LOCKOUT in FAULT_WIN (decision pending)", 0);
    do_rearm(); fault();
    wait_us(20000.0);
    if (state != Q_FAULT_WIN) fail($sformatf("state %0d, expected FAULT_WIN", state));
    rx_lockout(8'h29, 1'b0);
    wait_us(1.0);
    watch_open = 1;
    if (state != Q_LOCKED) fail($sformatf("state %0d, expected LOCKED", state));
    wait_us(3000.0);
    expect_ack(0, 8'h29, 4'd11);
    guard_hold("FAULT_WIN");
    report($sformatf("%s: LOCKED, ACK sent, cause LKO_RX, no own decision, no LOCKOUT forwarded in 300 ms", (errors == e0) ? "PASS" : "FAIL"));

    // T10 GUARD: BOOT_OPEN
    e0 = errors;
    start("T10 GUARD: LOCKOUT in BOOT_OPEN", 0);
    watch_open = 1;
    rx_lockout(8'h2A, 1'b0);
    wait_us(1.0);
    if (state != Q_LOCKED) fail($sformatf("state %0d, expected LOCKED", state));
    wait_us(3000.0);
    expect_ack(0, 8'h2A, 4'd11);
    guard_hold("BOOT_OPEN");
    report($sformatf("%s: LOCKED, ACK sent, cause LKO_RX, no LOCKOUT forwarded in 300 ms", (errors == e0) ? "PASS" : "FAIL"));

    // T11 PINNED behaviour above the skew threshold (node_line_tb skew sweep, sim/results/node_line_tb_N5_skew1.txt).
    // This pole detected late: the upstream pole decided first without this pole's BLOCK, opened, and its LOCKOUT
    // arrives while this pole's window still runs. By then this pole carries no fault current (the upstream relay
    // is open), so its own decision would only say "fault gone". Going LOCKED at once, without its own decision and
    // without forwarding the LOCKOUT, is INTENTIONAL: the pole stays open (fail-safe on the faulted side), and a pole
    // that did not trip selectively must never forward a LOCKOUT (no cascade). The cost is an over-trip upstream and
    // a faulted section whose downstream end stays closed; it needs a detection skew far above the 3 ms model
    // assumption. Changing this needs a protocol decision, so this test pins it.
    e0 = errors;
    start("T11 PINNED: late pole in FAULT_WIN, current gone, gets LOCKOUT", 0);
    do_rearm(); fault();
    wait_us(12000.0);
    oc_level <= 1'b0;                                  // upstream relay open: no fault current here any more
    wait_us(28000.0);                                  // 40 ms after this pole's detection, W = 44 ms
    if (state != Q_FAULT_WIN) fail($sformatf("state %0d before the LOCKOUT, expected FAULT_WIN", state));
    rx_lockout(8'h2B, 1'b0);
    wait_us(1.0);
    watch_open = 1;
    if (state != Q_LOCKED) fail($sformatf("state %0d, expected LOCKED", state));
    wait_us(3000.0);
    expect_ack(0, 8'h2B, 4'd11);
    guard_hold("late FAULT_WIN");
    if (n_dec != 0) fail($sformatf("%0d decision(s) after the LOCKOUT, expected none", n_dec));
    report($sformatf("%s: LOCKED at once, ACK sent, cause LKO_RX, no decision, no LOCKOUT forwarded in 300 ms", (errors == e0) ? "PASS" : "FAIL"));

    $fclose(fres);
    if (errors == 0) $display("PASS prot_fsm_tb");
    else             $display("FAIL prot_fsm_tb: %0d errors", errors);
    $finish;
  end

endmodule
