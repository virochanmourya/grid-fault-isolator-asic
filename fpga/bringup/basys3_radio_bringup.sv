// -----------------------------------------------------------------------------
// basys3_radio_bringup
// Basys 3 top for the two-board radio bring-up (same bitstream on both boards).
// Ra-02 on Pmod JA (pins chosen to leave JA3 = Teensy and JA8 = relay free for
// the integrated design): JA1 NSS, JA2 MOSI, JA4 SCK, JA7 MISO, JA9 NRESET, JA10 DIO0.
//
// Switches : SW15 node (0 = A, pole 1; 1 = B, pole 2)
//            SW1:0 profile (00 LoRa SF7, 01 FSK 50 kb/s, 10 LoRa SF6), SW3:2 channel 0-3
//            (LoRa 433.175 + 0.2 n MHz, FSK/SF6 on n + 4); a change re-applies the profile
//            SW11 measurement mode (FSK RX-entry timing, canary logs only, no reset; LD11)
//            SW13:12 display: 00 version|profile|node, 01 frames received OK,
//                             10 last packet RSSI|live RSSI, 11 register peek (addr SW10:4)
// Buttons  : BTNC test (200 frames), BTNU continuous TX on/off, BTNL register dump,
//            BTNR clear counters, BTND reset
// LEDs     : LD0 init_ok (RegVersion 0x12), LD1 ready, LD2 TX, LD3 frame received, LD4 bad frame seen since clear,
//            LD5 canary re-init seen, LD6 TX error seen, LD7 DIO0, LD9:8 profile,
//            LD12 test running, LD13 RSSI monitor, LD14 continuous TX, LD15 node B
// UART     : 115200 8N1 on the USB-UART: event lines out, single-letter commands in
//            (see bu_harness).
// -----------------------------------------------------------------------------
module basys3_radio_bringup #(
  parameter int unsigned CLK_HZ = 100_000_000,
  parameter int unsigned BAUD   = 115_200,
  parameter int unsigned N_TEST = 200,
  parameter int unsigned T_RST_WAIT_US = 6000
) (
  input  logic        clk,
  input  logic [15:0] sw,
  input  logic        btn_c,
  input  logic        btn_u,
  input  logic        btn_l,
  input  logic        btn_r,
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
  input  logic        ra_dio0
);

  localparam int unsigned NF = 6;

  // ---- reset: power-on hold plus BTND ----
  // Power-on values: the FPGA loads these as flop INIT values at configuration, which is the
  // board's power-on reset (no reset pin). Board-level only; the rtl/ cores use rst_n.
  /* verilator lint_off PROCASSINIT */
  logic [1:0] rst_s = 2'b00;          // power-on values (FPGA INIT, also used by simulation)
  logic [7:0] por   = 8'h00;
  logic       rst_n = 1'b0;
  /* verilator lint_on PROCASSINIT */
  always_ff @(posedge clk) begin
    rst_s <= {rst_s[0], btn_d};
    if (rst_s[1]) begin
      por   <= '0;
      rst_n <= 1'b0;
    end else if (por != 8'hFF) begin
      por   <= por + 8'd1;
      rst_n <= 1'b0;
    end else begin
      rst_n <= 1'b1;
    end
  end

  // ---- buttons and switches ----
  logic [3:0]  b_lvl, b_rise;
  logic [15:0] sw_lvl, sw_rise_unused;
  bu_debounce #(.CLK_HZ(CLK_HZ), .N(4)) u_btn (
    .clk(clk), .rst_n(rst_n), .in({btn_r, btn_l, btn_u, btn_c}), .level(b_lvl), .rise(b_rise));
  bu_debounce #(.CLK_HZ(CLK_HZ), .N(16)) u_sw (
    .clk(clk), .rst_n(rst_n), .in(sw), .level(sw_lvl), .rise(sw_rise_unused));

  // node ID: static switch, 2-FF synchroniser only (valid before the radio finishes init)
  logic [1:0] node_s;
  always_ff @(posedge clk) node_s <= {node_s[0], sw[15]};

  logic [3:0] cfg_q;
  logic       cfg_init, sw_chg;
  always_ff @(posedge clk) begin
    if (!rst_n) begin cfg_q <= '0; cfg_init <= 1'b0; sw_chg <= 1'b0; end
    else begin
      cfg_q    <= sw_lvl[3:0];
      cfg_init <= 1'b1;
      sw_chg   <= cfg_init && (sw_lvl[3:0] != cfg_q);
    end
  end

  // ---- UART command input ----
  logic       cmd_valid, cmd_ferr;
  logic [7:0] cmd;
  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_urx (
    .clk(clk), .rst_n(rst_n), .rx(uart_rxd), .data(cmd), .valid(cmd_valid), .ferr(cmd_ferr));

  // ---- radio controller ----
  logic [1:0]  prof_req, prof_cur;
  logic        prof_go, tx_go, tx_done, tx_err, rx_bvalid, rx_done, ready, init_ok, evt_canary;
  logic        dbg_go, dbg_done;
  logic [5:0]  tx_len, tx_idx, rx_bidx, rx_len;
  logic [7:0]  tx_byte, rx_bdata, rx_rssi, version, cnt_canary, cnt_rx_err, cnt_tx_err;
  logic [7:0]  tx_irq, tx_opm, dbg_data;
  logic [17:0] tx_us;
  logic [6:0]  dbg_addr;
  logic [1:0]  prof_boot;
  logic        meas_valid, cn_log;
  logic [143:0] meas_rec;
  logic [15:0] cn_val;
  logic        cn_fail;
  logic [47:0] cn_frec;
  logic [1:0]  meas_rxcfg;
  logic        meas_txsb;
  logic [7:0]  cnt_rearm, cnt_txsb;

  // boot profile = profile switches at reset
  assign prof_boot = (sw[1:0] == 2'b11) ? 2'b00 : sw[1:0];

  sx127x_ctl #(.CLK_HZ(CLK_HZ), .T_RST_WAIT_US(T_RST_WAIT_US)) u_radio (
    .clk(clk), .rst_n(rst_n),
    .sx_nreset(ra_nreset), .sx_nss(ra_nss), .sx_sck(ra_sck), .sx_mosi(ra_mosi),
    .sx_miso(ra_miso), .sx_dio0(ra_dio0),
    .prof_req(init_ok ? prof_req : prof_boot), .prof_go(prof_go), .chan(sw_lvl[3:2]),
    .prof_cur(prof_cur),
    .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx), .tx_byte(tx_byte), .tx_done(tx_done),
    .tx_err(tx_err), .tx_irq(tx_irq), .tx_opm(tx_opm), .tx_us(tx_us),
    .dbg_go(dbg_go), .dbg_addr(dbg_addr), .dbg_done(dbg_done), .dbg_data(dbg_data),
    .rx_bvalid(rx_bvalid), .rx_bidx(rx_bidx), .rx_bdata(rx_bdata), .rx_done(rx_done),
    .rx_len(rx_len), .rx_rssi(rx_rssi), .ready(ready), .init_ok(init_ok), .version(version),
    .evt_canary(evt_canary), .cnt_canary(cnt_canary), .cnt_rx_err(cnt_rx_err),
    .cnt_tx_err(cnt_tx_err), .hold_reinit(1'b0), .cnt_rearm(cnt_rearm), .cnt_txsb(cnt_txsb),
    .meas_on(sw_lvl[11]), .meas_rxcfg(meas_rxcfg), .meas_txsb(meas_txsb),
    .meas_valid(meas_valid), .meas_rec(meas_rec), .cn_log(cn_log), .cn_val(cn_val),
    .cn_fail(cn_fail), .cn_frec(cn_frec)
  );

  // ---- harness and UART printer ----
  logic             ev_push;
  logic [7:0]       ev_tag, ev_ovf;
  logic [2:0]       ev_n;
  logic [NF*24-1:0] ev_f;
  logic [15:0]      rx_ok_cnt, rx_bad_cnt, tx_cnt;
  logic [7:0]       last_rssi, mon_last, peek_val;
  logic             test_on, cont_on, mon_on;

  bu_harness #(.CLK_HZ(CLK_HZ), .N_TEST(N_TEST), .NF(NF)) u_h (
    .clk(clk), .rst_n(rst_n), .node_b(node_s[1]), .sw_prof(sw_lvl[1:0]), .sw_prof_chg(sw_chg),
    .b_test(b_rise[0]), .b_cont(b_rise[1]), .b_dump(b_rise[2]), .b_clear(b_rise[3]),
    .peek_addr(sw_lvl[10:4]), .peek_en(sw_lvl[13:12] == 2'b11),
    .cmd_valid(cmd_valid), .cmd(cmd), .cmd_ferr(cmd_ferr),
    .prof_req(prof_req), .prof_go(prof_go), .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx),
    .tx_byte(tx_byte), .tx_done(tx_done), .tx_err(tx_err), .tx_irq(tx_irq), .tx_opm(tx_opm),
    .tx_us(tx_us), .dbg_go(dbg_go), .dbg_addr(dbg_addr), .dbg_done(dbg_done), .dbg_data(dbg_data),
    .rx_bvalid(rx_bvalid), .rx_bidx(rx_bidx), .rx_bdata(rx_bdata), .rx_done(rx_done),
    .rx_len(rx_len), .rx_rssi(rx_rssi), .ready(ready), .init_ok(init_ok), .prof_cur(prof_cur),
    .chan(sw_lvl[3:2]), .version(version), .evt_canary(evt_canary), .cnt_canary(cnt_canary),
    .cnt_rx_err(cnt_rx_err), .cnt_tx_err(cnt_tx_err), .cnt_rearm(cnt_rearm), .cnt_txsb(cnt_txsb),
    .meas_on(sw_lvl[11]), .meas_rxcfg(meas_rxcfg), .meas_txsb(meas_txsb),
    .meas_valid(meas_valid), .meas_rec(meas_rec), .cn_log(cn_log), .cn_val(cn_val),
    .cn_fail(cn_fail), .cn_frec(cn_frec),
    .ev_push(ev_push), .ev_tag(ev_tag), .ev_n(ev_n), .ev_f(ev_f),
    .rx_ok_cnt(rx_ok_cnt), .rx_bad_cnt(rx_bad_cnt), .tx_cnt(tx_cnt), .last_rssi(last_rssi),
    .mon_last(mon_last), .peek_val(peek_val), .test_on(test_on), .cont_on(cont_on), .mon_on(mon_on)
  );

  bu_uart_fmt #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .DEPTH(128), .NF(NF)) u_fmt (
    .clk(clk), .rst_n(rst_n), .ev_push(ev_push), .ev_tag(ev_tag), .ev_n(ev_n), .ev_f(ev_f),
    .txd(uart_txd), .ovf(ev_ovf));

  // ---- display and LEDs ----
  logic [15:0] disp;
  always_comb begin
    case (sw_lvl[13:12])
      2'b00:   disp = {version, {2'b00, prof_cur}, node_s[1] ? 4'hB : 4'hA};
      2'b01:   disp = rx_ok_cnt;
      2'b10:   disp = {last_rssi, mon_last};
      default: disp = {1'b0, sw_lvl[10:4], peek_val};
    endcase
  end
  bu_seg7 u_seg (.clk(clk), .rst_n(rst_n), .value(disp), .dots({1'b0, 1'b1, 1'b0, 1'b0}),
                 .seg(seg), .dp(dp), .an(an));

  // pulse stretchers (~84 ms) for TX / RX activity
  logic [22:0] s_tx, s_rx;
  logic        seen_can, seen_txe;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      s_tx <= '0; s_rx <= '0; seen_can <= 1'b0; seen_txe <= 1'b0;
    end else begin
      s_tx  <= tx_done ? '1 : (s_tx  != '0 ? s_tx  - 23'd1 : '0);
      s_rx  <= rx_done ? '1 : (s_rx  != '0 ? s_rx  - 23'd1 : '0);
      if (evt_canary) seen_can <= 1'b1;
      if (tx_err)     seen_txe <= 1'b1;
    end
  end
  assign led = {node_s[1], cont_on, mon_on, test_on, sw_lvl[11], 1'b0, prof_cur, ra_dio0, seen_txe, seen_can,
                rx_bad_cnt != 16'd0, s_rx != '0, s_tx != '0, ready, init_ok};

  logic unused_ok;
  assign unused_ok = &{1'b0, b_lvl, sw_rise_unused, ev_ovf, tx_cnt,
                       sw_lvl[15:14]};

endmodule
