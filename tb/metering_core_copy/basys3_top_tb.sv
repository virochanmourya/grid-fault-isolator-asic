// -----------------------------------------------------------------------------
// basys3_top_tb
// Board wrapper on its pins at 100 MHz (fpga/basys3_top.sv): power-on reset,
// btnC reset, the registered relay output, the LEDs and both UARTs, with the
// real core inside. LED timing parameters are shortened (HB/ACT 2^12, STALE
// 2^22 cycles) so they move within the run; everything else is the build.
//   Teensy : TEST_PATTERN frames (firmware/teensy, frame.h sine_next): 50 Hz,
//            V 14 V RMS, IA = IB = 1 A RMS, 6400 frames/s, 1 Mbaud
//   ESP32  : commands on esp_rx (115200); esp_tx decoded bit by bit, every byte
//            must form a reply or telemetry packet with a good CRC
// Sequence: POR -> frames -> btnC pulse at a random phase -> read ID ->
// START_DLY = 1 -> TEL_NOW (LEDs vs packet, INIT) -> first window, relay closes
// -> TEL_NOW (CLOSED) -> FORCE_TRIP (LOCKOUT, TEST) -> telemetry timeout clears
// LD6 only -> btnU re-arm, relay closes again -> btnC while closed.
// Checks: relay_en 0 from time 0 and in reset; relay_en = core relay_en one
// clock later, only after ST_CLOSED; btnC asserts the core reset in the same
// time step and opens the relay at the next edge; reset held >= 2 edges; LED
// values against the decoded telemetry; every LED toggles.
// Implements : REQ-20, SPEC 5.4 (reset rule), SPEC 5.2 (packets on the pins)
// -----------------------------------------------------------------------------
module basys3_top_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned CLK_HZ     = 100_000_000;
  localparam int unsigned POR_LOG2   = 4;
  localparam int unsigned LED_LOG2   = 12;                  // heartbeat and activity, 41 us
  localparam int unsigned STALE_LOG2 = 22;                  // 42 ms
  localparam realtime     T_CLK      = 1s / CLK_HZ;
  localparam realtime     T_BIT      = (CLK_HZ / UART_IN_BAUD_DEFAULT) * T_CLK;
  localparam int unsigned E_DIV      = (CLK_HZ + UART_ESP_BAUD_DEFAULT / 2) / UART_ESP_BAUD_DEFAULT;
  localparam realtime     E_BIT      = E_DIV * T_CLK;
  localparam realtime     T_SMP      = 1s / FS_HZ_DEFAULT;
  localparam realtime     T_STALE    = (2.0 ** STALE_LOG2) * T_CLK;
  localparam real         PI         = 3.141592653589793;
  // TEST_PATTERN amplitudes (teensy_frontend.ino): rms * sqrt(2) * 65536 / gain, in ADC-sum counts (/2)
  localparam real         AMP_V      = 14000.0 * 1.4142135623730951 * 65536.0 / 62700.0 / 2.0;
  localparam real         AMP_I      = 1000.0 * 1.4142135623730951 * 65536.0 / 105600.0 / 2.0;
  localparam int unsigned SUM_MID    = 16384;
  localparam int unsigned SUM_MAX    = 32760;

  logic clk = 1'b0;
  logic btn_c = 1'b0, btn_u = 1'b0, teensy_rx = 1'b1, esp_rx = 1'b1;
  logic esp_tx, relay_en, dp;
  logic [15:0] led;
  logic [3:0]  an;
  logic [6:0]  seg;

  always #(T_CLK / 2) clk = ~clk;

  basys3_top #(.CLK_HZ(CLK_HZ), .POR_LOG2(POR_LOG2), .HB_LOG2(LED_LOG2), .ACT_LOG2(LED_LOG2),
               .STALE_LOG2(STALE_LOG2)) dut (
    .clk, .btn_c, .btn_u, .teensy_rx, .esp_rx, .esp_tx, .relay_en, .led, .an, .seg, .dp);

  int unsigned n_err = 0, n_chk = 0;
  task automatic chk(input bit ok, input string msg);
    n_chk++;
    if (!ok) begin n_err++; $error("%0.3f us: %s", $realtime / 1us, msg); end
  endtask

  // ---------------------------------------------------------------------------------------
  // relay_en and reset checks (REQ-20, SPEC 5.4)
  // ---------------------------------------------------------------------------------------
  bit chk_on = 0;                                           // after the first clock edge
  always @(posedge clk) chk_on <= 1'b1;

  a_relay_follows: assert property (@(posedge clk) disable iff (!chk_on)
    relay_en == $past(dut.core_relay_en && dut.rst_n_q))
    else begin n_err++; $error("relay_en is not the core relay_en one clock later"); end   // REQ-20
  a_relay_closed_only: assert property (@(posedge clk) disable iff (!chk_on)
    relay_en |-> $past(dut.u_core.state == ST_CLOSED))
    else begin n_err++; $error("relay_en without ST_CLOSED"); end                          // REQ-20
  a_relay_reset: assert property (@(posedge clk) disable iff (!chk_on)
    !$past(dut.rst_n_q) |-> !relay_en)
    else begin n_err++; $error("relay_en high after a clock in reset"); end                // REQ-20
  a_core_reset_2: assert property (@(posedge clk) disable iff (!chk_on)
    $rose(dut.rst_n_q) |-> !$past(dut.rst_n_q, 2))
    else begin n_err++; $error("core reset shorter than 2 edges"); end                     // SPEC 5.4

  // relay_en never X, from time 0 (INIT); first 1 only after ST_CLOSED
  realtime t_first_relay = 0, t_first_closed = 0;
  initial begin
    #0;
    chk(relay_en === 1'b0, "relay_en not 0 at time 0");
    chk(esp_tx === 1'b1 || $isunknown(esp_tx), "esp_tx low at time 0");
  end
  always @(relay_en) begin
    if ($isunknown(relay_en)) begin n_err++; $error("relay_en is X/Z"); end
    if (relay_en === 1'b1 && t_first_relay == 0) t_first_relay = $realtime;
  end
  always @(dut.u_core.state) if (dut.u_core.state == ST_CLOSED && t_first_closed == 0) t_first_closed = $realtime;

  // POR: rst_n_q low for 2^POR_LOG2 + 2 edges after the first one
  initial begin : por_check
    int unsigned n;
    n = 0;
    while (dut.rst_n_q !== 1'b1) begin @(posedge clk); #1ps; n++; end
    chk(n == (2 ** POR_LOG2) + 2, $sformatf("POR released after %0d edges, expected %0d", n, (2 ** POR_LOG2) + 2));
    chk(relay_en === 1'b0, "relay_en not 0 at POR release");
  end

  // btnC: core reset in the same time step, relay_en 0 at the next edge, heartbeat off
  int unsigned n_btnc = 0;
  always @(posedge btn_c) begin
    n_btnc++;
    #1ps;
    chk(dut.rst_n_q === 1'b0, "btnC did not assert the core reset at once");
    chk(dut.core_relay_en === 1'b0, "core relay_en not 0 at once in reset");
    @(posedge clk); #1ps;
    chk(relay_en === 1'b0, "relay_en not 0 one edge after btnC");
    chk(led[0] === 1'b0, "heartbeat LED on in reset");
  end

  // ---------------------------------------------------------------------------------------
  // Teensy: TEST_PATTERN frames (frame.h: 0xA5, SEQ, V, IA, IB big-endian, CRC-8)
  // ---------------------------------------------------------------------------------------
  bit          frames_on = 0;
  int unsigned n_frames = 0;

  function automatic logic [15:0] tp_word(input real amp_sum, input real ph);
    int s = int'(SUM_MID) + $rtoi(amp_sum * $sin(2.0 * PI * ph) + ((amp_sum * $sin(2.0 * PI * ph) >= 0.0) ? 0.5 : -0.5));
    if (s < 0) s = 0;
    if (s > int'(SUM_MAX)) s = int'(SUM_MAX);
    return 16'(s << 1);                                     // word_from_sum: x2
  endfunction

  task automatic t_byte(input logic [7:0] b);
    teensy_rx = 1'b0; #(T_BIT);
    for (int i = 0; i < 8; i++) begin teensy_rx = b[i]; #(T_BIT); end
    teensy_rx = 1'b1; #(T_BIT);
  endtask

  initial begin : teensy
    realtime t_next;
    logic [7:0] f [9];
    logic [7:0] c;
    real ph;
    wait (frames_on);
    t_next = $realtime;
    forever begin
      ph = real'(n_frames % 128) / 128.0;                   // 50 Hz at 6400 S/s
      f[0] = 8'hA5; f[1] = 8'(n_frames);
      {f[2], f[3]} = tp_word(AMP_V, ph);
      {f[4], f[5]} = tp_word(AMP_I, ph);
      {f[6], f[7]} = {f[4], f[5]};
      c = CRC8_INIT;
      for (int i = 0; i < 8; i++) c = crc8(c, f[i]);
      f[8] = c;
      foreach (f[i]) t_byte(f[i]);
      n_frames++;
      t_next += T_SMP;
      #(t_next - $realtime);
    end
  end

  // ---------------------------------------------------------------------------------------
  // ESP32: commands out, packets in
  // ---------------------------------------------------------------------------------------
  task automatic e_byte(input logic [7:0] b);
    esp_rx = 1'b0; #(E_BIT);
    for (int i = 0; i < 8; i++) begin esp_rx = b[i]; #(E_BIT); end
    esp_rx = 1'b1; #(E_BIT);
  endtask

  task automatic e_cmd(input logic [7:0] op, input logic [7:0] addr, input logic [31:0] data);
    logic [7:0] b [8];
    logic [7:0] c;
    b = '{CMD_SYNC, op, addr, data[31:24], data[23:16], data[15:8], data[7:0], 8'h00};
    c = CRC8_INIT;
    for (int i = 0; i < 7; i++) c = crc8(c, b[i]);
    b[7] = c;
    foreach (b[i]) e_byte(b[i]);
  endtask

  typedef struct { logic [7:0] addr, st; logic [31:0] d; } rep_t;
  typedef struct { realtime t1; logic [7:0] b [44]; } tel_t;
  rep_t        reps [$];
  tel_t        tels [$];
  logic [7:0]  rest [$];
  int unsigned n_junk = 0;

  function automatic logic [7:0] crc_of(input int n);
    logic [7:0] c = CRC8_INIT;
    for (int i = 0; i < n; i++) c = crc8(c, rest[i]);
    return c;
  endfunction

  task automatic on_byte(input logic [7:0] b);
    rest.push_back(b);
    forever begin
      int len;
      if (rest.size() < 2) break;
      if (rest[0] != PKT_SYNC) begin n_junk++; void'(rest.pop_front()); continue; end
      len = (rest[1] == PKT_TEL) ? TEL_LEN : ((rest[1] == PKT_REPLY) ? REPLY_LEN : 0);
      if (len == 0) begin n_junk++; void'(rest.pop_front()); continue; end
      if (rest.size() < len) break;
      if (crc_of(len - 1) != rest[len-1]) begin n_junk++; void'(rest.pop_front()); continue; end
      if (len == TEL_LEN) begin
        tel_t p;
        p.t1 = $realtime;
        for (int i = 0; i < TEL_LEN; i++) p.b[i] = rest[i];
        tels.push_back(p);
      end else begin
        reps.push_back('{rest[2], rest[3], {rest[4], rest[5], rest[6], rest[7]}});
      end
      repeat (len) void'(rest.pop_front());
    end
  endtask

  initial begin : esp_decoder
    logic [7:0] b;
    wait (dut.rst_n_q === 1'b1);
    forever begin
      @(negedge esp_tx);
      #(1.5 * E_BIT);
      for (int i = 0; i < 8; i++) begin b[i] = esp_tx; #(E_BIT); end
      if (esp_tx !== 1'b1) begin n_junk++; $error("esp_tx: bad stop bit"); end
      on_byte(b);
    end
  end

  // command, then wait for its reply (9 bytes, < 1 ms)
  task automatic cmd_reply(input logic [7:0] op, input logic [7:0] addr, input logic [31:0] data,
                           output rep_t r);
    int unsigned n0 = reps.size();
    e_cmd(op, addr, data);
    fork
      wait (reps.size() > n0);
      #(5ms);
    join_any
    disable fork;
    chk(reps.size() > n0, $sformatf("no reply to op %02h addr %02h", op, addr));
    r = (reps.size() > n0) ? reps[n0] : '{8'hFF, 8'hFF, 32'hFFFF_FFFF};
  endtask

  // wait for the next telemetry packet, then check the LEDs against it
  task automatic tel_leds(input string tag, input int unsigned n_before, input int exp_state);
    tel_t p;
    int unsigned n0 = n_before;
    fork
      wait (tels.size() > n0);
      #(10ms);
    join_any
    disable fork;
    chk(tels.size() > n0, {tag, ": no telemetry packet"});
    if (tels.size() <= n0) return;
    p = tels[n0];
    #(2 * E_BIT);                                           // monitor latched at mid stop bit
    chk(led[6] === p.b[31][STB_LINK_OK], $sformatf("%s: LD6 %b, link_ok %b", tag, led[6], p.b[31][STB_LINK_OK]));
    chk(led[10:8] === p.b[30][2:0], $sformatf("%s: LD10:8 %0d, first fault %0d", tag, led[10:8], p.b[30][2:0]));
    chk(led[11] === |p.b[31][5:3], $sformatf("%s: LD11 %b, clip %b", tag, led[11], p.b[31][5:3]));
    chk(led[15:12] === p.b[32][3:0], $sformatf("%s: LD15:12 %0d, state %0d", tag, led[15:12], p.b[32][3:0]));
    chk(int'(p.b[32][3:0]) == exp_state, $sformatf("%s: state %0d, expected %0d", tag, p.b[32][3:0], exp_state));
    chk(led[1] === p.b[31][STB_RELAY], $sformatf("%s: LD1 %b, telemetry relay %b", tag, led[1], p.b[31][STB_RELAY]));
    $display("%s: telemetry state %0d link_ok %b relay %b ff %0d; LEDs %016b", tag, p.b[32][3:0],
             p.b[31][STB_LINK_OK], p.b[31][STB_RELAY], p.b[30][2:0], led);
  endtask

  // ---------------------------------------------------------------------------------------
  // LED activity: rising edges per LED
  // ---------------------------------------------------------------------------------------
  int unsigned n_rise [16];
  logic [15:0] led_q = '0;
  always @(posedge clk) begin
    for (int i = 0; i < 16; i++) if (led[i] === 1'b1 && led_q[i] !== 1'b1) n_rise[i]++;
    led_q <= led;
  end

  // ---------------------------------------------------------------------------------------
  // sequence
  // ---------------------------------------------------------------------------------------
  initial begin : main
    rep_t r;
    int unsigned n0;
    realtime t0;

    #(2us);
    chk(an === 4'hF && seg === 7'h7F && dp === 1'b1, "seven-segment not blanked");
    frames_on = 1;
    #(1ms + 3.37ns);                                        // btnC at a phase not on a clock edge
    chk(n_frames >= 5, "no Teensy frames before btnC");
    btn_c = 1'b1; #(1.234us); btn_c = 1'b0;
    #(200us);
    chk(relay_en === 1'b0, "relay_en after btnC");

    cmd_reply(OP_READ, A_ID, 32'h0, r);
    chk(r.addr == A_ID && r.st == RS_OK && r.d == RST_ID, $sformatf("ID reply %02h %02h %08h", r.addr, r.st, r.d));
    cmd_reply(OP_WRITE, A_START_DLY, 32'd1, r);
    chk(r.st == RS_OK && r.d == 32'd1, $sformatf("START_DLY reply %02h %08h", r.st, r.d));
    n0 = tels.size();
    cmd_reply(OP_WRITE, A_CMD, 32'(1 << CMD_TEL_NOW), r);
    tel_leds("INIT", n0, ST_INIT);
    chk(led[6] === 1'b1, "LD6 link_ok not lit with frames flowing");
    chk(relay_en === 1'b0 && t_first_relay == 0, "relay_en before the first window");

    // first window end (1024 frames after the btnC release), then one healthy block
    t0 = $realtime;
    fork
      wait (relay_en === 1'b1);
      #(250ms);
    join_any
    disable fork;
    chk(relay_en === 1'b1, "relay never closed");
    $display("relay_en 1 at %0.3f ms (ST_CLOSED at %0.3f ms), %0d frames", t_first_relay / 1ms,
             t_first_closed / 1ms, n_frames);
    chk(t_first_relay > t_first_closed, "relay_en before ST_CLOSED");
    #(100us);

    n0 = tels.size();
    cmd_reply(OP_WRITE, A_CMD, 32'(1 << CMD_TEL_NOW), r);
    tel_leds("CLOSED", n0, ST_CLOSED);

    n0 = tels.size();
    cmd_reply(OP_WRITE, A_CMD, 32'(1 << CMD_FORCE_TRIP), r);
    chk(relay_en === 1'b0, "relay_en after FORCE_TRIP");
    chk(led[2] === 1'b1, "LD2 trip_led not lit after FORCE_TRIP");
    tel_leds("FORCE_TRIP", n0, ST_LOCKOUT);
    chk(led[10:8] === 3'(FC_TEST), "LD10:8 not TEST after FORCE_TRIP");

    // no telemetry for 2^STALE_LOG2 cycles: LD6 link_ok clears, fault and state stay
    chk(led[6] === 1'b1, "LD6 link_ok not lit before the timeout");
    t0 = $realtime;
    #(T_STALE + 100us);
    chk(tels.size() == n0 + 1, "unexpected telemetry during the timeout");
    chk(led[6] === 1'b0, "LD6 link_ok not cleared after the telemetry timeout");
    chk(led[10:8] === 3'(FC_TEST) && led[15:12] === 4'(ST_LOCKOUT),
        $sformatf("last fault/state LEDs not kept after the timeout: %016b", led));

    // btnU re-arm (debounce 16 ms) -> WAIT_V -> CLOSED after 1 healthy block
    btn_u = 1'b1; #(20ms); btn_u = 1'b0;
    fork
      wait (relay_en === 1'b1);
      #(60ms);
    join_any
    disable fork;
    chk(relay_en === 1'b1, "relay did not close after btnU re-arm");
    chk(led[2] === 1'b0, "LD2 still lit after re-arm");
    #(1ms);

    // btnC while closed
    #(0.77ns);
    btn_c = 1'b1; #(3us); btn_c = 1'b0;
    #(1us);
    chk(relay_en === 1'b0, "relay_en after btnC while closed");
    #(500us);
    chk(relay_en === 1'b0, "relay_en after reset release");

    // every LED moved
    foreach (n_rise[i]) $display("LD%0d rising edges: %0d", i, n_rise[i]);
    chk(n_rise[0] > 100, "LD0 heartbeat");
    chk(n_rise[1] == 2, "LD1 relay_en: expected 2 closes");
    chk(n_rise[2] == 1, "LD2 trip_led");
    chk(n_rise[3] > 100, "LD3 Teensy activity");
    chk(n_rise[4] >= 5, "LD4 ESP32 RX activity");
    chk(n_rise[5] >= 5, "LD5 ESP32 TX activity");
    chk(n_rise[6] >= 1 && n_rise[7] >= 1, "LD6/LD7 telemetry");
    chk(n_rise[8] >= 1 && n_rise[9] >= 1 && n_rise[10] >= 1, "LD10:8 first fault");
    chk(n_rise[13] >= 1 && n_rise[14] >= 1, "LD15:12 state");
    chk(n_btnc == 2, "btnC count");
    chk(n_junk == 0, $sformatf("%0d esp_tx bytes outside good packets", n_junk));

    $display("frames %0d, replies %0d, telemetry %0d, checks %0d, errors %0d",
             n_frames, reps.size(), tels.size(), n_chk, n_err);
    if (n_err == 0) $display("PASS basys3_top_tb");
    else            $display("FAIL basys3_top_tb (%0d errors)", n_err);
    $finish;
  end

endmodule
