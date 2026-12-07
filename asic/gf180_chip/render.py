# render.py - KLayout batch render of a GDS to PNG with the GF180MCU layer colours (headless).
#   klayout -zz -r asic/gf180_chip/render.py -rd gds=<file.gds> -rd out=<file.png> [-rd box="x1,y1,x2,y2" (um)]
#           [-rd w=2400] [-rd h=2400] [-rd lyp=<layer properties>] [-rd hide="layer/dt,..."] [-rd title="..."]
# Default lyp: the PDK's gf180mcu.lyp. Default box: the whole top cell. White background for print.
import pya

gds = globals().get("gds")
out = globals().get("out")
w = int(globals().get("w", 2400))
h = int(globals().get("h", 2400))
lyp = globals().get("lyp", __import__("os").environ.get("PDK_ROOT", "/opt/pdk") + "/ciel/gf180mcu/versions/54435919abffb937387ec956209f9cf5fd2dfbee/gf180mcuD/"
                           "libs.tech/klayout/tech/gf180mcu.lyp")
box = globals().get("box")
hide = [x for x in globals().get("hide", "").split(",") if x]

view = pya.LayoutView()
view.set_config("background-color", "#ffffff")
view.set_config("grid-visible", "false")
view.set_config("text-visible", "false")
idx = view.load_layout(gds, True)
view.max_hier()
view.load_layer_props(lyp)
for lp in view.each_layer():
    if f"{lp.source_layer}/{lp.source_datatype}" in hide:
        lp.visible = False
if box:
    x1, y1, x2, y2 = (float(v) for v in box.split(","))
    view.zoom_box(pya.DBox(x1, y1, x2, y2))
else:
    view.zoom_fit()
view.save_image(out, w, h)
cv = view.cellview(idx)
print("rendered", gds, "top", cv.cell.name, "bbox um", cv.cell.dbbox(), "->", out)
