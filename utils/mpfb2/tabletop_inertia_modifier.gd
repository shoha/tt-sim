extends SkeletonModifier3D

## Second SkeletonModifier3D pass under an MPFB2 CharacterAssembler Skeleton3D
## (after ProportionPelvisGroundModifier, before LegTwoBoneIK).
##
## Drives Newtonian tabletop miniature weight via three 2nd-order damped springs
## parameterized by MotionProfile (mass_index, spring_hz, damping_zeta, landing_drop_m):
## 1. Drag acceleration lean & organic stop overshoot across pelvis (15%), spine_01..03 (45%),
##    head (25%), and trailing upperarm_l/r (15%) — zero hard snap on mouse release.
## 2. Drop landing impact compression (`on_token_landed(drop_height)`): vertical pelvis.y
##    squash (feeding into TwoBoneIK3D knee bend), forward spine_02/03 dip (+6..+14 deg),
##    delayed head bob, and damped rebound.
## 3. 45-degree rotation snap follow-through: passive world-yaw delta observation driving
##    an angular lag spring across spine_02, spine_03, head, and trailing arms.
## 4. Strictly clamped `inertia_offset` instance shader uniform for hair tips & flowing hems.
##
## Loaded lazily by path (no `class_name`) so it stays out of the startup boot graph.

## Emitted on landing compression impulse so `Mpfb2ExpressionController` can trigger a heavy
## drop micro-wince (`drop_height >= 0.30 m`) in lockstep with the physical squash.
signal landing_impacted(drop_height: float)

const GRAVITY_MPS2 := 9.81
const REF_DROP_HEIGHT_M := 0.50
const MAX_STEP_S := 1.0 / 240.0
const SLEEP_POS_EPS := 0.00015
const SLEEP_VEL_EPS := 0.0008
const MAX_LEAN_RAD := 0.34
const MAX_YAW_LAG_RAD := 0.85
const MAX_DROP_M := 0.11
const MAX_SHADER_INERTIA_M := 0.024
const DRAG_VEL_TO_LEAN := 0.075
const STOP_OVERSHOOT_GAIN := 0.35
const DAMPED_HEM_CLIPS: Array[String] = ["down01_start", "down01"]
const FLOOR_CLAMP_CUSHION_M := 0.004
const FLOOR_CLAMP_ON_RATE := 24.0
const FLOOR_CLAMP_OFF_RATE := 12.0

## Motion profile parameters (configured by Mpfb2TokenView from MotionProfile).
var mass_index: float = 1.0
var spring_hz: float = 3.6
var damping_zeta: float = 0.72
var landing_drop_m: float = 0.046
var hip_ratio: float = 1.0
var current_clip_id: String = ""
## Non-zero while seated in a mobility_chair: keeps flowing robes/capes clamped above footrests.
var seated_floor_clamp_clearance_m: float = 0.0

## Optional sibling ProportionPelvisGroundModifier informed of active drop squash so
## TwoBoneIK3D bends knees smoothly around the planted feet.
var ground_modifier: SkeletonModifier3D = null
## Optional meshes receiving clamped `inertia_offset` instance shader uniform.
var inertia_meshes: Array[MeshInstance3D] = []
## Optional flowing garment meshes receiving `inertia_hem_scale` driven from `hip_ratio`.
var flowing_garment_meshes: Array[MeshInstance3D] = []
## Optional flowing garment & hair meshes receiving world-space ground-plane resting clamp
## uniforms (`floor_clamp_weight`, `floor_clamp_y`) during supine collapse clips.
var floor_clamp_meshes: Array[MeshInstance3D] = []

## Diagnostics for unit tests and probes.
var last_drop_y: float = 0.0
var last_lean_vec: Vector2 = Vector2.ZERO
var last_yaw_lag: float = 0.0
var last_spine_pitch_rad: float = 0.0
var last_shader_inertia: Vector3 = Vector3.ZERO
var last_floor_clamp_weight: float = 0.0
var last_floor_clamp_y: float = FLOOR_CLAMP_CUSHION_M

var _is_dragging: bool = false
var _drag_vel_world: Vector3 = Vector3.ZERO
var _prev_drag_vel_local: Vector2 = Vector2.ZERO

# Horizontal lean spring: x = lean from local Z velocity (pitch), y = lean from local X (roll).
var _lean_pos: Vector2 = Vector2.ZERO
var _lean_vel: Vector2 = Vector2.ZERO

# Vertical drop landing compression spring (meters, negative = crouch downward).
var _drop_y: float = 0.0
var _drop_vy: float = 0.0
# Delayed head bob spring driven by vertical drop acceleration.
var _head_bob: float = 0.0
var _head_bob_v: float = 0.0

# Angular yaw follow-through spring (radians in skeleton Y).
var _yaw_lag: float = 0.0
var _yaw_vel: float = 0.0
var _prev_world_yaw: float = 0.0
var _has_prev_yaw: bool = false
var _shader_dirty: bool = false
var _last_hem_scale: float = -1.0
var _last_pushed_inertia_vec: Vector4 = Vector4(9999.0, 0.0, 0.0, -1.0)
var _floor_clamp_weight: float = 0.0
var _last_pushed_clamp_weight: float = -1.0
var _last_pushed_clamp_y: float = -9999.0
var _last_gmod_clip_id: String = ""

# Cached bone indices.
var _bones_cached: bool = false
var _pelvis_idx: int = -1
var _pelvis_parent_idx: int = -1
var _spine_01_idx: int = -1
var _spine_02_idx: int = -1
var _spine_03_idx: int = -1
var _head_idx: int = -1
var _upperarm_l_idx: int = -1
var _upperarm_r_idx: int = -1


## Applies MotionProfile dictionary values.
func apply_motion_profile(profile: Dictionary) -> void:
	mass_index = clampf(float(profile.get("mass_index", 1.0)), 0.55, 1.85)
	spring_hz = clampf(float(profile.get("spring_hz", 3.6)), 1.5, 6.0)
	damping_zeta = clampf(float(profile.get("damping_zeta", 0.72)), 0.35, 0.98)
	landing_drop_m = clampf(float(profile.get("landing_drop_m", 0.046)), 0.02, 0.095)


## Updates `instance_inertia.w` (`inertia_hem_scale`) on flowing garment meshes from
## `hip_ratio` and damps to 0.0 during collapsed clips (`down01_start`, `down01`).
func sync_hem_scale(force: bool = false) -> void:
	if ground_modifier != null and is_instance_valid(ground_modifier):
		_last_gmod_clip_id = String(ground_modifier.get("current_clip_id"))
	var target := 0.0 if DAMPED_HEM_CLIPS.has(current_clip_id) else clampf(hip_ratio, 0.35, 1.35)
	if not force and is_equal_approx(target, _last_hem_scale):
		return
	_last_hem_scale = target
	_push_shader_inertia(last_shader_inertia, force)


## Drives `floor_clamp_weight` (0 -> 1 smoothly during `down01_start` / `down01`, 0 otherwise)
## and live world-space `floor_clamp_y` (`plinth_top_world_y + 0.004 * scale_y`) on flowing
## garment and hair meshes so capes, robes, dresses, and long hair drape on top of the plinth.
func sync_floor_clamp(force: bool = false, delta: float = -1.0) -> void:
	if ground_modifier != null and is_instance_valid(ground_modifier):
		_last_gmod_clip_id = String(ground_modifier.get("current_clip_id"))
	var skel := _resolve_skeleton()
	var seated_clamp := seated_floor_clamp_clearance_m > 0.001
	var target_w := 1.0 if (seated_clamp or DAMPED_HEM_CLIPS.has(current_clip_id)) else 0.0
	var snap := (
		force
		or delta < 0.0
		or (
			ground_modifier != null
			and is_instance_valid(ground_modifier)
			and bool(ground_modifier.get("instant_snap"))
		)
	)
	if snap:
		_floor_clamp_weight = target_w
	else:
		var rate := FLOOR_CLAMP_ON_RATE if target_w > _floor_clamp_weight else FLOOR_CLAMP_OFF_RATE
		_floor_clamp_weight = lerpf(_floor_clamp_weight, target_w, 1.0 - exp(-rate * delta))
		if target_w <= 0.0 and _floor_clamp_weight < 0.001:
			_floor_clamp_weight = 0.0
		elif target_w >= 1.0 and _floor_clamp_weight > 0.999:
			_floor_clamp_weight = 1.0

	var floor_y := _compute_floor_clamp_y(skel)
	last_floor_clamp_weight = _floor_clamp_weight
	last_floor_clamp_y = floor_y
	_push_floor_clamp(_floor_clamp_weight, floor_y, force)


## Refreshes only `floor_clamp_y` from the skeleton's live world elevation (tracks board
## elevation changes immediately even when TokenAnimationLod throttles skeleton updates).
func update_floor_clamp_elevation() -> void:
	if _floor_clamp_weight <= 0.001:
		return
	var floor_y := _compute_floor_clamp_y(_resolve_skeleton())
	last_floor_clamp_y = floor_y
	_push_floor_clamp(_floor_clamp_weight, floor_y, false)


## Marks the beginning of a tabletop drag pickup (injects a slight upward anticipation tug).
func on_drag_started() -> void:
	_is_dragging = true
	_drag_vel_world = Vector3.ZERO
	_prev_drag_vel_local = Vector2.ZERO
	var w := TAU * spring_hz
	_drop_vy -= 0.014 * w


## Updates horizontal world drag velocity (m/s) during drag or network interpolation.
func set_drag_velocity(world_horiz_velocity: Vector3) -> void:
	_is_dragging = true
	_drag_vel_world = Vector3(world_horiz_velocity.x, 0.0, world_horiz_velocity.z)


## Releases drag cleanly WITHOUT snapping lean to zero; injects stop-overshoot momentum.
func on_drag_ended(release_velocity: Vector3 = Vector3.ZERO, is_cancel: bool = false) -> void:
	_is_dragging = false
	var skel := get_skeleton()
	if not is_cancel and skel != null and is_instance_valid(skel):
		var local_v := _world_vel_to_local_xz(skel, release_velocity)
		if local_v.length() > 0.05:
			var mass_w := sqrt(mass_index)
			var overshoot := Vector2(local_v.y, -local_v.x) * DRAG_VEL_TO_LEAN * STOP_OVERSHOOT_GAIN
			_lean_vel += overshoot * TAU * spring_hz * mass_w
	_drag_vel_world = Vector3.ZERO
	_prev_drag_vel_local = Vector2.ZERO


## Injects a physical landing impact impulse scaled by sqrt(2*g*drop_height) * mass_index.
func on_token_landed(drop_height: float) -> void:
	var h := clampf(drop_height, 0.03, 4.0)
	var v_imp := sqrt(2.0 * GRAVITY_MPS2 * h)
	var v_ref := sqrt(2.0 * GRAVITY_MPS2 * REF_DROP_HEIGHT_M)
	var height_scale := clampf(v_imp / v_ref, 0.35, 1.45)
	var target_peak := clampf(landing_drop_m * height_scale, 0.012, MAX_DROP_M)

	var w := TAU * spring_hz
	var peak_factor := _damped_peak_factor(damping_zeta)
	_drop_vy -= target_peak * w * peak_factor
	# Ensure TwoBoneIK3D engages immediately on the first landing frame.
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("external_pelvis_drop_y", -maxf(target_peak * 0.25, 0.005))
	landing_impacted.emit(drop_height)


## Injects an explicit yaw snap delta (rad) when immediate yaw changes occur outside a tween.
## Passive frame-to-frame world yaw observation automatically avoids double impulses.
func on_yaw_snap(delta_rad: float) -> void:
	if absf(delta_rad) < 0.001:
		return
	var skel := get_skeleton()
	if skel != null and is_instance_valid(skel) and skel.is_inside_tree():
		_prev_world_yaw = _current_world_yaw(skel)
		_has_prev_yaw = true
	_yaw_lag = clampf(_yaw_lag - delta_rad, -MAX_YAW_LAG_RAD, MAX_YAW_LAG_RAD)


## Immediately zeroes all springs and shader uniforms (used for deterministic thumbnails/resets).
func reset_to_rest() -> void:
	_is_dragging = false
	_drag_vel_world = Vector3.ZERO
	_prev_drag_vel_local = Vector2.ZERO
	_lean_pos = Vector2.ZERO
	_lean_vel = Vector2.ZERO
	_drop_y = 0.0
	_drop_vy = 0.0
	_head_bob = 0.0
	_head_bob_v = 0.0
	_yaw_lag = 0.0
	_yaw_vel = 0.0
	_has_prev_yaw = false
	last_drop_y = 0.0
	last_lean_vec = Vector2.ZERO
	last_yaw_lag = 0.0
	last_spine_pitch_rad = 0.0
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("external_pelvis_drop_y", 0.0)
	_push_shader_inertia(Vector3.ZERO, true)
	sync_floor_clamp(true)


## True while any spring is actively moving or dragging (keeps TokenAnimationLod at full rate).
func is_settling() -> bool:
	if _is_dragging:
		return true
	if _lean_pos.length() > SLEEP_POS_EPS or _lean_vel.length() > SLEEP_VEL_EPS:
		return true
	if absf(_drop_y) > SLEEP_POS_EPS or absf(_drop_vy) > SLEEP_VEL_EPS:
		return true
	if absf(_head_bob) > SLEEP_POS_EPS or absf(_head_bob_v) > SLEEP_VEL_EPS:
		return true
	if absf(_yaw_lag) > SLEEP_POS_EPS or absf(_yaw_vel) > SLEEP_VEL_EPS:
		return true
	return false


func _process_modification_with_delta(delta: float) -> void:
	var skel := get_skeleton()
	if skel == null or not is_instance_valid(skel):
		return
	if not _bones_cached:
		_cache_bones(skel)

	var dt := clampf(delta, 0.0005, 0.1)
	if ground_modifier != null and is_instance_valid(ground_modifier):
		var g_clip := String(ground_modifier.get("current_clip_id"))
		if g_clip != _last_gmod_clip_id:
			_last_gmod_clip_id = g_clip
			if current_clip_id != g_clip:
				current_clip_id = g_clip
				sync_hem_scale()
	sync_floor_clamp(false, dt)
	_observe_world_yaw(skel)

	if not is_settling():
		last_drop_y = 0.0
		last_lean_vec = Vector2.ZERO
		last_yaw_lag = 0.0
		last_spine_pitch_rad = 0.0
		if ground_modifier != null and is_instance_valid(ground_modifier):
			ground_modifier.set("external_pelvis_drop_y", 0.0)
		if _shader_dirty:
			_push_shader_inertia(Vector3.ZERO, false)
		return

	var target_lean := _compute_target_lean(skel, dt)
	_step_springs(target_lean, dt)

	last_drop_y = _drop_y
	last_lean_vec = _lean_pos
	last_yaw_lag = _yaw_lag

	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("external_pelvis_drop_y", _drop_y)

	_apply_poses(skel)
	_update_shader_inertia()


func _cache_bones(skel: Skeleton3D) -> void:
	_pelvis_idx = skel.find_bone("pelvis")
	_pelvis_parent_idx = skel.get_bone_parent(_pelvis_idx) if _pelvis_idx >= 0 else -1
	_spine_01_idx = skel.find_bone("spine_01")
	_spine_02_idx = skel.find_bone("spine_02")
	_spine_03_idx = skel.find_bone("spine_03")
	_head_idx = skel.find_bone("head")
	_upperarm_l_idx = skel.find_bone("upperarm_l")
	_upperarm_r_idx = skel.find_bone("upperarm_r")
	_bones_cached = true


func _observe_world_yaw(skel: Skeleton3D) -> void:
	if not skel.is_inside_tree():
		return
	var cur_yaw := _current_world_yaw(skel)
	if not _has_prev_yaw:
		_prev_world_yaw = cur_yaw
		_has_prev_yaw = true
		return
	var dyaw := angle_difference(_prev_world_yaw, cur_yaw)
	_prev_world_yaw = cur_yaw
	if absf(dyaw) > 0.0005:
		_yaw_lag = clampf(_yaw_lag - dyaw, -MAX_YAW_LAG_RAD, MAX_YAW_LAG_RAD)


static func _current_world_yaw(skel: Skeleton3D) -> float:
	var fwd := skel.global_transform.basis.z
	return atan2(fwd.x, fwd.z)


func _world_vel_to_local_xz(skel: Skeleton3D, world_vel: Vector3) -> Vector2:
	var local_v := skel.global_transform.basis.inverse() * world_vel
	return Vector2(local_v.x, local_v.z)


func _compute_target_lean(skel: Skeleton3D, dt: float) -> Vector2:
	if not _is_dragging:
		return Vector2.ZERO
	var local_v := _world_vel_to_local_xz(skel, _drag_vel_world)
	var local_acc := (local_v - _prev_drag_vel_local) / maxf(dt, 0.005)
	_prev_drag_vel_local = local_v
	var mass_w := lerpf(0.85, 1.25, inverse_lerp(0.55, 1.85, mass_index))
	# Dragging forward (+Z) lags the upper body backward (-X pitch); dragging right (-X) lags roll.
	var pitch_tgt := (-local_v.y * DRAG_VEL_TO_LEAN - local_acc.y * 0.004) * mass_w
	var roll_tgt := (local_v.x * DRAG_VEL_TO_LEAN + local_acc.x * 0.004) * mass_w
	var v := Vector2(pitch_tgt, roll_tgt)
	if v.length() > MAX_LEAN_RAD:
		v = v.normalized() * MAX_LEAN_RAD
	return v


func _step_springs(target_lean: Vector2, dt: float) -> void:
	var w := TAU * spring_hz
	var w2 := w * w
	var c := 2.0 * damping_zeta * w

	var w_yaw := TAU * spring_hz * 1.05
	var w_yaw2 := w_yaw * w_yaw
	var c_yaw := 2.0 * damping_zeta * w_yaw

	var w_head := TAU * spring_hz * 0.85
	var w_head2 := w_head * w_head
	var c_head := 2.0 * clampf(damping_zeta * 0.92, 0.45, 0.92) * w_head

	var steps := maxi(1, int(ceil(dt / MAX_STEP_S)))
	var h := dt / float(steps)

	for _i in steps:
		# Horizontal lean spring
		var lean_acc := (target_lean - _lean_pos) * w2 - _lean_vel * c
		_lean_vel += lean_acc * h
		_lean_pos += _lean_vel * h
		if _lean_pos.length() > MAX_LEAN_RAD * 1.25:
			_lean_pos = _lean_pos.normalized() * (MAX_LEAN_RAD * 1.25)

		# Vertical drop compression spring (RK2 midpoint for accurate impulse peak depth)
		var drop_a0 := -_drop_y * w2 - _drop_vy * c
		var drop_ym := _drop_y + _drop_vy * (0.5 * h)
		var drop_vm := _drop_vy + drop_a0 * (0.5 * h)
		var drop_am := -drop_ym * w2 - drop_vm * c
		_drop_y = clampf(_drop_y + drop_vm * h, -MAX_DROP_M, MAX_DROP_M * 0.45)
		_drop_vy += drop_am * h

		# Delayed head bob secondary spring driven by downward squash
		var head_target := maxf(-_drop_y, 0.0) * 1.65
		var head_acc := (head_target - _head_bob) * w_head2 - _head_bob_v * c_head
		_head_bob_v += head_acc * h
		_head_bob = clampf(_head_bob + _head_bob_v * h, -0.18, 0.35)

		# Angular yaw lag spring
		var yaw_acc := -_yaw_lag * w_yaw2 - _yaw_vel * c_yaw
		_yaw_vel += yaw_acc * h
		_yaw_lag = clampf(_yaw_lag + _yaw_vel * h, -MAX_YAW_LAG_RAD, MAX_YAW_LAG_RAD)

	# Snap tiny residual noise to rest once settled.
	if (
		not _is_dragging
		and _lean_pos.length() < SLEEP_POS_EPS
		and _lean_vel.length() < SLEEP_VEL_EPS
	):
		_lean_pos = Vector2.ZERO
		_lean_vel = Vector2.ZERO
	if absf(_drop_y) < SLEEP_POS_EPS and absf(_drop_vy) < SLEEP_VEL_EPS:
		_drop_y = 0.0
		_drop_vy = 0.0
	if absf(_head_bob) < SLEEP_POS_EPS and absf(_head_bob_v) < SLEEP_VEL_EPS:
		_head_bob = 0.0
		_head_bob_v = 0.0
	if absf(_yaw_lag) < SLEEP_POS_EPS and absf(_yaw_vel) < SLEEP_VEL_EPS:
		_yaw_lag = 0.0
		_yaw_vel = 0.0


func _apply_poses(skel: Skeleton3D) -> void:
	# 1. Vertical drop compression on pelvis (feeds into TwoBoneIK3D knee bend).
	if _pelvis_idx >= 0 and absf(_drop_y) > 1.0e-5:
		var local_dy := Vector3(0.0, _drop_y, 0.0)
		if _pelvis_parent_idx >= 0:
			local_dy = skel.get_bone_global_pose(_pelvis_parent_idx).basis.inverse() * local_dy
		skel.set_bone_pose_position(
			_pelvis_idx, skel.get_bone_pose_position(_pelvis_idx) + local_dy
		)

	# Forward torso dip from landing compression (+6..+14 deg scaled by mass_index).
	var squash_norm := clampf(-_drop_y / maxf(landing_drop_m, 0.025), -0.35, 1.5)
	var dip_max_rad := deg_to_rad(lerpf(6.5, 14.0, inverse_lerp(0.55, 1.85, mass_index)))
	var landing_pitch := squash_norm * dip_max_rad
	last_spine_pitch_rad = landing_pitch + _lean_pos.x * 0.45

	# 2. Pelvis lean (15%).
	if _pelvis_idx >= 0:
		var q_pelvis := _euler_xyz_quat(_lean_pos.x * 0.15, 0.0, _lean_pos.y * 0.15)
		_apply_skel_rot(skel, _pelvis_idx, q_pelvis)

	# 3. Spine chain: 45% lean + landing forward dip + 45° turn yaw follow-through.
	if _spine_01_idx >= 0:
		var q_s1 := _euler_xyz_quat(
			_lean_pos.x * 0.12 + landing_pitch * 0.25, _yaw_lag * 0.12, _lean_pos.y * 0.12
		)
		_apply_skel_rot(skel, _spine_01_idx, q_s1)
	if _spine_02_idx >= 0:
		var q_s2 := _euler_xyz_quat(
			_lean_pos.x * 0.18 + landing_pitch * 0.45, _yaw_lag * 0.28, _lean_pos.y * 0.18
		)
		_apply_skel_rot(skel, _spine_02_idx, q_s2)
	if _spine_03_idx >= 0:
		var q_s3 := _euler_xyz_quat(
			_lean_pos.x * 0.15 + landing_pitch * 0.30, _yaw_lag * 0.34, _lean_pos.y * 0.15
		)
		_apply_skel_rot(skel, _spine_03_idx, q_s3)

	# 4. Head: 25% lean + delayed bob + yaw whip.
	if _head_idx >= 0:
		var head_pitch := _lean_pos.x * 0.25 + _head_bob * 1.4
		var q_head := _euler_xyz_quat(head_pitch, _yaw_lag * 0.38, _lean_pos.y * 0.25)
		_apply_skel_rot(skel, _head_idx, q_head)

	# 5. Trailing arms (15% drag trail + slight landing brace + yaw swing).
	var arm_brace := maxf(squash_norm, 0.0) * 0.12
	if _upperarm_l_idx >= 0:
		var q_al := _euler_xyz_quat(
			_lean_pos.x * 0.15 + _yaw_lag * 0.14, 0.0, _lean_pos.y * 0.15 + arm_brace
		)
		_apply_skel_rot(skel, _upperarm_l_idx, q_al)
	if _upperarm_r_idx >= 0:
		var q_ar := _euler_xyz_quat(
			_lean_pos.x * 0.15 - _yaw_lag * 0.14, 0.0, _lean_pos.y * 0.15 - arm_brace
		)
		_apply_skel_rot(skel, _upperarm_r_idx, q_ar)


func _update_shader_inertia() -> void:
	# Convert spring lag into a tiny strictly clamped local displacement for hair tips & hems.
	var offset := Vector3(
		clampf(
			-_lean_pos.y * 0.065 + _yaw_lag * 0.018, -MAX_SHADER_INERTIA_M, MAX_SHADER_INERTIA_M
		),
		clampf(-_drop_y * 0.22, -MAX_SHADER_INERTIA_M * 0.7, MAX_SHADER_INERTIA_M * 0.7),
		clampf(_lean_pos.x * 0.065, -MAX_SHADER_INERTIA_M, MAX_SHADER_INERTIA_M)
	)
	_push_shader_inertia(offset, false)


func _push_shader_inertia(offset: Vector3, force: bool) -> void:
	var hem := _last_hem_scale if _last_hem_scale >= 0.0 else clampf(hip_ratio, 0.35, 1.35)
	var packed := Vector4(offset.x, offset.y, offset.z, hem)
	if not force and packed.is_equal_approx(_last_pushed_inertia_vec):
		return
	_last_pushed_inertia_vec = packed
	last_shader_inertia = offset
	_shader_dirty = offset.length_squared() > 1.0e-8
	for mi in inertia_meshes:
		if mi != null and is_instance_valid(mi):
			mi.set_instance_shader_parameter(&"instance_inertia", packed)
	for mi in flowing_garment_meshes:
		if mi != null and is_instance_valid(mi) and not inertia_meshes.has(mi):
			mi.set_instance_shader_parameter(&"instance_inertia", packed)


func _resolve_skeleton() -> Skeleton3D:
	var skel := get_skeleton()
	if skel != null and is_instance_valid(skel):
		return skel
	var parent := get_parent()
	if parent is Skeleton3D and is_instance_valid(parent):
		return parent as Skeleton3D
	return null


func _compute_floor_clamp_y(skel: Skeleton3D) -> float:
	var clearance := (
		seated_floor_clamp_clearance_m
		if seated_floor_clamp_clearance_m > 0.001
		else FLOOR_CLAMP_CUSHION_M
	)
	if skel != null and is_instance_valid(skel) and skel.is_inside_tree():
		var scale_y := maxf(skel.global_transform.basis.y.length(), 0.01)
		return skel.global_position.y + clearance * scale_y
	return clearance


func _push_floor_clamp(weight: float, floor_y: float, force: bool) -> void:
	var weight_changed := force or absf(weight - _last_pushed_clamp_weight) > 0.0005
	var y_changed := force or (weight > 0.001 and absf(floor_y - _last_pushed_clamp_y) > 0.0005)
	if not weight_changed and not y_changed:
		return
	_last_pushed_clamp_weight = weight
	if y_changed or force:
		_last_pushed_clamp_y = floor_y
	var packed := Vector4(weight, _last_pushed_clamp_y, 0.0, 0.0)
	for mi in floor_clamp_meshes:
		if mi != null and is_instance_valid(mi):
			mi.set_instance_shader_parameter(&"instance_floor_clamp", packed)


static func _apply_skel_rot(skel: Skeleton3D, bone_idx: int, q_skel: Quaternion) -> void:
	if q_skel.is_equal_approx(Quaternion.IDENTITY):
		return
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


static func _euler_xyz_quat(rx: float, ry: float, rz: float) -> Quaternion:
	if absf(rx) < 1.0e-6 and absf(ry) < 1.0e-6 and absf(rz) < 1.0e-6:
		return Quaternion.IDENTITY
	var qy := Quaternion(Vector3.UP, ry)
	var qx := Quaternion(Vector3.RIGHT, rx)
	var qz := Quaternion(Vector3.BACK, rz)
	return (qy * qx * qz).normalized()


## Analytical peak attenuation factor for a 2nd-order underdamped impulse response so
## v0 = target_peak * w * factor achieves the exact calibrated squash depth.
static func _damped_peak_factor(zeta: float) -> float:
	var z := clampf(zeta, 0.15, 0.96)
	var wd_ratio := sqrt(maxf(1.0 - z * z, 0.001))
	return exp((z / wd_ratio) * atan2(wd_ratio, z))
