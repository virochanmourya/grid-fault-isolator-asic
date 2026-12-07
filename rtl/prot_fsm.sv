// -----------------------------------------------------------------------------
// prot_fsm
// Pole protection with neighbour-only radio messages (spec v0.3, decisions of 20 Nov 2026):
//   BOOT_OPEN  after every reset the relay stays open until rearm (BTNU / command)
//   ARMED      relay closed, waiting for the instantaneous detector (ioc_start)
//   FAULT_WIN  TDMA window from this node's own detection: BLOCK to the upstream pole in
//              slot r*n_turns + turn (r < rounds, copy 2 has COPY2 set), listen otherwise.
//              Decision at W = t0 + rounds*n_turns*slot:
//                fault gone (oc_level = 0)          -> ARMED   (persistence check)
//                BLOCK seen from a downstream pole  -> BLOCKED (unless gross && gross_ovr)
//                otherwise                          -> OPENING (selective trip, cause SEL)
//   BLOCKED    relay closed; backup trip at t_bk from detection if the fault persists
//              (cause BACKUP); fault gone for t_drop -> ARMED
//   OPENING    relay open command, wait t_open (release + arc), then LOCKOUT to the
//              downstream pole (selective trip with a downstream neighbour) or LOCKED
//   LKO_PEND   LOCKOUT sent with ACKREQ, ACK expected within t_ack_to, up to n_retry
//              resends (same SEQ, RETX); ACK or retries exhausted -> LOCKED (lko_st).
//              Every attempt waits turn x IFS_TURN_FSK_US (FSK) / IFS_TURN_SF7_US (SF7 messages,
//              fallback) more, so poles that trip together (e.g. an over-trip after a lost BLOCK)
//              do not send, and retry, in step: one turn holds a LOCKOUT + ACK delay + ACK plus
//              the detection skew (lora_pkt_defs.vh). Offset clamped to 983 ms (turn >= 13 in SF7).
//   LOCKED     relay open until rearm
// A LOCKOUT from the upstream pole (any state) keeps the relay open and is ACKed after
// t_ack_dly: OK_DUP for a duplicate, otherwise OK with open-state evidence (open_evid) or
// LKO_UNVERIFIED. What it does to the state (27 Nov 2026, approved):
//   OPENING / LKO_PEND (this pole tripped on its own detection): the state is kept, so the
//     pole stays open and still sends its own LOCKOUT downstream (selective trip, dn_en);
//     cause stays SEL / BACKUP. Example: poles 2 and 3 both trip after pole 2 lost pole 3's
//     BLOCK; pole 3 ACKs pole 2's LOCKOUT and still locks out pole 4.
//   LOCKED: stays LOCKED, cause unchanged (the pole is already open for this event).
//   any other state (no own trip): -> LOCKED, cause LKO_RX. LOCKED never sends a LOCKOUT
//     and LKO_PEND is reached only from a selective trip, so a pole that only received a
//     LOCKOUT never forwards it (no cascade beyond the faulted section).
// A BLOCK received before this node's own detection is kept for W (detection skew larger
// than t0).
// Radio: prof_win for the window, prof_msg for LOCKOUT/ACK and idle (FSK/FSK by default;
// SF6/SF7 when the SF6 fallback is selected). A profile change is requested on detection
// and after the decision only when the two differ.
//
// busy: a protection window, an expected ACK or a TDMA turn is active (FAULT_WIN, OPENING,
// LKO_PEND, BLOCKED, ACK pending, frame in flight, BLOCK kept from before the own detection);
// sx127x_ctl defers a radio re-init (not on register loss) while it is set.
// Times in us. All radio traffic goes through the frame builder (kind/flags/fields) and
// sx127x_ctl (tx_go/tx_done/tx_err, prof_go).
// -----------------------------------------------------------------------------
module prot_fsm #(
  parameter int unsigned CLK_HZ = 100_000_000
) (
  input  logic        clk,
  input  logic        rst_n,
  // configuration
  input  logic [7:0]  up_pole,
  input  logic [7:0]  dn_pole,
  input  logic        dn_en,            // 0 = end of line
  input  logic [3:0]  turn,
  input  logic [3:0]  n_turns,
  input  logic [1:0]  rounds,
  input  logic [15:0] t0_us,
  input  logic [15:0] slot_us,
  input  logic [19:0] t_bk_us,
  input  logic [15:0] t_drop_us,
  input  logic [15:0] t_open_us,
  input  logic [15:0] t_ack_to_us,
  input  logic [15:0] t_ack_dly_us,
  input  logic [3:0]  n_retry,
  input  logic        gross_ovr,
  input  logic [1:0]  prof_win,
  input  logic [1:0]  prof_msg,
  // fault detector and relay
  input  logic        ioc_start,        // pulse: instantaneous over-current detected
  input  logic        oc_level,         // over-current request present (IOC or SOC)
  input  logic        gross,            // gross fault level
  input  logic        open_evid,        // relay verified open (current zero / contact)
  input  logic        rearm,            // pulse: close again (BOOT_OPEN, LOCKED)
  output logic        relay_close,
  // radio controller
  output logic [1:0]  prof_req,
  output logic        prof_go,
  input  logic [1:0]  prof_cur,
  input  logic        radio_ready,
  output logic        tx_go,
  input  logic        tx_done,
  input  logic        tx_err,
  output logic [2:0]  f_kind,
  output logic        f_retx,
  output logic [11:0] f_dst,
  output logic [7:0]  f_seq,
  output logic [7:0]  f_a0,
  output logic [7:0]  f_a1,
  output logic [3:0]  f_status,
  // received messages (lora_frame_rx)
  input  logic        msg_valid,
  input  logic [4:0]  msg_type,
  input  logic [7:0]  msg_seq,
  input  logic        msg_dup,
  input  logic [7:0]  msg_b6,
  input  logic [7:0]  msg_b7,
  // status and events
  output logic [2:0]  state,
  output logic        ev_decide,        // pulse at the decision (or backup trip)
  output logic [19:0] dec_us,           // detection -> decision
  output logic [3:0]  cause,            // CAUSE_SEL / CAUSE_BACKUP / CAUSE_LKO_RX
  output logic        blk_seen,
  output logic        ev_blk_tx,
  output logic        ev_blk_rx,
  output logic        ev_lko_tx,        // LOCKOUT sent (incl. retries)
  output logic        ev_lko_rx,        // LOCKOUT received from the upstream pole
  output logic        ev_ack_rx,        // matching ACK received
  output logic [19:0] ack_us,           // relay open command -> ACK received
  output logic [3:0]  lko_st,           // 0 none (EOL/backup), 1 ACKed, 3 timeout
  output logic [3:0]  ack_status,       // STATUS of the received ACK
  output logic [7:0]  evt_id,
  output logic [3:0]  retries,
  output logic        busy
);

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam logic [2:0] Q_BOOT_OPEN = 3'd0, Q_ARMED = 3'd1, Q_FAULT_WIN = 3'd2, Q_OPENING = 3'd3,
                         Q_LKO_PEND = 3'd4, Q_BLOCKED = 3'd5, Q_LOCKED = 3'd6;
  localparam logic [2:0] K_BLOCK = 3'd0, K_LOCKOUT = 3'd1, K_ACK = 3'd2;
  localparam int unsigned US_DIV = CLK_HZ / 1_000_000;
  localparam int unsigned UW     = $clog2(US_DIV);

  // ---- microsecond tick ----
  logic [UW-1:0] usd;
  logic          tick;
  always_ff @(posedge clk) begin
    if (!rst_n) begin usd <= '0; tick <= 1'b0; end
    else if (usd == UW'(US_DIV - 1)) begin usd <= '0; tick <= 1'b1; end
    else begin usd <= usd + UW'(1); tick <= 1'b0; end
  end

  // ---- window arithmetic ----
  logic [19:0] w_us, w_c;                  // decision time W (registered: static config)
  logic [7:0]  n_slots;                    // rounds * n_turns
  assign n_slots = {6'b0, rounds} * {4'b0, n_turns};
  assign w_c     = {4'b0, t0_us} + 20'({8'b0, n_slots} * {4'b0, slot_us});

  logic [19:0] el;                         // us since detection
  logic [19:0] t2;                         // us in the current OPENING / LKO_PEND / ACK delay
  logic [1:0]  r_i;                        // own round number
  logic [19:0] next_tx_us, next_c;         // start of my next slot (registered)
  logic [19:0] turn_ofs, ofs_c;            // per-turn offset of post-window frames (registered)
  logic [23:0] ofs_w;
  assign ofs_w = {20'b0, turn} * ((prof_msg == PROF_FSK) ? 24'(IFS_TURN_FSK_US) : 24'(IFS_TURN_SF7_US));
  assign ofs_c = (ofs_w > 24'h0F0000) ? 20'hF0000 : ofs_w[19:0];

  // The products above come from configuration inputs; registering them keeps the DSP
  // multipliers out of the timer paths. One clock of latency on a static value; next_tx_us
  // follows r_i one clock late, which tx_busy covers (it stays set until TxDone).
  always_ff @(posedge clk) begin
    w_us       <= w_c;
    next_tx_us <= next_c;
    turn_ofs   <= ofs_c;
  end
  assign next_c = {4'b0, t0_us} + 20'({8'b0, ({6'b0, r_i} * {4'b0, n_turns} + {4'b0, turn})} * {4'b0, slot_us});

  // ---- BLOCK memory across a detection skew ----
  logic        blk_recent;
  logic [19:0] blk_age;

  // ---- transmit bookkeeping ----
  logic        tx_busy;
  logic [7:0]  my_seq, lko_seq;
  logic        ack_pend;                   // an ACK to the upstream pole is due
  logic [7:0]  ack_for_seq;
  logic [3:0]  ack_st_q;
  logic [19:0] ack_t;
  logic [19:0] since_open;
  logic        drop_run;
  logic [15:0] drop_us;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state <= Q_BOOT_OPEN; relay_close <= 1'b0; prof_req <= PROF_FSK; prof_go <= 1'b0;
      tx_go <= 1'b0; f_kind <= K_BLOCK; f_retx <= 1'b0; f_dst <= '0; f_seq <= '0; f_a0 <= '0;
      f_a1 <= '0; f_status <= '0; ev_decide <= 1'b0; dec_us <= '0; cause <= '0; blk_seen <= 1'b0;
      ev_blk_tx <= 1'b0; ev_blk_rx <= 1'b0; ev_lko_tx <= 1'b0; ev_lko_rx <= 1'b0; ev_ack_rx <= 1'b0;
      ack_us <= '0; lko_st <= '0; ack_status <= '0; evt_id <= '0; retries <= '0;
      el <= '0; t2 <= '0; r_i <= '0; blk_recent <= 1'b0; blk_age <= '0;
      tx_busy <= 1'b0; my_seq <= '0; lko_seq <= '0; ack_pend <= 1'b0; ack_for_seq <= '0;
      ack_st_q <= '0; ack_t <= '0; since_open <= '0; drop_run <= 1'b0; drop_us <= '0;
    end else begin : seq_main
      logic issued;                                        // tx_go already used this clock
      logic seq_taken;                                     // my_seq already used this clock
      issued = 1'b0; seq_taken = 1'b0;
      prof_go <= 1'b0; tx_go <= 1'b0; ev_decide <= 1'b0; ev_blk_tx <= 1'b0; ev_blk_rx <= 1'b0;
      ev_lko_tx <= 1'b0; ev_lko_rx <= 1'b0; ev_ack_rx <= 1'b0;

      if (tick) begin
        if (el != 20'hFFFFF) el <= el + 20'd1;
        if (t2 != 20'hFFFFF) t2 <= t2 + 20'd1;
        if (ack_t != 20'hFFFFF) ack_t <= ack_t + 20'd1;
        if (since_open != 20'hFFFFF) since_open <= since_open + 20'd1;
        if (blk_recent) begin
          if (blk_age >= w_us) blk_recent <= 1'b0; else blk_age <= blk_age + 20'd1;
        end
        if (drop_run && drop_us != 16'hFFFF) drop_us <= drop_us + 16'd1;
      end
      if (tx_done || tx_err) tx_busy <= 1'b0;

      // ---- protection state machine ----
      case (state)
        Q_BOOT_OPEN, Q_LOCKED: begin
          relay_close <= 1'b0;
          if (rearm) begin
            state <= Q_ARMED; relay_close <= 1'b1; blk_seen <= 1'b0;
          end
        end

        Q_ARMED: begin
          relay_close <= 1'b1;
          if (ioc_start) begin
            state <= Q_FAULT_WIN; el <= '0; r_i <= '0;
            blk_seen <= blk_recent; blk_recent <= 1'b0;
            if (prof_win != prof_msg) begin prof_req <= prof_win; prof_go <= 1'b1; end
          end
        end

        Q_FAULT_WIN: begin
          // own BLOCK copies
          if (r_i < rounds && el >= next_tx_us && !tx_busy) begin
            tx_busy <= 1'b1; tx_go <= 1'b1; ev_blk_tx <= 1'b1; issued = 1'b1;
            f_kind <= K_BLOCK; f_retx <= (r_i != 2'd0);
            r_i <= r_i + 2'd1;
          end
          if (el >= w_us) begin
            dec_us <= el; ev_decide <= 1'b1;
            if (prof_win != prof_msg) begin prof_req <= prof_msg; prof_go <= 1'b1; end
            if (!oc_level) begin
              state <= Q_ARMED;
            end else if (blk_seen && !(gross && gross_ovr)) begin
              state <= Q_BLOCKED; drop_run <= 1'b0; drop_us <= '0;
            end else begin
              state <= Q_OPENING; relay_close <= 1'b0; cause <= CAUSE_SEL; t2 <= '0;
              since_open <= '0; evt_id <= evt_id + 8'd1; lko_st <= '0; retries <= '0;
            end
          end
        end

        Q_BLOCKED: begin
          relay_close <= 1'b1;
          if (oc_level) begin drop_run <= 1'b0; drop_us <= '0; end
          else drop_run <= 1'b1;
          if (!oc_level && drop_run && drop_us >= t_drop_us) begin
            state <= Q_ARMED;
          end else if (el >= t_bk_us && oc_level) begin
            dec_us <= el; ev_decide <= 1'b1;
            state <= Q_OPENING; relay_close <= 1'b0; cause <= CAUSE_BACKUP; t2 <= '0;
            since_open <= '0; evt_id <= evt_id + 8'd1; lko_st <= '0; retries <= '0;
          end
        end

        Q_OPENING: begin
          relay_close <= 1'b0;
          if (t2 >= {4'b0, t_open_us}) begin
            if (dn_en && cause == CAUSE_SEL) begin
              state <= Q_LKO_PEND; lko_seq <= my_seq; my_seq <= my_seq + 8'd1;
              t2 <= '0; seq_taken = 1'b1;
            end else begin
              state <= Q_LOCKED;
            end
          end
        end

        Q_LKO_PEND: begin
          relay_close <= 1'b0;
          if (!tx_busy && radio_ready && prof_cur == prof_msg &&
              t2 >= ((retries == 4'd0) ? turn_ofs : {4'b0, t_ack_to_us} + turn_ofs)) begin
            if (retries > n_retry) begin
              lko_st <= 4'd3; state <= Q_LOCKED;                // no ACK: give up (fail-safe)
            end else begin
              tx_busy <= 1'b1; tx_go <= 1'b1; ev_lko_tx <= 1'b1; issued = 1'b1;
              f_kind <= K_LOCKOUT; f_retx <= (retries != 4'd0); f_dst <= {dn_pole, 4'h0};
              f_seq <= lko_seq; f_a0 <= evt_id; f_a1 <= {4'b0, CAUSE_SEL};
              retries <= retries + 4'd1;
            end
          end
          if (tx_done && f_kind == K_LOCKOUT) t2 <= '0;         // ACK timeout runs from TxDone
        end

        default: state <= Q_LOCKED;
      endcase

      // ---- ACK to the upstream pole (any state) ----
      if (ack_pend && !tx_busy && !issued && !seq_taken && ack_t >= {4'b0, t_ack_dly_us} && radio_ready && prof_cur == prof_msg) begin
        ack_pend <= 1'b0; tx_busy <= 1'b1; tx_go <= 1'b1;
        f_kind <= K_ACK; f_retx <= 1'b0; f_dst <= {up_pole, 4'h0}; f_seq <= my_seq;
        f_a0 <= ack_for_seq; f_a1 <= {3'b0, T_LOCKOUT}; f_status <= ack_st_q;
        my_seq <= my_seq + 8'd1;
      end

      // ---- received messages: after the state machine, so they take priority ----
      if (msg_valid) begin
        if (msg_type == T_BLOCK) begin
          ev_blk_rx <= 1'b1;
          if (state == Q_FAULT_WIN || (state == Q_ARMED && ioc_start)) blk_seen <= 1'b1;
          else begin blk_recent <= 1'b1; blk_age <= '0; end
        end
        if (msg_type == T_LOCKOUT) begin                      // from the upstream pole (filtered)
          ev_lko_rx   <= !msg_dup;
          relay_close <= 1'b0;
          // own trip (OPENING / LKO_PEND): keep the state and cause, so the pole still
          // completes its own LOCKOUT downstream; already LOCKED: unchanged; otherwise the
          // LOCKOUT alone opens the pole: LOCKED, never forwarded (see header)
          if (state != Q_OPENING && state != Q_LKO_PEND && state != Q_LOCKED) begin
            if (!msg_dup) cause <= CAUSE_LKO_RX;
            state <= Q_LOCKED;
          end
          ack_pend    <= 1'b1;
          ack_for_seq <= msg_seq;
          ack_st_q    <= msg_dup ? 4'd1 : (open_evid ? 4'd0 : 4'd11);   // OK_DUP / OK / LKO_UNVERIFIED
          ack_t       <= '0;
        end
        if (msg_type == T_ACK && state == Q_LKO_PEND && msg_b6 == lko_seq &&
            msg_b7[3:0] == T_LOCKOUT[3:0]) begin
          ev_ack_rx  <= 1'b1;
          ack_status <= msg_b7[7:4];
          ack_us     <= since_open;
          lko_st     <= 4'd1;
          state      <= Q_LOCKED;
        end
      end

    end
  end

  assign busy = (state == Q_FAULT_WIN) || (state == Q_OPENING) || (state == Q_LKO_PEND) ||
                (state == Q_BLOCKED) || ack_pend || tx_busy || blk_recent;

endmodule
