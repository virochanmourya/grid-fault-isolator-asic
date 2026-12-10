"""Encode a PNG frame sequence as an H.264 MP4 with Blender's bundled FFmpeg (libx264), via the sequencer.

    blender -b --factory-startup -P blender_encode.py -- <frames_dir> <out.mp4> <fps> <kbit/s>
"""
import os
import sys

import bpy

frames_dir, out, fps, kbps = sys.argv[sys.argv.index("--") + 1:][:4]
files = sorted(f for f in os.listdir(frames_dir) if f.endswith(".png"))
sc = bpy.context.scene
img = bpy.data.images.load(os.path.join(frames_dir, files[0]))
sc.render.resolution_x, sc.render.resolution_y = img.size
sc.render.resolution_percentage = 100
sc.render.fps, sc.frame_start, sc.frame_end = int(fps), 1, len(files)
ed = sc.sequence_editor_create()
strip = ed.strips.new_image("frames", os.path.join(frames_dir, files[0]), 1, 1)
for f in files[1:]:
    strip.elements.append(f)
strip.colorspace_settings.name = "sRGB"
sc.view_settings.view_transform = "Standard"         # the frames are already display-referred
sc.view_settings.look = "None"
sc.render.use_sequencer = True
sc.render.use_compositing = False
im = sc.render.image_settings
im.media_type = "VIDEO"
im.file_format = "FFMPEG"
ff = sc.render.ffmpeg
ff.format, ff.codec = "MPEG4", "H264"
ff.constant_rate_factor = "NONE"
ff.ffmpeg_preset = "BEST"
ff.video_bitrate = int(kbps)                         # average rate: sets the file size (8 s x rate)
ff.maxrate, ff.minrate, ff.buffersize = int(kbps) * 2, 0, int(kbps) * 2
ff.gopsize = int(fps)
ff.audio_codec = "NONE"
sc.render.filepath = out
sc.render.use_file_extension = False
bpy.ops.render.render(animation=True)
print(f"MP4 {out}: {len(files)} frames at {fps} fps, {os.path.getsize(out) / 1e6:.2f} MB")
