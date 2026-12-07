* efuse_bank24 tb: typical res_typical 27 C vos 0
.include /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/ngspice/design.ngspice
.lib /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/ngspice/sm141064.ngspice typical
.lib /opt/pdk/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/libs.tech/ngspice/sm141064.ngspice res_typical
.temp 27
.param vos=0
* SPICE3 file created from efuse_bank24.ext - technology: gf180mcuD

.subckt pfet_03v3_7SUVMG a_404_n1000# a_n204_n1000# w_n958_n1210# a_708_n1000# a_n508_n1000#
+ a_n796_n803# a_204_n1092# a_n100_n1092# a_508_n1092# a_n404_n1092# a_n708_n1092#
+ a_100_n1000# VSUBS
X0 a_100_n1000# a_n100_n1092# a_n204_n1000# w_n958_n1210# pfet_03v3 ad=2.6p pd=10.52u as=2.6p ps=10.52u w=10u l=1u
X1 a_708_n1000# a_508_n1092# a_404_n1000# w_n958_n1210# pfet_03v3 ad=4.27195p pd=20.88u as=2.6p ps=10.52u w=10u l=1u
X2 a_n204_n1000# a_n404_n1092# a_n508_n1000# w_n958_n1210# pfet_03v3 ad=2.6p pd=10.52u as=2.6p ps=10.52u w=10u l=1u
X3 a_n508_n1000# a_n708_n1092# a_n796_n803# w_n958_n1210# pfet_03v3 ad=2.6p pd=10.52u as=4.27195p ps=20.88u w=10u l=1u
X4 a_404_n1000# a_204_n1092# a_100_n1000# w_n958_n1210# pfet_03v3 ad=2.6p pd=10.52u as=2.6p ps=10.52u w=10u l=1u
C0 a_n796_n803# a_n508_n1000# 0.28694f
C1 a_404_n1000# a_100_n1000# 0.28694f
C2 a_100_n1000# a_n100_n1092# 0.17117f
C3 a_n708_n1092# w_n958_n1210# 0.37086f
C4 a_204_n1092# a_100_n1000# 0.17117f
C5 a_n204_n1000# a_n100_n1092# 0.17117f
C6 a_n204_n1000# a_n508_n1000# 0.28694f
C7 a_508_n1092# w_n958_n1210# 0.37086f
C8 a_404_n1000# w_n958_n1210# 0.26853f
C9 a_n204_n1000# a_n404_n1092# 0.17117f
C10 w_n958_n1210# a_n100_n1092# 0.31297f
C11 w_n958_n1210# a_n508_n1000# 0.26853f
C12 w_n958_n1210# a_708_n1000# 1.00415f
C13 a_204_n1092# w_n958_n1210# 0.31568f
C14 a_n708_n1092# a_n508_n1000# 0.17117f
C15 w_n958_n1210# a_n404_n1092# 0.31568f
C16 a_508_n1092# a_404_n1000# 0.17117f
C17 a_n204_n1000# a_100_n1000# 0.28694f
C18 a_508_n1092# a_708_n1000# 0.17117f
C19 a_n708_n1092# a_n404_n1092# 0.05997f
C20 a_404_n1000# a_708_n1000# 0.28694f
C21 a_204_n1092# a_508_n1092# 0.05997f
C22 a_n796_n803# w_n958_n1210# 1.00415f
C23 a_204_n1092# a_404_n1000# 0.17117f
C24 w_n958_n1210# a_100_n1000# 0.26548f
C25 a_204_n1092# a_n100_n1092# 0.05997f
C26 a_n404_n1092# a_n100_n1092# 0.05997f
C27 a_n708_n1092# a_n796_n803# 0.17117f
C28 a_n404_n1092# a_n508_n1000# 0.17117f
C29 a_n204_n1000# w_n958_n1210# 0.26548f
C30 a_508_n1092# VSUBS 0.1221f
C31 a_204_n1092# VSUBS 0.1118f
C32 a_n100_n1092# VSUBS 0.1118f
C33 a_n404_n1092# VSUBS 0.1118f
C34 a_n708_n1092# VSUBS 0.1221f
C35 w_n958_n1210# VSUBS 14.5724f
.ends

.subckt dv_p10x5 x/a_n508_n1000# x/a_508_n1092# x/a_n100_n1092# x/a_n404_n1092# x/a_100_n1000#
+ x/a_n708_n1092# x/a_404_n1000# x/a_708_n1000# x/a_n204_n1000# x/w_n958_n1210# x/a_n796_n803#
+ VSUBS x/a_204_n1092#
Xx x/a_404_n1000# x/a_n204_n1000# x/w_n958_n1210# x/a_708_n1000# x/a_n508_n1000# x/a_n796_n803#
+ x/a_204_n1092# x/a_n100_n1092# x/a_508_n1092# x/a_n404_n1092# x/a_n708_n1092# x/a_100_n1000#
+ VSUBS pfet_03v3_7SUVMG
.ends

.subckt nfet_06v0_MAVKVU a_n1168_n2068# a_296_n2068# a_n192_n2068# a_1028_n2068# a_680_n1976#
+ a_436_n1976# a_n924_n2068# a_n784_n1976# a_n540_n1976# a_n1256_n1976# a_1168_n1976#
+ a_192_n1976# a_784_n2068# a_n1400_n2200# a_n680_n2068# a_540_n2068# a_n436_n2068#
+ a_924_n1976# a_n52_n1976# a_n296_n1976# a_n1028_n1976# a_52_n2068#
X0 a_1168_n1976# a_1028_n2068# a_924_n1976# a_n1400_n2200# nfet_06v0 ad=8.8p pd=40.88u as=5.2p ps=20.52u w=20u l=0.7u
X1 a_n540_n1976# a_n680_n2068# a_n784_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X2 a_924_n1976# a_784_n2068# a_680_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X3 a_n296_n1976# a_n436_n2068# a_n540_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X4 a_n1028_n1976# a_n1168_n2068# a_n1256_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=8.8p ps=40.88u w=20u l=0.7u
X5 a_n52_n1976# a_n192_n2068# a_n296_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X6 a_192_n1976# a_52_n2068# a_n52_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X7 a_680_n1976# a_540_n2068# a_436_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X8 a_n784_n1976# a_n924_n2068# a_n1028_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X9 a_436_n1976# a_296_n2068# a_192_n1976# a_n1400_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
C0 a_n1028_n1976# a_n784_n1976# 0.94364f
C1 a_680_n1976# a_924_n1976# 0.94364f
C2 a_540_n2068# a_436_n1976# 0.33708f
C3 a_296_n2068# a_192_n1976# 0.33708f
C4 a_n1028_n1976# a_n1256_n1976# 0.94364f
C5 a_296_n2068# a_52_n2068# 0.03518f
C6 a_540_n2068# a_784_n2068# 0.03518f
C7 a_n52_n1976# a_n192_n2068# 0.33708f
C8 a_n52_n1976# a_192_n1976# 0.94364f
C9 a_n296_n1976# a_n540_n1976# 0.94364f
C10 a_n52_n1976# a_52_n2068# 0.33708f
C11 a_n192_n2068# a_n436_n2068# 0.03518f
C12 a_296_n2068# a_436_n1976# 0.33708f
C13 a_n924_n2068# a_n1028_n1976# 0.33708f
C14 a_436_n1976# a_680_n1976# 0.94364f
C15 a_784_n2068# a_680_n1976# 0.33708f
C16 a_n192_n2068# a_52_n2068# 0.03518f
C17 a_784_n2068# a_924_n1976# 0.33708f
C18 a_192_n1976# a_52_n2068# 0.33708f
C19 a_n784_n1976# a_n540_n1976# 0.94364f
C20 a_192_n1976# a_436_n1976# 0.94364f
C21 a_1028_n2068# a_924_n1976# 0.33708f
C22 a_n680_n2068# a_n540_n1976# 0.33708f
C23 a_n296_n1976# a_n52_n1976# 0.94364f
C24 a_924_n1976# a_1168_n1976# 0.94364f
C25 a_n1168_n2068# a_n1256_n1976# 0.33708f
C26 a_n296_n1976# a_n436_n2068# 0.33708f
C27 a_n436_n2068# a_n540_n1976# 0.33708f
C28 a_n784_n1976# a_n680_n2068# 0.33708f
C29 a_n924_n2068# a_n1168_n2068# 0.03518f
C30 a_1028_n2068# a_784_n2068# 0.03518f
C31 a_n296_n1976# a_n192_n2068# 0.33708f
C32 a_540_n2068# a_296_n2068# 0.03518f
C33 a_n924_n2068# a_n784_n1976# 0.33708f
C34 a_540_n2068# a_680_n1976# 0.33708f
C35 a_n924_n2068# a_n680_n2068# 0.03518f
C36 a_1028_n2068# a_1168_n1976# 0.33708f
C37 a_n436_n2068# a_n680_n2068# 0.03518f
C38 a_n1168_n2068# a_n1028_n1976# 0.33708f
C39 a_1168_n1976# a_n1400_n2200# 2.0058f
C40 a_924_n1976# a_n1400_n2200# 0.01834f
C41 a_680_n1976# a_n1400_n2200# 0.0183f
C42 a_436_n1976# a_n1400_n2200# 0.01828f
C43 a_192_n1976# a_n1400_n2200# 0.01828f
C44 a_n52_n1976# a_n1400_n2200# 0.01828f
C45 a_n296_n1976# a_n1400_n2200# 0.01828f
C46 a_n540_n1976# a_n1400_n2200# 0.01828f
C47 a_n784_n1976# a_n1400_n2200# 0.0183f
C48 a_n1028_n1976# a_n1400_n2200# 0.01834f
C49 a_n1256_n1976# a_n1400_n2200# 2.0058f
C50 a_1028_n2068# a_n1400_n2200# 0.22772f
C51 a_784_n2068# a_n1400_n2200# 0.19614f
C52 a_540_n2068# a_n1400_n2200# 0.1954f
C53 a_296_n2068# a_n1400_n2200# 0.19512f
C54 a_52_n2068# a_n1400_n2200# 0.19516f
C55 a_n192_n2068# a_n1400_n2200# 0.19516f
C56 a_n436_n2068# a_n1400_n2200# 0.19512f
C57 a_n680_n2068# a_n1400_n2200# 0.1954f
C58 a_n924_n2068# a_n1400_n2200# 0.19614f
C59 a_n1168_n2068# a_n1400_n2200# 0.22772f
.ends

.subckt dv_mp x/a_n1028_n1976# x/a_n924_n2068# x/a_n784_n1976# x/a_n1168_n2068# x/a_192_n1976#
+ x/a_n540_n1976# x/a_784_n2068# x/a_1168_n1976# x/a_540_n2068# x/a_n52_n1976# x/a_924_n1976#
+ x/a_n680_n2068# x/a_n436_n2068# x/a_n296_n1976# x/a_296_n2068# x/a_n1256_n1976#
+ x/a_52_n2068# x/a_680_n1976# VSUBS x/a_436_n1976# x/a_n192_n2068# x/a_1028_n2068#
Xx x/a_n1168_n2068# x/a_296_n2068# x/a_n192_n2068# x/a_1028_n2068# x/a_680_n1976#
+ x/a_436_n1976# x/a_n924_n2068# x/a_n784_n1976# x/a_n540_n1976# x/a_n1256_n1976#
+ x/a_1168_n1976# x/a_192_n1976# x/a_784_n2068# VSUBS x/a_n680_n2068# x/a_540_n2068#
+ x/a_n436_n2068# x/a_924_n1976# x/a_n52_n1976# x/a_n296_n1976# x/a_n1028_n1976# x/a_52_n2068#
+ nfet_06v0_MAVKVU
.ends

.subckt nfet_06v0_5MTZ3W a_n158_n1976# a_n302_n2200# a_n70_n2068# a_70_n1976#
X0 a_70_n1976# a_n70_n2068# a_n158_n1976# a_n302_n2200# nfet_06v0 ad=8.8p pd=40.88u as=8.8p ps=40.88u w=20u l=0.7u
C0 a_n158_n1976# a_n70_n2068# 0.33708f
C1 a_70_n1976# a_n70_n2068# 0.33708f
C2 a_70_n1976# a_n158_n1976# 0.94364f
C3 a_70_n1976# a_n302_n2200# 2.00587f
C4 a_n158_n1976# a_n302_n2200# 2.00587f
C5 a_n70_n2068# a_n302_n2200# 0.26071f
.ends

.subckt dv_ms x/a_n158_n1976# x/a_n70_n2068# x/a_70_n1976# VSUBS
Xx x/a_n158_n1976# VSUBS x/a_n70_n2068# x/a_70_n1976# nfet_06v0_5MTZ3W
.ends

.subckt nfet_03v3_6SJ7BM a_n36_96# a_28_n124# a_n116_n107# a_n254_n262#
X0 a_28_n124# a_n36_96# a_n116_n107# a_n254_n262# nfet_03v3 ad=0.42895p pd=2.88u as=0.42895p ps=2.88u w=1u l=0.28u
C0 a_28_n124# a_n116_n107# 0.06673f
C1 a_28_n124# a_n254_n262# 0.10503f
C2 a_n116_n107# a_n254_n262# 0.10503f
C3 a_n36_96# a_n254_n262# 0.18707f
.ends

.subckt dv_n1 x/a_n116_n107# x/a_n36_96# x/a_28_n124# VSUBS
Xx x/a_n36_96# x/a_28_n124# x/a_n116_n107# VSUBS nfet_03v3_6SJ7BM
.ends

.subckt pfet_03v3_HXWMPS w_n278_n410# a_n36_n292# a_n116_n163# a_28_n200# VSUBS
X0 a_28_n200# a_n36_n292# a_n116_n163# w_n278_n410# pfet_03v3 ad=0.85595p pd=4.88u as=0.85595p ps=4.88u w=2u l=0.28u
C0 a_n36_n292# w_n278_n410# 0.22415f
C1 w_n278_n410# a_28_n200# 0.19484f
C2 a_n36_n292# a_28_n200# 0.014f
C3 a_n116_n163# w_n278_n410# 0.19484f
C4 a_n116_n163# a_n36_n292# 0.014f
C5 a_n116_n163# a_28_n200# 0.13263f
C6 a_28_n200# VSUBS 0.01086f
C7 a_n116_n163# VSUBS 0.01086f
C8 a_n36_n292# VSUBS 0.05685f
C9 w_n278_n410# VSUBS 1.56939f
.ends

.subckt dv_p2 x/a_28_n200# x/a_n116_n163# x/a_n36_n292# x/w_n278_n410# VSUBS
Xx x/w_n278_n410# x/a_n36_n292# x/a_n116_n163# x/a_28_n200# VSUBS pfet_03v3_HXWMPS
.ends

.subckt nfet_03v3_6UJ7BM a_28_n224# a_n36_196# a_n254_n362# a_n116_n187#
X0 a_28_n224# a_n36_196# a_n116_n187# a_n254_n362# nfet_03v3 ad=0.85595p pd=4.88u as=0.85595p ps=4.88u w=2u l=0.28u
C0 a_n116_n187# a_n36_196# 0.01332f
C1 a_28_n224# a_n36_196# 0.01332f
C2 a_28_n224# a_n116_n187# 0.13263f
C3 a_28_n224# a_n254_n362# 0.19068f
C4 a_n116_n187# a_n254_n362# 0.19068f
C5 a_n36_196# a_n254_n362# 0.1864f
.ends

.subckt dv_n2 x/a_28_n224# x/a_n36_196# x/a_n116_n187# VSUBS
Xx x/a_28_n224# x/a_n36_196# VSUBS x/a_n116_n187# nfet_03v3_6UJ7BM
.ends

.subckt pfet_03v3_LQUM7L a_n100_n1092# w_n350_n1210# a_100_n1000# a_n188_n803# VSUBS
X0 a_100_n1000# a_n100_n1092# a_n188_n803# w_n350_n1210# pfet_03v3 ad=4.27195p pd=20.88u as=4.27195p ps=20.88u w=10u l=1u
C0 a_n100_n1092# w_n350_n1210# 0.43313f
C1 w_n350_n1210# a_100_n1000# 1.00904f
C2 a_n100_n1092# a_100_n1000# 0.17117f
C3 a_n188_n803# w_n350_n1210# 1.00904f
C4 a_n188_n803# a_n100_n1092# 0.17117f
C5 a_n188_n803# a_100_n1000# 0.28694f
C6 a_n100_n1092# VSUBS 0.1324f
C7 w_n350_n1210# VSUBS 5.76832f
.ends

.subckt dv_p10 x/a_n100_n1092# x/a_100_n1000# x/w_n350_n1210# x/a_n188_n803# VSUBS
Xx x/a_n100_n1092# x/w_n350_n1210# x/a_100_n1000# x/a_n188_n803# VSUBS pfet_03v3_LQUM7L
.ends

.subckt nfet_06v0_6M6CQR a_n174_n2024# a_n790_n2200# a_n558_n2068# a_418_n2068# a_558_n2024#
+ a_n314_n2068# a_n646_n2024# a_314_n2024# a_70_n2024# a_n70_n2068# a_n418_n2024#
+ a_174_n2068#
X0 a_n174_n2024# a_n314_n2068# a_n418_n2024# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X1 a_558_n2024# a_418_n2068# a_314_n2024# a_n790_n2200# nfet_06v0 ad=8.8p pd=40.88u as=5.2p ps=20.52u w=20u l=0.7u
X2 a_314_n2024# a_174_n2068# a_70_n2024# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X3 a_70_n2024# a_n70_n2068# a_n174_n2024# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X4 a_n418_n2024# a_n558_n2068# a_n646_n2024# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=8.8p ps=40.88u w=20u l=0.7u
C0 a_n314_n2068# a_n558_n2068# 0.03518f
C1 a_314_n2024# a_174_n2068# 0.33708f
C2 a_174_n2068# a_418_n2068# 0.03518f
C3 a_n314_n2068# a_n174_n2024# 0.33708f
C4 a_n70_n2068# a_70_n2024# 0.33708f
C5 a_n558_n2068# a_n418_n2024# 0.33708f
C6 a_n418_n2024# a_n646_n2024# 0.94364f
C7 a_314_n2024# a_70_n2024# 0.94364f
C8 a_n418_n2024# a_n174_n2024# 0.94364f
C9 a_n314_n2068# a_n418_n2024# 0.33708f
C10 a_n174_n2024# a_70_n2024# 0.94364f
C11 a_314_n2024# a_558_n2024# 0.94364f
C12 a_558_n2024# a_418_n2068# 0.33708f
C13 a_314_n2024# a_418_n2068# 0.33708f
C14 a_n70_n2068# a_n174_n2024# 0.33708f
C15 a_70_n2024# a_174_n2068# 0.33708f
C16 a_n70_n2068# a_n314_n2068# 0.03518f
C17 a_n558_n2068# a_n646_n2024# 0.33708f
C18 a_n70_n2068# a_174_n2068# 0.03518f
C19 a_558_n2024# a_n790_n2200# 2.00581f
C20 a_314_n2024# a_n790_n2200# 0.01835f
C21 a_70_n2024# a_n790_n2200# 0.01832f
C22 a_n174_n2024# a_n790_n2200# 0.01832f
C23 a_n418_n2024# a_n790_n2200# 0.01835f
C24 a_n646_n2024# a_n790_n2200# 2.00581f
C25 a_418_n2068# a_n790_n2200# 0.22797f
C26 a_174_n2068# a_n790_n2200# 0.19652f
C27 a_n70_n2068# a_n790_n2200# 0.19607f
C28 a_n314_n2068# a_n790_n2200# 0.19652f
C29 a_n558_n2068# a_n790_n2200# 0.22797f
.ends

.subckt dv_mrgr x/a_558_n2024# x/a_n558_n2068# x/a_314_n2024# x/a_n314_n2068# x/a_n646_n2024#
+ x/a_n70_n2068# x/a_174_n2068# x/a_n418_n2024# x/a_70_n2024# x/a_n174_n2024# VSUBS
+ x/a_418_n2068#
Xx x/a_n174_n2024# VSUBS x/a_n558_n2068# x/a_418_n2068# x/a_558_n2024# x/a_n314_n2068#
+ x/a_n646_n2024# x/a_314_n2024# x/a_70_n2024# x/a_n70_n2068# x/a_n418_n2024# x/a_174_n2068#
+ nfet_06v0_6M6CQR
.ends

.subckt nfet_06v0_5M6C4W a_n418_n1976# a_n790_n2200# a_n558_n2068# a_418_n2068# a_n314_n2068#
+ a_n174_n1976# a_n70_n2068# a_174_n2068# a_558_n1976# a_n646_n1976# a_314_n1976#
+ a_70_n1976#
X0 a_558_n1976# a_418_n2068# a_314_n1976# a_n790_n2200# nfet_06v0 ad=8.8p pd=40.88u as=5.2p ps=20.52u w=20u l=0.7u
X1 a_314_n1976# a_174_n2068# a_70_n1976# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X2 a_70_n1976# a_n70_n2068# a_n174_n1976# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
X3 a_n418_n1976# a_n558_n2068# a_n646_n1976# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=8.8p ps=40.88u w=20u l=0.7u
X4 a_n174_n1976# a_n314_n2068# a_n418_n1976# a_n790_n2200# nfet_06v0 ad=5.2p pd=20.52u as=5.2p ps=20.52u w=20u l=0.7u
C0 a_314_n1976# a_70_n1976# 0.94364f
C1 a_n174_n1976# a_n314_n2068# 0.33708f
C2 a_n418_n1976# a_n646_n1976# 0.94364f
C3 a_314_n1976# a_558_n1976# 0.94364f
C4 a_n314_n2068# a_n70_n2068# 0.03518f
C5 a_314_n1976# a_174_n2068# 0.33708f
C6 a_418_n2068# a_558_n1976# 0.33708f
C7 a_n418_n1976# a_n314_n2068# 0.33708f
C8 a_418_n2068# a_174_n2068# 0.03518f
C9 a_314_n1976# a_418_n2068# 0.33708f
C10 a_n174_n1976# a_70_n1976# 0.94364f
C11 a_n558_n2068# a_n418_n1976# 0.33708f
C12 a_70_n1976# a_n70_n2068# 0.33708f
C13 a_n174_n1976# a_n70_n2068# 0.33708f
C14 a_70_n1976# a_174_n2068# 0.33708f
C15 a_n174_n1976# a_n418_n1976# 0.94364f
C16 a_n70_n2068# a_174_n2068# 0.03518f
C17 a_n558_n2068# a_n646_n1976# 0.33708f
C18 a_n558_n2068# a_n314_n2068# 0.03518f
C19 a_558_n1976# a_n790_n2200# 2.00581f
C20 a_314_n1976# a_n790_n2200# 0.01835f
C21 a_70_n1976# a_n790_n2200# 0.01832f
C22 a_n174_n1976# a_n790_n2200# 0.01832f
C23 a_n418_n1976# a_n790_n2200# 0.01835f
C24 a_n646_n1976# a_n790_n2200# 2.00581f
C25 a_418_n2068# a_n790_n2200# 0.22797f
C26 a_174_n2068# a_n790_n2200# 0.19652f
C27 a_n70_n2068# a_n790_n2200# 0.19607f
C28 a_n314_n2068# a_n790_n2200# 0.19652f
C29 a_n558_n2068# a_n790_n2200# 0.22797f
.ends

.subckt dv_mrg x/a_n558_n2068# x/a_n314_n2068# x/a_n174_n1976# x/a_n70_n2068# x/a_174_n2068#
+ x/a_558_n1976# x/a_314_n1976# x/a_n646_n1976# x/a_n418_n1976# x/a_70_n1976# VSUBS
+ x/a_418_n2068#
Xx x/a_n418_n1976# VSUBS x/a_n558_n2068# x/a_418_n2068# x/a_n314_n2068# x/a_n174_n1976#
+ x/a_n70_n2068# x/a_174_n2068# x/a_558_n1976# x/a_n646_n1976# x/a_314_n1976# x/a_70_n1976#
+ nfet_06v0_5M6C4W
.ends

.subckt pfet_03v3_HXQMPS a_28_n400# w_n278_n610# a_n36_n492# a_n116_n323# VSUBS
X0 a_28_n400# a_n36_n492# a_n116_n323# w_n278_n610# pfet_03v3 ad=1.70995p pd=8.88u as=1.70995p ps=8.88u w=4u l=0.28u
C0 a_28_n400# w_n278_n610# 0.38296f
C1 a_28_n400# a_n36_n492# 0.02702f
C2 a_n116_n323# w_n278_n610# 0.38296f
C3 a_n116_n323# a_n36_n492# 0.02702f
C4 a_n116_n323# a_28_n400# 0.26445f
C5 w_n278_n610# a_n36_n492# 0.23099f
C6 a_28_n400# VSUBS 0.01002f
C7 a_n116_n323# VSUBS 0.01002f
C8 a_n36_n492# VSUBS 0.05685f
C9 w_n278_n610# VSUBS 2.36348f
.ends

.subckt dv_p4 x/w_n278_n610# x/a_n116_n323# x/a_28_n400# x/a_n36_n492# VSUBS
Xx x/a_28_n400# x/w_n278_n610# x/a_n36_n492# x/a_n116_n323# VSUBS pfet_03v3_HXQMPS
.ends

.subckt efuse_cell out in VSUBS
X0 in out efuse
C0 in out 0.0358f
C1 in VSUBS 1.14389f
C2 out VSUBS 1.4592f
.ends
.subckt efuse_cell_p out in VSUBS
X0 in out efuse pblow=1
C0 in out 0.0358f
C1 in VSUBS 1.14389f
C2 out VSUBS 1.4592f
.ends

.subckt dv_fuse efuse_cell_0/out efuse_cell_0/in VSUBS
Xefuse_cell_0 efuse_cell_0/out efuse_cell_0/in VSUBS efuse_cell
.ends
.subckt dv_fuse_p efuse_cell_0/out efuse_cell_0/in VSUBS
Xefuse_cell_0 efuse_cell_0/out efuse_cell_0/in VSUBS efuse_cell_p
.ends

.subckt ppolyf_u_654T6D a_n920_n2598# a_520_n2598# w_n1136_n2814# VSUBS
X0 a_520_n2598# a_n920_n2598# w_n1136_n2814# ppolyf_u r_width=2u r_length=96.04u
C0 a_520_n2598# w_n1136_n2814# 0.36504f
C1 a_n920_n2598# w_n1136_n2814# 0.36504f
C2 a_520_n2598# VSUBS 0.15266f
C3 a_n920_n2598# VSUBS 0.15266f
C4 w_n1136_n2814# VSUBS 40.5226f
.ends

.subckt dv_rb x/a_520_n2598# x/a_n920_n2598# x/w_n1136_n2814# VSUBS
Xx x/a_n920_n2598# x/a_520_n2598# x/w_n1136_n2814# VSUBS ppolyf_u_654T6D
.ends

.subckt nfet_06v0_6MTZPR a_n302_n2200# a_70_n2024# a_n70_n2068# a_n158_n2024#
X0 a_70_n2024# a_n70_n2068# a_n158_n2024# a_n302_n2200# nfet_06v0 ad=8.8p pd=40.88u as=8.8p ps=40.88u w=20u l=0.7u
C0 a_70_n2024# a_n70_n2068# 0.33708f
C1 a_70_n2024# a_n158_n2024# 0.94364f
C2 a_n70_n2068# a_n158_n2024# 0.33708f
C3 a_70_n2024# a_n302_n2200# 2.00587f
C4 a_n158_n2024# a_n302_n2200# 2.00587f
C5 a_n70_n2068# a_n302_n2200# 0.26071f
.ends

.subckt dv_msr x/a_n70_n2068# x/a_70_n2024# x/a_n158_n2024# VSUBS
Xx VSUBS x/a_70_n2024# x/a_n70_n2068# x/a_n158_n2024# nfet_06v0_6MTZPR
.ends

.subckt ppolyf_u_ZZC349 a_n200_215# w_n416_n533# a_n200_n317# VSUBS
X0 a_n200_215# a_n200_n317# w_n416_n533# ppolyf_u r_width=2u r_length=2.15u
C0 a_n200_n317# w_n416_n533# 0.35828f
C1 a_n200_n317# a_n200_215# 0.0352f
C2 w_n416_n533# a_n200_215# 0.35828f
C3 a_n200_n317# VSUBS 0.12811f
C4 a_n200_215# VSUBS 0.12811f
C5 w_n416_n533# VSUBS 2.94376f
.ends

.subckt dv_rref x/a_n200_215# x/w_n416_n533# x/a_n200_n317# VSUBS
Xx x/a_n200_215# x/w_n416_n533# x/a_n200_n317# VSUBS ppolyf_u_ZZC349
.ends

.subckt nfet_03v3_6G9UAM a_n116_n347# a_28_n424# a_n36_396# a_n254_n562#
X0 a_28_n424# a_n36_396# a_n116_n347# a_n254_n562# nfet_03v3 ad=1.70995p pd=8.88u as=1.70995p ps=8.88u w=4u l=0.28u
C0 a_28_n424# a_n36_396# 0.02611f
C1 a_28_n424# a_n116_n347# 0.26445f
C2 a_n36_396# a_n116_n347# 0.02611f
C3 a_28_n424# a_n254_n562# 0.36202f
C4 a_n116_n347# a_n254_n562# 0.36202f
C5 a_n36_396# a_n254_n562# 0.18762f
.ends

.subckt dv_n4 x/a_n116_n347# x/a_28_n424# x/a_n36_396# VSUBS
Xx x/a_n116_n347# x/a_28_n424# x/a_n36_396# VSUBS nfet_03v3_6G9UAM
.ends

.subckt pfet_03v3_JDFL7W a_50_n800# w_n300_n1010# a_n138_n643# a_n50_n892# VSUBS
X0 a_50_n800# a_n50_n892# a_n138_n643# w_n300_n1010# pfet_03v3 ad=3.41795p pd=16.88u as=3.41795p ps=16.88u w=8u l=0.5u
C0 a_50_n800# w_n300_n1010# 0.776f
C1 a_50_n800# a_n50_n892# 0.08342f
C2 a_n138_n643# w_n300_n1010# 0.776f
C3 a_n138_n643# a_n50_n892# 0.08342f
C4 a_n138_n643# a_50_n800# 0.37721f
C5 w_n300_n1010# a_n50_n892# 0.27817f
C6 a_n50_n892# VSUBS 0.0758f
C7 w_n300_n1010# VSUBS 4.21179f
.ends

.subckt dv_p8 x/a_n138_n643# x/a_50_n800# x/a_n50_n892# x/w_n300_n1010# VSUBS
Xx x/a_50_n800# x/w_n300_n1010# x/a_n138_n643# x/a_n50_n892# VSUBS pfet_03v3_JDFL7W
.ends

.subckt efuse_bank24 PGM0 RD_SEL0 PGM1 RD_SEL1 PGM2 RD_SEL2 PGM3 RD_SEL3 PGM4 RD_SEL4
+ PGM5 RD_SEL5 PGM6 RD_SEL6 PGM7 RD_SEL7 PGM8 RD_SEL8 PGM9 RD_SEL9 PGM10 RD_SEL10
+ PGM11 RD_SEL11 PGM12 RD_SEL12 PGM13 RD_SEL13 PGM14 RD_SEL14 PGM15 RD_SEL15 PGM16
+ RD_SEL16 PGM17 RD_SEL17 PGM18 RD_SEL18 PGM19 RD_SEL19 PGM20 RD_SEL20 PGM21 RD_SEL21
+ PGM22 RD_SEL22 PGM23 RD_SEL23 Q RD_EN RD_LATCH VDD VSS VPP
Xmref REF PB PB PB REF PB VDD REF VDD VDD VDD VSS PB dv_p10x5
Xmp20 f20/efuse_cell_0/out PGM20 VSS PGM20 VSS f20/efuse_cell_0/out PGM20 VSS PGM20
+ f20/efuse_cell_0/out f20/efuse_cell_0/out PGM20 PGM20 VSS PGM20 VSS PGM20 VSS VSS
+ f20/efuse_cell_0/out PGM20 PGM20 dv_mp
Xmsrc SNS PB PB PB SNS PB VDD SNS VDD VDD VDD VSS PB dv_p10x5
Xms7 f7/efuse_cell_0/out RD_SEL7 SNS VSS dv_ms
Xmp4 f4/efuse_cell_0/out PGM4 VSS PGM4 VSS f4/efuse_cell_0/out PGM4 VSS PGM4 f4/efuse_cell_0/out
+ f4/efuse_cell_0/out PGM4 PGM4 VSS PGM4 VSS PGM4 VSS VSS f4/efuse_cell_0/out PGM4
+ PGM4 dv_mp
Xn1n2 Q QB VSS VSS dv_n1
Xmp21 f21/efuse_cell_0/out PGM21 VSS PGM21 VSS f21/efuse_cell_0/out PGM21 VSS PGM21
+ f21/efuse_cell_0/out f21/efuse_cell_0/out PGM21 PGM21 VSS PGM21 VSS PGM21 VSS VSS
+ f21/efuse_cell_0/out PGM21 PGM21 dv_mp
Xmp10 f10/efuse_cell_0/out PGM10 VSS PGM10 VSS f10/efuse_cell_0/out PGM10 VSS PGM10
+ f10/efuse_cell_0/out f10/efuse_cell_0/out PGM10 PGM10 VSS PGM10 VSS PGM10 VSS VSS
+ f10/efuse_cell_0/out PGM10 PGM10 dv_mp
Xms8 f8/efuse_cell_0/out RD_SEL8 SNS VSS dv_ms
Xmp5 f5/efuse_cell_0/out PGM5 VSS PGM5 VSS f5/efuse_cell_0/out PGM5 VSS PGM5 f5/efuse_cell_0/out
+ f5/efuse_cell_0/out PGM5 PGM5 VSS PGM5 VSS PGM5 VSS VSS f5/efuse_cell_0/out PGM5
+ PGM5 dv_mp
Xmp22 f22/efuse_cell_0/out PGM22 VSS PGM22 VSS f22/efuse_cell_0/out PGM22 VSS PGM22
+ f22/efuse_cell_0/out f22/efuse_cell_0/out PGM22 PGM22 VSS PGM22 VSS PGM22 VSS VSS
+ f22/efuse_cell_0/out PGM22 PGM22 dv_mp
Xmp11 f11/efuse_cell_0/out PGM11 VSS PGM11 VSS f11/efuse_cell_0/out PGM11 VSS PGM11
+ f11/efuse_cell_0/out f11/efuse_cell_0/out PGM11 PGM11 VSS PGM11 VSS PGM11 VSS VSS
+ f11/efuse_cell_0/out PGM11 PGM11 dv_mp
Xxl1 P OUTB OUTA VDD VSS dv_p2
Xms9 f9/efuse_cell_0/out RD_SEL9 SNS VSS dv_ms
Xmp6 f6/efuse_cell_0/out PGM6 VSS PGM6 VSS f6/efuse_cell_0/out PGM6 VSS PGM6 f6/efuse_cell_0/out
+ f6/efuse_cell_0/out PGM6 PGM6 VSS PGM6 VSS PGM6 VSS VSS f6/efuse_cell_0/out PGM6
+ PGM6 dv_mp
Xxl2 R OUTA OUTB VDD VSS dv_p2
Xmp23 f23/efuse_cell_0/out PGM23 VSS PGM23 VSS f23/efuse_cell_0/out PGM23 VSS PGM23
+ f23/efuse_cell_0/out f23/efuse_cell_0/out PGM23 PGM23 VSS PGM23 VSS PGM23 VSS VSS
+ f23/efuse_cell_0/out PGM23 PGM23 dv_mp
Xmp12 f12/efuse_cell_0/out PGM12 VSS PGM12 VSS f12/efuse_cell_0/out PGM12 VSS PGM12
+ f12/efuse_cell_0/out f12/efuse_cell_0/out PGM12 PGM12 VSS PGM12 VSS PGM12 VSS VSS
+ f12/efuse_cell_0/out PGM12 PGM12 dv_mp
Xmp7 f7/efuse_cell_0/out PGM7 VSS PGM7 VSS f7/efuse_cell_0/out PGM7 VSS PGM7 f7/efuse_cell_0/out
+ f7/efuse_cell_0/out PGM7 PGM7 VSS PGM7 VSS PGM7 VSS VSS f7/efuse_cell_0/out PGM7
+ PGM7 dv_mp
Xmcr VSS m1_117708_5374# REF VSS dv_n2
Xxl3 OUTB OUTA VSS VSS dv_n1
Xmp13 f13/efuse_cell_0/out PGM13 VSS PGM13 VSS f13/efuse_cell_0/out PGM13 VSS PGM13
+ f13/efuse_cell_0/out f13/efuse_cell_0/out PGM13 PGM13 VSS PGM13 VSS PGM13 VSS VSS
+ f13/efuse_cell_0/out PGM13 PGM13 dv_mp
Xmcs VSS m1_117708_5374# SNS VSS dv_n2
Xmp8 f8/efuse_cell_0/out PGM8 VSS PGM8 VSS f8/efuse_cell_0/out PGM8 VSS PGM8 f8/efuse_cell_0/out
+ f8/efuse_cell_0/out PGM8 PGM8 VSS PGM8 VSS PGM8 VSS VSS f8/efuse_cell_0/out PGM8
+ PGM8 dv_mp
Xxl4 OUTA OUTB VSS VSS dv_n1
Xxi1 SNS T VDD P VSS dv_p10
Xmp14 f14/efuse_cell_0/out PGM14 VSS PGM14 VSS f14/efuse_cell_0/out PGM14 VSS PGM14
+ f14/efuse_cell_0/out f14/efuse_cell_0/out PGM14 PGM14 VSS PGM14 VSS PGM14 VSS VSS
+ f14/efuse_cell_0/out PGM14 PGM14 dv_mp
Xmp9 f9/efuse_cell_0/out PGM9 VSS PGM9 VSS f9/efuse_cell_0/out PGM9 VSS PGM9 f9/efuse_cell_0/out
+ f9/efuse_cell_0/out PGM9 PGM9 VSS PGM9 VSS PGM9 VSS VSS f9/efuse_cell_0/out PGM9
+ PGM9 dv_mp
Xxi2 REF T VDD R VSS dv_p10
Xmp15 f15/efuse_cell_0/out PGM15 VSS PGM15 VSS f15/efuse_cell_0/out PGM15 VSS PGM15
+ f15/efuse_cell_0/out f15/efuse_cell_0/out PGM15 PGM15 VSS PGM15 VSS PGM15 VSS VSS
+ f15/efuse_cell_0/out PGM15 PGM15 dv_mp
Xmp16 f16/efuse_cell_0/out PGM16 VSS PGM16 VSS f16/efuse_cell_0/out PGM16 VSS PGM16
+ f16/efuse_cell_0/out f16/efuse_cell_0/out PGM16 PGM16 VSS PGM16 VSS PGM16 VSS VSS
+ f16/efuse_cell_0/out PGM16 PGM16 dv_mp
Xmp17 f17/efuse_cell_0/out PGM17 VSS PGM17 VSS f17/efuse_cell_0/out PGM17 VSS PGM17
+ f17/efuse_cell_0/out f17/efuse_cell_0/out PGM17 PGM17 VSS PGM17 VSS PGM17 VSS VSS
+ f17/efuse_cell_0/out PGM17 PGM17 dv_mp
Xmp18 f18/efuse_cell_0/out PGM18 VSS PGM18 VSS f18/efuse_cell_0/out PGM18 VSS PGM18
+ f18/efuse_cell_0/out f18/efuse_cell_0/out PGM18 PGM18 VSS PGM18 VSS PGM18 VSS VSS
+ f18/efuse_cell_0/out PGM18 PGM18 dv_mp
Xmrgr RB RD_EN VSS RD_EN VSS RD_EN RD_EN RB RB VSS VSS RD_EN dv_mrgr
Xmp19 f19/efuse_cell_0/out PGM19 VSS PGM19 VSS f19/efuse_cell_0/out PGM19 VSS PGM19
+ f19/efuse_cell_0/out f19/efuse_cell_0/out PGM19 PGM19 VSS PGM19 VSS PGM19 VSS VSS
+ f19/efuse_cell_0/out PGM19 PGM19 dv_mp
Xmpb PB VDD VDD PB VSS dv_p10
Xms20 f20/efuse_cell_0/out RD_SEL20 SNS VSS dv_ms
Xmrg RD_EN RD_EN VSS RD_EN RD_EN VPP VSS VSS VPP VPP VSS RD_EN dv_mrg
Xn2p1 VDD m1_150092_5100# VDD OUTA VSS dv_p4
Xms21 f21/efuse_cell_0/out RD_SEL21 SNS VSS dv_ms
Xms10 f10/efuse_cell_0/out RD_SEL10 SNS VSS dv_ms
Xn2p2 VDD QB m1_150092_5100# Q VSS dv_p4
Xms22 f22/efuse_cell_0/out RD_SEL22 SNS VSS dv_ms
Xms11 f11/efuse_cell_0/out RD_SEL11 SNS VSS dv_ms
Xf20 f20/efuse_cell_0/out VPP VSS dv_fuse
Xn2n1 QB OUTA VSS VSS dv_n1
Xms23 f23/efuse_cell_0/out RD_SEL23 SNS VSS dv_ms
Xms12 f12/efuse_cell_0/out RD_SEL12 SNS VSS dv_ms
Xf10 f10/efuse_cell_0/out VPP VSS dv_fuse
Xf21 f21/efuse_cell_0/out VPP VSS dv_fuse
Xn2n2 QB Q VSS VSS dv_n1
Xms13 f13/efuse_cell_0/out RD_SEL13 SNS VSS dv_ms
Xird_n m1_117708_5374# RD_EN VSS VSS dv_n1
Xf22 f22/efuse_cell_0/out VPP VSS dv_fuse
Xf11 f11/efuse_cell_0/out VPP VSS dv_fuse
Xf0 f0/efuse_cell_0/out VPP VSS dv_fuse
Xms14 f14/efuse_cell_0/out RD_SEL14 SNS VSS dv_ms
Xf23 f23/efuse_cell_0/out VPP VSS dv_fuse
Xf12 f12/efuse_cell_0/out VPP VSS dv_fuse
Xf1 f1/efuse_cell_0/out VPP VSS dv_fuse
Xms15 f15/efuse_cell_0/out RD_SEL15 SNS VSS dv_ms
Xird_p VDD m1_117708_5374# RD_EN VDD VSS dv_p2
Xf13 f13/efuse_cell_0/out VPP VSS dv_fuse
Xf2 f2/efuse_cell_0/out VPP VSS dv_fuse
Xrb NB PB VSS VSS dv_rb
Xms16 f16/efuse_cell_0/out RD_SEL16 SNS VSS dv_ms
Xf14 f14/efuse_cell_0/out VPP VSS dv_fuse
Xf3 f3/efuse_cell_0/out VPP VSS dv_fuse
Xms17 f17/efuse_cell_0/out RD_SEL17 SNS VSS dv_ms
Xf15 f15/efuse_cell_0/out VPP VSS dv_fuse
Xf4 f4/efuse_cell_0/out VPP VSS dv_fuse
Xms18 f18/efuse_cell_0/out RD_SEL18 SNS VSS dv_ms
Xf16 f16/efuse_cell_0/out VPP VSS dv_fuse
Xf5 f5/efuse_cell_0/out VPP VSS dv_fuse_p
Xms19 f19/efuse_cell_0/out RD_SEL19 SNS VSS dv_ms
Xmsr RD_EN RR REF VSS dv_msr
Xf17 f17/efuse_cell_0/out VPP VSS dv_fuse
Xf6 f6/efuse_cell_0/out VPP VSS dv_fuse
Xf18 f18/efuse_cell_0/out VPP VSS dv_fuse
Xf7 f7/efuse_cell_0/out VPP VSS dv_fuse
Xrref RR VSS RB VSS dv_rref
Xf19 f19/efuse_cell_0/out VPP VSS dv_fuse
Xf8 f8/efuse_cell_0/out VPP VSS dv_fuse
Xf9 f9/efuse_cell_0/out VPP VSS dv_fuse
Xmbe NB VSS RD_EN VSS dv_n4
Xistb_n m1_142208_4609# RD_LATCH VSS VSS dv_n1
Xmpu VDD PB RD_EN VDD VSS dv_p2
Xms0 f0/efuse_cell_0/out RD_SEL0 SNS VSS dv_ms
Xistb_p VDD m1_142208_4609# RD_LATCH VDD VSS dv_p2
Xms1 f1/efuse_cell_0/out RD_SEL1 SNS VSS dv_ms
Xms2 f2/efuse_cell_0/out RD_SEL2 SNS VSS dv_ms
Xxt T VDD m1_142208_4609# VDD VSS dv_p8
Xxr1 OUTA m1_142208_4609# VSS VSS dv_n1
Xms3 f3/efuse_cell_0/out RD_SEL3 SNS VSS dv_ms
Xmp0 f0/efuse_cell_0/out PGM0 VSS PGM0 VSS f0/efuse_cell_0/out PGM0 VSS PGM0 f0/efuse_cell_0/out
+ f0/efuse_cell_0/out PGM0 PGM0 VSS PGM0 VSS PGM0 VSS VSS f0/efuse_cell_0/out PGM0
+ PGM0 dv_mp
Xxr2 OUTB m1_142208_4609# VSS VSS dv_n1
Xn1p1 VDD m1_147908_5100# VDD OUTB VSS dv_p4
Xms4 f4/efuse_cell_0/out RD_SEL4 SNS VSS dv_ms
Xmp1 f1/efuse_cell_0/out PGM1 VSS PGM1 VSS f1/efuse_cell_0/out PGM1 VSS PGM1 f1/efuse_cell_0/out
+ f1/efuse_cell_0/out PGM1 PGM1 VSS PGM1 VSS PGM1 VSS VSS f1/efuse_cell_0/out PGM1
+ PGM1 dv_mp
Xxr3 P m1_142208_4609# VSS VSS dv_n1
Xms5 f5/efuse_cell_0/out RD_SEL5 SNS VSS dv_ms
Xmp2 f2/efuse_cell_0/out PGM2 VSS PGM2 VSS f2/efuse_cell_0/out PGM2 VSS PGM2 f2/efuse_cell_0/out
+ f2/efuse_cell_0/out PGM2 PGM2 VSS PGM2 VSS PGM2 VSS VSS f2/efuse_cell_0/out PGM2
+ PGM2 dv_mp
Xn1p2 VDD Q m1_147908_5100# QB VSS dv_p4
Xxr4 R m1_142208_4609# VSS VSS dv_n1
Xn1n1 Q OUTB VSS VSS dv_n1
Xms6 f6/efuse_cell_0/out RD_SEL6 SNS VSS dv_ms
Xmp3 f3/efuse_cell_0/out PGM3 VSS PGM3 VSS f3/efuse_cell_0/out PGM3 VSS PGM3 f3/efuse_cell_0/out
+ f3/efuse_cell_0/out PGM3 PGM3 VSS PGM3 VSS PGM3 VSS VSS f3/efuse_cell_0/out PGM3
+ PGM3 dv_mp
C0 f10/efuse_cell_0/out PGM11 0.01366f
C1 VPP PGM17 0.01018f
C2 VPP PGM18 0.01018f
C3 SNS PGM17 0.14449f
C4 SNS PGM18 0.14449f
C5 PGM8 RD_SEL8 0.02909f
C6 REF QB 0.16231f
C7 VDD PB 7.74949f
C8 SNS RD_SEL15 0.01479f
C9 VDD T 3.82619f
C10 m1_150092_5100# m1_147908_5100# 0.03783f
C11 R Q 0.05135f
C12 R m1_117708_5374# 0.0244f
C13 SNS RD_SEL23 0.01479f
C14 PGM2 f1/efuse_cell_0/out 0.01366f
C15 RD_SEL18 f19/efuse_cell_0/out 0.01366f
C16 f23/efuse_cell_0/out f22/efuse_cell_0/out 0.12776f
C17 PGM6 RD_SEL5 0.02769f
C18 VPP PGM7 0.01018f
C19 SNS PGM7 0.14449f
C20 PGM23 RD_SEL23 0.02909f
C21 f22/efuse_cell_0/out RD_SEL21 0.01366f
C22 PGM3 VPP 0.01018f
C23 PB OUTB 9.03181f
C24 VPP f14/efuse_cell_0/out 0.3759f
C25 SNS PGM3 0.14449f
C26 T OUTB 0.10713f
C27 RD_SEL10 f10/efuse_cell_0/out 0.08669f
C28 SNS f14/efuse_cell_0/out 1.46743f
C29 m1_150092_5100# OUTA 0.05731f
C30 SNS RD_SEL9 0.01479f
C31 SNS RD_SEL14 0.01479f
C32 f14/efuse_cell_0/out f13/efuse_cell_0/out 0.12776f
C33 VPP f11/efuse_cell_0/out 0.3759f
C34 PGM17 RD_SEL16 0.02769f
C35 SNS f11/efuse_cell_0/out 1.46743f
C36 VPP PGM14 0.01018f
C37 VDD Q 2.85002f
C38 PGM20 VPP 0.01018f
C39 VDD m1_117708_5374# 3.72761f
C40 f22/efuse_cell_0/out f21/efuse_cell_0/out 0.12776f
C41 SNS PGM14 0.14449f
C42 SNS PGM20 0.14449f
C43 f1/efuse_cell_0/out VPP 0.3759f
C44 PGM14 f13/efuse_cell_0/out 0.01366f
C45 SNS f1/efuse_cell_0/out 1.46743f
C46 f4/efuse_cell_0/out PGM5 0.01366f
C47 VDD RD_LATCH 0.41115f
C48 PGM15 RD_SEL15 0.02909f
C49 f16/efuse_cell_0/out VPP 0.3759f
C50 R SNS 7.51322f
C51 PGM20 f20/efuse_cell_0/out 1.72492f
C52 SNS f16/efuse_cell_0/out 1.46743f
C53 RD_SEL5 PGM5 0.02909f
C54 P OUTA 0.11834f
C55 f12/efuse_cell_0/out VPP 0.3759f
C56 PGM20 RD_SEL19 0.02769f
C57 SNS f12/efuse_cell_0/out 1.46743f
C58 PB QB 0.18776f
C59 f0/efuse_cell_0/out VPP 0.3759f
C60 T QB 0.10731f
C61 f7/efuse_cell_0/out RD_SEL7 0.08669f
C62 f12/efuse_cell_0/out f13/efuse_cell_0/out 0.12776f
C63 f0/efuse_cell_0/out SNS 1.45893f
C64 Q OUTB 10.12931f
C65 m1_117708_5374# OUTB 0.02521f
C66 RD_SEL11 SNS 0.01479f
C67 RD_SEL23 RD_EN 0.04357f
C68 m1_142208_4609# OUTA 0.26879f
C69 RD_LATCH OUTB 0.04473f
C70 f3/efuse_cell_0/out f4/efuse_cell_0/out 0.12776f
C71 P REF 0.10393f
C72 PGM15 f14/efuse_cell_0/out 0.01366f
C73 RD_SEL2 PGM3 0.02769f
C74 PGM15 RD_SEL14 0.02769f
C75 f18/efuse_cell_0/out f19/efuse_cell_0/out 0.12776f
C76 REF m1_142208_4609# 0.14363f
C77 VDD SNS 5.14654f
C78 m1_142208_4609# RR 4.29127f
C79 f6/efuse_cell_0/out PGM7 0.01366f
C80 f12/efuse_cell_0/out RD_SEL12 0.08669f
C81 VPP PGM11 0.01018f
C82 f22/efuse_cell_0/out PGM22 1.72492f
C83 SNS PGM11 0.14449f
C84 f16/efuse_cell_0/out RD_SEL16 0.08669f
C85 f7/efuse_cell_0/out f8/efuse_cell_0/out 0.12776f
C86 Q QB 18.91367f
C87 m1_117708_5374# QB 0.03874f
C88 RD_SEL18 f18/efuse_cell_0/out 0.08669f
C89 f2/efuse_cell_0/out RD_SEL1 0.01366f
C90 f18/efuse_cell_0/out RD_SEL17 0.01366f
C91 RD_LATCH QB 0.04311f
C92 f9/efuse_cell_0/out f8/efuse_cell_0/out 0.12776f
C93 SNS RD_SEL3 0.01479f
C94 SNS OUTB 0.38633f
C95 RD_SEL4 f4/efuse_cell_0/out 0.08669f
C96 SNS RD_SEL10 0.01479f
C97 PGM6 f5/efuse_cell_0/out 0.01366f
C98 SNS RD_SEL7 0.01479f
C99 PGM1 VPP 0.01018f
C100 VPP PGM16 0.01018f
C101 f22/efuse_cell_0/out VPP 0.3759f
C102 SNS PGM1 0.14449f
C103 f3/efuse_cell_0/out f2/efuse_cell_0/out 0.12776f
C104 f16/efuse_cell_0/out PGM17 0.01366f
C105 P PB 0.05997f
C106 SNS PGM16 0.14449f
C107 f22/efuse_cell_0/out SNS 1.46743f
C108 f10/efuse_cell_0/out PGM10 1.72492f
C109 P T 1.67909f
C110 f16/efuse_cell_0/out RD_SEL15 0.01366f
C111 f9/efuse_cell_0/out PGM9 1.72492f
C112 PGM6 VPP 0.01018f
C113 PGM6 SNS 0.14449f
C114 RD_SEL3 PGM4 0.02769f
C115 m1_150092_5100# Q 0.01881f
C116 RD_SEL14 f14/efuse_cell_0/out 0.08669f
C117 m1_142208_4609# PB 0.2989f
C118 SNS QB 0.17958f
C119 VDD RD_EN 5.59511f
C120 T m1_142208_4609# 1.07576f
C121 PGM2 RD_SEL1 0.02769f
C122 PGM23 f22/efuse_cell_0/out 0.01366f
C123 f17/efuse_cell_0/out RD_SEL17 0.08669f
C124 PGM14 f14/efuse_cell_0/out 1.72492f
C125 PGM14 RD_SEL14 0.02909f
C126 VPP f8/efuse_cell_0/out 0.3759f
C127 REF OUTA 0.29359f
C128 SNS f8/efuse_cell_0/out 1.46743f
C129 f23/efuse_cell_0/out RD_SEL22 0.01366f
C130 RD_SEL13 PGM13 0.02909f
C131 f5/efuse_cell_0/out PGM5 1.72492f
C132 f9/efuse_cell_0/out RD_SEL8 0.01366f
C133 P Q 0.05097f
C134 P m1_117708_5374# 0.02972f
C135 RD_SEL16 PGM16 0.02909f
C136 RD_EN OUTB 0.77271f
C137 RD_SEL20 f21/efuse_cell_0/out 0.01366f
C138 REF RR 24.56229f
C139 f12/efuse_cell_0/out f11/efuse_cell_0/out 0.12776f
C140 f7/efuse_cell_0/out PGM8 0.01366f
C141 Q m1_142208_4609# 0.09957f
C142 m1_142208_4609# m1_117708_5374# 12.4663f
C143 VPP PGM5 0.01018f
C144 SNS RD_SEL1 0.01479f
C145 RD_SEL11 f11/efuse_cell_0/out 0.08669f
C146 PGM9 VPP 0.01018f
C147 f9/efuse_cell_0/out PGM10 0.01366f
C148 SNS PGM5 0.14449f
C149 SNS PGM9 0.14449f
C150 PGM0 RD_SEL0 0.02909f
C151 RD_LATCH m1_142208_4609# 0.27349f
C152 f0/efuse_cell_0/out f1/efuse_cell_0/out 0.12776f
C153 RD_SEL6 f7/efuse_cell_0/out 0.01366f
C154 RD_EN QB 11.38478f
C155 PGM19 f19/efuse_cell_0/out 1.72492f
C156 PGM6 f6/efuse_cell_0/out 1.72492f
C157 f11/efuse_cell_0/out PGM11 1.72492f
C158 RD_SEL11 f12/efuse_cell_0/out 0.01366f
C159 f3/efuse_cell_0/out VPP 0.3759f
C160 f3/efuse_cell_0/out SNS 1.46743f
C161 RD_SEL15 PGM16 0.02769f
C162 SNS RD_SEL8 0.01479f
C163 f18/efuse_cell_0/out f17/efuse_cell_0/out 0.12776f
C164 P SNS 0.36454f
C165 VDD R 2.60446f
C166 PB OUTA 0.5551f
C167 RD_SEL3 PGM3 0.02909f
C168 T OUTA 0.09946f
C169 VPP f19/efuse_cell_0/out 0.3759f
C170 RD_SEL18 PGM19 0.02769f
C171 SNS f19/efuse_cell_0/out 1.46743f
C172 m1_147908_5100# Q 0.58468f
C173 VPP PGM10 0.01018f
C174 SNS m1_142208_4609# 8.52053f
C175 PGM7 RD_SEL7 0.02909f
C176 SNS PGM10 0.14449f
C177 REF PB 0.5084f
C178 T REF 0.11914f
C179 RR PB 7.86594f
C180 RD_SEL11 PGM11 0.02909f
C181 f19/efuse_cell_0/out f20/efuse_cell_0/out 0.12776f
C182 f3/efuse_cell_0/out PGM4 0.01366f
C183 PGM22 RD_SEL22 0.02909f
C184 RD_SEL10 f11/efuse_cell_0/out 0.01366f
C185 VPP PGM8 0.01018f
C186 R OUTB 0.09731f
C187 SNS PGM8 0.14449f
C188 f19/efuse_cell_0/out RD_SEL19 0.08669f
C189 RD_SEL18 SNS 0.01479f
C190 RD_SEL4 f5/efuse_cell_0/out 0.01366f
C191 SNS RD_SEL17 0.01479f
C192 RD_SEL20 PGM21 0.02769f
C193 Q OUTA 0.85487f
C194 m1_117708_5374# OUTA 0.02494f
C195 f1/efuse_cell_0/out PGM1 1.72492f
C196 RD_SEL21 f21/efuse_cell_0/out 0.08669f
C197 RD_LATCH OUTA 0.30054f
C198 f3/efuse_cell_0/out RD_SEL2 0.01366f
C199 SNS RD_SEL4 0.01479f
C200 RD_SEL6 SNS 0.01479f
C201 REF Q 0.16655f
C202 f16/efuse_cell_0/out PGM16 1.72492f
C203 SNS RD_SEL20 0.01479f
C204 REF m1_117708_5374# 0.13782f
C205 Q RR 0.04388f
C206 RB RR 0.88931f
C207 RR m1_117708_5374# 0.45224f
C208 REF RD_LATCH 6.86407f
C209 VPP f15/efuse_cell_0/out 0.3759f
C210 SNS f15/efuse_cell_0/out 1.46743f
C211 f0/efuse_cell_0/out PGM1 0.01366f
C212 RD_LATCH RR 4.85457f
C213 VDD OUTB 2.15359f
C214 R QB 0.06984f
C215 PB NB 0.58656f
C216 RD_SEL20 f20/efuse_cell_0/out 0.08669f
C217 VPP PGM13 0.01018f
C218 SNS PGM13 0.14449f
C219 SNS RD_SEL22 0.01479f
C220 m1_142208_4609# RD_EN 0.26282f
C221 PGM13 f13/efuse_cell_0/out 1.72492f
C222 RD_SEL4 PGM4 0.02909f
C223 PGM19 f18/efuse_cell_0/out 0.01366f
C224 RD_SEL10 PGM11 0.02769f
C225 PGM9 RD_SEL9 0.02909f
C226 PGM23 RD_SEL22 0.02769f
C227 SNS OUTA 11.186f
C228 f1/efuse_cell_0/out RD_SEL1 0.08669f
C229 f4/efuse_cell_0/out f5/efuse_cell_0/out 0.12776f
C230 PGM22 RD_SEL21 0.02769f
C231 SNS RD_SEL0 0.01479f
C232 RD_SEL12 PGM13 0.02769f
C233 VDD QB 3.07899f
C234 f18/efuse_cell_0/out VPP 0.3759f
C235 REF VPP 0.02244f
C236 SNS f18/efuse_cell_0/out 1.46743f
C237 SNS REF 0.41831f
C238 RR VPP 0.01697f
C239 SNS RR 6.96191f
C240 RD_SEL5 f5/efuse_cell_0/out 0.08669f
C241 VPP f4/efuse_cell_0/out 0.3759f
C242 f3/efuse_cell_0/out PGM3 1.72492f
C243 f9/efuse_cell_0/out f10/efuse_cell_0/out 0.12776f
C244 SNS f4/efuse_cell_0/out 1.46743f
C245 PGM22 f21/efuse_cell_0/out 0.01366f
C246 PGM15 f15/efuse_cell_0/out 1.72492f
C247 RD_SEL18 PGM18 0.02909f
C248 PGM17 RD_SEL17 0.02909f
C249 PGM18 RD_SEL17 0.02769f
C250 RD_SEL6 f6/efuse_cell_0/out 0.08669f
C251 RB PB 0.01779f
C252 Q PB 9.46859f
C253 m1_117708_5374# PB 0.08604f
C254 T Q 0.07909f
C255 RD_SEL21 PGM21 0.02909f
C256 SNS RD_SEL5 0.01479f
C257 RD_LATCH PB 0.1906f
C258 PGM0 VPP 0.01018f
C259 f23/efuse_cell_0/out VPP 0.40198f
C260 OUTB QB 0.94386f
C261 PGM0 SNS 0.14449f
C262 f23/efuse_cell_0/out SNS 1.46743f
C263 RD_SEL9 PGM10 0.02769f
C264 SNS RD_SEL13 0.01479f
C265 PGM20 f19/efuse_cell_0/out 0.01366f
C266 RD_SEL13 f13/efuse_cell_0/out 0.08669f
C267 f21/efuse_cell_0/out PGM21 1.72492f
C268 PGM2 f2/efuse_cell_0/out 1.72492f
C269 R P 7.0749f
C270 f4/efuse_cell_0/out PGM4 1.72492f
C271 SNS RD_SEL21 0.01479f
C272 f23/efuse_cell_0/out PGM23 1.72492f
C273 PGM12 VPP 0.01018f
C274 VDD m1_150092_5100# 1.37985f
C275 SNS PGM12 0.14449f
C276 RD_SEL15 f15/efuse_cell_0/out 0.08669f
C277 VPP f17/efuse_cell_0/out 0.3759f
C278 R m1_142208_4609# 0.18058f
C279 SNS f17/efuse_cell_0/out 1.46743f
C280 RD_EN OUTA 0.18974f
C281 VPP f21/efuse_cell_0/out 0.3759f
C282 RD_SEL6 PGM7 0.02769f
C283 VPP f10/efuse_cell_0/out 0.3759f
C284 SNS NB 0.09516f
C285 Q m1_117708_5374# 0.05442f
C286 f8/efuse_cell_0/out RD_SEL7 0.01366f
C287 SNS f21/efuse_cell_0/out 1.46743f
C288 SNS f10/efuse_cell_0/out 1.46743f
C289 Q RD_LATCH 0.04577f
C290 RD_LATCH m1_117708_5374# 15.2826f
C291 REF RD_EN 3.64077f
C292 SNS PB 0.48905f
C293 RR RD_EN 0.75255f
C294 f21/efuse_cell_0/out f20/efuse_cell_0/out 0.12776f
C295 T SNS 0.1392f
C296 VPP f2/efuse_cell_0/out 0.3759f
C297 SNS f2/efuse_cell_0/out 1.46743f
C298 VDD P 2.8772f
C299 PGM12 RD_SEL12 0.02909f
C300 f15/efuse_cell_0/out f14/efuse_cell_0/out 0.12776f
C301 PGM20 RD_SEL20 0.02909f
C302 f15/efuse_cell_0/out RD_SEL14 0.01366f
C303 PGM1 RD_SEL1 0.02909f
C304 f7/efuse_cell_0/out VPP 0.3759f
C305 VDD m1_142208_4609# 3.90809f
C306 f18/efuse_cell_0/out PGM18 1.72492f
C307 SNS f7/efuse_cell_0/out 1.46743f
C308 f17/efuse_cell_0/out RD_SEL16 0.01366f
C309 f23/efuse_cell_0/out RD_EN 0.03238f
C310 f6/efuse_cell_0/out RD_SEL5 0.01366f
C311 f3/efuse_cell_0/out RD_SEL3 0.08669f
C312 R m1_147908_5100# 0.02818f
C313 P OUTB 0.71772f
C314 f16/efuse_cell_0/out f15/efuse_cell_0/out 0.12776f
C315 f9/efuse_cell_0/out VPP 0.3759f
C316 SNS RB 0.18828f
C317 SNS Q 0.21889f
C318 SNS m1_117708_5374# 0.24227f
C319 SNS f9/efuse_cell_0/out 1.46743f
C320 PGM22 VPP 0.01018f
C321 m1_150092_5100# QB 0.81094f
C322 SNS PGM22 0.14449f
C323 SNS RD_LATCH 0.08617f
C324 m1_142208_4609# OUTB 0.7701f
C325 PGM9 f8/efuse_cell_0/out 0.01366f
C326 f23/efuse_cell_0/out RD_SEL23 0.08669f
C327 PGM2 VPP 0.01018f
C328 f12/efuse_cell_0/out PGM13 0.01366f
C329 PGM2 SNS 0.14449f
C330 f1/efuse_cell_0/out RD_SEL0 0.01366f
C331 RD_SEL2 f2/efuse_cell_0/out 0.08669f
C332 RD_SEL10 PGM10 0.02909f
C333 R OUTA 0.76165f
C334 PB RD_EN 0.02091f
C335 PGM19 VPP 0.01018f
C336 f17/efuse_cell_0/out PGM17 1.72492f
C337 VDD m1_147908_5100# 1.53325f
C338 PGM19 SNS 0.14449f
C339 f17/efuse_cell_0/out PGM18 0.01366f
C340 VPP PGM21 0.01018f
C341 P QB 0.0697f
C342 SNS PGM21 0.14449f
C343 VPP f5/efuse_cell_0/out 0.3759f
C344 SNS f5/efuse_cell_0/out 1.46743f
C345 R REF 0.14993f
C346 f0/efuse_cell_0/out RD_SEL0 0.08669f
C347 RD_SEL8 f8/efuse_cell_0/out 0.08669f
C348 m1_142208_4609# QB 0.07465f
C349 PGM8 RD_SEL7 0.02769f
C350 RD_SEL13 f14/efuse_cell_0/out 0.01366f
C351 PGM21 f20/efuse_cell_0/out 0.01366f
C352 SNS VPP 0.13896f
C353 PGM19 RD_SEL19 0.02909f
C354 f6/efuse_cell_0/out f7/efuse_cell_0/out 0.12776f
C355 VPP f13/efuse_cell_0/out 0.37511f
C356 RD_SEL13 PGM14 0.02769f
C357 SNS f13/efuse_cell_0/out 1.46743f
C358 m1_147908_5100# OUTB 0.01913f
C359 VDD OUTA 2.31224f
C360 VPP f20/efuse_cell_0/out 0.37511f
C361 RB RD_EN 0.02313f
C362 Q RD_EN 0.8855f
C363 PGM12 f11/efuse_cell_0/out 0.01366f
C364 PGM23 VPP 0.01018f
C365 m1_117708_5374# RD_EN 16.97154f
C366 SNS f20/efuse_cell_0/out 1.46743f
C367 PGM23 SNS 0.14449f
C368 PGM2 RD_SEL2 0.02909f
C369 RD_LATCH RD_EN 0.93626f
C370 PGM9 RD_SEL8 0.02769f
C371 f10/efuse_cell_0/out RD_SEL9 0.01366f
C372 SNS RD_SEL19 0.01479f
C373 VDD REF 15.44997f
C374 f0/efuse_cell_0/out PGM0 1.72492f
C375 f10/efuse_cell_0/out f11/efuse_cell_0/out 0.12776f
C376 PGM8 f8/efuse_cell_0/out 1.72492f
C377 VDD RR 1.97733f
C378 PGM6 RD_SEL6 0.02909f
C379 SNS RD_SEL12 0.01479f
C380 VPP PGM4 0.01018f
C381 f15/efuse_cell_0/out PGM16 0.01366f
C382 RD_SEL12 f13/efuse_cell_0/out 0.01366f
C383 SNS PGM4 0.14449f
C384 PGM3 f2/efuse_cell_0/out 0.01366f
C385 f20/efuse_cell_0/out RD_SEL19 0.01366f
C386 OUTA OUTB 25.2703f
C387 f16/efuse_cell_0/out f17/efuse_cell_0/out 0.12776f
C388 f7/efuse_cell_0/out PGM7 1.72492f
C389 PGM12 f12/efuse_cell_0/out 1.72492f
C390 SNS RD_SEL16 0.01479f
C391 f22/efuse_cell_0/out RD_SEL22 0.08669f
C392 m1_147908_5100# QB 0.52448f
C393 RD_SEL11 PGM12 0.02769f
C394 PGM15 VPP 0.01018f
C395 f1/efuse_cell_0/out f2/efuse_cell_0/out 0.12776f
C396 SNS PGM15 0.14449f
C397 REF OUTB 0.13049f
C398 R PB 0.0507f
C399 SNS RD_SEL2 0.01479f
C400 f6/efuse_cell_0/out f5/efuse_cell_0/out 0.12776f
C401 R T 0.67854f
C402 RD_SEL3 f4/efuse_cell_0/out 0.01366f
C403 VPP RD_EN 0.24406f
C404 RD_SEL0 PGM1 0.02769f
C405 SNS RD_EN 0.15688f
C406 f6/efuse_cell_0/out VPP 0.37511f
C407 RD_SEL4 PGM5 0.02769f
C408 P m1_142208_4609# 3.48372f
C409 SNS f6/efuse_cell_0/out 1.46743f
C410 f9/efuse_cell_0/out RD_SEL9 0.08669f
C411 OUTA QB 0.65078f
C412 f3/efuse_cell_0/out VSS 24.8863f
C413 PGM3 VSS 3.85456f
C414 RD_SEL6 VSS 0.69133f
C415 Q VSS 7.62762f
C416 R VSS 3.27443f
C417 f2/efuse_cell_0/out VSS 24.88631f
C418 PGM2 VSS 3.85456f
C419 RD_SEL5 VSS 0.69133f
C420 P VSS 3.80811f
C421 f1/efuse_cell_0/out VSS 24.88629f
C422 PGM1 VSS 3.85456f
C423 RD_SEL4 VSS 0.69133f
C424 m1_147908_5100# VSS 0.45982f
C425 f0/efuse_cell_0/out VSS 25.02256f
C426 PGM0 VSS 3.89289f
C427 RD_SEL3 VSS 0.69133f
C428 T VSS 0.91347f
C429 RD_SEL2 VSS 0.69133f
C430 RD_SEL1 VSS 0.69133f
C431 SNS VSS 95.85413f
C432 RD_SEL0 VSS 0.69133f
C433 VDD VSS 30.16225f
C434 m1_142208_4609# VSS 22.14938f
C435 RD_LATCH VSS 5.47491f
C436 RR VSS 10.28306f
C437 REF VSS 11.07316f
C438 RD_SEL19 VSS 0.69133f
C439 RD_SEL18 VSS 0.69133f
C440 RD_SEL17 VSS 0.69133f
C441 RD_SEL16 VSS 0.69133f
C442 NB VSS 4.84909f
C443 PB VSS 20.08052f
C444 RD_SEL15 VSS 0.69133f
C445 RD_SEL14 VSS 0.69133f
C446 RD_SEL13 VSS 0.69133f
C447 RD_SEL12 VSS 0.69133f
C448 RD_SEL23 VSS 0.66859f
C449 RD_SEL11 VSS 0.69133f
C450 RD_SEL22 VSS 0.69133f
C451 RD_SEL10 VSS 0.69133f
C452 RD_SEL21 VSS 0.69133f
C453 m1_150092_5100# VSS 0.45142f
C454 VPP VSS 0.33861p
C455 RD_EN VSS 18.14763f
C456 RD_SEL20 VSS 0.69133f
C457 f19/efuse_cell_0/out VSS 24.8863f
C458 PGM19 VSS 3.85456f
C459 RB VSS 8.53911f
C460 f18/efuse_cell_0/out VSS 24.8863f
C461 PGM18 VSS 3.85456f
C462 f17/efuse_cell_0/out VSS 24.8863f
C463 PGM17 VSS 3.85456f
C464 f16/efuse_cell_0/out VSS 24.88631f
C465 PGM16 VSS 3.85456f
C466 f15/efuse_cell_0/out VSS 24.88629f
C467 PGM15 VSS 3.85456f
C468 f9/efuse_cell_0/out VSS 24.88631f
C469 PGM9 VSS 3.85456f
C470 f14/efuse_cell_0/out VSS 24.8863f
C471 PGM14 VSS 3.85456f
C472 f8/efuse_cell_0/out VSS 24.88629f
C473 PGM8 VSS 3.85456f
C474 m1_117708_5374# VSS 21.36065f
C475 f13/efuse_cell_0/out VSS 24.8863f
C476 PGM13 VSS 3.85456f
C477 OUTB VSS 9.02009f
C478 OUTA VSS 15.58195f
C479 f7/efuse_cell_0/out VSS 24.8863f
C480 PGM7 VSS 3.85456f
C481 f12/efuse_cell_0/out VSS 24.8863f
C482 PGM12 VSS 3.85456f
C483 f23/efuse_cell_0/out VSS 24.96891f
C484 PGM23 VSS 3.85456f
C485 f6/efuse_cell_0/out VSS 24.8863f
C486 PGM6 VSS 3.85456f
C487 RD_SEL9 VSS 0.69133f
C488 f11/efuse_cell_0/out VSS 24.8863f
C489 PGM11 VSS 3.85456f
C490 f22/efuse_cell_0/out VSS 24.88629f
C491 PGM22 VSS 3.85456f
C492 f5/efuse_cell_0/out VSS 24.8863f
C493 PGM5 VSS 3.85456f
C494 RD_SEL8 VSS 0.69133f
C495 f10/efuse_cell_0/out VSS 24.8863f
C496 PGM10 VSS 3.85456f
C497 f21/efuse_cell_0/out VSS 24.8863f
C498 PGM21 VSS 3.85456f
C499 QB VSS 8.035f
C500 f4/efuse_cell_0/out VSS 24.8863f
C501 PGM4 VSS 3.85456f
C502 RD_SEL7 VSS 0.69133f
C503 f20/efuse_cell_0/out VSS 24.8863f
C504 PGM20 VSS 3.85456f
.ends


VDD VDD 0 3.3
XB PGM0 RD_SEL0 PGM1 RD_SEL1 PGM2 RD_SEL2 PGM3 RD_SEL3 PGM4 RD_SEL4 PGM5 RD_SEL5 PGM6 RD_SEL6 PGM7 RD_SEL7 PGM8 RD_SEL8 PGM9 RD_SEL9 PGM10 RD_SEL10 PGM11 RD_SEL11 PGM12 RD_SEL12 PGM13 RD_SEL13 PGM14 RD_SEL14 PGM15 RD_SEL15 PGM16 RD_SEL16 PGM17 RD_SEL17 PGM18 RD_SEL18 PGM19 RD_SEL19 PGM20 RD_SEL20 PGM21 RD_SEL21 PGM22 RD_SEL22 PGM23 RD_SEL23 Q RD_EN RD_LATCH VDD 0 VPP efuse_bank24
RPAD VPP 0 1e9
CPAD VPP 0 2p
VRD_EN RD_EN 0 PWL(0 0 0.5u 0 0.52u 3.3)
VRD_LATCH RD_LATCH 0 PWL(0 0 3.0u 0 3.02u 3.3 3.5u 3.3 3.52u 0 6.5u 0 6.52u 3.3 7.0u 3.3 7.02u 0 10.0u 0 10.02u 3.3 10.5u 3.3 10.52u 0)
VRD_SEL0 RD_SEL0 0 0
VRD_SEL1 RD_SEL1 0 0
VRD_SEL2 RD_SEL2 0 0
VRD_SEL3 RD_SEL3 0 0
VRD_SEL4 RD_SEL4 0 PWL(0 0 0.5u 0 0.52u 3.3 3.5u 3.3 3.52u 0 7.5u 0 7.52u 3.3 10.5u 3.3 10.52u 0)
VRD_SEL5 RD_SEL5 0 PWL(0 0 4.0u 0 4.02u 3.3 7.0u 3.3 7.02u 0)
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
VPGM4 PGM4 0 0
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
.option rshunt=1e12
.tran 0.1n 11u 0 0.1n
.meas tran vsns0 FIND v(XB.SNS) AT=2.9u
.meas tran vref0 FIND v(XB.REF) AT=2.9u
.meas tran vsns1 FIND v(XB.SNS) AT=6.4u
.meas tran vref1 FIND v(XB.REF) AT=6.4u
.meas tran dset1 FIND par('v(XB.SNS)-v(XB.REF)') AT=5.0u
.meas tran dset0 FIND par('v(XB.REF)-v(XB.SNS)') AT=8.5u
.meas tran q1 FIND v(Q) AT=3.8u
.meas tran q2 FIND v(Q) AT=7.3u
.meas tran q3 FIND v(Q) AT=10.8u
.end
