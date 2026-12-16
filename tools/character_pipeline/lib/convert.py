"""The garment converter (offline, once per asset): fit -> push out -> decimate -> bind -> covers.

Everything here runs in the authoring tool, never at rebuild; the result is a bound asset (vertices'
triangle, barycentrics, offset; faces; a driver-triangle cover mask) that every family evaluates.
"""
from __future__ import annotations

import numpy as np

import cd
import geom


def signed_clearance(P, V, F):
    from mathutils.bvhtree import BVHTree
    from mathutils import Vector
    tr = BVHTree.FromPolygons([tuple(v) for v in V], [tuple(f) for f in F])
    cl = np.zeros(len(P)); N = np.zeros_like(P)
    for i, p in enumerate(P):
        loc, nor, idx, d = tr.find_nearest(Vector(p))
        n = np.array(nor)
        cl[i] = d if (np.array(p) - np.array(loc)) @ n >= 0 else -d
        N[i] = n
    return cl, N


def push_out(P, F, Vbody, Fbody, cmin: float, rounds: int = 8, smooth: int = 2):
    """Move vertices closer than cmin out along the body normal; the correction is smoothed over the
    garment so the cloth bends instead of denting. Returns new points and before/after inside shares."""
    L = geom.laplacian(F, len(P), 0.6)
    before, _ = signed_clearance(P, Vbody, Fbody)
    Q = P.copy()
    for _ in range(rounds):
        cl, N = signed_clearance(Q, Vbody, Fbody)
        D = np.where((cl < cmin)[:, None], (cmin - cl)[:, None] * N, 0.0)
        Dm = D
        for _ in range(smooth):
            Dm = L(Dm)
        # keep each pushed vertex's own correction at full strength, let neighbors follow smoothly
        mag = np.linalg.norm(D, axis=1, keepdims=True)
        Q = Q + np.where(mag > 0, D, Dm)
    after, _ = signed_clearance(Q, Vbody, Fbody)
    return Q, float((before < 0).mean() * 100), float((after < 0).mean() * 100)


def push_over(P, F, Vbody, Fbody, cmin: float, rounds: int = 8, reach: float = 0.03, smooth: int = 2):
    """The other half of push_out: a decimated garment's long triangles cut chords through curved skin
    between vertices that all clear it, so skin shows through the middle of the cloth. Each body vertex
    casts a ray inward along its normal; a cloth triangle facing out within `reach` means the vertex sits
    outside the cloth by that distance, and the triangle's corners move out along the body normal by it
    plus cmin, weighted by the hit's barycentrics (the largest push per vertex). A vertex with cloth within
    `reach` outward too sits between layers (an armpit under a sleeve's junction), unseen: pushing for it
    only inflates the cloth (the robe's moved 19-28 cm before this rule). Returns new points and the body
    vertices outside the cloth before and after."""
    from mathutils.bvhtree import BVHTree
    from mathutils import Vector
    Nb = geom.vertex_normals(Vbody, Fbody)
    L = geom.laplacian(F, len(P), 0.6)

    def outside(Q):
        tree = BVHTree.FromPolygons([tuple(v) for v in Q], [tuple(int(i) for i in f) for f in F])
        hits = []
        for i, (v, n) in enumerate(zip(Vbody, Nb)):
            loc, nor, idx, d = tree.ray_cast(Vector(v), Vector(-n), reach)
            if loc is not None and np.dot(np.array(nor), n) > 0 and tree.ray_cast(Vector(v), Vector(n), reach)[0] is None:
                hits.append((i, int(idx), np.array(loc), d))
        return hits

    Q = P.copy()
    before = len(outside(Q))
    for _ in range(rounds):
        hits = outside(Q)
        if not hits:
            break
        D = np.zeros_like(Q)
        for i, fi, loc, d in hits:
            f = F[fi]
            w = cd.barycentric(loc, Q[f[0]], Q[f[1]], Q[f[2]]).clip(0, 1)
            for k in range(3):
                push = Nb[i] * (d + cmin) * min(1.0, 1.5 * w[k] + 0.25)
                if push @ push > D[f[k]] @ D[f[k]]:
                    D[f[k]] = push
        Dm = D
        for _ in range(smooth):
            Dm = L(Dm)
        mag = np.linalg.norm(D, axis=1, keepdims=True)
        Q = Q + np.where(mag > 0, D, Dm)
    return Q, before, len(outside(Q))


def _count(stats, k):
    if stats is not None:
        stats[k] = stats.get(k, 0) + 1


REF_COS = 0.0  # a changed face may turn at most this far (cosine) from the source normals at its corners
# The sag bound's floor on the source's radius of curvature (meters): across a crease (a hem folded back,
# normals turned 90 degrees or more over one short edge) the radius reads as millimeters, which would keep
# every source vertex along it.
SAG_MIN_RADIUS = 0.015
SAG_SMOOTH = 12  # smoothing passes for the curve's normals (geom.proxy_normals)


def decimate_iso(P, F, target: float, max_edge: float, passes: int = 60, stats=None, sag: float = 0.0):
    """Isotropic simplification to a target edge length: collapse edges shorter than `target` to their
    midpoint, in independent batches, unless the collapse would make an edge longer than `max_edge`, fold a
    face (normal turned past ~70 degrees), break the link condition (non-manifold) or move an open edge's
    vertex off it. Unlike collapse decimation to a ratio, no long sliver survives, so cloth cannot cut
    chords through a limb, and the density follows the target rather than the source. Returns (P, F).

    `sag` (meters) bounds how far an edge may cut inside the source's curve: an edge c long across cloth
    curving with radius R sags c^2 / 8R, so where the source curves tightly (a sleeve's end round a wrist)
    no collapse makes an edge longer than sqrt(8 R sag) there, R from the angle between the normals of a
    smoothed copy along each source edge. Without it a tunic's cuff, 28 cm round, was simplified to about
    seven edges up to 6.8 cm long that cut through the forearm, and clearing the skin from them blew the
    cuff out to 13 cm off the forearm's axis (2026-12-16)."""
    import bmesh
    bm = bmesh.new()
    vs = [bm.verts.new(tuple(p)) for p in P]
    for f in F:
        try:
            bm.faces.new([vs[int(i)] for i in f])
        except ValueError:
            pass
    bm.verts.ensure_lookup_table()
    bm.normal_update()
    # each vertex's source normal, carried through merges (the average of the merged vertices): a
    # collapse must keep every face it changes facing the way the source surface faced there, so small
    # turns allowed per pass cannot add up to a face flipped inward
    ref = bm.verts.layers.int.new('ref')
    refn = np.array([v.normal[:] for v in bm.verts])
    for i, v in enumerate(bm.verts):
        v[ref] = i
    # per source vertex, the longest edge its curvature allows (the sag bound), carried through merges as
    # the smaller of the two
    capv = np.full(len(refn), np.inf)
    if sag > 0:
        # the curve of the garment's shape, not of its wrinkles: normals of a smoothed copy
        sn = geom.proxy_normals(np.asarray(P, float), np.asarray(F), passes=SAG_SMOOTH)
        for e in bm.edges:
            a, b = e.verts
            ang = float(np.arccos(np.clip(np.dot(sn[a[ref]], sn[b[ref]]), -1.0, 1.0)))
            if ang > 1e-3:
                c = float(np.sqrt(8.0 * max(e.calc_length() / ang, SAG_MIN_RADIUS) * sag))
                capv[a[ref]] = min(capv[a[ref]], c)
                capv[b[ref]] = min(capv[b[ref]], c)
    for _ in range(passes):
        edges = sorted((e for e in bm.edges if e.calc_length() < target), key=lambda e: e.calc_length())
        used = set()
        batch = []
        for e in edges:
            a, b = e.verts
            if a in used or b in used:
                continue
            ab, bb = a.is_boundary, b.is_boundary
            if ab and bb and not e.is_boundary:
                _count(stats, 'rim bridge')
                continue
            pos = (a.co + b.co) / 2 if ab == bb else (a.co.copy() if ab else b.co.copy())
            na = {x for le in a.link_edges for x in le.verts if x is not a}
            nb = {x for le in b.link_edges for x in le.verts if x is not b}
            if len((na & nb) - {a, b}) > (1 if e.is_boundary else 2):
                _count(stats, 'link')
                continue
            # the cap stops a collapse making an edge longer than both the cap and the longest edge
            # already there (anisotropic source panels start with long edges of their own)
            had = max(le.calc_length() for v in (a, b) for le in v.link_edges)
            lim = min(max_edge, capv[a[ref]], capv[b[ref]])
            if any((x.co - pos).length > max(min(lim, capv[x[ref]]), had) for x in (na | nb) - {a, b}):
                _count(stats, 'max edge')
                continue
            # two sheets (a boot's outer wall and its lining) meet at a rim with opposed source
            # normals: a collapse across them would merge the sheets into one of either facing
            if np.dot(refn[a[ref]], refn[b[ref]]) < REF_COS:
                _count(stats, 'sheets')
                continue
            ok = True
            for v in (a, b):
                for fc in v.link_faces:
                    if a in fc.verts and b in fc.verts:
                        continue
                    co = [pos if x is v else x.co for x in fc.verts]
                    n_new = (co[1] - co[0]).cross(co[2] - co[0])
                    if n_new.length < 1e-12 or n_new.normalized().dot(fc.normal) < 0.35:
                        ok = False
                        break
                if not ok:
                    break
            if not ok:
                _count(stats, 'fold')
                continue
            used |= na | nb | {a, b}
            batch.append((a, b, pos))
        if not batch:
            break
        for a, b, pos in batch:
            m = refn[a[ref]] + refn[b[ref]]
            m = m / (np.linalg.norm(m) + 1e-12)
            refn[a[ref]] = refn[b[ref]] = m
            capv[a[ref]] = capv[b[ref]] = min(capv[a[ref]], capv[b[ref]])
            bmesh.ops.pointmerge(bm, verts=[a, b], merge_co=pos)
        bm.normal_update()
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.verts.index_update()
    Q = np.array([v.co[:] for v in bm.verts])
    T = np.array([[v.index for v in f.verts] for f in bm.faces], np.int64)
    bm.free()
    return Q, T


def decimate(P, F, ratio: float):
    """Blender collapse decimation of a triangle mesh; returns (points, faces)."""
    import bpy
    me = bpy.data.meshes.new('dec')
    me.from_pydata([tuple(v) for v in P], [], [tuple(int(i) for i in f) for f in F])
    ob = bpy.data.objects.new('dec', me)
    bpy.context.scene.collection.objects.link(ob)
    m = ob.modifiers.new('d', 'DECIMATE'); m.ratio = ratio; m.use_collapse_triangulate = True
    dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg).to_mesh()
    V = np.array([v.co[:] for v in ev.vertices])
    ev.calc_loop_triangles()
    T = np.array([t.vertices[:] for t in ev.loop_triangles], np.int64)
    ob.evaluated_get(dg).to_mesh_clear()
    bpy.data.objects.remove(ob); bpy.data.meshes.remove(me)
    return V, T


def cover_mask(drv_V, drv_F, P, F, reach: float = 0.09) -> np.ndarray:
    """A driver triangle is covered when rays along its normal from its centroid and its three
    corner-ward points all hit the garment within `reach`."""
    from mathutils.bvhtree import BVHTree
    from mathutils import Vector
    tr = BVHTree.FromPolygons([tuple(v) for v in P], [tuple(f) for f in F])
    fr = cd.tri_frames(drv_V, drv_F)
    out = np.zeros(len(drv_F), bool)
    for i, f in enumerate(drv_F):
        n = fr[i][:, 2]
        c = drv_V[f].mean(0)
        pts = [c] + [c + 0.7 * (drv_V[k] - c) for k in f]
        ok = True
        for p in pts:
            hit = tr.ray_cast(Vector(p - n * 0.004), Vector(n), reach)
            if hit[0] is None:
                ok = False; break
        out[i] = ok
    return out


class BoundAsset:
    def __init__(self, name, role, P, F, drv: cd.Driver, layer: int = 1, cover_regions=()):
        self.name, self.role, self.F, self.layer = name, role, F, layer
        self.bind = cd.Binding(drv.V, drv.F, P)
        self.auto_cover = cover_mask(drv.V, drv.F, P, F)
        declared = np.array([r in cover_regions for r in drv.tri_region])
        self.cover = self.auto_cover | declared

    def evaluate(self, V):
        return self.bind.evaluate(V)
