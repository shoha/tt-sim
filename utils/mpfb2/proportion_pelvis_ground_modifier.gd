extends SkeletonModifier3D

## First SkeletonModifier3D pass under an MPFB2 CharacterAssembler Skeleton3D.
##
## Responsibilities (post-AnimationMixer, pre-TabletopInertiaModifier, pre-skinning):
## 1. Guarantees proportion-safe hip-ratio pelvis translation scaling relative to
##    animation_manifest.json's `neutral_pelvis_y` without double-scaling
##    Skeleton3D.motion_scale.
## 2. Measures the lowest anatomical sole contact point (heel, ball, toe, including
##    equipped footwear sole thickness) in skeleton space and settles `pelvis.y` so
##    grounded stances kiss y = 0 within +/-0.5 cm across all 6 archetypes.
## 3. Updates LOD-gated native Godot 4.7 TwoBoneIK3D foot targets, knee poles, and
##    LimitAngularVelocityModifier3D for landing knee-bend compression and base-less
##    terrain slope planting (keeping distant flat-plinth idle tokens at zero IK cost).
##
## Loaded lazily by path (no `class_name`) so it stays out of the startup boot graph.

signal ground_normal_changed(normal: Vector3)

const DEFAULT_NEUTRAL_PELVIS_Y := 0.87389
const MAX_PELVIS_OFFSET_M := 0.22
const MAX_COLLAPSE_LIFT_M := 0.34
const COLLAPSE_FLOOR_MARGIN_M := 0.005
const GROUND_UP_RATE := 65.0
const GROUND_DOWN_RATE := 34.0
const DECAY_RATE := 16.0
const MAX_PENETRATION_SLOP_M := 0.0025
const MAX_HOVER_SLOP_M := 0.0045
const IK_LOD_DISTANCE_M := 10.0
const IK_LOD_DISTANCE_SQ := IK_LOD_DISTANCE_M * IK_LOD_DISTANCE_M
const SLOPE_RAY_INTERVAL_S := 0.12
const SLOPE_POS_THRESHOLD_M := 0.001
const SLOPE_POS_THRESHOLD_SQ := SLOPE_POS_THRESHOLD_M * SLOPE_POS_THRESHOLD_M
const SLOPE_YAW_THRESHOLD_RAD := 0.00872665  # 0.5 deg
const SLOPE_MAX_OFFSET_M := 0.12
const TERRAIN_COLLISION_MASK := 1
const LEG_ANGULAR_LIMIT_RAD_S := 12.0
const POLE_FORWARD_DIST_M := 0.45

const UNGROUNDED_CLIPS: Array[String] = ["down01_start", "down01"]
const FALLBACK_COLLAPSE_RADII: Dictionary = {
	"pelvis": 0.11,
	"spine_01": 0.11,
	"spine_02": 0.11,
	"spine_03": 0.12,
	"head": 0.10,
	"thigh_l": 0.08,
	"thigh_r": 0.08,
	"calf_l": 0.065,
	"calf_r": 0.065,
	"lowerarm_l": 0.045,
	"lowerarm_r": 0.045,
	"hand_l": 0.035,
	"hand_r": 0.035,
}
const COLLAPSE_BONES: Array[String] = [
	"pelvis",
	"spine_01",
	"spine_02",
	"spine_03",
	"head",
	"thigh_l",
	"thigh_r",
	"calf_l",
	"calf_r",
	"foot_l",
	"foot_r",
	"upperarm_l",
	"upperarm_r",
	"lowerarm_l",
	"lowerarm_r",
	"hand_l",
	"hand_r",
]
const FOOT_HEEL_DIRS: Array[Vector3] = [
	Vector3(0.0, -1.0, 0.0),
	Vector3(0.0, -0.94, -0.34),
	Vector3(0.0, -0.707, -0.707),
	Vector3(0.0, -0.25, -0.968),
	Vector3(0.0, 0.0, -1.0),
	Vector3(0.6, -0.8, 0.0),
	Vector3(-0.6, -0.8, 0.0),
	Vector3(0.5, -0.7, -0.5),
	Vector3(-0.5, -0.7, -0.5),
]
const FOOT_BALL_DIRS: Array[Vector3] = [
	Vector3(0.0, -1.0, 0.0),
	Vector3(0.0, -0.94, 0.34),
	Vector3(0.0, -0.707, 0.707),
	Vector3(0.0, -0.5, 0.866),
	Vector3(0.0, -0.25, 0.968),
	Vector3(0.0, 0.0, 1.0),
	Vector3(0.6, -0.8, 0.0),
	Vector3(-0.6, -0.8, 0.0),
	Vector3(0.5, -0.7, 0.5),
	Vector3(-0.5, -0.7, 0.5),
]
const COLLAPSE_EXTREMITY_DIRS: Array[Vector3] = [
	Vector3(0.0, 0.0, -1.0),
	Vector3(0.0, 0.0, 1.0),
	Vector3(1.0, 0.0, 0.0),
	Vector3(-1.0, 0.0, 0.0),
	Vector3(0.0, -1.0, 0.0),
	Vector3(0.0, 1.0, 0.0),
	Vector3(0.0, 0.707, 0.707),
	Vector3(0.0, 0.707, -0.707),
	Vector3(0.0, -0.707, 0.707),
	Vector3(0.0, -0.707, -0.707),
	Vector3(0.707, 0.0, 0.707),
	Vector3(0.707, 0.0, -0.707),
	Vector3(-0.707, 0.0, 0.707),
	Vector3(-0.707, 0.0, -0.707),
	Vector3(0.707, 0.707, 0.0),
	Vector3(0.707, -0.707, 0.0),
	Vector3(-0.707, 0.707, 0.0),
	Vector3(-0.707, -0.707, 0.0),
	Vector3(0.577, 0.577, 0.577),
	Vector3(-0.577, 0.577, 0.577),
	Vector3(0.577, -0.577, 0.577),
	Vector3(-0.577, -0.577, 0.577),
	Vector3(0.577, 0.577, -0.577),
	Vector3(-0.577, 0.577, -0.577),
	Vector3(0.577, -0.577, -0.577),
	Vector3(-0.577, -0.577, -0.577),
]

var neutral_pelvis_y: float = DEFAULT_NEUTRAL_PELVIS_Y
var is_dragging: bool = false
var has_base_disc: bool = true
var instant_snap: bool = false
var force_ik_enabled: bool = false
var current_clip_id: String = ""
var current_contact_windows: Dictionary = {}
var current_clip_norm_t: float = 0.0
var is_focused_or_highlighted: bool = false
var seated_override: bool = false

## External vertical drop offset requested by TabletopInertiaModifier (negative = crouch).
var external_pelvis_drop_y: float = 0.0

## Native Godot 4.7 IK and angular-velocity modifiers owned by this pass.
var leg_ik: TwoBoneIK3D = null
var leg_vel_limit: LimitAngularVelocityModifier3D = null

## Read by LivingMotionModifier after TwoBoneIK3D to keep planted boots flat on the ground.
var ik_planted_active: bool = false
var ik_planted_weight: float = 0.0
var saved_foot_rot_l: Quaternion = Quaternion.IDENTITY
var saved_foot_rot_r: Quaternion = Quaternion.IDENTITY
var saved_foot_planted_l: bool = false
var saved_foot_planted_r: bool = false

## Diagnostics for tests and probes.
var last_raw_sole_y: float = 0.0
var last_grounded_sole_y: float = 0.0
var last_pelvis_y_offset: float = 0.0
var last_hip_ratio: float = 1.0
var slope_raycast_count: int = 0
var cached_ground_normal: Vector3 = Vector3.UP

var _pelvis_idx: int = -1
var _pelvis_parent_idx: int = -1
var _thigh_l_idx: int = -1
var _calf_l_idx: int = -1
var _foot_l_idx: int = -1
var _ball_l_idx: int = -1
var _thigh_r_idx: int = -1
var _calf_r_idx: int = -1
var _foot_r_idx: int = -1
var _ball_r_idx: int = -1

var _samples_l: Array[Dictionary] = []
var _samples_r: Array[Dictionary] = []
var _collapse_samples: Array[Dictionary] = []
var _fallback_collapse_bones: Array[Dictionary] = []
var _collapse_provider: Callable = Callable()
var _collapse_ready: bool = false
var _sole_bottom_y: float = 0.0
var _morphed_pelvis_y: float = DEFAULT_NEUTRAL_PELVIS_Y
var _contacts_ready: bool = false

var _pelvis_y_offset: float = 0.0
var _snap_next: bool = true
var _slope_timer: float = 0.0
var _slope_dy_l: float = 0.0
var _slope_dy_r: float = 0.0
var _slope_cache_valid: bool = false
var _slope_dirty: bool = true
var _slope_cached_pos: Vector3 = Vector3.ZERO
var _slope_cached_yaw: float = 0.0
var _slope_cached_pos_q: Vector3i = Vector3i.ZERO
var _slope_cached_yaw_q: int = 0
var _prev_ik_active: bool = false

var _foot_target_l: Marker3D = null
var _foot_target_r: Marker3D = null
var _knee_pole_l: Marker3D = null
var _knee_pole_r: Marker3D = null


## Creates and attaches the LOD-gated native TwoBoneIK3D + LimitAngularVelocityModifier3D
## nodes to `skel` (caller inserts TabletopInertiaModifier between self and leg_ik).
func setup_leg_ik(skel: Skeleton3D) -> void:
	if skel == null or not is_instance_valid(skel):
		return
	if _foot_target_l == null or not is_instance_valid(_foot_target_l):
		_foot_target_l = Marker3D.new()
		_foot_target_l.name = "FootTargetL"
		skel.add_child(_foot_target_l)
	if _foot_target_r == null or not is_instance_valid(_foot_target_r):
		_foot_target_r = Marker3D.new()
		_foot_target_r.name = "FootTargetR"
		skel.add_child(_foot_target_r)
	if _knee_pole_l == null or not is_instance_valid(_knee_pole_l):
		_knee_pole_l = Marker3D.new()
		_knee_pole_l.name = "KneePoleL"
		skel.add_child(_knee_pole_l)
	if _knee_pole_r == null or not is_instance_valid(_knee_pole_r):
		_knee_pole_r = Marker3D.new()
		_knee_pole_r.name = "KneePoleR"
		skel.add_child(_knee_pole_r)

	if leg_ik == null or not is_instance_valid(leg_ik):
		leg_ik = TwoBoneIK3D.new()
		leg_ik.name = "LegTwoBoneIK"
		skel.add_child(leg_ik)
		leg_ik.setting_count = 2
		leg_ik.set_root_bone_name(0, "thigh_l")
		leg_ik.set_middle_bone_name(0, "calf_l")
		leg_ik.set_end_bone_name(0, "foot_l")
		leg_ik.set_use_virtual_end(0, false)
		leg_ik.set_extend_end_bone(0, false)
		leg_ik.set_pole_direction(0, SkeletonModifier3D.SECONDARY_DIRECTION_MINUS_Z)
		leg_ik.set_target_node(0, leg_ik.get_path_to(_foot_target_l))
		leg_ik.set_pole_node(0, leg_ik.get_path_to(_knee_pole_l))

		leg_ik.set_root_bone_name(1, "thigh_r")
		leg_ik.set_middle_bone_name(1, "calf_r")
		leg_ik.set_end_bone_name(1, "foot_r")
		leg_ik.set_use_virtual_end(1, false)
		leg_ik.set_extend_end_bone(1, false)
		leg_ik.set_pole_direction(1, SkeletonModifier3D.SECONDARY_DIRECTION_MINUS_Z)
		leg_ik.set_target_node(1, leg_ik.get_path_to(_foot_target_r))
		leg_ik.set_pole_node(1, leg_ik.get_path_to(_knee_pole_r))
		leg_ik.active = false

	if leg_vel_limit == null or not is_instance_valid(leg_vel_limit):
		leg_vel_limit = LimitAngularVelocityModifier3D.new()
		leg_vel_limit.name = "LegAngularLimit"
		skel.add_child(leg_vel_limit)
		leg_vel_limit.max_angular_velocity = LEG_ANGULAR_LIMIT_RAD_S
		leg_vel_limit.exclude = false
		leg_vel_limit.chain_count = 2
		leg_vel_limit.set_root_bone_name(0, "thigh_l")
		leg_vel_limit.set_end_bone_name(0, "foot_l")
		leg_vel_limit.set_root_bone_name(1, "thigh_r")
		leg_vel_limit.set_end_bone_name(1, "foot_r")
		leg_vel_limit.active = false


## Extracts true morphed rest-mesh sole extremities (from `foot_meshes`: BaseBody + footwear).
static func extract_foot_sole_contacts(
	skel: Skeleton3D, foot_meshes: Array[MeshInstance3D]
) -> Dictionary:
	return _extract_foot_sole_contacts(skel, foot_meshes)


## Extracts collapse body clearance extremities (from `collapse_items`).
static func extract_collapse_clearances(
	skel: Skeleton3D, collapse_items: Array[Dictionary]
) -> Array[Dictionary]:
	return _extract_collapse_clearances(skel, collapse_items)


## Extracts true morphed rest-mesh sole extremities (from `foot_meshes`: BaseBody + footwear)
## and collapse body clearance extremities (from `collapse_items`) into a cacheable dictionary.
static func extract_rest_contacts(
	skel: Skeleton3D, foot_meshes: Array[MeshInstance3D], collapse_items: Array[Dictionary]
) -> Dictionary:
	var foot_data := _extract_foot_sole_contacts(skel, foot_meshes)
	var collapse_pts := _extract_collapse_clearances(skel, collapse_items)
	return {"foot_data": foot_data, "collapse_pts": collapse_pts}


## Registers a lazy provider Callable() -> Array[Dictionary] invoked on the first collapse
## clip (`down01_start` / `down01`) or `measure_lowest_body_or_sole_y()` call so standing
## spawns skip scanning all body/garment collapse vertices until needed.
func set_lazy_collapse_provider(provider: Callable) -> void:
	_collapse_provider = provider
	_collapse_ready = false


## Extracts true morphed rest-mesh sole extremities (from `foot_meshes`: BaseBody + footwear)
## and collapse body clearance extremities (from `collapse_items`) and refreshes rest contacts.
func refresh_rest_contacts_from_meshes(
	skel: Skeleton3D, foot_meshes: Array[MeshInstance3D], collapse_items: Array[Dictionary]
) -> void:
	var data := extract_rest_contacts(skel, foot_meshes, collapse_items)
	var foot_data := data["foot_data"] as Dictionary
	var collapse_pts := data["collapse_pts"] as Array
	refresh_rest_contacts(skel, float(foot_data["sole_bottom_y"]), foot_data, collapse_pts)


## Caches bone indices and computes exact bone-local sole contact points from the current
## morphed rest skeleton plus `sole_bottom_y`, optional true morphed per-foot rest-mesh
## extremities (`foot_contacts`), and optional morphed body clearance points for collapse
## floor non-penetration (`collapse_points`).
func refresh_rest_contacts(
	skel: Skeleton3D,
	sole_bottom_y: float = 0.0,
	foot_contacts: Dictionary = {},
	collapse_points: Array = []
) -> void:
	if skel == null or not is_instance_valid(skel):
		return
	_sole_bottom_y = sole_bottom_y
	_pelvis_idx = skel.find_bone("pelvis")
	_pelvis_parent_idx = skel.get_bone_parent(_pelvis_idx) if _pelvis_idx >= 0 else -1
	_thigh_l_idx = skel.find_bone("thigh_l")
	_calf_l_idx = skel.find_bone("calf_l")
	_foot_l_idx = skel.find_bone("foot_l")
	_ball_l_idx = skel.find_bone("ball_l")
	_thigh_r_idx = skel.find_bone("thigh_r")
	_calf_r_idx = skel.find_bone("calf_r")
	_foot_r_idx = skel.find_bone("foot_r")
	_ball_r_idx = skel.find_bone("ball_r")

	if _pelvis_idx >= 0:
		_morphed_pelvis_y = maxf(skel.get_bone_global_rest(_pelvis_idx).origin.y, 0.05)
	if _foot_l_idx < 0 or _ball_l_idx < 0 or _foot_r_idx < 0 or _ball_r_idx < 0:
		_contacts_ready = false
		return

	var fl_rest := skel.get_bone_global_rest(_foot_l_idx)
	var bl_rest := skel.get_bone_global_rest(_ball_l_idx)
	var fr_rest := skel.get_bone_global_rest(_foot_r_idx)
	var br_rest := skel.get_bone_global_rest(_ball_r_idx)

	_samples_l = _build_foot_samples(
		fl_rest, bl_rest, sole_bottom_y, foot_contacts.get("left", []) as Array
	)
	_samples_r = _build_foot_samples(
		fr_rest, br_rest, sole_bottom_y, foot_contacts.get("right", []) as Array
	)
	_build_collapse_samples(skel, collapse_points)
	_collapse_ready = not collapse_points.is_empty()
	if _collapse_ready:
		_collapse_provider = Callable()

	_contacts_ready = true
	_snap_next = true


## Requests an immediate ground snap on the next evaluation (e.g. stance change or pose apply).
func request_snap() -> void:
	_snap_next = true


## Marks the cached terrain ground-slope sample dirty so the next grounded evaluation re-casts.
func invalidate_slope_cache() -> void:
	_slope_dirty = true
	_slope_cache_valid = false
	_slope_timer = 0.0


## Measures the exact lowest sole contact Y in skeleton space for the current pose of `skel`.
func measure_lowest_sole_y(skel: Skeleton3D) -> float:
	if skel == null or not _contacts_ready:
		return 0.0
	var left_y := _foot_sole_y(skel, _foot_l_idx, _ball_l_idx, _samples_l)
	var right_y := _foot_sole_y(skel, _foot_r_idx, _ball_r_idx, _samples_r)
	return minf(left_y, right_y)


## Measures the lowest body or sole surface Y in skeleton space (for collapse non-penetration).
func measure_lowest_body_or_sole_y(skel: Skeleton3D) -> float:
	if skel == null or not _contacts_ready:
		return 0.0
	return minf(measure_lowest_sole_y(skel), _measure_lowest_collapse_y(skel))


func _process_modification_with_delta(delta: float) -> void:
	if seated_override:
		if leg_ik != null and is_instance_valid(leg_ik) and leg_ik.active:
			leg_ik.active = false
		if leg_vel_limit != null and is_instance_valid(leg_vel_limit) and leg_vel_limit.active:
			leg_vel_limit.active = false
		ik_planted_active = false
		ik_planted_weight = 0.0
		_prev_ik_active = false
		_pelvis_y_offset = 0.0
		last_pelvis_y_offset = 0.0
		return
	var skel := get_skeleton()
	if skel == null or not is_instance_valid(skel):
		return
	if not _contacts_ready:
		refresh_rest_contacts(skel, _sole_bottom_y)
	if _pelvis_idx < 0 or not _contacts_ready:
		return

	var dt := clampf(delta, 0.001, 0.1)
	var hip_ratio := clampf(_morphed_pelvis_y / maxf(neutral_pelvis_y, 0.05), 0.25, 2.5)
	last_hip_ratio = hip_ratio

	# Guard proportion-safe pelvis scaling when Skeleton3D.motion_scale was not already applied.
	if absf(skel.motion_scale - hip_ratio) > 0.02 and skel.motion_scale > 0.01:
		_rescale_pelvis_delta(skel, hip_ratio / skel.motion_scale)

	var left_y := _foot_sole_y(skel, _foot_l_idx, _ball_l_idx, _samples_l)
	var right_y := _foot_sole_y(skel, _foot_r_idx, _ball_r_idx, _samples_r)
	var raw_sole_y := minf(left_y, right_y)
	last_raw_sole_y = raw_sole_y

	var is_collapse := UNGROUNDED_CLIPS.has(current_clip_id) and not is_dragging
	var grounded := _should_ground(raw_sole_y)
	if grounded:
		var target_dy := clampf(-raw_sole_y, -MAX_PELVIS_OFFSET_M, MAX_PELVIS_OFFSET_M)
		if _snap_next or instant_snap:
			_pelvis_y_offset = target_dy
			_snap_next = false
		else:
			var rate := GROUND_UP_RATE if target_dy > _pelvis_y_offset else GROUND_DOWN_RATE
			var alpha := 1.0 - exp(-rate * dt)
			_pelvis_y_offset = lerpf(_pelvis_y_offset, target_dy, alpha)
			# Keep planted soles within tight slop bounds even during fast walk/lunge frames.
			if _pelvis_y_offset < target_dy - MAX_PENETRATION_SLOP_M:
				_pelvis_y_offset = target_dy - MAX_PENETRATION_SLOP_M
			elif _pelvis_y_offset > target_dy + MAX_HOVER_SLOP_M:
				_pelvis_y_offset = target_dy + MAX_HOVER_SLOP_M
	elif is_collapse:
		# One-sided floor non-penetration lift so collapsed miniatures (including solid
		# headwear such as hat_wizard) always rest cleanly ON TOP of y = 0 (plinth top)
		# across all body proportions without pulling downward.
		var lowest_y := minf(raw_sole_y, _measure_lowest_collapse_y(skel))
		var target_dy := clampf(
			maxf(0.0, COLLAPSE_FLOOR_MARGIN_M - lowest_y), 0.0, MAX_COLLAPSE_LIFT_M
		)
		if _snap_next or instant_snap:
			_pelvis_y_offset = target_dy
			_snap_next = false
		else:
			var rate := GROUND_UP_RATE if target_dy > _pelvis_y_offset else DECAY_RATE
			_pelvis_y_offset = lerpf(_pelvis_y_offset, target_dy, 1.0 - exp(-rate * dt))
			if _pelvis_y_offset < target_dy - MAX_PENETRATION_SLOP_M:
				_pelvis_y_offset = target_dy - MAX_PENETRATION_SLOP_M
	else:
		if _snap_next or instant_snap:
			_pelvis_y_offset = 0.0
			_snap_next = false
		else:
			_pelvis_y_offset = lerpf(_pelvis_y_offset, 0.0, 1.0 - exp(-DECAY_RATE * dt))

	if absf(_pelvis_y_offset) > 1.0e-5:
		_offset_pelvis_skeleton_y(skel, _pelvis_y_offset)

	last_pelvis_y_offset = _pelvis_y_offset
	last_grounded_sole_y = raw_sole_y + _pelvis_y_offset

	_update_leg_ik(skel, grounded, dt)


func _should_ground(raw_sole_y: float) -> bool:
	if is_dragging:
		return false
	if UNGROUNDED_CLIPS.has(current_clip_id):
		return false
	if current_clip_id == "run":
		var in_contact := _in_any_contact_window(current_clip_norm_t)
		if not in_contact and raw_sole_y > 0.03:
			return false
	return true


func _in_any_contact_window(t_norm: float) -> bool:
	if current_contact_windows.is_empty():
		return true
	return _in_foot_contact("left", t_norm) or _in_foot_contact("right", t_norm)


func _in_foot_contact(side: String, t_norm: float) -> bool:
	if current_contact_windows.is_empty():
		return true
	var windows: Variant = current_contact_windows.get(side, [])
	if not (windows is Array) or (windows as Array).is_empty():
		return true
	for w_v in windows as Array:
		if w_v is Array and (w_v as Array).size() >= 2:
			var t0 := float((w_v as Array)[0])
			var t1 := float((w_v as Array)[1])
			if t_norm >= t0 - 0.02 and t_norm <= t1 + 0.02:
				return true
	return false


func _rescale_pelvis_delta(skel: Skeleton3D, factor: float) -> void:
	var rest_pos := skel.get_bone_rest(_pelvis_idx).origin
	var cur_pos := skel.get_bone_pose_position(_pelvis_idx)
	var delta_local := cur_pos - rest_pos
	skel.set_bone_pose_position(_pelvis_idx, rest_pos + delta_local * factor)


func _offset_pelvis_skeleton_y(skel: Skeleton3D, dy: float) -> void:
	var local_delta := Vector3(0.0, dy, 0.0)
	if _pelvis_parent_idx >= 0:
		var parent_basis := skel.get_bone_global_pose(_pelvis_parent_idx).basis
		local_delta = parent_basis.inverse() * local_delta
	skel.set_bone_pose_position(_pelvis_idx, skel.get_bone_pose_position(_pelvis_idx) + local_delta)


func _build_foot_samples(
	foot_rest: Transform3D, ball_rest: Transform3D, sole_bottom_y: float, raw_contacts: Array
) -> Array[Dictionary]:
	var f_inv := foot_rest.affine_inverse()
	var b_inv := ball_rest.affine_inverse()
	var out: Array[Dictionary] = []

	for entry_v in raw_contacts:
		if not (entry_v is Dictionary):
			continue
		var entry := entry_v as Dictionary
		var pos: Vector3 = entry.get("pos", Vector3.ZERO)
		var wf := clampf(float(entry.get("w_foot", 0.0)), 0.0, 1.0)
		var wb := clampf(float(entry.get("w_ball", 0.0)), 0.0, 1.0)
		var wsum := wf + wb
		if wsum < 0.001:
			if pos.z >= ball_rest.origin.z:
				wf = 0.0
				wb = 1.0
			else:
				wf = 1.0
				wb = 0.0
		else:
			wf /= wsum
			wb /= wsum
		out.append({"fl": f_inv * pos, "bl": b_inv * pos, "wf": wf, "wb": wb})

	if not out.is_empty():
		return out

	# Fallback when called without morphed mesh extremities.
	var foot_len := (
		Vector2(ball_rest.origin.x - foot_rest.origin.x, ball_rest.origin.z - foot_rest.origin.z)
		. length()
	)
	var heel_pt := Vector3(foot_rest.origin.x, sole_bottom_y, foot_rest.origin.z - foot_len * 0.35)
	var ball_pt := Vector3(ball_rest.origin.x, sole_bottom_y, ball_rest.origin.z)
	var toe_pt := Vector3(ball_rest.origin.x, sole_bottom_y, ball_rest.origin.z + foot_len * 0.50)
	out.append({"fl": f_inv * heel_pt, "bl": Vector3.ZERO, "wf": 1.0, "wb": 0.0})
	out.append({"fl": Vector3.ZERO, "bl": b_inv * ball_pt, "wf": 0.0, "wb": 1.0})
	out.append({"fl": Vector3.ZERO, "bl": b_inv * toe_pt, "wf": 0.0, "wb": 1.0})
	return out


func _build_collapse_samples(skel: Skeleton3D, collapse_points: Array) -> void:
	_collapse_samples.clear()
	_fallback_collapse_bones.clear()

	var inv_cache: Dictionary = {}
	for entry_v in collapse_points:
		if not (entry_v is Dictionary):
			continue
		var entry := entry_v as Dictionary
		var bname := String(entry.get("bone", ""))
		var bi := skel.find_bone(bname)
		if bi < 0:
			continue
		if not inv_cache.has(bi):
			inv_cache[bi] = skel.get_bone_global_rest(bi).affine_inverse()
		var inv_xf: Transform3D = inv_cache[bi]
		var pos: Vector3 = entry.get("pos", Vector3.ZERO)
		_collapse_samples.append({"bi": bi, "local": inv_xf * pos})

	for bname_v in FALLBACK_COLLAPSE_RADII.keys():
		var bi := skel.find_bone(String(bname_v))
		if bi >= 0:
			_fallback_collapse_bones.append(
				{"bi": bi, "radius": float(FALLBACK_COLLAPSE_RADII[bname_v])}
			)


func _foot_sole_y(
	skel: Skeleton3D, foot_idx: int, ball_idx: int, samples: Array[Dictionary]
) -> float:
	var foot_pose := skel.get_bone_global_pose(foot_idx)
	var ball_pose := skel.get_bone_global_pose(ball_idx)
	var min_y := 999.0
	for s in samples:
		var wb := float(s["wb"])
		var wf := float(s["wf"])
		var py := 0.0
		if wb <= 0.001:
			py = (foot_pose * (s["fl"] as Vector3)).y
		elif wf <= 0.001:
			py = (ball_pose * (s["bl"] as Vector3)).y
		else:
			py = (
				(foot_pose * (s["fl"] as Vector3)).y * wf
				+ (ball_pose * (s["bl"] as Vector3)).y * wb
			)
		if py < min_y:
			min_y = py
	return min_y if min_y < 900.0 else 0.0


func _measure_lowest_collapse_y(skel: Skeleton3D) -> float:
	if not _collapse_ready and _collapse_provider.is_valid():
		var lazy_pts: Variant = _collapse_provider.call()
		_collapse_provider = Callable()
		if lazy_pts is Array and not (lazy_pts as Array).is_empty():
			_build_collapse_samples(skel, lazy_pts as Array)
		_collapse_ready = true
	var min_y := 999.0
	if not _collapse_samples.is_empty():
		var pose_cache: Dictionary = {}
		for s in _collapse_samples:
			var bi := int(s["bi"])
			if not pose_cache.has(bi):
				pose_cache[bi] = skel.get_bone_global_pose(bi)
			var xf: Transform3D = pose_cache[bi]
			var py := (xf * (s["local"] as Vector3)).y
			if py < min_y:
				min_y = py
		return min_y

	# Fallback sphere clearance radii when no morphed mesh points were supplied.
	for fb in _fallback_collapse_bones:
		var bi := int(fb["bi"])
		var py := skel.get_bone_global_pose(bi).origin.y - float(fb["radius"])
		if py < min_y:
			min_y = py
	return min_y


static func _extract_foot_sole_contacts(
	skel: Skeleton3D, meshes: Array[MeshInstance3D]
) -> Dictionary:
	var result := {"sole_bottom_y": 0.0, "left": [], "right": []}
	if skel == null:
		return result
	var fl_idx := skel.find_bone("foot_l")
	var bl_idx := skel.find_bone("ball_l")
	var fr_idx := skel.find_bone("foot_r")
	var br_idx := skel.find_bone("ball_r")
	if fl_idx < 0 or bl_idx < 0 or fr_idx < 0 or br_idx < 0:
		return result

	var left_sign := 1.0 if skel.get_bone_global_rest(fl_idx).origin.x >= 0.0 else -1.0
	var heel_n := FOOT_HEEL_DIRS.size()
	var ball_n := FOOT_BALL_DIRS.size()
	var total_n := heel_n + ball_n
	var best_l_score := PackedFloat32Array()
	var best_r_score := PackedFloat32Array()
	best_l_score.resize(total_n)
	best_r_score.resize(total_n)
	best_l_score.fill(-1.0e9)
	best_r_score.fill(-1.0e9)
	var best_l: Array = []
	var best_r: Array = []
	best_l.resize(total_n)
	best_r.resize(total_n)
	var min_y := 999.0

	for mi in meshes:
		if mi == null or not is_instance_valid(mi) or mi.mesh == null:
			continue
		var bind_map := _skin_bind_to_skel(mi.skin, skel)
		var mesh := mi.mesh
		for surf in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surf)
			if arrays.is_empty():
				continue
			var mverts := _eval_morphed_verts(mi, mesh, surf, arrays[Mesh.ARRAY_VERTEX])
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			var stride := bones.size() / maxi(1, mverts.size()) if not bones.is_empty() else 0
			var is_merged := mesh.has_meta(&"merged_garments")
			var uv2: PackedVector2Array = (
				arrays[Mesh.ARRAY_TEX_UV2]
				if is_merged and arrays[Mesh.ARRAY_TEX_UV2] is PackedVector2Array
				else PackedVector2Array()
			)
			var check_flow := is_merged and uv2.size() == mverts.size()

			for vi in mverts.size():
				if check_flow and uv2[vi].y > 0.001:
					continue
				var v := mverts[vi]
				if v.y < min_y:
					min_y = v.y
				if v.y >= 0.10:
					continue
				var is_left := (v.x * left_sign) >= 0.0
				var f_idx := fl_idx if is_left else fr_idx
				var b_idx := bl_idx if is_left else br_idx
				var wf := 0.0
				var wb := 0.0
				if stride > 0 and not bind_map.is_empty():
					for j in mini(stride, 4):
						var wj := weights[vi * stride + j]
						if wj <= 0.0001:
							continue
						var bk := bones[vi * stride + j]
						if bk < 0 or bk >= bind_map.size():
							continue
						var sbi := bind_map[bk]
						if sbi == f_idx:
							wf += wj
						elif sbi == b_idx:
							wb += wj
				if wf + wb < 0.45:
					continue
				var inv_sum := 1.0 / (wf + wb)
				wf *= inv_sum
				wb *= inv_sum
				var scores := best_l_score if is_left else best_r_score
				var slots := best_l if is_left else best_r
				if wf >= 0.5:
					for di in heel_n:
						var sc := v.dot(FOOT_HEEL_DIRS[di])
						if sc > scores[di]:
							scores[di] = sc
							slots[di] = {"pos": v, "w_foot": wf, "w_ball": wb}
				else:
					for di in ball_n:
						var sc := v.dot(FOOT_BALL_DIRS[di])
						if sc > scores[heel_n + di]:
							scores[heel_n + di] = sc
							slots[heel_n + di] = {"pos": v, "w_foot": wf, "w_ball": wb}

	result["sole_bottom_y"] = clampf(min_y, -0.04, 0.04) if min_y < 10.0 else 0.0
	result["left"] = _dedupe_foot_samples(best_l)
	result["right"] = _dedupe_foot_samples(best_r)
	return result


static func _extract_collapse_clearances(
	skel: Skeleton3D, items: Array[Dictionary]
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if skel == null:
		return out
	var bone_count := skel.get_bone_count()
	var skel_to_slot := PackedInt32Array()
	skel_to_slot.resize(bone_count)
	skel_to_slot.fill(-1)
	var slot_names: PackedStringArray = PackedStringArray()
	for bname in COLLAPSE_BONES:
		var bi := skel.find_bone(bname)
		if bi >= 0 and bi < bone_count:
			skel_to_slot[bi] = slot_names.size()
			slot_names.append(bname)
	var slot_count := slot_names.size()
	if slot_count == 0:
		return out

	var pel_idx := skel.find_bone("pelvis")
	var pel_y := skel.get_bone_global_rest(pel_idx).origin.y if pel_idx >= 0 else 0.85
	var dir_count := 26
	var total_entries := slot_count * dir_count
	var scores := PackedFloat32Array()
	scores.resize(total_entries)
	scores.fill(-1.0e9)
	var pts := PackedVector3Array()
	pts.resize(total_entries)

	for item in items:
		var mi := item["mi"] as MeshInstance3D
		if mi == null or not is_instance_valid(mi) or mi.mesh == null or mi.skin == null:
			continue
		var skip_skirt := bool(item["skip_skirt"])
		var bind_map := _skin_bind_to_skel(mi.skin, skel)
		if bind_map.is_empty():
			continue
		var bind_to_slot := PackedInt32Array()
		bind_to_slot.resize(bind_map.size())
		for bk in bind_map.size():
			var sbi := bind_map[bk]
			bind_to_slot[bk] = skel_to_slot[sbi] if (sbi >= 0 and sbi < bone_count) else -1
		var bind_len := bind_to_slot.size()
		var mesh := mi.mesh
		for surf in mesh.get_surface_count():
			var arrays := mesh.surface_get_arrays(surf)
			if arrays.is_empty():
				continue
			var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
			var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
			if bones.is_empty() or weights.is_empty():
				continue
			var mverts := _eval_morphed_verts(mi, mesh, surf, arrays[Mesh.ARRAY_VERTEX])
			var vcount := mverts.size()
			var stride := bones.size() / maxi(1, vcount)
			var j_lim := mini(stride, 4)
			var skirt_cut := pel_y - 0.05
			var is_merged := mesh.has_meta(&"merged_garments")
			var uv2: PackedVector2Array = (
				arrays[Mesh.ARRAY_TEX_UV2]
				if is_merged and arrays[Mesh.ARRAY_TEX_UV2] is PackedVector2Array
				else PackedVector2Array()
			)
			var check_flow := is_merged and uv2.size() == vcount
			for vi in vcount:
				# Skip flowing hem vertices (UV2.y > 0) and rigid 1-bone props (UV2.y == -1.0);
				# both are clamped to ground_y + 0.4 cm in down01 by the vertex shader rather than
				# lifting the character's body off the ground on a weapon tip or cape hem.
				if check_flow and (uv2[vi].y > 0.001 or uv2[vi].y < -0.5):
					continue
				var v := mverts[vi]
				var vy := v.y
				if not check_flow and skip_skirt and vy < skirt_cut:
					continue
				var base := vi * stride
				var dom_slot := -1
				var dom_w := 0.25
				for j in j_lim:
					var wj := weights[base + j]
					if wj <= dom_w:
						continue
					var bk := bones[base + j]
					if bk >= 0 and bk < bind_len:
						var sl := bind_to_slot[bk]
						if sl >= 0:
							dom_w = wj
							dom_slot = sl
				if dom_slot < 0:
					continue
				var o := dom_slot * 26
				var vx := v.x
				var vz := v.z
				if -vz > scores[o]:
					scores[o] = -vz
					pts[o] = v
				if vz > scores[o + 1]:
					scores[o + 1] = vz
					pts[o + 1] = v
				if vx > scores[o + 2]:
					scores[o + 2] = vx
					pts[o + 2] = v
				if -vx > scores[o + 3]:
					scores[o + 3] = -vx
					pts[o + 3] = v
				if -vy > scores[o + 4]:
					scores[o + 4] = -vy
					pts[o + 4] = v
				if vy > scores[o + 5]:
					scores[o + 5] = vy
					pts[o + 5] = v
				var d := vy + vz
				if d > scores[o + 6]:
					scores[o + 6] = d
					pts[o + 6] = v
				if -d > scores[o + 9]:
					scores[o + 9] = -d
					pts[o + 9] = v
				d = vy - vz
				if d > scores[o + 7]:
					scores[o + 7] = d
					pts[o + 7] = v
				if -d > scores[o + 8]:
					scores[o + 8] = -d
					pts[o + 8] = v
				d = vx + vz
				if d > scores[o + 10]:
					scores[o + 10] = d
					pts[o + 10] = v
				if -d > scores[o + 13]:
					scores[o + 13] = -d
					pts[o + 13] = v
				d = vx - vz
				if d > scores[o + 11]:
					scores[o + 11] = d
					pts[o + 11] = v
				if -d > scores[o + 12]:
					scores[o + 12] = -d
					pts[o + 12] = v
				d = vx + vy
				if d > scores[o + 14]:
					scores[o + 14] = d
					pts[o + 14] = v
				if -d > scores[o + 17]:
					scores[o + 17] = -d
					pts[o + 17] = v
				d = vx - vy
				if d > scores[o + 15]:
					scores[o + 15] = d
					pts[o + 15] = v
				if -d > scores[o + 16]:
					scores[o + 16] = -d
					pts[o + 16] = v
				d = vx + vy + vz
				if d > scores[o + 18]:
					scores[o + 18] = d
					pts[o + 18] = v
				if -d > scores[o + 25]:
					scores[o + 25] = -d
					pts[o + 25] = v
				d = -vx + vy + vz
				if d > scores[o + 19]:
					scores[o + 19] = d
					pts[o + 19] = v
				if -d > scores[o + 24]:
					scores[o + 24] = -d
					pts[o + 24] = v
				d = vx - vy + vz
				if d > scores[o + 20]:
					scores[o + 20] = d
					pts[o + 20] = v
				if -d > scores[o + 23]:
					scores[o + 23] = -d
					pts[o + 23] = v
				d = vx + vy - vz
				if d > scores[o + 22]:
					scores[o + 22] = d
					pts[o + 22] = v
				if -d > scores[o + 21]:
					scores[o + 21] = -d
					pts[o + 21] = v

	for si in slot_count:
		var bname := slot_names[si]
		var o := si * 26
		var kept: Array[Vector3] = []
		for di in dir_count:
			if scores[o + di] < -1.0e8:
				continue
			var p := pts[o + di]
			var dup := false
			for prev in kept:
				if prev.distance_squared_to(p) < 0.000025:
					dup = true
					break
			if not dup:
				kept.append(p)
				out.append({"bone": bname, "pos": p})
	return out


static func _eval_morphed_verts(
	mi: MeshInstance3D, mesh: Mesh, surf: int, base_verts: PackedVector3Array
) -> PackedVector3Array:
	var bs_arrays := mesh.surface_get_blend_shape_arrays(surf)
	var bs_count := mini(mi.get_blend_shape_count(), bs_arrays.size())
	var active_bs: Array[int] = []
	var active_w := PackedFloat32Array()
	for bi in bs_count:
		var w := mi.get_blend_shape_value(bi)
		if absf(w) > 0.0005:
			active_bs.append(bi)
			active_w.append(w)
	if active_bs.is_empty():
		return base_verts
	var out := base_verts.duplicate()
	for ai in active_bs.size():
		var bverts: PackedVector3Array = bs_arrays[active_bs[ai]][Mesh.ARRAY_VERTEX]
		var w := active_w[ai]
		for vi in mini(out.size(), bverts.size()):
			out[vi] += (bverts[vi] - base_verts[vi]) * w
	return out


static func _skin_bind_to_skel(skin: Skin, skel: Skeleton3D) -> PackedInt32Array:
	var out := PackedInt32Array()
	if skin == null or skel == null:
		return out
	var bc := skin.get_bind_count()
	out.resize(bc)
	for k in bc:
		var bn := String(skin.get_bind_name(k))
		out[k] = skel.find_bone(bn) if not bn.is_empty() else skin.get_bind_bone(k)
	return out


static func _dedupe_foot_samples(raw_slots: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item_v in raw_slots:
		if not (item_v is Dictionary):
			continue
		var item := item_v as Dictionary
		var p: Vector3 = item["pos"]
		var dup := false
		for prev in out:
			if (prev["pos"] as Vector3).distance_squared_to(p) < 0.000004:
				dup = true
				break
		if not dup:
			out.append(item)
	return out


func _update_leg_ik(skel: Skeleton3D, grounded: bool, dt: float) -> void:
	if leg_ik == null or not is_instance_valid(leg_ik):
		ik_planted_active = false
		ik_planted_weight = 0.0
		return

	var wants_slope := grounded and not has_base_disc and _is_near_or_focused(skel)
	if wants_slope:
		if _slope_timer > 0.0:
			_slope_timer = maxf(0.0, _slope_timer - dt)
		var cur_pos := skel.global_position
		var fwd := skel.global_transform.basis.z
		var cur_yaw := atan2(fwd.x, fwd.z)
		var pos_q := Vector3i(
			roundi(cur_pos.x * 1000.0), roundi(cur_pos.y * 1000.0), roundi(cur_pos.z * 1000.0)
		)
		var yaw_q := roundi(cur_yaw / SLOPE_YAW_THRESHOLD_RAD)
		var dist_sq := cur_pos.distance_squared_to(_slope_cached_pos)
		var dyaw := absf(angle_difference(_slope_cached_yaw, cur_yaw))
		var moved := (
			not _slope_cache_valid
			or _slope_dirty
			or (pos_q != _slope_cached_pos_q and dist_sq > SLOPE_POS_THRESHOLD_SQ)
			or (yaw_q != _slope_cached_yaw_q and dyaw > SLOPE_YAW_THRESHOLD_RAD)
		)
		if moved:
			var snapped_move := dist_sq > 0.01 or dyaw > 0.1
			if _slope_dirty or not _slope_cache_valid or snapped_move or _slope_timer <= 0.0:
				_slope_timer = SLOPE_RAY_INTERVAL_S
				_sample_terrain_slope(skel)
				_slope_cached_pos = cur_pos
				_slope_cached_yaw = cur_yaw
				_slope_cached_pos_q = pos_q
				_slope_cached_yaw_q = yaw_q
				_slope_cache_valid = true
				_slope_dirty = false
	else:
		_slope_cache_valid = false
		if absf(_slope_dy_l) > 1.0e-5 or absf(_slope_dy_r) > 1.0e-5:
			var decay := 1.0 - exp(-12.0 * dt)
			_slope_dy_l = lerpf(_slope_dy_l, 0.0, decay)
			_slope_dy_r = lerpf(_slope_dy_r, 0.0, decay)
		else:
			_slope_dy_l = 0.0
			_slope_dy_r = 0.0

	var has_squash := absf(external_pelvis_drop_y) > 0.0015
	var has_slope := absf(_slope_dy_l) > 0.003 or absf(_slope_dy_r) > 0.003
	var enable_ik := grounded and (has_squash or has_slope or force_ik_enabled)

	if not enable_ik:
		if leg_ik.active:
			leg_ik.active = false
		if leg_vel_limit != null and is_instance_valid(leg_vel_limit) and leg_vel_limit.active:
			leg_vel_limit.active = false
		ik_planted_active = false
		ik_planted_weight = 0.0
		_prev_ik_active = false
		return

	# When terrain slope lowers one foot, lower pelvis by the minimum slope so the lower leg
	# reaches cleanly without over-stretching the higher knee.
	var min_slope := minf(_slope_dy_l, _slope_dy_r)
	if has_slope and min_slope < -0.002:
		_offset_pelvis_skeleton_y(skel, min_slope)

	var fl_pose := skel.get_bone_global_pose(_foot_l_idx)
	var fr_pose := skel.get_bone_global_pose(_foot_r_idx)
	var cl_pose := skel.get_bone_global_pose(_calf_l_idx)
	var cr_pose := skel.get_bone_global_pose(_calf_r_idx)
	var bl_pose := skel.get_bone_global_pose(_ball_l_idx)
	var br_pose := skel.get_bone_global_pose(_ball_r_idx)

	var adj_l := _slope_dy_l - minf(min_slope, 0.0) if has_slope else 0.0
	var adj_r := _slope_dy_r - minf(min_slope, 0.0) if has_slope else 0.0
	_foot_target_l.position = fl_pose.origin + Vector3(0.0, adj_l, 0.0)
	_foot_target_r.position = fr_pose.origin + Vector3(0.0, adj_r, 0.0)

	var fwd_l := Vector3(
		bl_pose.origin.x - fl_pose.origin.x, 0.0, bl_pose.origin.z - fl_pose.origin.z
	)
	fwd_l = fwd_l.normalized() if fwd_l.length_squared() > 1.0e-5 else Vector3(0.0, 0.0, 1.0)
	var fwd_r := Vector3(
		br_pose.origin.x - fr_pose.origin.x, 0.0, br_pose.origin.z - fr_pose.origin.z
	)
	fwd_r = fwd_r.normalized() if fwd_r.length_squared() > 1.0e-5 else Vector3(0.0, 0.0, 1.0)

	_knee_pole_l.position = cl_pose.origin + fwd_l * POLE_FORWARD_DIST_M
	_knee_pole_r.position = cr_pose.origin + fwd_r * POLE_FORWARD_DIST_M

	saved_foot_rot_l = fl_pose.basis.get_rotation_quaternion().normalized()
	saved_foot_rot_r = fr_pose.basis.get_rotation_quaternion().normalized()
	saved_foot_planted_l = _in_foot_contact("left", current_clip_norm_t)
	saved_foot_planted_r = _in_foot_contact("right", current_clip_norm_t)

	leg_ik.active = true
	leg_ik.influence = 1.0
	ik_planted_active = true
	ik_planted_weight = 1.0

	if leg_vel_limit != null and is_instance_valid(leg_vel_limit):
		var use_limit := not instant_snap
		if use_limit and not _prev_ik_active:
			leg_vel_limit.reset()
		leg_vel_limit.active = use_limit
	_prev_ik_active = true


func _is_near_or_focused(skel: Skeleton3D) -> bool:
	if is_focused_or_highlighted:
		return true
	var vp := skel.get_viewport()
	if vp == null:
		return false
	var cam := vp.get_camera_3d()
	if cam == null:
		return false
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL and cam.size > IK_LOD_DISTANCE_M:
		return false
	return cam.global_position.distance_squared_to(skel.global_position) <= IK_LOD_DISTANCE_SQ


func _sample_terrain_slope(skel: Skeleton3D) -> void:
	var world := skel.get_world_3d()
	if world == null:
		return
	var space := world.direct_space_state
	if space == null:
		return
	var fl_world := skel.to_global(skel.get_bone_global_pose(_foot_l_idx).origin)
	var fr_world := skel.to_global(skel.get_bone_global_pose(_foot_r_idx).origin)
	var base_y := skel.global_position.y
	var hit_l := _raycast_foot(space, fl_world, base_y)
	var hit_r := _raycast_foot(space, fr_world, base_y)
	_slope_dy_l = float(hit_l["dy"])
	_slope_dy_r = float(hit_r["dy"])
	var next_n := ((hit_l["normal"] as Vector3) + (hit_r["normal"] as Vector3)).normalized()
	if next_n.length_squared() < 0.5 or next_n.y < 0.7:
		next_n = Vector3.UP
	if next_n.distance_squared_to(cached_ground_normal) > 0.0001:
		cached_ground_normal = next_n
		ground_normal_changed.emit(cached_ground_normal)


func _raycast_foot(
	space: PhysicsDirectSpaceState3D, foot_world: Vector3, base_y: float
) -> Dictionary:
	slope_raycast_count += 1
	var from := Vector3(foot_world.x, base_y + 0.45, foot_world.z)
	var to := Vector3(foot_world.x, base_y - 0.35, foot_world.z)
	var query := PhysicsRayQueryParameters3D.create(from, to, TERRAIN_COLLISION_MASK)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return {"dy": 0.0, "normal": Vector3.UP}
	var hit_y := (hit["position"] as Vector3).y
	var hit_n := hit.get("normal", Vector3.UP) as Vector3
	if hit_n.length_squared() < 0.5 or hit_n.y < 0.7:
		hit_n = Vector3.UP
	return {
		"dy": clampf(hit_y - base_y, -SLOPE_MAX_OFFSET_M, SLOPE_MAX_OFFSET_M),
		"normal": hit_n.normalized(),
	}
