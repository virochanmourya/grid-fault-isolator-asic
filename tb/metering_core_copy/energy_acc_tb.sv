// -----------------------------------------------------------------------------
// energy_acc_tb
// 1. Bit-exact replay of the model: every block's dE -> E (B lines) and every
//    CMD.ENERGY_RST (C lines) of T16, T12 (drop compensation) and the T16 runs
//    of the CYC_LOG2 = 6 and 8 builds (other dE widths).
// 2. E_SAT unit test (SPEC erratum E5): positive and negative saturation at
//    +-(2^63-1), sticky flag, ENERGY_RST clears E and E_SAT, reset wins over dE.
// 3. 2*10^5 random dE (incl. near the clamps) against a 65-bit reference.
// Implements : REQ-10; SPEC 8 item 11
// -----------------------------------------------------------------------------
module energy_acc_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  localparam int unsigned N_VEC = 4;
  localparam string       VEC  [N_VEC] = '{"T16", "T12", "T20_cyc6_T16", "T20_cyc8_T16"};
  localparam int unsigned VCYC [N_VEC] = '{7, 7, 6, 8};
  localparam int unsigned N_RND = 200_000;
  localparam longint      E_MAX = 64'sh7FFF_FFFF_FFFF_FFFF;

  int unsigned n_err = 0;
  int unsigned n_blk [N_VEC];
  int unsigned n_rst [N_VEC];
  bit          done [N_VEC];
  string       vec_dir;
  logic        clk = 1'b0;

  always #5 clk = ~clk;

  initial if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";

  // ---- 1. model replay, one instance per dE width -----------------------------------
  for (genvar g = 0; g < N_VEC; g++) begin : g_vec
    localparam int unsigned DE_W = de_w(VCYC[g]);
    logic                    rst_n = 1'b0, de_valid = 1'b0, energy_rst = 1'b0;
    logic signed [DE_W-1:0]  de;
    logic signed [E_W-1:0]   e;
    logic                    e_sat;

    energy_acc #(.DE_W(DE_W)) dut (.clk(clk), .rst_n(rst_n), .de_valid(de_valid), .de(de),
                                   .energy_rst(energy_rst), .e(e), .e_sat(e_sat));

    initial begin
      int fd, r;
      string tag, rest;
      longint v [20];
      n_blk[g] = 0;
      n_rst[g] = 0;
      done[g]  = 1'b0;
      repeat (2) @(negedge clk);
      rst_n = 1'b1;
      fd = $fopen({vec_dir, "/", VEC[g], "_exp.txt"}, "r");
      if (fd == 0) $fatal(1, "cannot open %s_exp.txt", VEC[g]);
      while ($fscanf(fd, "%s", tag) == 1) begin
        if (tag == "B") begin
          for (int i = 0; i < 20; i++) r = $fscanf(fd, "%d", v[i]);
          de       = DE_W'(v[18]);
          de_valid = 1'b1;
          @(negedge clk);
          de_valid = 1'b0;
          if (e !== 64'(v[19]) || e_sat !== 1'b0) begin
            $error("%s block %0d: E %0d sat %b, model %0d", VEC[g], v[0], e, e_sat, v[19]);
            n_err++;
          end
          n_blk[g]++;
        end else if (tag == "C") begin
          for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);   // n t op addr data status value
          if (v[2] == OP_WRITE && v[3] == A_CMD && v[5] == RS_OK && v[6] >> CMD_ENERGY_RST & 1) begin
            energy_rst = 1'b1;
            @(negedge clk);
            energy_rst = 1'b0;
            if (e !== 0) begin
              $error("%s: E %0d after ENERGY_RST", VEC[g], e);
              n_err++;
            end
            n_rst[g]++;
          end
        end else begin
          r = $fgets(rest, fd);
        end
      end
      $fclose(fd);
      done[g] = 1'b1;
    end
  end

  // ---- 2./3. unit tests at the default dE width ----------------------------------------
  localparam int unsigned DW = de_w(CYC_LOG2_DEFAULT);
  logic                   u_rst_n = 1'b0, u_valid = 1'b0, u_erst = 1'b0;
  logic signed [DW-1:0]   u_de;
  logic signed [E_W-1:0]  u_e;
  logic                   u_sat;
  logic signed [E_W:0]    ref_e;
  logic                   ref_sat;
  int unsigned            n_unit = 0, n_satev = 0;

  energy_acc #(.DE_W(DW)) u_dut (.clk(clk), .rst_n(u_rst_n), .de_valid(u_valid), .de(u_de),
                                 .energy_rst(u_erst), .e(u_e), .e_sat(u_sat));

  task automatic u_step(input logic signed [DW-1:0] d, input bit rst);
    logic signed [E_W+1:0] s;
    u_de    = d;
    u_valid = 1'b1;
    u_erst  = rst;
    @(negedge clk);
    u_valid = 1'b0;
    u_erst  = 1'b0;
    if (rst) begin
      ref_e   = 0;
      ref_sat = 1'b0;
    end else begin
      s = ref_e + d;
      if (s > E_MAX)       begin ref_e = E_MAX;  ref_sat = 1'b1; n_satev++; end
      else if (s < -E_MAX) begin ref_e = -E_MAX; ref_sat = 1'b1; n_satev++; end
      else                 ref_e = s;
    end
    n_unit++;
    if (u_e !== ref_e[E_W-1:0] || u_sat !== ref_sat) begin
      $error("unit %0d: dE %0d rst %b: E %0d sat %b, expected %0d sat %b", n_unit, d, rst, u_e,
             u_sat, ref_e, ref_sat);
      n_err++;
    end
  endtask

  initial begin
    logic signed [DW-1:0] dmax, dmin;
    dmax = {1'b0, {(DW - 1){1'b1}}};
    dmin = {1'b1, {(DW - 1){1'b0}}};
    ref_e   = 0;
    ref_sat = 1'b0;
    repeat (2) @(negedge clk);
    u_rst_n = 1'b1;
    // positive saturation, sticky flag, then back down
    while (!(ref_sat)) u_step(dmax, 1'b0);
    repeat (5) u_step(dmax, 1'b0);
    if (u_e !== E_MAX) begin $error("E not clamped at 2^63-1"); n_err++; end
    repeat (3) u_step(-dmax, 1'b0);                 // leaves the clamp, flag stays set
    u_step(dmax, 1'b1);                             // ENERGY_RST wins over dE
    // negative saturation
    while (!(ref_sat)) u_step(dmin, 1'b0);
    repeat (5) u_step(dmin, 1'b0);
    if (u_e !== -E_MAX) begin $error("E not clamped at -(2^63-1)"); n_err++; end
    u_step(0, 1'b1);
    // random walk, partly near the clamps
    for (int k = 0; k < N_RND; k++) begin
      logic signed [DW-1:0] d;
      d = {$urandom, $urandom};
      if (k % 3 == 0) d = d >>> $urandom_range(DW - 2);
      u_step(d, $urandom_range(4999) == 0);
    end
    wait (done[0] && done[1] && done[2] && done[3]);
    foreach (VEC[g]) $display("%s: %0d blocks, %0d ENERGY_RST, bit-exact", VEC[g], n_blk[g], n_rst[g]);
    if (n_err == 0) $display("PASS energy_acc_tb: %0d model blocks, %0d unit steps, %0d saturating steps",
                             n_blk[0] + n_blk[1] + n_blk[2] + n_blk[3], n_unit, n_satev);
    else            $display("FAIL energy_acc_tb: %0d errors", n_err);
    $finish;
  end

endmodule
