// -----------------------------------------------------------------------------
// sx_spi
// SPI master for the SX1276/77/78 (mode 0: SCK idles low, MOSI changes on the
// falling edge, MISO is sampled on the rising edge, MSB first). One byte per
// start pulse. NSS goes low with the first byte and stays low until a byte with
// last = 1 has completed, so a register burst is a run of bytes.
// SCK = clk / (2 * DIV). With DIV = 10 at 100 MHz: SCK 5 MHz (radio max 10 MHz),
// NSS low to first rising SCK = 100 ns, last falling SCK to NSS high = 100 ns,
// NSS high for 100 ns before done (and longer until the next start).
//
// Parameters : DIV    clocks per SCK half period (>= 2)
// Ports      : start  in  1   begin a byte; only taken while busy = 0
//              din    in  8   byte to send
//              last   in  1   release NSS after this byte
//              busy   out 1   byte in progress
//              done   out 1   pulse: byte finished (and NSS released if last)
//              dout   out 8   byte received, valid with done
//              nss, sck, mosi out 1, miso in 1   radio pins
// Latency    : 16*DIV + 1 clocks per byte, + 2*DIV when last = 1
// -----------------------------------------------------------------------------
module sx_spi #(
  parameter int unsigned DIV = 10
) (
  input  logic       clk,
  input  logic       rst_n,
  input  logic       start,
  input  logic [7:0] din,
  input  logic       last,
  output logic       busy,
  output logic       done,
  output logic [7:0] dout,
  output logic       nss,
  output logic       sck,
  output logic       mosi,
  input  logic       miso
);

  localparam int unsigned CW = (DIV < 2) ? 1 : $clog2(DIV);
  localparam logic [CW-1:0] C_LAST = CW'(DIV - 1);
  localparam logic [CW-1:0] C_ONE  = CW'(1);

  typedef enum logic [2:0] {S_IDLE, S_LOW, S_HIGH, S_HOLD, S_GAP} st_t;

  st_t           st;
  logic [CW-1:0] cnt;
  logic [2:0]    bit_n;
  logic [6:0]    sh;          // bits still to send, MSB first
  logic [7:0]    rx;
  logic          last_q;
  logic          tc;          // half period complete

  assign tc   = (cnt == C_LAST);
  assign busy = (st != S_IDLE);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st     <= S_IDLE;
      cnt    <= '0;
      bit_n  <= '0;
      sh     <= '0;
      rx     <= '0;
      dout   <= '0;
      last_q <= 1'b0;
      done   <= 1'b0;
      nss    <= 1'b1;
      sck    <= 1'b0;
      mosi   <= 1'b0;
    end else begin
      done <= 1'b0;
      case (st)
        S_IDLE: begin
          if (start) begin
            sh     <= din[6:0];
            mosi   <= din[7];
            last_q <= last;
            bit_n  <= 3'd7;
            nss    <= 1'b0;
            cnt    <= '0;
            st     <= S_LOW;
          end
        end
        S_LOW: begin                                   // SCK low, MOSI stable
          if (tc) begin
            cnt <= '0;
            sck <= 1'b1;
            rx  <= {rx[6:0], miso};                    // MISO stable for DIV clocks
            st  <= S_HIGH;
          end else begin
            cnt <= cnt + C_ONE;
          end
        end
        S_HIGH: begin
          if (tc) begin
            cnt <= '0;
            sck <= 1'b0;
            if (bit_n == 3'd0) begin
              dout <= rx;
              if (last_q) begin
                st <= S_HOLD;
              end else begin
                done <= 1'b1;
                st   <= S_IDLE;
              end
            end else begin
              bit_n <= bit_n - 3'd1;
              mosi  <= sh[6];
              sh    <= {sh[5:0], 1'b0};
              st    <= S_LOW;
            end
          end else begin
            cnt <= cnt + C_ONE;
          end
        end
        S_HOLD: begin                                  // last SCK fall -> NSS high
          if (tc) begin
            cnt <= '0;
            nss <= 1'b1;
            st  <= S_GAP;
          end else begin
            cnt <= cnt + C_ONE;
          end
        end
        S_GAP: begin                                   // NSS high time
          if (tc) begin
            cnt  <= '0;
            done <= 1'b1;
            st   <= S_IDLE;
          end else begin
            cnt <= cnt + C_ONE;
          end
        end
        default: st <= S_IDLE;
      endcase
    end
  end

endmodule
