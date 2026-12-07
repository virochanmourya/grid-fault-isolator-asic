// -----------------------------------------------------------------------------
// uart_rx
// 8N1 receiver with a 2-FF synchroniser and mid-bit sampling. The strobe comes
// at the middle of the stop bit (start edge + 9.5 bit times + 2-3 cycles), the
// byte arrival time used by the model (SPEC 11 D11). A start bit that is high
// again at its middle is a glitch and is ignored. After a low stop bit the line
// must go high before the next start edge counts. Two instances: Teensy, ESP32.
//
// Parameters : CLK_HZ   clock frequency
//              BAUD     bit rate, CLK_HZ/BAUD >= 8
// Ports      : clk, rst_n          in  1
//              rx                  in  1    asynchronous line, idle high
//              data                out 8    last good byte, LSB received first
//              valid               out 1    one-cycle pulse, good stop bit
//              ferr                out 1    one-cycle pulse, stop bit low (byte dropped)
// Latency    : strobe 9.5 bit times + 2..3 cycles after the start edge
// Implements : REQ-01
// -----------------------------------------------------------------------------
module uart_rx #(
  parameter int unsigned CLK_HZ = mc_pkg::CLK_HZ_DEFAULT,
  parameter int unsigned BAUD   = mc_pkg::UART_IN_BAUD_DEFAULT
) (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       rx,
  output logic [7:0] data,
  output logic       valid,
  output logic       ferr
);

  localparam int unsigned DIV   = (CLK_HZ + BAUD / 2) / BAUD;    // cycles per bit, rounded
  localparam int unsigned CNT_W = $clog2(DIV);

  localparam logic [CNT_W-1:0] HALF_LAST = CNT_W'(DIV / 2 - 1);  // start edge -> mid start bit
  localparam logic [CNT_W-1:0] BIT_LAST  = CNT_W'(DIV - 1);
  localparam logic [CNT_W-1:0] CNT_ONE   = CNT_W'(1);
  localparam logic [2:0]       BIT_LAST_IDX = 3'd7;

  typedef enum logic [1:0] {ST_IDLE, ST_START, ST_DATA, ST_STOP} st_t;

  st_t              st_q;
  logic             rx_meta_q, rx_s_q, rx_prev_q;
  logic [CNT_W-1:0] cnt_q;
  logic [2:0]       bit_q;
  logic [7:0]       shr_q;
  logic             cnt_end;

  // 2-FF synchroniser; reset to idle (high) so no start is seen at reset
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rx_meta_q <= 1'b1;
      rx_s_q    <= 1'b1;
      rx_prev_q <= 1'b1;
    end else begin
      rx_meta_q <= rx;
      rx_s_q    <= rx_meta_q;
      rx_prev_q <= rx_s_q;
    end
  end

  assign cnt_end = (st_q == ST_START) ? (cnt_q == HALF_LAST) : (cnt_q == BIT_LAST);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st_q  <= ST_IDLE;
      cnt_q <= '0;
      bit_q <= '0;
      shr_q <= '0;
      data  <= '0;
      valid <= 1'b0;
      ferr  <= 1'b0;
    end else begin
      valid <= 1'b0;
      ferr  <= 1'b0;
      cnt_q <= cnt_end ? '0 : cnt_q + CNT_ONE;
      case (st_q)
        ST_IDLE: begin
          cnt_q <= '0;
          if (rx_prev_q && !rx_s_q) st_q <= ST_START;              // falling edge
        end
        ST_START: begin
          if (cnt_end) begin
            st_q  <= rx_s_q ? ST_IDLE : ST_DATA;                    // high again: glitch
            bit_q <= '0;
          end
        end
        ST_DATA: begin
          if (cnt_end) begin
            shr_q <= {rx_s_q, shr_q[7:1]};
            bit_q <= bit_q + 3'd1;
            if (bit_q == BIT_LAST_IDX) st_q <= ST_STOP;
          end
        end
        ST_STOP: begin
          if (cnt_end) begin
            st_q <= ST_IDLE;
            if (rx_s_q) begin
              data  <= shr_q;
              valid <= 1'b1;
            end else begin
              ferr  <= 1'b1;
            end
          end
        end
        default: st_q <= ST_IDLE;
      endcase
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (CLK_HZ / BAUD < 8) $error("uart_rx: CLK_HZ/BAUD = %0d < 8", CLK_HZ / BAUD);  // REQ-01
  end

  a_strobe_excl: assert property (@(posedge clk) disable iff (!rst_n) !(valid && ferr))
    else $error("uart_rx: valid and ferr together");                                 // REQ-01
`endif

endmodule
