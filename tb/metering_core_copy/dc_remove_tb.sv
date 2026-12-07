// -----------------------------------------------------------------------------
// dc_remove_tb
// 1. Bit-exact against the model on T09a (DC ramp) and T09b (DC step): every
//    sample's x -> y on all three channels (S lines of <test>_exp.txt), fed in
//    the calibration order IA, V, IB, one channel per cycle, from reset.
// 2. 3*10^5 random steps against a reference in this testbench: random x,
//    channel order, DC_TRACK toggles and OFS changes (tracking off, switching).
// Implements : REQ-06; SPEC 8 item 9
// -----------------------------------------------------------------------------
module dc_remove_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_RND = 300_000;
  localparam string       VEC [2] = '{"T09a", "T09b"};

  logic                        clk = 1'b0;
  logic                        rst_n = 1'b0;
  logic                        en = 1'b0;
  logic [1:0]                  ch;
  logic [RAW_W-1:0]            x;
  logic [N_CH-1:0]             dc_track;
  logic [N_CH-1:0][RAW_W-1:0]  ofs;
  logic signed [Y_W-1:0]       y;
  logic                        y_valid;

  int unsigned n_err = 0, n_vec = 0, n_rnd = 0;
  string       vec_dir;
  longint      dc_ref [N_CH];                    // reference state, UQ16.16

  always #5 clk = ~clk;

  dc_remove dut (.clk(clk), .rst_n(rst_n), .en(en), .ch(ch), .x(x), .dc_track(dc_track),
                 .ofs(ofs), .y(y), .y_valid(y_valid));

  task automatic do_reset();
    en = 1'b0;
    rst_n = 1'b0;
    repeat (2) @(negedge clk);
    rst_n = 1'b1;
    dc_ref[CH_V]  = longint'(RST_OFS_V)  << DC_FRAC;
    dc_ref[CH_IA] = longint'(RST_OFS_IA) << DC_FRAC;
    dc_ref[CH_IB] = longint'(RST_OFS_IB) << DC_FRAC;
  endtask

  // one channel on the falling edge; y checked on the next falling edge
  task automatic step(input int unsigned c, input int unsigned xv, input longint y_exp, input string what);
    ch = 2'(c);
    x  = 16'(xv);
    en = 1'b1;
    @(negedge clk);
    en = 1'b0;
    if (!y_valid || y !== 17'(y_exp)) begin
      $error("%s: ch %0d x %0d: y %0d (valid %b), expected %0d", what, c, xv, y, y_valid, y_exp);
      n_err++;
    end
  endtask

  // SPEC 4.1 reference; returns y and updates dc_ref
  function automatic longint ref_step(input int unsigned c, input int unsigned xv);
    longint yv, d;
    yv = longint'(xv) - ((dc_ref[c] + (64'sd1 <<< (DC_FRAC - 1))) >>> DC_FRAC);
    if (dc_track[c]) begin
      d = (longint'(xv) <<< DC_FRAC) - dc_ref[c];
      dc_ref[c] = dc_ref[c] + (d >>> DC_SHIFT_DEFAULT);
    end else begin
      dc_ref[c] = longint'(ofs[c]) << DC_FRAC;
    end
    return yv;
  endfunction

  task automatic run_vec(input string name);
    int fd, r;
    string tag, rest;
    longint v [14];
    int unsigned order [3];
    order = '{CH_IA, CH_V, CH_IB};
    do_reset();
    fd = $fopen({vec_dir, "/", name, "_exp.txt"}, "r");
    if (fd == 0) $fatal(1, "cannot open %s_exp.txt", name);
    while ($fscanf(fd, "%s", tag) == 1) begin
      if (tag == "S") begin
        for (int i = 0; i < 14; i++) r = $fscanf(fd, "%d", v[i]);
        foreach (order[k]) step(order[k], v[11 + order[k]], v[4 + order[k]], name);
        n_vec++;
      end else begin
        r = $fgets(rest, fd);
      end
    end
    $fclose(fd);
  endtask

  initial begin
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
    dc_track = '1;
    for (int c = 0; c < N_CH; c++) ofs[c] = 16'd32768;
    @(negedge clk);
    foreach (VEC[i]) run_vec(VEC[i]);
    // random: x in all of 0..65535, tracking toggles, OFS changes, any channel order
    do_reset();
    for (int k = 0; k < N_RND; k++) begin
      int unsigned c, xv;
      longint ye;
      if ($urandom_range(999) == 0) dc_track = 3'($urandom);
      if ($urandom_range(999) == 0) ofs[$urandom_range(2)] = 16'($urandom);
      c  = $urandom_range(2);
      xv = ($urandom_range(3) == 0) ? $urandom_range(65535) : 32768 + $urandom_range(8000) - 4000;
      ye = ref_step(c, xv);
      step(c, xv, ye, "random");
      n_rnd++;
      if ($urandom_range(3) == 0) @(negedge clk);   // idle cycles: y must hold
    end
    if (n_err == 0) $display("PASS dc_remove_tb: %0d model samples x 3 channels (T09a, T09b) and %0d random steps, bit-exact",
                             n_vec, n_rnd);
    else            $display("FAIL dc_remove_tb: %0d errors", n_err);
    $finish;
  end

endmodule
