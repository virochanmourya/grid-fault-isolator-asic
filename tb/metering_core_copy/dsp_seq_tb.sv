// -----------------------------------------------------------------------------
// dsp_seq_tb
// Bit-exact replay of the model on T02, T03, T09a, T09b, T10, T11, T19 (SPEC 8),
// T12 (drop compensation), T17 (all registers at all-ones: c saturates), T05c
// (ADC clipping), and all
// T20 builds (CYC_LOG2 6/8, WIN_LOG2 7/14 instances; CLK 50 MHz and SAMPLE_W 12
// change nothing inside dsp_seq and run on the default instance), and the T20
// drops builds (CYC_LOG2 5 at FS_HZ 1600 and 6: d_blk saturation, drop_n up to
// 250 after earlier drops in the block, D26). Each S line
// is fed as one frame (raw words, drop_n) after the previous frame finished;
// c and clip are checked per sample, rms_b / thresholds / dE per block (B),
// rms_w / P / S per window (W); register writes (C) are applied.
// Cycles from sample_valid to idle are checked against SPEC 4.9: sample <= 190,
// sample + block <= 530, sample + block + window <= 630; ia_valid (IOC path)
// <= 30. The overrun SVA (REQ-30) must never fire.
// Plusarg +ONLY=<test> runs one file, +ONLY=G<n> one group (parallel runs).
// Implements : REQ-06..REQ-10, REQ-19, REQ-30; SPEC 8 item 10
// -----------------------------------------------------------------------------
module dsp_seq_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_CFG = 6;
  localparam int unsigned CFG_CYC [N_CFG] = '{7, 6, 8, 7, 7, 5};
  localparam int unsigned CFG_WIN [N_CFG] = '{10, 10, 10, 7, 14, 10};
  localparam int unsigned CFG_FS  [N_CFG] = '{FS_HZ_DEFAULT, FS_HZ_DEFAULT, FS_HZ_DEFAULT, FS_HZ_DEFAULT,
                                             FS_HZ_DEFAULT, 1600};
  localparam int unsigned N_FILE = 32;
  localparam string FILES [N_FILE] = '{
    "T02", "T03", "T09a", "T09b", "T11", "T19", "T12", "T17", "T05c", "T10",
    "T20_clk50_T02", "T20_clk50_T05", "T20_clk50_T16", "T20_sw12_T02", "T20_sw12_T05", "T20_sw12_T16",
    "T20_cyc6_T02", "T20_cyc6_T05", "T20_cyc6_T16", "T20_cyc8_T02", "T20_cyc8_T05", "T20_cyc8_T16",
    "T20_win7_T02", "T20_win7_T05", "T20_win7_T16", "T20_win14_T02", "T20_win14_T05", "T20_win14_T16",
    "T20_cyc6_T12", "T20_cyc6r_T12", "T20_cyc5_T12", "T20_cyc5r_T12"};
  localparam int unsigned FILE_CFG [N_FILE] = '{0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                                                1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4, 4, 1, 1, 5, 5};
  // groups for parallel runs (+ONLY=G<n>): about equal numbers of samples, T10 alone
  localparam int unsigned FILE_GRP [N_FILE] = '{0, 0, 0, 0, 0, 0, 0, 0, 0, 1,
                                                3, 3, 3, 3, 3, 3, 2, 2, 2, 2, 3, 2, 3, 3, 3, 2, 2, 2,
                                                4, 4, 4, 4};
  localparam int unsigned LIM_SMP = 190, LIM_BLK = 190 + 340, LIM_WIN = 630, LIM_IA = 30;

  int unsigned n_err = 0;
  bit          done [N_CFG];
  int unsigned st_smp [N_CFG], st_blk [N_CFG], st_win [N_CFG], st_files [N_CFG];
  int unsigned mx_smp [N_CFG], mx_blk [N_CFG], mx_win [N_CFG], mx_ia [N_CFG];
  string       vec_dir, only;

  initial begin
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
    if (!$value$plusargs("ONLY=%s", only)) only = "";
  end

  for (genvar g = 0; g < N_CFG; g++) begin : g_cfg
    localparam int unsigned CYC  = CFG_CYC[g];
    localparam int unsigned WIN  = CFG_WIN[g];
    localparam int unsigned DE_W = de_w(CYC);

    logic clk = 1'b0;
    bit   active = 1'b0;
    always begin                                  // clock only while this instance has work
      if (active) #5 clk = ~clk;
      else @(active);
    end

    logic                        rst_n = 1'b0, sample_valid = 1'b0;
    logic [N_CH-1:0][RAW_W-1:0]  raw;
    logic [7:0]                  drop_n;
    logic [N_CH-1:0]             dc_track;
    logic [N_CH-1:0][RAW_W-1:0]  ofs;
    logic [N_CH-1:0][GAIN_W-1:0] gain;
    logic [W_I_NOM-1:0]          i_nom;
    logic [W_K-1:0]              ioc_k, soc_k;
    logic [W_V_NOM-1:0]          v_nom;
    logic [W_FRAC-1:0]           uv_frac, ov_frac, mm_frac;
    logic [W_MM_FLOOR-1:0]       mm_floor;
    logic [W_DEMO_K-1:0]         demo_k;
    logic                        ia_valid, smp_valid, blk_valid, win_valid, busy, overrun;
    logic                        cnt_rst = 1'b0, ovr_flag;
    logic [15:0]                 ovr_cnt;
    int                          exp_c_ia;                       // overrun test, from RST_GAIN_IA
    bit                          expect_ovr = 1'b0;
    logic [N_CH-1:0][CAL_W-1:0]  c;
    logic [N_CH-1:0]             clip;
    logic [N_CH-1:0][RMS_W-1:0]  rms_b, rms_w;
    logic [IOC_THR_W-1:0]        ioc_thr;
    logic [SOC_THR_W-1:0]        soc_thr;
    logic [VTHR_W-1:0]           uv_thr, ov_thr;
    logic [HYS_W-1:0]            hys;
    logic [MM_THR_W-1:0]         mm_thr;
    logic signed [DE_W-1:0]      de;
    logic signed [P_W-1:0]       p;
    logic [S_W-1:0]              s;
    int unsigned                 n_bv = 0, n_wv = 0;
    longint                      cyc_cnt = 0, ia_cyc = 0;

    dsp_seq #(.FS_HZ(CFG_FS[g]), .CYC_LOG2(CYC), .WIN_LOG2(WIN)) dut (
      .clk(clk), .rst_n(rst_n), .sample_valid(sample_valid), .raw(raw), .drop_n(drop_n),
      .dc_track(dc_track), .ofs(ofs), .gain(gain), .i_nom(i_nom), .ioc_k(ioc_k), .soc_k(soc_k),
      .v_nom(v_nom), .uv_frac(uv_frac), .ov_frac(ov_frac), .mm_frac(mm_frac), .mm_floor(mm_floor),
      .demo_k(demo_k), .cnt_rst(cnt_rst), .ia_valid(ia_valid), .smp_valid(smp_valid), .c(c), .clip(clip),
      .blk_valid(blk_valid), .rms_b(rms_b), .ioc_thr(ioc_thr), .soc_thr(soc_thr), .uv_thr(uv_thr),
      .ov_thr(ov_thr), .hys(hys), .mm_thr(mm_thr), .de(de), .win_valid(win_valid), .rms_w(rms_w),
      .p(p), .s(s), .busy(busy), .overrun(overrun), .ovr_flag(ovr_flag), .ovr_cnt(ovr_cnt));

    always @(posedge clk) begin
      cyc_cnt++;
      if (ia_valid) ia_cyc = cyc_cnt;
      if (blk_valid) n_bv++;
      if (win_valid) n_wv++;
      if (overrun && !expect_ovr) begin
        $error("cfg %0d: overrun", g);                                          // REQ-30
        n_err++;
      end
    end

    task automatic regs_reset();
      dc_track = RST_CTRL[CTRL_DC_TRACK_LSB +: N_CH];
      ofs      = {RST_OFS_IB, RST_OFS_IA, RST_OFS_V};
      gain     = {RST_GAIN_IB, RST_GAIN_IA, RST_GAIN_V};
      i_nom    = RST_I_NOM;
      ioc_k    = RST_IOC_K;
      soc_k    = RST_SOC_K;
      v_nom    = RST_V_NOM;
      uv_frac  = RST_UV_FRAC;
      ov_frac  = RST_OV_FRAC;
      mm_frac  = RST_MM_FRAC;
      mm_floor = RST_MM_FLOOR;
      demo_k   = RST_DEMO_K;
    endtask

    task automatic reg_write(input longint addr, input longint val);
      case (addr)
        A_CTRL:     dc_track = 3'(val >> CTRL_DC_TRACK_LSB);
        A_GAIN_V:   gain[CH_V]  = GAIN_W'(val);
        A_GAIN_IA:  gain[CH_IA] = GAIN_W'(val);
        A_GAIN_IB:  gain[CH_IB] = GAIN_W'(val);
        A_OFS_V:    ofs[CH_V]   = RAW_W'(val);
        A_OFS_IA:   ofs[CH_IA]  = RAW_W'(val);
        A_OFS_IB:   ofs[CH_IB]  = RAW_W'(val);
        A_I_NOM:    i_nom    = W_I_NOM'(val);
        A_IOC_K:    ioc_k    = W_K'(val);
        A_SOC_K:    soc_k    = W_K'(val);
        A_V_NOM:    v_nom    = W_V_NOM'(val);
        A_UV_FRAC:  uv_frac  = W_FRAC'(val);
        A_OV_FRAC:  ov_frac  = W_FRAC'(val);
        A_MM_FRAC:  mm_frac  = W_FRAC'(val);
        A_MM_FLOOR: mm_floor = W_MM_FLOOR'(val);
        A_DEMO_K:   demo_k   = W_DEMO_K'(val);
        default: ;
      endcase
    endtask

    task automatic run(input string name);
      int fd, r;
      string tag, rest;
      longint v [20];
      int unsigned n_s = 0, n_b = 0, n_w = 0;
      regs_reset();
      rst_n = 1'b0;
      repeat (2) @(negedge clk);
      rst_n = 1'b1;
      n_bv = 0;
      n_wv = 0;
      fd = $fopen({vec_dir, "/", name, "_exp.txt"}, "r");
      if (fd == 0) $fatal(1, "cannot open %s_exp.txt", name);
      while ($fscanf(fd, "%s", tag) == 1) begin
        if (tag == "S") begin
          int unsigned cyc, bv0, wv0, ia_at;
          longint c0;
          for (int i = 0; i < 14; i++) r = $fscanf(fd, "%d", v[i]);
          raw[CH_V]  = RAW_W'(v[11]);
          raw[CH_IA] = RAW_W'(v[12]);
          raw[CH_IB] = RAW_W'(v[13]);
          drop_n     = 8'(v[8]);
          bv0 = n_bv;
          wv0 = n_wv;
          sample_valid = 1'b1;
          c0 = cyc_cnt;
          @(negedge clk);
          sample_valid = 1'b0;
          wait (!busy);
          cyc = cyc_cnt - c0;                   // sample_valid cycle to the first idle cycle
          ia_at = ia_cyc - c0;
          repeat (2) @(negedge clk);            // count the commit pulses that rise with busy falling
          if (ia_at > mx_ia[g]) mx_ia[g] = ia_at;
          if (n_wv != wv0) begin
            if (cyc > mx_win[g]) mx_win[g] = cyc;
          end else if (n_bv != bv0) begin
            if (cyc > mx_blk[g]) mx_blk[g] = cyc;
          end else if (cyc > mx_smp[g]) begin
            mx_smp[g] = cyc;
          end
          if ($signed(c[CH_V]) != v[1] || $signed(c[CH_IA]) != v[2] || $signed(c[CH_IB]) != v[3] ||
              clip != 3'(v[7])) begin
            $error("%s sample %0d: c %0d %0d %0d clip %03b, model %0d %0d %0d %03b", name, v[0],
                   $signed(c[CH_V]), $signed(c[CH_IA]), $signed(c[CH_IB]), clip, v[1], v[2], v[3], v[7]);
            n_err++;
          end
          n_s++;
        end else if (tag == "B") begin
          for (int i = 0; i < 20; i++) r = $fscanf(fd, "%d", v[i]);
          n_b++;
          if (n_bv != n_b || rms_b[CH_V] != v[2] || rms_b[CH_IA] != v[3] || rms_b[CH_IB] != v[4] ||
              ioc_thr != v[5] || soc_thr != v[6] || uv_thr != v[7] || ov_thr != v[8] || hys != v[9] ||
              mm_thr != v[10] || de != v[18]) begin
            $error("%s block %0d: rms %0d %0d %0d thr %0d %0d %0d %0d %0d %0d dE %0d (blocks %0d), model %0d %0d %0d %0d %0d %0d %0d %0d %0d %0d",
                   name, v[0], rms_b[CH_V], rms_b[CH_IA], rms_b[CH_IB], ioc_thr, soc_thr, uv_thr, ov_thr,
                   hys, mm_thr, de, n_bv, v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[18]);
            n_err++;
          end
        end else if (tag == "W") begin
          for (int i = 0; i < 8; i++) r = $fscanf(fd, "%d", v[i]);
          n_w++;
          if (n_wv != n_w || rms_w[CH_V] != v[2] || rms_w[CH_IA] != v[3] || rms_w[CH_IB] != v[4] ||
              p != v[5] || s != v[6]) begin
            $error("%s window %0d: rms %0d %0d %0d P %0d S %0d, model %0d %0d %0d %0d %0d", name, v[0],
                   rms_w[CH_V], rms_w[CH_IA], rms_w[CH_IB], p, s, v[2], v[3], v[4], v[5], v[6]);
            n_err++;
          end
        end else if (tag == "C") begin
          for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);   // n t op addr data status value
          if (v[2] == OP_WRITE && v[5] == RS_OK) reg_write(v[3], v[6]);
        end else begin
          r = $fgets(rest, fd);
        end
      end
      $fclose(fd);
      st_smp[g] += n_s;
      st_blk[g] += n_b;
      st_win[g] += n_w;
      st_files[g]++;
      $display("%s (CYC_LOG2 %0d, WIN_LOG2 %0d): %0d samples, %0d blocks, %0d windows", name, CYC, WIN,
               n_s, n_b, n_w);
    endtask

    initial begin
      st_smp[g] = 0; st_blk[g] = 0; st_win[g] = 0; st_files[g] = 0;
      mx_smp[g] = 0; mx_blk[g] = 0; mx_win[g] = 0; mx_ia[g] = 0;
      done[g] = 1'b0;
      regs_reset();
      #1;
      active = 1'b1;
      for (int i = 0; i < N_FILE; i++) begin
        if (FILE_CFG[i] == g && (only == "" || only == FILES[i] || only == $sformatf("G%0d", FILE_GRP[i])))
          run(FILES[i]);
      end
      if (g == 0 && (only == "" || only == "G0")) begin
        // REQ-30: a sample while busy is dropped, OVR flag and OVERRUN count set, CNT_RST clears
        $assertoff;                              // xsim has no scoped form; only this short test
        expect_ovr = 1'b1;
        regs_reset();
        rst_n = 1'b0;
        repeat (2) @(negedge clk);
        rst_n = 1'b1;
        raw = {16'd32768, 16'd40000, 16'd32768};
        drop_n = '0;
        sample_valid = 1'b1;
        @(negedge clk);
        sample_valid = 1'b0;
        repeat (20) @(negedge clk);
        drop_n = 8'd3;
        sample_valid = 1'b1;                    // arrives while busy
        @(negedge clk);
        sample_valid = 1'b0;
        wait (!busy);
        repeat (2) @(negedge clk);
        // c_ia of the first sample only: rnd16((40000 - 32768) * GAIN_IA reset) (11653 at 105600)
        exp_c_ia = int'((longint'(40000 - 32768) * longint'(RST_GAIN_IA) + 64'sd32768) >>> 16);
        if (!ovr_flag || ovr_cnt != 16'd1 || $signed(c[CH_IA]) != exp_c_ia || dut.busy_n_q != 8'd4) begin
          $error("overrun test: flag %b count %0d c_ia %0d busy_n %0d (expected 1, 1, %0d from the first sample only, 1 + 3)",
                 ovr_flag, ovr_cnt, $signed(c[CH_IA]), dut.busy_n_q, exp_c_ia);
          n_err++;
        end
        // D33: the dropped sample (1 + its drop_n 3) is added to d_blk with the next accepted one
        drop_n = 8'd2;
        sample_valid = 1'b1;
        @(negedge clk);
        sample_valid = 1'b0;
        wait (!busy);
        repeat (2) @(negedge clk);
        if (dut.d_blk_q != 6 || dut.busy_n_q != 0) begin
          $error("overrun test: d_blk %0d busy_n %0d after the next sample (expected 0 + 4 + 2 = 6, 0)",
                 dut.d_blk_q, dut.busy_n_q);
          n_err++;
        end
        cnt_rst = 1'b1;
        @(negedge clk);
        cnt_rst = 1'b0;
        if (ovr_flag || ovr_cnt != 0) begin
          $error("overrun test: CNT_RST did not clear flag/count");
          n_err++;
        end
        expect_ovr = 1'b0;
        $asserton;
        $display("overrun test: dropped sample flagged, counted, added to d_blk (D33), cleared by CNT_RST");
      end
      active = 1'b0;
      done[g] = 1'b1;
    end
  end

  initial begin
    int unsigned ns, nb, nw, nf;
    wait (done[0] && done[1] && done[2] && done[3] && done[4] && done[5]);
    ns = 0; nb = 0; nw = 0; nf = 0;
    for (int g = 0; g < N_CFG; g++) begin
      ns += st_smp[g]; nb += st_blk[g]; nw += st_win[g]; nf += st_files[g];
      if (st_files[g] != 0) begin
        $display("cfg %0d: max cycles sample %0d, +block %0d, +window %0d, IA ready %0d", g, mx_smp[g],
                 mx_blk[g], mx_win[g], mx_ia[g]);
        if (mx_smp[g] > LIM_SMP || mx_blk[g] > LIM_BLK || mx_win[g] > LIM_WIN || mx_ia[g] > LIM_IA) begin
          $error("cfg %0d: cycle budget exceeded (SPEC 4.9)", g);
          n_err++;
        end
      end
    end
    if (n_err == 0) $display("PASS dsp_seq_tb: %0d files, %0d samples, %0d blocks, %0d windows bit-exact; cycles within SPEC 4.9",
                             nf, ns, nb, nw);
    else            $display("FAIL dsp_seq_tb: %0d errors", n_err);
    $finish;
  end

endmodule
