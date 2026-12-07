# Documentation index

The project overview, folder map, build / simulation / flow commands and the verification status are in the top-level
`README.md` (one folder up).

| Document | What it covers |
|---|---|
| `FPGA_GUIDE.md` | Operating guide for the two Basys 3 boards: builds and flashing, every switch / button / LED / display digit per build, Pmod pinouts, wiring, power-up order, every demo case step by step, common problems |
| `DEMO_CHECKLIST.md` | The hardware-session checklists as used on 27 Nov - 1 Dec 2026 (pass criteria fixed before each session) |
| `BOARD_A_PINMAP.md` | Board A with the smart-meter PCB: which PCB net reaches which Pmod pin, relay, divider, calibration values |
| `HW_FINDINGS.md` | Radio behaviour found on hardware that the behavioural model did not show, and the fixes |
| `PROVENANCE.md` | Files copied from the Metering_Core project and the packet spec, with every change made to the copies |
| `spec_v0.2_README.md` | Support files of the over-the-air packet spec v0.2 |
| `../sim/results/gf180_chip_stages.md` | GF180 chip: every physical-design stage, numbers, problems and fixes, sign-off (full12, then full16 with the eFuse bank), GLS (one and two chips), KLayout DRC |
| `../asic/efuse/README.md`, `../asic/efuse/DESIGN.md` | eFuse ID bank: programming condition, design, SPICE and layout results, waiver |
| `../asic/gf180_chip/pin_table.md` | Chip pin table |
