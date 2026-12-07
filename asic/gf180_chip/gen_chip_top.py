#!/usr/bin/env python3
"""gen_chip_top.py - writes the pad-ring top src/lora_pole_chip.sv and the pad side lists (pads.json) for the
LibreLane Chip flow, from one table (PADS below), so the Verilog instances and the PAD_* side lists cannot differ.

GF180MCU gf180mcu_fd_io pads (75 x 350 um, corner 355 x 355 um). With the foundry fd_io cells the IO and core supply
rings are shorted (VDD = DVDD, VSS = DVSS): one 3.3 V supply for IO and core (liberty corners 3v30 / 3v00 / 3v60 for
the mcu7t5v0 cells, 3v30 / 2v97 / 3v63 for the pads).
Inputs: in_c (CMOS) or in_s (Schmitt) with weak pull-up / pull-down as listed. Outputs: bi_t with OE = 1, IE = 0,
CS = 0, SL = 0 (fast slew), PDRV1:0 = 11 (16 mA), no pull. Was SL = 1 / 4 mA until 3 Dec 2026: run full8 PAD slew into
the ASSUMED 10 pF board load 10.23 ns at ss_125C_2v97 (5.62 ns tt) against the 3.0 ns port limit; liberty at 10 pF:
16 mA fast 2.54 ns ss / 1.39 ns tt (pad delay A -> PAD 6.2 -> 3.7 ns tt, 11.5 -> 6.6 ns ss). Cost: faster edges (more simultaneous-switching
noise) on 7 outputs. No bi_t setting meets the PAD pin's 1.0 ns max_transition at 10 pF (waiver, stages log).
VPP section (branch gf180-efuse-vpp5, 4 Dec 2026): the eFuse program supply VPP (5 V ASSUMED, only while programming)
enters through gf180mcu_fd_io__asig_5p0, whose ESD diode ASIG5V -> DVDD would clamp 5 V into the 3.3 V ring. So the
pad sits in its own IO power section on the south side: brk5 | dvss (DVSS = VSS) | asig_5p0 (VPP) | dvdd (DVDD5) |
brk5. brk5 cuts DVDD, DVSS and VDD and keeps VSS (checked on the PDK GDS); the section's dvdd pad ties its VDD rail
rows to DVDD5 (one isolated net, internal wire DVDD5), its dvss pad ties DVSS to VSS. DVDD5 and VPP come from the
programming supply (one 5 V rail on both pads), 0 V / open otherwise. The macro efuse_bank24 (asic/efuse) is placed
flipped right above the section; wide metal-2 straps (pdn_cfg_chip.tcl) join asig_5p0 -> macro VPP and the section's
dvss -> macro VSS feed.
The VDD pins of the section's asig_5p0 and dvss pads (their VDD rail rows = DVDD5) are NOT connected in this file:
LibreLane's floorplan applies the cell rule '.*' / VDD -> VDD to every VDD pin before Odb.SetPowerConnections, which
then cannot move them (0 connections, flow error, probe1 4 Dec 2026). pdn_cfg_chip.tcl moves them to DVDD5 (later
non-forced global_connect calls keep it); LVS against the powered netlist checks the result.
    python3 asic/gf180_chip/gen_chip_top.py        (from the project root)
"""
import json
import os

HERE = os.path.dirname(os.path.abspath(__file__))

# (side, port, kind, pull) in placement order along each side; kind: in_c, in_s, out, dvdd, dvss
PADS = {
    "WEST":  [("dvdd_w", "dvdd", None), ("clk", "in_s", None), ("rst_n", "in_s", "PU"),
              ("rearm_btn_n", "in_s", "PU"), ("teensy_rx", "in_c", "PU"), ("uart_rx", "in_c", "PU"),
              ("uart_tx", "out", None), ("trip_led", "out", None), ("dvss_w", "dvss", None)],
    # south (13 cells, gap 28 um, first pad at x 415): pole_id[0] first because a power pad at x 415-490 lies under
    # the core ring's west Metal4 leg (x 413-436): pdngen ran the leg into dvdd_s's Metal2 DVDD pins with a via stack
    # (run full14: Magic DRC 439 + illegal overlap 282, all at x 426-436, y 371-374). dvdd_s at x 1202-1277 is clear
    # of both ring legs and of every Metal4 stripe (1153.8 / 1157.1, 1307.4); the VPP section keeps x 518-865.
    "SOUTH": [("pole_id[0]", "in_c", "PD"), ("brk5_a", "brk5", None), ("dvss_vpp", "dvss5", None), ("vpp", "asig", None),
              ("dvdd_vpp", "dvdd5", None), ("brk5_b", "brk5", None)] +
             [(f"pole_id[{k}]", "in_c", "PD") for k in (1, 2, 3)] + [("dvdd_s", "dvdd", None)] +
             [(f"pole_id[{k}]", "in_c", "PD") for k in (4, 5)] + [("dvss_s", "dvss", None)],
    "EAST":  [("dvdd_e", "dvdd", None), ("pole_id[6]", "in_c", "PD"), ("pole_id[7]", "in_c", "PD"),
              ("eol", "in_c", "PD"), ("chan[0]", "in_c", "PD"), ("chan[1]", "in_c", "PD"),
              ("relay_en", "out", None), ("dvss_e", "dvss", None)],
    "NORTH": [("dvdd_n", "dvdd", None), ("sx_nss", "out", None), ("sx_sck", "out", None),
              ("sx_mosi", "out", None), ("sx_miso", "in_c", "PD"), ("sx_nreset", "out", None),
              ("sx_dio0", "in_c", "PD"), ("dvss_n", "dvss", None)],
}
CELL = {"in_c": "gf180mcu_fd_io__in_c", "in_s": "gf180mcu_fd_io__in_s", "out": "gf180mcu_fd_io__bi_t",
        "dvdd": "gf180mcu_fd_io__dvdd", "dvss": "gf180mcu_fd_io__dvss", "brk5": "gf180mcu_fd_io__brk5",
        "dvss5": "gf180mcu_fd_io__dvss", "dvdd5": "gf180mcu_fd_io__dvdd", "asig": "gf180mcu_fd_io__asig_5p0"}
PWR = ("dvdd", "dvss", "brk5", "dvss5", "dvdd5")       # no signal port
N_FUSE = 24
BUS_W = {"pole_id": 8, "chan": 2}


def inst_name(port):
    return "u_pad_" + port.replace("[", "").replace("]", "")


def pad_net(port):                       # pad-side top-level port
    if "[" in port:
        b, k = port[:-1].split("[")
        return f"{b}_PAD[{k}]"
    return f"{port}_PAD"


def core_net(port):
    if "[" in port:
        b, k = port[:-1].split("[")
        return f"{b}_c[{k}]"
    return f"{port}_c"


def main():
    sig = [(p, k, pu) for side in PADS.values() for (p, k, pu) in side if k not in PWR + ("asig",)]
    seen_bus, ports = set(), []
    for p, k, _ in sig:
        if "[" in p:
            b = p.split("[")[0]
            if b not in seen_bus:
                seen_bus.add(b)
                ports.append(f"  inout  wire [{BUS_W[b] - 1}:0] {b}_PAD")
        else:
            ports.append(f"  inout  wire       {p}_PAD")
    ports.append("  inout  wire       vpp_PAD")                 # eFuse program supply (asig_5p0, 5 V section)
    L = ["// -----------------------------------------------------------------------------",
         "// lora_pole_chip  (GENERATED by asic/gf180_chip/gen_chip_top.py; do not edit by hand)",
         "// GF180MCU pole-node chip: gf180mcu_fd_io pad ring around lora_pole_core (rtl/chip/lora_pole_core.sv).",
         "// One 3.3 V supply: the fd_io cells short the IO (DVDD/DVSS) and core (VDD/VSS) rings.",
         f"// {len(sig)} signal pads + {sum(1 for s in PADS.values() for x in s if x[1] in ('dvdd', 'dvss'))} power pads; "
         "inputs in_c / in_s (weak pulls as listed in the generator), outputs bi_t (OE 1, IE 0, 16 mA, fast slew).",
         "// South: 5 V VPP section brk5 | dvss | asig_5p0 (vpp_PAD) | dvdd (DVDD5) | brk5 for the eFuse bank efuse_bank24",
         "// (macro u_efuse, asic/efuse); DVDD5 = programming supply of that section only (see gen_chip_top.py).",
         "// -----------------------------------------------------------------------------",
         "module lora_pole_chip (",
         "`ifdef USE_POWER_PINS",
         "  inout  wire       VDD,", "  inout  wire       VSS,", "  inout  wire       DVDD,", "  inout  wire       DVSS,",
         "`endif"]
    L.append(",\n".join(ports))
    L.append(");")
    L.append("")
    L.append("`ifdef USE_POWER_PINS")
    L.append("  assign VDD = DVDD;                      // fd_io: IO and core rings shorted in the pad cells")
    L.append("  assign VSS = DVSS;")
    L.append("  wire DVDD5;                             // VPP section supply (brk5 on both sides): programming only")
    L.append("`endif")
    L.append("")
    for b, w in BUS_W.items():
        L.append(f"  wire [{w - 1}:0] {b}_c;")
    for p, k, _ in sig:
        if "[" not in p:
            L.append(f"  wire {p}_c;")
    L.append("  wire        fuse_rd_en, fuse_rd_latch, fuse_q;")
    L.append(f"  wire [{N_FUSE - 1}:0] fuse_rd_sel, fuse_pgm;")
    L.append("")
    pw = "`ifdef USE_POWER_PINS\n    .DVDD(DVDD), .DVSS(DVSS), .VDD(VDD), .VSS(VSS),\n`endif"
    for side, pads in PADS.items():
        L.append(f"  // ---- {side} ----")
        for p, k, pu in pads:
            n = inst_name(p)
            if k == "dvdd":
                L.append(f"  (* keep *) {CELL[k]} {n} (\n`ifdef USE_POWER_PINS\n    .DVDD(DVDD), .DVSS(DVSS), .VSS(VSS)\n`endif\n  );")
            elif k == "dvss":
                L.append(f"  (* keep *) {CELL[k]} {n} (\n`ifdef USE_POWER_PINS\n    .DVDD(DVDD), .DVSS(DVSS), .VDD(VDD)\n`endif\n  );")
            elif k == "brk5":
                L.append(f"  (* keep *) {CELL[k]} {n} (\n`ifdef USE_POWER_PINS\n    .VSS(VSS)\n`endif\n  );")
            elif k == "dvss5":
                L.append(f"  (* keep *) {CELL[k]} {n} (     // VDD (= DVDD5) connected in pdn_cfg_chip.tcl\n`ifdef USE_POWER_PINS\n    .DVDD(DVDD5), .DVSS(DVSS)\n`endif\n  );")
            elif k == "dvdd5":
                L.append(f"  (* keep *) {CELL[k]} {n} (\n`ifdef USE_POWER_PINS\n    .DVDD(DVDD5), .DVSS(DVSS), .VSS(VSS)\n`endif\n  );")
            elif k == "asig":
                L.append(f"  (* keep *) {CELL[k]} {n} (     // VDD (= DVDD5) connected in pdn_cfg_chip.tcl\n`ifdef USE_POWER_PINS\n    .DVDD(DVDD5), .DVSS(DVSS), .VSS(VSS),\n`endif\n"
                         f"    .ASIG5V(vpp_PAD)\n  );")
            elif k in ("in_c", "in_s"):
                pu_v = "1'b1" if pu == "PU" else "1'b0"
                pd_v = "1'b1" if pu == "PD" else "1'b0"
                L.append(f"  {CELL[k]} {n} (\n{pw}\n    .PU({pu_v}), .PD({pd_v}), .PAD({pad_net(p)}), .Y({core_net(p)})\n  );")
            else:
                L.append(f"  {CELL[k]} {n} (\n{pw}\n    .CS(1'b0), .SL(1'b0), .IE(1'b0), .OE(1'b1), .PU(1'b0), .PD(1'b0), "
                         f".PDRV0(1'b1), .PDRV1(1'b1),\n    .A({core_net(p)}), .PAD({pad_net(p)}), .Y()\n  );")
    L.append("")
    L.append("  lora_pole_core u_core (")
    conns = []
    for p in ["clk", "rst_n", "rearm_btn_n", "teensy_rx", "relay_en", "trip_led", "sx_nss", "sx_sck", "sx_mosi",
              "sx_miso", "sx_nreset", "sx_dio0", "uart_tx", "uart_rx", "pole_id", "eol", "chan"]:
        conns.append(f"    .{p}({p}_c)")
    conns += ["    .fuse_rd_en(fuse_rd_en)", "    .fuse_rd_latch(fuse_rd_latch)", "    .fuse_rd_sel(fuse_rd_sel)",
              "    .fuse_pgm(fuse_pgm)", "    .fuse_q(fuse_q)"]
    L.append(",\n".join(conns))
    L.append("  );")
    L.append("")
    L.append("  // eFuse bank (analog macro, asic/efuse): VPP straight from the asig_5p0 pad (wide strap in the layout)")
    fz = ["`ifdef USE_POWER_PINS\n    .VDD(VDD), .VSS(VSS),\n`endif",
          "    .VPP(vpp_PAD), .RD_EN(fuse_rd_en), .RD_LATCH(fuse_rd_latch), .Q(fuse_q),"]
    fz.append("    " + ", ".join(f".RD_SEL{i}(fuse_rd_sel[{i}])" for i in range(N_FUSE)) + ",")
    fz.append("    " + ", ".join(f".PGM{i}(fuse_pgm[{i}])" for i in range(N_FUSE)))
    L.append("  efuse_bank24 u_efuse (\n" + "\n".join(fz) + "\n  );")
    L.append("")
    L.append("endmodule")
    os.makedirs(os.path.join(HERE, "src"), exist_ok=True)
    with open(os.path.join(HERE, "src", "lora_pole_chip.sv"), "w") as f:
        f.write("\n".join(L) + "\n")
    sides = {f"PAD_{s}": [inst_name(p) for (p, k, pu) in pads] for s, pads in PADS.items()}
    with open(os.path.join(HERE, "pads.json"), "w") as f:
        json.dump(sides, f, indent=2)
    # pin table (markdown) for the results
    rows = ["| Side | Pos | Pad instance | Cell | Signal | Dir | Pull |", "|---|---|---|---|---|---|---|"]
    for s, pads in PADS.items():
        for i, (p, k, pu) in enumerate(pads, 1):
            d = {"in_c": "in", "in_s": "in (Schmitt)", "out": "out (16 mA, fast)", "dvdd": "power", "dvss": "ground",
                 "brk5": "ring break", "dvss5": "ground", "dvdd5": "power (VPP section)", "asig": "analog (VPP)"}[k]
            sigtxt = {"dvdd": "DVDD = VDD 3.3 V", "dvss": "DVSS = VSS 0 V", "brk5": "cuts DVDD/DVSS/VDD, VSS through",
                      "dvss5": "DVSS = VSS 0 V (VPP section)", "dvdd5": "DVDD5 = programming supply (5 V ASSUMED)",
                      "asig": "VPP = programming supply (5 V ASSUMED)"}.get(k, p)
            rows.append(f"| {s} | {i} | {inst_name(p)} | {CELL[k]} | {sigtxt} | {d} | {pu or '-'} |")
    with open(os.path.join(HERE, "pin_table.md"), "w") as f:
        f.write("\n".join(rows) + "\n")
    print(f"{len(sig)} signal pads, {sum(len(v) for v in PADS.values())} pads in all; per side "
          + ", ".join(f"{s} {len(v)}" for s, v in PADS.items()))


if __name__ == "__main__":
    main()
