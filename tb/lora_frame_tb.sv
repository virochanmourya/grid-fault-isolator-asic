// -----------------------------------------------------------------------------
// lora_frame_tb
// lora_frame_tx must rebuild the golden vectors (model/pkt_vectors.hex, v0.2 + v0.3)
// byte for byte; lora_frame_rx must accept or drop each vector at the stage given by
// the spec (F1 profile, F2 format, F3 group, F4 destination, F5 source) and flag
// duplicates. Vector index = order in pkt_vectors.hex.
// -----------------------------------------------------------------------------
module lora_frame_tb;

/* verilator lint_off UNUSEDPARAM */
`include "lora_pkt_defs.vh"
/* verilator lint_on UNUSEDPARAM */

  localparam logic [2:0] K_BLOCK = 3'd0, K_LOCKOUT = 3'd1, K_ACK = 3'd2, K_EVENT = 3'd3, K_TEST = 3'd4;
  localparam int V_BLOCK = 0, V_LKO = 1, V_ACK = 2, V_ACK_LKOU = 3, V_TRIP = 10, V_EV_RECL = 11,
                 V_METER = 14, V_TEST1 = 18, V_TEST2 = 19, V_ACK_DUP = 21, V_EV_SUP = 22,
                 V_BLOCK5 = 23, V_LKO38 = 24;

  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;

  // ---- builder ----
  logic [2:0]  kind;
  logic        retx;
  logic [7:0]  group, my_pole, seq, a0, a1, ev_code, ev_stat;
  logic [11:0] dst;
  logic [3:0]  status;
  logic [15:0] ev_arg, ev_age, test_seq;
  logic [5:0]  tx_idx, tx_len;
  logic [7:0]  tx_byte;
  lora_frame_tx u_tx (.kind(kind), .flag_retx(retx), .group(group), .my_pole(my_pole), .dst(dst),
    .seq(seq), .a0(a0), .a1(a1), .status(status), .ev_code(ev_code), .ev_arg(ev_arg),
    .ev_stat(ev_stat), .ev_age(ev_age), .test_seq(test_seq), .tx_idx(tx_idx), .tx_len(tx_len),
    .tx_byte(tx_byte));

  // ---- parser ----
  logic        rx_bvalid = 1'b0, rx_done = 1'b0, dn0_en, dn1_en, test_en;
  logic [5:0]  rx_bidx = '0, rx_len = '0;
  logic [7:0]  rx_bdata = '0, cfg_pole, up_pole, dn0, dn1;
  logic [1:0]  prof;
  logic        msg_valid, msg_ackreq, msg_retx, msg_dup;
  logic [4:0]  msg_type;
  logic [7:0]  msg_src_pole, msg_seq, msg_b6, msg_b7, msg_rssi, cnt_ok;
  logic [3:0]  msg_src_sub, last_drop;
  logic [15:0] msg_test_seq;
  logic [7:0][7:0] cnt_drop;
  lora_frame_rx u_rx (.clk(clk), .rst_n(rst_n), .rx_bvalid(rx_bvalid), .rx_bidx(rx_bidx),
    .rx_bdata(rx_bdata), .rx_done(rx_done), .rx_len(rx_len), .rx_rssi(8'h5A), .prof_cur(prof),
    .group(8'h21), .my_pole(cfg_pole), .up_pole(up_pole), .dn0(dn0), .dn0_en(dn0_en), .dn1(dn1),
    .dn1_en(dn1_en), .test_en(test_en), .msg_valid(msg_valid), .msg_type(msg_type),
    .msg_src_pole(msg_src_pole), .msg_src_sub(msg_src_sub), .msg_seq(msg_seq),
    .msg_ackreq(msg_ackreq), .msg_retx(msg_retx), .msg_dup(msg_dup), .msg_b6(msg_b6),
    .msg_b7(msg_b7), .msg_rssi(msg_rssi), .msg_test_seq(msg_test_seq), .cnt_ok(cnt_ok),
    .cnt_drop(cnt_drop), .last_drop(last_drop));

  // ---- vectors ----
  logic [7:0] vmem [0:1023];
  int voff [40], vlen [40], n_vec, errors = 0, n_built = 0, n_parsed = 0;
  string vec_dir;

  task automatic fail(string m);
    errors++;
    $display("FAIL-CHECK %s", m);
  endtask

  // build with the current builder inputs and compare to vector v
  task automatic check_build(int v, string tag);
    #1;
    if (tx_len != 6'(vlen[v])) fail($sformatf("%s: length %0d, vector %0d", tag, tx_len, vlen[v]));
    for (int k = 0; k < vlen[v]; k++) begin
      tx_idx = 6'(k); #1;
      if (tx_byte !== vmem[voff[v] + k])
        fail($sformatf("%s: byte %0d = %02h, vector %02h", tag, k, tx_byte, vmem[voff[v] + k]));
    end
    n_built++;
  endtask

  task automatic set_node(logic [7:0] p, logic [7:0] u, logic [7:0] d0, logic d0e);
    cfg_pole = p; up_pole = u; dn0 = d0; dn0_en = d0e; dn1 = 8'h00; dn1_en = 1'b0;
  endtask

  // feed vector v (optionally with one byte changed) and expect stage `exp` (0 = accepted)
  task automatic feed(int v, int exp, string tag, int len_override = -1, int pbyte = -1, logic [7:0] pval = 0);
    int c0;
    c0 = cnt_ok;
    for (int k = 0; k < vlen[v]; k++) begin
      @(posedge clk);
      rx_bvalid <= 1'b1; rx_bidx <= 6'(k); rx_bdata <= (k == pbyte) ? pval : vmem[voff[v] + k];
    end
    @(posedge clk); rx_bvalid <= 1'b0;
    rx_len <= (len_override >= 0) ? 6'(len_override) : 6'(vlen[v]); rx_done <= 1'b1;
    @(posedge clk); rx_done <= 1'b0;
    @(posedge clk);
    if (exp == 0 && cnt_ok == c0) fail($sformatf("%s: dropped at F%0d, expected accept", tag, last_drop));
    if (exp != 0 && (cnt_ok != c0 || last_drop != 4'(exp)))
      fail($sformatf("%s: %s, expected drop at F%0d", tag, (cnt_ok != c0) ? "accepted" : $sformatf("dropped at F%0d", last_drop), exp));
    n_parsed++;
  endtask

  // sim-time watchdog: ends the run with $fatal (counted as a failure by run_xsim.sh); +WATCHDOG_S=<s> overrides
  initial begin : watchdog
    real wd_s;
    if (!$value$plusargs("WATCHDOG_S=%f", wd_s)) wd_s = 0.1;
    #(wd_s * 1.0e9);
    $fatal(1, "lora_frame_tb: watchdog, %0.3f s simulated time without the end of the test", wd_s);
  end

  initial begin : main
    int o;
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../model";
    for (int k = 0; k < 1024; k++) vmem[k] = 8'h00;
    $readmemh({vec_dir, "/pkt_vectors.hex"}, vmem);
    o = 0; n_vec = 0;
    while (n_vec < 40 && vmem[o] != 8'h00 && vmem[o] !== 8'hxx) begin
      vlen[n_vec] = vmem[o]; voff[n_vec] = o + 1; o = o + 1 + vmem[o]; n_vec++;
    end
    if (n_vec != 25) fail($sformatf("%0d vectors, expected 25 (v0.2 + v0.3)", n_vec));

    // ---------------- builder ----------------
    group = 8'h21; retx = 1'b0; dst = '0; seq = '0; a0 = '0; a1 = '0; status = '0;
    ev_code = '0; ev_arg = '0; ev_stat = '0; ev_age = '0; test_seq = '0; tx_idx = '0;
    kind = K_BLOCK;   my_pole = 8'd4;                                              check_build(V_BLOCK,  "BLOCK 4");
    kind = K_BLOCK;   my_pole = 8'd5;                                              check_build(V_BLOCK5, "BLOCK 5 FSK");
    kind = K_LOCKOUT; my_pole = 8'd4; dst = 12'h050; seq = 8'h37; a0 = 8'h03; a1 = CAUSE_SEL;
                                                                                    check_build(V_LKO,    "LOCKOUT 4->5");
    seq = 8'h38; a0 = 8'h04;                                                        check_build(V_LKO38,  "LOCKOUT 4->5 seq 38");
    kind = K_ACK;     my_pole = 8'd5; dst = 12'h040; seq = 8'h52; a0 = 8'h37; a1 = {3'b0, T_LOCKOUT}; status = 4'd0;
                                                                                    check_build(V_ACK,    "ACK OK");
    status = 4'd11;                                                                 check_build(V_ACK_LKOU, "ACK LKO_UNVERIFIED");
    seq = 8'h53; status = 4'd1;                                                     check_build(V_ACK_DUP, "ACK OK_DUP");
    kind = K_EVENT;   my_pole = 8'd3; dst = 12'h000; seq = 8'h72; ev_code = 8'h26; ev_arg = 16'h0004;
    ev_stat = 8'h80; ev_age = 16'h0003;                                             check_build(V_EV_RECL, "EVENT RECLOSED");
    my_pole = 8'd5; seq = 8'h54; ev_code = 8'h37; ev_arg = 16'h0004; ev_stat = 8'h00; ev_age = 16'h0000;
                                                                                    check_build(V_EV_SUP, "EVENT SUPPLY_LOST");
    kind = K_TEST;    my_pole = 8'd1; test_seq = 16'h0000;                         check_build(V_TEST1,  "TEST pole 1 seq 0");
    my_pole = 8'd2; test_seq = 16'h1234;                                            check_build(V_TEST2,  "TEST pole 2 seq 1234");

    // ---------------- parser ----------------
    repeat (3) @(posedge clk); rst_n = 1'b1; test_en = 1'b0; prof = PROF_FSK;
    set_node(8'd5, 8'd4, 8'd6, 1'b1);                // pole 5: up 4, dn 6
    feed(V_LKO, 0, "LOCKOUT 4->5 at 5");
    if (msg_type != T_LOCKOUT || msg_src_pole != 8'd4 || msg_seq != 8'h37 || !msg_ackreq || msg_b6 != 8'h03 || msg_dup)
      fail("LOCKOUT fields");
    feed(V_LKO, 0, "LOCKOUT 4->5 again");
    if (!msg_dup) fail("second LOCKOUT not flagged as duplicate");
    feed(V_LKO38, 0, "LOCKOUT 4->5 seq 38");
    if (msg_dup) fail("new SEQ flagged as duplicate");
    feed(V_BLOCK, 5, "BLOCK from upstream pole 4 at 5");
    feed(V_LKO, 3, "LOCKOUT with wrong group", -1, 1, 8'h22);
    feed(V_LKO, 2, "LOCKOUT with wrong length", 9);
    feed(V_TRIP, 2, "TRIP (reserved in v0.3)");
    feed(V_METER, 2, "METER_RPT (not in the pole set)");
    feed(V_TEST1, 2, "TEST without test_en");
    test_en = 1'b1;
    feed(V_TEST1, 0, "TEST with test_en");
    if (msg_test_seq != 16'h0000 || msg_type != T_TEST) fail("TEST fields");
    feed(V_EV_SUP, 4, "EVENT to the LCU at pole 5");
    set_node(8'd6, 8'd5, 8'd7, 1'b1);                // pole 6: LOCKOUT 4->5 is not for it
    feed(V_LKO, 4, "LOCKOUT 4->5 at 6");
    set_node(8'd3, 8'd2, 8'd4, 1'b1);                // pole 3: BLOCK from 4 is from downstream
    feed(V_BLOCK, 0, "BLOCK 4 at 3 (FSK)");
    if (msg_type != T_BLOCK || msg_src_pole != 8'd4) fail("BLOCK fields");
    prof = PROF_SF6;  feed(V_BLOCK, 0, "BLOCK 4 at 3 (SF6)");
    prof = PROF_SF7;  feed(V_BLOCK, 1, "BLOCK in SF7");
    prof = PROF_SF6;  feed(V_LKO, 1, "LOCKOUT in SF6");
    prof = PROF_FSK;
    set_node(8'd4, 8'd3, 8'd5, 1'b1);                // pole 4 gets the ACK from 5
    feed(V_ACK, 0, "ACK 5->4 at 4");
    if (msg_type != T_ACK || msg_b6 != 8'h37 || msg_b7 != 8'h02) fail("ACK fields");
    set_node(8'd4, 8'd3, 8'd9, 1'b1);                // 5 is not a neighbour now
    feed(V_ACK, 5, "ACK from a non-neighbour");

    if (errors == 0) $display("PASS lora_frame_tb (%0d frames built, %0d parsed)", n_built, n_parsed);
    else             $display("FAIL lora_frame_tb: %0d errors", errors);
    $finish;
  end

endmodule
