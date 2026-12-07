// -----------------------------------------------------------------------------
// sensed_tb
// Sensed-fault path of the two-board demo top (fpga/demo/basys3_lora_node.sv, the build's parameters: real-PCB
// calibration and 12 V preset as the metering core's reset values) with board A's SW13 (NO_ADC) = 0:
//   Teensy frames on JA3 -> metering core copy (frame_parser, dsp_seq, fault_detect: IOC per sample, SOC per
//   20 ms block) -> oc_cond -> prot_fsm (window, BLOCK, decision at W, LOCKOUT) -> relay_en, and the core's own
//   trip_fsm (UV/OV/MM/LINK) in the relay path. Board B as on the bench: no Teensy (NO_ADC = 1), pole 2, EOL;
//   A's JC1 wired to JC2 of both boards; behavioural radios (sx127x_model) on one air bus; UARTs at 1 Mbaud.
// Teensy stimulus: the frame task of tb/metering_core_copy/basys3_top_tb.sv (0xA5, sequence, V, IA, IB, CRC-8;
//   1 Mbaud, 6400 frames/s), 50 Hz locked to the sample index. V = 13.4 V RMS on the line side (always present).
//   IA = IB = the load current, in phase with V (resistive loads), only while A's relay contacts are closed; the
//   contacts follow relay_en after 10 ms (operate) / 5 ms (release), ASSUMED (similar relays, not measured).
//   Load currents: mid values of the 18 Nov bench table at about 13 V (Load_Board_Demo/test_2026-11-16/
//   thresholds_before_after_margins.txt): 10 ohm 1.30 A, 5 ohm 2.56 A, 3.3 ohm 3.75 A RMS. Thresholds of the
//   preset: SOC 1.680 A RMS, IOC 4.276 A peak (2 consecutive samples), gross guard not used in lora_pole mode.
// Inception = the first Teensy sample that carries the new current (a real inception lies 0-156 us earlier).
// Times from the simulator (inception, window start = A's ioc_start, decision = ev_decide, relay command =
// relay_close falling) and from the boards' event lines (D dec_us from the window start, A ack_us).
// GROUP (-generic_top GROUP=n), each from power-on (the core's 1 s START_DLY after the first rearm is kept):
//   1: healthy 10 ohm load (relay closes after rearm, no trip), single-sample spikes just above the IOC threshold
//      on the healthy load (no trip), short transients: 3.3 ohm for 2 ms (window, no trip) and 3.3 ohm for 8 ms
//      inside one 20 ms block (the block RMS exceeds SOC, the level holds to W: trip, the designed behaviour)
//   2: IOC between A and B (3.3 ohm) at three inception phases (90, 0, 129 deg), link loss (frames stop)
//   3: SOC-only between A and B (5 ohm) at two offsets in the 20 ms block, fault beyond B that persists (5 ohm,
//      B SEES_FAULT = 1: B trips at W, A blocked, A backup at t_bk = 471 ms)
// Results: $RES_DIR/sensed_tb_G<GROUP>.txt (RTL-SIM). Ends with "PASS sensed_tb G<n> ..." or "FAIL ...".
// -----------------------------------------------------------------------------
module sensed_tb #(parameter int GROUP = 1);
  import mc_pkg::*;

  localparam int  N       = 2;
  localparam int  BAUD    = 1_000_000;
  localparam real BIT_NS  = 1.0e9 / BAUD;
  localparam real T_BIT_T = 1000.0;                         // Teensy UART, 1 Mbaud (ns)
  localparam real T_SMP   = 1.0e9 / FS_HZ_DEFAULT;          // 156 250 ns
  localparam real PI      = 3.141592653589793;
  localparam real SQ2     = 1.4142135623730951;
  localparam real GAIN_V  = 57_248.0;                       // = the demo top's CAL_GAIN_V / _IA / _IB
  localparam real GAIN_IA = 100_837.0;
  localparam real GAIN_IB = 100_265.0;
  localparam real V_RMS   = 13_400.0;                       // mV
  localparam real I_10R   = 1300.0, I_5R = 2560.0, I_3R3 = 3750.0;   // mA RMS
  localparam real IOC_PK  = 1120.0 * 2.7 * SQ2;             // 4276 mA: PRE_I_NOM x IOC_K x sqrt2
  localparam real SPK_MA  = 1.05 * IOC_PK;                  // single-sample spike, 5 % above the IOC threshold
  localparam int  SPK_EVERY = 64;                           // two spikes per 20 ms block
  localparam int unsigned SUM_MID = 16384;                  // ADC-sum mid scale and maximum (basys3_top_tb)
  localparam int unsigned SUM_MAX = 32760;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  wire [N-1:0]           air_on;
  wire [N-1:0][31:0]     air_key;
  wire [N-1:0][7:0]      air_len;
  wire [N-1:0][8*64-1:0] air_data;

  logic [15:0] sw [N];
  logic        urx [N];
  wire         utx [N], relay [N], sout [N];
  logic        teensy = 1'b1;
  string       lines [N][$];
  int          errors = 0;
  int          fres = 0;

  for (genvar i = 0; i < N; i++) begin : g_b
    wire nss, sck, mosi, miso, nreset, dio0;
    wire [15:0] led;
    wire [6:0] seg;
    wire dp;
    wire [3:0] an;
    basys3_lora_node #(.BAUD(BAUD)) u_top (
      .clk(clk), .sw(sw[i]), .btn_c(1'b0), .btn_u(1'b0), .btn_l(1'b0), .btn_d(1'b0),
      .led(led), .seg(seg), .dp(dp), .an(an), .uart_rxd(urx[i]), .uart_txd(utx[i]),
      .ra_nss(nss), .ra_sck(sck), .ra_mosi(mosi), .ra_miso(miso), .ra_nreset(nreset), .ra_dio0(dio0),
      .relay_en(relay[i]), .strobe_out(sout[i]), .strobe_in(sout[0]), .teensy_rx(i == 0 ? teensy : 1'b1));
    sx127x_model #(.IDX(i), .N(N)) u_rad (
      .nss(nss), .sck(sck), .mosi(mosi), .miso(miso), .nreset(nreset), .dio0(dio0),
      .tx_on(air_on[i]), .tx_key(air_key[i]), .tx_len(air_len[i]), .tx_data(air_data[i]),
      .air_on(air_on), .air_key(air_key), .air_len(air_len), .air_data(air_data),
      .brownout(1'b0), .drop_next(1'b0), .force_stdby(1'b0), .freeze_rssi(1'b0), .steady_rssi(1'b0), .drop_from('0), .n_lrm_viol(), .n_spi_viol(),
      .n_rx_ok(), .n_rx_lost());
    initial begin
      string cur;
      byte   c;
      cur = "";
      forever begin
        @(negedge utx[i]);
        #(BIT_NS * 1.5);
        for (int b = 0; b < 8; b++) begin c[b] = utx[i]; #(BIT_NS); end
        if (c == 8'h0A) begin lines[i].push_back(cur); cur = ""; end
        else if (c != 8'h0D) cur = {cur, string'(c)};
      end
    end
  end

  // ---- probes: window start, decision, relay command, relay output, core requests ----
  realtime ws_t [N][$], dec_t [N][$], cmd_fall_t [N][$], rel_fall_t [N][$], rel_rise_t [N][$];
  int      n_ioc_req = 0, n_oc_req = 0;
  always @(posedge g_b[0].u_top.ioc_start)       ws_t[0].push_back($realtime);
  always @(posedge g_b[1].u_top.ioc_start)       ws_t[1].push_back($realtime);
  always @(posedge g_b[0].u_top.ev_decide)       dec_t[0].push_back($realtime);
  always @(posedge g_b[1].u_top.ev_decide)       dec_t[1].push_back($realtime);
  always @(negedge g_b[0].u_top.relay_close)     cmd_fall_t[0].push_back($realtime);
  always @(negedge g_b[1].u_top.relay_close)     cmd_fall_t[1].push_back($realtime);
  always @(negedge relay[0])                     rel_fall_t[0].push_back($realtime);
  always @(negedge relay[1])                     rel_fall_t[1].push_back($realtime);
  always @(posedge relay[0])                     rel_rise_t[0].push_back($realtime);
  always @(posedge relay[1])                     rel_rise_t[1].push_back($realtime);
  always @(posedge g_b[0].u_top.ioc_req)         n_ioc_req++;
  always @(posedge g_b[0].u_top.oc_req)          n_oc_req++;
  int      n_soc_req = 0;
  always @(posedge g_b[0].u_top.u_mc.req[FB_SOC]) n_soc_req++;

  // ---- relay contacts of board A (the CTs sit after the relay) ----
  bit          contact = 1'b0;
  int unsigned rgen = 0;
  task automatic contact_after(input int unsigned g, input bit want);
    #(want ? 10.0e6 : 5.0e6);
    if (g == rgen) contact = want;
  endtask
  always @(relay[0]) begin
    rgen++;
    fork
      contact_after(rgen, relay[0] === 1'b1);
    join_none
  end

  // ---- Teensy: frames on board A's JA3 ----
  bit      frames_on = 1'b0;
  int      n_frames = 0;
  real     load_ma = 0.0;                                   // RMS load current while the contacts are closed
  int      k_chg = -1;                                      // frame index of a scheduled load change (inception)
  real     chg_ma = 0.0;
  realtime t_chg = 0;
  bit      spk_on = 1'b0;
  int      spk_n = 0;
  realtime t_last_frame = 0;

  function automatic logic [15:0] word_ma(input real inst_ma, input real gain);
    real x;
    int  s;
    x = inst_ma * 65536.0 / gain / 2.0;
    s = int'(SUM_MID) + $rtoi(x + ((x >= 0.0) ? 0.5 : -0.5));
    if (s < 0) s = 0;
    if (s > int'(SUM_MAX)) s = int'(SUM_MAX);
    return 16'(s << 1);                                     // word_from_sum: x2 (left-justified 16 bit)
  endfunction

  task automatic t_byte(input logic [7:0] b);
    teensy = 1'b0; #(T_BIT_T);
    for (int i = 0; i < 8; i++) begin teensy = b[i]; #(T_BIT_T); end
    teensy = 1'b1; #(T_BIT_T);
  endtask

  initial begin : teensy_gen
    realtime    t_next;
    logic [7:0] f [9];
    logic [7:0] c;
    real        ph, v, ia;
    wait (frames_on);
    t_next = $realtime;
    forever begin
      if (!frames_on) begin wait (frames_on); t_next = $realtime; end
      if (n_frames == k_chg) begin load_ma = chg_ma; t_chg = $realtime; k_chg = -1; end
      ph = real'(n_frames % 128) / 128.0;
      v  = V_RMS * SQ2 * $sin(2.0 * PI * ph);
      ia = contact ? load_ma * SQ2 * $sin(2.0 * PI * ph) : 0.0;
      if (spk_on && contact && (n_frames % SPK_EVERY) == 17) begin
        ia = ((spk_n % 2) == 0) ? SPK_MA : -SPK_MA;
        spk_n++;
      end
      f[0] = 8'hA5; f[1] = 8'(n_frames);
      {f[2], f[3]} = word_ma(v, GAIN_V);
      {f[4], f[5]} = word_ma(ia, GAIN_IA);
      {f[6], f[7]} = word_ma(ia, GAIN_IB);
      c = CRC8_INIT;
      for (int i = 0; i < 8; i++) c = crc8(c, f[i]);
      f[8] = c;
      foreach (f[i]) t_byte(f[i]);
      t_last_frame = $realtime;
      n_frames++;
      t_next += T_SMP;
      #(t_next - $realtime);
    end
  end

  // ---- helpers ----
  task automatic send_cmd(int i, byte c);
    urx[i] = 1'b0; #(BIT_NS);
    for (int b = 0; b < 8; b++) begin urx[i] = c[b]; #(BIT_NS); end
    urx[i] = 1'b1; #(BIT_NS * 2);
  endtask

  task automatic rep(string m);
    $display("%s", m);
    if (fres != 0) $fdisplay(fres, "%s", m);
  endtask

  task automatic fail(string m);
    errors++;
    rep($sformatf("FAIL-CHECK %s", m));
  endtask

  function automatic int fields(string l, output int f [8]);
    int n, v, p;
    n = 0; p = 2;
    while (p + 6 <= l.len() && n < 8) begin
      v = 0;
      for (int k = 0; k < 6; k++) begin
        byte ch;
        ch = l[p + k];
        v = v * 16 + ((ch >= "A") ? (ch - "A" + 10) : (ch - "0"));
      end
      f[n] = v; n++; p += 7;
    end
    return n;
  endfunction

  // k-th (0-based) line with tag t on board i from index from; returns 0 if none
  function automatic bit find_k(int i, byte t, int from, int kth, output int f [8]);
    int k;
    k = 0;
    for (int j = from; j < lines[i].size(); j++)
      if (lines[i][j][0] == t) begin
        if (k == kth) begin void'(fields(lines[i][j], f)); return 1'b1; end
        k++;
      end
    return 1'b0;
  endfunction

  function automatic int count_tag(int i, byte t, int from);
    int n;
    n = 0;
    for (int j = from; j < lines[i].size(); j++) if (lines[i][j][0] == t) n++;
    return n;
  endfunction

  function automatic realtime first_after(realtime q [$], realtime t);
    foreach (q[k]) if (q[k] >= t) return q[k];
    return -1.0;
  endfunction

  function automatic int n_after(realtime q [$], realtime t);
    int n;
    n = 0;
    foreach (q[k]) if (q[k] >= t) n++;
    return n;
  endfunction

  function automatic real ms(realtime a, realtime b);      // b - a in ms
    return (b - a) / 1.0e6;
  endfunction

  // schedule a load change at the next frame with index = idx (mod 128), then wait until it is applied
  task automatic incept_at_phase(int idx, real ma);
    int k;
    k = n_frames + 2;
    while ((k % 128) != idx) k++;
    chg_ma = ma; k_chg = k;
    wait (k_chg == -1);
  endtask

  // schedule a load change ofs samples after the start of a 20 ms block of board A's core
  task automatic incept_in_block(int ofs, real ma);
    int k0;
    @(posedge g_b[0].u_top.u_mc.blk_valid);
    k0 = n_frames;                                          // the next frame starts a new block
    chg_ma = ma; k_chg = k0 + 128 + ofs;
    wait (k_chg == -1);
  endtask

  task automatic rearm(int i);
    send_cmd(i, "U");
  endtask

  // ---- one fault between A and B (A trips at W, LOCKOUT, B locked), then rearm ----
  task automatic trial_between(string label, real lo_ms, real hi_ms, bit soc_only);
    int      f [8], nA, nB, ioc0;
    realtime ti, tws, tdec, tcmd, trel, tb_ws;
    nA = lines[0].size(); nB = lines[1].size(); ioc0 = n_ioc_req;
    ti = t_chg;
    #(300.0e6);
    load_ma = 0.0;                                          // button released / switch off
    tws  = first_after(ws_t[0], ti);
    tdec = first_after(dec_t[0], ti);
    tcmd = first_after(cmd_fall_t[0], ti);
    trel = first_after(rel_fall_t[0], ti);
    if (tws < 0 || tdec < 0 || tcmd < 0 || trel < 0) begin
      fail($sformatf("%s: A window %0t decision %0t command %0t relay %0t", label, tws, tdec, tcmd, trel));
      return;
    end
    if (ms(ti, tws) < lo_ms || ms(ti, tws) > hi_ms)
      fail($sformatf("%s: inception -> window start %0.3f ms outside %0.1f-%0.1f ms", label, ms(ti, tws), lo_ms, hi_ms));
    if (soc_only && n_ioc_req != ioc0) fail($sformatf("%s: IOC request in a SOC-only fault", label));
    if (!find_k(0, "D", nA, 0, f) || f[2] != 0 || f[3] != 0 || f[1] != 36000)
      fail($sformatf("%s: A decision line (SEL, no BLOCK, 36 ms)", label));
    else begin
      int fl [8], fa [8], fbl [8];
      bit hl, ha;
      hl = find_k(0, "L", nA, 0, fl);
      ha = find_k(0, "A", nA, 0, fa);
      if (!hl) fail($sformatf("%s: A sent no LOCKOUT", label));
      if (!ha || fa[2] != 11 || fa[3] != 1) fail($sformatf("%s: A got no ACK (LKO_UNVERIFIED, 1 attempt)", label));
      if (!find_k(1, "l", nB, 0, fbl)) fail($sformatf("%s: B received no LOCKOUT", label));
      if (g_b[1].u_top.pstate != 3'd6) fail($sformatf("%s: B state %0d, expected LOCKED (6)", label, g_b[1].u_top.pstate));
      if (relay[0] !== 1'b0 || relay[1] !== 1'b0) fail($sformatf("%s: relays A %0b B %0b, expected 0 0", label, relay[0], relay[1]));
      if (n_after(ws_t[1], ti) != 0) fail($sformatf("%s: B started a window (SEES_FAULT off)", label));
      rep($sformatf("| %s | %0.3f | %0.3f | %0.3f | %0.3f | %0.3f | %0.3f | %0.3f (%0d att, status %0d) | A OPEN, B LOCKED |",
                    label, ms(ti, tws), ms(tws, tdec), f[1] / 1000.0, ms(ti, tdec), ms(ti, tcmd), ms(ti, trel),
                    fa[1] / 1000.0, fa[3], fa[2]));
    end
    // rearm B then A: A's relay recloses at once (the core's trip_fsm stayed CLOSED)
    rearm(1); rearm(0);
    #(60.0e6);
    if (relay[0] !== 1'b1 || relay[1] !== 1'b1) fail($sformatf("%s: relays after rearm A %0b B %0b", label, relay[0], relay[1]));
    #(40.0e6);
  endtask

  // ---- start-up: power-on, frames, first rearm (the core closes after START_DLY healthy blocks) ----
  task automatic startup();
    int      f [8];
    realtime tu;
    urx[0] = 1'b1; urx[1] = 1'b1;
    sw[0] = 16'h0010;                                       // A: pole 1, SW13 = 0 (sensed), SW9 = 0
    sw[1] = 16'h2000 | 16'h0400 | 16'h0020;                 // B: pole 2, EOL, NO_ADC, SW9 = 0
    #(1.0e6);
    frames_on = 1'b1;
    #(29.0e6);
    for (int i = 0; i < N; i++)
      if (!find_k(i, "V", 0, 0, f) || f[0] != 1 || f[2] != i + 1 || f[4] != 36000)
        fail($sformatf("board %0d status line (radio_ok, pole, W)", i));
    if (g_b[0].u_top.u_mc.u_reg.gain != {24'd100_265, 24'd100_837, 24'd57_248} ||
        g_b[0].u_top.u_mc.u_reg.i_nom != 20'd1120 || g_b[0].u_top.u_mc.u_reg.ioc_k != 16'd11_059)
      fail("metering core reset calibration / preset");
    #(220.0e6);                                             // 250 ms: link up, first 1024-sample window done
    if (g_b[0].u_top.u_mc.link_ok !== 1'b1) fail("A: Teensy link not up at 250 ms");
    if (g_b[0].u_top.u_mc.state != ST_LOCKOUT || g_b[0].u_top.mc_relay_en !== 1'b0)
      fail($sformatf("A core after power-on: state %0d (expected LOCKOUT, auto-start off in lora_pole)",
                     g_b[0].u_top.u_mc.state));
    if (relay[0] !== 1'b0 || relay[1] !== 1'b0) fail("relays not open after power-on (boot-open)");
    tu = $realtime;
    rearm(1); rearm(0);
    while (relay[0] !== 1'b1 && ms(tu, $realtime) < 1500.0) #(1.0e6);
    if (relay[0] !== 1'b1) fail("A: relay not closed 1.5 s after the first rearm");
    else rep($sformatf("- first rearm ('U'): B relay closed after %0.3f ms (NO_ADC), A relay closed after %0.3f ms (core trip_fsm WAIT_V -> CLOSED after START_DLY = 50 healthy 20 ms blocks); core state %0d (CLOSED = %0d)",
                       ms(tu, first_after(rel_rise_t[1], tu)), ms(tu, first_after(rel_rise_t[0], tu)),
                       g_b[0].u_top.u_mc.state, ST_CLOSED));
    #(20.0e6);                                              // contacts closed
  endtask

  // sim-time watchdog
  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 6.0;
    #(wd_s * 1.0e9);
    $fatal(1, "sensed_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    string res_dir;
    int    f [8], nA, nB, ioc0, oc0, soc0, nws0, nws1;
    realtime t0;
    if (!$value$plusargs("RES_DIR=%s", res_dir)) res_dir = ".";
    fres = $fopen($sformatf("%s/sensed_tb_G%0d.txt", res_dir, GROUP), "w");
    rep($sformatf("# sensed_tb G%0d (RTL-SIM): demo top x2, board A SW13 = 0 with Teensy frames (V 13.4 V RMS; 10 ohm 1.30 A, 5 ohm 2.56 A, 3.3 ohm 3.75 A RMS), board B NO_ADC; W = 36 ms (FSK); contacts 10 ms operate / 5 ms release (ASSUMED)", GROUP));
    rep("# inception = first Teensy sample with the new current; window start = A's ioc_start; decision = ev_decide; command = relay_close falls; relay = relay_en falls (contacts open 5 ms later)");
    startup();

    if (GROUP == 1) begin
      // healthy load: no window, relays stay closed
      load_ma = I_10R;
      nA = lines[0].size(); nB = lines[1].size(); ioc0 = n_ioc_req; oc0 = n_oc_req;
      t0 = $realtime;
      #(300.0e6);
      if (n_after(ws_t[0], t0) != 0 || n_after(ws_t[1], t0) != 0 || n_ioc_req != ioc0 || n_oc_req != oc0 ||
          count_tag(0, "F", nA) != 0 || count_tag(0, "D", nA) != 0 || count_tag(1, "D", nB) != 0 ||
          relay[0] !== 1'b1 || relay[1] !== 1'b1)
        fail("healthy 10 ohm load: window, request or relay change");
      else rep("- healthy 10 ohm load (1.30 A RMS), 300 ms: 0 IOC/SOC requests, 0 windows, relays stay closed: PASS");
      // single-sample spikes just above the IOC threshold on the healthy load
      nA = lines[0].size(); nB = lines[1].size(); ioc0 = n_ioc_req; oc0 = n_oc_req;
      t0 = $realtime; spk_n = 0; spk_on = 1'b1;
      #(400.0e6);
      spk_on = 1'b0;
      #(40.0e6);
      if (n_after(ws_t[0], t0) != 0 || n_after(ws_t[1], t0) != 0 || n_ioc_req != ioc0 || n_oc_req != oc0 ||
          count_tag(0, "D", nA) != 0 || relay[0] !== 1'b1 || relay[1] !== 1'b1)
        fail($sformatf("noise: %0d spikes gave IOC %0d / SOC %0d requests, %0d windows", spk_n, n_ioc_req - ioc0,
                       n_oc_req - oc0, n_after(ws_t[0], t0)));
      else rep($sformatf("- noise: %0d single-sample spikes of +/-%0.0f mA (1.05 x IOC threshold %0.0f mA peak, alternating sign, 2 per 20 ms block) on the healthy load, 400 ms: 0 IOC/SOC requests, 0 windows, relays stay closed: PASS",
                         spk_n, SPK_MA, IOC_PK));
      // short transient: 3.3 ohm for 2 ms from 90 deg. Even with the whole burst at the peak inside one block the
      // block RMS stays below SOC (1.59 A, CALCULATED), so only IOC fires and the level is gone at W: no trip.
      load_ma = 0.0;
      #(40.0e6);
      nA = lines[0].size(); nB = lines[1].size(); soc0 = n_soc_req;
      incept_at_phase(32, I_3R3);
      t0 = t_chg;
      #(2.0e6);
      load_ma = 0.0;
      #(200.0e6);
      begin
        realtime tws, tdec;
        tws = first_after(ws_t[0], t0); tdec = first_after(dec_t[0], t0);
        if (tws < 0 || tdec < 0) fail("transient 2 ms: no window / no decision on A");
        else if (n_soc_req != soc0 || n_after(cmd_fall_t[0], t0) != 0 || relay[0] !== 1'b1 || relay[1] !== 1'b1 ||
                 count_tag(0, "L", nA) != 0 || count_tag(1, "l", nB) != 0 || g_b[0].u_top.pstate != 3'd1)
          fail($sformatf("transient 2 ms: SOC requests %0d, relay command %0d, relays %0b %0b, state %0d",
                         n_soc_req - soc0, n_after(cmd_fall_t[0], t0), relay[0], relay[1], g_b[0].u_top.pstate));
        else rep($sformatf("- transient 3.3 ohm for 2 ms from 90 deg: window %0.3f ms after inception (IOC), no SOC request, decision %0.3f ms after the window start: fault gone -> ARMED, no relay command, no LOCKOUT: PASS",
                           ms(t0, tws), ms(tws, tdec)));
      end
      // short transient: 3.3 ohm for 8 ms placed inside one 20 ms block: the block RMS rises above SOC (2.07 A or
      // more at any phase, CALCULATED), the SOC request holds the over-current level to W: A trips (designed behaviour)
      rep("| case | inception -> window start (ms) | window start -> decision (ms, sim) | D line dec_us (ms) | inception -> decision (ms) | inception -> relay command (ms) | inception -> relay_en low (ms) | relay command -> ACK (ms, A line) | end state |");
      rep("|---|---|---|---|---|---|---|---|---|");
      soc0 = n_soc_req;
      incept_in_block(2, I_3R3);
      #(8.0e6);
      load_ma = 0.0;
      trial_between("transient 3.3 ohm for 8 ms inside one 20 ms block (trips via SOC, as designed)", 0.0, 8.0, 1'b0);
      if (n_soc_req == soc0) fail("transient 8 ms: no SOC request");
      else rep("- transient 3.3 ohm for 8 ms inside one block: SOC request at the block end (block RMS above 1.68 A) kept the over-current level up to W, so A tripped at W: designed behaviour: PASS");
    end

    if (GROUP == 2) begin
      rep("| case | inception -> window start (ms) | window start -> decision (ms, sim) | D line dec_us (ms) | inception -> decision (ms) | inception -> relay command (ms) | inception -> relay_en low (ms) | relay command -> ACK (ms, A line) | end state |");
      rep("|---|---|---|---|---|---|---|---|---|");
      // IOC between A and B, 3.3 ohm, three inception phases (no load before: S1 off)
      load_ma = 0.0; #(20.0e6);
      incept_at_phase(32, I_3R3); trial_between("IOC 3.3 ohm, inception at 90 deg", 0.2, 6.8, 1'b0);
      incept_at_phase(0, I_3R3);  trial_between("IOC 3.3 ohm, inception at 0 deg", 0.2, 6.8, 1'b0);
      incept_at_phase(46, I_3R3); trial_between("IOC 3.3 ohm, inception at 129 deg", 0.2, 6.8, 1'b0);
      // link loss: frames stop on the healthy load
      load_ma = I_10R;
      #(40.0e6);
      nA = lines[0].size(); nB = lines[1].size(); nws0 = ws_t[0].size(); nws1 = ws_t[1].size();
      frames_on = 1'b0;
      #(T_SMP);                                             // the frame in flight ends
      t0 = $realtime;
      #(100.0e6);
      begin
        realtime trel;
        trel = first_after(rel_fall_t[0], t0 - 1.0e6);
        if (trel < 0 || relay[0] !== 1'b0) fail("link loss: A's relay did not open");
        else if (g_b[0].u_top.u_mc.state != ST_TRIP_AR || g_b[0].u_top.relay_close !== 1'b1 ||
                 g_b[0].u_top.pstate != 3'd1 || relay[1] !== 1'b1 || ws_t[0].size() != nws0 || ws_t[1].size() != nws1 ||
                 count_tag(0, "B", nA) + count_tag(0, "L", nA) + count_tag(0, "D", nA) + count_tag(0, "S", nA) != 0 ||
                 count_tag(1, "b", nB) + count_tag(1, "l", nB) + count_tag(1, "D", nB) + count_tag(1, "S", nB) != 0)
          fail($sformatf("link loss: core state %0d, relay_close %0b, pstate %0d, B relay %0b, lines A %0d B %0d",
                         g_b[0].u_top.u_mc.state, g_b[0].u_top.relay_close, g_b[0].u_top.pstate, relay[1],
                         lines[0].size() - nA, lines[1].size() - nB));
        else rep($sformatf("- link loss (frames stop on the healthy load): A's relay opened %0.3f ms after the last frame (core LINK -> TRIP_AR); prot_fsm stays ARMED with the relay command closed, no window, no radio message on either board, B's relay stays closed: PASS. Reclose after the frames return (RECLOSE_DLY = 250 blocks = 5 s): NOT RUN in sim.",
                           ms(t_last_frame, trel)));
      end
      frames_on = 1'b1;
      #(30.0e6);
      if (g_b[0].u_top.u_mc.link_ok !== 1'b1) fail("link loss: link not back after the frames returned");
    end

    if (GROUP == 3) begin
      rep("| case | inception -> window start (ms) | window start -> decision (ms, sim) | D line dec_us (ms) | inception -> decision (ms) | inception -> relay command (ms) | inception -> relay_en low (ms) | relay command -> ACK (ms, A line) | end state |");
      rep("|---|---|---|---|---|---|---|---|---|");
      load_ma = 0.0; #(20.0e6);
      // SOC-only between A and B, 5 ohm, two offsets in the 20 ms block (CALCULATED window start 8-29 ms)
      incept_in_block(13, I_5R); trial_between("SOC 5 ohm, inception 13 samples (2.0 ms) into a block", 8.0, 29.0, 1'b1);
      incept_in_block(90, I_5R); trial_between("SOC 5 ohm, inception 90 samples (14.1 ms) into a block", 8.0, 29.0, 1'b1);
      // fault beyond B that persists: B SEES_FAULT = 1 (A's JC1 copy), B trips at W, A blocked, A backup
      sw[1] = sw[1] | 16'h0200;
      #(20.0e6);
      nA = lines[0].size(); nB = lines[1].size();
      incept_in_block(13, I_5R);
      t0 = t_chg;
      #(700.0e6);
      load_ma = 0.0;
      begin
        int fb [8], fa1 [8], fa2 [8];
        realtime twa, twb, tdb, tda1, tcmd;
        twa = first_after(ws_t[0], t0); twb = first_after(ws_t[1], t0);
        tdb = first_after(dec_t[1], t0); tda1 = first_after(dec_t[0], t0);
        tcmd = first_after(cmd_fall_t[0], t0);
        if (twa < 0 || twb < 0 || tdb < 0 || tda1 < 0 || tcmd < 0) fail("beyond B: missing window / decision / command");
        else if (!find_k(1, "D", nB, 0, fb) || fb[2] != 0 || fb[1] != 36000) fail("beyond B: B decision (SEL at 36 ms)");
        else if (!find_k(0, "D", nA, 0, fa1) || fa1[3] != 1) fail("beyond B: A not blocked at W (BLOCK seen)");
        else if (!find_k(0, "D", nA, 1, fa2) || fa2[2] != 1 || fa2[1] < 471000 || fa2[1] > 471002)
          fail("beyond B: A backup (cause BACKUP at 471 ms)");
        else if (relay[0] !== 1'b0 || relay[1] !== 1'b0 || count_tag(0, "L", nA) != 0)
          fail($sformatf("beyond B: relays A %0b B %0b, A LOCKOUTs %0d", relay[0], relay[1], count_tag(0, "L", nA)));
        else begin
          rep($sformatf("- beyond B (5 ohm persisting, B SEES_FAULT = 1): window start %0.3f ms after inception on A, B %0.0f ns after A (JC wire); B decision SEL %0.3f ms after its window start (D %0.3f ms), B relay command open; A at W: BLOCKED (BLOCK seen); A backup %0.3f ms after its window start (D line %0.3f ms, cause BACKUP), %0.3f ms after inception; A relay command open, no LOCKOUT from a backup trip: PASS",
                            ms(t0, twa), (twb - twa), ms(twb, tdb), fb[1] / 1000.0, ms(twa, tcmd), fa2[1] / 1000.0, ms(t0, tcmd)));
        end
      end
      sw[1] = sw[1] & ~16'h0200;
      #(20.0e6);
      rearm(1); rearm(0);
      #(60.0e6);
      if (relay[0] !== 1'b1 || relay[1] !== 1'b1) fail("beyond B: relays after rearm");
    end

    if (errors == 0) rep($sformatf("PASS sensed_tb G%0d", GROUP));
    else rep($sformatf("FAIL sensed_tb G%0d: %0d checks failed", GROUP, errors));
    if (fres != 0) $fclose(fres);
    $finish;
  end
endmodule
