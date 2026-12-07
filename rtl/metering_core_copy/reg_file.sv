// -----------------------------------------------------------------------------
// reg_file
// Run-time registers (SPEC 5.3) with their reset values, and the access logic
// for cmd_parser: reads of every address, writes to RW registers (masked to the
// register width), CMD bits as one-cycle pulses. Unknown address: status 1;
// write to a read-only register: status 2; a refused write replies data 0, an
// accepted one the stored value; CMD reads 0 (REQ-29, D13). Reading P_LO, S_LO
// or E_LO latches the matching _HI part. A LINK_TO_US write is clamped to
// [LINK_TO_MIN_US, LINK_TO_MAX_US] (D31). The reply goes to telemetry_tx.
//
// Parameters : FS_HZ  sample rate (sets LINK_TO_MIN_US, two frame periods)
// Ports      : clk, rst_n          in  1
//              cmd_valid, cmd_write, cmd_addr, cmd_data   in   from cmd_parser
//              rms_w, p, s, e_int  in       window values, energy integer part (RO)
//              status_word         in  32   telemetry bytes 28-31, event bit 0
//              frames_ok, dropped, crc_err, framing_err, cmd_err, overrun, resync  in  counters
//              rep_valid           out 1    one-cycle pulse: reply below
//              rep_addr, rep_status, rep_data  out 8/8/32
//              ctrl ... link_to_us out      RW registers
//              rearm, energy_rst, cnt_rst, force_trip, tel_now  out 1  CMD pulses
// Latency    : reply, register update and CMD pulses 1 cycle after cmd_valid
// Implements : REQ-28, REQ-29
// -----------------------------------------------------------------------------
module reg_file #(
  parameter int unsigned FS_HZ = mc_pkg::FS_HZ_DEFAULT,
  // LoRa_Node: reset values of the calibration / preset registers as parameters, so a board
  // build without a host (no ESP32) can boot calibrated. Defaults = mc_pkg (unchanged behaviour).
  parameter logic [mc_pkg::W_GAIN-1:0]  RV_GAIN_V  = mc_pkg::RST_GAIN_V,
  parameter logic [mc_pkg::W_GAIN-1:0]  RV_GAIN_IA = mc_pkg::RST_GAIN_IA,
  parameter logic [mc_pkg::W_GAIN-1:0]  RV_GAIN_IB = mc_pkg::RST_GAIN_IB,
  parameter logic [mc_pkg::W_I_NOM-1:0] RV_I_NOM   = mc_pkg::RST_I_NOM,
  parameter logic [mc_pkg::W_K-1:0]     RV_IOC_K   = mc_pkg::RST_IOC_K
) (
  input  logic                                          clk,
  input  logic                                          rst_n,
  input  logic                                          cmd_valid,
  input  logic                                          cmd_write,
  input  logic [mc_pkg::ADDR_W-1:0]                     cmd_addr,
  input  logic [mc_pkg::DATA_W-1:0]                     cmd_data,
  input  logic [mc_pkg::N_CH-1:0][mc_pkg::RMS_W-1:0]    rms_w,
  input  logic signed [mc_pkg::P_W-1:0]                 p,
  input  logic [mc_pkg::S_W-1:0]                        s,
  input  logic signed [mc_pkg::E_W-mc_pkg::E_FRAC-1:0]  e_int,          // E[63:24], floor (D4)
  input  logic [mc_pkg::DATA_W-1:0]                     status_word,
  input  logic [mc_pkg::W_CNT32-1:0]                    frames_ok,
  input  logic [mc_pkg::W_CNT16-1:0]                    dropped,
  input  logic [mc_pkg::W_CNT16-1:0]                    crc_err,
  input  logic [mc_pkg::W_CNT16-1:0]                    framing_err,
  input  logic [mc_pkg::W_CNT16-1:0]                    cmd_err,
  input  logic [mc_pkg::W_CNT16-1:0]                    overrun,
  input  logic [mc_pkg::W_CNT16-1:0]                    resync,
  output logic                                          rep_valid,
  output logic [mc_pkg::ADDR_W-1:0]                     rep_addr,
  output logic [7:0]                                    rep_status,
  output logic [mc_pkg::DATA_W-1:0]                     rep_data,
  output logic [mc_pkg::W_CTRL-1:0]                     ctrl,
  output logic [mc_pkg::W_FAULT_EN-1:0]                 fault_en,
  output logic [mc_pkg::W_TEL_INT_MS-1:0]               tel_int_ms,
  output logic [mc_pkg::W_DEMO_K-1:0]                   demo_k,
  output logic [mc_pkg::N_CH-1:0][mc_pkg::W_GAIN-1:0]   gain,
  output logic [mc_pkg::N_CH-1:0][mc_pkg::W_OFS-1:0]    ofs,
  output logic [mc_pkg::W_V_NOM-1:0]                    v_nom,
  output logic [mc_pkg::W_FRAC-1:0]                     uv_frac,
  output logic [mc_pkg::W_FRAC-1:0]                     ov_frac,
  output logic [mc_pkg::W_DLY-1:0]                      uv_dly,
  output logic [mc_pkg::W_DLY-1:0]                      ov_dly,
  output logic [mc_pkg::W_START_DLY-1:0]                start_dly,
  output logic [mc_pkg::W_RECLOSE_DLY-1:0]              reclose_dly,
  output logic [mc_pkg::W_RECLOSE_MAX-1:0]              reclose_max,
  output logic [mc_pkg::W_I_NOM-1:0]                    i_nom,
  output logic [mc_pkg::W_K-1:0]                        ioc_k,
  output logic [mc_pkg::W_IOC_DLY_US-1:0]               ioc_dly_us,
  output logic [mc_pkg::W_K-1:0]                        soc_k,
  output logic [mc_pkg::W_DLY-1:0]                      soc_dly,
  output logic [mc_pkg::W_FRAC-1:0]                     mm_frac,
  output logic [mc_pkg::W_MM_FLOOR-1:0]                 mm_floor,
  output logic [mc_pkg::W_DLY-1:0]                      mm_dly,
  output logic [mc_pkg::W_LINK_TO_US-1:0]               link_to_us,
  output logic                                          rearm,
  output logic                                          energy_rst,
  output logic                                          cnt_rst,
  output logic                                          force_trip,
  output logic                                          tel_now
);

  localparam int unsigned DW = mc_pkg::DATA_W;
  localparam int unsigned LTO_W = mc_pkg::W_LINK_TO_US;
  localparam logic [LTO_W-1:0] LTO_MIN = LTO_W'(mc_pkg::link_to_min_us(FS_HZ));   // D31
  localparam logic [LTO_W-1:0] LTO_MAX = LTO_W'(mc_pkg::LINK_TO_MAX_US);

  logic [mc_pkg::W_P_HI-1:0]  p_hi_q;
  logic [mc_pkg::W_S_HI-1:0]  s_hi_q;
  logic [mc_pkg::W_E_HI-1:0]  e_hi_q;

  logic [39:0]       p40;                                    // P as s40 (telemetry format)
  logic [39:0]       s40;
  logic [47:0]       e48;                                    // E integer part, s48 (D4)
  logic              known, writable;
  logic [DW-1:0]     rd, wmask;
  logic [7:0]        status;

  assign p40 = 40'(p);
  assign s40 = 40'(s);
  assign e48 = 48'(e_int);

  // read value, width mask and access of the addressed register
  always_comb begin
    known    = 1'b1;
    writable = 1'b1;
    rd       = '0;
    wmask    = '0;
    case (cmd_addr)
      mc_pkg::A_ID:          begin rd = mc_pkg::RST_ID; writable = 1'b0; end
      mc_pkg::A_CTRL:        begin rd = DW'(ctrl);        wmask = DW'({mc_pkg::W_CTRL{1'b1}});        end
      mc_pkg::A_CMD:         begin rd = '0;               wmask = DW'({mc_pkg::W_CMD{1'b1}});         end
      mc_pkg::A_FAULT_EN:    begin rd = DW'(fault_en);    wmask = DW'({mc_pkg::W_FAULT_EN{1'b1}});    end
      mc_pkg::A_TEL_INT_MS:  begin rd = DW'(tel_int_ms);  wmask = DW'({mc_pkg::W_TEL_INT_MS{1'b1}});  end
      mc_pkg::A_DEMO_K:      begin rd = DW'(demo_k);      wmask = DW'({mc_pkg::W_DEMO_K{1'b1}});      end
      mc_pkg::A_GAIN_V:      begin rd = DW'(gain[mc_pkg::CH_V]);  wmask = DW'({mc_pkg::W_GAIN{1'b1}}); end
      mc_pkg::A_GAIN_IA:     begin rd = DW'(gain[mc_pkg::CH_IA]); wmask = DW'({mc_pkg::W_GAIN{1'b1}}); end
      mc_pkg::A_GAIN_IB:     begin rd = DW'(gain[mc_pkg::CH_IB]); wmask = DW'({mc_pkg::W_GAIN{1'b1}}); end
      mc_pkg::A_OFS_V:       begin rd = DW'(ofs[mc_pkg::CH_V]);   wmask = DW'({mc_pkg::W_OFS{1'b1}});  end
      mc_pkg::A_OFS_IA:      begin rd = DW'(ofs[mc_pkg::CH_IA]);  wmask = DW'({mc_pkg::W_OFS{1'b1}});  end
      mc_pkg::A_OFS_IB:      begin rd = DW'(ofs[mc_pkg::CH_IB]);  wmask = DW'({mc_pkg::W_OFS{1'b1}});  end
      mc_pkg::A_V_NOM:       begin rd = DW'(v_nom);       wmask = DW'({mc_pkg::W_V_NOM{1'b1}});       end
      mc_pkg::A_UV_FRAC:     begin rd = DW'(uv_frac);     wmask = DW'({mc_pkg::W_FRAC{1'b1}});        end
      mc_pkg::A_OV_FRAC:     begin rd = DW'(ov_frac);     wmask = DW'({mc_pkg::W_FRAC{1'b1}});        end
      mc_pkg::A_UV_DLY:      begin rd = DW'(uv_dly);      wmask = DW'({mc_pkg::W_DLY{1'b1}});         end
      mc_pkg::A_OV_DLY:      begin rd = DW'(ov_dly);      wmask = DW'({mc_pkg::W_DLY{1'b1}});         end
      mc_pkg::A_START_DLY:   begin rd = DW'(start_dly);   wmask = DW'({mc_pkg::W_START_DLY{1'b1}});   end
      mc_pkg::A_RECLOSE_DLY: begin rd = DW'(reclose_dly); wmask = DW'({mc_pkg::W_RECLOSE_DLY{1'b1}}); end
      mc_pkg::A_RECLOSE_MAX: begin rd = DW'(reclose_max); wmask = DW'({mc_pkg::W_RECLOSE_MAX{1'b1}}); end
      mc_pkg::A_I_NOM:       begin rd = DW'(i_nom);       wmask = DW'({mc_pkg::W_I_NOM{1'b1}});       end
      mc_pkg::A_IOC_K:       begin rd = DW'(ioc_k);       wmask = DW'({mc_pkg::W_K{1'b1}});           end
      mc_pkg::A_IOC_DLY_US:  begin rd = DW'(ioc_dly_us);  wmask = DW'({mc_pkg::W_IOC_DLY_US{1'b1}});  end
      mc_pkg::A_SOC_K:       begin rd = DW'(soc_k);       wmask = DW'({mc_pkg::W_K{1'b1}});           end
      mc_pkg::A_SOC_DLY:     begin rd = DW'(soc_dly);     wmask = DW'({mc_pkg::W_DLY{1'b1}});         end
      mc_pkg::A_MM_FRAC:     begin rd = DW'(mm_frac);     wmask = DW'({mc_pkg::W_FRAC{1'b1}});        end
      mc_pkg::A_MM_FLOOR:    begin rd = DW'(mm_floor);    wmask = DW'({mc_pkg::W_MM_FLOOR{1'b1}});    end
      mc_pkg::A_MM_DLY:      begin rd = DW'(mm_dly);      wmask = DW'({mc_pkg::W_DLY{1'b1}});         end
      mc_pkg::A_LINK_TO_US:  begin rd = DW'(link_to_us);  wmask = DW'({mc_pkg::W_LINK_TO_US{1'b1}});  end
      mc_pkg::A_V_RMS:       begin rd = DW'(rms_w[mc_pkg::CH_V]);  writable = 1'b0; end
      mc_pkg::A_IA_RMS:      begin rd = DW'(rms_w[mc_pkg::CH_IA]); writable = 1'b0; end
      mc_pkg::A_IB_RMS:      begin rd = DW'(rms_w[mc_pkg::CH_IB]); writable = 1'b0; end
      mc_pkg::A_P_LO:        begin rd = p40[31:0];        writable = 1'b0; end
      mc_pkg::A_P_HI:        begin rd = DW'(p_hi_q);      writable = 1'b0; end
      mc_pkg::A_S_LO:        begin rd = s40[31:0];        writable = 1'b0; end
      mc_pkg::A_S_HI:        begin rd = DW'(s_hi_q);      writable = 1'b0; end
      mc_pkg::A_E_LO:        begin rd = e48[31:0];        writable = 1'b0; end
      mc_pkg::A_E_HI:        begin rd = DW'(e_hi_q);      writable = 1'b0; end
      mc_pkg::A_STATUS:      begin rd = status_word;      writable = 1'b0; end
      mc_pkg::A_FRAMES_OK:   begin rd = frames_ok;        writable = 1'b0; end
      mc_pkg::A_DROPPED:     begin rd = DW'(dropped);     writable = 1'b0; end
      mc_pkg::A_CRC_ERR:     begin rd = DW'(crc_err);     writable = 1'b0; end
      mc_pkg::A_FRAMING_ERR: begin rd = DW'(framing_err); writable = 1'b0; end
      mc_pkg::A_CMD_ERR:     begin rd = DW'(cmd_err);     writable = 1'b0; end
      mc_pkg::A_OVERRUN:     begin rd = DW'(overrun);     writable = 1'b0; end
      mc_pkg::A_RESYNC:      begin rd = DW'(resync);      writable = 1'b0; end
      default:               begin known = 1'b0; writable = 1'b0; end
    endcase
    if (!known)                    status = mc_pkg::RS_BAD_ADDR;
    else if (cmd_write && !writable) status = mc_pkg::RS_READ_ONLY;
    else                           status = mc_pkg::RS_OK;
  end

  logic             wr;
  logic [DW-1:0]    wm, wv;
  logic [LTO_W-1:0] lto_w;

  assign wr    = cmd_valid && cmd_write && known && writable;
  assign wm    = cmd_data & wmask;
  assign lto_w = (wm[LTO_W-1:0] < LTO_MIN) ? LTO_MIN : ((wm[LTO_W-1:0] > LTO_MAX) ? LTO_MAX : wm[LTO_W-1:0]);
  assign wv    = (cmd_addr == mc_pkg::A_LINK_TO_US) ? DW'(lto_w) : wm;   // stored value

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      ctrl        <= mc_pkg::RST_CTRL;
      fault_en    <= mc_pkg::RST_FAULT_EN;
      tel_int_ms  <= mc_pkg::RST_TEL_INT_MS;
      demo_k      <= mc_pkg::RST_DEMO_K;
      gain        <= {RV_GAIN_IB, RV_GAIN_IA, RV_GAIN_V};
      ofs         <= {mc_pkg::RST_OFS_IB, mc_pkg::RST_OFS_IA, mc_pkg::RST_OFS_V};
      v_nom       <= mc_pkg::RST_V_NOM;
      uv_frac     <= mc_pkg::RST_UV_FRAC;
      ov_frac     <= mc_pkg::RST_OV_FRAC;
      uv_dly      <= mc_pkg::RST_UV_DLY;
      ov_dly      <= mc_pkg::RST_OV_DLY;
      start_dly   <= mc_pkg::RST_START_DLY;
      reclose_dly <= mc_pkg::RST_RECLOSE_DLY;
      reclose_max <= mc_pkg::RST_RECLOSE_MAX;
      i_nom       <= RV_I_NOM;
      ioc_k       <= RV_IOC_K;
      ioc_dly_us  <= mc_pkg::RST_IOC_DLY_US;
      soc_k       <= mc_pkg::RST_SOC_K;
      soc_dly     <= mc_pkg::RST_SOC_DLY;
      mm_frac     <= mc_pkg::RST_MM_FRAC;
      mm_floor    <= mc_pkg::RST_MM_FLOOR;
      mm_dly      <= mc_pkg::RST_MM_DLY;
      link_to_us  <= mc_pkg::RST_LINK_TO_US;
      p_hi_q      <= '0;
      s_hi_q      <= '0;
      e_hi_q      <= '0;
      rep_valid   <= 1'b0;
      rep_addr    <= '0;
      rep_status  <= '0;
      rep_data    <= '0;
      rearm       <= 1'b0;
      energy_rst  <= 1'b0;
      cnt_rst     <= 1'b0;
      force_trip  <= 1'b0;
      tel_now     <= 1'b0;
    end else begin
      rep_valid  <= cmd_valid;
      rearm      <= 1'b0;
      energy_rst <= 1'b0;
      cnt_rst    <= 1'b0;
      force_trip <= 1'b0;
      tel_now    <= 1'b0;
      if (cmd_valid) begin
        rep_addr   <= cmd_addr;
        rep_status <= status;
        rep_data   <= (status != mc_pkg::RS_OK) ? '0 : (cmd_write ? wv : rd);
        if (!cmd_write) begin                                // reading _LO latches _HI
          if (cmd_addr == mc_pkg::A_P_LO) p_hi_q <= p40[39:32];
          if (cmd_addr == mc_pkg::A_S_LO) s_hi_q <= s40[39:32];
          if (cmd_addr == mc_pkg::A_E_LO) e_hi_q <= e48[47:32];
        end
      end
      if (wr) begin
        case (cmd_addr)
          mc_pkg::A_CTRL:        ctrl        <= wv[mc_pkg::W_CTRL-1:0];
          mc_pkg::A_CMD: begin
            rearm      <= wv[mc_pkg::CMD_REARM];
            energy_rst <= wv[mc_pkg::CMD_ENERGY_RST];
            cnt_rst    <= wv[mc_pkg::CMD_CNT_RST];
            force_trip <= wv[mc_pkg::CMD_FORCE_TRIP];
            tel_now    <= wv[mc_pkg::CMD_TEL_NOW];
          end
          mc_pkg::A_FAULT_EN:    fault_en    <= wv[mc_pkg::W_FAULT_EN-1:0];
          mc_pkg::A_TEL_INT_MS:  tel_int_ms  <= wv[mc_pkg::W_TEL_INT_MS-1:0];
          mc_pkg::A_DEMO_K:      demo_k      <= wv[mc_pkg::W_DEMO_K-1:0];
          mc_pkg::A_GAIN_V:      gain[mc_pkg::CH_V]  <= wv[mc_pkg::W_GAIN-1:0];
          mc_pkg::A_GAIN_IA:     gain[mc_pkg::CH_IA] <= wv[mc_pkg::W_GAIN-1:0];
          mc_pkg::A_GAIN_IB:     gain[mc_pkg::CH_IB] <= wv[mc_pkg::W_GAIN-1:0];
          mc_pkg::A_OFS_V:       ofs[mc_pkg::CH_V]   <= wv[mc_pkg::W_OFS-1:0];
          mc_pkg::A_OFS_IA:      ofs[mc_pkg::CH_IA]  <= wv[mc_pkg::W_OFS-1:0];
          mc_pkg::A_OFS_IB:      ofs[mc_pkg::CH_IB]  <= wv[mc_pkg::W_OFS-1:0];
          mc_pkg::A_V_NOM:       v_nom       <= wv[mc_pkg::W_V_NOM-1:0];
          mc_pkg::A_UV_FRAC:     uv_frac     <= wv[mc_pkg::W_FRAC-1:0];
          mc_pkg::A_OV_FRAC:     ov_frac     <= wv[mc_pkg::W_FRAC-1:0];
          mc_pkg::A_UV_DLY:      uv_dly      <= wv[mc_pkg::W_DLY-1:0];
          mc_pkg::A_OV_DLY:      ov_dly      <= wv[mc_pkg::W_DLY-1:0];
          mc_pkg::A_START_DLY:   start_dly   <= wv[mc_pkg::W_START_DLY-1:0];
          mc_pkg::A_RECLOSE_DLY: reclose_dly <= wv[mc_pkg::W_RECLOSE_DLY-1:0];
          mc_pkg::A_RECLOSE_MAX: reclose_max <= wv[mc_pkg::W_RECLOSE_MAX-1:0];
          mc_pkg::A_I_NOM:       i_nom       <= wv[mc_pkg::W_I_NOM-1:0];
          mc_pkg::A_IOC_K:       ioc_k       <= wv[mc_pkg::W_K-1:0];
          mc_pkg::A_IOC_DLY_US:  ioc_dly_us  <= wv[mc_pkg::W_IOC_DLY_US-1:0];
          mc_pkg::A_SOC_K:       soc_k       <= wv[mc_pkg::W_K-1:0];
          mc_pkg::A_SOC_DLY:     soc_dly     <= wv[mc_pkg::W_DLY-1:0];
          mc_pkg::A_MM_FRAC:     mm_frac     <= wv[mc_pkg::W_FRAC-1:0];
          mc_pkg::A_MM_FLOOR:    mm_floor    <= wv[mc_pkg::W_MM_FLOOR-1:0];
          mc_pkg::A_MM_DLY:      mm_dly      <= wv[mc_pkg::W_DLY-1:0];
          mc_pkg::A_LINK_TO_US:  link_to_us  <= wv[mc_pkg::W_LINK_TO_US-1:0];
          default: ;
        endcase
      end
    end
  end

`ifndef SYNTHESIS
  a_reply: assert property (@(posedge clk) disable iff (!rst_n) cmd_valid |=> rep_valid)
    else $error("reg_file: command without reply");                                   // REQ-28
  a_lto_range: assert property (@(posedge clk) disable iff (!rst_n)
    link_to_us >= LTO_MIN && link_to_us <= LTO_MAX)
    else $error("reg_file: LINK_TO_US %0d outside %0d..%0d", link_to_us, LTO_MIN, LTO_MAX);   // REQ-05
`endif

endmodule
