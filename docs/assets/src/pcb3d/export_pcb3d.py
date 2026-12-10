"""Export hardware/3d/pcb.kicad_pcb as a .pcb3d file with the pcb2blender exporter, without the GUI.

Runs inside the KiCad 10 Flatpak (pcbnew Python):

    flatpak run --command=python3 org.kicad.KiCad export_pcb3d.py <board.kicad_pcb> <out.pcb3d>

It drives the official pcb2blender exporter (v2.17.5, installed by hand in KiCad's third-party plugin folder,
since the Plugin and Content Manager offers it for KiCad 9 only) exactly as its "Export to Blender" button does:
get_boarddefs() then export_pcb3d(). Three things differ from the button; none changes what is exported:
- ActionPlugin.register() needs the PCB editor, so it is skipped while the package is imported;
- pcbnew.GetBoard() returns the editor's board, so it is pointed at the board loaded here;
- pcbnew.ExportVRML() also exports the editor's board (and the 3D model resolver needs a running KiCad), so the
  exporter's call is passed, argument for argument, to `kicad-cli pcb export vrml`: metres (scale 0.001 per mm),
  no DNP parts, the models copied as relative files, origin 0,0.
"""
import os
import subprocess
import sys

import pcbnew

board_path, out_path = (os.path.abspath(p) for p in sys.argv[1:3])
plugins = os.path.join(os.environ["XDG_DATA_HOME"], "kicad/10.0/3rdparty/plugins")
sys.path.insert(0, plugins)

pcbnew.ActionPlugin.register = lambda self: None
import com_github_30350n_pcb2blender.export as exporter  # noqa: E402
import com_github_30350n_pcb2blender.pcb3d as pcb3d  # noqa: E402

board = pcbnew.LoadBoard(board_path)
pcbnew.GetBoard = lambda: board


def export_vrml(wrl, mm_to_unit, unspecified, dnp, copy_models, relative, models_dir, x_ref, y_ref):
    assert (mm_to_unit, unspecified, dnp, copy_models, relative, x_ref, y_ref) == (0.001, True, False, True, True, 0, 0)
    wrl, models_dir = str(wrl), str(models_dir)
    subprocess.run(["kicad-cli", "pcb", "export", "vrml", "-f", "--no-dnp", "--units", "m", "--user-origin", "0x0mm",
                    "--models-dir", os.path.relpath(models_dir, os.path.dirname(wrl)), "--models-relative",
                    "-o", wrl, board_path], check=True, cwd=os.path.dirname(wrl), stdout=subprocess.DEVNULL)
    return True


pcbnew.ExportVRML = export_vrml

boarddefs, ignored = exporter.get_boarddefs(board)
exporter.export_pcb3d(out_path, boarddefs)
meta = os.path.join(plugins, "com_github_30350n_pcb2blender/metadata.json")
version = __import__("json").load(open(meta))["versions"][0]["version"]
print(f"pcb2blender exporter {version} on KiCad {pcbnew.Version()}: {out_path} "
      f"({os.path.getsize(out_path) / 1e6:.2f} MB, {len(boarddefs)} board definitions, ignored {ignored})")
print("round drills are written as", pcb3d.DrillShape(pcbnew.PAD_DRILL_SHAPE_CIRCLE).name,
      "(KiCad 10 renumbered the drill-shape enum; the importer uses it only for the solder-joint hole)")
