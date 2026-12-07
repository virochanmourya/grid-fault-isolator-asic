// -----------------------------------------------------------------------------
// cmd_parser
// ESP32 command frames (SPEC 5.2): 0xC3, OP (0x57 write / 0x52 read), ADDR,
// DATA[31:0] big-endian, CRC-8 over bytes 0-6. A good frame gives one cmd_valid
// pulse. Bad CRC or an unknown OP: CMD_ERR++ and nothing else (REQ-28, D13).
// A good block-in frame (OP 0x42) is ignored without an error (D43).
// A byte gap of more than CMD_GAP_MS (on the 11th ms tick), or a framing error,
// aborts the frame silently; the parser then hunts for the next 0xC3.
// BLK_MODE = 1 (second instance, same byte stream, so both stay in step): only
// OP 0x42 frames give cmd_valid (cmd_addr = sender NODE_ID, cmd_data reserved),
// cmd_err counts 0x42 frames with a bad CRC (BLK_ERR), other frames are ignored.
//
// Parameters : BLK_MODE  0 = commands (default), 1 = block-in frames (REQ-39)
// Ports      : clk, rst_n          in  1
//              rx_data/valid/ferr  in  8/1/1  from uart_rx (ESP32)
//              tick_ms             in  1    from tick_gen
//              cnt_rst             in  1    CMD.CNT_RST pulse
//              cmd_valid           out 1    one-cycle pulse, fields below valid
//              cmd_write           out 1    1 = write, 0 = read
//              cmd_addr, cmd_data  out 8/32
//              cmd_err             out 16   CMD_ERR (BLK_MODE: BLK_ERR), saturating
// Latency    : cmd_valid 1 cycle after the strobe of the CRC byte
// Implements : REQ-28, REQ-39
// -----------------------------------------------------------------------------
module cmd_parser #(
  parameter bit BLK_MODE = 1'b0
) (
  input  logic                           clk,
  input  logic                           rst_n,
  input  logic [7:0]                     rx_data,
  input  logic                           rx_valid,
  input  logic                           rx_ferr,
  input  logic                           tick_ms,
  input  logic                           cnt_rst,
  output logic                           cmd_valid,
  output logic                           cmd_write,
  output logic [mc_pkg::ADDR_W-1:0]      cmd_addr,
  output logic [mc_pkg::DATA_W-1:0]      cmd_data,
  output logic [mc_pkg::W_CNT16-1:0]     cmd_err
);

  localparam int unsigned CMD_LEN = mc_pkg::CMD_LEN;
  localparam logic [2:0]  IDX_CRC = 3'(CMD_LEN - 1);
  localparam int unsigned GAP_W   = $clog2(mc_pkg::CMD_GAP_MS + 2);
  localparam logic [GAP_W-1:0] GAP_ABORT = GAP_W'(mc_pkg::CMD_GAP_MS + 1);  // > 10 ms
  localparam logic [GAP_W-1:0] GAP_ONE   = GAP_W'(1);
  localparam logic [mc_pkg::W_CNT16-1:0] ERR_MAX = '1;

  logic             collect_q;
  logic [2:0]       idx_q;                                   // index of the next byte, 1..7
  logic [7:0]       crc_q;
  logic [5:0][7:0]  buf_q;                                   // bytes 1..6: OP, ADDR, DATA
  logic [GAP_W-1:0] gap_q;                                   // ms ticks since the last byte

  logic strobe, crc_byte, crc_ok, good, bad, op_cmd, op_blk, gap_abort;

  assign strobe    = rx_valid || rx_ferr;
  assign crc_byte  = collect_q && rx_valid && (idx_q == IDX_CRC);
  assign crc_ok    = (rx_data == crc_q);
  assign op_cmd    = (buf_q[0] == mc_pkg::OP_WRITE) || (buf_q[0] == mc_pkg::OP_READ);
  assign op_blk    = (buf_q[0] == mc_pkg::OP_BLOCK);
  assign good      = crc_byte && crc_ok && (BLK_MODE ? op_blk : op_cmd);
  assign bad       = BLK_MODE ? (crc_byte && op_blk && !crc_ok)                  // BLK_ERR
                              : (crc_byte && !(crc_ok && (op_cmd || op_blk)));   // CMD_ERR (D13, D43)
  assign gap_abort = collect_q && !strobe && tick_ms && (gap_q + GAP_ONE == GAP_ABORT);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      collect_q <= 1'b0;
      idx_q     <= '0;
      crc_q     <= mc_pkg::CRC8_INIT;
      buf_q     <= '0;
      gap_q     <= '0;
    end else begin
      if (strobe)       gap_q <= '0;
      else if (tick_ms && gap_q != GAP_ABORT) gap_q <= gap_q + GAP_ONE;
      if (rx_ferr || gap_abort || crc_byte) begin
        collect_q <= 1'b0;                                   // done, or aborted silently
      end else if (!collect_q && rx_valid && rx_data == mc_pkg::CMD_SYNC) begin
        collect_q <= 1'b1;
        idx_q     <= 3'd1;
        crc_q     <= mc_pkg::crc8(mc_pkg::CRC8_INIT, rx_data);
      end else if (collect_q && rx_valid) begin
        buf_q[idx_q - 3'd1] <= rx_data;
        idx_q <= idx_q + 3'd1;
        crc_q <= mc_pkg::crc8(crc_q, rx_data);
      end
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cmd_valid <= 1'b0;
      cmd_write <= 1'b0;
      cmd_addr  <= '0;
      cmd_data  <= '0;
      cmd_err   <= '0;
    end else begin
      cmd_valid <= good;
      if (good) begin
        cmd_write <= (buf_q[0] == mc_pkg::OP_WRITE);
        cmd_addr  <= buf_q[1];
        cmd_data  <= {buf_q[2], buf_q[3], buf_q[4], buf_q[5]};
      end
      if (cnt_rst)                                       cmd_err <= '0;
      else if (bad && cmd_err != ERR_MAX)                cmd_err <= cmd_err + 16'd1;   // D13
    end
  end

`ifndef SYNTHESIS
  a_idx_range: assert property (@(posedge clk) disable iff (!rst_n)
    collect_q |-> (idx_q >= 3'd1 && idx_q <= IDX_CRC))
    else $error("cmd_parser: byte index %0d outside a frame", idx_q);                // REQ-28
`endif

endmodule
