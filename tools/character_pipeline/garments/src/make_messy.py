"""Variants of the kirtle, each with one habit of a hand-modeled garment, for the intake and converter to
absorb (2026-12-17). Run on kirtle.blend; writes <out>/messy.blend with garments k_<habit>, each alone in
its own outfit of that name.

    blender -b --factory-startup kirtle.blend --python make_messy.py -- <out dir>

Not for the drop folder: put messy.blend in the drop folder of a scratch checkout, export there, and
compare each outfit with the kirtle in QA and in renders (QA's areas did not show the cracks these
caused before the intake welded and oriented; a render did). Results in docs/systems/characters.md,
"A garment as an artist leaves it".
"""
import math
import os
import sys

import bmesh
import bpy
import numpy as np

out = sys.argv[sys.argv.index('--') + 1]
src = bpy.data.objects['kirtle']
coll = bpy.data.collections['garments']


def clone(name):
    ob = src.copy()
    ob.data = src.data.copy()
    ob.name = ob.data.name = name
    coll.objects.link(ob)
    ob['outfits'] = name
    return ob


def edit(ob, fn):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    fn(bm)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()


def apply(ob, mod):
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.modifier_apply(modifier=mod.name)


# Blender frame: z up, -y front (authoring.to_kit maps it); the body's axis near x = 0, y = 0.

# 1. Solidify left on, live (the intake turns it off)
ob = clone('k_solidlive')
m = ob.modifiers.new('thick', 'SOLIDIFY')
m.thickness, m.offset = 0.004, 1.0

# 2. Solidify applied: a closed shell, two sheets 4 mm apart joined at every open edge
ob = clone('k_solidapplied')
m = ob.modifiers.new('thick', 'SOLIDIFY')
m.thickness, m.offset = 0.004, 1.0
apply(ob, m)

# 3. Folds sculpted in: subdivided, then pushed along the normals in vertical waves and noise (8 mm)
ob = clone('k_folds')
m = ob.modifiers.new('sub', 'SUBSURF')
m.levels = 1
apply(ob, m)


def folds(bm):
    bm.normal_update()
    rng = np.random.default_rng(1)
    for v in bm.verts:
        a = math.atan2(v.co.y, v.co.x)
        d = 0.006 * math.sin(14 * a + 3 * v.co.z) + 0.002 * rng.standard_normal()
        v.co += v.normal * d


edit(ob, folds)

# 4. Split along seams (as an import splits vertices at UV seams): four islands by the signs of x and y
ob = clone('k_split')


def split(bm):
    def island(f):
        c = f.calc_center_median()
        return (c.x > 0, c.y > 0)
    seams = [e for e in bm.edges if len(e.link_faces) == 2
             and island(e.link_faces[0]) != island(e.link_faces[1])]
    bmesh.ops.split_edges(bm, edges=seams)


edit(ob, split)

# 5. Half its faces wound the other way (normals flipped by hand on one side)
ob = clone('k_flipped')


def flip(bm):
    bmesh.ops.reverse_faces(bm, faces=[f for f in bm.faces if f.calc_center_median().x > 0])


edit(ob, flip)

# 6. Dense: two levels of subdivision left live (the intake applies modifiers)
ob = clone('k_dense')
ob.modifiers.new('sub', 'SUBSURF').levels = 2

# 7. Sunk: a patch on the chest pushed 2 cm in, into the skin (a careless sculpt)
ob = clone('k_sunk')


def sink(bm):
    bm.normal_update()
    for v in bm.verts:
        d = math.dist((v.co.x, v.co.z), (0.0, 1.3))
        if v.co.y < 0 and d < 0.08:
            v.co -= v.normal * 0.02 * (1 - d / 0.08)


edit(ob, sink)

# 8. Mirror modifier, its center seam not merged (left half deleted, Mirror with merge off)
ob = clone('k_mirror')


def half(bm):
    bmesh.ops.delete(bm, geom=[v for v in bm.verts if v.co.x < -1e-4], context='VERTS')
    # the cut's edge on the mirror plane, as a modeled half's center loop is (the kirtle has none there)
    for e in bm.edges:
        if len(e.link_faces) == 1:
            for v in e.verts:
                if v.co.x < 0.03:
                    v.co.x = 0.0


edit(ob, half)
m = ob.modifiers.new('mirror', 'MIRROR')
m.use_mirror_merge = False

# 9. Unit and axes of an import: mesh in centimeters with Y up, the object scaled 0.01 and turned back
ob = clone('k_units')
R = np.array([[1, 0, 0], [0, 0, 1], [0, -1, 0]], float)  # z up -> y up
for v in ob.data.vertices:
    v.co = tuple(100.0 * (R @ np.array(v.co)))
ob.data.update()
ob.scale = (0.01, 0.01, 0.01)
ob.rotation_euler = (math.radians(90), 0, 0)

# 10. A separate piece flipped on its own: the belt joined into the kirtle's object, its faces wound
# toward the body (one piece of several modeled inside out; the garment as a whole still faces out)
ob = clone('k_piece')
belt = bpy.data.objects['belt'].copy()
belt.data = bpy.data.objects['belt'].data.copy()
coll.objects.link(belt)
edit(belt, lambda bm: bmesh.ops.reverse_faces(bm, faces=bm.faces[:]))
bpy.ops.object.select_all(action='DESELECT')
belt.select_set(True)
ob.select_set(True)
bpy.context.view_layer.objects.active = ob
bpy.ops.object.join()

for n in ('kirtle', 'belt'):
    bpy.data.objects.remove(bpy.data.objects[n])
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(out, 'messy.blend'))
for ob in coll.objects:
    print('VARIANT', ob.name, len(ob.data.vertices), [m.type for m in ob.modifiers])
