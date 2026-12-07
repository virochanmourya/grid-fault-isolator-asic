// -----------------------------------------------------------------------------
// trip_fsm
// Relay state machine (SPEC 4.8, 11 D6-D10): priority encoder, first fault,
// fault latch, reclose counter, auto-reclose. One FSM step per clock; with
// constant inputs it settles within a few clocks, as the model's step loop.
// At a block end (blk_done) the healthy-block counter hc, the closed-block
// counter cc and the rc clear are updated before the step in the same clock,
// as the model does. relay_en is the only combinational use of rst_n (REQ-20).
// LINK always trips from CLOSED; FAULT_EN[5] masks only its latch bit (D27).
// oc_ar (POLE role with OC_RECLOSE_EN, v0.6): IOC and SOC also take the
// auto-reclose branch from CLOSED (REQ-42); pole_prot hides their stale
// requests in TRIP_AR (D40). An IOC/SOC reclose needs RECLOSE_DLY + 1 healthy
// block ends, so its dead time is never below RECLOSE_DLY whole blocks (the first
// block end after the trip closes a partial block, D48). oc_ar = 0 is the v0.5 FSM.
//
// Parameters : none
// Ports      : clk, rst_n          in  1
//              req                 in  7    requests, bit n-1 = code n (pole_prot)
//              fault_en            in  6    FAULT_EN register (TEST never masked, LINK
//                                           masked for FAULT_LATCH only)
//              auto_start, auto_reclose  in 1  CTRL bits
//              oc_ar               in  1    IOC/SOC may auto-reclose (POLE, OC_RECLOSE_EN)
//              link_ok             in  1    from frame_parser
//              win_done            in  1    pulse: a window end was processed
//              blk_done, v_healthy in  1    pulse / level from fault_detect
//              start_dly, reclose_dly  in 16  blocks
//              reclose_max         in  4
//              rearm, force_trip   in  1    pulses (button or CMD.REARM, CMD.FORCE_TRIP)
//              remote_lko          in  1    pulse: LOCKOUT received over the radio (LoRa_Node copy)
//              state               out 3    trip_state_t
//              relay_closed        out 1    registered, = (state == ST_CLOSED)
//              relay_en            out 1    relay_closed & rst_n, to the pin
//              trip_led            out 1    state is TRIP_AR or LOCKOUT
//              first_fault         out 3    fault_code_t of the trip
//              latch               out 7    FAULT_LATCH
//              rc                  out 4    reclose count
//              trip_evt            out 1    one-cycle pulse: the relay left CLOSED
// Latency    : 1 clock per step
// Implements : REQ-17, REQ-18, REQ-20, REQ-21, REQ-22, REQ-23, REQ-24, REQ-42
// -----------------------------------------------------------------------------
module trip_fsm (
  input  logic                                   clk,
  input  logic                                   rst_n,
  input  logic [mc_pkg::N_FAULT-1:0]             req,
  input  logic [mc_pkg::W_FAULT_EN-1:0]          fault_en,
  input  logic                                   auto_start,
  input  logic                                   auto_reclose,
  input  logic                                   oc_ar,
  input  logic                                   link_ok,
  input  logic                                   win_done,
  input  logic                                   blk_done,
  input  logic                                   v_healthy,
  input  logic [mc_pkg::W_START_DLY-1:0]         start_dly,
  input  logic [mc_pkg::W_RECLOSE_DLY-1:0]       reclose_dly,
  input  logic [mc_pkg::RC_W-1:0]                reclose_max,
  input  logic                                   rearm,
  input  logic                                   force_trip,
  input  logic                                   remote_lko,      // LoRa_Node: LOCKOUT from the upstream pole (acts as force_trip)
  output mc_pkg::trip_state_t                    state,
  output logic                                   relay_closed,
  output logic                                   relay_en,
  output logic                                   trip_led,
  output mc_pkg::fault_code_t                    first_fault,
  output logic [mc_pkg::N_FAULT-1:0]             latch,
  output logic [mc_pkg::RC_W-1:0]                rc,
  output logic                                   trip_evt
);

  localparam int unsigned N_FAULT = mc_pkg::N_FAULT;
  localparam int unsigned HC_W    = mc_pkg::HC_W;
  localparam int unsigned RC_W    = mc_pkg::RC_W;
  localparam int unsigned CC_W    = $clog2(mc_pkg::RC_CLR_BLKS + 1);
  localparam logic [CC_W-1:0]    CC_CLR  = CC_W'(mc_pkg::RC_CLR_BLKS);
  localparam logic [CC_W-1:0]    CC_ONE  = CC_W'(1);
  localparam logic [HC_W-1:0]    HC_MAX  = '1;
  localparam logic [HC_W-1:0]    HC_ONE  = HC_W'(1);
  localparam logic [RC_W-1:0]    RC_ONE  = RC_W'(1);
  localparam logic [N_FAULT-1:0] HARD_MASK = N_FAULT'((1 << mc_pkg::FB_IOC) | (1 << mc_pkg::FB_SOC) |
                                                      (1 << mc_pkg::FB_MM) | (1 << mc_pkg::FB_TEST));
  localparam logic [N_FAULT-1:0] TEST_BIT  = N_FAULT'(1 << mc_pkg::FB_TEST);
  localparam logic [N_FAULT-1:0] LINK_BIT  = N_FAULT'(1 << mc_pkg::FB_LINK);

  mc_pkg::trip_state_t st_q, st_d;
  mc_pkg::fault_code_t first_d;
  logic [N_FAULT-1:0]  latch_d;
  logic [RC_W-1:0]     rc_d;
  logic [HC_W-1:0]     hc_q, hc_c, hc_d;
  logic [CC_W-1:0]     cc_q, cc_c, cc_d;
  logic [RC_W-1:0]     rc_c;
  logic                win_seen_q, win_c;
  logic [N_FAULT-1:0]  req_lat, req_en, hard;
  mc_pkg::fault_code_t code_en, code_hard;
  logic                ar_code;
  logic [mc_pkg::W_START_DLY-1:0]   start_min;            // max(START_DLY, 1)
  logic [mc_pkg::W_RECLOSE_DLY-1:0] reclose_min;          // max(RECLOSE_DLY, 1)
  logic                oc_first, reclose_ok;               // hc >= RECLOSE_DLY (+ 1 after IOC/SOC, D48)

  // Priority encoder: lowest bit first, IOC > SOC > MM > UV > OV > LINK > TEST
  function automatic mc_pkg::fault_code_t prio(input logic [N_FAULT-1:0] v);
    prio = mc_pkg::FC_NONE;
    for (int b = N_FAULT - 1; b >= 0; b--) begin
      if (v[b]) prio = mc_pkg::fault_code_t'(b + 1);
    end
  endfunction

  assign req_lat   = req & {1'b0, fault_en};                 // REQ-18: masked never latch
  assign req_en    = req_lat | (req & LINK_BIT);             // REQ-17: LINK (only in CLOSED) always trips
  assign hard      = req_en & HARD_MASK;
  assign code_en   = prio(req_en);
  assign code_hard = prio(hard);
  assign ar_code   = (code_en == mc_pkg::FC_UV) || (code_en == mc_pkg::FC_OV) ||
                     (code_en == mc_pkg::FC_LINK) ||
                     (oc_ar && ((code_en == mc_pkg::FC_IOC) || (code_en == mc_pkg::FC_SOC)));   // REQ-42
  assign win_c     = win_seen_q || win_done;
  assign start_min   = (start_dly == '0)   ? mc_pkg::W_START_DLY'(1)   : start_dly;
  assign reclose_min = (reclose_dly == '0) ? mc_pkg::W_RECLOSE_DLY'(1) : reclose_dly;
  assign oc_first    = (first_fault == mc_pkg::FC_IOC) || (first_fault == mc_pkg::FC_SOC);
  // two compares in parallel, no adder in series (timing); OC with RECLOSE_DLY 65535 never recloses
  assign reclose_ok  = oc_first ? (hc_c > reclose_min) : (hc_c >= reclose_min);

  // Block-end counters, applied before this clock's step (SPEC 11 D5, D6)
  always_comb begin
    hc_c = hc_q;
    cc_c = cc_q;
    rc_c = rc;
    if (blk_done) begin
      if (st_q == mc_pkg::ST_WAIT_V || st_q == mc_pkg::ST_TRIP_AR)
        hc_c = !v_healthy ? '0 : (hc_q == HC_MAX ? HC_MAX : hc_q + HC_ONE);
      else
        hc_c = '0;
      if (st_q == mc_pkg::ST_CLOSED) begin
        cc_c = (cc_q == CC_CLR) ? CC_CLR : cc_q + CC_ONE;
        if (cc_c == CC_CLR) rc_c = '0;
      end
    end
  end

  // Next state (SPEC 4.8 table)
  always_comb begin
    st_d    = st_q;
    first_d = first_fault;
    latch_d = latch;
    rc_d    = rc_c;
    if ((force_trip || remote_lko) && st_q != mc_pkg::ST_INIT) begin
      st_d    = mc_pkg::ST_LOCKOUT;
      latch_d = latch_d | TEST_BIT;
      // a real request in this clock outranks TEST (REQ-21); from CLOSED always written (D8)
      if (st_q == mc_pkg::ST_CLOSED || first_fault == mc_pkg::FC_NONE) first_d = prio(req_en | TEST_BIT);
    end else begin
      case (st_q)
        mc_pkg::ST_INIT: begin
          if (link_ok && win_c) st_d = auto_start ? mc_pkg::ST_WAIT_V : mc_pkg::ST_LOCKOUT;
        end
        mc_pkg::ST_WAIT_V: begin
          if (hard != '0) begin
            st_d    = mc_pkg::ST_LOCKOUT;
            first_d = code_hard;
          end else if (hc_c >= start_min) begin
            st_d = mc_pkg::ST_CLOSED;
          end
        end
        mc_pkg::ST_CLOSED: begin
          if (req_en != '0) begin
            first_d = code_en;                               // REQ-21
            st_d    = (ar_code && auto_reclose && rc_c < reclose_max) ?
                      mc_pkg::ST_TRIP_AR : mc_pkg::ST_LOCKOUT;
          end
        end
        mc_pkg::ST_TRIP_AR: begin
          if (rearm) begin
            st_d    = mc_pkg::ST_WAIT_V;                     // REQ-24
            first_d = mc_pkg::FC_NONE;
            latch_d = '0;
            rc_d    = '0;
          end else if (hard != '0) begin
            st_d    = mc_pkg::ST_LOCKOUT;                    // REQ-22
          end else if (reclose_ok) begin
            st_d    = mc_pkg::ST_CLOSED;                     // REQ-23, REQ-42
            rc_d    = rc_c + RC_ONE;
          end
        end
        mc_pkg::ST_LOCKOUT: begin
          if (rearm) begin
            st_d    = mc_pkg::ST_WAIT_V;
            first_d = mc_pkg::FC_NONE;
            latch_d = '0;
            rc_d    = '0;
          end
        end
        default: st_d = mc_pkg::ST_LOCKOUT;                  // safe: relay open
      endcase
    end
    latch_d = latch_d | req_lat;                             // D9
  end

  always_comb begin
    hc_d = hc_c;
    cc_d = cc_c;
    if (st_d != st_q && (st_d == mc_pkg::ST_WAIT_V || st_d == mc_pkg::ST_TRIP_AR)) hc_d = '0;
    if (st_d != st_q && st_d == mc_pkg::ST_CLOSED) cc_d = '0;
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st_q         <= mc_pkg::ST_INIT;
      first_fault  <= mc_pkg::FC_NONE;
      latch        <= '0;
      rc           <= '0;
      hc_q         <= '0;
      cc_q         <= '0;
      win_seen_q   <= 1'b0;
      relay_closed <= 1'b0;
      trip_led     <= 1'b0;
      trip_evt     <= 1'b0;
    end else begin
      st_q         <= st_d;
      first_fault  <= first_d;
      latch        <= latch_d;
      rc           <= rc_d;
      hc_q         <= hc_d;
      cc_q         <= cc_d;
      win_seen_q   <= win_c;
      relay_closed <= (st_d == mc_pkg::ST_CLOSED);
      trip_led     <= (st_d == mc_pkg::ST_TRIP_AR) || (st_d == mc_pkg::ST_LOCKOUT);
      trip_evt     <= (st_q == mc_pkg::ST_CLOSED) && (st_d != mc_pkg::ST_CLOSED);   // D10
    end
  end

  assign state    = st_q;
  assign relay_en = relay_closed & rst_n;                    // REQ-20: 0 in reset, even before a clock

`ifndef SYNTHESIS
  a_relay_reset: assert property (@(posedge clk) !rst_n |-> !relay_en)
    else $error("trip_fsm: relay_en in reset");                                       // REQ-20
  a_relay_closed_only: assert property (@(posedge clk) relay_en |-> st_q == mc_pkg::ST_CLOSED)
    else $error("trip_fsm: relay_en outside ST_CLOSED");                              // REQ-20
  a_open_outside_closed: assert property (@(posedge clk) disable iff (!rst_n)
    st_q != mc_pkg::ST_CLOSED |-> !relay_en)
    else $error("trip_fsm: relay closed outside ST_CLOSED");                          // REQ-21
  a_ar_only_soft: assert property (@(posedge clk) disable iff (!rst_n)
    st_q == mc_pkg::ST_CLOSED && st_d == mc_pkg::ST_TRIP_AR |->
      first_d inside {mc_pkg::FC_UV, mc_pkg::FC_OV, mc_pkg::FC_LINK} ||
      (oc_ar && first_d inside {mc_pkg::FC_IOC, mc_pkg::FC_SOC}))
    else $error("trip_fsm: auto-reclose after a hard fault");                         // REQ-22, REQ-42
  a_ar_never_mm_test: assert property (@(posedge clk) disable iff (!rst_n)
    st_q == mc_pkg::ST_TRIP_AR |-> !(first_fault inside {mc_pkg::FC_MM, mc_pkg::FC_TEST, mc_pkg::FC_NONE}))
    else $error("trip_fsm: TRIP_AR after MM, TEST or no fault");                      // REQ-22
  a_hard_locks: assert property (@(posedge clk) disable iff (!rst_n)
    st_q == mc_pkg::ST_TRIP_AR && hard != '0 && !rearm |=> st_q == mc_pkg::ST_LOCKOUT)
    else $error("trip_fsm: hard fault in TRIP_AR did not lock out");                  // REQ-22
  a_link_trips: assert property (@(posedge clk) disable iff (!rst_n)
    st_q == mc_pkg::ST_CLOSED && req[mc_pkg::FB_LINK] |=> st_q != mc_pkg::ST_CLOSED)
    else $error("trip_fsm: link lost while CLOSED, relay stayed closed");             // REQ-17
  a_rc_limit: assert property (@(posedge clk) disable iff (!rst_n) rc <= reclose_max || st_q != mc_pkg::ST_TRIP_AR)
    else $error("trip_fsm: rc above RECLOSE_MAX in TRIP_AR");                         // REQ-23
`endif

endmodule
