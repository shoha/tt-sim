extends SkeletonModifier3D

## Second SkeletonModifier3D pass under an MPFB2 CharacterAssembler Skeleton3D when a
## `props.mobility_chair` wheelchair is equipped (runs after ProportionPelvisGroundModifier
## and before TabletopInertiaModifier / LegTwoBoneIK / LivingMotionModifier).
##
## Responsibilities:
## 1. Forces `ground_modifier.seated_override = true` and `ground_modifier.leg_ik.active = false`
##    so standing foot-sole grounding and TwoBoneIK3D never pull feet through footrests.
## 2. Locks `pelvis` cleanly onto the seat cushion height (`seat_y` + proportion-scaled glute
##    offset) while preserving all Mixamo upper-body stances & emotes (`battlewait01`, `idle`,
##    `cast_spell`, `wave`, `victory`, `damage01`, `attack_melee`, `attack_ranged`).
## 3. Applies an analytical 2-bone anatomical seated lower-body pose (`thigh_l/r`, `calf_l/r`,
##    `foot_l/r`, `ball_l/r`) resting naturally on the cushion & footplates across Neutral,
##    Stout Dwarf, Tall Elf, Heavy, Feminine, and Wave 12B L/R leg prosthetics.
## 4. Drives real-time differential wheel rotation on procedural `wheel_l` and `wheel_r` bones
##    from world horizontal displacement `ds` and yaw delta `dyaw`:
##      `wheel_angle_l += (ds - dyaw * half_track) / wheel_r`
##      `wheel_angle_r += (ds + dyaw * half_track) / wheel_r`
## 5. Adds rhythmic seated push-rim arm cadence on locomotion clips (`walk`/`run`/`move`) and a
##    graceful seated KO slump on `down01`/`down01_start` (zero supine floor plunge or frame clip).
## 6. Supplies seated cloak clearance (`instance_floor_clamp.y` above footrests), ContactShadowBatch
##    oval XZ scale (`1.05 x 1.15`), and seated `measure_bounds()` height (`~1.25 m`).
##
## Loaded lazily by path (no `class_name`) so it adds +0 scripts to the startup boot graph.

const DEFAULT_NEUTRAL_PELVIS_Y := 0.87389
const DEFAULT_SEAT_Y_M := 0.420
const DEFAULT_SEAT_Z_M := -0.025
const DEFAULT_AXLE_X_M := 0.270
const DEFAULT_WHEEL_R_M := 0.270
const DEFAULT_AXLE_Z_M := -0.085
const DEFAULT_FOOTREST_Y_M := 0.085
const DEFAULT_FOOTREST_Z_M := 0.275
const DEFAULT_BACKREST_Z_M := -0.155
const DEFAULT_ARMREST_Y_M := 0.635
const SEATED_CROWN_OFFSET_M := 0.150
const DEFAULT_CROWN_HEADROOM_M := 0.220
const MIN_SEATED_FIGURE_HEIGHT_M := 0.850
const CLOAK_CLEARANCE_ABOVE_FOOTREST_M := 0.055
const CONTACT_SHADOW_SCALE := Vector3(1.05, 1.0, 1.15)
const MAX_SINGLE_STEP_TRAVEL_M := 10.0

const LOCOMOTION_CLIPS: Array[String] = ["walk", "walk_proud", "walk_heavy", "run", "move"]
const KO_CLIPS: Array[String] = ["down01_start", "down01"]

var seated_active: bool = false
var current_clip_id: String = ""
var current_clip_norm_t: float = 0.0
var is_dragging: bool = false
var hold_right_prop: bool = false
var hold_left_prop: bool = false

## Wheelchair geometric metrics (updated from recipe + PropCatalog manifest).
var seat_y: float = DEFAULT_SEAT_Y_M
var seat_z: float = DEFAULT_SEAT_Z_M
var seat_half_width: float = 0.210
var axle_x: float = DEFAULT_AXLE_X_M
var half_track: float = DEFAULT_AXLE_X_M
var wheel_r: float = DEFAULT_WHEEL_R_M
var axle_z: float = DEFAULT_AXLE_Z_M
var footrest_y: float = DEFAULT_FOOTREST_Y_M
var footrest_z: float = DEFAULT_FOOTREST_Z_M
var backrest_z: float = DEFAULT_BACKREST_Z_M
var armrest_y: float = DEFAULT_ARMREST_Y_M
var bulk_factor: float = 0.0

## Sibling modifiers managed when seated state toggles.
var ground_modifier: SkeletonModifier3D = null
var inertia_modifier: SkeletonModifier3D = null
var living_modifier: SkeletonModifier3D = null

## Accumulated differential wheel rotation angles (radians; + = rolling forward along +Z).
var wheel_angle_l: float = 0.0
var wheel_angle_r: float = 0.0

## Diagnostics for unit tests and visual verification probes.
var last_pelvis_y: float = 0.0
var last_pelvis_z: float = 0.0
var last_proportion_scale: float = 1.0
var last_ko_blend: float = 0.0
var last_push_blend: float = 0.0
var last_push_phase: float = 0.0
var last_ds: float = 0.0
var last_dyaw: float = 0.0

var _bones_cached: bool = false
var _pelvis_idx: int = -1
var _pelvis_parent_idx: int = -1
var _spine_01_idx: int = -1
var _spine_02_idx: int = -1
var _spine_03_idx: int = -1
var _neck_01_idx: int = -1
var _head_idx: int = -1
var _clavicle_l_idx: int = -1
var _clavicle_r_idx: int = -1
var _upperarm_l_idx: int = -1
var _lowerarm_l_idx: int = -1
var _hand_l_idx: int = -1
var _upperarm_r_idx: int = -1
var _lowerarm_r_idx: int = -1
var _hand_r_idx: int = -1
var _thigh_l_idx: int = -1
var _calf_l_idx: int = -1
var _foot_l_idx: int = -1
var _ball_l_idx: int = -1
var _thigh_r_idx: int = -1
var _calf_r_idx: int = -1
var _foot_r_idx: int = -1
var _ball_r_idx: int = -1
var _wheel_l_idx: int = -1
var _wheel_r_idx: int = -1

var _morphed_pelvis_y: float = DEFAULT_NEUTRAL_PELVIS_Y
var _rest_foot_height: float = 0.070
var _push_phase: float = 0.0
var _has_prev_world: bool = false
var _prev_world_pos: Vector3 = Vector3.ZERO
var _prev_world_yaw: float = 0.0
var _prev_world_fwd: Vector3 = Vector3.BACK
var _explicit_wheel_stepped: bool = false


## Pure differential wheel spin math:
##   d_angle_l = (ds - dyaw * half_track) / wheel_r
##   d_angle_r = (ds + dyaw * half_track) / wheel_r
## Positive `ds` moves forward (+Z); positive `dyaw` turns left (CCW from above, around +Y).
static func compute_differential_wheel_deltas(
	ds: float, dyaw: float, p_half_track: float, p_wheel_radius: float
) -> Vector2:
	var r := maxf(p_wheel_radius, 0.05)
	return Vector2((ds - dyaw * p_half_track) / r, (ds + dyaw * p_half_track) / r)


## Ensures this modifier exists in exact order (after `ground_mod`, before `inertia_mod`) on
## `skel` and synchronizes seated metrics, procedural wheel bones, and sibling modifier state.
static func sync_on_view(
	view: Node3D,
	skel: Skeleton3D,
	recipe: Dictionary,
	ground_mod: SkeletonModifier3D,
	inertia_mod: SkeletonModifier3D,
	living_mod: SkeletonModifier3D
) -> SkeletonModifier3D:
	var mod := view.get("seated_modifier") as SkeletonModifier3D
	var wants_seated := CharacterCreatorRecipe.has_mobility_chair(recipe)
	if not wants_seated:
		if mod != null and is_instance_valid(mod):
			mod.call("configure", skel, recipe, ground_mod, inertia_mod, living_mod)
		return mod

	if mod == null or not is_instance_valid(mod):
		mod = load("res://utils/mpfb2/seated_mobility_modifier.gd").new()
		mod.name = "SeatedMobilityModifier"
		skel.add_child(mod)
	if ground_mod != null and is_instance_valid(ground_mod) and ground_mod.get_parent() == skel:
		var target_idx := ground_mod.get_index() + 1
		if mod.get_index() != target_idx:
			skel.move_child(mod, mini(target_idx, skel.get_child_count() - 1))
	mod.call("configure", skel, recipe, ground_mod, inertia_mod, living_mod)
	return mod


## Configures seated state, wheelchair dimensions, procedural wheel bone indices, and sibling
## modifiers from `recipe`.
func configure(
	skel: Skeleton3D,
	recipe: Dictionary,
	p_ground_mod: SkeletonModifier3D,
	p_inertia_mod: SkeletonModifier3D,
	p_living_mod: SkeletonModifier3D
) -> void:
	ground_modifier = p_ground_mod
	inertia_modifier = p_inertia_mod
	living_modifier = p_living_mod

	var wants_seated := CharacterCreatorRecipe.has_mobility_chair(recipe)
	seated_active = wants_seated
	active = wants_seated

	var props: Dictionary = (
		recipe.get("props", {}) as Dictionary if recipe.get("props") is Dictionary else {}
	)
	var sliders: Dictionary = (
		recipe.get("sliders", {}) as Dictionary if recipe.get("sliders") is Dictionary else {}
	)
	var build := clampf(float(sliders.get("build", 0.0)), -1.0, 1.0)
	var power := clampf(float(sliders.get("power", 0.25)), 0.0, 1.0)
	var lineage := clampf(float(sliders.get("lineage", 0.0)), -1.0, 1.0)
	bulk_factor = maxf(0.0, 0.55 * maxf(build, 0.0) + 0.35 * power + 0.45 * maxf(lineage, 0.0))

	if wants_seated:
		var cid := String(props.get("mobility_chair", "")).strip_edges()
		var pcat := Mpfb2PropAttacher.shared_catalog()
		var manifest := pcat.get_prop(cid) if (pcat != null and pcat.has_prop(cid)) else {}
		var metrics := Mpfb2PropAttacher.compute_wheelchair_metrics(manifest, sliders, skel)
		apply_metrics(metrics)
		if skel != null and is_instance_valid(skel):
			Mpfb2PropAttacher.ensure_wheel_axle_bones(skel, metrics)
		var grip := Mpfb2PropAttacher.resolve_grip_hands(props, pcat)
		hold_right_prop = bool(grip.get("right", false))
		hold_left_prop = bool(grip.get("left", false))
	else:
		hold_right_prop = false
		hold_left_prop = false

	_bones_cached = false
	if skel != null and is_instance_valid(skel):
		_cache_bones(skel)
	_sync_sibling_modifiers()


## Applies wheelchair dimension dictionary (from `Mpfb2PropAttacher.compute_wheelchair_metrics`).
func apply_metrics(metrics: Dictionary) -> void:
	seat_y = float(metrics.get("seat_y", DEFAULT_SEAT_Y_M))
	seat_z = float(metrics.get("seat_z", DEFAULT_SEAT_Z_M))
	seat_half_width = float(metrics.get("seat_half_width", 0.210))
	axle_x = float(metrics.get("axle_x", DEFAULT_AXLE_X_M))
	half_track = float(metrics.get("half_track", axle_x))
	wheel_r = maxf(float(metrics.get("wheel_r", DEFAULT_WHEEL_R_M)), 0.12)
	axle_z = float(metrics.get("axle_z", DEFAULT_AXLE_Z_M))
	footrest_y = float(metrics.get("footrest_y", DEFAULT_FOOTREST_Y_M))
	footrest_z = float(metrics.get("footrest_z", DEFAULT_FOOTREST_Z_M))
	backrest_z = float(metrics.get("backrest_z", DEFAULT_BACKREST_Z_M))
	armrest_y = float(metrics.get("armrest_y", DEFAULT_ARMREST_Y_M))


## Synchronizes active clip state & normalized time from `Mpfb2TokenView`.
func sync_clip_state(clip_id: String, norm_t: float) -> void:
	current_clip_id = clip_id
	current_clip_norm_t = clampf(norm_t, 0.0, 1.0)


## Injects explicit differential wheel motion `(ds, dyaw)` (used by tests & scripted roll probes).
func step_wheel_motion(ds: float, dyaw: float) -> void:
	var deltas := compute_differential_wheel_deltas(ds, dyaw, half_track, wheel_r)
	wheel_angle_l += deltas.x
	wheel_angle_r += deltas.y
	last_ds = ds
	last_dyaw = dyaw
	_explicit_wheel_stepped = true
	if absf(ds) > 1.0e-5:
		_push_phase = fposmod(_push_phase + ds / 0.52, 1.0)


## Resets wheel spin angles and world-motion history (deterministic thumbnails / test resets).
func reset_wheel_motion() -> void:
	wheel_angle_l = 0.0
	wheel_angle_r = 0.0
	_push_phase = 0.0
	last_ds = 0.0
	last_dyaw = 0.0
	_has_prev_world = false
	_explicit_wheel_stepped = false


## Cloak/robe floor-clamp clearance height above ground (keeps flowing hems above footrests).
func seated_cloak_clearance_y() -> float:
	return footrest_y + CLOAK_CLEARANCE_ABOVE_FOOTREST_M


## Seated pelvis target Y in skeleton space (`seat_y` + proportion-scaled glute clearance).
func target_seated_pelvis_y(skel: Skeleton3D = null) -> float:
	var pel_y := _morphed_pelvis_y
	if skel != null and is_instance_valid(skel):
		var pi := skel.find_bone("pelvis")
		if pi >= 0:
			pel_y = maxf(skel.get_bone_global_rest(pi).origin.y, 0.05)
	var prop_scale := clampf(pel_y / DEFAULT_NEUTRAL_PELVIS_Y, 0.68, 1.35)
	var glute_offset := clampf(0.072 * prop_scale, 0.052, 0.092)
	return seat_y + glute_offset


## Seated `measure_bounds()` figure top height (~1.25 m for Neutral) for nameplates & `TokenGhost`.
func compute_seated_figure_top(skel: Skeleton3D, headroom_m: float) -> float:
	if skel == null or not is_instance_valid(skel):
		return 1.25
	var head_idx := skel.find_bone("head")
	var pel_idx := skel.find_bone("pelvis")
	if head_idx < 0 or pel_idx < 0:
		return 1.25
	var standing_head_y := skel.get_bone_global_rest(head_idx).origin.y
	var standing_pelvis_y := maxf(skel.get_bone_global_rest(pel_idx).origin.y, 0.05)
	var seated_pelvis_y := target_seated_pelvis_y(skel)
	var seated_head_y := standing_head_y - (standing_pelvis_y - seated_pelvis_y)
	var extra_hat := maxf(headroom_m - DEFAULT_CROWN_HEADROOM_M, 0.0)
	return maxf(seated_head_y + SEATED_CROWN_OFFSET_M + extra_hat, MIN_SEATED_FIGURE_HEIGHT_M)


func _sync_sibling_modifiers() -> void:
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("seated_override", seated_active)
		if seated_active:
			var ik: Variant = ground_modifier.get("leg_ik")
			if ik is SkeletonModifier3D and is_instance_valid(ik):
				(ik as SkeletonModifier3D).active = false
			var vlim: Variant = ground_modifier.get("leg_vel_limit")
			if vlim is SkeletonModifier3D and is_instance_valid(vlim):
				(vlim as SkeletonModifier3D).active = false
	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.set(
			"seated_floor_clamp_clearance_m", seated_cloak_clearance_y() if seated_active else 0.0
		)
		inertia_modifier.call("sync_floor_clamp", true)
	if living_modifier != null and is_instance_valid(living_modifier):
		living_modifier.set("seated_mode", seated_active)


func _cache_bones(skel: Skeleton3D) -> void:
	_pelvis_idx = skel.find_bone("pelvis")
	_pelvis_parent_idx = skel.get_bone_parent(_pelvis_idx) if _pelvis_idx >= 0 else -1
	_spine_01_idx = skel.find_bone("spine_01")
	_spine_02_idx = skel.find_bone("spine_02")
	_spine_03_idx = skel.find_bone("spine_03")
	_neck_01_idx = skel.find_bone("neck_01")
	_head_idx = skel.find_bone("head")
	_clavicle_l_idx = skel.find_bone("clavicle_l")
	_clavicle_r_idx = skel.find_bone("clavicle_r")
	_upperarm_l_idx = skel.find_bone("upperarm_l")
	_lowerarm_l_idx = skel.find_bone("lowerarm_l")
	_hand_l_idx = skel.find_bone("hand_l")
	_upperarm_r_idx = skel.find_bone("upperarm_r")
	_lowerarm_r_idx = skel.find_bone("lowerarm_r")
	_hand_r_idx = skel.find_bone("hand_r")
	_thigh_l_idx = skel.find_bone("thigh_l")
	_calf_l_idx = skel.find_bone("calf_l")
	_foot_l_idx = skel.find_bone("foot_l")
	_ball_l_idx = skel.find_bone("ball_l")
	_thigh_r_idx = skel.find_bone("thigh_r")
	_calf_r_idx = skel.find_bone("calf_r")
	_foot_r_idx = skel.find_bone("foot_r")
	_ball_r_idx = skel.find_bone("ball_r")
	_wheel_l_idx = skel.find_bone(Mpfb2PropAttacher.WHEEL_BONE_L)
	_wheel_r_idx = skel.find_bone(Mpfb2PropAttacher.WHEEL_BONE_R)

	if _pelvis_idx >= 0:
		_morphed_pelvis_y = maxf(skel.get_bone_global_rest(_pelvis_idx).origin.y, 0.05)
	if _foot_l_idx >= 0:
		_rest_foot_height = clampf(skel.get_bone_global_rest(_foot_l_idx).origin.y, 0.050, 0.095)
	_bones_cached = true


func _process_modification_with_delta(delta: float) -> void:
	if not seated_active:
		return
	var skel := get_skeleton()
	if skel == null or not is_instance_valid(skel):
		return
	if not _bones_cached:
		_cache_bones(skel)
	if _pelvis_idx < 0:
		return

	# Always keep standing TwoBoneIK3D disabled while seated.
	if ground_modifier != null and is_instance_valid(ground_modifier):
		var ik: Variant = ground_modifier.get("leg_ik")
		if ik is SkeletonModifier3D and is_instance_valid(ik) and (ik as SkeletonModifier3D).active:
			(ik as SkeletonModifier3D).active = false

	var dt := clampf(delta, 0.0, 0.1)
	var prop_scale := clampf(_morphed_pelvis_y / DEFAULT_NEUTRAL_PELVIS_Y, 0.68, 1.35)
	last_proportion_scale = prop_scale

	var target_pelvis_y := target_seated_pelvis_y(skel)
	var target_pelvis_z := seat_z + 0.014 * bulk_factor
	last_pelvis_y = target_pelvis_y
	last_pelvis_z = target_pelvis_z

	# 1. Observe world horizontal travel & yaw delta for real-time differential wheel spin.
	var moved_world := _observe_world_wheel_motion(skel)
	var is_ko := KO_CLIPS.has(current_clip_id)
	var is_loco := LOCOMOTION_CLIPS.has(current_clip_id) and not is_ko

	# 2. Anchor pelvis onto seat cushion & stabilize seated pelvis orientation.
	var ko_blend := 0.0
	if current_clip_id == "down01":
		ko_blend = 1.0
	elif current_clip_id == "down01_start":
		ko_blend = _smoothstep01(current_clip_norm_t / 0.85)
	last_ko_blend = ko_blend

	_anchor_seated_pelvis(skel, target_pelvis_y, target_pelvis_z, ko_blend)

	# 3. Pose both legs (and any Wave 12B leg prosthetics) cleanly onto cushion & footplates.
	_pose_seated_leg(skel, _thigh_l_idx, _calf_l_idx, _foot_l_idx, _ball_l_idx, 1.0)
	_pose_seated_leg(skel, _thigh_r_idx, _calf_r_idx, _foot_r_idx, _ball_r_idx, -1.0)

	# 4. Apply seated KO slump (zero supine floor plunge or backrest/wheel clipping) OR
	#    rhythmic seated push-rim arm cadence during locomotion.
	if ko_blend > 0.001:
		last_push_blend = 0.0
		_apply_seated_ko_slump(skel, ko_blend)
	elif is_loco:
		if not moved_world and not _explicit_wheel_stepped:
			var roll_mps := 1.65 if current_clip_id == "run" else 1.05
			var ds_clip := roll_mps * dt
			var d_ang := compute_differential_wheel_deltas(ds_clip, 0.0, half_track, wheel_r)
			wheel_angle_l += d_ang.x
			wheel_angle_r += d_ang.y
		_push_phase = current_clip_norm_t if not moved_world else _push_phase
		last_push_blend = 1.0
		last_push_phase = _push_phase
		_apply_push_rim_cadence(skel, _push_phase)
	else:
		last_push_blend = 0.0
		_clear_idle_armrest_overlap(skel)
	_explicit_wheel_stepped = false

	# 5. Apply accumulated differential wheel spin to procedural `wheel_l` & `wheel_r` bones.
	_apply_wheel_bone_rotations(skel)


func _observe_world_wheel_motion(skel: Skeleton3D) -> bool:
	if not skel.is_inside_tree():
		return false
	var gx := skel.global_transform
	var cur_pos := gx.origin
	var fwd := Vector3(gx.basis.z.x, 0.0, gx.basis.z.z)
	fwd = fwd.normalized() if fwd.length_squared() > 1.0e-6 else Vector3.BACK
	var cur_yaw := atan2(fwd.x, fwd.z)

	if not _has_prev_world:
		_prev_world_pos = cur_pos
		_prev_world_yaw = cur_yaw
		_prev_world_fwd = fwd
		_has_prev_world = true
		return false

	var dp := cur_pos - _prev_world_pos
	dp.y = 0.0
	var dyaw := angle_difference(_prev_world_yaw, cur_yaw)
	var mid_fwd := _prev_world_fwd + fwd
	mid_fwd = mid_fwd.normalized() if mid_fwd.length_squared() > 1.0e-6 else fwd
	var ds := dp.dot(mid_fwd)

	_prev_world_pos = cur_pos
	_prev_world_yaw = cur_yaw
	_prev_world_fwd = fwd

	if dp.length() > MAX_SINGLE_STEP_TRAVEL_M:
		return false
	if absf(ds) < 1.0e-5 and absf(dyaw) < 1.0e-5:
		return false

	var deltas := compute_differential_wheel_deltas(ds, dyaw, half_track, wheel_r)
	wheel_angle_l += deltas.x
	wheel_angle_r += deltas.y
	last_ds = ds
	last_dyaw = dyaw
	if absf(ds) > 1.0e-5:
		_push_phase = fposmod(_push_phase + ds / 0.52, 1.0)
	return true


func _anchor_seated_pelvis(
	skel: Skeleton3D, target_y: float, target_z: float, ko_blend: float
) -> void:
	var rest_pel_q := (
		skel.get_bone_global_rest(_pelvis_idx).basis.get_rotation_quaternion().normalized()
	)
	var cur_pel_q := (
		skel.get_bone_global_pose(_pelvis_idx).basis.get_rotation_quaternion().normalized()
	)
	var delta_q := (cur_pel_q * rest_pel_q.inverse()).normalized()
	var euler := Basis(delta_q).get_euler(EULER_ORDER_YXZ)

	var desired_pel_q: Quaternion
	if ko_blend > 0.001:
		var ko_q := Quaternion(Vector3.RIGHT, deg_to_rad(8.0 * ko_blend))
		var upright_q := (
			(
				Quaternion(Vector3.UP, clampf(euler.y * 0.45, -0.35, 0.35))
				* Quaternion(Vector3.RIGHT, clampf(euler.x, -0.14, 0.17))
				* Quaternion(Vector3.BACK, clampf(euler.z, -0.10, 0.10))
			)
			. normalized()
		)
		desired_pel_q = (upright_q.slerp(ko_q, ko_blend) * rest_pel_q).normalized()
	else:
		var clamped_delta := (
			(
				Quaternion(Vector3.UP, clampf(euler.y * 0.45, -0.35, 0.35))
				* Quaternion(Vector3.RIGHT, clampf(euler.x, -0.14, 0.17))
				* Quaternion(Vector3.BACK, clampf(euler.z, -0.10, 0.10))
			)
			. normalized()
		)
		desired_pel_q = (clamped_delta * rest_pel_q).normalized()

	# Save spine_01 global orientation on upright clips so upper-body Mixamo stances & emotes
	# (battlewait01, cast_spell, wave, victory, attack_melee, damage01) keep full expressiveness.
	var saved_sp1_q := Quaternion.IDENTITY
	var preserve_upper := ko_blend < 0.001 and _spine_01_idx >= 0
	if preserve_upper:
		saved_sp1_q = (
			skel.get_bone_global_pose(_spine_01_idx).basis.get_rotation_quaternion().normalized()
		)

	_set_bone_global_rot(skel, _pelvis_idx, desired_pel_q)

	var target_origin := Vector3(0.0, target_y, target_z)
	if _pelvis_parent_idx >= 0:
		var p_inv := skel.get_bone_global_pose(_pelvis_parent_idx).affine_inverse()
		skel.set_bone_pose_position(_pelvis_idx, p_inv * target_origin)
	else:
		skel.set_bone_pose_position(_pelvis_idx, target_origin)

	if preserve_upper:
		_set_bone_global_rot(skel, _spine_01_idx, saved_sp1_q)


func _pose_seated_leg(
	skel: Skeleton3D, thigh_i: int, calf_i: int, foot_i: int, ball_i: int, side_sign: float
) -> void:
	if thigh_i < 0 or calf_i < 0 or foot_i < 0:
		return
	var th_rest := skel.get_bone_global_rest(thigh_i)
	var ca_rest := skel.get_bone_global_rest(calf_i)
	var fo_rest := skel.get_bone_global_rest(foot_i)

	var l1 := maxf(th_rest.origin.distance_to(ca_rest.origin), 0.12)
	var l2 := maxf(ca_rest.origin.distance_to(fo_rest.origin), 0.12)
	var hip_pos := skel.get_bone_global_pose(thigh_i).origin

	var foot_x := side_sign * clampf(absf(hip_pos.x) * 1.06, 0.095, seat_half_width - 0.055)
	var ankle_y := footrest_y + _rest_foot_height + 0.006
	var leg_sum := l1 + l2
	var ankle_z := clampf(
		footrest_z + (leg_sum - 0.775) * 0.16, footrest_z - 0.055, footrest_z + 0.032
	)
	var ankle_target := Vector3(foot_x, ankle_y, ankle_z)

	var d_vec := ankle_target - hip_pos
	var d_raw := d_vec.length()
	var d := clampf(d_raw, absf(l1 - l2) + 0.025, (l1 + l2) * 0.96)
	var u := d_vec / maxf(d_raw, 1.0e-5)
	var knee_hint := Vector3(side_sign * 0.08, 0.7071, 0.7071).normalized()
	var perp := knee_hint - u * knee_hint.dot(u)
	perp = perp.normalized() if perp.length_squared() > 1.0e-6 else Vector3.UP

	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(1.0 - cos_a * cos_a, 0.0))
	var knee_pos := hip_pos + (u * cos_a + perp * sin_a) * l1
	# Keep knees cleanly above the seat cushion edge on short builds.
	var min_knee_y := seat_y + 0.030
	if knee_pos.y < min_knee_y:
		knee_pos.y = min_knee_y
		knee_pos = hip_pos + (knee_pos - hip_pos).normalized() * l1

	# Aim thigh from rest direction toward (knee_pos - hip_pos) with neutral sagittal alignment.
	var th_rest_dir := (ca_rest.origin - th_rest.origin).normalized()
	var th_tgt_dir := (knee_pos - hip_pos).normalized()
	var th_q := _aim_bone_global_rot(th_rest, th_rest_dir, th_tgt_dir, Vector3(1.0, 0.0, 0.0))
	_set_bone_global_rot(skel, thigh_i, th_q)

	var posed_knee := skel.get_bone_global_pose(calf_i).origin
	var ca_rest_dir := (fo_rest.origin - ca_rest.origin).normalized()
	var ca_tgt_dir := (ankle_target - posed_knee).normalized()
	var ca_q := _aim_bone_global_rot(ca_rest, ca_rest_dir, ca_tgt_dir, Vector3(1.0, 0.0, 0.0))
	_set_bone_global_rot(skel, calf_i, ca_q)

	# Rest foot flat on the slightly angled footrest (+6 deg toe lift, neutral roll/yaw).
	var fo_rest_q := fo_rest.basis.get_rotation_quaternion().normalized()
	var foot_tilt := Quaternion(Vector3.RIGHT, deg_to_rad(-6.0))
	_set_bone_global_rot(skel, foot_i, (foot_tilt * fo_rest_q).normalized())
	if ball_i >= 0:
		var ba_rest_q := (
			skel.get_bone_global_rest(ball_i).basis.get_rotation_quaternion().normalized()
		)
		_set_bone_global_rot(skel, ball_i, (foot_tilt * ba_rest_q).normalized())


func _apply_seated_ko_slump(skel: Skeleton3D, blend: float) -> void:
	# Slump torso, neck & head forward and gently sideways inside the chair frame, with arms
	# resting heavily onto the lap/armrests (zero supine backrest penetration or floor plunge!).
	var spine_specs := [
		[_spine_01_idx, 13.0, 0.0, 3.0],
		[_spine_02_idx, 15.0, -3.5, 4.0],
		[_spine_03_idx, 14.0, -4.0, 3.5],
		[_neck_01_idx, 14.0, -4.0, 5.0],
		[_head_idx, 18.0, -6.0, 6.0],
	]
	var accum_q := Quaternion.IDENTITY
	for sp in spine_specs:
		var bi: int = sp[0]
		if bi < 0:
			continue
		var step_q := _euler_yxz_quat(
			deg_to_rad(float(sp[1])), deg_to_rad(float(sp[2])), deg_to_rad(float(sp[3]))
		)
		accum_q = (accum_q * step_q).normalized()
		var rest_q := skel.get_bone_global_rest(bi).basis.get_rotation_quaternion().normalized()
		var slump_q := (accum_q * rest_q).normalized()
		if blend >= 0.999:
			_set_bone_global_rot(skel, bi, slump_q)
		else:
			var cur_q := skel.get_bone_global_pose(bi).basis.get_rotation_quaternion().normalized()
			_set_bone_global_rot(skel, bi, cur_q.slerp(slump_q, blend).normalized())

	# Drape both arms gently forward/inward onto the top of the lap inside the armrest envelope.
	var lap_y := seat_y + 0.185
	var lap_z := seat_z + 0.190
	var lap_x := minf(seat_half_width - 0.055, 0.155)
	_pose_arm_to_target(
		skel,
		_upperarm_l_idx,
		_lowerarm_l_idx,
		_hand_l_idx,
		Vector3(lap_x, lap_y, lap_z),
		1.0,
		blend
	)
	_pose_arm_to_target(
		skel,
		_upperarm_r_idx,
		_lowerarm_r_idx,
		_hand_r_idx,
		Vector3(-lap_x, lap_y, lap_z),
		-1.0,
		blend
	)


func _apply_push_rim_cadence(skel: Skeleton3D, phase_01: float) -> void:
	var u := fposmod(phase_01, 1.0)
	var stroke_z: float
	var stroke_y: float
	var torso_lean_deg: float
	if u < 0.58:
		# Power stroke: grip upper-outer push-rim crown and sweep forward cleanly outside armrests.
		var t := _smoothstep01(u / 0.58)
		stroke_z = lerpf(-0.035, 0.155, t)
		stroke_y = sin(t * PI) * 0.032
		torso_lean_deg = lerpf(3.0, 9.0, sin(t * PI))
	else:
		# Smooth recovery arc over the outer push-rim crown back to rear-top grip.
		var t := _smoothstep01((u - 0.58) / 0.42)
		stroke_z = lerpf(0.155, -0.035, t)
		stroke_y = sin(t * PI) * 0.056
		torso_lean_deg = lerpf(3.0, 1.5, sin(t * PI))

	if _spine_02_idx >= 0:
		_apply_skel_rot(skel, _spine_02_idx, Quaternion(Vector3.RIGHT, deg_to_rad(torso_lean_deg)))
	if _spine_03_idx >= 0:
		_apply_skel_rot(
			skel, _spine_03_idx, Quaternion(Vector3.RIGHT, deg_to_rad(torso_lean_deg * 0.6))
		)

	var armrest_outer_x := seat_half_width * 1.12
	var rim_x := maxf(axle_x + 0.034, armrest_outer_x + 0.048)
	var rim_y := maxf(wheel_r * 1.85, 0.500) + stroke_y
	var rim_z := axle_z + stroke_z
	var w_l := 0.25 if hold_left_prop else 1.0
	var w_r := 0.25 if hold_right_prop else 1.0
	var pole_l := Vector3(0.92, 0.14, -0.34).normalized()
	var pole_r := Vector3(-0.92, 0.14, -0.34).normalized()
	_pose_arm_to_target(
		skel,
		_upperarm_l_idx,
		_lowerarm_l_idx,
		_hand_l_idx,
		Vector3(rim_x, rim_y, rim_z),
		1.0,
		w_l,
		pole_l
	)
	_pose_arm_to_target(
		skel,
		_upperarm_r_idx,
		_lowerarm_r_idx,
		_hand_r_idx,
		Vector3(-rim_x, rim_y, rim_z),
		-1.0,
		w_r,
		pole_r
	)


func _clear_idle_armrest_overlap(skel: Skeleton3D) -> void:
	# Standing idle clips drop arms straight down into the wheelchair armrest/wheel zone.
	# Gently lift any low-hanging hand onto the armrest/rim while leaving raised Mixamo emotes
	# (cast_spell, wave, victory, attack_melee, combat_idle, damage01) completely untouched.
	var clear_y := armrest_y + 0.048
	var rest_z := seat_z + 0.165
	for side_spec in [
		[_upperarm_l_idx, _lowerarm_l_idx, _hand_l_idx, 1.0, hold_left_prop],
		[_upperarm_r_idx, _lowerarm_r_idx, _hand_r_idx, -1.0, hold_right_prop],
	]:
		var ua_i: int = side_spec[0]
		var la_i: int = side_spec[1]
		var ha_i: int = side_spec[2]
		var sgn: float = side_spec[3]
		var holding: bool = side_spec[4]
		if ua_i < 0 or la_i < 0 or ha_i < 0:
			continue
		var hpos := skel.get_bone_global_pose(ha_i).origin
		if hpos.y >= clear_y - 0.020:
			continue
		var w := _smoothstep01((clear_y - hpos.y) / 0.18)
		if holding:
			w *= 0.65
		var rest_x := sgn * (seat_half_width + 0.008)
		var target := Vector3(rest_x, clear_y + (0.04 if holding else 0.0), rest_z)
		_pose_arm_to_target(skel, ua_i, la_i, ha_i, target, sgn, w)


func _pose_arm_to_target(
	skel: Skeleton3D,
	ua_i: int,
	la_i: int,
	ha_i: int,
	hand_target: Vector3,
	side_sign: float,
	blend: float,
	pole_override: Vector3 = Vector3.ZERO
) -> void:
	if ua_i < 0 or la_i < 0 or ha_i < 0 or blend <= 0.001:
		return
	var ua_rest := skel.get_bone_global_rest(ua_i)
	var la_rest := skel.get_bone_global_rest(la_i)
	var ha_rest := skel.get_bone_global_rest(ha_i)
	var l1 := maxf(ua_rest.origin.distance_to(la_rest.origin), 0.10)
	var l2 := maxf(la_rest.origin.distance_to(ha_rest.origin), 0.10)
	var sh_pos := skel.get_bone_global_pose(ua_i).origin

	var d_vec := hand_target - sh_pos
	var d_raw := d_vec.length()
	var d := clampf(d_raw, absf(l1 - l2) + 0.025, (l1 + l2) * 0.97)
	var u := d_vec / maxf(d_raw, 1.0e-5)
	var pole := (
		pole_override.normalized()
		if pole_override.length_squared() > 1.0e-5
		else Vector3(side_sign * 0.72, -0.20, -0.66).normalized()
	)
	var perp := pole - u * pole.dot(u)
	perp = perp.normalized() if perp.length_squared() > 1.0e-6 else Vector3.BACK

	var cos_a := clampf((l1 * l1 + d * d - l2 * l2) / (2.0 * l1 * d), -1.0, 1.0)
	var sin_a := sqrt(maxf(1.0 - cos_a * cos_a, 0.0))
	var elbow_pos := sh_pos + (u * cos_a + perp * sin_a) * l1

	var ua_rest_dir := (la_rest.origin - ua_rest.origin).normalized()
	var ua_tgt_dir := (elbow_pos - sh_pos).normalized()
	var ua_q := (
		(Quaternion(ua_rest_dir, ua_tgt_dir) * ua_rest.basis.get_rotation_quaternion()).normalized()
	)
	var cur_ua_q := skel.get_bone_global_pose(ua_i).basis.get_rotation_quaternion().normalized()
	_set_bone_global_rot(skel, ua_i, cur_ua_q.slerp(ua_q, blend).normalized())

	var posed_elbow := skel.get_bone_global_pose(la_i).origin
	var la_rest_dir := (ha_rest.origin - la_rest.origin).normalized()
	var la_tgt_dir := (hand_target - posed_elbow).normalized()
	var la_q := (
		(Quaternion(la_rest_dir, la_tgt_dir) * la_rest.basis.get_rotation_quaternion()).normalized()
	)
	var cur_la_q := skel.get_bone_global_pose(la_i).basis.get_rotation_quaternion().normalized()
	_set_bone_global_rot(skel, la_i, cur_la_q.slerp(la_q, blend).normalized())


func _apply_wheel_bone_rotations(skel: Skeleton3D) -> void:
	if _wheel_l_idx < 0:
		_wheel_l_idx = skel.find_bone(Mpfb2PropAttacher.WHEEL_BONE_L)
	if _wheel_r_idx < 0:
		_wheel_r_idx = skel.find_bone(Mpfb2PropAttacher.WHEEL_BONE_R)
	if _wheel_l_idx >= 0:
		var rest_q_l := skel.get_bone_rest(_wheel_l_idx).basis.get_rotation_quaternion()
		skel.set_bone_pose_rotation(
			_wheel_l_idx, (rest_q_l * Quaternion(Vector3.RIGHT, wheel_angle_l)).normalized()
		)
	if _wheel_r_idx >= 0:
		var rest_q_r := skel.get_bone_rest(_wheel_r_idx).basis.get_rotation_quaternion()
		skel.set_bone_pose_rotation(
			_wheel_r_idx, (rest_q_r * Quaternion(Vector3.RIGHT, wheel_angle_r)).normalized()
		)


static func _aim_bone_global_rot(
	rest_xf: Transform3D, rest_dir: Vector3, target_dir: Vector3, hint_x: Vector3
) -> Quaternion:
	var q_aim := Quaternion(rest_dir, target_dir)
	var aimed_basis := Basis(q_aim) * rest_xf.basis
	# Remove unwanted axial roll around `target_dir` so knees track cleanly forward.
	var cur_x := aimed_basis.x - target_dir * aimed_basis.x.dot(target_dir)
	var des_x := hint_x - target_dir * hint_x.dot(target_dir)
	if cur_x.length_squared() > 1.0e-5 and des_x.length_squared() > 1.0e-5:
		var twist_q := Quaternion(cur_x.normalized(), des_x.normalized())
		aimed_basis = Basis(twist_q) * aimed_basis
	return aimed_basis.orthonormalized().get_rotation_quaternion().normalized()


static func _set_bone_global_rot(skel: Skeleton3D, bi: int, target_global_q: Quaternion) -> void:
	var parent_idx := skel.get_bone_parent(bi)
	if parent_idx < 0:
		skel.set_bone_pose_rotation(bi, target_global_q.normalized())
		return
	var g_parent := (
		skel.get_bone_global_pose(parent_idx).basis.get_rotation_quaternion().normalized()
	)
	skel.set_bone_pose_rotation(bi, (g_parent.inverse() * target_global_q).normalized())


static func _apply_skel_rot(skel: Skeleton3D, bone_idx: int, q_skel: Quaternion) -> void:
	var parent_idx := skel.get_bone_parent(bone_idx)
	var local_cur := skel.get_bone_pose_rotation(bone_idx).normalized()
	if parent_idx < 0:
		skel.set_bone_pose_rotation(bone_idx, (q_skel * local_cur).normalized())
		return
	var g_parent := (
		skel.get_bone_global_pose(parent_idx).basis.get_rotation_quaternion().normalized()
	)
	var local_delta := (g_parent.inverse() * q_skel * g_parent).normalized()
	skel.set_bone_pose_rotation(bone_idx, (local_delta * local_cur).normalized())


static func _euler_yxz_quat(rx: float, ry: float, rz: float) -> Quaternion:
	return (
		(Quaternion(Vector3.UP, ry) * Quaternion(Vector3.RIGHT, rx) * Quaternion(Vector3.BACK, rz))
		. normalized()
	)


static func _smoothstep01(t: float) -> float:
	var x := clampf(t, 0.0, 1.0)
	return x * x * (3.0 - 2.0 * x)
