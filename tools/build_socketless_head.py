"""Build the production smooth socketless 3D head (Option B) for tt-sim.

Run with Blender 5.3.1:
  /opt/homebrew/bin/blender --background --python tools/build_socketless_head.py

Optional arguments after `--`:
  --input <path>      Explicit pre-edit base_body.glb path (otherwise extracted cleanly from git)
  --git-ref <rev>     Git commit holding the original socketed base_body.glb (default: 13743a82)
  --output <path>     Output GLB path (default: assets/base_mesh/base_body.glb)
  --check-img <path>  Optional Workbench verification render path

Preserves:
  - Exact 53-bone Armature / Skeleton3D (names, hierarchy, rest poses, skin weights)
  - All 50 shape keys (smooth face-dome propagation on structural morphs; head_large,
    style_miniature, style_stout_dwarf, ears_pointed_elf, hat/hair/beard alignment intact)
  - Sculpted 3D nose bridge/tip, cheeks, jawline, chin, and ears
  - 100% identical UV0 (UVMap) on torso, arms, legs, hands, and feet for garment cutouts
  - Clean cylindrical front-planar UV1 (UVMap_Face2D -> glTF TEXCOORD_1 -> Godot UV2) mapped
    across [0, 1] x [0, 1] on the front face only (non-face polygons at (-1, -1))
  - Retires Eyes, Eyebrows, Eyelashes, EyeTearLine, and MouthInterior submeshes cleanly
"""

import argparse
import math
import os
import subprocess
import sys
import tempfile

import bmesh
import bpy
import numpy as np
from mathutils import Vector

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_GIT_REF = "13743a82"
BASE_BODY_REL = "assets/base_mesh/base_body.glb"
DEFAULT_OUT_GLB = os.path.join(REPO_ROOT, BASE_BODY_REL)

# Cylindrical front-face UV1 calibration (Neutral Basis space: X=right/left, -Y=front, Z=up).
# True 1:1 physical aspect ratio (~0.152 m arc width x 0.148 m height) so 2D painted eyes
# and mouths map with zero horizontal squash across all 6 archetypes and 7 macro sliders.
FACE_CYL_Y = -0.055
FACE_HALF_ANGLE = 0.94  # radians (+/- 53.8 deg) -> ~0.152 m arc across cheeks/temples
FACE_Z_MIN = 1.454  # Godot UV2.y = 1.0 (just above chin tip, cleanly above beard_full)
FACE_Z_MAX = 1.602  # Godot UV2.y = 0.0 (just below hat_wizard / circlet_royal brim)

# Facial morphs whose local front-face deformations are attenuated on the socketless dome
# because the 2D painted gouache/ink face atlas drives expressions cleanly.
FACE_EXPR_PREFIXES = ("expr_", "eye_", "lips_", "mouth_", "brow_")

# Legacy 3D eye/brow/lash/mouth submeshes retired by the smooth socketless 2D face pipeline.
RETIRED_FACIAL_SUBMESHES = (
    "Eyes",
    "Eyebrows",
    "Eyelashes",
    "EyeTearLine",
    "EyeCornea",
    "MouthInterior",
)


def parse_args():
    argv = sys.argv
    if "--" in argv:
        argv = argv[argv.index("--") + 1 :]
    else:
        argv = []
    parser = argparse.ArgumentParser(description="Build production socketless base_body.glb")
    parser.add_argument("--input", default="", help="Explicit input socketed base_body.glb path")
    parser.add_argument(
        "--git-ref",
        default=DEFAULT_GIT_REF,
        help=f"Git ref for clean socketed source GLB (default: {DEFAULT_GIT_REF})",
    )
    parser.add_argument("--output", default=DEFAULT_OUT_GLB, help="Output GLB path")
    parser.add_argument("--check-img", default="", help="Optional Workbench verification render")
    return parser.parse_args(argv)


def extract_git_glb(git_ref: str) -> str:
    """Extracts pre-edit base_body.glb from git (resolving Git LFS pointer via smudge)."""
    spec = f"{git_ref}:{BASE_BODY_REL}"
    raw = subprocess.check_output(["git", "-C", REPO_ROOT, "show", spec])
    if raw.startswith(b"version https://git-lfs.github.com/spec/v1"):
        raw = subprocess.check_output(["git", "-C", REPO_ROOT, "lfs", "smudge"], input=raw)
    if not raw.startswith(b"glTF"):
        raise RuntimeError(
            f"Source {spec} is not a valid binary glTF (first 32 bytes: {raw[:32]!r})"
        )
    fd, tmp_path = tempfile.mkstemp(prefix="ttsim_src_base_body_", suffix=".glb")
    with os.fdopen(fd, "wb") as fh:
        fh.write(raw)
    return tmp_path


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    if edge1 == edge0:
        return 0.0
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def eye_zone_weight(p: Vector, side_sign: float) -> float:
    """Smooth mask covering one eye socket + eyelid folds while sparing the nose bridge."""
    if p.y > -0.095:
        return 0.0
    dx = (p.x - side_sign * 0.0315) / 0.0235
    dz = (p.z - 1.5525) / 0.0195
    r = math.sqrt(dx * dx + dz * dz)
    w = 1.0 - smoothstep(0.54, 1.06, r)
    w *= smoothstep(0.0105, 0.0165, abs(p.x))
    return w


def mouth_zone_weight(p: Vector) -> float:
    """Smooth mask covering upper/lower lip protrusion & mouth slit, sparing nose tip & chin."""
    if p.y > -0.095:
        return 0.0
    dx = p.x / 0.031
    dz = (p.z - 1.4865) / 0.0175
    r = math.sqrt(dx * dx + dz * dz)
    w = 1.0 - smoothstep(0.50, 1.06, r)
    w *= 1.0 - smoothstep(1.499, 1.506, p.z)
    w *= smoothstep(1.462, 1.471, p.z)
    return w


def socket_smooth_weight(p: Vector) -> float:
    """Combined smooth mask covering only eye sockets and lip crease."""
    return max(eye_zone_weight(p, -1.0), eye_zone_weight(p, 1.0), mouth_zone_weight(p))


def fit_quadratic_y(pts):
    """Fits y = c0 + c1*x + c2*z + c3*x^2 + c4*x*z + c5*z^2 to the surrounding face ring."""
    arr = np.array([[p.x, p.y, p.z] for p in pts], dtype=np.float64)
    x = arr[:, 0]
    y = arr[:, 1]
    z = arr[:, 2]
    cx, cz = float(np.mean(x)), float(np.mean(z))
    dx = x - cx
    dz = z - cz
    mat = np.column_stack([np.ones_like(dx), dx, dz, dx * dx, dx * dz, dz * dz])
    coeffs, _, _, _ = np.linalg.lstsq(mat, y, rcond=None)
    return (cx, cz, coeffs)


def eval_quadratic_y(fit, x: float, z: float) -> float:
    cx, cz, c = fit
    dx = x - cx
    dz = z - cz
    return float(
        c[0] + c[1] * dx + c[2] * dz + c[3] * dx * dx + c[4] * dx * dz + c[5] * dz * dz
    )


def order_boundary_loop(edges):
    """Returns ordered list of BMVerts around a single closed boundary edge loop."""
    adj = {}
    for e in edges:
        v0, v1 = e.verts[0], e.verts[1]
        adj.setdefault(v0, []).append(v1)
        adj.setdefault(v1, []).append(v0)
    start = next(iter(adj.keys()))
    ordered = [start]
    prev = None
    cur = start
    while True:
        nbrs = [n for n in adj[cur] if n != prev]
        if not nbrs:
            break
        nxt = nbrs[0]
        if nxt == start or nxt in ordered:
            break
        ordered.append(nxt)
        prev, cur = cur, nxt
    return ordered


def fill_hole_with_concentric_cap(
    bm, ring_verts, sk_layers, deform_layer, head_vg_idx, uv0_layer, uv_fill, bulge_y
):
    """Fills a closed boundary loop with 1 inner ring + 1 center vertex, interpolating
    all shape keys, vertex group weights (head=1.0), and UV0 cleanly."""
    n = len(ring_verts)
    if n < 3:
        return []

    basis_center = sum((v.co for v in ring_verts), Vector()) / float(n)
    basis_center.y += bulge_y

    # Ensure CCW winding looking from front (-Y) so face normals point outward (-Y).
    area_y = 0.0
    for i in range(n):
        a = ring_verts[i].co - basis_center
        b = ring_verts[(i + 1) % n].co - basis_center
        area_y += a.z * b.x - a.x * b.z
    if area_y > 0.0:
        ring_verts = list(reversed(ring_verts))

    center_v = bm.verts.new(basis_center)
    center_v[deform_layer][head_vg_idx] = 1.0

    inner_verts = []
    for v in ring_verts:
        ico = v.co.lerp(basis_center, 0.52)
        ico.y += bulge_y * 0.35
        iv = bm.verts.new(ico)
        iv[deform_layer][head_vg_idx] = 1.0
        inner_verts.append(iv)

    for sk_name, sk_layer in sk_layers:
        sk_center = sum((v[sk_layer] for v in ring_verts), Vector()) / float(n)
        if sk_name == "Basis":
            sk_center.y += bulge_y
        else:
            basis_avg = sum((v.co for v in ring_verts), Vector()) / float(n)
            delta = sk_center - basis_avg
            sk_center = basis_center + delta
        center_v[sk_layer] = sk_center
        for i, v in enumerate(ring_verts):
            iv = inner_verts[i]
            if sk_name == "Basis":
                iv[sk_layer] = iv.co.copy()
            else:
                iv[sk_layer] = v[sk_layer].lerp(sk_center, 0.52)

    new_faces = []
    for i in range(n):
        j = (i + 1) % n
        try:
            f_quad = bm.faces.new(
                (ring_verts[i], ring_verts[j], inner_verts[j], inner_verts[i])
            )
            f_quad.smooth = True
            new_faces.append(f_quad)
        except ValueError:
            pass
        try:
            f_tri = bm.faces.new((inner_verts[i], inner_verts[j], center_v))
            f_tri.smooth = True
            new_faces.append(f_tri)
        except ValueError:
            pass

    for f in new_faces:
        for loop in f.loops:
            loop[uv0_layer].uv = uv_fill

    return [center_v] + inner_verts


def snapshot_armature(arm_obj):
    """Records exact bone names, parent names, and rest head/tail coordinates."""
    snap = []
    for b in arm_obj.data.bones:
        snap.append(
            (
                b.name,
                b.parent.name if b.parent else "",
                tuple(round(c, 6) for c in b.head_local),
                tuple(round(c, 6) for c in b.tail_local),
            )
        )
    return snap


def build_socketless_head(src_glb: str, out_glb: str, check_img: str = ""):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=src_glb)

    body = bpy.data.objects.get("BaseBody")
    arm = bpy.data.objects.get("Armature")
    assert body is not None and body.type == "MESH", "Missing BaseBody mesh in source GLB"
    assert arm is not None and arm.type == "ARMATURE", "Missing Armature in source GLB"

    bones_before = snapshot_armature(arm)
    assert len(bones_before) == 53, f"Expected 53 bones, found {len(bones_before)}"
    sk_names_before = [k.name for k in body.data.shape_keys.key_blocks]

    # Retire legacy 3D eye, brow, lash, tearline, cornea, and mouth-cavity submeshes cleanly.
    removed_submeshes = []
    for sub_name in RETIRED_FACIAL_SUBMESHES:
        obj = bpy.data.objects.get(sub_name)
        if obj is not None:
            bpy.data.objects.remove(obj, do_unlink=True)
            removed_submeshes.append(sub_name)
    print(f"[socketless] Retired facial submeshes: {removed_submeshes}")

    me = body.data
    head_vg = body.vertex_groups.get("head")
    assert head_vg is not None, "Missing 'head' vertex group on BaseBody"
    head_vg_idx = head_vg.index

    bm = bmesh.new()
    bm.from_mesh(me)
    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    uv0_layer = bm.loops.layers.uv["UVMap"]
    deform_layer = bm.verts.layers.deform.active
    sk_layers = [(k.name, bm.verts.layers.shape[k.name]) for k in me.shape_keys.key_blocks]

    # Snapshot non-head UV0 coordinates (z < 1.35) to verify 100% torso/limb UV0 preservation.
    body_uv0_before = {}
    for f in bm.faces:
        if f.calc_center_median().z < 1.35:
            key = tuple(sorted(v.index for v in f.verts))
            body_uv0_before[key] = sorted(
                (round(lp[uv0_layer].uv.x, 5), round(lp[uv0_layer].uv.y, 5)) for lp in f.loops
            )

    # Step 1: Delete interior eye-socket & mouth-cavity pocket polygons.
    to_delete = []
    for f in bm.faces:
        c = f.calc_center_median()
        if c.z < 1.44 or c.z > 1.61 or c.y > -0.075:
            continue
        au = sum(loop[uv0_layer].uv.x for loop in f.loops) / len(f.loops)
        av = 1.0 - (sum(loop[uv0_layer].uv.y for loop in f.loops) / len(f.loops))
        if au < 0.25 or av > 0.85:
            to_delete.append(f)

    assert len(to_delete) > 0, (
        "No interior eye/mouth pocket faces found — source GLB may already be socketless!"
    )
    print(f"[socketless] Deleting {len(to_delete)} interior eye/mouth pocket faces")
    bmesh.ops.delete(bm, geom=to_delete, context="FACES")
    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    # Step 2: Find the 3 open face holes (R eye, L eye, Mouth) and fill with concentric caps.
    boundary_edges = [
        e
        for e in bm.edges
        if e.is_boundary
        and all(
            1.46 < v.co.z < 1.58 and v.co.y < -0.10 and abs(v.co.x) < 0.055 for v in e.verts
        )
    ]
    visited = set()
    hole_loops = []
    for e in boundary_edges:
        if e in visited:
            continue
        stack = [e]
        comp = set()
        while stack:
            ce = stack.pop()
            if ce in visited:
                continue
            visited.add(ce)
            comp.add(ce)
            for v in ce.verts:
                for le in v.link_edges:
                    if le in boundary_edges and le not in visited:
                        stack.append(le)
        ring = order_boundary_loop(comp)
        if len(ring) >= 12:
            cx = sum(v.co.x for v in ring) / len(ring)
            cz = sum(v.co.z for v in ring) / len(ring)
            hole_loops.append((ring, cx, cz))

    assert len(hole_loops) == 3, f"Expected 3 facial openings (2 eyes + mouth), found {len(hole_loops)}"
    print(f"[socketless] Filling {len(hole_loops)} facial opening loops:")
    new_cap_verts = set()
    for ring, cx, cz in hole_loops:
        is_eye = cz > 1.52
        kind = "EYE" if is_eye else "MOUTH"
        uv_fill = (
            Vector((0.840, 1.0 - (0.550 if cx < 0 else 0.483)))
            if is_eye
            else Vector((0.909, 1.0 - 0.517))
        )
        bulge_y = -0.0045 if is_eye else -0.0020
        print(f"  {kind:5s} loop: {len(ring)} verts, center=({cx:+.4f}, z={cz:.4f})")
        added = fill_hole_with_concentric_cap(
            bm, ring, sk_layers, deform_layer, head_vg_idx, uv0_layer, uv_fill, bulge_y
        )
        new_cap_verts.update(added)

    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    # Step 3: Project eye sockets & lip crease onto smooth quadratic surface fits from their
    # surrounding brow/cheek/chin rings, then relax vertex spacing and feather normals.
    orig_basis = {v: v.co.copy() for v in bm.verts}
    weights = {v: socket_smooth_weight(v.co) for v in bm.verts}
    for v in new_cap_verts:
        weights[v] = 1.0

    ring_r_eye = [
        orig_basis[v]
        for v in bm.verts
        if v not in new_cap_verts
        and orig_basis[v].y < -0.10
        and 0.02 < eye_zone_weight(orig_basis[v], -1.0) < 0.35
    ]
    ring_l_eye = [
        orig_basis[v]
        for v in bm.verts
        if v not in new_cap_verts
        and orig_basis[v].y < -0.10
        and 0.02 < eye_zone_weight(orig_basis[v], 1.0) < 0.35
    ]
    ring_mouth = [
        orig_basis[v]
        for v in bm.verts
        if v not in new_cap_verts
        and orig_basis[v].y < -0.10
        and 0.02 < mouth_zone_weight(orig_basis[v]) < 0.35
    ]

    fit_r = fit_quadratic_y(ring_r_eye)
    fit_l = fit_quadratic_y(ring_l_eye)
    fit_m = fit_quadratic_y(ring_mouth)

    smooth_verts = [v for v in bm.verts if weights[v] > 0.001]
    print(
        f"[socketless] Projecting & smoothing {len(smooth_verts)} socket/lip vertices "
        "(nose, cheeks, jaw, chin, ears preserved)"
    )
    for _it in range(48):
        nxt = {}
        for v in smooth_verts:
            nbrs = [e.other_vert(v).co for e in v.link_edges]
            if not nbrs:
                continue
            avg = sum(nbrs, Vector()) / float(len(nbrs))
            nxt[v] = v.co.lerp(avg, 0.55 * weights[v])
        for v, p in nxt.items():
            v.co = p

    # Exact analytical Y projection onto fitted brow/cheek/chin dome.
    for v in smooth_verts:
        p0 = orig_basis[v]
        wr = (
            1.0
            if (v in new_cap_verts and p0.z > 1.52 and p0.x < 0.0)
            else eye_zone_weight(p0, -1.0)
        )
        wl = (
            1.0
            if (v in new_cap_verts and p0.z > 1.52 and p0.x > 0.0)
            else eye_zone_weight(p0, 1.0)
        )
        wm = (
            1.0
            if (v in new_cap_verts and p0.z <= 1.52)
            else mouth_zone_weight(p0)
        )
        if wr > 0.001:
            ty = eval_quadratic_y(fit_r, v.co.x, v.co.z) - 0.0010 * wr
            v.co.y = v.co.y * (1.0 - wr) + ty * wr
        elif wl > 0.001:
            ty = eval_quadratic_y(fit_l, v.co.x, v.co.z) - 0.0010 * wl
            v.co.y = v.co.y * (1.0 - wl) + ty * wl
        elif wm > 0.001:
            ty = eval_quadratic_y(fit_m, v.co.x, v.co.z) - 0.0006 * wm
            v.co.y = v.co.y * (1.0 - wm) + ty * wm

    # 8 gentle Y-only boundary-feathering passes eliminate subtle orbital-rim shading creases.
    for _it in range(8):
        nxt = {}
        for v in smooth_verts:
            nbrs = [e.other_vert(v).co for e in v.link_edges]
            if not nbrs:
                continue
            avg = sum(nbrs, Vector()) / float(len(nbrs))
            blend = 0.32 * min(1.0, weights[v] * 1.4)
            nxt[v] = Vector((v.co.x, v.co.y * (1.0 - blend) + avg.y * blend, v.co.z))
        for v, p in nxt.items():
            v.co = p

    # Step 4: Propagate smooth face-dome cleanliness across all 50 shape keys.
    basis_layer = bm.verts.layers.shape["Basis"]
    for v in bm.verts:
        v[basis_layer] = v.co.copy()

    for sk_name, sk_layer in sk_layers:
        if sk_name == "Basis":
            continue
        is_face_expr = sk_name.startswith(FACE_EXPR_PREFIXES)
        for v in bm.verts:
            w = weights[v]
            if w <= 0.001:
                continue
            raw_delta = v[sk_layer] - orig_basis[v]
            if is_face_expr:
                v[sk_layer] = v.co + raw_delta * (1.0 - w)
            else:
                v[sk_layer] = v.co + raw_delta

        if not is_face_expr:
            sk_ring_r = [
                v[sk_layer]
                for v in bm.verts
                if v not in new_cap_verts
                and orig_basis[v].y < -0.10
                and 0.02 < eye_zone_weight(orig_basis[v], -1.0) < 0.35
            ]
            sk_ring_l = [
                v[sk_layer]
                for v in bm.verts
                if v not in new_cap_verts
                and orig_basis[v].y < -0.10
                and 0.02 < eye_zone_weight(orig_basis[v], 1.0) < 0.35
            ]
            sk_ring_m = [
                v[sk_layer]
                for v in bm.verts
                if v not in new_cap_verts
                and orig_basis[v].y < -0.10
                and 0.02 < mouth_zone_weight(orig_basis[v]) < 0.35
            ]
            sk_fit_r = fit_quadratic_y(sk_ring_r)
            sk_fit_l = fit_quadratic_y(sk_ring_l)
            sk_fit_m = fit_quadratic_y(sk_ring_m)
            for _it in range(24):
                nxt_sk = {}
                for v in smooth_verts:
                    nbrs = [e.other_vert(v)[sk_layer] for e in v.link_edges]
                    if not nbrs:
                        continue
                    avg = sum(nbrs, Vector()) / float(len(nbrs))
                    nxt_sk[v] = v[sk_layer].lerp(avg, 0.50 * weights[v])
                for v, p in nxt_sk.items():
                    v[sk_layer] = p
            for v in smooth_verts:
                p0 = orig_basis[v]
                sp = v[sk_layer]
                wr = (
                    1.0
                    if (v in new_cap_verts and p0.z > 1.52 and p0.x < 0.0)
                    else eye_zone_weight(p0, -1.0)
                )
                wl = (
                    1.0
                    if (v in new_cap_verts and p0.z > 1.52 and p0.x > 0.0)
                    else eye_zone_weight(p0, 1.0)
                )
                wm = (
                    1.0
                    if (v in new_cap_verts and p0.z <= 1.52)
                    else mouth_zone_weight(p0)
                )
                if wr > 0.001:
                    ty = eval_quadratic_y(sk_fit_r, sp.x, sp.z) - 0.0010 * wr
                    sp.y = sp.y * (1.0 - wr) + ty * wr
                elif wl > 0.001:
                    ty = eval_quadratic_y(sk_fit_l, sp.x, sp.z) - 0.0010 * wl
                    sp.y = sp.y * (1.0 - wl) + ty * wl
                elif wm > 0.001:
                    ty = eval_quadratic_y(sk_fit_m, sp.x, sp.z) - 0.0006 * wm
                    sp.y = sp.y * (1.0 - wm) + ty * wm
                v[sk_layer] = sp
            for _it in range(6):
                nxt_sk = {}
                for v in smooth_verts:
                    nbrs = [e.other_vert(v)[sk_layer] for e in v.link_edges]
                    if not nbrs:
                        continue
                    avg = sum(nbrs, Vector()) / float(len(nbrs))
                    cur = v[sk_layer]
                    blend = 0.30 * min(1.0, weights[v] * 1.4)
                    nxt_sk[v] = Vector((cur.x, cur.y * (1.0 - blend) + avg.y * blend, cur.z))
                for v, p in nxt_sk.items():
                    v[sk_layer] = p

    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.normal_update()

    # Verify non-head UV0 (torso, arms, legs, hands, feet) remained 100% untouched.
    body_uv0_after = {}
    for f in bm.faces:
        if f.calc_center_median().z < 1.35:
            key = tuple(sorted(v.index for v in f.verts))
            body_uv0_after[key] = sorted(
                (round(lp[uv0_layer].uv.x, 5), round(lp[uv0_layer].uv.y, 5)) for lp in f.loops
            )
    assert len(body_uv0_after) == len(body_uv0_before), (
        f"Body face count changed ({len(body_uv0_before)} -> {len(body_uv0_after)})"
    )
    assert sorted(body_uv0_after.values()) == sorted(body_uv0_before.values()), (
        "Body UV0 coordinates shifted!"
    )

    # Step 5: Create UV1 (UVMap_Face2D -> glTF TEXCOORD_1 -> Godot UV2).
    if "UVMap_Face2D" in bm.loops.layers.uv:
        bm.loops.layers.uv.remove(bm.loops.layers.uv["UVMap_Face2D"])
    uv1_layer = bm.loops.layers.uv.new("UVMap_Face2D")
    front_face_polys = 0
    for f in bm.faces:
        is_front = True
        for v in f.verts:
            p = v.co
            if p.y > -0.095 or p.z < (FACE_Z_MIN - 0.006) or p.z > (FACE_Z_MAX + 0.006):
                is_front = False
                break
            ang = math.atan2(p.x, -(p.y - FACE_CYL_Y))
            if abs(ang) > (FACE_HALF_ANGLE + 0.05):
                is_front = False
                break
            if v.normal.y > -0.10:
                is_front = False
                break
        if is_front:
            front_face_polys += 1
            for loop in f.loops:
                p = loop.vert.co
                ang = math.atan2(p.x, -(p.y - FACE_CYL_Y))
                u = 0.5 + ang / (2.0 * FACE_HALF_ANGLE)
                v_bl = (p.z - FACE_Z_MIN) / (FACE_Z_MAX - FACE_Z_MIN)
                loop[uv1_layer].uv = Vector((u, v_bl))
        else:
            for loop in f.loops:
                loop[uv1_layer].uv = Vector((-1.0, -1.0))

    assert front_face_polys > 200, f"Too few front-face UV1 polygons ({front_face_polys})"
    print(f"[socketless] Assigned UVMap_Face2D (UV1) to {front_face_polys} front-face polygons")

    bm.to_mesh(me)
    bm.free()

    # Clear imported glTF custom split normals so the smooth dome shades cleanly without creases.
    bpy.context.view_layer.objects.active = body
    body.select_set(True)
    bpy.ops.object.mode_set(mode="OBJECT")
    try:
        bpy.ops.mesh.customdata_custom_splitnormals_clear()
    except Exception:
        pass
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.update()

    me.uv_layers.active = me.uv_layers["UVMap"]

    # Final integrity assertions before export.
    bones_after = snapshot_armature(arm)
    assert bones_after == bones_before, "Armature bone hierarchy or rest poses changed!"
    sk_names_after = [k.name for k in body.data.shape_keys.key_blocks]
    assert sk_names_after == sk_names_before, "Shape key list changed!"
    for sub_name in RETIRED_FACIAL_SUBMESHES:
        assert bpy.data.objects.get(sub_name) is None, f"Retired submesh still present: {sub_name}"

    os.makedirs(os.path.dirname(os.path.abspath(out_glb)), exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=out_glb,
        export_format="GLB",
        use_selection=False,
        export_texcoords=True,
        export_normals=True,
        export_tangents=True,
        export_materials="EXPORT",
        export_skins=True,
        export_morph=True,
        export_morph_normal=True,
        export_yup=True,
    )
    print(
        f"[socketless] VERIFIED & exported {out_glb} "
        f"({os.path.getsize(out_glb) / (1024 * 1024):.2f} MB; "
        f"{len(bones_after)} bones, {len(sk_names_after)} shape keys, "
        f"{len(me.uv_layers)} UV layers, {len(me.vertices)} verts)"
    )

    if check_img:
        render_check(body, check_img)


def render_check(body, check_img: str):
    os.makedirs(os.path.dirname(os.path.abspath(check_img)), exist_ok=True)
    sk = body.data.shape_keys.key_blocks
    for k in sk:
        k.value = 0.0
    if "style_miniature" in sk:
        sk["style_miniature"].value = 1.0
    if "head_large" in sk:
        sk["head_large"].value = 0.72

    scene = bpy.context.scene
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.render.resolution_x = 900
    scene.render.resolution_y = 600
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "MATERIAL"
    scene.display.shading.show_cavity = True

    cam_data = bpy.data.cameras.new("CheckCam")
    cam_data.lens = 65
    cam = bpy.data.objects.new("CheckCam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam

    target = Vector((0.0, -0.14, 1.44))
    cam.location = Vector((0.28, -0.68, 1.50))
    direction = target - cam.location
    cam.rotation_euler = direction.to_track_quat("-Z", "Y").to_euler()

    scene.render.filepath = check_img
    bpy.ops.render.render(write_still=True)
    print(f"[socketless] Saved check render: {check_img}")


def main():
    args = parse_args()
    tmp_src = ""
    try:
        if args.input:
            src_glb = os.path.abspath(args.input)
        else:
            tmp_src = extract_git_glb(args.git_ref)
            src_glb = tmp_src
        build_socketless_head(src_glb, os.path.abspath(args.output), args.check_img)
    finally:
        if tmp_src and os.path.exists(tmp_src):
            os.remove(tmp_src)


if __name__ == "__main__":
    main()
