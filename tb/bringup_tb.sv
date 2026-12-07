// -----------------------------------------------------------------------------
// bringup_tb
// Two complete basys3_radio_bringup boards (A: SW15 = 0, B: SW15 = 1), each with a
// behavioural SX127x, on one air bus. The TB decodes both UART outputs into lines and
// sends commands, like the PC script will on hardware. UART at 1 Mbaud and 5-frame
// tests to keep the run short. Checks:
//   B1 after init both boards print V (version 12, init 1) and 66 R lines (0x01..0x42);
//      the two read-backs are identical; R 01 = 8D (LoRa RX), R 42 = 12
//   B2 'T' on A (SF7): A prints 5 T lines (no error, IrqFlags TxDone, OpMode 89) and E;
//      B prints 5 X lines, payload OK, seq 0..4, src pole 1
//   B3 '1' on both: P line (profile 1), read-back with R 01 = 0C/0D (FSK RX wait / RX), then 'T' on B:
//      A receives 5 frames OK (FSK); T lines show IrqFlags2 bit 3 and OpMode 0B
//   B4 turnaround (FSK): B in echo mode, d = 1000 us ('e', 'j'); 'T' on A: A prints 5 Y lines (seq 0..4,
//      PacketSent -> echo rx_done between 1 ms + ToA and that + 1 ms), B prints 5 Z lines (d >= 1000 us)
// -----------------------------------------------------------------------------
module bringup_tb;

  localparam int N = 2;
  localparam int BAUD = 1_000_000;
  localparam real BIT_NS = 1.0e9 / BAUD;

  logic clk = 1'b0;
  always #5 clk = ~clk;

  wire [N-1:0]           air_on;
  wire [N-1:0][31:0]     air_key;
  wire [N-1:0][7:0]      air_len;
  wire [N-1:0][8*64-1:0] air_data;

  logic [15:0] sw [N];
  logic        urx [N];         // PC -> FPGA
  wire         utx [N];         // FPGA -> PC
  string       lines [N][$];
  int          errors = 0;

  for (genvar i = 0; i < N; i++) begin : g_b
    wire nss, sck, mosi, miso, nreset, dio0;
    wire [15:0] led;
    wire [6:0] seg;
    wire dp;
    wire [3:0] an;
    basys3_radio_bringup #(.BAUD(BAUD), .N_TEST(5)) u_top (
      .clk(clk), .sw(sw[i]), .btn_c(1'b0), .btn_u(1'b0), .btn_l(1'b0), .btn_r(1'b0), .btn_d(1'b0),
      .led(led), .seg(seg), .dp(dp), .an(an), .uart_rxd(urx[i]), .uart_txd(utx[i]),
      .ra_nss(nss), .ra_sck(sck), .ra_mosi(mosi), .ra_miso(miso), .ra_nreset(nreset), .ra_dio0(dio0));
    sx127x_model #(.IDX(i), .N(N)) u_rad (
      .nss(nss), .sck(sck), .mosi(mosi), .miso(miso), .nreset(nreset), .dio0(dio0),
      .tx_on(air_on[i]), .tx_key(air_key[i]), .tx_len(air_len[i]), .tx_data(air_data[i]),
      .air_on(air_on), .air_key(air_key), .air_len(air_len), .air_data(air_data),
      .brownout(1'b0), .drop_next(1'b0), .force_stdby(1'b0), .freeze_rssi(1'b0), .steady_rssi(1'b0), .drop_from('0), .n_lrm_viol(),
      .n_spi_viol(), .n_rx_ok(), .n_rx_lost());

    // UART line decoder (PC side)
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

  task automatic send_cmd(int i, byte c);
    urx[i] = 1'b0; #(BIT_NS);
    for (int b = 0; b < 8; b++) begin urx[i] = c[b]; #(BIT_NS); end
    urx[i] = 1'b1; #(BIT_NS * 2);
  endtask

  task automatic fail(string m);
    errors++;
    $display("FAIL-CHECK %s (t = %0.1f ms)", m, $realtime / 1.0e6);
  endtask

  // parse "<tag> f0 f1 ..." into fields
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

  // wait until node i has printed at least n lines with tag t (from index from)
  task automatic wait_tag(int i, byte t, int n, int from, realtime tmo);
    realtime t0;
    int c;
    t0 = $realtime;
    forever begin
      c = 0;
      for (int k = from; k < lines[i].size(); k++) if (lines[i][k][0] == t) c++;
      if (c >= n) return;
      if ($realtime - t0 > tmo) begin
        fail($sformatf("node %0d: %0d '%s' lines after %0.0f ms, expected %0d", i, c, string'(t), tmo / 1.0e6, n));
        return;
      end
      #(100_000);
    end
  endtask

  // sim-time watchdog: ends the run with $fatal (counted as a failure by run_xsim.sh); +WATCHDOG_S=<s> overrides
  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 4_000_000_000.0 / 1.0e9;
    #(wd_s * 1.0e9);
    $fatal(1, "bringup_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    int f [8];
    int nA, nB, regs_a [128], regs_b [128], seqs, nx, nt;
    for (int i = 0; i < N; i++) urx[i] = 1'b1;
    sw[0] = 16'h0000;                                          // A, SF7, channel 0
    sw[1] = 16'h8000;                                          // B
    for (int k = 0; k < 128; k++) begin regs_a[k] = -1; regs_b[k] = -1; end

    // B1
    for (int i = 0; i < N; i++) wait_tag(i, "R", 66, 0, 200.0e6);
    #(2_000_000);
    for (int i = 0; i < N; i++) begin
      int nv;
      nv = 0;
      for (int k = 0; k < lines[i].size(); k++) begin
        if (lines[i][k][0] == "V") begin
          nv++;
          void'(fields(lines[i][k], f));
          if (f[0] != 'h12 || f[1] != 1) fail($sformatf("node %0d V line: %s", i, lines[i][k]));
          if (f[3] != i) fail($sformatf("node %0d reports node %0d", i, f[3]));
        end
        if (lines[i][k][0] == "R") begin
          void'(fields(lines[i][k], f));
          if (i == 0) regs_a[f[0]] = f[1]; else regs_b[f[0]] = f[1];
        end
      end
      if (nv == 0) fail($sformatf("node %0d: no V line", i));
    end
    for (int a = 1; a <= 'h42; a++)
      if (regs_a[a] != regs_b[a]) fail($sformatf("read-back differs at %02h: A %02h B %02h", a, regs_a[a], regs_b[a]));
    if (regs_a[1] != 'h8D || regs_a['h42] != 'h12) fail($sformatf("A: R01 %02h R42 %02h", regs_a[1], regs_a['h42]));
    $display("B1 done: both boards V 12, 66 identical register lines");

    // B2: SF7 test A -> B
    nA = lines[0].size(); nB = lines[1].size();
    send_cmd(0, "T");
    wait_tag(0, "E", 1, nA, 1500.0e6);
    #(5_000_000);
    nt = 0;
    for (int k = nA; k < lines[0].size(); k++) if (lines[0][k][0] == "T") begin
      void'(fields(lines[0][k], f));
      nt++;
      if (f[1] != 0 || (f[2] & 8) == 0 || f[3] != 'h89) fail($sformatf("A T line: %s", lines[0][k]));
    end
    nx = 0; seqs = 0;
    for (int k = nB; k < lines[1].size(); k++) if (lines[1][k][0] == "X") begin
      void'(fields(lines[1][k], f));
      if (f[3] != 1 || f[2] != 16 || f[4] != 1) fail($sformatf("B X line: %s", lines[1][k]));
      if (f[0] != nx) fail($sformatf("B X seq %0d, expected %0d", f[0], nx));
      nx++;
    end
    if (nt != 5 || nx != 5) fail($sformatf("SF7 A->B: %0d T lines, %0d X lines", nt, nx));
    $display("B2 done: SF7 A->B %0d sent, %0d received OK", nt, nx);

    // B3: FSK, B -> A
    nA = lines[0].size(); nB = lines[1].size();
    send_cmd(0, "1"); send_cmd(1, "1");
    wait_tag(0, "R", 66, nA, 300.0e6); wait_tag(1, "R", 66, nB, 300.0e6);
    for (int k = nA; k < lines[0].size(); k++) begin
      void'(fields(lines[0][k], f));
      if (lines[0][k][0] == "P" && f[0] != 1) fail($sformatf("A P line: %s", lines[0][k]));
      if (lines[0][k][0] == "R" && f[0] == 1 && f[1] != 'h0C && f[1] != 'h0D)   // 0C: waiting for a preamble
        fail($sformatf("A FSK R01 = %02h", f[1]));
    end
    nA = lines[0].size(); nB = lines[1].size();
    send_cmd(1, "T");
    wait_tag(1, "E", 1, nB, 500.0e6);
    #(5_000_000);
    nx = 0;
    for (int k = nA; k < lines[0].size(); k++) if (lines[0][k][0] == "X") begin
      void'(fields(lines[0][k], f));
      if (f[3] != 1 || f[4] != 2) fail($sformatf("A X line: %s", lines[0][k]));
      nx++;
    end
    for (int k = nB; k < lines[1].size(); k++) if (lines[1][k][0] == "T") begin
      void'(fields(lines[1][k], f));
      if ((f[2] & 8) == 0 || f[3] != 'h0B) fail($sformatf("B FSK T line: %s", lines[1][k]));
    end
    if (nx != 5) fail($sformatf("FSK B->A: %0d frames received", nx));
    $display("B3 done: FSK B->A %0d received OK", nx);

    // B4: turnaround, B echoes A's FSK test frames after 1000 us
    nA = lines[0].size(); nB = lines[1].size();
    send_cmd(1, "e"); send_cmd(1, "j");
    send_cmd(0, "R"); #(1_000_000);                             // clear counters: seq starts at 0
    send_cmd(0, "T");
    wait_tag(0, "E", 1, nA, 500.0e6);
    #(10_000_000);
    begin
      int ny, nz;
      ny = 0; nz = 0;
      for (int k = nA; k < lines[0].size(); k++) if (lines[0][k][0] == "Y") begin
        void'(fields(lines[0][k], f));
        if (f[0] != ny) fail($sformatf("A Y seq %0d, expected %0d", f[0], ny));
        if (f[1] < 1000 + 4000 || f[1] > 1000 + 4000 + 1500) fail($sformatf("A Y line: %s", lines[0][k]));
        ny++;
      end
      for (int k = nB; k < lines[1].size(); k++) if (lines[1][k][0] == "Z") begin
        void'(fields(lines[1][k], f));
        if (f[1] < 1000 || f[1] > 1100 || f[2] < 4000 || f[2] > 4600) fail($sformatf("B Z line: %s", lines[1][k]));
        nz++;
      end
      if (ny != 5 || nz != 5) fail($sformatf("echo: %0d Y lines on A, %0d Z lines on B", ny, nz));
      $display("B4 done: %0d echoes sent by B, %0d received by A", nz, ny);
    end

    // show a few lines of each kind
    for (int k = 0; k < lines[0].size(); k++)
      if (k < 3 || lines[0][k][0] == "P" || lines[0][k][0] == "E") $display("A| %s", lines[0][k]);
    if (errors == 0) $display("PASS bringup_tb (4 tests)");
    else             $display("FAIL bringup_tb: %0d errors", errors);
    $finish;
  end

endmodule
