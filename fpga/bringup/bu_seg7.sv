// -----------------------------------------------------------------------------
// bu_seg7  (bring-up harness, board level)
// 4-digit hex display, multiplexed at CLK_HZ / 2^17 per digit (~763 Hz at 100 MHz),
// Basys 3 polarity (anodes and segments active low). dots[i] lights digit i's dp.
// -----------------------------------------------------------------------------
module bu_seg7 (
  input  logic        clk,
  input  logic        rst_n,
  input  logic [15:0] value,
  input  logic [3:0]  dots,
  output logic [6:0]  seg,      // {g,f,e,d,c,b,a}, active low
  output logic        dp,       // active low
  output logic [3:0]  an        // active low
);
  logic [18:0] div;
  logic [1:0]  d;
  logic [3:0]  nib;
  always_ff @(posedge clk) begin
    if (!rst_n) div <= '0;
    else        div <= div + 19'd1;
  end
  assign d   = div[18:17];
  assign nib = value[d*4 +: 4];
  always_comb begin
    an = 4'b1111;
    an[d] = 1'b0;
    dp = ~dots[d];
    case (nib)                   //  gfedcba, 1 = segment on (inverted below)
      4'h0: seg = ~7'b0111111;
      4'h1: seg = ~7'b0000110;
      4'h2: seg = ~7'b1011011;
      4'h3: seg = ~7'b1001111;
      4'h4: seg = ~7'b1100110;
      4'h5: seg = ~7'b1101101;
      4'h6: seg = ~7'b1111101;
      4'h7: seg = ~7'b0000111;
      4'h8: seg = ~7'b1111111;
      4'h9: seg = ~7'b1101111;
      4'hA: seg = ~7'b1110111;
      4'hB: seg = ~7'b1111100;
      4'hC: seg = ~7'b0111001;
      4'hD: seg = ~7'b1011110;
      4'hE: seg = ~7'b1111001;
      default: seg = ~7'b1110001;
    endcase
  end
endmodule
