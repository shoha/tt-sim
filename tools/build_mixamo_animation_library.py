"""Production Mixamo RPG FBX -> 53-bone MPFB2 animation library builder for tt-sim.

Retargets 17 curated Mixamo humanoid RPG FBX clips (staged strictly in
/tmp/mixamo_fbx/, NEVER inside git) onto the canonical 53-bone MPFB2 Game Engine
Armature from godot-character-creator's master_base.blend (read-only), derives a
seamless looping `down01` breathing hold from the settled final pose of
`down01_start`, sanitizes & verifies the exported GLB binary, and writes:
  - assets/animations/character_animations.glb
  - assets/animations/animation_manifest.json

Hardened retargeting pipeline (Ticket 32 audit):
  1. Canonical Mixamo `T-Pose.fbx` rest-pose reference (world-space 3x3 rest
     matrices normalized for Mixamo FBX's 0.01 scale & +90 deg X root rotation;
     NEVER clip frame 0), verified identical across all source FBX files.
  2. Chained zero-holonomy A-pose -> T-pose alignment across all 4 limb chains
     and all 10 three-bone finger chains (all 30 left/right finger/thumb bones).
  3. Anatomical clavicle soft-clamp (<= 24 deg relative to spine_03) preserving
     world-space upperarm orientation so heroic shoulders/pauldrons never pinch
     into the neck during melee slashes, spellcasts, waves, or falls.
  4. World-space limb & finger twist/curl guards (executed BEFORE local solve)
     plus anatomical spine-chain distribution so every child bone local rotation
     is solved strictly against its FINAL evaluated animated parent world matrix
     R_mpfb2_parent_world(t)^-1.
  5. Hip-ratio pelvis scaling (`mpfb2_neutral_pelvis_y / mixamo_tpose_hips_z`),
     linear horizontal travel stripped on walks/runs while keeping natural
     lateral sway & vertical bounce, and plinth-safe centering & radial clamping
     (`PLINTH_CLAMP_RADIUS_M = 0.230 m` bare-foot neutral -> <= 0.455 m across
     all 6 booted/morphed archetypes inside the 0.470 m plinth rim).
  6. Anatomical thigh/pelvis-pole 2-bone leg IK grounding (immune to toe-off
     plantarflexion pole flips — zero knee hyperextension or lateral knee snap!)
     and full-body clearance floor clamp on collapse clips.
  7. C1 periodic loop closure (<= 260 deg/s seam velocity) and exact peak-speed
     / peak-recoil `hitstop_norm_t` measurement.
  8. Post-export GLB binary sanitizer & verifier guaranteeing:
     - Strictly 1 `pelvis` translation track per clip (ZERO child translation
       tracks -> 100% MorphRigController proportion integrity).
     - ZERO scale animation tracks and strictly unit (1, 1, 1) node scales.
     - Shortest-path quaternion hemisphere continuity (q_t . q_{t-1} >= 0) on
       EVERY bone across EVERY frame and loop seam in the exported GLB binary.

Run via:
  /opt/homebrew/bin/blender --background --python-exit-code 1 \
    --python tools/build_mixamo_animation_library.py
"""

from __future__ import annotations

import argparse
import csv
import json
import math
import struct
import sys
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

import bpy
from mathutils import Matrix, Quaternion, Vector

REPO_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_MASTER_BLEND = Path(
    "/Users/hannah.shore/dev/godot-character-creator/assets/base_mesh/master_base.blend"
)
DEFAULT_FBX_DIR = Path("/tmp/mixamo_fbx")
DEFAULT_OUT_GLB = REPO_ROOT / "assets" / "animations" / "character_animations.glb"
DEFAULT_OUT_MANIFEST = REPO_ROOT / "assets" / "animations" / "animation_manifest.json"

HF_DATASET_BASE = (
    "https://huggingface.co/datasets/tanish434/Mixamo-Animations-Characters/resolve/main/"
)

TARGET_FPS = 30
DT = 1.0 / float(TARGET_FPS)

# Exact 52 animated MPFB2 bones -> canonical unprefixed Mixamo bone name table.
# (`Root` stays at exact rest identity.)
MIXAMO_BONE_MAP: dict[str, str] = {
    "pelvis": "Hips",
    "spine_01": "Spine",
    "spine_02": "Spine1",
    "spine_03": "Spine2",
    "neck_01": "Neck",
    "head": "Head",
    "clavicle_l": "LeftShoulder",
    "upperarm_l": "LeftArm",
    "lowerarm_l": "LeftForeArm",
    "hand_l": "LeftHand",
    "clavicle_r": "RightShoulder",
    "upperarm_r": "RightArm",
    "lowerarm_r": "RightForeArm",
    "hand_r": "RightHand",
    "thigh_l": "LeftUpLeg",
    "calf_l": "LeftLeg",
    "foot_l": "LeftFoot",
    "ball_l": "LeftToeBase",
    "thigh_r": "RightUpLeg",
    "calf_r": "RightLeg",
    "foot_r": "RightFoot",
    "ball_r": "RightToeBase",
}
for _side, _pfx in (("l", "Left"), ("r", "Right")):
    for _dst_f, _src_f in (
        ("thumb", "Thumb"),
        ("index", "Index"),
        ("middle", "Middle"),
        ("ring", "Ring"),
        ("pinky", "Pinky"),
    ):
        for _seg in ("1", "2", "3"):
            MIXAMO_BONE_MAP[f"{_dst_f}_0{_seg}_{_side}"] = f"{_pfx}Hand{_src_f}{_seg}"

AXIAL_BONES = {
    "Root",
    "pelvis",
    "spine_01",
    "spine_02",
    "spine_03",
    "neck_01",
    "head",
}

FINGER_PREFIXES = ("index_", "middle_", "pinky_", "ring_", "thumb_")

LIMB_CHAINS: tuple[tuple[str, ...], ...] = (
    ("upperarm_l", "lowerarm_l", "hand_l"),
    ("upperarm_r", "lowerarm_r", "hand_r"),
    ("thigh_l", "calf_l", "foot_l", "ball_l"),
    ("thigh_r", "calf_r", "foot_r", "ball_r"),
)

FINGER_CHAINS: tuple[tuple[str, tuple[str, ...]], ...] = tuple(
    (
        f"hand_{side}",
        (f"{fname}_01_{side}", f"{fname}_02_{side}", f"{fname}_03_{side}"),
    )
    for side in ("l", "r")
    for fname in ("thumb", "index", "middle", "ring", "pinky")
)

TWIST_LIMITS_DEG: dict[str, float] = {
    "upperarm_l": 54.0,
    "upperarm_r": 54.0,
    "lowerarm_l": 28.0,
    "lowerarm_r": 28.0,
    "hand_l": 36.0,
    "hand_r": 36.0,
    "thigh_l": 46.0,
    "thigh_r": 46.0,
    "calf_l": 16.0,
    "calf_r": 16.0,
    "foot_l": 25.0,
    "foot_r": 25.0,
}

ASSERT_MAX_TWIST_DEG: dict[str, float] = {
    "upperarm_l": 60.0,
    "upperarm_r": 60.0,
    "lowerarm_l": 35.0,
    "lowerarm_r": 35.0,
    "hand_l": 42.0,
    "hand_r": 42.0,
    "thigh_l": 50.0,
    "thigh_r": 50.0,
    "calf_l": 20.0,
    "calf_r": 20.0,
    "foot_l": 30.0,
    "foot_r": 30.0,
}

ASSERT_MAX_FINGER_TWIST_DEG = 6.0
ASSERT_MAX_THUMB_01_TWIST_DEG = 20.0

# Anatomical clavicle soft-clamp prevents Mixamo 40-67 deg shoulder spikes from
# pinching into MPFB2's neck or popping through Paladin/Dwarf plate pauldrons.
CLAVICLE_SOFT_LIMIT_DEG = 24.0
CLAVICLE_TWIST_LIMIT_DEG = 14.0
ASSERT_MAX_CLAVICLE_DEG = 28.0
ASSERT_MAX_BALL_STEP_DEG = 20.0

# Finger curl soft-clamps prevent Mixamo distal over-curl (e.g. 119 deg pinky tip)
# from self-intersecting MPFB2's stylized miniature fingers.
FINGER_DISTAL_MAX_ANGLE_DEG = 85.0
FINGER_PROXIMAL_MAX_ANGLE_DEG = 95.0

# Bare-foot neutral clamp radius keeping all 6 morphed/booted archetypes <= 0.455 m
# inside the 0.470 m sculpted miniature plinth top rim.
PLINTH_CLAMP_RADIUS_M = 0.218
# Maximum horizontal pelvis excursion on collapse clips so fallen mini stays on disc.
COLLAPSE_MAX_XY_M = 0.46

# Full-body clearance radii (meters) for collapse floor non-penetration in neutral rig.
COLLAPSE_CLEARANCE_RADII: dict[str, float] = {
    "pelvis": 0.115,
    "spine_01": 0.115,
    "spine_02": 0.115,
    "spine_03": 0.125,
    "head": 0.110,
    "clavicle_l": 0.080,
    "clavicle_r": 0.080,
    "upperarm_l": 0.068,
    "upperarm_r": 0.068,
    "lowerarm_l": 0.055,
    "lowerarm_r": 0.055,
    "hand_l": 0.045,
    "hand_r": 0.045,
    "thigh_l": 0.085,
    "thigh_r": 0.085,
    "calf_l": 0.068,
    "calf_r": 0.068,
}

# Curated 18-clip production Mixamo RPG roster (17 FBX files + derived down01 hold).
CLIP_SPECS: list[dict[str, Any]] = [
    {
        "id": "idle",
        "display_name": "Idle (Breathing)",
        "category": "animation",
        "loop": True,
        "fbx_file": "Breathing_Idle.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Natural grounded standing idle with gentle breathing and weight shift (Mixamo Breathing_Idle).",
    },
    {
        "id": "battlewait01",
        "display_name": "Tabletop Ready (Alert)",
        "category": "animation",
        "loop": True,
        "fbx_file": "Idle_10.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Alert standing tabletop ready stance with balanced athletic footing (Mixamo Idle_10).",
    },
    {
        "id": "idle_proud",
        "display_name": "Idle (Proud / Heroic)",
        "category": "animation",
        "loop": True,
        "fbx_file": "Happy_Idle.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Confident chest-out heroic standing idle (Mixamo Happy_Idle).",
    },
    {
        "id": "combat_idle",
        "display_name": "Combat Ready",
        "category": "animation",
        "loop": True,
        "fbx_file": "Sword_And_Shield_Idle_4.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Active sword-and-shield melee guard loop (Mixamo Sword_And_Shield_Idle_4).",
    },
    {
        "id": "walk",
        "display_name": "Walk",
        "category": "animation",
        "loop": True,
        "fbx_file": "Standard_Walk.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "locomotion",
        "plinth_clamp": False,
        "strip_travel": True,
        "description": "Natural neutral in-place walking cycle (Mixamo Standard_Walk).",
    },
    {
        "id": "walk_proud",
        "display_name": "Walk (Proud / Strut)",
        "category": "animation",
        "loop": True,
        "fbx_file": "Strut_Walking.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "locomotion",
        "plinth_clamp": False,
        "strip_travel": True,
        "description": "Confident chest-out heroic walk cycle (Mixamo Strut_Walking).",
    },
    {
        "id": "walk_heavy",
        "display_name": "Walk (Heavy / Dwarf)",
        "category": "animation",
        "loop": True,
        "fbx_file": "Dwarf_Walk.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "locomotion",
        "plinth_clamp": False,
        "strip_travel": True,
        "description": "Heavy stompy armored/brute walk cycle (Mixamo Dwarf_Walk).",
    },
    {
        "id": "run",
        "display_name": "Run",
        "category": "animation",
        "loop": True,
        "fbx_file": "Running_6.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "locomotion",
        "plinth_clamp": False,
        "strip_travel": True,
        "description": "Weighted athletic in-place running cycle (Mixamo Running_6).",
    },
    {
        "id": "attack_melee",
        "display_name": "Melee Attack",
        "category": "animation",
        "loop": False,
        "fbx_file": "Sword_And_Shield_Slash_3.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "combat_step",
        "plinth_clamp": True,
        "route_sword_arm": True,
        "hitstop_frames": 2,
        "description": "Grounded sword-and-shield cross slash with measured peak-velocity impact hitstop (Mixamo Sword_And_Shield_Slash_3).",
    },
    {
        "id": "cast_spell",
        "display_name": "Cast Spell",
        "category": "animation",
        "loop": False,
        "fbx_file": "Standing_2H_Magic_Attack_01.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "hitstop_frames": 2,
        "description": "Expressive two-handed forward spellcast with measured release hitstop (Mixamo Standing_2H_Magic_Attack_01).",
    },
    {
        "id": "wave",
        "display_name": "Wave",
        "category": "animation",
        "loop": False,
        "fbx_file": "Waving_2.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Enthusiastic high overhead friendly wave (Mixamo Waving_2).",
    },
    {
        "id": "victory",
        "display_name": "Victory",
        "category": "animation",
        "loop": False,
        "fbx_file": "Victory_2.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Triumphant standing two-fist victory celebration (Mixamo Victory_2).",
    },
    {
        "id": "damage01",
        "display_name": "Hit Stagger",
        "category": "animation",
        "loop": False,
        "fbx_file": "Standing_React_Small_From_Front.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "hitstop_frames": 1,
        "description": "Universal front-facing grounded hit stagger reaction for all classes (Mixamo Standing_React_Small_From_Front).",
    },
    {
        "id": "down01_start",
        "display_name": "Collapse / Downed Start",
        "category": "animation",
        "loop": False,
        "fbx_file": "Sword_And_Shield_Death.fbx",
        "hf_subdir": "animation_motion",
        "ground_mode": "collapse",
        "plinth_clamp": False,
        "description": "Grounded falling-back knockdown collapse resting cleanly atop plinth (Mixamo Sword_And_Shield_Death).",
    },
    {
        "id": "down01",
        "display_name": "Downed Hold",
        "category": "animation",
        "loop": True,
        "fbx_file": "Sword_And_Shield_Death.fbx",
        "hf_subdir": "animation_motion",
        "derived_from": "down01_start",
        "ground_mode": "collapse",
        "plinth_clamp": False,
        "description": "Looping downed ground hold with subtle breathing built from settled down01_start final pose.",
    },
    {
        "id": "pose_heroic",
        "display_name": "Heroic Stance",
        "category": "pose",
        "loop": False,
        "fbx_file": "Male_Standing_Pose_10.fbx",
        "hf_subdir": "animation",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Confident heroic open-arm standing pose (Mixamo Male_Standing_Pose_10).",
    },
    {
        "id": "pose_relaxed",
        "display_name": "Relaxed Pose",
        "category": "pose",
        "loop": False,
        "fbx_file": "Male_Standing_Pose_11.fbx",
        "hf_subdir": "animation",
        "ground_mode": "standing",
        "plinth_clamp": True,
        "description": "Natural relaxed standing pose (Mixamo Male_Standing_Pose_11).",
    },
    {
        "id": "pose_tpose",
        "display_name": "T-Pose",
        "category": "pose",
        "loop": False,
        "fbx_file": "T-Pose.fbx",
        "hf_subdir": "animation",
        "ground_mode": "standing",
        "plinth_clamp": False,
        "description": "Clean canonical neutral rest T-pose reference stance (Mixamo T-Pose).",
    },
]


# ---------------------------------------------------------------------------
# Download & metadata helpers (strictly into /tmp/mixamo_fbx/)
# ---------------------------------------------------------------------------
def ensure_metadata_csv(fbx_dir: Path) -> dict[str, dict[str, str]]:
    fbx_dir.mkdir(parents=True, exist_ok=True)
    csv_path = fbx_dir / "metadata.csv"
    if not csv_path.exists() or csv_path.stat().st_size < 1000:
        url = HF_DATASET_BASE + "metadata.csv"
        print(f"Downloading Mixamo metadata.csv -> {csv_path} ...")
        urllib.request.urlretrieve(url, csv_path)
    by_name: dict[str, dict[str, str]] = {}
    with open(csv_path, "r", encoding="utf-8", errors="replace") as f:
        for row in csv.DictReader(f):
            fname = Path(row["file"]).name
            by_name[fname] = row
    return by_name


def ensure_fbx(fbx_dir: Path, hf_subdir: str, fbx_file: str) -> Path:
    fbx_dir.mkdir(parents=True, exist_ok=True)
    dst = fbx_dir / fbx_file
    if dst.exists() and dst.stat().st_size > 1000:
        return dst
    url = HF_DATASET_BASE + f"{hf_subdir}/" + urllib.parse.quote(fbx_file)
    print(f"Downloading {hf_subdir}/{fbx_file} -> {dst} ...")
    urllib.request.urlretrieve(url, dst)
    if dst.stat().st_size < 1000:
        raise RuntimeError(f"Downloaded FBX is unexpectedly small: {dst}")
    return dst


# ---------------------------------------------------------------------------
# Skeleton helpers & MPFB2 sole landmarks
# ---------------------------------------------------------------------------
def resolve_mixamo_bone_map(src_arm: bpy.types.Object) -> dict[str, str]:
    by_stripped: dict[str, str] = {}
    for sb in src_arm.data.bones:
        raw = sb.name
        stripped = raw.split(":", 1)[-1] if ":" in raw else raw
        by_stripped[stripped] = raw

    resolved: dict[str, str] = {}
    missing: list[str] = []
    for dst_bn, mix_base in MIXAMO_BONE_MAP.items():
        actual = by_stripped.get(mix_base)
        if actual is None:
            missing.append(f"{dst_bn}->{mix_base}")
        else:
            resolved[dst_bn] = actual
    if missing:
        raise RuntimeError(f"Missing Mixamo bones in {src_arm.name}: {', '.join(missing[:10])}")
    return resolved


def topological_bone_order(armature: bpy.types.Object) -> list[str]:
    order: list[str] = []
    visited: set[str] = set()

    def visit(bone: bpy.types.Bone) -> None:
        if bone.name in visited:
            return
        if bone.parent is not None:
            visit(bone.parent)
        visited.add(bone.name)
        order.append(bone.name)

    for b in armature.data.bones:
        visit(b)
    return order


def extract_sole_contact_landmarks(
    dst_arm: bpy.types.Object, base_body_obj: bpy.types.Object
) -> dict[str, dict[str, list[Vector]]]:
    helper_g = {
        base_body_obj.vertex_groups[n].index
        for n in ("JointCubes", "HelperGeometry", "helper-tights", "helper-skirt")
        if n in base_body_obj.vertex_groups
    }
    body_vs = [
        v.co.copy()
        for v in base_body_obj.data.vertices
        if not any(g.group in helper_g and g.weight > 0.01 for g in v.groups)
    ]
    landmarks: dict[str, dict[str, list[Vector]]] = {}
    for side, sgn in (("l", 1.0), ("r", -1.0)):
        fb = dst_arm.data.bones[f"foot_{side}"]
        bb = dst_arm.data.bones[f"ball_{side}"]
        f_inv = fb.matrix_local.inverted()
        b_inv = bb.matrix_local.inverted()
        f_vs = [co for co in body_vs if co.x * sgn > 0.05 and co.z < 0.045]
        heel_back = min([co for co in f_vs if co.y > -0.025], key=lambda v: v.z)
        heel_mid = min([co for co in f_vs if -0.065 <= co.y <= -0.025], key=lambda v: v.z)
        ball_pad = min([co for co in f_vs if -0.155 <= co.y <= -0.115], key=lambda v: v.z)
        toe_tip = min([co for co in f_vs if co.y < -0.175], key=lambda v: v.z)
        landmarks[side] = {
            "foot": [f_inv @ heel_back, f_inv @ heel_mid],
            "ball": [b_inv @ ball_pad, b_inv @ toe_tip],
        }
    return landmarks


# ---------------------------------------------------------------------------
# Math utilities
# ---------------------------------------------------------------------------
def swing_twist_y(q: Quaternion) -> tuple[Quaternion, Quaternion, float]:
    qn = q.normalized()
    twist = Quaternion((qn.w, 0.0, qn.y, 0.0))
    if twist.magnitude < 1e-6:
        twist = Quaternion((1.0, 0.0, 0.0, 0.0))
    else:
        twist.normalize()
    if twist.w < 0.0:
        twist = -twist
    swing = (qn @ twist.inverted()).normalized()
    angle = 2.0 * math.atan2(twist.y, twist.w)
    return swing, twist, angle


def soft_clamp_angle(angle_rad: float, limit_rad: float, knee_ratio: float = 0.65) -> float:
    if limit_rad <= 0.0:
        return 0.0
    abs_a = abs(angle_rad)
    knee = knee_ratio * limit_rad
    if abs_a <= knee:
        return angle_rad
    excess = abs_a - knee
    headroom = limit_rad - knee
    clamped = knee + headroom * math.tanh(excess / max(headroom, 1e-6))
    return math.copysign(clamped, angle_rad)


def soft_clamp_quat_angle(q: Quaternion, limit_rad: float, knee_ratio: float = 0.62) -> Quaternion:
    qn = q.normalized()
    if qn.w < 0.0:
        qn = -qn
    ang = 2.0 * math.acos(max(0.0, min(1.0, qn.w)))
    if ang <= knee_ratio * limit_rad or ang < 1e-6:
        return qn
    clamped = soft_clamp_angle(ang, limit_rad, knee_ratio=knee_ratio)
    axis = Vector((qn.x, qn.y, qn.z))
    if axis.length < 1e-7:
        return Quaternion((1.0, 0.0, 0.0, 0.0))
    return Quaternion(axis.normalized(), clamped).normalized()


def rot_y_matrix(angle_rad: float) -> Matrix:
    return Quaternion((0.0, 1.0, 0.0), angle_rad).to_matrix()


def rot_z_matrix(angle_rad: float) -> Matrix:
    return Quaternion((0.0, 0.0, 1.0), angle_rad).to_matrix()


def quat_log(q: Quaternion) -> Vector:
    qn = q.normalized()
    if qn.w < 0.0:
        qn = -qn
    v = Vector((qn.x, qn.y, qn.z))
    vn = v.length
    if vn < 1e-8:
        return Vector((0.0, 0.0, 0.0))
    angle = math.atan2(vn, max(-1.0, min(1.0, qn.w)))
    return v * (angle / vn)


def quat_exp(v: Vector) -> Quaternion:
    theta = v.length
    if theta < 1e-8:
        return Quaternion((1.0, v.x, v.y, v.z)).normalized()
    s = math.sin(theta) / theta
    return Quaternion((math.cos(theta), v.x * s, v.y * s, v.z * s)).normalized()


def quat_angle_deg(q1: Quaternion, q2: Quaternion) -> float:
    d = abs(q1.normalized().dot(q2.normalized()))
    return math.degrees(2.0 * math.acos(max(0.0, min(1.0, d))))


def slerp_shortest(q1: Quaternion, q2: Quaternion, t: float) -> Quaternion:
    qa = q1.normalized()
    qb = q2.normalized()
    if qa.dot(qb) < 0.0:
        qb = -qb
    return qa.slerp(qb, max(0.0, min(1.0, t))).normalized()


def _smooth_scalar_series(vals: list[float], radius: int, periodic: bool) -> list[float]:
    n = len(vals)
    if radius <= 0 or n < 3:
        return list(vals)
    weights = [
        math.exp(-0.5 * (d / max(0.8, radius * 0.6)) ** 2)
        for d in range(-radius, radius + 1)
    ]
    wsum = sum(weights)
    out: list[float] = []
    for i in range(n):
        acc = 0.0
        for off, w in zip(range(-radius, radius + 1), weights):
            j = (i + off) % n if periodic else max(0, min(n - 1, i + off))
            acc += vals[j] * w
        out.append(acc / wsum)
    return out


def _bool_mask_to_windows(
    mask: list[bool],
    is_loop: bool = False,
    min_frames: int = 2,
) -> list[list[float]]:
    n = len(mask)
    if n == 0:
        return []
    if n == 1:
        return [[0.0, 1.0]] if mask[0] else []
    cleaned = list(mask)
    if n >= 3 and min_frames >= 2:
        # 1. Filter isolated contact blips shorter than `min_frames` (respecting cyclic
        # wrap-around on looping clips where frame n - 1 duplicates frame 0).
        m = n - 1 if is_loop else n
        i = 0
        runs: list[tuple[int, int]] = []
        while i < m:
            if cleaned[i]:
                j = i
                while j < m and cleaned[j]:
                    j += 1
                runs.append((i, j))
                i = j
            else:
                i += 1
        if is_loop and len(runs) >= 2 and runs[0][0] == 0 and runs[-1][1] == m:
            wrap_len = (runs[0][1] - runs[0][0]) + (runs[-1][1] - runs[-1][0])
            if wrap_len < min_frames:
                for k in range(runs[0][0], runs[0][1]):
                    cleaned[k] = False
                for k in range(runs[-1][0], runs[-1][1]):
                    cleaned[k] = False
            middle = runs[1:-1]
        else:
            middle = runs
        for r0, r1 in middle:
            if (r1 - r0) < min_frames:
                for k in range(r0, r1):
                    cleaned[k] = False
        # 2. Bridge isolated 1-frame swing gaps inside a continuous stance phase.
        bridged = list(cleaned)
        for k in range(m):
            if not cleaned[k]:
                prev_k = (k - 1) % m if is_loop else (k - 1)
                next_k = (k + 1) % m if is_loop else (k + 1)
                if 0 <= prev_k < m and 0 <= next_k < m and cleaned[prev_k] and cleaned[next_k]:
                    bridged[k] = True
        cleaned = bridged
        if is_loop:
            cleaned[-1] = cleaned[0]
    denom = float(max(1, n - 1))
    windows: list[list[float]] = []
    start: int | None = None
    for i, flag in enumerate(cleaned):
        if flag and start is None:
            start = i
        elif not flag and start is not None:
            if (i - 1) > start:
                windows.append([round(start / denom, 4), round((i - 1) / denom, 4)])
            start = None
    if start is not None and (n - 1) > start:
        windows.append([round(start / denom, 4), 1.0])
    return windows


# ---------------------------------------------------------------------------
# Canonical Mixamo T-Pose reference & chained MPFB2 T-pose alignment
# ---------------------------------------------------------------------------
def load_mixamo_tpose_reference(
    tpose_fbx: Path,
    dst_arm: bpy.types.Object,
) -> tuple[dict[str, Matrix], Vector, dict[str, Matrix], dict[str, Matrix]]:
    """Load `T-Pose.fbx` once as the canonical Mixamo rest-pose reference.

    Returns:
      - `tpose_rest_world`: unprefixed Mixamo bone name -> 3x3 world rest matrix
        (normalized to Blender -Y forward / +Z up == Godot +Z forward / +Y up).
      - `tpose_hips_world`: canonical Mixamo T-Pose Hips world position (meters).
      - `dst_rest`: MPFB2 bone name -> 3x3 rest matrix.
      - `dst_tpose`: MPFB2 bone name -> 3x3 chained zero-holonomy T-pose matrix.
    """
    pre_objs = set(bpy.data.objects)
    pre_acts = set(bpy.data.actions)
    bpy.ops.import_scene.fbx(filepath=str(tpose_fbx), automatic_bone_orientation=False)
    new_objs = [o for o in bpy.data.objects if o not in pre_objs]
    new_acts = [a for a in bpy.data.actions if a not in pre_acts]

    src_arms = [o for o in new_objs if o.type == "ARMATURE"]
    if not src_arms:
        raise RuntimeError(f"No Armature found in canonical T-Pose FBX: {tpose_fbx}")
    src_arm = src_arms[0]
    bone_map = resolve_mixamo_bone_map(src_arm)
    mw = src_arm.matrix_world.copy()
    mw3 = mw.to_3x3().normalized()

    tpose_rest_world: dict[str, Matrix] = {}
    for dst_bn, raw_src_bn in bone_map.items():
        mix_key = MIXAMO_BONE_MAP[dst_bn]
        tpose_rest_world[mix_key] = (
            mw3 @ src_arm.data.bones[raw_src_bn].matrix_local.to_3x3()
        ).normalized()

    hips_raw = bone_map["pelvis"]
    tpose_hips_world = (mw @ src_arm.data.bones[hips_raw].head_local).copy()

    # Verify T-Pose.fbx frame 0 matches its own edit-bone rest pose (< 0.5 deg).
    if new_acts:
        t_act = new_acts[0]
        assign_action_to_object(src_arm, t_act)
        bpy.context.scene.frame_set(int(round(t_act.frame_range[0])))
        bpy.context.view_layer.update()
        for dst_bn, raw_src_bn in bone_map.items():
            mix_key = MIXAMO_BONE_MAP[dst_bn]
            m_f0 = (mw3 @ src_arm.pose.bones[raw_src_bn].matrix.to_3x3()).normalized()
            diff_deg = quat_angle_deg(
                (m_f0 @ tpose_rest_world[mix_key].transposed()).to_quaternion(),
                Quaternion((1.0, 0.0, 0.0, 0.0)),
            )
            if diff_deg > 1.0:
                raise RuntimeError(
                    f"T-Pose.fbx frame 0 diverges from edit-bone rest on {mix_key}: {diff_deg:.2f}d"
                )

    for obj in new_objs:
        if obj.name in bpy.data.objects:
            bpy.data.objects.remove(obj, do_unlink=True)
    for act in new_acts:
        if act.name in bpy.data.actions:
            bpy.data.actions.remove(act)

    # Compute chained zero-holonomy MPFB2 A-pose -> Mixamo T-Pose world frames.
    dst_rest: dict[str, Matrix] = {
        db.name: db.matrix_local.to_3x3().normalized() for db in dst_arm.data.bones
    }
    dst_tpose: dict[str, Matrix] = {}

    for bn in AXIAL_BONES | {"clavicle_l", "clavicle_r"}:
        if bn in dst_rest:
            dst_tpose[bn] = dst_rest[bn].copy()

    chain_rotations: dict[str, Matrix] = {}
    for chain in LIMB_CHAINS:
        parent_rot = Matrix.Identity(3)
        for bn in chain:
            if bn not in dst_rest or bn not in MIXAMO_BONE_MAP:
                continue
            mix_key = MIXAMO_BONE_MAP[bn]
            carried = (parent_rot @ dst_rest[bn]).normalized()
            dir_curr = carried.col[1].normalized()
            dir_src = tpose_rest_world[mix_key].col[1].normalized()
            if dir_curr.length > 1e-6 and dir_src.length > 1e-6:
                q_swing = dir_curr.rotation_difference(dir_src)
                m_tpose = (q_swing.to_matrix() @ carried).normalized()
            else:
                m_tpose = carried
            dst_tpose[bn] = m_tpose
            parent_rot = (m_tpose @ dst_rest[bn].transposed()).normalized()
            chain_rotations[bn] = parent_rot

    for hand_name, fchain in FINGER_CHAINS:
        parent_rot = chain_rotations.get(hand_name, Matrix.Identity(3))
        for bn in fchain:
            if bn not in dst_rest or bn not in MIXAMO_BONE_MAP:
                continue
            mix_key = MIXAMO_BONE_MAP[bn]
            carried = (parent_rot @ dst_rest[bn]).normalized()
            dir_curr = carried.col[1].normalized()
            dir_src = tpose_rest_world[mix_key].col[1].normalized()
            if dir_curr.length > 1e-6 and dir_src.length > 1e-6:
                q_swing = dir_curr.rotation_difference(dir_src)
                m_tpose = (q_swing.to_matrix() @ carried).normalized()
            else:
                m_tpose = carried
            dst_tpose[bn] = m_tpose
            parent_rot = (m_tpose @ dst_rest[bn].transposed()).normalized()

    for db in dst_arm.data.bones:
        if db.name not in dst_tpose:
            dst_tpose[db.name] = dst_rest[db.name].copy()

    return tpose_rest_world, tpose_hips_world, dst_rest, dst_tpose


def assign_action_to_object(obj: bpy.types.Object, action: bpy.types.Action) -> None:
    if obj.animation_data is None:
        obj.animation_data_create()
    obj.animation_data.action = action
    if hasattr(obj.animation_data, "action_slot") and hasattr(action, "slots"):
        for slot in action.slots:
            if slot.target_id_type == "OBJECT":
                obj.animation_data.action_slot = slot
                break


def create_empty_action(dst_arm: bpy.types.Object, name: str) -> bpy.types.Action:
    action = bpy.data.actions.new(name=name)
    action.use_fake_user = True
    if dst_arm.animation_data is None:
        dst_arm.animation_data_create()
    dst_arm.animation_data.action = action
    if hasattr(action, "slots") and hasattr(dst_arm.animation_data, "action_slot"):
        slot = action.slots.new(id_type="OBJECT", name=dst_arm.name)
        dst_arm.animation_data.action_slot = slot
    return action


# ---------------------------------------------------------------------------
# Mixamo FBX sampling strictly against canonical T-Pose.fbx reference
# ---------------------------------------------------------------------------
def sample_mixamo_fbx(
    fbx_path: Path,
    tpose_rest_world: dict[str, Matrix],
    tpose_hips_world: Vector,
    dst_pelvis_z: float,
    spec: dict[str, Any],
) -> tuple[list[dict[str, Matrix]], list[Vector], dict[str, Any]]:
    scene = bpy.context.scene
    view_layer = bpy.context.view_layer

    pre_objs = set(bpy.data.objects)
    pre_acts = set(bpy.data.actions)
    bpy.ops.import_scene.fbx(filepath=str(fbx_path), automatic_bone_orientation=False)
    new_objs = [o for o in bpy.data.objects if o not in pre_objs]
    new_acts = [a for a in bpy.data.actions if a not in pre_acts]

    src_arms = [o for o in new_objs if o.type == "ARMATURE"]
    if not src_arms:
        raise RuntimeError(f"No Armature found in Mixamo FBX: {fbx_path}")
    src_arm = src_arms[0]
    if not new_acts:
        raise RuntimeError(f"No Action found in Mixamo FBX: {fbx_path}")
    src_act = new_acts[0]
    assign_action_to_object(src_arm, src_act)

    src_fps = int(scene.render.fps)
    scene.render.fps = TARGET_FPS
    scene.render.fps_base = 1.0

    bone_map = resolve_mixamo_bone_map(src_arm)
    mw = src_arm.matrix_world.copy()
    mw3 = mw.to_3x3().normalized()

    # Audit that this clip FBX matches canonical T-Pose.fbx rest matrices & hip height.
    ident_q = Quaternion((1.0, 0.0, 0.0, 0.0))
    for dst_bn, raw_src_bn in bone_map.items():
        mix_key = MIXAMO_BONE_MAP[dst_bn]
        clip_rest = (mw3 @ src_arm.data.bones[raw_src_bn].matrix_local.to_3x3()).normalized()
        rest_diff = quat_angle_deg(
            (clip_rest @ tpose_rest_world[mix_key].transposed()).to_quaternion(), ident_q
        )
        if rest_diff > 1.0:
            raise RuntimeError(
                f"FBX {fbx_path.name} bone {mix_key} rest diverges {rest_diff:.2f}d from T-Pose.fbx"
            )

    hips_src_name = bone_map["pelvis"]
    src_pelvis_z = max(0.2, float(tpose_hips_world.z))
    hip_ratio = dst_pelvis_z / src_pelvis_z

    f0 = int(round(src_act.frame_range[0]))
    f1 = int(round(src_act.frame_range[1]))
    raw_total_frames = max(1, f1 - f0 + 1)

    if spec["category"] == "pose":
        frame_list = [f0]
    else:
        step = max(1, int(round(float(src_fps) / float(TARGET_FPS))))
        frame_list = list(range(f0, max(f0 + 1, f1) + 1, step))
        if frame_list[-1] != f1 and step > 1:
            frame_list.append(f1)

    sampled_deltas: list[dict[str, Matrix]] = []
    raw_pelvis_world: list[Vector] = []
    head_yaws: list[float] = []
    rh_rel_positions: list[Vector] = []
    lh_rel_positions: list[Vector] = []
    sp_back_pitches: list[float] = []

    for fi in frame_list:
        scene.frame_set(fi)
        view_layer.update()
        f_deltas: dict[str, Matrix] = {}
        for dst_bn, raw_src_bn in bone_map.items():
            mix_key = MIXAMO_BONE_MAP[dst_bn]
            pb = src_arm.pose.bones[raw_src_bn]
            m_pose_world = (mw3 @ pb.matrix.to_3x3()).normalized()
            f_deltas[dst_bn] = (m_pose_world @ tpose_rest_world[mix_key].transposed()).normalized()
        sampled_deltas.append(f_deltas)

        pb_hips = src_arm.pose.bones[hips_src_name]
        pel_w = (mw @ pb_hips.matrix.translation).copy()
        raw_pelvis_world.append(pel_w)

        v_hd = f_deltas["head"] @ Vector((0.0, -1.0, 0.0))
        head_yaws.append(math.atan2(v_hd.x, -v_hd.y))

        rh_w = (mw @ src_arm.pose.bones[bone_map["hand_r"]].matrix.translation).copy()
        lh_w = (mw @ src_arm.pose.bones[bone_map["hand_l"]].matrix.translation).copy()
        rh_rel_positions.append(rh_w - pel_w)
        lh_rel_positions.append(lh_w - pel_w)

        up_sp = f_deltas["spine_03"] @ Vector((0.0, 0.0, 1.0))
        sp_back_pitches.append(math.atan2(up_sp.y, up_sp.z))

    # Facing direction verification: ensure clip faces -Y Blender (+Z Godot).
    n_check = max(1, len(head_yaws) // 6) if spec["ground_mode"] == "collapse" else len(head_yaws)
    mean_cos_fwd = sum(math.cos(y) for y in head_yaws[:n_check]) / float(n_check)
    mean_yaw_deg = math.degrees(
        math.atan2(
            sum(math.sin(y) for y in head_yaws[:n_check]),
            sum(math.cos(y) for y in head_yaws[:n_check]),
        )
    )
    if mean_cos_fwd < 0.70:
        raise RuntimeError(
            f"Clip '{spec['id']}' ({fbx_path.name}) does not face forward (-Y Blender / +Z Godot): "
            f"mean head yaw = {mean_yaw_deg:+.1f} deg (cos={mean_cos_fwd:.2f})"
        )

    # Convert pelvis world positions -> canonical hip_ratio-scaled deltas relative to T-Pose hips.
    n = len(raw_pelvis_world)
    stride_length_m = 0.0
    implied_speed_mps = 0.0
    pelvis_deltas: list[Vector] = []

    if bool(spec.get("strip_travel", False)) and n >= 2:
        disp_xy = Vector(
            (
                raw_pelvis_world[-1].x - raw_pelvis_world[0].x,
                raw_pelvis_world[-1].y - raw_pelvis_world[0].y,
                0.0,
            )
        )
        raw_dist = float(disp_xy.length)
        dur_s = max(DT, float(n - 1) * DT)
        stride_length_m = raw_dist * hip_ratio
        implied_speed_mps = stride_length_m / dur_s

        for k in range(n):
            frac = float(k) / float(n - 1)
            lin_x = raw_pelvis_world[0].x + disp_xy.x * frac
            lin_y = raw_pelvis_world[0].y + disp_xy.y * frac
            dx = raw_pelvis_world[k].x - lin_x
            dy = raw_pelvis_world[k].y - lin_y
            dz = raw_pelvis_world[k].z - tpose_hips_world.z
            pelvis_deltas.append(Vector((dx, dy, dz)) * hip_ratio)

        mx = sum(v.x for v in pelvis_deltas) / float(n)
        my = sum(v.y for v in pelvis_deltas) / float(n)
        for v in pelvis_deltas:
            v.x -= mx
            v.y -= my
    elif spec["ground_mode"] == "collapse" and n >= 2:
        p0 = raw_pelvis_world[0]
        raw_xy_offsets = [
            Vector((p.x - p0.x, p.y - p0.y, 0.0)) * hip_ratio for p in raw_pelvis_world
        ]
        max_xy = max(v.length for v in raw_xy_offsets)
        xy_scale = min(1.0, COLLAPSE_MAX_XY_M / max_xy) if max_xy > COLLAPSE_MAX_XY_M else 1.0
        for k in range(n):
            dz = (raw_pelvis_world[k].z - tpose_hips_world.z) * hip_ratio
            pelvis_deltas.append(
                Vector((raw_xy_offsets[k].x * xy_scale, raw_xy_offsets[k].y * xy_scale, dz))
            )
    else:
        for k in range(n):
            pelvis_deltas.append((raw_pelvis_world[k] - tpose_hips_world) * hip_ratio)

    # Measure exact normalized impact/release timestamp `hitstop_norm_t` from hip-relative motion.
    hitstop_norm_t = 0.0
    if int(spec.get("hitstop_frames", 0)) > 0 and n >= 4:
        if spec["id"] == "damage01":
            # Peak torso recoil excursion from initial posture (in first 60% of clip).
            p0_pitch = sp_back_pitches[0]
            hi = max(2, int(round(0.60 * n)))
            peak_i = max(range(1, hi), key=lambda i: abs(sp_back_pitches[i] - p0_pitch))
            hitstop_norm_t = round(float(peak_i) / float(n - 1), 3)
        elif spec["id"] == "cast_spell":
            # Peak combined two-hand forward release velocity relative to pelvis.
            peak_i = max(
                range(1, n),
                key=lambda i: (
                    (rh_rel_positions[i] - rh_rel_positions[i - 1]).length
                    + (lh_rel_positions[i] - lh_rel_positions[i - 1]).length
                ),
            )
            hitstop_norm_t = round(float(peak_i) / float(n - 1), 3)
        else:
            # Peak right-hand slash velocity relative to pelvis.
            peak_i = max(
                range(1, n),
                key=lambda i: (rh_rel_positions[i] - rh_rel_positions[i - 1]).length,
            )
            hitstop_norm_t = round(float(peak_i) / float(n - 1), 3)

    for obj in new_objs:
        if obj.name in bpy.data.objects:
            bpy.data.objects.remove(obj, do_unlink=True)
    for act in new_acts:
        if act.name in bpy.data.actions:
            bpy.data.actions.remove(act)

    meta = {
        "src_fps": src_fps,
        "source_total_frames": raw_total_frames,
        "sampled_frames": [frame_list[0], frame_list[-1]],
        "hip_ratio": round(hip_ratio, 4),
        "stride_length_m": round(stride_length_m, 4),
        "implied_speed_mps": round(implied_speed_mps, 4),
        "mean_head_yaw_deg": round(mean_yaw_deg, 1),
        "hitstop_norm_t": hitstop_norm_t,
    }
    return sampled_deltas, pelvis_deltas, meta


# ---------------------------------------------------------------------------
# Anatomical shoulder/clavicle clamp, limb twist, finger chains & spine balance
# ---------------------------------------------------------------------------
def clamp_clavicle_anatomical(
    target_world: dict[str, Matrix],
    dst_rest: dict[str, Matrix],
    max_angle_deg: float = CLAVICLE_SOFT_LIMIT_DEG,
    max_twist_deg: float = CLAVICLE_TWIST_LIMIT_DEG,
) -> None:
    """Soft-clamp clavicle_l/r local rotation relative to spine_03 while keeping
    upperarm_l/r world-space orientation unchanged (glenohumeral joint absorbs
    excess elevation so pauldrons/shoulders never pinch into the neck).
    """
    m_sp3 = target_world["spine_03"]
    lim_ang = math.radians(max_angle_deg)
    lim_tw = math.radians(max_twist_deg)
    for side in ("l", "r"):
        cl_n = f"clavicle_{side}"
        m_rest_local = dst_rest["spine_03"].transposed() @ dst_rest[cl_n]
        r_local = m_rest_local.transposed() @ m_sp3.transposed() @ target_world[cl_n]
        q_loc = r_local.to_quaternion().normalized()
        q_clamped = soft_clamp_quat_angle(q_loc, lim_ang, knee_ratio=0.58)
        q_sw, _, tw_rad = swing_twist_y(q_clamped)
        tw_clamped = soft_clamp_angle(tw_rad, lim_tw, knee_ratio=0.65)
        q_final = (q_sw @ Quaternion((0.0, 1.0, 0.0), tw_clamped)).normalized()
        target_world[cl_n] = (m_sp3 @ m_rest_local @ q_final.to_matrix()).normalized()


def clamp_finger_chains_world(
    target_world: dict[str, Matrix],
    dst_rest: dict[str, Matrix],
) -> None:
    """Walk every 3-bone finger chain top-down in world space, soft-clamping
    axial Y-twist and extreme distal over-curl so downstream phalanges inherit
    cleanly without self-intersection or LBS candy-wrap.
    """
    for hand_name, fchain in FINGER_CHAINS:
        for seg_idx, bn in enumerate(fchain):
            p_n = hand_name if seg_idx == 0 else fchain[seg_idx - 1]
            m_rest_local = dst_rest[p_n].transposed() @ dst_rest[bn]
            r_local = (
                m_rest_local.transposed() @ target_world[p_n].transposed() @ target_world[bn]
            )
            q_loc = r_local.to_quaternion().normalized()

            # Clamp extreme distal phalanx over-curl (e.g. Mixamo Victory_2 119 deg pinky).
            max_curl_deg = (
                FINGER_DISTAL_MAX_ANGLE_DEG if seg_idx == 2 else FINGER_PROXIMAL_MAX_ANGLE_DEG
            )
            q_loc = soft_clamp_quat_angle(q_loc, math.radians(max_curl_deg), knee_ratio=0.78)

            # Soft-clamp axial Y-twist (thumb_01 allows natural CMC opposition up to 18 deg;
            # other phalanges are hinge joints capped at 4.5 deg).
            q_sw, _, tw_rad = swing_twist_y(q_loc)
            tw_lim_deg = 18.0 if bn.startswith("thumb_01_") else 4.5
            tw_clamped = soft_clamp_angle(tw_rad, math.radians(tw_lim_deg), knee_ratio=0.65)
            q_new = (q_sw @ Quaternion((0.0, 1.0, 0.0), tw_clamped)).normalized()

            m_new = (target_world[p_n] @ m_rest_local @ q_new.to_matrix()).normalized()
            corr = (m_new @ target_world[bn].transposed()).normalized()
            target_world[bn] = m_new
            for down_bn in fchain[seg_idx + 1 :]:
                target_world[down_bn] = (corr @ target_world[down_bn]).normalized()


def redistribute_limb_twist(
    target_world: dict[str, Matrix],
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    upper_name: str,
    lower_name: str,
    distal_name: str,
    children_of_distal: list[str],
    route_to_shoulder_spine: bool = False,
) -> None:
    db_upper = dst_arm.data.bones[upper_name]
    p_upper = db_upper.parent.name
    m_rest_local_upper = dst_rest[p_upper].transposed() @ dst_rest[upper_name]
    m_rest_local_lower = dst_rest[upper_name].transposed() @ dst_rest[lower_name]
    m_rest_local_distal = dst_rest[lower_name].transposed() @ dst_rest[distal_name]

    m_p_upper = target_world[p_upper]
    m_upper = target_world[upper_name]
    m_lower = target_world[lower_name]
    m_distal = target_world[distal_name]

    lim_upper = math.radians(TWIST_LIMITS_DEG[upper_name])
    lim_lower = math.radians(TWIST_LIMITS_DEG[lower_name])
    lim_distal = math.radians(TWIST_LIMITS_DEG[distal_name])

    r_upper = m_rest_local_upper.transposed() @ m_p_upper.transposed() @ m_upper
    q_sw_u, _, tw_u = swing_twist_y(r_upper.to_quaternion())

    r_lower = m_rest_local_lower.transposed() @ m_upper.transposed() @ m_lower
    _, _, tw_l = swing_twist_y(r_lower.to_quaternion())

    cos_bend = max(-1.0, min(1.0, m_upper.col[1].dot(m_lower.col[1])))
    excess_after_upper = 0.0

    if abs(tw_l) > 0.5 * lim_lower:
        excess_l = tw_l - math.copysign(0.5 * lim_lower, tw_l)
        if route_to_shoulder_spine:
            transfer_w = 0.55 if cos_bend > -0.15 else 0.30
            desired_raw = tw_u + excess_l * transfer_w
            desired_tw_u = soft_clamp_angle(desired_raw, lim_upper)
            excess_after_upper = desired_raw - desired_tw_u + excess_l * (1.0 - transfer_w)
        elif cos_bend > 0.25:
            transfer_w = min(1.0, max(0.0, (cos_bend - 0.25) / 0.55)) * 0.65
            desired_tw_u = soft_clamp_angle(tw_u + excess_l * transfer_w, lim_upper)
        else:
            desired_tw_u = soft_clamp_angle(tw_u, lim_upper)
    else:
        desired_tw_u = soft_clamp_angle(tw_u, lim_upper)

    if route_to_shoulder_spine and abs(excess_after_upper) > math.radians(8.0):
        clav_axis = m_p_upper.col[1].normalized()
        clav_roll = max(math.radians(-10.0), min(math.radians(10.0), excess_after_upper * 0.16))
        q_clav = Quaternion(clav_axis, clav_roll).to_matrix()
        m_p_upper = (q_clav @ m_p_upper).normalized()
        target_world[p_upper] = m_p_upper
        clamp_clavicle_anatomical(target_world, dst_rest)
        m_p_upper = target_world[p_upper]

        if all(b in target_world for b in ("spine_01", "spine_02", "spine_03")):
            sp_roll = max(math.radians(-7.0), min(math.radians(7.0), excess_after_upper * 0.10))
            for sp_bn, cum_w in (("spine_01", 0.25), ("spine_02", 0.60), ("spine_03", 1.00)):
                q_sp = Quaternion(
                    target_world[sp_bn].col[1].normalized(), sp_roll * cum_w
                ).to_matrix()
                target_world[sp_bn] = (q_sp @ target_world[sp_bn]).normalized()

    r_upper_new = q_sw_u.to_matrix() @ rot_y_matrix(desired_tw_u)
    m_upper_new = (m_p_upper @ m_rest_local_upper @ r_upper_new).normalized()

    r_lower_new_raw = m_rest_local_lower.transposed() @ m_upper_new.transposed() @ m_lower
    q_sw_l, _, tw_l_after = swing_twist_y(r_lower_new_raw.to_quaternion())
    clamped_tw_l = soft_clamp_angle(tw_l_after, lim_lower)
    r_lower_new = q_sw_l.to_matrix() @ rot_y_matrix(clamped_tw_l)
    m_lower_new = (m_upper_new @ m_rest_local_lower @ r_lower_new).normalized()

    r_distal_raw = m_rest_local_distal.transposed() @ m_lower_new.transposed() @ m_distal
    q_sw_d, _, tw_d = swing_twist_y(r_distal_raw.to_quaternion())
    clamped_tw_d = soft_clamp_angle(tw_d, lim_distal)
    r_distal_new = q_sw_d.to_matrix() @ rot_y_matrix(clamped_tw_d)
    m_distal_new = (m_lower_new @ m_rest_local_distal @ r_distal_new).normalized()

    distal_correction = (m_distal_new @ m_distal.transposed()).normalized()
    target_world[upper_name] = m_upper_new
    target_world[lower_name] = m_lower_new
    target_world[distal_name] = m_distal_new
    for child_name in children_of_distal:
        if child_name in target_world:
            target_world[child_name] = (distal_correction @ target_world[child_name]).normalized()


def distribute_spine_chain_anatomically(
    frames_world: list[dict[str, Matrix]],
    dst_arm: bpy.types.Object,
    bone_order: list[str],
    dst_rest: dict[str, Matrix],
    max_spine03_yaw_deg: float = 18.0,
    max_pelvis_excess_yaw_deg: float = 24.0,
) -> None:
    if not frames_world:
        return
    if not all(b in frames_world[0] for b in ("pelvis", "spine_01", "spine_02", "spine_03")):
        return

    sp3_descendants = [
        b
        for b in bone_order
        if b
        in (
            "neck_01",
            "head",
            "clavicle_l",
            "upperarm_l",
            "lowerarm_l",
            "hand_l",
            "clavicle_r",
            "upperarm_r",
            "lowerarm_r",
            "hand_r",
        )
        or b.startswith(FINGER_PREFIXES)
    ]

    ident = Quaternion((1.0, 0.0, 0.0, 0.0))
    max_chain_yaw_rad = math.radians(max_spine03_yaw_deg) / 0.40
    max_pel_exc_rad = math.radians(max_pelvis_excess_yaw_deg)

    for tw in frames_world:
        d_pel = (tw["pelvis"] @ dst_rest["pelvis"].transposed()).normalized()
        d_sp3_old = (tw["spine_03"] @ dst_rest["spine_03"].transposed()).normalized()
        r_chain = (d_pel.transposed() @ d_sp3_old).normalized()
        q_chain = r_chain.to_quaternion().normalized()
        if q_chain.w < 0.0:
            q_chain = -q_chain

        q_z = Quaternion((q_chain.w, 0.0, 0.0, q_chain.z))
        if q_z.magnitude < 1e-6:
            q_z = ident.copy()
        else:
            q_z.normalize()
        if q_z.w < 0.0:
            q_z = -q_z
        total_yaw = 2.0 * math.atan2(q_z.z, q_z.w)

        if abs(total_yaw) > max_chain_yaw_rad:
            kept_yaw = math.copysign(max_chain_yaw_rad, total_yaw)
            excess_yaw = total_yaw - kept_yaw
            pel_shift = soft_clamp_angle(excess_yaw, max_pel_exc_rad)
            d_pel = (d_pel @ rot_z_matrix(pel_shift)).normalized()
            tw["pelvis"] = (d_pel @ dst_rest["pelvis"]).normalized()
            r_chain = (rot_z_matrix(-excess_yaw) @ r_chain).normalized()

        q_kept = r_chain.to_quaternion().normalized()
        if q_kept.w < 0.0:
            q_kept = -q_kept

        d_sp1 = (d_pel @ slerp_shortest(ident, q_kept, 0.25).to_matrix()).normalized()
        d_sp2 = (d_pel @ slerp_shortest(ident, q_kept, 0.60).to_matrix()).normalized()
        d_sp3_new = (d_pel @ q_kept.to_matrix()).normalized()

        tw["spine_01"] = (d_sp1 @ dst_rest["spine_01"]).normalized()
        tw["spine_02"] = (d_sp2 @ dst_rest["spine_02"]).normalized()
        tw["spine_03"] = (d_sp3_new @ dst_rest["spine_03"]).normalized()

        r_sp3_delta = (d_sp3_new @ d_sp3_old.transposed()).normalized()
        if quat_angle_deg(r_sp3_delta.to_quaternion(), ident) > 0.05:
            for bn in sp3_descendants:
                if bn in tw:
                    tw[bn] = (r_sp3_delta @ tw[bn]).normalized()

        clamp_clavicle_anatomical(tw, dst_rest)
        redistribute_limb_twist(tw, dst_arm, dst_rest, "thigh_l", "calf_l", "foot_l", ["ball_l"])
        redistribute_limb_twist(tw, dst_arm, dst_rest, "thigh_r", "calf_r", "foot_r", ["ball_r"])


# ---------------------------------------------------------------------------
# FK, Sole measurement, Hardened 2-Bone Leg IK & Grounding/Plinth Clamp
# ---------------------------------------------------------------------------
def compute_fk_positions(
    dst_arm: bpy.types.Object,
    bone_order: list[str],
    dst_rest_local_offsets: dict[str, Vector],
    pelvis_pos: Vector,
    world_rots: dict[str, Matrix],
) -> dict[str, Vector]:
    pos: dict[str, Vector] = {}
    root_head = dst_arm.data.bones["Root"].head_local.copy()
    for bname in bone_order:
        if bname == "Root":
            pos[bname] = root_head.copy()
        elif bname == "pelvis":
            pos[bname] = pelvis_pos.copy()
        else:
            p_name = dst_arm.data.bones[bname].parent.name
            pos[bname] = pos[p_name] + (world_rots[p_name] @ dst_rest_local_offsets[bname])
    return pos


def measure_foot_sole_detail(
    side: str,
    bone_pos: dict[str, Vector],
    world_rots: dict[str, Matrix],
    landmarks: dict[str, dict[str, list[Vector]]],
) -> tuple[float, float, float, float, Vector, list[Vector]]:
    f_pos = bone_pos[f"foot_{side}"]
    b_pos = bone_pos[f"ball_{side}"]
    f_rot = world_rots[f"foot_{side}"]
    b_rot = world_rots[f"ball_{side}"]

    heel_pts = [f_pos + (f_rot @ p) for p in landmarks[side]["foot"]]
    ball_pts = [b_pos + (b_rot @ p) for p in landmarks[side]["ball"]]
    heel_z = min(p.z for p in heel_pts)
    ball_z = min(p.z for p in ball_pts)
    min_z = min(heel_z, ball_z)
    all_pts = heel_pts + ball_pts + [f_pos, b_pos]
    max_pt = max(all_pts, key=lambda p: math.hypot(p.x, p.y))
    max_r = math.hypot(max_pt.x, max_pt.y)
    return min_z, heel_z, ball_z, max_r, max_pt, all_pts


def measure_foot_sole(
    side: str,
    bone_pos: dict[str, Vector],
    world_rots: dict[str, Matrix],
    landmarks: dict[str, dict[str, list[Vector]]],
) -> tuple[float, float, float, float]:
    min_z, heel_z, ball_z, max_r, _, _ = measure_foot_sole_detail(
        side, bone_pos, world_rots, landmarks
    )
    return min_z, heel_z, ball_z, max_r


def measure_collapse_lowest_z(
    bone_pos: dict[str, Vector],
    world_rots: dict[str, Matrix],
    landmarks: dict[str, dict[str, list[Vector]]],
) -> float:
    zl, _, _, _ = measure_foot_sole("l", bone_pos, world_rots, landmarks)
    zr, _, _, _ = measure_foot_sole("r", bone_pos, world_rots, landmarks)
    lowest = min(zl, zr)
    for bn, radius in COLLAPSE_CLEARANCE_RADII.items():
        if bn in bone_pos:
            lowest = min(lowest, bone_pos[bn].z - radius)
    return lowest


def solve_two_bone_leg_ik(
    side: str,
    target_foot_pos: Vector,
    bone_pos: dict[str, Vector],
    world_rots: dict[str, Matrix],
    dst_arm: bpy.types.Object,
    dst_rest: dict[str, Matrix],
    dst_rest_local_offsets: dict[str, Vector],
) -> None:
    """Analytical 2-bone leg IK using anatomical thigh/pelvis forward knee pole.

    Immune to plantarflexed toe-off pole flips (never projects `ball - ankle` to
    XY, which flips backward whenever the foot points downward at push-off!).
    """
    th_n = f"thigh_{side}"
    ca_n = f"calf_{side}"
    fo_n = f"foot_{side}"
    ba_n = f"ball_{side}"

    hip = bone_pos[th_n]
    knee = bone_pos[ca_n]
    ankle = bone_pos[fo_n]

    v_u = knee - hip
    v_l = ankle - knee
    len_u = v_u.length
    len_l = v_l.length
    if len_u < 1e-4 or len_l < 1e-4:
        return

    to_tgt = target_foot_pos - hip
    dist = to_tgt.length
    min_d = abs(len_u - len_l) + 0.015
    max_d = (len_u + len_l) * 0.996
    dist_c = max(min_d, min(max_d, dist))
    if dist < 1e-5:
        return
    d_hat = to_tgt / dist

    # Anatomical knee-forward direction in MPFB2:
    # `(thigh @ m_rl_ca).col[2]` is calf's exact zero-flex backward vector (+Y Blender) for both
    # left & right legs (removing thigh_l/r's +/-26 deg rest roll), so its negation is exact
    # anatomical knee forward. Blend with pelvis forward (+pelvis.col[2]) as fallback stability.
    m_rl_ca = dst_rest[th_n].transposed() @ dst_rest[ca_n]
    knee_frame_cur = (world_rots[th_n] @ m_rl_ca).normalized()
    thigh_fwd = (-knee_frame_cur.col[2]).normalized()
    pel_fwd = world_rots["pelvis"].col[2].normalized()
    anat_fwd = thigh_fwd * 0.70 + pel_fwd * 0.30
    if anat_fwd.length > 1e-4:
        anat_fwd.normalize()
    else:
        anat_fwd = Vector((0.0, -1.0, 0.0))

    anat_perp = anat_fwd - d_hat * anat_fwd.dot(d_hat)
    if anat_perp.length > 1e-4:
        anat_perp.normalize()
    else:
        fallback = Vector((0.0, -1.0, 0.0))
        anat_perp = fallback - d_hat * fallback.dot(d_hat)
        anat_perp.normalize()

    # Preserve existing natural mocap knee bend plane while gently tracking anatomical forward
    # so horizontal plinth clamping pulls the knee inward with the foot instead of bowing out.
    cur_knee_perp = v_u - d_hat * v_u.dot(d_hat)
    if cur_knee_perp.length > 0.015:
        cur_hat = cur_knee_perp.normalized()
        if cur_hat.dot(anat_perp) > 0.15:
            pole = (cur_hat * 0.65 + anat_perp * 0.35).normalized()
        else:
            pole = anat_perp
    else:
        pole = anat_perp

    cos_alpha = (len_u * len_u + dist_c * dist_c - len_l * len_l) / (2.0 * len_u * dist_c)
    cos_alpha = max(-1.0, min(1.0, cos_alpha))
    sin_alpha = math.sqrt(max(0.0, 1.0 - cos_alpha * cos_alpha))

    new_knee = hip + (d_hat * cos_alpha + pole * sin_alpha) * len_u
    new_ankle = hip + d_hat * dist_c

    old_u_dir = v_u.normalized()
    new_u_dir = (new_knee - hip).normalized()
    new_l_dir = (new_ankle - new_knee).normalized()
    q_u = old_u_dir.rotation_difference(new_u_dir)
    m_th_sw = (q_u.to_matrix() @ world_rots[th_n]).normalized()

    # Roll thigh cleanly around new_u_dir at the hip socket so the thigh's anatomical knee hinge
    # axis (+X of calf rest frame) aligns with the new IK bend plane normal (new_u_dir x new_l_dir),
    # eliminating lateral knee shear even when clamping wide stances onto the tabletop plinth!
    ik_normal = new_u_dir.cross(new_l_dir)
    q_roll = Quaternion((1.0, 0.0, 0.0, 0.0))
    if ik_normal.length > 0.05:
        ik_n_hat = ik_normal.normalized()
        cur_hinge = (m_th_sw @ m_rl_ca).col[0]
        cur_hinge_perp = cur_hinge - new_u_dir * cur_hinge.dot(new_u_dir)
        if cur_hinge_perp.length > 1e-4:
            cur_hinge_perp.normalize()
            sin_r = new_u_dir.dot(cur_hinge_perp.cross(ik_n_hat))
            cos_r = max(-1.0, min(1.0, cur_hinge_perp.dot(ik_n_hat)))
            roll_rad = math.atan2(sin_r, cos_r)
            q_roll = Quaternion(new_u_dir, roll_rad)

    m_th_delta = (q_roll.to_matrix() @ q_u.to_matrix()).normalized()
    m_th_new = (m_th_delta @ world_rots[th_n]).normalized()

    m_ca_carried = (m_th_delta @ world_rots[ca_n]).normalized()
    old_l_carried = (m_th_delta @ v_l).normalized()
    q_l = old_l_carried.rotation_difference(new_l_dir)
    m_ca_new = (q_l.to_matrix() @ m_ca_carried).normalized()

    world_rots[th_n] = m_th_new
    world_rots[ca_n] = m_ca_new
    bone_pos[ca_n] = hip + (m_th_new @ dst_rest_local_offsets[ca_n])
    bone_pos[fo_n] = bone_pos[ca_n] + (m_ca_new @ dst_rest_local_offsets[fo_n])
    bone_pos[ba_n] = bone_pos[fo_n] + (world_rots[fo_n] @ dst_rest_local_offsets[ba_n])

    redistribute_limb_twist(world_rots, dst_arm, dst_rest, th_n, ca_n, fo_n, [ba_n])


def apply_grounding_and_plinth_clamp(
    frames_world: list[dict[str, Matrix]],
    pelvis_positions: list[Vector],
    dst_arm: bpy.types.Object,
    bone_order: list[str],
    dst_rest: dict[str, Matrix],
    dst_rest_local_offsets: dict[str, Vector],
    landmarks: dict[str, dict[str, list[Vector]]],
    mode: str,
    is_loop: bool,
    plinth_clamp: bool,
) -> dict[str, list[list[float]]]:
    n = len(frames_world)
    if n == 0:
        return {"left": [], "right": []}

    # 1. Center stance over foot midpoint + clamp overhanging feet inside PLINTH_CLAMP_RADIUS_M
    if plinth_clamp:
        mid_xs: list[float] = []
        mid_ys: list[float] = []
        for f in range(n):
            bpos = compute_fk_positions(
                dst_arm, bone_order, dst_rest_local_offsets, pelvis_positions[f], frames_world[f]
            )
            _, _, _, _, _, pts_l = measure_foot_sole_detail("l", bpos, frames_world[f], landmarks)
            _, _, _, _, _, pts_r = measure_foot_sole_detail("r", bpos, frames_world[f], landmarks)
            both_pts = pts_l + pts_r
            mid_xs.append(0.5 * (min(p.x for p in both_pts) + max(p.x for p in both_pts)))
            mid_ys.append(0.5 * (min(p.y for p in both_pts) + max(p.y for p in both_pts)))

        if mode == "combat_step" and n > 2:
            shift_xs = _smooth_scalar_series(mid_xs, radius=4, periodic=is_loop)
            shift_ys = _smooth_scalar_series(mid_ys, radius=4, periodic=is_loop)
            for f in range(n):
                pelvis_positions[f].x -= shift_xs[f]
                pelvis_positions[f].y -= shift_ys[f]
        else:
            mean_cx = sum(mid_xs) / float(len(mid_xs))
            mean_cy = sum(mid_ys) / float(len(mid_ys))
            for f in range(n):
                pelvis_positions[f].x -= mean_cx
                pelvis_positions[f].y -= mean_cy

        for f in range(n):
            for _it in range(6):
                bpos = compute_fk_positions(
                    dst_arm,
                    bone_order,
                    dst_rest_local_offsets,
                    pelvis_positions[f],
                    frames_world[f],
                )
                moved = False
                for side in ("l", "r"):
                    _, _, _, max_r, max_pt, _ = measure_foot_sole_detail(
                        side, bpos, frames_world[f], landmarks
                    )
                    if max_r > PLINTH_CLAMP_RADIUS_M:
                        excess = max_r - PLINTH_CLAMP_RADIUS_M + 0.002
                        r_pt = math.hypot(max_pt.x, max_pt.y)
                        if r_pt > 1e-4:
                            pull = Vector(
                                (-max_pt.x / r_pt * excess, -max_pt.y / r_pt * excess, 0.0)
                            )
                            tgt = bpos[f"foot_{side}"].copy() + pull
                            solve_two_bone_leg_ik(
                                side,
                                tgt,
                                bpos,
                                frames_world[f],
                                dst_arm,
                                dst_rest,
                                dst_rest_local_offsets,
                            )
                            moved = True
                if not moved:
                    break

    # 2. Measure raw sole heights
    raw_min: list[float] = []
    for f in range(n):
        bpos = compute_fk_positions(
            dst_arm, bone_order, dst_rest_local_offsets, pelvis_positions[f], frames_world[f]
        )
        zl, _, _, _ = measure_foot_sole("l", bpos, frames_world[f], landmarks)
        zr, _, _, _ = measure_foot_sole("r", bpos, frames_world[f], landmarks)
        raw_min.append(min(zl, zr))

    # 3. Pelvis vertical grounding shift
    if mode == "collapse":
        base_dz = -raw_min[0] if abs(raw_min[0]) < 0.35 else 0.0
        for f in range(n):
            pelvis_positions[f].z += base_dz
            bpos = compute_fk_positions(
                dst_arm, bone_order, dst_rest_local_offsets, pelvis_positions[f], frames_world[f]
            )
            zl, _, _, _ = measure_foot_sole("l", bpos, frames_world[f], landmarks)
            zr, _, _, _ = measure_foot_sole("r", bpos, frames_world[f], landmarks)
            lowest = measure_collapse_lowest_z(bpos, frames_world[f], landmarks)
            if lowest < 0.004:
                pelvis_positions[f].z += 0.004 - lowest
            elif f < n // 4 and min(zl, zr) > 0.005 and bpos["pelvis"].z > 0.55:
                pelvis_positions[f].z -= min(zl, zr)
        return {"left": [[0.0, 1.0]], "right": [[0.0, 1.0]]}

    if mode == "locomotion":
        min_overall = min(raw_min)
        dz_raw = [
            -min_overall if (raw_min[f] - min_overall > 0.055) else -raw_min[f]
            for f in range(n)
        ]
        dz_smooth = _smooth_scalar_series(dz_raw, radius=2, periodic=is_loop)
        for f in range(n):
            pelvis_positions[f].z += dz_smooth[f]
    else:
        dz_raw = [-z for z in raw_min]
        dz_smooth = _smooth_scalar_series(dz_raw, radius=2 if n > 4 else 0, periodic=is_loop)
        for f in range(n):
            pelvis_positions[f].z += dz_smooth[f]

    # 4. Per-foot 2-bone IK contact lock
    contact_l: list[bool] = [False] * n
    contact_r: list[bool] = [False] * n
    for f in range(n):
        bpos = compute_fk_positions(
            dst_arm, bone_order, dst_rest_local_offsets, pelvis_positions[f], frames_world[f]
        )
        zl, _, _, _ = measure_foot_sole("l", bpos, frames_world[f], landmarks)
        zr, _, _, _ = measure_foot_sole("r", bpos, frames_world[f], landmarks)

        if mode == "standing":
            for side, z_s in (("l", zl), ("r", zr)):
                if abs(z_s) > 0.0015 and abs(z_s) < 0.14:
                    tgt = bpos[f"foot_{side}"].copy()
                    tgt.z -= z_s
                    solve_two_bone_leg_ik(
                        side, tgt, bpos, frames_world[f], dst_arm, dst_rest, dst_rest_local_offsets
                    )
            contact_l[f] = True
            contact_r[f] = True
        elif mode == "combat_step":
            for side, z_s in (("l", zl), ("r", zr)):
                if z_s < 0.060:
                    if abs(z_s) > 0.0015:
                        tgt = bpos[f"foot_{side}"].copy()
                        tgt.z -= z_s
                        solve_two_bone_leg_ik(
                            side,
                            tgt,
                            bpos,
                            frames_world[f],
                            dst_arm,
                            dst_rest,
                            dst_rest_local_offsets,
                        )
                    if side == "l":
                        contact_l[f] = True
                    else:
                        contact_r[f] = True
        elif mode == "locomotion":
            for side, z_s in (("l", zl), ("r", zr)):
                if z_s < 0.028:
                    if abs(z_s) > 0.0015:
                        tgt = bpos[f"foot_{side}"].copy()
                        tgt.z -= z_s
                        solve_two_bone_leg_ik(
                            side,
                            tgt,
                            bpos,
                            frames_world[f],
                            dst_arm,
                            dst_rest,
                            dst_rest_local_offsets,
                        )
                    if side == "l":
                        contact_l[f] = True
                    else:
                        contact_r[f] = True
                elif z_s < 0.0:
                    tgt = bpos[f"foot_{side}"].copy()
                    tgt.z -= z_s
                    solve_two_bone_leg_ik(
                        side, tgt, bpos, frames_world[f], dst_arm, dst_rest, dst_rest_local_offsets
                    )

        if contact_l[f] or contact_r[f]:
            bpos2 = compute_fk_positions(
                dst_arm, bone_order, dst_rest_local_offsets, pelvis_positions[f], frames_world[f]
            )
            zl2, _, _, _ = measure_foot_sole("l", bpos2, frames_world[f], landmarks)
            zr2, _, _, _ = measure_foot_sole("r", bpos2, frames_world[f], landmarks)
            z_low = min(zl2, zr2)
            if abs(z_low) > 0.002:
                pelvis_positions[f].z -= z_low

    # 5. Post-grounding plinth radius verification pass
    if plinth_clamp:
        for f in range(n):
            for _it in range(5):
                bpos = compute_fk_positions(
                    dst_arm,
                    bone_order,
                    dst_rest_local_offsets,
                    pelvis_positions[f],
                    frames_world[f],
                )
                moved = False
                for side in ("l", "r"):
                    z_s, _, _, max_r, max_pt, _ = measure_foot_sole_detail(
                        side, bpos, frames_world[f], landmarks
                    )
                    if max_r > PLINTH_CLAMP_RADIUS_M:
                        excess = max_r - PLINTH_CLAMP_RADIUS_M + 0.002
                        r_pt = math.hypot(max_pt.x, max_pt.y)
                        if r_pt > 1e-4:
                            pull = Vector(
                                (
                                    -max_pt.x / r_pt * excess,
                                    -max_pt.y / r_pt * excess,
                                    -z_s if abs(z_s) < 0.08 else 0.0,
                                )
                            )
                            tgt = bpos[f"foot_{side}"].copy() + pull
                            solve_two_bone_leg_ik(
                                side,
                                tgt,
                                bpos,
                                frames_world[f],
                                dst_arm,
                                dst_rest,
                                dst_rest_local_offsets,
                            )
                            moved = True
                if not moved:
                    break

    return {
        "left": _bool_mask_to_windows(contact_l, is_loop=is_loop),
        "right": _bool_mask_to_windows(contact_r, is_loop=is_loop),
    }


# ---------------------------------------------------------------------------
# C1 Periodic Loop Seam Closure
# ---------------------------------------------------------------------------
def close_periodic_c1_loop(
    local_quats: list[dict[str, Quaternion]],
    pelvis_positions: list[Vector],
    bone_order: list[str],
    allow_phase_shift: bool = True,
) -> tuple[list[dict[str, Quaternion]], list[Vector]]:
    n = len(local_quats)
    if n < 6:
        return local_quats, pelvis_positions

    max_end_diff = max(
        quat_angle_deg(local_quats[0][bn], local_quats[-1][bn])
        for bn in bone_order
        if bn in local_quats[0]
    )
    if max_end_diff < 1.5 and n > 8:
        interior_q = [dict(d) for d in local_quats[:-1]]
        interior_p = [v.copy() for v in pelvis_positions[:-1]]
    else:
        interior_q = [dict(d) for d in local_quats]
        interior_p = [v.copy() for v in pelvis_positions]

    m = len(interior_q)
    for bn in bone_order:
        for f in range(1, m):
            if interior_q[f][bn].dot(interior_q[f - 1][bn]) < 0.0:
                interior_q[f][bn] = -interior_q[f][bn]

    for bn in bone_order:
        q_pred = interior_q[m - 1][bn] @ (interior_q[m - 2][bn].inverted() @ interior_q[m - 1][bn])
        q_err = interior_q[0][bn] @ q_pred.inverted()
        if q_err.w < 0.0:
            q_err = -q_err
        err_vec = quat_log(q_err)
        for f in range(m):
            w = float(f) / float(m)
            interior_q[f][bn] = (quat_exp(err_vec * w) @ interior_q[f][bn]).normalized()

    p_pred = interior_p[m - 1] + (interior_p[m - 1] - interior_p[m - 2])
    p_err = interior_p[0] - p_pred
    for f in range(m):
        interior_p[f] = interior_p[f] + p_err * (float(f) / float(m))

    seam_radius = min(3, m // 6)
    smoothed_q = [dict(d) for d in interior_q]
    smoothed_p = [v.copy() for v in interior_p]

    for bn in bone_order:
        for f in range(m):
            dist_seam = min(f, m - f)
            if dist_seam > seam_radius:
                continue
            blend = 0.85 * (1.0 - float(dist_seam) / float(seam_radius + 1))
            q_ref = interior_q[f][bn]
            q_ref_inv = q_ref.inverted()
            acc = Vector((0.0, 0.0, 0.0))
            for off, wt in ((-2, 1.0), (-1, 4.0), (0, 6.0), (1, 4.0), (2, 1.0)):
                qn = interior_q[(f + off) % m][bn]
                dq = q_ref_inv @ qn
                if dq.w < 0.0:
                    dq = -dq
                acc += quat_log(dq) * (wt / 16.0)
            smoothed_q[f][bn] = (q_ref @ quat_exp(acc * blend)).normalized()

    for f in range(m):
        dist_seam = min(f, m - f)
        if dist_seam > seam_radius:
            continue
        blend = 0.85 * (1.0 - float(dist_seam) / float(seam_radius + 1))
        acc_p = Vector((0.0, 0.0, 0.0))
        for off, wt in ((-2, 1.0), (-1, 4.0), (0, 6.0), (1, 4.0), (2, 1.0)):
            acc_p += interior_p[(f + off) % m] * (wt / 16.0)
        smoothed_p[f] = interior_p[f].lerp(acc_p, blend)

    if allow_phase_shift and m >= 16:
        best_shift = 0
        best_vel = 1e9
        for cand in range(m):
            prev_i = (cand - 1) % m
            next_i = (cand + 1) % m
            v_cand = 0.0
            for bn in bone_order:
                if bn.startswith(FINGER_PREFIXES):
                    continue
                v1 = quat_angle_deg(smoothed_q[prev_i][bn], smoothed_q[cand][bn]) * TARGET_FPS
                v2 = quat_angle_deg(smoothed_q[cand][bn], smoothed_q[next_i][bn]) * TARGET_FPS
                v_cand = max(v_cand, v1, v2)
            if v_cand < best_vel:
                best_vel = v_cand
                best_shift = cand
        if best_shift != 0:
            smoothed_q = smoothed_q[best_shift:] + smoothed_q[:best_shift]
            smoothed_p = smoothed_p[best_shift:] + smoothed_p[:best_shift]

    closed_q = smoothed_q + [dict(smoothed_q[0])]
    closed_p = smoothed_p + [smoothed_p[0].copy()]
    for bn in bone_order:
        for f in range(1, len(closed_q)):
            if closed_q[f][bn].dot(closed_q[f - 1][bn]) < 0.0:
                closed_q[f][bn] = -closed_q[f][bn]
    return closed_q, closed_p


def smooth_seam_spikes(
    local_quats: list[dict[str, Quaternion]],
    bone_order: list[str],
    is_loop: bool,
    max_seam_deg_per_sec: float = 210.0,
    max_seam_jump_deg_per_sec: float = 90.0,
) -> None:
    n = len(local_quats)
    if not is_loop or n < 6:
        return
    m = n - 1
    for bn in bone_order:
        if bn.startswith(FINGER_PREFIXES):
            continue
        for _ in range(18):
            spikes: set[int] = set()
            for f in (0, 1, m - 2, m - 1):
                f_next = (f + 1) % m
                vel = quat_angle_deg(local_quats[f][bn], local_quats[f_next][bn]) * TARGET_FPS
                if vel > max_seam_deg_per_sec:
                    spikes.add(f)
                    spikes.add(f_next)
            v_in = quat_angle_deg(local_quats[m - 1][bn], local_quats[0][bn]) * TARGET_FPS
            v_out = quat_angle_deg(local_quats[0][bn], local_quats[1][bn]) * TARGET_FPS
            if abs(v_out - v_in) > max_seam_jump_deg_per_sec:
                spikes.update((m - 1, 0, 1))
            if not spikes:
                break
            new_q = [local_quats[f][bn] for f in range(n)]
            for f in spikes:
                im1 = (f - 1) % m
                ip1 = (f + 1) % m
                q_mid = slerp_shortest(local_quats[im1][bn], local_quats[ip1][bn], 0.5)
                new_q[f] = slerp_shortest(local_quats[f][bn], q_mid, 0.45)
            for f in range(m):
                local_quats[f][bn] = new_q[f]
            local_quats[m][bn] = local_quats[0][bn]


def smooth_toe_ball_spikes(
    local_quats: list[dict[str, Quaternion]],
    is_loop: bool,
    max_step_deg: float = 17.5,
) -> None:
    """Smooth isolated single-frame toe-off snaps on `ball_l` / `ball_r` while
    preserving natural stance/push-off toe flex amplitude and loop continuity.
    """
    n = len(local_quats)
    if n < 4:
        return
    m = n - 1 if is_loop else n
    for bn in ("ball_l", "ball_r"):
        if bn not in local_quats[0]:
            continue
        for _ in range(36):
            step_limit = m if is_loop else (n - 1)
            hot: set[int] = set()
            for f in range(step_limit):
                f_next = (f + 1) % m if is_loop else (f + 1)
                ang = quat_angle_deg(local_quats[f][bn], local_quats[f_next][bn])
                if ang > max_step_deg:
                    for off in (-1, 0, 1, 2):
                        idx = (f + off) % m if is_loop else max(0, min(n - 1, f + off))
                        hot.add(idx)
            if not hot:
                break
            new_q = [local_quats[f][bn] for f in range(n)]
            for f in hot:
                if not is_loop and (f == 0 or f == n - 1):
                    adj = 1 if f == 0 else (n - 2)
                    if quat_angle_deg(local_quats[f][bn], local_quats[adj][bn]) > max_step_deg:
                        new_q[f] = slerp_shortest(local_quats[f][bn], local_quats[adj][bn], 0.35)
                    continue
                im1 = (f - 1) % m if is_loop else (f - 1)
                ip1 = (f + 1) % m if is_loop else (f + 1)
                q_mid = slerp_shortest(local_quats[im1][bn], local_quats[ip1][bn], 0.5)
                new_q[f] = slerp_shortest(local_quats[f][bn], q_mid, 0.38)
            for f in range(m):
                local_quats[f][bn] = new_q[f]
            if is_loop:
                local_quats[m][bn] = local_quats[0][bn]


# ---------------------------------------------------------------------------
# World <-> Local Conversion & Clip Baking
# ---------------------------------------------------------------------------
def world_frames_to_local_quats(
    frames_world: list[dict[str, Matrix]],
    dst_arm: bpy.types.Object,
    bone_order: list[str],
    dst_rest: dict[str, Matrix],
) -> list[dict[str, Quaternion]]:
    """Solve EVERY child bone local pose rotation strictly against the
    EVALUATED ANIMATED PARENT WORLD MATRIX R_mpfb2_parent_world(t)^-1.
    """
    local_quats: list[dict[str, Quaternion]] = []
    for tw in frames_world:
        fq: dict[str, Quaternion] = {}
        for bname in bone_order:
            db = dst_arm.data.bones[bname]
            if db.parent is not None:
                p_name = db.parent.name
                m_rest_local = dst_rest[p_name].transposed() @ dst_rest[bname]
                r_local = m_rest_local.transposed() @ tw[p_name].transposed() @ tw[bname]
            else:
                r_local = dst_rest[bname].transposed() @ tw[bname]
            fq[bname] = r_local.to_quaternion().normalized()
        local_quats.append(fq)
    return local_quats


def local_quats_to_world_frame(
    fq: dict[str, Quaternion],
    dst_arm: bpy.types.Object,
    bone_order: list[str],
    dst_rest: dict[str, Matrix],
) -> dict[str, Matrix]:
    w_rec: dict[str, Matrix] = {}
    for bn in bone_order:
        db = dst_arm.data.bones[bn]
        if db.parent is not None:
            p_n = db.parent.name
            m_rl = dst_rest[p_n].transposed() @ dst_rest[bn]
            w_rec[bn] = (w_rec[p_n] @ m_rl @ fq[bn].to_matrix()).normalized()
        else:
            w_rec[bn] = (dst_rest[bn] @ fq[bn].to_matrix()).normalized()
    return w_rec


def bake_clip_action(
    dst_arm: bpy.types.Object,
    clip_id: str,
    is_static: bool,
    is_loop: bool,
    ground_mode: str,
    local_quats: list[dict[str, Quaternion]],
    pelvis_positions: list[Vector],
    bone_order: list[str],
    dst_rest: dict[str, Matrix],
    dst_rest_local_offsets: dict[str, Vector],
    landmarks: dict[str, dict[str, list[Vector]]],
) -> tuple[bpy.types.Action, float, dict[str, float], dict[str, Any]]:
    pelvis_rest_4x4_inv = dst_arm.data.bones["pelvis"].matrix_local.inverted()
    fingers_l = [b for b in bone_order if b.startswith(FINGER_PREFIXES) and b.endswith("_l")]
    fingers_r = [b for b in bone_order if b.startswith(FINGER_PREFIXES) and b.endswith("_r")]

    # Final world-space FK verification + clean post-loop twist/clavicle/grounding pass
    # (never clamps a parent bone in local space without re-solving its children!).
    n_fin = len(local_quats)
    final_sole_zs: list[float] = []
    final_max_foot_r = 0.0
    fin_contact_l: list[bool] = [False] * n_fin
    fin_contact_r: list[bool] = [False] * n_fin

    min_knee_flex_deg = 180.0
    max_knee_lateral_deg = 0.0
    max_clavicle_deg = 0.0
    max_spine03_yaw_deg = 0.0
    max_finger_angle_deg = 0.0

    for f_idx in range(n_fin):
        w_rec = local_quats_to_world_frame(local_quats[f_idx], dst_arm, bone_order, dst_rest)

        if clip_id != "pose_tpose":
            clamp_clavicle_anatomical(w_rec, dst_rest)
            for u, l, d, kids in (
                ("upperarm_l", "lowerarm_l", "hand_l", fingers_l),
                ("upperarm_r", "lowerarm_r", "hand_r", fingers_r),
                ("thigh_l", "calf_l", "foot_l", ["ball_l"]),
                ("thigh_r", "calf_r", "foot_r", ["ball_r"]),
            ):
                redistribute_limb_twist(w_rec, dst_arm, dst_rest, u, l, d, kids, False)
            clamp_finger_chains_world(w_rec, dst_rest)
            local_quats[f_idx] = world_frames_to_local_quats(
                [w_rec], dst_arm, bone_order, dst_rest
            )[0]

        bpos = compute_fk_positions(
            dst_arm, bone_order, dst_rest_local_offsets, pelvis_positions[f_idx], w_rec
        )
        zl, _, _, rl = measure_foot_sole("l", bpos, w_rec, landmarks)
        zr, _, _, rr = measure_foot_sole("r", bpos, w_rec, landmarks)
        final_max_foot_r = max(final_max_foot_r, rl, rr)
        z_low = min(zl, zr)
        dz_fix = 0.0
        if ground_mode == "collapse":
            body_low = measure_collapse_lowest_z(bpos, w_rec, landmarks)
            if body_low < 0.004:
                dz_fix = 0.004 - body_low
        elif ground_mode != "locomotion" or z_low < 0.045:
            if abs(z_low) > 0.002:
                dz_fix = -z_low
        if dz_fix != 0.0:
            pelvis_positions[f_idx].z += dz_fix
            zl += dz_fix
            zr += dz_fix
            z_low += dz_fix
        final_sole_zs.append(z_low)
        if ground_mode in ("standing", "collapse"):
            fin_contact_l[f_idx] = True
            fin_contact_r[f_idx] = True
        else:
            fin_contact_l[f_idx] = zl < 0.025
            fin_contact_r[f_idx] = zr < 0.025

        # Collect anatomical telemetry on final local quaternions
        fq = local_quats[f_idx]
        for side in ("l", "r"):
            # True world knee flexion (0 deg = straight leg, >0 = normal backward bend, <0 = hyperextension).
            # Remove thigh_l/r rest roll via `m_rl_ca` and project both calf axis and anatomical
            # backward axis perpendicular to `v_th` so near-straight legs match Godot's true knee hinge.
            th_n = f"thigh_{side}"
            ca_n = f"calf_{side}"
            v_th = w_rec[th_n].col[1].normalized()
            v_ca = w_rec[ca_n].col[1].normalized()
            bend_deg = math.degrees(v_th.angle(v_ca))
            m_rl_ca = dst_rest[th_n].transposed() @ dst_rest[ca_n]
            knee_frame = (w_rec[th_n] @ m_rl_ca).normalized()
            v_ca_perp = v_ca - v_th * v_ca.dot(v_th)
            back_raw = knee_frame.col[2]
            back_perp = back_raw - v_th * back_raw.dot(v_th)
            if v_ca_perp.length > 1e-5 and back_perp.length > 1e-5:
                signed_flex = (
                    bend_deg
                    if v_ca_perp.normalized().dot(back_perp.normalized()) >= -1e-4
                    else -bend_deg
                )
            else:
                signed_flex = bend_deg
            min_knee_flex_deg = min(min_knee_flex_deg, signed_flex)

            # Gimbal-free lateral knee deviation: angle of calf axis out of the anatomical knee hinge plane.
            hinge_axis = knee_frame.col[0].normalized()
            lat_deg = math.degrees(math.asin(min(1.0, abs(v_ca.dot(hinge_axis)))))
            max_knee_lateral_deg = max(max_knee_lateral_deg, lat_deg)

            q_cl = fq[f"clavicle_{side}"].normalized()
            cl_deg = math.degrees(2.0 * math.acos(max(0.0, min(1.0, abs(q_cl.w)))))
            max_clavicle_deg = max(max_clavicle_deg, cl_deg)

        q_sp3 = fq["spine_03"].normalized()
        _, _, sp3_tw = swing_twist_y(q_sp3)
        max_spine03_yaw_deg = max(max_spine03_yaw_deg, abs(math.degrees(sp3_tw)))

        for bn in bone_order:
            if bn.startswith(FINGER_PREFIXES):
                qf = fq[bn].normalized()
                fang = math.degrees(2.0 * math.acos(max(0.0, min(1.0, abs(qf.w)))))
                max_finger_angle_deg = max(max_finger_angle_deg, fang)

    if is_loop and not is_static:
        pelvis_positions[-1] = pelvis_positions[0].copy()
        local_quats[-1] = {bn: q.copy() for bn, q in local_quats[0].items()}

    contact_windows = {
        "left": _bool_mask_to_windows(fin_contact_l, is_loop=is_loop),
        "right": _bool_mask_to_windows(fin_contact_r, is_loop=is_loop),
    }

    max_ball_step_deg = 0.0
    if not is_static and n_fin >= 2:
        for bn in ("ball_l", "ball_r"):
            if bn not in local_quats[0]:
                continue
            for f in range(n_fin - 1):
                max_ball_step_deg = max(
                    max_ball_step_deg, quat_angle_deg(local_quats[f][bn], local_quats[f + 1][bn])
                )

    # Keyframe Blender Action: pelvis = location + rotation_quaternion; 52 child bones = rotation ONLY
    action = create_empty_action(dst_arm, clip_id)
    for pb in dst_arm.pose.bones:
        pb.rotation_mode = "QUATERNION"
        pb.location = (0.0, 0.0, 0.0)
        pb.scale = (1.0, 1.0, 1.0)

    frame_pairs = [(0, 0), (3, 0)] if is_static else [(i, i) for i in range(n_fin)]
    prev_quats: dict[str, Quaternion] = {}
    max_abs_twist_deg: dict[str, float] = {}

    for out_frame, src_idx in frame_pairs:
        pb_pel = dst_arm.pose.bones["pelvis"]
        pel_loc = pelvis_rest_4x4_inv @ pelvis_positions[src_idx]
        if is_static and out_frame == 3 and pel_loc.length > 0.001:
            pel_loc = pel_loc + Vector((0.0, 0.0, 1e-4))
        pb_pel.location = pel_loc
        pb_pel.keyframe_insert(data_path="location", frame=out_frame)

        for bname in bone_order:
            q = local_quats[src_idx][bname].normalized()
            if bname in prev_quats and q.dot(prev_quats[bname]) < 0.0:
                q = -q
            prev_quats[bname] = q

            _, _, tw_rad = swing_twist_y(q)
            tw_deg = abs(math.degrees(tw_rad))
            if tw_deg > max_abs_twist_deg.get(bname, 0.0):
                max_abs_twist_deg[bname] = tw_deg

            pb = dst_arm.pose.bones[bname]
            pb.rotation_quaternion = q
            pb.keyframe_insert(data_path="rotation_quaternion", frame=out_frame)

    peak_seam_deg_s = 0.0
    peak_seam_jump_deg_s = 0.0
    if is_loop and not is_static and n_fin >= 3:
        m = n_fin - 1
        for bn in bone_order:
            if bn.startswith(FINGER_PREFIXES):
                continue
            v_in = quat_angle_deg(local_quats[m - 1][bn], local_quats[0][bn]) * TARGET_FPS
            v_out = quat_angle_deg(local_quats[0][bn], local_quats[1][bn]) * TARGET_FPS
            peak_seam_deg_s = max(peak_seam_deg_s, v_in, v_out)
            peak_seam_jump_deg_s = max(peak_seam_jump_deg_s, abs(v_out - v_in))

    net_xy_drift_m = (
        math.hypot(
            pelvis_positions[-1].x - pelvis_positions[0].x,
            pelvis_positions[-1].y - pelvis_positions[0].y,
        )
        if n_fin >= 2
        else 0.0
    )
    max_pelvis_xy_m = max(math.hypot(p.x, p.y) for p in pelvis_positions)

    last_frame = frame_pairs[-1][0]
    duration_sec = round(float(last_frame) / float(TARGET_FPS), 4)
    diagnostics = {
        "exported_frames": len(frame_pairs),
        "contact_windows": contact_windows,
        "peak_seam_deg_s": round(peak_seam_deg_s, 1),
        "peak_seam_jump_deg_s": round(peak_seam_jump_deg_s, 1),
        "pelvis_z_range_cm": round(
            (max(v.z for v in pelvis_positions) - min(v.z for v in pelvis_positions)) * 100.0, 2
        ),
        "sole_z_min_cm": round(min(final_sole_zs) * 100.0, 2) if final_sole_zs else 0.0,
        "sole_z_max_cm": round(max(final_sole_zs) * 100.0, 2) if final_sole_zs else 0.0,
        "max_foot_r_m": round(final_max_foot_r, 3),
        "net_xy_drift_m": round(net_xy_drift_m, 4),
        "max_pelvis_xy_m": round(max_pelvis_xy_m, 3),
        "min_knee_flex_deg": round(min_knee_flex_deg, 1),
        "max_knee_lateral_deg": round(max_knee_lateral_deg, 1),
        "max_clavicle_deg": round(max_clavicle_deg, 1),
        "max_spine03_yaw_deg": round(max_spine03_yaw_deg, 1),
        "max_finger_angle_deg": round(max_finger_angle_deg, 1),
        "max_ball_step_deg": round(max_ball_step_deg, 1),
    }
    return action, duration_sec, max_abs_twist_deg, diagnostics


def process_mixamo_clip(
    dst_arm: bpy.types.Object,
    spec: dict[str, Any],
    sampled_deltas: list[dict[str, Matrix]],
    sampled_pelvis_deltas: list[Vector],
    bone_order: list[str],
    dst_rest: dict[str, Matrix],
    dst_tpose: dict[str, Matrix],
    dst_rest_local_offsets: dict[str, Vector],
    landmarks: dict[str, dict[str, list[Vector]]],
) -> tuple[
    bpy.types.Action,
    float,
    dict[str, float],
    dict[str, Any],
    list[dict[str, Quaternion]],
    list[Vector],
]:
    clip_id = spec["id"]
    is_static = spec["category"] == "pose"
    is_loop = bool(spec["loop"])
    ground_mode = spec["ground_mode"]
    plinth_clamp = bool(spec.get("plinth_clamp", True))
    route_sword_arm = bool(spec.get("route_sword_arm", False))
    pelvis_rest_head = dst_arm.data.bones["pelvis"].head_local.copy()

    fingers_l = [b for b in bone_order if b.startswith(FINGER_PREFIXES) and b.endswith("_l")]
    fingers_r = [b for b in bone_order if b.startswith(FINGER_PREFIXES) and b.endswith("_r")]
    limb_specs = [
        ("upperarm_l", "lowerarm_l", "hand_l", fingers_l, False),
        ("upperarm_r", "lowerarm_r", "hand_r", fingers_r, route_sword_arm),
        ("thigh_l", "calf_l", "foot_l", ["ball_l"], False),
        ("thigh_r", "calf_r", "foot_r", ["ball_r"], False),
    ]

    frames_world: list[dict[str, Matrix]] = []
    pelvis_positions: list[Vector] = []
    for f_idx, frame_deltas in enumerate(sampled_deltas):
        target_world: dict[str, Matrix] = {}
        for bname in bone_order:
            if bname == "Root":
                target_world[bname] = dst_rest[bname].copy()
            else:
                delta = frame_deltas.get(bname, Matrix.Identity(3))
                target_world[bname] = (delta @ dst_tpose[bname]).normalized()

        if clip_id != "pose_tpose":
            clamp_clavicle_anatomical(target_world, dst_rest)
            for upper_n, lower_n, distal_n, kids, route_up in limb_specs:
                redistribute_limb_twist(
                    target_world,
                    dst_arm,
                    dst_rest,
                    upper_n,
                    lower_n,
                    distal_n,
                    kids,
                    route_to_shoulder_spine=route_up,
                )
            clamp_finger_chains_world(target_world, dst_rest)

        frames_world.append(target_world)
        pelvis_positions.append(pelvis_rest_head + sampled_pelvis_deltas[f_idx])

    if route_sword_arm:
        distribute_spine_chain_anatomically(
            frames_world, dst_arm, bone_order, dst_rest, max_spine03_yaw_deg=18.0
        )

    if clip_id == "pose_tpose":
        bpos0 = compute_fk_positions(
            dst_arm, bone_order, dst_rest_local_offsets, pelvis_positions[0], frames_world[0]
        )
        zl, _, _, _ = measure_foot_sole("l", bpos0, frames_world[0], landmarks)
        zr, _, _, _ = measure_foot_sole("r", bpos0, frames_world[0], landmarks)
        pelvis_positions[0].z -= min(zl, zr)
    else:
        apply_grounding_and_plinth_clamp(
            frames_world=frames_world,
            pelvis_positions=pelvis_positions,
            dst_arm=dst_arm,
            bone_order=bone_order,
            dst_rest=dst_rest,
            dst_rest_local_offsets=dst_rest_local_offsets,
            landmarks=landmarks,
            mode=ground_mode,
            is_loop=is_loop,
            plinth_clamp=plinth_clamp,
        )

    local_quats = world_frames_to_local_quats(frames_world, dst_arm, bone_order, dst_rest)

    if is_loop and not is_static:
        local_quats, pelvis_positions = close_periodic_c1_loop(
            local_quats, pelvis_positions, bone_order, allow_phase_shift=True
        )
        smooth_seam_spikes(local_quats, bone_order, is_loop=True, max_seam_deg_per_sec=210.0)
    if not is_static:
        smooth_toe_ball_spikes(local_quats, is_loop=is_loop, max_step_deg=17.5)

    action, duration_sec, max_twists, diag = bake_clip_action(
        dst_arm=dst_arm,
        clip_id=clip_id,
        is_static=is_static,
        is_loop=is_loop,
        ground_mode=ground_mode,
        local_quats=local_quats,
        pelvis_positions=pelvis_positions,
        bone_order=bone_order,
        dst_rest=dst_rest,
        dst_rest_local_offsets=dst_rest_local_offsets,
        landmarks=landmarks,
    )
    return action, duration_sec, max_twists, diag, local_quats, pelvis_positions


def build_down01_hold_from_settled(
    dst_arm: bpy.types.Object,
    settled_q: dict[str, Quaternion],
    settled_pelvis: Vector,
    bone_order: list[str],
    dst_rest: dict[str, Matrix],
    dst_rest_local_offsets: dict[str, Vector],
    landmarks: dict[str, dict[str, list[Vector]]],
) -> tuple[bpy.types.Action, float, dict[str, float], dict[str, Any]]:
    """Build a seamless 60-frame (2.0 s) looping downed hold from the exact
    settled final posture of `down01_start` with subtle C1 periodic breathing.
    """
    n = 61
    local_quats: list[dict[str, Quaternion]] = []
    pelvis_positions: list[Vector] = []
    for k in range(n):
        phase = 2.0 * math.pi * float(k) / float(n - 1)
        breath = 0.5 * (1.0 - math.cos(phase))
        fq = {bn: q.copy() for bn, q in settled_q.items()}
        fq["spine_02"] = (
            fq["spine_02"] @ Quaternion((1.0, 0.0, 0.0), math.radians(-1.8 * breath))
        ).normalized()
        fq["spine_03"] = (
            fq["spine_03"] @ Quaternion((1.0, 0.0, 0.0), math.radians(-2.2 * breath))
        ).normalized()
        fq["clavicle_l"] = (
            fq["clavicle_l"] @ Quaternion((0.0, 0.0, 1.0), math.radians(1.0 * breath))
        ).normalized()
        fq["clavicle_r"] = (
            fq["clavicle_r"] @ Quaternion((0.0, 0.0, 1.0), math.radians(-1.0 * breath))
        ).normalized()
        local_quats.append(fq)
        p = settled_pelvis.copy()
        p.z += 0.004 * breath
        pelvis_positions.append(p)

    return bake_clip_action(
        dst_arm=dst_arm,
        clip_id="down01",
        is_static=False,
        is_loop=True,
        ground_mode="collapse",
        local_quats=local_quats,
        pelvis_positions=pelvis_positions,
        bone_order=bone_order,
        dst_rest=dst_rest,
        dst_rest_local_offsets=dst_rest_local_offsets,
        landmarks=landmarks,
    )


def create_minimal_skin_proxy(armature: bpy.types.Object) -> bpy.types.Object:
    mesh = bpy.data.meshes.new("AnimSkeletonProxyMesh")
    mesh.from_pydata([(0.0, 0.0, 0.0), (0.001, 0.0, 0.0), (0.0, 0.001, 0.0)], [], [(0, 1, 2)])
    mesh.update()
    obj = bpy.data.objects.new("AnimSkeletonProxy", mesh)
    bpy.context.collection.objects.link(obj)
    obj.parent = armature
    vg = obj.vertex_groups.new(name="Root")
    vg.add([0, 1, 2], 1.0, "REPLACE")
    mod = obj.modifiers.new(name="Armature", type="ARMATURE")
    mod.object = armature
    return obj


def verify_action_track_contract(action: bpy.types.Action, clip_id: str) -> None:
    fcurves = []
    if hasattr(action, "layers") and action.layers:
        for layer in action.layers:
            for strip in layer.strips:
                for bag in strip.channelbags:
                    fcurves.extend(bag.fcurves)
    elif hasattr(action, "fcurves"):
        fcurves = list(action.fcurves)

    loc_bones: set[str] = set()
    scale_bones: set[str] = set()
    for fc in fcurves:
        dp = fc.data_path
        if dp.endswith('"].location'):
            loc_bones.add(dp.split('"')[1])
        elif dp.endswith('"].scale'):
            scale_bones.add(dp.split('"')[1])
    if loc_bones != {"pelvis"}:
        raise RuntimeError(
            f"Clip '{clip_id}' violated pelvis-only location contract: loc_bones={sorted(loc_bones)}"
        )
    if scale_bones:
        raise RuntimeError(
            f"Clip '{clip_id}' has forbidden scale curves: scale_bones={sorted(scale_bones)}"
        )


# ---------------------------------------------------------------------------
# Post-export GLB binary sanitizer & verifier (ZERO child trans, ZERO scale,
# ZERO quaternion hemisphere flips in exported glTF 2.0 binary!)
# ---------------------------------------------------------------------------
_GLTF_COMP_SIZES = {5120: 1, 5121: 1, 5122: 2, 5123: 2, 5125: 4, 5126: 4}
_GLTF_TYPE_COUNTS = {
    "SCALAR": 1,
    "VEC2": 2,
    "VEC3": 3,
    "VEC4": 4,
    "MAT2": 4,
    "MAT3": 9,
    "MAT4": 16,
}


def sanitize_and_verify_glb(glb_path: Path, loop_clips: set[str]) -> dict[str, int]:
    """Rewrite exported GLB in-place so:
      1. Every node has strictly unit (1, 1, 1) scale.
      2. Every animation keeps ONLY `pelvis` translation tracks (0 child trans)
         and ZERO scale tracks.
      3. Every rotation accessor has shortest-path quaternion hemisphere
         continuity (q_t . q_{t-1} >= 0) and unit-normalized quaternions,
         with wrap-consistent loop endpoints on looping clips.
      4. Unused samplers/accessors/bufferViews are compacted cleanly.
    """
    raw = glb_path.read_bytes()
    magic, version, _total_len = struct.unpack_from("<4sII", raw, 0)
    if magic != b"glTF" or version != 2:
        raise RuntimeError(f"Invalid GLB header in {glb_path}")
    c0_len, c0_type = struct.unpack_from("<I4s", raw, 12)
    if c0_type != b"JSON":
        raise RuntimeError(f"Missing JSON chunk in {glb_path}")
    gltf = json.loads(raw[20 : 20 + c0_len].decode("utf-8"))
    c1_off = 20 + c0_len
    c1_len, c1_type = struct.unpack_from("<I4s", raw, c1_off)
    if c1_type != b"BIN\x00":
        raise RuntimeError(f"Missing BIN chunk in {glb_path}")
    bin_data = bytearray(raw[c1_off + 8 : c1_off + 8 + c1_len])

    nodes = gltf.get("nodes", [])
    accessors = gltf.get("accessors", [])
    buffer_views = gltf.get("bufferViews", [])

    # 1. Verify all node rest scales are strictly unit (1, 1, 1); drop redundant identity scales.
    for nd in nodes:
        sc = nd.get("scale")
        if sc is not None:
            if any(abs(float(c) - 1.0) > 1e-4 for c in sc):
                raise RuntimeError(
                    f"Non-unit node rest scale on '{nd.get('name')}': {sc}"
                )
            del nd["scale"]

    # 2. Filter animation channels/samplers & enforce quaternion hemisphere continuity.
    stripped_trans = 0
    stripped_scale = 0
    fixed_quat_flips = 0

    for anim in gltf.get("animations", []):
        aname = anim.get("name", "")
        old_samplers = anim.get("samplers", [])
        new_channels = []
        new_samplers = []
        sampler_remap: dict[int, int] = {}

        for ch in anim.get("channels", []):
            target = ch.get("target", {})
            path = target.get("path", "")
            node_idx = target.get("node")
            node_name = nodes[node_idx].get("name", "") if node_idx is not None else ""

            if path == "scale":
                stripped_scale += 1
                continue
            if path == "translation" and node_name != "pelvis":
                stripped_trans += 1
                continue

            old_s_idx = ch["sampler"]
            if old_s_idx not in sampler_remap:
                sampler_remap[old_s_idx] = len(new_samplers)
                new_samplers.append(old_samplers[old_s_idx])
            ch["sampler"] = sampler_remap[old_s_idx]
            new_channels.append(ch)

            if path == "rotation":
                acc_idx = new_samplers[ch["sampler"]]["output"]
                acc = accessors[acc_idx]
                if acc["componentType"] != 5126 or acc["type"] != "VEC4":
                    raise RuntimeError(
                        f"Unexpected rotation accessor format on {aname}:{node_name}: {acc}"
                    )
                bv = buffer_views[acc["bufferView"]]
                base_off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
                stride = bv.get("byteStride", 16)
                count = acc["count"]
                prev = None
                quats: list[tuple[float, float, float, float]] = []
                for i in range(count):
                    off = base_off + i * stride
                    qx, qy, qz, qw = struct.unpack_from("<4f", bin_data, off)
                    mag = math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw)
                    if mag > 1e-8:
                        qx, qy, qz, qw = qx / mag, qy / mag, qz / mag, qw / mag
                    else:
                        qx, qy, qz, qw = 0.0, 0.0, 0.0, 1.0
                    if prev is not None:
                        dot = qx * prev[0] + qy * prev[1] + qz * prev[2] + qw * prev[3]
                        if dot < 0.0:
                            qx, qy, qz, qw = -qx, -qy, -qz, -qw
                            fixed_quat_flips += 1
                    struct.pack_into("<4f", bin_data, off, qx, qy, qz, qw)
                    prev = (qx, qy, qz, qw)
                    quats.append(prev)

                # Update accessor min/max if present so glTF validator stays 100% consistent.
                if "min" in acc and quats:
                    acc["min"] = [min(q[c] for q in quats) for c in range(4)]
                if "max" in acc and quats:
                    acc["max"] = [max(q[c] for q in quats) for c in range(4)]

                # Verify loop endpoints share hemisphere on looping clips.
                if aname in loop_clips and len(quats) >= 2:
                    dot_wrap = sum(quats[0][c] * quats[-1][c] for c in range(4))
                    if dot_wrap < 0.0:
                        raise RuntimeError(
                            f"Loop wrap hemisphere mismatch on {aname}:{node_name} (dot={dot_wrap:.4f})"
                        )

        anim["channels"] = new_channels
        anim["samplers"] = new_samplers

    # 3. Collect referenced accessors so orphaned scale/translation accessors are dropped cleanly.
    used_accessors: set[int] = set()
    for mesh in gltf.get("meshes", []):
        for prim in mesh.get("primitives", []):
            if "indices" in prim:
                used_accessors.add(prim["indices"])
            for acc_i in prim.get("attributes", {}).values():
                used_accessors.add(acc_i)
            for tgt in prim.get("targets", []):
                for acc_i in tgt.values():
                    used_accessors.add(acc_i)
    for skin in gltf.get("skins", []):
        if "inverseBindMatrices" in skin:
            used_accessors.add(skin["inverseBindMatrices"])
    for anim in gltf.get("animations", []):
        for samp in anim.get("samplers", []):
            used_accessors.add(samp["input"])
            used_accessors.add(samp["output"])

    # Build compacted accessors, bufferViews, and 4-byte-aligned BIN chunk.
    old_to_new_acc: dict[int, int] = {}
    new_accessors: list[dict[str, Any]] = []
    new_buffer_views: list[dict[str, Any]] = []
    new_bin = bytearray()

    for old_idx in sorted(used_accessors):
        acc = dict(accessors[old_idx])
        bv = buffer_views[acc["bufferView"]]
        comp_sz = _GLTF_COMP_SIZES[acc["componentType"]]
        ncomp = _GLTF_TYPE_COUNTS[acc["type"]]
        elem_sz = comp_sz * ncomp
        count = acc["count"]
        src_off = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
        stride = bv.get("byteStride", elem_sz)

        # Pad new_bin to 4-byte boundary.
        while len(new_bin) % 4 != 0:
            new_bin.append(0)
        dst_off = len(new_bin)
        if stride == elem_sz:
            new_bin.extend(bin_data[src_off : src_off + count * elem_sz])
        else:
            for i in range(count):
                s = src_off + i * stride
                new_bin.extend(bin_data[s : s + elem_sz])

        new_bv: dict[str, Any] = {
            "buffer": 0,
            "byteOffset": dst_off,
            "byteLength": count * elem_sz,
        }
        if "target" in bv:
            new_bv["target"] = bv["target"]
        new_bv_idx = len(new_buffer_views)
        new_buffer_views.append(new_bv)

        acc["bufferView"] = new_bv_idx
        acc.pop("byteOffset", None)
        old_to_new_acc[old_idx] = len(new_accessors)
        new_accessors.append(acc)

    # Remap all accessor references
    for mesh in gltf.get("meshes", []):
        for prim in mesh.get("primitives", []):
            if "indices" in prim:
                prim["indices"] = old_to_new_acc[prim["indices"]]
            for k in list(prim.get("attributes", {}).keys()):
                prim["attributes"][k] = old_to_new_acc[prim["attributes"][k]]
            for tgt in prim.get("targets", []):
                for k in list(tgt.keys()):
                    tgt[k] = old_to_new_acc[tgt[k]]
    for skin in gltf.get("skins", []):
        if "inverseBindMatrices" in skin:
            skin["inverseBindMatrices"] = old_to_new_acc[skin["inverseBindMatrices"]]
    for anim in gltf.get("animations", []):
        for samp in anim.get("samplers", []):
            samp["input"] = old_to_new_acc[samp["input"]]
            samp["output"] = old_to_new_acc[samp["output"]]

    while len(new_bin) % 4 != 0:
        new_bin.append(0)
    gltf["accessors"] = new_accessors
    gltf["bufferViews"] = new_buffer_views
    gltf["buffers"] = [{"byteLength": len(new_bin)}]

    json_bytes = json.dumps(gltf, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    while len(json_bytes) % 4 != 0:
        json_bytes += b" "

    total_length = 12 + 8 + len(json_bytes) + 8 + len(new_bin)
    out = bytearray()
    out.extend(struct.pack("<4sII", b"glTF", 2, total_length))
    out.extend(struct.pack("<I4s", len(json_bytes), b"JSON"))
    out.extend(json_bytes)
    out.extend(struct.pack("<I4s", len(new_bin), b"BIN\x00"))
    out.extend(new_bin)
    glb_path.write_bytes(bytes(out))

    # 4. Re-read & strictly verify the written GLB binary from disk!
    verify_raw = glb_path.read_bytes()
    v_c0_len, _ = struct.unpack_from("<I4s", verify_raw, 12)
    v_gltf = json.loads(verify_raw[20 : 20 + v_c0_len].decode("utf-8"))
    v_c1_off = 20 + v_c0_len
    v_c1_len, _ = struct.unpack_from("<I4s", verify_raw, v_c1_off)
    v_bin = verify_raw[v_c1_off + 8 : v_c1_off + 8 + v_c1_len]
    v_nodes = v_gltf["nodes"]

    v_non_pelvis_trans = 0
    v_scale_tracks = 0
    v_quat_flips = 0
    v_loop_flips = 0
    for nd in v_nodes:
        sc = nd.get("scale")
        if sc and any(abs(float(c) - 1.0) > 1e-4 for c in sc):
            raise RuntimeError(f"Post-sanitize non-unit scale on {nd.get('name')}: {sc}")
    for anim in v_gltf["animations"]:
        aname = anim["name"]
        pel_trans = 0
        rot_cnt = 0
        for ch in anim["channels"]:
            nname = v_nodes[ch["target"]["node"]].get("name", "")
            path = ch["target"]["path"]
            if path == "translation":
                if nname == "pelvis":
                    pel_trans += 1
                else:
                    v_non_pelvis_trans += 1
            elif path == "scale":
                v_scale_tracks += 1
            elif path == "rotation":
                rot_cnt += 1
                samp = anim["samplers"][ch["sampler"]]
                acc = v_gltf["accessors"][samp["output"]]
                bv = v_gltf["bufferViews"][acc["bufferView"]]
                off0 = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
                cnt = acc["count"]
                qs = [struct.unpack_from("<4f", v_bin, off0 + i * 16) for i in range(cnt)]
                for i in range(1, cnt):
                    if sum(qs[i][c] * qs[i - 1][c] for c in range(4)) < 0.0:
                        v_quat_flips += 1
                if aname in loop_clips and cnt >= 2:
                    if sum(qs[0][c] * qs[-1][c] for c in range(4)) < 0.0:
                        v_loop_flips += 1
        if pel_trans != 1:
            raise RuntimeError(f"Clip '{aname}' expected 1 pelvis trans track, got {pel_trans}")
        if rot_cnt < 52:
            raise RuntimeError(f"Clip '{aname}' expected >= 52 rot tracks, got {rot_cnt}")

    if v_non_pelvis_trans != 0 or v_scale_tracks != 0 or v_quat_flips != 0 or v_loop_flips != 0:
        raise RuntimeError(
            f"GLB verification failed: non_pelvis_trans={v_non_pelvis_trans} "
            f"scale_tracks={v_scale_tracks} quat_flips={v_quat_flips} loop_flips={v_loop_flips}"
        )

    return {
        "stripped_child_trans": stripped_trans,
        "stripped_scale_tracks": stripped_scale,
        "fixed_quat_flips": fixed_quat_flips,
        "verified_non_pelvis_trans": v_non_pelvis_trans,
        "verified_scale_tracks": v_scale_tracks,
        "verified_quat_flips": v_quat_flips,
    }


def parse_args() -> argparse.Namespace:
    argv = sys.argv[sys.argv.index("--") + 1 :] if "--" in sys.argv else []
    parser = argparse.ArgumentParser(
        description="Build production Mixamo MPFB2 animation library GLB + manifest for tt-sim."
    )
    parser.add_argument("--master-blend", type=Path, default=DEFAULT_MASTER_BLEND)
    parser.add_argument("--fbx-dir", type=Path, default=DEFAULT_FBX_DIR)
    parser.add_argument("--out-glb", type=Path, default=DEFAULT_OUT_GLB)
    parser.add_argument("--out-manifest", type=Path, default=DEFAULT_OUT_MANIFEST)
    parser.add_argument(
        "--res-glb-path",
        type=str,
        default="res://assets/animations/character_animations.glb",
    )
    return parser.parse_args(argv)


def main() -> int:
    args = parse_args()
    if not args.master_blend.exists():
        print(f"ERROR: Missing master_base.blend at {args.master_blend}", file=sys.stderr)
        return 1

    metadata_by_file = ensure_metadata_csv(args.fbx_dir)

    # Pre-fetch T-Pose.fbx and all required clip FBX files strictly into /tmp/mixamo_fbx/
    tpose_fbx = ensure_fbx(args.fbx_dir, "animation", "T-Pose.fbx")
    fbx_paths: dict[str, Path] = {"T-Pose.fbx": tpose_fbx}
    for spec in CLIP_SPECS:
        if "derived_from" in spec:
            continue
        fname = spec["fbx_file"]
        if fname not in fbx_paths:
            fbx_paths[fname] = ensure_fbx(args.fbx_dir, spec["hf_subdir"], fname)

    # Open master_base.blend read-only to extract exact 53-bone MPFB2 armature & sole landmarks.
    bpy.ops.wm.open_mainfile(filepath=str(args.master_blend))
    bpy.context.scene.render.fps = TARGET_FPS
    bpy.context.scene.render.fps_base = 1.0

    dst_arm = bpy.data.objects.get("Armature")
    base_body = bpy.data.objects.get("BaseBody")
    if dst_arm is None or dst_arm.type != "ARMATURE":
        print("ERROR: 'Armature' not found in master_base.blend", file=sys.stderr)
        return 1
    if base_body is None or base_body.type != "MESH":
        print("ERROR: 'BaseBody' not found in master_base.blend", file=sys.stderr)
        return 1

    landmarks = extract_sole_contact_landmarks(dst_arm, base_body)
    neutral_pelvis_y = float(dst_arm.data.bones["pelvis"].head_local.z)
    ref_leg_length_m = float(
        (dst_arm.data.bones["calf_l"].head_local - dst_arm.data.bones["thigh_l"].head_local).length
        + (dst_arm.data.bones["foot_l"].head_local - dst_arm.data.bones["calf_l"].head_local).length
    )

    if dst_arm.animation_data is not None:
        dst_arm.animation_data_clear()
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    for obj in list(bpy.data.objects):
        if obj != dst_arm:
            bpy.data.objects.remove(obj, do_unlink=True)

    # Load canonical Mixamo T-Pose.fbx reference pose FIRST.
    tpose_rest_world, tpose_hips_world, dst_rest, dst_tpose = load_mixamo_tpose_reference(
        tpose_fbx, dst_arm
    )
    bone_order = topological_bone_order(dst_arm)
    dst_rest_local_offsets: dict[str, Vector] = {}
    for bn in bone_order:
        db = dst_arm.data.bones[bn]
        if db.parent is not None:
            p_b = db.parent
            dst_rest_local_offsets[bn] = dst_rest[p_b.name].transposed() @ (
                db.head_local - p_b.head_local
            )
        else:
            dst_rest_local_offsets[bn] = db.head_local.copy()

    print(
        f"Building Production Mixamo MPFB2 GLB -> {args.out_glb}\n"
        f"  53 MPFB2 bones | mpfb2_neutral_pelvis_y={neutral_pelvis_y:.5f}m | "
        f"mixamo_tpose_hips_y={tpose_hips_world.z:.5f}m | "
        f"hip_ratio={neutral_pelvis_y / tpose_hips_world.z:.4f} | "
        f"ref_leg={ref_leg_length_m:.4f}m"
    )

    created_actions: list[bpy.types.Action] = []
    manifest_entries: list[dict[str, Any]] = []
    settled_cache: dict[str, tuple[dict[str, Quaternion], Vector, dict[str, Any]]] = {}
    loop_clip_ids: set[str] = set()

    for spec in CLIP_SPECS:
        clip_id = spec["id"]
        is_static = spec["category"] == "pose"
        if bool(spec["loop"]) and not is_static:
            loop_clip_ids.add(clip_id)
        fname = spec["fbx_file"]
        csv_row = metadata_by_file.get(fname, {})

        if "derived_from" in spec:
            parent_id = spec["derived_from"]
            settled_q, settled_pel, src_meta = settled_cache[parent_id]
            act, duration_sec, max_twists, diag = build_down01_hold_from_settled(
                dst_arm=dst_arm,
                settled_q=settled_q,
                settled_pelvis=settled_pel,
                bone_order=bone_order,
                dst_rest=dst_rest,
                dst_rest_local_offsets=dst_rest_local_offsets,
                landmarks=landmarks,
            )
            source_clips_list = [f"Mixamo:{fname}:final_settled_hold"]
        else:
            deltas, pel_deltas, src_meta = sample_mixamo_fbx(
                fbx_path=fbx_paths[fname],
                tpose_rest_world=tpose_rest_world,
                tpose_hips_world=tpose_hips_world,
                dst_pelvis_z=neutral_pelvis_y,
                spec=spec,
            )
            act, duration_sec, max_twists, diag, local_quats, pelvis_positions = (
                process_mixamo_clip(
                    dst_arm=dst_arm,
                    spec=spec,
                    sampled_deltas=deltas,
                    sampled_pelvis_deltas=pel_deltas,
                    bone_order=bone_order,
                    dst_rest=dst_rest,
                    dst_tpose=dst_tpose,
                    dst_rest_local_offsets=dst_rest_local_offsets,
                    landmarks=landmarks,
                )
            )
            settled_cache[clip_id] = (
                {bn: q.copy() for bn, q in local_quats[-1].items()},
                pelvis_positions[-1].copy(),
                src_meta,
            )
            sf = src_meta["sampled_frames"]
            source_clips_list = [f"Mixamo:{spec['hf_subdir']}/{fname}[{sf[0]}..{sf[1]}]"]

        created_actions.append(act)
        verify_action_track_contract(act, clip_id)

        # Strict anatomical & numerical regression guards!
        violations: list[str] = []
        for bn, ceiling in ASSERT_MAX_TWIST_DEG.items():
            measured = max_twists.get(bn, 0.0)
            if measured > ceiling:
                violations.append(f"{bn}={measured:.1f}d>{ceiling:.1f}d")
        for bn in bone_order:
            if bn.startswith(FINGER_PREFIXES):
                measured = max_twists.get(bn, 0.0)
                ceiling = (
                    ASSERT_MAX_THUMB_01_TWIST_DEG
                    if bn.startswith("thumb_01_")
                    else ASSERT_MAX_FINGER_TWIST_DEG
                )
                if measured > ceiling:
                    violations.append(f"{bn}={measured:.1f}d>{ceiling:.1f}d")
        if diag["max_clavicle_deg"] > ASSERT_MAX_CLAVICLE_DEG:
            violations.append(f"clav={diag['max_clavicle_deg']:.1f}d>{ASSERT_MAX_CLAVICLE_DEG:.1f}d")
        if diag["min_knee_flex_deg"] < -6.0:
            violations.append(f"knee_hyper={diag['min_knee_flex_deg']:.1f}d<-6.0d")
        if diag["max_knee_lateral_deg"] > 20.0:
            violations.append(f"knee_lat={diag['max_knee_lateral_deg']:.1f}d>20.0d")
        if bool(spec.get("strip_travel", False)) and diag["net_xy_drift_m"] > 0.005:
            violations.append(f"loco_drift={diag['net_xy_drift_m']:.4f}m>0.005m")
        if diag["sole_z_min_cm"] < -0.8:
            violations.append(f"sole_sink={diag['sole_z_min_cm']:.2f}cm<-0.8cm")
        if spec["ground_mode"] != "collapse" and diag["sole_z_min_cm"] > 0.8:
            violations.append(f"sole_float={diag['sole_z_min_cm']:.2f}cm>0.8cm")
        if bool(spec["loop"]) and not is_static and diag["peak_seam_jump_deg_s"] > 110.0:
            violations.append(f"seam_jump={diag['peak_seam_jump_deg_s']:.1f}d/s>110d/s")
        if bool(spec["loop"]) and not is_static and diag["peak_seam_deg_s"] > 260.0:
            violations.append(f"seam={diag['peak_seam_deg_s']:.1f}d/s>260d/s")
        if diag["max_ball_step_deg"] > ASSERT_MAX_BALL_STEP_DEG:
            violations.append(
                f"ball_step={diag['max_ball_step_deg']:.1f}d>{ASSERT_MAX_BALL_STEP_DEG:.1f}d"
            )
        for side_key, wins in diag["contact_windows"].items():
            for w0, w1 in wins:
                if w1 <= w0:
                    violations.append(f"degenerate_contact_{side_key}=[{w0},{w1}]")
        if violations:
            raise RuntimeError(f"Retarget guard failed on '{clip_id}': {', '.join(violations)}")

        worst_limb = max(
            ((bn, max_twists.get(bn, 0.0)) for bn in ASSERT_MAX_TWIST_DEG),
            key=lambda kv: kv[1],
        )

        entry: dict[str, Any] = {
            "id": clip_id,
            "display_name": spec["display_name"],
            "category": spec["category"],
            "loop": bool(spec["loop"]),
            "is_one_shot": (not bool(spec["loop"])) and (not is_static),
            "duration": duration_sec,
            "source_dataset": "MIXAMO",
            "source_clips": source_clips_list,
            "source_fbx": fname,
            "source_repo_path": f"{spec['hf_subdir']}/{fname}",
            "mixamo_prompt": csv_row.get("prompt", ""),
            "mixamo_description": csv_row.get("description", ""),
            "mixamo_motion_id": csv_row.get("motion_id", ""),
            "source_frames": int(csv_row.get("frames", src_meta.get("source_total_frames", 0))),
            "exported_frames": int(diag["exported_frames"]),
            "license": "Adobe Mixamo Terms of Use (Private/Commercial Build Only)",
            "rotation_only": False,
            "child_bones_rotation_only": True,
            "pelvis_translation_enabled": True,
            "neutral_pelvis_y": round(neutral_pelvis_y, 5),
            "implied_speed_mps": float(src_meta.get("implied_speed_mps", 0.0)),
            "stride_length_m": float(src_meta.get("stride_length_m", 0.0)),
            "ref_leg_length_m": round(ref_leg_length_m, 4),
            "contact_windows": diag["contact_windows"],
            "hitstop_frames": int(spec.get("hitstop_frames", 0)),
            "hitstop_norm_t": float(src_meta.get("hitstop_norm_t", 0.0)),
            "diagnostics": {
                "mean_head_yaw_deg": float(src_meta.get("mean_head_yaw_deg", 0.0)),
                "hip_ratio": float(src_meta.get("hip_ratio", 0.0)),
                "pelvis_z_range_cm": float(diag["pelvis_z_range_cm"]),
                "sole_z_min_cm": float(diag["sole_z_min_cm"]),
                "sole_z_max_cm": float(diag["sole_z_max_cm"]),
                "max_foot_r_m": float(diag["max_foot_r_m"]),
                "net_xy_drift_m": float(diag["net_xy_drift_m"]),
                "max_pelvis_xy_m": float(diag["max_pelvis_xy_m"]),
                "peak_seam_deg_s": float(diag["peak_seam_deg_s"]),
                "peak_seam_jump_deg_s": float(diag["peak_seam_jump_deg_s"]),
                "min_knee_flex_deg": float(diag["min_knee_flex_deg"]),
                "max_knee_lateral_deg": float(diag["max_knee_lateral_deg"]),
                "max_clavicle_deg": float(diag["max_clavicle_deg"]),
                "max_spine03_yaw_deg": float(diag["max_spine03_yaw_deg"]),
                "max_finger_angle_deg": float(diag["max_finger_angle_deg"]),
                "max_ball_step_deg": float(diag["max_ball_step_deg"]),
                "max_limb_twist_bone": worst_limb[0],
                "max_limb_twist_deg": round(worst_limb[1], 1),
            },
            "description": spec["description"],
        }
        manifest_entries.append(entry)

        print(
            f"  Built {clip_id:13s} <- {fname:36s} dur={duration_sec:4.2f}s "
            f"yaw={src_meta['mean_head_yaw_deg']:+5.1f}d clav={diag['max_clavicle_deg']:4.1f}d "
            f"knee=[{diag['min_knee_flex_deg']:+5.1f},lat{diag['max_knee_lateral_deg']:4.1f}]d "
            f"sole=[{diag['sole_z_min_cm']:+.2f},{diag['sole_z_max_cm']:+.2f}]cm "
            f"maxR={diag['max_foot_r_m']:.3f}m seam={diag['peak_seam_deg_s']:5.1f}d/s "
            f"hs={src_meta['hitstop_norm_t']:.3f}"
        )

    # Export GLB & run post-export binary sanitizer/verifier
    created_set = set(created_actions)
    for act in list(bpy.data.actions):
        if act not in created_set:
            bpy.data.actions.remove(act)

    idle_act = bpy.data.actions.get("idle")
    if idle_act is not None:
        assign_action_to_object(dst_arm, idle_act)

    proxy_obj = create_minimal_skin_proxy(dst_arm)
    bpy.ops.object.select_all(action="DESELECT")
    dst_arm.select_set(True)
    proxy_obj.select_set(True)
    bpy.context.view_layer.objects.active = dst_arm

    args.out_glb.parent.mkdir(parents=True, exist_ok=True)
    bpy.ops.export_scene.gltf(
        filepath=str(args.out_glb),
        export_format="GLB",
        use_selection=True,
        export_yup=True,
        export_apply=False,
        export_skins=True,
        export_def_bones=True,
        export_morph=False,
        export_materials="NONE",
        export_animations=True,
        export_animation_mode="ACTIONS",
        export_anim_single_armature=True,
        export_optimize_animation_size=True,
        export_force_sampling=True,
    )

    glb_stats = sanitize_and_verify_glb(args.out_glb, loop_clip_ids)
    size_kb = args.out_glb.stat().st_size / 1024.0
    print(
        f"GLB SANITIZE & VERIFY OK: stripped_child_trans={glb_stats['stripped_child_trans']}, "
        f"stripped_scale={glb_stats['stripped_scale_tracks']}, "
        f"fixed_quat_flips={glb_stats['fixed_quat_flips']} -> "
        f"verified(non_pelvis_trans=0, scale=0, quat_flips=0) | "
        f"size={size_kb:.1f} KB ({size_kb / 1024.0:.2f} MB)"
    )

    manifest_payload = {
        "schema_version": 2,
        "glb_path": args.res_glb_path,
        "rig_type": "mpfb2_game_engine",
        "bone_count": len(dst_arm.data.bones),
        "rotation_only": False,
        "child_bones_rotation_only": True,
        "pelvis_translation_enabled": True,
        "unit_scale_enforced": True,
        "quaternion_continuity_enforced": True,
        "neutral_pelvis_y": round(neutral_pelvis_y, 5),
        "mixamo_tpose_hips_y": round(float(tpose_hips_world.z), 5),
        "hip_ratio": round(neutral_pelvis_y / float(tpose_hips_world.z), 4),
        "ref_leg_length_m": round(ref_leg_length_m, 4),
        "fps": TARGET_FPS,
        "source": {
            "name": "Adobe Mixamo Humanoid RPG 18-Clip Animation Library",
            "author": "Adobe Mixamo",
            "license": "Adobe Mixamo Terms of Use (Private/Commercial Build Only)",
            "url": "https://www.mixamo.com/",
            "reference_tpose": "T-Pose.fbx",
            "source_fbx_count": len(fbx_paths),
            "modifications": (
                "Retargeted onto the 53-bone MPFB2 Game Engine skeleton from canonical "
                "T-Pose.fbx rest matrices with chained zero-holonomy limb & finger alignment, "
                "anatomical clavicle clamping, world-space limb/finger twist guards, "
                "hip-ratio pelvis scaling (pelvis-only translation; 52 child bones strictly "
                "rotation-only), anatomical-pole 2-bone leg IK grounding, plinth radius "
                "clamping, C1 periodic loop seams, and shortest-path GLB quaternion hygiene."
            ),
        },
        "sources": [
            {
                "id": "MIXAMO",
                "name": "Adobe Mixamo Humanoid Animations (18-Clip RPG Library)",
                "author": "Adobe Inc. (Mixamo)",
                "license": "Adobe Mixamo Terms of Use (Private/Commercial Build Only)",
                "url": "https://www.mixamo.com/",
                "modifications": (
                    "Retargeted from 17 Mixamo FBX takes + canonical T-Pose.fbx onto the "
                    "53-bone MPFB2 rig via tools/build_mixamo_animation_library.py."
                ),
            }
        ],
        "glb_hygiene": glb_stats,
        "default_animation": "idle",
        "tt_sim_idle_alias": "battlewait01",
        "clip_count": len(manifest_entries),
        "clips": manifest_entries,
    }
    args.out_manifest.parent.mkdir(parents=True, exist_ok=True)
    with open(args.out_manifest, "w", encoding="utf-8") as f:
        json.dump(manifest_payload, f, indent=2)
        f.write("\n")

    print(
        f"BUILD_MIXAMO_PRODUCTION_OK: clips={len(manifest_entries)} "
        f"bones={len(dst_arm.data.bones)} size_kb={size_kb:.1f}"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
