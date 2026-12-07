// -----------------------------------------------------------------------------
// chip_tb
// Two GF180 chip cores (rtl/chip/lora_pole_core.sv, CLK_HZ 20 MHz, SPI_DIV 2, status UART 115200 as built)
// on one behavioural air bus (sx127x_model), each with its own Teensy CT/ADC frames (1 Mbaud, 6400 frames/s,
// the frame task of sensed_tb / basys3_top_tb). Based on tb/sensed_tb.sv (FPGA demo top); differences:
//   - both chips sense their own current (the chip has no NO_ADC / SEES_FAULT / strobe): line model
//       A (upstream, pole P) -- section A-B (load ld_ab) -- B (pole P+1, end of line) -- beyond B (load ld_b)
//       I_A = A closed ? ld_ab + (B closed ? ld_b : 0) : 0,   I_B = A closed and B closed ? ld_b : 0
//     (in-phase resistive loads; contacts follow relay_en after 10 ms operate / 5 ms release, ASSUMED);
//     V = 13.4 V RMS on both (line-side sensing, each node fed, as on the bench);
//   - so a fault beyond B is cleared by B: A is BLOCKED at W and returns to ARMED without a trip; a second case
//     holds B's contacts closed (stuck) and A's backup trip at 471 ms must clear the fault;
//   - node IDs from the 8-bit pole_id straps (G2 uses 0x81 / 0x82), eol strap on B, rearm by the rearm_btn_n
//     pin (start-up, debounced 10 ms) and by the UART 'U' command (trials), 'S' status line.
// GROUP (-generic_top GROUP=n): 1 start-up, healthy load, single-sample spikes, 2 ms / 8 ms transients;
//   2 IOC 3.3 ohm between A and B at three phases (8-bit IDs 0x81 / 0x82), Teensy link loss on A;
//   3 SOC 5 ohm between A and B at two block offsets, fault beyond B cleared by B, fault beyond B with B stuck;
//   4 short two-chip case for gate level (about 30 ms simulated; groups 1-3 need the cores' 1 s start delay, days at
//     gate level): poles 0x57 / 0x58 (B turn 0: its BLOCK slot at T0 = 4 ms after its window start), reset, both
//     rearm buttons pressed 12 ms right after the reset (prot_fsm ARMED), contacts HELD CLOSED from t = 0 (the core
//     relays stay open: START_DLY not simulated; the line model needs closed contacts to carry current), then a
//     3.3 ohm fault beyond B from 270 deg: both windows open, B sends its BLOCK, A receives it ('b' line) while its
//     window runs. Ends after A's 'b' line; the decisions at W (B SEL, A BLOCKED) are covered by group 3 at RTL.
// Results: $RES_DIR/chip_tb_G<GROUP>.txt (RTL-SIM). Ends with "PASS chip_tb G<n>" or "FAIL ...".
// GLS (compiled with -d GLS by sim/gls/run_gls.sh): the same test on the chip netlist through the sim/gls wrapper
//   (chips u_chip0 / u_chip1; one SDF with both netlists' cells, paths u_chip<n>/u_n/..., annotated at /chip_tb);
//   result $RES_DIR/chip_tb_G<GROUP>_<TAG>.txt, first line labelled GLS; the preset-register check is skipped.
// -----------------------------------------------------------------------------
// GROUP: -generic_top GROUP=n (RTL), or the define CHIP_TB_GROUP (gate level: xsim does not SDF-annotate below a top
// whose parameter is set by -generic_top; sim/gls/run_gls.sh passes -d CHIP_TB_GROUP=n)
`ifndef CHIP_TB_GROUP
`define CHIP_TB_GROUP 1
`endif
module chip_tb #(parameter int GROUP = `CHIP_TB_GROUP);
  import mc_pkg::*;

  localparam int  N       = 2;
  localparam int  BAUD    = 115_200;                        // status UART as built
  localparam real BIT_NS  = 1.0e9 / BAUD;
  localparam real T_BIT_T = 1000.0;                         // Teensy UART, 1 Mbaud (ns)
  localparam real T_SMP   = 1.0e9 / FS_HZ_DEFAULT;          // 156 250 ns
  localparam real PI      = 3.141592653589793;
  localparam real SQ2     = 1.4142135623730951;
  localparam real GAIN_V  = 57_248.0;                       // = lora_pole_core CAL_GAIN_V / _IA / _IB
  localparam real GAIN_IA = 100_837.0;
  localparam real GAIN_IB = 100_265.0;
  localparam real V_RMS   = 13_400.0;                       // mV
  localparam real I_10R   = 1300.0, I_5R = 2560.0, I_3R3 = 3750.0;   // mA RMS
  localparam real IOC_PK  = 1120.0 * 2.7 * SQ2;             // 4276 mA
  localparam real SPK_MA  = 1.05 * IOC_PK;
  localparam int  SPK_EVERY = 64;
  localparam int unsigned SUM_MID = 16384;
  localparam int unsigned SUM_MAX = 32760;
  localparam logic [7:0] POLE_A = (GROUP == 2) ? 8'h81 : (GROUP == 4) ? 8'h57 : 8'h01;

  logic clk = 1'b0;
  always #25 clk = ~clk;                                    // 20 MHz

  wire [N-1:0]           air_on;
  wire [N-1:0][31:0]     air_key;
  wire [N-1:0][7:0]      air_len;
  wire [N-1:0][8*64-1:0] air_data;

  logic        rst_n = 1'b0;
  logic        urx [N];
  logic        btn_n [N];
  logic        teensy [N];
  wire         utx [N], relay [N], tled [N];
  string       lines [N][$];
  int          errors = 0;
  int          fres = 0;

  // The two chips (A = u_chip0, B = u_chip1) are instantiated outside the generate block below: xsim 2026.1 does not
  // back-annotate SDF on an instance path through a generate scope (it reports success and annotates nothing; checked
  // 5 Dec 2026), and the gate-level run (sim/gls/run_gls.sh) annotates each chip's netlist at /chip_tb/u_chip<n>/u_n.
  wire         nss [N], sck [N], mosi [N], miso [N], nreset [N], dio0 [N];
  // eFuse bank idle, all fuses intact -> the straps are used, as before the bank. RTL: not modelled, q = 0;
  // GLS: the sim/gls wrapper ties VPP to 0 and the netlist reads the macro model (fuses intact); fuse_q unused
  lora_pole_core u_chip0 (
    .clk(clk), .rst_n(rst_n), .rearm_btn_n(btn_n[0]), .teensy_rx(teensy[0]),
    .relay_en(relay[0]), .trip_led(tled[0]),
    .sx_nss(nss[0]), .sx_sck(sck[0]), .sx_mosi(mosi[0]), .sx_miso(miso[0]), .sx_nreset(nreset[0]), .sx_dio0(dio0[0]),
    .uart_tx(utx[0]), .uart_rx(urx[0]),
    .pole_id(POLE_A), .eol(1'b0), .chan(2'd0),
    .fuse_rd_en(), .fuse_rd_latch(), .fuse_rd_sel(), .fuse_pgm(), .fuse_q(1'b0)
  );
  lora_pole_core u_chip1 (
    .clk(clk), .rst_n(rst_n), .rearm_btn_n(btn_n[1]), .teensy_rx(teensy[1]),
    .relay_en(relay[1]), .trip_led(tled[1]),
    .sx_nss(nss[1]), .sx_sck(sck[1]), .sx_mosi(mosi[1]), .sx_miso(miso[1]), .sx_nreset(nreset[1]), .sx_dio0(dio0[1]),
    .uart_tx(utx[1]), .uart_rx(urx[1]),
    .pole_id(POLE_A + 8'd1), .eol(1'b1), .chan(2'd0),
    .fuse_rd_en(), .fuse_rd_latch(), .fuse_rd_sel(), .fuse_pgm(), .fuse_q(1'b0)
  );

  for (genvar i = 0; i < N; i++) begin : g_b
    sx127x_model #(.IDX(i), .N(N)) u_rad (
      .nss(nss[i]), .sck(sck[i]), .mosi(mosi[i]), .miso(miso[i]), .nreset(nreset[i]), .dio0(dio0[i]),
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
        if (c == 8'h0A) begin
          if ($test$plusargs("DUMP_LINES")) $display("%0.3f ms chip %0d: %s", $realtime / 1.0e6, i, cur);
          lines[i].push_back(cur); cur = "";
        end
        else if (c != 8'h0D) cur = {cur, string'(c)};
      end
    end
  end

  // ---- probes ----
  realtime ws_t [N][$], dec_t [N][$], cmd_fall_t [N][$], rel_fall_t [N][$], rel_rise_t [N][$];
  int      n_ioc_req = 0, n_oc_req = 0, n_soc_req = 0;
  always @(posedge u_chip0.ioc_start)       ws_t[0].push_back($realtime);
  always @(posedge u_chip1.ioc_start)       ws_t[1].push_back($realtime);
  always @(posedge u_chip0.ev_decide)       dec_t[0].push_back($realtime);
  always @(posedge u_chip1.ev_decide)       dec_t[1].push_back($realtime);
  always @(negedge u_chip0.relay_close)     cmd_fall_t[0].push_back($realtime);
  always @(negedge u_chip1.relay_close)     cmd_fall_t[1].push_back($realtime);
  always @(negedge relay[0])                      rel_fall_t[0].push_back($realtime);
  always @(negedge relay[1])                      rel_fall_t[1].push_back($realtime);
  always @(posedge relay[0])                      rel_rise_t[0].push_back($realtime);
  always @(posedge relay[1])                      rel_rise_t[1].push_back($realtime);
  always @(posedge u_chip0.ioc_req)         n_ioc_req++;
  always @(posedge u_chip0.oc_req)          n_oc_req++;
  always @(posedge u_chip0.u_mc.req[FB_SOC]) n_soc_req++;
  realtime tx_t [N][$];                                     // radio model enters TX (group 4)
  always @(posedge air_on[0])                     tx_t[0].push_back($realtime);
  always @(posedge air_on[1])                     tx_t[1].push_back($realtime);

  // ---- relay contacts (the CTs sit after each relay); stuck[i] holds a contact closed ----
  bit          contact [N] = '{1'b0, 1'b0};
  bit          stuck [N] = '{1'b0, 1'b0};
  int unsigned rgen [N] = '{0, 0};
  task automatic contact_after(input int i, input int unsigned g, input bit want);
    #(want ? 10.0e6 : 5.0e6);
    if (g == rgen[i] && !(stuck[i] && !want)) contact[i] = want;
  endtask
  always @(relay[0]) begin rgen[0]++; fork contact_after(0, rgen[0], relay[0] === 1'b1); join_none end
  always @(relay[1]) begin rgen[1]++; fork contact_after(1, rgen[1], relay[1] === 1'b1); join_none end

  // ---- line loads and the Teensy frames of both chips ----
  bit      frames_on [N] = '{1'b0, 1'b0};
  int      n_frames = 0;                                    // A's frame index (both streams share the phase)
  real     ld_ab = 0.0, ld_b = 0.0;                         // RMS loads: section A-B and beyond B
  int      k_chg = -1;                                      // A frame index of a scheduled change (inception)
  real     chg_ab = 0.0, chg_b = 0.0;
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
    return 16'(s << 1);
  endfunction

  function automatic real i_rms(int i);
    if (i == 0) return contact[0] ? ld_ab + (contact[1] ? ld_b : 0.0) : 0.0;
    return (contact[0] && contact[1]) ? ld_b : 0.0;
  endfunction

  for (genvar i = 0; i < N; i++) begin : g_t
    task automatic t_byte(input logic [7:0] b);
      teensy[i] = 1'b0; #(T_BIT_T);
      for (int k = 0; k < 8; k++) begin teensy[i] = b[k]; #(T_BIT_T); end
      teensy[i] = 1'b1; #(T_BIT_T);
    endtask
    initial begin : gen
      realtime    t_next;
      logic [7:0] f [9];
      logic [7:0] c;
      real        ph, v, ia;
      int         nf;
      teensy[i] = 1'b1;
      nf = 0;
      wait (frames_on[i]);
      t_next = $realtime;
      forever begin
        if (!frames_on[i]) begin wait (frames_on[i]); t_next = $realtime; end
        if (i == 0 && n_frames == k_chg) begin ld_ab = chg_ab; ld_b = chg_b; t_chg = $realtime; k_chg = -1; end
        ph = real'(nf % 128) / 128.0;
        v  = V_RMS * SQ2 * $sin(2.0 * PI * ph);
        ia = i_rms(i) * SQ2 * $sin(2.0 * PI * ph);
        if (i == 0 && spk_on && contact[0] && (nf % SPK_EVERY) == 17) begin
          ia = ((spk_n % 2) == 0) ? SPK_MA : -SPK_MA;
          spk_n++;
        end
        f[0] = 8'hA5; f[1] = 8'(nf);
        {f[2], f[3]} = word_ma(v, GAIN_V);
        {f[4], f[5]} = word_ma(ia, GAIN_IA);
        {f[6], f[7]} = word_ma(ia, GAIN_IB);
        c = CRC8_INIT;
        for (int k = 0; k < 8; k++) c = crc8(c, f[k]);
        f[8] = c;
        foreach (f[k]) t_byte(f[k]);
        nf++;                                               // each stream has its own sequence counter
        if (i == 0) begin t_last_frame = $realtime; n_frames = nf; end
        t_next += T_SMP;
        #(t_next - $realtime);
      end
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

  function automatic real ms(realtime a, realtime b);
    return (b - a) / 1.0e6;
  endfunction

  task automatic incept_at_phase(int idx, real ab, real b);
    int k;
    k = n_frames + 2;
    while ((k % 128) != idx) k++;
    chg_ab = ab; chg_b = b; k_chg = k;
    wait (k_chg == -1);
  endtask

  task automatic incept_in_block(int ofs, real ab, real b);
    int k0;
    @(posedge u_chip0.u_mc.blk_valid);
    k0 = n_frames;
    chg_ab = ab; chg_b = b; k_chg = k0 + 128 + ofs;
    wait (k_chg == -1);
  endtask

  task automatic rearm(int i);
    send_cmd(i, "U");
  endtask

  task automatic press_btn(int i);
    btn_n[i] = 1'b0; #(20.0e6); btn_n[i] = 1'b1;           // > 10 ms debounce
  endtask

  // ---- fault between A and B: A trips at W, LOCKOUT, B locked; then rearm B, A ----
  task automatic trial_between(string label, real lo_ms, real hi_ms, bit soc_only);
    int      f [8], nA, nB, ioc0;
    realtime ti, tws, tdec, tcmd, trel;
    nA = lines[0].size(); nB = lines[1].size(); ioc0 = n_ioc_req;
    ti = t_chg;
    #(300.0e6);
    ld_ab = 0.0;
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
      if (u_chip1.pstate != 3'd6) fail($sformatf("%s: B state %0d, expected LOCKED (6)", label, u_chip1.pstate));
      if (relay[0] !== 1'b0 || relay[1] !== 1'b0) fail($sformatf("%s: relays A %0b B %0b, expected 0 0", label, relay[0], relay[1]));
      if (tled[0] !== 1'b1 || tled[1] !== 1'b1) fail($sformatf("%s: trip LEDs A %0b B %0b, expected 1 1", label, tled[0], tled[1]));
      if (n_after(ws_t[1], ti) != 0) fail($sformatf("%s: B started a window (no fault current at B)", label));
      rep($sformatf("| %s | %0.3f | %0.3f | %0.3f | %0.3f | %0.3f | %0.3f | %0.3f (%0d att, status %0d) | A OPEN, B LOCKED |",
                    label, ms(ti, tws), ms(tws, tdec), f[1] / 1000.0, ms(ti, tdec), ms(ti, tcmd), ms(ti, trel),
                    fa[1] / 1000.0, fa[3], fa[2]));
    end
    // rearm B, then A. A's core trip_fsm stayed CLOSED: A recloses at once. B's core was locked by the received
    // LOCKOUT (remote_lko): it restarts and closes after START_DLY (about 1 s), as the core is in B's relay path.
    begin
      realtime tr;
      rearm(1); rearm(0);
      tr = $realtime;
      while ((relay[0] !== 1'b1 || relay[1] !== 1'b1) && ms(tr, $realtime) < 1500.0) #(1.0e6);
      if (relay[0] !== 1'b1 || relay[1] !== 1'b1) fail($sformatf("%s: relays 1.5 s after rearm A %0b B %0b", label, relay[0], relay[1]));
      else rep($sformatf("  rearm: A relay closed %0.3f ms, B relay %0.3f ms after the 'U' commands (B core START_DLY after the remote LOCKOUT)",
                         ms(tr, first_after(rel_rise_t[0], tr - 5.0e6)), ms(tr, first_after(rel_rise_t[1], tr - 5.0e6))));
    end
    #(40.0e6);
  endtask

  // ---- start-up: reset pin, straps, frames, status lines, first rearm by the rearm_btn_n pins ----
  task automatic startup();
    int      f [8];
    realtime tu;
    for (int i = 0; i < N; i++) begin urx[i] = 1'b1; btn_n[i] = 1'b1; end
    #(1.0e3);
    rst_n = 1'b1;                                           // asynchronous assert at t = 0, released here
    #(1.0e6);
    frames_on[0] = 1'b1; frames_on[1] = 1'b1;
    #(29.0e6);
    for (int i = 0; i < N; i++)
      // f[1] (profile) is not checked: at radio_ok the node is in its normal LoRa SF7 profile (0); FSK is the window's
      if (!find_k(i, "V", 0, 0, f) || f[0] != 1 || f[2] != int'(POLE_A) + i || f[4] != 36000 ||
          f[3] != (i == 1 ? 8'h20 : 8'h00))
        fail($sformatf("chip %0d status line (radio_ok, 8-bit pole %0d, cfg EOL, W 36 ms)", i, int'(POLE_A) + i));
      else rep($sformatf("- chip %0d status line: radio_ok %0d, profile %0d (0 = LoRa SF7 at start-up), pole 0x%02h (strap), cfg 0x%02h, W %0d us: PASS",
                         i, f[0], f[1], f[2], f[3], f[4]));
`ifndef GLS
    if (u_chip0.u_mc.u_reg.gain != {24'd100_265, 24'd100_837, 24'd57_248} ||
        u_chip0.u_mc.u_reg.i_nom != 20'd1120 || u_chip0.u_mc.u_reg.ioc_k != 16'd11_059)
      fail("metering core reset calibration / preset");
`else
    rep("- reset calibration / preset registers: not read in GLS (constant after synthesis, no flip-flops to probe); their effect is checked by every trip time below");
`endif
    #(220.0e6);
    if (u_chip0.u_mc.link_ok !== 1'b1 || u_chip1.u_mc.link_ok !== 1'b1)
      fail($sformatf("Teensy link not up at 250 ms: A %0b B %0b", u_chip0.u_mc.link_ok, u_chip1.u_mc.link_ok));
    if (u_chip0.u_mc.state != ST_LOCKOUT || u_chip0.mc_relay_en !== 1'b0 ||
        u_chip1.u_mc.state != ST_LOCKOUT || u_chip1.mc_relay_en !== 1'b0)
      fail($sformatf("cores after power-on: states %0d %0d (expected LOCKOUT)", u_chip0.u_mc.state,
                     u_chip1.u_mc.state));
    if (relay[0] !== 1'b0 || relay[1] !== 1'b0) fail("relays not open after power-on (boot-open)");
    tu = $realtime;
    fork press_btn(1); press_btn(0); join
    while ((relay[0] !== 1'b1 || relay[1] !== 1'b1) && ms(tu, $realtime) < 1500.0) #(1.0e6);
    if (relay[0] !== 1'b1 || relay[1] !== 1'b1) fail("relays not closed 1.5 s after the first rearm (button)");
    else rep($sformatf("- first rearm (rearm_btn_n pin, 20 ms press, both chips): relay A closed after %0.3f ms, B after %0.3f ms (core START_DLY = 50 healthy blocks + 10 ms debounce); core states %0d %0d (CLOSED = %0d)",
                       ms(tu, first_after(rel_rise_t[0], tu)), ms(tu, first_after(rel_rise_t[1], tu)),
                       u_chip0.u_mc.state, u_chip1.u_mc.state, ST_CLOSED));
    #(20.0e6);
  endtask

  // ---- group 4: short start-up (no START_DLY) and fault beyond B up to A's BLOCK reception ----
  task automatic short_beyond_b();
    int      f [8], fa [8], fb [8], fbb [8], fab [8], nA, nB;
    realtime ts, t0, tws0, tws1, ttx1;
    contact = '{1'b1, 1'b1}; stuck = '{1'b1, 1'b1};       // contacts held closed (see the header, group 4)
    for (int i = 0; i < N; i++) begin urx[i] = 1'b1; btn_n[i] = 1'b1; end
    #(1.0e3);
    rst_n = 1'b1;
    #(49.0e3);
    frames_on[0] = 1'b1; frames_on[1] = 1'b1;               // Teensy frames from 0.05 ms
    #(50.0e3);
    btn_n[0] = 1'b0; btn_n[1] = 1'b0;                       // rearm buttons 12 ms from 0.1 ms (> 10 ms debounce)
    #(12.0e6);
    btn_n[0] = 1'b1; btn_n[1] = 1'b1;
    ts = $realtime;
    while ((count_tag(0, "S", 0) == 0 || count_tag(1, "S", 0) == 0) && ms(ts, $realtime) < 3.0) #(50.0e3);
    for (int i = 0; i < N; i++) begin
      if (!find_k(i, "V", 0, 0, f) || f[0] != 1 || f[2] != int'(POLE_A) + i || f[4] != 36000 ||
          f[3] != (i == 1 ? 8'h20 : 8'h00))
        fail($sformatf("chip %0d status line (radio_ok, 8-bit pole %0d, cfg EOL, W 36 ms)", i, int'(POLE_A) + i));
      else rep($sformatf("- chip %0d status line: radio_ok %0d, profile %0d, pole 0x%02h (strap; eFuse bank idle), cfg 0x%02h, W %0d us: PASS",
                         i, f[0], f[1], f[2], f[3], f[4]));
      if (!find_k(i, "S", 0, 0, f) || f[1] != 1) fail($sformatf("chip %0d: no 'S' line with state ARMED (1) after the rearm button", i));
      else rep($sformatf("- chip %0d: rearm_btn_n pressed 12 ms from 0.1 ms -> 'S' line, prot_fsm ARMED at chip time %0d us: PASS", i, f[0]));
    end
    if (u_chip0.u_mc.link_ok !== 1'b1 || u_chip1.u_mc.link_ok !== 1'b1)
      fail($sformatf("Teensy link not up: A %0b B %0b", u_chip0.u_mc.link_ok, u_chip1.u_mc.link_ok));
    if (relay[0] !== 1'b0 || relay[1] !== 1'b0) fail("relays not open (boot-open; START_DLY not simulated)");
    // fault beyond B: 3.3 ohm through A and B
    nA = lines[0].size(); nB = lines[1].size();
    incept_at_phase(96, 0.0, I_3R3);
    t0 = t_chg;
    while (count_tag(0, "b", nA) == 0 && ms(t0, $realtime) < 20.0) #(50.0e3);
    #(50.0e3);
    tws0 = first_after(ws_t[0], t0); tws1 = first_after(ws_t[1], t0); ttx1 = first_after(tx_t[1], t0);
    if (tws0 < 0 || tws1 < 0 || ttx1 < 0) begin
      fail($sformatf("beyond B: window A %0t B %0t, B radio TX %0t", tws0, tws1, ttx1));
      return;
    end
    if (ms(t0, tws0) < 0.2 || ms(t0, tws0) > 6.8 || ms(t0, tws1) < 0.2 || ms(t0, tws1) > 6.8)
      fail($sformatf("beyond B: inception -> window start A %0.3f B %0.3f ms outside 0.2-6.8 ms", ms(t0, tws0), ms(t0, tws1)));
    if (!find_k(0, "F", nA, 0, fa) || !find_k(1, "F", nB, 0, fb)) fail("beyond B: 'F' line missing on A or B");
    else if (!find_k(1, "B", nB, 0, fbb)) fail("beyond B: no 'B' line (BLOCK sent) on B");
    else if (!find_k(0, "b", nA, 0, fab)) fail("beyond B: no 'b' line (BLOCK received) on A within 20 ms");
    else if (u_chip0.pstate != 3'd2 || u_chip1.pstate != 3'd2 || relay[0] !== 1'b0 || relay[1] !== 1'b0 ||
             count_tag(0, "D", nA) + count_tag(1, "D", nB) + count_tag(0, "L", nA) + count_tag(1, "l", nB) != 0)
      fail($sformatf("beyond B: states A %0d B %0d (expected FAULT_WIN 2 2), relays %0b %0b, D/L lines %0d",
                     u_chip0.pstate, u_chip1.pstate, relay[0], relay[1],
                     count_tag(0, "D", nA) + count_tag(1, "D", nB) + count_tag(0, "L", nA) + count_tag(1, "l", nB)));
    else begin
      rep($sformatf("- fault beyond B, 3.3 ohm (3.75 A RMS through A and B) from 270 deg at %0.3f ms: window start A %0.3f ms / B %0.3f ms after inception ('F' A %0d us, B %0d us chip time): PASS",
                    t0 / 1.0e6, ms(t0, tws0), ms(t0, tws1), fa[0], fb[0]));
      rep($sformatf("- B's BLOCK (turn 0, T0 = 4 ms): radio model in TX %0.3f ms after B's window start; 'B' line at %0d us chip time (%0d us after B's 'F'): PASS",
                    ms(tws1, ttx1), fbb[0], fbb[0] - fb[0]));
      rep($sformatf("- A received B's BLOCK during its window: 'b' line at %0d us chip time, %0d us after B's 'B' (same clock and reset); A and B still in FAULT_WIN (2), relays open, no decision yet: PASS",
                    fab[0], fab[0] - fbb[0]));
    end
  endtask

  // PROGRESS_MS=<n> (gate-level runs): one log line every n ms of simulated time, to measure the simulation speed
  initial begin : progress
    int pms;
    if ($value$plusargs("PROGRESS_MS=%d", pms) && pms > 0)
      forever begin
        #(pms * 1.0e6);
        $display("chip_tb progress: %0.1f ms simulated", $realtime / 1.0e6);
      end
  end

  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 10.0;
    #(wd_s * 1.0e9);
    $fatal(1, "chip_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    string res_dir, tag, lvl, dut;
    int    f [8], nA, nB, ioc0, oc0, soc0, nws0, nws1;
    realtime t0;
    if (!$value$plusargs("RES_DIR=%s", res_dir)) res_dir = ".";
`ifdef GLS
    // gate-level run (sim/gls/run_gls.sh): lora_pole_core = sim/gls wrapper around the chip netlist, TAG = SDF corner
    if (!$value$plusargs("TAG=%s", tag)) tag = "gls";
    fres = $fopen($sformatf("%s/chip_tb_G%0d_%s.txt", res_dir, GROUP, tag), "w");
    lvl = $sformatf("GLS, %s", tag);
    dut = "chip netlist lora_pole_chip (pads + core; sim/gls wrapper with the RTL core ports)";
`else
    fres = $fopen($sformatf("%s/chip_tb_G%0d.txt", res_dir, GROUP), "w");
    lvl = "RTL-SIM";
    dut = "lora_pole_core";
`endif
    rep($sformatf("# chip_tb G%0d (%s): %s x2 at 20 MHz (SPI_DIV 2, status UART 115200), both chips with Teensy frames (V 13.4 V RMS; 10 ohm 1.30 A, 5 ohm 2.56 A, 3.3 ohm 3.75 A RMS); line A (pole 0x%02h) - B (pole 0x%02h, EOL); W = 36 ms (FSK); contacts 10 ms operate / 5 ms release (ASSUMED)",
                  GROUP, lvl, dut, POLE_A, POLE_A + 8'd1));
    rep("# inception = first Teensy sample with the new current; window start = ioc_start; decision = ev_decide; command = relay_close falls; relay = relay_en falls (contacts open 5 ms later)");
    if (GROUP == 4) short_beyond_b();
    else startup();

    if (GROUP == 1) begin
      ld_b = I_10R;                                         // healthy 10 ohm load beyond B: through A and B
      nA = lines[0].size(); nB = lines[1].size(); ioc0 = n_ioc_req; oc0 = n_oc_req;
      t0 = $realtime;
      #(300.0e6);
      if (n_after(ws_t[0], t0) != 0 || n_after(ws_t[1], t0) != 0 || n_ioc_req != ioc0 || n_oc_req != oc0 ||
          count_tag(0, "F", nA) != 0 || count_tag(0, "D", nA) != 0 || count_tag(1, "D", nB) != 0 ||
          relay[0] !== 1'b1 || relay[1] !== 1'b1)
        fail("healthy 10 ohm load: window, request or relay change");
      else rep("- healthy 10 ohm load beyond B (1.30 A RMS through A and B), 300 ms: 0 IOC/SOC requests, 0 windows, relays stay closed: PASS");
      // 'S' command: status line on demand
      nA = lines[0].size();
      send_cmd(0, "S");
      #(10.0e6);
      if (count_tag(0, "V", nA) != 1) fail("'S' command: no status line");
      else rep("- 'S' command: one status line: PASS");
      nA = lines[0].size(); ioc0 = n_ioc_req; oc0 = n_oc_req;
      t0 = $realtime; spk_n = 0; spk_on = 1'b1;
      #(400.0e6);
      spk_on = 1'b0;
      #(40.0e6);
      if (n_after(ws_t[0], t0) != 0 || n_after(ws_t[1], t0) != 0 || n_ioc_req != ioc0 || n_oc_req != oc0 ||
          count_tag(0, "D", nA) != 0 || relay[0] !== 1'b1 || relay[1] !== 1'b1)
        fail($sformatf("noise: %0d spikes gave IOC %0d / SOC %0d requests, %0d windows", spk_n, n_ioc_req - ioc0,
                       n_oc_req - oc0, n_after(ws_t[0], t0)));
      else rep($sformatf("- noise: %0d single-sample spikes of +/-%0.0f mA (1.05 x IOC threshold) on A, 400 ms: 0 IOC/SOC requests, 0 windows: PASS",
                         spk_n, SPK_MA));
      ld_b = 0.0;
      #(40.0e6);
      nA = lines[0].size(); nB = lines[1].size(); soc0 = n_soc_req;
      incept_at_phase(32, I_3R3, 0.0);
      t0 = t_chg;
      #(2.0e6);
      ld_ab = 0.0;
      #(200.0e6);
      begin
        realtime tws, tdec;
        tws = first_after(ws_t[0], t0); tdec = first_after(dec_t[0], t0);
        if (tws < 0 || tdec < 0) fail("transient 2 ms: no window / no decision on A");
        else if (n_soc_req != soc0 || n_after(cmd_fall_t[0], t0) != 0 || relay[0] !== 1'b1 || relay[1] !== 1'b1 ||
                 count_tag(0, "L", nA) != 0 || count_tag(1, "l", nB) != 0 || u_chip0.pstate != 3'd1)
          fail($sformatf("transient 2 ms: SOC requests %0d, relay command %0d, relays %0b %0b, state %0d",
                         n_soc_req - soc0, n_after(cmd_fall_t[0], t0), relay[0], relay[1], u_chip0.pstate));
        else rep($sformatf("- transient 3.3 ohm (A-B) for 2 ms from 90 deg: window %0.3f ms after inception (IOC), no SOC request, decision %0.3f ms later: fault gone -> ARMED, no trip: PASS",
                           ms(t0, tws), ms(tws, tdec)));
      end
      rep("| case | inception -> window start (ms) | window start -> decision (ms, sim) | D line dec_us (ms) | inception -> decision (ms) | inception -> relay command (ms) | inception -> relay_en low (ms) | relay command -> ACK (ms, A line) | end state |");
      rep("|---|---|---|---|---|---|---|---|---|");
      soc0 = n_soc_req;
      incept_in_block(2, I_3R3, 0.0);
      #(8.0e6);
      ld_ab = 0.0;
      trial_between("transient 3.3 ohm for 8 ms inside one 20 ms block (trips via SOC, as designed)", 0.0, 8.0, 1'b0);
      if (n_soc_req == soc0) fail("transient 8 ms: no SOC request");
      else rep("- transient 8 ms inside one block: SOC request kept the level up to W, A tripped at W (designed): PASS");
    end

    if (GROUP == 2) begin
      rep("| case | inception -> window start (ms) | window start -> decision (ms, sim) | D line dec_us (ms) | inception -> decision (ms) | inception -> relay command (ms) | inception -> relay_en low (ms) | relay command -> ACK (ms, A line) | end state |");
      rep("|---|---|---|---|---|---|---|---|---|");
      ld_ab = 0.0; ld_b = 0.0; #(20.0e6);
      incept_at_phase(32, I_3R3, 0.0); trial_between("IOC 3.3 ohm A-B, 90 deg, poles 0x81/0x82", 0.2, 6.8, 1'b0);
      incept_at_phase(0, I_3R3, 0.0);  trial_between("IOC 3.3 ohm A-B, 0 deg, poles 0x81/0x82", 0.2, 6.8, 1'b0);
      incept_at_phase(46, I_3R3, 0.0); trial_between("IOC 3.3 ohm A-B, 129 deg, poles 0x81/0x82", 0.2, 6.8, 1'b0);
      // link loss on A (its frames stop) with a healthy load beyond B
      ld_b = I_10R;
      #(40.0e6);
      nA = lines[0].size(); nB = lines[1].size(); nws0 = ws_t[0].size(); nws1 = ws_t[1].size();
      frames_on[0] = 1'b0;
      #(T_SMP);
      t0 = $realtime;
      #(100.0e6);
      begin
        realtime trel;
        trel = first_after(rel_fall_t[0], t0 - 1.0e6);
        if (trel < 0 || relay[0] !== 1'b0) fail("link loss: A's relay did not open");
        else if (u_chip0.u_mc.state != ST_TRIP_AR || u_chip0.relay_close !== 1'b1 ||
                 u_chip0.pstate != 3'd1 || ws_t[0].size() != nws0 || ws_t[1].size() != nws1 ||
                 count_tag(0, "B", nA) + count_tag(0, "L", nA) + count_tag(0, "D", nA) + count_tag(0, "S", nA) != 0 ||
                 count_tag(1, "b", nB) + count_tag(1, "l", nB) + count_tag(1, "D", nB) + count_tag(1, "S", nB) != 0)
          fail($sformatf("link loss: core state %0d, relay_close %0b, pstate %0d, lines A %0d B %0d",
                         u_chip0.u_mc.state, u_chip0.relay_close, u_chip0.pstate,
                         lines[0].size() - nA, lines[1].size() - nB));
        else rep($sformatf("- link loss on A (frames stop, healthy load beyond B): A's relay opened %0.3f ms after the last frame (core LINK -> TRIP_AR); prot_fsm ARMED, no window, no radio message on either chip: PASS",
                           ms(t_last_frame, trel)));
      end
      frames_on[0] = 1'b1;
      #(30.0e6);
      if (u_chip0.u_mc.link_ok !== 1'b1) fail("link loss: link not back after the frames returned");
    end

    if (GROUP == 3) begin
      rep("| case | inception -> window start (ms) | window start -> decision (ms, sim) | D line dec_us (ms) | inception -> decision (ms) | inception -> relay command (ms) | inception -> relay_en low (ms) | relay command -> ACK (ms, A line) | end state |");
      rep("|---|---|---|---|---|---|---|---|---|");
      ld_ab = 0.0; ld_b = 0.0; #(20.0e6);
      incept_in_block(13, I_5R, 0.0); trial_between("SOC 5 ohm A-B, 13 samples (2.0 ms) into a block", 8.0, 29.0, 1'b1);
      incept_in_block(90, I_5R, 0.0); trial_between("SOC 5 ohm A-B, 90 samples (14.1 ms) into a block", 8.0, 29.0, 1'b1);
      // fault beyond B, 3.3 ohm: both chips see it; B trips at W and clears it; A blocked, back to ARMED, no trip
      for (int s = 0; s < 2; s++) begin
        int fb [8], fa1 [8];
        realtime twa, twb, tdb, tda1;
        string lab;
        lab = (s == 0) ? "beyond B, B clears" : "beyond B, B contacts stuck";
        stuck[1] = (s == 1);
        #(20.0e6);
        nA = lines[0].size(); nB = lines[1].size();
        incept_at_phase(32, 0.0, I_3R3);
        t0 = t_chg;
        #(700.0e6);
        ld_b = 0.0;
        twa = first_after(ws_t[0], t0); twb = first_after(ws_t[1], t0);
        tdb = first_after(dec_t[1], t0); tda1 = first_after(dec_t[0], t0);
        if (twa < 0 || twb < 0 || tdb < 0 || tda1 < 0) fail($sformatf("%s: missing window / decision", lab));
        else if (!find_k(1, "D", nB, 0, fb) || fb[2] != 0 || fb[1] != 36000) fail($sformatf("%s: B decision (SEL at 36 ms)", lab));
        else if (!find_k(0, "D", nA, 0, fa1) || fa1[3] != 1) fail($sformatf("%s: A not blocked at W (BLOCK seen)", lab));
        else if (s == 0) begin
          if (n_after(cmd_fall_t[0], t0) != 0 || relay[0] !== 1'b1 || relay[1] !== 1'b0 || u_chip0.pstate != 3'd1 ||
              count_tag(0, "D", nA) != 1 || count_tag(0, "L", nA) + count_tag(1, "L", nB) != 0)
            fail($sformatf("%s: A command %0d, relays A %0b B %0b, A state %0d, A decisions %0d", lab,
                           n_after(cmd_fall_t[0], t0), relay[0], relay[1], u_chip0.pstate, count_tag(0, "D", nA)));
          else rep($sformatf("- %s (3.3 ohm beyond B, line model: B's opening interrupts the fault current): windows A %0.3f ms / B %0.3f ms after inception; B SEL at W (D %0.3f ms), B relay open; A BLOCKED at W, then fault gone -> ARMED, A relay never commanded open, no LOCKOUT: selective: PASS",
                             lab, ms(t0, twa), ms(t0, twb), fb[1] / 1000.0));
        end else begin
          int fa2 [8];
          realtime tcmd;
          tcmd = first_after(cmd_fall_t[0], t0);
          if (!find_k(0, "D", nA, 1, fa2) || fa2[2] != 1 || fa2[1] < 471000 || fa2[1] > 471002 || tcmd < 0)
            fail($sformatf("%s: A backup (cause BACKUP at 471 ms)", lab));
          else if (relay[0] !== 1'b0 || count_tag(0, "L", nA) != 0)
            fail($sformatf("%s: A relay %0b, A LOCKOUTs %0d", lab, relay[0], count_tag(0, "L", nA)));
          else rep($sformatf("- %s (B's relay commanded open but its contacts stay closed): B SEL at W; A BLOCKED at W, backup %0.3f ms after its window start (D %0.3f ms, cause BACKUP), relay open, no LOCKOUT from a backup trip: PASS",
                             lab, ms(twa, tcmd), fa2[1] / 1000.0));
        end
        stuck[1] = 1'b0;
        #(20.0e6);
        rearm(1); rearm(0);
        #(60.0e6);
        if (relay[0] !== 1'b1 || relay[1] !== 1'b1) fail($sformatf("%s: relays after rearm A %0b B %0b", lab, relay[0], relay[1]));
      end
    end

    if (errors == 0) rep($sformatf("PASS chip_tb G%0d", GROUP));
    else rep($sformatf("FAIL chip_tb G%0d: %0d checks failed", GROUP, errors));
    if (fres != 0) $fclose(fres);
    $finish;
  end
endmodule
