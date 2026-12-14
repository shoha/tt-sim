"""Garments authored on the test base itself (offline, in Blender's Python): the path a custom base mesh
takes, where every garment is modelled on the base rather than carried from another body.

A scripted stand-in for an artist: each garment is a region of the neutral base's surface, offset out
along its normals and clipped on a smooth field (the region's bone weights at one half, height planes)
so its edges are clean lines rather than the base's face boundaries. The result is handed to
garment_convert.convert_garment exactly as a modelled garment would be: rest points and faces on the
neutral base, a role and a layer, nothing else.
"""
from __future__ import annotations

import numpy as np

import geom


def clip(V: np.ndarray, N: np.ndarray, F: np.ndarray, s: np.ndarray):
    """The part of the surface where the field s > 0, triangles cut along s = 0 (marching triangles,
    crossing points shared per edge). Returns points, their normals and faces, unused points dropped."""
    P, Q, out = list(V), list(N), []
    cut = {}

    def cross(a, b):
        key = (min(a, b), max(a, b))
        if key not in cut:
            t = s[a] / (s[a] - s[b])
            P.append(V[a] + t * (V[b] - V[a]))
            Q.append(N[a] + t * (N[b] - N[a]))
            cut[key] = len(P) - 1
        return cut[key]

    for f in F:
        pos = s[f] > 0
        k = int(pos.sum())
        if k == 3:
            out.append(list(f))
        elif k == 0:
            continue
        else:
            # rotate so the odd one out is first, keeping the winding
            r = int(np.where(pos != (k == 2))[0][0])
            a, b, c = f[r], f[(r + 1) % 3], f[(r + 2) % 3]
            ab, ac = cross(a, b), cross(a, c)
            if k == 1:
                out.append([a, ab, ac])
            else:
                out.append([ab, b, c])
                out.append([ab, c, ac])
    P, Q, T = np.array(P), np.array(Q), np.array(out, np.int64)
    used = np.unique(T)
    remap = np.full(len(P), -1, np.int64)
    remap[used] = np.arange(len(used))
    return P[used], Q[used], remap[T]


# Passes of Laplacian smoothing over the base for a region's weight field before it is clipped at one half:
# skin weights are noisy where two bones meet (the groin), and their raw half-isoline zigzags.
FIELD_SMOOTH = 20


def _weight(base, bones, names, L=None) -> np.ndarray:
    W = np.zeros((len(base.V), len(bones)))
    np.put_along_axis(W, base.wi, base.ww, 1)
    w = W[:, [bones.index(n) for n in names if n in bones]].sum(1)
    if L is not None:
        for _ in range(FIELD_SMOOTH):
            w = L(w[:, None])[:, 0]
    return w


def _shell(base, s: np.ndarray, offset: float):
    V, F = base.V, base.F
    N = geom.vertex_normals(V, F)
    P, Q, T = clip(V, N, F, s)
    Q = Q / np.linalg.norm(Q, axis=1, keepdims=True)
    return P + Q * offset, T


def boundary_loops(F: np.ndarray) -> list:
    """Each open boundary of a surface as an ordered loop of point indices (the faces' winding)."""
    E = np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]]).tolist()
    both = set(map(tuple, E))
    nxt = {a: b for a, b in E if (b, a) not in both}
    loops, seen = [], set()
    for a in nxt:
        if a in seen:
            continue
        loop, b = [a], nxt[a]
        seen.add(a)
        while b != a and b not in seen:
            loop.append(b)
            seen.add(b)
            b = nxt[b]
        loops.append(np.array(loop))
    return loops


# A long skirt (the habit's): a loft of rings from the top's lowest boundary down to the hem, each ring
# around the body's slice at its height (the support of the slice's points in each ring direction, so both
# legs and the gap between them), SKIRT_GAP clear of it, never narrower than the ring above, and widening
# by SKIRT_FLARE in all from waist to hem (an A-line). Rings about SKIRT_STEP apart.
SKIRT_GAP = 0.025
SKIRT_FLARE = 0.05
SKIRT_STEP = 0.03
SKIRT_BAND = 0.04  # the slice: base points within this of a ring's height
SKIRT_SMOOTH = 4  # passes around each ring


def skirt(P: np.ndarray, T: np.ndarray, body: np.ndarray, hem: float):
    """Points and faces of a skirt hung from the lowest boundary loop of (P, T) down to height hem, around
    the body points given, sharing the loop's points (indices into P; new points numbered after P)."""
    waist = min(boundary_loops(T), key=lambda lp: P[lp, 1].mean())
    W = P[waist]
    c = W[:, [0, 2]].mean(0)
    d = W[:, [0, 2]] - c
    th = np.arctan2(d[:, 1], d[:, 0])
    u = np.stack([np.cos(th), np.sin(th)], 1)
    r = np.hypot(d[:, 0], d[:, 1])
    top = float(W[:, 1].mean())
    k = max(int(np.ceil((top - hem) / SKIRT_STEP)), 2)
    rings, idx = [], [waist]
    n = len(P)
    for i in range(1, k + 1):
        t = i / k
        y = top + (hem - top) * t
        band = body[np.abs(body[:, 1] - y) < SKIRT_BAND][:, [0, 2]] - c
        need = (band @ u.T).max(0) + SKIRT_GAP if len(band) else r
        r = np.maximum(r, need)
        for _ in range(SKIRT_SMOOTH):
            r = np.maximum((np.roll(r, 1) + 2 * r + np.roll(r, -1)) / 4, need)
        ring = np.column_stack([c[0] + u[:, 0] * (r + SKIRT_FLARE * t), np.full(len(r), y),
                                c[1] + u[:, 1] * (r + SKIRT_FLARE * t)])
        rings.append(ring)
        idx.append(np.arange(n, n + len(ring)))
        n += len(ring)
    m = len(waist)
    out = []
    for a, b in zip(idx[:-1], idx[1:]):
        for j in range(m):
            j1 = (j + 1) % m
            out.append([a[j], b[j], b[j1]])
            out.append([a[j], b[j1], a[j1]])
    F = np.array(out, np.int64)
    Q = np.concatenate([P] + rings)
    # wound outward (the normal along the ring's radius), as the top's faces are
    f = F[len(F) // 2]
    nrm = np.cross(Q[f[1]] - Q[f[0]], Q[f[2]] - Q[f[0]])
    mid = Q[f].mean(0)
    if np.dot(nrm[[0, 2]], mid[[0, 2]] - c) < 0:
        F = F[:, ::-1]
    return Q, np.concatenate([T, F])


def garments(base) -> list:
    """(name, role, layer, points, faces) for each authored garment, on the neutral base."""
    bones = list(base.drv.bones)
    y = base.V[:, 1]
    height = float(np.ptp(base.drv.V[:, 1]))
    sides = ('_l', '_r')

    L = geom.laplacian(base.F, len(base.V), 0.6)

    def w(*names):
        return _weight(base, bones, [n + sd for n in names for sd in sides] + list(names), L)

    torso = w('spine_01', 'spine_02', 'spine_03', 'clavicle', 'upperarm', 'pelvis')
    legs = w('pelvis', 'thigh', 'calf')
    feet = w('foot', 'ball', 'calf')
    neck = w('neck_01', 'head')
    hip = 0.47 * height
    out = []
    # A smock: chest, back and upper arms (to the elbow, where the upper arm's weight falls to one half),
    # down to the hip; not the neck. Over the trews at the waist.
    s = np.minimum.reduce([torso - 0.5, y - hip, 0.35 - neck])
    out.append(('smock', 'top', 3) + _shell(base, s, 0.014))
    # Trews: pelvis and legs, the waist a plane below the ribs, to just above the ankle.
    s = np.minimum.reduce([legs - 0.5, 0.58 * height - y, y - 0.07 * height])
    out.append(('trews', 'bottom', 1) + _shell(base, s, 0.008))
    # Wraps: feet and lower calves, over the trews' cuffs.
    s = np.minimum(feet - 0.5, 0.2 * height - y)
    out.append(('wraps', 'boot', 2) + _shell(base, s, 0.012))
    # A habit: a long robe over the trews and wraps. Its top covers the body above the hip joints and the
    # arms to the wrist (where the hand's weight falls to one half), not the neck; its skirt (skirt()) hangs
    # from there to just above the ankle, over both legs.
    hand = _weight(base, bones, [n + sd for n in HAND_BONES for sd in sides], L)
    s = np.minimum.reduce([y - HABIT_WAIST * height, 0.35 - neck, 0.5 - hand])
    P, T = _shell(base, s, 0.016)
    arms = _weight(base, bones, [n + sd for n in ('upperarm', 'lowerarm') + HAND_BONES for sd in sides])
    P, T = skirt(P, T, base.V[arms < 0.1], HABIT_HEM * height)
    out.append(('habit', 'robe', 3, P, T))
    return out


HAND_BONES = ('hand', 'thumb_01', 'thumb_02', 'thumb_03', 'index_01', 'index_02', 'index_03', 'middle_01',
              'middle_02', 'middle_03', 'ring_01', 'ring_02', 'ring_03', 'pinky_01', 'pinky_02', 'pinky_03')
HABIT_WAIST = 0.535  # the habit's top ends at this fraction of the height (the hip joints), its skirt starts
HABIT_HEM = 0.065  # and the skirt ends here (just above the ankle)
# The authored outfits: the first with a short smock, the second with the habit.
OUTFITS = {'authored': ['smock', 'trews', 'wraps'], 'habit': ['trews', 'wraps', 'habit']}
