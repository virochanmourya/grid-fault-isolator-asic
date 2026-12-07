// -----------------------------------------------------------------------------
// lora_frame_rx
// Parser and receive filter for the v0.3 minimal message set. Bytes arrive from
// sx127x_ctl (rx_bvalid/rx_bidx/rx_bdata, then rx_done with rx_len); frames with a
// bad radio CRC never get here (F0 is in the controller). All stages are evaluated
// at rx_done; the result is registered one clock later:
//   F1 profile : SF6 implicit carries BLOCK only; SF7 never carries BLOCK; FSK carries all
//   F2 format  : TYPE in {BLOCK, LOCKOUT, ACK, EVENT, TEST}, MIC = 0, length = LEN(TYPE);
//                every other type (reserved in v0.3) is dropped here; TEST needs test_en
//   F3 group   : GROUP = group
//   F4 dest    : (not BLOCK) DST = my address, BCAST, ALLPOLE, or NBR from a neighbour
//   F5 source  : BLOCK from a downstream pole (dn0/dn1), LOCKOUT from the upstream pole,
//                ACK from a neighbour (the FSM checks it against its pending request)
//   F8 dup     : same {SRC, SEQ, TYPE} as the last frame from that neighbour -> msg_dup
//                (delivered, so a LOCKOUT duplicate can be re-ACKed with OK_DUP)
// Dropped frames increment cnt_drop[stage] (saturating) and set last_drop.
//
// Ports : rx stream from sx127x_ctl; prof_cur 2; config group/my_pole/up_pole/dn0/dn1 8,
//         dn0_en/dn1_en/test_en 1; msg_* outputs valid with msg_valid (1 clock)
// -----------------------------------------------------------------------------
module lora_frame_rx (
  input  logic        clk,
  input  logic        rst_n,
  input  logic        rx_bvalid,
  input  logic [5:0]  rx_bidx,
  input  logic [7:0]  rx_bdata,
  input  logic        rx_done,
  input  logic [5:0]  rx_len,
  input  logic [7:0]  rx_rssi,
  input  logic [1:0]  prof_cur,
  input  logic [7:0]  group,
  input  logic [7:0]  my_pole,
  input  logic [7:0]  up_pole,
  input  logic [7:0]  dn0,
  input  logic        dn0_en,
  input  logic [7:0]  dn1,
  input  logic        dn1_en,
  input  logic        test_en,
  output logic        msg_valid,
  output logic [4:0]  msg_type,
  output logic [7:0]  msg_src_pole,
  output logic [3:0]  msg_src_sub,
  output logic [7:0]  msg_seq,
  output logic        msg_ackreq,
  output logic        msg_retx,
  output logic        msg_dup,
  output logic [7:0]  msg_b6,
  output logic [7:0]  msg_b7,
  output logic [7:0]  msg_rssi,
  output logic [15:0] msg_test_seq,
  output logic [7:0]  cnt_ok,
  output logic [7:0][7:0] cnt_drop,     // [k-1] = frames dropped at stage Fk
  output logic [3:0]  last_drop
);

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  logic [7:0] b [16];
  always_ff @(posedge clk) begin
    if (rx_bvalid && rx_bidx < 6'd16) b[rx_bidx[3:0]] <= rx_bdata;
  end

  // ---- decode (combinational, valid at rx_done) ----
  logic [4:0]  typ;
  logic        f_ack, f_retx, f_mic;
  logic [11:0] dst, my_addr;
  logic [3:0]  ssub;
  logic [7:0]  spole;
  logic        is_block, is_dn, is_up, is_nbr;
  logic [5:0]  exp_len;
  logic        type_ok;
  logic [3:0]  stage;            // 0 = accepted, else first failing stage

  assign typ     = b[0][7:3];
  assign f_ack   = b[0][2];
  assign f_retx  = b[0][1];
  assign f_mic   = b[0][0];
  assign is_block = (typ == T_BLOCK);
  assign ssub    = is_block ? 4'h0 : b[3][7:4];
  assign dst     = {b[3][3:0], b[4]};
  assign spole   = b[2];
  assign my_addr = {my_pole, 4'h0};
  assign is_dn   = (ssub == 4'h0) && ((dn0_en && spole == dn0) || (dn1_en && spole == dn1));
  assign is_up   = (ssub == 4'h0) && (spole == up_pole);
  assign is_nbr  = is_dn || is_up;

  always_comb begin
    type_ok = 1'b1;
    case (typ)
      T_BLOCK:   exp_len = 6'(LEN_BLOCK);
      T_LOCKOUT: exp_len = 6'(LEN_LOCKOUT);
      T_ACK:     exp_len = 6'(LEN_ACK);
      T_EVENT:   exp_len = 6'(LEN_EVENT);
      T_TEST:    begin exp_len = 6'd16; type_ok = test_en; end
      default:   begin exp_len = 6'd0;  type_ok = 1'b0;    end
    endcase
  end

  always_comb begin
    stage = 4'd0;
    if ((prof_cur == PROF_SF6 && !is_block) || (prof_cur == PROF_SF7 && is_block))
      stage = 4'd1;
    else if (!type_ok || f_mic || rx_len != exp_len)
      stage = 4'd2;
    else if (b[1] != group)
      stage = 4'd3;
    else if (!is_block && !(dst == my_addr || dst == ADDR_BCAST || dst == ADDR_ALLPOLE ||
                            (dst == ADDR_NBR && is_nbr)))
      stage = 4'd4;
    else if ((is_block && !is_dn) || (typ == T_LOCKOUT && !is_up) || (typ == T_ACK && !is_nbr))
      stage = 4'd5;
  end

  // ---- duplicate table: last {SEQ, TYPE} from UP, DN0, DN1 ----
  logic [12:0] d_up, d_dn0, d_dn1;          // {valid, type, seq}
  logic        dup_now;
  always_comb begin
    dup_now = 1'b0;
    if (!is_block) begin
      if (is_up && d_up[12] && d_up[11:0] == {typ[3:0], b[5]}) dup_now = 1'b1;
      if (dn0_en && spole == dn0 && ssub == 4'h0 && d_dn0[12] && d_dn0[11:0] == {typ[3:0], b[5]}) dup_now = 1'b1;
      if (dn1_en && spole == dn1 && ssub == 4'h0 && d_dn1[12] && d_dn1[11:0] == {typ[3:0], b[5]}) dup_now = 1'b1;
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      msg_valid <= 1'b0; msg_type <= '0; msg_src_pole <= '0; msg_src_sub <= '0; msg_seq <= '0;
      msg_ackreq <= 1'b0; msg_retx <= 1'b0; msg_dup <= 1'b0; msg_b6 <= '0; msg_b7 <= '0;
      msg_rssi <= '0; msg_test_seq <= '0; cnt_ok <= '0; last_drop <= '0;
      cnt_drop <= '0;
      d_up <= '0; d_dn0 <= '0; d_dn1 <= '0;
    end else begin
      msg_valid <= 1'b0;
      if (rx_done) begin
        if (stage == 4'd0) begin
          msg_valid    <= 1'b1;
          msg_type     <= typ;
          msg_src_pole <= spole;
          msg_src_sub  <= ssub;
          msg_seq      <= is_block ? 8'h00 : b[5];
          msg_ackreq   <= f_ack;
          msg_retx     <= f_retx;
          msg_dup      <= dup_now;
          msg_b6       <= b[6];
          msg_b7       <= b[7];
          msg_rssi     <= rx_rssi;
          msg_test_seq <= {b[6], b[5]};
          if (cnt_ok != 8'hFF) cnt_ok <= cnt_ok + 8'd1;
          if (!is_block && typ != T_TEST) begin
            if (is_up)                                  d_up  <= {1'b1, typ[3:0], b[5]};
            if (dn0_en && spole == dn0 && ssub == 4'h0) d_dn0 <= {1'b1, typ[3:0], b[5]};
            if (dn1_en && spole == dn1 && ssub == 4'h0) d_dn1 <= {1'b1, typ[3:0], b[5]};
          end
        end else begin
          last_drop <= stage;
          if (cnt_drop[stage[2:0] - 3'd1] != 8'hFF) cnt_drop[stage[2:0] - 3'd1] <= cnt_drop[stage[2:0] - 3'd1] + 8'd1;
        end
      end
    end
  end

endmodule
