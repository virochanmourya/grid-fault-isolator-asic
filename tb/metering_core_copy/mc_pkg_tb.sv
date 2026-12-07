// -----------------------------------------------------------------------------
// mc_pkg_tb
// Checks mc_pkg against model/params.py: every constant by name, the register
// table (address, width, reset, access) and crc8() on reference messages.
// Input: <VEC_DIR>/mc_pkg_exp.txt from `python3 model/gen_vectors.py pkg`.
//   K <name> <dec>                     package constant
//   R <addr hex> <width> <reset dec> <RO|RW|WO>
//   C <len> <crc hex> <byte hex>...    crc8 over the bytes, init CRC8_INIT
//   N <nK> <nR> <nC>                   line counts (completeness check)
// Implements : REQ-02, REQ-28, REQ-29 (constants and CRC used by them)
// -----------------------------------------------------------------------------
module mc_pkg_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_REGS = 46;     // rows in SPEC 5.3 (one per address)

  int unsigned n_err;
  int unsigned n_k, n_r, n_c;

  // Package constant by name. Returns 0 if the name is not a package constant.
  function automatic bit pkg_const(input string name, output longint unsigned v);
    v = 0;
    case (name)
      "CLK_HZ_DEFAULT":        v = CLK_HZ_DEFAULT;
      "FS_HZ_DEFAULT":         v = FS_HZ_DEFAULT;
      "CYC_LOG2_DEFAULT":      v = CYC_LOG2_DEFAULT;
      "WIN_LOG2_DEFAULT":      v = WIN_LOG2_DEFAULT;
      "SAMPLE_W_DEFAULT":      v = SAMPLE_W_DEFAULT;
      "DC_SHIFT_DEFAULT":      v = DC_SHIFT_DEFAULT;
      "UART_IN_BAUD_DEFAULT":  v = UART_IN_BAUD_DEFAULT;
      "UART_ESP_BAUD_DEFAULT": v = UART_ESP_BAUD_DEFAULT;
      "GAP_BITS_DEFAULT":      v = GAP_BITS_DEFAULT;
      "DROP_RESYNC_MAX_DEFAULT": v = DROP_RESYNC_MAX_DEFAULT;
      "FRAME_CYC_MAX":         v = FRAME_CYC_MAX;
      "FRAME_CYC_MARGIN":      v = FRAME_CYC_MARGIN;
      "LINK_TO_MIN_US_DEFAULT": v = LINK_TO_MIN_US_DEFAULT;
      "LINK_TO_MAX_US":        v = LINK_TO_MAX_US;
      "RAW_W":                 v = RAW_W;
      "Y_W":                   v = Y_W;
      "DC_FRAC":               v = DC_FRAC;
      "DC_W":                  v = DC_W;
      "GAIN_W":                v = GAIN_W;
      "GAIN_FRAC":             v = GAIN_FRAC;
      "CAL_W":                 v = CAL_W;
      "SQ_W":                  v = SQ_W;
      "PROD_W":                v = PROD_W;
      "RAD_W":                 v = RAD_W;
      "RMS_W":                 v = RMS_W;
      "P_W":                   v = P_W;
      "S_W":                   v = S_W;
      "E_W":                   v = E_W;
      "E_FRAC":                v = E_FRAC;
      "T_S_Q4_W":              v = T_S_Q4_W;
      "K_E_W":                 v = K_E_W;
      "T_IOC_W":               v = T_IOC_W;
      "FCNT_W":                v = FCNT_W;
      "HC_W":                  v = HC_W;
      "RC_W":                  v = RC_W;
      "FRAME_VER":             v = FRAME_VER;
      "CLIP_MARGIN":           v = CLIP_MARGIN;
      "RC_CLR_BLKS":           v = RC_CLR_BLKS;
      "BTN_DEB_MS":            v = BTN_DEB_MS;
      "T_S_Q4_DEFAULT":        v = T_S_Q4_DEFAULT;
      "K_E_DEFAULT":           v = K_E_DEFAULT;
      "CH_V":                  v = CH_V;
      "CH_IA":                 v = CH_IA;
      "CH_IB":                 v = CH_IB;
      "N_CH":                  v = N_CH;
      "FC_NONE":               v = FC_NONE;
      "FC_IOC":                v = FC_IOC;
      "FC_SOC":                v = FC_SOC;
      "FC_MM":                 v = FC_MM;
      "FC_UV":                 v = FC_UV;
      "FC_OV":                 v = FC_OV;
      "FC_LINK":               v = FC_LINK;
      "FC_TEST":               v = FC_TEST;
      "FB_IOC":                v = FB_IOC;
      "FB_SOC":                v = FB_SOC;
      "FB_MM":                 v = FB_MM;
      "FB_UV":                 v = FB_UV;
      "FB_OV":                 v = FB_OV;
      "FB_LINK":               v = FB_LINK;
      "FB_TEST":               v = FB_TEST;
      "N_FAULT":               v = N_FAULT;
      "N_FAULT_EN":            v = N_FAULT_EN;
      "ST_INIT":               v = ST_INIT;
      "ST_WAIT_V":             v = ST_WAIT_V;
      "ST_CLOSED":             v = ST_CLOSED;
      "ST_TRIP_AR":            v = ST_TRIP_AR;
      "ST_LOCKOUT":            v = ST_LOCKOUT;
      "ADDR_W":                v = ADDR_W;
      "DATA_W":                v = DATA_W;
      "CTRL_AUTO_START":       v = CTRL_AUTO_START;
      "CTRL_AUTO_RECLOSE":     v = CTRL_AUTO_RECLOSE;
      "CTRL_DC_TRACK_LSB":     v = CTRL_DC_TRACK_LSB;
      "CMD_REARM":             v = CMD_REARM;
      "CMD_ENERGY_RST":        v = CMD_ENERGY_RST;
      "CMD_CNT_RST":           v = CMD_CNT_RST;
      "CMD_FORCE_TRIP":        v = CMD_FORCE_TRIP;
      "CMD_TEL_NOW":           v = CMD_TEL_NOW;
      "STB_RELAY":             v = STB_RELAY;
      "STB_DEMO":              v = STB_DEMO;
      "STB_LINK_OK":           v = STB_LINK_OK;
      "STB_CLIP_LSB":          v = STB_CLIP_LSB;
      "STB_E_SAT":             v = STB_E_SAT;
      "STB_EVENT":             v = STB_EVENT;
      "B30_OVR":               v = B30_OVR;
      "Q12":                   v = Q12;
      "Q15":                   v = Q15;
      "HYS_SHIFT":             v = HYS_SHIFT;
      "SQRT2_W":               v = SQRT2_W;
      "SQRT2_Q15":             v = SQRT2_Q15;
      "IOC_THR_W":             v = IOC_THR_W;
      "SOC_THR_W":             v = SOC_THR_W;
      "VTHR_W":                v = VTHR_W;
      "HYS_W":                 v = HYS_W;
      "MM_THR_W":              v = MM_THR_W;
      "IOC_THR_RST":           v = IOC_THR_RST;
      "SOC_THR_RST":           v = SOC_THR_RST;
      "UV_THR_RST":            v = UV_THR_RST;
      "OV_THR_RST":            v = OV_THR_RST;
      "HYS_RST":               v = HYS_RST;
      "CMD_SYNC":              v = CMD_SYNC;
      "OP_WRITE":              v = OP_WRITE;
      "OP_READ":               v = OP_READ;
      "PKT_SYNC":              v = PKT_SYNC;
      "PKT_TEL":               v = PKT_TEL;
      "PKT_REPLY":             v = PKT_REPLY;
      "CMD_LEN":               v = CMD_LEN;
      "REPLY_LEN":             v = REPLY_LEN;
      "TEL_LEN":               v = TEL_LEN;
      "CMD_GAP_MS":            v = CMD_GAP_MS;
      "RS_OK":                 v = RS_OK;
      "RS_BAD_ADDR":           v = RS_BAD_ADDR;
      "RS_READ_ONLY":          v = RS_READ_ONLY;
      "CRC8_POLY":             v = CRC8_POLY;
      "CRC8_INIT":             v = CRC8_INIT;
      default:                 return 1'b0;
    endcase
    return 1'b1;
  endfunction

  // Register table as the package defines it. Returns 0 for an unknown address.
  function automatic bit reg_info(input logic [ADDR_W-1:0] addr, output int unsigned w,
                                  output longint unsigned rst, output string acc);
    w   = 0;
    rst = 0;
    acc = "RO";
    case (addr)
      A_ID:          begin w = W_ID;          rst = RST_ID;                          end
      A_CTRL:        begin w = W_CTRL;        rst = RST_CTRL;        acc = "RW";     end
      A_CMD:         begin w = W_CMD;         rst = RST_CMD;         acc = "WO";     end
      A_FAULT_EN:    begin w = W_FAULT_EN;    rst = RST_FAULT_EN;    acc = "RW";     end
      A_TEL_INT_MS:  begin w = W_TEL_INT_MS;  rst = RST_TEL_INT_MS;  acc = "RW";     end
      A_DEMO_K:      begin w = W_DEMO_K;      rst = RST_DEMO_K;      acc = "RW";     end
      A_GAIN_V:      begin w = W_GAIN;        rst = RST_GAIN_V;      acc = "RW";     end
      A_GAIN_IA:     begin w = W_GAIN;        rst = RST_GAIN_IA;     acc = "RW";     end
      A_GAIN_IB:     begin w = W_GAIN;        rst = RST_GAIN_IB;     acc = "RW";     end
      A_OFS_V:       begin w = W_OFS;         rst = RST_OFS_V;       acc = "RW";     end
      A_OFS_IA:      begin w = W_OFS;         rst = RST_OFS_IA;      acc = "RW";     end
      A_OFS_IB:      begin w = W_OFS;         rst = RST_OFS_IB;      acc = "RW";     end
      A_V_NOM:       begin w = W_V_NOM;       rst = RST_V_NOM;       acc = "RW";     end
      A_UV_FRAC:     begin w = W_FRAC;        rst = RST_UV_FRAC;     acc = "RW";     end
      A_OV_FRAC:     begin w = W_FRAC;        rst = RST_OV_FRAC;     acc = "RW";     end
      A_UV_DLY:      begin w = W_DLY;         rst = RST_UV_DLY;      acc = "RW";     end
      A_OV_DLY:      begin w = W_DLY;         rst = RST_OV_DLY;      acc = "RW";     end
      A_START_DLY:   begin w = W_START_DLY;   rst = RST_START_DLY;   acc = "RW";     end
      A_RECLOSE_DLY: begin w = W_RECLOSE_DLY; rst = RST_RECLOSE_DLY; acc = "RW";     end
      A_RECLOSE_MAX: begin w = W_RECLOSE_MAX; rst = RST_RECLOSE_MAX; acc = "RW";     end
      A_I_NOM:       begin w = W_I_NOM;       rst = RST_I_NOM;       acc = "RW";     end
      A_IOC_K:       begin w = W_K;           rst = RST_IOC_K;       acc = "RW";     end
      A_IOC_DLY_US:  begin w = W_IOC_DLY_US;  rst = RST_IOC_DLY_US;  acc = "RW";     end
      A_SOC_K:       begin w = W_K;           rst = RST_SOC_K;       acc = "RW";     end
      A_SOC_DLY:     begin w = W_DLY;         rst = RST_SOC_DLY;     acc = "RW";     end
      A_MM_FRAC:     begin w = W_FRAC;        rst = RST_MM_FRAC;     acc = "RW";     end
      A_MM_FLOOR:    begin w = W_MM_FLOOR;    rst = RST_MM_FLOOR;    acc = "RW";     end
      A_MM_DLY:      begin w = W_DLY;         rst = RST_MM_DLY;      acc = "RW";     end
      A_LINK_TO_US:  begin w = W_LINK_TO_US;  rst = RST_LINK_TO_US;  acc = "RW";     end
      A_V_RMS:       w = W_RMS;
      A_IA_RMS:      w = W_RMS;
      A_IB_RMS:      w = W_RMS;
      A_P_LO:        w = DATA_W;
      A_P_HI:        w = W_P_HI;
      A_S_LO:        w = DATA_W;
      A_S_HI:        w = W_S_HI;
      A_E_LO:        w = DATA_W;
      A_E_HI:        w = W_E_HI;
      A_STATUS:      w = DATA_W;
      A_FRAMES_OK:   w = W_CNT32;
      A_DROPPED:     w = W_CNT16;
      A_CRC_ERR:     w = W_CNT16;
      A_FRAMING_ERR: w = W_CNT16;
      A_CMD_ERR:     w = W_CNT16;
      A_OVERRUN:     w = W_CNT16;
      A_RESYNC:      w = W_CNT16;
      default:       return 1'b0;
    endcase
    return 1'b1;
  endfunction

  // Elaboration-time checks of the derived constants against SPEC 3.1 / 4.7
  initial begin
    if (T_S_Q4_DEFAULT != 2500)      $error("T_S_Q4_DEFAULT %0d != 2500", T_S_Q4_DEFAULT);
    if (K_E_DEFAULT != 3_127_500)    $error("K_E_DEFAULT %0d != 3127500", K_E_DEFAULT);
    if (IOC_THR_RST != 6187)         $error("IOC_THR_RST %0d != 6187", IOC_THR_RST);
    if (SOC_THR_RST != 2625)         $error("SOC_THR_RST %0d != 2625", SOC_THR_RST);
    if (K_E_DEFAULT >= (64'd1 << K_E_W)) $error("K_E does not fit K_E_W");
    if (k_e(1600) >= (64'd1 << K_E_W))   $error("K_E(1600) does not fit K_E_W");
    if (t_s_q4(1600) >= (1 << T_S_Q4_W)) $error("T_S_Q4(1600) does not fit T_S_Q4_W");
  end

  initial begin
    string            vec_dir, fname, tag, name, acc, acc_pkg;
    int               fd, r;
    longint unsigned  val, v_pkg, rst, rst_pkg;
    int unsigned      w, w_pkg, len, exp_k, exp_r, exp_c;
    logic [ADDR_W-1:0] addr;
    logic [7:0]       b, crc, crc_exp;
    bit               got_n;

    n_err = 0;
    n_k   = 0;
    n_r   = 0;
    n_c   = 0;
    got_n = 1'b0;
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
    fname = {vec_dir, "/mc_pkg_exp.txt"};
    fd = $fopen(fname, "r");
    if (fd == 0) $fatal(1, "cannot open %s", fname);

    while ($fscanf(fd, "%s", tag) == 1) begin
      case (tag)
        "K": begin
          r = $fscanf(fd, "%s %d", name, val);
          n_k++;
          if (!pkg_const(name, v_pkg)) begin
            $error("K %s: not in mc_pkg", name);
            n_err++;
          end else if (v_pkg != val) begin
            $error("K %s: mc_pkg %0d, params.py %0d", name, v_pkg, val);
            n_err++;
          end
        end
        "R": begin
          r = $fscanf(fd, "%h %d %d %s", addr, w, rst, acc);
          n_r++;
          if (!reg_info(addr, w_pkg, rst_pkg, acc_pkg)) begin
            $error("R 0x%02h: address not in mc_pkg", addr);
            n_err++;
          end else if (w_pkg != w || rst_pkg != rst || acc_pkg != acc) begin
            $error("R 0x%02h: mc_pkg w=%0d rst=%0d %s, params.py w=%0d rst=%0d %s",
                   addr, w_pkg, rst_pkg, acc_pkg, w, rst, acc);
            n_err++;
          end
        end
        "C": begin
          r = $fscanf(fd, "%d %h", len, crc_exp);
          crc = CRC8_INIT;
          for (int unsigned i = 0; i < len; i++) begin
            r = $fscanf(fd, "%h", b);
            crc = crc8(crc, b);
          end
          n_c++;
          if (crc !== crc_exp) begin
            $error("C #%0d (len %0d): crc8 %02h, expected %02h", n_c, len, crc, crc_exp);
            n_err++;
          end
        end
        "N": begin
          r = $fscanf(fd, "%d %d %d", exp_k, exp_r, exp_c);
          got_n = 1'b1;
        end
        default: begin
          $error("bad tag '%s' in %s", tag, fname);
          n_err++;
        end
      endcase
    end
    $fclose(fd);

    if (!got_n || n_k != exp_k || n_r != exp_r || n_c != exp_c) begin
      $error("line counts K/R/C %0d/%0d/%0d, expected %0d/%0d/%0d", n_k, n_r, n_c,
             exp_k, exp_r, exp_c);
      n_err++;
    end
    if (n_r != N_REGS) begin
      $error("%0d registers checked, SPEC 5.3 has %0d", n_r, N_REGS);
      n_err++;
    end

    if (n_err == 0) $display("PASS mc_pkg_tb: %0d constants, %0d registers, %0d CRC vectors",
                             n_k, n_r, n_c);
    else            $display("FAIL mc_pkg_tb: %0d errors", n_err);
    $finish;
  end

endmodule
