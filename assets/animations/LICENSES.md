# Animation Library Licenses

## Source Pack: Quaternius Universal Animation Library (UAL1)

- **Author:** Quaternius (`@Quaternius`)
- **Pack:** Universal Animation Library (v1, `Unreal-Godot/UAL1.glb`)
- **Official Page:** https://quaternius.com/packs/universalanimationlibrary.html
- **Itch.io Page:** https://quaternius.itch.io/universal-animation-library
- **Reproducible Mirror URL:** https://raw.githubusercontent.com/tilakpatell/tilakverse-assets/main/quaternius/universal-animation-library/Unreal-Godot/UAL1.glb
- **SHA-256 (`UAL1.glb`):** `d1cb4537efa4c06a953ca951e5935062f88c2580ac68e45045592d587bddb43d`
- **License:** **CC0 1.0 Universal (CC0 1.0) Public Domain Dedication**
  - https://creativecommons.org/publicdomain/zero/1.0/
  - Free for personal and commercial use with no attribution required.

## Derived Assets

`assets/animations/character_animations.glb` and `assets/animations/animation_manifest.json` are generated reproducibly by `blender_pipeline/build_animation_library.py`, which retargets selected clips from Quaternius UAL1 (CC0 1.0) onto the MPFB2 Game Engine 53-bone humanoid armature (also CC0 1.0) using rotation-only bone tracks so every animation and static pose works cleanly across realistic and stylized body morphs.

### Clip Provenance
| Clip Name | Category | Source |
|---|---|---|
| `idle` | Animation (loop) | Retargeted from UAL1 `Idle_Loop` (CC0 1.0) |
| `battlewait01` | Animation (loop) | `tt-sim` compatibility alias of `idle` (UAL1 `Idle_Loop`, CC0 1.0) |
| `combat_idle` | Animation (loop) | Retargeted from UAL1 `Sword_Idle` (CC0 1.0) |
| `walk` | Animation (loop) | Retargeted from UAL1 `Walk_Loop` (CC0 1.0) |
| `run` | Animation (loop) | Retargeted from UAL1 `Jog_Fwd_Loop` (CC0 1.0) |
| `wave` | Animation (once) | UAL1 `Idle_Loop` base posture + hand-keyed friendly wave overlay (CC0 1.0) |
| `cast_spell` | Animation (once) | Retargeted from UAL1 `Spell_Simple_Enter` + `Spell_Simple_Shoot` + `Spell_Simple_Exit` (CC0 1.0) |
| `attack_melee` | Animation (once) | Retargeted from UAL1 `Sword_Attack_Standing` (CC0 1.0) |
| `victory` | Animation (once) | Retargeted from UAL1 `Celebration` (CC0 1.0) |
| `pose_heroic` | Static Pose | Heroic hands-on-hips stance built on UAL1 `Idle_Loop` neutral base (CC0 1.0) |
| `pose_relaxed` | Static Pose | Extracted from UAL1 `Idle_Loop` frame 0 (CC0 1.0) |
| `pose_tpose` | Static Pose | Retargeted from UAL1 `A_TPose` frame 0 (CC0 1.0) |
