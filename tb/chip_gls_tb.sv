// -----------------------------------------------------------------------------
// chip_gls_tb
// Short gate-level simulation of the GF180 chip top lora_pole_chip (LibreLane final netlist + gf180mcu_fd_sc_mcu7t5v0
// and gf180mcu_fd_io Verilog models, optional SDF back-annotation of one corner) with a behavioural SX127x radio
// (tb/sx127x_model.sv) and healthy Teensy frames. 20 MHz clock into clk_PAD; straps pole_id = 0x5A, eol = 1,
// chan = 2 (pins). About 60 ms of simulated time:
//   1. reset pin low 2 us, released; radio brought up over SPI through the output pads (radio_ok);
//   2. start-up status line on uart_tx_PAD: radio_ok 1, pole 0x5A, cfg 0x22 (EOL, chan 2), W 36000 us;
//   3. 'S' on uart_rx_PAD -> a second status line;
//   4. rearm_btn_n_PAD pressed 15 ms (debounced 10 ms) -> prot_fsm ARMED, "S t 000001 000001" line;
//   5. relay_en_PAD stays low (the metering core needs its 1 s start delay; not simulated here), trip_led_PAD low.
// Result: $RES_DIR/chip_gls_tb<_TAG>.txt; ends with "PASS chip_gls_tb" or "FAIL chip_gls_tb: n checks failed".
// Plusargs: TAG=<name> (file name, and the SDF corner in the GLS header), LEVEL=RTL for a run on the RTL chip top
// (header label RTL-SIM); without LEVEL the header says GLS (netlist run).
// CASE=IOC | SOC: a metering case after the steps above (about 1.45 s simulated): healthy 10 ohm load (1.30 A RMS),
//   rearm button again at 250 ms (as chip_tb: the core needs the link and a healthy voltage), the core closes the relay
//   (START_DLY 50 healthy blocks after the rearm), 40 ms healthy, then a fault on the CT
//   frames: IOC = 3.3 ohm (3.75 A RMS) from 90 deg, SOC = 5 ohm (2.56 A RMS). The chip is at the end of the line (eol 1,
//   no neighbour): pass = one F line, one D line with dec_us 36000, cause SEL (0), BLOCK seen 0, relay_en_PAD low at
//   inception + window + 36 ms (IOC window 0.2-6.8 ms, SOC 8-29 ms after inception, as chip_tb), trip_led_PAD high.
//   Pin-level checks only (UART lines and pads), no internal probes.
// Short cases for gate level (each < 25 ms simulated, < 2 h at about 2.8 wall-min per simulated ms with SDF):
// CASE=BOOT: reset released, healthy Teensy frames (6400 frames/s from 0.05 ms), the radio brought up over SPI: the
//   RegVersion read (address 0x42) decoded at the SPI pads with the model's answer 0x12, the Teensy link up
//   (internal net u_core.u_mc.link_ok), the first status line on uart_tx_PAD (radio_ok 1, pole 0x5A, cfg 0x22,
//   W 36000). Ends after that line.
// CASE=IOCW (pole strap 0x58: turn 0, own BLOCK slot at T0 = 4 ms after the window start; turn 2 of the default
//   strap would send it at 20 ms): rearm_btn_n_PAD pressed 12 ms right after reset (prot_fsm ARMED, 'S' line), then an IOC fault (3.3 ohm,
//   3.75 A RMS) from the next current peak (90 or 270 deg); window start = internal u_core.ioc_start and the 'F' line;
//   BLOCK TX start = internal u_core.ev_blk_tx (prot_fsm issues the BLOCK), the TX-mode write to RegOpMode decoded at
//   the SPI pads, and the radio model in TX. Ends after the F line and the TX start (the trip at W = 36 ms and the
//   long behaviour are covered by the RTL regression and STA).
//   Internal nets are read by name: RTL hierarchy, or the netlist's flat escaped names with -d GLS.
// CASE=FUSE (branch gf180-efuse-vpp5): the eFuse ID bank efuse_bank24 (behavioural model tb/efuse_bank24_model.sv,
//   fuses intact at the start; VPP pad driven as a logic level, 1 = programming supply on): 'E' -> status 0, word 0,
//   flags 0x12 (ready, crc_ok of the zero word; VALID 0 -> straps); VPP on; 'P' 0x53 0xD0 'N' -> aborted (status 3) and the pole byte 0x53 ('S') is NOT taken as a status
//   query; 'P' 0x55 0xD0 'Y' -> programmed and verified (status 1, word with CRC), the pole byte 0x55 ('U') does NOT
//   rearm (no 'S' line); VPP off; reset pin pulsed -> the first status line after the reset shows the fused ID
//   (pole 0x55, cfg 0x21 = EOL, chan 1) instead of the straps (0x5A, 0x22); 'E' -> status 0, flags 0x17. About 25 ms.
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps
module chip_gls_tb;
  localparam real BIT_NS  = 1.0e9 / 115_200;
  localparam real T_BIT_T = 1000.0;
  localparam real T_SMP   = 1.0e9 / 6400;
  localparam real PI      = 3.141592653589793;
  localparam real SQ2     = 1.4142135623730951;

  reg clk = 1'b0;
  always #25 clk = ~clk;                   // 20 MHz
  reg rst_n = 1'b0, btn_n = 1'b1, urx = 1'b1, teensy = 1'b1;
  wire relay_en, trip_led, utx, nss, sck, mosi, miso, nreset, dio0;
  logic [7:0] pole_v = 8'h5A;            // strap; CASE=IOCW: 0x58 (turn = pole mod 4 = 0, BLOCK slot at T0 = 4 ms)
  wire [7:0] pole = pole_v;
  wire eol = 1'b1;
  wire [1:0] chan = 2'd2;
  logic vpp_v = 1'b0;                    // VPP pad (eFuse program supply): 1 = on (CASE=FUSE)
  wire  vpp = vpp_v;

  // asynchronous inputs change only on the falling clock edge (at most 50 ns after the testbench drives them): no
  // edge inside a synchroniser flip-flop's setup/hold window, which a gate-level simulator would turn into X (silicon
  // resolves it in the 2-flip-flop synchroniser). SDF timing checks stay on in the GLS runs.
  logic rst_n_q = 1'b0, btn_q = 1'b1, teensy_q = 1'b1, urx_q = 1'b1, miso_q = 1'b0, dio0_q = 1'b0;
  wire  miso_r, dio0_r;                                     // radio model outputs
  always @(negedge clk) begin
    rst_n_q <= rst_n; btn_q <= btn_n; teensy_q <= teensy; urx_q <= urx; miso_q <= miso_r; dio0_q <= dio0_r;
  end
  assign miso = miso_q;
  assign dio0 = dio0_q;
  wire clk_w = clk, rst_n_w = rst_n_q, btn_n_w = btn_q, teensy_w = teensy_q, urx_w = urx_q;   // inout pad ports: nets
  lora_pole_chip u_chip (
    .clk_PAD(clk_w), .rst_n_PAD(rst_n_w), .rearm_btn_n_PAD(btn_n_w), .teensy_rx_PAD(teensy_w), .uart_rx_PAD(urx_w),
    .uart_tx_PAD(utx), .trip_led_PAD(trip_led), .pole_id_PAD(pole), .eol_PAD(eol), .chan_PAD(chan),
    .relay_en_PAD(relay_en), .sx_nss_PAD(nss), .sx_sck_PAD(sck), .sx_mosi_PAD(mosi), .sx_miso_PAD(miso),
    .sx_nreset_PAD(nreset), .sx_dio0_PAD(dio0), .vpp_PAD(vpp));

  wire [0:0]       air_on;
  wire [0:0][31:0] air_key;
  wire [0:0][7:0]  air_len;
  wire [0:0][8*64-1:0] air_data;
  sx127x_model #(.IDX(0), .N(1)) u_rad (
    .nss(nss), .sck(sck), .mosi(mosi), .miso(miso_r), .nreset(nreset), .dio0(dio0_r),
    .tx_on(air_on[0]), .tx_key(air_key[0]), .tx_len(air_len[0]), .tx_data(air_data[0]),
    .air_on(air_on), .air_key(air_key), .air_len(air_len), .air_data(air_data),
    .brownout(1'b0), .drop_next(1'b0), .force_stdby(1'b0), .freeze_rssi(1'b0), .steady_rssi(1'b0), .drop_from('0),
    .n_lrm_viol(), .n_spi_viol(), .n_rx_ok(), .n_rx_lost());

  string lines [$];
  int    errors = 0, fres = 0;
  real   i_rms_ma = 0.0;                   // CT current (both channels, in phase with V); 0 in the default test
  real   chg_ma = 0.0;
  int    chg_idx = -1;                     // > = 0: switch to chg_ma at the next frame with (n % chg_mod) == chg_idx
  int    chg_mod = 128;                    // 64 with chg_idx 32: the next current peak, 90 or 270 deg
  realtime t_inc = -1.0;                   // inception: first frame with the new current
  int      inc_idx = -1;                   // its sample index in the 128-sample cycle
  initial begin : uart_mon
    string cur;
    byte   c;
    cur = "";
    forever begin
      @(negedge utx);
      #(BIT_NS * 1.5);
      for (int b = 0; b < 8; b++) begin c[b] = utx; #(BIT_NS); end
      if (c == 8'h0A) begin $display("%0.3f ms uart: %s", $realtime / 1.0e6, cur); lines.push_back(cur); cur = ""; end
      else if (c != 8'h0D) cur = {cur, string'(c)};
    end
  end

  // healthy Teensy frames: 13.4 V RMS, no current (CRC-8 and its init from mc_pkg, as the core uses)
  function automatic logic [15:0] word_ma(input real inst_ma, input real gain);
    real x;
    int  s;
    x = inst_ma * 65536.0 / gain / 2.0;
    s = 16384 + $rtoi(x + ((x >= 0.0) ? 0.5 : -0.5));
    if (s < 0) s = 0;
    if (s > 32760) s = 32760;
    return 16'(s << 1);
  endfunction
  task automatic t_byte(input logic [7:0] b);
    teensy = 1'b0; #(T_BIT_T);
    for (int i = 0; i < 8; i++) begin teensy = b[i]; #(T_BIT_T); end
    teensy = 1'b1; #(T_BIT_T);
  endtask
  initial begin : frames
    realtime    t_next;
    logic [7:0] f [9];
    logic [7:0] c;
    int         n;
    n = 0;
    #(50.0e3);
    t_next = $realtime;
    forever begin
      if (chg_idx >= 0 && (n % chg_mod) == chg_idx) begin i_rms_ma = chg_ma; t_inc = $realtime; inc_idx = n % 128; chg_idx = -1; end
      f[0] = 8'hA5; f[1] = 8'(n);
      {f[2], f[3]} = word_ma(13_400.0 * SQ2 * $sin(2.0 * PI * real'(n % 128) / 128.0), 57_248.0);
      {f[4], f[5]} = word_ma(i_rms_ma * SQ2 * $sin(2.0 * PI * real'(n % 128) / 128.0), 100_837.0);
      {f[6], f[7]} = word_ma(i_rms_ma * SQ2 * $sin(2.0 * PI * real'(n % 128) / 128.0), 100_265.0);
      c = mc_pkg::CRC8_INIT;
      for (int i = 0; i < 8; i++) c = mc_pkg::crc8(c, f[i]);
      f[8] = c;
      foreach (f[i]) t_byte(f[i]);
      n++;
      t_next += T_SMP;
      #(t_next - $realtime);
    end
  end

  task automatic send_cmd(byte c);
    urx = 1'b0; #(BIT_NS);
    for (int b = 0; b < 8; b++) begin urx = c[b]; #(BIT_NS); end
    urx = 1'b1; #(BIT_NS * 2);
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
  function automatic int count_tag(byte t);
    int n;
    n = 0;
    foreach (lines[j]) if (lines[j][0] == t) n++;
    return n;
  endfunction

  initial begin : main
    string res_dir, tag, fname, level, tcase;
    int    f [8];
    if (!$value$plusargs("RES_DIR=%s", res_dir)) res_dir = ".";
    if (!$value$plusargs("TAG=%s", tag)) tag = "";
    // LEVEL=RTL: the RTL chip top (rtl/chip + asic/gf180_chip/src) with the PDK pad models; default: the netlist (GLS)
    if (!$value$plusargs("LEVEL=%s", level)) level = "GLS";
    if (!$value$plusargs("CASE=%s", tcase)) tcase = "";
    if (tcase == "IOCW") pole_v = 8'h58;
    if (tag == "") fname = $sformatf("%s/chip_gls_tb.txt", res_dir);
    else           fname = $sformatf("%s/chip_gls_tb_%s.txt", res_dir, tag);
    fres = $fopen(fname, "w");
    if (level == "RTL")
      rep($sformatf("# chip_gls_tb (RTL-SIM): lora_pole_chip RTL chip top with the gf180mcu_fd_io pad models (no netlist, no SDF), 20 MHz, straps pole %s, eol 1, chan 2", (pole_v == 8'h5A) ? "0x5A" : "0x58"));
    else
      rep($sformatf("# chip_gls_tb (GLS%s): lora_pole_chip final netlist, 20 MHz, straps pole %s, eol 1, chan 2",
                    (tag == "") ? "" : $sformatf(", %s", tag), (pole_v == 8'h5A) ? "0x5A" : "0x58"));
    #(2.0e3);
    rst_n = 1'b1;
    if (tcase == "BOOT") boot_case();
    else if (tcase == "IOCW") iocw_case();
    else if (tcase == "FUSE") fuse_case();
    else begin
      #(30.0e6);
      if (count_tag("V") < 1) fail("no status line within 30 ms of reset");
      else begin
        int j;
        for (j = 0; j < lines.size(); j++) if (lines[j][0] == "V") break;
        void'(fields(lines[j], f));
        if (f[0] != 1 || f[2] != 8'h5A || f[3] != 8'h22 || f[4] != 36000)
          fail($sformatf("status line '%s' (expected radio_ok 1, pole 0x5A, cfg 0x22, W 36000)", lines[j]));
        else rep($sformatf("- reset -> radio up over SPI through the pads -> status line '%s': radio_ok 1, pole 0x5A and cfg 0x22 from the strap pads, W 36 ms: PASS", lines[j]));
      end
      send_cmd("S");
      #(8.0e6);
      if (count_tag("V") < 2) fail("'S' on uart_rx_PAD: no second status line");
      else rep("- 'S' on uart_rx_PAD -> second status line: PASS");
      btn_n = 1'b0; #(15.0e6); btn_n = 1'b1;
      #(8.0e6);
      begin
        bit found;
        found = 1'b0;
        foreach (lines[j]) if (lines[j][0] == "S" && fields(lines[j], f) >= 3 && f[1] == 1 && f[2] == 1) found = 1'b1;
        if (!found) fail("rearm_btn_n_PAD: no 'S ... 000001 000001' (ARMED, relay command closed) line");
        else rep("- rearm_btn_n_PAD pressed 15 ms (debounce 10 ms) -> prot_fsm ARMED, relay command closed: PASS");
      end
      if (relay_en !== 1'b0) fail($sformatf("relay_en_PAD = %b, expected 0 (core start delay 1 s not reached)", relay_en));
      else rep("- relay_en_PAD low (metering core still in its 1 s start delay after power-on, by design): PASS");
      if (trip_led !== 1'b0) fail($sformatf("trip_led_PAD = %b, expected 0", trip_led));
      if (tcase == "IOC" || tcase == "SOC") metering_case(tcase);
      else if (tcase != "") fail($sformatf("unknown CASE=%s", tcase));
    end
    rep($sformatf("- %0d UART lines in %0.1f ms", lines.size(), $realtime / 1.0e6));
    if (errors == 0) rep("PASS chip_gls_tb");
    else rep($sformatf("FAIL chip_gls_tb: %0d checks failed", errors));
    $fclose(fres);
    $finish;
  end

  // PROGRESS_MS=<n> (gate-level runs): one log line every n ms of simulated time, to measure the simulation speed
  initial begin : progress
    int pms;
    if ($value$plusargs("PROGRESS_MS=%d", pms) && pms > 0)
      forever begin
        #(pms * 1.0e6);
        $display("chip_gls_tb progress: %0.1f ms simulated", $realtime / 1.0e6);
      end
  end

  initial begin : watchdog
    real wd_ms;
    wd_ms = $test$plusargs("CASE=") ? 2000.0 : 200.0;
    #(wd_ms * 1.0e6);
    $fatal(1, "chip_gls_tb: watchdog %0.0f ms", wd_ms);
  end

  // ---- metering case (CASE=IOC | SOC): sensed fault at the end of the line -> trip at W ----
  function automatic int n_tag(byte t, int from);
    int n;
    n = 0;
    for (int j = from; j < lines.size(); j++) if (lines[j][0] == t) n++;
    return n;
  endfunction
  task automatic metering_case(string c);
    realtime t_cl, t_rel;
    int      n0, f [8], jd, jf;
    real     lo, hi, inc_rel;
    realtime t_btn;
    i_rms_ma = 1300.0;                                       // healthy 10 ohm
    // the core accepts its first rearm only with the Teensy link up and the voltage healthy (chip_tb presses at
    // 250 ms after checking the link); the press in the short test above (about 38 ms) arms prot_fsm only
    if ($realtime < 250.0e6) #(250.0e6 - $realtime);
    t_btn = $realtime;
    btn_n = 1'b0; #(20.0e6); btn_n = 1'b1;
    t_cl = -1.0;
    fork
      begin wait (relay_en === 1'b1); t_cl = $realtime; end
      #(1500.0e6);
    join_any
    disable fork;
    if (t_cl < 0) begin fail("relay_en_PAD not high 1.5 s after the rearm button at 250 ms (core START_DLY)"); return; end
    rep($sformatf("- healthy 10 ohm (1.30 A RMS), rearm_btn_n_PAD pressed 20 ms at %0.3f ms: relay_en_PAD high %0.3f ms after the press (core START_DLY 50 healthy blocks + debounce): PASS",
                  t_btn / 1.0e6, (t_cl - t_btn) / 1.0e6));
    #(40.0e6);
    n0 = lines.size();
    if (c == "IOC") begin chg_ma = 3750.0; chg_idx = 32; lo = 0.2; hi = 6.8; end    // 3.3 ohm from 90 deg
    else            begin chg_ma = 2560.0; chg_idx = 13; lo = 8.0; hi = 29.0; end   // 5 ohm
    wait (t_inc >= 0);
    t_rel = -1.0;
    fork
      begin wait (relay_en === 1'b0); t_rel = $realtime; end
      #(100.0e6);
    join_any
    disable fork;
    #(30.0e6);                                               // the F / D lines are sent after the event
    i_rms_ma = 0.0;
    inc_rel = (t_rel - t_inc) / 1.0e6;
    jd = -1; jf = -1;
    for (int j = n0; j < lines.size(); j++) begin
      if (lines[j][0] == "D" && jd < 0) jd = j;
      if (lines[j][0] == "F" && jf < 0) jf = j;
    end
    if (t_rel < 0) fail($sformatf("%s: relay_en_PAD still high 100 ms after inception", c));
    else if (inc_rel < 36.0 + lo || inc_rel > 36.0 + hi + 0.1)
      fail($sformatf("%s: inception -> relay_en low %0.3f ms (expected %0.1f-%0.1f)", c, inc_rel, 36.0 + lo, 36.0 + hi));
    else if (n_tag("F", n0) != 1 || jd < 0 || jf < 0) fail($sformatf("%s: F lines %0d, D line %0s", c, n_tag("F", n0), (jd < 0) ? "missing" : "present"));
    else begin
      int ff [8];
      void'(fields(lines[jd], f));
      void'(fields(lines[jf], ff));
      if (f[1] != 36000 || f[2] != 0 || f[3] != 0 || (f[0] - ff[0]) != 36000)
        fail($sformatf("%s: D line '%s' (expected dec_us 36000, cause SEL 0, BLOCK seen 0, 36000 us after the F line '%s')", c, lines[jd], lines[jf]));
      else if (trip_led !== 1'b1) fail($sformatf("%s: trip_led_PAD = %b after the trip", c, trip_led));
      else begin
        string desc;
        if (c == "IOC") desc = "3.3 ohm (3.75 A RMS) from 90 deg";
        else            desc = "5 ohm (2.56 A RMS)";
        rep($sformatf("- %s %s: F line '%s', D line '%s' (dec_us 36000, cause SEL, BLOCK seen 0, F -> D 36000 us); inception -> relay_en_PAD low %0.3f ms (window start %0.3f ms after inception); trip_led_PAD high: PASS",
                      c, desc, lines[jf], lines[jd], inc_rel, inc_rel - 36.0));
      end
    end
  endtask

  // ---- short gate-level cases (CASE=BOOT | IOCW) ----
  // internal nets (names kept through synthesis and PnR: checked in the final netlist)
`ifdef GLS
  wire p_link_ok   = u_chip.\u_core.u_mc.link_ok ;
  wire p_ioc_start = u_chip.\u_core.ioc_start ;
  wire p_blk_tx    = u_chip.\u_core.ev_blk_tx ;
`else
  wire p_link_ok   = u_chip.u_core.u_mc.link_ok;
  wire p_ioc_start = u_chip.u_core.ioc_start;
  wire p_blk_tx    = u_chip.u_core.ev_blk_tx;
`endif

  // SPI monitor at the pads (SPI mode 0: both sides sample on the rising SCK edge, MSB first)
  realtime t_regver = -1.0, t_txw = -1.0, t_link = -1.0;
  byte     regver_val = 8'h00;
  int      n_spi = 0;
  initial begin : spi_mon
    byte a, so, si;
    int  nb;
    forever begin
      @(negedge nss);
      nb = 0;
      fork
        forever begin
          for (int b = 7; b >= 0; b--) begin @(posedge sck); so[b] = mosi; si[b] = miso; end
          if (nb == 0) a = so;
          else if (nb == 1) begin
            if (a == 8'h42 && t_regver < 0) begin t_regver = $realtime; regver_val = si; end
            if (a == 8'h81 && so[2:0] == 3'd3 && t_inc >= 0 && t_txw < 0) t_txw = $realtime;   // RegOpMode := TX
          end
          nb++;
        end
        @(posedge nss);
      join_any
      disable fork;
      n_spi++;
    end
  end
  initial begin : link_mon
    @(posedge p_link_ok);
    t_link = $realtime;
  end

  function automatic int first_tag(byte t, int from);
    for (int j = from; j < lines.size(); j++) if (lines[j][0] == t) return j;
    return -1;
  endfunction

  // ---- CASE=FUSE: eFuse ID through the UART and the VPP pad ----
  function automatic logic [7:0] crc_id(input logic [15:0] w);   // efuse_ctrl CRC-8, LOCK (bit 11) masked
    return mc_pkg::crc8(mc_pkg::crc8(mc_pkg::CRC8_INIT, w[7:0]), w[15:8] & 8'hF7);
  endfunction
  task automatic wait_tag(byte t, int from, real tmo_ms, output int j);
    realtime t0;
    t0 = $realtime;
    j = first_tag(t, from);
    while (j < 0 && $realtime - t0 < tmo_ms * 1.0e6) begin #(10.0e3); j = first_tag(t, from); end
  endtask
  task automatic e_check(int n0, int st, logic [23:0] w, int flags, string what);
    int f [8], j;
    wait_tag("E", n0, 6.0, j);
    if (j < 0) begin fail($sformatf("%s: no E line within 6 ms", what)); return; end
    void'(fields(lines[j], f));
    if (f[1] != st || f[2] != int'(w) || f[3] != flags)
      fail($sformatf("%s: '%s' (expected status %0d, word %06h, flags %02h)", what, lines[j], st, w, flags));
    else rep($sformatf("- %s: '%s' (status %0d, word %06h, flags %02h): PASS", what, lines[j], st, w, flags));
  endtask
  task automatic fuse_case();
    int f [8], j, n0;
    logic [23:0] w;
    w = {crc_id(16'hD055), 8'hD0, 8'h55};
    #(200.0e3);
    n0 = lines.size(); send_cmd("E");
    // flags 0x12 = id_ready + crc_ok: the all-zero word has CRC-8 0x00 (init 0x00), but VALID = 0 -> not fused
    e_check(n0, 0, 24'h0, 'h12, "'E' after reset, fuses intact (VALID 0 -> fused ID invalid -> straps)");
    vpp_v = 1'b1;
    n0 = lines.size(); send_cmd("P"); send_cmd(8'h53); send_cmd(8'hD0); send_cmd("N");
    e_check(n0, 3, 24'h0, 'h12, "VPP on, 'P' 0x53 0xD0 'N' -> aborted");
    n0 = lines.size(); send_cmd("P"); send_cmd(8'h55); send_cmd(8'hD0); send_cmd("Y");
    e_check(n0, 1, w, 'h17, "'P' 0x55 0xD0 'Y' -> one pulse per 1-bit, verify read (ready, valid, crc_ok, fused)");
    vpp_v = 1'b0;
    wait_tag("V", 0, 25.0, j);
    #(4.0e6);
    if (j < 0) fail("no start-up status line within 25 ms");
    else if (count_tag("V") != 1 || count_tag("S") != 0)
      fail($sformatf("masking: %0d V lines (expected 1: start-up only), %0d S lines (expected 0)", count_tag("V"), count_tag("S")));
    else rep("- pole bytes 0x53 ('S') and 0x55 ('U') inside 'P' sequences masked: one V line (start-up only), no rearm ('S' line): PASS");
    n0 = lines.size();
    rst_n = 1'b0; #(2.0e3); rst_n = 1'b1;
    wait_tag("V", n0, 25.0, j);
    if (j < 0) fail("no status line within 25 ms of the second reset");
    else begin
      void'(fields(lines[j], f));
      if (f[0] != 1 || f[2] != 8'h55 || f[3] != 8'h21)
        fail($sformatf("after reset: '%s' (expected radio_ok 1, fused pole 0x55, cfg 0x21)", lines[j]));
      else rep($sformatf("- reset pin pulsed -> fuses read again -> status line '%s': fused pole 0x55, cfg 0x21 (EOL, chan 1) replace the straps 0x5A / 0x22: PASS", lines[j]));
    end
    n0 = lines.size(); send_cmd("E");
    e_check(n0, 0, w, 'h17, "'E' after the reset");
  endtask

  task automatic boot_case();
    realtime t0, t_v;
    int      f [8], jv;
    t0 = $realtime;                                          // reset pin released
    while (first_tag("V", 0) < 0 && $realtime - t0 < 25.0e6) #(10.0e3);
    t_v = $realtime;
    jv = first_tag("V", 0);
    if (t_regver < 0) fail("no RegVersion (0x42) read on the SPI pads");
    else if (regver_val != 8'h12) fail($sformatf("RegVersion read returned 0x%02h at the MISO pad (model 0x12)", regver_val));
    else rep($sformatf("- reset released -> SX127x NRESET pulse + wait -> RegVersion (0x42) read through the SPI pads at %0.3f ms, MISO 0x12 (radio model): PASS",
                       (t_regver - t0) / 1.0e6));
    if (t_link < 0 || p_link_ok !== 1'b1) fail($sformatf("Teensy link: link_ok = %b (frames from 0.05 ms)", p_link_ok));
    else rep($sformatf("- Teensy frames on teensy_rx_PAD (6400/s from 0.05 ms) -> link_ok 1 at %0.3f ms (internal net u_core.u_mc.link_ok): PASS",
                       (t_link - t0) / 1.0e6));
    if (jv < 0) fail("no status line within 25 ms of reset");
    else begin
      void'(fields(lines[jv], f));
      if (f[0] != 1 || f[2] != 8'h5A || f[3] != 8'h22 || f[4] != 36000)
        fail($sformatf("status line '%s' (expected radio_ok 1, pole 0x5A, cfg 0x22, W 36000)", lines[jv]));
      else rep($sformatf("- first status line on uart_tx_PAD complete at %0.3f ms: '%s' (radio_ok 1, pole 0x5A and cfg 0x22 from the strap pads, W 36 ms): PASS",
                         (t_v - t0) / 1.0e6, lines[jv]));
    end
    rep($sformatf("- %0d SPI transactions on the pads", n_spi));
  endtask

  task automatic iocw_case();
    realtime t0, t_arm, t_ws, t_blk, t_ton;
    int      f [8], js, jf, n0;
    t0 = $realtime;
    i_rms_ma = 1300.0;                                       // healthy 10 ohm load before the fault
    #(100.0e3);
    btn_n = 1'b0; #(12.0e6); btn_n = 1'b1;
    // ARMED: the 'S' line with relay command 1 and prot_fsm state 1, at the UART pad
    js = -1;
    while (js < 0 && $realtime - t0 < 30.0e6) begin
      foreach (lines[j]) if (js < 0 && lines[j][0] == "S" && fields(lines[j], f) >= 3 && f[1] == 1 && f[2] == 1) js = j;
      if (js < 0) #(10.0e3);
    end
    if (js < 0) begin fail("rearm_btn_n_PAD: no 'S ... 000001 000001' (ARMED) line within 30 ms"); return; end
    t_arm = $realtime;
    rep($sformatf("- rearm_btn_n_PAD pressed 12 ms from 0.1 ms -> 'S' line '%s' (ARMED) received at %0.3f ms: PASS",
                  lines[js], (t_arm - t0) / 1.0e6));
    n0 = lines.size();
    chg_ma = 3750.0; chg_mod = 64; chg_idx = 32;             // 3.3 ohm from the next current peak
    wait (t_inc >= 0);
    t_ws = -1.0; t_blk = -1.0; t_ton = -1.0;
    fork
      begin @(posedge p_ioc_start); t_ws = $realtime; end
      begin @(posedge p_blk_tx);    t_blk = $realtime; end
      begin @(posedge air_on[0]);   t_ton = $realtime; end
    join_none
    jf = -1;
    while ((jf < 0 || t_txw < 0 || t_ton < 0) && $realtime - t_inc < 20.0e6) begin
      jf = first_tag("F", n0);
      #(10.0e3);
    end
    disable fork;
    i_rms_ma = 0.0;
    if (t_ws < 0) fail("IOC: no window start (u_core.ioc_start) within 20 ms of inception");
    else if ((t_ws - t_inc) / 1.0e6 < 0.2 || (t_ws - t_inc) / 1.0e6 > 6.8)
      fail($sformatf("IOC: window start %0.3f ms after inception (expected 0.2-6.8)", (t_ws - t_inc) / 1.0e6));
    else rep($sformatf("- IOC 3.3 ohm (3.75 A RMS) from %0d deg at %0.3f ms: window start (u_core.ioc_start) %0.3f ms after inception: PASS",
                       (inc_idx * 360) / 128, (t_inc - t0) / 1.0e6, (t_ws - t_inc) / 1.0e6));
    if (jf < 0) fail("IOC: no 'F' line on uart_tx_PAD within 20 ms of inception");
    else begin
      void'(fields(lines[jf], f));
      rep($sformatf("- 'F' line on uart_tx_PAD: '%s' (window start at %0d us chip time): PASS", lines[jf], f[0]));
    end
    if (t_blk < 0 || t_txw < 0 || t_ton < 0)
      fail($sformatf("IOC: BLOCK TX not started within 20 ms of inception (ev_blk_tx %0s, TX write %0s, radio TX %0s)",
                     (t_blk < 0) ? "no" : "yes", (t_txw < 0) ? "no" : "yes", (t_ton < 0) ? "no" : "yes"));
    else rep($sformatf("- BLOCK TX (turn 0 slot, T0 = 4 ms): issued (u_core.ev_blk_tx) %0.3f ms, RegOpMode := TX written at the SPI pads %0.3f ms, radio model in TX %0.3f ms after the window start: PASS",
                       (t_blk - t_ws) / 1.0e6, (t_txw - t_ws) / 1.0e6, (t_ton - t_ws) / 1.0e6));
  endtask
endmodule
