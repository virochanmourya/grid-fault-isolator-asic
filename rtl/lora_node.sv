// -----------------------------------------------------------------------------
// lora_node
// One pole node: SX127x controller + frame builder + parser/receive filter + protection
// FSM. Neighbour-only radio protocol, spec v0.3.
//   fprof = 0 : window and messages in FSK 50 kb/s (protection channel = chan + 4)
//   fprof = 1 : fallback, BLOCK in LoRa SF6 (channel + 4), LOCKOUT/ACK in LoRa SF7 (chan)
//   blk2x     : 2 BLOCK rounds (W = t0 + 2 n_turns slot) instead of 1
// Timing (us): t0 4000; slot 8000 (FSK) / 18000 (SF6) for skew 3 ms + turnaround 0.5 ms
// + margin 2 ms (lora_pkt_model.window_v03); backup t_bk = W + 85 000 (relay 15 + episode
// cancel 60 + margin 10 ms) + (8 - min(pos, 8)) x 50 000, pos = position from the line end
// (backup grading); fault-gone hold 20 000; relay open 15 000 (ASSUMED until measured);
// ACK delay 1000; ACK timeout 15 000 (FSK) / 60 000 (SF7); 3 retries.
// -----------------------------------------------------------------------------
module lora_node #(
  parameter int unsigned CLK_HZ        = 100_000_000,
  parameter int unsigned SPI_DIV       = 10,
  parameter int unsigned T_RST_WAIT_US = 6000,
  parameter int unsigned T_CANARY_US   = 10000
) (
  input  logic        clk,
  input  logic        rst_n,
  // radio pins
  output logic        sx_nreset,
  output logic        sx_nss,
  output logic        sx_sck,
  output logic        sx_mosi,
  input  logic        sx_miso,
  input  logic        sx_dio0,
  // configuration
  input  logic [7:0]  group,
  input  logic [7:0]  my_pole,
  input  logic [7:0]  up_pole,
  input  logic [7:0]  dn_pole,
  input  logic        dn_en,
  input  logic [3:0]  turn,
  input  logic [3:0]  n_turns,
  input  logic [3:0]  pos_from_end,      // 0 = last pole of the line (backup grading)
  input  logic [1:0]  chan,
  input  logic        fprof,
  input  logic        blk2x,
  input  logic        gross_ovr,
  input  logic        test_en,
  input  logic        loss_alt,         // demo: every other accepted protection frame is dropped
  // fault detector and relay
  input  logic        ioc_start,
  input  logic        oc_level,
  input  logic        gross,
  input  logic        open_evid,
  input  logic        rearm,
  output logic        relay_close,
  // status / events (see prot_fsm)
  output logic [2:0]  pstate,
  output logic        ev_decide,
  output logic [19:0] dec_us,
  output logic [3:0]  cause,
  output logic        blk_seen,
  output logic        ev_blk_tx,
  output logic        ev_blk_rx,
  output logic        ev_lko_tx,
  output logic        ev_lko_rx,
  output logic        ev_ack_rx,
  output logic [19:0] ack_us,
  output logic [3:0]  lko_st,
  output logic [3:0]  ack_status,
  output logic [3:0]  retries,
  output logic [19:0] w_us,
  output logic        radio_ok,
  output logic [1:0]  prof_cur,
  output logic [7:0]  rx_ok_cnt,
  output logic [7:0]  last_rssi,
  output logic [3:0]  last_drop,
  output logic [7:0]  cnt_canary,
  output logic [7:0]  cnt_rx_err
);

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam logic [15:0] SLOT_FSK_US = 16'd8000;

  // ---- derived timing ----
  logic [1:0]  prof_win, prof_msg, rounds;
  logic [15:0] slot_us, t_ack_to;
  logic [19:0] t_bk, t_bk_c, w_c;
  logic [3:0]  gpos;
  assign prof_win = fprof ? PROF_SF6 : PROF_FSK;
  assign prof_msg = fprof ? PROF_SF7 : PROF_FSK;
  assign rounds   = blk2x ? 2'd2 : 2'd1;
  assign slot_us  = fprof ? 16'(SLOT_US) : SLOT_FSK_US;
  assign t_ack_to = fprof ? 16'd60000 : 16'd15000;
  assign w_c      = 20'(T0_US) + 20'({6'b0, rounds} * {4'b0, n_turns} * {4'b0, slot_us});
  assign gpos     = (pos_from_end > 4'd8) ? 4'd8 : pos_from_end;
  assign t_bk_c   = w_c + 20'd85000 + 20'({4'd0, 4'd8 - gpos} * 20'd50000);
  always_ff @(posedge clk) begin                 // static config: keep products off the timer paths
    w_us <= w_c;
    t_bk <= t_bk_c;
  end

  // ---- radio controller ----
  logic [1:0]  p_req, c_req;
  logic        p_go, tx_go, tx_done, tx_err, rx_bvalid, rx_done, ready, init_ok, evt_canary;
  logic [5:0]  tx_len, tx_idx, rx_bidx, rx_len;
  logic [7:0]  tx_byte, rx_bdata, rx_rssi, version, cnt_tx_err, tx_irq, tx_opm, dbg_data;
  logic [17:0] tx_us;
  logic        dbg_done;
  logic        meas_valid, cn_log;             // measurement mode is bring-up only (meas_on = 0)
  logic        prot_busy;                      // protection active: radio re-init deferred
  logic [7:0]  cnt_rearm, cnt_txsb;
  logic [143:0] meas_rec;
  logic [15:0] cn_val;
  logic        cn_fail;                        // canary diagnostic record, bring-up only
  logic [47:0] cn_frec;

  assign c_req = init_ok ? p_req : prof_msg;       // boot into the message profile

  sx127x_ctl #(.CLK_HZ(CLK_HZ), .SPI_DIV(SPI_DIV), .T_RST_WAIT_US(T_RST_WAIT_US),
               .T_CANARY_US(T_CANARY_US)) u_radio (
    .clk(clk), .rst_n(rst_n),
    .sx_nreset(sx_nreset), .sx_nss(sx_nss), .sx_sck(sx_sck), .sx_mosi(sx_mosi),
    .sx_miso(sx_miso), .sx_dio0(sx_dio0),
    .prof_req(c_req), .prof_go(p_go), .chan(chan), .prof_cur(prof_cur),
    .tx_go(tx_go), .tx_len(tx_len), .tx_idx(tx_idx), .tx_byte(tx_byte), .tx_done(tx_done),
    .tx_err(tx_err), .tx_irq(tx_irq), .tx_opm(tx_opm), .tx_us(tx_us),
    .dbg_go(1'b0), .dbg_addr(7'h00), .dbg_done(dbg_done), .dbg_data(dbg_data),
    .rx_bvalid(rx_bvalid), .rx_bidx(rx_bidx), .rx_bdata(rx_bdata), .rx_done(rx_done),
    .rx_len(rx_len), .rx_rssi(rx_rssi), .ready(ready), .init_ok(init_ok), .version(version),
    .evt_canary(evt_canary), .cnt_canary(cnt_canary), .cnt_rx_err(cnt_rx_err),
    .cnt_tx_err(cnt_tx_err), .hold_reinit(prot_busy), .cnt_rearm(cnt_rearm),
    .cnt_txsb(cnt_txsb), .meas_on(1'b0), .meas_rxcfg(2'd0), .meas_txsb(1'b0), .meas_valid(meas_valid), .meas_rec(meas_rec),
    .cn_log(cn_log), .cn_val(cn_val),
    .cn_fail(cn_fail), .cn_frec(cn_frec)
  );
  assign radio_ok = init_ok;

  // ---- frame builder ----
  logic [2:0]  f_kind;
  logic        f_retx;
  logic [11:0] f_dst;
  logic [7:0]  f_seq, f_a0, f_a1, evt_id;
  logic [3:0]  f_status;
  lora_frame_tx u_ftx (
    .kind(f_kind), .flag_retx(f_retx), .group(group), .my_pole(my_pole), .dst(f_dst),
    .seq(f_seq), .a0(f_a0), .a1(f_a1), .status(f_status), .ev_code(8'h00), .ev_arg(16'h0000),
    .ev_stat(8'h00), .ev_age(16'h0000), .test_seq(16'h0000), .tx_idx(tx_idx), .tx_len(tx_len),
    .tx_byte(tx_byte));

  // ---- parser / receive filter ----
  logic        msg_valid, msg_ackreq, msg_retx, msg_dup;
  logic [4:0]  msg_type;
  logic [7:0]  msg_src_pole, msg_seq, msg_b6, msg_b7, msg_rssi;
  logic [3:0]  msg_src_sub;
  logic [15:0] msg_test_seq;
  logic [7:0][7:0] cnt_drop;
  lora_frame_rx u_frx (
    .clk(clk), .rst_n(rst_n), .rx_bvalid(rx_bvalid), .rx_bidx(rx_bidx), .rx_bdata(rx_bdata),
    .rx_done(rx_done), .rx_len(rx_len), .rx_rssi(rx_rssi), .prof_cur(prof_cur), .group(group),
    .my_pole(my_pole), .up_pole(up_pole), .dn0(dn_pole), .dn0_en(dn_en), .dn1(8'h00),
    .dn1_en(1'b0), .test_en(test_en), .msg_valid(msg_valid), .msg_type(msg_type),
    .msg_src_pole(msg_src_pole), .msg_src_sub(msg_src_sub), .msg_seq(msg_seq),
    .msg_ackreq(msg_ackreq), .msg_retx(msg_retx), .msg_dup(msg_dup), .msg_b6(msg_b6),
    .msg_b7(msg_b7), .msg_rssi(msg_rssi), .msg_test_seq(msg_test_seq), .cnt_ok(rx_ok_cnt),
    .cnt_drop(cnt_drop), .last_drop(last_drop));
  assign last_rssi = msg_rssi;

  // ---- optional loss injection (demo LOSS switch): drop every other accepted frame ----
  logic msg_ok, loss_t;
  always_ff @(posedge clk) begin
    if (!rst_n) loss_t <= 1'b0;
    else if (msg_valid && loss_alt) loss_t <= !loss_t;
  end
  assign msg_ok = msg_valid && !(loss_alt && !loss_t);

  // ---- protection ----
  prot_fsm #(.CLK_HZ(CLK_HZ)) u_prot (
    .clk(clk), .rst_n(rst_n),
    .up_pole(up_pole), .dn_pole(dn_pole), .dn_en(dn_en), .turn(turn), .n_turns(n_turns),
    .rounds(rounds), .t0_us(16'(T0_US)), .slot_us(slot_us), .t_bk_us(t_bk),
    .t_drop_us(16'd20000), .t_open_us(16'd15000), .t_ack_to_us(t_ack_to), .t_ack_dly_us(16'd1000),
    .n_retry(4'd3), .gross_ovr(gross_ovr), .prof_win(prof_win), .prof_msg(prof_msg),
    .ioc_start(ioc_start), .oc_level(oc_level), .gross(gross), .open_evid(open_evid),
    .rearm(rearm), .relay_close(relay_close),
    .prof_req(p_req), .prof_go(p_go), .prof_cur(prof_cur), .radio_ready(ready),
    .tx_go(tx_go), .tx_done(tx_done), .tx_err(tx_err),
    .f_kind(f_kind), .f_retx(f_retx), .f_dst(f_dst), .f_seq(f_seq), .f_a0(f_a0), .f_a1(f_a1),
    .f_status(f_status),
    .msg_valid(msg_ok), .msg_type(msg_type), .msg_seq(msg_seq), .msg_dup(msg_dup),
    .msg_b6(msg_b6), .msg_b7(msg_b7),
    .state(pstate), .ev_decide(ev_decide), .dec_us(dec_us), .cause(cause), .blk_seen(blk_seen),
    .ev_blk_tx(ev_blk_tx), .ev_blk_rx(ev_blk_rx), .ev_lko_tx(ev_lko_tx), .ev_lko_rx(ev_lko_rx),
    .ev_ack_rx(ev_ack_rx), .ack_us(ack_us), .lko_st(lko_st), .ack_status(ack_status),
    .evt_id(evt_id), .retries(retries), .busy(prot_busy));

  logic unused_ok;
  assign unused_ok = &{1'b0, version, cnt_tx_err, tx_irq, tx_opm, dbg_data, tx_us, dbg_done,
                       msg_ackreq, msg_retx, msg_src_pole, msg_src_sub, msg_test_seq, cnt_drop,
                       evt_canary, evt_id, tx_err, meas_valid, meas_rec, cn_log, cn_val, cn_fail, cn_frec,
                       cnt_rearm, cnt_txsb};

endmodule
