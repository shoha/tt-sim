"""Converted CC0 MakeHuman garments as bound assets (built by the S4 converter path), plus the posed figure
assembly shared by the S1/S2/S3 renders."""
from __future__ import annotations

import os

import numpy as np

import accents
import cd
import convert
import geom
import mh
import trims

# MakeHuman's base fitted onto the driver by the S4 spike (research 2026-12-12-character-design,
# spikes/s4_mhclo); register.py refits it onto the base
REG = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'data', 'registered_base.npz'))
SPEC = [  # folder, role, clearance m, decimate ratio, layer, declared cover regions
    ('rehmanpolanski_viking_pants', 'bottom', 0.004, 0.30, 1, ()),
    ('rehmanpolanski_viking_boots', 'boot', 0.006, 0.12, 2, ('foot_l', 'foot_r')),
    ('rehmanpolanski_viking_tunic', 'top', 0.008, 0.25, 2, ()),
    # The robe's skirt hangs loose, past the auto cover's reach, and hips and thighs pass through it in a
    # stance or a stride: it declares them (Herosmith's declared covers). Calves show under the hem, so they
    # stay drawn.
    ('donitz_monk_robe', 'robe', 0.008, 0.10, 2, ('hips', 'thigh_l', 'thigh_r')),
]
OUTFITS = {'viking': ['rehmanpolanski_viking_pants', 'rehmanpolanski_viking_boots', 'rehmanpolanski_viking_tunic'],
           'robe': ['donitz_monk_robe', 'rehmanpolanski_viking_boots']}


class Kit:
    def __init__(self, drv: cd.Driver, garments=True):
        self.drv = drv
        self.F1, self.OP, self.parent = geom.loop_subdivide(drv.F, len(drv.V))
        self.W = cd.dense_weights(drv)
        self.W1 = top4(self.OP(self.W))
        self.acc = accents.head_parts(drv) + accents.mitten_parts(drv)
        self.hide = np.array([r in ('head', 'hand_l', 'hand_r') for r in drv.tri_region])
        self.assets = {}
        if garments:
            self.carry(np.load(REG)['V'], 8)

    def carry(self, Xreg: np.ndarray, k: int):
        """The SPEC garments carried through a registration of MakeHuman's base (Xreg, all its vertices),
        both bodies smoothed k passes (mh.Transfer)."""
        drv = self.drv
        vis = self.OP(drv.V)
        tr = mh.Transfer(drv, Xreg, k)
        self.assets = {}
        for folder, role, cmin, ratio, layer, cov in SPEC:
            c = mh.Mhclo(folder)
            src = tr.carry(c)
            P, _, _ = convert.push_out(src, c.F, vis, self.F1, cmin)
            Pd, Fd = convert.decimate(P, c.F, ratio)
            Pd, _, _ = convert.push_out(Pd, Fd, vis, self.F1, cmin, rounds=3)
            a = convert.BoundAsset(folder, role, Pd, Fd, drv, layer, cov)
            a.W = top4(a.bind.weights(drv.wi, drv.ww, len(drv.bones)))
            # the carried source, undecimated (garment_convert): the cloth, and its trim apart (trims.py)
            F = np.asarray(c.F)
            tex = trims.texture_of(os.path.join(mh.CLOTHES, folder))
            trim = (trims.trim_faces(c.Vobj, F, c.UV, c.FT, trims.load_rgb(tex)) if tex
                    else np.zeros(len(F), bool))
            a.src = trims.sub(src, F[~trim]) if trim.any() else (src, F)
            a.trim = trims.sub(src, F[trim]) if trim.any() else None
            self.assets[folder] = a

    def figure(self, sh: cd.Shape, outfit=(), Rw=None, tr=None, ground=True):
        """[(name, role, V, F)] for one figure, posed when Rw is given."""
        cover = self.hide.copy()
        for k in outfit:
            cover |= self.assets[k].cover
        keep = ~cover[self.parent]
        V1 = self.OP(sh.V)
        parts = [('body', 'skin', V1, self.F1[keep], self.W1)]
        for k in outfit:
            a = self.assets[k]
            parts.append((k, a.role, a.evaluate(sh.V), a.F, a.W))
        out = []
        if Rw is None:
            out = [(n, r, V, F) for n, r, V, F, _ in parts]
            out += [(n, r, sh.carry(b, V), F) for n, r, b, V, F in self.acc]
            return out
        for n, r, V, F, W in parts:
            P, Hp = cd.pose_points(sh, Rw, tr, V, W)
            out.append((n, r, P, F))
        for n, r, b, V, F in self.acc:
            i = self.drv.index[b]
            out.append((n, r, Hp[i] + (sh.carry(b, V) - sh.H[i]) @ Rw[i].T, F))
        if ground:
            low = min(P[:, 1].min() for _, _, P, _ in out)
            out = [(n, r, P - np.array([0, low, 0]), F) for n, r, P, F in out]
        return out


def top4(W):
    return cd.top4(W)
