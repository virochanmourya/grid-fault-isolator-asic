// -----------------------------------------------------------------------------
// lora_pole_core  (GF180 chip core, 1 Dec 2026; branch gf180-chip)
// Digital core of the pole-node chip: the metering and protection core (copy, lora_pole mode)
// on the Teensy CT/ADC frames, the over-current conditioning, and the LoRa node core (SX127x
// controller with health check, frame TX/RX and filter, protection FSM), with a status UART.
// Same logic as the verified FPGA demo top fpga/demo/basys3_lora_node.sv, without the FPGA-only
// parts (switches, buttons, LEDs, 7-segment, fault-strobe pins) and with:
//   - CLK_HZ = 20 MHz, SPI_DIV = 2 (SCK = clk / 4 = 5 MHz; radio max 10 MHz); 3 Dec 2026: was 25 MHz / SPI_DIV 3, but
//     GF180 sign-off failed setup at ss 125 C 3.0 V by up to 2.4 ns (runs full6, full7);
//   - rst_n from a pad: asynchronous assert of the core reset, synchronous release (2 flip-flops),
//     then held for 255 more clocks (the FPGA's power-on count);
//   - node ID and line set-up from strap pins: pole_id[7:0] (the 8-bit POLE field of the frames,
//     lora_pkt_defs.vh POLE_W = 8; 0x00 = local controller and 0xFF = reserved are not valid pole
//     IDs), eol, chan[1:0]; 2-flip-flop synchronised, read as static after reset;
//   - demo-only switches tied off: SEES_FAULT (strobe) 0, LOSS 0, NO_ADC 0, BLK2X 0, FPROF 0 (FSK);
//   - rearm_btn_n (active low, debounced 10 ms) and the UART 'U' command rearm both the LoRa
//     protection and the metering core; 'S' prints the status line. ('F' and the strobe are gone.)
// The pad ring is a separate top (pad cells + this core).
//
// Line set-up as in the demo: group 0x21, up = pole - 1, down = pole + 1 (none when eol),
// 4 turns, turn = pole mod 4, backup position 0 at the line end, else 1.
// relay_en = LoRa protection relay command AND metering-core relay (OV/UV/MM/link) AND reset.
// trip_led = metering-core trip LED OR LoRa protection in OPENING / LKO_PEND / LOCKED.
// Metering data (V, I, P, energy) does not leave the chip in this build: the core's telemetry UART
// (ESP32 link) is not bonded out (stated limitation); the status UART carries protection events.
//
// Status UART: 115200 8N1, lines as the demo (fields 6 hex digits, t = local us timestamp):
//   V radio_ok prof pole cfg W_us     cfg = {0 FPROF, 0 BLK2X, EOL, 0 SEES, 0 LOSS, 0, CHAN[1:0]}
//   F t / D t dec_us cause blk_seen W_us / S t state relay / B t / b t / L t attempt / l t /
//   A t ack_us status attempts.    Commands: 'U' rearm, 'S' status.
// eFuse ID (branch gf180-efuse-vpp5, 4 Dec 2026): efuse_ctrl (rtl/chip/efuse_ctrl.sv) reads the 24-fuse bank
// efuse_bank24 (analog macro in the pad-ring top, ports fuse_*) after reset and replaces the straps with the fused ID
// when it is valid (VALID, CRC, pole not 0x00 / 0xFF); with intact fuses the straps are used, as before. UART:
//   'P' <pole> <cfg> 'Y' programs the bank (VPP pad at the programming supply, see asic/efuse/DESIGN.md); 'E' prints
//   E t status fuse_word flags   (flags = {id_ready, locked, fused_valid, crc_ok, id_src}); an E line is also printed
//   after every program command (status 1-5), not after the read at reset. 'U' / 'S' / 'E' are ignored while a 'P'
//   sequence is open (pole / cfg bytes can be 0x55 / 0x53 / 0x45).
// -----------------------------------------------------------------------------
module lora_pole_core #(
  parameter int unsigned CLK_HZ  = 20_000_000,
  parameter int unsigned SPI_DIV = 2,
  parameter int unsigned BAUD    = 115_200,
  // Metering-core calibration and preset at reset (18 Nov 2026 real-PCB calibration, as the demo).
  parameter int unsigned CAL_GAIN_V    = 57_248,
  parameter int unsigned CAL_GAIN_IA   = 100_837,
  parameter int unsigned CAL_GAIN_IB   = 100_265,
  parameter int unsigned PRE_I_NOM     = 1120,     // mA: SOC 1.5 x = 1.68 A RMS
  parameter int unsigned PRE_IOC_K     = 11_059,   // UQ4.12 2.7: IOC 4.28 A pk
  parameter int unsigned PRE_IOC_ABS_K = 6144      // UQ4.12 1.5 (gross guard; unused in lora_pole mode)
) (
  input  logic       clk,
  input  logic       rst_n,          // pad, active low, asynchronous
  input  logic       rearm_btn_n,    // pad, active low
  input  logic       teensy_rx,      // CT/ADC frames, 1 Mbaud
  output logic       relay_en,
  output logic       trip_led,
  output logic       sx_nss,
  output logic       sx_sck,
  output logic       sx_mosi,
  input  logic       sx_miso,
  output logic       sx_nreset,
  input  logic       sx_dio0,
  output logic       uart_tx,
  input  logic       uart_rx,
  input  logic [7:0] pole_id,        // straps
  input  logic       eol,
  input  logic [1:0] chan,
  // eFuse bank (macro efuse_bank24, 3.3 V logic levels)
  output logic        fuse_rd_en,
  output logic        fuse_rd_latch,
  output logic [23:0] fuse_rd_sel,
  output logic [23:0] fuse_pgm,
  input  logic        fuse_q
);

  localparam int unsigned NF = 6;

  // ---- reset: asynchronous assert from the pad, synchronous release (2 flip-flops), then a 255-clock hold ----
  // rstn goes low at once with rst_n (no clock needed) and high on a clock edge 257 clocks after rst_n rises.
  logic [1:0] rs;
  logic [7:0] por;
  logic       rstn;                  // core reset, active low
  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin rs <= 2'b00; por <= '0; rstn <= 1'b0; end
    else begin
      rs <= {rs[0], 1'b1};
      if (!rs[1])              begin por <= '0; rstn <= 1'b0; end
      else if (por != 8'hFF)   begin por <= por + 8'd1; rstn <= 1'b0; end
      else                     rstn <= 1'b1;
    end
  end

  // ---- straps (static) and rearm button ----
  logic [10:0] st0, st1;             // {chan, eol, pole_id}
  always_ff @(posedge clk) begin st0 <= {chan, eol, pole_id}; st1 <= st0; end
  logic [7:0] pole;
  logic       eol_s;
  logic [1:0] chan_s;

  logic btn_lvl, btn_rise;
  bu_debounce #(.CLK_HZ(CLK_HZ), .N(1)) u_btn (.clk(clk), .rst_n(rstn), .in(!rearm_btn_n),
                                              .level(btn_lvl), .rise(btn_rise));

  logic       cmd_valid, cmd_ferr;
  logic [7:0] cmd;
  uart_rx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_urx (.clk(clk), .rst_n(rstn), .rx(uart_rx), .data(cmd),
                                                 .valid(cmd_valid), .ferr(cmd_ferr));

  // ---- eFuse ID: fused ID when valid, else the straps ----
  logic [23:0] fuse_word;
  logic        fz_crc_ok, fz_valid, fz_src, fz_locked, fz_ready, fz_ev, fz_seq;
  logic [2:0]  fz_st;
  efuse_ctrl #(.CLK_HZ(CLK_HZ)) u_fuse (
    .clk(clk), .rst_n(rstn), .rd_en(fuse_rd_en), .rd_latch(fuse_rd_latch), .rd_sel(fuse_rd_sel),
    .pgm_sel(fuse_pgm), .q(fuse_q), .strap_pole(st1[7:0]), .strap_eol(st1[8]), .strap_chan(st1[10:9]),
    .pole_id(pole), .eol(eol_s), .chan(chan_s), .id_ready(fz_ready), .cmd_valid(cmd_valid), .cmd(cmd),
    .fuse_q(fuse_word), .crc_ok(fz_crc_ok), .fused_valid(fz_valid), .id_src(fz_src), .locked(fz_locked),
    .ev_e(fz_ev), .st_code(fz_st), .seq_open(fz_seq));
  logic cmd_ok;                      // one-byte commands, not inside a 'P' sequence
  assign cmd_ok = cmd_valid && !fz_seq;

  // ---- metering core (copy) in lora_pole mode, and over-current conditioning ----
  logic esp_tx_nc;
  logic mc_relay_en, mc_trip_led, ioc_req, oc_req, ev_lko_rx_w, u_hold_on;
  logic [$clog2(CLK_HZ / 25 + 1)-1:0] u_hold;               // 40 ms rearm "button press" for 'U'
  always_ff @(posedge clk) begin
    if (!rstn) u_hold <= '0;
    else if (cmd_ok && cmd == "U") u_hold <= ($clog2(CLK_HZ / 25 + 1))'(CLK_HZ / 25);
    else if (u_hold != '0) u_hold <= u_hold - 1'b1;
  end
  assign u_hold_on = (u_hold != '0);
  metering_core_top #(.CLK_HZ(CLK_HZ), .RV_GAIN_V(24'(CAL_GAIN_V)), .RV_GAIN_IA(24'(CAL_GAIN_IA)),
                      .RV_GAIN_IB(24'(CAL_GAIN_IB)), .RV_I_NOM(20'(PRE_I_NOM)), .RV_IOC_K(16'(PRE_IOC_K)),
                      .RV_IOC_ABS_K(16'(PRE_IOC_ABS_K))) u_mc (
    .clk(clk), .rst_n(rstn), .teensy_rx(teensy_rx), .esp_rx(1'b1), .esp_tx(esp_tx_nc),
    .rearm_btn_n(!(btn_lvl || u_hold_on)), .relay_en(mc_relay_en), .trip_led(mc_trip_led),
    .lora_pole(1'b1), .remote_lko(ev_lko_rx_w), .ioc_req(ioc_req), .oc_req(oc_req));
  logic oc_level, ioc_start;
  oc_cond #(.CLK_HZ(CLK_HZ)) u_occ (
    .clk(clk), .rst_n(rstn), .ioc_req(ioc_req), .oc_req(oc_req), .ext_level(1'b0),
    .ioc_start(ioc_start), .oc_level(oc_level));

  // ---- LoRa node ----
  logic [2:0]  pstate;
  logic        ev_decide, blk_seen, ev_blk_tx, ev_blk_rx, ev_lko_tx, ev_lko_rx, ev_ack_rx, radio_ok;
  logic [19:0] dec_us, ack_us, w_us;
  logic [3:0]  cause, lko_st, ack_status, retries, last_drop;
  logic [1:0]  prof_cur;
  logic [7:0]  rx_ok_cnt, last_rssi, cnt_canary, cnt_rx_err;
  logic        relay_close, rearm;
  assign rearm = btn_rise || (cmd_ok && cmd == "U");

  lora_node #(.CLK_HZ(CLK_HZ), .SPI_DIV(SPI_DIV)) u_node (
    .clk(clk), .rst_n(rstn),
    .sx_nreset(sx_nreset), .sx_nss(sx_nss), .sx_sck(sx_sck), .sx_mosi(sx_mosi), .sx_miso(sx_miso),
    .sx_dio0(sx_dio0),
    .group(8'h21), .my_pole(pole), .up_pole(pole - 8'd1), .dn_pole(pole + 8'd1), .dn_en(!eol_s),
    .turn({2'b00, pole[1:0]}), .n_turns(4'd4), .pos_from_end(eol_s ? 4'd0 : 4'd1), .chan(chan_s),
    .fprof(1'b0), .blk2x(1'b0), .gross_ovr(1'b0), .test_en(1'b0), .loss_alt(1'b0),
    .ioc_start(ioc_start), .oc_level(oc_level), .gross(1'b0), .open_evid(1'b0), .rearm(rearm),
    .relay_close(relay_close),
    .pstate(pstate), .ev_decide(ev_decide), .dec_us(dec_us), .cause(cause), .blk_seen(blk_seen),
    .ev_blk_tx(ev_blk_tx), .ev_blk_rx(ev_blk_rx), .ev_lko_tx(ev_lko_tx), .ev_lko_rx(ev_lko_rx),
    .ev_ack_rx(ev_ack_rx), .ack_us(ack_us), .lko_st(lko_st), .ack_status(ack_status),
    .retries(retries), .w_us(w_us), .radio_ok(radio_ok), .prof_cur(prof_cur),
    .rx_ok_cnt(rx_ok_cnt), .last_rssi(last_rssi), .last_drop(last_drop), .cnt_canary(cnt_canary),
    .cnt_rx_err(cnt_rx_err));
  assign ev_lko_rx_w = ev_lko_rx;

  always_ff @(posedge clk) begin
    if (!rstn) begin relay_en <= 1'b0; trip_led <= 1'b0; end
    else begin
      relay_en <= relay_close && mc_relay_en;
      trip_led <= mc_trip_led || (pstate == 3'd3) || (pstate == 3'd4) || (pstate == 3'd6);
    end
  end

  // ---- event log (status UART) ----
  localparam int unsigned US_DIV = CLK_HZ / 1_000_000;
  logic [$clog2(US_DIV)-1:0] usd;
  logic [23:0] t_us;
  always_ff @(posedge clk) begin
    if (!rstn) begin usd <= '0; t_us <= '0; end
    else if (usd == ($clog2(US_DIV))'(US_DIV - 1)) begin usd <= '0; t_us <= t_us + 24'd1; end
    else usd <= usd + 1'b1;
  end

  logic [7:0] cfg;
  assign cfg = {1'b0, 1'b0, eol_s, 1'b0, 1'b0, 1'b0, chan_s};

  // *_rx: BLOCK / LOCKOUT received. Net names must not differ only in case (pB / pb): netgen LVS ignores case and
  // merges them (run full5: 50 merged nets).
  logic        pV, pF, pD, pS, pB, pb_rx, pL, pl_rx, pA, pE, init_q;
  logic [23:0] tF, tD, tS, tB, tb_rx, tL, tl_rx, tA, tE;
  logic [2:0]  st_q, stE;
  logic        ev_push, ev_rdy, ev_take;
  logic [7:0]  ev_tag, ev_ovf;
  logic [2:0]  ev_n;
  logic [NF*24-1:0] ev_f;
  assign ev_take = ev_push && ev_rdy;          // an event leaves its pending flag only when taken

  always_ff @(posedge clk) begin
    if (!rstn) begin
      {pV, pF, pD, pS, pB, pb_rx, pL, pl_rx, pA, pE, init_q} <= '0;
      {tF, tD, tS, tB, tb_rx, tL, tl_rx, tA, tE} <= '0; st_q <= '0; stE <= '0;
    end else begin
      init_q <= radio_ok;
      if (ev_take) begin
        case (ev_tag)
          "F": pF <= 1'b0;  "D": pD <= 1'b0;  "S": pS <= 1'b0;  "B": pB <= 1'b0;  "b": pb_rx <= 1'b0;
          "L": pL <= 1'b0;  "l": pl_rx <= 1'b0;  "A": pA <= 1'b0;  "E": pE <= 1'b0;  default: pV <= 1'b0;
        endcase
      end
      if ((radio_ok && !init_q) || (cmd_ok && cmd == "S")) pV <= 1'b1;
      if (fz_ev && fz_st != 3'd0) begin pE <= 1'b1; tE <= t_us; stE <= fz_st; end      // program result
      else if (cmd_ok && cmd == "E") begin pE <= 1'b1; tE <= t_us; stE <= 3'd0; end   // query
      if (ioc_start)  begin pF <= 1'b1; tF <= t_us; end
      if (ev_decide)  begin pD <= 1'b1; tD <= t_us; end
      st_q <= pstate;
      if (pstate != st_q) begin pS <= 1'b1; tS <= t_us; end
      if (ev_blk_tx)  begin pB <= 1'b1; tB <= t_us; end
      if (ev_blk_rx)  begin pb_rx <= 1'b1; tb_rx <= t_us; end
      if (ev_lko_tx)  begin pL <= 1'b1; tL <= t_us; end
      if (ev_lko_rx)  begin pl_rx <= 1'b1; tl_rx <= t_us; end
      if (ev_ack_rx)  begin pA <= 1'b1; tA <= t_us; end
    end
  end

  always_comb begin
    ev_push = 1'b1; ev_tag = "V"; ev_n = 3'd5;
    ev_f = {24'b0, {4'b0, w_us}, {16'b0, cfg}, {16'b0, pole}, {22'b0, prof_cur}, {23'b0, radio_ok}};
    if (pF)      begin ev_tag = "F"; ev_n = 3'd1; ev_f = {120'b0, tF}; end
    else if (pD) begin ev_tag = "D"; ev_n = 3'd5;
                       ev_f = {24'b0, {4'b0, w_us}, {23'b0, blk_seen}, {20'b0, cause}, {4'b0, dec_us}, tD}; end
    else if (pS) begin ev_tag = "S"; ev_n = 3'd3; ev_f = {72'b0, {23'b0, relay_close}, {21'b0, pstate}, tS}; end
    else if (pB) begin ev_tag = "B"; ev_n = 3'd1; ev_f = {120'b0, tB}; end
    else if (pb_rx) begin ev_tag = "b"; ev_n = 3'd1; ev_f = {120'b0, tb_rx}; end
    else if (pL) begin ev_tag = "L"; ev_n = 3'd2; ev_f = {96'b0, {20'b0, retries}, tL}; end
    else if (pl_rx) begin ev_tag = "l"; ev_n = 3'd1; ev_f = {120'b0, tl_rx}; end
    else if (pA) begin ev_tag = "A"; ev_n = 3'd4;
                       ev_f = {48'b0, {20'b0, retries}, {20'b0, ack_status}, {4'b0, ack_us}, tA}; end
    else if (pE) begin ev_tag = "E"; ev_n = 3'd4;
                       ev_f = {48'b0, {19'b0, fz_ready, fz_locked, fz_valid, fz_crc_ok, fz_src}, fuse_word,
                               {21'b0, stE}, tE}; end
    else if (!pV) ev_push = 1'b0;
  end

  chip_uart_fmt #(.CLK_HZ(CLK_HZ), .BAUD(BAUD), .DEPTH(4), .NF(NF)) u_fmt (
    .clk(clk), .rst_n(rstn), .ev_push(ev_push), .ev_tag(ev_tag), .ev_n(ev_n), .ev_f(ev_f),
    .ev_rdy(ev_rdy), .txd(uart_tx), .ovf(ev_ovf));

  logic unused_ok;
  assign unused_ok = &{1'b0, esp_tx_nc, cmd_ferr, ev_ovf, last_drop, lko_st,
                       rx_ok_cnt, last_rssi, cnt_canary, cnt_rx_err};

endmodule
