"""The vertical slice's exporter: writes everything the GDScript runtime needs to rebuild a token from a
recipe, family-independent, as little-endian binaries plus one JSON index.

    blender -b --factory-startup --python export_slice.py -- <out dir>

Contents (all in the kit frame: meters, Y up, +Z the figure's front, +X its left, floor y = 0):
- the driver: rest vertices, faces, 6 skin weights per vertex, bone heads and tails, names and parents,
  each bone's proportion group, each vertex's dominant region, the triangles accents replace (head, hands);
- the shape smoothing operator (Laplacian on the driver, lambda 0.5) and the visible-body operator (one
  Loop step) with the subdivided faces, each one's driver triangle, and the body's top-4 skin weights;
- the families table (cd.FAMILIES, cd.NEUTRAL);
- accents: neutral-frame vertices and faces, the carrying bone, the palette slot;
- garments, converted by the S4 path (surface transfer, push-out, decimation): per vertex the driver
  triangle, barycentrics and frame offset, top-4 skin weights; faces; the driver-triangle cover mask; and
  the same per vertex on the test base's rest surface (gar*_btri, _bbary, _boff, _bbi, _bbw);
- clips, retarget-ready: per frame and bone the source's world delta rotation already in the kit frame
  (C Ws(t) Ws(rest)^-1 C^T, a quaternion x y z w; -1 rows where the source has no bone), the source rest
  bone directions, the pelvis translation (kit frame, unscaled) and the source pelvis height.
"""
import json
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'lib'))
import numpy as np  # noqa: E402
import cd  # noqa: E402
import convert  # noqa: E402
import geom  # noqa: E402
import outfits  # noqa: E402
import accents as accents_lib  # noqa: E402
import retarget as rt  # noqa: E402
sys.path.insert(0, HERE)
import test_body  # noqa: E402
import base_mesh  # noqa: E402
import garment_convert  # noqa: E402
import authored  # noqa: E402
import authoring  # noqa: E402
import register  # noqa: E402
import mh  # noqa: E402

CLIPS = {  # token clip name -> (UAL1 clip, hold the last frame only)
    'battlewait01': ('Sword_Idle', False), 'damage01': ('Hit_Chest', False),
    'down01_start': ('Death01', False), 'down01': ('Death01', True), 'walk01': ('Walk_Loop', False),
    'punch01': ('Punch_Cross', False), 'spell01': ('Spell_Simple_Shoot', False),
}
SLOT = {'skin': 'skin', 'hair': 'hair', 'eye': 'eyes', 'top': 'primary', 'bottom': 'secondary',
        'boot': 'leather', 'robe': 'accent', 'metal': 'metal',
        # a modeled garment's color (authoring.COLORS); the names above are the scripted garments'
        'main': 'primary', 'second': 'secondary', 'accent': 'accent', 'leather': 'leather'}
# Carried garments: smoothing passes over both bodies in the surface transfer (mh.Transfer). After
# conversion the boot covers all 260 base foot vertices either way; 8 passes show less skin through
# (robe and viking, 7 families, 5 poses: 143 against 210 with 2 passes) and keep fewer triangles.
CARRY_SMOOTH = int(os.environ.get('CARRY_SMOOTH', '8'))
# Quaternius' Universal Animation Library (CC0) clips, read into arrays by the S2 spike (research
# 2026-12-12-character-design, spikes/s2_retarget)
UAL = os.path.join(HERE, 'data', 'ual1_clips.npz')
# The runtime's own poses (tools/pose_bake.gd, run on an export of this base): when given, enclosure and
# pose clearance use them in place of the Python bank (garment_convert.BakedPoses; a stale bake raises).
POSE_BAKE = os.environ.get('POSE_BAKE', '')


def pose_bank(base, fams):
    """The poses garments are fitted and hidden in: the bake when POSE_BAKE names one, else the bank."""
    if POSE_BAKE:
        return garment_convert.BakedPoses(base, fams, POSE_BAKE)
    return garment_convert.PoseBank(base, rt.Source(UAL), sorted({ual for ual, _ in CLIPS.values()}))


def quat(R):
    """Rotation matrix -> (x, y, z, w)."""
    m = R
    t = np.trace(m)
    if t > 0:
        s = np.sqrt(t + 1.0) * 2
        return np.array([(m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s, 0.25 * s])
    i = int(np.argmax(np.diag(m)))
    j, k = (i + 1) % 3, (i + 2) % 3
    s = np.sqrt(1.0 + m[i, i] - m[j, j] - m[k, k]) * 2
    q = np.zeros(4)
    q[i] = 0.25 * s
    q[j] = (m[j, i] + m[i, j]) / s
    q[k] = (m[k, i] + m[i, k]) / s
    q[3] = (m[k, j] - m[j, k]) / s
    return q


def tri_hide(drv, kit):
    """Driver triangles the accents replace: the whole head and hand regions (the spike Kit's rule). The
    driver's own face sits lower than the accent head (its nose tip at the head joint, the accent's 5.5 cm
    above), so keeping any of it shows a second nose and chin; the neck plug closes the gap instead."""
    return kit.hide


# The neck plug, in the neutral frame relative to the head joint: an ellipsoid from inside the neck tube up
# into the accent head (whose bottom is 2.7 cm under the joint). The driver's neck measures x +-0.055 and
# z -0.068..0.038 (center -0.015) and ends about 4 cm under the joint at the back; the hidden head region
# reaches 8.8 cm under it at the jaw. Upper vertices follow the head, lower the neck, blended between.
# Centered low (7 cm under the joint) so it is full width where the neck tube ends (8.8 cm under it at
# the jaw): a plug thinner than the tube left a ring the ground showed through.
NECK_CENTER = np.array([0.0, -0.070, -0.008])
NECK_RADII = (0.056, 0.090, 0.050)
# Head weight 0 below, 1 above (meters under the joint), for the carried shape and the skin alike. The
# blend sits inside the neck tube (which ends 8.8 cm under the joint): a short-necked family's neck map
# pulls the blended band down and in, and a band at -0.07..-0.02 pinched the plug right under the head,
# opening a gap there on Storybook (neck 0.55) and Hulking (0.4).
NECK_BLEND = (-0.12, -0.07)


def neck_plug(drv):
    """(V, F, head weight per vertex) for the plug, carried by 'head' and 'neck_01'."""
    h = drv.H[drv.index['head']]
    V, F = geom.ellipsoid(h + NECK_CENTER, np.eye(3), NECK_RADII, 16, 12)
    w = np.clip((V[:, 1] - h[1] - NECK_BLEND[0]) / (NECK_BLEND[1] - NECK_BLEND[0]), 0, 1)
    return V, F, w * w * (3 - 2 * w)


def convert(P, F, layer, opts, base, fams, poses):
    """One modeled garment: a rigid piece as modeled (garment_convert.rigid_piece), else cloth."""
    if opts.get('rigid'):
        return garment_convert.rigid_piece(P, F, base, fams, opts.get('bone'))
    # a sheet given thickness, to its outer sheet: modeled garments only (the store boots' lining is meant)
    n = len(F)
    P, F, k = garment_convert.one_sheet(P, F, base.V, base.F)
    if k:
        print(f'  thickness applied: {k} two-sheet piece(s) cut to the outer sheet, {n} -> {len(F)} triangles')
    F, k = garment_convert.turn_pieces(P, F, base.V, base.F)
    if k:
        print(f'  {k} piece(s) modeled facing the skin turned out')
    return garment_convert.convert_garment(P, F, layer, base, fams, poses=poses, hang=float(opts.get('hang') or 0.0))


def write_base(put, key, cv):
    """A garment's arrays on the test base (put(name, array, dtype) writes one). A rigid piece: its vertices
    as modeled (neutral frame) and faces, carried at runtime by its record's bone."""
    if getattr(cv, 'rigid', False):
        put(key + '_rV', cv.P, '<f4'); put(key + '_rF', cv.F, '<i4')
        return
    put(key + '_bF', cv.F, '<i4')
    put(key + '_btri', cv.tri, '<i4'); put(key + '_bbary', cv.bary, '<f4'); put(key + '_boff', cv.off, '<f4')
    put(key + '_bbi', cv.bi, '<i4'); put(key + '_bbw', cv.bw, '<f4')
    put(key + '_bvis', cv.vis, '<u2')
    if len(getattr(cv, 'push', ())):
        put(key + '_bpush', cv.push, '<i4')
    for fam, c in cv.corr.items():
        put(f'{key}_bcorr_{fam}', c, '<f4')


def read_base(folder, g, files) -> 'garment_convert.Converted':
    """write_base's arrays back (an installed garment, for live.py's watcher)."""
    def get(name):
        f = files[name]
        return np.fromfile(os.path.join(folder, name + '.bin'), f['dtype']).reshape(f['shape'])
    key = g['key']
    if g.get('rigid'):
        return garment_convert.RigidPiece(get(key + '_rV').astype(np.float64), get(key + '_rF').astype(np.int64),
                                          g['bone'], {})
    corr = {fam: get(n).astype(np.float64) for fam, n in g.get('correctives', {}).items()}
    cv = garment_convert.Converted(get(key + '_bF').astype(np.int64), get(key + '_btri').astype(np.int64),
                                     get(key + '_bbary').astype(np.float64), get(key + '_boff').astype(np.float64),
                                     get(key + '_bbi').astype(np.int64), get(key + '_bbw').astype(np.float64),
                                     get(key + '_bvis').astype(np.uint32), {}, corr)
    cv.hang = bool(g.get('hang'))
    if 'push' in g:
        cv.push = get(g['push']).astype(np.int64)
    return cv


def stamp(name, path=None) -> str:
    """A garment file's content hash (the index's source_stamp: live.py's watcher converts a file anew when
    it no longer matches). The file is the drop folder's of that name unless a path is given."""
    import hashlib
    return hashlib.sha1(open(path or os.path.join(authoring.GARMENTS, name), 'rb').read()).hexdigest()


def record(name, source, role, layer, key, cv, fits=None, src_stamp=None) -> dict:
    """A base-only garment's index entry (a rigid piece's names its bone and has no correctives)."""
    g = {'name': name, 'source': source, 'slot': SLOT[role], 'layer': layer, 'key': key, 'base_only': True}
    if getattr(cv, 'rigid', False):
        g['rigid'], g['bone'] = True, cv.bone
    else:
        g['correctives'] = {f: f'{key}_bcorr_{f}' for f in cv.corr}
        if getattr(cv, 'hang', False):
            g['hang'] = True  # the figure pushes it off the limbs (DriverSliceFigure, limb push)
        elif len(getattr(cv, 'push', ())):
            g['push'] = key + '_bpush'  # these vertices only (a skirt's drape)
    if src_stamp is not None:
        g['source_stamp'] = src_stamp
        g['outfits_declared'] = list(fits or [])
    return g


def join_outfits(out_fits, name, fits):
    """Puts garment `name` in each outfit its 'outfits' property names ('name', or 'name:other' to start that
    outfit as a copy of outfit other)."""
    for fit in fits:
        fit, _, like = fit.partition(':')
        if like and fit not in out_fits and like not in out_fits:
            print(f"  warning: {name}: outfit '{fit}' is to start as a copy of '{like}', which is no outfit "
                  f"(there are {', '.join(sorted(out_fits))}): it starts empty")
        out_fits.setdefault(fit, [n for n in out_fits.get(like, []) if n != name] if like else [])
        if name not in out_fits[fit]:
            out_fits[fit].append(name)


def join_declared(out_fits, decls):
    """join_outfits for every (garment name, its 'outfits' entries) in `decls`, in an order that does not
    hang on the drop folder's: plain memberships first, then each copy ('name:other') once no copy into
    other is still to come. Joined in file order, a cloak declaring 'cloak:kirtle' in cloak.blend found no
    outfit kirtle, declared later in kirtle.blend, and started empty (2026-12-16)."""
    for name, fits in decls:
        join_outfits(out_fits, name, [f for f in fits if ':' not in f])
    todo = [(name, f) for name, fits in decls for f in fits if ':' in f]
    while todo:
        ready = [t for t in todo if not any(u[1].partition(':')[0] == t[1].partition(':')[2] for u in todo)]
        name, fit = (ready or todo)[0]  # a cycle of copies: the first in file order
        join_outfits(out_fits, name, [fit])
        todo.remove((name, fit))


def layer_pairs(put, garments, converted, out_fits, base, fams, poses, involving=None):
    """Garment under garment, for each pair worn together in some outfit (only pairs with a garment named in
    `involving`, when given): per face of the inner one, the views out of it the outer one blocks, the body
    blocking too (garment_convert.visibility_mask); the runtime hides an inner face every view of which the
    outfit's outer garments block, as it hides the skin. And the outer one's rise over the inner one where
    that shows (garment_convert.lift_over). Fills each garment's 'under' and 'over'."""
    by_name = {g['name']: g for g in garments}
    for names in out_fits.values():
        for gi in names:
            for hi in names:
                g, h = by_name[gi], by_name[hi]
                if g is h or h['key'] in g['under'] or g['key'] in h['under'] or h['layer'] < g['layer']:
                    continue
                if g.get('rigid') or h.get('rigid'):
                    continue  # a rigid piece neither hides nor lifts cloth: it is modeled clear of it
                if involving is not None and gi not in involving and hi not in involving:
                    continue
                cv_g, cv_h = converted[g['key']], converted[h['key']]
                if h['layer'] == g['layer']:
                    # same declared layer: which is outer is read off their rest shapes
                    if not garment_convert.outer_of(cv_g, cv_h, base.F):
                        continue
                    print(f"  {h['name']} is worn over {g['name']} (same layer, standing farther off the skin)")
                Pg = {f: cv_g.on(Vf, base.F, f) for f, Vf in fams.items()}
                blockers = {f: (np.concatenate([cv_h.on(Vf, base.F, f), Vf]),
                                np.concatenate([cv_h.F, base.F + len(cv_h.off)])) for f, Vf in fams.items()}
                mask = garment_convert.visibility_all(Pg, cv_g.F, blockers)
                mask &= garment_convert.visibility_all(
                    {it[1]: poses.garment(it, cv_g) for it in poses.items}, cv_g.F,
                    {it[1]: (np.concatenate([poses.garment(it, cv_h), poses.body(it)]),
                             np.concatenate([cv_h.F, base.F + len(cv_h.off)])) for it in poses.items})
                name = f"{g['key']}_under_{h['key']}"
                put(name, mask, '<u2')
                g['under'][h['key']] = name
                hidden = int((mask == (1 << garment_convert.VIEW_DIRS) - 1).sum())
                print(f"  {g['name']} under {h['name']}: {hidden} of {len(mask)} faces enclosed")
                lift, rep = garment_convert.lift_over(cv_h, cv_g, mask, base, fams)
                name = f"{h['key']}_over_{g['key']}"
                put(name, lift, '<f4')
                h['over'][g['key']] = name
                h.setdefault('lift_left', {})[g['name']] = rep['after']
                print(f"  {h['name']} over {g['name']}: lift max {lift.max():.3f} m, "
                      f"pushes {rep['before']} -> {rep['after']}")


# A garment's own sheets (2026-12-13): store garments are often authored with layers of one mesh passing
# through each other (the monk robe's folded hood, cuffs, front overlap and belt), drawn by flat shading as
# jagged edges. No pass of the converter's repairs that without making something else worse (four tried,
# garment_convert.self_crossings), so each garment's crossing face pairs at rest are reported for its author
# to fix at the source: the index's self_crossings, and build_slice.py's summary.
def crossings(g, cv, base):
    g['self_crossings'] = len(garment_convert.self_crossings(cv.rest(base), cv.F))
    print(f"  {g['name']} crosses itself in {g['self_crossings']} face pairs of {len(cv.F)}")


def write_test_base(put, tb: dict, made_on: str) -> dict:
    """The base's arrays (put(name, array, dtype) writes one) and its index entry, test_base. The base
    (base_mesh.load): the scripted test base (test_body.py: body faces it keeps, its head and hands as extra
    vertices numbered after the visible body's, bound to the driver per head style), or an author's base
    file (no visible body vertices drawn, the whole skin bound to the visible body: 'host'); features, and
    the contact proxies it ships. made_on: base_mesh.stamp of its file."""
    put('tb_keep', tb['body_keep'].astype(np.uint8), 'u1')
    put('tb_F', tb['F_extra'], '<i4')
    for st, d in tb['styles'].items():
        for f in ('tri', 'bary', 'off', 'bi', 'bw'):
            put(f'tb_{st}_{f}', d[f], '<i4' if f in ('tri', 'bi') else '<f4')
    tb_feats = []
    for k, d in enumerate(tb['features']):
        key = f'tbf{k}'
        # a feature bound to the driver (the scripted base's) or to the base's own surface (on_base:
        # the runtime's garment-on-base arrays, _b*)
        b = '_b' if d.get('on_base') else '_'
        for f in ('tri', 'bary', 'off', 'bi', 'bw', 'F'):
            put(f'{key}{b}{f}', d[f], '<i4' if f in ('tri', 'bi', 'F') else '<f4')
        rec = {'name': d['name'], 'slot': SLOT.get(d['role'], 'skin'), 'key': key}
        if d['style']:
            rec['style'] = d['style']
        if d.get('on_base'):
            rec['on_base'] = True
        tb_feats.append(rec)
    test_base = {'n_vis': int(tb['n_vis']), 'styles': list(tb['styles']), 'features': tb_feats,
                 'proxies': tb['proxies'], 'view_dirs': garment_convert.VIEW_DIRS}
    if tb['host'] != 'driver':
        test_base['host'], test_base['source'] = tb['host'], tb['source']
        test_base['base_stamp'] = made_on
    return test_base


def carry_store(kit, base) -> None:
    """The store garments (kit.assets) carried onto the base: MakeHuman's body fitted onto it two-way
    (register.py, cached by its inputs), starting from the S4 fit onto the driver."""
    mhb = mh.Base()
    bv = mhb.body_verts
    remap = -np.ones(len(mhb.V), np.int64)
    remap[bv] = np.arange(len(bv))
    Xreg = np.load(outfits.REG)['V']
    Xreg[bv] = register.cached('makehuman', Xreg[bv], remap[mhb.Fbody], base.V, base.F)
    kit.carry(Xreg, CARRY_SMOOTH)


def store_garment(put, key, gname, a, base, fams, poses) -> tuple:
    """A store garment (a kit.assets entry after carry_store): its driver binding and its conversion onto the
    base by the base-targeted converter (garment_convert.py: no per-asset numbers but the layer). Returns
    (index entry, converted)."""
    put(key + '_tri', a.bind.tri, '<i4'); put(key + '_bary', a.bind.bary, '<f4'); put(key + '_off', a.bind.off, '<f4')
    put(key + '_F', a.F, '<i4'); put(key + '_cover', a.cover.astype(np.uint8), 'u1')
    gi = np.argsort(-a.W, 1)[:, :4]
    gw = np.take_along_axis(a.W, gi, 1)
    put(key + '_bi', gi, '<i4'); put(key + '_bw', gw / gw.sum(1, keepdims=True), '<f4')
    print(gname)
    cv = garment_convert.convert_garment(a.src[0], a.src[1], a.layer, base, fams, poses=poses)
    write_base(put, key, cv)
    rec = {'name': gname.split('_')[-1], 'source': gname, 'slot': SLOT[a.role], 'layer': a.layer, 'key': key,
           'correctives': {f: f'{key}_bcorr_{f}' for f in cv.corr}}
    if len(cv.push):
        rec['push'] = key + '_bpush'  # these vertices pushed off the limbs (a skirt's drape)
    return rec, cv


def store_trim(put, key, gname, a, base, fams, poses) -> tuple:
    """A store garment's trim (lib/trims.py: the pieces its texture colors unlike its cloth, a robe's cord)
    as a garment of its own, one layer over the cloth, in the leather slot. Named for its garment with
    ' trim'; `trim_of` names the store garment it is cut from. Returns (index entry, converted)."""
    name = gname.split('_')[-1] + ' trim'
    print(name)
    cv = garment_convert.convert_garment(a.trim[0], a.trim[1], a.layer + 1, base, fams, poses=poses)
    write_base(put, key, cv)
    rec = record(name, gname, 'leather', a.layer + 1, key, cv)
    rec['trim_of'] = gname
    return rec, cv


def setup(base_path: str | None = base_mesh.ACTIVE):
    """What every garment's conversion shares: the driver, the kit (no garments), the test base, the base on
    every family, and the pose bank. base_path: a base file, None for the scripted base, default the one the
    build uses (base_mesh.load)."""
    drv = cd.Driver()
    kit = outfits.Kit(drv, garments=False)
    return (drv, kit) + on_base(drv, kit, base_mesh.load(drv, kit, base_path))


def on_base(drv, kit, tb: dict) -> tuple:
    """(tb, the base mesh, the base on every family, the pose bank) for a base dict (base_mesh.load)."""
    base = garment_convert.BaseMesh(drv, kit, tb)
    fams = {'Neutral': base.V}
    for name in cd.FAMILIES:
        fams[name] = base.family(name)
    return tb, base, fams, pose_bank(base, fams)


def main(out):
    os.makedirs(out, exist_ok=True)
    files = {}

    def put(name, arr, dtype):
        a = np.ascontiguousarray(np.asarray(arr, dtype=dtype))
        a.tofile(os.path.join(out, name + '.bin'))
        files[name] = {'dtype': np.dtype(dtype).name, 'shape': list(a.shape)}

    drv = cd.Driver()
    kit = outfits.Kit(drv, garments=False)
    nb = len(drv.bones)
    regions = sorted(set(drv.regions))
    W = cd.dense_weights(drv)
    dom = np.argmax(W, 1)

    put('drv_V', drv.V, '<f4'); put('drv_F', drv.F, '<i4'); put('drv_H', drv.H, '<f4'); put('drv_T', drv.T, '<f4')
    put('drv_wi', drv.wi, '<i4'); put('drv_ww', drv.ww, '<f4')
    put('drv_dom_region', [regions.index(drv.regions[j]) for j in dom], '<i4')
    put('drv_tri_hide', tri_hide(drv, kit).astype(np.uint8), 'u1')

    L = geom.laplacian(drv.F, len(drv.V), 0.5)
    put('lap_r', L.r, '<i4'); put('lap_c', L.c, '<i4'); put('lap_v', L.v, '<f4')
    put('op_r', kit.OP.r, '<i4'); put('op_c', kit.OP.c, '<i4'); put('op_v', kit.OP.v, '<f4')
    put('body_F', kit.F1, '<i4'); put('body_parent', kit.parent, '<i4')
    bi = np.argsort(-kit.W1, 1)[:, :4]
    bw = np.take_along_axis(kit.W1, bi, 1)
    put('body_bi', bi, '<i4'); put('body_bw', bw / bw.sum(1, keepdims=True), '<f4')

    # Accents: the Kit's parts (round head, mittens), the head parts tagged with their style, plus the
    # long and square heads (accents.head_parts) for the swap test. A recipe's head_style picks one set.
    accents = []
    for k, (name, role, bone, V, F) in enumerate(kit.acc):
        put(f'acc{k}_V', V, '<f4'); put(f'acc{k}_F', F, '<i4')
        rec = {'name': name, 'slot': SLOT[role], 'bone': bone, 'key': f'acc{k}'}
        if bone == 'head':
            rec['style'] = 'round'
        accents.append(rec)
    for style in ('long', 'square'):
        for k, (name, role, bone, V, F) in enumerate(accents_lib.head_parts(drv, style)):
            key = f'acc_{style}{k}'
            put(key + '_V', V, '<f4'); put(key + '_F', F, '<i4')
            accents.append({'name': name, 'slot': SLOT[role], 'bone': bone, 'key': key, 'style': style})
    V, F, w = neck_plug(drv)
    put('neck_V', V, '<f4'); put('neck_F', F, '<i4'); put('neck_w', w, '<f4')
    accents.append({'name': 'neck', 'slot': 'skin', 'bone': 'head', 'bone2': 'neck_01', 'key': 'neck'})

    tb = base_mesh.load(drv, kit)
    test_base = write_test_base(put, tb, base_mesh.stamp())

    # Garments bound to the test base too (recipe garment_bind "base"): the rest surface the runtime draws for
    # the round head (the kept body faces, then the extra faces, in its order), each garment pushed out of it
    # and bound to its triangles, weights blended from its corners' (the smoothed seam weights included).
    base = garment_convert.BaseMesh(drv, kit, tb)
    fams = {'Neutral': base.V}
    for name in cd.FAMILIES:
        fams[name] = base.family(name)

    carry_store(kit, base)
    # Enclosure is measured in the clips' poses too (the runtime's, POSE_BAKE, else the Python bank).
    poses = pose_bank(base, fams)
    print(f'pose bank: {len(poses.items)} poses' + (f' baked ({POSE_BAKE})' if POSE_BAKE else ''))

    converted = {}

    def put_base(key, cv):
        write_base(put, key, cv)
        converted[key] = cv

    garments = []
    for gname, a in kit.assets.items():
        rec, cv = store_garment(put, f'gar{len(garments)}', gname, a, base, fams, poses)
        converted[rec['key']] = cv
        garments.append(rec)
        if getattr(a, 'trim', None) is not None:
            rec, cv = store_trim(put, f'gar{len(garments)}', gname, a, base, fams, poses)
            converted[rec['key']] = cv
            garments.append(rec)

    # Garments authored on the base (authored.py): base arrays only, drawn on the test base alone.
    # A store garment's trim is worn wherever the garment is.
    out_fits = {k: [x.split('_')[-1] for x in v] + [g['name'] for g in garments if g.get('trim_of') in v]
                for k, v in outfits.OUTFITS.items()}
    out_fits.update({k: list(v) for k, v in authored.OUTFITS.items()})
    for name, role, layer, P, Fg in authored.garments(base):
        key = f'gar{len(garments)}'
        print(name, '(authored on the base)')
        cv = garment_convert.convert_garment(P, Fg, layer, base, fams, poses=poses)
        put_base(key, cv)
        garments.append(record(name, 'authored on the test base', role, layer, key, cv))
    # Garments modeled by hand on the base (authoring.py: the template, the drop folder), read as they are.
    decls = []
    for name, role, layer, P, Fg, fits, path, opts in authoring.load_garments():
        if any(g['name'] == name for g in garments):
            # outfits list garments by name: a second 'tunic' (2026-12-16) silently shared the viking's
            raise ValueError(f"{path}: garment '{name}' has the name of another garment in the slice")
        key = f'gar{len(garments)}'
        print(name, f'(modeled on the base: {path})')
        cv = convert(P, Fg, layer, opts, base, fams, poses)
        put_base(key, cv)
        garments.append(record(name, path, role, layer, key, cv, fits, stamp(path)))
        decls.append((name, fits))
    join_declared(out_fits, decls)

    for g in garments:
        g['under'] = {}
        g['over'] = {}
    layer_pairs(put, garments, converted, out_fits, base, fams, poses)
    for g in garments:
        crossings(g, converted[g['key']], base)

    src = rt.Source(UAL)
    smap = [src.src_index(b if b != 'Root' else 'root') for b in drv.bones]
    src_dir = np.zeros((nb, 3))
    src_head = np.zeros((nb, 3))
    for i, s in enumerate(smap):
        if s is not None:
            src_dir[i] = rt.C @ src.rest_rot[s][:, 1]
            src_head[i] = rt.C @ src.rest[s][:3, 3]
    put('src_dir', src_dir, '<f4')
    put('src_head', src_head, '<f4')  # the runtime's finger joint frames (retarget.joint_maps)
    clips = {}
    p = src.idx['pelvis']
    for token_name, (ual, hold) in CLIPS.items():
        frames = src.clips[ual]
        if hold:
            frames = frames[-1:]
        Q = np.full((len(frames), nb, 4), -1.0)
        T = np.zeros((len(frames), 3))
        for t, Wt in enumerate(frames):
            for i, s in enumerate(smap):
                if s is None:
                    continue
                delta = rt.ortho(Wt[s][:3, :3]) @ src.rest_rot[s].T
                Q[t, i] = quat(rt.C @ delta @ rt.C.T)
            T[t] = rt.C @ (Wt[p][:3, 3] - src.rest[p][:3, 3])
        key = 'clip_' + token_name
        put(key + '_q', Q, '<f4'); put(key + '_t', T, '<f4')
        clips[token_name] = {'source': ual, 'frames': len(frames), 'fps': 24, 'loop': ual.endswith('Loop') or ual == 'Sword_Idle',
                             'key': key}

    index = {
        'format': 'driver-slice 1', 'frame': 'meters, Y up, +Z front, +X the figure\'s left, floor y = 0',
        'bones': drv.bones, 'parents': drv.parents, 'groups': [cd.group_of(b) for b in drv.bones],
        'regions': regions, 'bone_regions': list(drv.regions), 'families': cd.FAMILIES, 'neutral': {k: v for k, v in cd.NEUTRAL.items() if k != 'height'},
        'neutral_height': float(np.ptp(drv.V[:, 1])),
        'smooth_passes': garment_convert.SMOOTH_PASSES, 'fit_mu': garment_convert.FIT_MU,
        'src_pelvis_height': src.pelvis_height(),
        'chain_roots': list(rt.Retarget.CHAIN_ROOTS),
        'accents': accents, 'garments': garments, 'test_base': test_base, 'outfits': out_fits,
        'clips': clips, 'files': files,
        'licenses': {'driver': 'Anny (Apache-2.0), MakeHuman-derived', 'garments': 'MakeHuman community assets, CC0',
                     'clips': 'Quaternius Universal Animation Library, CC0'},
    }
    json.dump(index, open(os.path.join(out, 'slice.json'), 'w'), indent=1)
    print('exported', len(files), 'arrays to', out)


if __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1])
