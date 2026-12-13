# PCB: the files used to mill the board

The smart-meter PCB of board A: single-sided bare laminate, no soldermask, copper on the bottom only, isolation-milled. The files in
[`gerber/`](gerber/) are the ones used to mill the board.

> **These files are pre-mirrored for milling from the copper side.** They show the copper as you see it with the
> copper side up (the milled board turned over). A Gerber viewer's default top view therefore shows them mirrored
> relative to the design. That is intentional: do not mirror them again. Check: the two 12 V screw-terminal pads and
> the wide 12 V track are on the **right** edge, and the two rows of 15 pads (the ESP32 dock) are at the top left.

| File | What it is |
|---|---|
| [`grid_fault_isolator_pcb_bottom_copper.gbl`](gerber/grid_fault_isolator_pcb_bottom_copper.gbl) | Bottom copper, RS-274X, mm, format 4.5; 22 apertures, 327 track segments, 200 pads |
| [`grid_fault_isolator_pcb_drill.drl`](gerber/grid_fault_isolator_pcb_drill.drl) | Excellon drill, metric, 200 holes, all non-plated, no vias |
| [`grid_fault_isolator_pcb_outline.gko`](gerber/grid_fault_isolator_pcb_outline.gko) | Board outline, 0,0 to 130,100 mm (origin lower left) |

Counts are from the files themselves. The board outline is **130.0 × 100.0 mm** (line centres of the outline file).

## Copper and drill rules (from the files)

- **Track widths:** 0.8 mm (177 segments), 1.5 mm (130) and 3.0 mm (20; the 12 V path).
- **Gaps:** at least 0.6 mm copper to copper, and at least 1.0 mm to the 12 V nets and to the board edge (copper
  file header).
- **Holes** (drill file): 0.800 mm × 40 (resistors), 0.914 mm × 20, 1.067 mm × 98 (headers), 1.168 mm × 22,
  1.230 mm × 3, 1.290 mm × 1, 1.320 mm × 16.

## How it was milled

- **Machine:** Roland SRM-20.
- **Isolation:** a 0.2 mm engraving bit cuts a groove around each net and leaves the rest of the copper in place
  (no copper clearing).
- **Holes:** every hole was first drilled with the 0.8 mm bit (the drill file says "for boring with the 0.8 mm
  bit"); the larger holes were opened up afterwards.
- **Clearance:** the 0.6 mm minimum gap is the rule the copper was laid out to; see "Lessons learned" in
  [../README.md](../README.md#lessons-learned).

The same files drive the copper render in the main README
([`docs/assets/src/render_pcb.py`](../../docs/assets/src/render_pcb.py)).

## Net map and parts placement

<p align="center">
  <img src="net_map_copper_side_up.png" alt="Net map of the PCB, copper side up, with the 12 V terminals on the right; colours by net class" width="88%">
  <br><sub>Net map (copper side up).</sub>
</p>

<p align="center">
  <img src="parts_placement.png" alt="Parts placement as built, seen from the parts side: every part on its own pads with its reference and fitted value; parts not fitted in grey" width="88%">
  <br><sub>Parts placement as built (parts side = the copper files mirrored about the vertical centre line). Generated
  by <a href="../../docs/assets/src/make_assembly.py">make_assembly.py</a> from the drill and copper files and the
  netlist, with the fitted values; the full sheet with the wiring is <a href="../wiring/WIRING.md">WIRING.md</a>.</sub>
</p>

## Not included

- **OrCAD design source:** not included. The logical netlist (OrCAD Capture, exported 4 Nov 2026) is the source of the
  parts list in [../bom.md](../bom.md).
- **Schematic:** to be added.
- The lab's fallback copper and drill files (pads drawn as strokes, every hole at 0.8 mm) were not needed and are not
  included.
