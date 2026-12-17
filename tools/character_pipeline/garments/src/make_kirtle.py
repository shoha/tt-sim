"""A stand-in for an artist modeling on the template (authoring.py): a long-sleeved tunic to mid-thigh with a
belt (a kirtle; 'tunic' is the viking's), the test garment for "a clean garment made for the base"
(2026-12-16). Writes ../kirtle.blend.

    blender -b --factory-startup <template .blend> --python make_kirtle.py

Built the way a clean asset is meant to be (docs/systems/characters.md, "A clean test garment"): one
sheet, no thickness, no folds in the shape, a steady gap from the skin, open only at the neck, cuffs and
hem. The top is the base's surface offset out and smoothed, cut on smooth planes (a scoop neck, cuffs a
little above the wrist, the hip joints), so its edges are clean lines; the skirt is hung from there to
mid-thigh (authored.skirt: rings round both legs, an A-line). The belt is a separate garment over it
(layer 4), so the tunic converts with or without it.

The planes are found on the template's own example habit (its neck and wrist openings), so the script
follows the template's base rather than numbers of its own. Both garments are in the outfit 'kirtle',
worn alone: bare legs under the hem, the harder case for the skin hiding.
"""
import os
import sys

import bpy
import numpy as np
from mathutils.bvhtree import BVHTree

HERE = os.path.dirname(os.path.abspath(__file__))
PIPE = os.path.normpath(os.path.join(HERE, '..', '..'))
sys.path[:0] = [PIPE, os.path.join(PIPE, 'lib')]
import authored  # noqa: E402
import authoring  # noqa: E402
import geom  # noqa: E402

GAP = 0.012  # the top's offset from the skin, and the least it keeps after smoothing
SMOOTH = 12  # passes of smoothing over the top: it bridges the grooves (spine, sternum) as cloth would
NECK_DROP = 0.3  # the neckline falls this much per meter toward the front (a scoop)
CUFF_UP = 0.025  # the cuffs this far up the arm from the habit's (which end at the wrist)
CUFF_GAP = 0.015  # a cuff's opening this far clear of the arm
CUFF_BLEND = 6  # passes of smoothing the sleeve into its cuff
WAIST = 0.535  # the top ends at this fraction of the height (the hip joints), the skirt starts
HEM = 0.40  # the skirt ends at this fraction of the height (mid-thigh)
BELT_AT = 0.57  # the belt's middle, fraction of the height: all of it above the skirt's top (WAIST)
BELT_SLICE = 0.012  # the tunic's points within this of a belt ring's height are what it fits round
BELT_HALF = 0.025  # the belt's half height
BELT_GAP = 0.006  # the belt's clearance over the tunic
BELT_SEGMENTS = 64


def mesh_of(ob):
    me = ob.data
    me.calc_loop_triangles()
    V = np.array([v.co[:] for v in me.vertices])
    F = np.array([t.vertices[:] for t in me.loop_triangles], np.int64)
    return authoring.to_kit(V), F


def loops(P, F):
    return [P[lp] for lp in authored.boundary_loops(F)]


def top(V, F, habit_V, habit_F):
    """The tunic's top on the base (V, F): points and faces."""
    height = float(np.ptp(V[:, 1]))
    rings = loops(habit_V, habit_F)
    neck = max(rings, key=lambda r: r[:, 1].mean())
    wrists = sorted(rings, key=lambda r: abs(r[:, 0].mean()))[-2:]
    nc = neck.mean(0)
    fields = [(neck[:, 1].mean() - 0.005 - NECK_DROP * (V[:, 2] - nc[2])) - V[:, 1],
              V[:, 1] - WAIST * height]
    cuffs = []
    for w in wrists:
        # the plane square to the forearm (the habit's sleeve near the wrist, along its length), not the
        # habit's opening, which slants into the hand
        c = w.mean(0)
        arm = habit_V[np.linalg.norm(habit_V - c, axis=1) < 0.15]
        n = np.linalg.svd(arm - arm.mean(0))[2][0]
        if n[0] * c[0] < 0:  # toward the hand
            n = -n
        fields.append(-((V - c) @ n) - CUFF_UP)
        cuffs.append((c - n * CUFF_UP, n))
    s = np.minimum.reduce(fields)
    N = geom.vertex_normals(V, F)
    P, Q, T = authored.clip(V, N, F, s)
    Q /= np.linalg.norm(Q, axis=1, keepdims=True)
    P = P + Q * GAP
    # smoothed inside, the open edges along themselves, then held GAP clear of the skin
    bvh = BVHTree.FromPolygons([tuple(v) for v in V], [tuple(int(i) for i in f) for f in F])
    E = np.concatenate([T[:, [0, 1]], T[:, [1, 2]], T[:, [2, 0]]])
    edge = set()
    for lp in authored.boundary_loops(T):
        edge |= set(lp.tolist())
    nb = [set() for _ in range(len(P))]
    for a, b in E:  # an edge vertex is smoothed only along the edge
        if a not in edge or b in edge:
            nb[a].add(b)
        if b not in edge or a in edge:
            nb[b].add(a)
    nb = [list(x) for x in nb]
    P = smooth(P, nb, SMOOTH, bvh)
    # each cuff a round opening in its plane: its edge flattened onto the plane and set round the arm's
    # slice there (as the skirt's rings round the legs), then the sleeve smoothed into it
    fixed = set()
    for lp in authored.boundary_loops(T):
        for c, n in cuffs:
            if np.linalg.norm(P[lp].mean(0) - c) < 0.06:
                P[lp] = cuff_ring(P[lp], c, n, V)
                fixed |= set(lp.tolist())
    nb = [[] if i in fixed else x for i, x in enumerate(nb)]
    return smooth(P, nb, CUFF_BLEND, bvh), T


def smooth(P, nb, passes, bvh):
    """Passes of smoothing (a point with no neighbors stays), each followed by holding GAP clear of the
    skin."""
    for _ in range(passes):
        avg = np.array([P[n].mean(0) if n else P[i] for i, n in enumerate(nb)])
        P = P + 0.5 * (avg - P)
        for i, p in enumerate(P):
            loc, nrm, _, d = bvh.find_nearest(p)
            out = np.array(p) - np.array(loc)
            if d < GAP or np.dot(out, nrm) < 0:
                P[i] = np.array(loc) + np.array(nrm) * GAP
    return P


def cuff_ring(R, c, n, V):
    """The cuff's edge points R put on the plane (c, n), each at its angle round the arm, at the arm's
    slice there plus CUFF_GAP, smoothed round the ring."""
    a = np.cross(n, [0.0, 1.0, 0.0])
    a /= np.linalg.norm(a)
    b = np.cross(n, a)
    R = R - np.outer((R - c) @ n, n)
    o = np.column_stack([(R - c) @ a, (R - c) @ b])
    th = np.arctan2(o[:, 1], o[:, 0])
    u = np.stack([np.cos(th), np.sin(th)], 1)
    near = V[(np.abs((V - c) @ n) < 0.015) & (np.linalg.norm(V - c, axis=1) < 0.12)]
    sl = np.column_stack([(near - c) @ a, (near - c) @ b])
    need = (sl @ u.T).max(0) + CUFF_GAP
    r = np.maximum(np.hypot(o[:, 0], o[:, 1]), need)
    for _ in range(6):
        r = np.maximum((np.roll(r, 1) + 2 * r + np.roll(r, -1)) / 4, need)
    return c + np.outer(r * u[:, 0], a) + np.outer(r * u[:, 1], b)


def belt(P, F):
    """A band round the tunic at BELT_AT of the height, each of its rings BELT_GAP over the tunic's slice
    at the ring's own height (fitted to the widest tunic within 4.5 cm, it stood several centimeters off
    the waist above the skirt's flare, a hoop on Hulking): points and quad faces."""
    height_y = BELT_AT * HEIGHT
    torso = P[np.abs(P[:, 0]) < 0.25]  # not the sleeves
    c = torso[np.abs(torso[:, 1] - height_y) < BELT_HALF][:, [0, 2]].mean(0)
    th = np.linspace(0, 2 * np.pi, BELT_SEGMENTS, endpoint=False)
    u = np.stack([np.cos(th), np.sin(th)], 1)
    pts = []
    for y in (height_y - BELT_HALF, height_y, height_y + BELT_HALF):
        sl = torso[np.abs(torso[:, 1] - y) < BELT_SLICE][:, [0, 2]] - c
        need = (sl @ u.T).max(0) + BELT_GAP
        for _ in range(4):
            need = np.maximum((np.roll(need, 1) + 2 * need + np.roll(need, -1)) / 4, need)
        pts.append(np.column_stack([c[0] + u[:, 0] * need, np.full(BELT_SEGMENTS, y), c[1] + u[:, 1] * need]))
    Q = np.concatenate(pts)
    m = BELT_SEGMENTS
    faces = []
    for k in range(2):
        for j in range(m):
            j1 = (j + 1) % m
            faces.append([k * m + j, k * m + j1, (k + 1) * m + j1, (k + 1) * m + j])
    faces = np.array(faces, np.int64)
    f = faces[0]
    nrm = np.cross(Q[f[1]] - Q[f[0]], Q[f[3]] - Q[f[0]])
    if np.dot(nrm[[0, 2]], Q[f[0]][[0, 2]] - c) < 0:
        faces = faces[:, ::-1]
    return Q, faces


def add(name, P, F, layer, color):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in authoring.to_blender(P)], [], [tuple(int(i) for i in f) for f in F])
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.data.collections['garments'].objects.link(ob)
    ob['layer'] = layer
    ob['color'] = color
    ob['outfits'] = 'kirtle'
    return ob


V, F = mesh_of(bpy.data.objects['base'])
HEIGHT = float(np.ptp(V[:, 1]))
hV, hF = mesh_of(bpy.data.objects['habit'])
P, T = top(V, F, hV, hF)
body = V[np.abs(V[:, 0]) < 0.23]  # the legs and hips, not the hands hanging beside them
P, T = authored.skirt(P, T, body, HEM * HEIGHT)
kirtle = add('kirtle', P, T, 3, 'main')
bP, bF = belt(P, T)
add('belt', bP, bF, 4, 'leather')
# quads where two triangles make a good one (the look of a modeled mesh; the converter triangulates)
for ob in (kirtle,):
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    bpy.ops.object.mode_set(mode='EDIT')
    bpy.ops.mesh.select_all(action='SELECT')
    bpy.ops.mesh.tris_convert_to_quads()
    bpy.ops.object.mode_set(mode='OBJECT')
print('kirtle', len(kirtle.data.vertices), 'verts', len(kirtle.data.polygons), 'faces')
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, '..', 'kirtle.blend'))
print('kirtle written')
