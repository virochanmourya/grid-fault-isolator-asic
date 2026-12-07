// -----------------------------------------------------------------------------
// fault_detect_tb
// Bit-exact replay of the model on T04a/b, T05, T05c, T06a/b/c, T07, T08a/b,
// T15. Per sample (S lines): c_ia and the IA clip flag in, t_ioc and the IOC
// request checked. Per block (B lines): block RMS and that block's thresholds in,
// the four counters, requests and v_healthy checked. Link (L) and relay (R)
// changes drive link_ok / relay_closed, and the LINK request is checked; delay
// register writes (C lines) are applied.
// Implements : REQ-12..REQ-17; SPEC 8 item 12
// -----------------------------------------------------------------------------
module fault_detect_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_VEC = 11;
  localparam string VEC [N_VEC] = '{"T04a", "T04b", "T05", "T05c", "T06a", "T06b", "T06c",
                                    "T07", "T08a", "T08b", "T15"};

  logic                       clk = 1'b0;
  logic                       rst_n = 1'b0;
  logic                       ia_valid = 1'b0, clip_ia = 1'b0, blk_valid = 1'b0;
  logic signed [CAL_W-1:0]    c_ia = '0;
  logic [IOC_THR_W-1:0]       ioc_thr;
  logic [W_IOC_DLY_US-1:0]    ioc_dly_us;
  logic [RMS_W-1:0]           rms_v = '0, rms_ia = '0, rms_ib = '0;
  logic [SOC_THR_W-1:0]       soc_thr = '0;
  logic [VTHR_W-1:0]          uv_thr = '0, ov_thr = '0;
  logic [HYS_W-1:0]           hys = '0;
  logic [MM_THR_W-1:0]        mm_thr = '0;
  logic [W_DLY-1:0]           soc_dly, mm_dly, uv_dly, ov_dly;
  logic                       link_ok = 1'b0, relay_closed = 1'b0;
  logic [N_FAULT-1:0]         req;
  logic                       v_healthy, blk_done;

  int unsigned n_err = 0, n_smp = 0, n_blk = 0, n_lnk = 0;
  string       vec_dir;

  always #5 clk = ~clk;

  fault_detect dut (
    .clk(clk), .rst_n(rst_n), .ia_valid(ia_valid), .c_ia(c_ia), .clip_ia(clip_ia), .ioc_thr(ioc_thr),
    .ioc_dly_us(ioc_dly_us), .blk_valid(blk_valid), .rms_v(rms_v), .rms_ia(rms_ia), .rms_ib(rms_ib),
    .soc_thr(soc_thr), .uv_thr(uv_thr), .ov_thr(ov_thr), .hys(hys), .mm_thr(mm_thr),
    .soc_dly(soc_dly), .mm_dly(mm_dly), .uv_dly(uv_dly), .ov_dly(ov_dly), .link_ok(link_ok),
    .relay_closed(relay_closed), .req(req), .v_healthy(v_healthy), .blk_done(blk_done));

  task automatic chk_link(input string name);
    if (req[FB_LINK] !== (!link_ok && relay_closed) || req[FB_TEST] !== 1'b0) begin
      $error("%s: LINK/TEST request %b%b, link_ok %b relay %b", name, req[FB_TEST], req[FB_LINK],
             link_ok, relay_closed);
      n_err++;
    end
    n_lnk++;
  endtask

  task automatic run(input string name);
    int fd, r;
    string tag, rest;
    longint v [20];
    rst_n = 1'b0;
    ioc_thr = IOC_THR_RST[IOC_THR_W-1:0];
    ioc_dly_us = RST_IOC_DLY_US;
    soc_dly = RST_SOC_DLY;
    mm_dly = RST_MM_DLY;
    uv_dly = RST_UV_DLY;
    ov_dly = RST_OV_DLY;
    link_ok = 1'b0;
    relay_closed = 1'b0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    fd = $fopen({vec_dir, "/", name, "_exp.txt"}, "r");
    if (fd == 0) $fatal(1, "cannot open %s_exp.txt", name);
    while ($fscanf(fd, "%s", tag) == 1) begin
      if (tag == "S") begin
        for (int i = 0; i < 14; i++) r = $fscanf(fd, "%d", v[i]);
        c_ia     = CAL_W'(v[2]);
        clip_ia  = v[7][1];
        ia_valid = 1'b1;
        @(negedge clk);
        ia_valid = 1'b0;
        if (dut.t_ioc_q !== T_IOC_W'(v[9]) || req[FB_IOC] !== v[10][0]) begin
          $error("%s sample %0d: t_ioc %0d req %b, model %0d %0d", name, v[0], dut.t_ioc_q,
                 req[FB_IOC], v[9], v[10]);
          n_err++;
        end
        n_smp++;
      end else if (tag == "B") begin
        for (int i = 0; i < 20; i++) r = $fscanf(fd, "%d", v[i]);
        rms_v   = RMS_W'(v[2]);
        rms_ia  = RMS_W'(v[3]);
        rms_ib  = RMS_W'(v[4]);
        soc_thr = SOC_THR_W'(v[6]);
        uv_thr  = VTHR_W'(v[7]);
        ov_thr  = VTHR_W'(v[8]);
        hys     = HYS_W'(v[9]);
        mm_thr  = MM_THR_W'(v[10]);
        blk_valid = 1'b1;
        @(negedge clk);
        blk_valid = 1'b0;
        if (!blk_done || dut.cnt_q[0] != v[11] || dut.cnt_q[1] != v[12] || dut.cnt_q[2] != v[13] ||
            dut.cnt_q[3] != v[14] || req[4:0] !== 5'(v[15]) || v_healthy !== v[16][0]) begin
          $error("%s block %0d: cnt %0d %0d %0d %0d req %05b vh %b, model %0d %0d %0d %0d %05b %0d",
                 name, v[0], dut.cnt_q[0], dut.cnt_q[1], dut.cnt_q[2], dut.cnt_q[3], req[4:0],
                 v_healthy, v[11], v[12], v[13], v[14], v[15], v[16]);
          n_err++;
        end
        ioc_thr = IOC_THR_W'(v[5]);                  // IOC uses it from the next sample on
        n_blk++;
      end else if (tag == "L") begin
        r = $fscanf(fd, "%d %d %d", v[0], v[1], v[2]);
        link_ok = v[2][0];
        #1;
        chk_link(name);
      end else if (tag == "R") begin
        r = $fscanf(fd, "%d %d %d", v[0], v[1], v[2]);
        relay_closed = v[2][0];
        #1;
        chk_link(name);
      end else if (tag == "C") begin
        for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);
        if (v[2] == OP_WRITE && v[5] == RS_OK) begin
          case (v[3])
            A_IOC_DLY_US: ioc_dly_us = W_IOC_DLY_US'(v[6]);
            A_SOC_DLY:    soc_dly = W_DLY'(v[6]);
            A_MM_DLY:     mm_dly  = W_DLY'(v[6]);
            A_UV_DLY:     uv_dly  = W_DLY'(v[6]);
            A_OV_DLY:     ov_dly  = W_DLY'(v[6]);
            default: ;
          endcase
        end
      end else begin
        r = $fgets(rest, fd);
      end
    end
    $fclose(fd);
  endtask

  initial begin
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
    @(negedge clk);
    foreach (VEC[i]) run(VEC[i]);
    if (n_err == 0) $display("PASS fault_detect_tb: %0d files, %0d samples, %0d blocks, %0d link/relay checks, bit-exact",
                             N_VEC, n_smp, n_blk, n_lnk);
    else            $display("FAIL fault_detect_tb: %0d errors", n_err);
    $finish;
  end

endmodule
