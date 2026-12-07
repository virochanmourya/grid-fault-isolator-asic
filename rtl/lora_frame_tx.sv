// -----------------------------------------------------------------------------
// lora_frame_tx
// Frame builder for the v0.3 minimal message set (byte format = spec v0.2, see
// lora_pkt_defs.vh). Purely combinational: the radio controller asks for byte
// tx_idx and gets tx_byte in the same cycle; tx_len is the frame length.
//   K_BLOCK   3 B  {TYPE BLOCK | COPY2, GROUP, MY_POLE}           (no header, no SEQ)
//   K_LOCKOUT 8 B  header (ACKREQ) + EVT_ID + CAUSE<<4
//   K_ACK     8 B  header + ACKED_SEQ + {STATUS, ACKED_TYPE[3:0]}
//   K_EVENT  12 B  header (ACKREQ) + CODE + ARG[15:0] + STAT + AGE[15:0]
//   K_TEST   16 B  bring-up TEST frame (lora_pkt_model.test_frame)
// Header: TYPE[7:3] | ACKREQ | RETX | MIC=0, GROUP, SRC[11:4], {SRC[3:0], DST[11:8]},
// DST[7:0], SEQ. SRC = {my_pole, 4'h0} (pole nodes, SUB 0).
//
// Ports : kind 3, flag_retx 1 (RETX on a retry, COPY2 on a BLOCK), group 8, my_pole 8,
//         dst 12, seq 8, a0/a1 8 (LOCKOUT: EVT_ID, CAUSE | ACK: ACKED_SEQ, ACKED_TYPE),
//         status 4 (ACK), ev_code 8, ev_arg 16, ev_stat 8, ev_age 16, test_seq 16,
//         tx_idx 6 in, tx_len 6 / tx_byte 8 out
// -----------------------------------------------------------------------------
module lora_frame_tx (
  input  logic [2:0]  kind,
  input  logic        flag_retx,
  input  logic [7:0]  group,
  input  logic [7:0]  my_pole,
  input  logic [11:0] dst,
  input  logic [7:0]  seq,
  input  logic [7:0]  a0,
  input  logic [7:0]  a1,
  input  logic [3:0]  status,
  input  logic [7:0]  ev_code,
  input  logic [15:0] ev_arg,
  input  logic [7:0]  ev_stat,
  input  logic [15:0] ev_age,
  input  logic [15:0] test_seq,
  input  logic [5:0]  tx_idx,
  output logic [5:0]  tx_len,
  output logic [7:0]  tx_byte
);

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam logic [2:0] K_BLOCK = 3'd0, K_LOCKOUT = 3'd1, K_ACK = 3'd2, K_EVENT = 3'd3, K_TEST = 3'd4;

  logic [4:0]  typ;
  logic        ackreq;
  logic [11:0] src;
  logic [7:0]  hdr [6];
  logic [7:0]  ts;

  assign src = {my_pole, 4'h0};
  assign ts  = test_seq[7:0];

  always_comb begin
    case (kind)
      K_LOCKOUT: begin typ = T_LOCKOUT; ackreq = 1'b1; tx_len = 6'(LEN_LOCKOUT); end
      K_ACK:     begin typ = T_ACK;     ackreq = 1'b0; tx_len = 6'(LEN_ACK);     end
      K_EVENT:   begin typ = T_EVENT;   ackreq = 1'b1; tx_len = 6'(LEN_EVENT);   end
      K_TEST:    begin typ = T_TEST;    ackreq = 1'b0; tx_len = 6'd16;           end
      default:   begin typ = T_BLOCK;   ackreq = 1'b0; tx_len = 6'(LEN_BLOCK);   end
    endcase
    hdr[0] = {typ, ackreq, flag_retx, 1'b0};
    hdr[1] = group;
    hdr[2] = src[11:4];
    hdr[3] = {src[3:0], dst[11:8]};
    hdr[4] = dst[7:0];
    hdr[5] = seq;
  end

  always_comb begin
    tx_byte = 8'h00;
    if (kind == K_BLOCK) begin
      case (tx_idx)
        6'd0:    tx_byte = {T_BLOCK, 1'b0, flag_retx, 1'b0};
        6'd1:    tx_byte = group;
        6'd2:    tx_byte = my_pole;
        default: tx_byte = 8'h00;
      endcase
    end else if (kind == K_TEST) begin
      case (tx_idx)
        6'd0:    tx_byte = {T_TEST, 3'b000};
        6'd1:    tx_byte = group;
        6'd2:    tx_byte = my_pole;
        6'd3:    tx_byte = 8'h0F;
        6'd4:    tx_byte = 8'hFF;
        6'd5:    tx_byte = ts;
        6'd6:    tx_byte = test_seq[15:8];
        6'd7:    tx_byte = ts;
        default: tx_byte = (tx_idx < 6'd16) ? ((ts + ({5'b0, tx_idx[2:0]} * 8'd59)) ^ 8'hA5) : 8'h00;
      endcase
    end else if (tx_idx < 6'd6) begin
      tx_byte = hdr[tx_idx[2:0]];
    end else begin
      case (kind)
        K_LOCKOUT: tx_byte = (tx_idx == 6'd6) ? a0 : (tx_idx == 6'd7) ? {a1[3:0], 4'h0} : 8'h00;
        K_ACK:     tx_byte = (tx_idx == 6'd6) ? a0 : (tx_idx == 6'd7) ? {status, a1[3:0]} : 8'h00;
        default: begin                                                    // K_EVENT
          case (tx_idx)
            6'd6:    tx_byte = ev_code;
            6'd7:    tx_byte = ev_arg[15:8];
            6'd8:    tx_byte = ev_arg[7:0];
            6'd9:    tx_byte = ev_stat;
            6'd10:   tx_byte = ev_age[15:8];
            6'd11:   tx_byte = ev_age[7:0];
            default: tx_byte = 8'h00;
          endcase
        end
      endcase
    end
  end

  logic unused_ok;
  assign unused_ok = &{1'b0, a1[7:4]};

endmodule
