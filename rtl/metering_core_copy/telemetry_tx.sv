// -----------------------------------------------------------------------------
// telemetry_tx
// Builds the ESP32 packets byte by byte for uart_tx (SPEC 5.2, 11 D14):
//   telemetry (44 bytes): at the first window end after every TEL_INT_MS ms, on
//     CMD.TEL_NOW, and on a trip (event bit); one request pending at most,
//     requests merge and their event bits OR; the whole packet is a snapshot
//     taken when its first byte starts (REQ-27), TSEQ +1 per packet
//   reply (9 bytes): one per command from reg_file, queued (up to REP_DEPTH),
//     sent before a pending telemetry packet
// A request waits SETTLE clocks before it is served, so the trip FSM has settled
// after the event that raised it (D5: FSM, then telemetry). The interval check
// uses the state at the frame's arrival, not at the end of its processing, so it
// does not depend on the clock (same as the model). Clip flags are
// sticky until a telemetry snapshot. status_word = bytes 28-31 for the STATUS
// register (event bit 0).
//
// Parameters : REP_DEPTH  reply queue (default 4)
// Ports      : clk, rst_n          in  1
//              tick_ms, tel_int_ms in  1/16
//              sample_valid        in  1    frame accepted (interval decision point)
//              win_valid, trip_evt, tel_now  in 1   request sources
//              rep_valid, rep_addr, rep_status, rep_data   in   reply from reg_file
//              rms_w, p, s, e_int  in       window values, energy integer part
//              fault_active, latch, first_fault, rc, ovr_flag  in  fault bytes 28-30
//              relay_closed, demo_k, link_ok, e_sat, state     in  status bytes 31-32
//              smp_valid, clip     in  1/3  per-sample clip flags
//              frames_ok, dropped, crc_err, framing_err        in  counters
//              tx_ready            in  1    from uart_tx
//              tx_start, tx_data   out 1/8  to uart_tx
//              status_word         out 32   telemetry bytes 28-31, event 0
// Latency    : first byte SETTLE+1 cycles after a request when idle
// Implements : REQ-11, REQ-26, REQ-27, REQ-28
// -----------------------------------------------------------------------------
module telemetry_tx #(
  parameter int unsigned REP_DEPTH = 4
) (
  input  logic                                          clk,
  input  logic                                          rst_n,
  input  logic                                          tick_ms,
  input  logic [mc_pkg::W_TEL_INT_MS-1:0]               tel_int_ms,
  input  logic                                          sample_valid,
  input  logic                                          win_valid,
  input  logic                                          trip_evt,
  input  logic                                          tel_now,
  input  logic                                          rep_valid,
  input  logic [mc_pkg::ADDR_W-1:0]                     rep_addr,
  input  logic [7:0]                                    rep_status,
  input  logic [mc_pkg::DATA_W-1:0]                     rep_data,
  input  logic [mc_pkg::N_CH-1:0][mc_pkg::RMS_W-1:0]    rms_w,
  input  logic signed [mc_pkg::P_W-1:0]                 p,
  input  logic [mc_pkg::S_W-1:0]                        s,
  input  logic signed [mc_pkg::E_W-mc_pkg::E_FRAC-1:0]  e_int,
  input  logic [mc_pkg::N_FAULT-1:0]                    fault_active,
  input  logic [mc_pkg::N_FAULT-1:0]                    latch,
  input  logic [2:0]                                    first_fault,
  input  logic [mc_pkg::RC_W-1:0]                       rc,
  input  logic                                          ovr_flag,
  input  logic                                          relay_closed,
  input  logic [mc_pkg::W_DEMO_K-1:0]                   demo_k,
  input  logic                                          link_ok,
  input  logic                                          e_sat,
  input  logic [2:0]                                    state,
  input  logic                                          smp_valid,
  input  logic [mc_pkg::N_CH-1:0]                       clip,
  input  logic [mc_pkg::W_CNT32-1:0]                    frames_ok,
  input  logic [mc_pkg::W_CNT16-1:0]                    dropped,
  input  logic [mc_pkg::W_CNT16-1:0]                    crc_err,
  input  logic [mc_pkg::W_CNT16-1:0]                    framing_err,
  input  logic                                          tx_ready,
  output logic                                          tx_start,
  output logic [7:0]                                    tx_data,
  output logic [mc_pkg::DATA_W-1:0]                     status_word
);

  localparam int unsigned TEL_LEN   = mc_pkg::TEL_LEN;
  localparam int unsigned REPLY_LEN = mc_pkg::REPLY_LEN;
  localparam int unsigned SETTLE    = 4;
  localparam int unsigned QW        = $clog2(REP_DEPTH);
  localparam int unsigned TW        = mc_pkg::W_TEL_INT_MS;
  localparam logic [TW-1:0] T_ONE   = TW'(1);

  // ---- status bytes 28-31 (shared with the STATUS register) ---------------------------
  logic [mc_pkg::N_CH-1:0] clip_q;                           // sticky until a snapshot
  logic [7:0]              b28, b29, b30, b31;

  assign b28 = {1'b0, fault_active};
  assign b29 = {1'b0, latch};
  assign b30 = {rc, ovr_flag, first_fault};                  // [2:0] first, [3] OVR, [7:4] rc
  assign b31 = {1'b0, e_sat, clip_q[mc_pkg::CH_IB], clip_q[mc_pkg::CH_IA], clip_q[mc_pkg::CH_V],
                link_ok, (demo_k > 16'd1), relay_closed};   // [7] event set per packet
  assign status_word = {b28, b29, b30, b31};

  // ---- requests -------------------------------------------------------------------------
  logic [TW-1:0]      ms_cnt_q;
  logic               due_q;                                 // interval elapsed (ms ticks)
  logic               due_frame_q;                           // ... before the current frame arrived
  logic               tel_req_q, tel_evt_q;
  logic [SETTLE-1:0]  settle_q;                              // newest request travels through
  logic [7:0]         tseq_q;

  // reply queue
  logic [REP_DEPTH-1:0][47:0] rq_q;                          // {addr, status, data}
  logic [QW:0]                rq_n_q;
  logic [QW-1:0]              rq_last;                       // slot of the newest entry

  assign rq_last = rq_n_q[QW-1:0] - QW'(1);

  // transmitter
  typedef enum logic [1:0] {TX_IDLE, TX_TEL, TX_REP} tx_t;
  tx_t              tx_q;
  logic [5:0]       idx_q;                                   // byte index in the packet
  logic [7:0]       crc_q;
  logic [TEL_LEN-1:0][7:0]   pkt, snap_q;                    // telemetry bytes (last = CRC slot)
  logic [REPLY_LEN-1:0][7:0] rep_q;
  logic             start_tel, start_rep, byte_go, last;
  logic [7:0]       cur;
  logic [39:0]      p40, s40;
  logic [47:0]      e48;

  assign p40 = 40'(p);                                       // s40
  assign s40 = 40'(s);                                       // u40
  assign e48 = 48'(e_int);                                   // s48 integer mWh (D4)

  // telemetry packet from the live values (SPEC 5.2); latched whole at its start
  always_comb begin
    pkt     = '0;
    pkt[0]  = mc_pkg::PKT_SYNC;
    pkt[1]  = mc_pkg::PKT_TEL;
    pkt[2]  = tseq_q;
    for (int ch = 0; ch < mc_pkg::N_CH; ch++) begin
      pkt[3 + 3 * ch] = {4'b0000, rms_w[ch][19:16]};
      pkt[4 + 3 * ch] = rms_w[ch][15:8];
      pkt[5 + 3 * ch] = rms_w[ch][7:0];
    end
    for (int k = 0; k < 5; k++) begin
      pkt[12 + k] = p40[8 * (4 - k) +: 8];
      pkt[17 + k] = s40[8 * (4 - k) +: 8];
    end
    for (int k = 0; k < 6; k++) pkt[22 + k] = e48[8 * (5 - k) +: 8];
    pkt[28] = b28;
    pkt[29] = b29;
    pkt[30] = b30;
    pkt[31] = {tel_evt_q, b31[6:0]};
    pkt[32] = {4'(mc_pkg::FRAME_VER), 1'b0, state};
    for (int k = 0; k < 4; k++) pkt[33 + k] = frames_ok[8 * (3 - k) +: 8];
    pkt[37] = dropped[15:8];
    pkt[38] = dropped[7:0];
    pkt[39] = crc_err[15:8];
    pkt[40] = crc_err[7:0];
    pkt[41] = framing_err[15:8];
    pkt[42] = framing_err[7:0];
  end

  assign start_tel = (tx_q == TX_IDLE) && tel_req_q && (settle_q == '0) && (rq_n_q == '0) && tx_ready;
  assign start_rep = (tx_q == TX_IDLE) && (rq_n_q != '0) && (settle_q == '0) && tx_ready;
  assign byte_go   = (tx_q != TX_IDLE) && tx_ready;
  assign last      = (tx_q == TX_TEL) ? (idx_q == 6'(TEL_LEN - 1)) : (idx_q == 6'(REPLY_LEN - 1));
  assign cur       = last ? crc_q : ((tx_q == TX_TEL) ? snap_q[idx_q] : rep_q[idx_q[3:0]]);
  assign tx_start  = byte_go;
  assign tx_data   = cur;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      clip_q    <= '0;
      ms_cnt_q  <= '0;
      due_q     <= 1'b0;
      due_frame_q <= 1'b0;
      tel_req_q <= 1'b0;
      tel_evt_q <= 1'b0;
      settle_q  <= '0;
      tseq_q    <= '0;
      rq_q      <= '0;
      rq_n_q    <= '0;
      tx_q      <= TX_IDLE;
      idx_q     <= '0;
      crc_q     <= mc_pkg::CRC8_INIT;
      snap_q    <= '0;
      rep_q     <= '0;
    end else begin
      // requests; each one restarts the settle delay
      settle_q <= {settle_q[SETTLE-2:0], 1'b0};
      if ((win_valid && due_frame_q) || trip_evt || tel_now || rep_valid) settle_q <= '1;
      if ((win_valid && due_frame_q) || trip_evt || tel_now) tel_req_q <= 1'b1;
      if (trip_evt) tel_evt_q <= 1'b1;
      // first window end whose frame arrived after the interval elapsed
      if (sample_valid) begin
        due_frame_q <= due_frame_q | due_q;
        due_q       <= 1'b0;
      end
      if (win_valid && due_frame_q) due_frame_q <= 1'b0;
      // interval timer (D14): due every TEL_INT_MS ticks, 0 = off (a tick wins over the clear)
      if (tick_ms) begin
        if (tel_int_ms == '0) begin
          ms_cnt_q <= '0;
        end else if (ms_cnt_q + T_ONE >= tel_int_ms) begin
          ms_cnt_q <= '0;
          due_q    <= 1'b1;
        end else begin
          ms_cnt_q <= ms_cnt_q + T_ONE;
        end
      end
      if (smp_valid) clip_q <= clip_q | clip;
      // reply queue: push from reg_file, pop when a reply starts
      if (rep_valid && !start_rep) begin
        rq_q[rq_n_q[QW-1:0]] <= {rep_addr, rep_status, rep_data};
        rq_n_q <= rq_n_q + 1'b1;
      end else if (start_rep) begin
        for (int i = 0; i < REP_DEPTH - 1; i++) rq_q[i] <= rq_q[i + 1];
        if (rep_valid) rq_q[rq_last] <= {rep_addr, rep_status, rep_data};
        else           rq_n_q <= rq_n_q - 1'b1;
      end
      // transmitter
      if (start_tel) begin
        snap_q    <= pkt;
        tseq_q    <= tseq_q + 8'd1;
        tel_req_q <= 1'b0;
        tel_evt_q <= 1'b0;
        clip_q    <= smp_valid ? clip : '0;                    // D14: sticky until a snapshot
        tx_q      <= TX_TEL;
        idx_q     <= '0;
        crc_q     <= mc_pkg::CRC8_INIT;
      end else if (start_rep) begin
        rep_q <= {8'h00, rq_q[0][7:0], rq_q[0][15:8], rq_q[0][23:16], rq_q[0][31:24],
                  rq_q[0][39:32], rq_q[0][47:40], mc_pkg::PKT_REPLY, mc_pkg::PKT_SYNC};
        tx_q  <= TX_REP;
        idx_q <= '0;
        crc_q <= mc_pkg::CRC8_INIT;
      end else if (byte_go) begin
        crc_q <= mc_pkg::crc8(crc_q, cur);
        idx_q <= idx_q + 6'd1;
        if (last) tx_q <= TX_IDLE;
      end
    end
  end

`ifndef SYNTHESIS
  a_rep_overflow: assert property (@(posedge clk) disable iff (!rst_n)
    rep_valid && !start_rep |-> rq_n_q < (QW + 1)'(REP_DEPTH))
    else $error("telemetry_tx: reply queue full, reply lost");                       // REQ-28
`endif

endmodule
