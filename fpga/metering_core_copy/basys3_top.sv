// -----------------------------------------------------------------------------
// basys3_top
// Board wrapper for the Digilent Basys 3 (xc7a35tcpg236-1): metering_core_top
// on Pmod JA, power-on and button reset, registered relay output, on-board LEDs
// for bring-up. FPGA only, so it lives in fpga/, not rtl/: the power-on reset
// uses the register initial values that configuration loads (INIT, from the
// declaration initialisers below), which an ASIC does not have. An ASIC
// wrapper takes an external power-on reset pin instead.
//
// Reset (SPEC 5.4, D28): rst_n_q is 0 from configuration, stays 0 until the
// power-on counter has run 2^POR_LOG2 cycles, is forced to 0 at once by btn_c
// (asynchronous assert) and is released through 2 flops (synchronous release),
// so the core always sees >= 2 rising edges with rst_n low.
// relay_en (REQ-20): a flop after the core's relay_en, INIT 0 and reset 0, so the
// pin is low through configuration start-up, reset and until the trip FSM
// closes; it follows the core 1 cycle (10 ns) later.
// UART inputs go straight to the core: its uart_rx instances have their own
// 2-FF synchronisers. The LED monitors below use their own 2-FF synchronisers.
// The core has register paths for ROLE (0x60) and NODE_ID (0x61), so the slide
// switches are not used.
//
// LEDs (1 = lit), also listed in fpga/basys3.xdc:
//   LD0      heartbeat, toggles every 2^HB_LOG2 cycles; off while in reset
//   LD1      relay_en pin            LD2  trip_led (TRIP_AR or LOCKOUT)
//   LD3/4/5  activity on teensy_rx / esp_rx / esp_tx: on for 2^ACT_LOG2 cycles
//            after every start bit (LD3 is steady while frames flow)
//   From the last telemetry packet on esp_tx with a good CRC (SPEC 5.2):
//   LD6      link_ok (byte 31 bit 2); cleared when there has been no good packet
//            for 2^STALE_LOG2 cycles (no frames = no window ends = no telemetry)
//   LD10:8   first fault code (byte 30 [2:0]: 1 IOC 2 SOC 3 MM 4 UV 5 OV 6 LINK 7 TEST)
//   LD11     clip on any channel (byte 31 [5:3])
//   LD15:12  trip FSM state (byte 32 [3:0]: 0 INIT 1 WAIT_V 2 CLOSED 3 TRIP_AR 4 LOCKOUT)
//   LD7      toggles on every good telemetry packet; when it stops, LD8-LD15
//            are the last known values (e.g. the LINK trip after the Teensy is unplugged)
// Seven-segment display: driven off (an, seg, dp high, active low), because the
// unused-pin pull-downs would otherwise light it faintly.
//
// Parameters : CLK_HZ      board clock (100 MHz oscillator on W5)
//              POR_LOG2    power-on reset length, log2 cycles (default 16 cycles)
//              HB_LOG2     heartbeat half period, log2 cycles (2^25 = 0.34 s)
//              ACT_LOG2    activity stretch, log2 cycles (2^22 = 42 ms)
//              STALE_LOG2  link_ok LED timeout, log2 cycles (2^28 = 2.7 s)
// Ports      : clk                 in  1    W5, 100 MHz
//              btn_c               in  1    U18 BTNC, reset, 1 = pressed, asynchronous
//              btn_u               in  1    T18 BTNU, re-arm, 1 = pressed, asynchronous
//              teensy_rx           in  1    JA3 (J2), Teensy Serial1 TX, 1 Mbaud
//              esp_rx              in  1    JA10 (G3), ESP32 TX2, 115200
//              esp_tx              out 1    JA9 (H2), ESP32 RX2, 115200
//              relay_en            out 1    JA8 (K2), 1 = relay closed (gate driver)
//              led                 out 16   LD0-LD15
//              an, seg, dp         out 4/7/1  seven-segment, active low, held off
// Latency    : relay_en = core relay_en + 1 cycle; reset assert: 0 cycles to the
//              core, 1 cycle to the relay_en pin
// Implements : REQ-20 (relay off in reset), SPEC 5.4 reset rule
// -----------------------------------------------------------------------------
module basys3_top #(
  parameter int unsigned CLK_HZ     = mc_pkg::CLK_HZ_DEFAULT,
  parameter int unsigned POR_LOG2   = 4,
  parameter int unsigned HB_LOG2    = 25,
  parameter int unsigned ACT_LOG2   = 22,
  parameter int unsigned STALE_LOG2 = 28
) (
  input  logic        clk,
  input  logic        btn_c,
  input  logic        btn_u,
  input  logic        teensy_rx,
  input  logic        esp_rx,
  output logic        esp_tx,
  output logic        relay_en,
  output logic [15:0] led,
  output logic [3:0]  an,
  output logic [6:0]  seg,
  output logic        dp
);

  localparam int unsigned N_AN  = 4;
  localparam int unsigned N_SEG = 7;

  // ---- power-on reset: INIT 0 after configuration, counts to 2^POR_LOG2 ----
  localparam logic [POR_LOG2:0] POR_ONE = (POR_LOG2 + 1)'(1);

  logic [POR_LOG2:0] por_cnt_q = '0;
  logic              por_done;

  assign por_done = por_cnt_q[POR_LOG2];

  always_ff @(posedge clk) begin
    if (!por_done) por_cnt_q <= por_cnt_q + POR_ONE;
  end

  // ---- reset synchroniser: btn_c asserts at once, release after 2 flops ----
  logic rst_meta_q = 1'b0;
  logic rst_n_q    = 1'b0;

  always_ff @(posedge clk or posedge btn_c) begin
    if (btn_c) begin
      rst_meta_q <= 1'b0;
      rst_n_q    <= 1'b0;
    end else begin
      rst_meta_q <= por_done;
      rst_n_q    <= rst_meta_q;
    end
  end

  // ---- the core ----
  logic core_relay_en, core_trip_led, core_esp_tx;

  metering_core_top #(.CLK_HZ(CLK_HZ)) u_core (
    .clk(clk), .rst_n(rst_n_q), .teensy_rx(teensy_rx), .esp_rx(esp_rx), .esp_tx(core_esp_tx),
    .rearm_btn_n(!btn_u), .relay_en(core_relay_en), .trip_led(core_trip_led), .lora_pole(1'b0), .remote_lko(1'b0), .ioc_req(), .oc_req());

  assign esp_tx = core_esp_tx;                              // uart_tx output is a flop, idle high in reset

  // ---- relay output: one flop, 0 from configuration and in reset (REQ-20) ----
  logic relay_q = 1'b0;

  always_ff @(posedge clk) begin
    if (!rst_n_q) relay_q <= 1'b0;
    else          relay_q <= core_relay_en;
  end

  assign relay_en = relay_q;

  // ---- heartbeat ----
  localparam logic [HB_LOG2:0] HB_ONE = (HB_LOG2 + 1)'(1);

  logic [HB_LOG2:0] hb_q;

  always_ff @(posedge clk) begin
    if (!rst_n_q) hb_q <= '0;
    else          hb_q <= hb_q + HB_ONE;
  end

  // ---- line activity: [0] teensy_rx, [1] esp_rx, [2] esp_tx ----
  // esp_tx is already synchronous; it goes through the same flops for one code path.
  localparam int unsigned          N_MON   = 3;
  localparam logic [ACT_LOG2-1:0]  ACT_ONE = ACT_LOG2'(1);

  logic [N_MON-1:0]                mon_meta_q, mon_s_q, mon_prev_q;
  logic [N_MON-1:0][ACT_LOG2-1:0]  act_q;

  always_ff @(posedge clk) begin
    if (!rst_n_q) begin
      mon_meta_q <= '1;                                     // idle high: no start bit at reset
      mon_s_q    <= '1;
      mon_prev_q <= '1;
      act_q      <= '0;
    end else begin
      mon_meta_q <= {core_esp_tx, esp_rx, teensy_rx};
      mon_s_q    <= mon_meta_q;
      mon_prev_q <= mon_s_q;
      for (int i = 0; i < N_MON; i++) begin
        if (mon_prev_q[i] && !mon_s_q[i]) act_q[i] <= '1;   // falling edge = start bit
        else if (act_q[i] != '0)          act_q[i] <= act_q[i] - ACT_ONE;
      end
    end
  end

  // ---- telemetry monitor: decodes the core's own esp_tx stream (SPEC 5.2) ----
  // Hunts for 0x5A 0x11, runs CRC-8 over bytes 0-42 and shows bytes 30-32 only
  // if byte 43 matches. A gap of more than one character ends a packet early; a
  // BLK/REC packet inserted mid-packet (pole role) fails the CRC, so that
  // telemetry packet is skipped.
  localparam int unsigned ESP_BAUD    = mc_pkg::UART_ESP_BAUD_DEFAULT;
  localparam int unsigned ESP_DIV     = (CLK_HZ + ESP_BAUD / 2) / ESP_BAUD;   // cycles per bit
  localparam int unsigned CHAR_BITS   = 10;                                   // 8N1
  localparam int unsigned GAP_CYC     = 2 * CHAR_BITS * ESP_DIV;              // > 1 missing character
  localparam int unsigned GAP_W       = $clog2(GAP_CYC + 1);
  localparam int unsigned IDX_W       = $clog2(mc_pkg::TEL_LEN);
  localparam int unsigned B_FFRC      = 30;                                   // [2:0] first fault
  localparam int unsigned B_STATUS    = 31;                                   // link_ok, clip
  localparam int unsigned B_STATE     = 32;                                   // [3:0] FSM state
  localparam int unsigned FF_W        = 3;
  localparam int unsigned STATE_W     = 4;
  localparam logic [GAP_W-1:0]        GAP_LAST  = GAP_W'(GAP_CYC);
  localparam logic [GAP_W-1:0]        GAP_ONE   = GAP_W'(1);
  localparam logic [IDX_W-1:0]        IDX_ONE   = IDX_W'(1);
  localparam logic [IDX_W-1:0]        IDX_TYPE  = IDX_W'(1);
  localparam logic [IDX_W-1:0]        IDX_FFRC  = IDX_W'(B_FFRC);
  localparam logic [IDX_W-1:0]        IDX_STAT  = IDX_W'(B_STATUS);
  localparam logic [IDX_W-1:0]        IDX_STATE = IDX_W'(B_STATE);
  localparam logic [IDX_W-1:0]        IDX_CRC   = IDX_W'(mc_pkg::TEL_LEN - 1);
  localparam logic [STALE_LOG2:0]     STALE_ONE = (STALE_LOG2 + 1)'(1);

  logic [7:0]             s_data;
  logic                   s_valid, s_ferr_unused;

  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(ESP_BAUD)) u_rx_mon (
    .clk(clk), .rst_n(rst_n_q), .rx(core_esp_tx), .data(s_data), .valid(s_valid), .ferr(s_ferr_unused));

  logic [IDX_W-1:0]       t_idx_q, t_idx_d, idx_eff;        // next byte index, 0 = hunting for 0x5A
  logic [7:0]             t_crc_q, t_crc_d;                 // CRC-8 of the bytes so far
  logic [GAP_W-1:0]       t_gap_q;                          // cycles since the last byte, saturating
  logic [FF_W-1:0]        t_ff_q, t_ff_d;                   // fields of the packet being received
  logic                   t_link_q, t_link_d, t_clip_q, t_clip_d;
  logic [STATE_W-1:0]     t_state_q, t_state_d;
  logic                   tel_good;                         // byte 43 matched
  logic [FF_W-1:0]        v_ff_q;                           // shown on the LEDs
  logic                   v_link_q, v_clip_q, v_tgl_q;
  logic [STATE_W-1:0]     v_state_q;
  logic [STALE_LOG2:0]    stale_q;                          // cycles since a good packet, stops at the MSB

  always_comb begin
    idx_eff   = (t_gap_q == GAP_LAST) ? '0 : t_idx_q;       // gap: packet broken off
    t_idx_d   = idx_eff;
    t_crc_d   = t_crc_q;
    t_ff_d    = t_ff_q;
    t_link_d  = t_link_q;
    t_clip_d  = t_clip_q;
    t_state_d = t_state_q;
    tel_good  = 1'b0;
    if (s_valid) begin
      t_crc_d = mc_pkg::crc8(t_crc_q, s_data);
      if (idx_eff == '0) begin
        if (s_data == mc_pkg::PKT_SYNC) t_idx_d = IDX_TYPE;
      end else if (idx_eff == IDX_TYPE) begin
        if (s_data == mc_pkg::PKT_TEL)       t_idx_d = idx_eff + IDX_ONE;
        else if (s_data == mc_pkg::PKT_SYNC) t_crc_d = t_crc_q;   // 0x5A again: still after byte 0
        else                                 t_idx_d = '0;
      end else if (idx_eff == IDX_CRC) begin
        t_idx_d  = '0;
        tel_good = (s_data == t_crc_q);
      end else begin
        t_idx_d = idx_eff + IDX_ONE;
        if (idx_eff == IDX_FFRC)  t_ff_d    = s_data[FF_W-1:0];
        if (idx_eff == IDX_STAT)  begin
          t_link_d = s_data[mc_pkg::STB_LINK_OK];
          t_clip_d = |s_data[mc_pkg::STB_CLIP_LSB +: mc_pkg::N_CH];
        end
        if (idx_eff == IDX_STATE) t_state_d = s_data[STATE_W-1:0];
      end
    end
    if (t_idx_d == '0) t_crc_d = mc_pkg::CRC8_INIT;         // every packet starts from the CRC init
  end

  always_ff @(posedge clk) begin
    if (!rst_n_q) begin
      t_idx_q   <= '0;
      t_crc_q   <= mc_pkg::CRC8_INIT;
      t_gap_q   <= '0;
      t_ff_q    <= '0;
      t_link_q  <= 1'b0;
      t_clip_q  <= 1'b0;
      t_state_q <= '0;
      v_ff_q    <= '0;
      v_link_q  <= 1'b0;
      v_clip_q  <= 1'b0;
      v_state_q <= '0;
      v_tgl_q   <= 1'b0;
      stale_q   <= '0;
    end else begin
      t_idx_q   <= t_idx_d;
      t_crc_q   <= t_crc_d;
      t_ff_q    <= t_ff_d;
      t_link_q  <= t_link_d;
      t_clip_q  <= t_clip_d;
      t_state_q <= t_state_d;
      if (s_valid)                t_gap_q <= '0;
      else if (t_gap_q != GAP_LAST) t_gap_q <= t_gap_q + GAP_ONE;
      if (tel_good) begin
        v_ff_q    <= t_ff_q;
        v_link_q  <= t_link_q;
        v_clip_q  <= t_clip_q;
        v_state_q <= t_state_q;
        v_tgl_q   <= !v_tgl_q;
        stale_q   <= '0;
      end else if (stale_q[STALE_LOG2]) begin
        v_link_q  <= 1'b0;                                  // no telemetry: link state unknown
      end else begin
        stale_q   <= stale_q + STALE_ONE;
      end
    end
  end

  // ---- LEDs and display ----
  assign led[0]     = hb_q[HB_LOG2];
  assign led[1]     = relay_q;
  assign led[2]     = core_trip_led;
  assign led[3]     = (act_q[0] != '0);
  assign led[4]     = (act_q[1] != '0);
  assign led[5]     = (act_q[2] != '0);
  assign led[6]     = v_link_q;
  assign led[7]     = v_tgl_q;
  assign led[10:8]  = v_ff_q;
  assign led[11]    = v_clip_q;
  assign led[15:12] = v_state_q;

  assign an  = {N_AN{1'b1}};
  assign seg = {N_SEG{1'b1}};
  assign dp  = 1'b1;

endmodule
