"""Registration of a garment source body onto the base (once per source body and base, cached).

A carried garment is moved by the deformation that takes its source body onto the base, so it grows or
shrinks with the body under it (a boot made for a smaller foot grows to the base's foot). The deformation
is a non-rigid fit of the source body's surface onto the base, two-way:

- forward: each source vertex moves toward its closest point on the base;
- backward: each base vertex pulls the closest point of the source surface toward it, spread over that
  triangle's corners by its barycentrics. Without it, base surface no source vertex happens to be closest to
  (the toe tip, the rim of the sole) is never reached: the one-way fit left the base foot a median 1.8 cm
  and up to 7 cm from the registered MakeHuman body, and the boot carried through it covered 118 of 260
  foot vertices.

Each step's displacements are Laplacian-smoothed over the source body, stiff first and loosening (SCHEDULE).
The source's separate toes slide together onto a toeless foot instead of collapsing, because the smoothing
keeps neighbours moving together.
"""
from __future__ import annotations

import hashlib
import os

import numpy as np

import cd
import geom

ITERATIONS = 64
SCHEDULE = (30, 12, 6, 3, 1)  # smoothing passes per step, by fifths of the run
CACHE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '.cache')  # gitignored


def two_way(X: np.ndarray, Fs: np.ndarray, Vt: np.ndarray, Ft: np.ndarray, iterations: int = ITERATIONS,
            schedule=SCHEDULE) -> np.ndarray:
    """Source vertices X (faces Fs) fitted onto the target surface (Vt, Ft); returns the fitted vertices."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    tgt = BVHTree.FromPolygons([tuple(v) for v in Vt], [tuple(f) for f in Ft])
    L = geom.laplacian(Fs, len(X), 0.8)
    X = X.copy()
    for it in range(iterations):
        Df = np.array([np.array(tgt.find_nearest(Vector(p))[0]) for p in X]) - X
        acc = np.zeros_like(X)
        ws = np.zeros(len(X))
        src = BVHTree.FromPolygons([tuple(v) for v in X], [tuple(f) for f in Fs])
        for v in Vt:
            loc, _, fi, _ = src.find_nearest(Vector(v))
            loc = np.array(loc)
            tri = Fs[fi]
            w = np.clip(cd.barycentric(loc, X[tri[0]], X[tri[1]], X[tri[2]]), 0, 1)
            w = w / (w.sum() + 1e-12)
            for k in range(3):
                acc[tri[k]] += w[k] * (v - loc)
                ws[tri[k]] += w[k]
        D = (Df + acc) / (1.0 + ws)[:, None]
        for _ in range(schedule[min(it * len(schedule) // iterations, len(schedule) - 1)]):
            D = L(D)
        X = X + D
    return X


def gaps(X: np.ndarray, Fs: np.ndarray, Vt: np.ndarray) -> np.ndarray:
    """Per target vertex, its distance to the fitted source surface."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    t = BVHTree.FromPolygons([tuple(v) for v in X], [tuple(f) for f in Fs])
    return np.array([t.find_nearest(Vector(v))[3] for v in Vt])


def cached(name: str, X0: np.ndarray, Fs: np.ndarray, Vt: np.ndarray, Ft: np.ndarray, log=print) -> np.ndarray:
    """two_way, kept on disk under the hash of its inputs (a changed base or source is fitted again)."""
    h = hashlib.sha1()
    for a in (X0, Fs, Vt, Ft, np.array([ITERATIONS, *SCHEDULE])):
        h.update(np.ascontiguousarray(a).tobytes())
    path = os.path.join(CACHE, f'registered_{name}_{h.hexdigest()[:12]}.npz')
    if os.path.exists(path):
        return np.load(path)['X']
    X = two_way(X0, Fs, Vt, Ft)
    g = gaps(X, Fs, Vt)
    log(f'  registered {name} onto the base: base vertices farther than 1 cm {int((g > 0.01).sum())} of {len(Vt)}, '
        f'p95 {np.percentile(g, 95):.3f} m')
    os.makedirs(CACHE, exist_ok=True)
    np.savez_compressed(path, X=X)
    return X
