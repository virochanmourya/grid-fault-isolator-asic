# LTGFI-180 · QFN-40

**Concept package: chip signed off, not fabricated**

Top view. Pin 1 is at the top of the west edge. Numbering proceeds counter-clockwise. EP is the exposed pad,
connected to GND and the die's VSS substrate through the five DVSS down-bonds.

## Concept dimensions

| Dimension or convention | Value used | Source |
|---|---|---|
| Body and terminal layout | 6.00 × 6.00 mm, 40 leads, 10 per side, 0.50 mm pitch | Requested MO-220-style concept and TI RHA0040B outline |
| Terminal width | 0.22 mm | Midpoint of the reference drawing's 0.17–0.27 mm width |
| Terminal radial length | 0.35 mm, with outer ends at the nominal package edge | Concept choice within the reference drawing's 0.30–0.50 mm range |
| Lead bond target | Centre of the terminal's inner edge, 2.65 mm from package centre | Concept proxy derived from body size and radial length |
| Exposed pad | 4.15 × 4.15 mm, centred, shown square | Nominal EP from the reference drawing, with corner detail omitted |
| Die and location | 2.001 × 2.001 mm, centred, with GDS orientation preserved | Full16 GDS layer 81/0 and centred-die concept choice |
| Bond-pad openings | 36 at 60 × 60 µm, centres 58 µm in from the die edge | GDS layer 37/0, `Bondpad_5LM` cells. S 11, W 9, E 8, N 8. The two `brk5` cells have no opening |
| EP bond targets | 0.25 mm outside the die edge, with tangential offsets selected in 0.05 mm steps up to 0.20 mm | Concept routing coordinates in `bonding.json` |
| Screening thresholds | 2.5 mm projected length and 45° from the outward pad normal | Stage 1 brief |

The reference is a dimensional example for this QFN concept. Internal lead-frame geometry, die attach, bond footprints,
loop heights and assembly tolerances require a packaging-vendor drawing. The plotted 2D lengths are straight centre-to-tip
distances. The EP entries use the same measurement to the chosen EP landing.

[TI RHA0040B package outline, drawing 4219052/A](https://www.ti.com/cn/lit/ml/qfnd047r/qfnd047r.pdf)

Die inputs are the [full16 GDS](../gf180_chip/signoff/full16/final/gds/lora_pole_chip.gds.gz),
[side lists](../gf180_chip/pads.json) and [die pin table](../gf180_chip/pin_table.md).

## Package pins

| Package pin | Side | Pad instance | Signal | Dir | Notes |
|---:|---|---|---|---|---|
| 1 | W | — | NC | — | Unbonded |
| 2 | W | `u_pad_trip_led` | trip_led | out (16 mA, fast) | — |
| 3 | W | `u_pad_uart_tx` | uart_tx | out (16 mA, fast) | — |
| 4 | W | `u_pad_uart_rx` | uart_rx | in | Pull-up |
| 5 | W | `u_pad_teensy_rx` | teensy_rx | in | Pull-up |
| 6 | W | `u_pad_rearm_btn_n` | rearm_btn_n | in (Schmitt) | Pull-up |
| 7 | W | `u_pad_rst_n` | rst_n | in (Schmitt) | Pull-up |
| 8 | W | `u_pad_clk` | clk | in (Schmitt) | — |
| 9 | W | `u_pad_dvdd_w` | DVDD = VDD 3.3 V | power | — |
| 10 | W | — | NC | — | Unbonded |
| 11 | S | `u_pad_pole_id0` | pole_id[0] | in | Pull-down |
| 12 | S | `u_pad_vpp` | VPP = programming supply (5 V ASSUMED) | analog (VPP) | **5 V programming supply** in the isolated VPP section |
| 13 | S | `u_pad_dvdd_vpp` | DVDD5 = programming supply (5 V ASSUMED) | power (VPP section) | **5 V programming supply** in the isolated VPP section |
| 14 | S | `u_pad_pole_id1` | pole_id[1] | in | Pull-down |
| 15 | S | `u_pad_pole_id2` | pole_id[2] | in | Pull-down |
| 16 | S | `u_pad_pole_id3` | pole_id[3] | in | Pull-down |
| 17 | S | `u_pad_dvdd_s` | DVDD = VDD 3.3 V | power | — |
| 18 | S | `u_pad_pole_id4` | pole_id[4] | in | Pull-down |
| 19 | S | `u_pad_pole_id5` | pole_id[5] | in | Pull-down |
| 20 | S | — | NC | — | Unbonded |
| 21 | E | — | NC | — | Unbonded |
| 22 | E | `u_pad_dvdd_e` | DVDD = VDD 3.3 V | power | — |
| 23 | E | `u_pad_pole_id6` | pole_id[6] | in | Pull-down |
| 24 | E | `u_pad_pole_id7` | pole_id[7] | in | Pull-down |
| 25 | E | `u_pad_eol` | eol | in | Pull-down |
| 26 | E | `u_pad_chan0` | chan[0] | in | Pull-down |
| 27 | E | `u_pad_chan1` | chan[1] | in | Pull-down |
| 28 | E | `u_pad_relay_en` | relay_en | out (16 mA, fast) | — |
| 29 | E | — | NC | — | Unbonded |
| 30 | E | — | NC | — | Unbonded |
| 31 | N | — | NC | — | Unbonded |
| 32 | N | — | NC | — | Unbonded |
| 33 | N | `u_pad_sx_dio0` | sx_dio0 | in | Pull-down |
| 34 | N | `u_pad_sx_nreset` | sx_nreset | out (16 mA, fast) | — |
| 35 | N | `u_pad_sx_miso` | sx_miso | in | Pull-down |
| 36 | N | `u_pad_sx_mosi` | sx_mosi | out (16 mA, fast) | — |
| 37 | N | `u_pad_sx_sck` | sx_sck | out (16 mA, fast) | — |
| 38 | N | `u_pad_sx_nss` | sx_nss | out (16 mA, fast) | — |
| 39 | N | `u_pad_dvdd_n` | DVDD = VDD 3.3 V | power | — |
| 40 | N | — | NC | — | Unbonded |
| EP | S | `u_pad_dvss_vpp` | GND (VSS) | Ground | Down-bond to exposed pad |
| EP | S | `u_pad_dvss_s` | GND (VSS) | Ground | Down-bond to exposed pad |
| EP | W | `u_pad_dvss_w` | GND (VSS) | Ground | Down-bond to exposed pad |
| EP | E | `u_pad_dvss_e` | GND (VSS) | Ground | Down-bond to exposed pad |
| EP | N | `u_pad_dvss_n` | GND (VSS) | Ground | Down-bond to exposed pad |

## Wire geometry

With 0.40 mm terminals, the best of the two centred south assignments puts `u_pad_pole_id0` on pin 11 at 45.76°. Moving the inner tips 0.05 mm outward using 0.35 mm terminals gives 44.91°. South uses pins 11–19 with pin 20 NC. The 36 projected wire segments do not intersect. Their minimum centreline separation is 0.033 mm.

| Pad instance | Side | Landing | Length (mm) | Off normal (°) | Flags |
|---|---|---:|---:|---:|---|
| `u_pad_pole_id0` | S | 11 | 2.411 | 44.91 | — |
| `u_pad_vpp` | S | 12 | 2.234 | 40.16 | — |
| `u_pad_dvdd_vpp` | S | 13 | 2.001 | 31.44 | — |
| `u_pad_pole_id1` | S | 14 | 1.838 | 21.71 | — |
| `u_pad_pole_id2` | S | 15 | 1.731 | 9.41 | — |
| `u_pad_pole_id3` | S | 16 | 1.711 | 3.82 | — |
| `u_pad_dvdd_s` | S | 17 | 1.782 | 16.66 | — |
| `u_pad_pole_id4` | S | 18 | 1.934 | 28.00 | — |
| `u_pad_pole_id5` | S | 19 | 2.149 | 37.39 | — |
| `u_pad_trip_led` | W | 2 | 2.181 | 38.48 | — |
| `u_pad_uart_tx` | W | 3 | 1.973 | 30.05 | — |
| `u_pad_uart_rx` | W | 4 | 1.816 | 19.93 | — |
| `u_pad_teensy_rx` | W | 5 | 1.726 | 8.33 | — |
| `u_pad_rearm_btn_n` | W | 6 | 1.712 | 3.99 | — |
| `u_pad_rst_n` | W | 7 | 1.776 | 15.95 | — |
| `u_pad_clk` | W | 8 | 1.910 | 26.65 | — |
| `u_pad_dvdd_w` | W | 9 | 2.102 | 35.68 | — |
| `u_pad_dvdd_e` | E | 22 | 2.110 | 35.97 | — |
| `u_pad_pole_id6` | E | 23 | 1.923 | 27.40 | — |
| `u_pad_pole_id7` | E | 24 | 1.788 | 17.27 | — |
| `u_pad_eol` | E | 25 | 1.717 | 5.92 | — |
| `u_pad_chan0` | E | 26 | 1.717 | 5.92 | — |
| `u_pad_chan1` | E | 27 | 1.788 | 17.27 | — |
| `u_pad_relay_en` | E | 28 | 1.923 | 27.40 | — |
| `u_pad_sx_dio0` | N | 33 | 1.923 | 27.40 | — |
| `u_pad_sx_nreset` | N | 34 | 1.788 | 17.27 | — |
| `u_pad_sx_miso` | N | 35 | 1.717 | 5.92 | — |
| `u_pad_sx_mosi` | N | 36 | 1.717 | 5.92 | — |
| `u_pad_sx_sck` | N | 37 | 1.788 | 17.27 | — |
| `u_pad_sx_nss` | N | 38 | 1.923 | 27.40 | — |
| `u_pad_dvdd_n` | N | 39 | 2.110 | 35.97 | — |
| `u_pad_dvss_vpp` | S | EP | 0.367 | 33.00 | — |
| `u_pad_dvss_s` | S | EP | 0.367 | 33.00 | — |
| `u_pad_dvss_w` | W | EP | 0.367 | 33.00 | — |
| `u_pad_dvss_e` | E | EP | 0.367 | 33.00 | — |
| `u_pad_dvss_n` | N | EP | 0.367 | 33.00 | — |
