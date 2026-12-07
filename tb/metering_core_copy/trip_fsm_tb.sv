// -----------------------------------------------------------------------------
// trip_fsm_tb
// 1. Event replay of the model (T01, T05, T07, T12, T14, T14b, T14c, T15): each
//    input event of <test>_exp.txt (S: IOC request, B: block requests +
//    v_healthy + blk_done, W: window, L: link, C: register writes / CMD pulses,
//    U: button re-arm) is applied and the FSM given 6 clocks; the transitions it
//    makes must be exactly the model's F lines caused by that event (from, to,
//    first fault, latch, rc), and its trip pulses the model's T lines.
// 2. Directed: reset from every state, FORCE_TRIP ignored in INIT.
// 3. Every clock: relay_en = rst_n & (state == CLOSED), trip_led, and relay_en = 0
//    before the first clock edge (SPEC 8 item 13 checks, beside the RTL SVA).
// Coverage: 5 states and 22 transition/reset bins, all required.
// Implements : REQ-17, REQ-18, REQ-20..REQ-24; SPEC 8 item 13
// -----------------------------------------------------------------------------
module trip_fsm_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_VEC = 8;
  localparam string VEC [N_VEC] = '{"T01", "T05", "T07", "T12", "T14", "T14b", "T14c", "T15"};
  localparam int unsigned SETTLE = 6;
  localparam int unsigned N_BIN = 22;
  localparam string BIN_NAME [N_BIN] = '{
    "INIT->WAIT_V", "INIT->LOCKOUT (AUTO_START 0)", "WAIT_V->CLOSED", "WAIT_V->LOCKOUT hard",
    "WAIT_V->LOCKOUT force", "CLOSED->TRIP_AR", "CLOSED->LOCKOUT hard code",
    "CLOSED->LOCKOUT AR code, rc = RECLOSE_MAX", "CLOSED->LOCKOUT AR code, AUTO_RECLOSE 0",
    "CLOSED->LOCKOUT force", "CLOSED rc := 0 after 3000 blocks", "TRIP_AR->CLOSED",
    "TRIP_AR->LOCKOUT hard", "TRIP_AR->LOCKOUT force", "TRIP_AR->WAIT_V re-arm",
    "LOCKOUT->WAIT_V re-arm", "LOCKOUT force (stays)", "reset from WAIT_V", "reset from CLOSED",
    "reset from TRIP_AR", "reset from LOCKOUT", "INIT force ignored"};

  logic                    clk = 1'b0;
  logic                    rst_n = 1'b0;
  logic [4:0]              req_lo = '0;                // IOC..OV from fault_detect
  logic [N_FAULT-1:0]      req;
  logic [W_FAULT_EN-1:0]   fault_en;
  logic                    auto_start, auto_reclose, link_ok = 1'b0;
  logic                    win_done = 1'b0, blk_done = 1'b0, v_healthy = 1'b0;
  logic [W_START_DLY-1:0]  start_dly;
  logic [W_RECLOSE_DLY-1:0] reclose_dly;
  logic [RC_W-1:0]         reclose_max;
  logic                    rearm = 1'b0, force_trip = 1'b0;
  trip_state_t             state;
  logic                    relay_closed, relay_en, trip_led, trip_evt;
  fault_code_t             first_fault;
  logic [N_FAULT-1:0]      latch;
  logic [RC_W-1:0]         rc;

  int unsigned n_err = 0, n_ev = 0, n_tr = 0, n_trip = 0;
  int unsigned cov [N_BIN];
  bit          seen [5];
  string       vec_dir;

  always #5 clk = ~clk;

  assign req = {1'b0, !link_ok && relay_closed, req_lo};   // LINK and TEST as fault_detect

  trip_fsm dut (
    .clk(clk), .rst_n(rst_n), .req(req), .fault_en(fault_en), .auto_start(auto_start),
    .auto_reclose(auto_reclose), .oc_ar(1'b0), .link_ok(link_ok), .win_done(win_done), .blk_done(blk_done),
    .v_healthy(v_healthy), .start_dly(start_dly), .reclose_dly(reclose_dly), .reclose_max(reclose_max),
    .rearm(rearm), .force_trip(force_trip), .remote_lko(1'b0), .state(state), .relay_closed(relay_closed),
    .relay_en(relay_en), .trip_led(trip_led), .first_fault(first_fault), .latch(latch), .rc(rc),
    .trip_evt(trip_evt));

  // ---- monitors -----------------------------------------------------------------------
  typedef struct { int unsigned from, to, first, latch, rc; } tr_t;
  tr_t         dut_tr [$];
  int unsigned dut_trip [$];

  initial begin
    #1;
    if (relay_en !== 1'b0) begin
      $error("relay_en %b before the first clock edge", relay_en);              // REQ-20
      n_err++;
    end
  end

  always @(posedge clk) begin
    if (rst_n) begin
      trip_state_t s, d;
      s = dut.st_q;
      d = dut.st_d;
      seen[s] = 1'b1;
      if (force_trip && s != ST_INIT) begin
        case (s)
          ST_WAIT_V:  cov[4]++;
          ST_CLOSED:  cov[9]++;
          ST_TRIP_AR: cov[13]++;
          ST_LOCKOUT: cov[16]++;
          default: ;
        endcase
      end else if (force_trip) begin
        cov[21]++;
      end
      if (d != s) begin
        tr_t t;
        t.from  = s;
        t.to    = d;
        t.first = dut.first_d;
        t.latch = dut.latch_d;
        t.rc    = dut.rc_d;
        dut_tr.push_back(t);
        n_tr++;
        if (!force_trip) begin
          case ({s, d})
            {ST_INIT, ST_WAIT_V}:      cov[0]++;
            {ST_INIT, ST_LOCKOUT}:     cov[1]++;
            {ST_WAIT_V, ST_CLOSED}:    cov[2]++;
            {ST_WAIT_V, ST_LOCKOUT}:   cov[3]++;
            {ST_CLOSED, ST_TRIP_AR}:   cov[5]++;
            {ST_CLOSED, ST_LOCKOUT}:   cov[!dut.ar_code ? 6 : (!auto_reclose ? 8 : 7)]++;
            {ST_TRIP_AR, ST_CLOSED}:   cov[11]++;
            {ST_TRIP_AR, ST_LOCKOUT}:  cov[12]++;
            {ST_TRIP_AR, ST_WAIT_V}:   cov[14]++;
            {ST_LOCKOUT, ST_WAIT_V}:   cov[15]++;
            default: ;
          endcase
        end
      end
      if (blk_done && s == ST_CLOSED && dut.cc_c == 12'(RC_CLR_BLKS) && rc != 0) cov[10]++;
      if (trip_evt) dut_trip.push_back(first_fault);
    end
  end

  always @(negedge clk) begin
    #2;                                         // after the stimulus applied on this edge
    if (relay_en !== (rst_n && state == ST_CLOSED) || (rst_n && trip_led !== (state inside {ST_TRIP_AR, ST_LOCKOUT}))) begin
      $error("relay_en %b / trip_led %b in state %0d, rst_n %b", relay_en, trip_led, state, rst_n);  // REQ-20
      n_err++;
    end
  end

  // ---- stimulus helpers -----------------------------------------------------------------
  task automatic do_reset();
    if (rst_n) begin
      case (dut.st_q)
        ST_WAIT_V:  cov[17]++;
        ST_CLOSED:  cov[18]++;
        ST_TRIP_AR: cov[19]++;
        ST_LOCKOUT: cov[20]++;
        default: ;
      endcase
    end
    rst_n = 1'b0;
    req_lo = '0;
    fault_en = RST_FAULT_EN;
    auto_start = RST_CTRL[CTRL_AUTO_START];
    auto_reclose = RST_CTRL[CTRL_AUTO_RECLOSE];
    start_dly = RST_START_DLY;
    reclose_dly = RST_RECLOSE_DLY;
    reclose_max = RST_RECLOSE_MAX;
    link_ok = 1'b0;
    v_healthy = 1'b0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    dut_tr.delete();
    dut_trip.delete();
  endtask

  task automatic settle();
    repeat (SETTLE) @(negedge clk);
  endtask

  task automatic pulse(ref logic sig);
    sig = 1'b1;
    @(negedge clk);
    sig = 1'b0;
    repeat (SETTLE - 1) @(negedge clk);
  endtask

  // ---- 1. model replay ------------------------------------------------------------------
  typedef struct { byte kind; longint n; longint f [5]; int cause; } ev_t;

  task automatic run(input string name);
    int fd, r;
    string tag, rest;
    longint v [20];
    ev_t evs [$];
    ev_t ft [$];                                // expected F and T lines with their cause
    ev_t pend [$];
    int last_in;
    fd = $fopen({vec_dir, "/", name, "_exp.txt"}, "r");
    if (fd == 0) $fatal(1, "cannot open %s_exp.txt", name);
    last_in = -1;
    while ($fscanf(fd, "%s", tag) == 1) begin
      ev_t e;
      e.kind = 0;
      if (tag == "S") begin
        for (int i = 0; i < 14; i++) r = $fscanf(fd, "%d", v[i]);
        e.kind = "S"; e.n = v[0]; e.f[0] = v[10];
      end else if (tag == "B") begin
        for (int i = 0; i < 20; i++) r = $fscanf(fd, "%d", v[i]);
        e.kind = "B"; e.n = v[1]; e.f[0] = v[15]; e.f[1] = v[16];
      end else if (tag == "W") begin
        for (int i = 0; i < 8; i++) r = $fscanf(fd, "%d", v[i]);
        e.kind = "W"; e.n = v[1];
      end else if (tag == "L") begin
        r = $fscanf(fd, "%d %d %d", v[0], v[1], v[2]);
        e.kind = "L"; e.n = v[0]; e.f[0] = v[2];
      end else if (tag == "C") begin
        for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);
        e.kind = "C"; e.n = v[0]; e.f[0] = v[2]; e.f[1] = v[3]; e.f[2] = v[5]; e.f[3] = v[6];
      end else if (tag == "U") begin
        r = $fscanf(fd, "%d %d", v[0], v[1]);
        e.kind = "U"; e.n = v[0];
      end else if (tag == "F") begin
        for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);
        e.kind = "F"; e.n = v[0];
        for (int i = 0; i < 5; i++) e.f[i] = v[2 + i];
      end else if (tag == "T") begin
        r = $fscanf(fd, "%d %d %d", v[0], v[1], v[2]);
        e.kind = "T"; e.n = v[0]; e.f[0] = v[2];
      end else begin
        r = $fgets(rest, fd);
      end
      if (e.kind == "F" || e.kind == "T") begin
        pend.push_back(e);
      end else if (e.kind != 0) begin
        // F/T just before an S line of the same sample come from its IOC step
        foreach (pend[i]) begin
          pend[i].cause = (e.kind == "S" && e.n == pend[i].n) ? evs.size() : last_in;
          ft.push_back(pend[i]);
        end
        pend.delete();
        last_in = evs.size();
        evs.push_back(e);
      end
    end
    foreach (pend[i]) begin
      pend[i].cause = last_in;
      ft.push_back(pend[i]);
    end
    $fclose(fd);

    do_reset();
    foreach (evs[j]) begin
      ev_t e;
      e = evs[j];
      case (e.kind)
        "S": begin
          req_lo[FB_IOC] = e.f[0][0];
          settle();
        end
        "B": begin
          req_lo    = 5'(e.f[0]);
          v_healthy = e.f[1][0];
          pulse(blk_done);
        end
        "W": pulse(win_done);
        "L": begin
          link_ok = e.f[0][0];
          settle();
        end
        "U": pulse(rearm);
        "C": begin
          if (e.f[0] == OP_WRITE && e.f[2] == RS_OK) begin
            case (e.f[1])
              A_CTRL: begin
                auto_start   = e.f[3][CTRL_AUTO_START];
                auto_reclose = e.f[3][CTRL_AUTO_RECLOSE];
              end
              A_FAULT_EN:    fault_en    = W_FAULT_EN'(e.f[3]);
              A_START_DLY:   start_dly   = W_START_DLY'(e.f[3]);
              A_RECLOSE_DLY: reclose_dly = W_RECLOSE_DLY'(e.f[3]);
              A_RECLOSE_MAX: reclose_max = RC_W'(e.f[3]);
              A_CMD: begin
                rearm      = e.f[3][CMD_REARM];
                force_trip = e.f[3][CMD_FORCE_TRIP];
                @(negedge clk);
                rearm      = 1'b0;
                force_trip = 1'b0;
              end
              default: ;
            endcase
          end
          settle();
        end
        default: ;
      endcase
      n_ev++;
      // the model's transitions and trips caused by this event, in order
      while (ft.size() != 0 && ft[0].cause == j) begin
        ev_t x;
        x = ft.pop_front();
        if (x.kind == "F") begin
          if (dut_tr.size() == 0) begin
            $error("%s event %0d (%c, n %0d): model %0d->%0d, RTL no transition", name, j, e.kind, e.n,
                   x.f[0], x.f[1]);
            n_err++;
          end else begin
            tr_t t;
            t = dut_tr.pop_front();
            if (t.from != x.f[0] || t.to != x.f[1] || t.first != x.f[2] || t.latch != x.f[3] || t.rc != x.f[4]) begin
              $error("%s event %0d (%c, n %0d): RTL %0d->%0d first %0d latch %02h rc %0d, model %0d->%0d %0d %02h %0d",
                     name, j, e.kind, e.n, t.from, t.to, t.first, t.latch, t.rc, x.f[0], x.f[1], x.f[2], x.f[3], x.f[4]);
              n_err++;
            end
          end
        end else begin
          if (dut_trip.size() == 0 || dut_trip[0] != x.f[0]) begin
            $error("%s event %0d: model trip code %0d, RTL %p", name, j, x.f[0], dut_trip);
            n_err++;
          end
          if (dut_trip.size() != 0) void'(dut_trip.pop_front());
          n_trip++;
        end
      end
      if (dut_tr.size() != 0 || dut_trip.size() != 0) begin
        $error("%s event %0d (%c, n %0d): RTL %0d extra transitions (first %0d->%0d), %0d trips", name, j,
               e.kind, e.n, dut_tr.size(), dut_tr[0].from, dut_tr[0].to, dut_trip.size());
        n_err++;
        dut_tr.delete();
        dut_trip.delete();
      end
    end
    if (ft.size() != 0) begin
      $error("%s: %0d model transitions not reached", name, ft.size());
      n_err++;
    end
  endtask

  // ---- 2. directed: reset from every state, FORCE_TRIP in INIT ---------------------------
  task automatic directed();
    do_reset();
    pulse(force_trip);                          // INIT: ignored
    if (state != ST_INIT) begin $error("FORCE_TRIP left INIT"); n_err++; end
    link_ok = 1'b1;
    pulse(win_done);                            // -> WAIT_V
    do_reset();                                 // from WAIT_V
    start_dly = '0;                             // acts as 1: one healthy block needed
    link_ok = 1'b1;
    pulse(win_done);                            // -> WAIT_V
    if (state != ST_WAIT_V) begin $error("START_DLY 0 closed without a healthy block"); n_err++; end
    v_healthy = 1'b1;
    pulse(blk_done);                            // -> CLOSED
    if (state != ST_CLOSED) begin $error("not CLOSED after one block with START_DLY 0"); n_err++; end
    do_reset();                                 // from CLOSED
    start_dly = '0;
    reclose_dly = '0;
    link_ok = 1'b1;
    pulse(win_done);
    v_healthy = 1'b1;
    pulse(blk_done);
    req_lo[FB_UV] = 1'b1;
    settle();                                   // CLOSED -> TRIP_AR
    if (state != ST_TRIP_AR) begin $error("not TRIP_AR after UV"); n_err++; end
    req_lo[FB_UV] = 1'b0;
    settle();                                   // RECLOSE_DLY 0 acts as 1: no reclose yet
    if (state != ST_TRIP_AR) begin $error("RECLOSE_DLY 0 reclosed without a healthy block"); n_err++; end
    pulse(blk_done);                            // one healthy block -> CLOSED
    if (state != ST_CLOSED || rc != 1) begin $error("no reclose after one block, RECLOSE_DLY 0"); n_err++; end
    req_lo[FB_UV] = 1'b1;
    settle();                                   // CLOSED -> TRIP_AR again
    do_reset();                                 // from TRIP_AR
    link_ok = 1'b1;
    pulse(win_done);
    pulse(force_trip);                          // WAIT_V -> LOCKOUT
    if (first_fault != FC_TEST) begin $error("FORCE_TRIP alone: first %0d, expected TEST", first_fault); n_err++; end
    do_reset();                                 // from LOCKOUT
    // FORCE_TRIP and a real request in the same clock: the fault code wins (D8)
    start_dly = 16'd1;
    link_ok = 1'b1;
    pulse(win_done);
    v_healthy = 1'b1;
    pulse(blk_done);                            // -> CLOSED
    req_lo[FB_IOC] = 1'b1;
    force_trip = 1'b1;
    @(negedge clk);
    force_trip = 1'b0;
    settle();
    if (state != ST_LOCKOUT || first_fault != FC_IOC) begin
      $error("FORCE_TRIP + IOC: state %0d first %0d, expected LOCKOUT/IOC", state, first_fault);
      n_err++;
    end
    do_reset();
    // D27: LINK masked in FAULT_EN still trips from CLOSED, without its latch bit
    fault_en = 6'h1F;
    start_dly = 16'd1;
    reclose_dly = 16'd1;
    req_lo = '0;
    link_ok = 1'b1;
    pulse(win_done);
    v_healthy = 1'b1;
    pulse(blk_done);                            // -> CLOSED
    link_ok = 1'b0;
    settle();                                   // CLOSED -> TRIP_AR on LINK
    if (state != ST_TRIP_AR || first_fault != FC_LINK || latch[FB_LINK]) begin
      $error("masked LINK: state %0d first %0d latch %02h, expected TRIP_AR/LINK, LINK not latched", state,
             first_fault, latch);
      n_err++;
    end
    // D8: FORCE_TRIP from CLOSED after the reclose replaces the stale first fault
    link_ok = 1'b1;
    pulse(blk_done);                            // reclose -> CLOSED, first still LINK
    pulse(force_trip);
    if (state != ST_LOCKOUT || first_fault != FC_TEST) begin
      $error("FORCE_TRIP after a reclose: state %0d first %0d, expected LOCKOUT/TEST", state, first_fault);
      n_err++;
    end
    do_reset();
    dut_tr.delete();
    dut_trip.delete();
  endtask

  initial begin
    int n_hit;
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
    foreach (cov[i]) cov[i] = 0;
    foreach (seen[i]) seen[i] = 1'b0;
    fault_en = RST_FAULT_EN;
    auto_start = 1'b1;
    auto_reclose = 1'b1;
    start_dly = RST_START_DLY;
    reclose_dly = RST_RECLOSE_DLY;
    reclose_max = RST_RECLOSE_MAX;
    @(negedge clk);
    foreach (VEC[i]) run(VEC[i]);
    directed();
    n_hit = 0;
    foreach (cov[i]) begin
      if (cov[i] != 0) n_hit++;
      else $error("coverage: bin '%s' not hit", BIN_NAME[i]);
    end
    foreach (seen[i]) if (!seen[i]) $error("coverage: state %0d not visited", i);
    $display("coverage: %0d/5 states, %0d/%0d transition/reset bins", seen.sum() with (int'(item)), n_hit, N_BIN);
    if (n_err == 0 && n_hit == N_BIN && seen.sum() with (int'(item)) == 5)
      $display("PASS trip_fsm_tb: %0d events from %0d files, %0d transitions and %0d trips as the model; 100 %% state and transition coverage",
               n_ev, N_VEC, n_tr, n_trip);
    else
      $display("FAIL trip_fsm_tb: %0d errors, %0d/%0d bins", n_err, n_hit, N_BIN);
    $finish;
  end

endmodule
