// -----------------------------------------------------------------------------
// bu_harness  (bring-up harness for two Basys 3 + Ra-02 boards, no CPU, no ESP32)
// Drives one sx127x_ctl and reports everything as UART event lines (bu_uart_fmt):
//   V ver init prof node chan {canary,rxerr,txerr}   status (after init, on 'S')
//   R addr value                                     register read-back (after init, after
//                                                    every profile switch, on 'D'): 0x01..0x42
//   P prof us                                        profile switch done, prof_go -> ready (us)
//   T seq err irqflags opmode tx_us                  each test frame: flags/opmode when DIO0 rose,
//                                                    TX command -> DIO0 time (us)
//   X seq rssi len ok src                            each received frame (ok = payload check)
//   Q min max avg n prof                             live RSSI (LoRa RegRssiValue 0x1B,
//                                                    FSK RegRssiValue 0x11), MON_N samples
//   E tx_done tx_err rx_ok rx_bad ctl_rx_err prof    end of a test / continuous run
//   K canary_count                                   radio re-initialised by the canary
//   M f0..f5                                         measurement mode (SW11): one FSK RX entry,
//                                                    sx127x_ctl meas_rec (see there)
//   N opmode paconfig                                measurement mode: canary mismatch (no reset)
//   C rules {opmode,rssi} same int_us rx_us tx_us    every failed canary check (sx127x_ctl cn_frec):
//                                                    rules = {re-init, loss, OpMode, RSSI range,
//                                                    RSSI identical}, same = identical-RSSI count,
//                                                    int_us = time since the previous check,
//                                                    rx_us / tx_us = time since the last rx_done /
//                                                    tx_done (us, 24-bit wrap)
//   W src val prof t_us can_us                       profile switch REQUEST (diagnostic): src 1 =
//                                                    profile/channel switch input changed (val =
//                                                    SW3:0), 2 = UART command byte (val = byte);
//                                                    prof = requested profile; t_us = us_free;
//                                                    can_us = us since the last canary re-init
//   U old new pend init t_us can_us                  radio profile changed (prof_cur): pend = a
//                                                    W request was pending, init = init_ok
//   G byte ferr t_us                                 UART byte that is not a command, or a framing
//                                                    error (ferr = 1)
//   V ... node field = {echo_on, meas_txsb, meas_rxcfg, meas_on, node_b},
//         chan field = {canary RX re-sends, FSK TX Standby re-writes, 6'b0, chan}
//   commands a / b / c (measurement mode A/B test): RegRxConfig RxTrigger 110 / 000 / 001 from the
//   next profile load; n / o: after PacketSent go TX -> RX directly / TX -> Standby -> RX (meas mode)
// Turnaround test: 'e' toggles echo mode. A board in echo mode answers every good test frame from the
//   other pole (not SF6) with the same frame (its own pole byte, the received seq) d us after rx_done;
//   d by command f g h i j k l m = 0, 250, 500, 750, 1000, 1500, 2000, 3000 us.
//   Y seq us        (sender) echo of its own last test frame received: own PacketSent -> echo rx_done
//   Z seq d_us tx_us (echo board) echo sent: rx_done -> tx_go actually waited, TX cmd -> PacketSent
// Commands (UART byte or button): T test (N_TEST frames, fixed period per profile),
//   C continuous TX on/off, M RSSI monitor on/off, D register dump, S status,
//   R clear counters, 0/1/2 profile SF7/FSK/SF6 (also from the profile switches).
// Test frame (16 B, v0.2 TEST type 0x1F): F8 21 <pole> 0F FF seqL seqH seqL p0..p7,
//   pk = (seqL + 59 k) ^ A5; pole = 1 (node A) / 2 (node B). In SF6 (implicit, PL 3):
//   F8 seqL seqL^5A.
// -----------------------------------------------------------------------------
module bu_harness #(
  parameter int unsigned CLK_HZ = 100_000_000,
  parameter int unsigned N_TEST = 200,
  parameter int unsigned MON_MS = 10,
  parameter int unsigned NF     = 6
) (
  input  logic             clk,
  input  logic             rst_n,
  input  logic             node_b,
  input  logic [1:0]       sw_prof,
  input  logic             sw_prof_chg,
  input  logic             b_test,
  input  logic             b_cont,
  input  logic             b_dump,
  input  logic             b_clear,
  input  logic [6:0]       peek_addr,
  input  logic             peek_en,
  input  logic             cmd_valid,
  input  logic [7:0]       cmd,
  input  logic             cmd_ferr,
  output logic [1:0]       prof_req,
  output logic             prof_go,
  output logic             tx_go,
  output logic [5:0]       tx_len,
  input  logic [5:0]       tx_idx,
  output logic [7:0]       tx_byte,
  input  logic             tx_done,
  input  logic             tx_err,
  input  logic [7:0]       tx_irq,
  input  logic [7:0]       tx_opm,
  input  logic [17:0]      tx_us,
  output logic             dbg_go,
  output logic [6:0]       dbg_addr,
  input  logic             dbg_done,
  input  logic [7:0]       dbg_data,
  input  logic             rx_bvalid,
  input  logic [5:0]       rx_bidx,
  input  logic [7:0]       rx_bdata,
  input  logic             rx_done,
  input  logic [5:0]       rx_len,
  input  logic [7:0]       rx_rssi,
  input  logic             ready,
  input  logic             init_ok,
  input  logic [1:0]       prof_cur,
  input  logic [1:0]       chan,
  input  logic [7:0]       version,
  input  logic             evt_canary,
  input  logic [7:0]       cnt_canary,
  input  logic [7:0]       cnt_rx_err,
  input  logic [7:0]       cnt_tx_err,
  input  logic [7:0]       cnt_rearm,
  input  logic [7:0]       cnt_txsb,
  input  logic             meas_on,
  output logic [1:0]       meas_rxcfg,
  output logic             meas_txsb,
  input  logic             meas_valid,
  input  logic [143:0]     meas_rec,
  input  logic             cn_log,
  input  logic [15:0]      cn_val,
  input  logic             cn_fail,
  input  logic [47:0]      cn_frec,
  output logic             ev_push,
  output logic [7:0]       ev_tag,
  output logic [2:0]       ev_n,
  output logic [NF*24-1:0] ev_f,
  output logic [15:0]      rx_ok_cnt,
  output logic [15:0]      rx_bad_cnt,
  output logic [15:0]      tx_cnt,
  output logic [7:0]       last_rssi,
  output logic [7:0]       mon_last,
  output logic [7:0]       peek_val,
  output logic             test_on,
  output logic             cont_on,
  output logic             mon_on
);

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam int unsigned US_DIV = CLK_HZ / 1_000_000;
  localparam int unsigned UW     = $clog2(US_DIV);
  localparam int unsigned MON_N  = 128;                 // RSSI samples per Q line (avg = sum >> 7)
  localparam logic [6:0]  DUMP_LAST = 7'h42;

  // ---- time base ----
  logic [UW-1:0] us_div;
  logic [9:0]    ms_div;
  logic          tick_ms;
  logic [23:0]   us_free;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      us_div <= '0; ms_div <= '0; tick_ms <= 1'b0; us_free <= '0;
    end else begin
      tick_ms <= 1'b0;
      if (us_div == UW'(US_DIV - 1)) begin
        us_div <= '0; us_free <= us_free + 24'd1;
        if (ms_div == 10'd999) begin ms_div <= '0; tick_ms <= 1'b1; end
        else ms_div <= ms_div + 10'd1;
      end else begin
        us_div <= us_div + UW'(1);
      end
    end
  end

  // ---- command decode (UART byte or button) ----
  logic c_test, c_cont, c_mon, c_dump, c_stat, c_clear, c_prof, cmd_known;
  logic [1:0] c_prof_v;
  always_comb begin
    c_test  = b_test  || (cmd_valid && cmd == "T");
    c_cont  = b_cont  || (cmd_valid && cmd == "C");
    c_mon   =            (cmd_valid && cmd == "M");
    c_dump  = b_dump  || (cmd_valid && cmd == "D");
    c_stat  =            (cmd_valid && cmd == "S");
    c_clear = b_clear || (cmd_valid && cmd == "R");
    c_prof  = sw_prof_chg || (cmd_valid && (cmd == "0" || cmd == "1" || cmd == "2"));
    if (cmd_valid && cmd == "1")      c_prof_v = PROF_FSK;
    else if (cmd_valid && cmd == "2") c_prof_v = PROF_SF6;
    else if (cmd_valid && cmd == "0") c_prof_v = PROF_SF7;
    else                              c_prof_v = (sw_prof == 2'b11) ? PROF_SF7 : sw_prof;
    cmd_known = (cmd == "T") || (cmd == "C") || (cmd == "M") || (cmd == "D") || (cmd == "S") ||
                (cmd == "R") || (cmd == "0") || (cmd == "1") || (cmd == "2") || (cmd == "n") ||
                (cmd == "o") || (cmd >= "a" && cmd <= "c") || (cmd >= "e" && cmd <= "m");
  end

  // ---- test frame generator ----
  logic [15:0] seq;
  logic        sf6;
  assign sf6    = (prof_cur == PROF_SF6);
  assign tx_len = sf6 ? 6'd3 : 6'd16;

  function automatic logic [7:0] pat(input logic [7:0] s, input logic [2:0] k);
    pat = (s + ({5'b0, k} * 8'd59)) ^ 8'hA5;
  endfunction

  logic        echo_on, echo_arm, echo_tx;
  logic [15:0] echo_seq;
  logic [11:0] echo_d;
  logic [15:0] fseq;
  assign fseq = echo_tx ? echo_seq : seq;
  always_comb begin
    tx_byte = 8'h00;
    if (sf6) begin
      case (tx_idx)
        6'd0:    tx_byte = 8'hF8;
        6'd1:    tx_byte = fseq[7:0];
        6'd2:    tx_byte = fseq[7:0] ^ 8'h5A;
        default: tx_byte = 8'h00;
      endcase
    end else begin
      case (tx_idx)
        6'd0:    tx_byte = 8'hF8;
        6'd1:    tx_byte = 8'h21;
        6'd2:    tx_byte = node_b ? 8'h02 : 8'h01;
        6'd3:    tx_byte = 8'h0F;
        6'd4:    tx_byte = 8'hFF;
        6'd5:    tx_byte = fseq[7:0];
        6'd6:    tx_byte = fseq[15:8];
        6'd7:    tx_byte = fseq[7:0];
        default: tx_byte = (tx_idx < 6'd16) ? pat(fseq[7:0], tx_idx[2:0]) : 8'h00;
      endcase
    end
  end

  // ---- receive check ----
  logic [7:0] rb [16];
  always_ff @(posedge clk) begin
    if (rx_bvalid && rx_bidx < 6'd16) rb[rx_bidx[3:0]] <= rx_bdata;
  end
  logic        rx_ok_now;
  logic [15:0] rx_seq_now;
  logic [7:0]  rx_src_now;
  always_comb begin
    logic pok;
    pok = 1'b1;
    for (int k = 0; k < 8; k++) if (rb[8 + k] != pat(rb[5], 3'(k))) pok = 1'b0;
    if (sf6) begin
      rx_ok_now  = (rx_len == 6'd3) && (rb[0] == 8'hF8) && (rb[2] == (rb[1] ^ 8'h5A));
      rx_seq_now = {8'h00, rb[1]};
      rx_src_now = 8'h00;
    end else begin
      rx_ok_now  = (rx_len == 6'd16) && (rb[0] == 8'hF8) && (rb[1] == 8'h21) && (rb[3] == 8'h0F) &&
                   (rb[4] == 8'hFF) && (rb[5] == rb[7]) && pok;
      rx_seq_now = {rb[6], rb[5]};
      rx_src_now = rb[2];
    end
  end

  // ---- pending events ----
  logic        pV, pR, pP, pT, pX, pQ, pE, pK, pM, pN, pY, pZ, pC;
  logic [47:0] eC;
  logic        pW, pU, pG, eW_src, eG_ferr, eU_pend, eU_init;
  logic [7:0]  eW_val, eG_b;
  logic [1:0]  eW_p, eU_old, eU_new, prof_q;
  logic [23:0] eW_t, eW_c, eU_t, eU_c, eG_t, t_can;
  logic [23:0] eC_rx, eC_tx, t_arx, t_atx;
  logic [15:0] eY_s, eZ_s;
  logic [23:0] eY_us, eZ_d, t_txd, t_rxd, t_go;
  logic [17:0] eZ_tx;
  logic [143:0] eM;
  logic [15:0] eN;
  logic [6:0]  eR_a;  logic [7:0] eR_d;
  logic [1:0]  eP_p;  logic [23:0] eP_us;
  logic [15:0] eT_s;  logic eT_err; logic [7:0] eT_irq, eT_opm; logic [17:0] eT_us;
  logic [15:0] eX_s;  logic [7:0] eX_rssi, eX_src; logic [5:0] eX_len; logic eX_ok;
  logic [7:0]  eQ_min, eQ_max, eQ_avg;
  logic [15:0] tx_err_cnt;

  // ---- debug-read arbiter: dump > monitor > peek ----
  logic       dump_on, mon_req, peek_req, dbg_busy;
  logic [1:0] dbg_src;                  // 0 dump, 1 monitor, 2 peek
  logic [6:0] dump_addr;
  logic [7:0] mon_min, mon_max;
  logic [14:0] mon_sum;
  logic [7:0] mon_cnt;
  logic [3:0] mon_div_ms;
  logic [6:0] peek_div_ms;

  // ---- TX scheduler ----
  logic        inflight;
  logic [15:0] n_left;
  logic [7:0]  per_ms, per_cnt;
  logic        sw_meas, init_q;
  logic [23:0] sw_t0;

  always_comb begin
    case (prof_cur)
      PROF_FSK: per_ms = 8'd20;
      PROF_SF6: per_ms = 8'd40;
      default:  per_ms = 8'd100;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      prof_req <= PROF_SF7; prof_go <= 1'b0; tx_go <= 1'b0; dbg_go <= 1'b0; dbg_addr <= '0;
      seq <= '0; inflight <= 1'b0; n_left <= '0; per_cnt <= '0; test_on <= 1'b0; cont_on <= 1'b0;
      mon_on <= 1'b0; rx_ok_cnt <= '0; rx_bad_cnt <= '0; tx_cnt <= '0; tx_err_cnt <= '0;
      last_rssi <= '0; mon_last <= '0; peek_val <= '0;
      pV <= 1'b0; pR <= 1'b0; pP <= 1'b0; pT <= 1'b0; pX <= 1'b0; pQ <= 1'b0; pE <= 1'b0; pK <= 1'b0;
      pM <= 1'b0; pN <= 1'b0; eM <= '0; eN <= '0; pC <= 1'b0; eC <= '0; eC_rx <= '0; eC_tx <= '0;
      t_arx <= '0; t_atx <= '0;
      pW <= 1'b0; pU <= 1'b0; pG <= 1'b0; eW_src <= 1'b0; eG_ferr <= 1'b0; eU_pend <= 1'b0; eU_init <= 1'b0;
      eW_val <= '0; eG_b <= '0; eW_p <= '0; eU_old <= '0; eU_new <= '0; prof_q <= '0;
      eW_t <= '0; eW_c <= '0; eU_t <= '0; eU_c <= '0; eG_t <= '0; t_can <= '0; meas_rxcfg <= '0; meas_txsb <= 1'b0;
      pY <= 1'b0; pZ <= 1'b0; eY_s <= '0; eZ_s <= '0; eY_us <= '0; eZ_d <= '0; eZ_tx <= '0;
      t_txd <= '0; t_rxd <= '0; t_go <= '0;
      echo_on <= 1'b0; echo_arm <= 1'b0; echo_tx <= 1'b0; echo_seq <= '0; echo_d <= '0;
      eR_a <= '0; eR_d <= '0; eP_p <= '0; eP_us <= '0; eT_s <= '0; eT_err <= 1'b0; eT_irq <= '0;
      eT_opm <= '0; eT_us <= '0; eX_s <= '0; eX_rssi <= '0; eX_src <= '0; eX_len <= '0; eX_ok <= 1'b0;
      eQ_min <= '0; eQ_max <= '0; eQ_avg <= '0;
      dump_on <= 1'b0; mon_req <= 1'b0; peek_req <= 1'b0; dbg_busy <= 1'b0; dbg_src <= '0;
      dump_addr <= 7'h01; mon_min <= 8'hFF; mon_max <= '0; mon_sum <= '0; mon_cnt <= '0;
      mon_div_ms <= '0; peek_div_ms <= '0; sw_meas <= 1'b0; sw_t0 <= '0; init_q <= 1'b0;
    end else begin
      prof_go <= 1'b0; tx_go <= 1'b0; dbg_go <= 1'b0;

      // init: status line and register read-back
      init_q <= init_ok;
      if (init_ok && !init_q) begin pV <= 1'b1; dump_on <= 1'b1; dump_addr <= 7'h01; end
      if (evt_canary) pK <= 1'b1;
      if (meas_valid) begin pM <= 1'b1; eM <= meas_rec; end
      if (cn_log)     begin pN <= 1'b1; eN <= cn_val; end
      if (rx_done)    t_arx <= us_free;
      if (tx_done)    t_atx <= us_free;
      // profile-switch diagnostic (W / U / G lines)
      if (evt_canary) t_can <= us_free;
      if (c_prof) begin
        pW <= 1'b1; eW_src <= !sw_prof_chg; eW_val <= sw_prof_chg ? {4'b0, chan, sw_prof} : cmd;
        eW_p <= c_prof_v; eW_t <= us_free; eW_c <= us_free - t_can;
      end
      prof_q <= prof_cur;
      if (prof_cur != prof_q) begin
        pU <= 1'b1; eU_old <= prof_q; eU_new <= prof_cur; eU_pend <= sw_meas; eU_init <= init_ok;
        eU_t <= us_free; eU_c <= us_free - t_can;
      end
      if ((cmd_valid && !cmd_known) || cmd_ferr) begin
        pG <= 1'b1; eG_b <= cmd; eG_ferr <= cmd_ferr; eG_t <= us_free;
      end
      if (cn_fail)    begin pC <= 1'b1; eC <= cn_frec; eC_rx <= us_free - t_arx; eC_tx <= us_free - t_atx; end
      if (cmd_valid && cmd == "a") meas_rxcfg <= 2'd0;
      if (cmd_valid && cmd == "b") meas_rxcfg <= 2'd1;
      if (cmd_valid && cmd == "c") meas_rxcfg <= 2'd2;
      if (cmd_valid && cmd == "n") meas_txsb <= 1'b0;
      if (cmd_valid && cmd == "o") meas_txsb <= 1'b1;
      if (cmd_valid && cmd == "e") echo_on <= !echo_on;
      if (cmd_valid) begin
        case (cmd)
          "f": echo_d <= 12'd0;    "g": echo_d <= 12'd250;  "h": echo_d <= 12'd500;  "i": echo_d <= 12'd750;
          "j": echo_d <= 12'd1000; "k": echo_d <= 12'd1500; "l": echo_d <= 12'd2000; "m": echo_d <= 12'd3000;
          default: ;
        endcase
      end
      if (c_stat) pV <= 1'b1;
      if (c_dump && !dump_on) begin dump_on <= 1'b1; dump_addr <= 7'h01; end

      // profile switch (timed), then read-back
      if (c_prof) begin
        prof_req <= c_prof_v; prof_go <= 1'b1; sw_meas <= 1'b1; sw_t0 <= us_free;
      end else if (sw_meas && ready && prof_cur == prof_req) begin
        sw_meas <= 1'b0; pP <= 1'b1; eP_p <= prof_cur; eP_us <= us_free - sw_t0;
        dump_on <= 1'b1; dump_addr <= 7'h01;
      end

      // counters
      if (c_clear) begin
        rx_ok_cnt <= '0; rx_bad_cnt <= '0; tx_cnt <= '0; tx_err_cnt <= '0; seq <= '0;
      end

      // test / continuous TX
      if (c_test && !test_on && !cont_on) begin
        test_on <= 1'b1; n_left <= 16'(N_TEST); per_cnt <= '0;
      end
      if (c_cont && !test_on) begin
        cont_on <= !cont_on;
        if (cont_on) pE <= 1'b1;                        // stopping: summary line
      end
      if (tick_ms && per_cnt != 8'hFF) per_cnt <= per_cnt + 8'd1;
      if (echo_arm && !inflight && ready && !sw_meas && (us_free - t_rxd) >= {12'd0, echo_d}) begin
        tx_go <= 1'b1; inflight <= 1'b1; echo_arm <= 1'b0; echo_tx <= 1'b1; t_go <= us_free;
      end else if (!inflight && ready && !sw_meas && !echo_arm &&
          ((test_on && n_left != 16'd0 && per_cnt >= per_ms) || cont_on)) begin
        tx_go <= 1'b1; inflight <= 1'b1; per_cnt <= '0;
        if (test_on) n_left <= n_left - 16'd1;
      end
      if ((tx_done || tx_err) && echo_tx) begin
        inflight <= 1'b0; echo_tx <= 1'b0;
        pZ <= 1'b1; eZ_s <= echo_seq; eZ_d <= t_go - t_rxd; eZ_tx <= tx_err ? 18'h3FFFF : tx_us;
      end else if (tx_done || tx_err) begin
        inflight <= 1'b0;
        if (tx_done) t_txd <= us_free;
        if (tx_done) tx_cnt <= tx_cnt + 16'd1; else tx_err_cnt <= tx_err_cnt + 16'd1;
        if (test_on) begin
          pT <= 1'b1; eT_s <= seq; eT_err <= tx_err; eT_irq <= tx_irq; eT_opm <= tx_opm; eT_us <= tx_us;
          if (n_left == 16'd0) begin test_on <= 1'b0; pE <= 1'b1; end
        end
        seq <= seq + 16'd1;
      end

      // receive
      if (rx_done) begin
        last_rssi <= rx_rssi;
        if (rx_ok_now) rx_ok_cnt <= rx_ok_cnt + 16'd1; else rx_bad_cnt <= rx_bad_cnt + 16'd1;
        if (!cont_on) begin
          pX <= 1'b1; eX_s <= rx_seq_now; eX_rssi <= rx_rssi; eX_len <= rx_len; eX_ok <= rx_ok_now;
          eX_src <= rx_src_now;
        end
        if (echo_on && rx_ok_now && !sf6 && rx_src_now != (node_b ? 8'h02 : 8'h01) && !echo_tx) begin
          echo_arm <= 1'b1; echo_seq <= rx_seq_now; t_rxd <= us_free;
        end
        if (!echo_on && rx_ok_now && !sf6 && rx_src_now != (node_b ? 8'h02 : 8'h01) &&
            rx_seq_now == seq - 16'd1) begin
          pY <= 1'b1; eY_s <= rx_seq_now; eY_us <= us_free - t_txd;
        end
      end

      // RSSI monitor and register peek timers
      if (c_mon) begin
        mon_on <= !mon_on; mon_cnt <= '0; mon_sum <= '0; mon_min <= 8'hFF; mon_max <= '0;
      end
      if (tick_ms) begin
        mon_div_ms  <= (mon_div_ms == 4'(MON_MS - 1)) ? 4'd0 : mon_div_ms + 4'd1;
        peek_div_ms <= (peek_div_ms == 7'd99) ? 7'd0 : peek_div_ms + 7'd1;
        if (mon_on && mon_div_ms == 4'd0) mon_req <= 1'b1;
        if (peek_en && peek_div_ms == 7'd0) peek_req <= 1'b1;
      end

      // debug reads, one at a time
      if (!dbg_busy) begin
        if (dump_on) begin
          dbg_go <= 1'b1; dbg_addr <= dump_addr; dbg_src <= 2'd0; dbg_busy <= 1'b1;
        end else if (mon_req) begin
          dbg_go <= 1'b1; dbg_addr <= (prof_cur == PROF_FSK) ? REG_F_RSSI_VALUE[6:0] : 7'h1B;
          dbg_src <= 2'd1; dbg_busy <= 1'b1; mon_req <= 1'b0;
        end else if (peek_req) begin
          dbg_go <= 1'b1; dbg_addr <= peek_addr; dbg_src <= 2'd2; dbg_busy <= 1'b1; peek_req <= 1'b0;
        end
      end else if (dbg_done) begin
        dbg_busy <= 1'b0;
        case (dbg_src)
          2'd0: begin
            pR <= 1'b1; eR_a <= dump_addr; eR_d <= dbg_data;
            if (dump_addr == DUMP_LAST) dump_on <= 1'b0;
            else dump_addr <= dump_addr + 7'd1;
          end
          2'd1: begin
            mon_last <= dbg_data;
            mon_sum  <= mon_sum + {7'b0, dbg_data};
            if (dbg_data < mon_min) mon_min <= dbg_data;
            if (dbg_data > mon_max) mon_max <= dbg_data;
            if (mon_cnt == 8'(MON_N - 1)) begin
              pQ <= 1'b1; eQ_min <= (dbg_data < mon_min) ? dbg_data : mon_min;
              eQ_max <= (dbg_data > mon_max) ? dbg_data : mon_max;
              eQ_avg <= 8'((mon_sum + {7'b0, dbg_data}) >> 7);
              mon_cnt <= '0; mon_sum <= '0; mon_min <= 8'hFF; mon_max <= '0;
            end else begin
              mon_cnt <= mon_cnt + 8'd1;
            end
          end
          default: peek_val <= dbg_data;
        endcase
      end

      // one event per clock to the formatter (the dump waits for its event to go out)
      if (ev_push) begin
        case (ev_tag)
          "K": pK <= 1'b0;
          "M": pM <= 1'b0;
          "Y": pY <= 1'b0;
          "Z": pZ <= 1'b0;
          "N": pN <= 1'b0;
          "C": pC <= 1'b0;
          "W": pW <= 1'b0;
          "U": pU <= 1'b0;
          "G": pG <= 1'b0;
          "P": pP <= 1'b0;
          "E": pE <= 1'b0;
          "T": pT <= 1'b0;
          "X": pX <= 1'b0;
          "R": pR <= 1'b0;
          "Q": pQ <= 1'b0;
          default: pV <= 1'b0;
        endcase
      end
    end
  end

  // event mux (combinational push; pending flag cleared above)
  always_comb begin
    ev_push = 1'b1;
    ev_tag  = "V";
    ev_n    = 3'd6;
    ev_f    = {{cnt_canary, cnt_rx_err, cnt_tx_err}, {cnt_rearm, cnt_txsb, 6'b0, chan}, {18'b0, echo_on, meas_txsb, meas_rxcfg, meas_on, node_b},
               {22'b0, prof_cur}, {23'b0, init_ok}, {16'b0, version}};
    if (pK) begin
      ev_tag = "K"; ev_n = 3'd1; ev_f = {120'b0, {16'b0, cnt_canary}};
    end else if (pM) begin
      ev_tag = "M"; ev_n = 3'd6; ev_f = eM;
    end else if (pY) begin
      ev_tag = "Y"; ev_n = 3'd2; ev_f = {96'b0, eY_us, {8'b0, eY_s}};
    end else if (pZ) begin
      ev_tag = "Z"; ev_n = 3'd3; ev_f = {72'b0, {6'b0, eZ_tx}, eZ_d, {8'b0, eZ_s}};
    end else if (pW) begin
      ev_tag = "W"; ev_n = 3'd5;
      ev_f = {24'b0, eW_c, eW_t, {22'b0, eW_p}, {16'b0, eW_val}, {22'b0, eW_src, 1'b1}};
    end else if (pU) begin
      ev_tag = "U"; ev_n = 3'd6;
      ev_f = {eU_c, eU_t, {23'b0, eU_init}, {23'b0, eU_pend}, {22'b0, eU_new}, {22'b0, eU_old}};
    end else if (pG) begin
      ev_tag = "G"; ev_n = 3'd3;
      ev_f = {72'b0, eG_t, {23'b0, eG_ferr}, {16'b0, eG_b}};
    end else if (pC) begin
      ev_tag = "C"; ev_n = 3'd6;
      ev_f = {eC_tx, eC_rx, {8'b0, eC[47:32]}, {16'b0, eC[31:24]}, {8'b0, eC[23:8]}, {16'b0, eC[7:0]}};
    end else if (pN) begin
      ev_tag = "N"; ev_n = 3'd2; ev_f = {96'b0, {16'b0, eN[7:0]}, {16'b0, eN[15:8]}};
    end else if (pP) begin
      ev_tag = "P"; ev_n = 3'd2; ev_f = {96'b0, eP_us, {22'b0, eP_p}};
    end else if (pE) begin
      ev_tag = "E"; ev_n = 3'd6;
      ev_f = {{22'b0, prof_cur}, {16'b0, cnt_rx_err}, {8'b0, rx_bad_cnt}, {8'b0, rx_ok_cnt},
              {8'b0, tx_err_cnt}, {8'b0, tx_cnt}};
    end else if (pT) begin
      ev_tag = "T"; ev_n = 3'd5;
      ev_f = {24'b0, {6'b0, eT_us}, {16'b0, eT_opm}, {16'b0, eT_irq}, {23'b0, eT_err}, {8'b0, eT_s}};
    end else if (pX) begin
      ev_tag = "X"; ev_n = 3'd5;
      ev_f = {24'b0, {16'b0, eX_src}, {23'b0, eX_ok}, {18'b0, eX_len}, {16'b0, eX_rssi}, {8'b0, eX_s}};
    end else if (pR) begin
      ev_tag = "R"; ev_n = 3'd2; ev_f = {96'b0, {16'b0, eR_d}, {17'b0, eR_a}};
    end else if (pQ) begin
      ev_tag = "Q"; ev_n = 3'd5;
      ev_f = {24'b0, {22'b0, prof_cur}, 24'(MON_N), {16'b0, eQ_avg}, {16'b0, eQ_max}, {16'b0, eQ_min}};
    end else if (!pV) begin
      ev_push = 1'b0;
    end
  end

endmodule
