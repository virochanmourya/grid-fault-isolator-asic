// -----------------------------------------------------------------------------
// mc_pkg
// Shared constants, types and functions of the metering core, so that every
// module and testbench uses one definition: elaboration-parameter defaults,
// fixed number formats, fault codes, trip FSM states, the register map with
// reset values, ESP32 link codes and the CRC-8 byte update.
// Values must equal model/params.py (checked by tb/mc_pkg_tb.sv).
// RTL refers to it as mc_pkg::NAME: Yosys 0.46 (read_verilog -sv) has no
// 'import', and functions assign to their name because it has no 'return'.
//
// Parameters : none (package)
// Ports      : none (package)
// Latency    : crc8() is combinational, 8 XOR stages
// Implements : REQ-02, REQ-21, REQ-28, REQ-29 (constants and CRC only)
// -----------------------------------------------------------------------------
package mc_pkg;

  // Lint runs see mc_pkg with one module, which uses only some shared constants.
  /* verilator lint_off UNUSEDPARAM */

  // ---------------------------------------------------------------------------
  // Elaboration-parameter defaults (SPEC 3.1). Modules use these as parameter
  // defaults; metering_core_top is the only place they are overridden.
  // ---------------------------------------------------------------------------
  localparam int unsigned CLK_HZ_DEFAULT        = 100_000_000;
  localparam int unsigned FS_HZ_DEFAULT         = 6400;
  localparam int unsigned CYC_LOG2_DEFAULT      = 7;
  localparam int unsigned WIN_LOG2_DEFAULT      = 10;
  localparam int unsigned SAMPLE_W_DEFAULT      = 16;
  localparam int unsigned DC_SHIFT_DEFAULT      = 12;      // DEFAULT
  localparam int unsigned UART_IN_BAUD_DEFAULT  = 1_000_000;
  localparam int unsigned UART_ESP_BAUD_DEFAULT = 115_200; // DEFAULT
  localparam int unsigned GAP_BITS_DEFAULT      = 20;      // DEFAULT
  localparam int unsigned DROP_RESYNC_MAX_DEFAULT = 32;    // DEFAULT, SEQ jump above = resync (D30)

  // Clock budget (SPEC 3.1, D33): CLK_HZ/FS_HZ >= worst frame (4.9) + margin
  localparam int unsigned FRAME_CYC_MAX    = 630;
  localparam int unsigned FRAME_CYC_MARGIN = 70;           // DEFAULT

  // ---------------------------------------------------------------------------
  // Fixed number formats (SPEC 3.1, 4, 6.1)
  // ---------------------------------------------------------------------------
  localparam int unsigned RAW_W     = 16;                // UQ16.0 raw, left-justified
  localparam int unsigned Y_W       = RAW_W + 1;         // S17.0 after DC removal
  localparam int unsigned DC_FRAC   = 16;
  localparam int unsigned DC_W      = RAW_W + DC_FRAC;   // UQ16.16 DC estimate
  localparam int unsigned GAIN_W    = 24;                // UQ8.16 gain register
  localparam int unsigned GAIN_FRAC = 16;
  localparam int unsigned CAL_W     = 20;                // S20.0 mV / mA, +-(2^19-1)
  localparam int unsigned SQ_W      = 2 * (CAL_W - 1);   // UQ38 c^2
  localparam int unsigned PROD_W    = SQ_W + 1;          // S39 c_v * c_ia
  localparam int unsigned RAD_W     = 40;                // isqrt radicand
  localparam int unsigned RMS_W     = RAD_W / 2;         // UQ20 root (value <= 2^19-1)
  localparam int unsigned P_W       = PROD_W;            // S39 uW
  localparam int unsigned S_W       = SQ_W;              // UQ38 uVA
  localparam int unsigned E_W       = 64;                // S64 = Q40.24 mWh
  localparam int unsigned E_FRAC    = 24;
  localparam int unsigned T_S_Q4_W  = 16;                // UQ12.4 us, FS_HZ >= 1600
  localparam int unsigned K_E_W     = 24;                // U24, FS_HZ >= 1600
  localparam int unsigned T_IOC_W   = 20;                // UQ16.4 us, IOC timer
  localparam int unsigned FCNT_W    = 8;                 // SOC/MM/UV/OV block counters
  localparam int unsigned HC_W      = 16;                // healthy-block counter
  localparam int unsigned RC_W      = 4;                 // reclose counter
  localparam int unsigned FRAME_VER = 1;

  // Raw within CLIP_MARGIN counts of a rail sets the clip flag (REQ-07):
  // x < 256 or x > 65279, i.e. x[15:8] is all 0 or all 1.
  localparam int unsigned CLIP_MARGIN = 256;

  localparam int unsigned RC_CLR_BLKS = 3000;            // DEFAULT, 60 s closed -> rc = 0
  localparam int unsigned BTN_DEB_MS  = 16;              // re-arm button debounce (REQ-24)

  // Derived formats (SPEC 3.1). Constant functions, elaboration time only.
  function automatic int unsigned blk_sq_w(input int unsigned cyc_log2);
    blk_sq_w = SQ_W + cyc_log2;
  endfunction

  function automatic int unsigned blk_p_w(input int unsigned cyc_log2);
    blk_p_w = PROD_W + cyc_log2;
  endfunction

  function automatic int unsigned win_sq_w(input int unsigned win_log2);
    win_sq_w = SQ_W + win_log2;
  endfunction

  function automatic int unsigned win_p_w(input int unsigned win_log2);
    win_p_w = PROD_W + win_log2;
  endfunction

  // Sample period in us, UQ12.4: round(16e6 / fs_hz)
  function automatic int unsigned t_s_q4(input int unsigned fs_hz);
    t_s_q4 = (32'd16_000_000 + fs_hz / 2) / fs_hz;
  endfunction

  // mWh per uW-sample, scaled by 2^56: round(2^56 / (3.6e6 * fs_hz))
  function automatic longint unsigned k_e(input int unsigned fs_hz);
    longint unsigned den;
    den = 64'd3_600_000 * fs_hz;
    k_e = ((64'd1 << 56) + den / 2) / den;
  endfunction

  // LINK_TO_US range (SPEC 5.3, D31): two frame periods, ceil(2e6 / fs_hz) us, to 10 ms
  function automatic int unsigned link_to_min_us(input int unsigned fs_hz);
    link_to_min_us = (32'd2_000_000 + fs_hz - 1) / fs_hz;
  endfunction

  localparam int unsigned     T_S_Q4_DEFAULT = t_s_q4(FS_HZ_DEFAULT);   // 2500
  localparam longint unsigned K_E_DEFAULT    = k_e(FS_HZ_DEFAULT);      // 3_127_500
  localparam int unsigned     LINK_TO_MIN_US_DEFAULT = link_to_min_us(FS_HZ_DEFAULT);   // 313
  localparam int unsigned     LINK_TO_MAX_US = 10_000;

  // ---------------------------------------------------------------------------
  // Channels: frame order, register order and DC_TRACK bit order (SPEC 5.1, 5.3)
  // ---------------------------------------------------------------------------
  localparam int unsigned CH_V  = 0;
  localparam int unsigned CH_IA = 1;
  localparam int unsigned CH_IB = 2;
  localparam int unsigned N_CH  = 3;

  // ---------------------------------------------------------------------------
  // Fault codes (SPEC 4.8). Request, FAULT_EN, FAULT_ACTIVE and FAULT_LATCH
  // vectors use bit n-1 for code n. Priority on the same clock: IOC first.
  // ---------------------------------------------------------------------------
  typedef enum logic [2:0] {
    FC_NONE = 3'd0,
    FC_IOC  = 3'd1,
    FC_SOC  = 3'd2,
    FC_MM   = 3'd3,
    FC_UV   = 3'd4,
    FC_OV   = 3'd5,
    FC_LINK = 3'd6,
    FC_TEST = 3'd7
  } fault_code_t;

  localparam int unsigned FB_IOC  = 0;
  localparam int unsigned FB_SOC  = 1;
  localparam int unsigned FB_MM   = 2;
  localparam int unsigned FB_UV   = 3;
  localparam int unsigned FB_OV   = 4;
  localparam int unsigned FB_LINK = 5;
  localparam int unsigned FB_TEST = 6;
  localparam int unsigned N_FAULT    = 7;                // request vector width
  localparam int unsigned N_FAULT_EN = 6;                // TEST cannot be masked

  // Trip FSM states (SPEC 4.8). Encoding is reported in telemetry byte 32.
  typedef enum logic [2:0] {
    ST_INIT    = 3'd0,
    ST_WAIT_V  = 3'd1,
    ST_CLOSED  = 3'd2,
    ST_TRIP_AR = 3'd3,
    ST_LOCKOUT = 3'd4
  } trip_state_t;

  // ---------------------------------------------------------------------------
  // Register map (SPEC 5.3). A_ = address, W_ = width, RST_ = reset value.
  // ---------------------------------------------------------------------------
  localparam int unsigned ADDR_W = 8;
  localparam int unsigned DATA_W = 32;

  localparam logic [ADDR_W-1:0] A_ID          = 8'h00;
  localparam logic [ADDR_W-1:0] A_CTRL        = 8'h01;
  localparam logic [ADDR_W-1:0] A_CMD         = 8'h02;
  localparam logic [ADDR_W-1:0] A_FAULT_EN    = 8'h03;
  localparam logic [ADDR_W-1:0] A_TEL_INT_MS  = 8'h04;
  localparam logic [ADDR_W-1:0] A_DEMO_K      = 8'h05;
  localparam logic [ADDR_W-1:0] A_GAIN_V      = 8'h08;
  localparam logic [ADDR_W-1:0] A_GAIN_IA     = 8'h09;
  localparam logic [ADDR_W-1:0] A_GAIN_IB     = 8'h0A;
  localparam logic [ADDR_W-1:0] A_OFS_V       = 8'h0B;
  localparam logic [ADDR_W-1:0] A_OFS_IA      = 8'h0C;
  localparam logic [ADDR_W-1:0] A_OFS_IB      = 8'h0D;
  localparam logic [ADDR_W-1:0] A_V_NOM       = 8'h10;
  localparam logic [ADDR_W-1:0] A_UV_FRAC     = 8'h11;
  localparam logic [ADDR_W-1:0] A_OV_FRAC     = 8'h12;
  localparam logic [ADDR_W-1:0] A_UV_DLY      = 8'h13;
  localparam logic [ADDR_W-1:0] A_OV_DLY      = 8'h14;
  localparam logic [ADDR_W-1:0] A_START_DLY   = 8'h15;
  localparam logic [ADDR_W-1:0] A_RECLOSE_DLY = 8'h16;
  localparam logic [ADDR_W-1:0] A_RECLOSE_MAX = 8'h17;
  localparam logic [ADDR_W-1:0] A_I_NOM       = 8'h18;
  localparam logic [ADDR_W-1:0] A_IOC_K       = 8'h19;
  localparam logic [ADDR_W-1:0] A_IOC_DLY_US  = 8'h1A;
  localparam logic [ADDR_W-1:0] A_SOC_K       = 8'h1B;
  localparam logic [ADDR_W-1:0] A_SOC_DLY     = 8'h1C;
  localparam logic [ADDR_W-1:0] A_MM_FRAC     = 8'h1D;
  localparam logic [ADDR_W-1:0] A_MM_FLOOR    = 8'h1E;
  localparam logic [ADDR_W-1:0] A_MM_DLY      = 8'h1F;
  localparam logic [ADDR_W-1:0] A_LINK_TO_US  = 8'h20;
  localparam logic [ADDR_W-1:0] A_V_RMS       = 8'h40;
  localparam logic [ADDR_W-1:0] A_IA_RMS      = 8'h41;
  localparam logic [ADDR_W-1:0] A_IB_RMS      = 8'h42;
  localparam logic [ADDR_W-1:0] A_P_LO        = 8'h43;
  localparam logic [ADDR_W-1:0] A_P_HI        = 8'h44;
  localparam logic [ADDR_W-1:0] A_S_LO        = 8'h45;
  localparam logic [ADDR_W-1:0] A_S_HI        = 8'h46;
  localparam logic [ADDR_W-1:0] A_E_LO        = 8'h47;
  localparam logic [ADDR_W-1:0] A_E_HI        = 8'h48;
  localparam logic [ADDR_W-1:0] A_STATUS      = 8'h49;
  localparam logic [ADDR_W-1:0] A_FRAMES_OK   = 8'h4A;
  localparam logic [ADDR_W-1:0] A_DROPPED     = 8'h4B;
  localparam logic [ADDR_W-1:0] A_CRC_ERR     = 8'h4C;
  localparam logic [ADDR_W-1:0] A_FRAMING_ERR = 8'h4D;
  localparam logic [ADDR_W-1:0] A_CMD_ERR     = 8'h4E;
  localparam logic [ADDR_W-1:0] A_OVERRUN     = 8'h4F;            // samples dropped by dsp_seq
  localparam logic [ADDR_W-1:0] A_RESYNC      = 8'h50;            // SEQ resyncs (D30)

  localparam int unsigned W_ID          = 32;
  localparam int unsigned W_CTRL        = 5;
  localparam int unsigned W_CMD         = 5;
  localparam int unsigned W_FAULT_EN    = N_FAULT_EN;
  localparam int unsigned W_TEL_INT_MS  = 16;
  localparam int unsigned W_DEMO_K      = 16;
  localparam int unsigned W_GAIN        = GAIN_W;
  localparam int unsigned W_OFS         = RAW_W;
  localparam int unsigned W_V_NOM       = 20;
  localparam int unsigned W_FRAC        = 16;            // UV_FRAC, OV_FRAC, MM_FRAC
  localparam int unsigned W_DLY         = 8;             // UV/OV/SOC/MM_DLY
  localparam int unsigned W_START_DLY   = 16;
  localparam int unsigned W_RECLOSE_DLY = 16;
  localparam int unsigned W_RECLOSE_MAX = RC_W;
  localparam int unsigned W_I_NOM       = 20;
  localparam int unsigned W_K           = 16;            // IOC_K, SOC_K
  localparam int unsigned W_IOC_DLY_US  = 16;
  localparam int unsigned W_MM_FLOOR    = 20;
  localparam int unsigned W_LINK_TO_US  = 16;
  localparam int unsigned W_RMS         = RMS_W;
  localparam int unsigned W_P_HI        = 8;             // P s40 = {P_HI, P_LO}
  localparam int unsigned W_S_HI        = 8;             // S u40 = {S_HI, S_LO}
  localparam int unsigned W_E_HI        = 16;            // E integer s48 = {E_HI, E_LO}
  localparam int unsigned W_CNT32       = 32;            // FRAMES_OK
  localparam int unsigned W_CNT16       = 16;            // DROPPED, CRC_ERR, FRAMING_ERR, CMD_ERR, OVERRUN, RESYNC

  localparam logic [W_ID-1:0]          RST_ID          = 32'h4D43_0100;  // "MC" v1.0
  localparam logic [W_CTRL-1:0]        RST_CTRL        = 5'h1F;
  localparam logic [W_CMD-1:0]         RST_CMD         = 5'h00;
  localparam logic [W_FAULT_EN-1:0]    RST_FAULT_EN    = 6'h3F;
  localparam logic [W_TEL_INT_MS-1:0]  RST_TEL_INT_MS  = 16'd1000;       // DEFAULT
  localparam logic [W_DEMO_K-1:0]      RST_DEMO_K      = 16'd1;
  localparam logic [W_GAIN-1:0]        RST_GAIN_V      = 24'd62_700;     // 180k/10k divider (19:1), SPEC 4.2
  localparam logic [W_GAIN-1:0]        RST_GAIN_IA     = 24'd105_600;    // SCT-013-030 x3 turns + 22k/10k: 31.25 mV/A
  localparam logic [W_GAIN-1:0]        RST_GAIN_IB     = 24'd105_600;    // same as IA (SPEC 4.2)
  localparam logic [W_OFS-1:0]         RST_OFS_V       = 16'd32_768;
  localparam logic [W_OFS-1:0]         RST_OFS_IA      = 16'd32_768;
  localparam logic [W_OFS-1:0]         RST_OFS_IB      = 16'd32_768;
  localparam logic [W_V_NOM-1:0]       RST_V_NOM       = 20'd14_000;     // ASSUMED
  localparam logic [W_FRAC-1:0]        RST_UV_FRAC     = 16'd24_576;     // 0.75 ASSUMED
  localparam logic [W_FRAC-1:0]        RST_OV_FRAC     = 16'd42_598;     // 1.30 ASSUMED
  localparam logic [W_DLY-1:0]         RST_UV_DLY      = 8'd5;
  localparam logic [W_DLY-1:0]         RST_OV_DLY      = 8'd5;
  localparam logic [W_START_DLY-1:0]   RST_START_DLY   = 16'd50;         // DEFAULT
  localparam logic [W_RECLOSE_DLY-1:0] RST_RECLOSE_DLY = 16'd250;        // DEFAULT
  localparam logic [W_RECLOSE_MAX-1:0] RST_RECLOSE_MAX = 4'd3;           // DEFAULT
  localparam logic [W_I_NOM-1:0]       RST_I_NOM       = 20'd1750;
  localparam logic [W_K-1:0]           RST_IOC_K       = 16'd10_240;     // 2.5
  localparam logic [W_IOC_DLY_US-1:0]  RST_IOC_DLY_US  = 16'd300;
  localparam logic [W_K-1:0]           RST_SOC_K       = 16'd6144;       // 1.5
  localparam logic [W_DLY-1:0]         RST_SOC_DLY     = 8'd1;
  localparam logic [W_FRAC-1:0]        RST_MM_FRAC     = 16'd6554;       // 0.20
  localparam logic [W_MM_FLOOR-1:0]    RST_MM_FLOOR    = 20'd200;        // ASSUMED
  localparam logic [W_DLY-1:0]         RST_MM_DLY      = 8'd3;
  localparam logic [W_LINK_TO_US-1:0]  RST_LINK_TO_US  = 16'd2000;       // DEFAULT

  // CTRL bits
  localparam int unsigned CTRL_AUTO_START   = 0;
  localparam int unsigned CTRL_AUTO_RECLOSE = 1;
  localparam int unsigned CTRL_DC_TRACK_LSB = 2;         // [4:2] = DC_TRACK V/IA/IB

  // CMD bits (write-only, self-clearing pulses)
  localparam int unsigned CMD_REARM      = 0;
  localparam int unsigned CMD_ENERGY_RST = 1;
  localparam int unsigned CMD_CNT_RST    = 2;
  localparam int unsigned CMD_FORCE_TRIP = 3;
  localparam int unsigned CMD_TEL_NOW    = 4;

  // Telemetry STATUS byte (byte 31) bits
  localparam int unsigned STB_RELAY   = 0;
  localparam int unsigned STB_DEMO    = 1;
  localparam int unsigned STB_LINK_OK = 2;
  localparam int unsigned STB_CLIP_LSB = 3;              // [5:3] = clip V/IA/IB
  localparam int unsigned STB_E_SAT   = 6;
  localparam int unsigned STB_EVENT   = 7;

  // Telemetry byte 30 / STATUS[15:8]: [2:0] first fault, [3] OVR (dsp_seq overrun), [7:4] rc
  localparam int unsigned B30_OVR     = 3;

  // ---------------------------------------------------------------------------
  // Derived thresholds (SPEC 4.7). Formats and the values that follow from the
  // reset registers, used as reset values of the threshold registers in dsp_seq.
  // ---------------------------------------------------------------------------
  localparam int unsigned Q12        = 12;               // UQ4.12 factors
  localparam int unsigned Q15        = 15;               // UQ1.15 fractions
  localparam int unsigned HYS_SHIFT  = 5;                // HYS = V_NOM / 32
  localparam int unsigned SQRT2_W    = 16;
  localparam int unsigned SQRT2_Q15  = 46_341;           // round(sqrt(2) * 2^15)

  localparam int unsigned IOC_THR_W  = W_I_NOM + W_K - Q12 + SQRT2_W - Q15;   // 25, peak mA
  localparam int unsigned SOC_THR_W  = W_I_NOM + W_K - Q12;                   // 24, mA RMS
  localparam int unsigned VTHR_W     = W_V_NOM + W_FRAC - Q15;                // 21, mV RMS
  localparam int unsigned HYS_W      = W_V_NOM - HYS_SHIFT;                   // 15, mV
  localparam int unsigned MM_THR_W   = RMS_W + W_FRAC - Q15;                  // 21, mA

  localparam longint unsigned IOC_THR_RST =
      (((longint'(RST_I_NOM) * RST_IOC_K) >> Q12) * SQRT2_Q15) >> Q15;        // 6187
  localparam longint unsigned SOC_THR_RST = (longint'(RST_I_NOM) * RST_SOC_K) >> Q12;   // 2625
  localparam longint unsigned UV_THR_RST  = (longint'(RST_V_NOM) * RST_UV_FRAC) >> Q15; // 10500
  localparam longint unsigned OV_THR_RST  = (longint'(RST_V_NOM) * RST_OV_FRAC) >> Q15; // 18199
  localparam longint unsigned HYS_RST     = longint'(RST_V_NOM) >> HYS_SHIFT;           // 437

  // dE formats (SPEC 4.6), bounds from the operand formats: (blk_p * K_E) >>> 32
  // is S(blk_p_w + K_E_W - 32), drop compensation adds 1 bit, DEMO_K adds 16.
  // S38 / S39 / S55 at CYC_LOG2 = 7 (the model's values need S36 / S37 / S53).
  function automatic int unsigned de0_w(input int unsigned cyc_log2);
    de0_w = blk_p_w(cyc_log2) + K_E_W - 32;
  endfunction

  function automatic int unsigned de_w(input int unsigned cyc_log2);
    de_w = de0_w(cyc_log2) + 1 + W_DEMO_K;
  endfunction

  // ---------------------------------------------------------------------------
  // ESP32 link (SPEC 5.2)
  // ---------------------------------------------------------------------------
  localparam logic [7:0] CMD_SYNC  = 8'hC3;
  localparam logic [7:0] OP_WRITE  = 8'h57;
  localparam logic [7:0] OP_READ   = 8'h52;
  localparam logic [7:0] PKT_SYNC  = 8'h5A;
  localparam logic [7:0] PKT_TEL   = 8'h11;              // telemetry v1
  localparam logic [7:0] PKT_REPLY = 8'h12;
  localparam int unsigned CMD_LEN    = 8;
  localparam int unsigned REPLY_LEN  = 9;
  localparam int unsigned TEL_LEN    = 44;
  localparam int unsigned CMD_GAP_MS = 10;               // byte gap that aborts a command

  typedef enum logic [7:0] {
    RS_OK        = 8'd0,
    RS_BAD_ADDR  = 8'd1,
    RS_READ_ONLY = 8'd2
  } reply_status_t;

  // ---------------------------------------------------------------------------
  // Pole role (SPEC 4.10, 5.2, 5.3; v0.6). Registers 0x60-0x6E live in prot_regs.
  // ---------------------------------------------------------------------------
  localparam logic [ADDR_W-1:0] A_ROLE           = 8'h60;
  localparam logic [ADDR_W-1:0] A_NODE_ID        = 8'h61;
  localparam logic [ADDR_W-1:0] A_PCTRL          = 8'h62;
  localparam logic [ADDR_W-1:0] A_T_WAIT_MS      = 8'h63;
  localparam logic [ADDR_W-1:0] A_T_BACKUP_MS    = 8'h64;
  localparam logic [ADDR_W-1:0] A_BLK_HOLD_MS    = 8'h65;
  localparam logic [ADDR_W-1:0] A_BLK_REFRESH_MS = 8'h66;
  localparam logic [ADDR_W-1:0] A_IOC_ABS_K      = 8'h67;
  localparam logic [ADDR_W-1:0] A_PCW_MS         = 8'h68;
  localparam logic [ADDR_W-1:0] A_OC_DROP_MS     = 8'h69;
  localparam logic [ADDR_W-1:0] A_PSTATUS        = 8'h6C;
  localparam logic [ADDR_W-1:0] A_BLK_CNT        = 8'h6D;
  localparam logic [ADDR_W-1:0] A_BLK_ERR        = 8'h6E;

  localparam int unsigned W_ROLE    = 1;
  localparam int unsigned W_NODE_ID = 8;
  localparam int unsigned W_PCTRL   = 2;
  localparam int unsigned W_MS      = 16;                // T_WAIT_MS ... OC_DROP_MS

  localparam logic [W_ROLE-1:0]    RST_ROLE           = 1'b0;      // CONSUMER
  localparam logic [W_NODE_ID-1:0] RST_NODE_ID        = 8'd0;
  localparam logic [W_PCTRL-1:0]   RST_PCTRL          = 2'b01;     // BLK_EN 1 ASSUMED, OC_RECLOSE_EN 0
  localparam logic [W_MS-1:0]      RST_T_WAIT_MS      = 16'd100;   // ASSUMED
  localparam logic [W_MS-1:0]      RST_T_BACKUP_MS    = 16'd1000;  // ASSUMED
  localparam logic [W_MS-1:0]      RST_BLK_HOLD_MS    = 16'd500;   // ASSUMED
  localparam logic [W_MS-1:0]      RST_BLK_REFRESH_MS = 16'd50;    // ASSUMED
  localparam logic [W_K-1:0]       RST_IOC_ABS_K      = 16'd8192;  // 2.0 ASSUMED
  localparam logic [W_MS-1:0]      RST_PCW_MS         = 16'd500;   // ASSUMED
  localparam logic [W_MS-1:0]      RST_OC_DROP_MS     = 16'd20;    // ASSUMED, one mains cycle

  localparam logic ROLE_CONSUMER = 1'b0;
  localparam logic ROLE_POLE     = 1'b1;
  localparam int unsigned PCTRL_BLK_EN        = 0;
  localparam int unsigned PCTRL_OC_RECLOSE_EN = 1;

  // gross-fault guard: IOC_ABS_THR = (IOC_THR * IOC_ABS_K) >> 12, U29 peak mA
  localparam int unsigned     ABS_THR_W   = IOC_THR_W + W_K - Q12;
  localparam longint unsigned ABS_THR_RST = (IOC_THR_RST * RST_IOC_ABS_K) >> Q12;   // 12374
  localparam int unsigned     US_PER_MS   = 1000;

  // Trip path of a trip (PSTATUS[18:16], REC[2:0])
  typedef enum logic [2:0] {
    TP_NONE    = 3'd0,
    TP_INSTANT = 3'd1,
    TP_WAIT    = 3'd2,
    TP_BACKUP  = 3'd3,
    TP_ABS     = 3'd4
  } trip_path_t;

  // pole_prot status bits (PSTATUS[13:9]) and REC byte bits
  localparam int unsigned PST_EP  = 0;                   // episode running
  localparam int unsigned PST_BV  = 1;                   // downstream block valid
  localparam int unsigned PST_BK  = 2;                   // backup mode
  localparam int unsigned PST_UVH = 3;                   // UV held off
  localparam int unsigned PST_PCW = 4;                   // post-close window
  localparam int unsigned N_PST   = 5;
  localparam int unsigned REC_BSENT = 3;                 // REC [2:0] path, [3] BLK issued, [4] block seen
  localparam int unsigned REC_BRCVD = 4;

  // BLK packet FLAGS bits
  localparam int unsigned BF_IOC     = 0;
  localparam int unsigned BF_SOC     = 1;
  localparam int unsigned BF_ABS     = 2;
  localparam int unsigned BF_REFRESH = 3;

  localparam logic [7:0] OP_BLOCK = 8'h42;              // 'B', block-in frame (no reply)
  localparam logic [7:0] PKT_BLK  = 8'h13;
  localparam logic [7:0] PKT_REC  = 8'h14;
  localparam int unsigned SPKT_LEN = 6;                  // BLK and REC packets

  // ---------------------------------------------------------------------------
  // CRC-8: poly 0x07, init 0x00, MSB first, no reflection, no final XOR
  // (Teensy frames, ESP32 commands, replies and telemetry).
  // ---------------------------------------------------------------------------
  localparam logic [7:0] CRC8_POLY = 8'h07;
  localparam logic [7:0] CRC8_INIT = 8'h00;

  // New CRC after one more byte. Loop unrolls to 8 XOR stages.
  function automatic logic [7:0] crc8(input logic [7:0] crc, input logic [7:0] data);
    logic [7:0] c;
    c = crc ^ data;
    for (int i = 0; i < 8; i++) begin
      c = {c[6:0], 1'b0} ^ (c[7] ? CRC8_POLY : 8'h00);
    end
    crc8 = c;
  endfunction

  /* verilator lint_on UNUSEDPARAM */

endpackage
