// -----------------------------------------------------------------------------
// efuse_ctrl  (GF180 chip, eFuse pass 2; 1 Dec 2026)
// Digital controller of the 24-fuse ID bank (analog macro efuse_bank24, asic/efuse/DESIGN.md: PDK eFuse cells, one
// 6 V program NMOS per fuse, a 24-way read multiplexer and ONE clocked comparator against a reference resistor). Fuse word (bit = 1: fuse blown):
//   [7:0]   POLE_ID (8-bit POLE field of the frames)
//   [15:8]  CFG = {VALID[15], EOL[14], CHAN[13:12], LOCK[11], spare[10:8]}
//   [23:16] CRC-8 (poly 0x07, init 0x00, mc_pkg::crc8) over [15:0] with LOCK masked to 0, low byte first
//   (LOCK is outside the CRC so it can be blown after the ID, without changing the CRC)
// Read (sequential): after reset rd_en goes high (read bias, fuse bus grounded); for each bit i: rd_sel = 1 << i,
// wait T_RD_US (settle), rd_latch for one clock (comparator strobe), sample q one clock later into fuse_q[i];
// after bit 23 rd_en and rd_sel drop. 24 x (T_RD_US + 2 clocks).
// ID: fused when VALID = 1, CRC correct and POLE_ID is not 0x00 / 0xFF; otherwise the strap pins (fallback).
// Program (only by UART): 'P' <pole> <cfg> 'Y' -> the controller adds the CRC, then pulses pgm_sel[i] for every
//   bit that must be 1 and is still 0, one fuse at a time, T_PGM_US each (ASSUMED program pulse), T_GAP_US apart,
//   then re-reads and verifies. Refused when LOCK is already blown (status 2) or when the new word would need an
//   already blown fuse to be intact (status 5: one-time programmable; only the same word, or the same word plus
//   LOCK, can be programmed again). Any byte other than 'Y' as the 4th byte aborts (status 3). VPP (program supply)
//   is an external pad: the controller cannot verify it.
// seq_open = 1 between 'P' and the 4th byte (the core masks its own one-byte commands 'U' / 'S' / 'E' then: pole and
//   cfg bytes can be 0x55 / 0x53 / 0x45). Bytes are only taken in S_IDLE: send 'P' after the boot read / program result.
// Status: ev_e pulses with st_code: 0 read done, 1 program done and verified, 2 refused (locked), 3 aborted,
//   4 program done but verify failed, 5 refused (conflicts with blown fuses). fuse_q, crc_ok, fused_valid, id_src (1 = fuse), locked for the status line.
// -----------------------------------------------------------------------------
module efuse_ctrl #(
  parameter int unsigned CLK_HZ   = 20_000_000,     // chip clock 20 MHz (3 Dec 2026; was 25 MHz)
  parameter int unsigned T_RD_US  = 2,              // read settle time per bit (select -> strobe)
  parameter int unsigned T_PGM_US = 10,             // program pulse per fuse (ASSUMED, see the design note)
  parameter int unsigned T_GAP_US = 10              // gap between pulses
) (
  input  logic        clk,
  input  logic        rst_n,
  // fuse bank
  output logic        rd_en,
  output logic        rd_latch,
  output logic [23:0] rd_sel,
  output logic [23:0] pgm_sel,
  input  logic        q,                            // comparator output: 1 = selected fuse programmed
  // straps and the resulting ID
  input  logic [7:0]  strap_pole,
  input  logic        strap_eol,
  input  logic [1:0]  strap_chan,
  output logic [7:0]  pole_id,
  output logic        eol,
  output logic [1:0]  chan,
  output logic        id_ready,                     // ID valid (fuses read once after reset)
  // UART command bytes
  input  logic        cmd_valid,
  input  logic [7:0]  cmd,
  // status
  output logic [23:0] fuse_q,
  output logic        crc_ok,
  output logic        fused_valid,
  output logic        id_src,
  output logic        locked,
  output logic        ev_e,
  output logic [2:0]  st_code,
  output logic        seq_open                      // a 'P' sequence is open: the next bytes are pole / cfg / confirm
);
  localparam int unsigned US = CLK_HZ / 1_000_000;
  localparam int unsigned TW = $clog2((T_RD_US > T_PGM_US ? (T_RD_US > T_GAP_US ? T_RD_US : T_GAP_US)
                                                          : (T_PGM_US > T_GAP_US ? T_PGM_US : T_GAP_US)) * US + 1);

  function automatic logic [7:0] crc8_16(input logic [15:0] w);
    logic [7:0] c;
    c = mc_pkg::crc8(mc_pkg::CRC8_INIT, w[7:0]);
    crc8_16 = mc_pkg::crc8(c, w[15:8] & 8'hF7);        // LOCK (bit 11) not covered
  endfunction

  typedef enum logic [2:0] {S_RD_ON, S_RD_LATCH, S_RD_SAMPLE, S_IDLE, S_PGM_PULSE, S_PGM_GAP} state_t;
  state_t      st;
  logic [TW-1:0] tmr;
  logic [4:0]  bi;                                    // bit index while programming
  logic [4:0]  rb;                                    // bit index while reading
  logic [22:0] rd_word;                               // bits 0..22 while reading (bit 23 goes straight to fuse_q)
  logic [23:0] target;
  logic        pgm_run;                               // read after programming = verify
  logic [1:0]  pc;                                    // UART program sequence: 0 idle, 1 got 'P', 2 got pole, 3 got cfg
  logic [7:0]  p_pole, p_cfg;
  logic [23:0] new_word;                              // word requested by 'P' pole cfg (CRC added)
  assign new_word = {crc8_16({p_cfg, p_pole}), p_cfg, p_pole};
  assign seq_open = (pc != 2'd0);

  assign crc_ok      = (crc8_16(fuse_q[15:0]) == fuse_q[23:16]);
  assign fused_valid = fuse_q[15] && crc_ok && (fuse_q[7:0] != 8'h00) && (fuse_q[7:0] != 8'hFF);
  assign locked      = fuse_q[11];
  assign id_src      = fused_valid;
  assign pole_id     = fused_valid ? fuse_q[7:0]   : strap_pole;
  assign eol         = fused_valid ? fuse_q[14]    : strap_eol;
  assign chan        = fused_valid ? fuse_q[13:12] : strap_chan;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st <= S_RD_ON; tmr <= TW'(T_RD_US * US); rd_en <= 1'b1; rd_latch <= 1'b0; pgm_sel <= '0; rd_sel <= 24'd1;
      rb <= '0; rd_word <= '0;
      fuse_q <= '0; id_ready <= 1'b0; bi <= '0; target <= '0; pgm_run <= 1'b0; pc <= '0;
      p_pole <= '0; p_cfg <= '0; ev_e <= 1'b0; st_code <= '0;
    end else begin
      ev_e <= 1'b0; rd_latch <= 1'b0;
      case (st)
        S_RD_ON: begin
          if (tmr != '0) tmr <= tmr - 1'b1;
          else begin rd_latch <= 1'b1; st <= S_RD_LATCH; end
        end
        S_RD_LATCH: st <= S_RD_SAMPLE;                  // rd_latch high for this clock: the bank captures q
        S_RD_SAMPLE: begin                              // q stable since the strobe: sample bit rb
          if (rb != 5'd23) begin
            rd_word[rb[4:0]] <= q; rb <= rb + 1'b1; rd_sel <= rd_sel << 1; tmr <= TW'(T_RD_US * US); st <= S_RD_ON;
          end else begin
            fuse_q <= {q, rd_word[22:0]}; rd_en <= 1'b0; rd_sel <= '0; id_ready <= 1'b1; st <= S_IDLE; ev_e <= 1'b1;
            if (pgm_run) st_code <= ({q, rd_word[22:0]} == target) ? 3'd1 : 3'd4; else st_code <= 3'd0;
            pgm_run <= 1'b0;
          end
        end
        S_IDLE: begin
          if (cmd_valid) begin
            case (pc)
              2'd0: if (cmd == "P") pc <= 2'd1;
              2'd1: begin p_pole <= cmd; pc <= 2'd2; end
              2'd2: begin p_cfg <= cmd; pc <= 2'd3; end
              default: begin
                pc <= 2'd0;
                if (cmd != "Y") begin ev_e <= 1'b1; st_code <= 3'd3; end
                else if (locked) begin ev_e <= 1'b1; st_code <= 3'd2; end
                else if ((fuse_q & ~new_word) != '0) begin ev_e <= 1'b1; st_code <= 3'd5; end
                else begin
                  target <= new_word;
                  bi <= '0; pgm_run <= 1'b1; st <= S_PGM_GAP; tmr <= TW'(T_GAP_US * US);
                end
              end
            endcase
          end
        end
        S_PGM_GAP: begin
          if (tmr != '0) tmr <= tmr - 1'b1;
          else if (bi == 5'd24) begin
            st <= S_RD_ON; rd_en <= 1'b1; rd_sel <= 24'd1; rb <= '0; tmr <= TW'(T_RD_US * US);
          end
          else if (target[bi] && !fuse_q[bi]) begin
            pgm_sel <= 24'(1) << bi; st <= S_PGM_PULSE; tmr <= TW'(T_PGM_US * US);
          end else bi <= bi + 1'b1;
        end
        S_PGM_PULSE: begin
          if (tmr != '0) tmr <= tmr - 1'b1;
          else begin pgm_sel <= '0; bi <= bi + 1'b1; st <= S_PGM_GAP; tmr <= TW'(T_GAP_US * US); end
        end
        default: st <= S_IDLE;
      endcase
    end
  end

`ifndef SYNTHESIS
  a_onehot: assert property (@(posedge clk) disable iff (!rst_n) $onehot0(pgm_sel))
    else $error("efuse_ctrl: more than one fuse selected");
  a_rdsel_onehot: assert property (@(posedge clk) disable iff (!rst_n) $onehot0(rd_sel))
    else $error("efuse_ctrl: more than one fuse selected for reading");
  a_no_pgm_read: assert property (@(posedge clk) disable iff (!rst_n) !(rd_en && (pgm_sel != '0)))
    else $error("efuse_ctrl: program pulse during read");
`endif
endmodule
