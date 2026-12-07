// -----------------------------------------------------------------------------
// efuse_ctrl_tb
// Unit test of rtl/chip/efuse_ctrl.sv at 20 MHz (the chip clock since 3 Dec 2026; 25 MHz result kept as efuse_ctrl_tb_25MHz.txt) with a behavioural 24-fuse bank: a fuse blows when its pgm_sel is
// high for at least T_BLOW_US while VPP is on (ASSUMED model of the program pulse; the PDK SPICE model only switches
// 200 ohm -> 900 ohm); q follows the fuse states while rd_en is high and is latched on rd_latch.
// Checks: unprogrammed bank -> straps; program 'P' pole cfg 'Y' -> one pulse per new 1-bit, verify, fused ID used;
// fused ID kept across a reset; LOCK refuses further programming; a wrong confirm byte aborts; VPP off -> verify
// fails, straps stay; one corrupted fuse -> CRC fails -> straps (fallback).
// Results: $RES_DIR/efuse_ctrl_tb.txt (RTL-SIM). Ends with "PASS efuse_ctrl_tb" or "FAIL efuse_ctrl_tb ...".
// -----------------------------------------------------------------------------
`timescale 1ns / 1ps
module efuse_ctrl_tb;
  localparam int CLK_HZ = 20_000_000;
  localparam real T_BLOW_US = 5.0;

  logic clk = 1'b0;
  always #25 clk = ~clk;
  logic rst_n = 1'b0;
  logic rd_en, rd_latch, q_bank, cmd_valid = 1'b0, id_ready, crc_ok, fused_valid, id_src, locked, ev_e, eol, seq_open;
  logic [23:0] pgm_sel, rd_sel, fuse_q;
  logic [7:0] cmd = '0, pole_id;
  logic [1:0] chan;
  logic [2:0] st_code;

  efuse_ctrl #(.CLK_HZ(CLK_HZ)) dut (
    .clk(clk), .rst_n(rst_n), .rd_en(rd_en), .rd_latch(rd_latch), .rd_sel(rd_sel), .pgm_sel(pgm_sel), .q(q_bank),
    .strap_pole(8'h07), .strap_eol(1'b0), .strap_chan(2'd1), .pole_id(pole_id), .eol(eol), .chan(chan),
    .id_ready(id_ready), .cmd_valid(cmd_valid), .cmd(cmd), .fuse_q(fuse_q), .crc_ok(crc_ok),
    .fused_valid(fused_valid), .id_src(id_src), .locked(locked), .ev_e(ev_e), .st_code(st_code),
    .seq_open(seq_open));

  // ---- behavioural fuse bank ----
  logic [23:0] blown = '0;
  logic        q_lat = 1'b0;
  bit          vpp_on = 1'b1;
  int          n_pulses = 0;
  realtime     t_sel [24];
  for (genvar i = 0; i < 24; i++) begin : g_f
    always @(posedge pgm_sel[i]) begin t_sel[i] = $realtime; n_pulses++; end
    always @(negedge pgm_sel[i])
      if (vpp_on && ($realtime - t_sel[i]) >= T_BLOW_US * 1000.0) blown[i] = 1'b1;
  end
  // comparator strobed by rd_latch: output = state of the one selected fuse (X if not exactly one selected)
  always @(posedge clk) if (rd_latch) q_lat <= (rd_en && $onehot(rd_sel)) ? |(blown & rd_sel) : 1'bx;
  assign q_bank = q_lat;

  int errors = 0, fres = 0;
  int         e_cnt = 0;                                // status events, counted on the clock (no missed pulse)
  logic [2:0] e_code;
  always @(posedge clk) if (ev_e) begin e_cnt++; e_code = st_code; end
  int         e_seen = 0;
  task automatic rep(string m);
    $display("%s", m);
    if (fres != 0) $fdisplay(fres, "%s", m);
  endtask
  task automatic fail(string m);
    errors++;
    rep($sformatf("FAIL-CHECK %s", m));
  endtask
  task automatic send(byte b);
    @(posedge clk); cmd <= b; cmd_valid <= 1'b1;
    @(posedge clk); cmd_valid <= 1'b0;
    repeat (20) @(posedge clk);
  endtask
  task automatic do_reset();
    rst_n = 1'b0; repeat (5) @(posedge clk); rst_n = 1'b1;
    wait (id_ready); repeat (2) @(posedge clk);
    e_seen = e_cnt;                                   // the read event of this reset is consumed
  endtask
  task automatic wait_e(output logic [2:0] code);     // next status event after the previous wait_e
    wait (e_cnt > e_seen); e_seen = e_cnt; code = e_code;
  endtask
  function automatic logic [7:0] crc16(logic [15:0] w);        // LOCK (bit 11) not covered
    return mc_pkg::crc8(mc_pkg::crc8(mc_pkg::CRC8_INIT, w[7:0]), w[15:8] & 8'hF7);
  endfunction

  initial begin : main
    string res_dir;
    logic [2:0] code;
    int np0;
    if (!$value$plusargs("RES_DIR=%s", res_dir)) res_dir = ".";
    fres = $fopen($sformatf("%s/efuse_ctrl_tb.txt", res_dir), "w");
    rep("# efuse_ctrl_tb (RTL-SIM): efuse_ctrl at 20 MHz, behavioural 24-fuse bank with a 24-way read mux and one comparator (blows after 5 us of pgm_sel with VPP on, ASSUMED), straps pole 0x07 eol 0 chan 1");
    do_reset();
    if (fuse_q !== 24'h0 || fused_valid || id_src || pole_id !== 8'h07 || eol !== 1'b0 || chan !== 2'd1)
      fail($sformatf("unprogrammed: fuse_q %06h valid %b src %b pole %02h eol %b chan %0d", fuse_q, fused_valid, id_src, pole_id, eol, chan));
    else rep("- unprogrammed bank (all fuses intact): fused ID invalid (VALID 0) -> straps pole 0x07, eol 0, chan 1: PASS");
    // program pole 0x5A, cfg VALID | EOL | CHAN 2 = 0xE0
    np0 = n_pulses;
    send("P"); send(8'h5A); send(8'hE0); send("Y");
    wait_e(code);
    begin
      logic [23:0] exp;
      exp = {crc16(16'hE05A), 8'hE0, 8'h5A};
      if (code != 3'd1 || fuse_q !== exp || !fused_valid || pole_id !== 8'h5A || eol !== 1'b1 || chan !== 2'd2)
        fail($sformatf("program: status %0d fuse_q %06h (exp %06h) valid %b pole %02h eol %b chan %0d", code, fuse_q, exp, fused_valid, pole_id, eol, chan));
      else if (n_pulses - np0 != $countones(exp))
        fail($sformatf("program: %0d pulses, expected %0d (one per 1-bit)", n_pulses - np0, $countones(exp)));
      else rep($sformatf("- program 'P' 0x5A 0xE0 'Y': %0d pulses (one per 1-bit of %06h incl. CRC %02h), verify read OK (status 1), fused ID pole 0x5A eol 1 chan 2 replaces the straps: PASS",
                         n_pulses - np0, exp, exp[23:16]));
    end
    do_reset();
    if (!fused_valid || pole_id !== 8'h5A) fail("fused ID lost after reset");
    else rep("- reset: 24 fuses read again one by one (2 us each through the read multiplexer and the one comparator), fused ID kept: PASS");
    // conflict: a different ID on a programmed word needs blown fuses back to intact -> refused
    np0 = n_pulses;
    send("P"); send(8'h11); send(8'h80); send("Y");
    wait_e(code);
    if (code != 3'd5 || n_pulses != np0 || pole_id !== 8'h5A) fail($sformatf("conflict: status %0d, pulses %0d", code, n_pulses - np0));
    else rep("- 'P' 0x11 0x80 'Y' on the programmed word: refused (status 5, would need blown fuses intact), no pulse, ID unchanged: PASS");
    // abort with a wrong confirm byte
    np0 = n_pulses;
    send("P"); send(8'h11); send(8'h80);
    if (!seq_open) fail("seq_open low inside a 'P' sequence");          // (no report line: result body unchanged)
    send("N");
    wait_e(code);
    if (seq_open) fail("seq_open high after the 4th byte");
    if (code != 3'd3 || n_pulses != np0) fail($sformatf("abort: status %0d, pulses %0d", code, n_pulses - np0));
    else rep("- 'P' 0x11 0x80 'N': aborted (status 3), no pulse: PASS");
    // set LOCK (cfg bit 3 = fuse 11) on top of the programmed word, then try to reprogram
    np0 = n_pulses;
    send("P"); send(8'h5A); send(8'hE8); send("Y");
    wait_e(code);
    if (code != 3'd1 || !locked || !fused_valid || pole_id !== 8'h5A || n_pulses - np0 != 1)
      fail($sformatf("lock: status %0d fuse_q %06h locked %b valid %b pulses %0d", code, fuse_q, locked, fused_valid, n_pulses - np0));
    np0 = n_pulses;
    send("P"); send(8'h33); send(8'h80); send("Y");
    wait_e(code);
    if (code != 3'd2 || n_pulses != np0) fail($sformatf("locked: status %0d, pulses %0d", code, n_pulses - np0));
    else rep($sformatf("- LOCK added later ('P' 0x5A 0xE8 'Y': 1 pulse, fuse 11; LOCK is outside the CRC, word %06h still valid, ID kept); then 'P' 0x33 0x80 'Y' refused (status 2), no pulse: PASS",
                       fuse_q));
    // fresh bank: VPP off -> verify fails, straps stay
    blown = '0; vpp_on = 1'b0;
    do_reset();
    send("P"); send(8'h21); send(8'h80); send("Y");
    wait_e(code);
    if (code != 3'd4 || fused_valid || pole_id !== 8'h07) fail($sformatf("VPP off: status %0d valid %b pole %02h", code, fused_valid, pole_id));
    else rep("- VPP off during programming: no fuse blows, verify fails (status 4), straps stay in use: PASS");
    // fresh bank programmed, then one fuse corrupted -> CRC fails -> straps
    vpp_on = 1'b1;
    send("P"); send(8'h21); send(8'h80); send("Y");
    wait_e(code);
    if (code != 3'd1 || !fused_valid || pole_id !== 8'h21) fail($sformatf("program 0x21: status %0d valid %b", code, fused_valid));
    blown[3] = ~blown[3];
    do_reset();
    if (crc_ok || fused_valid || pole_id !== 8'h07) fail($sformatf("corrupted: crc_ok %b valid %b pole %02h", crc_ok, fused_valid, pole_id));
    else rep("- one fuse corrupted after programming (bit 3 flipped): CRC fails -> fused ID rejected, straps pole 0x07: PASS");
    if (errors == 0) rep("PASS efuse_ctrl_tb");
    else rep($sformatf("FAIL efuse_ctrl_tb: %0d checks failed", errors));
    $fclose(fres);
    $finish;
  end
  initial begin #(50.0e6); $fatal(1, "efuse_ctrl_tb: watchdog"); end
endmodule
