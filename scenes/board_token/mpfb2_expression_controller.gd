extends RefCounted

## Lazy-loaded action-synced 2D painted face expression controller for MPFB2 miniatures.
##
## Drives `face_atlas_tile` and `face_arcane_glow` on `body_cutout.gdshader` from live
## gameplay and Character Creator states without touching the startup boot graph (loaded
## strictly by path from `mpfb2_token_view.gd`, no `class_name`):
##   - (0,0) Idle / Neutral        - (1,0) Combat / Determined
##   - (2,0) Attack / Battle Cry   - (3,0) Cast / Mystic Focus (B-channel arcane luminescence)
##   - (0,1) Hurt / Wince (> <)    - (1,1) KO / Downed (X X)
##   - (2,1) Victory / Joy (^ ^)   - (3,1) Blink / Friendly Wave

const TILE_IDLE := Vector2(0.0, 0.0)
const TILE_COMBAT := Vector2(1.0, 0.0)
const TILE_ATTACK := Vector2(2.0, 0.0)
const TILE_CAST := Vector2(3.0, 0.0)
const TILE_HURT := Vector2(0.0, 1.0)
const TILE_KO := Vector2(1.0, 1.0)
const TILE_VICTORY := Vector2(2.0, 1.0)
const TILE_BLINK := Vector2(3.0, 1.0)

const FIERCE_DEMEANOR_THRESHOLD := -0.35
const BLINK_INTERVAL_MIN_S := 2.5
const BLINK_INTERVAL_MAX_S := 5.5
const BLINK_DURATION_S := 0.12
const WAKE_BLINK_DURATION_S := 0.14
const REVIVE_GRACE_S := 0.35
const HEAVY_DROP_THRESHOLD_M := 0.30
const LANDING_WINCE_DURATION_S := 0.18
const HURT_PULSE_DURATION_S := 0.42
const ATTACK_WINDOW_START := 0.18
const ATTACK_WINDOW_END := 0.72
const WAVE_ACCENT_START := 0.16
const WAVE_ACCENT_END := 0.80
const CAST_GLOW_PEAK := 1.05
const CAST_GLOW_STATIC := 0.85
const FACE_STYLE_STRIDE := 32
const MAX_FACE_MARK_INDEX := 16

const COMBAT_CLIPS: Array[String] = ["combat_idle", "pose_heroic"]
const KO_CLIPS: Array[String] = ["down01_start", "down01"]
const BLINKABLE_CLIPS: Array[String] = [
	"",
	"idle",
	"idle_proud",
	"battlewait01",
	"walk",
	"walk_proud",
	"walk_heavy",
	"run",
	"pose_relaxed",
	"combat_idle",
	"pose_heroic",
]

var living_enabled := true
var demeanor := 0.0
var current_tile := TILE_IDLE
var current_arcane_glow := 0.0
var face_mark_index := 0
var face_style_index := 0
var step_count := 0

var _mesh: MeshInstance3D = null
var _material: ShaderMaterial = null
var _face_mark_explicit := false
var _face_style_explicit := false
var _rng := RandomNumberGenerator.new()
var _last_clip_id := "idle"
var _last_clip_norm_t := 0.0

var _is_dragging := false
var _is_ko := false
var _explicit_ko := false
var _blink_active := false
var _blink_timer_s := 3.2
var _blink_remaining_s := 0.0
var _wake_blink_remaining_s := 0.0
var _revive_grace_s := 0.0
var _hurt_remaining_s := 0.0
var _landing_wince_remaining_s := 0.0
var _override_active := false
var _override_tile := TILE_IDLE
var _override_glow := 0.0

var _pushed_tile := Vector2(-1.0, -1.0)
var _pushed_glow := -1.0
var _pushed_packed_w := -1.0


func _init() -> void:
	_rng.randomize()
	_blink_timer_s = _rng.randf_range(BLINK_INTERVAL_MIN_S, BLINK_INTERVAL_MAX_S)


## Binds the BaseBody `MeshInstance3D` receiving the packed `face_state` instance uniform
## (`xy = face_atlas_tile`, `z = face_arcane_glow`, `w = face_mark_index + face_style_index * 32`)
## so tokens across all 3 face styles share one immutable body material.
func bind_mesh(mesh: MeshInstance3D) -> void:
	_mesh = mesh
	_pushed_tile = Vector2(-1.0, -1.0)
	_pushed_glow = -1.0
	_pushed_packed_w = -1.0
	_push_uniforms(true)


## Sets the active UV2 face mark index (`0` = none, `1..16` = face_marks_atlas.png tile)
## preserved in `face_state.w % 32` across all live expression updates.
func set_face_mark_index(idx: int) -> void:
	_face_mark_explicit = true
	var clamped := clampi(idx, 0, MAX_FACE_MARK_INDEX)
	if face_mark_index == clamped:
		var cur_mark := (
			int(round(_pushed_packed_w)) % FACE_STYLE_STRIDE if _pushed_packed_w >= 0.0 else -1
		)
		if cur_mark == clamped:
			return
	face_mark_index = clamped
	_push_uniforms(true)


## Sets the active H4 face style layer (`0 = minimal_mini`, `1 = graphic_cel`,
## `2 = sculpted_iconic`) preserved in `face_state.w / 32` across all live expression updates.
func set_face_style_index(idx: int) -> void:
	_face_style_explicit = true
	var clamped := clampi(idx, 0, 2)
	if face_style_index == clamped:
		var cur_style := (
			int(round(_pushed_packed_w)) / FACE_STYLE_STRIDE if _pushed_packed_w >= 0.0 else -1
		)
		if cur_style == clamped:
			return
	face_style_index = clamped
	_push_uniforms(true)


## Binds a standalone `ShaderMaterial` fallback when no `MeshInstance3D` is attached.
func bind_material(mat: ShaderMaterial) -> void:
	_material = mat
	if _mesh == null:
		_pushed_tile = Vector2(-1.0, -1.0)
		_pushed_glow = -1.0
		_push_uniforms(true)


## Updates recipe demeanor slider (`< -0.35` Fierce -> Combat baseline; else Idle baseline).
func set_demeanor(value: float) -> void:
	demeanor = clampf(value, -1.0, 1.0)
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Enables or disables randomized organic blinks and transient timers (false for deterministic
## AvatarThumbnails and scripted captures).
func set_living_enabled(enabled: bool) -> void:
	living_enabled = enabled
	if not living_enabled:
		_blink_active = false
		_blink_remaining_s = 0.0
		_wake_blink_remaining_s = 0.0
		_revive_grace_s = 0.0
		_hurt_remaining_s = 0.0
		_landing_wince_remaining_s = 0.0
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Deterministic seed for unit tests verifying randomized organic blink intervals.
func set_rng_seed(seed_value: int) -> void:
	_rng.seed = seed_value
	_blink_timer_s = _rng.randf_range(BLINK_INTERVAL_MIN_S, BLINK_INTERVAL_MAX_S)


## Returns the character's baseline expression tile from their Demeanor slider.
func baseline_tile() -> Vector2:
	return TILE_COMBAT if demeanor < FIERCE_DEMEANOR_THRESHOLD else TILE_IDLE


## Sets an explicit tile + arcane glow override (for scripted QA/debug); call `clear_override()`
## to return to live action-synced expressions.
func set_override(tile: Vector2, arcane_glow: float = 0.0) -> void:
	_override_active = true
	_override_tile = tile
	_override_glow = clampf(arcane_glow, 0.0, 1.5)
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Releases any explicit override and resumes action-synced expressions.
func clear_override() -> void:
	if not _override_active:
		return
	_override_active = false
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Sets brief focused expression on tabletop drag pickup.
func on_drag_started() -> void:
	_is_dragging = true
	_blink_active = false
	_blink_remaining_s = 0.0
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Clears drag pickup focus on drop or cancel.
func on_drag_ended() -> void:
	_is_dragging = false
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Triggers quick micro-wince on a heavy tabletop drop thud (`drop_height >= 0.30 m`).
func on_token_landed(drop_height: float) -> void:
	if _is_ko or not living_enabled:
		return
	if drop_height >= HEAVY_DROP_THRESHOLD_M:
		_landing_wince_remaining_s = LANDING_WINCE_DURATION_S
		_blink_active = false
		_blink_remaining_s = 0.0
		_evaluate(_last_clip_id, _last_clip_norm_t)


## Reacts immediately to BoardToken damage, KO, or revive health transitions.
func on_health_changed(new_health: int, previous_health: int) -> void:
	if new_health <= 0:
		on_ko()
	elif previous_health <= 0 and new_health > 0:
		on_revive()
	elif new_health < previous_health:
		on_damage()


## Instant Hurt / Wince (`> <`) recoil on non-lethal damage.
func on_damage() -> void:
	if _is_ko:
		return
	_hurt_remaining_s = HURT_PULSE_DURATION_S
	_blink_active = false
	_blink_remaining_s = 0.0
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Holds KO / Downed (`X X`) continuously until `on_revive()`.
func on_ko() -> void:
	_is_ko = true
	_explicit_ko = true
	_blink_active = false
	_blink_remaining_s = 0.0
	_wake_blink_remaining_s = 0.0
	_revive_grace_s = 0.0
	_hurt_remaining_s = 0.0
	_landing_wince_remaining_s = 0.0
	_evaluate("down01", 0.5)


## Smoothly wakes a KO'd miniature back up via a brief wake-up blink (`TILE_BLINK`).
func on_revive() -> void:
	var was_ko := _is_ko or _explicit_ko
	_is_ko = false
	_explicit_ko = false
	_hurt_remaining_s = 0.0
	_landing_wince_remaining_s = 0.0
	if was_ko:
		_revive_grace_s = REVIVE_GRACE_S
		if living_enabled:
			_wake_blink_remaining_s = WAKE_BLINK_DURATION_S
	if KO_CLIPS.has(_last_clip_id):
		_last_clip_id = "idle"
		_last_clip_norm_t = 0.0
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Hints a state transition from `BoardTokenAnimationTree` (`damage01`, `down01`, `battlewait01`,
## `emote01`) so expressions respond on the exact trigger frame.
func on_state_requested(state_name: StringName, resolved_clip: String = "") -> void:
	var s := String(state_name)
	match s:
		"down01", "down01_start":
			on_ko()
		"damage01":
			on_damage()
		"battlewait01":
			if _is_ko:
				on_revive()
			else:
				sync_now(resolved_clip if not resolved_clip.is_empty() else "idle", 0.0)
		"emote01":
			if not resolved_clip.is_empty():
				sync_now(resolved_clip, 0.0)


## Immediately evaluates and pushes the atlas tile for `clip_id` at normalized time `clip_norm_t`.
func sync_now(clip_id: String, clip_norm_t: float = 0.0) -> void:
	_last_clip_id = clip_id
	_last_clip_norm_t = clampf(clip_norm_t, 0.0, 1.0)
	if KO_CLIPS.has(clip_id) and _revive_grace_s <= 0.0:
		_is_ko = true
	_evaluate(_last_clip_id, _last_clip_norm_t)


## Advances organic blink & transient timers and updates the shader for the active clip.
func step(delta: float, clip_id: String, clip_norm_t: float = 0.0) -> void:
	step_count += 1
	var dt := clampf(delta, 0.0, 0.25)
	_last_clip_id = clip_id
	_last_clip_norm_t = clampf(clip_norm_t, 0.0, 1.0)

	if _revive_grace_s > 0.0:
		_revive_grace_s = maxf(0.0, _revive_grace_s - dt)

	if KO_CLIPS.has(clip_id) and _revive_grace_s <= 0.0:
		_is_ko = true
	elif _is_ko and not _explicit_ko and clip_id != "" and not KO_CLIPS.has(clip_id):
		# Clip-only KO exited down01 cleanly without an explicit health-driven KO lock.
		on_revive()

	if _wake_blink_remaining_s > 0.0:
		_wake_blink_remaining_s = maxf(0.0, _wake_blink_remaining_s - dt)
	if _hurt_remaining_s > 0.0:
		_hurt_remaining_s = maxf(0.0, _hurt_remaining_s - dt)
	if _landing_wince_remaining_s > 0.0:
		_landing_wince_remaining_s = maxf(0.0, _landing_wince_remaining_s - dt)

	_step_organic_blink(dt, clip_id)
	_evaluate(_last_clip_id, _last_clip_norm_t)


func _step_organic_blink(dt: float, clip_id: String) -> void:
	var can_blink := (
		living_enabled
		and not _is_ko
		and not _is_dragging
		and not _override_active
		and _wake_blink_remaining_s <= 0.0
		and _hurt_remaining_s <= 0.0
		and _landing_wince_remaining_s <= 0.0
		and BLINKABLE_CLIPS.has(clip_id)
	)
	if not can_blink:
		_blink_active = false
		_blink_remaining_s = 0.0
		return

	if _blink_active:
		_blink_remaining_s -= dt
		if _blink_remaining_s <= 0.0:
			_blink_active = false
			_blink_remaining_s = 0.0
			_blink_timer_s = _rng.randf_range(BLINK_INTERVAL_MIN_S, BLINK_INTERVAL_MAX_S)
	else:
		_blink_timer_s -= dt
		if _blink_timer_s <= 0.0:
			_blink_active = true
			_blink_remaining_s = BLINK_DURATION_S


func _evaluate(clip_id: String, clip_norm_t: float) -> void:
	var tile := baseline_tile()
	var glow := 0.0

	if _override_active:
		tile = _override_tile
		glow = _override_glow
	elif _is_ko or (KO_CLIPS.has(clip_id) and _revive_grace_s <= 0.0):
		tile = TILE_KO
	elif _wake_blink_remaining_s > 0.0:
		tile = TILE_BLINK
	elif clip_id == "damage01" or _hurt_remaining_s > 0.0:
		tile = TILE_HURT
	elif _landing_wince_remaining_s > 0.0:
		tile = TILE_HURT
	elif clip_id == "attack_melee":
		if (
			not living_enabled
			or (clip_norm_t >= ATTACK_WINDOW_START and clip_norm_t <= ATTACK_WINDOW_END)
		):
			tile = TILE_ATTACK
		else:
			tile = TILE_COMBAT
	elif clip_id == "cast_spell":
		tile = TILE_CAST
		if not living_enabled:
			glow = CAST_GLOW_STATIC
		else:
			var env_t := clampf((clip_norm_t - 0.08) / 0.84, 0.0, 1.0)
			glow = lerpf(0.25, CAST_GLOW_PEAK, sin(env_t * PI))
	elif clip_id == "victory":
		tile = TILE_VICTORY
	elif clip_id == "wave":
		if (
			not living_enabled
			or (clip_norm_t >= WAVE_ACCENT_START and clip_norm_t <= WAVE_ACCENT_END)
		):
			tile = TILE_VICTORY
		else:
			tile = TILE_IDLE
	elif _is_dragging:
		tile = TILE_COMBAT
	elif COMBAT_CLIPS.has(clip_id):
		tile = TILE_BLINK if _blink_active else TILE_COMBAT
	else:
		tile = TILE_BLINK if _blink_active else baseline_tile()

	current_tile = tile
	current_arcane_glow = glow
	_push_uniforms(false)


func _push_uniforms(force: bool) -> void:
	var prev_packed := 0
	var has_prev := false
	if (
		(not _face_mark_explicit or not _face_style_explicit)
		and _mesh != null
		and is_instance_valid(_mesh)
	):
		var prev: Variant = _mesh.get_instance_shader_parameter(&"face_state")
		if prev is Vector4:
			prev_packed = maxi(int(round((prev as Vector4).w)), 0)
			has_prev = true
	var mark_idx := (
		face_mark_index
		if (_face_mark_explicit or not has_prev)
		else (prev_packed % FACE_STYLE_STRIDE)
	)
	var style_idx := (
		face_style_index
		if (_face_style_explicit or not has_prev)
		else clampi(prev_packed / FACE_STYLE_STRIDE, 0, 2)
	)
	var packed_w := float(mark_idx + style_idx * FACE_STYLE_STRIDE)
	var tile_changed := force or not current_tile.is_equal_approx(_pushed_tile)
	var glow_changed := force or absf(current_arcane_glow - _pushed_glow) > 0.001
	var packed_changed := force or absf(packed_w - _pushed_packed_w) > 0.001
	if not tile_changed and not glow_changed and not packed_changed:
		return
	if _mesh != null and is_instance_valid(_mesh):
		_mesh.set_instance_shader_parameter(
			&"face_state", Vector4(current_tile.x, current_tile.y, current_arcane_glow, packed_w)
		)
		_pushed_tile = current_tile
		_pushed_glow = current_arcane_glow
		_pushed_packed_w = packed_w
		return
	if _material == null or not is_instance_valid(_material):
		return
	if bool(_material.get_meta("shared_immutable", false)):
		return
	if tile_changed:
		_material.set_shader_parameter("face_atlas_tile", current_tile)
		_pushed_tile = current_tile
	if glow_changed:
		_material.set_shader_parameter("face_arcane_glow", current_arcane_glow)
		_pushed_glow = current_arcane_glow
