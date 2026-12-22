# Animation Library Licenses

`assets/animations/character_animations.glb` and `assets/animations/animation_manifest.json`
are generated reproducibly by `tools/build_mixamo_animation_library.py` onto the 53-bone
MPFB2 Game Engine humanoid skeleton (MakeHuman / MPFB2, CC0 1.0) using canonical `T-Pose.fbx`
world-space rest-pose delta retargeting, chained zero-holonomy limb and finger alignment,
anatomical clavicle clamping, world-space limb/finger twist guards, hip-ratio-scaled pelvis
translation (52 child bones strictly rotation-only, zero scale tracks, shortest-path
quaternion hemisphere continuity), anatomical-pole 2-bone leg IK grounding, plinth radius
clamping, and C1 periodic loop seam closure.

Raw Mixamo `.fbx` source files are staged strictly out-of-tree in `/tmp/mixamo_fbx/` during
baking and are **never committed to git**.

## Source: Adobe Mixamo Humanoid Animations

- **Provider:** Adobe Inc. (Adobe Mixamo)
- **Official Service:** https://www.mixamo.com/
- **License:** **Adobe Mixamo Terms of Use (Private/Commercial Build Only)**
  - https://www.adobe.com/legal/terms.html
- **Usage Scope:** Embedded in TTSim builds under Adobe Mixamo's royalty-free terms for
  personal and commercial game projects; not redistributed as a standalone animation pack.
- **Reference Rest Pose:** `T-Pose.fbx` (`mixamo_tpose_hips_y = 0.99792 m`,
  `mpfb2_neutral_pelvis_y = 0.87389 m`, `hip_ratio = 0.8757`).

## Clip Provenance (18 Clips)

| Clip ID | Category | Loop | Source Mixamo Take (`.fbx`) | Hitstop `norm_t` |
|---|---|---|---|---|
| `idle` | Animation | Yes | `Breathing_Idle.fbx` | — |
| `battlewait01` | Animation | Yes | `Idle_10.fbx` | — |
| `idle_proud` | Animation | Yes | `Happy_Idle.fbx` | — |
| `combat_idle` | Animation | Yes | `Sword_And_Shield_Idle_4.fbx` | — |
| `walk` | Animation | Yes | `Standard_Walk.fbx` | — |
| `walk_proud` | Animation | Yes | `Strut_Walking.fbx` | — |
| `walk_heavy` | Animation | Yes | `Dwarf_Walk.fbx` | — |
| `run` | Animation | Yes | `Running_6.fbx` | — |
| `attack_melee` | Animation | No | `Sword_And_Shield_Slash_3.fbx` | `0.500` |
| `cast_spell` | Animation | No | `Standing_2H_Magic_Attack_01.fbx` | `0.420` |
| `wave` | Animation | No | `Waving_2.fbx` | — |
| `victory` | Animation | No | `Victory_2.fbx` | — |
| `damage01` | Animation | No | `Standing_React_Small_From_Front.fbx` | `0.306` |
| `down01_start` | Animation | No | `Sword_And_Shield_Death.fbx` | — |
| `down01` | Animation | Yes | `Sword_And_Shield_Death.fbx` (settled final breathing hold) | — |
| `pose_heroic` | Static Pose | No | `Male_Standing_Pose_10.fbx` | — |
| `pose_relaxed` | Static Pose | No | `Male_Standing_Pose_11.fbx` | — |
| `pose_tpose` | Static Pose | No | `T-Pose.fbx` | — |
