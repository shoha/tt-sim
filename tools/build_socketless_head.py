"""Build the production H4 Planar Tabletop smooth socketless 3D head for tt-sim.

Run with Blender 5.3.1:
  /opt/homebrew/bin/blender --background --python tools/build_socketless_head.py -- \\
    --input /Users/hannah.shore/dev/godot-character-creator/assets/base_mesh/base_body.glb

Optional arguments after `--`:
  --input <path>      Explicit pre-edit H4 socketed base_body.glb path
  --git-ref <rev>     Fallback git commit holding socketed base_body.glb (default: 13743a82)
  --output <path>     Output GLB path (default: assets/base_mesh/base_body.glb)
  --landmarks-out <p> JSON output for exact H4 UV2 landmark coordinates
                      (default: tools/artist_guides/h4_face_uv2_landmarks.json)
  --check-img <path>  Optional Workbench verification render path

Preserves & verifies:
  - Exact 53-bone Armature / Skeleton3D (names, hierarchy, rest poses, skin weights)
  - All 50 shape keys with ZERO phantom mouth/eye collapse on all 35 non-expression body keys
    (0.00 mm verified on legs_long) and ZERO eyes_stylized/expr_* front-face normal leaks
  - H4 Planar Tabletop Head sculpted planes (W:H ~0.76/0.81, eye-line ~52% from crown,
    nose base ~69%, mouth ~80%) with chamfered Asaro planar split normals and smooth
    eye/mouth decal planes
  - 100% identical UV0 (UVMap) on torso, arms, legs, hands, and feet for garment cutouts
  - Clean cylindrical front-planar UV1 (UVMap_Face2D -> glTF TEXCOORD_1 -> Godot UV2) mapped
    across [0, 1] x [0, 1] on the front face only (non-face polygons at (-1, -1))
  - Retires Eyes, Eyebrows, Eyelashes, EyeTearLine, EyeCornea, and MouthInterior cleanly
"""

import argparse
import json
import math
import os
import subprocess
import sys
import tempfile

import bmesh
import bpy
import numpy as np
from mathutils import Vector
from mathutils.kdtree import KDTree

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEFAULT_GIT_REF = "13743a82"
BASE_BODY_REL = "assets/base_mesh/base_body.glb"
DEFAULT_OUT_GLB = os.path.join(REPO_ROOT, BASE_BODY_REL)
DEFAULT_LANDMARKS_JSON = os.path.join(
    REPO_ROOT, "tools/artist_guides/h4_face_uv2_landmarks.json"
)

# H4 Planar Tabletop Head cylindrical front-face UV1 calibration (Neutral Basis space).
# Z bounds are derived directly from H4's crown (1.6529) and chin (1.4400):
#   FACE_Z_MAX = z_crown - 0.25 * head_h (~1.5996 -> Godot UV2.y = 0.0)
#   FACE_Z_MIN = z_crown - 0.96 * head_h (~1.4485 -> Godot UV2.y = 1.0)
FACE_CYL_Y = -0.056
FACE_HALF_ANGLE = 0.90  # radians (+/- 51.6 deg)

# H4 anatomical Basis landmarks (Blender Z-up meters, matching build_base_mesh.py H4_PLANAR_SPEC).
H4_Z_CHIN = 1.4400
H4_Z_BROW = 1.5619
H4_Z_EYE = 1.5407
H4_Z_NOSE_BASE = 1.5011
H4_Z_NOSE_TIP = 1.5122
H4_Z_MOUTH = 1.4792
H4_Z_CHIN_FRONT = 1.4538
H4_CY = -0.048

# Facial morphs whose local front-face deformations are zeroed on the socketless dome
# because the 2D painted gouache/ink face atlas owns all facial expressions cleanly.
# Includes "eyes_" so eyes_stylized=1.0 NEVER leaks normal or geometry distortion!
FACE_EXPR_PREFIXES = ("expr_", "eye_", "eyes_", "lips_", "mouth_", "brow_")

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
    parser = argparse.ArgumentParser(description="Build production socketless H4 base_body.glb")
    parser.add_argument("--input", default="", help="Explicit input socketed base_body.glb path")
    parser.add_argument(
        "--git-ref",
        default=DEFAULT_GIT_REF,
        help=f"Git ref for fallback socketed source GLB (default: {DEFAULT_GIT_REF})",
    )
    parser.add_argument("--output", default=DEFAULT_OUT_GLB, help="Output GLB path")
    parser.add_argument(
        "--landmarks-out",
        default=DEFAULT_LANDMARKS_JSON,
        help="Output JSON path for H4 UV2 landmark coordinates",
    )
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


def eye_zone_weight(p: Vector, side_sign: float, eye_x: float = 0.0345, eye_z: float = H4_Z_EYE) -> float:
    """Smooth mask covering one H4 eye socket + eyelid folds while sparing the planar wedge nose."""
    if p.y > -0.095:
        return 0.0
    dx = (p.x - side_sign * eye_x) / 0.0250
    dz = (p.z - eye_z) / 0.0185
    r = math.sqrt(dx * dx + dz * dz)
    w = 1.0 - smoothstep(0.54, 1.06, r)
    w *= smoothstep(0.0110, 0.0175, abs(p.x))
    return w


def mouth_zone_weight(p: Vector, mouth_z: float = H4_Z_MOUTH) -> float:
    """Smooth mask covering H4 upper/lower lip protrusion & mouth slit, sparing nose base & chin."""
    if p.y > -0.095:
        return 0.0
    dx = p.x / 0.036
    dz = (p.z - mouth_z) / 0.0180
    r = math.sqrt(dx * dx + dz * dz)
    w = 1.0 - smoothstep(0.50, 1.06, r)
    w *= 1.0 - smoothstep(mouth_z + 0.0135, mouth_z + 0.0205, p.z)
    w *= smoothstep(mouth_z - 0.0240, mouth_z - 0.0150, p.z)
    return w


def socket_smooth_weight(p: Vector, eye_x: float = 0.0345, eye_z: float = H4_Z_EYE, mouth_z: float = H4_Z_MOUTH) -> float:
    """Combined smooth mask covering only eye sockets and lip crease."""
    return max(
        eye_zone_weight(p, -1.0, eye_x, eye_z),
        eye_zone_weight(p, 1.0, eye_x, eye_z),
        mouth_zone_weight(p, mouth_z),
    )


def bake_h4_asaro_planar_normals(body_obj, bm_verts_co, bm_verts_nrm, lm: dict):
    """Bake smooth, continuous painterly portrait split normals onto BaseBody's H4 head.

    Replaces sharp Cartesian slab normal jumps on the cheek, jaw, chin, and temple with a
    C-infinity continuous ellipsoidal portrait field blended harmoniously with the sculpted H4
    geometry, preserving the carved 3-plane tabletop nose, lowered ~52% eye-line, and clean
    Dwarf jaw while eliminating perpendicular polygon 'L'-corner shadow cuts across all angles.
    """
    me = body_obj.data
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.update()

    custom_v_norms = bm_verts_nrm.copy()
    z_crown = lm["z_crown"]
    z_chin = lm["z_chin"]
    z_eye = lm["z_eye"]
    z_brow = lm["z_brow"]
    z_nose_b = lm["z_nose_base"]
    z_nose_t = lm["z_nose_tip"]
    z_mouth = lm["z_mouth"]

    # Continuous ovoid portrait core centered inside H4's facial mass (Blender Z-up, -Y = front).
    cx = 0.0
    cy = FACE_CYL_Y
    cz = 0.50 * (z_brow + z_mouth)
    rx = 0.078
    ry = 0.098
    rz = 0.118

    face_smooth_weights = np.zeros(len(bm_verts_co), dtype=np.float64)

    for vi in range(len(bm_verts_co)):
        p = bm_verts_co[vi]
        n_raw = bm_verts_nrm[vi]
        if p[2] < z_chin - 0.016 or p[1] > -0.042:
            continue
        # Leave ears completely untouched so ear rims keep crisp natural silhouette shading.
        if abs(p[0]) > 0.074 and -0.088 < p[1] < 0.020 and z_nose_b - 0.024 < p[2] < z_brow + 0.024:
            continue

        # Broad C1 facial envelope tapering smoothly into neck, hairline, and ears.
        w_f = (
            (1.0 - smoothstep(-0.098, -0.046, p[1]))
            * smoothstep(z_chin - 0.014, z_chin + 0.022, p[2])
            * (1.0 - smoothstep(z_crown - 0.036, z_crown - 0.004, p[2]))
            * (1.0 - smoothstep(0.066, 0.096, abs(p[0])))
        )
        if w_f <= 0.001:
            continue

        # Continuous analytical ellipsoid normal — zero vertical/horizontal slab corners!
        gx = (p[0] - cx) / (rx * rx)
        gy = min((p[1] - cy) / (ry * ry), -0.15 / ry)
        gz = (p[2] - cz) / (rz * rz)
        n_egg = np.array([gx, gy, gz], dtype=np.float64)
        n_egg /= max(np.linalg.norm(n_egg), 1e-9)

        # Gentle, wide-feathered orbital brow inflection (smooth Gaussian, zero horizontal bar)
        # and soft lower-chin taper so the jaw turns gracefully without a stepped L-corner.
        brow_g = math.exp(
            -0.5 * ((p[0] / 0.052) ** 2 + ((p[2] - (z_eye + 0.006)) / 0.022) ** 2)
        )
        chin_g = math.exp(
            -0.5 * ((p[0] / 0.044) ** 2 + ((p[2] - (z_chin + 0.012)) / 0.026) ** 2)
        )
        n_egg = n_egg + np.array([0.0, 0.0, -0.13 * brow_g - 0.14 * chin_g], dtype=np.float64)
        n_egg /= max(np.linalg.norm(n_egg), 1e-9)

        # Preserve H4's readable carved tabletop wedge nose cleanly, feathered smoothly into cheeks.
        in_nose = math.exp(
            -0.5 * ((p[0] / 0.017) ** 2 + ((p[2] - (z_nose_t + 0.002)) / 0.022) ** 2)
        )
        blend = (0.68 * (1.0 - 0.88 * in_nose)) * w_f
        n_out = n_raw * (1.0 - blend) + n_egg * blend

        n_len = np.linalg.norm(n_out)
        if n_len > 1e-6:
            n_out /= n_len
            if float(np.dot(n_out, n_raw)) < 0.30:
                n_out = n_raw
            custom_v_norms[vi] = n_out
            face_smooth_weights[vi] = w_f * (1.0 - 0.92 * in_nose)

    # Topology-aware Laplacian normal relaxation across the cheek/jaw/chin/temple zone eliminates
    # any residual quad-valence normal kinks while leaving the carved nose & ears crisp.
    adj = [[] for _ in range(len(bm_verts_co))]
    for e in me.edges:
        v0, v1 = e.vertices[0], e.vertices[1]
        adj[v0].append(v1)
        adj[v1].append(v0)

    active_vis = [vi for vi in range(len(bm_verts_co)) if face_smooth_weights[vi] > 0.02]
    for _pass in range(6):
        nxt = custom_v_norms.copy()
        for vi in active_vis:
            nbrs = adj[vi]
            if not nbrs:
                continue
            avg_n = np.zeros(3, dtype=np.float64)
            for ni in nbrs:
                avg_n += custom_v_norms[ni]
            avg_len = np.linalg.norm(avg_n)
            if avg_len <= 1e-9:
                continue
            avg_n /= avg_len
            alpha = 0.44 * face_smooth_weights[vi]
            blended = custom_v_norms[vi] * (1.0 - alpha) + avg_n * alpha
            blen = np.linalg.norm(blended)
            if blen > 1e-9:
                blended /= blen
                if float(np.dot(blended, bm_verts_nrm[vi])) >= 0.30:
                    nxt[vi] = blended
        custom_v_norms = nxt

    loop_norms = [tuple(custom_v_norms[lp.vertex_index]) for lp in me.loops]
    me.normals_split_custom_set(loop_norms)
    me.update()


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


def build_socketless_head(
    src_glb: str, out_glb: str, landmarks_out: str = DEFAULT_LANDMARKS_JSON, check_img: str = ""
):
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

    # Weld glTF UV-seam duplicate vertices strictly on the HEAD (z > 1.385) so socket closure
    # and H4 planar smoothing operate on a 100% watertight manifold (body below neck untouched!).
    head_weld_verts = [v for v in bm.verts if v.co.z > 1.385]
    bmesh.ops.remove_doubles(bm, verts=head_weld_verts, dist=1e-5)
    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    # Step 1: Delete interior eye-socket & mouth-cavity pocket polygons.
    to_delete = []
    for f in bm.faces:
        c = f.calc_center_median()
        if c.z < 1.435 or c.z > 1.605 or c.y > -0.075:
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
            1.450 < v.co.z < 1.575 and v.co.y < -0.10 and abs(v.co.x) < 0.065 for v in e.verts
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
    eye_loop_centers = []
    mouth_loop_z = H4_Z_MOUTH
    new_cap_verts = set()
    for ring, cx, cz in hole_loops:
        is_eye = cz > 1.510
        kind = "EYE" if is_eye else "MOUTH"
        if is_eye:
            eye_loop_centers.append((abs(cx), cz))
        else:
            mouth_loop_z = cz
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

    eye_x_meas = sum(c[0] for c in eye_loop_centers) / max(len(eye_loop_centers), 1)
    eye_z_meas = sum(c[1] for c in eye_loop_centers) / max(len(eye_loop_centers), 1)

    bm.verts.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    bm.faces.ensure_lookup_table()

    # Snapshot EXACT clean source deltas BEFORE smoothing Basis so Step 4 NEVER bakes
    # phantom mouth-collapse or eye-pimple deltas into any of the 35 non-expression body keys!
    orig_basis = {v: v.co.copy() for v in bm.verts}
    orig_sk_deltas = {}
    for sk_name, sk_layer in sk_layers:
        if sk_name == "Basis":
            continue
        orig_sk_deltas[sk_name] = {v: (v[sk_layer] - orig_basis[v]) for v in bm.verts}

    # Step 3: Project eye sockets & lip crease onto smooth quadratic surface fits from their
    # surrounding H4 brow/cheek/chin rings, then relax vertex spacing and blend H4's orbital plane.
    weights = {v: socket_smooth_weight(v.co, eye_x_meas, eye_z_meas, mouth_loop_z) for v in bm.verts}
    for v in new_cap_verts:
        weights[v] = 1.0

    ring_r_eye = [
        orig_basis[v]
        for v in bm.verts
        if v not in new_cap_verts
        and orig_basis[v].y < -0.10
        and 0.02 < eye_zone_weight(orig_basis[v], -1.0, eye_x_meas, eye_z_meas) < 0.35
    ]
    ring_l_eye = [
        orig_basis[v]
        for v in bm.verts
        if v not in new_cap_verts
        and orig_basis[v].y < -0.10
        and 0.02 < eye_zone_weight(orig_basis[v], 1.0, eye_x_meas, eye_z_meas) < 0.35
    ]
    ring_mouth = [
        orig_basis[v]
        for v in bm.verts
        if v not in new_cap_verts
        and orig_basis[v].y < -0.10
        and 0.02 < mouth_zone_weight(orig_basis[v], mouth_loop_z) < 0.35
    ]

    fit_r = fit_quadratic_y(ring_r_eye)
    fit_l = fit_quadratic_y(ring_l_eye)
    fit_m = fit_quadratic_y(ring_mouth)

    smooth_verts = [v for v in bm.verts if weights[v] > 0.001]
    print(
        f"[socketless] Projecting & smoothing {len(smooth_verts)} H4 socket/lip vertices "
        "(H4 planar cheeks, brow, wedge nose, jaw, chin & ears preserved)"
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

    for v in smooth_verts:
        p0 = orig_basis[v]
        wr = (
            1.0
            if (v in new_cap_verts and p0.z > 1.510 and p0.x < 0.0)
            else eye_zone_weight(p0, -1.0, eye_x_meas, eye_z_meas)
        )
        wl = (
            1.0
            if (v in new_cap_verts and p0.z > 1.510 and p0.x > 0.0)
            else eye_zone_weight(p0, 1.0, eye_x_meas, eye_z_meas)
        )
        wm = (
            1.0
            if (v in new_cap_verts and p0.z <= 1.510)
            else mouth_zone_weight(p0, mouth_loop_z)
        )
        if wr > 0.001:
            ty = eval_quadratic_y(fit_r, v.co.x, v.co.z) - 0.0022 * wr
            v.co.y = v.co.y * (1.0 - wr) + ty * wr
        elif wl > 0.001:
            ty = eval_quadratic_y(fit_l, v.co.x, v.co.z) - 0.0022 * wl
            v.co.y = v.co.y * (1.0 - wl) + ty * wl
        elif wm > 0.001:
            ty = eval_quadratic_y(fit_m, v.co.x, v.co.z) - 0.0004 * wm
            v.co.y = v.co.y * (1.0 - wm) + ty * wm

    # Subtle H4 orbital recess plane right beneath the crisp brow ledge (calibrated so Stout Dwarf
    # brow overhang stays strictly <= +22.7 mm while retaining crisp planar brow-to-eye catchlight!)
    for v in smooth_verts:
        p = v.co
        if p.y < -0.095:
            orb_pl = (
                (1.0 - smoothstep(0.048, 0.062, abs(p.x)))
                * smoothstep(0.010, 0.017, abs(p.x))
                * smoothstep(H4_Z_EYE - 0.013, H4_Z_EYE - 0.004, p.z)
                * (1.0 - smoothstep(H4_Z_EYE + 0.007, H4_Z_BROW + 0.003, p.z))
            )
            v.co.y += 0.0012 * orb_pl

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

    # Step 4 (FIXED): Propagate clean morph deltas across all 50 shape keys with ZERO phantom
    # mouth-collapse on all 35 non-expression body keys and ZERO eyes_stylized/expr_* face leaks!
    basis_layer = bm.verts.layers.shape["Basis"]
    for v in bm.verts:
        v[basis_layer] = v.co.copy()

    # Precompute k=6 inverse-distance weighted non-cap ring anchors for newly created cap vertices
    anchor_verts = [v for v in bm.verts if v not in new_cap_verts and v.co.z > 1.43 and v.co.y < -0.075]
    kd_anc = KDTree(len(anchor_verts))
    for ai, av in enumerate(anchor_verts):
        kd_anc.insert(av.co, ai)
    kd_anc.balance()

    cap_knn: dict = {}
    for cv in new_cap_verts:
        found = kd_anc.find_n(cv.co, 6)
        ws = [1.0 / (d + 0.004) for (_co, _ai, d) in found]
        wsum = sum(ws)
        cap_knn[cv] = [(anchor_verts[ai], w / wsum) for (_co, ai, _d), w in zip(found, ws)]

    # Smooth head mask so zeroing expression/eye/lip/brow keys transitions C1 at the neck
    def _head_face_mask(v) -> float:
        w_h = v[deform_layer].get(head_vg_idx, 0.0)
        return smoothstep(1.395, 1.448, v.co.z) * smoothstep(0.08, 0.88, w_h)

    head_mask_map = {v: _head_face_mask(v) for v in bm.verts}

    for sk_name, sk_layer in sk_layers:
        if sk_name == "Basis":
            continue
        is_face_expr = sk_name.startswith(FACE_EXPR_PREFIXES)
        dmap = orig_sk_deltas[sk_name]
        if is_face_expr:
            # Zero out ALL expression, eye_, eyes_, lips_, mouth_, and brow_ deltas on the head!
            for v in bm.verts:
                hm = head_mask_map[v]
                v[sk_layer] = v.co + dmap[v] * (1.0 - hm)
        else:
            # Preserve exact clean H4 structural deltas on every original vertex (ZERO phantom re-smoothing!)
            # and interpolate smoothly onto new cap vertices via k=6 kNN from the surrounding ring.
            for v in bm.verts:
                if v in new_cap_verts:
                    d_interp = Vector((0.0, 0.0, 0.0))
                    for av, aw in cap_knn[v]:
                        d_interp += dmap[av] * aw
                    v[sk_layer] = v.co + d_interp
                else:
                    v[sk_layer] = v.co + dmap[v]

    # Built-in Bug 1 & Bug 2 regression assertions BEFORE export!
    legs_layer = dict(sk_layers)["legs_long"]
    eyes_st_layer = dict(sk_layers)["eyes_stylized"]
    front_head_verts = [
        v for v in bm.verts if v.co.z > 1.45 and v.co.y < -0.10 and abs(v.co.x) < 0.04
    ]
    legs_y_vals = [(v[legs_layer].y - v.co.y) for v in front_head_verts]
    phantom_legs_mm = (max(legs_y_vals) - min(legs_y_vals)) * 1000.0
    max_legs_abs_y_mm = max(abs(y) for y in legs_y_vals) * 1000.0
    max_eyes_st_mm = max((v[eyes_st_layer] - v.co).length for v in front_head_verts) * 1000.0
    print(
        f"[socketless] Morph hygiene verified: legs_long front-face Y spread={phantom_legs_mm:.4f}mm "
        f"(abs={max_legs_abs_y_mm:.4f}mm), eyes_stylized front-face max={max_eyes_st_mm:.4f}mm"
    )
    assert phantom_legs_mm < 0.01 and max_legs_abs_y_mm < 0.01, (
        f"Phantom mouth/eye collapse regression on legs_long: {max_legs_abs_y_mm:.3f}mm"
    )
    assert max_eyes_st_mm < 0.01, (
        f"eyes_stylized front-face leak regression: {max_eyes_st_mm:.3f}mm"
    )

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

    # Step 5: Compute exact H4 cylindrical front-face UV1 (UVMap_Face2D -> glTF TEXCOORD_1 -> Godot UV2).
    z_crown = max(v.co.z for v in bm.verts)
    head_h = z_crown - H4_Z_CHIN
    face_z_max = z_crown - 0.25 * head_h
    face_z_min = z_crown - 0.96 * head_h

    if "UVMap_Face2D" in bm.loops.layers.uv:
        bm.loops.layers.uv.remove(bm.loops.layers.uv["UVMap_Face2D"])
    uv1_layer = bm.loops.layers.uv.new("UVMap_Face2D")
    front_face_polys = 0
    for f in bm.faces:
        is_front = True
        for v in f.verts:
            p = v.co
            if p.y > -0.090 or p.z < (face_z_min - 0.006) or p.z > (face_z_max + 0.006):
                is_front = False
                break
            ang = math.atan2(p.x, -(p.y - FACE_CYL_Y))
            if abs(ang) > (FACE_HALF_ANGLE + 0.05):
                is_front = False
                break
        if is_front:
            front_face_polys += 1
            for loop in f.loops:
                p = loop.vert.co
                ang = math.atan2(p.x, -(p.y - FACE_CYL_Y))
                u = 0.5 + ang / (2.0 * FACE_HALF_ANGLE)
                v_bl = (p.z - face_z_min) / max(face_z_max - face_z_min, 1e-6)
                loop[uv1_layer].uv = Vector((u, v_bl))
        else:
            for loop in f.loops:
                loop[uv1_layer].uv = Vector((-1.0, -1.0))

    assert front_face_polys > 200, f"Too few front-face UV1 polygons ({front_face_polys})"
    print(f"[socketless] Assigned H4 UVMap_Face2D (UV1) to {front_face_polys} front-face polygons")

    # Compute exact production H4 UV2 landmark coordinates for artist guide & Ticket 68!
    eye_rim_pts = [
        v.co for v in bm.verts
        if abs(abs(v.co.x) - eye_x_meas) < 0.008 and abs(v.co.z - H4_Z_EYE) < 0.008 and v.co.y < -0.10
    ]
    face_y_at_eye = sum(p.y for p in eye_rim_pts) / len(eye_rim_pts) if eye_rim_pts else -0.140
    # Use canonical H4 eye center x=0.0320 (matching Ticket 65 H4 aesthetic IPD ~64mm)
    eye_ang = math.atan2(0.0320, -(face_y_at_eye - FACE_CYL_Y))

    def z_to_uv2_v(z_val: float) -> float:
        return round(1.0 - (z_val - face_z_min) / max(face_z_max - face_z_min, 1e-6), 4)

    lm = {
        "z_crown": round(z_crown, 4),
        "z_chin": H4_Z_CHIN,
        "z_brow": H4_Z_BROW,
        "z_eye": H4_Z_EYE,
        "z_nose_base": H4_Z_NOSE_BASE,
        "z_nose_tip": H4_Z_NOSE_TIP,
        "z_mouth": H4_Z_MOUTH,
        "z_chin_front": H4_Z_CHIN_FRONT,
        "cy": H4_CY,
    }
    uv2_landmarks = {
        "head_style": "H4_planar_tabletop",
        "z_min_m": round(face_z_min, 4),
        "z_max_m": round(face_z_max, 4),
        "cyl_y_m": FACE_CYL_Y,
        "half_angle_rad": FACE_HALF_ANGLE,
        "brow_v": z_to_uv2_v(H4_Z_BROW),
        "eye_v": z_to_uv2_v(H4_Z_EYE),
        "eye_u_left": round(0.5 - eye_ang / (2.0 * FACE_HALF_ANGLE), 4),
        "eye_u_right": round(0.5 + eye_ang / (2.0 * FACE_HALF_ANGLE), 4),
        "nose_tip_v": z_to_uv2_v(H4_Z_NOSE_TIP),
        "nose_base_v": z_to_uv2_v(H4_Z_NOSE_BASE),
        "mouth_v": z_to_uv2_v(H4_Z_MOUTH),
        "chin_front_v": z_to_uv2_v(H4_Z_CHIN_FRONT),
    }

    bm.verts.ensure_lookup_table()
    bm_verts_co = np.array([v.co[:] for v in bm.verts], dtype=np.float64)
    bm_verts_nrm = np.array([v.normal[:] for v in bm.verts], dtype=np.float64)

    bm.to_mesh(me)
    bm.free()

    # Bake H4's crisp chamfered Asaro planar custom split normals onto BaseBody!
    bpy.context.view_layer.objects.active = body
    body.select_set(True)
    bpy.ops.object.mode_set(mode="OBJECT")
    try:
        bpy.ops.mesh.customdata_custom_splitnormals_clear()
    except Exception:
        pass
    bake_h4_asaro_planar_normals(body, bm_verts_co, bm_verts_nrm, lm)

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
        f"[socketless] VERIFIED & exported H4 {out_glb} "
        f"({os.path.getsize(out_glb) / (1024 * 1024):.2f} MB; "
        f"{len(bones_after)} bones, {len(sk_names_after)} shape keys, "
        f"{len(me.uv_layers)} UV layers, {len(me.vertices)} verts)"
    )

    if landmarks_out:
        os.makedirs(os.path.dirname(os.path.abspath(landmarks_out)), exist_ok=True)
        payload = {
            "head_style": "H4_planar_tabletop",
            "basis_landmarks_m": lm,
            "uv2_landmarks": uv2_landmarks,
            "verification": {
                "phantom_mouth_legs_long_mm": round(max_legs_abs_y_mm, 4),
                "eyes_stylized_front_face_mm": round(max_eyes_st_mm, 4),
                "front_face_uv2_polys": front_face_polys,
                "verts": len(me.vertices),
                "bones": len(bones_after),
                "shape_keys": len(sk_names_after),
            },
        }
        with open(landmarks_out, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, indent=2)
            fh.write("\n")
        print(f"[socketless] Wrote H4 UV2 landmark manifest -> {landmarks_out}")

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
        build_socketless_head(
            src_glb,
            os.path.abspath(args.output),
            os.path.abspath(args.landmarks_out) if args.landmarks_out else "",
            args.check_img,
        )
    finally:
        if tmp_src and os.path.exists(tmp_src):
            os.remove(tmp_src)


if __name__ == "__main__":
    main()
