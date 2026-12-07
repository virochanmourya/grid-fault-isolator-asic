// -----------------------------------------------------------------------------
// demo_tb
// Two complete basys3_lora_node boards with behavioural radios, as on the bench:
// A = pole 1, B = pole 2 (EOL), both NO_ADC (no Teensy), A's strobe_out wired to both
// strobe_in. Commands and event lines over the UARTs (1 Mbaud here), as tools/demo.py does.
//   D1 fault beyond B (both SEES_FAULT): B decides SEL at W = 36 ms, A sees BLOCK and
//      keeps its relay closed, B's relay opens
//   D2 fault between A and B (B SEES_FAULT = 0): A trips at W, sends LOCKOUT, B locks,
//      A gets the ACK (status LKO_UNVERIFIED); both relays open
//   D3 A's own metering-core over-current (forced ioc_req, as from Teensy and PCB) drives JC1,
//      B starts its window at the same instant, trips at W, A blocked
// -----------------------------------------------------------------------------
module demo_tb;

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
  logic        urx [N];
  wire         utx [N], relay [N], sout [N];
  string       lines [N][$];
  int          errors = 0;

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
      .relay_en(relay[i]), .strobe_out(sout[i]), .strobe_in(sout[0]), .teensy_rx(1'b1));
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

  task automatic send_cmd(int i, byte c);
    urx[i] = 1'b0; #(BIT_NS);
    for (int b = 0; b < 8; b++) begin urx[i] = c[b]; #(BIT_NS); end
    urx[i] = 1'b1; #(BIT_NS * 2);
  endtask

  task automatic fail(string m);
    errors++;
    $display("FAIL-CHECK %s", m);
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

  // first line with tag t on board i after index from; returns 0 if none
  function automatic bit find(int i, byte t, int from, output int f [8]);
    for (int k = from; k < lines[i].size(); k++)
      if (lines[i][k][0] == t) begin void'(fields(lines[i][k], f)); return 1'b1; end
    return 1'b0;
  endfunction

  task automatic rearm_both();
    send_cmd(0, "U"); send_cmd(1, "U");
    #(60.0e6);
    if (!relay[0] || !relay[1]) fail($sformatf("relays after rearm: A %0d B %0d", relay[0], relay[1]));
  endtask

  // sim-time watchdog: ends the run with $fatal (counted as a failure by run_xsim.sh); +WATCHDOG_S=<s> overrides
  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 4.0e9 / 1.0e9;
    #(wd_s * 1.0e9);
    $fatal(1, "demo_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    int f [8], nA, nB;
    urx[0] = 1'b1; urx[1] = 1'b1;
    // SW13 NO_ADC, SW9 SEES_FAULT, SW7:4 pole id; B also SW10 EOL
    sw[0] = 16'h2000 | 16'h0200 | 16'h0010;              // A: pole 1
    sw[1] = 16'h2000 | 16'h0200 | 16'h0400 | 16'h0020;   // B: pole 2, EOL
    #(30.0e6);
    for (int i = 0; i < N; i++)
      if (!find(i, "V", 0, f) || f[0] != 1 || f[2] != i + 1 || f[4] != 36000)
        fail($sformatf("board %0d status line (radio_ok, pole, W)", i));
    // board A's metering core boots with the real-PCB calibration / preset (no ESP32 to write it)
    if (g_b[0].u_top.u_mc.u_reg.gain != {24'd100_265, 24'd100_837, 24'd57_248} ||
        g_b[0].u_top.u_mc.u_reg.i_nom != 20'd1120 || g_b[0].u_top.u_mc.u_reg.ioc_k != 16'd11_059 ||
        g_b[0].u_top.u_mc.u_preg.ioc_abs_k != 16'd6144)
      fail("metering core reset calibration / preset");
    rearm_both();

    // D1: fault beyond B
    nA = lines[0].size(); nB = lines[1].size();
    send_cmd(0, "F");
    #(300.0e6);
    if (!find(1, "D", nB, f) || f[2] != 0 || f[1] != 36000) fail("D1: B decision (SEL at 36 ms)");
    if (!find(0, "D", nA, f) || f[3] != 1) fail("D1: A did not see B's BLOCK");
    if (!relay[0] || relay[1]) fail($sformatf("D1: relays A %0d B %0d, expected 1 0", relay[0], relay[1]));
    $display("D1 done: B tripped at W, A blocked");
    rearm_both();

    // D2: fault between A and B
    sw[1] = sw[1] & ~16'h0200;                           // B: SEES_FAULT off
    #(15.0e6);
    nA = lines[0].size(); nB = lines[1].size();
    send_cmd(0, "F");
    #(300.0e6);
    if (!find(0, "D", nA, f) || f[2] != 0 || f[1] != 36000) fail("D2: A decision (SEL at 36 ms)");
    if (!find(0, "L", nA, f)) fail("D2: A sent no LOCKOUT");
    if (!find(1, "l", nB, f)) fail("D2: B received no LOCKOUT");
    if (!find(0, "A", nA, f) || f[2] != 11) fail("D2: A got no ACK with LKO_UNVERIFIED");
    else $display("D2: ACK %0.3f ms after the relay command, attempt %0d", f[1] / 1000.0, f[3]);
    if (relay[0] || relay[1]) fail($sformatf("D2: relays A %0d B %0d, expected 0 0", relay[0], relay[1]));
    $display("D2 done: A tripped, B locked out");

    // D3: board A's own core over-current (as through Teensy and PCB) is copied to B over JC1.
    // A: NO_ADC off, SEES_FAULT off (its window must start from the core, not the strobe);
    // B: SEES_FAULT on, EOL -> B trips at W, A blocked. A's relay stays open here (no Teensy
    // samples, so its trip_fsm never sees healthy voltage): only B's relay is checked.
    sw[0] = sw[0] & ~16'h2000 & ~16'h0200;
    sw[1] = sw[1] | 16'h0200;
    #(15.0e6);
    send_cmd(0, "U"); send_cmd(1, "U");
    #(60.0e6);
    if (!relay[1]) fail("D3: B relay not closed after rearm");
    nA = lines[0].size(); nB = lines[1].size();
    force g_b[0].u_top.ioc_req = 1'b1;
    #(50.0e6);
    release g_b[0].u_top.ioc_req;
    #(250.0e6);
    begin
      int fa [8], fb [8];
      if (!find(0, "F", nA, fa) || !find(1, "F", nB, fb)) fail("D3: window start missing on A or B");
      else if (fb[0] - fa[0] > 2 || fa[0] - fb[0] > 2)
        fail($sformatf("D3: window starts A %0d us, B %0d us", fa[0], fb[0]));
    end
    if (!find(1, "D", nB, f) || f[2] != 0 || f[1] != 36000) fail("D3: B decision (SEL at 36 ms)");
    if (!find(0, "D", nA, f) || f[3] != 1) fail("D3: A did not see B's BLOCK");
    if (relay[1]) fail("D3: B relay still closed");
    $display("D3 done: A's core fault reached B over JC1, B tripped at W, A blocked");

    if (errors == 0) $display("PASS demo_tb (3 demo cases)");
    else             $display("FAIL demo_tb: %0d errors", errors);
    $finish;
  end

endmodule
