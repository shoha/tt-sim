"""A stand-in for an artist modeling on the template (authoring.py): a long cape over the kirtle, the second
clean test garment (2026-12-16). It tests what the kirtle does not: cloth open at the front and down both
sides, its inside in view past the shoulders and the legs, and a long hang behind the legs that does not
wrap them. Writes ../cloak.blend.

    blender -b --factory-startup <template .blend> --python make_cloak.py

One sheet, built in rows from the neck down: each row a curve round the body at its height, clear of the
body and of the kirtle and belt by GAP (their slice's outline there, as authored.skirt rings the legs),
never narrower than the row above, so the cloth follows the shoulders and then hangs straight from the
shoulder blades. A row spans an angle round the back: wide at the neck (a collar clasped at the throat),
narrowing over the shoulders to a span behind the arms, which hang outside it. Worn in the outfit 'cloak',
the kirtle's garments and this.

    blender -b --factory-startup <template .blend> --python make_cloak.py -- widecape

makes VARIANTS['widecape'] instead (../widecape.blend, outfit 'widecape'): the same cape behind the arms,
widening again below the hands to 120 degrees either side of the back at the hem. Another variant name
makes that variant. 'overarms' (not shipped) is a cape over the arms, hung from the shoulders and pushed
off the limbs: docs/systems/characters.md, "A cape over the arms".
"""
import os
import sys

import bpy
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
PIPE = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path[:0] = [PIPE, os.path.join(PIPE, 'lib')]
import authoring  # noqa: E402

TOP = 0.835  # the collar's top edge, fraction of the height (the base of the neck)
SHOULDER = 0.78  # the span has narrowed to its lower width here (below the shoulders' tops)
HEM = 0.22  # the hem, fraction of the height (mid-calf)
SPAN_TOP = 150.0  # degrees either side of center back at the collar: a gap of 60 at the throat
SPAN = 60.0  # degrees either side of center back from SHOULDER down: inside the arms' swing
ARM_X = 0.2  # body and kirtle points farther out than this (the arms, the sleeves) do not shape the cape
# above SHOULDER, points out to this do: the shoulder caps. Without them the kirtle's shoulders rose
# through the collar at rest and more with a raised arm (QA cross summed 186 cm2 a cape, 61 with them)
CAP_X = 0.28
COLUMNS = 48
STEP_TOP = 0.01  # row spacing over the shoulders, where the cloth is near level
STEP = 0.03  # row spacing below
GAP = 0.015  # clearance over the body, kirtle and belt
FLARE = 0.06  # the hem this much wider than the hang, growing from SHOULDER down
SMOOTH = 4  # passes round each row
HANG = 0.0  # the garment's 'hang' (authoring.py): 0, the cape behind the arms is weighted as modeled
LOW_TOP = 0.42  # below this height (under the hands' reach) the span may widen again
LOW_SPAN = 0.0  # degrees either side of center back at the hem, if wider than SPAN (0: no widening)
FLARE_MORE = 0.0  # added to FLARE at the hem, growing as the square of the way down

# Each variant: its name (object, file, outfit) and the settings above it changes.
VARIANTS = {
    'cloak': {},
    # behind the arms over the chest, wide below the hands (owner, garments board cape1217e: "good",
    # "ship behind-and-wide"; QA as clean as the cloak)
    'widecape': {'LOW_SPAN': 120.0, 'FLARE_MORE': 0.06},
    # over the arms, hung from the shoulders with 35% of their swing kept: QA within budget, but the arms
    # went straight through its front and the cloth tore round the hands (cape1217d, "no better")
    'overarms': {'SPAN': 115.0, 'ARM_X': 1.0, 'HANG': 0.65},
}
NAME = sys.argv[sys.argv.index('--') + 1] if '--' in sys.argv else 'cloak'
globals().update(VARIANTS[NAME])


def mesh_of(ob):
    me = ob.data
    me.calc_loop_triangles()
    V = np.array([v.co[:] for v in me.vertices])
    F = np.array([t.vertices[:] for t in me.loop_triangles], np.int64)
    return authoring.to_kit(V), F


def kirtle_points():
    """The kirtle's and belt's points, appended from the drop folder's kirtle.blend and removed again."""
    path = os.path.join(HERE, '..', 'kirtle.blend')
    with bpy.data.libraries.load(path) as (src, dst):
        dst.objects = [n for n in src.objects if n in ('kirtle', 'belt')]
    pts = []
    for ob in dst.objects:
        pts.append(authoring.to_kit(np.array([v.co[:] for v in ob.data.vertices])))  # no modifiers
        bpy.data.objects.remove(ob)
    return np.concatenate(pts)


def rows(height):
    ys = [TOP * height]
    while ys[-1] > HEM * height + 1e-6:
        step = STEP_TOP if ys[-1] > SHOULDER * height else STEP
        ys.append(max(ys[-1] - step, HEM * height))
    return np.array(ys)


def span(y, height):
    t = np.clip((TOP * height - y) / ((TOP - SHOULDER) * height), 0.0, 1.0)
    t = t * t * (3 - 2 * t)
    s = SPAN_TOP + (SPAN - SPAN_TOP) * t
    if LOW_SPAN > SPAN:  # widening again below LOW_TOP, where the hands do not reach
        u = np.clip((LOW_TOP * height - y) / ((LOW_TOP - HEM) * height), 0.0, 1.0)
        s = s + (LOW_SPAN - SPAN) * (u * u * (3 - 2 * u))
    return np.radians(s)


def cape(V, K):
    """Points and quad faces of the cape round the base points V and kirtle points K."""
    height = float(np.ptp(V[:, 1]))
    # not the arms, even where they join the shoulders: draped over the top of an arm, the cape's edge
    # crossed it in a flap and the arm swinging back in the walk cut through the cape's side
    # (Hulking walking, 100 cm2 of pokes at the upper arm, 2026-12-16)
    body = np.concatenate([V[np.abs(V[:, 0]) < ARM_X], K[np.abs(K[:, 0]) < ARM_X]])
    caps = np.concatenate([V[np.abs(V[:, 0]) < CAP_X], K[np.abs(K[:, 0]) < CAP_X]])
    chest = V[(np.abs(V[:, 1] - 0.72 * height) < 0.02) & (np.abs(V[:, 0]) < 0.2)]
    c = np.array([0.0, float(chest[:, 2].mean())])
    ys = rows(height)
    pts = []
    prev = None
    for y in ys:
        a = span(y, height) * np.linspace(-1.0, 1.0, COLUMNS)
        u = np.stack([np.sin(a), -np.cos(a)], 1)  # angle 0 is center back (-z), positive toward +x
        band = max(STEP_TOP, 0.6 * (STEP if y < SHOULDER * height else STEP_TOP))
        src = caps if y >= SHOULDER * height else body
        sl = src[np.abs(src[:, 1] - y) < band][:, [0, 2]] - c
        need = (sl @ u.T).max(0) + GAP
        r = need if prev is None else np.maximum(need, np.interp(a, prev[0], prev[1]))
        for _ in range(SMOOTH):
            sm = r.copy()
            sm[1:-1] = (r[:-2] + 2 * r[1:-1] + r[2:]) / 4
            r = np.maximum(sm, need)
        prev = (a, r)
        t = np.clip((SHOULDER * height - y) / ((SHOULDER - HEM) * height), 0.0, 1.0)
        rr = r + (FLARE + FLARE_MORE * t) * t
        pts.append(np.column_stack([c[0] + u[:, 0] * rr, np.full(COLUMNS, y), c[1] + u[:, 1] * rr]))
    P = np.concatenate(pts)
    faces = []
    for i in range(len(ys) - 1):
        for j in range(COLUMNS - 1):
            a0, a1 = i * COLUMNS + j, i * COLUMNS + j + 1
            faces.append([a0, a1, a1 + COLUMNS, a0 + COLUMNS])
    F = np.array(faces, np.int64)
    # wound outward: a face's normal points away from the axis
    f = F[len(F) // 2]
    nrm = np.cross(P[f[1]] - P[f[0]], P[f[3]] - P[f[0]])
    mid = P[f].mean(0)
    if np.dot(nrm[[0, 2]], mid[[0, 2]] - c) < 0:
        F = F[:, ::-1]
    return P, F


V, _ = mesh_of(bpy.data.objects['base'])
P, F = cape(V, kirtle_points())
me = bpy.data.meshes.new(NAME)
me.from_pydata([tuple(v) for v in authoring.to_blender(P)], [], [tuple(int(i) for i in f) for f in F])
me.update()
ob = bpy.data.objects.new(NAME, me)
bpy.data.collections['garments'].objects.link(ob)
ob['layer'] = 5
ob['color'] = 'second'
ob['outfits'] = f'{NAME}:kirtle'  # a new outfit: the kirtle's garments and this
if HANG:
    ob['hang'] = HANG
print(NAME, len(me.vertices), 'verts', len(me.polygons), 'faces')
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, '..', f'{NAME}.blend'))
print(NAME, 'written')
