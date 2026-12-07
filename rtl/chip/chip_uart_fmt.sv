// -----------------------------------------------------------------------------
// chip_uart_fmt  (GF180 chip; copy of fpga/bringup/bu_uart_fmt.sv, 1 Dec 2026)
// Event FIFO + ASCII line printer for the status UART. Each event is printed as
//   <tag> <f0> <f1> ... <f(n-1)>\r\n
// with every field as 6 hex digits (24 bits).
// Change from bu_uart_fmt: ev_rdy (= FIFO not full) so the caller keeps an event pending until
// the FIFO takes it (no loss with a shallow FIFO: an entry is 8 + 3 + NF*24 bits, all flip-flops
// in the ASIC), and DEPTH defaults to 4. Events pushed while full are still counted in ovf.
//
// Parameters : CLK_HZ, BAUD, DEPTH (power of two, >= 2), NF (max fields per event)
// Ports      : ev_push/ev_tag/ev_n/ev_f   in   one event per push (taken when ev_rdy)
//              ev_rdy                     out  FIFO not full
//              txd                        out  UART line (8N1, idle high)
//              ovf                        out  8-bit count of pushes refused while full (saturating)
// -----------------------------------------------------------------------------
module chip_uart_fmt #(
  parameter int unsigned CLK_HZ = 100_000_000,
  parameter int unsigned BAUD   = 115_200,
  parameter int unsigned DEPTH  = 4,
  parameter int unsigned NF     = 6
) (
  input  logic             clk,
  input  logic             rst_n,
  input  logic             ev_push,
  input  logic [7:0]       ev_tag,
  input  logic [2:0]       ev_n,
  input  logic [NF*24-1:0] ev_f,
  output logic             ev_rdy,
  output logic             txd,
  output logic [7:0]       ovf
);

  localparam int unsigned W  = 8 + 3 + NF * 24;
  localparam int unsigned AW = $clog2(DEPTH);

  logic [W-1:0]  mem [DEPTH];
  logic [AW:0]   wp, rp;
  logic          full, empty;

  assign full  = (wp[AW] != rp[AW]) && (wp[AW-1:0] == rp[AW-1:0]);
  assign empty = (wp == rp);
  assign ev_rdy = !full;

  always_ff @(posedge clk) begin
    if (ev_push && !full) mem[wp[AW-1:0]] <= {ev_tag, ev_n, ev_f};
  end

  // ---- line printer ----
  logic [W-1:0] cur;
  logic         active;
  logic [2:0]   fi;          // field index
  logic [2:0]   ci;          // 0 = separator, 1..6 = hex digits (MSB first)
  logic [1:0]   ph;          // 0 tag, 1 fields, 2 CR, 3 LF
  logic [7:0]   ch;
  logic         u_start, u_ready, u_busy;

  function automatic logic [7:0] hexc(input logic [3:0] v);
    hexc = (v < 4'd10) ? (8'h30 + {4'h0, v}) : (8'h37 + {4'h0, v});
  endfunction

  logic [23:0] fld;
  logic [3:0]  nib;
  assign fld = cur[fi*24 +: 24];
  always_comb begin
    case (ci)
      3'd1:    nib = fld[23:20];
      3'd2:    nib = fld[19:16];
      3'd3:    nib = fld[15:12];
      3'd4:    nib = fld[11:8];
      3'd5:    nib = fld[7:4];
      default: nib = fld[3:0];
    endcase
    case (ph)
      2'd0:    ch = cur[W-1 -: 8];
      2'd1:    ch = (ci == 3'd0) ? 8'h20 : hexc(nib);
      2'd2:    ch = 8'h0D;
      default: ch = 8'h0A;
    endcase
  end

  assign u_start = active && u_ready;

  uart_tx #(.CLK_HZ(CLK_HZ), .BAUD(BAUD)) u_tx (
    .clk(clk), .rst_n(rst_n), .data(ch), .start(u_start), .ready(u_ready), .busy(u_busy), .tx(txd)
  );

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      wp <= '0; rp <= '0; ovf <= '0;
      cur <= '0; active <= 1'b0; fi <= '0; ci <= '0; ph <= '0;
    end else begin
      if (ev_push) begin
        if (!full) wp <= wp + 1'b1;
        else if (ovf != 8'hFF) ovf <= ovf + 8'd1;
      end
      if (!active) begin
        if (!empty) begin
          cur    <= mem[rp[AW-1:0]];
          rp     <= rp + 1'b1;
          active <= 1'b1;
          ph     <= 2'd0; fi <= '0; ci <= '0;
        end
      end else if (u_start) begin                      // character accepted: advance
        case (ph)
          2'd0: ph <= (cur[W-9 -: 3] == 3'd0) ? 2'd2 : 2'd1;
          2'd1: begin
            if (ci == 3'd6) begin
              ci <= '0;
              if (fi == cur[W-9 -: 3] - 3'd1) ph <= 2'd2;
              else fi <= fi + 3'd1;
            end else begin
              ci <= ci + 3'd1;
            end
          end
          2'd2: ph <= 2'd3;
          default: active <= 1'b0;
        endcase
      end
    end
  end

  logic unused_ok;
  assign unused_ok = &{1'b0, u_busy};

endmodule
