"""Character-design spike library: the driver, families as proportion fields, bindings, posing.

Pure numpy (runs in Blender 5.3's bundled python; mathutils only for the BVH in `bind`).
Frame: metres, Y up, +Z the figure's front, +X the figure's left; the floor is y = 0.

The driver is Anny's coarse body (notoes_collapse10pc topology, game_engine rig: 1229 vertices, 2454
triangles, 53 bones with Unreal-mannequin names), exported by the Anny spike
(research 2026-12-01-avatars, spikes/anny) into data/anny_variants.npz (Apache-2.0 code, MakeHuman's
CC0 assets).
"""
from __future__ import annotations

import math
import os

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
NPZ = os.path.normpath(os.path.join(HERE, '..', 'data', 'anny_variants.npz'))
FLOOR = 0.8172  # Anny's kit-frame floor (min y of the neutral body), moved to y = 0

FINGERS = ('index', 'middle', 'pinky', 'ring', 'thumb')


def parent_of(name: str) -> str | None:
    if name == 'Root':
        return None
    side = name[-2:] if name[-2:] in ('_l', '_r') else ''
    base = name[:-2] if side else name
    table = {'pelvis': 'Root', 'spine_01': 'pelvis', 'spine_02': 'spine_01', 'spine_03': 'spine_02',
             'neck_01': 'spine_03', 'head': 'neck_01', 'clavicle': 'spine_03', 'upperarm': 'clavicle' + side,
             'lowerarm': 'upperarm' + side, 'hand': 'lowerarm' + side, 'thigh': 'pelvis', 'calf': 'thigh' + side,
             'foot': 'calf' + side, 'ball': 'foot' + side}
    if base in table:
        return table[base]
    f, k = base.rsplit('_', 1)
    return 'hand' + side if k == '01' else f'{f}_{int(k) - 1:02d}{side}'


def region_of(name: str) -> str:
    """The body region a bone drives (sided for limbs)."""
    side = name[-2:] if name[-2:] in ('_l', '_r') else ''
    base = name[:-2] if side else name
    if base.split('_')[0] in FINGERS or base == 'hand':
        return 'hand' + side
    return {'Root': 'hips', 'pelvis': 'hips', 'spine_01': 'belly', 'spine_02': 'belly', 'spine_03': 'chest',
            'clavicle': 'chest', 'neck_01': 'neck', 'head': 'head', 'upperarm': 'upperarm' + side,
            'lowerarm': 'lowerarm' + side, 'thigh': 'thigh' + side, 'calf': 'calf' + side,
            'foot': 'foot' + side, 'ball': 'foot' + side}[base]


class Driver:
    def __init__(self, path: str = NPZ):
        d = np.load(path)
        self.npz = d
        self.bones = [str(b) for b in d['bone_labels']]
        self.index = {b: i for i, b in enumerate(self.bones)}
        self.parents = [self.index[parent_of(b)] if parent_of(b) else -1 for b in self.bones]
        self.F = d['faces'].astype(np.int64)
        off = np.array([0.0, FLOOR, 0.0])
        self.V = d['V_neutral'] + off
        self.H = d['H_neutral'] + off
        self.T = d['T_neutral'] + off
        self.wi = d['vb_idx'].astype(np.int64)
        self.ww = d['vb_w'] / d['vb_w'].sum(1, keepdims=True)
        self.order = self._order()
        self.regions = [region_of(b) for b in self.bones]
        self.tri_region = self._tri_regions()

    def _order(self) -> list[int]:
        out, seen = [], set()
        def visit(i):
            if i in seen:
                return
            if self.parents[i] >= 0:
                visit(self.parents[i])
            seen.add(i); out.append(i)
        for i in range(len(self.bones)):
            visit(i)
        return out

    def _tri_regions(self) -> list[str]:
        out = []
        for f in self.F:
            acc: dict[str, float] = {}
            for v in f:
                for j, w in zip(self.wi[v], self.ww[v]):
                    r = self.regions[j]
                    acc[r] = acc.get(r, 0.0) + w
            out.append(max(acc.items(), key=lambda kv: kv[1])[0])
        return out

    def variant(self, name: str) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
        """Deltas (vertices, heads, tails) of an Anny variant from neutral."""
        d = self.npz
        return (d['V_' + name] - d['V_neutral'], d['H_' + name] - d['H_neutral'], d['T_' + name] - d['T_neutral'])


# ---------------------------------------------------------------------------------------------
# Families: a proportion field. Each bone gets an affine A_b(p) = h'_b + S_b (p - h_b), with S_b a
# scale along its own axis (length) and across it (girth: x = width, z = depth). Joint heads chain:
# a child's new head is its parent's affine applied to its old head, so a wider chest widens the
# shoulders and a wider pelvis spreads the hips. Vertices blend the affines by skin weight, which
# agree at every joint, so the field is continuous. A final uniform scale sets the height.
# ---------------------------------------------------------------------------------------------

def bone_frame(h: np.ndarray, t: np.ndarray) -> np.ndarray:
    """Columns: across (width), along the bone, across (depth)."""
    u = t - h
    n = np.linalg.norm(u)
    u = u / n if n > 1e-9 else np.array([0.0, 1.0, 0.0])
    ref = np.array([0.0, 0.0, 1.0]) if abs(u[2]) < 0.9 else np.array([1.0, 0.0, 0.0])
    x = np.cross(u, ref); x /= np.linalg.norm(x)
    if x[0] < 0 and abs(u[1]) > 0.5:
        x = -x
    z = np.cross(x, u)
    return np.stack([x, u, z], 1)


def group_of(name: str) -> str:
    r = region_of(name)
    base = r[:-2] if r[-2:] in ('_l', '_r') else r
    if name == 'Root':
        return 'root'
    return base


# Family parameters. Lengths and girths are factors on the driver's own bones; `head`, `hand`, `foot`
# are uniform scales; `height` is the final head-top height in metres.
FAMILIES = {
    'Storybook': dict(height=1.60, head=1.62, neck=0.55, torso_len=0.95, arm_len=0.86, leg_len=0.80,
                      chest_w=1.10, chest_d=1.05, belly_w=1.05, belly_d=1.05, hips_w=1.08, hips_d=1.05,
                      arm_g=1.25, leg_g=1.20, hand=1.35, foot=1.30),
    'Toy': dict(height=1.15, head=2.05, neck=0.30, torso_len=0.80, arm_len=0.60, leg_len=0.36,
                chest_w=1.25, chest_d=1.25, belly_w=1.35, belly_d=1.40, hips_w=1.25, hips_d=1.30,
                arm_g=1.45, leg_g=1.45, hand=1.60, foot=1.45),
    'Heroic': dict(height=1.85, head=1.28, neck=0.85, torso_len=1.00, arm_len=0.98, leg_len=0.98,
                   chest_w=1.30, chest_d=1.10, belly_w=0.95, belly_d=0.95, hips_w=1.00, hips_d=1.00,
                   arm_g=1.30, leg_g=1.20, hand=1.25, foot=1.15),
    'Willow': dict(height=1.92, head=1.08, neck=1.15, torso_len=1.00, arm_len=1.08, leg_len=1.12,
                   chest_w=0.85, chest_d=0.85, belly_w=0.80, belly_d=0.80, hips_w=0.88, hips_d=0.85,
                   arm_g=0.85, leg_g=0.85, hand=1.00, foot=0.95),
    'Stout': dict(height=1.30, head=1.50, neck=0.35, torso_len=0.90, arm_len=0.78, leg_len=0.40,
                  chest_w=1.45, chest_d=1.35, belly_w=1.50, belly_d=1.45, hips_w=1.35, hips_d=1.30,
                  arm_g=1.55, leg_g=1.50, hand=1.55, foot=1.45),
    'Hulking': dict(height=2.10, head=1.32, neck=0.40, torso_len=1.05, arm_len=1.15, leg_len=0.88,
                    chest_w=1.70, chest_d=1.35, belly_w=1.30, belly_d=1.25, hips_w=1.20, hips_d=1.15,
                    arm_g=1.90, leg_g=1.50, hand=1.85, foot=1.45),
}
NEUTRAL = dict(height=None, head=1.0, neck=1.0, torso_len=1.0, arm_len=1.0, leg_len=1.0, chest_w=1.0, chest_d=1.0,
               belly_w=1.0, belly_d=1.0, hips_w=1.0, hips_d=1.0, arm_g=1.0, leg_g=1.0, hand=1.0, foot=1.0)


def bone_scales(p: dict, name: str) -> tuple[float, float, float] | float:
    """(width, length, depth) factors for a bone, or one uniform factor."""
    g = group_of(name)
    if g == 'head':
        return p['head']
    if g == 'hand':
        return p['hand']
    if g == 'foot':
        return p['foot']
    if g == 'neck':
        return (p['head'] ** 0.5, p['neck'], p['head'] ** 0.5)
    if g in ('upperarm', 'lowerarm'):
        return (p['arm_g'], p['arm_len'], p['arm_g'])
    if g in ('thigh', 'calf'):
        return (p['leg_g'], p['leg_len'], p['leg_g'])
    if name == 'clavicle_l' or name == 'clavicle_r':
        return (p['chest_d'], p['chest_w'], p['chest_d'])
    if g == 'chest':
        return (p['chest_w'], p['torso_len'], p['chest_d'])
    if g == 'belly':
        return (p['belly_w'], p['torso_len'], p['belly_d'])
    if g == 'hips':
        return (p['hips_w'], p['torso_len'], p['hips_d'])
    return 1.0


def mix_params(weights: dict[str, float], extra: dict | None = None) -> dict:
    """A blend of families (weights sum to 1); `extra` multiplies factors (dials)."""
    out = {k: 0.0 for k in NEUTRAL}
    for fam, w in weights.items():
        for k in NEUTRAL:
            out[k] += w * (FAMILIES[fam][k] if fam in FAMILIES else 1.0)
    for k, v in (extra or {}).items():
        out[k] = out[k] * v
    return out


def fit_edges(drv: 'Driver', V, Vn, Hn, Tn, S, mu: float):
    """The shape refitted to its bone maps edge by edge (2026-12-13). Blending each vertex's bone affines
    folds the surface where neighbouring bones scale very differently about their own pivots: Toy's head
    (x2.05 about the neck joint) pushed its chin and throat down through a neck x0.3, 39 driver faces flipped,
    and every garment bound there crumpled. A blend of the bones' linear parts (positive scales along each
    bone's axes) never turns a face over; only the pivots disagree. So each edge's target is the mean of its
    two ends' blended linear parts applied to the neutral edge, and the positions are those whose edges best
    match the targets, held to the blended shape by mu (screened Poisson, uniform weights):
        ((deg_i + mu) x_i - sum_j x_j) = mu Vn_i - sum_j (M_i + M_j) / 2 (V_j - V_i).
    The skin the solve moves carries its bones: each bone shifts by the mean move of the vertices it weights
    (by weight squared), a bone weighting none by its parent's. DriverSliceShape (GDScript) is the port."""
    n = len(V)
    M = np.zeros((n, 3, 3))
    for k in range(drv.wi.shape[1]):
        M += drv.ww[:, k, None, None] * S[drv.wi[:, k]]
    A = np.zeros((n, n))
    b = mu * Vn.copy()
    edges = set()
    for f in drv.F:
        for a in range(3):
            i, j = int(f[a]), int(f[(a + 1) % 3])
            edges.add((min(i, j), max(i, j)))
    for i, j in edges:
        e = 0.5 * (M[i] + M[j]) @ (V[j] - V[i])
        A[i, j] -= 1.0; A[j, i] -= 1.0
        A[i, i] += 1.0; A[j, j] += 1.0
        b[i] -= e; b[j] += e
    A[np.diag_indices(n)] += mu
    X = np.linalg.solve(A, b)
    d = X - Vn
    nb = len(drv.bones)
    num = np.zeros((nb, 3)); den = np.zeros(nb)
    for k in range(drv.wi.shape[1]):
        w2 = drv.ww[:, k] ** 2
        np.add.at(num, drv.wi[:, k], w2[:, None] * d)
        np.add.at(den, drv.wi[:, k], w2)
    shift = np.zeros((nb, 3))
    for i in drv.order:
        p = drv.parents[i]
        shift[i] = num[i] / den[i] if den[i] > 1e-9 else (shift[p] if p >= 0 else 0.0)
    return X, Hn + shift, Tn + shift


class Shape:
    """The driver deformed into one figure's rest shape: vertices, heads, tails, per-bone affines."""

    def __init__(self, drv: Driver, params: dict, deltas: list[tuple[str, float]] = (), smooth: int = 0,
                 fit: float = 0.0):
        self.drv = drv
        V, H, T = drv.V.copy(), drv.H.copy(), drv.T.copy()
        # range targets (Anny variants) are added in the driver's own proportions first
        for name, w in deltas:
            dv, dh, dt = drv.variant(name)
            V += w * dv; H += w * dh; T += w * dt
        n = len(drv.bones)
        S = np.zeros((n, 3, 3)); Hn = np.zeros((n, 3)); Tn = np.zeros((n, 3))
        for i in drv.order:
            sc = bone_scales(params, drv.bones[i])
            if isinstance(sc, float):
                S[i] = np.eye(3) * sc
            else:
                R = bone_frame(H[i], T[i])
                S[i] = R @ np.diag(sc) @ R.T
            p = drv.parents[i]
            Hn[i] = H[i] if p < 0 else Hn[p] + S[p] @ (H[i] - H[p])
            Tn[i] = Hn[i] + S[i] @ (T[i] - H[i])
        # vertices: blend of the bone affines
        Vn = np.zeros_like(V)
        for k in range(drv.wi.shape[1]):
            j = drv.wi[:, k]; w = drv.ww[:, k:k + 1]
            Vn += w * (Hn[j] + np.einsum('nab,nb->na', S[j], V - H[j]))
        if smooth:
            # smooth the field's displacement over the surface: keeps limb lengths and girths, removes
            # the ripples where neighbouring bones scale very differently
            import geom
            Lp = geom.laplacian(drv.F, len(V), 0.5)
            D = Vn - V
            for _ in range(smooth):
                D = Lp(D)
            Vn = V + D
        if fit:
            Vn, Hn, Tn = fit_edges(drv, V, Vn, Hn, Tn, S, fit)
        # final uniform scale about the floor to the family height, then floor at 0
        floor = Vn[:, 1].min()
        s = (params['height'] / (Vn[:, 1].max() - floor)) if params.get('height') else 1.0
        def fix(P):
            Q = P.copy(); Q[:, 1] -= floor; return Q * s
        self.V, self.H, self.T = fix(Vn), fix(Hn), fix(Tn)
        self.S = S * s  # rest-space linear part of each bone's affine (for carried offsets)
        self.H0, self.Vsrc, self.Hsrc = H, V, H
        self.scale = s
        self.floor = floor

    def carry(self, bone: str, P: np.ndarray) -> np.ndarray:
        """Points authored on the neutral driver, carried by one bone's affine (an accent part)."""
        b = self.drv.index[bone]
        return self.H[b] + (np.asarray(P) - self.H0[b]) @ self.S[b].T

    def measures(self) -> dict:
        d = self.drv
        top = self.V[:, 1].max()
        head_bottom = self.V[[i for i, f in enumerate(d.F.ravel()) if False]] if False else None
        hv = [v for v in range(len(self.V)) if d.regions[d.wi[v, np.argmax(d.ww[v])]] == 'head']
        hb = self.V[hv, 1].min()
        crotch = self.H[d.index['thigh_l'], 1]
        return dict(height=float(top), heads=float(top / (top - hb)), head_h=float(top - hb),
                    leg_ratio=float(crotch / top),
                    shoulder_w=float(abs(self.H[d.index['upperarm_l'], 0] - self.H[d.index['upperarm_r'], 0])))


# ---------------------------------------------------------------------------------------------
# Bindings (Herosmith's rule): closest point on the driver's rest surface, barycentrics, offset in
# the triangle's frame. Evaluated on any deformed driver.
# ---------------------------------------------------------------------------------------------

def tri_frames(V: np.ndarray, F: np.ndarray) -> np.ndarray:
    a, b, c = V[F[:, 0]], V[F[:, 1]], V[F[:, 2]]
    e1 = b - a
    n = np.cross(b - a, c - a)
    e1 /= np.linalg.norm(e1, axis=1, keepdims=True) + 1e-12
    n /= np.linalg.norm(n, axis=1, keepdims=True) + 1e-12
    e2 = np.cross(n, e1)
    return np.stack([e1, e2, n], 2)  # (f, 3, 3): columns e1, e2, n


def barycentric(p, a, b, c):
    v0, v1, v2 = b - a, c - a, p - a
    d00, d01, d11 = v0 @ v0, v0 @ v1, v1 @ v1
    d20, d21 = v2 @ v0, v2 @ v1
    den = d00 * d11 - d01 * d01
    if abs(den) < 1e-18:
        return np.array([1.0, 0.0, 0.0])
    v = (d11 * d20 - d01 * d21) / den
    w = (d00 * d21 - d01 * d20) / den
    return np.array([1 - v - w, v, w])


class Binding:
    """Each point: triangle index, barycentrics, offset in the triangle's (e1, e2, n) frame."""

    def __init__(self, V: np.ndarray, F: np.ndarray, P: np.ndarray, faces_allowed=None):
        from mathutils.bvhtree import BVHTree
        from mathutils import Vector
        Fa = F if faces_allowed is None else F[faces_allowed]
        tree = BVHTree.FromPolygons([tuple(v) for v in V], [tuple(f) for f in Fa])
        fr = tri_frames(V, F)
        self.tri = np.zeros(len(P), np.int64); self.bary = np.zeros((len(P), 3)); self.off = np.zeros((len(P), 3))
        self.dist = np.zeros(len(P))
        for i, p in enumerate(P):
            loc, nor, idx, dist = tree.find_nearest(Vector(p))
            fi = int(idx) if faces_allowed is None else int(np.asarray(faces_allowed)[idx])
            a, b, c = V[F[fi]]
            loc = np.array(loc)
            self.tri[i] = fi
            self.bary[i] = barycentric(loc, a, b, c)
            self.off[i] = fr[fi].T @ (p - loc)
            self.dist[i] = dist
        self.F = F

    def evaluate(self, V: np.ndarray, layer_floor: float = 0.0) -> np.ndarray:
        fr = tri_frames(V, self.F)[self.tri]
        tv = V[self.F[self.tri]]
        base = np.einsum('nk,nka->na', self.bary, tv)
        off = self.off.copy()
        if layer_floor > 0:
            off[:, 2] = np.maximum(off[:, 2], layer_floor)
        return base + np.einsum('nab,nb->na', fr, off)

    def weights(self, wi: np.ndarray, ww: np.ndarray, nb: int) -> np.ndarray:
        """Dense (n, nb) skin weights blended from the bound triangle's corners."""
        W = np.zeros((len(self.tri), nb))
        for k in range(3):
            vv = self.F[self.tri, k]
            for m in range(wi.shape[1]):
                np.add.at(W, (np.arange(len(vv)), wi[vv, m]), self.bary[:, k] * ww[vv, m])
        return W


def similarity_fit(X: np.ndarray, Y: np.ndarray) -> tuple[float, np.ndarray, np.ndarray]:
    """Least-squares s, R, t with Y ~ s R X + t (Umeyama)."""
    mx, my = X.mean(0), Y.mean(0)
    Xc, Yc = X - mx, Y - my
    U, D, Vt = np.linalg.svd(Yc.T @ Xc / len(X))
    E = np.eye(3)
    if np.linalg.det(U @ Vt) < 0:
        E[2, 2] = -1
    R = U @ E @ Vt
    s = float(np.trace(np.diag(D) @ E) / ((Xc ** 2).sum() / len(X)))
    return s, R, my - s * R @ mx


def dense_weights(drv: Driver) -> np.ndarray:
    W = np.zeros((len(drv.V), len(drv.bones)))
    for m in range(drv.wi.shape[1]):
        np.add.at(W, (np.arange(len(drv.V)), drv.wi[:, m]), drv.ww[:, m])
    return W


def top4(W: np.ndarray) -> np.ndarray:
    out = np.zeros_like(W)
    idx = np.argsort(-W, 1)[:, :4]
    r = np.arange(len(W))[:, None]
    out[r, idx] = W[r, idx]
    return out / (out.sum(1, keepdims=True) + 1e-12)


# ---------------------------------------------------------------------------------------------
# Posing: world rotations per bone for a frame, then linear blend skinning from the shape's rest.
# ---------------------------------------------------------------------------------------------

def pose_points(shape: Shape, Rw: np.ndarray, root_t: np.ndarray, P: np.ndarray, W: np.ndarray) -> tuple:
    """Rw: (nb, 3, 3) world delta rotations (posed world = Rw @ rest world). root_t: pelvis translation.
    Returns posed points and posed heads."""
    drv = shape.drv
    H = shape.H
    Hp = np.zeros_like(H)
    for i in drv.order:
        p = drv.parents[i]
        if p < 0:
            Hp[i] = H[i]
        elif drv.bones[i] == 'pelvis':
            Hp[i] = H[i] + root_t
        else:
            Hp[i] = Hp[p] + Rw[p] @ (H[i] - H[p])
    # per bone: x -> Hp_b + Rw_b (x - H_b)
    out = np.zeros_like(P)
    nz = W > 1e-6
    for b in range(len(drv.bones)):
        m = nz[:, b]
        if not m.any():
            continue
        out[m] += W[m, b:b + 1] * (Hp[b] + (P[m] - H[b]) @ Rw[b].T)
    return out, Hp
