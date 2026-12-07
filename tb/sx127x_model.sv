// -----------------------------------------------------------------------------
// sx127x_model  (testbench only, not synthesisable)
// Behavioural SX1276/77/78 seen through its SPI port, DIO0 and NRESET, plus a
// shared "air" bus so several models can talk to each other.
//
// Modelled (datasheet Rev. 4 values where a time is involved):
//   - SPI slave, mode 0, address byte {wnr, addr[6:0]}, burst with auto-increment
//     (except RegFifo). Checks: SCK <= 10 MHz, NSS-to-SCK setup >= 30 ns, no access
//     while NRESET is low or within 5 ms after it rises (n_spi_viol).
//   - Separate LoRa and FSK register pages for 0x0D-0x3F; LongRangeMode is taken
//     only in Sleep (a write in another mode keeps the old bit and counts n_lrm_viol).
//   - Sleep clears the FIFO and stops the crystal; leaving Sleep costs TS_OSC 250 us.
//     TX starts TS_FS 60 us + TS_TR after the TX command (TS_TR = 5 us + 1.25 PaRamp
//     + Tbit/2 in FSK; the same without Tbit in LoRa, ASSUMED). RX is ready TS_FS +
//     TS_RE after the RX command (TS_RE 97 us at RxBw 83.3 kHz; LoRa ASSUMED 100 us).
//   - LoRa: FIFO with pointers, TX from FifoTxBaseAddr, RXCONT writes each packet at
//     the running RX pointer; RegIrqFlags RxDone/ValidHeader/PayloadCrcError/TxDone,
//     RxNbBytes, FifoRxCurrentAddr, PktRssiValue, HopChannel.CrcOnPayload. After
//     TxDone the modem returns to Standby. Time on air: Semtech formula, BW 125 kHz.
//   - FSK packet mode, variable length: TX sends FIFO[0] = L then L bytes; PacketSent
//     stays set until TX mode is left. RX pushes L + payload into the FIFO and sets
//     PayloadReady; a bad CRC never reaches the FIFO (CrcAutoClearOff = 0); RX
//     restarts when the FIFO is empty (AutoRestartRxMode = 01).
//   - DIO0 mapping 00/01/10 (LoRa RxDone/TxDone/CadDone; FSK PayloadReady/PacketSent).
//   - Air: a frame is received if this radio is in RX with the same key (modem,
//     Frf, SF/header mode or bit rate/sync) and ready for the whole frame. A second
//     matching frame during reception corrupts it (collision, no capture).
//   - FSK receive, HW-MEASURED on the Ra-02 (sim/results/hw_rx_entry_20261126_2147.md,
//     hw_rxtrig_ab_20261126_2216.md, hw_turnaround_20261126_2302.md, hw_rssi_jitter_*.md):
//     with RxTrigger 110 (PreambleDetect) RegOpMode reads 0x0C (FSRx) and RegIrqFlags1 0x18
//     (PllLock + Rssi; ModeReady = RxReady = 0) after the RX command until a frame starts, then
//     0x0D / 0xDA; frames are received in the wait state. PllLock seen by the poll 46 us after the
//     RX command (7 us after PacketSent): modelled at 40 us (5 us). With RxTrigger 000/001: ModeReady = RxReady 306 us after the RX
//     command (366 us after PacketSent). After PacketSent the receiver is deaf for 570 us (the
//     earliest preamble start measured to be caught: a bound, not a measured minimum).
//     RegRssiValue: noise -95..-107 dBm (uniform), about -46 dBm while a matching frame is on
//     air, 0x00 outside RX.
//   - brownout (pulse): registers back to reset values (radio-only brown-out).
//     force_stdby (pulse): RegOpMode mode bits to Standby, registers kept (canary test).
//     freeze_rssi (level): RegRssiValue reads a constant 0xC0 (dead receiver, canary test).
//     steady_rssi (level): in RX RegRssiValue reads a constant 0x48 (-36 dBm), frame or not: the
//     worst case of the HW-MEASURED phase-locked reads under periodic traffic (HW_FINDINGS 5).
//     drop_next (pulse): the next frame that would be received is corrupted.
//     drop_from[s] (level): every frame from source s is corrupted while it is high.
// -----------------------------------------------------------------------------
module sx127x_model #(
  parameter int         IDX      = 0,
  parameter int         N        = 2,
  parameter logic [7:0] PKT_RSSI = 8'h5A
) (
  input  logic                   nss,
  input  logic                   sck,
  input  logic                   mosi,
  output logic                   miso,
  input  logic                   nreset,
  output logic                   dio0,
  output logic                   tx_on,
  output logic [31:0]            tx_key,
  output logic [7:0]             tx_len,
  output logic [8*64-1:0]        tx_data,
  input  logic [N-1:0]           air_on,
  input  logic [N-1:0][31:0]     air_key,
  input  logic [N-1:0][7:0]      air_len,
  input  logic [N-1:0][8*64-1:0] air_data,
  input  logic                   brownout,
  input  logic                   drop_next,
  input  logic                   force_stdby,
  input  logic                   freeze_rssi,
  input  logic                   steady_rssi,
  input  logic [N-1:0]           drop_from,   // level: frames from these sources are lost
  output int                     n_lrm_viol,
  output int                     n_spi_viol,
  output int                     n_rx_ok,
  output int                     n_rx_lost
);

  localparam real TS_OSC_NS  = 250_000.0;
  localparam real TS_FS_NS   =  60_000.0;
  localparam real TS_RE_NS   = 100_000.0;
  localparam real T_RDY_NS   = 5_000_000.0;   // after NRESET release

  byte unsigned rc [0:127];                   // common registers (0x00-0x0C, 0x40-0x7F)
  byte unsigned rl [0:127];                   // LoRa page (0x0D-0x3F)
  byte unsigned rf [0:127];                   // FSK page  (0x0D-0x3F)
  byte unsigned lfifo [0:255];
  byte unsigned fq [$];
  bit  [7:0]    lirq;
  bit           fsk_sent, fsk_pr, osc_on, drop_arm, fsk_wait;
  realtime      pll_at, mr_at;
  int           mode_gen;
  realtime      osc_ready_at, rx_ready_at, reset_done_at;
  byte unsigned rx_ptr;
  bit           rx_busy, rx_bad;
  int           rx_src, rx_gen;
  byte unsigned rx_snap_len;
  logic [8*64-1:0] rx_snap;
  logic [N-1:0] air_prev;
  bit           dbg;                          // +MODEL_DEBUG prints air events

  // ---- register access ----
  function automatic bit lpage();
    return rc[1][7] && !rc[1][6];
  endfunction

  function automatic bit [2:0] mode();
    return rc[1][2:0];
  endfunction

  function automatic bit paged(int a);
    return (a >= 'h0D) && (a <= 'h3F);
  endfunction

  function automatic byte unsigned rd_raw(int a);
    if (paged(a)) return lpage() ? rl[a] : rf[a];
    return rc[a];
  endfunction

  task automatic wr_raw(int a, byte unsigned d);
    if (paged(a)) begin
      if (lpage()) rl[a] = d; else rf[a] = d;
    end else begin
      rc[a] = d;
    end
  endtask

  task automatic upd_dio0();
    bit [1:0] m;
    m = rc['h40][7:6];
    if (rc[1][7]) dio0 = (m == 2'b00) ? lirq[6] : (m == 2'b01) ? lirq[3] : (m == 2'b10) ? lirq[2] : 1'b0;
    else          dio0 = (m == 2'b00) ? ((mode() == 3'd3) ? fsk_sent : fsk_pr) : 1'b0;
  endtask

  task automatic reset_regs();
    for (int i = 0; i < 128; i++) begin rc[i] = 8'h00; rl[i] = 8'h00; rf[i] = 8'h00; end
    for (int i = 0; i < 256; i++) lfifo[i] = 8'h00;
    rc[1] = 8'h09; rc[2] = 8'h1A; rc[3] = 8'h0B; rc[4] = 8'h00; rc[5] = 8'h52;
    rc[6] = 8'h6C; rc[7] = 8'h80; rc[8] = 8'h00; rc[9] = 8'h4F; rc[10] = 8'h09;
    rc[11] = 8'h2B; rc[12] = 8'h20; rc['h42] = 8'h12;
    rl['h0E] = 8'h80; rl['h1D] = 8'h72; rl['h1E] = 8'h70; rl['h21] = 8'h08; rl['h22] = 8'h01;
    rl['h23] = 8'hFF; rl['h31] = 8'hC3; rl['h37] = 8'h0A; rl['h39] = 8'h12;
    rf['h12] = 8'h15; rf['h1F] = 8'h40; rf['h26] = 8'h03; rf['h27] = 8'h93; rf['h28] = 8'h01;
    rf['h29] = 8'h01; rf['h2A] = 8'h01; rf['h30] = 8'h90; rf['h31] = 8'h40; rf['h32] = 8'h40;
    rf['h35] = 8'h0F;
    fq.delete();
    lirq = 8'h00; fsk_sent = 1'b0; fsk_pr = 1'b0; osc_on = 1'b1; fsk_wait = 1'b0;
    pll_at = $realtime; mr_at = $realtime;
    osc_ready_at = $realtime; rx_ready_at = $realtime;
    mode_gen++;
    rx_busy = 1'b0; tx_on = 1'b0;
    upd_dio0();
  endtask

  // value seen by a read (no side effect; FIFO pops are committed separately)
  function automatic byte unsigned peek(int a);
    if (a == 0) return lpage() ? lfifo[rl['h0D]] : ((fq.size() != 0) ? fq[0] : 8'h00);
    if (lpage() && a == 'h12) return lirq;
    if (!rc[1][7] && a == 1 && mode() == 3'd5 && fsk_wait) return {rc[1][7:3], 3'b100};   // FSRx
    if (!lpage() && a == 'h3E) begin                         // ModeReady, RxReady, TxReady, PllLock, Rssi
      if (mode() == 3'd5 && fsk_wait) return {3'b000, $realtime >= pll_at, 4'b1000};
      if (mode() == 3'd5 && rf['h0D][2:0] == 3'b110) return 8'hDA;
      if (mode() == 3'd5) return {{2{$realtime >= mr_at}}, 1'b0, $realtime >= pll_at, 4'b1000};
      return {1'b1, 1'b0, mode() == 3'd3, mode() >= 3'd2, 4'b0000};
    end
    if (!lpage() && a == 'h11) begin                         // RssiValue
      if (freeze_rssi) return 8'hC0;
      if (mode() != 3'd5) return 8'h00;
      if (steady_rssi) return 8'h48;
      for (int t = 0; t < N; t++)
        if (t != IDX && air_on[t] && air_key[t] == cur_key()) return 8'(8'h5A + $urandom_range(0, 4));
      return 8'(8'hBE + $urandom_range(0, 24));
    end
    if (!lpage() && a == 'h3F) return {1'b0, fq.size() == 0, 2'b00, fsk_sent, fsk_pr, fsk_pr, 1'b0};
    return rd_raw(a);
  endfunction

  task automatic fifo_pop();
    if (lpage()) begin
      rl['h0D] = rl['h0D] + 8'd1;
    end else if (fq.size() != 0) begin
      void'(fq.pop_front());
      if (fq.size() == 0 && fsk_pr) begin
        fsk_pr = 1'b0;
        rx_ready_at = $realtime + TS_RE_NS;                  // automatic RX restart
      end
    end
    upd_dio0();
  endtask

  // ---- time on air ----
  function automatic real lora_toa_ns(int pl);
    int  sf, ih, crc, cr, de, npre, npl;
    real tsym, num, den;
    sf   = rl['h1E][7:4]; ih = rl['h1D][0]; crc = rl['h1E][2]; cr = rl['h1D][3:1];
    de   = rl['h26][3];   npre = {rl['h20], rl['h21]};
    tsym = (2.0 ** sf) / 125.0e3;
    num  = 8 * pl - 4 * sf + 28 + 16 * crc - 20 * ih;
    den  = 4 * (sf - 2 * de);
    npl  = 8 + (($ceil(num / den) * (cr + 4) > 0) ? $rtoi($ceil(num / den)) * (cr + 4) : 0);
    return ((npre + 4.25) * tsym + npl * tsym) * 1.0e9;
  endfunction

  function automatic real fsk_tbit_ns();
    return ({rc[2], rc[3]} * 1.0e9) / 32.0e6;
  endfunction

  function automatic real fsk_toa_ns(int l);
    int nbytes;
    nbytes = {rf['h25], rf['h26]} + (rf['h27][4] ? rf['h27][2:0] + 1 : 0) + (rf['h30][7] ? 1 : 0) +
             l + (rf['h30][4] ? 2 : 0);
    return nbytes * 8 * fsk_tbit_ns();
  endfunction

  function automatic real ts_tr_ns(bit lora);
    real ramp;
    ramp = 40_000.0;                                          // PaRamp 0x09
    return 5_000.0 + 1.25 * ramp + (lora ? 0.0 : 0.5 * fsk_tbit_ns());
  endfunction

  function automatic logic [31:0] cur_key();
    logic [23:0] f;
    f = {rc[6], rc[7], rc[8]};
    if (rc[1][7]) return {1'b1, 1'b0, f, rl['h1E][7:4], rl['h1D][0], 1'b0};
    return {1'b0, 1'b0, f, rc[3][2:0] ^ rf['h28][2:0], rf['h29][2:0]};
  endfunction

  // ---- transmit ----
  task automatic start_tx();
    int              g;
    bit              lora;
    byte unsigned    l;
    logic [8*64-1:0] d;
    realtime         t0, dur;
    g = mode_gen; lora = rc[1][7]; d = '0;
    if (lora) begin
      l = rl['h22];
      for (int k = 0; k < l && k < 64; k++) d[8*k +: 8] = lfifo[(rl['h0E] + k) % 256];
      dur = lora_toa_ns(l);
    end else begin
      l = (fq.size() != 0) ? fq[0] : 8'd0;
      if (fq.size() < l + 1) n_spi_viol++;                   // FIFO underrun
      for (int k = 0; k < l && k < 64; k++) d[8*k +: 8] = (k + 1 < fq.size()) ? fq[k + 1] : 8'h00;
      fq.delete();
      dur = fsk_toa_ns(l);
    end
    t0 = ((osc_ready_at > $realtime) ? osc_ready_at : $realtime) + TS_FS_NS + ts_tr_ns(lora);
    fork
      begin
        #(t0 - $realtime);
        if (dbg) $display("MODEL %0d: TX start check at %0.3f ms, gen %0d/%0d, len %0d", IDX, $realtime / 1.0e6, mode_gen, g, l);
        if (mode_gen == g) begin
          tx_key = cur_key(); tx_len = l; tx_data = d; tx_on = 1'b1;
          #(dur);
          if (mode_gen == g) begin
            tx_on = 1'b0;
            if (lora) begin
              lirq[3] = 1'b1;
              rc[1][2:0] = 3'd1;                              // back to Standby
            end else begin
              fsk_sent = 1'b1;
            end
            upd_dio0();
          end
        end
      end
    join_none
  endtask

  // ---- RegOpMode ----
  task automatic op_write(byte unsigned d);
    bit [2:0] cm, nm;
    cm = mode(); nm = d[2:0];
    if (d[7] != rc[1][7]) begin
      if (cm != 3'd0) begin
        n_lrm_viol++;
        d[7] = rc[1][7];
      end else begin
        fq.delete(); lirq = 8'h00;
      end
    end
    if (cm == 3'd3 && nm != 3'd3) begin fsk_sent = 1'b0; tx_on = 1'b0; end
    if (nm != cm || d[7] != rc[1][7]) mode_gen++;
    rc[1] = d;
    if (nm == 3'd0) begin
      osc_on = 1'b0; fq.delete(); fsk_pr = 1'b0;
      for (int i = 0; i < 256; i++) lfifo[i] = 8'h00;
    end else if (!osc_on) begin
      osc_on = 1'b1; osc_ready_at = $realtime + TS_OSC_NS;
    end
    if (nm == 3'd5 && cm != 3'd5) begin
      rx_ready_at = ((osc_ready_at > $realtime) ? osc_ready_at : $realtime) + TS_FS_NS + TS_RE_NS;
      rx_ptr = rl['h0F];
      if (!d[7]) begin                                       // FSK: HW-MEASURED entry behaviour
        fsk_wait = (rf['h0D][2:0] == 3'b110);
        pll_at   = $realtime + ((cm == 3'd3) ? 5_000.0 : 40_000.0);   // seen by the 7 us / 46 us poll
        mr_at    = $realtime + ((cm == 3'd3) ? 366_000.0 : 306_000.0);
        if (cm == 3'd3) rx_ready_at = $realtime + 570_000.0;
      end
    end
    if (nm != 3'd5) fsk_wait = 1'b0;
    if (nm == 3'd3 && cm != 3'd3) start_tx();
    upd_dio0();
  endtask

  task automatic reg_write(int a, byte unsigned d);
    if (a == 0) begin
      if (lpage()) begin
        lfifo[rl['h0D]] = d; rl['h0D] = rl['h0D] + 8'd1;
      end else if (fq.size() < 64) begin
        fq.push_back(d);
      end
    end else if (a == 1) begin
      op_write(d);
    end else if (lpage() && a == 'h12) begin
      lirq = lirq & ~d;
    end else if ((!lpage() && (a == 'h3E || a == 'h3F)) || a == 'h42) begin
      // flags / version: read-only here
    end else begin
      wr_raw(a, d);
    end
    upd_dio0();
  endtask

  // ---- SPI slave ----
  int           bitc, obit, addr;
  bit           first, wnr;
  byte unsigned in_sh, out_sh;
  realtime      t_nss_fall, t_last_rise;

  always @(negedge nss) begin
    bitc = 0; first = 1'b1; obit = -1; t_nss_fall = $realtime; t_last_rise = -1.0;
    if (!nreset || $realtime < reset_done_at) n_spi_viol++;
  end
  always @(posedge nss) miso = 1'b0;

  always @(posedge sck) begin
    if (!nss) begin
      if (t_last_rise >= 0.0 && ($realtime - t_last_rise) < 99.0) n_spi_viol++;
      if (bitc == 0 && ($realtime - t_nss_fall) < 30.0) n_spi_viol++;
      t_last_rise = $realtime;
      if (!first && !wnr && (bitc % 8 == 0) && addr == 0) fifo_pop();
      in_sh = {in_sh[6:0], mosi};
      bitc++;
      if (bitc % 8 == 0) begin
        if (first) begin
          first = 1'b0; wnr = in_sh[7]; addr = in_sh[6:0];
          if (!wnr) out_sh = peek(addr);
        end else begin
          if (wnr) reg_write(addr, in_sh);
          if (addr != 0) addr = (addr + 1) & 'h7F;
          if (!wnr) out_sh = peek(addr);
        end
      end
    end
  end

  always @(negedge sck) begin
    if (!nss) begin
      if (bitc % 8 == 0 && bitc > 0) begin
        miso = out_sh[7]; obit = 6;
      end else if (obit >= 0) begin
        miso = out_sh[obit]; obit--;
      end
    end
  end

  // ---- reception from the air ----
  task automatic on_start(int s);
    bit match;
    if (dbg) $display("MODEL %0d: start from %0d at %0.3f ms, busy %0d", IDX, s, $realtime / 1.0e6, rx_busy);
    match = (air_key[s] == cur_key());
    if (rx_busy) begin
      if (match) rx_bad = 1'b1;                              // collision
      return;
    end
    if (!match) begin
      if (dbg) $display("MODEL %0d: frame from %0d ignored, key %08h vs mine %08h", IDX, s, air_key[s], cur_key());
      return;
    end
    if (mode() != 3'd5 || $realtime < rx_ready_at || (!rc[1][7] && fsk_pr)) begin
      if (dbg) $display("MODEL %0d: frame from %0d missed at %0.3f ms (mode %0d, ready at %0.3f ms, fifo %0d)",
                        IDX, s, $realtime / 1.0e6, mode(), rx_ready_at / 1.0e6, fsk_pr);
      n_rx_lost++;                                           // not listening / not ready / FIFO full
      return;
    end
    rx_busy = 1'b1; rx_bad = drop_arm || drop_from[s]; drop_arm = 1'b0; fsk_wait = 1'b0;
    rx_src = s; rx_gen = mode_gen; rx_snap_len = air_len[s]; rx_snap = air_data[s];
  endtask

  task automatic on_end(int s);
    byte unsigned l;
    if (!rx_busy || s != rx_src) return;
    rx_busy = 1'b0;
    if (mode_gen != rx_gen || mode() != 3'd5) begin
      n_rx_lost++;
      return;
    end
    if (rc[1][7]) begin
      l = rl['h1D][0] ? rl['h22] : rx_snap_len;
      if (rl['h1D][0] && l != rx_snap_len) rx_bad = 1'b1;
      rl['h10] = rx_ptr;
      for (int k = 0; k < l; k++) lfifo[(rx_ptr + k) % 256] = rx_snap[8*k +: 8];
      rx_ptr = rx_ptr + l;
      rl['h13] = l; rl['h1A] = PKT_RSSI; rl['h19] = 8'h28; rl['h1C] = 8'h40;
      lirq[6] = 1'b1; lirq[4] = 1'b1;
      if (rx_bad) begin lirq[5] = 1'b1; n_rx_lost++; end
      else n_rx_ok++;
    end else begin
      if (rx_bad || rx_snap_len > rf['h32]) begin
        n_rx_lost++;
        return;
      end
      fq.push_back(rx_snap_len);
      for (int k = 0; k < rx_snap_len; k++) fq.push_back(rx_snap[8*k +: 8]);
      fsk_pr = 1'b1;
      n_rx_ok++;
    end
    upd_dio0();
  endtask

  always @(air_on) begin
    for (int s = 0; s < N; s++) begin
      if (s != IDX) begin
        if (!air_on[s] && air_prev[s]) on_end(s);
        if (air_on[s] && !air_prev[s]) on_start(s);
      end
    end
    air_prev = air_on;
  end

  always @(posedge drop_next) drop_arm = 1'b1;
  always @(posedge brownout) reset_regs();
  always @(posedge force_stdby) begin
    rc[1][2:0] = 3'b001; fsk_wait = 1'b0; mode_gen++; rx_busy = 1'b0; tx_on = 1'b0; upd_dio0();
  end
  always @(negedge nreset) reset_regs();
  always @(posedge nreset) reset_done_at = $realtime + T_RDY_NS;

  initial begin
    dbg = $test$plusargs("MODEL_DEBUG");
    n_lrm_viol = 0; n_spi_viol = 0; n_rx_ok = 0; n_rx_lost = 0;
    mode_gen = 0; drop_arm = 1'b0; air_prev = '0;
    miso = 1'b0; dio0 = 1'b0; tx_on = 1'b0; tx_key = '0; tx_len = '0; tx_data = '0;
    reset_done_at = T_RDY_NS;
    reset_regs();
  end

endmodule
