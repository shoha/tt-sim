"""A scripted test base mesh built to the design's section 13 contract (DESIGN.md of research
2026-12-12-character-design), on the neutral driver.

Not art: its job is to test the rules a designed base mesh inherits and to measure contact cost on designed
parts rather than placeholders:
- a designed head (cranium, jaw, chin where a chin is, nose, neck) and designed mitten hands, joined to
  the body by a designed seam: each is lofted from the body's own boundary ring, so the seam vertices are
  the body's (one position, one set of weights, one normal) and every head style shares them;
- head styles change only the head's vertex positions: same faces, same seam;
- parts bind to the driver's own region (head to head and neck triangles, hands to hand and forearm
  triangles: Herosmith's `bind` rule), weights smoothed over the part's own topology with the seam pinned;
- contact proxies shipped with the mesh (a head ellipsoid per style, a fist sphere per hand).
The trunk and limbs are the visible body as it is (one Loop step of the driver): a first try at a designed
body with deliberate elbow and knee loops (Blender's Skin modifier, then relax-and-project onto the visible
body) collapsed at the waist and opened at the shoulders and hips, and QuadriFlow cancels in background
Blender on every input. Elbow topology is not tested here.

    blender -b --factory-startup --python test_body.py -- <out dir> [--preview <png dir>]

The exporter calls test_base() itself; the command writes the arrays and previews for inspection only.
"""
from __future__ import annotations

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'lib'))
import numpy as np  # noqa: E402
import cd  # noqa: E402
import geom  # noqa: E402

I3 = np.eye(3)


# ---------------------------------------------------------------- implicit designed parts

def sd_ellipsoid(P, c, axes, r):
    """Approximate signed distance to an ellipsoid (Quilez): P (n, 3), axes as columns, radii r."""
    q = (P - c) @ axes
    k0 = np.linalg.norm(q / r, axis=1)
    k1 = np.linalg.norm(q / (r * r), axis=1)
    return k0 * (k0 - 1.0) / np.maximum(k1, 1e-9)


def sd_capsule(P, a, b, r):
    pa, ba = P - a, b - a
    h = np.clip((pa @ ba) / (ba @ ba), 0, 1)
    return np.linalg.norm(pa - np.outer(h, ba), axis=1) - r


def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0, 1)
    return b * (1 - h) + a * h - k * h * (1 - h)


def ray_hit(c, D, f, t_max=0.4, step=0.004):
    """Distance along each unit ray c + t D (D (n, 3)) where f crosses from inside to outside."""
    n = len(D)
    t_in = np.zeros(n)
    t_out = np.full(n, t_max)
    done = np.zeros(n, bool)
    t = step
    while t < t_max and not done.all():
        out = f(c + D * t) > 0
        new = out & ~done
        t_out[new] = t
        t_in[~done & ~out] = t
        done |= out
        t += step
    for _ in range(20):
        m = (t_in + t_out) / 2
        out = f(c + D * m[:, None]) > 0
        t_out = np.where(out, m, t_out)
        t_in = np.where(out, t_in, m)
    return (t_in + t_out) / 2


# The designed head, in the neutral frame relative to the head joint h (y up, z front). The chin sits
# where a head's chin is (about 7 cm under the joint and 6 cm in front), not where the placeholder
# ellipsoid put it (2.7 cm under): a chin is what a guard's fists meet.
HEAD_STYLES = {
    #        cranium center, cranium radii,          jaw center,              jaw radii,              nose z
    'round': ((0.0, 0.080, 0.012), (0.094, 0.104, 0.102), (0.0, -0.012, 0.040), (0.064, 0.060, 0.058), 0.112),
    'long': ((0.0, 0.090, 0.008), (0.082, 0.118, 0.096), (0.0, -0.024, 0.034), (0.056, 0.068, 0.056), 0.104),
}


def head_sdf(h, style, neck_r):
    cc, cr, jc, jr, nz = HEAD_STYLES[style]
    cc, cr, jc, jr = (np.array(x) for x in (cc, cr, jc, jr))

    def f(P):
        d = sd_ellipsoid(P, h + cc, I3, cr)
        d = smin(d, sd_ellipsoid(P, h + jc, I3, jr), 0.04)
        d = smin(d, sd_ellipsoid(P, h + np.array([0.0, 0.030, nz]), I3, np.array([0.014, 0.020, 0.016])), 0.012)
        d = smin(d, sd_capsule(P, h + np.array([0, -0.20, -0.016]), h + np.array([0, 0.0, -0.010]), neck_r), 0.03)
        return d
    return f


def head_proxy(h, style):
    """The shipped head contact proxy: an ellipsoid over cranium and jaw (neutral frame, carried by head)."""
    cc, cr, jc, jr, _ = HEAD_STYLES[style]
    cc, cr, jc, jr = (np.array(x) for x in (cc, cr, jc, jr))
    lo = np.minimum(cc - cr, jc - jr)
    hi = np.maximum(cc + cr, jc + jr)
    c = h + (lo + hi) / 2
    r = (hi - lo) / 2
    r[2] *= 0.92  # the jaw is narrower than the cranium: shrink depth so the front sits on the face
    return c, r


def hand_frame(drv, s):
    h = drv.H[drv.index['hand_' + s]]
    tip = drv.T[drv.index['middle_03_' + s]]
    d = tip - h; L = np.linalg.norm(d); y = d / L
    across = drv.H[drv.index['index_01_' + s]] - drv.H[drv.index['pinky_01_' + s]]
    x = across - y * (across @ y); x /= np.linalg.norm(x)
    z = np.cross(x, y)
    return h, L, np.stack([x, y, z], 1)


def hand_sdf(drv, s, wrist_r):
    """A mitten: a rounded palm block over the fingers and the wrist."""
    h, L, ax = hand_frame(drv, s)
    lo = drv.H[drv.index['lowerarm_' + s]]
    palm = h + ax[:, 1] * L * 0.40

    def f(P):
        d = sd_ellipsoid(P, palm, ax, np.array([0.046, L * 0.52, 0.028]))
        return smin(d, sd_capsule(P, lo + (h - lo) * 0.5, h, wrist_r), 0.03)
    return f, palm, ax[:, 1]


# ---------------------------------------------------------------- mesh helpers

def boundary_loops(F):
    """Ordered vertex loops along edges used by exactly one face (oriented as the faces walk them)."""
    count = {}
    for f in F:
        for k in range(3):
            a, b = int(f[k]), int(f[(k + 1) % 3])
            key = (min(a, b), max(a, b))
            count[key] = count.get(key, 0) + 1
    nxt = {}
    for f in F:
        for k in range(3):
            a, b = int(f[k]), int(f[(k + 1) % 3])
            if count[(min(a, b), max(a, b))] == 1:
                nxt[a] = b
    loops, seen = [], set()
    for s in nxt:
        if s in seen:
            continue
        loop, v = [], s
        while v not in seen:
            seen.add(v); loop.append(v); v = nxt[v]
        loops.append(loop)
    return loops


def slerp(a, b, t):
    """Unit vectors a (n, 3) toward b (3,) by t."""
    cos = np.clip(a @ b, -1, 1)
    om = np.arccos(cos)[:, None]
    so = np.sin(om)
    safe = so[:, 0] > 1e-6
    out = a * (1 - t) + b * t
    out[safe] = (np.sin((1 - t) * om[safe]) * a[safe] + np.sin(t * om[safe]) * b) / so[safe]
    return out / np.linalg.norm(out, axis=1, keepdims=True)


def loft(seam_P, seam_idx, center, pole, f, n_base, rings=16, blend=4):
    """Rings from a seam loop to a pole: per seam vertex a meridian from its direction (seen from `center`)
    to `pole`, each point where the implicit f surfaces along its ray; the first `blend` rings ease from the
    seam's own radius. Returns (new vertices, faces in global indices, ring index per new vertex); new
    vertices are numbered from n_base, and the loop's orientation follows the seam's."""
    D0 = seam_P - center
    r0 = np.linalg.norm(D0, axis=1)
    D0 = D0 / r0[:, None]
    m = len(seam_idx)
    P, ring_of = [], []
    for k in range(1, rings + 1):
        t = k / (rings + 1)
        D = slerp(D0, pole, t)
        r = ray_hit(center, D, f)
        b = min(k / blend, 1.0)
        b = b * b * (3 - 2 * b)
        rr = r0 * (1 - b) + r * b if k <= blend else r
        P.append(center + D * rr[:, None]); ring_of += [k] * m
    tip = center + pole * ray_hit(center, pole[None, :], f)[0]
    P = np.concatenate(P + [tip[None, :]])
    ring_of.append(rings + 1)
    idx = lambda k, i: seam_idx[i % m] if k == 0 else n_base + (k - 1) * m + (i % m)  # noqa: E731
    F = []
    for k in range(rings):
        for i in range(m):
            a, b, c, d = idx(k, i), idx(k, i + 1), idx(k + 1, i + 1), idx(k + 1, i)
            F += [(a, b, c), (a, c, d)]
    pole_i = n_base + rings * m
    for i in range(m):
        F.append((idx(rings, i), idx(rings, i + 1), pole_i))
    return P, np.array(F, np.int64), np.array(ring_of)


def orient(F, V, center):
    """Flip all of F if most faces' normals point toward `center` (outward wanted)."""
    a, b, c = V[F[:, 0]], V[F[:, 1]], V[F[:, 2]]
    n = np.cross(b - a, c - a)
    out = ((a + b + c) / 3 - center)
    return F[:, [0, 2, 1]] if np.mean(np.sum(n * out, 1) > 0) < 0.5 else F


def smooth_weights(W, F, pinned, passes=8):
    """Uniform Laplacian smoothing of dense weights over F's edges; pinned rows stay."""
    n = len(W)
    nb = [set() for _ in range(n)]
    for f in F:
        for k in range(3):
            a, b = int(f[k]), int(f[(k + 1) % 3])
            nb[a].add(b); nb[b].add(a)
    nb = [np.array(sorted(s)) for s in nb]
    for _ in range(passes):
        W2 = W.copy()
        for i in range(n):
            if not pinned[i] and len(nb[i]):
                W2[i] = 0.5 * W[i] + 0.5 * W[nb[i]].mean(0)
        W = W2
    return W


# ---------------------------------------------------------------- build

def build(drv, F1, OP):
    vis = OP(drv.V)
    W1 = cd.top4(OP(cd.dense_weights(drv)))
    region1 = np.array([drv.regions[j] for j in np.argmax(W1, 1)])
    ix = drv.index
    hj, nj = drv.H[ix['head']], drv.H[ix['neck_01']]

    # Neck cut: tilted, low under the jaw at the front and higher at the back (the driver's jaw reaches
    # 8.8 cm under the head joint; a level cut would leave a piece of chin on the body).
    def neck_side(P):
        return (P[:, 1] - (hj[1] - 0.060)) + 0.55 * (P[:, 2] - hj[2])
    drop = np.zeros(len(vis), bool)
    drop |= np.isin(region1, ['head', 'neck']) & (neck_side(vis) > 0)
    drop |= region1 == 'head'
    wrist = {}
    for s in ('l', 'r'):
        h = drv.H[ix['hand_' + s]]
        lo = drv.H[ix['lowerarm_' + s]]
        fa = (h - lo) / np.linalg.norm(h - lo)
        cut = h - fa * 0.025
        arm = np.isin(region1, ['hand_' + s, 'lowerarm_' + s])
        drop |= arm & ((vis - cut) @ fa > 0)
        wrist[s] = (cut, fa)
    keep_face = ~drop[F1].any(1)
    Fb = F1[keep_face]
    loops = boundary_loops(Fb)
    print('body faces kept', len(Fb), 'of', len(F1), '; boundary loops', [len(lp) for lp in loops])

    def loop_near(p):
        return min(loops, key=lambda lp: np.linalg.norm(vis[lp].mean(0) - p))

    n_vis = len(vis)
    parts = {}  # name -> (seam loop, new P, faces, ring index)
    neck_loop = loop_near(hj + np.array([0, -0.08, 0]))
    neck_P = vis[neck_loop]
    neck_axis_pt = neck_P.mean(0)
    neck_r = float(np.mean(np.linalg.norm((neck_P - neck_axis_pt) * np.array([1, 0, 1]), axis=1)))
    center_h = hj + np.array([0.0, 0.030, 0.010])
    styles = {}
    for st in HEAD_STYLES:
        P, F, ring = loft(neck_P, np.array(neck_loop), center_h, np.array([0, 1.0, 0]),
                          head_sdf(hj, st, neck_r), n_vis, rings=22, blend=5)
        styles[st] = (P, F, ring)
    hand = {}
    for s in ('l', 'r'):
        h = drv.H[ix['hand_' + s]]
        lp = loop_near(wrist[s][0])
        wr = float(np.mean(np.linalg.norm(vis[lp] - vis[lp].mean(0), axis=1)))
        f, palm, y = hand_sdf(drv, s, wr)
        hand[s] = (lp, f, palm, y)
    return dict(vis=vis, W1=W1, Fb=Fb, styles=styles, hand=hand, neck_loop=neck_loop, neck_r=neck_r,
                center_h=center_h, region1=region1)


def features(drv, style, center_h):
    """(name, role, V, F) of the head's separate parts on the designed head: eyes, brows, ears, hair."""
    hj = drv.H[drv.index['head']]
    f = head_sdf(hj, style, 0.05)
    cc, cr = (np.array(x) for x in HEAD_STYLES[style][:2])

    def surface(d):
        d = np.asarray(d, float); d = d / np.linalg.norm(d)
        return center_h + d * ray_hit(center_h, d[None, :], f)[0], d
    out = []
    for s in (-1, 1):
        p, d = surface([s * 0.34, 0.12, 1.0])
        V, F = geom.ellipsoid(p - d * 0.004, I3, (0.014, 0.019, 0.009), 12, 8)
        out.append((f'eye{s}', 'eye', V, F))
        p, d = surface([s * 0.36, 0.42, 1.0])
        V, F = geom.ellipsoid(p, I3, (0.022, 0.006, 0.009), 12, 6)
        out.append((f'brow{s}', 'hair', V, F))
        p, d = surface([s * 1.0, 0.05, -0.05])
        V, F = geom.ellipsoid(p, I3, (0.010, 0.024, 0.017), 12, 8)
        out.append((f'ear{s}', 'skin', V, F))
    c = hj + cc
    Vh, Fh = geom.ellipsoid(c + np.array([0, 0.008, -0.004]), I3, cr * np.array([1.06, 1.05, 1.07]), 24, 16)
    cen = Vh[Fh].mean(1) - c
    keep = cen[:, 1] > -0.015 + 0.06 * np.clip(cen[:, 2] / cr[2], 0, 1) - 0.06 * np.clip(-cen[:, 2] / cr[2], 0, 1)
    out.append(('hair', 'hair', Vh, Fh[keep]))
    return out


def thumbs(drv):
    out = []
    for s in ('l', 'r'):
        t1, t3 = drv.H[drv.index['thumb_01_' + s]], drv.T[drv.index['thumb_03_' + s]]
        y = (t3 - t1) / np.linalg.norm(t3 - t1)
        x = np.cross(y, np.array([0, 0, 1.0])); x /= np.linalg.norm(x)
        z = np.cross(x, y)
        L = np.linalg.norm(t3 - t1)
        V, F = geom.ellipsoid((t1 + t3) / 2, np.stack([x, y, z], 1), (0.017, L * 0.55, 0.015), 12, 8)
        out.append(('thumb_' + s, 's' + s, V, F))
    return out


def test_base(drv, F1, OP):
    """Everything the slice exports for the test base. Extra vertices (head and hands) and features are
    bound to the driver like garments, restricted to their own regions; weights are smoothed over the
    test mesh with the body (and so the seam) pinned."""
    b = build(drv, F1, OP)
    vis, W1 = b['vis'], b['W1']
    n_vis = len(vis)
    hand_P, hand_F, base = [], [], n_vis + len(b['styles']['round'][0])
    for s, (lp, f, palm, y) in b['hand'].items():
        P, F, _ = loft(vis[lp], np.array(lp), palm - y * 0.02, y, f, base, rings=14, blend=4)
        hand_P.append(P); hand_F.append(orient(F, np.concatenate([vis, np.zeros((base - n_vis, 3)), P]),
                                               P.mean(0)))
        base += len(P)
    Fh = b['styles']['round'][1]
    tmp = np.concatenate([vis, b['styles']['round'][0]] + hand_P)
    F_extra = np.concatenate([orient(Fh, tmp, b['center_h'])] + hand_F)
    n_head = len(b['styles']['round'][0])
    tri_region = np.array(drv.tri_region)
    head_faces = np.where(np.isin(tri_region, ['head', 'neck']))[0]
    nb = len(drv.bones)
    styles = {}
    for st, (Ph, _, _) in b['styles'].items():
        P = np.concatenate([Ph] + hand_P)
        tri = np.zeros(len(P), np.int64); bary = np.zeros((len(P), 3)); off = np.zeros((len(P), 3))
        W = np.zeros((len(P), nb))
        groups = [(np.arange(n_head), head_faces)]
        k0 = n_head
        for s, Ps in zip(('l', 'r'), hand_P):
            groups.append((np.arange(k0, k0 + len(Ps)), np.where(np.isin(tri_region, ['hand_' + s, 'lowerarm_' + s]))[0]))
            k0 += len(Ps)
        for sel, allowed in groups:
            bd = cd.Binding(drv.V, drv.F, P[sel], faces_allowed=allowed)
            tri[sel], bary[sel], off[sel] = bd.tri, bd.bary, bd.off
            W[sel] = bd.weights(drv.wi, drv.ww, nb)
        Wall = np.concatenate([np.zeros((n_vis, nb)), W])
        Wall[:n_vis] = cd.top4(OP(cd.dense_weights(drv)))
        pinned = np.zeros(len(Wall), bool); pinned[:n_vis] = True
        Wall = smooth_weights(Wall, F_extra, pinned, passes=10)
        Wx = cd.top4(Wall[n_vis:])
        bi = np.argsort(-Wx, 1)[:, :4]
        bw = np.take_along_axis(Wx, bi, 1)
        styles[st] = dict(tri=tri, bary=bary, off=off, bi=bi, bw=bw / bw.sum(1, keepdims=True), P=P)
    feats = []
    for st in b['styles']:
        for name, role, V, F in features(drv, st, b['center_h']):
            feats.append((name, role, V, F, st, head_faces))
    for name, role, V, F in thumbs(drv):
        s = name[-1]
        feats.append((name, 'skin', V, F, None, np.where(np.isin(tri_region, ['hand_' + s]))[0]))
    bound_feats = []
    for name, role, V, F, st, allowed in feats:
        bd = cd.Binding(drv.V, drv.F, V, faces_allowed=allowed)
        Wf = cd.top4(bd.weights(drv.wi, drv.ww, nb))
        bi = np.argsort(-Wf, 1)[:, :4]
        bw = np.take_along_axis(Wf, bi, 1)
        bound_feats.append(dict(name=name, role=role, style=st, F=F, tri=bd.tri, bary=bd.bary, off=bd.off, bi=bi,
                                bw=bw / bw.sum(1, keepdims=True)))
    kept = {tuple(f) for f in b['Fb'].tolist()}
    body_keep = np.array([tuple(f) in kept for f in F1.tolist()])
    hj = drv.H[drv.index['head']]
    proxies = {'head': {}, 'fist': {}}
    for st in b['styles']:
        c, r = head_proxy(hj, st)
        proxies['head'][st] = {'c': c.tolist(), 'r': r.tolist(), 'bone': 'head'}
    k0 = n_head
    for s, Ps in zip(('l', 'r'), hand_P):
        c = Ps.mean(0)
        proxies['fist'][s] = {'c': c.tolist(), 'r': float(np.linalg.norm(Ps - c, axis=1).mean()), 'bone': 'hand_' + s}
        k0 += len(Ps)
    return dict(body_keep=body_keep, F_extra=F_extra, n_vis=n_vis, styles=styles, features=bound_feats,
                proxies=proxies)


def main():
    argv = sys.argv[sys.argv.index('--') + 1:]
    out = argv[0]
    preview = argv[argv.index('--preview') + 1] if '--preview' in argv else None
    os.makedirs(out, exist_ok=True)
    drv = cd.Driver()
    F1, OP, _ = geom.loop_subdivide(drv.F, len(drv.V))
    b = build(drv, F1, OP)
    vis = b['vis']
    n_vis = len(vis)
    # Hands: lofted once (no styles); numbered after the head's vertices.
    Ph, Fh, _ = b['styles']['round']
    n_head = len(Ph)
    hand_P, hand_F = [], []
    base = n_vis + n_head
    for s, (lp, f, palm, y) in b['hand'].items():
        P, F, _ = loft(vis[lp], np.array(lp), palm - y * 0.02, y, f, base, rings=14, blend=4)
        hand_P.append(P); hand_F.append(F); base += len(P)
    extra = {st: np.concatenate([P] + hand_P) for st, (P, _, _) in b['styles'].items()}
    V_all = np.concatenate([vis, extra['round']])
    F_extra = np.concatenate([Fh] + hand_F)
    F_extra = orient(F_extra, V_all, V_all[n_vis:].mean(0)) if False else F_extra
    # orientation: match the body's (check per part against its own center)
    Fh_o = orient(Fh, V_all, b['center_h'])
    hand_o = [orient(F, V_all, V_all[F.ravel()].mean(0)) for F in hand_F]
    F_extra = np.concatenate([Fh_o] + hand_o)
    print('test base:', n_vis, 'body +', len(extra['round']), 'extra vertices;', len(b['Fb']), '+', len(F_extra),
          'triangles; neck seam', len(b['neck_loop']), 'verts, neck r', round(b['neck_r'], 3))
    np.savez(os.path.join(out, 'test_base.npz'), Fb=b['Fb'], F_extra=F_extra, n_vis=n_vis,
             **{'extra_' + k: v for k, v in extra.items()})
    if preview:
        import render
        os.makedirs(preview, exist_ok=True)
        for view in ('front', 'side', 'home'):
            render.reset()
            offs = render.lineup_offsets(3, 0.7, view)
            render.add_mesh('drv', vis, F1, 'skin', offs[0])
            for k, st in enumerate(('round', 'long')):
                V = np.concatenate([vis, extra[st]])
                render.add_mesh(st, V, np.concatenate([b['Fb'], F_extra]), 'skin', offs[k + 1])
            render.render(os.path.join(preview, f'test_base_{view}.png'), view, px_per_m=300,
                          res=(1400, 900), center_z=0.95)
        for view in ('front', 'side', 'home'):
            render.reset()
            offs = render.lineup_offsets(2, 0.45, view)
            for k, st in enumerate(('round', 'long')):
                V = np.concatenate([vis, extra[st]])
                render.add_mesh(st, V, np.concatenate([b['Fb'], F_extra]), 'skin', offs[k])
            render.render(os.path.join(preview, f'test_head_{view}.png'), view, px_per_m=1500,
                          res=(1400, 700), center_z=1.55)
        render.reset()
        V = np.concatenate([vis, extra['round']])
        render.add_mesh('round', V, np.concatenate([b['Fb'], F_extra]), 'skin')
        h = drv.H[drv.index['hand_l']]
        render.render(os.path.join(preview, 'test_hand_side.png'), 'side', px_per_m=2000, res=(900, 600),
                      center_z=float(h[1]) - 0.05)
        print('previews in', preview)


if __name__ == '__main__':
    main()
