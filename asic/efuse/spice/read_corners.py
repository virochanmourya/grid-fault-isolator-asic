#!/usr/bin/env python3
"""SPICE verification of efuse_bank24 (asic/efuse/DESIGN.md, targets 1 and 2), ngspice + GF180 PDK models.

read : transient, one deck per corner. Fuse 4 intact (200 ohm), fuse 5 programmed (900 ohm, pblow=1). Sequence with
       RD_EN high from 0.5 us: select bit 4 (0.5-3.5 us), strobe 3.0-3.5 us -> Q must be 0 at 3.8 us; select bit 5
       (4.0-7.0 us), strobe 6.5-7.0 -> Q = 1 at 7.3 us; bit 4 again (7.5-10.5 us), strobe 10.0-10.5 -> Q = 0 at
       10.8 us (Q has to flip both ways). Comparator offset as a worst-case source in series with the REF input:
       +30 mV (makes reading 1 harder) and -30 mV (makes reading 0 harder). Read current measured in the SNS source.
       Corners: MOS typical/ss/ff/fs/sf x res_typical/res_ss/res_ff x -40/27/125 C x VDD 3.0/3.3/3.6 V.
prog : DC point with VPP = 5.0 V, RD_EN = 0. PGM4 = VDD: current through the intact fuse 4 (>= 20 mA);
       all PGM = 0: VPP leakage of the whole bank (< 1 uA). Corners: MOS x temperature x VDD (res does not apply).
Usage: read_corners.py <outdir>   (writes decks and logs there, prints one line per corner, a summary at the end)
"""
import itertools, os, re, subprocess, sys

PDK = os.environ.get("PDK_ROOT", "/opt/pdk") + "/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/ngspice"
NGSPICE = os.path.expanduser("~/.local/opt/ngspice/bin/ngspice")
HERE = os.path.dirname(os.path.abspath(__file__))
MOS = ["typical", "ss", "ff", "fs", "sf"]
RES = ["res_typical", "res_ss", "res_ff"]
TEMP = [-40, 27, 125]
VDD = [3.0, 3.3, 3.6]
VOS = [0.030, -0.030]
TMAX = os.environ.get("TMAX", "0.1n")


def bank_for_tb():
    """The schematic netlist with test hooks: fuse 5 programmed, 0 V probes in the two current sources, offset source."""
    t = open(os.path.join(HERE, "efuse_bank24.spice")).read()
    bit = t[t.index(".subckt efuse_bit "):t.index(".ends efuse_bit") + len(".ends efuse_bit")]
    t = t.replace(bit, bit + "\n\n" + bit.replace("efuse_bit", "efuse_bit_p").replace("A efuse", "A efuse pblow=1"))
    for old, new in [("X5  VPP SNS PGM5  RD_SEL5  VSS efuse_bit", "X5  VPP SNS PGM5  RD_SEL5  VSS efuse_bit_p"),
                     ("XMSRC SNS PB", "VISNS SNSI SNS 0\nXMSRC SNSI PB"),
                     ("XMREF REF PB", "VIREF REFI REF 0\nXMREF REFI PB"),
                     ("XCMP SNS REF", "VOS REFO REF {vos}\nXCMP SNS REFO")]:
        assert t.count(old) == 1, old
        t = t.replace(old, new)
    return t


def ports(vdd, on):
    """Sources for the 52 bank inputs; `on` maps a port to a PWL string, everything else is 0 V."""
    lines = []
    for p in ["RD_EN", "RD_LATCH"] + [f"RD_SEL{i}" for i in range(24)] + [f"PGM{i}" for i in range(24)]:
        lines.append(f"V{p} {p} 0 " + (on[p] if p in on else "0"))
    return "\n".join(lines)


def pwl(vdd, edges):
    """edges: list of (t_rise_us, t_fall_us) -> PWL with 20 ns edges."""
    pts = ["0 0"]
    for r, f in edges:
        pts += [f"{r}u 0", f"{r + 0.02:.2f}u {vdd}", f"{f}u {vdd}", f"{f + 0.02:.2f}u 0"]
    return "PWL(" + " ".join(pts) + ")"


def header(mos, res, temp, vos):
    return (f"* efuse_bank24 tb: {mos} {res} {temp} C vos {vos}\n.include {PDK}/design.ngspice\n"
            f".lib {PDK}/sm141064.ngspice {mos}\n.lib {PDK}/sm141064.ngspice {res}\n.temp {temp}\n"
            f".param vos={vos}\n")


def read_deck(mos, res, temp, vdd, vos):
    on = {"RD_EN": f"PWL(0 0 0.5u 0 0.52u {vdd})",
          "RD_SEL4": pwl(vdd, [(0.5, 3.5), (7.5, 10.5)]), "RD_SEL5": pwl(vdd, [(4.0, 7.0)]),
          "RD_LATCH": pwl(vdd, [(3.0, 3.5), (6.5, 7.0), (10.0, 10.5)])}
    pins = " ".join(["VDD 0 VPP RD_EN RD_LATCH Q"] + [f"RD_SEL{i}" for i in range(24)] + [f"PGM{i}" for i in range(24)])
    return header(mos, res, temp, vos) + bank_for_tb() + f"""
VDD VDD 0 {vdd}
XB {pins} efuse_bank24
* VPP pad not driven while reading (open pad: 1 Gohm + 2 pF)
RPAD VPP 0 1e9
CPAD VPP 0 2p
{ports(vdd, on)}
* max step: with the default (tstop/50) the integrator damps the latch regeneration (outputs stay metastable),
* and at 0.5 ns the decision race at the strobe is not resolved (wrong decisions); see TMAX (4 Dec 2026)
.tran 0.1n 11u 0 {TMAX}
.meas tran isns  FIND i(v.xb.visns) AT=2.9u
.meas tran iref  FIND i(v.xb.viref) AT=2.9u
.meas tran vsns0 FIND v(XB.SNS) AT=2.9u
.meas tran vref0 FIND v(XB.REF) AT=2.9u
.meas tran vsns1 FIND v(XB.SNS) AT=6.4u
.meas tran vref1 FIND v(XB.REF) AT=6.4u
.meas tran dset1 FIND par('v(XB.SNS)-v(XB.REF)') AT=5.0u
.meas tran dset0 FIND par('v(XB.REF)-v(XB.SNS)') AT=8.5u
.meas tran q1 FIND v(Q) AT=3.8u
.meas tran q2 FIND v(Q) AT=7.3u
.meas tran q3 FIND v(Q) AT=10.8u
.meas tran ivdd AVG i(VDD) FROM=1.5u TO=2.9u
.end
"""


def prog_deck(mos, temp, vdd, pgm):
    on = {"PGM4": str(vdd)} if pgm else {}
    pins = " ".join(["VDD 0 VPP RD_EN RD_LATCH Q"] + [f"RD_SEL{i}" for i in range(24)] + [f"PGM{i}" for i in range(24)])
    return header(mos, "res_typical", temp, 0) + bank_for_tb() + f"""
VDD VDD 0 {vdd}
VVPP VPP 0 5.0
XB {pins} efuse_bank24
{ports(vdd, on)}
.dc VVPP 4.9 5.0 0.1
.meas dc ivpp FIND i(VVPP) AT=5.0
.meas dc va4 FIND v(XB.X4.A) AT=5.0
.end
"""


def run(deck, path):
    open(path, "w").write(deck)
    out = subprocess.run([NGSPICE, "-b", path], capture_output=True, text=True, timeout=600).stdout
    open(path[:-3] + ".log", "w").write(out)
    m = dict(re.findall(r"^(\w+)\s+=\s+(\S+)", out, re.M))
    return {k: float(v) for k, v in m.items() if re.match(r"^-?[\d.]+(e[-+]?\d+)?$", v, re.I)}


def main():
    od = sys.argv[1]
    os.makedirs(od, exist_ok=True)
    fails, rows = 0, []
    rng = dict(isns=[], m0=[], m1=[], dset0=[], dset1=[], ivdd=[])
    for mos, res, temp, vdd, vos in itertools.product(MOS, RES, TEMP, VDD, VOS):
        tag = f"read_{mos}_{res}_{temp}_{vdd}_{'p' if vos > 0 else 'n'}"
        m = run(read_deck(mos, res, temp, vdd, vos), os.path.join(od, tag + ".sp"))
        need = ["q1", "q2", "q3", "isns", "vsns0", "vref0", "vsns1", "vref1"]
        if any(k not in m for k in need):
            print(f"FAIL {tag}: measurement missing (see log)")
            fails += 1
            continue
        ok = m["q1"] < vdd / 2 and m["q2"] > vdd / 2 and m["q3"] < vdd / 2
        isns = m["isns"] * 1e3
        okI = 0.4 <= isns <= 0.6
        m0 = m["vref0"] - m["vsns0"]          # intact: REF above SNS (before the offset)
        m1 = m["vsns1"] - m["vref1"]          # programmed: SNS above REF
        rng["isns"].append(isns); rng["m0"].append(m0); rng["m1"].append(m1)
        rng["dset0"].append(m.get("dset0", 0)); rng["dset1"].append(m.get("dset1", 0)); rng["ivdd"].append(-m.get("ivdd", 0) * 1e3)
        st = "PASS" if ok else "FAIL"
        fails += (not ok)
        print(f"{st} {tag}: Q {m['q1']:.2f}/{m['q2']:.2f}/{m['q3']:.2f} V, I_rd {isns:.3f} mA{'' if okI else ' (outside 0.4-0.6)'},"
              f" SNS/REF intact {m['vsns0']*1e3:.0f}/{m['vref0']*1e3:.0f} mV, programmed {m['vsns1']*1e3:.0f}/{m['vref1']*1e3:.0f} mV",
              flush=True)
    progfail = 0
    pr = dict(ion=[], ileak=[], va4=[])
    for mos, temp, vdd in itertools.product(MOS, TEMP, VDD):
        on = run(prog_deck(mos, temp, vdd, True), os.path.join(od, f"prog_on_{mos}_{temp}_{vdd}.sp"))
        off = run(prog_deck(mos, temp, vdd, False), os.path.join(od, f"prog_off_{mos}_{temp}_{vdd}.sp"))
        ion, ileak = -on.get("ivpp", 0) * 1e3, -off.get("ivpp", 0) * 1e6
        ok = ion >= 20 and abs(ileak) < 1
        progfail += (not ok)
        pr["ion"].append(ion); pr["ileak"].append(ileak); pr["va4"].append(on.get("va4", 0))
        print(f"{'PASS' if ok else 'FAIL'} prog_{mos}_{temp}_{vdd}: I_fuse {ion:.2f} mA (NMOS Vds {on.get('va4', 0):.3f} V),"
              f" VPP leakage all off {ileak:.4f} uA", flush=True)
    n = len(rng["isns"])
    print(f"SUMMARY read: {n - fails if n else 0}/{len(MOS)*len(RES)*len(TEMP)*len(VDD)*len(VOS)} PASS; I_rd {min(rng['isns']):.3f}-{max(rng['isns']):.3f} mA;"
          f" margin before offset intact {min(rng['m0'])*1e3:.0f} mV min, programmed {min(rng['m1'])*1e3:.0f} mV min;"
          f" differential 1.0 us after select: >= {min(rng['dset0'])*1e3:.0f} mV (0) / {min(rng['dset1'])*1e3:.0f} mV (1);"
          f" VDD current while reading {min(rng['ivdd']):.2f}-{max(rng['ivdd']):.2f} mA")
    print(f"SUMMARY prog: {len(pr['ion']) - progfail}/{len(pr['ion'])} PASS; I_fuse {min(pr['ion']):.2f}-{max(pr['ion']):.2f} mA,"
          f" NMOS Vds max {max(pr['va4']):.3f} V; leakage max {max(pr['ileak']):.4f} uA")
    sys.exit(1 if fails or progfail else 0)


if __name__ == "__main__":
    main()
