// -----------------------------------------------------------------------------
// dsp_seq
// Sequencer and datapath of the measurement (SPEC 4.1-4.7, 4.9, 11 D3/D5). One
// mac_serial, one isqrt_iter and one dc_remove serve every operation; micro-ops
// run back to back (the next one starts in the cycle the previous one finishes).
//   sample: DC IA, V, IB; c = sat20(rnd16(y*GAIN)) for IA (early, IOC path),
//           V, IB; c^2 for each channel and c_v*c_ia into block and window sums
//   block : IOC_THR (2 products), SOC_THR, UV_THR, OV_THR, HYS; block RMS x3;
//           MM_THR; dE = (blk_p*K_E)>>>32, (+ (dE*d_blk)>>>CYC_LOG2), *DEMO_K;
//           all block results are committed together (blk_valid)
//   window: window RMS x3, S = V_rms*IA_rms, P = rnd(win_p); committed (win_valid)
// Thresholds reset to the values of the reset registers (D3). A sample that
// arrives while busy is dropped and flagged (REQ-30); it counts as 1 + its
// drop_n toward d_blk with the next accepted sample (D33).
//
// Parameters : FS_HZ, CYC_LOG2, WIN_LOG2, DC_SHIFT   (SPEC 3.1)
// Ports      : clk, rst_n          in  1
//              sample_valid, raw, drop_n   in  1/3x16/8  from frame_parser
//              dc_track, ofs, gain in  3/3x16/3x24  CTRL.DC_TRACK, OFS_*, GAIN_*
//              i_nom, ioc_k, soc_k, v_nom, uv_frac, ov_frac, mm_frac, mm_floor,
//              demo_k              in       run-time registers (SPEC 5.3)
//              ia_valid            out 1    c[IA], clip[IA] ready (IOC)
//              smp_valid           out 1    c[3], clip[3] ready
//              c, clip             out 3x20/3  S20.0 mV/mA, clip flags (REQ-07)
//              blk_valid           out 1    rms_b, thresholds, de ready
//              rms_b               out 3x20 block RMS, mV/mA
//              ioc_thr ... mm_thr  out      this block's thresholds
//              de                  out DE_W SQ.24 mWh, with DEMO_K and drops
//              win_valid           out 1    rms_w, p, s ready
//              rms_w, p, s         out      window RMS, P S39 uW, S U38 uVA
//              cnt_rst             in  1    CMD.CNT_RST: clears ovr_flag and ovr_cnt
//              busy, overrun       out 1    work in progress; sample dropped (pulse)
//              ovr_flag, ovr_cnt   out 1/16 sticky overrun flag, dropped samples (sat)
// Latency    : sample 184, block +~300, window +~92 cycles (SPEC 4.9 <= 190/340/100)
// Implements : REQ-06, REQ-07, REQ-08, REQ-09, REQ-10, REQ-19, REQ-30
// -----------------------------------------------------------------------------
module dsp_seq #(
  parameter int unsigned FS_HZ    = mc_pkg::FS_HZ_DEFAULT,
  parameter int unsigned CYC_LOG2 = mc_pkg::CYC_LOG2_DEFAULT,
  parameter int unsigned WIN_LOG2 = mc_pkg::WIN_LOG2_DEFAULT,
  parameter int unsigned DC_SHIFT = mc_pkg::DC_SHIFT_DEFAULT
) (
  input  logic                                          clk,
  input  logic                                          rst_n,
  input  logic                                          sample_valid,
  input  logic [mc_pkg::N_CH-1:0][mc_pkg::RAW_W-1:0]    raw,
  input  logic [7:0]                                    drop_n,
  input  logic [mc_pkg::N_CH-1:0]                       dc_track,
  input  logic [mc_pkg::N_CH-1:0][mc_pkg::RAW_W-1:0]    ofs,
  input  logic [mc_pkg::N_CH-1:0][mc_pkg::GAIN_W-1:0]   gain,
  input  logic [mc_pkg::W_I_NOM-1:0]                    i_nom,
  input  logic [mc_pkg::W_K-1:0]                        ioc_k,
  input  logic [mc_pkg::W_K-1:0]                        soc_k,
  input  logic [mc_pkg::W_V_NOM-1:0]                    v_nom,
  input  logic [mc_pkg::W_FRAC-1:0]                     uv_frac,
  input  logic [mc_pkg::W_FRAC-1:0]                     ov_frac,
  input  logic [mc_pkg::W_FRAC-1:0]                     mm_frac,
  input  logic [mc_pkg::W_MM_FLOOR-1:0]                 mm_floor,
  input  logic [mc_pkg::W_DEMO_K-1:0]                   demo_k,
  input  logic                                          cnt_rst,
  output logic                                          ia_valid,
  output logic                                          smp_valid,
  output logic [mc_pkg::N_CH-1:0][mc_pkg::CAL_W-1:0]    c,
  output logic [mc_pkg::N_CH-1:0]                       clip,
  output logic                                          blk_valid,
  output logic [mc_pkg::N_CH-1:0][mc_pkg::RMS_W-1:0]    rms_b,
  output logic [mc_pkg::IOC_THR_W-1:0]                  ioc_thr,
  output logic [mc_pkg::SOC_THR_W-1:0]                  soc_thr,
  output logic [mc_pkg::VTHR_W-1:0]                     uv_thr,
  output logic [mc_pkg::VTHR_W-1:0]                     ov_thr,
  output logic [mc_pkg::HYS_W-1:0]                      hys,
  output logic [mc_pkg::MM_THR_W-1:0]                   mm_thr,
  output logic signed [mc_pkg::de_w(CYC_LOG2)-1:0]      de,
  output logic                                          win_valid,
  output logic [mc_pkg::N_CH-1:0][mc_pkg::RMS_W-1:0]    rms_w,
  output logic signed [mc_pkg::P_W-1:0]                 p,
  output logic [mc_pkg::S_W-1:0]                        s,
  output logic                                          busy,
  output logic                                          overrun,
  output logic                                          ovr_flag,
  output logic [mc_pkg::W_CNT16-1:0]                    ovr_cnt
);

  // ---- formats ------------------------------------------------------------------------
  localparam int unsigned N_CH   = mc_pkg::N_CH;
  localparam int unsigned RAW_W  = mc_pkg::RAW_W;
  localparam int unsigned Y_W    = mc_pkg::Y_W;
  localparam int unsigned CAL_W  = mc_pkg::CAL_W;
  localparam int unsigned SQ_W   = mc_pkg::SQ_W;
  localparam int unsigned RMS_W  = mc_pkg::RMS_W;
  localparam int unsigned RAD_W  = mc_pkg::RAD_W;
  localparam int unsigned P_OUT_W = mc_pkg::P_W;
  localparam int unsigned A_W    = 48;                        // mac_serial operands (SPEC 6.1)
  localparam int unsigned B_W    = 25;
  localparam int unsigned M_W    = A_W + B_W - 1;            // product S72
  localparam int unsigned BSQ_W  = mc_pkg::blk_sq_w(CYC_LOG2);
  localparam int unsigned BP_W   = mc_pkg::blk_p_w(CYC_LOG2);
  localparam int unsigned WSQ_W  = mc_pkg::win_sq_w(WIN_LOG2);
  localparam int unsigned WP_W   = mc_pkg::win_p_w(WIN_LOG2);
  localparam int unsigned DE0_W  = mc_pkg::de0_w(CYC_LOG2);
  localparam int unsigned DE1_W  = DE0_W + 1;
  localparam int unsigned DE_W   = mc_pkg::de_w(CYC_LOG2);
  localparam int unsigned DB_W   = CYC_LOG2 + 1;              // d_blk <= 2^CYC_LOG2
  localparam int unsigned DS_W   = ((DB_W > 8) ? DB_W : 8) + 1;   // d_blk + drop (U8), no wrap (D26)
  localparam int unsigned GF     = mc_pkg::GAIN_FRAC;
  localparam int unsigned Q12    = mc_pkg::Q12;
  localparam int unsigned Q15    = mc_pkg::Q15;
  localparam int unsigned CH_V   = mc_pkg::CH_V;
  localparam int unsigned CH_IA  = mc_pkg::CH_IA;
  localparam int unsigned CH_IB  = mc_pkg::CH_IB;

  localparam logic [mc_pkg::K_E_W-1:0]    K_E   = mc_pkg::K_E_W'(mc_pkg::k_e(FS_HZ));
  localparam logic [mc_pkg::SQRT2_W-1:0]  SQRT2 = mc_pkg::SQRT2_W'(mc_pkg::SQRT2_Q15);
  localparam logic [CYC_LOG2-1:0] BLK_LAST = '1;
  localparam logic [WIN_LOG2-1:0] WIN_LAST = '1;
  localparam logic [DB_W-1:0]     D_FULL   = DB_W'(1 << CYC_LOG2);
  localparam logic [DS_W-1:0]     D_FULL_X = DS_W'(1 << CYC_LOG2);
  localparam logic [7:0]          DROP_MAX = '1;
  localparam logic signed [26:0]  C_MAX    = 27'sd524287;     // +-(2^19-1)
  localparam logic signed [26:0]  C_MIN    = -27'sd524287;

  typedef enum logic [4:0] {
    OP_NONE,
    OP_G_IA, OP_G_V, OP_G_IB, OP_SQ_IA, OP_SQ_V, OP_SQ_IB, OP_VI,      // sample
    OP_IOC1, OP_IOC2, OP_SOC, OP_UV, OP_OV,                            // block thresholds
    OP_R_V, OP_R_IA, OP_R_IB, OP_MM, OP_E0, OP_E1, OP_E2,              // block RMS, MM, energy
    OP_W_V, OP_W_IA, OP_W_IB, OP_S                                     // window
  } op_t;

  // ---- state --------------------------------------------------------------------------
  op_t                               op_q, op_n;
  logic [2:0]                        pre_q;                   // DC prelude step, 0 = idle
  logic [N_CH-1:0][RAW_W-1:0]        x_q;
  logic [7:0]                        drop_q;                  // drop_n + busy drops, sat 255
  logic [7:0]                        busy_n_q;                // dropped while busy, 1 + drop_n each
  logic signed [Y_W-1:0]             y_v_q, y_ib_q;
  logic [N_CH-1:0][BSQ_W-1:0]        blk_sq_q;
  logic [N_CH-1:0][WSQ_W-1:0]        win_sq_q;
  logic signed [BP_W-1:0]            blk_p_q;
  logic signed [WP_W-1:0]            win_p_q;
  logic [CYC_LOG2-1:0]               n_blk_q;
  logic [WIN_LOG2-1:0]               n_win_q;
  logic [DB_W-1:0]                   d_blk_q;
  logic                              blk_end_q, win_end_q;
  logic [mc_pkg::IOC_THR_W-1:0]      ioc_n_q;
  logic [mc_pkg::SOC_THR_W-1:0]      soc_n_q;
  logic [mc_pkg::VTHR_W-1:0]         uv_n_q, ov_n_q;
  logic [mc_pkg::HYS_W-1:0]          hys_n_q;
  logic [mc_pkg::MM_THR_W-1:0]       mm_n_q;
  logic [N_CH-1:0][RMS_W-1:0]        rmsb_n_q, rmsw_n_q;
  logic signed [DE0_W-1:0]           de0_q;

  // ---- shared units -------------------------------------------------------------------
  logic                       dc_en;
  logic [1:0]                 dc_ch;
  logic signed [Y_W-1:0]      y_dc;
  logic                       y_dc_valid;
  logic                       mac_start, mac_busy, mac_done;
  logic signed [A_W-1:0]      mac_a;
  logic signed [B_W-1:0]      mac_b;
  logic signed [M_W-1:0]      mac_p;
  logic                       sq_start, sq_busy, sq_done;
  logic [RAD_W-1:0]           sq_x;
  logic [RAD_W/2-1:0]         sq_root;

  dc_remove #(.DC_SHIFT(DC_SHIFT)) u_dc (
    .clk(clk), .rst_n(rst_n), .en(dc_en), .ch(dc_ch), .x(x_q[dc_ch]), .dc_track(dc_track),
    .ofs(ofs), .y(y_dc), .y_valid(y_dc_valid));

  mac_serial #(.A_W(A_W), .B_W(B_W)) u_mac (
    .clk(clk), .rst_n(rst_n), .start(mac_start), .a(mac_a), .b(mac_b), .p(mac_p),
    .busy(mac_busy), .done(mac_done));

  isqrt_iter #(.RAD_W(RAD_W)) u_sqrt (
    .clk(clk), .rst_n(rst_n), .start(sq_start), .x(sq_x), .root(sq_root), .busy(sq_busy),
    .done(sq_done));

  // ---- op completion and the next op --------------------------------------------------
  logic op_is_mac, op_is_sqrt, op_done, issue_first, accept, n_is_sqrt;

  function automatic logic is_sqrt(input op_t o);
    is_sqrt = (o == OP_R_V) || (o == OP_R_IA) || (o == OP_R_IB) ||
              (o == OP_W_V) || (o == OP_W_IA) || (o == OP_W_IB);
  endfunction

  assign op_is_sqrt  = is_sqrt(op_q);
  assign n_is_sqrt   = is_sqrt(op_n);
  assign op_is_mac   = (op_q != OP_NONE) && !op_is_sqrt;
  assign op_done     = (op_is_mac && mac_done) || (op_is_sqrt && sq_done);
  assign issue_first = (pre_q == 3'd2);                       // y_IA arrives: start gain IA
  assign accept      = sample_valid && !busy;

  always_comb begin
    op_n = OP_NONE;
    if (issue_first) begin
      op_n = OP_G_IA;
    end else if (op_done) begin
      case (op_q)
        OP_G_IA:  op_n = OP_G_V;
        OP_G_V:   op_n = OP_G_IB;
        OP_G_IB:  op_n = OP_SQ_IA;
        OP_SQ_IA: op_n = OP_SQ_V;
        OP_SQ_V:  op_n = OP_SQ_IB;
        OP_SQ_IB: op_n = OP_VI;
        OP_VI:    op_n = blk_end_q ? OP_IOC1 : OP_NONE;
        OP_IOC1:  op_n = OP_IOC2;
        OP_IOC2:  op_n = OP_SOC;
        OP_SOC:   op_n = OP_UV;
        OP_UV:    op_n = OP_OV;
        OP_OV:    op_n = OP_R_V;
        OP_R_V:   op_n = OP_R_IA;
        OP_R_IA:  op_n = OP_R_IB;
        OP_R_IB:  op_n = OP_MM;
        OP_MM:    op_n = OP_E0;
        OP_E0:    op_n = (d_blk_q != '0) ? OP_E1 : OP_E2;
        OP_E1:    op_n = OP_E2;
        OP_E2:    op_n = win_end_q ? OP_W_V : OP_NONE;
        OP_W_V:   op_n = OP_W_IA;
        OP_W_IA:  op_n = OP_W_IB;
        OP_W_IB:  op_n = OP_S;
        default:  op_n = OP_NONE;
      endcase
    end
  end

  // ---- results of the finishing op ----------------------------------------------------
  // calibration: c = sat20(rnd16(y*GAIN)); |y*GAIN| < 2^41
  logic signed [41:0]  g_p;
  logic signed [26:0]  g_rnd;
  logic signed [CAL_W-1:0] c_calc;
  logic                c_sat;
  logic [1:0]          g_ch;                                  // channel of the gain op

  assign g_p    = mac_p[41:0];
  assign g_rnd  = 27'((g_p + 42'sd32768) >>> GF);
  assign c_sat  = (g_rnd > C_MAX) || (g_rnd < C_MIN);
  assign c_calc = (g_rnd > C_MAX) ? C_MAX[CAL_W-1:0] : ((g_rnd < C_MIN) ? C_MIN[CAL_W-1:0] : g_rnd[CAL_W-1:0]);
  assign g_ch   = (op_q == OP_G_V) ? 2'(CH_V) : ((op_q == OP_G_IA) ? 2'(CH_IA) : 2'(CH_IB));

  // forwarded results for an op issued in the cycle its operand is produced
  logic [23:0]               ioc1_fwd;                        // (I_NOM*IOC_K) >> 12, U24
  logic signed [DE0_W-1:0]   de0_fwd;                         // (blk_p*K_E) >>> 32
  logic signed [DE1_W-1:0]   de1_fwd;
  logic signed [DE0_W:0]     de_drop;                         // (dE*d_blk) >>> CYC_LOG2
  logic [mc_pkg::MM_THR_W-1:0] mm_prod;
  logic [RMS_W-1:0]          mm_floor_x;

  assign ioc1_fwd   = mac_p[Q12 +: 24];
  assign de0_fwd    = mac_p[32 +: DE0_W];
  assign de_drop    = mac_p[CYC_LOG2 +: DE0_W + 1];
  assign de1_fwd    = (op_q == OP_E1) ? (DE1_W'(de0_q) + DE1_W'(de_drop)) : DE1_W'(de0_fwd);
  assign mm_prod    = mac_p[Q15 +: mc_pkg::MM_THR_W];
  assign mm_floor_x = mm_floor;

  // ---- operands of the op being issued ------------------------------------------------
  always_comb begin
    mac_a = '0;
    mac_b = '0;
    sq_x  = '0;
    case (op_n)
      OP_G_IA:  begin mac_a = A_W'(y_dc);   mac_b = B_W'({1'b0, gain[CH_IA]}); end
      OP_G_V:   begin mac_a = A_W'(y_v_q);  mac_b = B_W'({1'b0, gain[CH_V]});  end
      OP_G_IB:  begin mac_a = A_W'(y_ib_q); mac_b = B_W'({1'b0, gain[CH_IB]}); end
      OP_SQ_IA: begin mac_a = A_W'($signed(c[CH_IA])); mac_b = B_W'($signed(c[CH_IA])); end
      OP_SQ_V:  begin mac_a = A_W'($signed(c[CH_V]));  mac_b = B_W'($signed(c[CH_V]));  end
      OP_SQ_IB: begin mac_a = A_W'($signed(c[CH_IB])); mac_b = B_W'($signed(c[CH_IB])); end
      OP_VI:    begin mac_a = A_W'($signed(c[CH_V]));  mac_b = B_W'($signed(c[CH_IA])); end
      OP_IOC1:  begin mac_a = A_W'({1'b0, i_nom});    mac_b = B_W'({1'b0, ioc_k});   end
      OP_IOC2:  begin mac_a = A_W'({1'b0, ioc1_fwd}); mac_b = B_W'({1'b0, SQRT2});   end
      OP_SOC:   begin mac_a = A_W'({1'b0, i_nom});    mac_b = B_W'({1'b0, soc_k});   end
      OP_UV:    begin mac_a = A_W'({1'b0, v_nom});    mac_b = B_W'({1'b0, uv_frac}); end
      OP_OV:    begin mac_a = A_W'({1'b0, v_nom});    mac_b = B_W'({1'b0, ov_frac}); end
      OP_MM:    begin mac_a = A_W'({1'b0, rmsb_n_q[CH_IA]}); mac_b = B_W'({1'b0, mm_frac}); end
      OP_E0:    begin mac_a = A_W'(blk_p_q);  mac_b = B_W'({1'b0, K_E});     end
      OP_E1:    begin mac_a = A_W'(de0_fwd);  mac_b = B_W'({1'b0, d_blk_q}); end
      OP_E2:    begin mac_a = A_W'(de1_fwd);  mac_b = B_W'({1'b0, (demo_k == '0) ? 16'd1 : demo_k}); end
      OP_S:     begin mac_a = A_W'({1'b0, rmsw_n_q[CH_V]}); mac_b = B_W'({1'b0, rmsw_n_q[CH_IA]}); end
      OP_R_V:   sq_x = RAD_W'(blk_sq_q[CH_V]  >> CYC_LOG2);
      OP_R_IA:  sq_x = RAD_W'(blk_sq_q[CH_IA] >> CYC_LOG2);
      OP_R_IB:  sq_x = RAD_W'(blk_sq_q[CH_IB] >> CYC_LOG2);
      OP_W_V:   sq_x = RAD_W'(win_sq_q[CH_V]  >> WIN_LOG2);
      OP_W_IA:  sq_x = RAD_W'(win_sq_q[CH_IA] >> WIN_LOG2);
      OP_W_IB:  sq_x = RAD_W'(win_sq_q[CH_IB] >> WIN_LOG2);
      default: ;
    endcase
  end

  assign mac_start = (op_n != OP_NONE) && !n_is_sqrt;
  assign sq_start  = n_is_sqrt;
  assign dc_en     = (pre_q == 3'd1) || (pre_q == 3'd2) || (pre_q == 3'd3);
  assign dc_ch     = (pre_q == 3'd1) ? 2'(CH_IA) : ((pre_q == 3'd2) ? 2'(CH_V) : 2'(CH_IB));
  assign busy      = (pre_q != '0) || (op_q != OP_NONE);

  // ---- sequencer and accumulators -----------------------------------------------------
  logic [SQ_W-1:0]        sq_p;
  logic signed [SQ_W:0]   vi_p;
  logic                   clip_rail;
  logic [1:0]             sq_ch;                               // channel of the square op
  logic [DS_W-1:0]        d_sum;
  logic [8:0]             drop_add, busy_add;

  assign sq_p      = mac_p[SQ_W-1:0];                         // c^2 < 2^38
  assign vi_p      = mac_p[SQ_W:0];                           // S39
  assign clip_rail = (x_q[g_ch][RAW_W-1:8] == 8'h00) || (x_q[g_ch][RAW_W-1:8] == 8'hFF);
  assign sq_ch     = (op_q == OP_SQ_V) ? 2'(CH_V) : ((op_q == OP_SQ_IA) ? 2'(CH_IA) : 2'(CH_IB));
  assign d_sum     = DS_W'(d_blk_q) + DS_W'(drop_q);
  assign drop_add  = {1'b0, drop_n} + {1'b0, busy_n_q};        // accepted: its drops + busy drops
  assign busy_add  = {1'b0, busy_n_q} + {1'b0, drop_n} + 9'd1; // dropped while busy

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      op_q      <= OP_NONE;
      pre_q     <= '0;
      x_q       <= '0;
      drop_q    <= '0;
      busy_n_q  <= '0;
      y_v_q     <= '0;
      y_ib_q    <= '0;
      blk_sq_q  <= '0;
      win_sq_q  <= '0;
      blk_p_q   <= '0;
      win_p_q   <= '0;
      n_blk_q   <= '0;
      n_win_q   <= '0;
      d_blk_q   <= '0;
      blk_end_q <= 1'b0;
      win_end_q <= 1'b0;
      ioc_n_q   <= '0;
      soc_n_q   <= '0;
      uv_n_q    <= '0;
      ov_n_q    <= '0;
      hys_n_q   <= '0;
      mm_n_q    <= '0;
      rmsb_n_q  <= '0;
      rmsw_n_q  <= '0;
      de0_q     <= '0;
      ia_valid  <= 1'b0;
      smp_valid <= 1'b0;
      blk_valid <= 1'b0;
      win_valid <= 1'b0;
      overrun   <= 1'b0;
      c         <= '0;
      clip      <= '0;
      rms_b     <= '0;
      rms_w     <= '0;
      ioc_thr   <= mc_pkg::IOC_THR_W'(mc_pkg::IOC_THR_RST);   // D3
      soc_thr   <= mc_pkg::SOC_THR_W'(mc_pkg::SOC_THR_RST);
      uv_thr    <= mc_pkg::VTHR_W'(mc_pkg::UV_THR_RST);
      ov_thr    <= mc_pkg::VTHR_W'(mc_pkg::OV_THR_RST);
      hys       <= mc_pkg::HYS_W'(mc_pkg::HYS_RST);
      mm_thr    <= mc_pkg::MM_THR_W'(mc_pkg::RST_MM_FLOOR);
      de        <= '0;
      p         <= '0;
      s         <= '0;
    end else begin
      ia_valid  <= 1'b0;
      smp_valid <= 1'b0;
      blk_valid <= 1'b0;
      win_valid <= 1'b0;
      overrun   <= sample_valid && busy;
      if (sample_valid && busy) busy_n_q <= busy_add[8] ? DROP_MAX : busy_add[7:0];   // D33
      if (accept) begin
        x_q       <= raw;
        drop_q    <= drop_add[8] ? DROP_MAX : drop_add[7:0];
        busy_n_q  <= '0;
        pre_q     <= 3'd1;
        blk_end_q <= (n_blk_q == BLK_LAST);
        win_end_q <= (n_win_q == WIN_LAST);
      end else if (pre_q != '0) begin
        pre_q <= (pre_q == 3'd4) ? 3'd0 : pre_q + 3'd1;
        if (pre_q == 3'd3) y_v_q  <= y_dc;                    // DC of V, issued at step 2
        if (pre_q == 3'd4) y_ib_q <= y_dc;
      end
      if (issue_first || op_done) op_q <= op_n;
      if (op_done) begin
        case (op_q)
          OP_G_IA, OP_G_V, OP_G_IB: begin
            c[g_ch]    <= c_calc;
            clip[g_ch] <= c_sat || clip_rail;                 // REQ-07
            if (op_q == OP_G_IA) ia_valid  <= 1'b1;
            if (op_q == OP_G_IB) smp_valid <= 1'b1;
          end
          OP_SQ_IA, OP_SQ_V, OP_SQ_IB: begin
            blk_sq_q[sq_ch] <= blk_sq_q[sq_ch] + BSQ_W'(sq_p);
            win_sq_q[sq_ch] <= win_sq_q[sq_ch] + WSQ_W'(sq_p);
          end
          OP_VI: begin
            blk_p_q <= blk_p_q + BP_W'(vi_p);
            win_p_q <= win_p_q + WP_W'(vi_p);
            n_blk_q <= n_blk_q + CYC_LOG2'(1);
            n_win_q <= n_win_q + WIN_LOG2'(1);
            d_blk_q <= (d_sum > D_FULL_X) ? D_FULL : d_sum[DB_W-1:0];   // SPEC 4.3, D26
          end
          OP_IOC2:  ioc_n_q <= mac_p[Q15 +: mc_pkg::IOC_THR_W];
          OP_SOC:   soc_n_q <= mac_p[Q12 +: mc_pkg::SOC_THR_W];
          OP_UV: begin
            uv_n_q  <= mac_p[Q15 +: mc_pkg::VTHR_W];
            hys_n_q <= mc_pkg::HYS_W'(v_nom >> mc_pkg::HYS_SHIFT);
          end
          OP_OV:    ov_n_q <= mac_p[Q15 +: mc_pkg::VTHR_W];
          OP_R_V:   rmsb_n_q[CH_V]  <= sq_root;
          OP_R_IA:  rmsb_n_q[CH_IA] <= sq_root;
          OP_R_IB:  rmsb_n_q[CH_IB] <= sq_root;
          OP_MM:    mm_n_q <= (mm_prod > mc_pkg::MM_THR_W'(mm_floor_x)) ? mm_prod : mc_pkg::MM_THR_W'(mm_floor_x);
          OP_E0:    de0_q  <= de0_fwd;
          OP_E2: begin                                        // commit the block (D5)
            ioc_thr   <= ioc_n_q;
            soc_thr   <= soc_n_q;
            uv_thr    <= uv_n_q;
            ov_thr    <= ov_n_q;
            hys       <= hys_n_q;
            mm_thr    <= mm_n_q;
            rms_b     <= rmsb_n_q;
            de        <= mac_p[DE_W-1:0];
            blk_valid <= 1'b1;
            blk_sq_q  <= '0;
            blk_p_q   <= '0;
            d_blk_q   <= '0;
          end
          OP_W_V:   rmsw_n_q[CH_V]  <= sq_root;
          OP_W_IA:  rmsw_n_q[CH_IA] <= sq_root;
          OP_W_IB:  rmsw_n_q[CH_IB] <= sq_root;
          OP_S: begin                                         // commit the window
            rms_w     <= rmsw_n_q;
            s         <= mac_p[mc_pkg::S_W-1:0];
            p         <= P_OUT_W'((win_p_q + WP_W'(1 << (WIN_LOG2 - 1))) >>> WIN_LOG2);
            win_valid <= 1'b1;
            win_sq_q  <= '0;
            win_p_q   <= '0;
          end
          default: ;
        endcase
      end
    end
  end

  // REQ-30: overrun visible as telemetry byte 30 bit 3 / STATUS[11] and register OVERRUN
  always_ff @(posedge clk) begin
    if (!rst_n || cnt_rst) begin
      ovr_flag <= 1'b0;
      ovr_cnt  <= '0;
    end else if (sample_valid && busy) begin
      ovr_flag <= 1'b1;
      if (ovr_cnt != '1) ovr_cnt <= ovr_cnt + 16'd1;
    end
  end

`ifndef SYNTHESIS
  a_overrun: assert property (@(posedge clk) disable iff (!rst_n) sample_valid |-> !busy)
    else $error("dsp_seq: sample while busy, dropped");                              // REQ-30
  a_mac_free: assert property (@(posedge clk) disable iff (!rst_n) mac_start |-> !mac_busy)
    else $error("dsp_seq: MAC issued while busy");                                    // REQ-30
  a_sqrt_free: assert property (@(posedge clk) disable iff (!rst_n) sq_start |-> !sq_busy)
    else $error("dsp_seq: isqrt issued while busy");                                  // REQ-30
  a_win_on_blk: assert property (@(posedge clk) disable iff (!rst_n) win_end_q |-> blk_end_q)
    else $error("dsp_seq: window end without block end");                             // REQ-09
  a_y_ready: assert property (@(posedge clk) disable iff (!rst_n)
    (pre_q == 3'd2 || pre_q == 3'd3 || pre_q == 3'd4) |-> y_dc_valid)
    else $error("dsp_seq: DC output not ready");                                      // REQ-06
  // dE format (SPEC 4.6): (blk_p*K_E) >>> 32 fits S(DE0_W), the bits above are sign
  a_de0_fits: assert property (@(posedge clk) disable iff (!rst_n)
    op_q == OP_E0 && mac_done |-> (mac_p[M_W-1:32+DE0_W-1] == '0 || mac_p[M_W-1:32+DE0_W-1] == '1))
    else $error("dsp_seq: (blk_p*K_E)>>>32 exceeds S%0d", DE0_W);                    // REQ-10
`endif

endmodule
