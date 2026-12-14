"""Geometry helpers: linear subdivision and smoothing operators, normals, primitives (numpy only).

A linear operator is (rows, cols, vals, n_out): out[r] += val * in[c]. Because Loop subdivision and
Laplacian smoothing are linear in the positions, the visible body is one fixed operator applied to the
driver, and so it evaluates exactly on every family and every pose (no binding search needed).
"""
from __future__ import annotations

import math

import numpy as np


class Op:
    def __init__(self, rows, cols, vals, n_out):
        self.r = np.asarray(rows, np.int64); self.c = np.asarray(cols, np.int64)
        self.v = np.asarray(vals, float); self.n = n_out

    def __call__(self, X: np.ndarray) -> np.ndarray:
        out = np.zeros((self.n,) + X.shape[1:])
        np.add.at(out, self.r, self.v.reshape((-1,) + (1,) * (X.ndim - 1)) * X[self.c])
        return out

    def then(self, other: 'Op') -> 'Op':
        """other(self(X)) as one operator."""
        # compose: out = B (A x); rows of B over rows of A
        from collections import defaultdict
        A = defaultdict(list)
        for r, c, v in zip(self.r, self.c, self.v):
            A[int(r)].append((int(c), v))
        R, C, Vv = [], [], []
        acc = defaultdict(float)
        for r, m, v in zip(other.r, other.c, other.v):
            for c, w in A[int(m)]:
                acc[(int(r), c)] += v * w
        for (r, c), v in acc.items():
            R.append(r); C.append(c); Vv.append(v)
        return Op(R, C, Vv, other.n)


def loop_subdivide(F: np.ndarray, nv: int) -> tuple[np.ndarray, Op, np.ndarray]:
    """One Loop step. Returns new faces, the position operator, and each new face's parent face."""
    edges = {}
    opp = {}
    for fi, (a, b, c) in enumerate(F):
        for u, v, w in ((a, b, c), (b, c, a), (c, a, b)):
            k = (min(u, v), max(u, v))
            edges.setdefault(k, len(edges))
            opp.setdefault(k, []).append(w)
    nbr = [set() for _ in range(nv)]
    bnd = [[] for _ in range(nv)]
    for (u, v), lst in opp.items():
        nbr[u].add(v); nbr[v].add(u)
        if len(lst) == 1:
            bnd[u].append(v); bnd[v].append(u)
    R, C, Vv = [], [], []
    for i in range(nv):
        if bnd[i]:
            R += [i, i, i]; C += [i, bnd[i][0], bnd[i][-1]]; Vv += [0.75, 0.125, 0.125]
            continue
        n = len(nbr[i])
        beta = (5 / 8 - (3 / 8 + 0.25 * math.cos(2 * math.pi / n)) ** 2) / n
        R.append(i); C.append(i); Vv.append(1 - n * beta)
        for j in nbr[i]:
            R.append(i); C.append(j); Vv.append(beta)
    for (u, v), e in edges.items():
        r = nv + e
        lst = opp[(u, v)]
        if len(lst) == 2:
            R += [r, r, r, r]; C += [u, v, lst[0], lst[1]]; Vv += [0.375, 0.375, 0.125, 0.125]
        else:
            R += [r, r]; C += [u, v]; Vv += [0.5, 0.5]
    NF, parent = [], []
    for fi, (a, b, c) in enumerate(F):
        ab = nv + edges[(min(a, b), max(a, b))]
        bc = nv + edges[(min(b, c), max(b, c))]
        ca = nv + edges[(min(c, a), max(c, a))]
        NF += [(a, ab, ca), (ab, b, bc), (ca, bc, c), (ab, bc, ca)]
        parent += [fi] * 4
    return np.array(NF, np.int64), Op(R, C, Vv, nv + len(edges)), np.array(parent)


def laplacian(F: np.ndarray, nv: int, lam: float = 0.5) -> Op:
    nbr = [set() for _ in range(nv)]
    for a, b, c in F:
        nbr[a] |= {b, c}; nbr[b] |= {a, c}; nbr[c] |= {a, b}
    R, C, Vv = [], [], []
    for i in range(nv):
        R.append(i); C.append(i); Vv.append(1 - lam)
        for j in nbr[i]:
            R.append(i); C.append(j); Vv.append(lam / len(nbr[i]))
    return Op(R, C, Vv, nv)


def vertex_normals(V: np.ndarray, F: np.ndarray) -> np.ndarray:
    n = np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]])
    N = np.zeros_like(V)
    for k in range(3):
        np.add.at(N, F[:, k], n)
    return N / (np.linalg.norm(N, axis=1, keepdims=True) + 1e-12)


def proxy_normals(V: np.ndarray, F: np.ndarray, passes: int = 12, lam: float = 0.6, op: Op | None = None):
    """Shading-proxy normals: the normals of a smoothed copy (the owner's 'shading proxies')."""
    L = op or laplacian(F, len(V), lam)
    S = V
    for _ in range(passes):
        S = L(S)
    return vertex_normals(S, F)


def ellipsoid(c, axes: np.ndarray, radii, seg=16, rings=10):
    """A UV ellipsoid: centre c, axes (3x3 columns x, y, z), radii (rx, ry, rz)."""
    V, F = [], []
    for i in range(rings + 1):
        th = math.pi * i / rings
        for j in range(seg):
            ph = 2 * math.pi * j / seg
            V.append((math.sin(th) * math.cos(ph), math.cos(th), math.sin(th) * math.sin(ph)))
    for i in range(rings):
        for j in range(seg):
            a, b = i * seg + j, i * seg + (j + 1) % seg
            c2, d = a + seg, b + seg
            if i > 0:
                F.append((a, b, c2))
            if i < rings - 1:
                F.append((b, d, c2))
    V = np.array(V) * np.asarray(radii)
    V = V @ np.asarray(axes).T + np.asarray(c)
    return weld(V, np.array(F, np.int64))


def weld(V: np.ndarray, F: np.ndarray, eps: float = 1e-7):
    key = {}
    remap = np.zeros(len(V), np.int64); out = []
    for i, v in enumerate(V):
        k = tuple(np.round(v / eps).astype(np.int64))
        if k not in key:
            key[k] = len(out); out.append(v)
        remap[i] = key[k]
    F2 = remap[F]
    keep = (F2[:, 0] != F2[:, 1]) & (F2[:, 1] != F2[:, 2]) & (F2[:, 0] != F2[:, 2])
    return np.array(out), F2[keep]


def merge(parts):
    Vs, Fs, off = [], [], 0
    for V, F in parts:
        Vs.append(V); Fs.append(F + off); off += len(V)
    return np.concatenate(Vs), np.concatenate(Fs)


def superellipsoid(c, axes, radii, p: float = 3.0, seg=20, rings=12):
    """A rounded box: unit-sphere points pushed onto |x|^p + |y|^p + |z|^p = 1 (p = 2 is an ellipsoid)."""
    V, F = ellipsoid(np.zeros(3), np.eye(3), (1.0, 1.0, 1.0), seg, rings)
    n = (np.abs(V) ** p).sum(1) ** (1.0 / p)
    U = V / n[:, None]
    return U * np.asarray(radii) @ np.asarray(axes).T + np.asarray(c), F
