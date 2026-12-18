"""The base mesh the garments target: an author's base file when there is one, else the scripted test base
(test_body.py). Both come out as the same dict (load), which export_slice, the watcher and the template use.

    blender -b --factory-startup --python base_mesh.py -- check [<base .blend>] [--gap <out .npz>]
    blender -b --factory-startup --python base_mesh.py -- write-scripted <out .blend>
    blender -b --factory-startup --python base_mesh.py -- write-anny <out .blend>

`check` reads a base file (default BASE_FILE) and prints what the build would make of it and every way it
breaks the contract below; `--gap` also saves each skin vertex's distance off the driver body (the add-on's
heatmap). `write-scripted` saves the scripted test base in the base file format, a working example to start
from (and the build's own round trip: the file reproduces the scripted base). `write-anny` saves Anny's
full-resolution neutral body (data/anny_full.npz, mostly quads) with no head styles or features: the
driver's own body, a start for modeling a base by hand. Both write the visible driver body into the
collection 'reference' (locked, wire), which the build does not read: what the skin is measured against.

The base file (BASE_FILE, tools/character_pipeline/base/base.blend): Blender's frame (meters, Z up, the
figure facing -Y, feet on the floor), the neutral body at rest over the driver, as the template shows it.
- Mesh object 'base' in a collection 'base': the skin. One mesh for the whole body, head and hands
  included; where a part (a head style) differs, it is a shape key of this mesh, so every style shares the
  topology and its seams. Modifiers and transforms are applied as they show in the viewport.
- Its shape keys named 'style:<name>' are the head styles (a recipe's head_style). The basis is the style
  named by the object's custom property 'style' (default 'round'). Other shape keys (the template's family
  keys, an artist's own) are ignored.
- Every other mesh object in the collection is a feature drawn on the skin: eyes, brows, ears, hair, a
  thumb. Custom property 'color' (skin, hair or eye; default skin) picks its palette slot, and 'style'
  (optional) the head style it belongs to. It is bound to the skin's own surface, so it moves with the
  face it sits on.
Nothing else is asked: no weights, no regions, no proxies. The build binds each skin vertex to the visible
driver body (the nearest point whose surface faces the same way), takes its weights from there, and fits the
contact proxies (head, fists) to the skin around the head and hand bones.
"""
from __future__ import annotations

import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, 'lib'))
sys.path.insert(0, HERE)
import numpy as np  # noqa: E402
import cd  # noqa: E402
import geom  # noqa: E402

BASE_FILE = os.path.join(HERE, 'base', 'base.blend')
ANNY_FULL = os.path.join(HERE, 'data', 'anny_full.npz')  # write-anny's body (anny_full.py)
# A base file's reference: the visible driver body the skin binds to and is measured against, locked and
# drawn as wire, in a collection the build never reads (read_blend takes the collection 'base' only).
REF_COLLECTION = 'reference'
REF_OBJECT = 'driver'
FEATURE_COLORS = ('skin', 'hair', 'eye')  # export_slice.SLOT names each one's palette slot
STYLE_PREFIX = 'style:'
DEFAULT_STYLE = 'round'  # the style a recipe without head_style draws (the runtime's default too)
# A vertex binds to the nearest point of the visible body whose surface faces within this of its own normal
# (cosine), searched out to this far past the nearest point: skin on the inside of an arm takes the arm,
# not the trunk beside it.
FACING_MIN = 0.2
FACING_REACH = 0.03
# Skin keeps the visible body's weights where it maps onto it smoothly; where an edge's two ends land on it
# more than JUMP times farther apart over its surface than straight (jumps), and JUMP_RINGS rings round
# that, its weights are smoothed this many passes over the skin (the scripted base's head and hands:
# test_body.test_base, 10 passes)
JUMP = 2.5
JUMP_RINGS = 1
SMOOTH_PASSES = 10
# Contract limits (check): how far the skin may stand off the visible driver body, and the head proxy's
# depth shrink (test_body.head_proxy: a jaw narrower than the cranium).
FAR_WARN = 0.06
FAR_ERROR = 0.15
HEAD_PROXY_DEPTH = 0.92


def active_file() -> str | None:
    """The base file the build uses, or None for the scripted test base. BASE_FILE in the environment
    names another one; an empty value forces the scripted base."""
    path = os.environ.get('BASE_FILE', BASE_FILE)
    return path if path and os.path.exists(path) else None


ACTIVE = 'active'  # load's and stamp's default: the base the build uses (active_file); None is the scripted one


def stamp(path: str | None = ACTIVE) -> str:
    """Which base an export was made on: the base file's content hash, or 'scripted'. Garments converted on
    one base do not fit another (live_watch refits start data made on another base)."""
    path = active_file() if path == ACTIVE else path
    if path is None:
        return 'scripted'
    import hashlib
    return hashlib.sha1(open(path, 'rb').read()).hexdigest()


def load(drv: cd.Driver, kit, path: str | None = ACTIVE, log=print) -> dict:
    """The base as export_slice writes it (test_body.test_base's dict, plus 'host' and 'source'). path: a
    base file, None for the scripted base, default the one the build uses. Raises ValueError on a file
    that breaks the contract."""
    path = active_file() if path == ACTIVE else path
    if path is None:
        import test_body
        tb = test_body.test_base(drv, kit.F1, kit.OP)
        tb['host'], tb['source'] = 'driver', 'scripted'
        return tb
    raw = read_blend(path)
    issues = check(drv, kit, raw)
    for level, msg in issues:
        log(f'  base {level}: {msg}')
    if any(level == 'error' for level, _ in issues):
        raise ValueError(f'{path}: the base file breaks the contract (errors above)')
    tb = from_raw(drv, kit, raw)
    tb['source'] = os.path.basename(path)
    return tb


# ---------------------------------------------------------------- the file

def read_blend(path: str) -> dict:
    """{'V', 'F', 'styles': {name: V}, 'basis': name, 'features': [(name, color, style, V, F)]}, kit frame."""
    import bpy
    with bpy.data.libraries.load(path, link=False) as (src, dst):
        dst.collections = [c for c in src.collections if c == 'base']
    if not dst.collections or dst.collections[0] is None:
        raise ValueError(f"{path}: no collection 'base'")
    coll = dst.collections[0]
    try:
        bpy.context.scene.collection.children.link(coll)
        bpy.context.view_layer.update()
        skin = coll.all_objects.get('base')
        if skin is None or skin.type != 'MESH':
            raise ValueError(f"{path}: no mesh object 'base' in collection 'base'")
        raw = {'basis': str(skin.get('style', DEFAULT_STYLE)), 'features': []}
        keys = skin.data.shape_keys
        style_keys = [k for k in (keys.key_blocks if keys else []) if k.name.startswith(STYLE_PREFIX)]
        # the skin as it shows with every shape key off, then each style key on alone
        saved = {k.name: k.value for k in (keys.key_blocks if keys else [])}
        for k in (keys.key_blocks if keys else []):
            k.value = 0.0
        raw['V'], raw['F'] = _evaluated(skin)
        raw['styles'] = {raw['basis']: raw['V']}
        for k in style_keys:
            k.value = 1.0
            V, F = _evaluated(skin)
            k.value = 0.0
            if len(V) != len(raw['V']) or not np.array_equal(F, raw['F']):
                raise ValueError(f"{path}: style key '{k.name}' changes the topology (a modifier that "
                                 'depends on the shape?)')
            raw['styles'][k.name[len(STYLE_PREFIX):]] = V
        for name, v in saved.items():
            keys.key_blocks[name].value = v
        for ob in coll.all_objects:
            if ob is skin or ob.type != 'MESH':
                continue
            V, F = _evaluated(ob)
            raw['features'].append((ob.name, str(ob.get('color', 'skin')), str(ob.get('style', '')) or None,
                                    V, F))
        raw['V'] = raw['styles'][raw['basis']]
        return raw
    finally:
        for ob in list(coll.all_objects):
            bpy.data.objects.remove(ob)
        bpy.data.collections.remove(coll)
        bpy.data.orphans_purge(do_recursive=True)


def _evaluated(ob) -> tuple:
    """(V kit frame, F triangles) of a mesh object as it shows, unused vertices dropped."""
    import bpy
    from authoring import to_kit
    bpy.context.view_layer.update()
    dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg)
    me = ev.to_mesh()
    me.calc_loop_triangles()
    V = np.zeros(len(me.vertices) * 3)
    me.vertices.foreach_get('co', V)
    V = V.reshape(-1, 3)
    M = np.array(ob.matrix_world)
    V = V @ M[:3, :3].T + M[:3, 3]
    F = np.zeros(len(me.loop_triangles) * 3, np.int64)
    me.loop_triangles.foreach_get('vertices', F)
    F = F.reshape(-1, 3)
    ev.to_mesh_clear()
    used = np.unique(F)
    remap = np.full(len(V), -1, np.int64)
    remap[used] = np.arange(len(used))
    return to_kit(V[used]), remap[F]


def visible_body(drv: cd.Driver, kit) -> tuple:
    """(V, F) of the visible driver body, kit frame: the surface every skin vertex binds to (HostBinding)."""
    return kit.OP(drv.V), kit.F1


def add_reference(bpy, V: np.ndarray, F: np.ndarray) -> None:
    """The reference collection with the visible driver body (kit frame V, F), replacing one there is:
    unselectable, drawn as wire, not rendered."""
    from authoring import to_blender
    old = bpy.data.collections.get(REF_COLLECTION)
    if old is not None:
        for ob in list(old.all_objects):
            bpy.data.objects.remove(ob)
        bpy.data.collections.remove(old)
    cr = bpy.data.collections.new(REF_COLLECTION)
    bpy.context.scene.collection.children.link(cr)
    me = bpy.data.meshes.new(REF_OBJECT)
    me.from_pydata([tuple(v) for v in to_blender(V)], [], [tuple(int(i) for i in f) for f in F])
    me.update()
    ob = bpy.data.objects.new(REF_OBJECT, me)
    cr.objects.link(ob)
    ob.display_type = 'WIRE'
    ob.hide_select = True
    ob.hide_render = True


def write_blend(path: str, raw: dict, ref: tuple | None = None) -> None:
    """A base file from raw (read_blend's dict; its faces may be polygons): what write-scripted and
    write-anny save. ref: (V, F) of the visible driver body, saved as the file's reference."""
    import bpy
    from authoring import to_blender
    bpy.ops.wm.read_factory_settings(use_empty=True)
    sc = bpy.context.scene
    sc.unit_settings.system = 'METRIC'
    cb = bpy.data.collections.new('base')
    sc.collection.children.link(cb)
    if ref is not None:
        add_reference(bpy, *ref)

    def obj(name, V, F):
        me = bpy.data.meshes.new(name)
        me.from_pydata([tuple(v) for v in to_blender(V)], [], [tuple(int(i) for i in f) for f in F])
        me.update()
        ob = bpy.data.objects.new(name, me)
        cb.objects.link(ob)
        return ob
    skin = obj('base', raw['V'], raw['F'])
    skin['style'] = raw['basis']
    skin.shape_key_add(name='Basis')
    for st, V in raw['styles'].items():
        if st == raw['basis']:
            continue
        k = skin.shape_key_add(name=STYLE_PREFIX + st)
        k.data.foreach_set('co', to_blender(V).ravel())
        k.value = 0.0
    for name, color, style, V, F in raw['features']:
        ob = obj(name, V, F)
        ob['color'] = color
        if style:
            ob['style'] = style
    t = bpy.data.texts.new('README')
    t.write(__doc__)
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=path)


def scripted_raw(drv: cd.Driver, kit) -> dict:
    """The scripted test base (test_body) as a base file's contents: its drawn vertices only, the features
    with their styles (thumbs too, as skin features)."""
    import test_body
    tb = test_body.test_base(drv, kit.F1, kit.OP)
    vis = kit.OP(drv.V)
    F = np.concatenate([kit.F1[tb['body_keep']], tb['F_extra']])
    styles = {}
    for st, d in tb['styles'].items():
        styles[st] = np.concatenate([vis, d['P']])
    used = np.unique(F)
    remap = np.full(len(vis) + len(tb['styles'][DEFAULT_STYLE]['P']), -1, np.int64)
    remap[used] = np.arange(len(used))
    raw = {'F': remap[F], 'styles': {st: V[used] for st, V in styles.items()}, 'basis': DEFAULT_STYLE}
    raw['V'] = raw['styles'][DEFAULT_STYLE]
    b = test_body.build(drv, kit.F1, kit.OP)
    feats = []
    for st in b['styles']:
        for name, role, V, Ff in test_body.features(drv, st, b['center_h']):
            feats.append((name, role, st, V, Ff))
    for name, role, V, Ff in test_body.thumbs(drv):
        feats.append((name, 'skin', None, V, Ff))
    raw['features'] = [(name if style is None else f'{name}.{style}', color, style, V, Ff)
                       for name, color, style, V, Ff in feats]
    return raw


def anny_raw(path: str = ANNY_FULL) -> dict:
    """Anny's full-resolution neutral body (anny_full.py) as a base file's contents: its quads kept, one
    head style (the default), no features. The driver's own body, so it binds as it is; the head and hands
    are Anny's realistic ones, for the artist to restyle."""
    d = np.load(path)
    V = d['V'].astype(np.float64)
    ends = np.cumsum(d['C'].astype(np.int64))
    F = [p.tolist() for p in np.split(d['P'].astype(np.int64), ends[:-1])]
    return {'V': V, 'F': F, 'styles': {DEFAULT_STYLE: V}, 'basis': DEFAULT_STYLE, 'features': []}


# ---------------------------------------------------------------- binding

class HostBinding:
    """Each point bound to the visible driver body (kit.OP of the driver, faces kit.F1): the nearest point
    whose face turns within FACING_MIN of the point's own normal, searched FACING_REACH past the nearest
    point; triangle, barycentrics and offset in the triangle's frame (cd.tri_frames), as cd.Binding."""

    def __init__(self, Vh: np.ndarray, Fh: np.ndarray, P: np.ndarray, N: np.ndarray):
        from mathutils.bvhtree import BVHTree
        from mathutils import Vector
        tree = BVHTree.FromPolygons([tuple(v) for v in Vh], [tuple(int(i) for i in f) for f in Fh])
        fr = cd.tri_frames(Vh, Fh)
        fn = fr[:, :, 2]
        self.tri = np.zeros(len(P), np.int64)
        self.bary = np.zeros((len(P), 3))
        self.off = np.zeros((len(P), 3))
        self.dist = np.zeros(len(P))
        self.turned = 0  # points that took a farther face than the nearest
        for i, (p, n) in enumerate(zip(P, N)):
            loc, _, fi, d = tree.find_nearest(Vector(p))
            if fn[fi] @ n < FACING_MIN:
                best = None
                for loc2, _, fj, d2 in tree.find_nearest_range(Vector(p), d + FACING_REACH):
                    if fn[fj] @ n >= FACING_MIN and (best is None or d2 < best[2]):
                        best = (loc2, fj, d2)
                if best is not None:
                    loc, fi, d = best
                    self.turned += 1
            loc = np.array(loc)
            self.tri[i] = fi
            self.bary[i] = cd.barycentric(loc, *Vh[Fh[fi]])
            self.off[i] = fr[fi].T @ (p - loc)
            self.dist[i] = d


def evaluate(Vh: np.ndarray, Fh: np.ndarray, tri, bary, off) -> np.ndarray:
    fr = cd.tri_frames(Vh, Fh)[tri]
    return np.einsum('nk,nka->na', bary, Vh[Fh[tri]]) + np.einsum('nab,nb->na', fr, off)


def _top4(W: np.ndarray) -> tuple:
    W = cd.top4(W)
    bi = np.argsort(-W, 1)[:, :4]
    bw = np.take_along_axis(W, bi, 1)
    return bi, bw / bw.sum(1, keepdims=True)


def _host_graph(Vh: np.ndarray, Fh: np.ndarray) -> list:
    """Per visible-body vertex, its (neighbor, edge length) pairs."""
    nb = [dict() for _ in range(len(Vh))]
    for f in Fh:
        for k in range(3):
            a, b = int(f[k]), int(f[(k + 1) % 3])
            d = float(np.linalg.norm(Vh[a] - Vh[b]))
            nb[a][b] = nb[b][a] = d
    return [list(n.items()) for n in nb]


def _surface_farther(graph, Vh, Fh, ta, pa, tb, pb, limit) -> bool:
    """Whether the way over the visible body from point pa (on triangle ta) to pb (on tb) is longer than
    `limit`: Dijkstra over its edges from ta's corners, stopped at the limit."""
    import heapq
    goal = {int(c) for c in Fh[tb]}
    best = {}
    heap = [(float(np.linalg.norm(pa - Vh[c])), int(c)) for c in Fh[ta]]
    heapq.heapify(heap)
    while heap:
        d, v = heapq.heappop(heap)
        if d > limit:
            return True
        if v in best:
            continue
        best[v] = d
        if v in goal and d + float(np.linalg.norm(Vh[v] - pb)) <= limit:
            return False
        for u, w in graph[v]:
            if u not in best:
                heapq.heappush(heap, (d + w, u))
    return True


def jumps(V: np.ndarray, F: np.ndarray, H: np.ndarray, tri: np.ndarray, Vh: np.ndarray,
          Fh: np.ndarray) -> np.ndarray:
    """Per skin vertex: whether an edge from it is bound to two points of the visible body (H, on triangles
    tri) that are far apart over that body's surface, more than JUMP times their distance (or the edge's
    length), grown JUMP_RINGS rings. That is where the nearest point leaps between separate surfaces: from
    finger to finger under a mitten, from arm to trunk in an armpit. Neighbors bound to triangles that
    touch are never apart; the straight distance alone cannot tell (fingers lie 1.5 to 2 cm apart, a
    mitten's edges are about 1 cm, and the visible body's own weights change by up to 0.54 across one edge
    in the fingers).
    The way is measured over the visible body's edges, from a corner of one triangle to a corner of the
    other, which is longer than the way over its surface by up to the longest edge of each: that much is
    allowed on top. Without it the measure depended on the skin's density: a skin with edges shorter than
    the visible body's (1.5 cm against its 2.5 cm median, 6 cm on the trunk) had 2568 of its 9168 vertices
    marked, all over the limbs and trunk, where the scripted base's 4013 had 108 (2026-12-15)."""
    E = np.unique(np.sort(np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]]), 1), axis=0)
    L = np.linalg.norm(V[E[:, 0]] - V[E[:, 1]], axis=1)
    Lh = np.linalg.norm(H[E[:, 0]] - H[E[:, 1]], axis=1)
    corners = [set(int(c) for c in f) for f in Fh]
    longest = np.linalg.norm(Vh[Fh] - Vh[np.roll(Fh, 1, 1)], axis=2).max(1)
    graph = None
    mark = np.zeros(len(V), bool)
    for (a, b), l, lh in zip(E, L, Lh):
        ta, tb = int(tri[a]), int(tri[b])
        if ta == tb or corners[ta] & corners[tb]:
            continue
        graph = graph or _host_graph(Vh, Fh)
        limit = JUMP * max(lh, l) + 0.005 + longest[ta] + longest[tb]
        if _surface_farther(graph, Vh, Fh, ta, H[a], tb, H[b], limit):
            mark[a] = mark[b] = True
    for _ in range(JUMP_RINGS):
        grow = mark.copy()
        grow[E[mark[E[:, 0]], 1]] = True
        grow[E[mark[E[:, 1]], 0]] = True
        mark = grow
    return mark


def _bound(drv, kit, V, F) -> dict:
    """One style's skin bound to the visible body. Its weights are the visible body's at the bound points,
    except where neighbors are bound far apart (jumps): there they are smoothed over the skin's own surface
    with the rest pinned (test_body.smooth_weights). A mitten over the driver's separate fingers otherwise
    takes one finger's bones here and the next finger's beside it (2026-12-15: half its vertices changed
    dominant bone), and tears when the fingers move. Smoothing every vertex standing more than 5 mm off the
    body instead blurred the joints of a base 1 cm thicker than the driver at the trunk (1930 of its 4013
    vertices; 128 are smoothed now, 108 on the scripted base): the habit's QA places at
    the thighs and pelvis, all families and poses, were 45 that way and 16 now (9 on the scripted base). One
    ring round the jumps, not two: two changed the weights of 26 forearm vertices past the wrists, and Toy in
    the authored outfit showed 10 holes in spell01, most on the left forearm (the scripted base 7, the
    budget 8); with one ring it is within the budget. (Those counts are from before jumps allowed for its
    corner-to-corner routing, which leaves 46 marked on the scripted base, all on the hands, and the QA
    over the budget unchanged.)"""
    import test_body
    vis = kit.OP(drv.V)
    hb = HostBinding(vis, kit.F1, V, geom.vertex_normals(V, F))
    W = np.zeros((len(V), len(drv.bones)))
    H = np.zeros((len(V), 3))
    for k in range(3):
        W += hb.bary[:, k:k + 1] * kit.W1[kit.F1[hb.tri, k]]
        H += hb.bary[:, k:k + 1] * vis[kit.F1[hb.tri, k]]
    loose = jumps(V, F, H, hb.tri, vis, kit.F1)
    W = test_body.smooth_weights(W, F, ~loose, passes=SMOOTH_PASSES)
    bi, bw = _top4(W)
    return dict(tri=hb.tri, bary=hb.bary, off=hb.off, bi=bi, bw=bw, P=V, dist=hb.dist, turned=hb.turned,
                loose=int(loose.sum()))


def _region_of(drv, bi) -> np.ndarray:
    return np.array([drv.regions[j] for j in bi[:, 0]])


def proxies(drv, styles: dict) -> dict:
    """Contact proxies fitted to the skin (DESIGN.md rule 4): per style a head ellipsoid over the vertices
    weighted most to the head (their box, its depth shrunk as test_body.head_proxy's), per hand a fist
    sphere at the mean of the hand's vertices, radius their mean distance from it."""
    out = {'head': {}, 'fist': {}}
    for st, d in styles.items():
        P, reg = d['P'], _region_of(drv, d['bi'])
        head = P[reg == 'head']
        lo, hi = head.min(0), head.max(0)
        r = (hi - lo) / 2
        r[2] *= HEAD_PROXY_DEPTH
        out['head'][st] = {'c': ((lo + hi) / 2).tolist(), 'r': r.tolist(), 'bone': 'head'}
        if not out['fist']:
            for s in ('l', 'r'):
                hand = P[reg == 'hand_' + s]
                c = hand.mean(0)
                out['fist'][s] = {'c': c.tolist(), 'r': float(np.linalg.norm(hand - c, axis=1).mean()),
                                  'bone': 'hand_' + s}
    return out


def from_raw(drv: cd.Driver, kit, raw: dict) -> dict:
    """The base dict (test_body.test_base's keys) for a base file's contents: no visible body vertices drawn
    (n_vis 0, body_keep all off), the skin as the extra vertices, bound to the visible body ('host')."""
    styles = {st: _bound(drv, kit, V, raw['F']) for st, V in raw['styles'].items()}
    feats = []
    for name, color, style, V, F in raw['features']:
        st = style if style in styles else raw['basis']
        bd = cd.Binding(styles[st]['P'], raw['F'], V)
        bi, bw = _top4(bd.weights(styles[st]['bi'], styles[st]['bw'], len(drv.bones)))
        feats.append(dict(name=name, role=color, style=style, F=F, tri=bd.tri, bary=bd.bary, off=bd.off,
                          bi=bi, bw=bw, on_base=True))
    return dict(body_keep=np.zeros(len(kit.F1), bool), F_extra=raw['F'], n_vis=0, styles=styles,
                features=feats, proxies=proxies(drv, styles), host='visible')


# ---------------------------------------------------------------- the contract

def check(drv: cd.Driver, kit, raw: dict) -> list:
    """[(level, message)]: 'error' stops the build, 'warn' is shown. Each names what to change."""
    out = []
    V, F = raw['V'], raw['F']
    if len(F) == 0:
        return [('error', 'the skin has no faces')]
    # degenerate faces
    a = np.linalg.norm(np.cross(V[F[:, 1]] - V[F[:, 0]], V[F[:, 2]] - V[F[:, 0]]), axis=1) / 2
    if (a < 1e-10).any():
        out.append(('warn', f'{int((a < 1e-10).sum())} faces have no area (merge by distance)'))
    # edges: open and non-manifold
    E = np.sort(np.concatenate([F[:, [0, 1]], F[:, [1, 2]], F[:, [2, 0]]]), 1)
    _, counts = np.unique(E, axis=0, return_counts=True)
    if (counts > 2).any():
        out.append(('error', f'{int((counts > 2).sum())} edges have more than two faces (non-manifold): '
                             'the skin must be one surface'))
    if (counts == 1).any():
        out.append(('warn', f'{int((counts == 1).sum())} open edges: back faces are culled, so the ground '
                            'shows through every opening that is not inside the body (DESIGN.md rule 2)'))
    # frame: height, floor, facing
    height = float(np.ptp(V[:, 1]))
    dh = float(np.ptp(drv.V[:, 1]))
    if not 0.85 * dh < height < 1.15 * dh:
        out.append(('error', f'the skin is {height:.2f} m tall and the driver {dh:.2f} m: model it over the '
                             'template\'s base, in meters'))
    if abs(float(V[:, 1].min())) > 0.03:
        out.append(('warn', f'the feet are {V[:, 1].min():.3f} m off the floor'))
    N = geom.vertex_normals(V, F)
    c = V.mean(0)
    outward = float(np.mean(np.sum(N * (V - c) * np.array([1, 0, 1]), 1) > 0))
    if outward < 0.5:
        out.append(('error', f'the faces point into the body ({outward:.0%} outward): recalculate normals '
                             'outside'))
    # distance from the visible driver body
    hb = _bound(drv, kit, V, F)
    far = hb['dist']
    if (far > FAR_ERROR).any():
        out.append(('error', f'{int((far > FAR_ERROR).sum())} vertices stand more than {FAR_ERROR:.2f} m off '
                             f'the driver body (worst {far.max():.2f} m at {_where(drv, hb, far.argmax())}): '
                             'is the body in the template\'s pose and place?'))
    elif (far > FAR_WARN).any():
        out.append(('warn', f'{int((far > FAR_WARN).sum())} vertices stand more than {FAR_WARN:.2f} m off '
                            f'the driver body (worst {far.max():.2f} m at {_where(drv, hb, far.argmax())}): '
                            'they keep that offset on every family instead of scaling with it'))
    reg = _region_of(drv, hb['bi'])
    for r in ('head', 'hand_l', 'hand_r'):
        if not (reg == r).any():
            out.append(('error', f'no skin is weighted most to the {r.replace("_", " ")}: the contact proxies '
                                 'are fitted there'))
    for name, color, style, Vf, Ff in raw['features']:
        if color not in FEATURE_COLORS:
            out.append(('error', f"feature '{name}': color '{color}' is not one of {', '.join(FEATURE_COLORS)}"))
        if style and style not in raw['styles']:
            out.append(('warn', f"feature '{name}': style '{style}' is no head style "
                                f"({', '.join(raw['styles'])}): drawn with the basis"))
    return out


def _where(drv, hb, i) -> str:
    return 'the ' + drv.regions[int(hb['bi'][i, 0])].replace('_', ' ')


def describe(raw: dict, tb: dict) -> str:
    st = tb['styles'][raw['basis']]
    return (f"skin {len(raw['V'])} vertices, {len(raw['F'])} triangles; styles {', '.join(raw['styles'])}; "
            f"{len(raw['features'])} features; off the driver body: median {np.median(st['dist']) * 100:.1f} cm, "
            f"max {st['dist'].max() * 100:.1f} cm; {st['turned']} vertices took a farther face that faces "
            f"their way; {st['loose']} weighted from the skin around them (bound far from their neighbors)")


def main(argv):
    import outfits
    drv = cd.Driver()
    kit = outfits.Kit(drv, garments=False)
    if argv and argv[0] in ('write-scripted', 'write-anny'):
        raw = scripted_raw(drv, kit) if argv[0] == 'write-scripted' else anny_raw()
        write_blend(argv[1], raw, visible_body(drv, kit))
        print('wrote', argv[1])
    elif argv and argv[0] == 'check':
        gap = argv[argv.index('--gap') + 1] if '--gap' in argv else None
        rest = [a for i, a in enumerate(argv[1:], 1) if a != '--gap' and argv[i - 1] != '--gap']
        path = rest[0] if rest else BASE_FILE
        raw = read_blend(path)
        issues = check(drv, kit, raw)
        for level, msg in issues:
            print(f'{level}: {msg}')
        tb = from_raw(drv, kit, raw)
        print(describe(raw, tb))
        print('the contract holds' if not any(lv == 'error' for lv, _ in issues) else 'the contract is broken')
        if gap:
            # for the add-on's heatmap: each skin vertex's distance off the visible body (the basis style, as
            # the skin shows with modifiers applied), the limits, and the visible body for the reference
            Vr, Fr = visible_body(drv, kit)
            np.savez(gap, dist=tb['styles'][raw['basis']]['dist'], warn=FAR_WARN, error=FAR_ERROR,
                     ref_V=Vr, ref_F=Fr)
    else:
        raise SystemExit('usage: base_mesh.py -- check [<base .blend>] [--gap <out .npz>] | '
                         'write-scripted <out .blend> | write-anny <out .blend>')


if __name__ == '__main__':
    main(sys.argv[sys.argv.index('--') + 1:] if '--' in sys.argv else [])
