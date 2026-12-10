# Unstyled KLayout view of the signed-off chip (run full16), for comparison with the styled chip_layout.png.
# A plain KLayout batch screenshot: the PDK's gf180mcu.lyp as shipped, full hierarchy, KLayout's default view
# settings; no compositing, recolouring or sharpening.
#
#     klayout -zz -r docs/assets/src/render_chip_raw.py          (run from the repository root)
#     python3 -c "import oxipng; oxipng.optimize('docs/assets/chip_layout_klayout.png', level=4)"   (lossless)
#
# PDK_ROOT defaults to /opt/pdk (gf180mcuD, as in asic/gf180_chip/config.yaml).
import os
import pya

PX = 2400
pdk = os.environ.get("PDK_ROOT", "/opt/pdk")
lyp = f"{pdk}/gf180mcuD/libs.tech/klayout/tech/gf180mcu.lyp"
gds = "asic/gf180_chip/signoff/full16/final/gds/lora_pole_chip.gds.gz"
out = "docs/assets/chip_layout_klayout.png"

view = pya.LayoutView()
idx = view.load_layout(gds, True)
view.load_layer_props(lyp)
view.max_hier()
view.zoom_fit()
view.save_image(out, PX, PX)
print("wrote", out)
