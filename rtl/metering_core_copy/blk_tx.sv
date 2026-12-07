// -----------------------------------------------------------------------------
// blk_tx
// Pole-role short packets (SPEC 5.2, v0.6) and their place on the ESP32 line,
// between telemetry_tx and uart_tx:
//   BLK (6 bytes): 0x5A, 0x13, NODE_ID, BSEQ, FLAGS, CRC-8
//   REC (6 bytes): 0x5A, 0x14, NODE_ID, REC, FFRC, CRC-8
// A request is held until uart_tx is ready; meanwhile telemetry_tx sees tx_ready
// low, so the short packet goes after the byte now on the line, before any
// queued packet and inside a packet in progress, which then continues unchanged
// (REQ-33, D37). BLK before REC. Requests of one kind merge while waiting (one
// pending each, latest fields). No request: telemetry_tx drives uart_tx directly
// (tel_ready = tx_ready, same cycle), as in v0.5.
//
// Parameters : none
// Ports      : clk, rst_n          in  1
//              blk_req, blk_flags  in  1/8  issue a BLK (pulse), its FLAGS (pole_prot)
//              rec_req, rec_byte, rec_ffrc  in  1/8/8  issue a REC, its REC and FFRC bytes
//              node_id             in  8    NODE_ID register
//              tel_start, tel_data in  1/8  byte from telemetry_tx
//              tel_ready           out 1    tx_ready for telemetry_tx
//              tx_ready            in  1    from uart_tx
//              tx_start, tx_data   out 1/8  to uart_tx
//              blk_sent            out 1    one-cycle pulse: a BLK packet starts (BLK_CNT)
// Latency    : first byte to uart_tx 2 cycles after a request when the line is free
// Implements : REQ-32, REQ-33, REQ-40
// -----------------------------------------------------------------------------
module blk_tx (
  input  logic                          clk,
  input  logic                          rst_n,
  input  logic                          blk_req,
  input  logic [7:0]                    blk_flags,
  input  logic                          rec_req,
  input  logic [7:0]                    rec_byte,
  input  logic [7:0]                    rec_ffrc,
  input  logic [mc_pkg::W_NODE_ID-1:0]  node_id,
  input  logic                          tel_start,
  input  logic [7:0]                    tel_data,
  output logic                          tel_ready,
  input  logic                          tx_ready,
  output logic                          tx_start,
  output logic [7:0]                    tx_data,
  output logic                          blk_sent
);

  localparam int unsigned LEN = mc_pkg::SPKT_LEN;
  localparam int unsigned IW  = $clog2(LEN);
  localparam logic [IW-1:0] IDX_CRC = IW'(LEN - 1);
  localparam logic [IW-1:0] IDX_ONE = IW'(1);

  logic                      blk_pend_q, rec_pend_q, act_q;
  logic [7:0]                bflags_q, rbyte_q, rffrc_q, bseq_q, crc_q;
  logic [IW-1:0]             idx_q;
  logic [LEN-2:0][7:0]       pk_q;                           // bytes 0-4; byte 5 = CRC
  logic                      start_pkt, byte_go, last;
  logic [7:0]                cur;

  assign start_pkt = !act_q && (blk_pend_q || rec_pend_q) && tx_ready;
  assign byte_go   = act_q && tx_ready;
  assign last      = (idx_q == IDX_CRC);
  assign cur       = last ? crc_q : pk_q[idx_q];
  assign tel_ready = tx_ready && !act_q && !blk_pend_q && !rec_pend_q;
  assign tx_start  = byte_go || tel_start;
  assign tx_data   = act_q ? cur : tel_data;
  assign blk_sent  = start_pkt && blk_pend_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      blk_pend_q <= 1'b0;
      rec_pend_q <= 1'b0;
      act_q      <= 1'b0;
      bflags_q   <= '0;
      rbyte_q    <= '0;
      rffrc_q    <= '0;
      bseq_q     <= '0;
      crc_q      <= mc_pkg::CRC8_INIT;
      idx_q      <= '0;
      pk_q       <= '0;
    end else begin
      if (start_pkt) begin
        act_q <= 1'b1;
        idx_q <= '0;
        crc_q <= mc_pkg::CRC8_INIT;
        if (blk_pend_q) begin
          pk_q       <= {bflags_q, bseq_q, node_id, mc_pkg::PKT_BLK, mc_pkg::PKT_SYNC};
          bseq_q     <= bseq_q + 8'd1;
          blk_pend_q <= 1'b0;
        end else begin
          pk_q       <= {rffrc_q, rbyte_q, node_id, mc_pkg::PKT_REC, mc_pkg::PKT_SYNC};
          rec_pend_q <= 1'b0;
        end
      end else if (byte_go) begin
        crc_q <= mc_pkg::crc8(crc_q, cur);
        idx_q <= idx_q + IDX_ONE;
        if (last) act_q <= 1'b0;
      end
      // a request in the start clock stays pending for the next packet
      if (blk_req) begin
        blk_pend_q <= 1'b1;
        bflags_q   <= blk_flags;
      end
      if (rec_req) begin
        rec_pend_q <= 1'b1;
        rbyte_q    <= rec_byte;
        rffrc_q    <= rec_ffrc;
      end
    end
  end

`ifndef SYNTHESIS
  a_one_source: assert property (@(posedge clk) disable iff (!rst_n) !(byte_go && tel_start))
    else $error("blk_tx: telemetry_tx and blk_tx started a byte in the same cycle");  // REQ-33
  a_tel_held: assert property (@(posedge clk) disable iff (!rst_n)
    (act_q || blk_pend_q || rec_pend_q) |-> !tel_ready)
    else $error("blk_tx: telemetry_tx not held while a short packet waits");          // REQ-33
`endif

endmodule
