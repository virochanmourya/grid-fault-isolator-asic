// -----------------------------------------------------------------------------
// prot_link_tb
// ESP32 receive side of v0.6 at byte level (no UART): cmd_parser (commands),
// cmd_parser (BLK_MODE), reg_file and prot_regs as in metering_core_top.
// L1 reset values of 0x60-0x69 and PSTATUS/BLK_CNT/BLK_ERR (SPEC 5.3 numbers)
// L2 RW: write all ones -> masked value replied and read back, reset value back
// L3 RO 0x6C-0x6E: write -> status 2, data 0, value unchanged
// L4 unused 0x6A, 0x6B, 0x6F, 0x51 -> status 1; reg_file registers unchanged (ID, CTRL)
// L5 good block frame: blk_rx pulse with SRC, no command, no reply, CMD_ERR 0
// L6 block frame with a bad CRC: CMD_ERR +1, BLK_ERR +1, no blk_rx
// L7 unknown OP with a good CRC: CMD_ERR +1, BLK_ERR unchanged; bad-CRC command:
//    CMD_ERR +1 only
// L8 PSTATUS fields from the pole_prot inputs; BLK_CNT counts and saturates;
//    CMD.CNT_RST clears BLK_CNT and BLK_ERR
// Implements : REQ-29, REQ-31, REQ-39, REQ-40
// -----------------------------------------------------------------------------
module prot_link_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  logic clk = 1'b0, rst_n = 1'b0;
  always #5 clk = ~clk;

  logic [7:0] rx_data = 0;
  logic       rx_valid = 0, tick_ms = 0;
  int unsigned tcnt = 0;
  always @(posedge clk) begin tcnt <= (tcnt == 999) ? 0 : tcnt + 1; tick_ms <= (tcnt == 999); end

  // command path
  logic                 cmd_valid, cmd_write, cnt_rst, rearm, energy_rst, force_trip, tel_now;
  logic [ADDR_W-1:0]    cmd_addr, reg_rep_addr, rep_addr;
  logic [DATA_W-1:0]    cmd_data, reg_rep_data, rep_data;
  logic [7:0]           reg_rep_status, rep_status;
  logic                 reg_rep_valid, rep_valid;
  logic [W_CNT16-1:0]   cmd_err, blk_err;
  // block path
  logic                 blk_rx, blk_write;
  logic [7:0]           blk_src;
  logic [DATA_W-1:0]    blk_data;
  // reg_file outputs (unused here)
  logic [W_CTRL-1:0] ctrl; logic [W_FAULT_EN-1:0] fault_en; logic [W_TEL_INT_MS-1:0] tel_int_ms;
  logic [W_DEMO_K-1:0] demo_k; logic [N_CH-1:0][W_GAIN-1:0] gain; logic [N_CH-1:0][W_OFS-1:0] ofs;
  logic [W_V_NOM-1:0] v_nom; logic [W_FRAC-1:0] uv_frac, ov_frac, mm_frac; logic [W_DLY-1:0] uv_dly, ov_dly, soc_dly, mm_dly;
  logic [W_START_DLY-1:0] start_dly; logic [W_RECLOSE_DLY-1:0] reclose_dly; logic [W_RECLOSE_MAX-1:0] reclose_max;
  logic [W_I_NOM-1:0] i_nom; logic [W_K-1:0] ioc_k, soc_k; logic [W_IOC_DLY_US-1:0] ioc_dly_us;
  logic [W_MM_FLOOR-1:0] mm_floor; logic [W_LINK_TO_US-1:0] link_to_us;
  // prot_regs outputs and status inputs
  logic                 role_pole, blk_en, oc_reclose_en, blk_sent = 0;
  logic [7:0]           node_id, last_src = 8'h00;
  logic [W_MS-1:0]      t_wait_ms, t_backup_ms, blk_hold_ms, blk_refresh_ms, pcw_ms, oc_drop_ms;
  logic [W_K-1:0]       ioc_abs_k;
  logic [N_PST-1:0]     pst = '0;
  logic [4:0]           rec_bits = '0;

  cmd_parser u_cmd (.clk, .rst_n, .rx_data, .rx_valid, .rx_ferr(1'b0), .tick_ms, .cnt_rst, .cmd_valid, .cmd_write,
                    .cmd_addr, .cmd_data, .cmd_err);
  cmd_parser #(.BLK_MODE(1'b1)) u_blk (.clk, .rst_n, .rx_data, .rx_valid, .rx_ferr(1'b0), .tick_ms, .cnt_rst,
                    .cmd_valid(blk_rx), .cmd_write(blk_write), .cmd_addr(blk_src), .cmd_data(blk_data), .cmd_err(blk_err));
  reg_file u_reg (.clk, .rst_n, .cmd_valid, .cmd_write, .cmd_addr, .cmd_data, .rms_w('0), .p('0), .s('0), .e_int('0),
                  .status_word(32'h0102_0304), .frames_ok('0), .dropped('0), .crc_err('0), .framing_err('0), .cmd_err,
                  .overrun('0), .resync('0), .rep_valid(reg_rep_valid), .rep_addr(reg_rep_addr),
                  .rep_status(reg_rep_status), .rep_data(reg_rep_data), .ctrl, .fault_en, .tel_int_ms, .demo_k, .gain,
                  .ofs, .v_nom, .uv_frac, .ov_frac, .uv_dly, .ov_dly, .start_dly, .reclose_dly, .reclose_max, .i_nom,
                  .ioc_k, .ioc_dly_us, .soc_k, .soc_dly, .mm_frac, .mm_floor, .mm_dly, .link_to_us, .rearm, .energy_rst,
                  .cnt_rst, .force_trip, .tel_now);
  prot_regs dut (.clk, .rst_n, .cmd_valid, .cmd_write, .cmd_addr, .cmd_data, .rep_valid_i(reg_rep_valid),
                 .rep_addr_i(reg_rep_addr), .rep_status_i(reg_rep_status), .rep_data_i(reg_rep_data), .rep_valid,
                 .rep_addr, .rep_status, .rep_data, .cnt_rst, .pst, .rec_bits, .last_src, .blk_rx, .blk_sent, .blk_err,
                 .role_pole, .node_id, .blk_en, .oc_reclose_en, .t_wait_ms, .t_backup_ms, .blk_hold_ms, .blk_refresh_ms,
                 .ioc_abs_k, .pcw_ms, .oc_drop_ms);

  typedef struct { logic [7:0] addr, status; logic [31:0] data; } rep_t;
  rep_t        reps [$];
  int unsigned n_blk = 0, n_cmd = 0, n_err = 0, n_chk = 0;
  logic [7:0]  last_blk_src;
  always @(posedge clk) begin
    if (rep_valid) reps.push_back('{rep_addr, rep_status, rep_data});
    if (blk_rx) begin n_blk++; last_blk_src = blk_src; end
    if (cmd_valid) n_cmd++;
  end

  task automatic chk(input bit ok, input string msg);
    n_chk++;
    if (!ok) begin n_err++; $error("%s", msg); end
  endtask

  task automatic clocks(input int n);
    repeat (n) @(negedge clk);
  endtask

  task automatic frame(input logic [7:0] op, input logic [7:0] addr, input logic [31:0] data, input bit bad_crc = 0);
    logic [7:0] b [8];
    logic [7:0] c;
    b = '{CMD_SYNC, op, addr, data[31:24], data[23:16], data[15:8], data[7:0], 8'h00};
    c = CRC8_INIT;
    for (int i = 0; i < 7; i++) c = crc8(c, b[i]);
    b[7] = bad_crc ? ~c : c;
    foreach (b[i]) begin
      @(negedge clk); rx_data = b[i]; rx_valid = 1;
      @(negedge clk); rx_valid = 0;
      clocks(3);
    end
    clocks(4);
  endtask

  // command with one reply: status and (if given) data
  task automatic access(input logic [7:0] op, input logic [7:0] addr, input logic [31:0] data,
                        input logic [7:0] st, input longint exp_data, input string what);
    int unsigned n0 = reps.size();
    frame(op, addr, data);
    chk(reps.size() == n0 + 1, $sformatf("%s: %0d replies", what, reps.size() - n0));
    if (reps.size() == n0 + 1) begin
      chk(reps[n0].addr == addr && reps[n0].status == st, $sformatf("%s: addr %h status %0d, expected %0d", what,
          reps[n0].addr, reps[n0].status, st));
      if (exp_data >= 0) chk(reps[n0].data == exp_data, $sformatf("%s: data %h, expected %h", what, reps[n0].data, exp_data));
    end
  endtask

  // SPEC 5.3 v0.6 table (address, width, reset), typed in from the spec, not from mc_pkg
  localparam int N_RW = 10;
  localparam logic [7:0]  RW_A [N_RW] = '{8'h60, 8'h61, 8'h62, 8'h63, 8'h64, 8'h65, 8'h66, 8'h67, 8'h68, 8'h69};
  localparam int unsigned RW_W [N_RW] = '{1, 8, 2, 16, 16, 16, 16, 16, 16, 16};
  localparam int unsigned RW_R [N_RW] = '{0, 0, 1, 100, 1000, 500, 50, 8192, 500, 20};
  localparam logic [7:0]  UNUSED_A [6] = '{8'h6A, 8'h6B, 8'h6F, 8'h51, 8'h5F, 8'h70};
  longint      m;
  int unsigned r0, c0;

  initial begin
    clocks(5); rst_n = 1; clocks(5);

    // L1 reset values
    for (int i = 0; i < N_RW; i++) access(OP_READ, RW_A[i], 0, RS_OK, RW_R[i], $sformatf("L1 read %h", RW_A[i]));
    access(OP_READ, 8'h6C, 0, RS_OK, 0, "L1 PSTATUS");
    access(OP_READ, 8'h6D, 0, RS_OK, 0, "L1 BLK_CNT");
    access(OP_READ, 8'h6E, 0, RS_OK, 0, "L1 BLK_ERR");
    chk(!role_pole && blk_en && !oc_reclose_en, "L1: ROLE/PCTRL outputs");

    // L2 RW masks
    for (int i = 0; i < N_RW; i++) begin
      m = (64'd1 << RW_W[i]) - 1;
      access(OP_WRITE, RW_A[i], 32'hFFFF_FFFF, RS_OK, m, $sformatf("L2 write %h", RW_A[i]));
      access(OP_READ, RW_A[i], 0, RS_OK, m, $sformatf("L2 read %h", RW_A[i]));
    end
    chk(role_pole && node_id == 8'hFF && blk_en && oc_reclose_en && t_wait_ms == 16'hFFFF && oc_drop_ms == 16'hFFFF &&
        ioc_abs_k == 16'hFFFF && pcw_ms == 16'hFFFF && blk_hold_ms == 16'hFFFF && blk_refresh_ms == 16'hFFFF &&
        t_backup_ms == 16'hFFFF, "L2: outputs after all-ones writes");
    for (int i = 0; i < N_RW; i++) access(OP_WRITE, RW_A[i], RW_R[i], RS_OK, RW_R[i], $sformatf("L2 restore %h", RW_A[i]));

    // L3 RO
    for (int a = 8'h6C; a <= 8'h6E; a++) access(OP_WRITE, a, 32'h1234, RS_READ_ONLY, 0, $sformatf("L3 write %h", a));
    access(OP_READ, 8'h6D, 0, RS_OK, 0, "L3 BLK_CNT unchanged");

    // L4 unused and v0.5 registers
    foreach (UNUSED_A[i]) access(OP_READ, UNUSED_A[i], 0, RS_BAD_ADDR, 0, $sformatf("L4 unused %h", UNUSED_A[i]));
    access(OP_READ, A_ID, 0, RS_OK, RST_ID, "L4 ID");
    access(OP_WRITE, A_CTRL, 32'h3, RS_OK, 32'h3, "L4 CTRL write");
    access(OP_READ, A_STATUS, 0, RS_OK, 32'h0102_0304, "L4 STATUS");
    access(OP_WRITE, A_CTRL, RST_CTRL, RS_OK, RST_CTRL, "L4 CTRL restore");

    // L5 good block frame: no reply, no command, blk_rx with SRC
    r0 = reps.size(); c0 = n_cmd;
    frame(OP_BLOCK, 8'h2A, 32'h0000_0000);
    chk(n_blk == 1 && last_blk_src == 8'h2A, "L5: no blk_rx / SRC");
    chk(reps.size() == r0 && n_cmd == c0 && cmd_err == 0 && blk_err == 0, "L5: reply, command or error on a block frame");
    access(OP_READ, 8'h6D, 0, RS_OK, 32'h0000_0001, "L5 BLK_CNT rx 1");

    // L6 bad-CRC block frame
    frame(OP_BLOCK, 8'h2B, 0, 1);
    chk(n_blk == 1 && cmd_err == 1 && blk_err == 1, $sformatf("L6: blk %0d CMD_ERR %0d BLK_ERR %0d", n_blk, cmd_err, blk_err));
    access(OP_READ, 8'h6E, 0, RS_OK, 1, "L6 BLK_ERR");
    access(OP_READ, A_CMD_ERR, 0, RS_OK, 1, "L6 CMD_ERR");

    // L7 unknown OP (good CRC), bad-CRC command
    frame(8'h00, A_ID, 0);
    chk(cmd_err == 2 && blk_err == 1, "L7: unknown OP");
    frame(OP_READ, A_ID, 0, 1);
    chk(cmd_err == 3 && blk_err == 1 && n_blk == 1, "L7: bad-CRC command");

    // L8 PSTATUS fields, BLK_CNT tx count, saturation, CNT_RST
    access(OP_WRITE, 8'h61, 8'h5C, RS_OK, 8'h5C, "L8 NODE_ID");
    access(OP_WRITE, 8'h60, 1, RS_OK, 1, "L8 ROLE");
    @(negedge clk); pst = 5'b10101; rec_bits = 5'b11011; last_src = 8'hA7;
    access(OP_READ, 8'h6C, 0, RS_OK, {8'hA7, 3'b000, 5'b11011, 2'b00, 5'b10101, 1'b1, 8'h5C}, "L8 PSTATUS");
    repeat (3) begin @(negedge clk); blk_sent = 1; @(negedge clk); blk_sent = 0; end
    access(OP_READ, 8'h6D, 0, RS_OK, 32'h0003_0001, "L8 BLK_CNT");
    @(negedge clk); blk_sent = 1; clocks(70000); blk_sent = 0;
    access(OP_READ, 8'h6D, 0, RS_OK, 32'hFFFF_0001, "L8 BLK_CNT saturates");
    access(OP_WRITE, A_CMD, 1 << CMD_CNT_RST, RS_OK, -1, "L8 CNT_RST");
    access(OP_READ, 8'h6D, 0, RS_OK, 0, "L8 BLK_CNT cleared");
    access(OP_READ, 8'h6E, 0, RS_OK, 0, "L8 BLK_ERR cleared");

    $display("%s prot_link_tb: %0d checks, %0d errors (L1-L8)", (n_err == 0) ? "PASS" : "FAIL", n_chk, n_err);
    $finish;
  end

  initial begin
    #100ms;
    $error("prot_link_tb: timeout");
    $finish;
  end

endmodule
