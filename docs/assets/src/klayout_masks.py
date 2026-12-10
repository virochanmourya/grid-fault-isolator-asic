# Called by render_chip.py:  klayout -zz -r klayout_masks.py -rd gds=.. -rd outdir=.. -rd w=.. -rd h=.. [-rd box=x1,y1,x2,y2 um] -rd layers=l/d,...
# KLayout batch: one white-on-black mask PNG per layer for a given box (um).
import pya
gds=globals()["gds"]; outdir=globals()["outdir"]; w=int(globals()["w"]); h=int(globals()["h"])
box=globals().get("box"); layers=globals()["layers"].split(",")
view=pya.LayoutView()
view.set_config("background-color","#000000"); view.set_config("grid-visible","false"); view.set_config("text-visible","false")
view.set_config("bitmap-oversampling","2")
idx=view.load_layout(gds,True); view.max_hier()
ly=view.cellview(idx).layout(); top=max(ly.top_cells(),key=lambda t:t.dbbox().area())
view.select_cell(top.cell_index(),idx)
if box:
    x1,y1,x2,y2=(float(v) for v in box.split(",")); db=pya.DBox(x1,y1,x2,y2)
else:
    db=top.dbbox().enlarged(pya.DVector(15,15))
for src in layers:
    view.clear_layers()
    lp=pya.LayerPropertiesNode(); lp.source=src+"@1"; lp.fill_color=0xffffff; lp.frame_color=0xffffff; lp.dither_pattern=0; lp.width=1
    view.insert_layer(view.end_layers(),lp)
    view.zoom_box(db)
    view.save_image(f"{outdir}/{src.replace('/','_')}.png",w,h)
print("done")
