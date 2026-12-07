// -----------------------------------------------------------------------------
// frame_parser
// Teensy frame sync, CRC, gap resync, sequence check, link timeout and link
// counters. The only module that knows the frame layout (SPEC 5.1): 0xA5, SEQ,
// V, IA, IB (16 bit big-endian, raw in the top SAMPLE_W bits), CRC-8 over
// bytes 0-7. Gap rules per SPEC 11 D11, measured in cycles between uart_rx
// strobes: a 0xA5 starts a frame if >= (10+GAP_BITS) bit times after the
// previous strobe; inside a frame, no strobe for (11+GAP_BITS) bit times aborts.
// A SEQ jump above DROP_RESYNC_MAX is a resync, not a drop (REQ-04, D30).
//
// Parameters : CLK_HZ, BAUD   Teensy link clock and bit rate (as uart_rx)
//              GAP_BITS       inter-frame idle for sync, 0 = off
//              SAMPLE_W       raw field width, left-justified in 16 bits
//              DROP_RESYNC_MAX largest SEQ jump counted as dropped frames (1..255)
// Ports      : clk, rst_n          in  1
//              rx_data/valid/ferr  in  8/1/1  from uart_rx
//              tick_us             in  1    from tick_gen
//              link_to_us          in  16   LINK_TO_US register, us
//              cnt_rst             in  1    CMD.CNT_RST pulse
//              sample_valid        out 1    one-cycle pulse per accepted frame
//              raw                 out 3x16 V, IA, IB, UQ16.0, low 16-SAMPLE_W bits 0
//              drop_n              out 8    frames missing before this one (0 after
//                                           reset, link loss or a resync)
//              link_ok             out 1    valid frame within LINK_TO_US us
//              frames_ok           out 32   wraps
//              dropped, crc_err,
//              framing_err, resync out 16   saturate at 65535
// Latency    : sample_valid 1 cycle after the strobe of byte 8
// Implements : REQ-02, REQ-03, REQ-04, REQ-05
// -----------------------------------------------------------------------------
module frame_parser #(
  parameter int unsigned CLK_HZ   = mc_pkg::CLK_HZ_DEFAULT,
  parameter int unsigned BAUD     = mc_pkg::UART_IN_BAUD_DEFAULT,
  parameter int unsigned GAP_BITS = mc_pkg::GAP_BITS_DEFAULT,
  parameter int unsigned SAMPLE_W = mc_pkg::SAMPLE_W_DEFAULT,
  parameter int unsigned DROP_RESYNC_MAX = mc_pkg::DROP_RESYNC_MAX_DEFAULT
) (
  input  logic                                          clk,
  input  logic                                          rst_n,
  input  logic [7:0]                                    rx_data,
  input  logic                                          rx_valid,
  input  logic                                          rx_ferr,
  input  logic                                          tick_us,
  input  logic [mc_pkg::W_LINK_TO_US-1:0]               link_to_us,
  input  logic                                          cnt_rst,
  output logic                                          sample_valid,
  output logic [mc_pkg::N_CH-1:0][mc_pkg::RAW_W-1:0]    raw,
  output logic [7:0]                                    drop_n,
  output logic                                          link_ok,
  output logic [mc_pkg::W_CNT32-1:0]                    frames_ok,
  output logic [mc_pkg::W_CNT16-1:0]                    dropped,
  output logic [mc_pkg::W_CNT16-1:0]                    crc_err,
  output logic [mc_pkg::W_CNT16-1:0]                    framing_err,
  output logic [mc_pkg::W_CNT16-1:0]                    resync
);

  localparam logic [7:0]   FRAME_SYNC = 8'hA5;            // = frame version 1
  localparam int unsigned  FRAME_LEN  = 9;
  localparam int unsigned  RAW_W      = mc_pkg::RAW_W;
  localparam int unsigned  N_CH       = mc_pkg::N_CH;
  localparam int unsigned  CNT16      = mc_pkg::W_CNT16;
  localparam int unsigned  LTO_W      = mc_pkg::W_LINK_TO_US;

  localparam int unsigned  DIV        = (CLK_HZ + BAUD / 2) / BAUD;
  localparam int unsigned  START_CYC  = (10 + GAP_BITS) * DIV;    // strobe-to-strobe
  localparam int unsigned  ABORT_CYC  = (11 + GAP_BITS) * DIV;
  localparam int unsigned  GAP_W      = $clog2(ABORT_CYC + 1);
  localparam logic [GAP_W-1:0] GAP_SAT     = GAP_W'(ABORT_CYC);
  localparam logic [GAP_W-1:0] START_LAST  = GAP_W'(START_CYC - 1);
  localparam logic [GAP_W-1:0] ABORT_LAST  = GAP_W'(ABORT_CYC - 1);
  localparam logic [GAP_W-1:0] GAP_ONE     = GAP_W'(1);
  localparam logic [3:0]       IDX_CRC     = 4'(FRAME_LEN - 1);
  localparam logic [RAW_W-1:0] RAW_MASK    = RAW_W'(((1 << SAMPLE_W) - 1) << (RAW_W - SAMPLE_W));
  localparam logic [CNT16-1:0] CNT16_MAX   = '1;
  localparam logic [LTO_W-1:0] LTO_MAX     = '1;
  localparam logic [LTO_W-1:0] LTO_ONE     = LTO_W'(1);
  localparam logic [7:0]       DROP_MAX    = 8'(DROP_RESYNC_MAX);

  logic             collect_q;                // inside a frame
  logic [3:0]       idx_q;                    // index of the next byte, 1..8
  logic [7:0]       crc_q;                    // CRC over the bytes so far
  logic [6:0][7:0]  buf_q;                    // bytes 1..7: SEQ, V, IA, IB
  logic [GAP_W-1:0] gap_q;                    // cycles since the last strobe, saturating
  logic [7:0]       last_seq_q;
  logic [LTO_W-1:0] lk_cnt_q;                 // us since the last accepted frame

  logic             strobe, gap_ok, abort, sync_hit, crc_byte, frame_good, resync_hit;
  logic [7:0]       seq, drop_raw, drop_calc;
  logic [CNT16:0]   dropped_sum;
  logic [LTO_W:0]   lk_next;

  assign strobe     = rx_valid || rx_ferr;
  assign gap_ok     = (GAP_BITS == 0) || (gap_q >= START_LAST);
  assign abort      = collect_q && (GAP_BITS != 0) && !strobe && (gap_q == ABORT_LAST);
  assign sync_hit   = !collect_q && rx_valid && (rx_data == FRAME_SYNC) && gap_ok;
  assign crc_byte   = collect_q && rx_valid && (idx_q == IDX_CRC);
  assign frame_good = crc_byte && (rx_data == crc_q);
  assign seq        = buf_q[0];
  assign drop_raw   = link_ok ? (seq - last_seq_q - 8'd1) : 8'd0;   // mod 256 (REQ-04)
  assign resync_hit = (drop_raw > DROP_MAX);                         // D30
  assign drop_calc  = resync_hit ? 8'd0 : drop_raw;
  assign dropped_sum = {1'b0, dropped} + {{(CNT16 - 7){1'b0}}, drop_calc};
  assign lk_next    = {1'b0, lk_cnt_q} + {{LTO_W{1'b0}}, 1'b1};

  // gap timer
  always_ff @(posedge clk) begin
    if (!rst_n)           gap_q <= GAP_SAT;   // reset counts as an infinite idle
    else if (strobe)      gap_q <= '0;
    else if (gap_q != GAP_SAT) gap_q <= gap_q + GAP_ONE;
  end

  // frame assembly
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      collect_q <= 1'b0;
      idx_q     <= '0;
      crc_q     <= mc_pkg::CRC8_INIT;
      buf_q     <= '0;
    end else if (rx_ferr || abort || crc_byte) begin
      collect_q <= 1'b0;                      // frame ends: done, bad stop bit or gap
    end else if (sync_hit) begin
      collect_q <= 1'b1;
      idx_q     <= 4'd1;
      crc_q     <= mc_pkg::crc8(mc_pkg::CRC8_INIT, rx_data);
    end else if (collect_q && rx_valid) begin
      buf_q[idx_q - 4'd1] <= rx_data;
      idx_q     <= idx_q + 4'd1;
      crc_q     <= mc_pkg::crc8(crc_q, rx_data);
    end
  end

  // accepted frame: outputs, sequence, counters
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      sample_valid <= 1'b0;
      raw          <= '0;
      drop_n       <= '0;
      last_seq_q   <= '0;
      frames_ok    <= '0;
      dropped      <= '0;
      crc_err      <= '0;
      framing_err  <= '0;
      resync       <= '0;
    end else begin
      sample_valid <= frame_good;
      if (frame_good) begin
        for (int ch = 0; ch < N_CH; ch++) begin
          raw[ch] <= {buf_q[1 + 2 * ch], buf_q[2 + 2 * ch]} & RAW_MASK;
        end
        drop_n     <= drop_calc;
        last_seq_q <= seq;
      end
      if (cnt_rst) begin
        frames_ok   <= '0;
        dropped     <= '0;
        crc_err     <= '0;
        framing_err <= '0;
        resync      <= '0;
      end else begin
        if (frame_good) begin
          frames_ok <= frames_ok + 32'd1;                                   // wraps (D12)
          dropped   <= dropped_sum[CNT16] ? CNT16_MAX : dropped_sum[CNT16-1:0];
          if (resync_hit && resync != CNT16_MAX) resync <= resync + 16'd1;
        end
        if (crc_byte && !frame_good && crc_err != CNT16_MAX) crc_err <= crc_err + 16'd1;
        if ((rx_ferr || abort) && framing_err != CNT16_MAX) framing_err <= framing_err + 16'd1;
      end
    end
  end

  // link timeout (REQ-05): link_ok drops on the LINK_TO_US-th tick after a frame
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      link_ok  <= 1'b0;
      lk_cnt_q <= '0;
    end else if (frame_good) begin
      link_ok  <= 1'b1;
      lk_cnt_q <= '0;
    end else if (tick_us) begin
      if (lk_cnt_q != LTO_MAX) lk_cnt_q <= lk_cnt_q + LTO_ONE;
      if (lk_next >= {1'b0, link_to_us}) link_ok <= 1'b0;
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (CLK_HZ / BAUD < 8) $error("frame_parser: CLK_HZ/BAUD < 8");                  // REQ-02
    if (GAP_BITS != 0 && (GAP_BITS < 10 || GAP_BITS > 60))
      $error("frame_parser: GAP_BITS %0d outside 0, 10..60", GAP_BITS);             // REQ-02
    if (DROP_RESYNC_MAX < 1 || DROP_RESYNC_MAX > 255)
      $error("frame_parser: DROP_RESYNC_MAX %0d outside 1..255", DROP_RESYNC_MAX);  // REQ-04
  end

  a_idx_range: assert property (@(posedge clk) disable iff (!rst_n)
    collect_q |-> (idx_q >= 4'd1 && idx_q <= IDX_CRC))
    else $error("frame_parser: byte index %0d outside a frame", idx_q);              // REQ-02
`endif

endmodule
