* efuse_bank24 tb: typical res_typical 27 C vos 0
.include /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/ngspice/design.ngspice
.lib /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/ngspice/sm141064.ngspice typical
.lib /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/ngspice/sm141064.ngspice res_typical
.temp 27
.param vos=0
* efuse_bank24: 24-fuse ID bank, GF180MCU (asic/efuse/DESIGN.md). Schematic netlist (SPICE / LVS reference).
* Devices: PDK efuse, nfet_06v0 (6 V, anything that can see VPP), pfet_03v3 / nfet_03v3 (3.3 V read circuit),
* ppolyf_u (unsalicided P+ poly resistor) for the bias and the 450 ohm reference.
* Ports: VDD VSS (3.3 V core supply), VPP (program supply pad, 5 V only while programming), RD_EN, RD_LATCH,
*        RD_SEL0..23, PGM0..23 (3.3 V logic from efuse_ctrl), Q (comparator, 1 = selected fuse programmed).
* Read: RD_EN = 1 grounds the fuse bus (MRG), enables the 0.5 mA sense and reference currents and releases the
*       SNS clamp; RD_SEL<i> connects fuse i to SNS; RD_LATCH = 1 strobes the comparator (SNS vs REF).
* Program: RD_EN = 0, PGM<i> = 1 pulls fuse i's lower terminal to VSS through MP<i>; VPP drives the current.

.subckt efuse_bit VPPB SNS PG RS VSS
* one fuse: `in` on the VPP bus, `out` = node A
XF   VPPB A efuse
XMP  A PG VSS VSS nfet_06v0 w=20u l=0.7u nf=1 m=10
XMS  A RS SNS VSS nfet_06v0 w=20u l=0.7u nf=1 m=1
.ends efuse_bit

.subckt efuse_bit_p VPPB SNS PG RS VSS
* one fuse: `in` on the VPP bus, `out` = node A
XF   VPPB A efuse pblow=1
XMP  A PG VSS VSS nfet_06v0 w=20u l=0.7u nf=1 m=10
XMS  A RS SNS VSS nfet_06v0 w=20u l=0.7u nf=1 m=1
.ends efuse_bit_p

.subckt inv3 A Y VDD VSS
XP Y A VDD VDD pfet_03v3 w=2u l=0.28u
XN Y A VSS VSS nfet_03v3 w=1u l=0.28u
.ends inv3

.subckt nor2_3 A B Y VDD VSS
XP1 n1 A VDD VDD pfet_03v3 w=4u l=0.28u
XP2 Y  B n1  VDD pfet_03v3 w=4u l=0.28u
XN1 Y A VSS VSS nfet_03v3 w=1u l=0.28u
XN2 Y B VSS VSS nfet_03v3 w=1u l=0.28u
.ends nor2_3

* PMOS-input StrongARM comparator, evaluates while STB = 1, resets (outputs low) while STB = 0.
* OUTA rises when V(INA) > V(INB): the lower-voltage input (say INB) conducts more, charges R first and, through XL2,
* OUTA. (Checked standalone in ngspice, every MOS corner, 4 Dec 2026; the first version of this note had it reversed.)
.subckt sa_cmp INA INB STB OUTA OUTB VDD VSS
XISTB STB STBN VDD VSS inv3
XT   T STBN VDD VDD pfet_03v3 w=8u l=0.5u
XI1  P INA T VDD pfet_03v3 w=10u l=1u
XI2  R INB T VDD pfet_03v3 w=10u l=1u
XL1  OUTB OUTA P VDD pfet_03v3 w=2u l=0.28u
XL2  OUTA OUTB R VDD pfet_03v3 w=2u l=0.28u
XL3  OUTB OUTA VSS VSS nfet_03v3 w=1u l=0.28u
XL4  OUTA OUTB VSS VSS nfet_03v3 w=1u l=0.28u
XR1  OUTA STBN VSS VSS nfet_03v3 w=1u l=0.28u
XR2  OUTB STBN VSS VSS nfet_03v3 w=1u l=0.28u
XR3  P STBN VSS VSS nfet_03v3 w=1u l=0.28u
XR4  R STBN VSS VSS nfet_03v3 w=1u l=0.28u
.ends sa_cmp
* XR1-XR4 reset the outputs and the internal nodes to VSS while STB = 0 (gate STBN); XT is on while STB = 1.

.subckt efuse_bank24 VDD VSS VPP RD_EN RD_LATCH Q
+ RD_SEL0 RD_SEL1 RD_SEL2 RD_SEL3 RD_SEL4 RD_SEL5 RD_SEL6 RD_SEL7 RD_SEL8 RD_SEL9 RD_SEL10 RD_SEL11
+ RD_SEL12 RD_SEL13 RD_SEL14 RD_SEL15 RD_SEL16 RD_SEL17 RD_SEL18 RD_SEL19 RD_SEL20 RD_SEL21 RD_SEL22 RD_SEL23
+ PGM0 PGM1 PGM2 PGM3 PGM4 PGM5 PGM6 PGM7 PGM8 PGM9 PGM10 PGM11
+ PGM12 PGM13 PGM14 PGM15 PGM16 PGM17 PGM18 PGM19 PGM20 PGM21 PGM22 PGM23
* fuse bus: VPP pad, grounded through MRG while reading
XMRG VPP RD_EN VSS VSS nfet_06v0 w=20u l=0.7u nf=1 m=5
X0  VPP SNS PGM0  RD_SEL0  VSS efuse_bit
X1  VPP SNS PGM1  RD_SEL1  VSS efuse_bit
X2  VPP SNS PGM2  RD_SEL2  VSS efuse_bit
X3  VPP SNS PGM3  RD_SEL3  VSS efuse_bit
X4  VPP SNS PGM4  RD_SEL4  VSS efuse_bit
X5  VPP SNS PGM5  RD_SEL5  VSS efuse_bit_p
X6  VPP SNS PGM6  RD_SEL6  VSS efuse_bit
X7  VPP SNS PGM7  RD_SEL7  VSS efuse_bit
X8  VPP SNS PGM8  RD_SEL8  VSS efuse_bit
X9  VPP SNS PGM9  RD_SEL9  VSS efuse_bit
X10 VPP SNS PGM10 RD_SEL10 VSS efuse_bit
X11 VPP SNS PGM11 RD_SEL11 VSS efuse_bit
X12 VPP SNS PGM12 RD_SEL12 VSS efuse_bit
X13 VPP SNS PGM13 RD_SEL13 VSS efuse_bit
X14 VPP SNS PGM14 RD_SEL14 VSS efuse_bit
X15 VPP SNS PGM15 RD_SEL15 VSS efuse_bit
X16 VPP SNS PGM16 RD_SEL16 VSS efuse_bit
X17 VPP SNS PGM17 RD_SEL17 VSS efuse_bit
X18 VPP SNS PGM18 RD_SEL18 VSS efuse_bit
X19 VPP SNS PGM19 RD_SEL19 VSS efuse_bit
X20 VPP SNS PGM20 RD_SEL20 VSS efuse_bit
X21 VPP SNS PGM21 RD_SEL21 VSS efuse_bit
X22 VPP SNS PGM22 RD_SEL22 VSS efuse_bit
X23 VPP SNS PGM23 RD_SEL23 VSS efuse_bit
* reference branch: dummy select (on while reading) + 450 ohm ppolyf_u (2 x 2.15 um: 447 ohm typical, 370 / 525
* ohm res_ff / res_ss, ngspice-41) + dummy bus switch
XMSR REF RD_EN RR VSS nfet_06v0 w=20u l=0.7u nf=1 m=1
XRREF RR RB VSS ppolyf_u r_width=2u r_length=2.15u
XMRGR RB RD_EN VSS VSS nfet_06v0 w=20u l=0.7u nf=1 m=5
* bias: about 0.1 mA through MPB (diode) and RB, mirrored x5 into SNS and REF; off (gate at VDD) when RD_EN = 0.
* RB = serpentine 4 x 24.95 um (Magic extracts r_length = 4 x l - 3.76 = 96.04 um): I_rd 0.49 mA typical
XIRD RD_EN RD_ENN VDD VSS inv3
XMPB PB PB VDD VDD pfet_03v3 w=10u l=1u
XRB  PB NB VSS ppolyf_u r_width=2u r_length=96.04u
XMBE NB RD_EN VSS VSS nfet_03v3 w=4u l=0.28u
XMPU PB RD_EN VDD VDD pfet_03v3 w=2u l=0.28u
VISNS SNSI SNS 0
XMSRC SNSI PB VDD VDD pfet_03v3 w=10u l=1u m=5
VIREF REFI REF 0
XMREF REFI PB VDD VDD pfet_03v3 w=10u l=1u m=5
* SNS and REF clamped to VSS while not reading (no 5 V on the 3.3 V comparator)
XMCS SNS RD_ENN VSS VSS nfet_03v3 w=2u l=0.28u
XMCR REF RD_ENN VSS VSS nfet_03v3 w=2u l=0.28u
* comparator: OUTA rises when V(SNS) > V(REF) (fuse programmed); NOR latch holds the result after the strobe
* (inputs were REF SNS in the first version: inverted read, found in SPICE 4 Dec 2026)
VOS REFO REF {vos}
XCMP SNS REFO RD_LATCH OUTA OUTB VDD VSS sa_cmp
XN1 OUTB QB Q VDD VSS nor2_3
XN2 OUTA Q QB VDD VSS nor2_3
.ends efuse_bank24

VDD VDD 0 3.3
VVPP VPP 0 5.0
XB VDD 0 VPP RD_EN RD_LATCH Q RD_SEL0 RD_SEL1 RD_SEL2 RD_SEL3 RD_SEL4 RD_SEL5 RD_SEL6 RD_SEL7 RD_SEL8 RD_SEL9 RD_SEL10 RD_SEL11 RD_SEL12 RD_SEL13 RD_SEL14 RD_SEL15 RD_SEL16 RD_SEL17 RD_SEL18 RD_SEL19 RD_SEL20 RD_SEL21 RD_SEL22 RD_SEL23 PGM0 PGM1 PGM2 PGM3 PGM4 PGM5 PGM6 PGM7 PGM8 PGM9 PGM10 PGM11 PGM12 PGM13 PGM14 PGM15 PGM16 PGM17 PGM18 PGM19 PGM20 PGM21 PGM22 PGM23 efuse_bank24
VRD_EN RD_EN 0 0
VRD_LATCH RD_LATCH 0 0
VRD_SEL0 RD_SEL0 0 0
VRD_SEL1 RD_SEL1 0 0
VRD_SEL2 RD_SEL2 0 0
VRD_SEL3 RD_SEL3 0 0
VRD_SEL4 RD_SEL4 0 0
VRD_SEL5 RD_SEL5 0 0
VRD_SEL6 RD_SEL6 0 0
VRD_SEL7 RD_SEL7 0 0
VRD_SEL8 RD_SEL8 0 0
VRD_SEL9 RD_SEL9 0 0
VRD_SEL10 RD_SEL10 0 0
VRD_SEL11 RD_SEL11 0 0
VRD_SEL12 RD_SEL12 0 0
VRD_SEL13 RD_SEL13 0 0
VRD_SEL14 RD_SEL14 0 0
VRD_SEL15 RD_SEL15 0 0
VRD_SEL16 RD_SEL16 0 0
VRD_SEL17 RD_SEL17 0 0
VRD_SEL18 RD_SEL18 0 0
VRD_SEL19 RD_SEL19 0 0
VRD_SEL20 RD_SEL20 0 0
VRD_SEL21 RD_SEL21 0 0
VRD_SEL22 RD_SEL22 0 0
VRD_SEL23 RD_SEL23 0 0
VPGM0 PGM0 0 0
VPGM1 PGM1 0 0
VPGM2 PGM2 0 0
VPGM3 PGM3 0 0
VPGM4 PGM4 0 3.3
VPGM5 PGM5 0 0
VPGM6 PGM6 0 0
VPGM7 PGM7 0 0
VPGM8 PGM8 0 0
VPGM9 PGM9 0 0
VPGM10 PGM10 0 0
VPGM11 PGM11 0 0
VPGM12 PGM12 0 0
VPGM13 PGM13 0 0
VPGM14 PGM14 0 0
VPGM15 PGM15 0 0
VPGM16 PGM16 0 0
VPGM17 PGM17 0 0
VPGM18 PGM18 0 0
VPGM19 PGM19 0 0
VPGM20 PGM20 0 0
VPGM21 PGM21 0 0
VPGM22 PGM22 0 0
VPGM23 PGM23 0 0
.dc VVPP 4.9 5.0 0.1
.meas dc ivpp FIND i(VVPP) AT=5.0
.meas dc va4 FIND v(XB.X4.A) AT=5.0
.end
