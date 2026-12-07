// -----------------------------------------------------------------------------
// fault_detect
// Fault requests (SPEC 4.7). IOC per sample from the calibrated IA sample:
// timer t_ioc (UQ16.4 us) of consecutive samples with |c_ia| > IOC_THR or IA
// clipped, request when t_ioc >= max(IOC_DLY_US<<4, 1). SOC, MM, UV, OV per
// block from the block RMS and the thresholds dsp_seq computed for that block:
// counters (unsigned, saturating, SPEC 11 D1), request when the counter reaches
// max(DLY, 1). v_healthy per block. LINK = !link_ok while the relay is closed.
//
// Parameters : FS_HZ  sample rate (sets T_S_Q4)
// Ports      : clk, rst_n          in  1
//              ia_valid            in  1    calibrated IA sample present
//              c_ia, clip_ia       in  20/1 S20.0 mA, IA clip flag
//              ioc_thr             in  25   peak mA, latest from dsp_seq
//              ioc_dly_us          in  16   IOC_DLY_US register
//              blk_valid           in  1    block results present
//              rms_v/ia/ib         in  20   block RMS, mV / mA
//              soc_thr, uv_thr, ov_thr, hys, mm_thr   in   this block's thresholds
//              soc/mm/uv/ov_dly    in  8    delay registers, blocks
//              link_ok             in  1    from frame_parser
//              relay_closed        in  1    trip_fsm state is CLOSED
//              req                 out 7    bit n-1 = code n (IOC..LINK, TEST = 0)
//              v_healthy           out 1    UV_THR+HYS < V_rms < OV_THR-HYS, link ok
//              blk_done            out 1    one-cycle pulse: block requests updated
// Latency    : 1 cycle after ia_valid / blk_valid; LINK combinational
// Implements : REQ-12, REQ-13, REQ-14, REQ-15, REQ-16, REQ-17, REQ-18 (requests only)
// -----------------------------------------------------------------------------
module fault_detect #(
  parameter int unsigned FS_HZ = mc_pkg::FS_HZ_DEFAULT
) (
  input  logic                                  clk,
  input  logic                                  rst_n,
  input  logic                                  ia_valid,
  input  logic signed [mc_pkg::CAL_W-1:0]       c_ia,
  input  logic                                  clip_ia,
  input  logic [mc_pkg::IOC_THR_W-1:0]          ioc_thr,
  input  logic [mc_pkg::W_IOC_DLY_US-1:0]       ioc_dly_us,
  input  logic                                  blk_valid,
  input  logic [mc_pkg::RMS_W-1:0]              rms_v,
  input  logic [mc_pkg::RMS_W-1:0]              rms_ia,
  input  logic [mc_pkg::RMS_W-1:0]              rms_ib,
  input  logic [mc_pkg::SOC_THR_W-1:0]          soc_thr,
  input  logic [mc_pkg::VTHR_W-1:0]             uv_thr,
  input  logic [mc_pkg::VTHR_W-1:0]             ov_thr,
  input  logic [mc_pkg::HYS_W-1:0]              hys,
  input  logic [mc_pkg::MM_THR_W-1:0]           mm_thr,
  input  logic [mc_pkg::W_DLY-1:0]              soc_dly,
  input  logic [mc_pkg::W_DLY-1:0]              mm_dly,
  input  logic [mc_pkg::W_DLY-1:0]              uv_dly,
  input  logic [mc_pkg::W_DLY-1:0]              ov_dly,
  input  logic                                  link_ok,
  input  logic                                  relay_closed,
  output logic [mc_pkg::N_FAULT-1:0]            req,
  output logic                                  v_healthy,
  output logic                                  blk_done
);

  localparam int unsigned CAL_W   = mc_pkg::CAL_W;
  localparam int unsigned T_W     = mc_pkg::T_IOC_W;
  localparam int unsigned FCNT_W  = mc_pkg::FCNT_W;
  localparam int unsigned RMS_W   = mc_pkg::RMS_W;
  localparam int unsigned VTHR_W  = mc_pkg::VTHR_W;
  localparam int unsigned IOC_W   = mc_pkg::IOC_THR_W;
  localparam int unsigned DLY_W   = mc_pkg::W_DLY;
  localparam int unsigned VSUM_W  = VTHR_W + 1;              // thresholds + HYS, rms + HYS
  localparam logic [T_W:0]     T_S  = (T_W + 1)'(mc_pkg::t_s_q4(FS_HZ));
  localparam logic [T_W-1:0]   T_MAX = '1;
  localparam logic [FCNT_W-1:0] F_MAX = '1;
  localparam logic [FCNT_W-1:0] F_ONE = FCNT_W'(1);
  localparam logic [DLY_W-1:0] DLY_ONE = DLY_W'(1);
  localparam logic [T_W-1:0]   T_ONE = T_W'(1);

  typedef enum logic [1:0] {K_SOC, K_MM, K_UV, K_OV} blk_fault_t;

  logic [T_W-1:0]            t_ioc_q;
  logic                      req_ioc_q;
  logic [3:0][FCNT_W-1:0]    cnt_q;
  logic [3:0]                req_blk_q;

  // ---- IOC, per sample ----
  logic signed [CAL_W:0] c_ia_x;
  logic [CAL_W:0]        abs_ia;                             // |c_ia| exact, also 2^19 (D32)
  logic                  over;
  logic [T_W:0]          t_sum;
  logic [T_W-1:0]        t_next, t_lim;

  assign c_ia_x = {c_ia[CAL_W-1], c_ia};
  assign abs_ia = c_ia_x[CAL_W] ? (CAL_W + 1)'(-c_ia_x) : (CAL_W + 1)'(c_ia_x);
  assign over   = ({{(IOC_W - CAL_W - 1){1'b0}}, abs_ia} > ioc_thr) || clip_ia;
  assign t_sum  = {1'b0, t_ioc_q} + T_S;
  assign t_next = !over ? '0 : (t_sum[T_W] ? T_MAX : t_sum[T_W-1:0]);
  assign t_lim  = (ioc_dly_us == '0) ? T_ONE : {ioc_dly_us, 4'b0000};   // max(DLY<<4, 1)

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      t_ioc_q   <= '0;
      req_ioc_q <= 1'b0;
    end else if (ia_valid) begin
      t_ioc_q   <= t_next;
      req_ioc_q <= (t_next >= t_lim);
    end
  end

  // ---- SOC, MM, UV, OV and v_healthy, per block ----
  logic [3:0]             cond;
  logic [3:0][DLY_W-1:0]  dly;
  logic [RMS_W-1:0]       mm_diff;
  logic [VSUM_W-1:0]      uv_hys, v_hys;
  logic [3:0][FCNT_W-1:0] cnt_d;
  logic [3:0]             req_d;

  assign mm_diff        = (rms_ia >= rms_ib) ? rms_ia - rms_ib : rms_ib - rms_ia;
  assign cond[K_SOC]    = {{(mc_pkg::SOC_THR_W - RMS_W){1'b0}}, rms_ia} > soc_thr;
  assign cond[K_MM]     = {{(mc_pkg::MM_THR_W - RMS_W){1'b0}}, mm_diff} > mm_thr;
  assign cond[K_UV]     = {{(VTHR_W - RMS_W){1'b0}}, rms_v} < uv_thr;
  assign cond[K_OV]     = {{(VTHR_W - RMS_W){1'b0}}, rms_v} > ov_thr;
  assign dly[K_SOC]     = soc_dly;
  assign dly[K_MM]      = mm_dly;
  assign dly[K_UV]      = uv_dly;
  assign dly[K_OV]      = ov_dly;
  // UV_THR + HYS < V < OV_THR - HYS, without negative intermediates
  assign uv_hys         = {1'b0, uv_thr} + VSUM_W'(hys);
  assign v_hys          = VSUM_W'(rms_v) + VSUM_W'(hys);

  always_comb begin
    cnt_d = cnt_q;
    req_d = req_blk_q;
    for (int k = 0; k < 4; k++) begin
      cnt_d[k] = !cond[k] ? '0 : (cnt_q[k] == F_MAX ? F_MAX : cnt_q[k] + F_ONE);
      req_d[k] = (cnt_d[k] >= ((dly[k] == '0) ? DLY_ONE : dly[k]));
    end
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      cnt_q     <= '0;
      req_blk_q <= '0;
      v_healthy <= 1'b0;
      blk_done  <= 1'b0;
    end else begin
      blk_done <= blk_valid;
      if (blk_valid) begin
        cnt_q     <= cnt_d;
        req_blk_q <= req_d;
        v_healthy <= link_ok && (uv_hys < VSUM_W'(rms_v)) && (v_hys < {1'b0, ov_thr});
      end
    end
  end

  assign req[mc_pkg::FB_IOC]  = req_ioc_q;
  assign req[mc_pkg::FB_SOC]  = req_blk_q[K_SOC];
  assign req[mc_pkg::FB_MM]   = req_blk_q[K_MM];
  assign req[mc_pkg::FB_UV]   = req_blk_q[K_UV];
  assign req[mc_pkg::FB_OV]   = req_blk_q[K_OV];
  assign req[mc_pkg::FB_LINK] = !link_ok && relay_closed;   // REQ-17
  assign req[mc_pkg::FB_TEST] = 1'b0;                       // FORCE_TRIP goes to trip_fsm

`ifndef SYNTHESIS
  a_c_ia_sym: assert property (@(posedge clk) disable iff (!rst_n)
    ia_valid |-> c_ia != {1'b1, {(CAL_W - 1){1'b0}}})
    else $error("fault_detect: c_ia = -2^19 (calibration clamps to +-(2^19-1))");     // REQ-12
  a_ioc_needs_over: assert property (@(posedge clk) disable iff (!rst_n)
    req_ioc_q |-> t_ioc_q != '0)
    else $error("fault_detect: IOC request with t_ioc = 0");                          // REQ-12
  a_req_needs_cnt: assert property (@(posedge clk) disable iff (!rst_n)
    req_blk_q[K_UV] |-> cnt_q[K_UV] != '0)
    else $error("fault_detect: UV request with counter 0");                           // REQ-15
`endif

endmodule
