// -----------------------------------------------------------------------------
// prot_regs
// Pole-role registers 0x60-0x6E (SPEC 5.3, v0.6) beside reg_file, which knows
// nothing of them and answers status 1 there. prot_regs decodes the same command
// and, for its own addresses, replaces reg_file's reply status and data in the
// same clock; every other reply passes through unchanged (D36). Access rules as
// reg_file (REQ-29, D13): RW masked to the width, RO write refused with status 2
// and data 0, a write replies the stored value. Block counters saturate and are
// cleared by CMD.CNT_RST (the clear wins over a count in the same clock).
//
// Parameters : none
// Ports      : clk, rst_n          in  1
//              cmd_valid, cmd_write, cmd_addr, cmd_data   in   from cmd_parser
//              rep_valid_i, rep_addr_i, rep_status_i, rep_data_i   in  reply of reg_file
//              rep_valid, rep_addr, rep_status, rep_data         out reply to telemetry_tx
//              cnt_rst             in  1    CMD.CNT_RST pulse
//              pst, rec_bits, last_src      in  5/5/8  pole_prot status, trip record (PSTATUS)
//              blk_rx, blk_sent    in  1    good block frame / BLK packet started (pulses)
//              blk_err             in  16   BLK_ERR (BLK_MODE cmd_parser)
//              role_pole ... oc_drop_ms     out      RW registers
// Latency    : reply and register update 1 cycle after cmd_valid (as reg_file)
// Implements : REQ-29, REQ-31, REQ-36, REQ-39, REQ-40
// -----------------------------------------------------------------------------
module prot_regs #(
  // LoRa_Node: reset value of IOC_ABS_K as a parameter (see reg_file). Default = mc_pkg.
  parameter logic [mc_pkg::W_K-1:0] RV_IOC_ABS_K = mc_pkg::RST_IOC_ABS_K
) (
  input  logic                              clk,
  input  logic                              rst_n,
  input  logic                              cmd_valid,
  input  logic                              cmd_write,
  input  logic [mc_pkg::ADDR_W-1:0]         cmd_addr,
  input  logic [mc_pkg::DATA_W-1:0]         cmd_data,
  input  logic                              rep_valid_i,
  input  logic [mc_pkg::ADDR_W-1:0]         rep_addr_i,
  input  logic [7:0]                        rep_status_i,
  input  logic [mc_pkg::DATA_W-1:0]         rep_data_i,
  output logic                              rep_valid,
  output logic [mc_pkg::ADDR_W-1:0]         rep_addr,
  output logic [7:0]                        rep_status,
  output logic [mc_pkg::DATA_W-1:0]         rep_data,
  input  logic                              cnt_rst,
  input  logic [mc_pkg::N_PST-1:0]          pst,
  input  logic [4:0]                        rec_bits,
  input  logic [mc_pkg::W_NODE_ID-1:0]      last_src,
  input  logic                              blk_rx,
  input  logic                              blk_sent,
  input  logic [mc_pkg::W_CNT16-1:0]        blk_err,
  output logic                              role_pole,
  output logic [mc_pkg::W_NODE_ID-1:0]      node_id,
  output logic                              blk_en,
  output logic                              oc_reclose_en,
  output logic [mc_pkg::W_MS-1:0]           t_wait_ms,
  output logic [mc_pkg::W_MS-1:0]           t_backup_ms,
  output logic [mc_pkg::W_MS-1:0]           blk_hold_ms,
  output logic [mc_pkg::W_MS-1:0]           blk_refresh_ms,
  output logic [mc_pkg::W_K-1:0]            ioc_abs_k,
  output logic [mc_pkg::W_MS-1:0]           pcw_ms,
  output logic [mc_pkg::W_MS-1:0]           oc_drop_ms
);

  localparam int unsigned DW = mc_pkg::DATA_W;
  localparam int unsigned CW = mc_pkg::W_CNT16;
  localparam logic [CW-1:0] CNT_MAX = '1;
  localparam logic [CW-1:0] CNT_ONE = CW'(1);

  logic [mc_pkg::W_PCTRL-1:0] pctrl;
  logic [CW-1:0]              rx_cnt, tx_cnt;
  logic [DW-1:0]              pstatus, rd, wmask, wv;
  logic                       own, writable, wr, own_q;
  logic [7:0]                 status, own_status_q;
  logic [DW-1:0]              own_data_q;

  assign blk_en        = pctrl[mc_pkg::PCTRL_BLK_EN];
  assign oc_reclose_en = pctrl[mc_pkg::PCTRL_OC_RECLOSE_EN];
  // [7:0] NODE_ID, [8] ROLE, [13:9] pole_prot status, [20:16] trip record, [31:24] last sender
  assign pstatus = {last_src, 3'b000, rec_bits, 2'b00, pst, role_pole, node_id};

  always_comb begin
    own      = 1'b1;
    writable = 1'b1;
    rd       = '0;
    wmask    = '0;
    case (cmd_addr)
      mc_pkg::A_ROLE:           begin rd = DW'(role_pole);      wmask = DW'({mc_pkg::W_ROLE{1'b1}});    end
      mc_pkg::A_NODE_ID:        begin rd = DW'(node_id);        wmask = DW'({mc_pkg::W_NODE_ID{1'b1}}); end
      mc_pkg::A_PCTRL:          begin rd = DW'(pctrl);          wmask = DW'({mc_pkg::W_PCTRL{1'b1}});   end
      mc_pkg::A_T_WAIT_MS:      begin rd = DW'(t_wait_ms);      wmask = DW'({mc_pkg::W_MS{1'b1}});      end
      mc_pkg::A_T_BACKUP_MS:    begin rd = DW'(t_backup_ms);    wmask = DW'({mc_pkg::W_MS{1'b1}});      end
      mc_pkg::A_BLK_HOLD_MS:    begin rd = DW'(blk_hold_ms);    wmask = DW'({mc_pkg::W_MS{1'b1}});      end
      mc_pkg::A_BLK_REFRESH_MS: begin rd = DW'(blk_refresh_ms); wmask = DW'({mc_pkg::W_MS{1'b1}});      end
      mc_pkg::A_IOC_ABS_K:      begin rd = DW'(ioc_abs_k);      wmask = DW'({mc_pkg::W_K{1'b1}});       end
      mc_pkg::A_PCW_MS:         begin rd = DW'(pcw_ms);         wmask = DW'({mc_pkg::W_MS{1'b1}});      end
      mc_pkg::A_OC_DROP_MS:     begin rd = DW'(oc_drop_ms);     wmask = DW'({mc_pkg::W_MS{1'b1}});      end
      mc_pkg::A_PSTATUS:        begin rd = pstatus;             writable = 1'b0; end
      mc_pkg::A_BLK_CNT:        begin rd = {tx_cnt, rx_cnt};    writable = 1'b0; end
      mc_pkg::A_BLK_ERR:        begin rd = DW'(blk_err);        writable = 1'b0; end
      default:                  begin own = 1'b0; writable = 1'b0; end
    endcase
    status = (cmd_write && !writable) ? mc_pkg::RS_READ_ONLY : mc_pkg::RS_OK;
  end

  assign wr = cmd_valid && cmd_write && own && writable;
  assign wv = cmd_data & wmask;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      role_pole      <= mc_pkg::RST_ROLE;
      node_id        <= mc_pkg::RST_NODE_ID;
      pctrl          <= mc_pkg::RST_PCTRL;
      t_wait_ms      <= mc_pkg::RST_T_WAIT_MS;
      t_backup_ms    <= mc_pkg::RST_T_BACKUP_MS;
      blk_hold_ms    <= mc_pkg::RST_BLK_HOLD_MS;
      blk_refresh_ms <= mc_pkg::RST_BLK_REFRESH_MS;
      ioc_abs_k      <= RV_IOC_ABS_K;
      pcw_ms         <= mc_pkg::RST_PCW_MS;
      oc_drop_ms     <= mc_pkg::RST_OC_DROP_MS;
      rx_cnt         <= '0;
      tx_cnt         <= '0;
      own_q          <= 1'b0;
      own_status_q   <= '0;
      own_data_q     <= '0;
    end else begin
      if (cmd_valid) begin
        own_q        <= own;
        own_status_q <= status;
        own_data_q   <= (status != mc_pkg::RS_OK) ? '0 : (cmd_write ? wv : rd);
      end
      if (wr) begin
        case (cmd_addr)
          mc_pkg::A_ROLE:           role_pole      <= wv[0];
          mc_pkg::A_NODE_ID:        node_id        <= wv[mc_pkg::W_NODE_ID-1:0];
          mc_pkg::A_PCTRL:          pctrl          <= wv[mc_pkg::W_PCTRL-1:0];
          mc_pkg::A_T_WAIT_MS:      t_wait_ms      <= wv[mc_pkg::W_MS-1:0];
          mc_pkg::A_T_BACKUP_MS:    t_backup_ms    <= wv[mc_pkg::W_MS-1:0];
          mc_pkg::A_BLK_HOLD_MS:    blk_hold_ms    <= wv[mc_pkg::W_MS-1:0];
          mc_pkg::A_BLK_REFRESH_MS: blk_refresh_ms <= wv[mc_pkg::W_MS-1:0];
          mc_pkg::A_IOC_ABS_K:      ioc_abs_k      <= wv[mc_pkg::W_K-1:0];
          mc_pkg::A_PCW_MS:         pcw_ms         <= wv[mc_pkg::W_MS-1:0];
          mc_pkg::A_OC_DROP_MS:     oc_drop_ms     <= wv[mc_pkg::W_MS-1:0];
          default: ;
        endcase
      end
      if (cnt_rst)                           rx_cnt <= '0;
      else if (blk_rx && rx_cnt != CNT_MAX)  rx_cnt <= rx_cnt + CNT_ONE;
      if (cnt_rst)                           tx_cnt <= '0;
      else if (blk_sent && tx_cnt != CNT_MAX) tx_cnt <= tx_cnt + CNT_ONE;
    end
  end

  // reply: reg_file's, with status and data replaced for 0x60-0x6E
  assign rep_valid  = rep_valid_i;
  assign rep_addr   = rep_addr_i;
  assign rep_status = own_q ? own_status_q : rep_status_i;
  assign rep_data   = own_q ? own_data_q : rep_data_i;

`ifndef SYNTHESIS
  a_reply_own: assert property (@(posedge clk) disable iff (!rst_n)
    cmd_valid && own |=> rep_valid && own_q)
    else $error("prot_regs: no reply for a pole register");                          // REQ-28
`endif

endmodule
