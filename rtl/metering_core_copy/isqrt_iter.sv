// -----------------------------------------------------------------------------
// isqrt_iter
// Integer square root, one result bit per cycle. Used by dsp_seq for all RMS
// values so no square-root operator appears in the timing path. Restoring
// digit-by-digit root; then rounding to nearest: r + (x - r^2 > r) (SPEC 4.4).
// For x > (2^(RAD_W/2) - 0.5)^2 the rounded root needs one more bit; it
// saturates at 2^(RAD_W/2) - 1 (never in the core: radicands are < 2^38).
//
// Parameters : RAD_W  radicand width, even (default 40)
// Ports      : clk, rst_n          in  1
//              start               in  1    pulse, x is sampled; only when !busy
//              x                   in  RAD_W  UQ40.0 (mean square, mV^2 / mA^2)
//              root                out RAD_W/2  UQ20.0, rounded to nearest, held
//              busy                out 1    high from start to done
//              done                out 1    one-cycle pulse
// Latency    : RAD_W/2 + 2 cycles: start in cycle c, done in cycle c+22; a new
//              start is allowed in the done cycle
// Implements : REQ-08, REQ-09
// -----------------------------------------------------------------------------
module isqrt_iter #(
  parameter int unsigned RAD_W = mc_pkg::RAD_W
) (
  input  logic                 clk,
  input  logic                 rst_n,
  input  logic                 start,
  input  logic [RAD_W-1:0]     x,
  output logic [RAD_W/2-1:0]   root,
  output logic                 busy,
  output logic                 done
);

  localparam int unsigned R_W   = RAD_W / 2;
  localparam int unsigned REM_W = R_W + 2;                  // remainder <= 2*root < 2^(R_W+1)
  localparam int unsigned CNT_W = $clog2(R_W);
  localparam logic [CNT_W-1:0] CNT_LAST = CNT_W'(R_W - 1);
  localparam logic [CNT_W-1:0] CNT_ONE  = CNT_W'(1);
  localparam logic [R_W-1:0]   R_MAX    = '1;
  localparam logic [R_W-1:0]   R_ONE    = R_W'(1);

  typedef enum logic [1:0] {ST_IDLE, ST_RUN, ST_FIN} st_t;

  st_t              st_q;
  logic [CNT_W-1:0] cnt_q;
  logic [RAD_W-1:0] x_q;                                     // radicand, next 2 bits on top
  logic [REM_W-1:0] rem_q;
  logic [R_W-1:0]   root_q;                                  // floor root so far

  logic [REM_W-1:0] rem_sh, trial;
  logic             fits, round_up;

  // Before step i the remainder is < 2^(i+1) <= 2^R_W, so its top 2 bits are 0
  assign rem_sh   = {rem_q[REM_W-3:0], x_q[RAD_W-1:RAD_W-2]};   // 4*rem + next 2 bits
  assign trial    = {root_q, 2'b01};                            // 4*root + 1
  assign fits     = (rem_sh >= trial);
  assign round_up = (rem_q > {2'b00, root_q});

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st_q   <= ST_IDLE;
      cnt_q  <= '0;
      x_q    <= '0;
      rem_q  <= '0;
      root_q <= '0;
      root   <= '0;
      busy   <= 1'b0;
      done   <= 1'b0;
    end else begin
      done <= 1'b0;
      case (st_q)
        ST_IDLE: begin
          if (start) begin
            st_q   <= ST_RUN;
            cnt_q  <= '0;
            x_q    <= x;
            rem_q  <= '0;
            root_q <= '0;
            busy   <= 1'b1;
          end
        end
        ST_RUN: begin
          x_q    <= {x_q[RAD_W-3:0], 2'b00};
          rem_q  <= fits ? (rem_sh - trial) : rem_sh;
          root_q <= {root_q[R_W-2:0], fits};
          cnt_q  <= cnt_q + CNT_ONE;
          if (cnt_q == CNT_LAST) st_q <= ST_FIN;
        end
        ST_FIN: begin
          root <= (round_up && root_q != R_MAX) ? root_q + R_ONE : root_q;
          done <= 1'b1;
          busy <= 1'b0;
          st_q <= ST_IDLE;
        end
        default: st_q <= ST_IDLE;
      endcase
    end
  end

`ifndef SYNTHESIS
  initial begin
    if (RAD_W % 2 != 0) $error("isqrt_iter: RAD_W %0d must be even", RAD_W);        // REQ-08
  end

  a_no_overrun: assert property (@(posedge clk) disable iff (!rst_n) start |-> !busy)
    else $error("isqrt_iter: start while busy");                                     // REQ-30
  a_rem_bound: assert property (@(posedge clk) disable iff (!rst_n)
    st_q == ST_FIN |-> rem_q <= {1'b0, root_q, 1'b0})
    else $error("isqrt_iter: remainder above 2*root");                               // REQ-08
`endif

endmodule
