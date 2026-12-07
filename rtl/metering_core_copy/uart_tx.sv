// -----------------------------------------------------------------------------
// uart_tx
// 8N1 transmitter. A character takes exactly 10*DIV cycles, DIV = round(CLK_HZ /
// BAUD), and 'ready' is also high in the last cycle of the stop bit, so a byte
// offered then follows with no idle gap. Packet times in the model assume this
// (len * 10 * DIV cycles, SPEC 11 D14).
//
// Parameters : CLK_HZ   clock frequency
//              BAUD     bit rate, CLK_HZ/BAUD >= 8
// Ports      : clk, rst_n          in  1
//              data                in  8    byte to send, sampled with start
//              start               in  1    send data; only when ready
//              ready               out 1    a byte can be accepted this cycle
//              busy                out 1    a character is on the line
//              tx                  out 1    line, registered, idle high
// Latency    : start bit on tx 1 cycle after start; 10*DIV cycles per character
// Implements : REQ-26, REQ-28 (ESP32 link transmitter)
// -----------------------------------------------------------------------------
module uart_tx #(
  parameter int unsigned CLK_HZ = mc_pkg::CLK_HZ_DEFAULT,
  parameter int unsigned BAUD   = mc_pkg::UART_ESP_BAUD_DEFAULT
) (
  input  logic       clk,
  input  logic       rst_n,
  input  logic [7:0] data,
  input  logic       start,
  output logic       ready,
  output logic       busy,
  output logic       tx
);

  localparam int unsigned DIV   = (CLK_HZ + BAUD / 2) / BAUD;
  localparam int unsigned CNT_W = $clog2(DIV);

  localparam logic [CNT_W-1:0] BIT_LAST  = CNT_W'(DIV - 1);
  localparam logic [CNT_W-1:0] CNT_ONE   = CNT_W'(1);
  localparam logic [3:0]       STOP_IDX  = 4'd9;           // bits 0 start, 1-8 data, 9 stop

  logic [CNT_W-1:0] cnt_q;
  logic [3:0]       bit_q;
  logic [8:0]       shr_q;                                  // data LSB first, then stop
  logic             bit_end, char_end, load;

  assign bit_end  = busy && (cnt_q == BIT_LAST);
  assign char_end = bit_end && (bit_q == STOP_IDX);
  assign ready    = !busy || char_end;
  assign load     = start && ready;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      busy  <= 1'b0;
      tx    <= 1'b1;
      cnt_q <= '0;
      bit_q <= '0;
      shr_q <= '1;
    end else if (load) begin
      busy  <= 1'b1;
      tx    <= 1'b0;                                        // start bit
      cnt_q <= '0;
      bit_q <= '0;
      shr_q <= {1'b1, data};
    end else if (char_end) begin
      busy  <= 1'b0;
      cnt_q <= '0;
    end else if (bit_end) begin
      tx    <= shr_q[0];
      shr_q <= {1'b1, shr_q[8:1]};
      cnt_q <= '0;
      bit_q <= bit_q + 4'd1;
    end else if (busy) begin
      cnt_q <= cnt_q + CNT_ONE;
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (CLK_HZ / BAUD < 8) $error("uart_tx: CLK_HZ/BAUD = %0d < 8", CLK_HZ / BAUD);  // REQ-28
  end

  a_start_ready: assert property (@(posedge clk) disable iff (!rst_n) start |-> ready)
    else $error("uart_tx: start while not ready, byte lost");                        // REQ-28
`endif

endmodule
