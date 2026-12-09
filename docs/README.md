# Documentation index

Start with the project page: the [top-level README](../README.md) (what the project does, how it works, results).

| Document | What it covers |
|---|---|
| [REPRODUCE.md](REPRODUCE.md) | Requirements and environment variables; flash, rebuild and simulate the FPGA part; run the GF180 chip flow and the gate-level simulations; the 5 V VPP section; sign-off waivers; folder map; provenance |
| [VERIFICATION.md](VERIFICATION.md) | Every result with its label (HW-MEASURED, HW-OBSERVED, RTL-SIM, GLS, SIGN-OFF, SPICE, NOT RUN) and the file that holds the evidence; limitations |
| [FPGA_GUIDE.md](FPGA_GUIDE.md) | Operating guide for the two Basys 3 boards: builds and flashing, every switch / button / LED / display digit per build, Pmod pinouts, wiring, power-up order, every demo case step by step, common problems |
| [DEMO_CHECKLIST.md](DEMO_CHECKLIST.md) | The hardware-session checklists as used on 27 Nov - 1 Dec 2026 (pass criteria fixed before each session) |
| [BOARD_A_PINMAP.md](BOARD_A_PINMAP.md) | Board A with the smart-meter PCB: which PCB net reaches which Pmod pin, relay, divider, calibration values |
| [HW_FINDINGS.md](HW_FINDINGS.md) | Radio behaviour found on hardware that the behavioural model did not show, and the fixes |
| [PROVENANCE.md](PROVENANCE.md) | Files copied from the metering-core project and the packet spec, with every change made to the copies |
| [spec_v0.2_README.md](spec_v0.2_README.md) | Support files of the over-the-air packet spec v0.2 |
| [assets/](assets/) | README figures; `assets/src/` holds the scripts that generate them from the result files |
| [../sim/results/gf180_chip_stages.md](../sim/results/gf180_chip_stages.md) | GF180 chip: every physical-design stage, numbers, problems and fixes, sign-off (full12, then full16 with the eFuse bank), GLS (one and two chips), KLayout DRC |
| [../asic/efuse/README.md](../asic/efuse/README.md), [../asic/efuse/DESIGN.md](../asic/efuse/DESIGN.md) | eFuse ID bank: programming condition, design, SPICE and layout results, waiver |
| [../asic/gf180_chip/pin_table.md](../asic/gf180_chip/pin_table.md) | Chip pin table |
| [../sim/results/archive/](../sim/results/archive/) | Uncited repeat runs of the radio bring-up, kept for completeness |
