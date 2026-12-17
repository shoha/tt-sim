"""Garments converted onto the test base, with no per-asset tuning (offline, in Blender's Python).

A garment arrives as rest points and faces on the neutral test base (authored on it, or carried onto it
from another body). The converter:
1. clears it at rest both ways (convert.push_out, convert.push_over, alternated);
2. binds every vertex to the base's triangles (barycentrics, offset in the triangle's frame) with weights
   blended from the base's corners;
3. clears it on every family (the family envelope): each family's base surface is rebuilt, the garment is
   evaluated on it, and a vertex inside the skin, or the corners of a cloth triangle a skin vertex sits
   outside of, get their normal offset raised by the deficit. Offsets are shared by every family, so the
   result clears all of them at once (at the cost of a little extra ease on the slimmer ones);
4. records which views out of each base face the garment blocks (visibility masks): the runtime hides a
   body face when the outfit's garments together block every view out of it, so covers need no
   declaration and the faces seen through an opening stay drawn.
Clearance comes from the layer (2 mm per layer, Herosmith's rule), so a garment's only inputs are its mesh,
its role and its layer.
"""
from __future__ import annotations

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'lib'))
import numpy as np  # noqa: E402
import cd  # noqa: E402
import convert  # noqa: E402
import geom  # noqa: E402

LAYER_CLEARANCE = 0.002  # meters per layer number (Herosmith: max(o.z, 0.002 * layer))
FAMILY_ROUNDS = 10
BUMP_RINGS = 6  # how far a correction spreads over the garment (rings of its vertices)
SMOOTH_PASSES = 8  # the runtime's smooth_passes
# The edge fit's hold on the blended shape (cd.fit_edges; exported as fit_mu, the runtime's): small, so the
# edges' own maps decide the shape where the blend folds it (2026-12-13: 0.003 unfolds every family; 0.01
# left Toy 16 faces turned past 60 degrees, a hold only off single-bone skin left it 21 flipped).
FIT_MU = 0.003
# Visibility: VIEW_DIRS directions over a cone of VIEW_CONE degrees about each face's normal; a direction
# is blocked when it meets the garment within VIEW_REACH.
VIEW_DIRS = 16
VIEW_CONE = 75.0
VIEW_REACH = 0.6
# Tried 2026-12-13: views lower than the cameras take (up part under -0.2, the QA tool's HOLE_LOWEST)
# counted as blocked. Boots enclosed by the robe 148 -> 174 of 965 faces, the robe's crossings unchanged (they
# are its hem ring meeting the boot cuffs), and QA holes rose (authored punch 14 -> 36, robe 97 -> 119): the
# QA's views between the converter's find the larger hidden areas. Dropped.


def clearance(layer: int) -> float:
    return LAYER_CLEARANCE * max(layer, 1) + 0.002


class BaseMesh:
    """The base's surface (round head) in the runtime's vertex and face order, on any family: the base
    dict of base_mesh.load (the scripted test base, or an author's base file)."""

    def __init__(self, drv: cd.Driver, kit, tb: dict, style: str = 'round'):
        self.drv, self.kit, self.tb = drv, kit, tb
        st = tb['styles'][style]
        self.tri, self.bary, self.off = st['tri'], st['bary'], st['off']
        self.F = np.concatenate([kit.F1[tb['body_keep']], tb['F_extra']])
        self.n_body_faces = int(tb['body_keep'].sum())
        # the visible body's vertices drawn as they are (all of them for the scripted base, none for a
        # base file); the rest are bound, to the driver ('host' driver) or to the visible body ('visible')
        self.n_vis = int(tb['n_vis'])
        self.host = tb.get('host', 'driver')
        bi = np.argsort(-kit.W1, 1)[:self.n_vis, :4]
        bw = np.take_along_axis(kit.W1[:self.n_vis], bi, 1)
        self.wi = np.concatenate([bi, st['bi']])
        self.ww = np.concatenate([bw / bw.sum(1, keepdims=True), st['bw']])
        self.V = self.on(drv.V)

    def on(self, drv_V: np.ndarray) -> np.ndarray:
        """The base's vertices on a deformed driver: the visible body's by its operator, the others by their
        binding to the driver or to the visible body."""
        vis = self.kit.OP(drv_V)
        host_V, host_F = (vis, self.kit.F1) if self.host == 'visible' else (drv_V, self.drv.F)
        fr = cd.tri_frames(host_V, host_F)[self.tri]
        tv = host_V[host_F[self.tri]]
        extra = np.einsum('nk,nka->na', self.bary, tv) + np.einsum('nab,nb->na', fr, self.off)
        return np.concatenate([vis[:self.n_vis], extra])

    def shape(self, name: str) -> 'cd.Shape':
        """The driver deformed into family `name` (its bones' maps carry rigid pieces: RigidPiece)."""
        return cd.Shape(self.drv, cd.mix_params({name: 1.0}), smooth=SMOOTH_PASSES, fit=FIT_MU)

    def family(self, name: str) -> np.ndarray:
        return self.on(self.shape(name).V)


def _bvh(V, F):
    from mathutils.bvhtree import BVHTree
    return BVHTree.FromPolygons([tuple(v) for v in V], [tuple(int(i) for i in f) for f in F])


def _evaluate(V, F, tri, bary, off):
    fr = cd.tri_frames(V, F)[tri]
    return np.einsum('nk,nka->na', bary, V[F[tri]]) + np.einsum('nab,nb->na', fr, off)


def _deficits(P, Fg, Vb, Fb, cmin, reach=0.03, why=None, hidden_face=None, hidden_vert=None, closed=True,
              faces=None):
    """Per garment vertex, the move (world, on this body) that clears it: out of the skin along the skin's
    smooth normal at the closest point for a vertex inside it, and out along a skin vertex's normal for the
    corners of a cloth triangle that vertex sits outside of (not between two layers: push_over's sandwich
    rule). The largest move per vertex wins. Skin this garment hides on its own (hidden_face, hidden_vert:
    every view out of it blocked) is skipped: it is never drawn with this garment on, and the gaps between
    legs and under arms, where cloth cannot clear both sides, are such skin. `closed` False: the obstacle
    is an open sheet (an inner garment), its side told by its faces' winding rather than a ray test."""
    from mathutils import Vector
    need = np.zeros((len(P), 3))

    def want(i, v, tag=''):
        if v @ v > need[i] @ need[i]:
            need[i] = v
            if why is not None:
                why[i] = tag
    Nb = geom.vertex_normals(Vb, Fb)
    body = _bvh(Vb, Fb)
    for i, p in enumerate(P):
        loc, nor, fi, d = body.find_nearest(Vector(p), 0.05)
        if loc is None:
            continue
        if hidden_face is not None and hidden_face[fi]:
            continue
        loc = np.array(loc)
        if not closed:
            # signed distance along the sheet's own normal at the closest point
            side = float(np.dot(p - loc, np.array(nor)))
            if side < cmin:
                want(i, np.array(nor) * (cmin - side), 'inside' if side < 0 else 'near')
            continue
        inside = _inside(body, p, np.array(nor))
        if inside:
            # out through the closest point, then cmin beyond it along that face's normal
            want(i, (loc - p) + np.array(nor) * cmin, 'inside')
        elif d < cmin * 0.5:
            u = (p - loc) / (d + 1e-12)
            want(i, u * (cmin - d), 'near')
        if faces is not None and (inside or d < cmin * 0.5):
            faces[i] = int(fi)
    for vi, fi, loc, d in convert.chord_hits(P, Fg, Vb, Fb, reach, Nb=Nb, skip=hidden_vert, closed=closed):
        f = Fg[fi]
        w = cd.barycentric(loc, P[f[0]], P[f[1]], P[f[2]]).clip(0, 1)
        for k in range(3):
            want(f[k], Nb[vi] * (d + cmin) * min(1.0, 1.5 * w[k] + 0.25), 'chord')
    return need


PROBE_DIRS = np.array([[0.31, 0.90, 0.31], [-0.6, -0.2, 0.77], [0.7, -0.5, -0.5]])
PROBE_DIRS /= np.linalg.norm(PROBE_DIRS, axis=1, keepdims=True)


def _inside(body, p, nor) -> bool:
    """Whether p is inside the closed skin: the first skin hit along a ray from inside is a back face.
    Three rays (the closest face's normal and two fixed directions), majority vote, against grazing hits."""
    from mathutils import Vector
    votes = 0
    for d in (nor, *PROBE_DIRS):
        hit = body.ray_cast(Vector(p), Vector(d), 2.0)
        if hit[0] is not None and np.dot(np.array(hit[1]), d) > 0:
            votes += 1
    return votes >= 3


def view_dirs(n: int = VIEW_DIRS, cone: float = VIEW_CONE) -> np.ndarray:
    """n unit directions spread over a cone about +z (Fibonacci spiral)."""
    k = np.arange(n) + 0.5
    cz = 1.0 - (1.0 - np.cos(np.radians(cone))) * k / n
    phi = k * np.pi * (3.0 - np.sqrt(5.0))
    r = np.sqrt(1.0 - cz * cz)
    return np.stack([r * np.cos(phi), r * np.sin(phi), cz], 1)


def visibility_mask(P, Fg, Vb, Fb) -> np.ndarray:
    """Per face of the surface (Vb, Fb), a VIEW_DIRS-bit mask of the views out of it (P, Fg) blocks: the
    skin under a garment, or an inner garment under outer garments and the body."""
    from mathutils import Vector
    cloth = _bvh(P, Fg)
    D = view_dirs()
    a, b, c = Vb[Fb[:, 0]], Vb[Fb[:, 1]], Vb[Fb[:, 2]]
    N = np.cross(b - a, c - a)
    N /= np.linalg.norm(N, axis=1, keepdims=True) + 1e-12
    C = (a + b + c) / 3
    # every face's frame and view directions at once (a per-face loop of small numpy calls took 70 of the
    # capelet's 80 s of conversion; the ray casts themselves 2.5 s)
    ref = np.where((np.abs(N[:, 1]) < 0.9)[:, None], [0.0, 1.0, 0.0], [1.0, 0.0, 0.0])
    E1 = np.cross(N, ref)
    E1 /= np.linalg.norm(E1, axis=1, keepdims=True)
    E2 = np.cross(N, E1)
    Wd = (D[None, :, 0, None] * E1[:, None] + D[None, :, 1, None] * E2[:, None]
          + D[None, :, 2, None] * N[:, None]).tolist()
    O = (C + N * 0.002).tolist()
    cast = cloth.ray_cast
    out = np.zeros(len(Fb), np.uint32)
    for t in range(len(Fb)):
        o = Vector(O[t])
        m = 0
        for k, w in enumerate(Wd[t]):
            if cast(o, Vector(w), VIEW_REACH)[0] is not None:
                m |= 1 << k
        out[t] = m
    return out


class Converted:
    def __init__(self, F, tri, bary, off, bi, bw, vis, report, corr=None):
        self.F, self.tri, self.bary, self.off, self.bi, self.bw, self.vis = F, tri, bary, off, bi, bw, vis
        self.report = report
        self.corr = corr or {}  # family name -> per-vertex offset corrective (the binding's frame)
        self.hang = False  # hung from the shoulders: the runtime pushes it off the limbs
        self.push = np.zeros(0, np.int64)  # vertices the runtime pushes off the limbs (a skirt's drape)

    def rest(self, base) -> np.ndarray:
        """The garment's points on the neutral base."""
        return _evaluate(base.V, base.F, self.tri, self.bary, self.off)

    def on_off(self, family: str) -> np.ndarray:
        """The offsets on a family, its corrective applied."""
        return self.off + self.corr[family] if family in self.corr else self.off

    def on(self, Vf: np.ndarray, Fb: np.ndarray, family: str) -> np.ndarray:
        """The garment's points on a family's base, that family's corrective applied (as the runtime does)."""
        off = self.off + self.corr[family] if family in self.corr else self.off
        return _evaluate(Vf, Fb, self.tri, self.bary, off)


def outer_of(g: 'Converted', h: 'Converted', Fb: np.ndarray) -> bool | None:
    """Is garment h worn over garment g, from their bindings alone? For two garments of the same declared
    layer (a long robe and boots: 2026-12-12, the boots came through the robe's skirt behind the calves, as
    neither was told it was inside the other). Over the skin both cover (base vertices at the corners of
    triangles both bind to), the one standing farther off the skin (mean normal offset there) is outer;
    None when they cover no skin in common. A side-of-surface vote was tried first and chose the boots
    over the robe (hems near the ankle sit on either side), leaving 4.7 cm lifts and 180 conflicts."""
    vg = np.zeros(Fb.max() + 1)
    ng = np.zeros(Fb.max() + 1)
    vh = np.zeros(Fb.max() + 1)
    nh = np.zeros(Fb.max() + 1)
    for cv, v, n in ((g, vg, ng), (h, vh, nh)):
        for k in range(3):
            np.add.at(v, Fb[cv.tri, k], cv.off[:, 2])
            np.add.at(n, Fb[cv.tri, k], 1)
    both = (ng > 0) & (nh > 0)
    if not both.any():
        return None
    return float((vh[both] / nh[both]).mean()) > float((vg[both] / ng[both]).mean())


def dense(bi: np.ndarray, bw: np.ndarray, nb: int) -> np.ndarray:
    W = np.zeros((len(bi), nb))
    np.put_along_axis(W, bi, bw, 1)
    return W


# The pose bank: frames of the slice's clips on the families furthest apart, where enclosure is measured
# too (a raised arm opens a sleeve over skin the rest pose encloses: the QA tool's holes in poses).
POSE_FAMILIES = ('Toy', 'Hulking', 'Willow')
POSE_SAMPLES = 2


class PoseBank:
    """Frames of `clips` (source clip names) retargeted onto POSE_FAMILIES, POSE_SAMPLES evenly spaced per
    clip; items are (family, label, shape, world rotations, pelvis translation)."""

    def __init__(self, base: BaseMesh, src, clips):
        import retarget as rt
        self.base = base
        self.nb = len(base.drv.bones)
        self.Wb = dense(base.wi, base.ww, self.nb)
        self.items = []
        self._rest, self._body = {}, {}
        for name in POSE_FAMILIES:
            sh = cd.Shape(base.drv, cd.mix_params({name: 1.0}), smooth=SMOOTH_PASSES, fit=FIT_MU)
            ret = rt.Retarget(src, sh)
            for clip in clips:
                n = ret.frames(clip)
                for t in sorted({min(n - 1, n * (k + 1) // (POSE_SAMPLES + 1)) for k in range(POSE_SAMPLES)}):
                    Rw, tr = ret.frame(clip, t)
                    self.items.append((name, f'{name} {clip}@{t}', sh, Rw, tr))

    def rest(self, item) -> np.ndarray:
        """The base at rest on the item's family."""
        name, _, sh = item[:3]
        if name not in self._rest:
            self._rest[name] = self.base.on(sh.V)
        return self._rest[name]

    def body(self, item) -> np.ndarray:
        if item[1] not in self._body:
            _, _, sh, Rw, tr = item
            self._body[item[1]] = cd.pose_points(sh, Rw, tr, self.rest(item), self.Wb)[0]
        return self._body[item[1]]

    def bound(self, item, tri, bary, off, W) -> np.ndarray:
        """Points bound to the base (tri, bary, off), posed with weights W."""
        _, _, sh, Rw, tr = item
        return cd.pose_points(sh, Rw, tr, _evaluate(self.rest(item), self.base.F, tri, bary, off), W)[0]

    def garment(self, item, cv: 'Converted') -> np.ndarray:
        off = cv.off + cv.corr[item[0]] if item[0] in cv.corr else cv.off
        return self.bound(item, cv.tri, cv.bary, off, dense(cv.bi, cv.bw, self.nb))


BAKE_TOLERANCE = 0.002  # meters: a baked rest skeleton or base further than this from ours is stale


def skin(P, W, R, Hp, H) -> np.ndarray:
    """Points P (rest) skinned with dense weights W: the sum over bones b of W_b (Hp_b + R_b (P - H_b)),
    as the runtime's skeleton does (DriverSliceFigure.bone_pose)."""
    out = np.zeros_like(P)
    nz = W > 1e-6
    for b in range(W.shape[1]):
        m = nz[:, b]
        if m.any():
            out[m] += W[m, b:b + 1] * (Hp[b] + (P[m] - H[b]) @ R[b].T)
    return out


class BakedPoses:
    """The runtime's own poses (tools/pose_bake.gd: every family's skeleton in every clip, the
    correction layer included), with PoseBank's interface. Items are (family, label, R, Hp): world
    rotations (nb, 3, 3) and joint heads (nb, 3). Raises ValueError when the bake's rest skeleton or
    base surface is not this base's (a bake from another base, or an older export)."""

    def __init__(self, base: BaseMesh, families: dict, path: str):
        import json
        with open(path) as f:
            rec = json.load(f)
        if rec['bones'] != list(base.drv.bones):
            raise ValueError(f'pose bake {path}: bones differ from the driver\'s')
        self.base = base
        self.nb = len(base.drv.bones)
        self.Wb = dense(base.wi, base.ww, self.nb)
        self._rest, self._H, self._body = {}, {}, {}
        for fam, r in rec['families'].items():
            if fam not in families:
                continue
            H = np.array(r['heads']).reshape(-1, 3)
            # the neutral base is the driver's own skeleton (no family shape)
            Hs = base.drv.H if fam == 'Neutral' else cd.Shape(
                base.drv, cd.mix_params({fam: 1.0}), smooth=SMOOTH_PASSES, fit=FIT_MU).H
            Vb = np.array(r['base']).reshape(-1, 3)
            dh = float(np.abs(H - Hs).max())
            dv = float(np.abs(Vb - families[fam]).max()) if Vb.shape == families[fam].shape else np.inf
            if dh > BAKE_TOLERANCE or dv > BAKE_TOLERANCE:
                raise ValueError(f'pose bake {path} is stale for {fam}: rest heads off by {dh * 100:.2f} cm, '
                                 f'base by {dv * 100:.2f} cm; bake again from this base\'s export')
            self._rest[fam], self._H[fam] = families[fam], Hs
        self.items = [(it['family'], f"{it['family']} {it['clip']}@{it['time']:.2f}",
                       np.array(it['rot']).reshape(-1, 3, 3), np.array(it['head']).reshape(-1, 3))
                      for it in rec['items'] if it['family'] in self._rest]

    def rest(self, item) -> np.ndarray:
        return self._rest[item[0]]

    def body(self, item) -> np.ndarray:
        if item[1] not in self._body:
            self._body[item[1]] = skin(self.rest(item), self.Wb, item[2], item[3], self._H[item[0]])
        return self._body[item[1]]

    def bound(self, item, tri, bary, off, W) -> np.ndarray:
        return skin(_evaluate(self.rest(item), self.base.F, tri, bary, off), W, item[2], item[3], self._H[item[0]])

    def garment(self, item, cv: 'Converted') -> np.ndarray:
        off = cv.off + cv.corr[item[0]] if item[0] in cv.corr else cv.off
        return self.bound(item, cv.tri, cv.bary, off, dense(cv.bi, cv.bw, self.nb))


# A pose envelope was tried (2026-12-12): after the rest envelope, the normal offsets rose further wherever a
# pose of the bank still left a deficit (the posed move of a rise is exact: skinning a bound point is linear
# in its offset). Rises reached 3-5 cm and the QA tool's counts went both ways (authored punch show-through
# 149 -> 76, robe at rest 389 -> 480, pokes up in most rows): the Python bank's frames are not the runtime's
# corrected clips, and cloth fitted to them puffs out. Dropped; enclosure keeps the bank (PoseBank).
# Tried again 2026-12-16 on the runtime's own poses (BakedPoses, all seven families x 7 clips x 2 samples;
# the posed deficit mapped back through the skinning exactly, (M fr)^-1 d): the bank was not the whole cause.
# QA summed over the four test bases, against the bake used for enclosure alone: pokes 1383 -> 11499 and
# show-through 10766 -> 27861; a conflict-aware form (rest counted as a pose, a vertex asked to move both
# ways left alone, a step sinking the cloth at rest not taken) 5383 and 16065, figure poses over budget
# 5 -> 21. Hulking's robe sleeves did improve (through 201 -> 150 casting). Most new pokes sit on the upper
# arms, at rest too: one offset per vertex cannot clear a raised arm without the sleeve's inner side sinking
# into the torso when it hangs. Pose-dependent clearance needs a pose-dependent shape (a corrective blended
# by joint angle at runtime, pose space deformation), not a static rise. Commit 00093bd3 has the pass.


def visibility_all(surfaces, Fb, blockers) -> np.ndarray:
    """visibility_mask on every family (and every pose of the bank, when given), AND-ed: a view counts as
    blocked only where it is blocked on every body, so a face is hidden only where it is enclosed whatever
    the body (2026-12-12: masks from the neutral base alone left Hulking and Stout skin hidden that showed
    past hems and collars, the QA tool's holes). surfaces: key -> the surface's vertices there; blockers:
    key -> (points, faces)."""
    out = None
    for fam, Vs in surfaces.items():
        m = visibility_mask(*blockers[fam], Vs, Fb)
        out = m if out is None else out & m
    return out


def edge_lengths(P, F):
    E = np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]])
    return np.linalg.norm(P[E[:, 0]] - P[E[:, 1]], axis=1)


# The garment's density: its target edge, and no new edge past the longest. Cloth resolves the skin it
# follows (BASE_TARGET and BASE_MAX times the base's median edge), and never coarser than TARGET_EDGE and
# MAX_EDGE (meters: those multiples of the scripted base's median edge, 0.0223 m, written out so its
# garments come out as before). Until 2026-12-15 only the base-relative ones applied, so a coarse base got
# coarse cloth: on a 2007-vertex base (median edge 0.032 m) the viking pants kept 197 vertices (411 on the
# scripted base), and the skin showed through their chords on the heavier families even at rest (Hulking
# 179 cm2, QA budget 170; 18 figure poses over outside the robe, none now). The absolute ones alone made a
# 9168-vertex base's cloth coarser than its skin (pokes to 125 cm2 where the base-relative ones leave none).
BASE_TARGET = 2.0
BASE_MAX = 3.5
TARGET_EDGE = 0.044628829749157564
MAX_EDGE = 0.07810045206102574


def garment_edges(Vb: np.ndarray, Fb: np.ndarray) -> tuple:
    """(target edge, longest edge) in meters for garments on base (Vb, Fb)."""
    med = float(np.median(edge_lengths(Vb, Fb)))
    return min(TARGET_EDGE, BASE_TARGET * med), min(MAX_EDGE, BASE_MAX * med)


def _envelope(tri, bary, off, Fb, families, L, deficits, neutral=None, corr=None):
    """The family envelope: raise each vertex's normal offset (its binding's off z) until no family's
    deficits(points, family base vertices, faces) ask for more, each family's points carrying its
    corrective in `corr` (family name -> offsets) when it has one. With `neutral` (the neutral base's
    vertices), a vertex whose move the rise cannot make is rebound once to the skin face it sinks into on
    that family (deficits fill `faces`): a collar bound to a shoulder triangle then follows a neck that
    grows sideways into it. Rebinding projects the vertex's neutral position onto the new triangle, so the
    neutral rest shape does not change. Returns (tri, bary, off, report)."""
    off, tri, bary = off.copy(), tri.copy(), bary.copy()
    rebound = np.zeros(len(off), bool)
    report = {}
    conflicts = 0
    risen = np.zeros(len(off))
    cap = np.zeros(len(off))
    for r in range(FAMILY_ROUNDS):
        # Per vertex the largest rise of its normal offset any family asks for. Only the normal offset
        # rises, never falls: that moves the vertex out from its own triangle on every family, so a fix
        # for one family cannot push it into another's skin (a move in the frame's other directions did:
        # Toy's head pushed collars into Neutral's neck). A move the normal cannot make (it points
        # across the triangle) is a conflict between families, counted and left.
        need = np.zeros(len(off))
        worst = {}
        conflicts = 0
        rebind = {}
        for name, Vf in families.items():
            Pf = _evaluate(Vf, Fb, tri, bary, off + corr[name] if corr and name in corr else off)
            faces = {}
            d = deficits(Pf, Vf, faces)
            size = np.linalg.norm(d, axis=1)
            hit = size > 0
            worst[name] = int(hit.sum())
            n = cd.tri_frames(Vf, Fb)[tri][:, :, 2]
            cos = np.einsum('na,na->n', n, d) / (size + 1e-12)
            ok = hit & (cos > 0.2)
            conflicts += int((hit & ~ok).sum())
            for i in np.where(hit & ~ok & ~rebound)[0]:
                if int(i) in faces:
                    rebind.setdefault(int(i), faces[int(i)])
            # the projection of the move on the normal, never more than the move itself, so a vertex
            # cannot overshoot; its total rise is capped by the largest move it was ever asked for, so a
            # deficit the rise does not cure stops growing instead of tearing the cloth off the body
            cap = np.maximum(cap, np.where(ok, size, 0.0))
            need = np.maximum(need, np.where(ok, size * cos, 0.0))
        if r == 0:
            report['before'] = worst
        report['after'] = worst
        if neutral is not None and rebind:
            idx = np.array(sorted(rebind))
            q = _evaluate(neutral, Fb, tri[idx], bary[idx], off[idx])
            t = np.array([rebind[i] for i in idx])
            fr = cd.tri_frames(neutral, Fb)[t]
            for j, (i, ti) in enumerate(zip(idx, t)):
                a, b, c = neutral[Fb[ti]]
                w = cd.barycentric(q[j], a, b, c)
                tri[i], bary[i] = ti, w
                off[i] = fr[j].T @ (q[j] - w @ np.array([a, b, c]))
            rebound[idx] = True
            report['rebound'] = int(rebound.sum())
            need[idx] = 0.0  # moved to a new triangle: judged afresh next round
        need = np.minimum(need, cap - risen)
        if not (need > 1e-5).any():
            break
        # the vertices that need it rise by their own deficit and the rest follow as a smooth bump (held
        # at those vertices while the field relaxes over BUMP_RINGS rings): raising them alone, or with
        # two smoothing passes on a coarse garment, left spikes at a collar or a cuff
        held = need > 0
        sm = need
        for _ in range(BUMP_RINGS):
            sm = np.where(held, need, L(sm[:, None])[:, 0])
        off[:, 2] += sm
        risen += sm
    report['conflicts'] = conflicts
    return tri, bary, off, report


# The garment edge fit (2026-12-13): cd.fit_edges one level up. A garment vertex follows its own base
# triangle's frame, so where neighbors bind to triangles the family moves differently (a long skirt between
# Toy's short legs, bound to either calf by turns) the cloth folds, and the farther it hangs off the skin the
# more. Each garment edge's target is the mean of its two ends' triangle maps (neutral base -> family base,
# the triangle's edges and unit normal) applied to the neutral edge; the positions best matching the targets
# are held to the bound ones by FIT_HOLD near the skin (offset FIT_NEAR or less, where the fit to the body is
# right) falling geometrically to FIT_MU on loose cloth (FIT_FAR or more). The move becomes the family's
# corrective, which the skin clearance then starts from. Toy robe faces turned over at rest 121 -> 19,
# Stout 46 -> 13 (prototype).
FIT_HOLD = 100.0
FIT_NEAR = 0.015
FIT_FAR = 0.05
FIT_TOL = 1e-14
FIT_ITERATIONS = 2000


def _tri_maps(V0, V1, Fb, tri) -> np.ndarray:
    """Per bound vertex, its base triangle's linear map from base V0 to base V1 (edges and unit normal)."""
    def frame(V):
        a, b, c = V[Fb[tri, 0]], V[Fb[tri, 1]], V[Fb[tri, 2]]
        e1, e2 = b - a, c - a
        n = np.cross(e1, e2)
        n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-12
        return np.stack([e1, e2, n], axis=2)  # columns
    return frame(V1) @ np.linalg.inv(frame(V0))


def garment_fit(P, Pn, Fg, J, mus) -> np.ndarray:
    """Positions whose edges best match J's mean on each edge applied to the neutral edges (Pn), held to P
    by mus per vertex: ((deg_i + mu_i) x_i - sum_j x_j) = mu_i P_i - sum_j (J_i + J_j) / 2 (Pn_j - Pn_i), by
    conjugate gradient from P (the three coordinates apart)."""
    E = np.concatenate([Fg[:, [0, 1]], Fg[:, [1, 2]], Fg[:, [2, 0]]])
    E = np.unique(np.sort(E, axis=1), axis=0)
    i, j = E[:, 0], E[:, 1]
    e = 0.5 * np.einsum('nab,nb->na', J[i] + J[j], Pn[j] - Pn[i])
    n = len(P)
    deg = np.bincount(i, minlength=n) + np.bincount(j, minlength=n)
    b = mus[:, None] * P
    np.add.at(b, i, -e)
    np.add.at(b, j, e)

    def mat(z):
        o = (deg + mus)[:, None] * z
        np.add.at(o, i, -z[j])
        np.add.at(o, j, -z[i])
        return o
    x = P.copy()
    r = b - mat(x)
    p = r.copy()
    rr = (r * r).sum(0)
    for _ in range(FIT_ITERATIONS):
        if rr.sum() < FIT_TOL:
            break
        ap = mat(p)
        alpha = rr / np.maximum((p * ap).sum(0), 1e-30)
        x += alpha * p
        r -= alpha * ap
        rr2 = (r * r).sum(0)
        p = r + (rr2 / np.maximum(rr, 1e-30)) * p
        rr = rr2
    return x


def fit_corrective(tri, bary, off, Fg, Fb, V0, Vf) -> np.ndarray:
    """The edge fit's move on family base Vf (V0 the neutral base), in each vertex's binding frame there."""
    P = _evaluate(Vf, Fb, tri, bary, off)
    Pn = _evaluate(V0, Fb, tri, bary, off)
    t = np.clip((off[:, 2] - FIT_NEAR) / (FIT_FAR - FIT_NEAR), 0.0, 1.0)
    mus = np.exp((1 - t) * np.log(FIT_HOLD) + t * np.log(FIT_MU))
    X = garment_fit(P, Pn, Fg, _tri_maps(V0, Vf, Fb, tri), mus)
    return np.einsum('nba,nb->na', cd.tri_frames(Vf, Fb)[tri], X - P)


# A garment's own sheets (2026-12-13). Store garments are often authored with layers of one mesh passing
# through each other (the monk robe: 2909 crossing face pairs of 19820 as authored, at its hood, belt, cuffs
# and front overlap), which flat shading draws as jagged edges. The converter does not repair this: the
# exporter reports each garment's crossing pairs (index self_crossings) for its author to fix at the source.
# Four repairs were tried and dropped: moving both sheets of each crossing pair by which stood farther off
# the skin diverged (robe 1697 -> 4395 pairs, 29 cm moves); sinking only the sheets a neighborhood vote
# called inner was stable but left as many (1697 -> 1813: half the pairs cross steeply, a third face opposite
# ways); making each connected piece a garment of its own (the robe's body, hood, sleeves, belt, cord, knot)
# drew the hood as a hood but no cleaner, and set woven boot straps poking through each other with no order
# between them; hiding the faces a garment's own cloth and the body enclose (as skin hides) took a face from
# most pairs (robe 1508 of 1697) but changed nothing seen, those faces being unseen already, and QA counted
# 2x the robe's holes. What shows is a visible sheet's edge cutting into another (the hood's hem in the back).


def self_crossings(P, F) -> list:
    """Face pairs of one mesh that intersect and share no vertex."""
    t = _bvh(P, F)
    out = []
    for a, b in t.overlap(t):
        if a < b and not (set(F[a].tolist()) & set(F[b].tolist())):
            out.append((a, b))
    return out


def _corrective(tri, bary, off, Fb, Vf, L, deficits, init=None):
    """One family's corrective: offsets added to the shared ones (in the binding's frame, so they move
    with the pose) that clear what the shared envelope leaves on this family. Each family is solved on its
    own, so the moves need not agree between families (the shared envelope's conflicts: a collar bound to
    a shoulder triangle as a neck grows sideways into it). The runtime blends them by the recipe's family
    weights. `init`: a corrective to start from (the edge fit's, fit_corrective). Returns (corrective,
    vertices still needing a push)."""
    corr = np.zeros_like(off) if init is None else init.copy()
    left = 0
    for _ in range(FAMILY_ROUNDS):
        Pf = _evaluate(Vf, Fb, tri, bary, off + corr)
        d = deficits(Pf, Vf, None)
        mag = np.linalg.norm(d, axis=1)
        left = int((mag > 0).sum())
        if not left:
            break
        local = np.einsum('nba,nb->na', cd.tri_frames(Vf, Fb)[tri], d)
        held = (mag > 0)[:, None]
        sm = local
        for _ in range(BUMP_RINGS):
            sm = np.where(held, local, L(sm))
        corr += sm
    return corr, left


# Loose cloth (no declared kind): a vertex LOOSE_NEAR or less from the skin at rest keeps the skin's weights,
# one LOOSE_FAR or more takes the average weights of the skin around it (every skin vertex within its own
# distance plus LOOSE_REACH), and between the two it blends. A skirt between the legs then follows both
# thighs and the pelvis rather than splitting with the leg it is nearest; a wide sleeve's skin around it is
# one arm at that level, so it keeps following the arm. (Herosmith's loose rule averages anchor bindings
# around the vertex. Smoothing weights along the garment instead made sleeves lag a bending elbow: viking
# show-through in poses 4-17 -> 34-46.)
LOOSE_NEAR = 0.015
LOOSE_FAR = 0.05
LOOSE_REACH = 0.02
# (Restricting the average to skin within 60 degrees of the vertex's inward normal was tried: show-through
# 357 -> 362 over robe and viking in five poses, no gain, dropped.)


def _loosened(W, Pn, Fg, Vb, Fb, report, wi, ww) -> np.ndarray:
    from mathutils import Vector
    from mathutils.kdtree import KDTree
    body = _bvh(Vb, Fb)
    d = np.array([body.find_nearest(Vector(p), 1.0)[3] for p in Pn])
    t = np.clip((d - LOOSE_NEAR) / (LOOSE_FAR - LOOSE_NEAR), 0.0, 1.0)
    report['loose'] = int((t > 0).sum())
    if not t.any():
        return cd.top4(W)
    kd = KDTree(len(Vb))
    for i, v in enumerate(Vb):
        kd.insert(Vector(v), i)
    kd.balance()
    Wb = np.zeros((len(Vb), W.shape[1]))
    np.put_along_axis(Wb, wi, ww, 1)
    out = W.copy()
    for i in np.where(t > 0)[0]:
        near = [idx for _, idx, _ in kd.find_range(Vector(Pn[i]), d[i] + LOOSE_REACH)]
        if near:
            out[i] = (1 - t[i]) * W[i] + t[i] * Wb[near].mean(0)
    return cd.top4(out)


# Skirts (2026-12-13): a garment whose cloth crosses the body's midline below the crotch in front and behind
# hangs around both legs. Loose weights (_loosened) follow whichever leg is nearest, so a long skirt split
# into two trouser legs in a stride, a crease from behind where its two halves met (the habit on Toy,
# punching). A skirt's cloth below the crotch instead follows both legs at its own height, in the share its
# angle around the body gives: half each at the front and back center, all of one leg at its side, so the
# share changes smoothly around the hem and the cloth between the legs spans them as one sheet. Each leg's
# weights at a height are its skin's there (a band DRAPE_BAND each way), so the hem follows the shins and the
# sides the knees. Above the crotch the drape fades into the loose weights by the hip joints. Cloth an arm
# carries (sleeves hanging by the hips) keeps its own.
#
# The share changes across a strip at the front and back center: |sin(angle)| under DRAPE_WIDTH (0.6, about
# 37 degrees each side). Measured 2026-12-13 (QA, 7 families x 5 poses, viking + robe + habit; renders of the
# walk from behind): the loose weights' step from one leg to the other within 15 degrees drew the crease and
# the habit's hem tore into flaps; width 1.0 (the share changing all the way round) left the robe's cloth
# behind a striding thigh (walk pokes 79 -> 204, show-through 44 -> 179); 0.15 kept a softer crease and the
# flaps; 0.3 and 0.6 counted as the loose weights do or better (over budget 49 -> 43 places, all robe), and
# 0.6 renders the habit and robe as one skirt. A skirt is cloth crossing the midline at least DRAPE_DEPTH of
# the way from the crotch to the knee, so a trouser's crotch seam hanging a few centimeters low is not one
# (the viking pants were, at 3 cm: walk show-through 2 -> 141).
DRAPE_BAND = 0.03
DRAPE_DEPTH = 0.25
DRAPE_WIDTH = 0.6
LEG_GROUPS = ('thigh', 'calf', 'foot')
ARM_GROUPS = ('upperarm', 'lowerarm', 'hand')


def crotch_height(Vb: np.ndarray) -> float:
    """The lowest point of the skin on the body's midline."""
    return float(Vb[np.abs(Vb[:, 0]) < 0.005, 1].min())


def bridges_legs(P: np.ndarray, Fg: np.ndarray, y_below: float) -> bool:
    """Whether the garment's faces cross the midline (x = 0) below y_below, in front, behind or both. Both
    was the rule until a cape (2026-12-16): hung behind the legs alone, its hem took each calf's weights by
    its half and split at the middle in the walk, the half behind the stride's back leg wrapping the calf."""
    x = P[Fg, 0]
    c = P[Fg].mean(1)
    return bool(((x.min(1) < 0) & (x.max(1) > 0) & (c[:, 1] < y_below)).any())


def _leg_table(Vb, Wb, side, ys):
    """Per height in ys, the mean weights of one leg's skin (side: its vertices) within DRAPE_BAND."""
    yv = Vb[side, 1]
    Ws = Wb[side]
    out = np.zeros((len(ys), Wb.shape[1]))
    for k, y in enumerate(ys):
        near = np.abs(yv - y) < DRAPE_BAND
        if not near.any():
            near = np.abs(yv - y) <= np.abs(yv - y).min() + 1e-9
        out[k] = Ws[near].mean(0)
    return out


def _draped(W: np.ndarray, Pn: np.ndarray, Fg: np.ndarray, base: BaseMesh, report: dict) -> np.ndarray:
    """W with a skirt's cloth below the crotch weighted to both legs by its angle around the body."""
    drv = base.drv
    grp = np.array([cd.group_of(b) for b in drv.bones])
    legs, arms = np.isin(grp, LEG_GROUPS), np.isin(grp, ARM_GROUPS)
    Vb = base.V
    hips = drv.H[[drv.index['thigh_l'], drv.index['thigh_r']]]
    y_c, y_hip, z_mid = crotch_height(Vb), float(hips[:, 1].mean()), float(hips[:, 2].mean())
    y_knee = float(drv.H[drv.index['calf_l'], 1])
    report['drape'] = 0
    if not bridges_legs(Pn, Fg, y_c - DRAPE_DEPTH * (y_c - y_knee)):
        return W
    m = np.clip((y_hip - Pn[:, 1]) / (y_hip - y_c), 0.0, 1.0)
    m = m * m * (3 - 2 * m)
    m[W[:, arms].sum(1) >= 0.5] = 0.0
    sel = m > 0
    report['drape'] = int(sel.sum())
    report['drape_verts'] = np.nonzero(sel)[0]
    if not sel.any():
        return W
    Wb = dense(base.wi, base.ww, len(drv.bones))
    on_leg = Wb[:, legs].sum(1) > 0.5
    ys = np.arange(0.0, y_hip + 0.01, 0.01)
    left = _leg_table(Vb, Wb, on_leg & (Vb[:, 0] > 0), ys)
    right = _leg_table(Vb, Wb, on_leg & (Vb[:, 0] < 0), ys)
    p = Pn[sel]
    u = np.clip(0.5 + 0.5 * p[:, 0] / (np.hypot(p[:, 0], p[:, 2] - z_mid) + 1e-9) / DRAPE_WIDTH, 0, 1)
    f = u * u * (3 - 2 * u)
    k = np.clip(p[:, 1] / 0.01, 0, len(ys) - 1.001)
    k0 = k.astype(int)
    t = (k - k0)[:, None]

    def at(tab):
        return (1 - t) * tab[k0] + t * tab[k0 + 1]

    D = f[:, None] * at(left) + (1 - f[:, None]) * at(right)
    out = W.copy()
    out[sel] = (1 - m[sel, None]) * W[sel] + m[sel, None] * D
    return cd.top4(out)


def face_out(P: np.ndarray, Fg: np.ndarray, Vb: np.ndarray, Fb: np.ndarray) -> tuple:
    """Fg wound to face away from the skin: the garment's faces' normals, area weighted, against the normal
    of the skin nearest each; if they face it the whole garment is turned. A sheet modeled facing the body
    (an artist's flipped normals: 2026-12-13, a draped capelet 95% inward) is drawn culled and read by
    push_out as inside the skin. One vote for the whole garment, not one per connected piece: the store
    boots and robe have lining pieces that face the skin on purpose, and turning them (2 and 1 pieces) took
    the robe's visible pokes from 89 to 126. A piece flipped on its own in an otherwise outward garment is
    not caught. Returns (faces, whether turned)."""
    t = _bvh(Vb, Fb)
    from mathutils import Vector
    n = np.cross(P[Fg[:, 1]] - P[Fg[:, 0]], P[Fg[:, 2]] - P[Fg[:, 0]])
    c = P[Fg].mean(1)
    s = sum(float(np.dot(ni, t.find_nearest(Vector(ci))[1])) for ci, ni in zip(c, n))
    return (Fg[:, ::-1].copy(), True) if s < 0 else (Fg, False)


# A sheet given thickness (Solidify applied) arrives as two sheets a few millimeters apart joined at a rim:
# simplified, the two crossed each other (621 face pairs on the kirtle so made, 2026-12-17) and the neck
# and hem came out ragged. Cloth is drawn as one sheet, so of such a shell the outer sheet is kept.
SHELL_GAP = 0.015  # meters: the most a face's partner across a shell lies from it, along its normal
SHELL_SHARE = 0.6  # a closed piece is a shell when at least this share of its area has a partner


def one_sheet(P: np.ndarray, Fg: np.ndarray, Vb: np.ndarray, Fb: np.ndarray) -> tuple:
    """(P, Fg, pieces thinned): each closed piece of the garment that is a shell (most of its faces have a
    face of the same piece facing the other way within SHELL_GAP along their normal) cut to its outer
    sheet: the faces farther from the skin than their partners. The rim and any face with no partner go.
    Open pieces, and closed ones that are not thin (a boot, a hat's crown), are kept whole."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    E = np.sort(np.concatenate([Fg[:, [0, 1]], Fg[:, [1, 2]], Fg[:, [2, 0]]]), 1)
    key = E[:, 0] * len(P) + E[:, 1]
    _, inv, cnt = np.unique(key, return_inverse=True, return_counts=True)
    open_face = (cnt[inv] == 1).reshape(3, -1).T.any(1)
    # pieces: faces joined through shared edges
    root = np.arange(len(Fg))

    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i
    first = {}
    for e, k in zip(inv, np.tile(np.arange(len(Fg)), 3)):
        if e in first:
            a, b = find(first[e]), find(int(k))
            if a != b:
                root[max(a, b)] = min(a, b)
        else:
            first[e] = int(k)
    piece = np.array([find(i) for i in range(len(Fg))])
    n = np.cross(P[Fg[:, 1]] - P[Fg[:, 0]], P[Fg[:, 2]] - P[Fg[:, 0]])
    area = np.linalg.norm(n, axis=1)
    n = n / (area[:, None] + 1e-20)
    c = P[Fg].mean(1)
    body = _bvh(Vb, Fb)
    keep = np.ones(len(Fg), bool)
    thinned = 0
    for pc in np.unique(piece):
        sel = np.where(piece == pc)[0]
        if open_face[sel].any():
            continue
        tree = BVHTree.FromPolygons([tuple(v) for v in P], [tuple(int(i) for i in f) for f in Fg[sel]])
        partner = np.full(len(sel), -1.0)  # the partner's distance from the skin, where there is one
        for j, fi in enumerate(sel):
            for d in (n[fi], -n[fi]):
                o = c[fi] + d * 1e-5
                loc, nor, _, dist = tree.ray_cast(Vector(o), Vector(d), SHELL_GAP)
                if loc is not None and float(np.dot(nor, n[fi])) < -0.5:
                    partner[j] = body.find_nearest(loc)[3]
                    break
        if area[sel][partner >= 0].sum() < SHELL_SHARE * area[sel].sum():
            continue
        own = np.array([body.find_nearest(Vector(c[fi]))[3] for fi in sel])
        keep[sel] = (partner >= 0) & (own > partner)
        thinned += 1
    if not thinned:
        return P, Fg, 0
    F = Fg[keep]
    used = np.unique(F)
    remap = np.full(len(P), -1, np.int64)
    remap[used] = np.arange(len(used))
    return P[used], remap[F], thinned


LINING_NEAR = 0.02  # meters: a piece this near another of its garment's, on the skin's side of it, is a lining


def turn_pieces(P: np.ndarray, Fg: np.ndarray, Vb: np.ndarray, Fb: np.ndarray) -> tuple:
    """(Fg, pieces turned): each connected piece of a garment of several wound to face away from the skin
    on its own vote (face_out's, piece by piece): a collar or belt joined into the garment's object but
    modeled inside out (2026-12-17: the kirtle with its belt so joined; face_out's one vote for the whole
    garment, +0.86, left the belt facing in, -0.97). A piece that lies under another of the garment, nearer
    the skin (most of its faces within LINING_NEAR of another piece that is farther out), is a lining and
    keeps its winding. A garment of one piece is face_out's alone."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    root = np.arange(len(P))

    def find(i):
        while root[i] != i:
            root[i] = root[root[i]]
            i = root[i]
        return i
    for f in Fg:
        a = find(int(f[0]))
        for v in f[1:]:
            b = find(int(v))
            if a != b:
                root[b] = a
    piece = np.array([find(int(f[0])) for f in Fg])
    ids = np.unique(piece)
    if len(ids) < 2:
        return Fg, 0
    body = _bvh(Vb, Fb)
    n = np.cross(P[Fg[:, 1]] - P[Fg[:, 0]], P[Fg[:, 2]] - P[Fg[:, 0]])
    c = P[Fg].mean(1)
    near = [body.find_nearest(Vector(ci)) for ci in c]
    vote = np.array([float(np.dot(ni, h[1])) for ni, h in zip(n, near)])
    depth = np.array([h[3] for h in near])  # each face's distance from the skin
    F = Fg.copy()
    turned = 0
    for p in ids:
        sel = np.where(piece == p)[0]
        if vote[sel].sum() >= 0:
            continue
        rest = np.where(piece != p)[0]
        tree = BVHTree.FromPolygons([tuple(v) for v in P], [tuple(int(i) for i in f) for f in Fg[rest]])
        under = 0
        for fi in sel:
            hit = tree.find_nearest(Vector(c[fi]), LINING_NEAR)
            if hit[0] is not None and body.find_nearest(hit[0])[3] > depth[fi]:
                under += 1
        if under * 2 > len(sel):
            continue
        F[sel] = F[sel][:, ::-1]
        turned += 1
    return F, turned


REFINE_ROUNDS = 6  # split-then-push rounds where skin shows between cloth vertices (convert.refine_chords)
REFINE_MIN = 0.5  # no edge is split shorter than this share of the target edge: push_over clears the rest


def prepare(P: np.ndarray, Fg: np.ndarray, layer: int, base: BaseMesh, log=print) -> tuple:
    """The garment's mesh cleared of the neutral skin and simplified, whole (push_over reads skin with cloth
    on both sides, an armpit under a sleeve's seam, as unseen: a robe's body converted without its sleeves
    pushed its armholes out 15 cm, 2026-12-13). Returns (P, Fg)."""
    cmin = clearance(layer)
    Vb, Fb = base.V, base.F
    Fg, turned = face_out(P, Fg, Vb, Fb)
    if turned:
        log('  turned: modeled facing the skin')
    P, _, _ = convert.push_out(P, Fg, Vb, Fb, cmin, rounds=3)
    n_src = len(Fg)
    target, longest = garment_edges(Vb, Fb)
    P, Fg = convert.decimate_iso(P, Fg, target, longest)
    log(f'  simplified {n_src} -> {len(Fg)} triangles (target edge {target:.3f} m)')
    # skin between cloth vertices: split the faces it shows through, so push_out moves new vertices on the
    # chord rather than push_over the faces' far corners (2026-12-16: push_over blew a tunic's cuff out
    # from 4.4 to 13 cm off the forearm's axis, in fins from its rim to one vertex on the wrist)
    # A skirt's cloth below the hips is draped (_draped): it follows both legs, not the skin under it, and
    # keeps push_over's room over the thighs, which a striding thigh needs (2026-12-16: refined, the robe
    # sat tight on Stout's thighs and they poked through it battle-ready and punching, 6-33 -> 104-124 cm2)
    drv = base.drv
    hips = drv.H[[drv.index['thigh_l'], drv.index['thigh_r']]]
    y_c, y_hip = crotch_height(Vb), float(hips[:, 1].mean())
    skirt = bridges_legs(P, Fg, y_c - DRAPE_DEPTH * (y_c - float(drv.H[drv.index['calf_l'], 1])))
    n_dec, n_split = len(Fg), 0
    for _ in range(REFINE_ROUNDS):
        P, _, _ = convert.push_out(P, Fg, Vb, Fb, cmin, rounds=3)
        P, Fg, k = convert.refine_chords(P, Fg, Vb, Fb, target * REFINE_MIN,
                                         keep=P[:, 1] < y_hip if skirt else None)
        n_split += k
        if not k:
            break
    if n_split:
        log(f'  refined where skin showed between vertices: {n_split} edges split, {n_dec} -> {len(Fg)} '
            f'triangles')
    for _ in range(3):
        P, before, _ = convert.push_out(P, Fg, Vb, Fb, cmin, rounds=3)
        P, out0, out1 = convert.push_over(P, Fg, Vb, Fb, cmin)
        _, inside, _ = convert.push_out(P, Fg, Vb, Fb, cmin, rounds=0)
        if inside == 0 and out1 == 0:
            break
    log(f'  crossing itself: {len(self_crossings(P, Fg))} face pairs')
    return P, Fg


# ---- rigid pieces
#
# A hard piece (a helmet, a pauldron, a buckle, horns) is not cloth: the steps above (push-out, binding to
# the nearest skin, the family envelope, weights from the skin around it) bend it to the body, and a part
# standing off the skin, bound to a far triangle, swings out on other families. Tested 2026-12-14 on a
# quadsphere helmet converted as cloth: 18 of its 98 vertices sat inside the head, one ended 0.37 m from the
# triangle it was bound to, and it bent up to 0.10 m on the other families beyond their uniform scale.
# A rigid piece is kept exactly as modeled and carried by one bone, the way the runtime carries the driver's
# own accents (DriverSliceShape.carry): it scales with that bone's map on each family and moves with it in
# every pose, so it never bends. Nothing is pushed or masked: it is modeled clear of the skin, and the
# report counts the vertices that end up inside each family's body.

class RigidPiece:
    """A garment kept as modeled (P, F in the kit frame on the neutral base), carried by one bone."""
    rigid = True

    def __init__(self, P: np.ndarray, F: np.ndarray, bone: str, report: dict):
        self.P, self.F, self.bone, self.report = P, F, bone, report

    def rest(self, base=None) -> np.ndarray:
        """The piece on the neutral base: as modeled."""
        return self.P


def carrying_bone(P: np.ndarray, base: BaseMesh) -> str:
    """The bone a rigid piece goes with: the one the skin nearest its vertices is most weighted to."""
    from mathutils import Vector
    from mathutils.kdtree import KDTree
    kd = KDTree(len(base.V))
    for i, v in enumerate(base.V):
        kd.insert(Vector(v), i)
    kd.balance()
    total = np.zeros(len(base.drv.bones))
    for p in P:
        i = kd.find(Vector(p))[1]
        np.add.at(total, base.wi[i], base.ww[i])
    return base.drv.bones[int(total.argmax())]


def rigid_piece(P: np.ndarray, F: np.ndarray, base: BaseMesh, families: dict, bone: str | None = None,
                log=print) -> RigidPiece:
    """P, F: the piece on the neutral base. `bone`: the carrying bone, else the one carrying_bone finds."""
    from mathutils import Vector
    if bone is None:
        bone = carrying_bone(P, base)
    elif bone not in base.drv.index:
        raise ValueError(f"no bone '{bone}' (bones: {', '.join(base.drv.bones)})")
    inside = {}
    for name, Vf in families.items():
        Q = P if name == 'Neutral' else base.shape(name).carry(bone, P)
        body = _bvh(Vf, base.F)
        n = 0
        for q in Q:
            loc, nor = body.find_nearest(Vector(q))[:2]
            n += (Vector(q) - loc).dot(nor) < 0
        inside[name] = int(n)
    log(f'  rigid: carried by {bone}, kept as modeled ({len(F)} triangles); '
        f'vertices inside the body {inside}')
    return RigidPiece(np.asarray(P, np.float64), np.asarray(F, np.int64), bone, {'bone': bone, 'inside': inside})


HANG_BONE = 'spine_03'  # a hung garment's arm weights go here
# The arms from the shoulder joint down. The clavicles keep theirs: moved too, the cloth over a shoulder
# stayed put when a pose lifted it, and the upper arm showed through there most (2026-12-17).
ARM_ROOTS = ('upperarm_l', 'upperarm_r')


def _hung(W: np.ndarray, drv, share: float = 1.0) -> np.ndarray:
    """W with `share` of every weight on an arm bone (ARM_ROOTS and below: the arm, hand, fingers) moved to
    HANG_BONE: 1 all (the cloth ignores the arms), less keeps some of the arm's swing."""
    W = W.copy()
    top = drv.index[HANG_BONE]
    for i in range(len(drv.bones)):
        k = i
        while k >= 0 and drv.bones[k] not in ARM_ROOTS:
            k = drv.parents[k]
        if k >= 0:
            moved = W[:, i] * share
            W[:, top] += moved
            W[:, i] -= moved
    return W


def convert_garment(P: np.ndarray, Fg: np.ndarray, layer: int, base: BaseMesh, families: dict,
                    log=print, poses: PoseBank | None = None, hang: float = 0.0) -> Converted:
    """P, Fg: the garment's full-resolution rest mesh on the neutral base. `families`: name -> that
    family's base vertices (BaseMesh.family), Neutral included. `hang`: cloth hung from the shoulders
    (authoring's 'hang', 0 off): that share of every arm bone's weight goes to HANG_BONE (_hung), so the
    cloth over an arm does not rise with it (the runtime pushes it off the limbs instead:
    DriverSliceFigure's limb push)."""
    cmin = clearance(layer)
    Vb, Fb = base.V, base.F
    P, Fg = prepare(P, Fg, layer, base, log)
    bd = cd.Binding(Vb, Fb, P)
    off = bd.off.copy()
    # skin this garment hides on its own, on every family (its binding carried there)
    hid_f = visibility_all(families, Fb, {f: (_evaluate(Vf, Fb, bd.tri, bd.bary, bd.off), Fg)
                                          for f, Vf in families.items()}) == (1 << VIEW_DIRS) - 1
    shown = np.zeros(len(Vb), bool)
    for k in range(3):
        shown[Fb[~hid_f, k]] = True
    hid_v = ~shown
    L = geom.laplacian(Fg, len(P), 0.6)
    tri, bary, off, report = _envelope(
        bd.tri, bd.bary, bd.off, Fb, families, L,
        lambda Pf, Vf, faces: _deficits(Pf, Fg, Vf, Fb, cmin, hidden_face=hid_f, hidden_vert=hid_v, faces=faces),
        neutral=None)  # rebinding tried 2026-12-12: neighbors then cut the skin (smock Hulking 2 -> 21)
    bd.tri, bd.bary = tri, bary
    corr = {}
    left = {}
    for name, Vf in families.items():
        # every family but the neutral base takes the edge fit's move, then clears the skin from there
        init = None if name == 'Neutral' else fit_corrective(tri, bary, off, Fg, Fb, Vb, Vf)
        if init is None and not report['after'].get(name):
            continue
        c, left[name] = _corrective(
            tri, bary, off, Fb, Vf, L,
            lambda Pf, V, faces: _deficits(Pf, Fg, V, Fb, cmin, hidden_face=hid_f, hidden_vert=hid_v),
            init=init)
        corr[name] = c
    report['corrected'] = left
    Pn = _evaluate(Vb, Fb, bd.tri, bd.bary, off)
    W = _loosened(bd.weights(base.wi, base.ww, len(base.drv.bones)), Pn, Fg, Vb, Fb, report, base.wi, base.ww)
    W = _draped(W, Pn, Fg, base, report)
    if hang > 0:
        W = _hung(W, base.drv, min(float(hang), 1.0))
        log(f'  hung from the shoulders: {min(float(hang), 1.0):.0%} of the arm weights moved to {HANG_BONE}')
    bi = np.argsort(-W, 1)[:, :4]
    bw = np.take_along_axis(W, bi, 1)
    vis = visibility_all(families, Fb, {
        f: (_evaluate(Vf, Fb, bd.tri, bd.bary, off + corr[f] if f in corr else off), Fg)
        for f, Vf in families.items()})
    log(f'  family envelope: vertices needing a push {report["before"]} -> {report["after"]}, '
        f'conflicts {report["conflicts"]}; family correctives leave {report.get("corrected", {})}; '
        f'loose vertices {report.get("loose", 0)} of {len(P)}, draped as a skirt {report.get("drape", 0)}')
    cv = Converted(Fg, bd.tri, bd.bary, off, bi, bw / bw.sum(1, keepdims=True), vis, report, corr)
    cv.hang = hang > 0
    if not cv.hang:
        # a skirt's drape follows both legs by its angle, so a thigh or foot moving out under it (pants,
        # shoes) came through the hem: the runtime pushes the draped cloth off the limbs instead
        # (docs/systems/characters.md, "Hems pushed by the legs")
        cv.push = np.asarray(report.get('drape_verts', []), np.int64)
    if poses is not None:
        full = (1 << VIEW_DIRS) - 1
        n_rest = int((vis == full).sum())

        cv.vis = vis & visibility_all({it[1]: poses.body(it) for it in poses.items}, Fb,
                                      {it[1]: (poses.garment(it, cv), Fg) for it in poses.items})
        log(f'  skin enclosed: {n_rest} faces at rest, {int((cv.vis == full).sum())} in every pose of the '
            f'bank too')
    return cv


# Outer over inner garment: the gap the outer garment keeps above the inner one (Herosmith: two millimeters a
# layer), where the inner one shows (faces not enclosed by the outer one).
LAYER_GAP = 0.003


def lift_over(h: Converted, g: Converted, under: np.ndarray, base: BaseMesh, families: dict) -> tuple:
    """Per vertex of outer garment h, the rise of its offset that clears inner garment g on every family:
    the family envelope run with g's surface (on that family) as the obstacle, g's faces enclosed by h
    (`under`, g's mask under h) skipped, as they are never drawn with h on. The runtime adds the largest
    lift over the inner garments worn. Returns (lift, report).

    Both garments are measured as the runtime draws them, each family's correctives on (2026-12-15:
    without them the robe's lift over the store boots cleared shapes neither is drawn in; with them the
    robe outfit's figure poses over budget 12 -> 8, its pokes 921 -> 362 cm2 summed over the poses)."""
    Fb = base.F
    # Only g's outward-facing sheet is an obstacle: a lining (a face turned toward the skin it is bound
    # over) lies inside, and the nearest face of g to a point just outside a boot's cuff is often its
    # lining, which read the point as under g however far it rose (2026-12-13: 46 of the robe's 123
    # pokes under the boots, at the cuff's rim).
    Pg = g.rest(base)
    fn = np.cross(Pg[g.F[:, 1]] - Pg[g.F[:, 0]], Pg[g.F[:, 2]] - Pg[g.F[:, 0]])
    sn = cd.tri_frames(base.V, Fb)[g.tri[g.F[:, 0]]][:, :, 2]
    outward = np.einsum('na,na->n', fn, sn) > 0
    Fo = g.F[outward]
    hid_f = (under == (1 << VIEW_DIRS) - 1)[outward]
    shown = np.zeros(len(g.off), bool)
    for k in range(3):
        shown[Fo[~hid_f, k]] = True

    # the envelope hands deficits a family's base vertices, not its name: g on each family, keyed by them
    inner = {id(Vf): g.on(Vf, Fb, f) for f, Vf in families.items()}

    def deficits(Pf, Vf, faces):
        return _deficits(Pf, h.F, inner[id(Vf)], Fo, LAYER_GAP, hidden_face=hid_f, hidden_vert=~shown,
                         closed=False)

    L = geom.laplacian(h.F, len(h.off), 0.6)
    _, _, off, report = _envelope(h.tri, h.bary, h.off, Fb, families, L, deficits, corr=h.corr)
    lift = off[:, 2] - h.off[:, 2]
    return lift, report
