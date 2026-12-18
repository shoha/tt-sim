"""MakeHuman hm08 base mesh and MHCLO garments, and registering the base onto the driver.

MHCLO (MakeHuman proxy format, as in MakeHuman's proxy.py): each garment vertex is
    p = w1*b[v1] + w2*b[v2] + w3*b[v3] + offset * (x_size, y_size, z_size)
where b is the base mesh (MakeHuman obj coordinates: decimeters, Y up, +Z front) and each size is
abs(b[i][axis] - b[j][axis]) / stored_scale from the `x_scale i j scale` lines. A single-index line
pins the vertex to one base vertex. Re-evaluating on a reshaped base is exactly how MakeHuman refits
clothes to a body: so registering the base onto the driver carries every MHCLO garment with it.
"""
from __future__ import annotations

import os

import numpy as np

# data/makehuman: MakeHuman's CC0 base mesh (as MPFB ships it) and the suits02 pack's CC0 garments the
# store outfits use (their .mhclo and .obj, and each one's .mhmat with its diffuse texture reduced to 256 px:
# trims.py reads a color per face from it to cut a cord or trim from the cloth)
DL = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'data', 'makehuman'))
BASE = os.path.join(DL, 'base.obj')
CLOTHES = os.path.join(DL, 'clothes')
DM = 0.1  # decimeters to meters

JOINT_PAIRS = [  # MakeHuman joint group -> driver bone head
    ('joint-pelvis', 'pelvis'), ('joint-l-upper-leg', 'thigh_l'), ('joint-r-upper-leg', 'thigh_r'),
    ('joint-l-knee', 'calf_l'), ('joint-r-knee', 'calf_r'), ('joint-l-ankle', 'foot_l'), ('joint-r-ankle', 'foot_r'),
    ('joint-l-shoulder', 'upperarm_l'), ('joint-r-shoulder', 'upperarm_r'), ('joint-l-elbow', 'lowerarm_l'),
    ('joint-r-elbow', 'lowerarm_r'), ('joint-l-hand', 'hand_l'), ('joint-r-hand', 'hand_r'),
    ('joint-neck', 'neck_01'), ('joint-head', 'head'), ('joint-spine-2', 'spine_02'),
]


def load_obj(path: str):
    V, F, G, UV, FT = [], [], [], [], []
    g = ''
    for line in open(path, encoding='utf-8', errors='replace'):
        if line.startswith('v '):
            V.append([float(x) for x in line.split()[1:4]])
        elif line.startswith('vt '):
            UV.append([float(x) for x in line.split()[1:3]])
        elif line.startswith('g '):
            g = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            idx = [int(t.split('/')[0]) - 1 for t in line.split()[1:]]
            uvi = [int(t.split('/')[1]) - 1 if '/' in t and t.split('/')[1] else -1 for t in line.split()[1:]]
            for k in range(1, len(idx) - 1):  # fan to triangles
                F.append((idx[0], idx[k], idx[k + 1])); G.append(g); FT.append((uvi[0], uvi[k], uvi[k + 1]))
    return np.array(V), np.array(F, np.int64), G, np.array(UV), np.array(FT, np.int64)


class Base:
    def __init__(self):
        V, F, G, _, _ = load_obj(BASE)
        self.V = V
        self.F, self.G = F, G
        body = np.array([g == 'body' for g in G])
        self.Fbody = F[body]
        self.body_verts = np.unique(self.Fbody)
        self.joints = {}
        for g in set(G):
            if g.startswith('joint-'):
                self.joints[g] = V[np.unique(F[[x == g for x in G]])].mean(0)
        self.floor = V[self.body_verts, 1].min()

    def meters(self, X: np.ndarray) -> np.ndarray:
        """MakeHuman obj coordinates to the kit frame: meters, floor at 0 (axes already agree)."""
        Y = X * DM
        Y[..., 1] -= self.floor * DM
        return Y


class Mhclo:
    def __init__(self, folder: str):
        d = os.path.join(CLOTHES, folder)
        mf = [f for f in os.listdir(d) if f.endswith('.mhclo')][0]
        self.meta = {}
        self.refs, self.w, self.off = [], [], []
        self.delete = []
        mode = None
        obj = None
        for line in open(os.path.join(d, mf), encoding='utf-8', errors='replace'):
            s = line.strip()
            if not s or s.startswith('#'):
                continue
            k = s.split()
            if k[0] == 'verts':
                mode = 'verts'; continue
            if k[0] == 'delete_verts':
                mode = 'delete'; continue
            if mode == 'verts' and k[0][0].isdigit():
                if len(k) >= 9:
                    self.refs.append([int(x) for x in k[:3]]); self.w.append([float(x) for x in k[3:6]])
                    self.off.append([float(x) for x in k[6:9]])
                else:
                    self.refs.append([int(k[0])] * 3); self.w.append([1.0, 0, 0]); self.off.append([0, 0, 0])
                continue
            if mode == 'delete' and k[0][0].isdigit():
                self.delete += parse_ranges(k); continue
            mode = None if k[0] in ('material', 'obj_file', 'x_scale', 'y_scale', 'z_scale') else mode
            if k[0] in ('x_scale', 'y_scale', 'z_scale'):
                self.meta[k[0]] = (int(k[1]), int(k[2]), float(k[3]))
            elif k[0] == 'obj_file':
                obj = k[1]
            elif k[0] in ('name', 'z_depth', 'license', 'author'):
                self.meta[k[0]] = ' '.join(k[1:])
        self.refs = np.array(self.refs); self.w = np.array(self.w); self.off = np.array(self.off)
        V, F, G, UV, FT = load_obj(os.path.join(d, obj))
        self.F = F; self.UV = UV; self.FT = FT; self.Vobj = V
        assert len(V) == len(self.refs), (len(V), len(self.refs))

    def evaluate(self, B: np.ndarray) -> np.ndarray:
        size = []
        for ax, key in enumerate(('x_scale', 'y_scale', 'z_scale')):
            i, j, sc = self.meta[key]
            size.append(abs(B[i, ax] - B[j, ax]) / sc)
        return np.einsum('nk,nka->na', self.w, B[self.refs]) + self.off * np.array(size)


def parse_ranges(tokens):
    """MakeHuman delete_verts lines: indices and ranges, written 'a - b' or 'a-b'."""
    t = ' '.join(tokens).replace('-', ' - ').split()
    out, i = [], 0
    while i < len(t):
        if i + 2 < len(t) and t[i + 1] == '-':
            out += list(range(int(t[i]), int(t[i + 2]) + 1)); i += 3
        else:
            out.append(int(t[i])); i += 1
    return out


class Transfer:
    """Carries garments authored on MakeHuman's base onto the driver: the garment as authored (MHCLO
    evaluated on the base, similarity-aligned) is bound to the base surface smoothed k passes, then
    evaluated on the registered base smoothed the same k passes. Keeps the garment's own shape where
    the two bodies disagree in detail (MakeHuman's toes against the driver's toeless foot), which
    re-evaluating the MHCLO record on the registered base does not."""

    def __init__(self, drv, Xreg: np.ndarray, k: int = 8):
        import cd
        import geom
        b = Base()
        X0 = b.meters(b.V)
        J = np.array([b.meters(b.joints[j]) for j, _ in JOINT_PAIRS])
        Y = np.array([drv.H[drv.index[n]] for _, n in JOINT_PAIRS])
        self.s, self.R, self.t = cd.similarity_fit(J, Y)
        self.X0 = X0
        bv = b.body_verts
        remap = -np.ones(len(X0), np.int64); remap[bv] = np.arange(len(bv))
        self.Fb = remap[b.Fbody]
        L = geom.laplacian(self.Fb, len(bv), 0.7)
        A = self.s * X0[bv] @ self.R.T + self.t
        B = Xreg[bv].copy()
        for _ in range(k):
            A = L(A); B = L(B)
        self.A, self.B = A, B

    def carry(self, c: 'Mhclo') -> np.ndarray:
        import cd
        G = self.s * c.evaluate(self.X0) @ self.R.T + self.t
        return cd.Binding(self.A, self.Fb, G).evaluate(self.B)
