// -----------------------------------------------------------------------------
// bu_debounce  (bring-up harness, board level)
// 2-FF synchroniser per input, then the level is accepted after it has been stable
// for T_MS. rise pulses for one clock on an accepted 0 -> 1.
// -----------------------------------------------------------------------------
module bu_debounce #(
  parameter int unsigned CLK_HZ = 100_000_000,
  parameter int unsigned N      = 1,
  parameter int unsigned T_MS   = 10
) (
  input  logic         clk,
  input  logic         rst_n,
  input  logic [N-1:0] in,
  output logic [N-1:0] level,
  output logic [N-1:0] rise
);
  localparam int unsigned CMAX = CLK_HZ / 1000 * T_MS;
  localparam int unsigned CW   = $clog2(CMAX + 1);

  logic [N-1:0] s0, s1;
  always_ff @(posedge clk) begin
    if (!rst_n) begin s0 <= '0; s1 <= '0; end
    else begin s0 <= in; s1 <= s0; end
  end

  for (genvar i = 0; i < N; i++) begin : g_db
    logic [CW-1:0] cnt;
    always_ff @(posedge clk) begin
      if (!rst_n) begin
        cnt <= '0; level[i] <= 1'b0; rise[i] <= 1'b0;
      end else begin
        rise[i] <= 1'b0;
        if (s1[i] == level[i]) begin
          cnt <= '0;
        end else if (cnt == CW'(CMAX)) begin
          cnt      <= '0;
          level[i] <= s1[i];
          rise[i]  <= s1[i];
        end else begin
          cnt <= cnt + CW'(1);
        end
      end
    end
  end
endmodule

