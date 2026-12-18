"""A store garment's trim: the separately modeled pieces its own texture colors unlike the rest of it.

A store garment is one mesh with one texture, and the figures color a garment by one palette slot, so
a robe's cord belt came out the robe's red (the owner, 2026-12-17: "it looks like the robe has a belt
of some sort. should it be a different color?"). In the robe's texture the cord is pale tan against
dark brown cloth. Here each face takes its texture's color at its UV centroid; the garment's main
color is the median over its faces; a piece (faces joined through shared vertices) whose mean color
lies more than TRIM_DELTA_E from the main color (CIE76 in Lab) is trim, converted as a garment of its
own one layer over the cloth, in the leather slot (export_slice). Only whole pieces split: painted
detail on the cloth (stitching, wear, a pattern) is part of the cloth's piece and stays with it.

Measured on the four store garments (2026-12-17, textures at 512 px): the robe's three cord pieces
differ by 46-50; everything else by at most 9.5 (the robe's sleeves 2.3, the boots' straps 2.5, the
viking tunic's belt 7.9 and buckle 9.5, both dark like the tunic in its texture). 15 splits the cord
alone. The textures in data/makehuman/clothes are the store's reduced to 256 px (a color per face).
"""
from __future__ import annotations

import os

import numpy as np

TRIM_DELTA_E = 15.0


def texture_of(folder: str) -> str | None:
    """The diffuse texture a garment folder's .mhmat names, if both are there."""
    for f in sorted(os.listdir(folder)):
        if f.endswith('.mhmat'):
            for line in open(os.path.join(folder, f), encoding='utf-8', errors='replace'):
                k = line.split()
                if len(k) >= 2 and k[0].lower() == 'diffusetexture':
                    path = os.path.join(folder, k[1])
                    return path if os.path.exists(path) else None
    return None


def load_rgb(path: str) -> np.ndarray:
    """An image's RGB, 0-255 as stored (sRGB), rows from the bottom (UV v up). Blender reads it: the
    exporter runs in Blender."""
    import bpy
    im = bpy.data.images.load(path, check_existing=False)
    try:
        w, h = im.size
        a = np.empty(w * h * im.channels, np.float32)
        im.pixels.foreach_get(a)
        return a.reshape(h, w, im.channels)[:, :, :3].astype(np.float64) * 255.0
    finally:
        bpy.data.images.remove(im)


def lab(rgb: np.ndarray) -> np.ndarray:
    """sRGB 0-255 to CIE Lab (D65)."""
    c = rgb / 255.0
    c = np.where(c > 0.04045, ((c + 0.055) / 1.055) ** 2.4, c / 12.92)
    M = np.array([[0.4124, 0.3576, 0.1805], [0.2126, 0.7152, 0.0722], [0.0193, 0.1192, 0.9505]])
    xyz = c @ M.T / np.array([0.9505, 1.0, 1.089])
    f = np.where(xyz > 0.008856, np.cbrt(xyz), 7.787 * xyz + 16 / 116)
    return np.stack([116 * f[:, 1] - 16, 500 * (f[:, 0] - f[:, 1]), 200 * (f[:, 1] - f[:, 2])], 1)


def pieces(F: np.ndarray, n: int) -> np.ndarray:
    """Per face, its piece: faces joined through shared vertices (a label per piece)."""
    parent = np.arange(n)

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a
    for a, b, c in F:
        for x, y in ((a, b), (b, c)):
            rx, ry = find(x), find(y)
            if rx != ry:
                parent[rx] = ry
    return np.array([find(f[0]) for f in F])


def trim_faces(V: np.ndarray, F: np.ndarray, UV: np.ndarray, FT: np.ndarray, img: np.ndarray) -> np.ndarray:
    """Per face of the garment (V, F; UV and FT its texture coordinates), whether it is trim."""
    h, w = img.shape[:2]
    uv = UV[FT].mean(1) % 1.0
    col = lab(img[np.clip((uv[:, 1] * h).astype(int), 0, h - 1), np.clip((uv[:, 0] * w).astype(int), 0, w - 1)])
    main = np.median(col, axis=0)
    e = V[F]
    area = np.linalg.norm(np.cross(e[:, 1] - e[:, 0], e[:, 2] - e[:, 0]), axis=1) / 2 + 1e-12
    piece = pieces(F, len(V))
    out = np.zeros(len(F), bool)
    for p in np.unique(piece):
        m = piece == p
        if area[m].sum() < 0.5 * area.sum():
            out[m] = np.linalg.norm(np.average(col[m], axis=0, weights=area[m]) - main) > TRIM_DELTA_E
    return out


def sub(P: np.ndarray, F: np.ndarray) -> tuple:
    """The part of a mesh its faces F use, its vertices renumbered."""
    used = np.unique(F)
    remap = -np.ones(len(P), np.int64)
    remap[used] = np.arange(len(used))
    return P[used], remap[F]
