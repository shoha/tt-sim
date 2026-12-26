"""Generate deterministic 512x512 L8 UV0 prosthetic cutout masks & socket landmarks.

Inspects `assets/base_mesh/base_body.glb` exact 53-bone skeleton hierarchy, vertex
skin weights, UV0 coordinates, and morph targets to emit:
  1. Four 0%-overlap 512x512 L8 cutout masks in `assets/materials/prosthetic_masks/`:
     - `mask_cutout_arm_l.png` (lowerarm_l, hand_l, and all 15 left finger bones)
     - `mask_cutout_arm_r.png` (lowerarm_r, hand_r, and all 15 right finger bones)
     - `mask_cutout_leg_l.png` (calf_l, foot_l, ball_l)
     - `mask_cutout_leg_r.png` (calf_r, foot_r, ball_r)
  2. Millimeter-accurate elbow & knee socket vertex-ring landmarks across Raw Basis,
     Neutral (locked mini defaults), Stout Dwarf, and Elven morph combinations in
     `tools/artist_guides/prosthetic_socket_landmarks.json` (ignored by Godot via
     `.gdignore`) for Tickets 81 & 82 prosthetic asset alignment.

Mask convention (matching `BodyMaskCompositor` & `body_cutout.gdshader`):
  - WHITE (255) hides replaced organic base-body skin; BLACK (0) keeps skin visible.
  - Direct glTF UV0 -> pixel mapping: `px = int(u * W)`, `py = int(v * H)` (no V-flip).
  - Outer UV island edges dilate cleanly into empty UV gutter space while strictly
    clamped against an exclusion mask of all non-replaced triangles so:
      * L/R arm masks share 0 white pixels
      * L/R leg masks share 0 white pixels
      * All 4 masks are pairwise disjoint (0 shared white pixels)
      * 100% of strictly-replaced limb triangles (all 3 verts + centroid) are masked
      * 0 non-replaced vertices (upperarm, thigh, torso, head, opposite limb) are masked

Run with:
  uv run --with pillow --with numpy python3 tools/generate_prosthetic_cutout_masks.py
"""

from __future__ import annotations

import argparse
import json
import os
import pathlib
import struct
import sys

import numpy as np
from PIL import Image, ImageDraw

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
DEFAULT_BASE_GLB = REPO_ROOT / "assets/base_mesh/base_body.glb"
DEFAULT_OUT_DIR = REPO_ROOT / "assets/materials/prosthetic_masks"
DEFAULT_LANDMARKS_OUT = REPO_ROOT / "tools/artist_guides/prosthetic_socket_landmarks.json"

MASK_RES = 512
SUPERSAMPLE = 4  # 2048x2048 conservative rasterization -> 512x512 max-pool
DILATION_PASSES = 2

FINGER_PREFIXES = ("index", "middle", "ring", "pinky", "thumb")

SLOT_BONE_SETS: dict[str, tuple[str, ...]] = {
    "arm_l": (
        "lowerarm_l",
        "hand_l",
        *(f"{f}_0{i}_l" for f in FINGER_PREFIXES for i in (1, 2, 3)),
    ),
    "arm_r": (
        "lowerarm_r",
        "hand_r",
        *(f"{f}_0{i}_r" for f in FINGER_PREFIXES for i in (1, 2, 3)),
    ),
    "leg_l": ("calf_l", "foot_l", "ball_l"),
    "leg_r": ("calf_r", "foot_r", "ball_r"),
}

SLOT_ROOT_BONE: dict[str, str] = {
    "arm_l": "lowerarm_l",
    "arm_r": "lowerarm_r",
    "leg_l": "calf_l",
    "leg_r": "calf_r",
}

SLOT_DISTAL_BONE: dict[str, str] = {
    "arm_l": "hand_l",
    "arm_r": "hand_r",
    "leg_l": "foot_l",
    "leg_r": "foot_r",
}

# Canonical morph weight presets matching CharacterCreatorRecipe.resolve_morphs().
LANDMARK_PRESETS: dict[str, dict[str, float]] = {
    "raw_basis": {},
    "neutral_mini": {
        "style_miniature": 1.0,
        "head_large": 0.72,
        "eyes_stylized": 1.0,
        "eye_size_large": 0.85,
        "muscle": 0.20,
        "shoulders_wide": 0.095,
        "style_heroic": 0.1125,
        "hands_feet_large": 0.035,
    },
    "stout_dwarf": {
        "style_miniature": 1.0,
        "head_large": 0.72,
        "eyes_stylized": 1.0,
        "eye_size_large": 0.85,
        "style_stout_dwarf": 0.90,
        "weight_heavy": 0.45,
        "waist_wide": 0.21,
        "height_short": 0.126,
        "muscle": 0.56,
        "shoulders_wide": 0.1197,
        "style_heroic": 0.17325,
        "hands_feet_large": 0.0147,
    },
    "elven": {
        "style_miniature": 1.0,
        "head_large": 0.72,
        "eyes_stylized": 1.0,
        "eye_size_large": 0.85,
        "ears_pointed_elf": 0.95,
        "weight_thin": 0.45,
        "height_tall": 0.20,
        "legs_long": 0.18,
        "muscle": 0.16,
        "shoulders_wide": 0.076,
        "style_heroic": 0.09,
        "hands_feet_large": 0.028,
    },
}


def _read_glb(path: pathlib.Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    magic, _version, _length = struct.unpack_from("<III", data, 0)
    if magic != 0x46546C67:
        raise ValueError(f"Not a valid GLB file: {path}")
    json_len, json_type = struct.unpack_from("<II", data, 12)
    if json_type != 0x4E4F534A:
        raise ValueError(f"Missing JSON chunk in GLB: {path}")
    gltf = json.loads(data[20 : 20 + json_len].decode("utf-8"))
    bin_off = 20 + json_len
    bin_len, bin_type = struct.unpack_from("<II", data, bin_off)
    if bin_type != 0x004E4942:
        raise ValueError(f"Missing BIN chunk in GLB: {path}")
    buf = data[bin_off + 8 : bin_off + 8 + bin_len]
    return gltf, buf


def _read_buffer_view(gltf: dict, buf: bytes, bv_idx: int, byte_offset: int, count: int, comp_type: int, ncomp: int) -> np.ndarray:
    bv = gltf["bufferViews"][bv_idx]
    off = bv.get("byteOffset", 0) + byte_offset
    dt = {
        5120: np.int8,
        5121: np.uint8,
        5122: np.int16,
        5123: np.uint16,
        5125: np.uint32,
        5126: np.float32,
    }[comp_type]
    itemsize = np.dtype(dt).itemsize
    stride = bv.get("byteStride", itemsize * ncomp)
    if stride == itemsize * ncomp:
        arr = np.frombuffer(buf, dtype=dt, count=count * ncomp, offset=off).copy()
        return arr.reshape((count, ncomp)) if ncomp > 1 else arr
    out = np.empty((count, ncomp), dtype=dt)
    for i in range(count):
        out[i] = np.frombuffer(buf, dtype=dt, count=ncomp, offset=off + i * stride)
    return out if ncomp > 1 else out[:, 0]


def _read_accessor(gltf: dict, buf: bytes, acc_idx: int) -> np.ndarray:
    acc = gltf["accessors"][acc_idx]
    count = acc["count"]
    ncomp = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT4": 16}[acc["type"]]
    comp_type = acc["componentType"]
    dt = {
        5120: np.int8,
        5121: np.uint8,
        5122: np.int16,
        5123: np.uint16,
        5125: np.uint32,
        5126: np.float32,
    }[comp_type]
    if "bufferView" in acc:
        out = _read_buffer_view(
            gltf, buf, acc["bufferView"], acc.get("byteOffset", 0), count, comp_type, ncomp
        )
    else:
        shape = (count, ncomp) if ncomp > 1 else (count,)
        out = np.zeros(shape, dtype=dt)
    if "sparse" in acc:
        sp = acc["sparse"]
        scount = sp["count"]
        sp_idx = _read_buffer_view(
            gltf,
            buf,
            sp["indices"]["bufferView"],
            sp["indices"].get("byteOffset", 0),
            scount,
            sp["indices"]["componentType"],
            1,
        )
        sp_val = _read_buffer_view(
            gltf,
            buf,
            sp["values"]["bufferView"],
            sp["values"].get("byteOffset", 0),
            scount,
            comp_type,
            ncomp,
        )
        out[sp_idx] = sp_val
    return out


def _load_base_body(path: pathlib.Path) -> dict:
    gltf, buf = _read_glb(path)
    nodes = gltf["nodes"]
    skin = gltf["skins"][0]
    joint_nodes = skin["joints"]
    joint_names = [nodes[j].get("name", f"joint_{i}") for i, j in enumerate(joint_nodes)]
    joint_index = {name: i for i, name in enumerate(joint_names)}

    # Build child map for automatic descendant discovery (handles any future toe/finger bones).
    node_to_joint = {j: i for i, j in enumerate(joint_nodes)}
    children_by_name: dict[str, list[str]] = {name: [] for name in joint_names}
    for ni, node in enumerate(nodes):
        if ni not in node_to_joint:
            continue
        pname = joint_names[node_to_joint[ni]]
        for ci in node.get("children", []):
            if ci in node_to_joint:
                children_by_name[pname].append(joint_names[node_to_joint[ci]])

    ibm = _read_accessor(gltf, buf, skin["inverseBindMatrices"]).reshape((-1, 4, 4))
    joint_world: dict[str, np.ndarray] = {}
    for i, name in enumerate(joint_names):
        mat = np.linalg.inv(ibm[i].T)
        joint_world[name] = mat[:3, 3].astype(np.float64)

    mesh = gltf["meshes"][0]
    prim = mesh["primitives"][0]
    pos = _read_accessor(gltf, buf, prim["attributes"]["POSITION"]).astype(np.float64)
    uv0 = _read_accessor(gltf, buf, prim["attributes"]["TEXCOORD_0"]).astype(np.float64)
    joints = _read_accessor(gltf, buf, prim["attributes"]["JOINTS_0"]).astype(np.int32)
    weights = _read_accessor(gltf, buf, prim["attributes"]["WEIGHTS_0"]).astype(np.float64)
    indices = _read_accessor(gltf, buf, prim["indices"]).astype(np.int32).reshape((-1, 3))

    target_names: list[str] = list(mesh.get("extras", {}).get("targetNames", []))
    morph_deltas: dict[str, np.ndarray] = {}
    for ti, tgt in enumerate(prim.get("targets", [])):
        if ti < len(target_names) and "POSITION" in tgt:
            morph_deltas[target_names[ti]] = _read_accessor(gltf, buf, tgt["POSITION"]).astype(
                np.float64
            )

    dom_joint = joints[np.arange(len(pos)), np.argmax(weights, axis=1)]
    return {
        "joint_names": joint_names,
        "joint_index": joint_index,
        "children_by_name": children_by_name,
        "joint_world": joint_world,
        "pos": pos,
        "uv0": uv0,
        "joints": joints,
        "weights": weights,
        "dom_joint": dom_joint,
        "indices": indices,
        "morph_deltas": morph_deltas,
    }


def _collect_subtree_bones(root_bone: str, children_by_name: dict[str, list[str]]) -> list[str]:
    result: list[str] = []
    stack = [root_bone]
    seen: set[str] = set()
    while stack:
        cur = stack.pop(0)
        if cur in seen:
            continue
        seen.add(cur)
        result.append(cur)
        for ch in children_by_name.get(cur, []):
            stack.append(ch)
    return result


def _rasterize_triangles_conservative(
    uv0: np.ndarray, tri_indices: np.ndarray, res: int, supersample: int
) -> np.ndarray:
    """Conservatively rasterizes UV0 triangles onto a `(res, res)` boolean mask.

    Draws both filled triangle interiors and 1-px edges at `res * supersample`, then
    max-pools down to `res x res` so even razor-thin finger/toe UV triangles never drop out.
    """
    hi = res * supersample
    canvas = Image.new("L", (hi, hi), 0)
    draw = ImageDraw.Draw(canvas)
    u_px = np.clip(uv0[:, 0] * hi, 0.0, hi - 1.0)
    v_px = np.clip(uv0[:, 1] * hi, 0.0, hi - 1.0)
    for tri in tri_indices:
        pts = [
            (float(u_px[tri[0]]), float(v_px[tri[0]])),
            (float(u_px[tri[1]]), float(v_px[tri[1]])),
            (float(u_px[tri[2]]), float(v_px[tri[2]])),
        ]
        draw.polygon(pts, fill=255, outline=255)
    hi_arr = np.asarray(canvas, dtype=np.uint8)
    pooled = hi_arr.reshape((res, supersample, res, supersample)).max(axis=(1, 3))
    return pooled >= 128


def _dilate_step(mask: np.ndarray) -> np.ndarray:
    """Single 3x3 8-connected morphological dilation step."""
    padded = np.pad(mask, 1, mode="constant", constant_values=False)
    return (
        padded[:-2, :-2]
        | padded[:-2, 1:-1]
        | padded[:-2, 2:]
        | padded[1:-1, :-2]
        | padded[1:-1, 1:-1]
        | padded[1:-1, 2:]
        | padded[2:, :-2]
        | padded[2:, 1:-1]
        | padded[2:, 2:]
    )


def _uv_to_px(uv: np.ndarray, res: int) -> tuple[np.ndarray, np.ndarray]:
    px = np.clip((uv[:, 0] * res).astype(np.int32), 0, res - 1)
    py = np.clip((uv[:, 1] * res).astype(np.int32), 0, res - 1)
    return px, py


def _uv_to_px_round(uv: np.ndarray, res: int) -> tuple[np.ndarray, np.ndarray]:
    px = np.clip(np.round(uv[:, 0] * float(res - 1)).astype(np.int32), 0, res - 1)
    py = np.clip(np.round(uv[:, 1] * float(res - 1)).astype(np.int32), 0, res - 1)
    return px, py


def generate_masks(body: dict, res: int = MASK_RES) -> tuple[dict[str, np.ndarray], dict]:
    joint_index: dict[str, int] = body["joint_index"]
    children_by_name: dict[str, list[str]] = body["children_by_name"]
    uv0: np.ndarray = body["uv0"]
    dom_joint: np.ndarray = body["dom_joint"]
    indices: np.ndarray = body["indices"]

    # Validate that canonical bone sets match the live skeleton subtrees below elbow/knee.
    resolved_bones: dict[str, list[str]] = {}
    for slot_key, root_bone in SLOT_ROOT_BONE.items():
        subtree = _collect_subtree_bones(root_bone, children_by_name)
        expected = set(SLOT_BONE_SETS[slot_key])
        missing = expected - set(subtree)
        if missing:
            raise RuntimeError(f"Slot {slot_key} missing expected bones from skeleton: {missing}")
        resolved_bones[slot_key] = subtree

    px_all, py_all = _uv_to_px(uv0, res)
    px_rnd, py_rnd = _uv_to_px_round(uv0, res)
    slot_keys = list(resolved_bones.keys())
    slot_data: dict[str, dict] = {}
    cur_masks: dict[str, np.ndarray] = {}
    keep_clears: dict[str, np.ndarray] = {}

    for slot_key in slot_keys:
        bone_list = resolved_bones[slot_key]
        bone_ids = np.array([joint_index[b] for b in bone_list], dtype=np.int32)
        vert_in = np.isin(dom_joint, bone_ids)
        tri_in = vert_in[indices]

        strictly_in_tris = indices[np.all(tri_in, axis=1)]
        strictly_out_tris = indices[~np.any(tri_in, axis=1)]
        seam_tris = indices[np.any(tri_in, axis=1) & (~np.all(tri_in, axis=1))]

        # 1. Core mask: all strictly-replaced limb triangles + all replaced vertex pixels
        #    under both floor(uv * res) (CPU strip check) and round(uv * (res - 1)) (texel center).
        core = _rasterize_triangles_conservative(uv0, strictly_in_tris, res, SUPERSAMPLE)
        core[py_all[vert_in], px_all[vert_in]] = True
        core[py_rnd[vert_in], px_rnd[vert_in]] = True

        # 2. Keep-clear exclusion mask: all strictly-non-replaced triangles + all non-replaced
        #    vertex pixels (plus 1-px 4-connected safety halo so bilinear sampling at
        #    upperarm/thigh/torso/opposite-limb vertices never approaches 0.5).
        keep_clear = _rasterize_triangles_conservative(uv0, strictly_out_tris, res, SUPERSAMPLE)
        out_verts = ~vert_in
        keep_clear[py_all[out_verts], px_all[out_verts]] = True
        keep_clear[py_rnd[out_verts], px_rnd[out_verts]] = True
        kc_pad = np.pad(keep_clear, 1, mode="constant", constant_values=False)
        keep_clear_dilated = (
            kc_pad[1:-1, 1:-1]
            | kc_pad[:-2, 1:-1]
            | kc_pad[2:, 1:-1]
            | kc_pad[1:-1, :-2]
            | kc_pad[1:-1, 2:]
        )

        core[py_all[out_verts], px_all[out_verts]] = False
        core[py_rnd[out_verts], px_rnd[out_verts]] = False
        cur_masks[slot_key] = core
        keep_clears[slot_key] = keep_clear_dilated
        slot_data[slot_key] = {
            "bones": bone_list,
            "vert_in": vert_in,
            "out_verts": out_verts,
            "strictly_in_tris": strictly_in_tris,
            "seam_tris": seam_tris,
        }

    # 3. Synchronized pairwise-disjoint gutter dilation: each pass expands into empty UV
    #    gutter space strictly outside keep_clear and never claims a pixel also reached by
    #    another slot's frontier on the same pass (exact 0-px pairwise overlap!).
    for _ in range(DILATION_PASSES):
        occupied = np.zeros((res, res), dtype=bool)
        for sk in slot_keys:
            occupied |= cur_masks[sk]
        candidates: dict[str, np.ndarray] = {}
        claim_count = np.zeros((res, res), dtype=np.int32)
        for sk in slot_keys:
            cand = _dilate_step(cur_masks[sk]) & (~occupied) & (~keep_clears[sk])
            candidates[sk] = cand
            claim_count += cand.astype(np.int32)
        for sk in slot_keys:
            cur_masks[sk] = cur_masks[sk] | (candidates[sk] & (claim_count == 1))

    masks: dict[str, np.ndarray] = {}
    stats: dict[str, dict] = {}
    for slot_key in slot_keys:
        sd = slot_data[slot_key]
        vert_in = sd["vert_in"]
        out_verts = sd["out_verts"]
        strictly_in_tris = sd["strictly_in_tris"]
        seam_tris = sd["seam_tris"]
        final_mask = cur_masks[slot_key]
        final_mask[py_all[vert_in], px_all[vert_in]] = True
        final_mask[py_rnd[vert_in], px_rnd[vert_in]] = True
        final_mask[py_all[out_verts], px_all[out_verts]] = False
        final_mask[py_rnd[out_verts], px_rnd[out_verts]] = False

        # Verify 100% of strictly-replaced triangles pass Mpfb2AssetCache's strip check
        # (all 3 vertices + centroid masked) and 0 non-replaced vertices sample masked under
        # both floor(uv * res) and round(uv * (res - 1)) texel addressing.
        out_hits = int(np.sum(final_mask[py_all[out_verts], px_all[out_verts]]))
        out_hits_rnd = int(np.sum(final_mask[py_rnd[out_verts], px_rnd[out_verts]]))
        in_misses = int(np.sum(~final_mask[py_all[vert_in], px_all[vert_in]]))
        in_misses_rnd = int(np.sum(~final_mask[py_rnd[vert_in], px_rnd[vert_in]]))
        centroids = uv0[strictly_in_tris].mean(axis=1)
        cpx, cpy = _uv_to_px(centroids, res)
        centroid_misses = int(np.sum(~final_mask[cpy, cpx]))
        if out_hits != 0 or out_hits_rnd != 0:
            raise AssertionError(
                f"{slot_key}: non-replaced vertices masked (floor={out_hits}, round={out_hits_rnd})!"
            )
        if in_misses != 0 or in_misses_rnd != 0:
            raise AssertionError(
                f"{slot_key}: replaced vertices missed (floor={in_misses}, round={in_misses_rnd})!"
            )
        if centroid_misses != 0:
            raise AssertionError(
                f"{slot_key}: {centroid_misses} strictly-replaced triangle centroids missed!"
            )

        masks[slot_key] = (final_mask.astype(np.uint8) * 255)
        stats[slot_key] = {
            "bones": sd["bones"],
            "replaced_verts": int(np.sum(vert_in)),
            "strictly_replaced_tris": int(len(strictly_in_tris)),
            "seam_tris": int(len(seam_tris)),
            "white_pixels": int(np.sum(final_mask)),
            "coverage_pct": round(100.0 * float(np.sum(final_mask)) / float(res * res), 3),
            "non_replaced_vert_hits": out_hits,
        }

    # Verify strict 0-pixel pairwise overlap across ALL 4 cutout masks!
    for i in range(len(slot_keys)):
        for j in range(i + 1, len(slot_keys)):
            ka, kb = slot_keys[i], slot_keys[j]
            overlap = int(np.sum((masks[ka] >= 128) & (masks[kb] >= 128)))
            if overlap != 0:
                raise AssertionError(f"Mask overlap {ka} <-> {kb} = {overlap} px (must be 0!)")

    return masks, stats


def _round3(vec: np.ndarray) -> list[float]:
    return [round(float(vec[0]), 4), round(float(vec[1]), 4), round(float(vec[2]), 4)]


def _to_blender_zup(vec_gltf: np.ndarray) -> np.ndarray:
    """Converts glTF Y-up `(x, y, z)` to Blender Z-up `(x, -z, y)`."""
    return np.array([vec_gltf[0], -vec_gltf[2], vec_gltf[1]], dtype=np.float64)


def compute_socket_landmarks(body: dict) -> dict:
    joint_index: dict[str, int] = body["joint_index"]
    children_by_name: dict[str, list[str]] = body["children_by_name"]
    base_pos: np.ndarray = body["pos"]
    dom_joint: np.ndarray = body["dom_joint"]
    indices: np.ndarray = body["indices"]
    morph_deltas: dict[str, np.ndarray] = body["morph_deltas"]
    joint_world: dict[str, np.ndarray] = body["joint_world"]

    # Identify exact seam rings & distal tips once (topology is morph-invariant).
    seam_info: dict[str, dict] = {}
    for slot_key, root_bone in SLOT_ROOT_BONE.items():
        bones = _collect_subtree_bones(root_bone, children_by_name)
        bone_ids = np.array([joint_index[b] for b in bones], dtype=np.int32)
        vert_in = np.isin(dom_joint, bone_ids)
        tri_in = vert_in[indices]
        seam_tris = indices[np.any(tri_in, axis=1) & (~np.all(tri_in, axis=1))]
        lower_ring = np.unique(seam_tris[vert_in[seam_tris]])
        upper_ring = np.unique(seam_tris[~vert_in[seam_tris]])
        all_replaced = np.flatnonzero(vert_in)
        seam_info[slot_key] = {
            "bones": bones,
            "lower_ring": lower_ring,
            "upper_ring": upper_ring,
            "all_replaced": all_replaced,
        }

    presets_out: dict[str, dict] = {}
    for preset_name, morph_weights in LANDMARK_PRESETS.items():
        morphed = base_pos.copy()
        for mname, weight in morph_weights.items():
            if mname in morph_deltas and abs(weight) > 1e-6:
                morphed += morph_deltas[mname] * weight

        slots_out: dict[str, dict] = {}
        for slot_key, info in seam_info.items():
            lo_pts = morphed[info["lower_ring"]]
            up_pts = morphed[info["upper_ring"]]
            all_pts = morphed[info["all_replaced"]]

            lo_center = lo_pts.mean(axis=0)
            up_center = up_pts.mean(axis=0)
            # Radial radius around seam center perpendicular to limb axis.
            lo_radii = np.linalg.norm(lo_pts - lo_center, axis=1)
            up_radii = np.linalg.norm(up_pts - up_center, axis=1)

            lo_bl = np.array([_to_blender_zup(p) for p in lo_pts])
            up_bl = np.array([_to_blender_zup(p) for p in up_pts])
            all_bl = np.array([_to_blender_zup(p) for p in all_pts])

            root_bone = SLOT_ROOT_BONE[slot_key]
            distal_bone = SLOT_DISTAL_BONE[slot_key]
            entry: dict = {
                "replaces_bones": info["bones"],
                "seam_lower_ring_verts": int(len(lo_pts)),
                "seam_upper_ring_verts": int(len(up_pts)),
                "gltf_y_up_m": {
                    "seam_lower_center": _round3(lo_center),
                    "seam_lower_min": _round3(lo_pts.min(axis=0)),
                    "seam_lower_max": _round3(lo_pts.max(axis=0)),
                    "seam_upper_center": _round3(up_center),
                    "seam_upper_min": _round3(up_pts.min(axis=0)),
                    "seam_upper_max": _round3(up_pts.max(axis=0)),
                    "limb_min": _round3(all_pts.min(axis=0)),
                    "limb_max": _round3(all_pts.max(axis=0)),
                },
                "blender_z_up_m": {
                    "seam_lower_center": _round3(lo_bl.mean(axis=0)),
                    "seam_lower_min": _round3(lo_bl.min(axis=0)),
                    "seam_lower_max": _round3(lo_bl.max(axis=0)),
                    "seam_upper_center": _round3(up_bl.mean(axis=0)),
                    "seam_upper_min": _round3(up_bl.min(axis=0)),
                    "seam_upper_max": _round3(up_bl.max(axis=0)),
                    "limb_min": _round3(all_bl.min(axis=0)),
                    "limb_max": _round3(all_bl.max(axis=0)),
                },
                "socket_radius_m": {
                    "lower_ring_mean": round(float(lo_radii.mean()), 4),
                    "lower_ring_max": round(float(lo_radii.max()), 4),
                    "upper_ring_mean": round(float(up_radii.mean()), 4),
                    "upper_ring_max": round(float(up_radii.max()), 4),
                    "recommended_cuff_overlap_m": 0.012,
                },
            }
            if preset_name == "raw_basis":
                entry["bind_joints_gltf_y_up_m"] = {
                    root_bone: _round3(joint_world[root_bone]),
                    distal_bone: _round3(joint_world[distal_bone]),
                }
                entry["bind_joints_blender_z_up_m"] = {
                    root_bone: _round3(_to_blender_zup(joint_world[root_bone])),
                    distal_bone: _round3(_to_blender_zup(joint_world[distal_bone])),
                }
            slots_out[slot_key] = entry
        presets_out[preset_name] = slots_out

    return {
        "schema_version": 1,
        "source_glb": "assets/base_mesh/base_body.glb",
        "mask_resolution": MASK_RES,
        "mask_paths": {
            f"prosthetic_{k}": f"res://assets/materials/prosthetic_masks/mask_cutout_{k}.png"
            for k in ("arm_l", "arm_r", "leg_l", "leg_r")
        },
        "authoring_notes": {
            "socket_cuff_overlap_m": 0.012,
            "sole_target_y_m": 0.0,
            "sole_skinning_note": (
                "Skin prosthetic leg sole/blade-tip vertices below y = 0.10 m to foot_{l,r} "
                "and/or ball_{l,r} (combined weight >= 0.5) so ProportionPelvisGroundModifier "
                "extracts exact sole contacts within +/-0.5 cm across all body proportions."
            ),
            "coordinate_note": (
                "glTF/Godot is Y-up (+Z front, +X character left); "
                "Blender is Z-up (-Y front, +X character left)."
            ),
            "non_fingered_hands_note": (
                "Articulated prosthetic hands skin to MPFB2 finger bones; "
                "non-fingered hook/blade hands declare skip_finger_grip: true."
            ),
        },
        "presets": presets_out,
    }


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Generate 4 deterministic 512x512 L8 prosthetic UV0 cutout masks."
    )
    parser.add_argument("--base-glb", type=pathlib.Path, default=DEFAULT_BASE_GLB)
    parser.add_argument("--out-dir", type=pathlib.Path, default=DEFAULT_OUT_DIR)
    parser.add_argument("--landmarks-out", type=pathlib.Path, default=DEFAULT_LANDMARKS_OUT)
    parser.add_argument("--no-landmarks", action="store_true")
    parser.add_argument("--res", type=int, default=MASK_RES)
    args = parser.parse_args()

    if not args.base_glb.exists():
        print(f"error: base GLB not found: {args.base_glb}", file=sys.stderr)
        return 1

    body = _load_base_body(args.base_glb)
    masks, stats = generate_masks(body, res=args.res)

    args.out_dir.mkdir(parents=True, exist_ok=True)
    total_bytes = 0
    for slot_key in ("arm_l", "arm_r", "leg_l", "leg_r"):
        out_path = args.out_dir / f"mask_cutout_{slot_key}.png"
        img = Image.fromarray(masks[slot_key], mode="L")
        img.save(out_path, format="PNG", optimize=True)
        sz = out_path.stat().st_size
        total_bytes += sz
        st = stats[slot_key]
        print(
            f"  wrote {out_path} ({sz} B): "
            f"{st['white_pixels']} white px ({st['coverage_pct']}%), "
            f"{st['replaced_verts']} verts, {st['strictly_replaced_tris']} stripped tris, "
            f"{st['seam_tris']} seam tris, non_replaced_hits={st['non_replaced_vert_hits']}"
        )

    print(
        f"Verified 0-pixel pairwise overlap across all 4 masks "
        f"(total size: {total_bytes} B / {total_bytes / 1024.0:.2f} KB)."
    )

    if not args.no_landmarks:
        landmarks = compute_socket_landmarks(body)
        landmarks["mask_stats"] = stats
        args.landmarks_out.parent.mkdir(parents=True, exist_ok=True)
        args.landmarks_out.write_text(json.dumps(landmarks, indent=2) + "\n", encoding="utf-8")
        print(f"  wrote {args.landmarks_out}")

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
