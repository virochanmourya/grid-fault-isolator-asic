// -----------------------------------------------------------------------------
// sx127x_ctl
// Controller for one SX1276/77/78 radio (Ra-02) over SPI. No CPU: a register
// access engine (one register write, one register read, or a FIFO burst) under a
// main sequencer.
//
// After reset it pulses NRESET, waits, reads RegVersion (0x12 expected), then
// loads the profile given by prof_req and parks the radio in receive. Profiles
// (lora_pkt_defs.vh, section 1 and 1b):
//   PROF_SF7  LoRa SF7/125 kHz explicit, CRC on, preamble 8   on demo channel chan
//   PROF_FSK  FSK 50 kb/s, Fdev 25 kHz, variable length, CRC  on channel chan + 4
//   PROF_SF6  LoRa SF6/125 kHz implicit, PL 3 (fallback)       on channel chan + 4
// A switch between LoRa and FSK goes through Sleep, because LongRangeMode can only
// be written in Sleep: Sleep(old) -> Sleep(new) -> profile table -> Standby, wait
// T_OSC_US (crystal start-up, TS_OSC = 250 us typ) -> receive. SF7 <-> SF6 stays in
// the LoRa modem and goes through Standby without the wait.
//
// Transmit: tx_go with tx_len (1..63). The engine reads the frame through tx_idx /
// tx_byte (tx_byte must be frame[tx_idx], combinational). In FSK the length byte is
// sent first (variable-length packet). DIO0 = TxDone (LoRa) / PacketSent (FSK);
// then the radio goes back to receive in the same profile and tx_done pulses.
// Receive: on DIO0 = RxDone (LoRa) / PayloadReady (FSK) the frame is read out and
// streamed on rx_bvalid / rx_bidx / rx_bdata, then rx_done pulses with rx_len and
// rx_rssi (raw RegPktRssiValue in LoRa, RegRssiValue in FSK). LoRa frames with a
// CRC error, without a payload CRC (explicit mode) or with a bad length are dropped
// and counted in cnt_rx_err; FSK frames with a bad CRC never reach the FIFO.
// Canary: every T_CANARY_US in idle it reads RegOpMode, RegPaConfig, one profile register
// (FSK RegBitrateMsb / LoRa RegModemConfig2) and, in FSK, RegRssiValue.
//   - register loss (RegPaConfig or the profile register not as written; a brown-out brings
//     back the reset values): NRESET re-init into the current profile at once (evt_canary,
//     cnt_canary), also while hold_reinit is set;
//   - receiver not alive: RegOpMode not RX (LoRa 0x8D; FSK 0x0D, or 0x0C = FSRx, which the
//     radio reads while it waits for a preamble under RxTrigger 110: HW-MEASURED, not in the
//     datasheet), or in FSK the RSSI dead (reads >= -20 dBm or 0xFF, or the same value
//     RSSI_SAME_N checks in a row with no radio activity in between: a frame received, also
//     with a LoRa CRC/header error or a bad FSK length, a TX finished, or an RX command other
//     than the canary's own re-send; under periodic traffic the checks lock to the traffic
//     and the reads are not independent, HW-MEASURED, docs/HW_FINDINGS.md 5): the RX command
//     is sent again (cnt_rearm); after a re-send for identical RSSI the next check must read a
//     different value or see activity, otherwise it fails again; if the next
//     check still fails, NRESET re-init, deferred while hold_reinit is set (protection
//     window, ACK expected, TDMA turn), the RX command being re-sent meanwhile.
// FSK transmit: after the Standby command the controller reads RegOpMode and RegIrqFlags1 and
// re-writes Standby every T_MPOLL_US (cnt_txsb) until Standby with ModeReady is read, at most
// T_STBY_TO_US, before the FIFO is loaded (a TX started < 250 us after rx_done failed without
// this: HW-MEASURED).
// Requests (prof_go, tx_go, dbg_go) are latched and served in idle: profile change, transmit,
// debug register read, canary. dbg_go reads register dbg_addr (0x00, the FIFO, is never read:
// dbg_data = 0). On each TX, tx_irq / tx_opm capture RegIrqFlags (LoRa) or RegIrqFlags2 (FSK) and
// RegOpMode when DIO0 rises (before the flags are cleared), and tx_us the time from the TX command
// to DIO0 in us (radio start-up + time on air), all valid with tx_done.
// ready rises T_RXRDY_US after the RX command, when the radio can actually receive.
// Measurement mode (meas_on = 1, bring-up debug): after every FSK RX command the sequencer polls
// RegOpMode, RegIrqFlags1 (0x3E) and RegImageCal (0x3B) every T_MPOLL_US until RxReady and
// ModeReady are set with RegOpMode = RX, or T_MEAS_TO_US passes, then reads RegPaConfig and
// RegBitrateMsb (reset defaults 0x4F / 0x1A = registers lost without NRESET) and pulses meas_valid
// with meas_rec. The canary does not reset the radio in this mode: a mismatch pulses cn_log with
// cn_val = {RegOpMode, RegPaConfig} instead. meas_rec (6 x 24 bits, field 0 in the LSBs):
//   f0 {BitrateMsb, 6'b0, case, flags}  case 0 LoRa->FSK via Sleep, 1 after PacketSent,
//      2 via Standby (no Sleep), 3 via Sleep without LongRangeMode change (reset, re-init, flush);
//      flags {RxReady seen, ModeReady seen, PllLock seen, regs not as written, regs at reset
//      defaults, ImageCalRunning seen, timeout, RX reached}
//   f1..f3 first poll with PllLock / ModeReady / RxReady, us after the RX command (3FFFF = never)
//   f4 last poll with ImageCalRunning (us, 3FFFF = never)   f5 {last RegOpMode, last IrqFlags1, PaConfig}
// meas_rxcfg (used only with meas_on = 1, debug A/B test) replaces RegRxConfig in the FSK profile
// table at the next profile load: 0 = PK_RX_CONFIG (RxTrigger 110 PreambleDetect), 1 = RxTrigger 000
// (none), 2 = RxTrigger 001 (Rssi interrupt); AgcAutoOn = 1, AFC off and Restart bits 0 in all three.
// meas_txsb (only with meas_on = 1, turnaround test): in FSK, after PacketSent write Standby before the
// RX command (TX -> Standby -> RX) instead of TX -> RX directly.
// Timestamps have the resolution of the poll period (T_MPOLL_US). With meas_on = 0 the
// controller behaves exactly as without the mode.
//
// Parameters : CLK_HZ, SPI_DIV (SCK = CLK_HZ / (2 SPI_DIV)), timing in us (see list),
//              PA_CFG RegPaConfig value (0x80 = PA_BOOST, +2 dBm)
// Ports      : sx_*      radio pins (NRESET, NSS, SCK, MOSI, MISO, DIO0)
//              prof_req/prof_go/prof_cur 2/1/2, chan 2   profile and demo channel
//              tx_go/tx_len/tx_idx/tx_byte/tx_done/tx_err   transmit
//              rx_bvalid/rx_bidx/rx_bdata/rx_done/rx_len/rx_rssi   receive
//              dbg_go/dbg_addr/dbg_done/dbg_data 1/7/1/8   debug register read
//              tx_irq/tx_opm/tx_us 8/8/18   TX diagnostics, valid with tx_done
//              ready (idle, nothing pending), init_ok (version 0x12 read), version,
//              evt_canary, cnt_canary, cnt_rx_err, cnt_tx_err (saturating)
// Latency    : one register access 2 bytes = about 3.5 us at SCK 5 MHz
// -----------------------------------------------------------------------------
module sx127x_ctl #(
  parameter int unsigned CLK_HZ        = 100_000_000,
  parameter int unsigned SPI_DIV       = 10,
  parameter int unsigned T_RST_LOW_US  = 200,      // NRESET low (datasheet: > 100 us)
  parameter int unsigned T_RST_WAIT_US = 6000,     // after NRESET release (datasheet: 5 ms)
  parameter int unsigned T_OSC_US      = 500,      // Sleep -> Standby settle (TS_OSC 250 us typ)
  parameter int unsigned T_CANARY_US   = 10000,    // idle read-back period
  parameter int unsigned T_TX_TO_US    = 250000,   // TX watchdog
  parameter int unsigned T_RETRY_US    = 100000,   // retry period while RegVersion is wrong
  parameter int unsigned T_RXRDY_US    = 250,      // RX command -> receiver ready (TS_FS 60 + TS_RE 97 us)
  parameter int unsigned T_MPOLL_US    = 20,       // measurement mode: poll period
  parameter int unsigned T_MEAS_TO_US  = 200000,   // measurement mode: give up after this
  parameter int unsigned T_STBY_TO_US  = 2000,     // FSK TX: Standby + ModeReady wait limit
  parameter int unsigned RSSI_SAME_N   = 32,       // FSK canary: identical RSSI reads = dead
  parameter logic [7:0]  PA_CFG        = 8'h80
) (
  input  logic       clk,
  input  logic       rst_n,
  output logic       sx_nreset,
  output logic       sx_nss,
  output logic       sx_sck,
  output logic       sx_mosi,
  input  logic       sx_miso,
  input  logic       sx_dio0,
  input  logic [1:0] prof_req,
  input  logic       prof_go,
  input  logic [1:0] chan,
  output logic [1:0] prof_cur,
  input  logic       tx_go,
  input  logic [5:0] tx_len,
  output logic [5:0] tx_idx,
  input  logic [7:0] tx_byte,
  output logic       tx_done,
  output logic       tx_err,
  output logic [7:0] tx_irq,
  output logic [7:0] tx_opm,
  output logic [17:0] tx_us,
  input  logic       dbg_go,
  input  logic [6:0] dbg_addr,
  output logic       dbg_done,
  output logic [7:0] dbg_data,
  output logic       rx_bvalid,
  output logic [5:0] rx_bidx,
  output logic [7:0] rx_bdata,
  output logic       rx_done,
  output logic [5:0] rx_len,
  output logic [7:0] rx_rssi,
  output logic       ready,
  output logic       init_ok,
  output logic [7:0] version,
  output logic       evt_canary,
  output logic [7:0] cnt_canary,
  output logic [7:0] cnt_rx_err,
  output logic [7:0] cnt_tx_err,
  input  logic       hold_reinit,
  output logic [7:0] cnt_rearm,
  output logic [7:0] cnt_txsb,
  input  logic       meas_on,
  input  logic [1:0] meas_rxcfg,
  input  logic       meas_txsb,
  output logic       meas_valid,
  output logic [143:0] meas_rec,
  output logic       cn_log,
  output logic [15:0] cn_val,
  output logic       cn_fail,      // every failed canary check (both modes), diagnostic
  output logic [47:0] cn_frec      // {check interval us, 2'b0, same count, RssiValue, OpMode,
                                   //  3'b0, re-init, rule loss, rule OpMode, rule RSSI range,
                                   //  rule RSSI identical}
);

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam int unsigned US_DIV   = CLK_HZ / 1_000_000;
  localparam int unsigned UW       = (US_DIV < 2) ? 1 : $clog2(US_DIV);
  localparam int unsigned TW       = 18;                              // us timer, to 262 ms
  localparam int unsigned CNW      = $clog2(T_CANARY_US + 1);
  localparam int unsigned HOLD_CLK = CLK_HZ / 500_000;                // 2 us DIO0 hold-off
  localparam int unsigned HW       = $clog2(HOLD_CLK + 1);
  localparam int unsigned RW       = $clog2(T_RXRDY_US + 1);
  localparam logic [7:0]  REG_IMAGE_CAL = 8'h3B;
  localparam logic [TW-1:0] T_NEVER = '1;
  localparam logic [7:0]  VER_OK   = 8'h12;

  // ---------------------------------------------------------------------------
  // helpers
  // ---------------------------------------------------------------------------
  function automatic logic [7:0] opm(input logic lrm, input logic [2:0] m);
    opm = {lrm, 4'b0001, m};                 // bit3 LowFrequencyModeOn (SX1278, 433 MHz)
  endfunction

  function automatic logic lrm_of(input logic [1:0] p);
    lrm_of = (p != PROF_FSK);
  endfunction

  function automatic logic [23:0] frf_of(input logic [2:0] n);
    case (n)
      3'd0:    frf_of = FRF433_CH0;
      3'd1:    frf_of = FRF433_CH1;
      3'd2:    frf_of = FRF433_CH2;
      3'd3:    frf_of = FRF433_CH3;
      3'd4:    frf_of = FRF433_CH4;
      3'd5:    frf_of = FRF433_CH5;
      3'd6:    frf_of = FRF433_CH6;
      default: frf_of = FRF433_CH7;
    endcase
  endfunction

  function automatic logic [7:0] sat8(input logic [7:0] v);
    sat8 = (v == 8'hFF) ? v : v + 8'd1;
  endfunction

  // profile table: {valid, addr[6:0], data[7:0]}; valid = 0 ends the table
  function automatic logic [15:0] tbl(input logic [1:0] p, input logic [4:0] i, input logic [23:0] f,
                                       input logic [7:0] rxcfg);
    logic sf6;
    sf6 = (p == PROF_SF6);
    tbl = 16'h0000;
    if (p == PROF_FSK) begin
      case (i)
        5'd0:  tbl = {1'b1, REG_FRF_MSB[6:0],        f[23:16]};
        5'd1:  tbl = {1'b1, REG_FRF_MID[6:0],        f[15:8]};
        5'd2:  tbl = {1'b1, REG_FRF_LSB[6:0],        f[7:0]};
        5'd3:  tbl = {1'b1, REG_PA_CONFIG[6:0],      PA_CFG};
        5'd4:  tbl = {1'b1, REG_PA_RAMP[6:0],        PK_PA_RAMP};
        5'd5:  tbl = {1'b1, REG_OCP[6:0],            PN_OCP};
        5'd6:  tbl = {1'b1, REG_LNA[6:0],            PN_LNA};
        5'd7:  tbl = {1'b1, REG_F_BITRATE_MSB[6:0],  PK_BITRATE_MSB};
        5'd8:  tbl = {1'b1, REG_F_BITRATE_LSB[6:0],  PK_BITRATE_LSB};
        5'd9:  tbl = {1'b1, REG_F_FDEV_MSB[6:0],     PK_FDEV_MSB};
        5'd10: tbl = {1'b1, REG_F_FDEV_LSB[6:0],     PK_FDEV_LSB};
        5'd11: tbl = {1'b1, REG_F_RX_CONFIG[6:0],    rxcfg};
        5'd12: tbl = {1'b1, REG_F_RX_BW[6:0],        PK_RX_BW};
        5'd13: tbl = {1'b1, REG_F_AFC_BW[6:0],       PK_RX_BW};
        5'd14: tbl = {1'b1, REG_F_PREAMBLE_DET[6:0], PK_PREAMBLE_DET};
        5'd15: tbl = {1'b1, REG_F_PREAMBLE_MSB[6:0], PK_PREAMBLE[15:8]};
        5'd16: tbl = {1'b1, REG_F_PREAMBLE_LSB[6:0], PK_PREAMBLE[7:0]};
        5'd17: tbl = {1'b1, REG_F_SYNC_CONFIG[6:0],  PK_SYNC_CONFIG};
        5'd18: tbl = {1'b1, REG_F_SYNC_VALUE1[6:0],  PK_SYNC1};
        5'd19: tbl = {1'b1, REG_F_SYNC_VALUE2[6:0],  PK_SYNC2};
        5'd20: tbl = {1'b1, REG_F_SYNC_VALUE3[6:0],  PK_SYNC3};
        5'd21: tbl = {1'b1, REG_F_PKT_CONFIG1[6:0],  PK_PKT_CONFIG1};
        5'd22: tbl = {1'b1, REG_F_PKT_CONFIG2[6:0],  PK_PKT_CONFIG2};
        5'd23: tbl = {1'b1, REG_F_PAYLOAD_LEN[6:0],  PK_PAYLOAD_MAX};
        5'd24: tbl = {1'b1, REG_F_FIFO_THRESH[6:0],  PK_FIFO_THRESH};
        5'd25: tbl = {1'b1, REG_F_SEQ_CONFIG1[6:0],  8'h00};
        default: tbl = 16'h0000;
      endcase
    end else begin
      case (i)
        5'd0:  tbl = {1'b1, REG_FRF_MSB[6:0],       f[23:16]};
        5'd1:  tbl = {1'b1, REG_FRF_MID[6:0],       f[15:8]};
        5'd2:  tbl = {1'b1, REG_FRF_LSB[6:0],       f[7:0]};
        5'd3:  tbl = {1'b1, REG_PA_CONFIG[6:0],     PA_CFG};
        5'd4:  tbl = {1'b1, REG_PA_RAMP[6:0],       PN_PA_RAMP};
        5'd5:  tbl = {1'b1, REG_OCP[6:0],           PN_OCP};
        5'd6:  tbl = {1'b1, REG_LNA[6:0],           PN_LNA};
        5'd7:  tbl = {1'b1, REG_FIFO_TX_BASE[6:0],  8'h00};
        5'd8:  tbl = {1'b1, REG_FIFO_RX_BASE[6:0],  8'h00};
        5'd9:  tbl = {1'b1, REG_IRQ_MASK[6:0],      8'h00};
        5'd10: tbl = {1'b1, REG_MODEM_CFG1[6:0],    sf6 ? PF_MODEM_CFG1 : PN_MODEM_CFG1};
        5'd11: tbl = {1'b1, REG_MODEM_CFG2[6:0],    sf6 ? PF_MODEM_CFG2 : PN_MODEM_CFG2};
        5'd12: tbl = {1'b1, REG_MODEM_CFG3[6:0],    sf6 ? PF_MODEM_CFG3 : PN_MODEM_CFG3};
        5'd13: tbl = {1'b1, REG_PREAMBLE_MSB[6:0],  sf6 ? PF_PREAMBLE[15:8] : PN_PREAMBLE[15:8]};
        5'd14: tbl = {1'b1, REG_PREAMBLE_LSB[6:0],  sf6 ? PF_PREAMBLE[7:0]  : PN_PREAMBLE[7:0]};
        5'd15: tbl = {1'b1, REG_PAYLOAD_LEN[6:0],   sf6 ? PF_PL : 8'd1};
        5'd16: tbl = {1'b1, REG_DETECT_OPT[6:0],    {5'b11000, sf6 ? PF_DETECT_OPT : PN_DETECT_OPT}};
        5'd17: tbl = {1'b1, REG_DETECT_THR[6:0],    sf6 ? PF_DETECT_THR : PN_DETECT_THR};
        5'd18: tbl = {1'b1, REG_SYNC_WORD[6:0],     SYNC_WORD};
        default: tbl = 16'h0000;
      endcase
    end
  endfunction

  // ---------------------------------------------------------------------------
  // microsecond tick, DIO0 synchroniser
  // ---------------------------------------------------------------------------
  logic [UW-1:0] us_cnt;
  logic          tick_us;
  logic [1:0]    dio_s;
  logic          dio0;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      us_cnt  <= '0;
      tick_us <= 1'b0;
      dio_s   <= 2'b00;
    end else begin
      dio_s <= {dio_s[0], sx_dio0};
      if (us_cnt == UW'(US_DIV - 1)) begin
        us_cnt  <= '0;
        tick_us <= 1'b1;
      end else begin
        us_cnt  <= us_cnt + UW'(1);
        tick_us <= 1'b0;
      end
    end
  end
  assign dio0 = dio_s[1];

  // ---------------------------------------------------------------------------
  // SPI master and register access engine
  // ---------------------------------------------------------------------------
  typedef enum logic [1:0] {K_WR, K_RD, K_FW, K_FR} kind_t;
  typedef enum logic [1:0] {A_IDLE, A_LAUNCH, A_WAIT} ast_t;

  logic       spi_start, spi_last, spi_busy, spi_done;
  logic [7:0] spi_din, spi_dout;

  logic       acc_go;          // pulse from the sequencer, fields below valid with it
  kind_t      acc_kind;
  logic [6:0] acc_addr;
  logic [7:0] acc_wd;
  logic [5:0] acc_n;           // FIFO bytes (FW, FR without prefix)
  logic       acc_pfx;         // FSK: length byte before the payload
  logic       acc_done;
  logic [7:0] acc_rd;
  logic       acc_lerr;        // FR with prefix: length 0 or above PK_PAYLOAD_MAX
  logic [5:0] acc_flen;

  ast_t       a_st;
  logic       a_cmd, a_pfx, a_dummy;
  logic [5:0] a_k, a_n;

  sx_spi #(.DIV(SPI_DIV)) u_spi (
    .clk(clk), .rst_n(rst_n), .start(spi_start), .din(spi_din), .last(spi_last),
    .busy(spi_busy), .done(spi_done), .dout(spi_dout),
    .nss(sx_nss), .sck(sx_sck), .mosi(sx_mosi), .miso(sx_miso)
  );

  always_comb begin
    spi_start = 1'b0;
    spi_din   = 8'h00;
    spi_last  = 1'b0;
    if (a_st == A_IDLE && acc_go) begin
      spi_start = 1'b1;
      spi_din   = {(acc_kind == K_WR) || (acc_kind == K_FW), acc_addr};
    end else if (a_st == A_LAUNCH) begin
      spi_start = 1'b1;
      case (acc_kind)
        K_WR: begin spi_din = acc_wd; spi_last = 1'b1; end
        K_RD: spi_last = 1'b1;
        K_FW: begin
          if (a_pfx) spi_din = {2'b00, a_n};
          else begin
            spi_din  = tx_byte;
            spi_last = (a_k == a_n - 6'd1);
          end
        end
        default: spi_last = !a_pfx && (a_dummy || (a_k == a_n - 6'd1));   // K_FR
      endcase
    end
  end

  assign tx_idx = a_k;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      a_st      <= A_IDLE;
      a_cmd     <= 1'b0;
      a_pfx     <= 1'b0;
      a_dummy   <= 1'b0;
      a_k       <= '0;
      a_n       <= '0;
      acc_done  <= 1'b0;
      acc_rd    <= '0;
      acc_lerr  <= 1'b0;
      acc_flen  <= '0;
      rx_bvalid <= 1'b0;
      rx_bidx   <= '0;
      rx_bdata  <= '0;
    end else begin
      acc_done  <= 1'b0;
      rx_bvalid <= 1'b0;
      case (a_st)
        A_IDLE: begin
          if (acc_go) begin
            a_cmd    <= 1'b1;
            a_pfx    <= acc_pfx;
            a_dummy  <= 1'b0;
            a_k      <= '0;
            a_n      <= acc_n;
            acc_lerr <= 1'b0;
            a_st     <= A_WAIT;
          end
        end
        A_LAUNCH: a_st <= A_WAIT;
        A_WAIT: begin
          if (spi_done) begin
            if (a_cmd) begin
              a_cmd <= 1'b0;
              a_st  <= A_LAUNCH;
            end else begin
              case (acc_kind)
                K_WR: begin
                  acc_done <= 1'b1;
                  a_st     <= A_IDLE;
                end
                K_RD: begin
                  acc_rd   <= spi_dout;
                  acc_done <= 1'b1;
                  a_st     <= A_IDLE;
                end
                K_FW: begin
                  if (a_pfx) begin
                    a_pfx <= 1'b0;
                    a_st  <= A_LAUNCH;
                  end else if (a_k == a_n - 6'd1) begin
                    acc_done <= 1'b1;
                    a_st     <= A_IDLE;
                  end else begin
                    a_k  <= a_k + 6'd1;
                    a_st <= A_LAUNCH;
                  end
                end
                default: begin                                       // K_FR
                  if (a_pfx) begin
                    a_pfx <= 1'b0;
                    if (spi_dout == 8'd0 || spi_dout > PK_PAYLOAD_MAX) begin
                      acc_lerr <= 1'b1;
                      a_dummy  <= 1'b1;
                      acc_flen <= '0;
                    end else begin
                      a_n      <= spi_dout[5:0];
                      acc_flen <= spi_dout[5:0];
                    end
                    a_st <= A_LAUNCH;
                  end else if (a_dummy) begin
                    acc_done <= 1'b1;
                    a_st     <= A_IDLE;
                  end else begin
                    rx_bvalid <= 1'b1;
                    rx_bidx   <= a_k;
                    rx_bdata  <= spi_dout;
                    if (a_k == a_n - 6'd1) begin
                      acc_done <= 1'b1;
                      a_st     <= A_IDLE;
                    end else begin
                      a_k  <= a_k + 6'd1;
                      a_st <= A_LAUNCH;
                    end
                  end
                end
              endcase
            end
          end
        end
        default: a_st <= A_IDLE;
      endcase
    end
  end

  // ---------------------------------------------------------------------------
  // main sequencer
  // ---------------------------------------------------------------------------
  typedef enum logic [5:0] {
    M_RST_LOW, M_RST_WAIT, M_VER_CHK, M_FAIL_WAIT,
    M_SW_A, M_SW_B, M_TBL, M_SW_C, M_OSC,
    M_RXA, M_RXB, M_RXC, M_RXD, M_RXE,
    M_IDLE,
    M_RX0, M_RX1, M_RX2, M_RX3, M_RX4, M_RX5, M_RX6, M_RX7, M_RXCLR,
    M_RXF0, M_RXF1,
    M_TX0, M_TX1, M_TX2, M_TX3, M_TX4, M_TX5, M_TX6, M_TXQ0, M_TXQ1, M_TXQ2, M_TX7, M_TX8, M_TX9,
    M_DBG0, M_DBG1,
    M_CN0, M_CN1, M_CN2, M_CN3, M_CN4, M_TXS0, M_TXS1, M_TXS2, M_TXSW,
    M_MSI, M_MS0, M_MS1, M_MS2, M_MS3, M_MSD, M_MSE, M_MSF,
    M_ACCW
  } mst_t;

  mst_t           st, ret;
  logic [TW-1:0]  tmr;
  logic [CNW-1:0] can;
  logic [HW-1:0]  hold;
  logic [RW-1:0]  rxs;             // receiver settling, us
  logic [1:0]     prof_tgt, sw_tgt;
  logic           boot_q, lrm_q, slp, sw_pend, sw_force, tx_pend;
  logic [4:0]     tidx;
  logic [5:0]     tx_len_q;
  logic [7:0]     nb_q, cur_q, rssi_q;
  logic           dbg_pend;
  logic [6:0]     dbg_addr_q;
  logic [TW-1:0]  us_free, tx_t0;   // free-running us counter, TX start stamp
  logic [15:0]    tent;            // current table entry
  // measurement mode
  logic [1:0]     ms_case;
  logic [TW-1:0]  ms_t0, ms_el, ms_tpll, ms_tmr, ms_trr, ms_timg;
  logic [7:0]     ms_opm, ms_irq, ms_pa, cn_opm_q;
  logic           ms_img, ms_to;
  // canary and FSK TX Standby wait
  logic [7:0]     cn_pa_q, cn_pr_q, cn_rssi_q;
  logic [5:0]     rssi_same, rssi_same_n;
  logic           cn_strike, cn_loss, cn_mode_ok, cn_rssi_dead, cn_bad, cn_rng_bad, cn_same_hit;
  logic           cn_act;      // radio activity since the last check (clears the identical-RSSI count)
  logic           cn_rsnd;     // the RX command being written is the canary's re-send
  logic           cn_srs;      // last check re-sent RX for identical RSSI
  logic           cn_eq;
  logic [15:0]    cn_int;
  logic [TW-1:0]  txs_t0;
  assign ms_el = us_free - ms_t0;
  // canary evaluation (valid in M_CN4: acc_rd = RegRssiValue in FSK)
  assign cn_eq        = (acc_rd == cn_rssi_q);
  assign rssi_same_n  = (cn_eq && !cn_act && !cn_srs) ? ((rssi_same == '1) ? rssi_same : rssi_same + 6'd1)
                                                      : 6'd0;
  assign cn_loss      = (cn_pa_q != PA_CFG) ||
                        (cn_pr_q != (lrm_q ? ((prof_cur == PROF_SF6) ? PF_MODEM_CFG2 : PN_MODEM_CFG2)
                                           : PK_BITRATE_MSB));
  assign cn_mode_ok   = lrm_q ? (cn_opm_q == opm(1'b1, OPM_MODE_RX))
                              : (cn_opm_q == opm(1'b0, OPM_MODE_RX) || cn_opm_q == opm(1'b0, 3'd4));
  assign cn_rng_bad   = !lrm_q && (acc_rd < 8'd40 || acc_rd == 8'hFF);
  assign cn_same_hit  = !lrm_q && ((rssi_same_n >= 6'(RSSI_SAME_N - 1)) || (cn_srs && cn_eq && !cn_act));
  assign cn_rssi_dead = cn_rng_bad || cn_same_hit;
  assign cn_bad       = cn_loss || !cn_mode_ok || cn_rssi_dead;

  logic [7:0] rxcfg;
  assign rxcfg = !meas_on ? PK_RX_CONFIG : (meas_rxcfg == 2'd1) ? 8'h08 : (meas_rxcfg == 2'd2) ? 8'h09
                          : PK_RX_CONFIG;
  assign tent  = tbl(prof_tgt, tidx, frf_of({prof_tgt != PROF_SF7, chan}), rxcfg);
  assign ready = (st == M_IDLE) && init_ok && !sw_pend && !tx_pend && !dbg_pend && (rxs == '0);

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      st         <= M_RST_LOW;
      ret        <= M_IDLE;
      tmr        <= TW'(T_RST_LOW_US);
      can        <= '0;
      hold       <= '0;
      rxs        <= '0;
      acc_go     <= 1'b0;
      acc_kind   <= K_WR;
      acc_addr   <= '0;
      acc_wd     <= '0;
      acc_n      <= 6'd1;
      acc_pfx    <= 1'b0;
      sx_nreset  <= 1'b0;
      prof_cur   <= PROF_SF7;
      prof_tgt   <= PROF_SF7;
      sw_tgt     <= PROF_SF7;
      boot_q     <= 1'b1;
      lrm_q      <= 1'b0;
      slp        <= 1'b1;
      sw_pend    <= 1'b0;
      sw_force   <= 1'b0;
      tx_pend    <= 1'b0;
      tidx       <= '0;
      tx_len_q   <= '0;
      nb_q       <= '0;
      cur_q      <= '0;
      rssi_q     <= '0;
      version    <= '0;
      init_ok    <= 1'b0;
      tx_done    <= 1'b0;
      tx_err     <= 1'b0;
      rx_done    <= 1'b0;
      rx_len     <= '0;
      rx_rssi    <= '0;
      evt_canary <= 1'b0;
      cnt_canary <= '0;
      cnt_rx_err <= '0;
      cnt_tx_err <= '0;
      tx_irq     <= '0;
      tx_opm     <= '0;
      tx_us      <= '0;
      dbg_pend   <= 1'b0;
      dbg_addr_q <= '0;
      dbg_done   <= 1'b0;
      dbg_data   <= '0;
      us_free    <= '0;
      tx_t0      <= '0;
      ms_case    <= '0;
      ms_t0      <= '0;
      ms_tpll    <= T_NEVER;
      ms_tmr     <= T_NEVER;
      ms_trr     <= T_NEVER;
      ms_timg    <= T_NEVER;
      ms_opm     <= '0;
      ms_irq     <= '0;
      ms_pa      <= '0;
      ms_img     <= 1'b0;
      ms_to      <= 1'b0;
      cn_opm_q   <= '0;
      meas_valid <= 1'b0;
      meas_rec   <= '0;
      cn_log     <= 1'b0;
      cn_val     <= '0;
      cn_pa_q    <= '0;
      cn_pr_q    <= '0;
      cn_rssi_q  <= '0;
      rssi_same  <= '0;
      cn_strike  <= 1'b0;
      cn_fail    <= 1'b0;
      cn_frec    <= '0;
      cn_act     <= 1'b0;
      cn_rsnd    <= 1'b0;
      cn_srs     <= 1'b0;
      cn_int     <= '0;
      cnt_rearm  <= '0;
      cnt_txsb   <= '0;
      txs_t0     <= '0;
    end else begin
      meas_valid <= 1'b0;
      cn_log     <= 1'b0;
      cn_fail    <= 1'b0;
      acc_go     <= 1'b0;
      dbg_done   <= 1'b0;
      if (tick_us) us_free <= us_free + TW'(1);
      tx_done    <= 1'b0;
      tx_err     <= 1'b0;
      rx_done    <= 1'b0;
      evt_canary <= 1'b0;
      if (tick_us && tmr != '0) tmr <= tmr - TW'(1);
      if (tick_us && can != '1) can <= can + CNW'(1);
      if (hold != '0) hold <= hold - HW'(1);
      if (tick_us && rxs != '0) rxs <= rxs - RW'(1);

      case (st)
        // ---- reset and version check ----
        M_RST_LOW: begin
          sx_nreset <= 1'b0;
          lrm_q     <= 1'b0;                          // the radio resets into FSK standby
          if (tmr == '0) begin
            sx_nreset <= 1'b1;
            tmr       <= TW'(T_RST_WAIT_US);
            st        <= M_RST_WAIT;
          end
        end
        M_RST_WAIT: begin
          if (tmr == '0) begin
            acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_VERSION[6:0];
            ret    <= M_VER_CHK; st <= M_ACCW;
          end
        end
        M_VER_CHK: begin
          version <= acc_rd;
          if (acc_rd == VER_OK) begin
            init_ok <= 1'b1;
            if (boot_q) begin
              prof_tgt <= prof_req;
              boot_q   <= 1'b0;
            end
            slp <= 1'b1;
            st  <= M_SW_A;
          end else begin
            init_ok <= 1'b0;
            tmr     <= TW'(T_RETRY_US);
            st      <= M_FAIL_WAIT;
          end
        end
        M_FAIL_WAIT: begin
          if (tmr == '0) begin
            sx_nreset <= 1'b0;
            tmr       <= TW'(T_RST_LOW_US);
            st        <= M_RST_LOW;
          end
        end

        // ---- profile switch ----
        M_SW_A: begin
          tidx   <= '0;
          ms_case <= !slp ? 2'd2 : (lrm_of(prof_tgt) != lrm_q) ? 2'd0 : 2'd3;
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_OPMODE[6:0];
          if (slp) begin
            acc_wd <= opm(lrm_q, OPM_MODE_SLEEP);
            ret    <= M_SW_B;
          end else begin
            acc_wd <= opm(lrm_q, OPM_MODE_STDBY);
            ret    <= M_TBL;
          end
          st <= M_ACCW;
        end
        M_SW_B: begin                                   // LongRangeMode written in Sleep only
          lrm_q  <= lrm_of(prof_tgt);
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_OPMODE[6:0];
          acc_wd <= opm(lrm_of(prof_tgt), OPM_MODE_SLEEP);
          ret    <= M_TBL; st <= M_ACCW;
        end
        M_TBL: begin
          if (tent[15]) begin
            acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= tent[14:8]; acc_wd <= tent[7:0];
            tidx   <= tidx + 5'd1;
            ret    <= M_TBL; st <= M_ACCW;
          end else begin
            prof_cur <= prof_tgt;
            st       <= slp ? M_SW_C : M_RXA;
          end
        end
        M_SW_C: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_OPMODE[6:0];
          acc_wd <= opm(lrm_q, OPM_MODE_STDBY);
          tmr    <= TW'(T_OSC_US);
          ret    <= M_OSC; st <= M_ACCW;
        end
        M_OSC: if (tmr == '0) st <= M_RXA;

        // ---- arm receive ----
        M_RXA: begin
          if (lrm_q) begin
            acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_FIFO_ADDR_PTR[6:0]; acc_wd <= 8'h00;
            ret    <= M_RXB; st <= M_ACCW;
          end else begin
            st <= M_RXC;
          end
        end
        M_RXB: begin                                    // implicit SF6 RX needs PL = 3 again after a TX
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_PAYLOAD_LEN[6:0];
          acc_wd <= (prof_cur == PROF_SF6) ? PF_PL : 8'd1;
          ret    <= M_RXC; st <= M_ACCW;
        end
        M_RXC: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_DIO_MAP1[6:0]; acc_wd <= DIO_MAP_DIO0;
          ret    <= M_RXD; st <= M_ACCW;
        end
        M_RXD: begin
          if (lrm_q) begin
            acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_IRQ_FLAGS[6:0]; acc_wd <= 8'hFF;
            ret    <= M_RXE; st <= M_ACCW;
          end else begin
            st <= M_RXE;
          end
        end
        M_RXE: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_OPMODE[6:0];
          acc_wd <= opm(lrm_q, OPM_MODE_RX);
          if (!cn_rsnd) cn_act <= 1'b1;
          cn_rsnd <= 1'b0;
          can    <= '0;
          rxs    <= RW'(T_RXRDY_US);
          ret    <= (meas_on && !lrm_q) ? M_MSI : M_IDLE; st <= M_ACCW;
        end

        // ---- idle: receive first, then profile change, transmit, canary ----
        M_IDLE: begin
          if (hold != '0) begin
            st <= M_IDLE;
          end else if (dio0) begin
            st <= M_RX0;
          end else if (sw_pend) begin
            sw_pend  <= 1'b0;
            sw_force <= 1'b0;
            prof_tgt <= sw_tgt;
            slp      <= (lrm_of(sw_tgt) != lrm_q) || sw_force;
            st       <= M_SW_A;
          end else if (tx_pend) begin
            tx_pend <= 1'b0;
            txs_t0  <= us_free;
            st      <= M_TX0;
          end else if (dbg_pend) begin
            dbg_pend <= 1'b0;
            st       <= M_DBG0;
          end else if (can >= CNW'(T_CANARY_US)) begin
            can    <= '0;
            cn_int <= 16'(can);
            st     <= M_CN0;
          end
        end

        // ---- LoRa receive ----
        M_RX0: begin
          acc_go <= 1'b1; acc_kind <= K_RD;
          if (lrm_q) begin
            acc_addr <= REG_IRQ_FLAGS[6:0];
            ret      <= M_RX1;
          end else begin
            acc_addr <= REG_F_RSSI_VALUE[6:0];
            ret      <= M_RXF0;
          end
          st <= M_ACCW;
        end
        M_RX1: begin
          if (!acc_rd[IRQ_RX_DONE]) begin
            st <= M_RXCLR;
          end else if (acc_rd[IRQ_CRC_ERR]) begin
            cnt_rx_err <= sat8(cnt_rx_err);
            cn_act     <= 1'b1;
            st         <= M_RXCLR;
          end else begin
            acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_RX_NB_BYTES[6:0];
            ret    <= M_RX2; st <= M_ACCW;
          end
        end
        M_RX2: begin
          nb_q   <= acc_rd;
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_FIFO_RX_CURRENT[6:0];
          ret    <= M_RX3; st <= M_ACCW;
        end
        M_RX3: begin
          cur_q  <= acc_rd;
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_HOP_CHANNEL[6:0];
          ret    <= M_RX4; st <= M_ACCW;
        end
        M_RX4: begin
          if ((prof_cur != PROF_SF6 && !acc_rd[HOP_CRC_ON_PAYLOAD]) ||
              nb_q == 8'd0 || nb_q > PK_PAYLOAD_MAX) begin
            cnt_rx_err <= sat8(cnt_rx_err);
            cn_act     <= 1'b1;
            st         <= M_RXCLR;
          end else begin
            acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_FIFO_ADDR_PTR[6:0]; acc_wd <= cur_q;
            ret    <= M_RX5; st <= M_ACCW;
          end
        end
        M_RX5: begin
          acc_go <= 1'b1; acc_kind <= K_FR; acc_addr <= REG_FIFO[6:0];
          acc_n  <= nb_q[5:0]; acc_pfx <= 1'b0;
          ret    <= M_RX6; st <= M_ACCW;
        end
        M_RX6: begin
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_PKT_RSSI[6:0];
          ret    <= M_RX7; st <= M_ACCW;
        end
        M_RX7: begin
          rx_rssi <= acc_rd;
          rx_len  <= nb_q[5:0];
          rx_done <= 1'b1;
          cn_act  <= 1'b1;
          st      <= M_RXCLR;
        end
        M_RXCLR: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_IRQ_FLAGS[6:0]; acc_wd <= 8'hFF;
          ret    <= M_IDLE; st <= M_ACCW;
        end

        // ---- FSK receive: length byte, then payload ----
        M_RXF0: begin
          rssi_q <= acc_rd;
          acc_go <= 1'b1; acc_kind <= K_FR; acc_addr <= REG_FIFO[6:0];
          acc_n  <= 6'd1; acc_pfx <= 1'b1;
          ret    <= M_RXF1; st <= M_ACCW;
        end
        M_RXF1: begin
          if (acc_lerr) begin                           // flush the FIFO through Sleep
            cnt_rx_err <= sat8(cnt_rx_err);
            cn_act     <= 1'b1;
            prof_tgt   <= prof_cur;
            slp        <= 1'b1;
            st         <= M_SW_A;
          end else begin
            rx_rssi <= rssi_q;
            rx_len  <= acc_flen;
            rx_done <= 1'b1;
            cn_act  <= 1'b1;
            hold    <= HW'(HOLD_CLK);
            st      <= M_IDLE;
          end
        end

        // ---- transmit ----
        M_TX0: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_OPMODE[6:0];
          acc_wd <= opm(lrm_q, OPM_MODE_STDBY);
          ret    <= lrm_q ? M_TX1 : M_TXS0; st <= M_ACCW;
        end
        // FSK: confirm Standby with ModeReady before loading the FIFO
        M_TXS0: begin
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_OPMODE[6:0];
          ret    <= M_TXS1; st <= M_ACCW;
        end
        M_TXS1: begin
          if (acc_rd == opm(1'b0, OPM_MODE_STDBY)) begin
            acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_F_IRQ_FLAGS1[6:0];
            ret    <= M_TXS2; st <= M_ACCW;
          end else if (us_free - txs_t0 >= TW'(T_STBY_TO_US)) begin
            st <= M_TX1;                                // give up: the TX watchdog handles it
          end else begin
            tmr <= TW'(T_MPOLL_US); st <= M_TXSW;
          end
        end
        M_TXS2: begin
          if (acc_rd[7] || us_free - txs_t0 >= TW'(T_STBY_TO_US)) begin
            st <= M_TX1;
          end else begin
            tmr <= TW'(T_MPOLL_US); st <= M_TXSW;
          end
        end
        M_TXSW: begin                                   // re-write Standby
          if (tmr == '0) begin
            cnt_txsb <= sat8(cnt_txsb);
            st       <= M_TX0;
          end
        end
        M_TX1: begin
          if (lrm_q) begin
            acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_FIFO_ADDR_PTR[6:0]; acc_wd <= 8'h00;
            ret    <= M_TX2; st <= M_ACCW;
          end else begin
            st <= M_TX3;
          end
        end
        M_TX2: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_PAYLOAD_LEN[6:0]; acc_wd <= {2'b00, tx_len_q};
          ret    <= M_TX3; st <= M_ACCW;
        end
        M_TX3: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_DIO_MAP1[6:0];
          acc_wd <= lrm_q ? DIO_MAP_TXDONE : DIO_MAP_DIO0;
          ret    <= M_TX4; st <= M_ACCW;
        end
        M_TX4: begin
          acc_go <= 1'b1; acc_kind <= K_FW; acc_addr <= REG_FIFO[6:0];
          acc_n  <= tx_len_q; acc_pfx <= !lrm_q;
          ret    <= M_TX5; st <= M_ACCW;
        end
        M_TX5: begin
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_OPMODE[6:0];
          acc_wd <= opm(lrm_q, OPM_MODE_TX);
          tmr    <= TW'(T_TX_TO_US);
          tx_t0  <= us_free;
          ret    <= M_TX6; st <= M_ACCW;
        end
        M_TX6: begin
          if (dio0) begin
            tx_us <= us_free - tx_t0;
            st    <= M_TXQ0;
          end else if (tmr == '0) begin                 // no TxDone: re-initialise the radio
            cnt_tx_err <= sat8(cnt_tx_err);
            tx_err     <= 1'b1;
            prof_tgt   <= prof_cur;
            sx_nreset  <= 1'b0;
            tmr        <= TW'(T_RST_LOW_US);
            st         <= M_RST_LOW;
          end
        end
        M_TXQ0: begin                                   // capture the IRQ flags before clearing them
          acc_go   <= 1'b1; acc_kind <= K_RD;
          acc_addr <= lrm_q ? REG_IRQ_FLAGS[6:0] : REG_F_IRQ_FLAGS2[6:0];
          ret      <= M_TXQ1; st <= M_ACCW;
        end
        M_TXQ1: begin
          tx_irq <= acc_rd;
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_OPMODE[6:0];
          ret    <= M_TXQ2; st <= M_ACCW;
        end
        M_TXQ2: begin
          tx_opm <= acc_rd;
          st     <= M_TX7;
        end
        M_TX7: begin
          if (lrm_q) begin
            acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_IRQ_FLAGS[6:0]; acc_wd <= 8'hFF;
            ret    <= M_TX8; st <= M_ACCW;
          end else begin
            st <= M_TX8;
          end
        end
        M_TX8: begin
          tx_done <= 1'b1;
          cn_act  <= 1'b1;
          ms_case <= 2'd1;
          st      <= (meas_on && meas_txsb && !lrm_q) ? M_TX9 : M_RXA;
        end
        M_TX9: begin                                    // measurement mode: TX -> Standby -> RX
          acc_go <= 1'b1; acc_kind <= K_WR; acc_addr <= REG_OPMODE[6:0];
          acc_wd <= opm(lrm_q, OPM_MODE_STDBY);
          ret    <= M_RXA; st <= M_ACCW;
        end

        // ---- debug register read (never the FIFO) ----
        M_DBG0: begin
          if (dbg_addr_q == 7'h00) begin
            dbg_data <= 8'h00;
            dbg_done <= 1'b1;
            st       <= M_IDLE;
          end else begin
            acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= dbg_addr_q;
            ret    <= M_DBG1; st <= M_ACCW;
          end
        end
        M_DBG1: begin
          dbg_data <= acc_rd;
          dbg_done <= 1'b1;
          st       <= M_IDLE;
        end

        // ---- canary read-back ----
        M_CN0: begin
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_OPMODE[6:0];
          ret    <= M_CN1; st <= M_ACCW;
        end
        M_CN1: begin
          cn_opm_q <= acc_rd;
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_PA_CONFIG[6:0];
          ret    <= M_CN2; st <= M_ACCW;
        end
        M_CN2: begin
          cn_pa_q <= acc_rd;
          acc_go  <= 1'b1; acc_kind <= K_RD;
          acc_addr <= lrm_q ? REG_MODEM_CFG2[6:0] : REG_F_BITRATE_MSB[6:0];
          ret     <= M_CN3; st <= M_ACCW;
        end
        M_CN3: begin
          cn_pr_q <= acc_rd;
          if (lrm_q) begin
            st <= M_CN4;
          end else begin
            acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_F_RSSI_VALUE[6:0];
            ret    <= M_CN4; st <= M_ACCW;
          end
        end
        M_CN4: begin                                    // acc_rd = RegRssiValue (FSK)
          if (!lrm_q) begin
            cn_rssi_q <= acc_rd;
            rssi_same <= rssi_same_n;
          end
          cn_act <= 1'b0;
          cn_srs <= 1'b0;
          if (cn_bad) begin                             // diagnostic record of the failed check
            cn_fail <= 1'b1;
            cn_frec <= {cn_int, 2'b0, rssi_same_n, lrm_q ? 8'h00 : acc_rd, cn_opm_q, 3'b0,
                        !meas_on && (cn_loss || (cn_strike && !hold_reinit)),
                        cn_loss, !cn_mode_ok, cn_rng_bad, cn_same_hit};
          end
          if (meas_on) begin
            if (cn_bad) begin
              cn_log <= 1'b1;                           // measurement mode: log only, no action
              cn_val <= {cn_opm_q, cn_pa_q};
            end
            st <= M_IDLE;
          end else if (cn_loss || (cn_bad && cn_strike && !hold_reinit)) begin
            cnt_canary <= sat8(cnt_canary);             // NRESET re-init
            evt_canary <= 1'b1;
            cn_strike  <= 1'b0;
            rssi_same  <= '0;
            prof_tgt   <= prof_cur;
            sx_nreset  <= 1'b0;
            tmr        <= TW'(T_RST_LOW_US);
            st         <= M_RST_LOW;
          end else if (cn_bad) begin
            cnt_rearm <= sat8(cnt_rearm);               // send the RX command again
            cn_strike <= 1'b1;
            cn_rsnd   <= 1'b1;
            cn_srs    <= cn_same_hit;
            st        <= M_RXA;
          end else begin
            cn_strike <= 1'b0;
            st        <= M_IDLE;
          end
        end

        // ---- measurement mode: FSK RX entry (RX command written, now poll) ----
        M_MSI: begin
          ms_t0   <= us_free;
          ms_tpll <= T_NEVER; ms_tmr <= T_NEVER; ms_trr <= T_NEVER; ms_timg <= T_NEVER;
          ms_img  <= 1'b0;    ms_to  <= 1'b0;
          tmr     <= '0;
          st      <= M_MS0;
        end
        M_MS0: begin
          if (tmr == '0) begin
            tmr    <= TW'(T_MPOLL_US);
            acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_OPMODE[6:0];
            ret    <= M_MS1; st <= M_ACCW;
          end
        end
        M_MS1: begin
          ms_opm <= acc_rd;
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_F_IRQ_FLAGS1[6:0];
          ret    <= M_MS2; st <= M_ACCW;
        end
        M_MS2: begin
          ms_irq <= acc_rd;
          if (acc_rd[4] && ms_tpll == T_NEVER) ms_tpll <= ms_el;    // PllLock
          if (acc_rd[7] && ms_tmr  == T_NEVER) ms_tmr  <= ms_el;    // ModeReady
          if (acc_rd[6] && ms_trr  == T_NEVER) ms_trr  <= ms_el;    // RxReady
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_IMAGE_CAL[6:0];
          ret    <= M_MS3; st <= M_ACCW;
        end
        M_MS3: begin
          if (acc_rd[5]) begin ms_img <= 1'b1; ms_timg <= ms_el; end  // ImageCalRunning
          if (ms_irq[7] && ms_irq[6] && ms_opm == opm(1'b0, OPM_MODE_RX)) begin
            st <= M_MSD;
          end else if (ms_el >= TW'(T_MEAS_TO_US)) begin
            ms_to <= 1'b1;
            st    <= M_MSD;
          end else begin
            st <= M_MS0;
          end
        end
        M_MSD: begin
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_PA_CONFIG[6:0];
          ret    <= M_MSE; st <= M_ACCW;
        end
        M_MSE: begin
          ms_pa  <= acc_rd;
          acc_go <= 1'b1; acc_kind <= K_RD; acc_addr <= REG_F_BITRATE_MSB[6:0];
          ret    <= M_MSF; st <= M_ACCW;
        end
        M_MSF: begin
          meas_valid <= 1'b1;
          meas_rec   <= {ms_opm, ms_irq, ms_pa,
                         6'b0, ms_timg, 6'b0, ms_trr, 6'b0, ms_tmr, 6'b0, ms_tpll,
                         acc_rd, 6'b0, ms_case,
                         ms_trr != T_NEVER, ms_tmr != T_NEVER, ms_tpll != T_NEVER,
                         (ms_pa != PA_CFG) || (acc_rd != PK_BITRATE_MSB),
                         (ms_pa == 8'h4F) && (acc_rd == 8'h1A),
                         ms_img, ms_to, !ms_to};
          can        <= '0;
          hold       <= HW'(HOLD_CLK);
          st         <= M_IDLE;
        end

        // ---- wait for the access engine ----
        M_ACCW: begin
          if (acc_done) begin
            st <= ret;
            if (ret == M_IDLE) hold <= HW'(HOLD_CLK);
          end
        end
        default: st <= M_RST_LOW;
      endcase

      // requests are latched after the case so a new request is never lost
      if (prof_go) begin
        sw_pend <= 1'b1;
        sw_tgt  <= prof_req;
      end
      if (dbg_go) begin
        dbg_pend   <= 1'b1;
        dbg_addr_q <= dbg_addr;
      end
      if (tx_go) begin
        if (tx_len == 6'd0) begin
          tx_err <= 1'b1;
        end else begin
          tx_pend  <= 1'b1;
          tx_len_q <= tx_len;
        end
      end
    end
  end

  logic unused_ok;
  assign unused_ok = &{1'b0, spi_busy};

endmodule
