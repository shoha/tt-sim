"""Designed accent parts, authored on the neutral driver and carried by one bone: a stylised head
(round, tapered jaw, bold eyes, a small nose, ears), a hair cap, mitten hands. Built from ellipsoids so
the spike needs no hand modelling; a real kit would hold modelled meshes with the same attachment.

Each builder returns a list of (name, role, bone, V, F) in the driver's neutral rest frame.
"""
from __future__ import annotations

import numpy as np

import geom

I3 = np.eye(3)


def head_parts(drv, style: str = 'round') -> list:
    h = drv.H[drv.index['head']]
    c = h + np.array([0.0, 0.085, 0.02])
    rx, ry, rz = {'round': (0.092, 0.112, 0.100), 'long': (0.080, 0.128, 0.098),
                  'square': (0.098, 0.108, 0.100)}[style]
    V, F = geom.ellipsoid(c, I3, (rx, ry, rz), 24, 16)
    # taper the jaw: below the centre, narrow x and z toward the chin
    t = np.clip((c[1] - V[:, 1]) / ry, 0, 1)
    taper = 1 - 0.28 * t ** 1.5 if style != 'square' else 1 - 0.12 * t ** 2
    V[:, 0] = c[0] + (V[:, 0] - c[0]) * taper
    V[:, 2] = c[2] + (V[:, 2] - c[2]) * (1 - 0.12 * t ** 1.5)
    out = [('head', 'skin', 'head', V, F)]
    for s in (-1, 1):
        e = c + np.array([s * 0.036, -0.004, rz * 0.90])
        Ve, Fe = geom.ellipsoid(e, I3, (0.015, 0.022, 0.010), 12, 8)
        out.append((f'eye{s}', 'eye', 'head', Ve, Fe))
        b = c + np.array([s * 0.038, 0.034, rz * 0.86])
        Vb, Fb = geom.ellipsoid(b, I3, (0.024, 0.007, 0.010), 12, 6)
        out.append((f'brow{s}', 'hair', 'head', Vb, Fb))
        ea = c + np.array([s * rx * 0.97, -0.012, -0.004])
        Va, Fa = geom.ellipsoid(ea, I3, (0.012, 0.026, 0.019), 12, 8)
        out.append((f'ear{s}', 'skin', 'head', Va, Fa))
    n = c + np.array([0.0, -0.030, rz * 0.97])
    Vn, Fn = geom.ellipsoid(n, I3, (0.013, 0.015, 0.016), 12, 8)
    out.append(('nose', 'skin', 'head', Vn, Fn))
    # hair cap: a slightly larger shell kept above a line that is low at the back, high at the front
    Vh, Fh = geom.ellipsoid(c + np.array([0, 0.006, -0.004]), I3, (rx * 1.07, ry * 1.06, rz * 1.08), 24, 16)
    cen = Vh[Fh].mean(1) - c
    keep = cen[:, 1] > -0.02 + 0.055 * np.clip(cen[:, 2] / rz, 0, 1) - 0.05 * np.clip(-cen[:, 2] / rz, 0, 1)
    out.append(('hair', 'hair', 'head', Vh, Fh[keep]))
    return out


def mitten_parts(drv) -> list:
    out = []
    for s in ('l', 'r'):
        h = drv.H[drv.index['hand_' + s]]
        tip = drv.T[drv.index['middle_03_' + s]]
        d = tip - h; L = np.linalg.norm(d); y = d / L
        across = drv.H[drv.index['index_01_' + s]] - drv.H[drv.index['pinky_01_' + s]]
        x = across - y * (across @ y); x /= np.linalg.norm(x)
        z = np.cross(x, y)
        ax = np.stack([x, y, z], 1)
        V, F = geom.ellipsoid(h + y * L * 0.30, ax, (0.050, L * 0.33, 0.046), 16, 10)  # a fist-like mitten: flat ones read as dishes
        out.append(('mitten_' + s, 'skin', 'hand_' + s, V, F))
        th0 = drv.H[drv.index['thumb_01_' + s]]; th1 = drv.T[drv.index['thumb_03_' + s]]
        td = th1 - th0; tl = np.linalg.norm(td); ty = td / tl
        tx = np.cross(ty, z); tx /= np.linalg.norm(tx); tz = np.cross(tx, ty)
        Vt, Ft = geom.ellipsoid(th0 + ty * tl * 0.5, np.stack([tx, ty, tz], 1), (0.020, tl * 0.50, 0.020), 12, 8)
        out.append(('thumb_' + s, 'skin', 'hand_' + s, Vt, Ft))
    return out
