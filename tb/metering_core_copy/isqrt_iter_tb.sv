// -----------------------------------------------------------------------------
// isqrt_iter_tb
// Exhaustive for x < 2^20, rounding-edge corners (r^2-1, r^2, r^2+r, r^2+r+1
// for many r, including near 2^20), the top of the range (saturation), and
// 10^5 random 40-bit radicands (half of them < 2^38, the core's range). Every
// root must equal round(sqrt(x)) with the SPEC 4.4 rule, arrive 22 cycles after
// its start, back to back.
// Implements : REQ-08, REQ-09; SPEC 8 item 8
// -----------------------------------------------------------------------------
module isqrt_iter_tb;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned RAD_W = 40;
  localparam int unsigned R_W   = RAD_W / 2;
  localparam int unsigned LAT   = R_W + 2;
  localparam int unsigned N_RND = 100_000;

  logic                clk = 1'b0;
  logic                rst_n = 1'b0;
  logic                start = 1'b0;
  logic [RAD_W-1:0]    x;
  logic [R_W-1:0]      root;
  logic                busy, done;

  int unsigned n_err = 0, n_chk = 0, n_sat = 0;
  longint      cyc = 0;

  always #5 clk = ~clk;
  always @(posedge clk) cyc++;

  isqrt_iter #(.RAD_W(RAD_W)) dut (
    .clk(clk), .rst_n(rst_n), .start(start), .x(x), .root(root), .busy(busy), .done(done));

  // round(sqrt(xv)) per SPEC 4.4, saturated to R_W bits
  function automatic longint unsigned ref_root(input longint unsigned xv);
    longint unsigned r;
    r = longint'($floor($sqrt(real'(xv))));
    while (r * r > xv) r--;
    while ((r + 1) * (r + 1) <= xv) r++;
    if (xv - r * r > r) r++;
    if (r >= (64'd1 << R_W)) r = (64'd1 << R_W) - 1;
    return r;
  endfunction

  // called on the falling edge of a done cycle (or the first one after reset)
  task automatic sq(input longint unsigned xv);
    longint c0;
    longint unsigned e;
    if (busy) begin
      $error("busy in the done cycle");
      n_err++;
    end
    x     = xv[RAD_W-1:0];
    start = 1'b1;
    c0    = cyc;
    @(negedge clk);
    start = 1'b0;
    x     = 'x;
    while (!done) @(negedge clk);
    e = ref_root(xv);
    n_chk++;
    if (cyc - c0 != LAT) begin
      $error("latency %0d, expected %0d", cyc - c0, LAT);
      n_err++;
    end
    if (root !== e[R_W-1:0]) begin
      $error("isqrt(%0d) = %0d, expected %0d", xv, root, e);
      n_err++;
    end
  endtask

  initial begin
    longint unsigned r, xm;
    xm = (64'd1 << RAD_W) - 1;
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    for (longint unsigned v = 0; v < (64'd1 << 20); v++) sq(v);
    for (int k = 0; k < 2000; k++) begin
      r = (k < 1000) ? (64'd1 << R_W) - 1 - k : longint'($urandom_range(32'hFFFFF));
      sq(r * r - 1);
      sq(r * r);
      sq(r * r + r);
      if (r * r + r + 1 <= xm) sq(r * r + r + 1);
    end
    for (longint unsigned v = xm - 2_000_000; v <= xm && v >= xm - 2_000_000; v += 1009) begin
      sq(v);
      if (v > ((64'd1 << R_W) - 1) * ((64'd1 << R_W) - 1) + (64'd1 << R_W) - 1) n_sat++;
    end
    sq(xm);
    for (int k = 0; k < N_RND; k++) begin
      longint unsigned v;
      v = {$urandom, $urandom};
      v = v & ((k % 2) ? xm : (64'd1 << 38) - 1);
      sq(v);
    end
    if (n_err == 0) $display("PASS isqrt_iter_tb: %0d roots (2^20 exhaustive, corners, %0d saturating, %0d random), latency %0d",
                             n_chk, n_sat, N_RND, LAT);
    else            $display("FAIL isqrt_iter_tb: %0d errors in %0d roots", n_err, n_chk);
    $finish;
  end

endmodule
