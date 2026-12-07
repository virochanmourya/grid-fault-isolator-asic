// -----------------------------------------------------------------------------
// mac_serial_tb
// Corners (every pair of 0, +-1, +-max, +-2^46, patterns for a; 0, +-1, +-2^23,
// +-(2^24-1) for b) and 10^5 random products, issued back to back (new start
// in each done cycle). Every p must equal a*b exactly and arrive exactly 26
// cycles after its start; busy must cover start..done.
// Implements : REQ-07..REQ-10, REQ-19; SPEC 8 item 7
// -----------------------------------------------------------------------------
module mac_serial_tb;
  timeunit 1ns;
  timeprecision 1ps;

  localparam int unsigned A_W = 48;
  localparam int unsigned B_W = 25;
  localparam int unsigned P_W = A_W + B_W - 1;
  localparam int unsigned LAT = 26;
  localparam int unsigned N_RND = 100_000;
  localparam logic signed [B_W-1:0] B_MAX = {1'b0, {(B_W-1){1'b1}}};   // 2^24 - 1

  logic                      clk = 1'b0;
  logic                      rst_n = 1'b0;
  logic                      start = 1'b0;
  logic signed [A_W-1:0]     a;
  logic signed [B_W-1:0]     b;
  logic signed [P_W-1:0]     p;
  logic                      busy, done;

  int unsigned n_err = 0, n_chk = 0;
  longint      cyc = 0;

  always #5 clk = ~clk;
  always @(posedge clk) cyc++;

  mac_serial #(.A_W(A_W), .B_W(B_W)) dut (
    .clk(clk), .rst_n(rst_n), .start(start), .a(a), .b(b), .p(p), .busy(busy), .done(done));

  task automatic mul(input logic signed [A_W-1:0] av, input logic signed [B_W-1:0] bv);
    logic signed [P_W:0] ref_p;
    longint c0;
    if (busy) begin                              // called on the falling edge of a done cycle
      $error("busy in the done cycle");
      n_err++;
    end
    a     = av;
    b     = bv;
    start = 1'b1;
    c0    = cyc;
    @(negedge clk);
    start = 1'b0;
    a     = 'x;                                  // operands must be sampled at start
    b     = 'x;
    while (!done) begin
      if (!busy) begin
        $error("busy low before done");
        n_err++;
      end
      @(negedge clk);
    end
    ref_p = $signed(av) * $signed(bv);
    n_chk++;
    if (cyc - c0 != LAT) begin
      $error("latency %0d cycles, expected %0d", cyc - c0, LAT);
      n_err++;
    end
    if (p !== ref_p[P_W-1:0] || ref_p[P_W] !== ref_p[P_W-1]) begin
      $error("%0d * %0d = %0d, got %0d", av, bv, ref_p, p);
      n_err++;
    end
  endtask

  initial begin
    logic signed [A_W-1:0] ca [10];
    logic signed [B_W-1:0] cb [7];
    ca = '{0, 1, -1, {1'b0, {(A_W-1){1'b1}}}, {1'b1, {(A_W-1){1'b0}}}, 48'sd1 <<< 46,
           -(48'sd1 <<< 46) + 1, {(A_W/2){2'b01}}, {(A_W/2){2'b10}}, -48'sd3};
    cb = '{0, 1, -1, B_MAX, -B_MAX, 25'sd1 <<< 23, -(25'sd1 <<< 23)};
    repeat (3) @(posedge clk);
    rst_n = 1'b1;
    @(negedge clk);
    foreach (ca[i]) foreach (cb[j]) mul(ca[i], cb[j]);
    for (int k = 0; k < N_RND; k++) begin
      logic signed [A_W-1:0] av;
      logic [B_W-2:0]        bm;
      av = {$urandom, $urandom};
      if (k % 4 == 1) av = av >>> $urandom_range(A_W - 1);   // small magnitudes too
      bm = (B_W - 1)'($urandom);
      if (k % 4 == 2) bm = bm >> $urandom_range(B_W - 2);
      mul(av, $urandom_range(1) ? -$signed({1'b0, bm}) : $signed({1'b0, bm}));
    end
    if (n_err == 0) $display("PASS mac_serial_tb: %0d products (70 corners + %0d random), all exact, latency %0d",
                             n_chk, N_RND, LAT);
    else            $display("FAIL mac_serial_tb: %0d errors in %0d products", n_err, n_chk);
    $finish;
  end

endmodule
