// -----------------------------------------------------------------------------
// node_line_tb
// N pole nodes in a line (pole k at index k-1, upstream k-1, downstream k+1), each a full
// lora_node with a behavioural SX127x on one shared air bus (one collision domain, no
// capture effect, no path loss). A permanent fault downstream of pole F gives over-current
// at poles 1..F while all their relays are closed (current stops ARC_MS after one opens).
// Each scenario: reset + rearm all nodes, fault, run, fault off, evaluate:
//   which relays opened, decision time at the tripping pole, fault clearing time,
//   LOCKOUT result (ACK status, ACK time, retries). Expected outcome checked per scenario.
// LOCKOUT checks in every scenario (rule of 27 Nov 2026): a pole that sent a LOCKOUT tripped
// selectively itself (cause SEL) and got its ACK; a pole that only received a LOCKOUT (cause
// LKO_RX) sent none (no cascade). Over-trip scenarios also check the exact sets of poles that
// sent / received a LOCKOUT (exp_lko_tx / exp_lko_rx).
// Clock 20 MHz with SPI_DIV 2 (SCK 5 MHz as on the board): 5x fewer cycles than 100 MHz.
// Results: $RES_DIR/node_line_tb_N<N>.txt (RTL-SIM).
// Run: XELAB_ARGS="-generic_top N=2" sim/run_xsim.sh node_line_tb <files>  (default N = 5)
// Skew sweep (N = 5 only, testbench parameter): XELAB_ARGS="-generic_top SWEEP=1" (pole 3 detects s ms after
// poles 1 and 2) or SWEEP=2 (poles 1 and 2 detect s ms after pole 3), s = 0-50 ms, on the "fault after 3" cases;
// SWEEP=3 / 4: the same two patterns at s = 1-9 ms.
// Results: $RES_DIR/node_line_tb_N5_skew<SWEEP>.txt; a wrong outcome is recorded there, not counted as an error.
// Detection needs current: a pole whose detection time comes after the fault current stopped never detects.
// -----------------------------------------------------------------------------
module node_line_tb #(
  parameter int N = 5,
  parameter int SWEEP = 0,
  parameter int CLK_HZ = 20_000_000,   // 1 Dec 2026: parameters (chip: 25 MHz, SPI_DIV 3)
  parameter int SPI_DIV = 2
);

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam real   ARC_NS = 10.0e6;           // relay opens -> fault current gone (ASSUMED)

  logic clk = 1'b0, rst_n = 1'b0;
  always #(1.0e9 / (2.0 * CLK_HZ)) clk = ~clk;          // 25 ns at the default 20 MHz

  wire [N-1:0]           air_on;
  wire [N-1:0][31:0]     air_key;
  wire [N-1:0][7:0]      air_len;
  wire [N-1:0][8*64-1:0] air_data;

  // configuration (all nodes)
  logic       fprof = 1'b0, blk2x = 1'b0;
  logic [3:0] nt = 4'd4;
  // per node
  logic        ioc_start [N], oc_level [N], rearm [N], relay_close [N], drop_next [N];
  logic [N-1:0] drop_from [N];
  logic        ev_decide [N], ev_lko_rx [N], ev_ack_rx [N], radio_ok [N], blk_seen [N];
  logic [19:0] dec_us [N], ack_us [N], w_us [N];
  logic [3:0]  cause [N], lko_st [N], ack_status [N], retries [N];
  logic [2:0]  pstate [N];

  // scenario state
  int      F = 0;
  bit      fault_on = 0;
  realtime t_incept, t_fall [N], t_dec [N];
  realtime skew_ns [N];
  bit      opened [N], decided [N];
  int      n_lost [N];
  int      n_lko_tx [N], n_lko_rx [N];               // LOCKOUT frames sent (incl. retries) / received (new)
  int      exp_lko_tx = -1, exp_lko_rx = -1;         // expected sender / receiver masks (-1: not checked)
  real     skew_set_ms [N];                          // fixed detection skew per pole in ms (use_skew_set = 1)
  bit      use_skew_set = 0, sweep_mode = 0;
  int      scen_err = 0;                             // failed checks in the current scenario
  string   skew_txt = "";
  bit      got_lko [N];
  logic [2:0] ps_q [N], lko_rx_state [N];            // state of the pole when its first LOCKOUT arrived

  for (genvar k = 0; k < N; k++) begin : g_n
    wire nreset, nss, sck, mosi, miso, dio0;
    logic [1:0] prof_cur;
    logic [7:0] rx_ok_cnt, last_rssi, cnt_canary, cnt_rx_err;
    logic [3:0] last_drop;
    logic ev_blk_tx, ev_blk_rx, ev_lko_tx;
    lora_node #(.CLK_HZ(CLK_HZ), .SPI_DIV(SPI_DIV)) u_node (
      .clk(clk), .rst_n(rst_n),
      .sx_nreset(nreset), .sx_nss(nss), .sx_sck(sck), .sx_mosi(mosi), .sx_miso(miso), .sx_dio0(dio0),
      .group(8'h21), .my_pole(8'(k + 1)), .up_pole(8'(k)), .dn_pole(8'(k + 2)), .dn_en(k < N - 1),
      .turn(4'((k + 1) % nt)), .n_turns(nt), .pos_from_end(4'(N - 1 - k)), .chan(2'd0),
      .fprof(fprof), .blk2x(blk2x), .gross_ovr(1'b0), .test_en(1'b0), .loss_alt(1'b0),
      .ioc_start(ioc_start[k]), .oc_level(oc_level[k]), .gross(1'b0), .open_evid(1'b0),
      .rearm(rearm[k]), .relay_close(relay_close[k]),
      .pstate(pstate[k]), .ev_decide(ev_decide[k]), .dec_us(dec_us[k]), .cause(cause[k]),
      .blk_seen(blk_seen[k]), .ev_blk_tx(ev_blk_tx), .ev_blk_rx(ev_blk_rx), .ev_lko_tx(ev_lko_tx),
      .ev_lko_rx(ev_lko_rx[k]), .ev_ack_rx(ev_ack_rx[k]), .ack_us(ack_us[k]), .lko_st(lko_st[k]),
      .ack_status(ack_status[k]), .retries(retries[k]), .w_us(w_us[k]), .radio_ok(radio_ok[k]),
      .prof_cur(prof_cur), .rx_ok_cnt(rx_ok_cnt), .last_rssi(last_rssi), .last_drop(last_drop),
      .cnt_canary(cnt_canary), .cnt_rx_err(cnt_rx_err));
    sx127x_model #(.IDX(k), .N(N)) u_rad (
      .nss(nss), .sck(sck), .mosi(mosi), .miso(miso), .nreset(nreset), .dio0(dio0),
      .tx_on(air_on[k]), .tx_key(air_key[k]), .tx_len(air_len[k]), .tx_data(air_data[k]),
      .air_on(air_on), .air_key(air_key), .air_len(air_len), .air_data(air_data),
      .brownout(1'b0), .drop_next(drop_next[k]), .force_stdby(1'b0), .freeze_rssi(1'b0), .steady_rssi(1'b0),
      .drop_from(drop_from[k]),
      .n_lrm_viol(), .n_spi_viol(), .n_rx_ok(), .n_rx_lost(n_lost[k]));

    always @(negedge relay_close[k]) begin
      t_fall[k] = $realtime;
      if (fault_on || ($realtime - t_incept) < 600.0e6) opened[k] = 1'b1;
    end
    always @(posedge clk) if (ev_decide[k] && !decided[k]) begin decided[k] = 1'b1; t_dec[k] = $realtime; end
    always @(posedge clk) begin
      if (ev_lko_tx) n_lko_tx[k]++;
      if (ev_lko_rx[k]) n_lko_rx[k]++;
      if (ev_lko_rx[k] && !got_lko[k]) begin got_lko[k] = 1'b1; lko_rx_state[k] = ps_q[k]; end
      ps_q[k] = pstate[k];
    end
  end

  // ---- fault current and detection (1 us steps) ----
  function automatic bit flowing();
    for (int j = 0; j < F && j < N; j++)
      if (!relay_close[j] && ($realtime - t_fall[j]) >= ARC_NS) return 1'b0;
    return 1'b1;
  endfunction

  initial begin : fault_engine
    for (int k = 0; k < N; k++) begin oc_level[k] = 1'b0; ioc_start[k] = 1'b0; end
    forever begin
      #1000;
      for (int k = 0; k < N; k++)
        oc_level[k] = fault_on && (k < F) && flowing() && ($realtime >= t_incept + skew_ns[k]);
    end
  end

  task automatic pulse_ioc(int k, realtime at);
    fork
      begin
        #(at - $realtime);
        if (fault_on && flowing()) begin                // no detection once the fault current has stopped
          @(posedge clk); ioc_start[k] <= 1'b1;
          @(posedge clk); ioc_start[k] <= 1'b0;
        end
      end
    join_none
  endtask

  // ---- bookkeeping ----
  int errors = 0, fres;
  string res_dir;

  task automatic fail(string m);
    scen_err++;
    if (!sweep_mode) errors++;
    $display("%s %s", sweep_mode ? "SWEEP-MISMATCH" : "FAIL-CHECK", m);
  endtask

  // one scenario
  // exp_open: bit mask of nodes (index) whose relay must have opened; trip_k: index of the
  // node expected to trip selectively (-1: none); exp_lko: 1 = LOCKOUT must be ACKed;
  // drop_blk: index of a node that loses the first-round BLOCK from its downstream neighbour;
  // drop_lko: index of a node that loses the first LOCKOUT it receives
  task automatic run(string name, int f, bit fp, bit b2, int turns, real skew_max_ms,
                     int drop_blk, int drop_lko, int exp_open, int trip_k, bit exp_lko, int exp_retry);
    realtime t_run, w_ns, slot_ns;
    int      open_mask, lost0, lost1, tx_mask, rx_mask;
    string   s_det;
    string   s_open, s_lko;
    // reset and configure
    fprof = fp; blk2x = b2; nt = 4'(turns);
    for (int k = 0; k < N; k++) begin
      rearm[k] = 1'b0; drop_next[k] = 1'b0; drop_from[k] = '0; opened[k] = 1'b0; decided[k] = 1'b0;
      // detection skew in ms (27 Nov fix: the random skew was scaled as us, so "skew 0-3 ms" had simulated 0-3 us)
      skew_ns[k] = use_skew_set ? skew_set_ms[k] * 1.0e6 :
                   (skew_max_ms > 0.0) ? ($urandom_range(0, 1000) / 1000.0) * skew_max_ms * 1.0e6 : 0.0;
      got_lko[k] = 1'b0;
    end
    fault_on = 0; F = f; scen_err = 0;
    rst_n = 1'b0; repeat (20) @(posedge clk); rst_n = 1'b1;
    for (int k = 0; k < N; k++) wait (radio_ok[k]);
    #(2.0e6);
    for (int k = 0; k < N; k++) rearm[k] = 1'b1;
    @(posedge clk); @(posedge clk);
    for (int k = 0; k < N; k++) rearm[k] = 1'b0;
    #(2.0e6);
    for (int k = 0; k < N; k++) begin
      if (!relay_close[k]) fail($sformatf("%s: node %0d not closed after rearm", name, k + 1));
      opened[k] = 1'b0; decided[k] = 1'b0;
    end
    // fault
    lost0 = 0; for (int k = 0; k < N; k++) begin lost0 += n_lost[k]; n_lko_tx[k] = 0; n_lko_rx[k] = 0; end
    t_incept = $realtime; fault_on = 1;
    for (int k = 0; k < f && k < N; k++) pulse_ioc(k, t_incept + skew_ns[k]);
    w_ns    = w_us[0] * 1.0e3;
    slot_ns = (fp ? 18000.0 : 8000.0) * 1.0e3;
    if (drop_blk >= 0) begin
      drop_from[drop_blk][drop_blk + 1] = 1'b1;                       // first round only
      fork begin #(4.0e6 + turns * slot_ns); drop_from[drop_blk] = '0; end join_none
    end
    if (drop_lko >= 0) fork
      begin
        int dl;
        dl = drop_lko;
        while (!decided[dl - 1]) @(posedge clk);
        @(posedge clk); drop_next[dl] = 1'b1; @(posedge clk); drop_next[dl] = 1'b0;
      end
    join_none
    t_run = fp ? 450.0e6 : 250.0e6;
    #(t_run);
    fault_on = 0;
    #(5.0e6);
    // evaluate
    open_mask = 0; s_open = "";
    for (int k = 0; k < N; k++) if (opened[k]) begin
      open_mask |= (1 << k); s_open = {s_open, $sformatf("%0d ", k + 1)};
    end
    if (open_mask != exp_open)
      fail($sformatf("%s: relays opened at poles {%s}, expected mask %0h", name, s_open, exp_open));
    if (trip_k >= 0) begin
      if (!decided[trip_k] || cause[trip_k] != CAUSE_SEL || dec_us[trip_k] != w_us[trip_k])
        fail($sformatf("%s: pole %0d decision cause %0d at %0d us, W %0d us", name, trip_k + 1,
                       cause[trip_k], dec_us[trip_k], w_us[trip_k]));
      if (exp_lko && (lko_st[trip_k] != 4'd1 || ack_status[trip_k] != 4'd11))
        fail($sformatf("%s: LOCKOUT result lko_st %0d ack status %0d", name, lko_st[trip_k], ack_status[trip_k]));
      if (exp_lko && retries[trip_k] != 4'(exp_retry))
        fail($sformatf("%s: %0d LOCKOUT attempts, expected %0d", name, retries[trip_k], exp_retry));
      if (exp_lko) s_lko = $sformatf("ACK (LKO_UNVERIFIED) %6.3f ms after relay command, %0d attempt(s)", ack_us[trip_k] / 1.0e3, retries[trip_k]);
      else         s_lko = "none (end of line)";
      $fdisplay(fres, "RTL-SIM %-34s F=%0d %-4s %0d copy %0d turns | opened {%s} | W %3.0f ms | trip decision %6.3f ms | fault cleared %6.3f ms | LOCKOUT %s",
        name, f, fp ? "SF6" : "FSK", b2 ? 2 : 1, turns, s_open, w_us[trip_k] / 1.0e3,
        (t_dec[trip_k] - t_incept) / 1.0e6, (t_fall[trip_k] + ARC_NS - t_incept) / 1.0e6,
        s_lko);
    end else begin
      $fdisplay(fres, "RTL-SIM %-34s F=%0d %-4s %0d copy %0d turns | opened {%s} | (outcome checked against the expected over-trip)",
        name, f, fp ? "SF6" : "FSK", b2 ? 2 : 1, turns, s_open);
    end
    // LOCKOUT rule and guard (every scenario)
    tx_mask = 0; rx_mask = 0;
    for (int k = 0; k < N; k++) begin
      if (n_lko_tx[k] > 0) tx_mask |= (1 << k);
      if (n_lko_rx[k] > 0) rx_mask |= (1 << k);
      if (n_lko_tx[k] > 0 && !(decided[k] && cause[k] == CAUSE_SEL && k < N - 1))
        fail($sformatf("%s: pole %0d sent %0d LOCKOUT(s) without its own selective trip (cause %0d)", name, k + 1,
                       n_lko_tx[k], cause[k]));
      if (n_lko_tx[k] > 0 && lko_st[k] != 4'd1)
        fail($sformatf("%s: pole %0d LOCKOUT not ACKed (lko_st %0d, %0d attempts)", name, k + 1, lko_st[k], retries[k]));
      if (n_lko_rx[k] > 0 && !opened[k])
        fail($sformatf("%s: pole %0d received a LOCKOUT but did not open", name, k + 1));
    end
    if (exp_lko_tx >= 0 && tx_mask != exp_lko_tx)
      fail($sformatf("%s: LOCKOUT senders mask %0h, expected %0h", name, tx_mask, exp_lko_tx));
    if (exp_lko_rx >= 0 && rx_mask != exp_lko_rx)
      fail($sformatf("%s: LOCKOUT receivers mask %0h, expected %0h", name, rx_mask, exp_lko_rx));
    exp_lko_tx = -1; exp_lko_rx = -1;
    // LOCKOUT / ACK detail of every opened pole: cause, lko_st (1 ACKed, 3 no ACK), attempts, ACK time,
    // LOCKOUT frames sent / received
    lost1 = 0; for (int k = 0; k < N; k++) lost1 += n_lost[k];
    s_det = "";
    for (int k = 0; k < N; k++) if (opened[k] || n_lko_rx[k] > 0)
      s_det = {s_det, $sformatf(" p%0d cause %0d lko_st %0d att %0d ack %0.3f ms lko tx %0d rx %0d;", k + 1, cause[k],
                                lko_st[k], retries[k], ack_us[k] / 1.0e3, n_lko_tx[k], n_lko_rx[k])};
    $fdisplay(fres, "DETAIL  %-34s |%s frames lost on air (incl. forced drops) %0d", name, s_det, lost1 - lost0);
    $display("%s: opened {%s}", name, s_open);
    if (sweep_mode) begin
      string s_exp, s_st;
      s_exp = ""; s_st = "";
      for (int k = 0; k < N; k++) if (exp_open & (1 << k)) s_exp = {s_exp, $sformatf("%0d ", k + 1)};
      for (int k = 0; k < N; k++) if (got_lko[k])
        s_st = {s_st, $sformatf(" p%0d in %s;", k + 1, st_name(lko_rx_state[k]))};
      $fdisplay(fres, "SWEEP   %-34s | skew %s | opened {%s} expected {%s} | %s | other checks failed %0d | LOCKOUT received:%s",
        name, skew_txt, s_open, s_exp, (open_mask == exp_open) ? "SET OK" : "SET WRONG",
        scen_err - ((open_mask == exp_open) ? 0 : 1), (s_st == "") ? " none" : s_st);
    end
  endtask

  function automatic string st_name(logic [2:0] q);
    case (q)
      3'd0: return "BOOT_OPEN"; 3'd1: return "ARMED"; 3'd2: return "FAULT_WIN"; 3'd3: return "OPENING";
      3'd4: return "LKO_PEND"; 3'd5: return "BLOCKED"; default: return "LOCKED";
    endcase
  endfunction

  // skew sweep: the "fault after 3" cases with a fixed detection skew pattern (see header)
  // mode 1 / 2: coarse grid 0-50 ms; mode 3 / 4: fine grid 1-9 ms; odd = pole 3 late, even = poles 1-2 late
  task automatic sweep_run(int mode);
    int  pat = (mode % 2 == 1) ? 1 : 2;
    int  p3 = 2;                                       // pole 3 (index 2); a variable so N = 2 elaborates cleanly
    real sv [9];
    if (mode <= 2) sv = '{0.0, 10.0, 20.0, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0};
    else           sv = '{1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0, 9.0};
    for (int c = 0; c < 5; c++)
      for (int i = 0; i < 9; i++) begin
        for (int k = 0; k < N; k++) skew_set_ms[k] = 0.0;
        if (pat == 1) skew_set_ms[p3] = sv[i];
        else begin skew_set_ms[0] = sv[i]; skew_set_ms[1] = sv[i]; end
        skew_txt = $sformatf("%2.0f ms (%s)", sv[i], (pat == 1) ? "pole 3 late" : "poles 1-2 late");
        use_skew_set = 1; sweep_mode = 1;
        case (c)
          0: run("fault after 3",                    3, 0, 0, 5, 0.0, -1, -1, 'b01100,  2, 1, 1);
          1: run("fault after 3, 2 copies",          3, 0, 1, 5, 0.0, -1, -1, 'b01100,  2, 1, 1);
          2: begin
               exp_lko_tx = 'b00110; exp_lko_rx = 'b01100;
               run("fault after 3, BLOCK lost (1 cp)", 3, 0, 0, 5, 0.0,  1, -1, 'b01110, -1, 0, 0);
             end
          3: run("fault after 3, BLOCK lost (2 cp)", 3, 0, 1, 5, 0.0,  1, -1, 'b01100,  2, 1, 1);
          default: run("fault after 3, SF6/SF7 fallback", 3, 1, 0, 5, 0.0, -1, -1, 'b01100,  2, 1, 1);
        endcase
        use_skew_set = 0; sweep_mode = 0;
      end
  endtask

  // sim-time watchdog: ends the run with $fatal (counted as a failure by run_xsim.sh); +WATCHDOG_S=<s> overrides
  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 30.0e9 / 1.0e9;
    #(wd_s * 1.0e9);
    $fatal(1, "node_line_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    if (!$value$plusargs("RES_DIR=%s", res_dir)) res_dir = ".";
    if (SWEEP != 0) begin
      if (N != 5) begin $display("FAIL node_line_tb: SWEEP needs N = 5"); $finish; end
      fres = $fopen($sformatf("%s/node_line_tb_N5_skew%0d.txt", res_dir, SWEEP), "w");
      $fdisplay(fres, "# node_line_tb N=5 skew sweep %0d (RTL-SIM, %s grid): fixed detection skew, %s; fault current stops 10 ms after", SWEEP,
                (SWEEP <= 2) ? "0-50 ms" : "1-9 ms",
                (SWEEP % 2 == 1) ? "pole 3 (the pole that must trip) detects s ms after poles 1 and 2" :
                                   "poles 1 and 2 detect s ms after pole 3");
      $fdisplay(fres, "# a relay opens (ASSUMED); a pole whose detection time falls after that never detects. W (own) = 44 ms");
      $fdisplay(fres, "# (FSK, 1 copy), 84 ms (2 copies), 94 ms (SF6 window). SET OK = opened set as without skew.");
      sweep_run(SWEEP);
      $fclose(fres);
      $display("PASS node_line_tb N=5 skew sweep %0d (outcomes in node_line_tb_N5_skew%0d.txt)", SWEEP, SWEEP);
      $finish;
    end
    begin
      string fname;                      // if/else, not ?: (xsim drops res_dir in a ?: of two $sformatf)
      if (CLK_HZ == 20_000_000) fname = $sformatf("%s/node_line_tb_N%0d.txt", res_dir, N);
      else                      fname = $sformatf("%s/node_line_tb_N%0d_%0dMHz.txt", res_dir, N, CLK_HZ / 1_000_000);
      fres = $fopen(fname, "w");
    end
    $fdisplay(fres, "# node_line_tb N=%0d (RTL-SIM): lora_node x %0d + behavioural SX127x, one collision domain,", N, N);
    $fdisplay(fres, "# no capture effect; fault current stops 10 ms after the relay command (ASSUMED);");
    $fdisplay(fres, "# times from fault inception. Backup grading: t_bk = W + 85 ms + (8 - pos) x 50 ms.");
    if (N == 2) begin
      //   name                               F  SF6 2x turns skew dblk dlko open  trip lko retry
      run("fault between poles 1-2",           1, 0, 0, 4, 0.0, -1, -1, 'b11,  0, 1, 1);
      run("fault beyond pole 2 (end)",         2, 0, 0, 4, 0.0, -1, -1, 'b10,  1, 0, 0);
      run("fault 1-2, 2 copies",               1, 0, 1, 4, 0.0, -1, -1, 'b11,  0, 1, 1);
      run("fault 1-2, first LOCKOUT lost",     1, 0, 0, 4, 0.0, -1,  1, 'b11,  0, 1, 2);
      exp_lko_tx = 'b01; exp_lko_rx = 'b10;            // pole 1 over-trips; pole 2 (end) ACKs, sends none
      run("fault beyond 2, BLOCK lost (1 cp)", 2, 0, 0, 4, 0.0,  0, -1, 'b11, -1, 0, 0);
      run("fault beyond 2, BLOCK lost (2 cp)", 2, 0, 1, 4, 0.0,  0, -1, 'b10,  1, 0, 0);
      run("fault 1-2, SF6/SF7 fallback",       1, 1, 0, 4, 0.0, -1, -1, 'b11,  0, 1, 1);
    end else begin
      for (int f = 1; f <= N; f++) begin
        exp_lko_tx = (f < N) ? (1 << (f - 1)) : 0; exp_lko_rx = (f < N) ? (1 << f) : 0;
        run($sformatf("fault after pole %0d", f), f, 0, 0, 5, 0.0, -1, -1,
            (f < N) ? (3 << (f - 1)) : (1 << (f - 1)), f - 1, f < N, 1);
      end
      run("fault after pole 5, 4 turns",       5, 0, 0, 4, 0.0, -1, -1, 'b11000, -1, 0, 0);
      run("fault after 3, skew 0-3 ms",        3, 0, 0, 5, 3.0, -1, -1, 'b01100,  2, 1, 1);
      run("fault after 3, 2 copies",           3, 0, 1, 5, 0.0, -1, -1, 'b01100,  2, 1, 1);
      // over-trip: poles 2 and 3 trip; pole 3 ACKs pole 2's LOCKOUT and still locks out pole 4;
      // pole 4 (LOCKOUT only) forwards nothing, pole 5 stays closed
      exp_lko_tx = 'b00110; exp_lko_rx = 'b01100;
      run("fault after 3, BLOCK lost (1 cp)",  3, 0, 0, 5, 0.0,  1, -1, 'b01110, -1, 0, 0);
      // no cascade: poles 1 and 2 trip (pole 1 lost pole 2's BLOCK); faulted section 2-3 is
      // locked out from pole 3, which forwards nothing: poles 4 and 5 stay closed
      exp_lko_tx = 'b00011; exp_lko_rx = 'b00110;
      run("fault after 2, BLOCK lost (1 cp)",  2, 0, 0, 5, 0.0,  0, -1, 'b00111, -1, 0, 0);
      run("fault after 3, BLOCK lost (2 cp)",  3, 0, 1, 5, 0.0,  1, -1, 'b01100,  2, 1, 1);
      run("fault after 2, LOCKOUT lost",       2, 0, 0, 5, 0.0, -1,  2, 'b00110,  1, 1, 2);
      run("fault after 3, SF6/SF7 fallback",   3, 1, 0, 5, 0.0, -1, -1, 'b01100,  2, 1, 1);
    end
    $fclose(fres);
    if (errors == 0) $display("PASS node_line_tb N=%0d", N);
    else             $display("FAIL node_line_tb N=%0d: %0d errors", N, errors);
    $finish;
  end

endmodule
