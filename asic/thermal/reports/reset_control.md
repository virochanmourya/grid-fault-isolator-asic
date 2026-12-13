# Full16 activity annotation control

CALCULATED using the same typical-corner OpenSTA 2.7.0 setup and full16 nominal RC as the [power summary](summary.csv). The control held the chip's reset pad at zero for 100 µs while the 20 MHz clock kept running. XSim ran the same zero-delay gate-level snapshot. Both VCDs annotated 84,426 of 86,033 reported pins. The VCD timescale was 1 ps, the SDC clock period was 50.00 ns, and the full audit window was 27.350 ms.

| Activity | Internal (mW) | Switching (mW) | Leakage (mW) | Total (mW) | Clock group (mW) | Switching outside Clock (µW) |
|---|---:|---:|---:|---:|---:|---:|
| Default | 21.32815 | 6.51919 | 0.003141 | 27.85048 | 13.04592 | 114.958 |
| Full-window VCD | 21.33353 | 6.55561 | 0.003188 | 27.89233 | 13.04592 | 151.385 |
| Reset-held VCD | 21.22700 | 6.45045 | 0.003143 | 27.68059 | 13.04592 | 46.217 |

Switching outside the Clock group fell **69.47%** with reset held. The group retained the same power and the clock input showed 4,000 known transitions in the 100 µs control. This isolates the effect of the VCD data activity from the sustained clock load.

| Activity across all 3,420 flop Q pins | Mean transitions per cycle | Median | Pins at zero |
|---|---:|---:|---:|
| Full VCD, known binary edges | 0.00421749 | 0 | 1,842 (53.86%) |
| OpenSTA, default | 0.00105263 | 0 | 3,385 (98.98%) |
| OpenSTA, full VCD | 0.00421849 | 9.14075 × 10⁻⁷ | 44 (1.29%) |

The raw count includes 41 outputs that stayed unknown throughout the window. The raw counter excludes transitions involving unknown states. OpenSTA may count these as partial transitions. The 15 highest-power instances were the same in both modes, comprising the clock input pad and 14 clock buffers. OpenSTA assigned each of their outputs two transitions per cycle.
