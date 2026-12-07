// -----------------------------------------------------------------------------
// basys3_lora_node
// Two-board protection demo top (same bitstream on both Basys 3 boards). One lora_node,
// Ra-02 on Pmod JA (board B, lora_node_demo.xdc) or JB (board A with the PCB on JA,
// lora_node_demo_A.xdc), relay driver on JA8, shared fault strobe on JC.
// Board A also runs the metering core (copy) on the Teensy link (JA3) in lora_pole mode:
// its IOC/SOC requests start the window (oc_cond) together with the strobe, its other
// protections (OV/UV/link) and trip_fsm stay in the relay path, and a received LOCKOUT
// also locks trip_fsm. SW13 = NO_ADC on a board without a Teensy (board B): the relay then
// follows the LoRa protection only and the fault comes from the strobe.
//
// Fault strobe: BTNC (or UART 'F') drives a 100 ms pulse on JC1; JC1 also follows the board's
// own metering-core over-current (board A's real fault through Teensy and PCB). Wire ONE
// board's (A's) JC1 to JC2 of both boards (common GND). A board whose SEES_FAULT switch is on takes the rising
// edge as the instantaneous detection (window start) and the level as "fault current
// present" (persistence check). 100 ms > W (36/68/76/148 ms) and < any backup time.
//
// Switches : SW7:4 POLE_ID (1-15; up = id-1, down = id+1, turn = id mod 4, 4 turns)
//            SW10 EOL (no downstream pole)  SW9 SEES_FAULT  SW8 LOSS (drop every other frame)
//            SW11 BLK2X (2 BLOCK rounds)    SW12 FPROF (1 = SF6/SF7 fallback, 0 = FSK)
//            SW1:0 channel (LoRa 433.175 + 0.2 n MHz, FSK/SF6 on n + 4)
//            SW13 NO_ADC (no Teensy / metering core on this board)
// Buttons  : BTNC fault strobe, BTNU rearm (close relay / clear lockout), BTNL status line,
//            BTND reset
// LEDs     : LD0 relay closed, LD1 locked, LD2 fault seen, LD3 BLOCK received, LD4 BLOCK sent,
//            LD5 LOCKOUT sent, LD6 LOCKOUT received, LD7 ACK received, LD8 radio ok,
//            LD9 BLOCK seen at the decision, LD11:10 profile, LD15:12 protection state
// 7-seg    : {pole id, state, lko_st, cause}
// UART     : 115200 8N1. Lines (fields 6 hex digits; t = local us timestamp):
//   V radio_ok prof pole cfg W_us          status (after init, 'S', BTNL)
//   F t                                    fault strobe rising edge seen (SEES_FAULT)
//   D t dec_us cause blk_seen W_us         decision (selective or backup trip, or no trip)
//   S t state relay                        protection state change
//   B t / b t                              BLOCK sent / received
//   L t attempt / l t                      LOCKOUT sent / received
//   A t ack_us status attempts             ACK received for our LOCKOUT
//   Commands: 'F' fault strobe, 'U' rearm, 'S' status
// -----------------------------------------------------------------------------
module basys3_lora_node #(
  parameter int unsigned CLK_HZ = 100_000_000,
  parameter int unsigned BAUD   = 115_200,
  parameter int unsigned T_FAULT_MS = 100,
  // Metering-core calibration and preset at reset. No ESP32 on this build, so the values the
  // pcb_live ESP32 wrote at boot (EXAM_DEMO/pcb_live/firmware/esp32/config.h, 18 Nov 2026 real-PCB
  // calibration, R_VDIV1 = 150k as fitted) are the core's reset values here. Board B (NO_ADC)
  // ignores them. V_NOM / UV / OV in that config equal the core's reset values, so they are not listed.
  parameter int unsigned CAL_GAIN_V    = 57_248,   // MEASURED 13.67 V / 0.788 V = 1 : 17.35 (core default 62 700 = 180k, 19:1)
  parameter int unsigned CAL_GAIN_IA   = 100_837,  // MEASURED vs Fluke 15B+ at 1.278 A
  parameter int unsigned CAL_GAIN_IB   = 100_265,  // MEASURED vs Fluke 15B+ at 1.278 A
  parameter int unsigned PRE_I_NOM     = 1120,     // mA: SOC 1.5 x = 1.68 A RMS
  parameter int unsigned PRE_IOC_K     = 11_059,   // UQ4.12 2.7: IOC 1120 x 2.7 x sqrt2 = 4.28 A pk
  parameter int unsigned PRE_IOC_ABS_K = 6144      // UQ4.12 1.5 (gross guard; unused in lora_pole mode)
) (
  input  logic        clk,
  input  logic [15:0] sw,
  input  logic        btn_c,
  input  logic        btn_u,
  input  logic        btn_l,
  input  logic        btn_d,
  output logic [15:0] led,
  output logic [6:0]  seg,
  output logic        dp,
  output logic [3:0]  an,
  input  logic        uart_rxd,
  output logic        uart_txd,
  output logic        ra_nss,
  output logic        ra_sck,
  output logic        ra_mosi,
  input  logic        ra_miso,
  output logic        ra_nreset,
  input  logic        ra_dio0,
  output logic        relay_en,        // JA8
  output logic        strobe_out,      // JC1
  input  logic        strobe_in,       // JC2
  input  logic        teensy_rx        // JA3, Teensy TX1 (1 Mbaud frames)
);

  localparam int unsigned NF = 6;

  // ---- reset (power-on INIT values + BTND) ----
  /* verilator lint_off PROCASSINIT */
  logic [1:0] rst_s = 2'b00;
  logic [7:0] por   = 8'h00;
  logic       rst_n = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always_ff @(posedge clk) begin
    rst_s <= {rst_s[0], btn_d};
    if (rst_s[1]) begin por <= '0; rst_n <= 1'b0; end
    else if (por != 8'hFF) begin por <= por + 8'd1; rst_n <= 1'b0; end
    else rst_n <= 1'b1;
  end

  // ---- inputs ----
  logic [2:0]  b_lvl, b_rise;
  logic [15:0] sw_l, sw_r;
  bu_debounce #(.CLK_HZ(CLK_HZ), .N(3)) u_btn (.clk(clk), .rst_n(rst_n), .in({btn_l, btn_u, btn_c}),
                                              .level(b_lvl), .rise(b_rise));
  bu_debounce #(.CLK_HZ(CLK_HZ), .N(16)) u_sw (.clk(clk), .rst_n(rst_n), .in(sw), .level(sw_l), .rise(sw_r));
  logic [7:0] cfg_s0, cfg_s1;                 // static config: 2-FF sync only (valid at boot)
  always_ff @(posedge clk) begin cfg_s0 <= {sw[12:8], sw[7:5]}; cfg_s1 <= cfg_s0; end
  logic [1:0] sw4_s;
  always_ff @(posedge clk) sw4_s <= {sw4_s[0], sw[4]};

  logic       cmd_valid, cmd_ferr;
  logic [7:0] cmd;
  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_urx (.clk(clk), .rst_n(rst_n), .rx(uart_rxd), .data(cmd),
                                                 .valid(cmd_valid), .ferr(cmd_ferr));

  logic [7:0] pole;
  logic       eol, sees, loss, blk2x, fprof;
  assign pole  = {4'h0, cfg_s1[2:0], sw4_s[1]};
  assign eol   = cfg_s1[5];
  assign sees  = sw_l[9];
  assign loss  = sw_l[8];
  assign blk2x = cfg_s1[6];
  assign fprof = cfg_s1[7];

  // ---- fault strobe: 100 ms pulse out, synchronised in ----
  localparam int unsigned TF = CLK_HZ / 1000 * T_FAULT_MS;
  logic [$clog2(TF+1)-1:0] sf_cnt;
  logic sf_pulse;
  always_ff @(posedge clk) begin
    if (!rst_n) begin sf_cnt <= '0; sf_pulse <= 1'b0; end
    else if ((b_rise[0] || (cmd_valid && cmd == "F")) && sf_cnt == '0) begin
      sf_cnt <= ($clog2(TF+1))'(TF); sf_pulse <= 1'b1;
    end else if (sf_cnt != '0) begin
      sf_cnt <= sf_cnt - 1'b1; sf_pulse <= (sf_cnt != 1);
    end
  end
  logic [1:0] st_s;
  always_ff @(posedge clk) st_s <= {st_s[0], strobe_in};
  // ---- metering core (copy) in lora_pole mode, and over-current conditioning ----
  logic esp_tx_nc;
  logic no_adc, mc_relay_en, mc_trip_led, ioc_req, oc_req, ev_lko_rx_w, u_hold_on;
  logic [$clog2(CLK_HZ / 25 + 1)-1:0] u_hold;               // 40 ms rearm "button press"
  assign no_adc = sw_l[13];
  always_ff @(posedge clk) begin
    if (!rst_n) u_hold <= '0;
    else if (cmd_valid && cmd == "U") u_hold <= ($clog2(CLK_HZ / 25 + 1))'(CLK_HZ / 25);
    else if (u_hold != '0) u_hold <= u_hold - 1'b1;
  end
  assign u_hold_on = (u_hold != '0);
  metering_core_top #(.CLK_HZ(CLK_HZ), .RV_GAIN_V(24'(CAL_GAIN_V)), .RV_GAIN_IA(24'(CAL_GAIN_IA)),
                      .RV_GAIN_IB(24'(CAL_GAIN_IB)), .RV_I_NOM(20'(PRE_I_NOM)), .RV_IOC_K(16'(PRE_IOC_K)),
                      .RV_IOC_ABS_K(16'(PRE_IOC_ABS_K))) u_mc (
    .clk(clk), .rst_n(rst_n), .teensy_rx(teensy_rx), .esp_rx(1'b1), .esp_tx(esp_tx_nc),
    .rearm_btn_n(!(btn_u || u_hold_on)), .relay_en(mc_relay_en), .trip_led(mc_trip_led),
    .lora_pole(1'b1), .remote_lko(ev_lko_rx_w), .ioc_req(ioc_req), .oc_req(oc_req));
  logic oc_level, ioc_start;
  oc_cond #(.CLK_HZ(CLK_HZ)) u_occ (
    .clk(clk), .rst_n(rst_n), .ioc_req(ioc_req && !no_adc), .oc_req(oc_req && !no_adc),
    .ext_level(st_s[1] && sees), .ioc_start(ioc_start), .oc_level(oc_level));
  // JC1 = test pulse OR this board's own core over-current (IOC/SOC, held 20 ms), so the board
  // with the PCB (A) hands a wired copy of its real fault to the other board. The strobe input
  // is not part of it, so wiring A's JC1 to its own JC2 does not latch.
  logic core_lvl, core_start_nc;
  oc_cond #(.CLK_HZ(CLK_HZ)) u_occ_out (
    .clk(clk), .rst_n(rst_n), .ioc_req(ioc_req && !no_adc), .oc_req(oc_req && !no_adc),
    .ext_level(1'b0), .ioc_start(core_start_nc), .oc_level(core_lvl));
  always_ff @(posedge clk) strobe_out <= rst_n && (sf_pulse || core_lvl);

  // ---- node ----
  logic [2:0]  pstate;
  logic        ev_decide, blk_seen, ev_blk_tx, ev_blk_rx, ev_lko_tx, ev_lko_rx, ev_ack_rx, radio_ok;
  logic [19:0] dec_us, ack_us, w_us;
  logic [3:0]  cause, lko_st, ack_status, retries, last_drop;
  logic [1:0]  prof_cur;
  logic [7:0]  rx_ok_cnt, last_rssi, cnt_canary, cnt_rx_err;
  logic        relay_close, rearm;
  assign rearm = b_rise[1] || (cmd_valid && cmd == "U");

  lora_node #(.CLK_HZ(CLK_HZ)) u_node (
    .clk(clk), .rst_n(rst_n),
    .sx_nreset(ra_nreset), .sx_nss(ra_nss), .sx_sck(ra_sck), .sx_mosi(ra_mosi), .sx_miso(ra_miso),
    .sx_dio0(ra_dio0),
    .group(8'h21), .my_pole(pole), .up_pole(pole - 8'd1), .dn_pole(pole + 8'd1), .dn_en(!eol),
    .turn({2'b00, pole[1:0]}), .n_turns(4'd4), .pos_from_end(eol ? 4'd0 : 4'd1), .chan(sw_l[1:0]),
    .fprof(fprof), .blk2x(blk2x), .gross_ovr(1'b0), .test_en(1'b0), .loss_alt(loss),
    .ioc_start(ioc_start), .oc_level(oc_level), .gross(1'b0), .open_evid(1'b0), .rearm(rearm),
    .relay_close(relay_close),
    .pstate(pstate), .ev_decide(ev_decide), .dec_us(dec_us), .cause(cause), .blk_seen(blk_seen),
    .ev_blk_tx(ev_blk_tx), .ev_blk_rx(ev_blk_rx), .ev_lko_tx(ev_lko_tx), .ev_lko_rx(ev_lko_rx),
    .ev_ack_rx(ev_ack_rx), .ack_us(ack_us), .lko_st(lko_st), .ack_status(ack_status),
    .retries(retries), .w_us(w_us), .radio_ok(radio_ok), .prof_cur(prof_cur),
    .rx_ok_cnt(rx_ok_cnt), .last_rssi(last_rssi), .last_drop(last_drop), .cnt_canary(cnt_canary),
    .cnt_rx_err(cnt_rx_err));
  assign ev_lko_rx_w = ev_lko_rx;
  assign relay_en = relay_close && (no_adc || mc_relay_en) && rst_n;

  // ---- event log ----
  localparam int unsigned US_DIV = CLK_HZ / 1_000_000;
  logic [$clog2(US_DIV)-1:0] usd;
  logic [23:0] t_us;
  always_ff @(posedge clk) begin
    if (!rst_n) begin usd <= '0; t_us <= '0; end
    else if (usd == ($clog2(US_DIV))'(US_DIV - 1)) begin usd <= '0; t_us <= t_us + 24'd1; end
    else usd <= usd + 1'b1;
  end

  logic        pV, pF, pD, pS, pB, pb, pL, pl, pA, init_q;
  logic [23:0] tF, tD, tS, tB, tb, tL, tl, tA;
  logic [2:0]  st_q;
  logic        ev_push;
  logic [7:0]  ev_tag, ev_ovf;
  logic [2:0]  ev_n;
  logic [NF*24-1:0] ev_f;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      {pV, pF, pD, pS, pB, pb, pL, pl, pA, init_q} <= '0;
      {tF, tD, tS, tB, tb, tL, tl, tA} <= '0; st_q <= '0;
    end else begin
      init_q <= radio_ok;
      if ((radio_ok && !init_q) || b_rise[2] || (cmd_valid && cmd == "S")) pV <= 1'b1;
      if (ioc_start)  begin pF <= 1'b1; tF <= t_us; end
      if (ev_decide)  begin pD <= 1'b1; tD <= t_us; end
      st_q <= pstate;
      if (pstate != st_q) begin pS <= 1'b1; tS <= t_us; end
      if (ev_blk_tx)  begin pB <= 1'b1; tB <= t_us; end
      if (ev_blk_rx)  begin pb <= 1'b1; tb <= t_us; end
      if (ev_lko_tx)  begin pL <= 1'b1; tL <= t_us; end
      if (ev_lko_rx)  begin pl <= 1'b1; tl <= t_us; end
      if (ev_ack_rx)  begin pA <= 1'b1; tA <= t_us; end
      if (ev_push) begin
        case (ev_tag)
          "F": pF <= 1'b0;  "D": pD <= 1'b0;  "S": pS <= 1'b0;  "B": pB <= 1'b0;  "b": pb <= 1'b0;
          "L": pL <= 1'b0;  "l": pl <= 1'b0;  "A": pA <= 1'b0;  default: pV <= 1'b0;
        endcase
      end
    end
  end

  always_comb begin
    ev_push = 1'b1; ev_tag = "V"; ev_n = 3'd5;
    ev_f = {24'b0, {4'b0, w_us}, {16'b0, cfg_s1}, {16'b0, pole}, {22'b0, prof_cur}, {23'b0, radio_ok}};
    if (pF)      begin ev_tag = "F"; ev_n = 3'd1; ev_f = {120'b0, tF}; end
    else if (pD) begin ev_tag = "D"; ev_n = 3'd5;
                       ev_f = {24'b0, {4'b0, w_us}, {23'b0, blk_seen}, {20'b0, cause}, {4'b0, dec_us}, tD}; end
    else if (pS) begin ev_tag = "S"; ev_n = 3'd3; ev_f = {72'b0, {23'b0, relay_close}, {21'b0, pstate}, tS}; end
    else if (pB) begin ev_tag = "B"; ev_n = 3'd1; ev_f = {120'b0, tB}; end
    else if (pb) begin ev_tag = "b"; ev_n = 3'd1; ev_f = {120'b0, tb}; end
    else if (pL) begin ev_tag = "L"; ev_n = 3'd2; ev_f = {96'b0, {20'b0, retries}, tL}; end
    else if (pl) begin ev_tag = "l"; ev_n = 3'd1; ev_f = {120'b0, tl}; end
    else if (pA) begin ev_tag = "A"; ev_n = 3'd4;
                       ev_f = {48'b0, {20'b0, retries}, {20'b0, ack_status}, {4'b0, ack_us}, tA}; end
    else if (!pV) ev_push = 1'b0;
  end

  bu_uart_fmt #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .DEPTH(64), .NF(NF)) u_fmt (
    .clk(clk), .rst_n(rst_n), .ev_push(ev_push), .ev_tag(ev_tag), .ev_n(ev_n), .ev_f(ev_f),
    .txd(uart_txd), .ovf(ev_ovf));

  // ---- display and LEDs ----
  bu_seg7 u_seg (.clk(clk), .rst_n(rst_n), .value({pole[3:0], {1'b0, pstate}, lko_st, cause}),
                 .dots(4'b0100), .seg(seg), .dp(dp), .an(an));

  logic [22:0] s_br, s_bt, s_lt, s_lr, s_ar;
  always_ff @(posedge clk) begin
    if (!rst_n) begin s_br <= '0; s_bt <= '0; s_lt <= '0; s_lr <= '0; s_ar <= '0; end
    else begin
      s_br <= ev_blk_rx ? '1 : (s_br != '0 ? s_br - 1'b1 : '0);
      s_bt <= ev_blk_tx ? '1 : (s_bt != '0 ? s_bt - 1'b1 : '0);
      s_lt <= ev_lko_tx ? '1 : (s_lt != '0 ? s_lt - 1'b1 : '0);
      s_lr <= ev_lko_rx ? '1 : (s_lr != '0 ? s_lr - 1'b1 : '0);
      s_ar <= ev_ack_rx ? '1 : (s_ar != '0 ? s_ar - 1'b1 : '0);
    end
  end
  assign led = {1'b0, pstate, prof_cur, blk_seen, radio_ok, s_ar != '0, s_lr != '0, s_lt != '0,
                s_bt != '0, s_br != '0, oc_level, pstate == 3'd6, relay_close};

  logic unused_ok;
  assign unused_ok = &{1'b0, b_lvl, sw_r, sw_l[15:14], sw_l[12:10], mc_trip_led, esp_tx_nc, core_start_nc, sw_l[7:2], cmd_ferr, ev_ovf, ack_us, last_drop,
                       rx_ok_cnt, last_rssi, cnt_canary, cnt_rx_err, ack_status, retries};

endmodule
