class_name PainterScene
extends RefCounted

## The painted look's scene host: while a level is drawn in the Painted style it owns the light of
## the level's Environment and sun, from the sheet's tones for the level's mood at the sun's
## elevation (docs/systems/painter.md). LevelEnvironmentManager owns one and drives it from its
## apply paths (level load, preset, sun, rendering toggles, the Settings Look row): events, never a
## per-frame poll. It loads by path on first use (LevelEnvironmentManager.PAINTER_SCENE), so the
## start-up compiles none of the painter.
##
## The sky's eye backdrop (far hills and clouds, card painter-eye-backdrop) takes its colours from
## PainterBackdrop at every take; EyeSky switches it on at the eye and sets the map's skyline.
##
## Ownership. Painted takes the sun's colour and energy, the sky (painter_sky.gdshader), the
## ambient light, the tonemap (linear, exposure 1, so sheet colours reach the screen as written),
## glow, SSAO and colour adjustments (off), the fog's colour (the mood's haze; whether there is
## fog stays the preset's and the weather's), and a softer shadow filter (shadow_blur 1.0: at the
## level sun's 2.0 the soft filter detaches the shadow of a thin overhang by about 0.25 m, the
## spike's eave probe, 2026-11-12). The sun's shadows on or off, softness and darkness, the time
## of day and the preset's fog stay the level's, and so does the sun's direction, but for the
## key's aim under a sheet's key-min and moon-el (owner, 2026-11-30, board item 53): the key
## light stands at least key-min degrees up while the sun is up (under about 4 degrees the
## ground's terminator guard turned all level ground to shade) and comes from a moon moon-el
## degrees up on the far side of the sky while it is down (a sun under the horizon lights no
## ground). Across the horizon it turns from one to the other through the sky, over KEY_TURN
## degrees of the true sun either side, its energy dipping at the middle, so scrubbing the time
## of day never jumps the shadows (key_rotation(), key_dip()). The tones follow the true sun's
## elevation throughout.
##
## Exact restore. take() remembers every property it is about to write, once per Environment and
## per sun, and release_env() / release_sun() put those values back. The manager releases before
## each classic write and takes again after it, so what is remembered is always the Classic state
## and leaving Painted restores it to the bit (test_painter_scene.gd).

const SKY_SHADER := "res://painter/shaders/painter_sky.gdshader"
## The sun's shadow_blur under Painted (the level's is LevelEnvironmentManager's 2.0).
const SHADOW_BLUR := 1.0
## How far the far ground's tone (the sky below the horizon) is pulled into the haze, in OKLab.
const FOOT_HAZE := 0.45
## The sky's glow toward the sun at a full-energy sun.
const GLOW_AMOUNT := 0.35
## Half the span of the true sun's elevation (degrees, either side of the horizon) over which the
## key turns from the raised sun to the moon. Under DefaultSun the sun moves 2.5 degrees an hour
## there, so the turn takes about 2.4 hours (18.8 to 21.2, 2.8 to 5.2) and leaves 18.5 (3.75 up)
## and 23 (7.5 under) where they stand.
const KEY_TURN := 3.0
## The key's energy share lost at the middle of the turn (the light overhead): the tokens dim
## through the change of light instead of standing in a noon key at twilight.
const KEY_DIP := 0.5
## Environment properties Painted writes (and restores).
const ENV_PROPS: Array[StringName] = [
	&"background_mode",
	&"background_color",
	&"sky",
	&"ambient_light_source",
	&"ambient_light_color",
	&"ambient_light_energy",
	&"tonemap_mode",
	&"tonemap_exposure",
	&"tonemap_white",
	&"glow_enabled",
	&"ssao_enabled",
	&"adjustment_enabled",
	&"fog_light_color",
]
## Sun properties Painted writes (and restores). The rotation only moves where the sheet's
## key-min or moon-el aims the key away from the level's sun (key_rotation()).
const SUN_PROPS: Array[StringName] = [
	&"light_color", &"light_energy", &"shadow_blur", &"rotation"
]

## What the last take() drew: {"sheet", "mood", "elevation", "tones"} ({} while released).
var applied: Dictionary = {}
## The published sun's weight while the key is aimed away from the level's sun (the true sun's:
## the fire's lights and the plants' ambient cut follow the real time of day), -1 otherwise.
var key_weight := -1.0

var _env: Environment = null
var _env_saved: Dictionary = {}
var _sun: DirectionalLight3D = null
var _sun_saved: Dictionary = {}
var _sky: Sky = null
var _material: ShaderMaterial = null


## Draws [param env] and [param sun] (either may be null) in [param mood] of sheet
## [param sheet_id] for a sun [param elevation] degrees above the horizon. False, touching
## nothing, when the sheet or the mood is missing.
func take(
	env: Environment, sun: DirectionalLight3D, sheet_id: String, mood: String, elevation: float
) -> bool:
	var sheet: Dictionary = PainterSheet.load_sheet(sheet_id)
	if not sheet.has(mood):
		push_warning("PainterScene: sheet '%s' has no mood '%s'" % [sheet_id, mood])
		return false
	var tones := PainterSheet.tones(sheet, mood, elevation)
	if env != null:
		if env != _env:
			release_env()
			_env = env
		if _env_saved.is_empty():
			_env_saved = _snapshot(env, ENV_PROPS)
		_apply_env(env, tones, sheet, mood, elevation)
	if sun != null:
		if sun != _sun:
			release_sun()
			_sun = sun
		if _sun_saved.is_empty():
			_sun_saved = _snapshot(sun, SUN_PROPS)
		_apply_sun(sun, tones)
		_aim_key(sun, sheet, mood, elevation, float(tones["sun-energy"]))
	applied = {"sheet": sheet_id, "mood": mood, "elevation": elevation, "tones": tones}
	return true


## Puts the Environment back as it was before the first take() since the last release.
func release_env() -> void:
	if is_instance_valid(_env) and not _env_saved.is_empty():
		_restore(_env, _env_saved)
	_env_saved = {}
	_env = null
	if _sun_saved.is_empty():
		applied = {}


## Puts the sun back as it was before the first take() since the last release.
func release_sun() -> void:
	if is_instance_valid(_sun) and not _sun_saved.is_empty():
		_restore(_sun, _sun_saved)
	_sun_saved = {}
	_sun = null
	key_weight = -1.0
	if _env_saved.is_empty():
		applied = {}


## Leaves the Painted style: the Environment and the sun as Classic left them.
func release() -> void:
	release_env()
	release_sun()


## Whether Painted holds the Environment or the sun.
func is_active() -> bool:
	return not _env_saved.is_empty() or not _sun_saved.is_empty()


## The painted sky's material (null before the first take()).
func sky_material() -> ShaderMaterial:
	return _material


func _apply_env(
	env: Environment, tones: Dictionary, sheet: Dictionary, mood: String, elevation: float
) -> void:
	var sky := _painted_sky()
	_material.set_shader_parameter(&"zenith_color", tones["sky"])
	_material.set_shader_parameter(&"horizon_color", tones["horizon"])
	_material.set_shader_parameter(&"glow_color", tones["sun"])
	_material.set_shader_parameter(&"foot_color", foot_color(sheet, mood, elevation))
	_material.set_shader_parameter(
		&"glow_amount", GLOW_AMOUNT * clampf(float(tones["sun-energy"]), 0.0, 1.0)
	)
	# The eye view's hills and clouds (drawn only while EyeSky sets eye_on), in the mood's tones.
	var backdrop := PainterBackdrop.uniforms(sheet, mood, elevation)
	for key: StringName in backdrop:
		_material.set_shader_parameter(key, backdrop[key])
	env.background_mode = Environment.BG_SKY
	env.background_color = tones["horizon"]
	if env.sky != sky:
		env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = tones["ambient"]
	env.ambient_light_energy = float(tones["ambient-energy"])
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.tonemap_white = 1.0
	env.glow_enabled = false
	env.ssao_enabled = false
	env.adjustment_enabled = false
	env.fog_light_color = tones["haze"]


func _apply_sun(sun: DirectionalLight3D, tones: Dictionary) -> void:
	sun.light_color = tones["sun"]
	sun.light_energy = float(tones["sun-energy"])
	sun.shadow_blur = SHADOW_BLUR


# The key's direction from the remembered (Classic) rotation, so a second take never stacks.
func _aim_key(
	sun: DirectionalLight3D, sheet: Dictionary, mood: String, elevation: float, energy: float
) -> void:
	var base := Vector3(_sun_saved.get(&"rotation", sun.rotation))
	var key_min := PainterSheet.number(sheet, mood, "key-min", elevation)
	var moon_el := PainterSheet.number(sheet, mood, "moon-el", elevation)
	var aimed := key_rotation(base, elevation, key_min, moon_el)
	sun.rotation = aimed
	key_weight = -1.0
	if aimed != base:
		sun.light_energy = energy * key_dip(elevation)
		var high := smoothstep(0.0, FoliageLight.SUN_HIGH, sin(deg_to_rad(maxf(elevation, 0.0))))
		key_weight = clampf(energy, 0.0, 1.0) * high


## The key light's rotation (radians, DefaultSun's frame: x is minus the elevation, y the azimuth)
## for a sun at [param rotation] standing [param elevation] degrees up, under a sheet's key-min
## and moon-el (degrees). Unchanged while both are 0 or the sun stands at key-min or higher and
## above the turn. By day the key stands at least key-min up on the sun's azimuth; by night it
## comes from the far side of the sky at moon-el (or stays the sun under the horizon when moon-el
## is 0). Within KEY_TURN degrees of the horizon it turns from the day aim to the night aim along
## the arc between them (over the zenith), by key_turn(). Pure.
static func key_rotation(
	rotation: Vector3, elevation: float, key_min: float, moon_el: float
) -> Vector3:
	if key_min <= 0.0 and moon_el <= 0.0:
		return rotation
	var day := rotation
	if elevation < key_min:
		day = Vector3(-deg_to_rad(key_min), rotation.y, rotation.z)
	var turn := key_turn(elevation)
	if turn <= 0.0:
		return day
	var night := rotation
	if moon_el > 0.0:
		night = Vector3(-deg_to_rad(moon_el), fposmod(rotation.y + PI, TAU), rotation.z)
	if turn >= 1.0:
		return night
	var to_key := _to_light(day).slerp(_to_light(night), turn)
	return Vector3(
		-asin(clampf(to_key.y, -1.0, 1.0)), fposmod(atan2(to_key.x, to_key.z), TAU), rotation.z
	)


## How far the key has turned from the day aim to the night aim (0 to 1) for a sun
## [param elevation] degrees up: 0 at KEY_TURN or higher, 1 at -KEY_TURN or lower, smooth between.
## Pure.
static func key_turn(elevation: float) -> float:
	return smoothstep(KEY_TURN, -KEY_TURN, elevation)


## The key's energy as a share of the tones' sun-energy for a sun [param elevation] degrees up:
## 1 outside the turn, 1 - KEY_DIP at its middle. Pure.
static func key_dip(elevation: float) -> float:
	return 1.0 - KEY_DIP * sin(PI * key_turn(elevation))


# The unit vector toward the light of a DirectionalLight3D at `rotation` (its basis' z).
static func _to_light(rotation: Vector3) -> Vector3:
	return Basis.from_euler(rotation).z


## The far ground's tone: the mood's ground pulled toward its haze (OKLab), what the sky shows
## below the horizon and the ground skirt fades into.
static func foot_color(sheet: Dictionary, mood: String, elevation: float) -> Color:
	var ground := PainterSheet.oklab_of(PainterSheet.tone_lch(sheet, mood, "ground", elevation))
	var haze := PainterSheet.oklab_of(PainterSheet.tone_lch(sheet, mood, "haze", elevation))
	var lab := ground.lerp(haze, FOOT_HAZE)
	var lch := Vector3(
		lab.x, Vector2(lab.y, lab.z).length(), fposmod(rad_to_deg(atan2(lab.z, lab.y)), 360.0)
	)
	return PainterSheet.color_of_lch(lch)


func _painted_sky() -> Sky:
	if _sky == null:
		_material = ShaderMaterial.new()
		_material.shader = load(SKY_SHADER) as Shader
		_material.set_meta(&"painter_sky", true)
		_sky = Sky.new()
		_sky.sky_material = _material
		_sky.radiance_size = Sky.RADIANCE_SIZE_128
	return _sky


static func _snapshot(target: Object, props: Array[StringName]) -> Dictionary:
	var out := {}
	for prop in props:
		out[prop] = target.get(prop)
	return out


static func _restore(target: Object, saved: Dictionary) -> void:
	for prop: StringName in saved:
		target.set(prop, saved[prop])
