// -----------------------------------------------------------------------------
// cmd_reg_tb
// tick_gen -> uart_rx (ESP32, 115200) -> cmd_parser -> reg_file at 100 MHz.
// 1. T17 replay at bit level (<test>_cmd.hex): every executed command (C line)
//    must give one reply with the model's address, status and data, within 1 us
//    of the model's time; live read-only values (RMS, P, S, E, STATUS, link
//    counters) are driven by other blocks and checked for status only here (their
//    values at the top level); CMD_ERR = model; bad CRC / unknown OP / truncated
//    command give no reply.
// 2. Directed: every CMD bit gives its one-cycle pulse; P_LO / S_LO / E_LO latch
//    the _HI part; STATUS and RESYNC are passed through; CNT_RST clears CMD_ERR;
//    LINK_TO_US writes are clamped to [LINK_TO_MIN_US, LINK_TO_MAX_US] (D31).
// Implements : REQ-05, REQ-28, REQ-29; SPEC 8 item 15
// -----------------------------------------------------------------------------
module cmd_reg_tb;
  timeunit 1ns;
  timeprecision 1ps;

  import mc_pkg::*;

  logic        clk = 1'b0;
  logic        rst_n = 1'b0;
  logic        esp_rx = 1'b1;
  logic        tick_us, tick_ms;
  logic [7:0]  rx_data;
  logic        rx_valid, rx_ferr;
  logic        cmd_valid, cmd_write;
  logic [7:0]  cmd_addr;
  logic [31:0] cmd_data;
  logic [15:0] cmd_err;
  logic [N_CH-1:0][RMS_W-1:0] rms_w = '0;
  logic signed [P_W-1:0]      p = '0;
  logic [S_W-1:0]             s = '0;
  logic signed [E_W-E_FRAC-1:0] e_int = '0;
  logic [31:0] status_word = '0;
  logic [15:0] resync = '0;
  logic        rep_valid;
  logic [7:0]  rep_addr, rep_status;
  logic [31:0] rep_data;
  logic [W_CTRL-1:0] ctrl;
  logic [W_FAULT_EN-1:0] fault_en;
  logic [15:0] tel_int_ms, demo_k, start_dly, reclose_dly, ioc_k, ioc_dly_us, soc_k, link_to_us;
  logic [N_CH-1:0][W_GAIN-1:0] gain;
  logic [N_CH-1:0][W_OFS-1:0]  ofs;
  logic [19:0] v_nom, i_nom, mm_floor;
  logic [15:0] uv_frac, ov_frac, mm_frac;
  logic [7:0]  uv_dly, ov_dly, soc_dly, mm_dly;
  logic [3:0]  reclose_max;
  logic        rearm, energy_rst, cnt_rst, force_trip, tel_now;

  int unsigned n_err = 0, n_rep = 0, n_cmd = 0, n_val = 0;
  string       vec_dir;
  realtime     t_rel;
  int unsigned esp_bit_ns;

  always #5 clk = ~clk;

  tick_gen u_tick (.clk(clk), .rst_n(rst_n), .tick_us(tick_us), .tick_ms(tick_ms));
  uart_rx #(.BAUD(UART_ESP_BAUD_DEFAULT)) u_rx (.clk(clk), .rst_n(rst_n), .rx(esp_rx), .data(rx_data),
                                                .valid(rx_valid), .ferr(rx_ferr));
  cmd_parser u_cmd (.clk(clk), .rst_n(rst_n), .rx_data(rx_data), .rx_valid(rx_valid), .rx_ferr(rx_ferr),
                    .tick_ms(tick_ms), .cnt_rst(cnt_rst), .cmd_valid(cmd_valid), .cmd_write(cmd_write),
                    .cmd_addr(cmd_addr), .cmd_data(cmd_data), .cmd_err(cmd_err));
  reg_file u_reg (.clk(clk), .rst_n(rst_n), .cmd_valid(cmd_valid), .cmd_write(cmd_write), .cmd_addr(cmd_addr),
                  .cmd_data(cmd_data), .rms_w(rms_w), .p(p), .s(s), .e_int(e_int), .status_word(status_word),
                  .frames_ok(32'd0), .dropped(16'd0), .crc_err(16'd0), .framing_err(16'd0), .cmd_err(cmd_err),
                  .overrun(16'd0), .resync(resync), .rep_valid(rep_valid), .rep_addr(rep_addr), .rep_status(rep_status),
                  .rep_data(rep_data), .ctrl(ctrl), .fault_en(fault_en), .tel_int_ms(tel_int_ms),
                  .demo_k(demo_k), .gain(gain), .ofs(ofs), .v_nom(v_nom), .uv_frac(uv_frac), .ov_frac(ov_frac),
                  .uv_dly(uv_dly), .ov_dly(ov_dly), .start_dly(start_dly), .reclose_dly(reclose_dly),
                  .reclose_max(reclose_max), .i_nom(i_nom), .ioc_k(ioc_k), .ioc_dly_us(ioc_dly_us),
                  .soc_k(soc_k), .soc_dly(soc_dly), .mm_frac(mm_frac), .mm_floor(mm_floor), .mm_dly(mm_dly),
                  .link_to_us(link_to_us), .rearm(rearm), .energy_rst(energy_rst), .cnt_rst(cnt_rst),
                  .force_trip(force_trip), .tel_now(tel_now));

  // replies, in order
  typedef struct { realtime t; int unsigned addr, status, data; } rep_t;
  rep_t reps [$];
  always @(posedge clk) begin
    if (rep_valid) begin
      rep_t r;
      r.t = $realtime;
      r.addr = rep_addr;
      r.status = rep_status;
      r.data = rep_data;
      reps.push_back(r);
      n_rep++;
    end
  end

  // CMD pulses seen
  int unsigned pulses [5];
  always @(posedge clk) begin
    if (rearm) pulses[0]++;
    if (energy_rst) pulses[1]++;
    if (cnt_rst) pulses[2]++;
    if (force_trip) pulses[3]++;
    if (tel_now) pulses[4]++;
  end

  task automatic send_byte(input logic [7:0] b);
    esp_rx = 1'b0;
    #(esp_bit_ns * 1ns);
    for (int i = 0; i < 8; i++) begin
      esp_rx = b[i];
      #(esp_bit_ns * 1ns);
    end
    esp_rx = 1'b1;
    #(esp_bit_ns * 1ns);
  endtask

  task automatic send_cmd(input logic [7:0] op, input logic [7:0] addr, input logic [31:0] data);
    logic [7:0] f [8];
    logic [7:0] c;
    f = '{CMD_SYNC, op, addr, data[31:24], data[23:16], data[15:8], data[7:0], 8'h00};
    c = CRC8_INIT;
    for (int i = 0; i < 7; i++) c = crc8(c, f[i]);
    f[7] = c;
    foreach (f[i]) send_byte(f[i]);
    #(20us);
  endtask

  function automatic bit live_ro(input int unsigned a);
    return a inside {A_V_RMS, A_IA_RMS, A_IB_RMS, A_P_LO, A_P_HI, A_S_LO, A_S_HI, A_E_LO, A_E_HI,
                     A_STATUS, A_FRAMES_OK, A_DROPPED, A_CRC_ERR, A_FRAMING_ERR, A_OVERRUN, A_RESYNC};
  endfunction

  initial begin
    int fd, r;
    string tag, rest, key;
    longint v [8], val;
    logic [127:0] w;
    if (!$value$plusargs("VEC_DIR=%s", vec_dir)) vec_dir = "../../vectors";
    foreach (pulses[i]) pulses[i] = 0;
    fd = $fopen({vec_dir, "/T17_cfg.txt"}, "r");
    while ($fscanf(fd, "%s %d", key, val) == 2) if (key == "ESP_BIT_NS") esp_bit_ns = val;
    $fclose(fd);
    repeat (5) @(posedge clk);
    rst_n <= 1'b1;
    @(posedge clk);
    t_rel = $realtime - 10ns;                    // first edge with rst_n high

    // ---- 1. T17: drive the command stream ----
    fork
      begin
        int fh;
        fh = $fopen({vec_dir, "/T17_cmd.hex"}, "r");
        #(t_rel - $realtime);
        while ($fscanf(fh, "%h", w) == 1) begin
          #(longint'(w[127:80]) * 1ns);
          for (int j = 0; j < w[79:76]; j++) send_byte(w[71 - 8 * j -: 8]);
        end
        $fclose(fh);
      end
    join
    #(2ms);
    // compare with the model's executed commands
    fd = $fopen({vec_dir, "/T17_exp.txt"}, "r");
    while ($fscanf(fd, "%s", tag) == 1) begin
      if (tag == "C") begin
        for (int i = 0; i < 7; i++) r = $fscanf(fd, "%d", v[i]);   // n t op addr data status value
        n_cmd++;
        if (reps.size() == 0) begin
          $error("T17 command %0d (addr %02h): no reply", n_cmd, v[3]);
          n_err++;
        end else begin
          rep_t x;
          realtime d;
          x = reps.pop_front();
          d = (x.t - t_rel) - v[1] * 1ns;
          if (x.addr != v[3] || x.status != v[5] || d < 0 || d > 1us ||
              (!(v[2] == OP_READ && live_ro(v[3])) && x.data != v[6])) begin
            $error("T17 command %0d op %02h addr %02h: reply status %0d data %08h at %t, model %0d %08h (diff %t)",
                   n_cmd, v[2], v[3], x.status, x.data, x.t - t_rel, v[5], v[6], d);
            n_err++;
          end
          if (!(v[2] == OP_READ && live_ro(v[3]))) n_val++;
        end
      end else if (tag == "Q") begin
        r = $fscanf(fd, "%d %d %d %d %d %d %d", v[0], v[1], v[2], v[3], v[4], v[5], v[6]);
        if (cmd_err != v[6]) begin
          $error("T17: CMD_ERR %0d, model %0d", cmd_err, v[6]);
          n_err++;
        end
      end else begin
        r = $fgets(rest, fd);
      end
    end
    $fclose(fd);
    if (reps.size() != 0) begin
      $error("T17: %0d replies more than the model", reps.size());
      n_err++;
    end

    // ---- 2. directed ----
    for (int b = 0; b < W_CMD; b++) begin
      int unsigned n_before;
      n_before = pulses[b];
      send_cmd(OP_WRITE, A_CMD, 32'(1 << b));
      if (pulses[b] != n_before + 1 || reps.size() != 1 || reps[0].data != (1 << b)) begin
        $error("CMD bit %0d: %0d pulses, reply %p", b, pulses[b] - n_before, reps);
        n_err++;
      end
      reps.delete();
    end
    p = -39'sd5;
    s = 38'h3F_1234_5678;
    e_int = -40'sd2;
    status_word = 32'hA5C3_0F81;
    send_cmd(OP_READ, A_P_LO, 0);  send_cmd(OP_READ, A_P_HI, 0);
    send_cmd(OP_READ, A_S_LO, 0);  send_cmd(OP_READ, A_S_HI, 0);
    send_cmd(OP_READ, A_E_LO, 0);  send_cmd(OP_READ, A_E_HI, 0);
    send_cmd(OP_READ, A_STATUS, 0);
    resync = 16'hBEEF;
    send_cmd(OP_READ, A_RESYNC, 0);
    if (reps.size() != 8 || reps[0].data != 32'hFFFF_FFFB || reps[1].data != 32'hFF ||
        reps[2].data != 32'h1234_5678 || reps[3].data != 32'h3F || reps[4].data != 32'hFFFF_FFFE ||
        reps[5].data != 32'hFFFF || reps[6].data != 32'hA5C3_0F81 || reps[7].data != 32'hBEEF) begin
      $error("LO/HI latch, STATUS or RESYNC: %p", reps);
      n_err++;
    end
    reps.delete();
    // D31: LINK_TO_US clamp, reply = stored value = register output
    begin
      int unsigned lo, hi, wv [9], ev [9];
      lo = LINK_TO_MIN_US_DEFAULT;
      hi = LINK_TO_MAX_US;
      wv = '{0, 1, lo - 1, lo, lo + 1, hi - 1, hi, hi + 1, 32'hFFFF_FFFF};
      ev = '{lo, lo, lo, lo, lo + 1, hi - 1, hi, hi, hi};
      foreach (wv[i]) begin
        send_cmd(OP_WRITE, A_LINK_TO_US, wv[i]);
        if (reps.size() != 1 || reps[0].status != RS_OK || reps[0].data != ev[i] || link_to_us != ev[i]) begin
          $error("LINK_TO_US write %0d: reply %p, register %0d, expected %0d", wv[i], reps, link_to_us, ev[i]);
          n_err++;
        end
        reps.delete();
      end
      send_cmd(OP_WRITE, A_LINK_TO_US, RST_LINK_TO_US);
      reps.delete();
    end
    send_cmd(OP_WRITE, A_CMD, 1 << CMD_CNT_RST);
    if (cmd_err != 0) begin $error("CNT_RST: CMD_ERR %0d", cmd_err); n_err++; end
    reps.delete();

    if (n_err == 0) $display("PASS cmd_reg_tb: T17 %0d commands (%0d values compared) as the model, CMD_ERR %0d; 5 CMD pulses, LO/HI latch, STATUS, RESYNC, CNT_RST, 9 LINK_TO_US clamp writes",
                             n_cmd, n_val, cmd_err);
    else            $display("FAIL cmd_reg_tb: %0d errors", n_err);
    $finish;
  end

endmodule
