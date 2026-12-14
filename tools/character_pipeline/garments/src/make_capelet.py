"""A stand-in for an artist modelling on the template (authoring.py), the way one would by hand: a capelet,
a ring of cloth pinned round the neck and dropped onto the shoulders with Blender's cloth simulation (the
base, and with CAPELET_OVER the garment it is worn over, as colliders), then given thickness with a
Solidify modifier, left live (the intake leaves it off). Its faces come out facing the body, as a sheet
an artist makes often does (the converter turns it). Writes ../<CAPELET_NAME>.blend.

    CAPELET_OVER=habit blender -b --factory-startup <template .blend> --python make_capelet.py

The shipped capelet is that call. The variants compared on 2026-12-13 (research
2026-12-12-character-design, slice/probes/capelet_variants/): draped
on the bare body with Solidify (capelet), without (capesheet), and over the habit without (capeover).
"""
import math
import os

import bmesh
import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
NECK = (0.0, 0.015, 1.585)  # Blender frame: the neck's centre a little above its base
INNER = (0.078, 0.072)  # the collar's half widths across and front to back
OUTER = 0.34
SEGMENTS, RINGS = 64, 16
FRAMES = 60

# Variants (environment): CAPELET_NAME (garment and file name), CAPELET_SOLID=0 (no Solidify: one sheet),
# CAPELET_OVER=habit (drape it over that example garment as well as the body, as it is to be worn).
NAME = os.environ.get('CAPELET_NAME', 'capelet')
SOLID = os.environ.get('CAPELET_SOLID', '1') == '1'
OVER = os.environ.get('CAPELET_OVER', '')

colliders = [bpy.data.objects['base']]
if OVER:
    bpy.context.scene.view_layers[0].layer_collection.children['examples'].exclude = False
    colliders.append(bpy.data.objects[OVER])
mods = []
for c in colliders:
    mods.append((c, c.modifiers.new('collision', 'COLLISION')))
    c.collision.thickness_outer = 0.006
    c.collision.cloth_friction = 5.0

bm = bmesh.new()
grid = []
for r in range(RINGS + 1):
    t = r / RINGS
    row = []
    for s in range(SEGMENTS):
        a = 2 * math.pi * s / SEGMENTS
        rx = INNER[0] + (OUTER - INNER[0]) * t
        ry = INNER[1] + (OUTER - INNER[1]) * t
        row.append(bm.verts.new((NECK[0] + rx * math.cos(a), NECK[1] + ry * math.sin(a), NECK[2] + 0.02 * t)))
    grid.append(row)
for r in range(RINGS):
    for s in range(SEGMENTS):
        s1 = (s + 1) % SEGMENTS
        bm.faces.new((grid[r][s], grid[r][s1], grid[r + 1][s1], grid[r + 1][s]))
me = bpy.data.meshes.new(NAME)
bm.to_mesh(me)
ob = bpy.data.objects.new(NAME, me)
bpy.data.collections['garments'].objects.link(ob)
pin = ob.vertex_groups.new(name='pin')
pin.add(list(range(SEGMENTS)), 1.0, 'REPLACE')

cl = ob.modifiers.new('cloth', 'CLOTH')
cl.settings.quality = 8
cl.settings.mass = 0.2
cl.settings.vertex_group_mass = 'pin'
cl.collision_settings.distance_min = 0.006
cl.collision_settings.use_self_collision = True
cl.collision_settings.self_distance_min = 0.004
sc = bpy.context.scene
sc.frame_start, sc.frame_end = 1, FRAMES
for f in range(1, FRAMES + 1):
    sc.frame_set(f)
bpy.context.view_layer.objects.active = ob
bpy.ops.object.modifier_apply(modifier='cloth')
sc.frame_set(1)
for c, m in mods:
    c.modifiers.remove(m)
sc.view_layers[0].layer_collection.children['examples'].exclude = True

if SOLID:
    so = ob.modifiers.new('thickness', 'SOLIDIFY')
    so.thickness = 0.004
    so.offset = 1.0
ob.modifiers.new('smooth', 'SUBSURF').levels = 1
ob['layer'] = 4
ob['role'] = 'boot'  # leather
ob['outfits'] = f'{NAME}:habit'  # a new outfit: the habit's garments and this
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, '..', NAME + '.blend'))
print(NAME, 'written')
