# LoRa Packet Spec v0.2: support files

> **Design spec v0.2 (historical).** The as-built design differs: no UPS module is fitted (the bench board runs
> from one 5 V adapter, [hardware/wiring/WIRING.md line 256](../hardware/wiring/WIRING.md)), and the RTL accepts only
> BLOCK, LOCKOUT, ACK, EVENT and TEST ([rtl/lora_frame_rx.sv line 8](../rtl/lora_frame_rx.sv)); ISOLATED, TIE_REQ and
> BF_REQ are spec-only. See the README's [Limitations and next steps](../README.md#limitations-and-next-steps) for the
> field power design and the future control-centre close command.

Support files for **LT Grid LoRa Node: Over-the-Air Packet Format v0.2**, the
protocol for the RTL-only LoRa node used for pole protection and house metering. The
full spec (header format, message types, protection state machine, timelines, NV
record, power budgets, eFuse, phase plan, demo cases) is in the spec document
("LT Grid LoRa Node: Over-the-Air Packet Format", not included here).

These three files are the machine-readable part of that spec. If the spec and a file
disagree, the file is the one checked by tools. The header compiles, and the model
reproduces every number quoted in the spec.

| File | What it is | Used by |
| --- | --- | --- |
| `lora_pkt_defs.vh` | Verilog `localparam` header: every field offset, frame length, type code, ACK status, cause/evidence/event code, address constant, SX127x register value, channel Frf word, config register address, NV record layout, eFuse word map, protection-FSM state code and timing constant | RTL (`include` inside a module) and testbenches |
| `lora_pkt_model.py` | Python golden model: bit-exact packer for every message, LoRa time-on-air (Semtech formula), TDMA window, 16-byte NV protection record with CRC and ping-pong recovery, a channel-access engine that computes the spec's timelines, power budgets (holdup, battery, supercap) | Checking numbers, generating test vectors, a PC-side LCU later |
| `pkt_vectors.hex` | Test vectors written by the model: one frame per message type plus two NV records | RTL testbench (encode/decode must match byte for byte) |

## Using the files

### Verilog header

```verilog
module pkt_parser ( /* ... */ );
`include "lora_pkt_defs.vh"
  // e.g. wire [4:0] rx_type = rx_b0[B0_TYPE_MSB:B0_TYPE_LSB];
  //      if (rx_type == T_ISOLATED && rx_len == LEN_ISOLATED) ...
endmodule
```

Syntax check (Icarus Verilog):

```
iverilog -g2005 -I . -o chk your_test.v && vvp chk
```

The header uses plain Verilog-2005 `localparam`s, so it works in Vivado, Verilator,
Yosys and the GF180 flow without SystemVerilog packages.

### Python model

```
python3 lora_pkt_model.py             # frames + airtime, windows, timelines (a)(b)(c)(e), budgets
python3 lora_pkt_model.py --vectors   # also rewrites pkt_vectors.hex
```

It needs only the Python 3 standard library. Useful functions: `toa_p(length, profile)`
gives airtime; `lockout()`, `isolated()`, `ack()`, `tie_req()` and the other packers
build frames; `prec()` / `prec_newest()` build and select NV records; `timelines()`
and `budgets()` reproduce the spec's tables.

### Test-vector format (`pkt_vectors.hex`)

Each vector is two lines:

```
// <description> [<radio profile>] PL=<length>
<length in hex> <byte0> <byte1> ...
```

The bytes are the SX127x FIFO contents only. The radio adds the LoRa PHY header and
the 16-bit payload CRC itself, so neither appears here. `P-FAULT` frames (BLOCK) are
sent with SF6 in implicit-header mode; everything else uses `P-NORM` (SF7, explicit
header). The last two vectors are NV protection records (16 bytes, length `10`).

## Key numbers (v0.2 defaults)

| Item | Value |
| --- | --- |
| P-NORM profile | SF7, BW 125 kHz, CR 4/5, explicit header, CRC on, preamble 8 |
| P-FAULT profile (BLOCK only) | SF6, BW 125 kHz, CR 4/5, implicit header, PL 3, preamble 6 |
| BLOCK airtime | 11.904 ms |
| LOCKOUT / ISOLATED / ACK airtime | 36.096 ms |
| TDMA | 4 turns, 18 ms slots, T0 = 4 ms |
| Trip decision | 76 ms (one BLOCK copy), 148 ms with BLK2X = 1 |
| Fault cleared (normal case) | about 91.5 ms after detection |
| Backup timer | 200 ms + (N_max - position) x 50 ms, current-supervised |
| Config register file | 64 bytes, CRC-8 at 0x3F |
| NV protection record | 16 bytes, two ping-pong slots, written before every relay action |
| eFuse | GF180 `efuse_array`, 16 words x 8 bits (128 bits) |

## Assumptions still to measure

These values appear in the model and the header as assumptions. Update them once the
bench has measured them:

- Relay release plus arc extinction: 15 ms (`T_RLY_OPEN`, `T_RLY_FB_US`)
- Relay operate time: 10 ms (`T_RLY_CLOSE`)
- Detection skew between poles: 3 ms (sets the slot guard)
- Basys 3 board power: about 1.75 W; relay coil 80 mA at 5 V
- UPS module switchover gap: unknown (see the switchover scope test in spec section 11)

## Version

v0.2 (20 Nov 2026). Changes from v0.1: the ISOLATED message (0x06) for corrective
reclose; BF_REQ (0x07) reserved; a 4-bit ACK status; TIE_REQ carries relay evidence
(9 bytes); one BLOCK copy by default; priority inter-frame spaces after the window; a
64-byte config map; the NV protection record; the eFuse map. The full change log is
in the spec.
