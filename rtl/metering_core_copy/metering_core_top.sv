// -----------------------------------------------------------------------------
// metering_core_top
// Metering and fault-detection core (SPEC 1, diagrams/block.svg). Teensy samples
// in, relay out; ESP32 link for registers and telemetry; re-arm button. Only
// wiring here: every function lives in the instantiated modules.
// v0.6 (SPEC 4.10): pole_prot between fault_detect and trip_fsm, prot_regs
// beside reg_file, a second cmd_parser for block-in frames, blk_tx between
// telemetry_tx and uart_tx. Ports and the CONSUMER (reset) behaviour unchanged.
//
// Parameters : CLK_HZ, FS_HZ, CYC_LOG2, WIN_LOG2, SAMPLE_W, DC_SHIFT,
//              UART_IN_BAUD, UART_ESP_BAUD, GAP_BITS, DROP_RESYNC_MAX   (SPEC 3.1)
// Ports      : clk                 in  1    CLK_HZ
//              rst_n               in  1    active low; async assert, sync release, >= 2
//                                           edges low (wrapper synchroniser, SPEC 5.4)
//              teensy_rx           in  1    Teensy UART, asynchronous
//              esp_rx              in  1    ESP32 UART, asynchronous
//              esp_tx              out 1    ESP32 UART
//              rearm_btn_n         in  1    re-arm button, active low, asynchronous
//              relay_en            out 1    1 = load connected (0 in reset, REQ-20)
//              trip_led            out 1    1 in TRIP_AR or LOCKOUT
// Latency    : trip ~32 cycles after the end of the frame that completes an IOC
// Implements : REQ-01..REQ-42 (through its submodules)
// -----------------------------------------------------------------------------
module metering_core_top #(
  parameter int unsigned CLK_HZ        = mc_pkg::CLK_HZ_DEFAULT,
  parameter int unsigned FS_HZ         = mc_pkg::FS_HZ_DEFAULT,
  parameter int unsigned CYC_LOG2      = mc_pkg::CYC_LOG2_DEFAULT,
  parameter int unsigned WIN_LOG2      = mc_pkg::WIN_LOG2_DEFAULT,
  parameter int unsigned SAMPLE_W      = mc_pkg::SAMPLE_W_DEFAULT,
  parameter int unsigned DC_SHIFT      = mc_pkg::DC_SHIFT_DEFAULT,
  parameter int unsigned UART_IN_BAUD  = mc_pkg::UART_IN_BAUD_DEFAULT,
  parameter int unsigned UART_ESP_BAUD = mc_pkg::UART_ESP_BAUD_DEFAULT,
  parameter int unsigned GAP_BITS      = mc_pkg::GAP_BITS_DEFAULT,
  parameter int unsigned DROP_RESYNC_MAX = mc_pkg::DROP_RESYNC_MAX_DEFAULT,
  // LoRa_Node: reset values of the calibration / preset registers (reg_file, prot_regs). The
  // defaults are mc_pkg's; a board build with no host passes its measured calibration here.
  parameter logic [mc_pkg::W_GAIN-1:0]  RV_GAIN_V    = mc_pkg::RST_GAIN_V,
  parameter logic [mc_pkg::W_GAIN-1:0]  RV_GAIN_IA   = mc_pkg::RST_GAIN_IA,
  parameter logic [mc_pkg::W_GAIN-1:0]  RV_GAIN_IB   = mc_pkg::RST_GAIN_IB,
  parameter logic [mc_pkg::W_I_NOM-1:0] RV_I_NOM     = mc_pkg::RST_I_NOM,
  parameter logic [mc_pkg::W_K-1:0]     RV_IOC_K     = mc_pkg::RST_IOC_K,
  parameter logic [mc_pkg::W_K-1:0]     RV_IOC_ABS_K = mc_pkg::RST_IOC_ABS_K
) (
  input  logic clk,
  input  logic rst_n,
  input  logic teensy_rx,
  input  logic esp_rx,
  output logic esp_tx,
  input  logic rearm_btn_n,
  output logic relay_en,
  output logic trip_led,
  // LoRa_Node additions: in lora_pole mode the over-current decision is made by the LoRa
  // protection FSM (prot_fsm); trip_fsm keeps the other protections and the relay interlock
  input  logic lora_pole,     // 1: IOC/SOC masked towards trip_fsm, no auto-start, no OC reclose
  input  logic remote_lko,    // pulse: LOCKOUT from the upstream pole -> trip_fsm LOCKOUT
  output logic ioc_req,       // fault_detect IOC request (sample level)
  output logic oc_req         // IOC or SOC request
);

  localparam int unsigned N_CH = mc_pkg::N_CH;
  localparam int unsigned DE_W = mc_pkg::de_w(CYC_LOG2);

`ifndef SYNTHESIS
  // D33: per-frame work (SPEC 4.9) must finish before the next frame
  initial begin
    if (CLK_HZ / FS_HZ < mc_pkg::FRAME_CYC_MAX + mc_pkg::FRAME_CYC_MARGIN)
      $error("metering_core_top: CLK_HZ/FS_HZ = %0d < %0d + %0d cycles per frame", CLK_HZ / FS_HZ,
             mc_pkg::FRAME_CYC_MAX, mc_pkg::FRAME_CYC_MARGIN);                        // REQ-30
  end
`endif

  // ---- time base ----
  logic tick_us, tick_ms;

  tick_gen #(.CLK_HZ(CLK_HZ)) u_tick (.clk(clk), .rst_n(rst_n), .tick_us(tick_us), .tick_ms(tick_ms));

  // ---- registers (reg_file outputs) ----
  logic [mc_pkg::W_CTRL-1:0]                   ctrl;
  logic [mc_pkg::W_FAULT_EN-1:0]               fault_en;
  logic [mc_pkg::W_TEL_INT_MS-1:0]             tel_int_ms;
  logic [mc_pkg::W_DEMO_K-1:0]                 demo_k;
  logic [N_CH-1:0][mc_pkg::W_GAIN-1:0]         gain;
  logic [N_CH-1:0][mc_pkg::W_OFS-1:0]          ofs;
  logic [mc_pkg::W_V_NOM-1:0]                  v_nom;
  logic [mc_pkg::W_FRAC-1:0]                   uv_frac, ov_frac, mm_frac;
  logic [mc_pkg::W_DLY-1:0]                    uv_dly, ov_dly, soc_dly, mm_dly;
  logic [mc_pkg::W_START_DLY-1:0]              start_dly;
  logic [mc_pkg::W_RECLOSE_DLY-1:0]            reclose_dly;
  logic [mc_pkg::W_RECLOSE_MAX-1:0]            reclose_max;
  logic [mc_pkg::W_I_NOM-1:0]                  i_nom;
  logic [mc_pkg::W_K-1:0]                      ioc_k, soc_k;
  logic [mc_pkg::W_IOC_DLY_US-1:0]             ioc_dly_us;
  logic [mc_pkg::W_MM_FLOOR-1:0]               mm_floor;
  logic [mc_pkg::W_LINK_TO_US-1:0]             link_to_us;
  logic                                        cmd_rearm, energy_rst, cnt_rst, force_trip, tel_now;

  // ---- Teensy link ----
  logic [7:0]                                  t_data;
  logic                                        t_valid, t_ferr;
  logic                                        sample_valid, link_ok;
  logic [N_CH-1:0][mc_pkg::RAW_W-1:0]          raw;
  logic [7:0]                                  drop_n;
  logic [mc_pkg::W_CNT32-1:0]                  frames_ok;
  logic [mc_pkg::W_CNT16-1:0]                  dropped, crc_err, framing_err, resync;

  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(UART_IN_BAUD)) u_rx_teensy (
    .clk(clk), .rst_n(rst_n), .rx(teensy_rx), .data(t_data), .valid(t_valid), .ferr(t_ferr));

  frame_parser #(.CLK_HZ(CLK_HZ), .BAUD(UART_IN_BAUD), .GAP_BITS(GAP_BITS), .SAMPLE_W(SAMPLE_W),
                 .DROP_RESYNC_MAX(DROP_RESYNC_MAX)) u_fp (
    .clk(clk), .rst_n(rst_n), .rx_data(t_data), .rx_valid(t_valid), .rx_ferr(t_ferr), .tick_us(tick_us),
    .link_to_us(link_to_us), .cnt_rst(cnt_rst), .sample_valid(sample_valid), .raw(raw), .drop_n(drop_n),
    .link_ok(link_ok), .frames_ok(frames_ok), .dropped(dropped), .crc_err(crc_err), .framing_err(framing_err),
    .resync(resync));

  // ---- measurement ----
  logic                                        ia_valid, smp_valid, blk_valid, win_valid;
  logic                                        dsp_busy, dsp_overrun, ovr_flag;
  logic [mc_pkg::W_CNT16-1:0]                  ovr_cnt;
  logic [N_CH-1:0][mc_pkg::CAL_W-1:0]          c;
  logic [N_CH-1:0]                             clip;
  logic [N_CH-1:0][mc_pkg::RMS_W-1:0]          rms_b, rms_w;
  logic [mc_pkg::IOC_THR_W-1:0]                ioc_thr;
  logic [mc_pkg::SOC_THR_W-1:0]                soc_thr;
  logic [mc_pkg::VTHR_W-1:0]                   uv_thr, ov_thr;
  logic [mc_pkg::HYS_W-1:0]                    hys;
  logic [mc_pkg::MM_THR_W-1:0]                 mm_thr;
  logic signed [DE_W-1:0]                      de;
  logic signed [mc_pkg::P_W-1:0]               p;
  logic [mc_pkg::S_W-1:0]                      s;

  dsp_seq #(.FS_HZ(FS_HZ), .CYC_LOG2(CYC_LOG2), .WIN_LOG2(WIN_LOG2), .DC_SHIFT(DC_SHIFT)) u_dsp (
    .clk(clk), .rst_n(rst_n), .sample_valid(sample_valid), .raw(raw), .drop_n(drop_n),
    .dc_track(ctrl[mc_pkg::CTRL_DC_TRACK_LSB +: N_CH]), .ofs(ofs), .gain(gain), .i_nom(i_nom),
    .ioc_k(ioc_k), .soc_k(soc_k), .v_nom(v_nom), .uv_frac(uv_frac), .ov_frac(ov_frac), .mm_frac(mm_frac),
    .mm_floor(mm_floor), .demo_k(demo_k), .cnt_rst(cnt_rst), .ia_valid(ia_valid), .smp_valid(smp_valid),
    .c(c), .clip(clip), .blk_valid(blk_valid), .rms_b(rms_b), .ioc_thr(ioc_thr), .soc_thr(soc_thr),
    .uv_thr(uv_thr), .ov_thr(ov_thr), .hys(hys), .mm_thr(mm_thr), .de(de), .win_valid(win_valid),
    .rms_w(rms_w), .p(p), .s(s), .busy(dsp_busy), .overrun(dsp_overrun), .ovr_flag(ovr_flag),
    .ovr_cnt(ovr_cnt));

  logic signed [mc_pkg::E_W-1:0]               e;
  logic                                        e_sat;

  energy_acc #(.DE_W(DE_W)) u_energy (
    .clk(clk), .rst_n(rst_n), .de_valid(blk_valid), .de(de), .energy_rst(energy_rst), .e(e), .e_sat(e_sat));

  // ---- protection ----
  logic [mc_pkg::N_FAULT-1:0]                  req, req_fsm, latch;
  logic                                        v_healthy, blk_done, relay_closed, trip_evt, btn_rearm;
  mc_pkg::trip_state_t                         state;
  mc_pkg::fault_code_t                         first_fault;
  logic [mc_pkg::RC_W-1:0]                     rc;

  // ---- pole role (prot_regs outputs, pole_prot, block-in) ----
  logic                                        role_pole, blk_en, oc_reclose_en, oc_ar;
  logic [mc_pkg::W_NODE_ID-1:0]                node_id, last_src, blk_src;
  logic [mc_pkg::W_MS-1:0]                     t_wait_ms, t_backup_ms, blk_hold_ms, blk_refresh_ms;
  logic [mc_pkg::W_MS-1:0]                     pcw_ms, oc_drop_ms;
  logic [mc_pkg::W_K-1:0]                      ioc_abs_k;
  logic                                        blk_rx, blk_tx_req, rec_tx_req, blk_sent;
  logic [7:0]                                  blk_flags, rec_byte;
  logic [mc_pkg::N_PST-1:0]                    pst;
  logic [mc_pkg::W_CNT16-1:0]                  blk_err;

  fault_detect #(.FS_HZ(FS_HZ)) u_fault (
    .clk(clk), .rst_n(rst_n), .ia_valid(ia_valid), .c_ia(c[mc_pkg::CH_IA]), .clip_ia(clip[mc_pkg::CH_IA]),
    .ioc_thr(ioc_thr), .ioc_dly_us(ioc_dly_us), .blk_valid(blk_valid), .rms_v(rms_b[mc_pkg::CH_V]),
    .rms_ia(rms_b[mc_pkg::CH_IA]), .rms_ib(rms_b[mc_pkg::CH_IB]), .soc_thr(soc_thr), .uv_thr(uv_thr),
    .ov_thr(ov_thr), .hys(hys), .mm_thr(mm_thr), .soc_dly(soc_dly), .mm_dly(mm_dly), .uv_dly(uv_dly),
    .ov_dly(ov_dly), .link_ok(link_ok), .relay_closed(relay_closed), .req(req), .v_healthy(v_healthy),
    .blk_done(blk_done));

  btn_debounce u_btn (.clk(clk), .rst_n(rst_n), .btn_n(rearm_btn_n), .tick_ms(tick_ms), .rearm(btn_rearm));

  pole_prot u_pole (
    .clk(clk), .rst_n(rst_n), .tick_us(tick_us), .tick_ms(tick_ms), .role_pole(role_pole), .blk_en(blk_en),
    .oc_reclose_en(oc_reclose_en), .t_wait_ms(t_wait_ms), .t_backup_ms(t_backup_ms), .blk_hold_ms(blk_hold_ms),
    .blk_refresh_ms(blk_refresh_ms), .pcw_ms(pcw_ms), .oc_drop_ms(oc_drop_ms), .ioc_abs_k(ioc_abs_k),
    .oc_en(fault_en[mc_pkg::FB_SOC:mc_pkg::FB_IOC]), .ia_valid(ia_valid), .c_ia(c[mc_pkg::CH_IA]),
    .clip_ia(clip[mc_pkg::CH_IA]), .ioc_thr(ioc_thr), .req(req), .state(state), .trip_evt(trip_evt),
    .blk_rx(blk_rx), .blk_src(blk_src), .req_fsm(req_fsm), .oc_ar(oc_ar), .blk_tx_req(blk_tx_req),
    .blk_flags(blk_flags), .rec_tx_req(rec_tx_req), .rec_byte(rec_byte), .pst(pst), .last_src(last_src));

  // LoRa_Node: over-current requests go to the LoRa protection FSM in lora_pole mode
  localparam logic [mc_pkg::N_FAULT-1:0] OC_BITS = mc_pkg::N_FAULT'((1 << mc_pkg::FB_IOC) | (1 << mc_pkg::FB_SOC));
  logic [mc_pkg::N_FAULT-1:0] req_tf;
  assign req_tf  = lora_pole ? (req_fsm & ~OC_BITS) : req_fsm;
  assign ioc_req = req[mc_pkg::FB_IOC];
  assign oc_req  = req[mc_pkg::FB_IOC] | req[mc_pkg::FB_SOC];

  trip_fsm u_fsm (
    .clk(clk), .rst_n(rst_n), .req(req_tf), .fault_en(fault_en), .auto_start(ctrl[mc_pkg::CTRL_AUTO_START] && !lora_pole),
    .auto_reclose(ctrl[mc_pkg::CTRL_AUTO_RECLOSE]), .oc_ar(oc_ar && !lora_pole), .link_ok(link_ok), .win_done(win_valid),
    .blk_done(blk_done), .v_healthy(v_healthy), .start_dly(start_dly), .reclose_dly(reclose_dly),
    .reclose_max(reclose_max), .rearm(btn_rearm || cmd_rearm), .force_trip(force_trip), .remote_lko(remote_lko),
    .state(state),
    .relay_closed(relay_closed), .relay_en(relay_en), .trip_led(trip_led), .first_fault(first_fault),
    .latch(latch), .rc(rc), .trip_evt(trip_evt));

  // ---- ESP32 link ----
  logic [7:0]                                  e_data, tx_data, rep_status, reg_rep_status;
  logic                                        e_valid, e_ferr, cmd_valid, cmd_write, rep_valid, reg_rep_valid;
  logic                                        tx_start, tx_ready, tx_busy, tel_start, tel_ready;
  logic [7:0]                                  tel_data;
  logic [mc_pkg::ADDR_W-1:0]                   cmd_addr, rep_addr, reg_rep_addr;
  logic [mc_pkg::DATA_W-1:0]                   cmd_data, rep_data, reg_rep_data, status_word;
  logic [mc_pkg::W_CNT16-1:0]                  cmd_err;
  logic                                        blk_write_unused;
  logic [mc_pkg::DATA_W-1:0]                   blk_data_unused;

  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(UART_ESP_BAUD)) u_rx_esp (
    .clk(clk), .rst_n(rst_n), .rx(esp_rx), .data(e_data), .valid(e_valid), .ferr(e_ferr));

  cmd_parser u_cmd (
    .clk(clk), .rst_n(rst_n), .rx_data(e_data), .rx_valid(e_valid), .rx_ferr(e_ferr), .tick_ms(tick_ms),
    .cnt_rst(cnt_rst), .cmd_valid(cmd_valid), .cmd_write(cmd_write), .cmd_addr(cmd_addr),
    .cmd_data(cmd_data), .cmd_err(cmd_err));

  cmd_parser #(.BLK_MODE(1'b1)) u_blk_rx (
    .clk(clk), .rst_n(rst_n), .rx_data(e_data), .rx_valid(e_valid), .rx_ferr(e_ferr), .tick_ms(tick_ms),
    .cnt_rst(cnt_rst), .cmd_valid(blk_rx), .cmd_write(blk_write_unused), .cmd_addr(blk_src),
    .cmd_data(blk_data_unused), .cmd_err(blk_err));

  reg_file #(.FS_HZ(FS_HZ), .RV_GAIN_V(RV_GAIN_V), .RV_GAIN_IA(RV_GAIN_IA), .RV_GAIN_IB(RV_GAIN_IB),
             .RV_I_NOM(RV_I_NOM), .RV_IOC_K(RV_IOC_K)) u_reg (
    .clk(clk), .rst_n(rst_n), .cmd_valid(cmd_valid), .cmd_write(cmd_write), .cmd_addr(cmd_addr),
    .cmd_data(cmd_data), .rms_w(rms_w), .p(p), .s(s), .e_int(e[mc_pkg::E_W-1:mc_pkg::E_FRAC]),
    .status_word(status_word), .frames_ok(frames_ok), .dropped(dropped), .crc_err(crc_err),
    .framing_err(framing_err), .cmd_err(cmd_err), .overrun(ovr_cnt), .resync(resync), .rep_valid(reg_rep_valid),
    .rep_addr(reg_rep_addr), .rep_status(reg_rep_status), .rep_data(reg_rep_data), .ctrl(ctrl), .fault_en(fault_en),
    .tel_int_ms(tel_int_ms), .demo_k(demo_k), .gain(gain), .ofs(ofs), .v_nom(v_nom), .uv_frac(uv_frac),
    .ov_frac(ov_frac), .uv_dly(uv_dly), .ov_dly(ov_dly), .start_dly(start_dly), .reclose_dly(reclose_dly),
    .reclose_max(reclose_max), .i_nom(i_nom), .ioc_k(ioc_k), .ioc_dly_us(ioc_dly_us), .soc_k(soc_k),
    .soc_dly(soc_dly), .mm_frac(mm_frac), .mm_floor(mm_floor), .mm_dly(mm_dly), .link_to_us(link_to_us),
    .rearm(cmd_rearm), .energy_rst(energy_rst), .cnt_rst(cnt_rst), .force_trip(force_trip), .tel_now(tel_now));

  prot_regs #(.RV_IOC_ABS_K(RV_IOC_ABS_K)) u_preg (
    .clk(clk), .rst_n(rst_n), .cmd_valid(cmd_valid), .cmd_write(cmd_write), .cmd_addr(cmd_addr),
    .cmd_data(cmd_data), .rep_valid_i(reg_rep_valid), .rep_addr_i(reg_rep_addr), .rep_status_i(reg_rep_status),
    .rep_data_i(reg_rep_data), .rep_valid(rep_valid), .rep_addr(rep_addr), .rep_status(rep_status),
    .rep_data(rep_data), .cnt_rst(cnt_rst), .pst(pst), .rec_bits(rec_byte[mc_pkg::REC_BRCVD:0]),
    .last_src(last_src), .blk_rx(blk_rx), .blk_sent(blk_sent), .blk_err(blk_err), .role_pole(role_pole),
    .node_id(node_id), .blk_en(blk_en), .oc_reclose_en(oc_reclose_en), .t_wait_ms(t_wait_ms),
    .t_backup_ms(t_backup_ms), .blk_hold_ms(blk_hold_ms), .blk_refresh_ms(blk_refresh_ms),
    .ioc_abs_k(ioc_abs_k), .pcw_ms(pcw_ms), .oc_drop_ms(oc_drop_ms));

  telemetry_tx u_tel (
    .clk(clk), .rst_n(rst_n), .tick_ms(tick_ms), .tel_int_ms(tel_int_ms), .sample_valid(sample_valid),
    .win_valid(win_valid), .trip_evt(trip_evt), .tel_now(tel_now), .rep_valid(rep_valid),
    .rep_addr(rep_addr), .rep_status(rep_status), .rep_data(rep_data), .rms_w(rms_w), .p(p), .s(s),
    .e_int(e[mc_pkg::E_W-1:mc_pkg::E_FRAC]), .fault_active(req), .latch(latch), .first_fault(first_fault),
    .rc(rc), .ovr_flag(ovr_flag), .relay_closed(relay_closed), .demo_k(demo_k), .link_ok(link_ok),
    .e_sat(e_sat), .state(state), .smp_valid(smp_valid), .clip(clip), .frames_ok(frames_ok),
    .dropped(dropped), .crc_err(crc_err), .framing_err(framing_err), .tx_ready(tel_ready),
    .tx_start(tel_start), .tx_data(tel_data), .status_word(status_word));

  blk_tx u_blk_tx (
    .clk(clk), .rst_n(rst_n), .blk_req(blk_tx_req), .blk_flags(blk_flags), .rec_req(rec_tx_req),
    .rec_byte(rec_byte), .rec_ffrc({rc, 1'b0, first_fault}), .node_id(node_id), .tel_start(tel_start),
    .tel_data(tel_data), .tel_ready(tel_ready), .tx_ready(tx_ready), .tx_start(tx_start), .tx_data(tx_data),
    .blk_sent(blk_sent));

  uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(UART_ESP_BAUD)) u_tx_esp (
    .clk(clk), .rst_n(rst_n), .data(tx_data), .start(tx_start), .ready(tx_ready), .busy(tx_busy), .tx(esp_tx));

  // Outputs read only by testbenches (Verilator ignores names matching *unused*)
  logic unused_ok;
  assign unused_ok = &{1'b0, c[mc_pkg::CH_V], c[mc_pkg::CH_IB], dsp_busy, dsp_overrun,
                       e[mc_pkg::E_FRAC-1:0], tx_busy, blk_write_unused, blk_data_unused};

endmodule
