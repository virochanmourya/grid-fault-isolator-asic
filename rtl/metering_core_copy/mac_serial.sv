// -----------------------------------------------------------------------------
// mac_serial
// Shared signed multiplier, one magnitude bit of b per cycle (shift-add, no '*'),
// so one A_W+1 bit adder serves every product in dsp_seq (gain, squares, v*i,
// thresholds, energy). b is sign + (B_W-1)-bit magnitude; with |b| < 2^(B_W-1)
// the product fits A_W+B_W-1 bits for every a.
//
// Parameters : A_W   width of a, signed (default 48)
//              B_W   width of b, signed, |b| <= 2^(B_W-1)-1 (default 25)
// Ports      : clk, rst_n          in  1
//              start               in  1    pulse, a and b sampled; only when !busy
//              a                   in  A_W        S48
//              b                   in  B_W        S25, b != -2^(B_W-1)
//              p                   out A_W+B_W-1  S72 = a*b, held until the next done
//              busy                out 1    high from start to done
//              done                out 1    one-cycle pulse
// Latency    : B_W+1 cycles (26): start in cycle c, done in cycle c+26; a new start
//              is allowed in the done cycle
// Implements : REQ-07, REQ-08, REQ-09, REQ-10, REQ-19 (all core products)
// -----------------------------------------------------------------------------
module mac_serial #(
  parameter int unsigned A_W = 48,
  parameter int unsigned B_W = 25
) (
  input  logic                        clk,
  input  logic                        rst_n,
  input  logic                        start,
  input  logic signed [A_W-1:0]       a,
  input  logic signed [B_W-1:0]       b,
  output logic signed [A_W+B_W-2:0]   p,
  output logic                        busy,
  output logic                        done
);

  localparam int unsigned M_W   = B_W - 1;                 // magnitude bits = steps
  localparam int unsigned P_W   = A_W + B_W - 1;
  localparam int unsigned CNT_W = $clog2(M_W);
  localparam logic [CNT_W-1:0] CNT_LAST = CNT_W'(M_W - 1);
  localparam logic [CNT_W-1:0] CNT_ONE  = CNT_W'(1);

  typedef enum logic [1:0] {ST_IDLE, ST_RUN, ST_FIN} st_t;

  st_t                    st_q;
  logic [CNT_W-1:0]       cnt_q;
  logic signed [A_W-1:0]  a_q;
  logic signed [A_W:0]    hi_q;                            // partial product, high part
  logic [M_W-1:0]         lo_q;                            // multiplier bits / product low part
  logic                   neg_q;

  logic [M_W-1:0]         b_neg;
  logic [M_W-1:0]         b_mag;
  logic signed [A_W:0]    sum;
  logic signed [P_W:0]    prod;
  logic signed [P_W:0]    prod_neg;

  assign b_neg    = -b[M_W-1:0];                          // |b| mod 2^M_W, b < 0
  assign b_mag    = b[B_W-1] ? b_neg[M_W-1:0] : b[M_W-1:0];
  // |hi_q| <= |a| between steps, so hi_q + a fits A_W+1 bits
  assign sum      = lo_q[0] ? (hi_q + {a_q[A_W-1], a_q}) : hi_q;
  assign prod     = {hi_q, lo_q};                          // a * |b|, S73
  assign prod_neg = -prod;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st_q  <= ST_IDLE;
      cnt_q <= '0;
      a_q   <= '0;
      hi_q  <= '0;
      lo_q  <= '0;
      neg_q <= 1'b0;
      p     <= '0;
      busy  <= 1'b0;
      done  <= 1'b0;
    end else begin
      done <= 1'b0;
      case (st_q)
        ST_IDLE: begin
          if (start) begin
            st_q  <= ST_RUN;
            cnt_q <= '0;
            a_q   <= a;
            hi_q  <= '0;
            lo_q  <= b_mag;
            neg_q <= b[B_W-1];
            busy  <= 1'b1;
          end
        end
        ST_RUN: begin
          hi_q  <= sum >>> 1;
          lo_q  <= {sum[0], lo_q[M_W-1:1]};
          cnt_q <= cnt_q + CNT_ONE;
          if (cnt_q == CNT_LAST) st_q <= ST_FIN;
        end
        ST_FIN: begin
          p    <= P_W'(neg_q ? prod_neg : prod);           // fits S72 by the range of b
          done <= 1'b1;
          busy <= 1'b0;
          st_q <= ST_IDLE;
        end
        default: st_q <= ST_IDLE;
      endcase
    end
  end

`ifndef SYNTHESIS
  a_b_range: assert property (@(posedge clk) disable iff (!rst_n)
    start |-> b != {1'b1, {M_W{1'b0}}})
    else $error("mac_serial: b = -2^%0d out of range", M_W);                        // REQ-10
  a_no_overrun: assert property (@(posedge clk) disable iff (!rst_n) start |-> !busy)
    else $error("mac_serial: start while busy");                                     // REQ-30
`endif

endmodule
