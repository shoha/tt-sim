extends SkeletonModifier3D

## Post-IK SkeletonModifier3D pass under an MPFB2 CharacterAssembler Skeleton3D.
##
## Replaces LivingIdleController's self-cancelling Node._process() breathing with true
## post-AnimationMixer procedural life:
## 1. Restores flat planted boot orientations after TwoBoneIK3D bends knees on landings/slopes.
## 2. Upright heroic posture & relaxed natural arm-hang polish on upright idle/standing clips
##    (counters Mixamo Breathing_Idle swayback slouch & splayed idle arms, fading smoothly to 0.0
##    on action/locomotion/supine collapse clips so floor clearance & combat stay untouched).
## 3. Asymmetric biological breathing (35% sin^1.5 inhale, 10% crest, 55% cos^2 exhale)
##    distributed across spine_01 (20%), spine_02 (45%), spine_03 (35%), clavicle_l/r (+0.8 deg),
##    and head counter-pitch (-35%), totaling 1.6-2.2 deg (readable at tabletop zoom).
## 4. Slow aperiodic COM weight shift (0.11 Hz + 0.17 Hz: pelvis.x +/-1.0 cm, pelvis roll
##    +/-1.05 deg, counter-tilted spine_02 -0.88 deg) on idle & static stances.
## 5. Drives bounded native Godot 4.7 LookAtModifier3D on neck_01 & head (+/-24 deg yaw,
##    +/-12 deg pitch, 0.25 s cubic ease), cleanly disabled when `living_enabled = false`.
##
## Loaded lazily by path (no `class_name`) so it stays out of the startup boot graph.

const BREATH_BASE_ARC_DEG := 1.90
const CLAVICLE_LIFT_DEG := 0.80
const HEAD_COUNTER_RATIO := 0.35
const BREATH_NEUTRAL_BIAS := 0.35

const POSTURE_FADE_RATE := 10.0
const POSTURE_UPRIGHT_MIN_DY_M := 0.15
## Per-clip upright posture corrections (degrees in skeleton space):
##   spine_01/02/03 & neck pitch around +X (negative lifts chest/chin upward),
##   clav_drop around +/-Z (negative gently drops shrugged shoulders),
##   adduct_l/r inward arm tuck around -/+Z (attenuated by posture_adduct_scale for broad builds).
const UPRIGHT_POSTURE_PROFILES: Dictionary = {
	"idle":
	{
		"spine_01": 4.4,
		"spine_02": -2.2,
		"spine_03": -2.4,
		"neck": -3.4,
		"clav_drop": -0.6,
		"adduct_l": 2.8,
		"adduct_r": 4.8,
	},
	"battlewait01":
	{
		"spine_01": 4.0,
		"spine_02": -2.4,
		"spine_03": -2.6,
		"neck": 0.4,
		"clav_drop": -0.8,
		"adduct_l": 2.0,
		"adduct_r": 2.0,
	},
	"pose_heroic":
	{
		"spine_01": 2.8,
		"spine_02": -2.2,
		"spine_03": -2.2,
		"neck": 0.8,
		"clav_drop": -2.0,
		"adduct_l": 7.6,
		"adduct_r": 8.2,
	},
	"pose_relaxed":
	{
		"spine_01": 2.0,
		"spine_02": -2.4,
		"spine_03": -2.4,
		"neck": -2.2,
		"clav_drop": -0.8,
		"adduct_l": 2.2,
		"adduct_r": 2.2,
	},
}

const SWAY_FREQ_A_HZ := 0.11
const SWAY_FREQ_B_HZ := 0.17
const SWAY_PELVIS_X_M := 0.009
const SWAY_PELVIS_ROLL_DEG := 1.05
const SWAY_SPINE_COUNTER_DEG := 0.88

const LOOK_HEAD_YAW_DEG := 24.0
const LOOK_HEAD_PITCH_DEG := 12.0
const LOOK_NECK_YAW_DEG := 10.0
const LOOK_NECK_PITCH_DEG := 6.0
const LOOK_DURATION_S := 0.25
const LOOK_DIST_M := 2.4
## Disable subtle head look-at beyond close-up camera distance (not readable at tabletop zoom).
const LOOK_LOD_DISTANCE_M := 8.0
const LOOK_LOD_DISTANCE_SQ := LOOK_LOD_DISTANCE_M * LOOK_LOD_DISTANCE_M

const IDLE_SWAY_CLIPS: Array[String] = [
	"",
	"idle",
	"battlewait01",
	"idle_proud",
	"combat_idle",
	"pose_heroic",
	"pose_relaxed",
]
const SUPPRESS_LIVING_CLIPS: Array[String] = ["down01_start", "down01"]
const SUPPRESS_LOOK_CLIPS: Array[String] = [
	"down01_start",
	"down01",
	"attack_melee",
	"cast_spell",
	"damage01",
	"run",
]

var living_enabled: bool = true:
	set(value):
		living_enabled = value
		if not living_enabled:
			reset_to_neutral()

var breath_hz: float = 0.24
var breath_depth_scale: float = 1.0
var posture_adduct_scale: float = 1.0
var posture_enabled: bool = true
var hip_ratio: float = 1.0
var current_clip_id: String = ""
var is_dragging: bool = false
var seated_mode: bool = false
var grip_right: bool = false
var grip_left: bool = false

## Optional sibling ProportionPelvisGroundModifier providing saved foot orientations during IK.
var ground_modifier: SkeletonModifier3D = null

## Optional external world look target (e.g. Creator Portrait camera).
var use_external_look_target: bool = false
var external_look_target_world: Vector3 = Vector3.ZERO

## Native Godot 4.7 LookAtModifier3D children managed by this pass.
var neck_look_at: LookAtModifier3D = null
var head_look_at: LookAtModifier3D = null

## Diagnostics for unit tests and probes.
var last_breath_curve: float = 0.0
var last_chest_pitch_deg: float = 0.0
var last_sway_x_m: float = 0.0
var last_posture_weight: float = 0.0

var _breath_phase: float = 0.0
var _sway_time: float = 0.0
var _posture_weight: float = 0.0
var _active_posture_clip: String = ""
var _phase_seed: float = 0.0
var _look_timer: float = 2.0
var _look_target_local: Vector3 = Vector3(0.0, 1.4, LOOK_DIST_M)
var _look_current_local: Vector3 = Vector3(0.0, 1.4, LOOK_DIST_M)
var _look_marker: Marker3D = null
var _rng := RandomNumberGenerator.new()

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
var _upperarm_r_idx: int = -1
var _foot_l_idx: int = -1
var _foot_r_idx: int = -1
var _hand_r_idx: int = -1
var _hand_l_idx: int = -1
var _fingers_r: Array[Array] = []  # [[b01, b02, b03], ...] for index/middle/ring/pinky
var _fingers_l: Array[Array] = []
var _thumb_r: Array[int] = []
var _thumb_l: Array[int] = []


func _init() -> void:
	_rng.randomize()
	_phase_seed = _rng.randf_range(0.0, TAU)
	_breath_phase = _rng.randf()
	_look_timer = _rng.randf_range(1.6, 3.8)


## Enables additive finger-curl gripping when main-hand (`hand_r`) or held off-hand
## (`hand_l`) rigid weapon/tool props are equipped.
func set_grip_hands(right_held: bool, left_held: bool) -> void:
	grip_right = right_held
	grip_left = left_held


## Applies MotionProfile dictionary parameters.
func apply_motion_profile(profile: Dictionary) -> void:
	breath_hz = clampf(float(profile.get("breath_hz", 0.24)), 0.14, 0.36)
	breath_depth_scale = clampf(float(profile.get("breath_depth_scale", 1.0)), 0.75, 1.25)
	posture_adduct_scale = clampf(float(profile.get("posture_adduct_scale", 1.0)), 0.20, 1.0)


## Attaches bounded native Godot 4.7 LookAtModifier3D nodes for neck_01 and head.
func setup_look_at(skel: Skeleton3D) -> void:
	if skel == null or not is_instance_valid(skel):
		return
	if _look_marker == null or not is_instance_valid(_look_marker):
		_look_marker = Marker3D.new()
		_look_marker.name = "HeadLookTarget"
		_look_marker.position = Vector3(0.0, 1.4, LOOK_DIST_M)
		skel.add_child(_look_marker)

	if neck_look_at == null or not is_instance_valid(neck_look_at):
		neck_look_at = _make_look_modifier(
			skel, "NeckLookAt", "neck_01", 0.25, LOOK_NECK_YAW_DEG, LOOK_NECK_PITCH_DEG
		)
	if head_look_at == null or not is_instance_valid(head_look_at):
		head_look_at = _make_look_modifier(
			skel, "HeadLookAt", "head", 0.72, LOOK_HEAD_YAW_DEG, LOOK_HEAD_PITCH_DEG
		)
	_sync_look_active(false)


## Resets breathing, weight shift, and look-at to deterministic neutral state.
func reset_to_neutral() -> void:
	_breath_phase = 0.0
	_sway_time = 0.0
	last_breath_curve = 0.0
	last_chest_pitch_deg = 0.0
	last_sway_x_m = 0.0
	_sync_look_active(false)


## Evaluates the asymmetric biological breath curve in [0, 1]:
## 35% smooth sin^1.5 inhale, 10% top crest, 55% relaxed cos^2 gravity exhale.
static func breath_curve(phase_01: float) -> float:
	var u := fposmod(phase_01, 1.0)
	if u < 0.35:
		return pow(sin((u / 0.35) * PI * 0.5), 1.5)
	if u < 0.45:
		return 1.0
	var ex := (u - 0.45) / 0.55
	return pow(cos(ex * PI * 0.5), 2.0)


func _process_modification_with_delta(delta: float) -> void:
	var skel := get_skeleton()
	if skel == null or not is_instance_valid(skel):
		return
	if not _bones_cached:
		_cache_bones(skel)

	var dt := clampf(delta, 0.0005, 0.1)

	# 1. Restore planted foot global orientations after TwoBoneIK3D bends knees so boots
	# stay flat on the plinth/ground even when living_enabled is false.
	_restore_planted_feet(skel)

	# 2. Upright heroic posture & relaxed natural arm-hang polish (deterministic in both
	# live and thumbnail/Creator modes; fades to 0.0 on action, locomotion, and supine clips).
	_apply_upright_posture(skel, dt)

	# 2b. Additive weapon/off-hand finger-curl grip (active in live, Creator & thumbnail modes).
	if grip_right and _hand_r_idx >= 0:
		_apply_hand_grip(skel, _hand_r_idx, _fingers_r, _thumb_r, -1.0)
	if grip_left and _hand_l_idx >= 0:
		_apply_hand_grip(skel, _hand_l_idx, _fingers_l, _thumb_l, 1.0)

	if not living_enabled or SUPPRESS_LIVING_CLIPS.has(current_clip_id):
		last_breath_curve = 0.0
		last_chest_pitch_deg = 0.0
		last_sway_x_m = 0.0
		_sync_look_active(false)
		return

	# 2. Asymmetric biological breathing across spine_01..03, clavicles, and head counter-pitch.
	_breath_phase = fposmod(_breath_phase + dt * breath_hz, 1.0)
	var curve := breath_curve(_breath_phase)
	last_breath_curve = curve
	var centered := curve - BREATH_NEUTRAL_BIAS
	var chest_deg := BREATH_BASE_ARC_DEG * breath_depth_scale * centered
	last_chest_pitch_deg = chest_deg
	var chest_rad := deg_to_rad(chest_deg)

	# Negative X rotation lifts chest upward/back on inhale (+Z is forward, +X is left).
	if _spine_01_idx >= 0:
		_apply_skel_rot(skel, _spine_01_idx, Quaternion(Vector3.RIGHT, -chest_rad * 0.20))
	if _spine_02_idx >= 0:
		_apply_skel_rot(skel, _spine_02_idx, Quaternion(Vector3.RIGHT, -chest_rad * 0.45))
	if _spine_03_idx >= 0:
		_apply_skel_rot(skel, _spine_03_idx, Quaternion(Vector3.RIGHT, -chest_rad * 0.35))

	var clav_rad := deg_to_rad(CLAVICLE_LIFT_DEG * breath_depth_scale * centered)
	if _clavicle_l_idx >= 0:
		_apply_skel_rot(skel, _clavicle_l_idx, Quaternion(Vector3.BACK, clav_rad))
	if _clavicle_r_idx >= 0:
		_apply_skel_rot(skel, _clavicle_r_idx, Quaternion(Vector3.BACK, -clav_rad))
	if _head_idx >= 0:
		_apply_skel_rot(skel, _head_idx, Quaternion(Vector3.RIGHT, chest_rad * HEAD_COUNTER_RATIO))

	# 3. Slow aperiodic COM weight shift on idle & static poses (disabled during locomotion/drag).
	if not is_dragging and IDLE_SWAY_CLIPS.has(current_clip_id):
		_sway_time += dt
		var sway := (
			0.60 * sin(_sway_time * TAU * SWAY_FREQ_A_HZ + _phase_seed)
			+ 0.40 * sin(_sway_time * TAU * SWAY_FREQ_B_HZ + _phase_seed * 1.7)
		)
		var shift_x := sway * SWAY_PELVIS_X_M * clampf(hip_ratio, 0.55, 1.2)
		last_sway_x_m = shift_x
		if _pelvis_idx >= 0:
			var ik_on := _is_ik_active() or seated_mode
			if not ik_on:
				var local_dx := Vector3(shift_x, 0.0, 0.0)
				if _pelvis_parent_idx >= 0:
					local_dx = (
						skel.get_bone_global_pose(_pelvis_parent_idx).basis.inverse() * local_dx
					)
				skel.set_bone_pose_position(
					_pelvis_idx, skel.get_bone_pose_position(_pelvis_idx) + local_dx
				)
			var pelvis_roll := Quaternion(Vector3.BACK, deg_to_rad(sway * SWAY_PELVIS_ROLL_DEG))
			_apply_skel_rot(skel, _pelvis_idx, pelvis_roll)
		if _spine_02_idx >= 0:
			var counter_roll := Quaternion(Vector3.BACK, deg_to_rad(-sway * SWAY_SPINE_COUNTER_DEG))
			_apply_skel_rot(skel, _spine_02_idx, counter_roll)
	else:
		last_sway_x_m = 0.0

	# 4. Bounded native LookAtModifier3D update.
	_step_look_at(skel, dt)


func _apply_upright_posture(skel: Skeleton3D, dt: float) -> void:
	var clip_key := current_clip_id if not current_clip_id.is_empty() else "idle"
	var is_supine := SUPPRESS_LIVING_CLIPS.has(current_clip_id) or not _is_spine_upright(skel)
	var wants_posture := (
		posture_enabled
		and not is_dragging
		and not is_supine
		and UPRIGHT_POSTURE_PROFILES.has(clip_key)
	)
	if wants_posture:
		_active_posture_clip = clip_key

	var target_w := 1.0 if wants_posture else 0.0
	if is_supine or not living_enabled:
		_posture_weight = target_w
	else:
		_posture_weight = lerpf(_posture_weight, target_w, 1.0 - exp(-POSTURE_FADE_RATE * dt))
		if absf(_posture_weight - target_w) < 0.005:
			_posture_weight = target_w

	last_posture_weight = _posture_weight
	if _posture_weight <= 0.001 or not UPRIGHT_POSTURE_PROFILES.has(_active_posture_clip):
		return

	var prof: Dictionary = UPRIGHT_POSTURE_PROFILES[_active_posture_clip]
	var w := _posture_weight
	if _spine_01_idx >= 0:
		var s1 := deg_to_rad(float(prof["spine_01"]) * w)
		if absf(s1) > 1.0e-5:
			_apply_skel_rot(skel, _spine_01_idx, Quaternion(Vector3.RIGHT, s1))
	if _spine_02_idx >= 0:
		var s2 := deg_to_rad(float(prof["spine_02"]) * w)
		if absf(s2) > 1.0e-5:
			_apply_skel_rot(skel, _spine_02_idx, Quaternion(Vector3.RIGHT, s2))
	if _spine_03_idx >= 0:
		var s3 := deg_to_rad(float(prof["spine_03"]) * w)
		if absf(s3) > 1.0e-5:
			_apply_skel_rot(skel, _spine_03_idx, Quaternion(Vector3.RIGHT, s3))
	if _neck_01_idx >= 0:
		var nk := deg_to_rad(float(prof["neck"]) * w)
		if absf(nk) > 1.0e-5:
			_apply_skel_rot(skel, _neck_01_idx, Quaternion(Vector3.RIGHT, nk))

	var clav_rad := deg_to_rad(float(prof["clav_drop"]) * w)
	if absf(clav_rad) > 1.0e-5:
		if _clavicle_l_idx >= 0:
			_apply_skel_rot(skel, _clavicle_l_idx, Quaternion(Vector3.BACK, clav_rad))
		if _clavicle_r_idx >= 0:
			_apply_skel_rot(skel, _clavicle_r_idx, Quaternion(Vector3.BACK, -clav_rad))

	var add_l := deg_to_rad(float(prof["adduct_l"]) * posture_adduct_scale * w)
	var add_r := deg_to_rad(float(prof["adduct_r"]) * posture_adduct_scale * w)
	if _upperarm_l_idx >= 0 and absf(add_l) > 1.0e-5:
		_apply_skel_rot(skel, _upperarm_l_idx, Quaternion(Vector3.BACK, -add_l))
	if _upperarm_r_idx >= 0 and absf(add_r) > 1.0e-5:
		_apply_skel_rot(skel, _upperarm_r_idx, Quaternion(Vector3.BACK, add_r))


func _is_spine_upright(skel: Skeleton3D) -> bool:
	if _pelvis_idx < 0 or _spine_03_idx < 0:
		return true
	var pel_y := skel.get_bone_global_pose(_pelvis_idx).origin.y
	var sp3_y := skel.get_bone_global_pose(_spine_03_idx).origin.y
	return (sp3_y - pel_y) >= POSTURE_UPRIGHT_MIN_DY_M


func _restore_planted_feet(skel: Skeleton3D) -> void:
	if ground_modifier == null or not is_instance_valid(ground_modifier):
		return
	if not bool(ground_modifier.get("ik_planted_active")):
		return
	var w := clampf(float(ground_modifier.get("ik_planted_weight")), 0.0, 1.0)
	if w <= 0.01:
		return
	if _foot_l_idx >= 0 and bool(ground_modifier.get("saved_foot_planted_l")):
		var target_q: Quaternion = ground_modifier.get("saved_foot_rot_l")
		_blend_bone_global_rot(skel, _foot_l_idx, target_q, w)
	if _foot_r_idx >= 0 and bool(ground_modifier.get("saved_foot_planted_r")):
		var target_q: Quaternion = ground_modifier.get("saved_foot_rot_r")
		_blend_bone_global_rot(skel, _foot_r_idx, target_q, w)


func _step_look_at(skel: Skeleton3D, dt: float) -> void:
	if _look_marker == null or not is_instance_valid(_look_marker):
		return
	if (
		is_dragging
		or SUPPRESS_LOOK_CLIPS.has(current_clip_id)
		or not _is_within_look_distance(skel)
	):
		_sync_look_active(false)
		return

	var head_y := 1.4
	if _head_idx >= 0:
		head_y = skel.get_bone_global_pose(_head_idx).origin.y

	if use_external_look_target and skel.is_inside_tree():
		var local_pt := skel.to_local(external_look_target_world)
		# Keep look target strictly in front of the character so LookAt never whips behind.
		if local_pt.z < 0.25:
			_sync_look_active(false)
			return
		_look_target_local = local_pt
	else:
		_look_timer -= dt
		if _look_timer <= 0.0:
			_look_timer = _rng.randf_range(2.6, 5.8)
			if _rng.randf() < 0.45:
				_look_target_local = Vector3(0.0, head_y, LOOK_DIST_M)
			else:
				var yaw := deg_to_rad(_rng.randf_range(-14.0, 14.0))
				var pitch := deg_to_rad(_rng.randf_range(-5.0, 5.0))
				_look_target_local = Vector3(
					sin(yaw) * LOOK_DIST_M,
					head_y + sin(pitch) * LOOK_DIST_M,
					cos(yaw) * LOOK_DIST_M
				)

	var alpha := 1.0 - exp(-6.0 * dt)
	_look_current_local = _look_current_local.lerp(_look_target_local, alpha)
	_look_marker.position = _look_current_local
	_sync_look_active(true)


func _is_within_look_distance(skel: Skeleton3D) -> bool:
	if use_external_look_target:
		return true
	var vp := skel.get_viewport()
	if vp == null:
		return false
	var cam := vp.get_camera_3d()
	if cam == null:
		return false
	if cam.projection == Camera3D.PROJECTION_ORTHOGONAL and cam.size > LOOK_LOD_DISTANCE_M:
		return false
	return cam.global_position.distance_squared_to(skel.global_position) <= LOOK_LOD_DISTANCE_SQ


func _sync_look_active(enabled: bool) -> void:
	if neck_look_at != null and is_instance_valid(neck_look_at) and neck_look_at.active != enabled:
		neck_look_at.active = enabled
	if head_look_at != null and is_instance_valid(head_look_at) and head_look_at.active != enabled:
		head_look_at.active = enabled


func _make_look_modifier(
	skel: Skeleton3D,
	node_name: String,
	bone: String,
	weight: float,
	yaw_deg: float,
	pitch_deg: float
) -> LookAtModifier3D:
	var mod := LookAtModifier3D.new()
	mod.name = node_name
	skel.add_child(mod)
	mod.bone_name = bone
	mod.target_node = mod.get_path_to(_look_marker)
	mod.forward_axis = SkeletonModifier3D.BONE_AXIS_PLUS_Z
	mod.primary_rotation_axis = Vector3.AXIS_Y
	mod.use_secondary_rotation = true
	mod.use_angle_limitation = true
	mod.symmetry_limitation = true
	mod.primary_limit_angle = deg_to_rad(yaw_deg)
	mod.primary_damp_threshold = 0.85
	mod.secondary_limit_angle = deg_to_rad(pitch_deg)
	mod.secondary_damp_threshold = 0.85
	mod.duration = LOOK_DURATION_S
	mod.transition_type = Tween.TRANS_CUBIC
	mod.ease_type = Tween.EASE_OUT
	mod.influence = weight
	mod.active = false
	return mod


func _is_ik_active() -> bool:
	if ground_modifier == null or not is_instance_valid(ground_modifier):
		return false
	return bool(ground_modifier.get("ik_planted_active"))


func _apply_hand_grip(
	skel: Skeleton3D, hand_idx: int, fingers: Array[Array], thumb: Array[int], thumb_sign: float
) -> void:
	var hand_basis := skel.get_bone_global_pose(hand_idx).basis
	var curl_axis := hand_basis.x.normalized()
	var opp_axis := hand_basis.y.normalized()
	var q1 := Quaternion(curl_axis, deg_to_rad(50.0))
	var q2 := Quaternion(curl_axis, deg_to_rad(58.0))
	var q3 := Quaternion(curl_axis, deg_to_rad(32.0))
	for chain in fingers:
		var b1 := int(chain[0])
		var b2 := int(chain[1])
		var b3 := int(chain[2])
		if b1 >= 0:
			_apply_skel_rot(skel, b1, q1)
		if b2 >= 0:
			_apply_skel_rot(skel, b2, q2)
		if b3 >= 0:
			_apply_skel_rot(skel, b3, q3)
	if thumb.size() >= 2:
		if thumb[0] >= 0:
			_apply_skel_rot(
				skel,
				thumb[0],
				(
					Quaternion(opp_axis, deg_to_rad(28.0 * thumb_sign))
					* Quaternion(curl_axis, deg_to_rad(18.0))
				)
			)
		if thumb[1] >= 0:
			_apply_skel_rot(skel, thumb[1], Quaternion(opp_axis, deg_to_rad(24.0 * thumb_sign)))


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
	_upperarm_r_idx = skel.find_bone("upperarm_r")
	_foot_l_idx = skel.find_bone("foot_l")
	_foot_r_idx = skel.find_bone("foot_r")
	_hand_r_idx = skel.find_bone("hand_r")
	_hand_l_idx = skel.find_bone("hand_l")
	_fingers_r.clear()
	_fingers_l.clear()
	for fname in ["index", "middle", "ring", "pinky"]:
		(
			_fingers_r
			. append(
				[
					skel.find_bone("%s_01_r" % fname),
					skel.find_bone("%s_02_r" % fname),
					skel.find_bone("%s_03_r" % fname),
				]
			)
		)
		(
			_fingers_l
			. append(
				[
					skel.find_bone("%s_01_l" % fname),
					skel.find_bone("%s_02_l" % fname),
					skel.find_bone("%s_03_l" % fname),
				]
			)
		)
	_thumb_r = [skel.find_bone("thumb_01_r"), skel.find_bone("thumb_02_r")]
	_thumb_l = [skel.find_bone("thumb_01_l"), skel.find_bone("thumb_02_l")]
	_bones_cached = true


static func _apply_skel_rot(skel: Skeleton3D, bone_idx: int, q_skel: Quaternion) -> void:
	if q_skel.is_equal_approx(Quaternion.IDENTITY):
		return
	var parent_idx := skel.get_bone_parent(bone_idx)
	var local_cur := skel.get_bone_pose_rotation(bone_idx).normalized()
	if parent_idx < 0:
		skel.set_bone_pose_rotation(bone_idx, (q_skel * local_cur).normalized())
		return
	var g_p := skel.get_bone_global_pose(parent_idx).basis.get_rotation_quaternion().normalized()
	var local_delta := (g_p.inverse() * q_skel * g_p).normalized()
	skel.set_bone_pose_rotation(bone_idx, (local_delta * local_cur).normalized())


static func _blend_bone_global_rot(
	skel: Skeleton3D, bone_idx: int, target_global_q: Quaternion, weight: float
) -> void:
	var parent_idx := skel.get_bone_parent(bone_idx)
	var g_cur := skel.get_bone_global_pose(bone_idx).basis.get_rotation_quaternion().normalized()
	var g_new := g_cur.slerp(target_global_q.normalized(), weight).normalized()
	if parent_idx < 0:
		skel.set_bone_pose_rotation(bone_idx, g_new)
		return
	var g_p := skel.get_bone_global_pose(parent_idx).basis.get_rotation_quaternion().normalized()
	skel.set_bone_pose_rotation(bone_idx, (g_p.inverse() * g_new).normalized())
