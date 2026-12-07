// -----------------------------------------------------------------------------
// pole_prot
// Pole-role protection (SPEC 4.10, v0.6), between fault_detect and trip_fsm.
// CONSUMER role (ROLE = 0, reset): req_fsm = req in the same clock and nothing
// else acts, so the core is the v0.5 core (REQ-31).
// POLE role: an enabled IOC or SOC request in CLOSED starts an OC episode
// (detection); leaving CLOSED (the trip) ends it, so no episode outlives an
// opening and none runs while the relay is open (stale requests after a trip). The
// episode issues a BLK packet at once and every BLK_REFRESH_MS ms, and asks the
// trip FSM to trip at T_WAIT_MS, or at T_BACKUP_MS if a downstream block was
// valid when T_WAIT_MS was reached (backup mode); elapsed time always counts
// from the detection. No OC request for OC_DROP_MS ms ends the episode with no
// trip. Trips at once: gross fault (IOC request and the latest IA sample above
// IOC_ABS_THR or clipped), and any OC in the post-close window after an
// OC-enabled reclose. UV is hidden while an episode runs or a block is valid.
// Each trip latches its path and block flags (PSTATUS, REC packet).
// "trip" = the IOC/SOC bits seen in the episode are passed to the trip FSM.
// IOC_ABS_THR = (IOC_THR * IOC_ABS_K) >> 12 comes from a 16-step shift-add that
// runs continuously (D44).
//
// Parameters : none
// Ports      : clk, rst_n          in  1
//              tick_us, tick_ms    in  1    from tick_gen
//              role_pole, blk_en, oc_reclose_en   in 1   ROLE, PCTRL bits
//              t_wait_ms, t_backup_ms, blk_hold_ms, blk_refresh_ms, pcw_ms,
//              oc_drop_ms          in  16   ms registers (0x63-0x69)
//              ioc_abs_k           in  16   UQ4.12
//              oc_en               in  2    FAULT_EN[1:0] (IOC, SOC enables)
//              ia_valid, c_ia, clip_ia      in  1/20/1  calibrated IA sample (dsp_seq)
//              ioc_thr             in  25   peak mA (dsp_seq)
//              req                 in  7    fault_detect requests
//              state, trip_evt     in  3/1  trip_fsm state and trip pulse
//              blk_rx, blk_src     in  1/8  good block-in frame, its sender
//              req_fsm             out 7    requests for trip_fsm (combinational)
//              oc_ar               out 1    IOC/SOC may auto-reclose (trip_fsm)
//              blk_tx_req, blk_flags   out 1/8  issue a BLK packet (pulse), its FLAGS
//              rec_tx_req          out 1    issue a REC packet (pulse, POLE only)
//              rec_byte            out 8    last trip record: [2:0] path, [3] BLK issued,
//                                           [4] block valid in its episode
//              pst                 out 5    episode, block valid, backup, UV held, PCW
//              last_src            out 8    sender of the last good block frame
// Latency    : req_fsm 0 cycles; blk_tx_req 1 cycle after the detection
// Implements : REQ-22, REQ-31, REQ-32, REQ-34..REQ-38, REQ-40..REQ-42
// -----------------------------------------------------------------------------
module pole_prot (
  input  logic                              clk,
  input  logic                              rst_n,
  input  logic                              tick_us,
  input  logic                              tick_ms,
  input  logic                              role_pole,
  input  logic                              blk_en,
  input  logic                              oc_reclose_en,
  input  logic [mc_pkg::W_MS-1:0]           t_wait_ms,
  input  logic [mc_pkg::W_MS-1:0]           t_backup_ms,
  input  logic [mc_pkg::W_MS-1:0]           blk_hold_ms,
  input  logic [mc_pkg::W_MS-1:0]           blk_refresh_ms,
  input  logic [mc_pkg::W_MS-1:0]           pcw_ms,
  input  logic [mc_pkg::W_MS-1:0]           oc_drop_ms,
  input  logic [mc_pkg::W_K-1:0]            ioc_abs_k,
  input  logic [1:0]                        oc_en,
  input  logic                              ia_valid,
  input  logic signed [mc_pkg::CAL_W-1:0]   c_ia,
  input  logic                              clip_ia,
  input  logic [mc_pkg::IOC_THR_W-1:0]      ioc_thr,
  input  logic [mc_pkg::N_FAULT-1:0]        req,
  input  mc_pkg::trip_state_t               state,
  input  logic                              trip_evt,
  input  logic                              blk_rx,
  input  logic [mc_pkg::W_NODE_ID-1:0]      blk_src,
  output logic [mc_pkg::N_FAULT-1:0]        req_fsm,
  output logic                              oc_ar,
  output logic                              blk_tx_req,
  output logic [7:0]                        blk_flags,
  output logic                              rec_tx_req,
  output logic [7:0]                        rec_byte,
  output logic [mc_pkg::N_PST-1:0]          pst,
  output logic [mc_pkg::W_NODE_ID-1:0]      last_src
);

  localparam int unsigned CAL_W = mc_pkg::CAL_W;
  localparam int unsigned IOC_W = mc_pkg::IOC_THR_W;
  localparam int unsigned K_W   = mc_pkg::W_K;
  localparam int unsigned ABS_W = mc_pkg::ABS_THR_W;
  localparam int unsigned MS_W  = mc_pkg::W_MS;
  localparam int unsigned US_W  = $clog2(mc_pkg::US_PER_MS);
  localparam int unsigned MN_W  = $clog2(K_W);
  localparam logic [US_W-1:0]  US_LAST = US_W'(mc_pkg::US_PER_MS - 1);
  localparam logic [US_W-1:0]  US_ONE  = US_W'(1);
  localparam logic [MS_W-1:0]  MS_MAX  = '1;
  localparam logic [MS_W-1:0]  MS_ONE  = MS_W'(1);
  localparam logic [MN_W-1:0]  MN_LAST = MN_W'(K_W - 1);
  localparam logic [MN_W-1:0]  MN_ONE  = MN_W'(1);
  localparam logic [ABS_W-1:0] ABS_RST = ABS_W'(mc_pkg::ABS_THR_RST);

  function automatic logic [MS_W-1:0] inc_ms(input logic [MS_W-1:0] v);   // saturating
    inc_ms = (v == MS_MAX) ? MS_MAX : v + MS_ONE;
  endfunction

  // ---- gross-fault threshold: (ioc_thr * ioc_abs_k) >> 12, one multiplier bit per clock ----
  // Right-shift shift-add: in the last step {m_sum, mlo_q} = ioc_thr * k (mlo_q = the K_W-1
  // product bits already shifted out of mhi_q). IOC_THR is read live; a change mid-run gives
  // a value between the old and the new product (D44).
  localparam int unsigned LO_W = K_W - 1;
  logic [IOC_W-1:0]      mhi_q;
  logic [LO_W-1:0]       mlo_q;
  logic [K_W-1:0]        mk_q;
  logic [MN_W-1:0]       mn_q;
  logic [ABS_W-1:0]      abs_thr_q;
  logic [IOC_W:0]        m_sum;
  logic [ABS_W-1:0]      m_res;                            // (ioc_thr * k) >> 12
  logic                  unused_ok;                        // product bit 0, shifted out

  assign m_sum     = {1'b0, mhi_q} + (mk_q[0] ? {1'b0, ioc_thr} : '0);
  assign m_res     = {m_sum, mlo_q[LO_W-1:mc_pkg::Q12]};
  assign unused_ok = &{1'b0, mlo_q[0]};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      mhi_q     <= '0;
      mlo_q     <= '0;
      mk_q      <= mc_pkg::RST_IOC_ABS_K;
      mn_q      <= '0;
      abs_thr_q <= ABS_RST;
    end else if (mn_q == MN_LAST) begin
      abs_thr_q <= m_res;
      mhi_q     <= '0;
      mlo_q     <= '0;
      mk_q      <= ioc_abs_k;
      mn_q      <= '0;
    end else begin
      mhi_q <= m_sum[IOC_W:1];
      mlo_q <= {m_sum[0], mlo_q[LO_W-1:1]};
      mk_q  <= {1'b0, mk_q[K_W-1:1]};
      mn_q  <= mn_q + MN_ONE;
    end
  end

  // ---- latest IA sample above IOC_ABS_THR or clipped (|c_ia| exact, as fault_detect) ----
  logic signed [CAL_W:0] c_ia_x;
  logic [CAL_W:0]        abs_ia;
  logic                  gsmp_q;

  assign c_ia_x = {c_ia[CAL_W-1], c_ia};
  assign abs_ia = c_ia_x[CAL_W] ? (CAL_W + 1)'(-c_ia_x) : (CAL_W + 1)'(c_ia_x);

  always_ff @(posedge clk) begin
    if (!rst_n)        gsmp_q <= 1'b0;
    else if (ia_valid) gsmp_q <= ({{(ABS_W - CAL_W - 1){1'b0}}, abs_ia} > abs_thr_q) || clip_ia;
  end

  // ---- episode ----
  logic                   ep_q, bk_q, bv_q, pcw_q;
  logic                   ep_ioc_q, ep_soc_q, ep_bsent_q, ep_brcvd_q;
  logic [US_W-1:0]        pre_q, bpre_q;                   // us within the current ms
  logic [MS_W-1:0]        el_q, rf_q, dr_q, bh_q, pc_q;    // elapsed, refresh, drop-out, hold, PCW
  mc_pkg::trip_state_t    st_prev_q;
  mc_pkg::trip_path_t     path_q, path_now, fpath;
  logic [2:0]             rec_path_q;
  logic                   rec_bsent_q, rec_brcvd_q;

  logic ioc_e, soc_e, oc_now, gross, closed, start, ep_now, done, ms_loc, refresh;
  logic ioc_ep, soc_ep, blk_ok, blk_take, bms_loc, f_pcw, f_wait, f_bk, fire, uv_hold, reclose;
  logic [MS_W-1:0] el_now, rf_inc, bh_inc, pc_inc;

  assign ioc_e    = req[mc_pkg::FB_IOC] && oc_en[mc_pkg::FB_IOC];
  assign soc_e    = req[mc_pkg::FB_SOC] && oc_en[mc_pkg::FB_SOC];
  assign oc_now   = ioc_e || soc_e;
  assign gross    = ioc_e && gsmp_q;
  assign closed   = (state == mc_pkg::ST_CLOSED);
  assign start    = role_pole && closed && oc_now && !ep_q;                // detection
  assign ep_now   = ep_q || start;
  assign done     = ep_q && !oc_now && (dr_q >= oc_drop_ms);               // cancel (REQ-37)
  assign el_now   = ep_q ? el_q : '0;
  assign ms_loc   = ep_q && tick_us && (pre_q == US_LAST);                 // 1 ms of episode time
  assign rf_inc   = inc_ms(rf_q);
  assign refresh  = ms_loc && blk_en && (blk_refresh_ms != '0) && (rf_inc >= blk_refresh_ms) && !done;
  assign ioc_ep   = start ? ioc_e : (ep_q && (ep_ioc_q || ioc_e));
  assign soc_ep   = start ? soc_e : (ep_q && (ep_soc_q || soc_e));

  assign blk_take = blk_rx && role_pole && blk_en;
  assign bms_loc  = bv_q && tick_us && (bpre_q == US_LAST);
  assign bh_inc   = inc_ms(bh_q);
  assign blk_ok   = blk_en && bv_q;

  // trip conditions (SPEC 4.10 P6-P9)
  assign f_pcw    = pcw_q && oc_now;
  assign f_wait   = (el_now >= t_wait_ms) && !bk_q && !blk_ok;
  assign f_bk     = (el_now >= t_backup_ms);                               // a block cannot stop it
  assign fire     = role_pole && ep_now && (gross || f_pcw || f_wait || f_bk);
  assign fpath    = gross ? mc_pkg::TP_ABS : (f_pcw ? mc_pkg::TP_INSTANT :
                    (f_wait ? mc_pkg::TP_WAIT : mc_pkg::TP_BACKUP));
  assign uv_hold  = role_pole && (ep_now || bv_q);                         // REQ-41
  assign oc_ar    = role_pole && oc_reclose_en;
  assign reclose  = (st_prev_q == mc_pkg::ST_TRIP_AR) && (state == mc_pkg::ST_CLOSED);
  assign pc_inc   = inc_ms(pc_q);

  always_comb begin
    req_fsm = req;
    if (role_pole) begin
      if (uv_hold) req_fsm[mc_pkg::FB_UV] = 1'b0;
      if (closed) begin
        req_fsm[mc_pkg::FB_IOC] = fire && ioc_ep;
        req_fsm[mc_pkg::FB_SOC] = fire && soc_ep;
      end else if (state == mc_pkg::ST_TRIP_AR && oc_reclose_en) begin   // D40
        req_fsm[mc_pkg::FB_IOC] = 1'b0;
        req_fsm[mc_pkg::FB_SOC] = 1'b0;
      end
    end
  end

  // path of a trip in this clock; CONSUMER: an enabled IOC/SOC request trips at once
  always_comb begin
    path_now = mc_pkg::TP_NONE;
    if (!role_pole) begin
      if (oc_now) path_now = mc_pkg::TP_INSTANT;
    end else if (closed && fire) begin
      path_now = fpath;
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      ep_q        <= 1'b0;
      bk_q        <= 1'b0;
      ep_ioc_q    <= 1'b0;
      ep_soc_q    <= 1'b0;
      ep_bsent_q  <= 1'b0;
      ep_brcvd_q  <= 1'b0;
      pre_q       <= '0;
      el_q        <= '0;
      rf_q        <= '0;
      dr_q        <= '0;
      blk_tx_req  <= 1'b0;
      blk_flags   <= '0;
    end else begin
      blk_tx_req <= role_pole && blk_en && (start || refresh);
      if (start || refresh)
        blk_flags <= 8'({refresh, gross, soc_ep, ioc_ep});                // BF_REFRESH..BF_IOC
      if (!role_pole || !closed || done) begin
        ep_q <= 1'b0;
        bk_q <= 1'b0;
      end else if (start) begin
        ep_q       <= 1'b1;
        bk_q       <= (t_wait_ms == '0) && blk_ok;
        ep_ioc_q   <= ioc_e;
        ep_soc_q   <= soc_e;
        ep_bsent_q <= blk_en;
        ep_brcvd_q <= blk_ok;
        pre_q      <= '0;
        el_q       <= '0;
        rf_q       <= '0;
      end else if (ep_q) begin
        if (el_q >= t_wait_ms && blk_ok) bk_q <= 1'b1;                  // P5
        ep_ioc_q   <= ioc_ep;
        ep_soc_q   <= soc_ep;
        ep_brcvd_q <= ep_brcvd_q || blk_ok;
        if (refresh) ep_bsent_q <= 1'b1;
        if (tick_us) begin
          if (pre_q == US_LAST) begin
            pre_q <= '0;
            el_q  <= inc_ms(el_q);
            rf_q  <= refresh ? '0 : rf_inc;
          end else begin
            pre_q <= pre_q + US_ONE;
          end
        end
      end
      // drop-out: ms ticks since the last OC request of the episode
      if (oc_now || !ep_q) dr_q <= '0;
      else if (tick_ms)    dr_q <= inc_ms(dr_q);
    end
  end

  // ---- downstream block valid for BLK_HOLD_MS from its arrival (REQ-36) ----
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      bv_q     <= 1'b0;
      bpre_q   <= '0;
      bh_q     <= '0;
      last_src <= '0;
    end else begin
      if (blk_rx) last_src <= blk_src;
      if (!role_pole || !blk_en) begin
        bv_q <= 1'b0;
      end else if (blk_take) begin
        bv_q   <= (blk_hold_ms != '0);
        bpre_q <= '0;
        bh_q   <= '0;
      end else if (bms_loc) begin
        bpre_q <= '0;
        bh_q   <= bh_inc;
        if (bh_inc >= blk_hold_ms) bv_q <= 1'b0;
      end else if (bv_q && tick_us) begin
        bpre_q <= bpre_q + US_ONE;
      end
    end
  end

  // ---- post-close window after an OC-enabled reclose (REQ-42, D45) ----
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st_prev_q <= mc_pkg::ST_INIT;
      pcw_q     <= 1'b0;
      pc_q      <= '0;
    end else begin
      st_prev_q <= state;
      if (!role_pole || !oc_reclose_en || state != mc_pkg::ST_CLOSED) begin
        pcw_q <= 1'b0;
      end else if (reclose) begin
        pcw_q <= (pcw_ms != '0);
        pc_q  <= '0;
      end else if (pcw_q && tick_ms) begin
        pc_q <= pc_inc;
        if (pc_inc >= pcw_ms) pcw_q <= 1'b0;
      end
    end
  end

  // ---- trip record (REQ-40) ----
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      path_q      <= mc_pkg::TP_NONE;
      rec_path_q  <= '0;
      rec_bsent_q <= 1'b0;
      rec_brcvd_q <= 1'b0;
      rec_tx_req  <= 1'b0;
    end else begin
      path_q     <= path_now;
      rec_tx_req <= trip_evt && role_pole;
      if (trip_evt) begin                                  // path_q = the clock the FSM left CLOSED
        rec_path_q  <= path_q;
        rec_bsent_q <= (path_q != mc_pkg::TP_NONE) && ep_bsent_q;
        rec_brcvd_q <= (path_q != mc_pkg::TP_NONE) && ep_brcvd_q;
      end
    end
  end

  assign rec_byte = {3'b000, rec_brcvd_q, rec_bsent_q, rec_path_q};
  assign pst      = {pcw_q, uv_hold, bk_q, bv_q, ep_q};   // PST_PCW .. PST_EP

`ifndef SYNTHESIS
  localparam logic [mc_pkg::N_FAULT-1:0] OC_MASK =
      mc_pkg::N_FAULT'((1 << mc_pkg::FB_IOC) | (1 << mc_pkg::FB_SOC));

  a_consumer_pass: assert property (@(posedge clk) disable iff (!rst_n)
    !role_pole |-> req_fsm == req && !oc_ar)
    else $error("pole_prot: CONSUMER request changed");                                // REQ-31
  a_backup_trips: assert property (@(posedge clk) disable iff (!rst_n)
    role_pole && ep_q && state == mc_pkg::ST_CLOSED && el_q >= t_backup_ms |-> (req_fsm & OC_MASK) != '0)
    else $error("pole_prot: backup trip suppressed (el %0d ms)", el_q);                // REQ-35
  a_no_early_trip: assert property (@(posedge clk) disable iff (!rst_n)
    role_pole && state == mc_pkg::ST_CLOSED && (req_fsm & OC_MASK) != '0 |->
      gross || f_pcw || el_now >= t_wait_ms || el_now >= t_backup_ms)
    else $error("pole_prot: OC trip before T_WAIT (el %0d ms)", el_now);               // REQ-34
  a_block_delays: assert property (@(posedge clk) disable iff (!rst_n)
    role_pole && state == mc_pkg::ST_CLOSED && ep_now && blk_ok && !gross && !f_pcw &&
      el_now < t_backup_ms |-> (req_fsm & OC_MASK) == '0)
    else $error("pole_prot: trip with a valid block before T_BACKUP");                 // REQ-35
  a_blk_on_detect: assert property (@(posedge clk) disable iff (!rst_n)
    start && blk_en |=> blk_tx_req)
    else $error("pole_prot: no BLK issued at the detection");                          // REQ-32
  a_uv_hidden: assert property (@(posedge clk) disable iff (!rst_n)
    uv_hold |-> !req_fsm[mc_pkg::FB_UV])
    else $error("pole_prot: UV passed during hold-off");                               // REQ-41
`endif

endmodule
