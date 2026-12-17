"""Garments modeled by hand on the base, in Blender: the template an artist models on, and the intake that
reads what they made into the build.

    blender -b --factory-startup --python authoring.py -- template [<out .blend>]

writes the template (default authoring/base_template.blend): the neutral base as object 'base' (not
selectable), each family as one of its shape keys (to check a garment's fit on every body, not to model
on), the scripted garments (authored.py) in the excluded collection 'examples', and an empty collection
'garments'. Blender's frame: meters, Z up, the figure facing -Y (Blender's front view), feet on the floor.

A garment file is a copy of the template with garments in the 'garments' collection. The build takes the
files in GARMENTS (tools/character_pipeline/garments/*.blend in tt-sim); one saved elsewhere is work in
progress, shown by the live preview but not built. Per mesh object in 'garments' (the add-on's Garment
section edits these):
- the object's name is the garment's name (unique across the slice);
- custom property 'layer' (int, required): its layer, outward from the skin (trews 1, wraps 2, a
  smock or habit 3, anything worn over those 4);
- custom property 'color' (optional, default 'main'): which of the figure's palette colors it takes:
  main, second, accent (cloth colors), leather or metal. The figure picks the actual color of each
  (its recipe, from the kit's color sets), so one garment shows in every color a character can have.
  Files from before 2026-12-14 have 'role' instead, read as its color (top main, bottom second, robe
  accent, boot leather), or 'colour' (the British spelling, used for a few hours), read as 'color';
- custom property 'outfits' (optional): the outfits the garment is worn in, comma separated. An entry
  'name' puts it in outfit name (made if there is none); 'name:other' makes outfit name start as a
  copy of outfit other (another garment's, authored.OUTFITS or the store outfits) and adds the garment.
  The add-on edits this as a list of the outfits there are, with a New Outfit button; a garment in no
  outfit is shown alone by the preview and worn by no character;
- custom property 'rigid' (optional, default off): a hard piece (helmet, pauldron, buckle, horns), kept
  exactly as modeled and carried by one bone: it scales with that bone on each family and never bends.
  Model it clear of the skin (1 to 3 cm for a helmet) and open where the body leaves it (a helmet stops
  above the jaw); Solidify stays on. Custom property 'bone' (optional) names the bone, else the bone the
  skin under it is most weighted to is used (the head, for a helmet). Cloth is never rigid: a sphere
  converted as cloth, through the face and below the jaw, had vertices shoot 4 to 10 cm out of shape
  (garment_convert, "rigid pieces");
- custom property 'hang' (optional, default 0, off; True reads as 1): cloth hung from the shoulders over
  the arms (a cloak): that share of its weight on the arms (shoulder joint down) moves to the upper
  spine, so it follows the body rather than the arms it covers, and the figure pushes it off the arms and legs
  each frame (garment_convert.convert_garment `hang`; the figure shader's limb push). Without it, cloth
  over an arm is weighted to that arm and rises with it like a wing (2026-12-17). Model such a garment
  for the arms it covers: shaped round the template's A-pose arms it stands out like a bell when they
  come down.
Modifiers are applied as they show in the viewport, transforms too, except Solidify: cloth is drawn as one
sheet, and a 4 mm Solidify simplified to the converter's 4.5 cm edges crossed itself in 273 of 582 faces
(2026-12-13), so the intake leaves it off. Which way a sheet's faces point does not matter either (the
converter turns a garment that faces the skin: garment_convert.face_out; keep its pieces' normals
consistent with each other, a lining facing in under an outer face). The model is on the
neutral base at rest; nothing else is asked of it: the converter (garment_convert) does the rest, the same
as for every garment. Drape over the garments it is worn over (collide with them), not the body alone:
a capelet draped on the bare body left the converter 17 to 74 places per family it could not lift clear of
the habit, one draped over the habit 0 to 4.

While modeling, use the Blender add-on (tt-sim garments: the Garments tab of the 3D Viewport's sidebar,
installed by tools/character_pipeline/install_addon.py): Start Preview, and each save of the open file or
of the drop folder's files shows on every family in the game's renderer about 10 to 20 seconds later, with
the converter's report and the QA tool's counts. Without the add-on, `python
tools/character_pipeline/live.py [--file <.blend>]` does the same.
"""
from __future__ import annotations

import glob
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TEMPLATE = os.path.join(HERE, 'authoring', 'base_template.blend')
GARMENTS = os.path.join(HERE, 'garments')
COLORS = ('main', 'second', 'accent', 'leather', 'metal')  # export_slice.SLOT maps each to a palette slot
OLD_ROLES = {'top': 'main', 'bottom': 'second', 'robe': 'accent', 'boot': 'leather', 'metal': 'metal'}

import numpy as np  # noqa: E402


def to_blender(V: np.ndarray) -> np.ndarray:
    """Kit frame (Y up, +Z front) -> Blender's (Z up, -Y front)."""
    return np.column_stack([V[:, 0], -V[:, 2], V[:, 1]])


def to_kit(V: np.ndarray) -> np.ndarray:
    return np.column_stack([V[:, 0], V[:, 2], -V[:, 1]])


def _mesh_object(bpy, name, V, F, coll):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in to_blender(V)], [], [tuple(int(i) for i in f) for f in F])
    me.update()
    ob = bpy.data.objects.new(name, me)
    coll.objects.link(ob)
    return ob


def make_template(base, fams: dict, examples: list, path: str = TEMPLATE) -> None:
    import bpy
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = 'METRIC'
    cb = bpy.data.collections.new('base')
    sc.collection.children.link(cb)
    ob = _mesh_object(bpy, 'base', base.V, base.F, cb)
    ob.hide_select = True
    ob.shape_key_add(name='Neutral')
    for name, Vf in fams.items():
        if name == 'Neutral':
            continue
        k = ob.shape_key_add(name=name)
        k.data.foreach_set('co', to_blender(Vf).ravel())
        k.value = 0.0  # a new key starts at 1 (Blender 5.3): off until the artist dials a family in
    cx = bpy.data.collections.new('examples')
    sc.collection.children.link(cx)
    for name, role, layer, P, F in examples:
        g = _mesh_object(bpy, name, P, F, cx)
        g['layer'], g['color'] = layer, OLD_ROLES[role]
    sc.view_layers[0].layer_collection.children['examples'].exclude = True
    sc.collection.children.link(bpy.data.collections.new('garments'))
    t = bpy.data.texts.new('README')
    t.write(__doc__)
    # every 3D view opens on the figure, from the front and a little to its right, instead of the default
    # view's 1.8 m figure seen from 15 m away
    from mathutils import Euler
    for screen in bpy.data.screens:
        for area in screen.areas:
            for space in area.spaces:
                if space.type == 'VIEW_3D':
                    r3d = space.region_3d
                    r3d.view_location = (0.0, 0.0, 0.95)
                    r3d.view_distance = 3.2
                    r3d.view_rotation = Euler((math.radians(80), 0.0, math.radians(20))).to_quaternion()
                    r3d.view_perspective = 'PERSP'
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=path)


def color_of(props, where: str = '') -> str:
    """A garment's color from its custom properties: 'color', else the older 'colour' or 'role', else main."""
    c = (str(props.get('color', '')) or str(props.get('colour', ''))
         or OLD_ROLES.get(str(props.get('role', '')), '') or 'main')
    if c not in COLORS:
        raise ValueError(f"{where}color '{c}' is not one of {', '.join(COLORS)}")
    return c


def parse_outfits(text: str) -> list:
    """The 'outfits' property as (outfit, the outfit it starts as a copy of, or '') pairs."""
    out = []
    for entry in str(text).split(','):
        name, _, like = entry.partition(':')
        if name.strip():
            out.append((name.strip(), like.strip()))
    return out


def format_outfits(pairs: list) -> str:
    return ', '.join(f'{n}:{like}' if like else n for n, like in pairs)


# Two habits of a modeled or imported mesh the intake undoes (2026-12-17, kirtle variants each with one
# habit): vertices split where they coincide (an import's UV seams; a Mirror modifier with merge off),
# which the converter simplified island by island, opening cracks down the seams (the mirror's a tear
# from neck to waist, and no face crossed the midline, so its skirt was not draped); and faces wound
# both ways (normals flipped by hand on part of it), which left a zigzag down the line where the two
# windings met. Neither showed in the QA's areas; both did in a render.
WELD = 1e-4  # meters: vertices closer than this are one (a tenth of a millimeter, far below any edge)


def weld(V: np.ndarray, F: np.ndarray, tol: float = WELD) -> tuple:
    """(V, F, vertices merged): vertices within tol of each other merged into one, faces left with a
    repeated corner dropped, unused vertices removed."""
    keys = [tuple(k) for k in np.floor(V / tol).astype(np.int64)]
    cells = {}
    for i, k in enumerate(keys):
        cells.setdefault(k, []).append(i)
    root = np.arange(len(V))

    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i
    near = [(dx, dy, dz) for dx in (-1, 0, 1) for dy in (-1, 0, 1) for dz in (-1, 0, 1)]
    for i, k in enumerate(keys):
        for d in near:
            for j in cells.get((k[0] + d[0], k[1] + d[1], k[2] + d[2]), ()):
                if j < i and np.sum((V[i] - V[j]) ** 2) < tol * tol:
                    a, b = find(i), find(j)
                    if a != b:
                        root[max(a, b)] = min(a, b)
    rep = np.array([find(i) for i in range(len(V))])
    G = rep[F]
    G = G[(G[:, 0] != G[:, 1]) & (G[:, 1] != G[:, 2]) & (G[:, 2] != G[:, 0])]
    used = np.unique(G)
    remap = np.full(len(V), -1, np.int64)
    remap[used] = np.arange(len(used))
    return V[used], remap[G], int(len(V) - len(np.unique(rep)))


def orient(F: np.ndarray) -> tuple:
    """(F, faces turned): each connected piece's triangles wound one way, the way of its first face (an
    edge shared by two faces runs opposite ways in them); across an edge of three or more faces nothing
    is carried. Which way a piece faces, in or out, is the converter's (garment_convert.face_out)."""
    from collections import deque
    F = F.copy()
    by_edge = {}
    for fi, f in enumerate(F):
        for k in range(3):
            a, b = int(f[k]), int(f[(k + 1) % 3])
            by_edge.setdefault((min(a, b), max(a, b)), []).append(fi)
    seen = np.zeros(len(F), bool)
    turned = 0
    for seed in range(len(F)):
        if seen[seed]:
            continue
        seen[seed] = True
        todo = deque([seed])
        while todo:
            g = todo.popleft()
            for k in range(3):
                a, b = int(F[g, k]), int(F[g, (k + 1) % 3])
                faces = by_edge[(min(a, b), max(a, b))]
                if len(faces) != 2:
                    continue
                h = faces[0] if faces[1] == g else faces[1]
                if seen[h]:
                    continue
                seen[h] = True
                # h runs a -> b too: wound the same way as g only if it runs b -> a
                if any(int(F[h, m]) == a and int(F[h, (m + 1) % 3]) == b for m in range(3)):
                    F[h] = F[h, ::-1]
                    turned += 1
                todo.append(h)
    return F, turned


def garment_files(folder: str = GARMENTS) -> list:
    return sorted(glob.glob(os.path.join(folder, '*.blend')))


def load_garments(folder: str = GARMENTS) -> list:
    """(name, color, layer, points, faces, outfits, file, opts) for each garment in the folder's .blend files,
    points in the kit frame, modifiers and transforms applied, triangulated; opts {'rigid': bool, 'bone':
    the carrying bone a rigid piece names, else None, 'hang': the share of arm weight moved, 0 off}."""
    return [g for path in garment_files(folder) for g in load_file(path)]


def load_file(path: str) -> list:
    """load_garments for one file. What it appends is removed again, so a long-running Blender (live.py's
    watcher) reads the same file anew each time it is saved, under the same names."""
    import bpy
    out = []
    with bpy.data.libraries.load(path, link=False) as (src, dst):
        dst.collections = [c for c in src.collections if c == 'garments']
    try:
        for coll in dst.collections:
            bpy.context.scene.collection.children.link(coll)
            bpy.context.view_layer.update()
            dg = bpy.context.evaluated_depsgraph_get()
            for ob in coll.all_objects:
                if ob.type != 'MESH':
                    continue
                if 'layer' not in ob:
                    raise ValueError(f"{os.path.basename(path)}: garment '{ob.name}' has no 'layer' property")
                rigid = bool(ob.get('rigid', False))
                # cloth is drawn as one sheet (Solidify left off); a rigid piece is kept as modeled
                solid = [] if rigid else [m for m in ob.modifiers if m.type == 'SOLIDIFY' and m.show_viewport]
                for m in solid:
                    m.show_viewport = False
                if solid:
                    print(f'  {ob.name}: Solidify left off (cloth is drawn as one sheet)')
                    bpy.context.view_layer.update()
                    dg = bpy.context.evaluated_depsgraph_get()
                ev = ob.evaluated_get(dg)
                me = ev.to_mesh()
                me.calc_loop_triangles()
                V = np.zeros(len(me.vertices) * 3)
                me.vertices.foreach_get('co', V)
                V = V.reshape(-1, 3)
                M = np.array(ob.matrix_world)
                V = V @ M[:3, :3].T + M[:3, 3]
                F = np.zeros(len(me.loop_triangles) * 3, np.int64)
                me.loop_triangles.foreach_get('vertices', F)
                F = F.reshape(-1, 3)
                ev.to_mesh_clear()
                V, F, merged = weld(V, F)
                F, turned = orient(F)
                if merged or turned:
                    print(f'  {ob.name}: {merged} coincident vertices welded, {turned} faces turned to wind '
                          f'as their neighbors')
                used = np.unique(F)
                remap = np.full(len(V), -1, np.int64)
                remap[used] = np.arange(len(used))
                outfits = [f'{n}:{like}' if like else n for n, like in parse_outfits(ob.get('outfits', ''))]
                opts = {'rigid': rigid, 'bone': str(ob['bone']) if rigid and str(ob.get('bone', '')) else None,
                        'hang': 0.0 if rigid else float(ob.get('hang', 0.0))}
                color = color_of(ob, f"{os.path.basename(path)}: garment '{ob.name}': ")
                out.append((ob.name, color, int(ob['layer']), to_kit(V[used]), remap[F],
                            outfits, os.path.basename(path), opts))
            bpy.context.scene.collection.children.unlink(coll)
    finally:
        for coll in dst.collections:
            if coll is None:
                continue
            for ob in list(coll.all_objects):
                bpy.data.objects.remove(ob)
            bpy.data.collections.remove(coll)
        bpy.data.orphans_purge(do_recursive=True)
    return out


def main(argv):
    if not argv or argv[0] != 'template':
        raise SystemExit('usage: authoring.py -- template [<out .blend>]')
    import export_slice as ex
    from export_slice import cd, outfits, garment_convert, base_mesh
    import authored
    drv = cd.Driver()
    kit = outfits.Kit(drv, garments=False)
    tb = base_mesh.load(drv, kit)
    base = garment_convert.BaseMesh(drv, kit, tb)
    fams = {name: base.family(name) for name in cd.FAMILIES}
    del ex
    make_template(base, fams, authored.garments(base), argv[1] if len(argv) > 1 else TEMPLATE)
    print('template written')


if __name__ == '__main__':
    sys.path.insert(0, HERE)
    main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
