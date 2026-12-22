class_name LivingIdleController
extends Node

## Drives subtle living facial life on a CharacterAssembler without mutating
## user CharacterRecipe morphs:
##   1. Randomized natural eye blinking (`expr_blink` every ~3.0-5.5s, 0.14s smooth
##      asymmetric curve, occasional quick double-blink) on BaseBody, Eyelashes, EyeTearLine.
##   2. Subtle eye-gaze micro-saccades (`gaze_offset` uniform on `eye_living.gdshader`).
##
## Skeletal breathing and COM weight shift run post-AnimationMixer in LivingMotionModifier
## (SkeletonModifier3D) so AnimationPlayer/AnimationTree never cancels them.
## Set `living_idle_enabled = false` for deterministic QA captures or glTF exports.

@export var living_idle_enabled: bool = true:
	set(value):
		if living_idle_enabled == value:
			return
		living_idle_enabled = value
		if not living_idle_enabled:
			reset_to_neutral()

@export var blink_interval_min: float = 3.0
@export var blink_interval_max: float = 5.5
@export var blink_duration: float = 0.14
@export var double_blink_chance: float = 0.18
@export var saccade_interval_min: float = 1.4
@export var saccade_interval_max: float = 3.6
@export var breathing_rate_hz: float = 0.24
@export var breathing_amplitude_rad: float = 0.007

var _assembler: CharacterAssembler
var _rng := RandomNumberGenerator.new()

# Blink state
var _blink_timer: float = 2.4
var _blink_active: bool = false
var _blink_elapsed: float = 0.0
var _pending_double_blink: bool = false
var _current_blink_weight: float = 0.0

# Saccade state
var _saccade_timer: float = 1.8
var _gaze_current: Vector2 = Vector2.ZERO
var _gaze_target: Vector2 = Vector2.ZERO

# Breathing state
var _breath_time: float = 0.0
var _spine_bone_idx: int = -1
var _head_bone_idx: int = -1
var _last_spine_breath_rot: Quaternion = Quaternion.IDENTITY
var _last_head_breath_rot: Quaternion = Quaternion.IDENTITY


func _ready() -> void:
	_rng.randomize()
	_blink_timer = _rng.randf_range(1.6, blink_interval_max)
	_saccade_timer = _rng.randf_range(0.9, saccade_interval_max)


func bind_assembler(assembler: CharacterAssembler) -> void:
	_assembler = assembler
	_spine_bone_idx = -1
	_head_bone_idx = -1
	_last_spine_breath_rot = Quaternion.IDENTITY
	_last_head_breath_rot = Quaternion.IDENTITY
	if _assembler != null and _assembler.skeleton != null:
		_spine_bone_idx = _assembler.skeleton.find_bone("spine_02")
		_head_bone_idx = _assembler.skeleton.find_bone("head")


func reset_to_neutral() -> void:
	_blink_active = false
	_blink_elapsed = 0.0
	_pending_double_blink = false
	_current_blink_weight = 0.0
	_gaze_current = Vector2.ZERO
	_gaze_target = Vector2.ZERO
	_breath_time = 0.0
	_apply_blink_weight(0.0)
	_apply_gaze_offset(Vector2.ZERO)
	_clear_breathing_overlay()


func trigger_blink() -> void:
	_blink_active = true
	_blink_elapsed = 0.0


func get_current_blink_weight() -> float:
	return _current_blink_weight


func get_current_gaze_offset() -> Vector2:
	return _gaze_current


func _process(delta: float) -> void:
	if not living_idle_enabled or _assembler == null or not is_instance_valid(_assembler):
		return
	if _assembler.skeleton == null or not is_instance_valid(_assembler.skeleton):
		return
	var dt := clampf(delta, 0.0, 0.1)
	_step_blink(dt)
	_step_saccades(dt)


func _step_blink(dt: float) -> void:
	if _blink_active:
		_blink_elapsed += dt
		var dur := maxf(blink_duration, 0.06)
		var t := _blink_elapsed / dur
		if t >= 1.0:
			_blink_active = false
			_blink_elapsed = 0.0
			_current_blink_weight = 0.0
			_apply_blink_weight(0.0)
			if _pending_double_blink:
				_pending_double_blink = false
				_blink_timer = 0.14
			else:
				_blink_timer = _rng.randf_range(blink_interval_min, blink_interval_max)
			return

		# Crisp asymmetric biological blink: fast close (38%), brief hold (14%), smooth open (48%)
		var w: float
		if t < 0.38:
			var k := t / 0.38
			w = k * k * (3.0 - 2.0 * k)
		elif t < 0.52:
			w = 1.0
		else:
			var k := (t - 0.52) / 0.48
			w = 1.0 - (k * k * (3.0 - 2.0 * k))

		_current_blink_weight = clampf(w, 0.0, 1.0)
		_apply_blink_weight(_current_blink_weight)
	else:
		_blink_timer -= dt
		if _blink_timer <= 0.0:
			_blink_active = true
			_blink_elapsed = 0.0
			_pending_double_blink = (_rng.randf() < double_blink_chance)


func _step_saccades(dt: float) -> void:
	_saccade_timer -= dt
	if _saccade_timer <= 0.0:
		_saccade_timer = _rng.randf_range(saccade_interval_min, saccade_interval_max)
		# Small natural micro-saccade around forward center (occasional return to dead-center)
		if _rng.randf() < 0.35:
			_gaze_target = Vector2.ZERO
		else:
			_gaze_target = Vector2(
				_rng.randf_range(-0.020, 0.020),
				_rng.randf_range(-0.010, 0.010)
			)

	# Biological saccades move briskly then settle cleanly
	var alpha := 1.0 - exp(-18.0 * dt)
	_gaze_current = _gaze_current.lerp(_gaze_target, alpha)
	_apply_gaze_offset(_gaze_current)


func _step_breathing(dt: float) -> void:
	if _spine_bone_idx < 0 or _assembler.skeleton == null:
		return
	var skel := _assembler.skeleton
	# Only apply gentle additive breathing overlay when paused/static pose (or subtle overlay)
	# First undo our previous frame's breathing delta so we never accumulate drift!
	_clear_breathing_overlay()
	_breath_time += dt
	var phase := sin(_breath_time * TAU * breathing_rate_hz)
	var spine_rot := Quaternion(Vector3.RIGHT, phase * breathing_amplitude_rad)
	var head_rot := Quaternion(Vector3.RIGHT, -phase * breathing_amplitude_rad * 0.45)

	skel.set_bone_pose_rotation(_spine_bone_idx, skel.get_bone_pose_rotation(_spine_bone_idx) * spine_rot)
	_last_spine_breath_rot = spine_rot
	if _head_bone_idx >= 0:
		skel.set_bone_pose_rotation(_head_bone_idx, skel.get_bone_pose_rotation(_head_bone_idx) * head_rot)
		_last_head_breath_rot = head_rot


func _clear_breathing_overlay() -> void:
	if _assembler == null or _assembler.skeleton == null or not is_instance_valid(_assembler.skeleton):
		_last_spine_breath_rot = Quaternion.IDENTITY
		_last_head_breath_rot = Quaternion.IDENTITY
		return
	var skel := _assembler.skeleton
	if _spine_bone_idx >= 0 and not _last_spine_breath_rot.is_equal_approx(Quaternion.IDENTITY):
		skel.set_bone_pose_rotation(_spine_bone_idx, skel.get_bone_pose_rotation(_spine_bone_idx) * _last_spine_breath_rot.inverse())
		_last_spine_breath_rot = Quaternion.IDENTITY
	if _head_bone_idx >= 0 and not _last_head_breath_rot.is_equal_approx(Quaternion.IDENTITY):
		skel.set_bone_pose_rotation(_head_bone_idx, skel.get_bone_pose_rotation(_head_bone_idx) * _last_head_breath_rot.inverse())
		_last_head_breath_rot = Quaternion.IDENTITY


func _apply_blink_weight(weight: float) -> void:
	if _assembler == null or not is_instance_valid(_assembler):
		return
	# Respect user-set expr_blink if non-zero (e.g. from recipe/morph slider)
	var base_blink := 0.0
	if _assembler.morph_controller != null:
		base_blink = _assembler.morph_controller.get_morph_weight("expr_blink")
	var final_w := clampf(maxf(base_blink, weight), 0.0, 1.0)

	var targets: Array[MeshInstance3D] = []
	if _assembler.body_mesh != null and is_instance_valid(_assembler.body_mesh):
		targets.append(_assembler.body_mesh)
	if _assembler.skeleton != null and is_instance_valid(_assembler.skeleton):
		for nname in ["Eyelashes", "EyeTearLine"]:
			var sub := _assembler.skeleton.get_node_or_null(nname) as MeshInstance3D
			if sub != null and is_instance_valid(sub):
				targets.append(sub)

	for mi in targets:
		if mi.mesh == null:
			continue
		var idx := mi.find_blend_shape_by_name("expr_blink")
		if idx >= 0:
			mi.set_blend_shape_value(idx, final_w)


func _apply_gaze_offset(offset: Vector2) -> void:
	if _assembler == null or _assembler.eyes_mesh == null or not is_instance_valid(_assembler.eyes_mesh):
		return
	var mi := _assembler.eyes_mesh
	if mi.mesh == null:
		return
	for surf_idx in range(mi.mesh.get_surface_count()):
		var mat := mi.get_surface_override_material(surf_idx)
		if mat is ShaderMaterial and mat.resource_name == "EyeLiving":
			(mat as ShaderMaterial).set_shader_parameter("gaze_offset", offset)
