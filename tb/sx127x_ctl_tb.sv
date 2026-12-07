// -----------------------------------------------------------------------------
// sx127x_ctl_tb
// Two sx127x_ctl instances, each with a behavioural radio (sx127x_model), on one
// shared air bus. Frames are the v0.2 vectors (model/pkt_vectors.hex). Checks:
//   T1 reset, RegVersion 0x12, boot into PROF_SF7
//   T2 LoRa SF7: LOCKOUT (8 B) A->B, METER_RPT (19 B) B->A, bytes and latency
//   T3 switch to FSK on both (through Sleep), switch time
//   T4 FSK: BLOCK (3 B) A->B, LOCKOUT (8 B) B->A, latency
//   T5 profile mismatch (A FSK, B SF7): nothing received
//   T6 SF6 implicit: BLOCK A->B; then FSK again (LoRa -> FSK through Sleep)
//   T7 radio brown-out on B: canary detects it, B re-initialises into FSK, link works
//   T8 one frame lost on air (drop_next): no rx_done; the next frame is received
//   T9 debug register read port (RegVersion, RegPaConfig, FSK RegBitrateMsb, FIFO address blocked)
//   T10 measurement mode on A: FSK RX entry via Standby, after PacketSent, LoRa -> FSK via Sleep:
//       one meas_rec each; as measured on hardware (RxTrigger 110, no traffic) the radio stays in
//       the wait state (RegOpMode 0C, IrqFlags1 18, PllLock only): timeout, no register loss
//   T11 canary on B (FSK): (a) RegOpMode forced to Standby -> RX re-sent, no re-init;
//       (b) RSSI frozen with hold_reinit = 1 -> RX re-sent repeatedly, re-init deferred, then
//       re-init once hold is released; (c) brown-out while hold_reinit = 1 -> re-init at once;
//       the link works after each; no FSK TX Standby re-writes in the model
//   Every transfer also checks the TX diagnostics: IrqFlags bit 3 (TxDone / PacketSent) set when
//   DIO0 rose, RegOpMode = Standby (LoRa, automatic) or TX (FSK, until the RTL leaves TX).
//   Model checks at the end: LongRangeMode only written in Sleep, SPI timing.
// Latency = tx_go at the sender to rx_done at the receiver. It must lie between the
// MODEL time on air and that plus 1 ms (radio start-up and SPI). RTL-SIM numbers
// are written to $RES_DIR/sx127x_ctl_tb.txt.
// -----------------------------------------------------------------------------
module sx127x_ctl_tb;

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam int N = 2;
  localparam int A = 0, B = 1;

  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;                                       // 100 MHz

  // air bus
  wire [N-1:0]           air_on;
  wire [N-1:0][31:0]     air_key;
  wire [N-1:0][7:0]      air_len;
  wire [N-1:0][8*64-1:0] air_data;

  // per-node host signals
  logic [1:0] prof_req [N];
  logic       prof_go  [N];
  logic [1:0] prof_cur [N];
  logic       tx_go    [N];
  logic [5:0] tx_len   [N];
  logic [5:0] tx_idx   [N];
  logic [7:0] tx_byte  [N];
  logic       tx_done  [N], tx_err [N];
  logic       rx_bvalid[N], rx_done [N];
  logic [5:0] rx_bidx  [N], rx_len  [N];
  logic [7:0] rx_bdata [N], rx_rssi [N];
  logic       ready    [N], init_ok [N], evt_canary [N];
  logic [7:0] version  [N], cnt_canary [N], cnt_rx_err [N], cnt_tx_err [N];
  logic       brownout [N], drop_next [N];
  logic [7:0] tx_irq [N], tx_opm [N], dbg_data [N];
  logic         meas_on [N], meas_valid [N], cn_log [N];
  logic [143:0] meas_rec [N], mrec [N];
  logic [15:0]  cn_val [N];
  logic         cn_fail [N];
  logic [47:0]  cn_frec [N];
  int           mcnt [N], ncnt [N];
  logic         hold [N], fstb [N], frz [N], stdy [N];
  logic [7:0]   cnt_rearm [N], cnt_txsb [N];
  logic [17:0] tx_us [N];
  logic       dbg_go [N], dbg_done [N];
  logic [6:0] dbg_addr [N];
  int         n_lrm_viol [N], n_spi_viol [N], n_rx_ok [N], n_rx_lost [N];

  logic [7:0] frame [N][64];
  logic [7:0] rxbuf [N][64];
  int         rx_cnt [N];
  realtime    t_rx_done [N], t_tx_done [N];

  for (genvar i = 0; i < N; i++) begin : g_node
    wire nreset, nss, sck, mosi, miso, dio0;
    assign tx_byte[i] = frame[i][tx_idx[i]];

    sx127x_ctl #(.T_CANARY_US(2000)) u_ctl (
      .clk(clk), .rst_n(rst_n),
      .sx_nreset(nreset), .sx_nss(nss), .sx_sck(sck), .sx_mosi(mosi), .sx_miso(miso), .sx_dio0(dio0),
      .prof_req(prof_req[i]), .prof_go(prof_go[i]), .chan(2'd0), .prof_cur(prof_cur[i]),
      .tx_go(tx_go[i]), .tx_len(tx_len[i]), .tx_idx(tx_idx[i]), .tx_byte(tx_byte[i]),
      .tx_done(tx_done[i]), .tx_err(tx_err[i]),
      .tx_irq(tx_irq[i]), .tx_opm(tx_opm[i]), .tx_us(tx_us[i]),
      .dbg_go(dbg_go[i]), .dbg_addr(dbg_addr[i]), .dbg_done(dbg_done[i]), .dbg_data(dbg_data[i]),
      .rx_bvalid(rx_bvalid[i]), .rx_bidx(rx_bidx[i]), .rx_bdata(rx_bdata[i]),
      .rx_done(rx_done[i]), .rx_len(rx_len[i]), .rx_rssi(rx_rssi[i]),
      .ready(ready[i]), .init_ok(init_ok[i]), .version(version[i]),
      .evt_canary(evt_canary[i]), .cnt_canary(cnt_canary[i]),
      .cnt_rx_err(cnt_rx_err[i]), .cnt_tx_err(cnt_tx_err[i]),
      .hold_reinit(hold[i]), .cnt_rearm(cnt_rearm[i]), .cnt_txsb(cnt_txsb[i]),
      .meas_on(meas_on[i]), .meas_rxcfg(2'd0), .meas_txsb(1'b0), .meas_valid(meas_valid[i]), .meas_rec(meas_rec[i]),
      .cn_log(cn_log[i]), .cn_val(cn_val[i]),
      .cn_fail(cn_fail[i]), .cn_frec(cn_frec[i])
    );
    initial begin meas_on[i] = 1'b0; hold[i] = 1'b0; fstb[i] = 1'b0; frz[i] = 1'b0; stdy[i] = 1'b0; mcnt[i] = 0; ncnt[i] = 0; end
    always @(posedge clk) begin
      if (meas_valid[i]) begin
        mrec[i] <= meas_rec[i]; mcnt[i] <= mcnt[i] + 1;
        if ($test$plusargs("MEAS_DEBUG")) $display("MEAS node %0d t %0.3f ms case %0d flags %02h", i, $realtime / 1.0e6, meas_rec[i][9:8], meas_rec[i][7:0]);
      end
      if (cn_log[i]) ncnt[i] <= ncnt[i] + 1;
    end

    sx127x_model #(.IDX(i), .N(N)) u_rad (
      .nss(nss), .sck(sck), .mosi(mosi), .miso(miso), .nreset(nreset), .dio0(dio0),
      .tx_on(air_on[i]), .tx_key(air_key[i]), .tx_len(air_len[i]), .tx_data(air_data[i]),
      .air_on(air_on), .air_key(air_key), .air_len(air_len), .air_data(air_data),
      .brownout(brownout[i]), .drop_next(drop_next[i]), .force_stdby(fstb[i]), .freeze_rssi(frz[i]), .steady_rssi(stdy[i]),
      .drop_from('0),
      .n_lrm_viol(n_lrm_viol[i]), .n_spi_viol(n_spi_viol[i]),
      .n_rx_ok(n_rx_ok[i]), .n_rx_lost(n_rx_lost[i])
    );

    always @(posedge clk) begin
      if (rx_bvalid[i]) rxbuf[i][rx_bidx[i]] <= rx_bdata[i];
      if (rx_done[i]) begin
        rx_cnt[i]    <= rx_cnt[i] + 1;
        t_rx_done[i] <= $realtime;
      end
      if (tx_done[i]) t_tx_done[i] <= $realtime;
    end
  end

  // ---- vectors ----
  logic [7:0] vmem [0:1023];
  int         voff [32], vlen [32], n_vec;
  localparam int V_BLOCK = 0, V_LOCKOUT = 1, V_METER = 14;

  // ---- bookkeeping ----
  int  errors = 0;
  int  fres;
  string vec_dir, res_dir;

  task automatic fail(string msg);
    errors++;
    $display("FAIL-CHECK %s (t = %0.3f ms)", msg, $realtime / 1.0e6);
  endtask

  task automatic wait_ready(int i, realtime tmo_ns);
    realtime t0;
    t0 = $realtime;
    if (meas_on[i] && tmo_ns < 300.0e6) tmo_ns = 300.0e6;   // measurement mode polls up to 200 ms
    while (!ready[i] && ($realtime - t0) < tmo_ns) @(posedge clk);
    if (!ready[i]) fail($sformatf("node %0d not ready after %0.1f ms", i, tmo_ns / 1.0e6));
  endtask

  task automatic do_switch(int i, logic [1:0] p, output realtime dt);
    realtime t0;
    @(posedge clk);
    prof_req[i] <= p; prof_go[i] <= 1'b1;
    @(posedge clk);
    prof_go[i] <= 1'b0;
    t0 = $realtime;
    @(posedge clk);
    wait_ready(i, 5.0e6);
    dt = $realtime - t0;
    if (prof_cur[i] != p) fail($sformatf("node %0d profile %0d, expected %0d", i, prof_cur[i], p));
  endtask

  task automatic load(int i, int v);
    for (int k = 0; k < vlen[v]; k++) frame[i][k] = vmem[voff[v] + k];
  endtask

  // send vector v from node s; if expect_rx, node d must receive it within tmo
  task automatic xfer(int s, int d, int v, bit expect_rx, realtime toa_ns, string tag,
                      output realtime lat);
    realtime t0;
    int      c0;
    load(s, v);
    wait_ready(s, 5.0e6);
    #(1_000_000);                  // >= 1 ms after the last frame: the model receiver is deaf for 570 us after its own TX
    c0 = rx_cnt[d];
    @(posedge clk);
    tx_len[s] <= 6'(vlen[v]); tx_go[s] <= 1'b1;
    @(posedge clk);
    tx_go[s] <= 1'b0;
    t0 = $realtime;
    while (rx_cnt[d] == c0 && ($realtime - t0) < (toa_ns + 20.0e6)) @(posedge clk);
    lat = $realtime - t0;
    if (!expect_rx) begin
      if (rx_cnt[d] != c0) fail($sformatf("%s: frame received, none expected", tag));
      return;
    end
    if (rx_cnt[d] == c0) begin
      fail($sformatf("%s: no frame received", tag));
      return;
    end
    @(posedge clk);
    if (rx_len[d] != 6'(vlen[v])) fail($sformatf("%s: length %0d, expected %0d", tag, rx_len[d], vlen[v]));
    for (int k = 0; k < vlen[v]; k++)
      if (rxbuf[d][k] !== vmem[voff[v] + k])
        fail($sformatf("%s: byte %0d = %02h, expected %02h", tag, k, rxbuf[d][k], vmem[voff[v] + k]));
    wait_ready(s, 5.0e6);
    if (!tx_irq[s][3]) fail($sformatf("%s: IrqFlags %02h at DIO0, bit 3 (TxDone/PacketSent) not set", tag, tx_irq[s]));
    if (tx_opm[s] != ((prof_cur[s] == PROF_FSK) ? 8'h0B : 8'h89))
      fail($sformatf("%s: RegOpMode %02h at DIO0", tag, tx_opm[s]));
    if (tx_us[s] * 1.0e3 < toa_ns || tx_us[s] * 1.0e3 > toa_ns + 0.5e6)
      fail($sformatf("%s: tx_us %0d outside [ToA, ToA + 0.5 ms]", tag, tx_us[s]));
    if (lat < toa_ns || lat > toa_ns + 1.0e6)
      fail($sformatf("%s: latency %0.3f ms outside [ToA, ToA + 1 ms], ToA %0.3f ms", tag, lat / 1.0e6, toa_ns / 1.0e6));
    $fdisplay(fres, "RTL-SIM %-28s tx_go->rx_done %8.3f ms | TX cmd->DIO0 %8.3f ms | MODEL time on air %8.3f ms | IrqFlags %02h OpMode %02h",
              tag, lat / 1.0e6, tx_us[s] / 1.0e3, toa_ns / 1.0e6, tx_irq[s], tx_opm[s]);
    wait_ready(s, 5.0e6);
  endtask

  // sim-time watchdog: ends the run with $fatal (counted as a failure by run_xsim.sh); +WATCHDOG_S=<s> overrides
  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 3_000_000_000.0 / 1.0e9;
    #(wd_s * 1.0e9);
    $fatal(1, "sx127x_ctl_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    realtime lat, dt;
    int      o;
    for (int i = 0; i < N; i++) begin
      prof_req[i] = PROF_SF7; prof_go[i] = 1'b0; tx_go[i] = 1'b0; tx_len[i] = '0;
      brownout[i] = 1'b0; drop_next[i] = 1'b0; rx_cnt[i] = 0;
      dbg_go[i] = 1'b0; dbg_addr[i] = '0;
      for (int k = 0; k < 64; k++) begin frame[i][k] = 8'h00; rxbuf[i][k] = 8'h00; end
    end
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../model";
    if (!$value$plusargs("RES_DIR=%s", res_dir)) res_dir = ".";
    for (int k = 0; k < 1024; k++) vmem[k] = 8'h00;
    $readmemh({vec_dir, "/pkt_vectors.hex"}, vmem);
    o = 0; n_vec = 0;
    while (n_vec < 32 && vmem[o] != 8'h00 && vmem[o] !== 8'hxx) begin
      vlen[n_vec] = vmem[o]; voff[n_vec] = o + 1; o = o + 1 + vmem[o]; n_vec++;
    end
    if (n_vec < 15 || vlen[V_BLOCK] != 3 || vlen[V_LOCKOUT] != 8 || vlen[V_METER] != 19)
      fail($sformatf("vector file: %0d vectors, lengths %0d/%0d/%0d", n_vec, vlen[V_BLOCK], vlen[V_LOCKOUT], vlen[V_METER]));
    fres = $fopen({res_dir, "/sx127x_ctl_tb.txt"}, "w");
    $fdisplay(fres, "# sx127x_ctl_tb results (RTL-SIM: RTL controller + behavioural SX127x model, datasheet start-up times)");
    $fdisplay(fres, "# clk 100 MHz, SCK 5 MHz, vectors from model/pkt_vectors.hex (v0.2 format)");

    repeat (20) @(posedge clk);
    rst_n = 1'b1;

    // T1
    wait_ready(A, 20.0e6); wait_ready(B, 20.0e6);
    for (int i = 0; i < N; i++) begin
      if (version[i] != 8'h12 || !init_ok[i]) fail($sformatf("node %0d version %02h", i, version[i]));
      if (prof_cur[i] != PROF_SF7) fail($sformatf("node %0d boot profile %0d", i, prof_cur[i]));
    end
    $fdisplay(fres, "RTL-SIM reset -> ready (NRESET 200 us + 6 ms wait + init)  %8.3f ms", $realtime / 1.0e6);

    // T2
    xfer(A, B, V_LOCKOUT, 1'b1, TOA_8B_US * 1.0e3, "SF7 LOCKOUT 8B A->B", lat);
    xfer(B, A, V_METER,   1'b1, TOA_19B_US * 1.0e3, "SF7 METER_RPT 19B B->A", lat);

    // T3
    do_switch(A, PROF_FSK, dt);
    $fdisplay(fres, "RTL-SIM profile switch SF7 -> FSK (via Sleep)          %8.3f ms", dt / 1.0e6);
    do_switch(B, PROF_FSK, dt);

    // T4
    xfer(A, B, V_BLOCK,   1'b1, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK 3B A->B", lat);
    xfer(B, A, V_LOCKOUT, 1'b1, TOA_FSK_8B_US * 1.0e3,    "FSK LOCKOUT 8B B->A", lat);

    // T5
    do_switch(B, PROF_SF7, dt);
    xfer(A, B, V_BLOCK, 1'b0, TOA_FSK_BLOCK_US * 1.0e3, "mismatch FSK A -> SF7 B", lat);

    // T6
    do_switch(A, PROF_SF6, dt);
    $fdisplay(fres, "RTL-SIM profile switch FSK -> SF6 (via Sleep)          %8.3f ms", dt / 1.0e6);
    do_switch(B, PROF_SF6, dt);
    $fdisplay(fres, "RTL-SIM profile switch SF7 -> SF6 (Standby, no Sleep)  %8.3f ms", dt / 1.0e6);
    xfer(A, B, V_BLOCK, 1'b1, TOA_BLOCK_US * 1.0e3, "SF6 BLOCK 3B A->B", lat);
    do_switch(A, PROF_FSK, dt);
    do_switch(B, PROF_FSK, dt);
    $fdisplay(fres, "RTL-SIM profile switch SF6 -> FSK (via Sleep)          %8.3f ms", dt / 1.0e6);

    // T7
    @(posedge clk); brownout[B] = 1'b1; @(posedge clk); brownout[B] = 1'b0;
    dt = $realtime;
    while (cnt_canary[B] == 8'd0 && ($realtime - dt) < 10.0e6) @(posedge clk);
    if (cnt_canary[B] != 8'd1) fail($sformatf("canary count %0d after brown-out", cnt_canary[B]));
    $fdisplay(fres, "RTL-SIM radio brown-out -> canary mismatch detected    %8.3f ms (period 2 ms in this TB)", ($realtime - dt) / 1.0e6);
    @(posedge clk);
    wait_ready(B, 20.0e6);
    if (prof_cur[B] != PROF_FSK) fail("profile not restored after canary re-init");
    $fdisplay(fres, "RTL-SIM radio brown-out -> back in FSK RX              %8.3f ms", ($realtime - dt) / 1.0e6);
    xfer(A, B, V_LOCKOUT, 1'b1, TOA_FSK_8B_US * 1.0e3, "FSK LOCKOUT after re-init", lat);

    // T8
    @(posedge clk); drop_next[B] = 1'b1; @(posedge clk); drop_next[B] = 1'b0;
    xfer(A, B, V_BLOCK, 1'b0, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK lost on air", lat);
    xfer(A, B, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK after loss", lat);

    // T9 debug register reads (node A is in FSK here)
    begin
      logic [6:0] ra [4];
      logic [7:0] rv [4];
      ra = '{7'h42, 7'h09, 7'h02, 7'h00};
      rv = '{8'h12, 8'h80, PK_BITRATE_MSB, 8'h00};
      for (int k = 0; k < 4; k++) begin
        wait_ready(A, 5.0e6);
        @(posedge clk); dbg_addr[A] <= ra[k]; dbg_go[A] <= 1'b1;
        @(posedge clk); dbg_go[A] <= 1'b0;
        while (!dbg_done[A]) @(posedge clk);
        if (dbg_data[A] != rv[k]) fail($sformatf("debug read %02h = %02h, expected %02h", ra[k], dbg_data[A], rv[k]));
      end
    end

    // T10 measurement mode on A (FSK): Standby entry, entry after PacketSent, LoRa -> FSK entry
    begin
      int m0;
      logic [1:0] exp_case [3];
      string      nm [3];
      exp_case = '{2'd2, 2'd1, 2'd0};
      nm = '{"via Standby", "after PacketSent", "LoRa->FSK via Sleep"};
      meas_on[A] = 1'b1;
      for (int k = 0; k < 3; k++) begin
        m0 = mcnt[A];
        if (k == 0) do_switch(A, PROF_FSK, dt);
        if (k == 1) xfer(A, B, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK, A in measurement mode", lat);
        if (k == 2) begin do_switch(A, PROF_SF7, dt); do_switch(A, PROF_FSK, dt); end
        wait_ready(A, 300.0e6);
        repeat (3) @(posedge clk);                            // the record is counted one clock later
        if (mcnt[A] != m0 + 1) fail($sformatf("T10 %s: %0d measurement records, expected 1", nm[k], mcnt[A] - m0));
        else begin
          if (mrec[A][9:8] != exp_case[k]) fail($sformatf("T10 %s: case %0d", nm[k], mrec[A][9:8]));
          if (mrec[A][7:0] != 8'h22) fail($sformatf("T10 %s: flags %02h, expected 22", nm[k], mrec[A][7:0]));
          if (mrec[A][143:128] != 16'h0C18) fail($sformatf("T10 %s: OpMode/IrqFlags1 %04h, expected 0C18", nm[k], mrec[A][143:128]));
          if (mrec[A][41:24] > ((k == 1) ? 18'd40 : 18'd90)) fail($sformatf("T10 %s: PllLock at %0d us", nm[k], mrec[A][41:24]));
          if (mrec[A][23:16] != PK_BITRATE_MSB || mrec[A][127:120] != 8'h80) fail("T10: PaConfig / BitrateMsb read-back");
          if (mrec[A][89:72] != 18'h3FFFF || mrec[A][65:48] != 18'h3FFFF) fail($sformatf("T10 %s: ModeReady/RxReady seen", nm[k]));
          if (mrec[A][113:96] != 18'h3FFFF) fail("T10: ImageCalRunning seen in the model");
          $fdisplay(fres, "RTL-SIM meas mode FSK RX entry %-20s PllLock %0d us, ModeReady %0d us, RxReady %0d us",
                    nm[k], mrec[A][41:24], mrec[A][65:48], mrec[A][89:72]);
        end
      end
      meas_on[A] = 1'b0;
      if (ncnt[A] != 0) fail($sformatf("T10: %0d canary mismatches logged", ncnt[A]));
    end

    // T11 canary rules on B (FSK, canary period 2 ms in this TB)
    begin
      logic [7:0] c0, r0;
      // (a) mode wrong, registers kept: RX re-sent, no re-init
      wait_ready(B, 5.0e6);
      c0 = cnt_canary[B]; r0 = cnt_rearm[B];
      @(posedge clk); fstb[B] = 1'b1; @(posedge clk); fstb[B] = 1'b0;
      #(6_000_000);
      if (cnt_rearm[B] != r0 + 8'd1 || cnt_canary[B] != c0)
        fail($sformatf("T11a: re-sends %0d -> %0d, re-inits %0d -> %0d", r0, cnt_rearm[B], c0, cnt_canary[B]));
      xfer(A, B, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK after RX re-send", lat);
      $fdisplay(fres, "RTL-SIM canary: RegOpMode forced to Standby -> RX re-sent, no re-init");
      // (b) RSSI frozen during a protection window: re-init deferred until hold drops
      c0 = cnt_canary[B]; r0 = cnt_rearm[B];
      hold[B] = 1'b1; frz[B] = 1'b1;
      #(120_000_000);
      if (cnt_canary[B] != c0 || cnt_rearm[B] < r0 + 8'd2)
        fail($sformatf("T11b: with hold re-inits %0d -> %0d, re-sends %0d -> %0d", c0, cnt_canary[B], r0, cnt_rearm[B]));
      hold[B] = 1'b0;
      #(5_000_000);
      if (cnt_canary[B] != c0 + 8'd1) fail($sformatf("T11b: after hold re-inits %0d -> %0d", c0, cnt_canary[B]));
      frz[B] = 1'b0;
      wait_ready(B, 20.0e6);
      xfer(A, B, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK after deferred re-init", lat);
      $fdisplay(fres, "RTL-SIM canary: RSSI frozen with hold -> %0d RX re-sends, re-init only after hold", cnt_rearm[B] - r0);
      // (c) register loss while hold is set: re-init at once
      c0 = cnt_canary[B];
      hold[B] = 1'b1;
      @(posedge clk); brownout[B] = 1'b1; @(posedge clk); brownout[B] = 1'b0;
      #(6_000_000);
      if (cnt_canary[B] != c0 + 8'd1) fail($sformatf("T11c: brown-out with hold, re-inits %0d -> %0d", c0, cnt_canary[B]));
      hold[B] = 1'b0;
      wait_ready(B, 20.0e6);
      xfer(A, B, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK after brown-out with hold", lat);
      $fdisplay(fres, "RTL-SIM canary: brown-out with hold -> re-init at once");
      for (int i = 0; i < N; i++) if (cnt_txsb[i] != 0) fail($sformatf("node %0d: %0d FSK TX Standby re-writes", i, cnt_txsb[i]));
    end

    // T12 canary under periodic traffic (HW_FINDINGS 5): B reads the same RSSI at every check
    begin
      logic [7:0] c0, r0;
      int         n;
      // (a) traffic both ways, about one frame per 3.5 ms at B, for > 3 x RSSI_SAME_N checks: no action
      wait_ready(B, 20.0e6);
      c0 = cnt_canary[B]; r0 = cnt_rearm[B]; n = 0;
      stdy[B] = 1'b1;
      for (int k = 0; k < 40; k++) begin
        if (k % 2 == 0) xfer(A, B, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "T12a A->B", lat);
        else            xfer(B, A, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "T12a B->A", lat);
      end
      if (cnt_canary[B] != c0 || cnt_rearm[B] != r0)
        fail($sformatf("T12a: steady RSSI with traffic, re-sends %0d -> %0d, re-inits %0d -> %0d", r0, cnt_rearm[B], c0, cnt_canary[B]));
      else $fdisplay(fres, "RTL-SIM canary: steady RSSI with periodic traffic (40 frames, B at every check reads 0x48) -> no re-send, no re-init");
      // (b) same steady RSSI without traffic: the dead-RSSI rule still acts (re-send, then re-init)
      wait_ready(B, 20.0e6);
      c0 = cnt_canary[B]; r0 = cnt_rearm[B];
      #(80_000_000);
      if (cnt_rearm[B] != r0 + 8'd1 || cnt_canary[B] != c0 + 8'd1)
        fail($sformatf("T12b: steady RSSI, no traffic, re-sends %0d -> %0d, re-inits %0d -> %0d", r0, cnt_rearm[B], c0, cnt_canary[B]));
      else $fdisplay(fres, "RTL-SIM canary: steady RSSI without traffic -> 1 RX re-send, then re-init (rule kept)");
      stdy[B] = 1'b0;
      wait_ready(B, 20.0e6);
      xfer(A, B, V_BLOCK, 1'b1, TOA_FSK_BLOCK_US * 1.0e3, "FSK BLOCK after T12", lat);
    end

    // model-side checks
    for (int i = 0; i < N; i++) begin
      if (n_lrm_viol[i] != 0) fail($sformatf("node %0d: LongRangeMode written outside Sleep %0d times", i, n_lrm_viol[i]));
      if (n_spi_viol[i] != 0) fail($sformatf("node %0d: %0d SPI timing violations", i, n_spi_viol[i]));
      if (cnt_tx_err[i] != 0) fail($sformatf("node %0d: %0d TX errors", i, cnt_tx_err[i]));
      if (cnt_rx_err[i] != 0) fail($sformatf("node %0d: %0d RX errors", i, cnt_rx_err[i]));
    end
    if (cnt_canary[A] != 0) fail("canary fired on node A");

    $fclose(fres);
    if (errors == 0) $display("PASS sx127x_ctl_tb (12 tests, %0d frames)", rx_cnt[A] + rx_cnt[B]);
    else             $display("FAIL sx127x_ctl_tb: %0d errors", errors);
    $finish;
  end

endmodule
