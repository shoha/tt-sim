class_name PainterScene
extends RefCounted

## The painted look's scene host: while a level is drawn in the Painted style it owns the light of
## the level's Environment and sun, from the sheet's tones for the level's mood at the sun's
## elevation (docs/systems/painter.md). LevelEnvironmentManager owns one, through the PaintedLook it
## makes by path on first use (LevelEnvironmentManager.PAINTED_LOOK, held as PaintedLookBase), and
## drives it from its apply paths (level load, preset, sun, rendering toggles, the Settings Look
## row): events, never a per-frame poll. The start-up compiles none of the painter.
##
## The sky's eye backdrop (far hills and clouds) takes its colors from PainterBackdrop at every
## take; EyeSky switches it on at the eye and sets the map's skyline.
##
## Ownership. Painted takes the sun's color and energy, the sky (painter_sky.gdshader), the
## ambient light, the tonemap (linear, exposure 1, so sheet colors reach the screen as written),
## glow, SSAO and color adjustments (off), the fog's color (the mood's haze; whether there is
## fog stays the preset's and the weather's; a mood that sets fog-density 0 or more also sets how
## dense it is, since a preset's fog tuned for Classic, such as hell's 0.02, buries a painted board
## under its haze; one that sets fog-sky 0 or more sets how much of the sky the fog covers, since a
## fogged sky at the eye reads as one flat field of the haze), and a softer shadow filter
## (shadow_blur 1.0: at the level sun's 2.0 the soft filter detaches the shadow of a thin
## overhang by about 0.25 m, as an eave probe measured). The sun's shadows on or off, softness
## and darkness, the time of day and the preset's fog stay the level's, and so does the sun's
## direction, but for the key's aim under a sheet's key-min, key-max and moon-el: the key
## light stands at least key-min degrees up while the sun is up (under about 4 degrees the
## ground's terminator guard turns all level ground to shade), at most key-max (a realm whose sun
## keeps to the lower sky rakes all day on the sun's azimuth), and comes from a moon moon-el
## degrees up on the far side of the sky while it is down (a sun under the horizon lights no
## ground). Between them lies a blue hour (turning the key over the zenith would light the board
## from overhead at twilight and read as noon): the lit amount of the painted ground, plants, grass
## marks, buildings, yards and props (each material's key_lit) fades to 0 down to the horizon, the
## shadows fade out, the key swings half round the sky at a low height from the sun's side to the
## moon's, and the moon's lit planes and shadows fade in (key_lit(), key_rotation(), key_swing(),
## key_shadow()). Tree crowns read the key's aim alone, so through the swing their lit side
## travels round them and they always show a lit side and a shade side. A crown is round, so the
## swing moves its lit side smoothly; a flat roof or wall would cross the terminator all at once and
## pop from shade to lit, which is why the flat-faced things keep the fade. The tones follow the
## true sun's elevation throughout (the sheets' optional dusk and blue keyframes). An enclosed mood
## (PainterSheet.is_enclosed) has none of this: its key stands still at the sheet's key-el and
## key-az, its tones at that elevation, whatever the clock, and its sky is the void (the mood's sky
## tone under a soft vignette; no gradient, far ground or eye backdrop).
##
## Air. Painted lays two kinds of air over the table view with its air
## pass (PainterAir, a compositor effect after the opaque pass, so the painted water draws over it
## and keeps its blue). Valley air: a luminous glaze in the map's hollows, from the lowest ground
## (MapViewFit's range, set_ground()) up VALLEY_TOP of the ground's spread on an exponential
## height profile (valley_fog()), the lowest ground taking the sheet's valley-air-amount of the
## sheet's valley-air tone. Far darks: the darks of the far ground drawn toward the sky's hue, by
## the sheet's far-air-amount. Both follow the sun's height like every role, so the morning can
## hold a warm air in the hollow, the midday a deep blue distance and the dusk only a hint of
## either. Both key on world height or view depth, so they read from the tilted and the overhead
## view alike; the eye view's perspective camera takes neither. An authored height fog (the Sky
## card's Fog row) wins over the valley air.
##
## Exact restore. take() remembers every property it is about to write, once per Environment and
## per sun, and release_env() / release_sun() put those values back. The manager releases before
## each classic write and takes again after it, so what is remembered is always the Classic state
## and leaving Painted restores it to the bit (test_painter_scene.gd).

## The valley air's rule ("base plus relief"): the height profile has no spread fade and is at
## least AIR_MIN_DEPTH deep, so a flat map has air and its floor takes the same air before and
## after a raise; the air's strength is AIR_BASE_SHARE everywhere, rising to the full air with the
## map's dry relief (air_relief(), air_share()). A hill on a flat meadow gives at most
## RELIEF_PEAK_SHARE of the relief.

const SKY_SHADER := "res://painter/shaders/painter_sky.gdshader"
## The sun's shadow_blur under Painted (the level's is LevelEnvironmentManager's 2.0).
const SHADOW_BLUR := 1.0
## How far the far ground's tone (the sky below the horizon) is pulled into the haze, in OKLab.
const FOOT_HAZE := 0.45
## The sky's glow toward the sun at a full-energy sun.
const GLOW_AMOUNT := 0.35
## The blue hour (key_lit()), in degrees of the true sun's elevation. Under DefaultSun the sun
## moves 2.5 degrees an hour there, so the sun's light fades over half an hour (19.5 to 20 h),
## the board holds in shade for six minutes and the moon's light comes in by 20.6 h (mirrored at
## dawn, 3.4 to 4.5 h): about an hour, clear of 18.5 h (3.75 up) and 23 h (7.5 under).
const SUN_FADE := 1.25
const BLUE_HOLD := 0.25
const MOON_FADE := 1.25
## The middle of the hold (the true sun's elevation): above it the sun is up for the key's cap and
## the ground's lit amount, under it the moon's light comes in.
const KEY_SWITCH := -0.125
## The key's swing from the sun's side to the moon's (key_swing()), in degrees of the true sun's
## elevation: from 19.88 h to 20.22 h under DefaultSun (mirrored at dawn, 3.78 to 4.12 h), so the
## aim turns at most about 13.5 degrees a clock minute. It lies where key_shadow() holds the
## shadows under half their opacity (about 0.32 at either end), which the painted shaders' cast
## step (attenuation 0.3 to 0.5) draws as no shadow, so none is seen sweeping
## (test_painter_scene: under 6 degrees a 3-minute step while over half).
const SWING_FROM := 0.3
const SWING_TO := -0.55
## The lit amount by which the key's shadows are back (key_shadow()). The shadows fade with the
## ground's lit amount, so the painted cast step drops out where the lit side it darkens is already
## close to the shade.
const KEY_SHADOW := 0.4
## The key's energy share lost at the hold (what lights the tokens, which follow the energy): they
## dim through the change of light, never by more than a few hundredths a frame of a scrub.
const KEY_DIP := 0.4
## The valley air's top, as a share of the ground's spread above its lowest point.
const VALLEY_TOP := 0.4
## The ground's spread (meters) under which a raised landform gives no relief (air_relief()).
const VALLEY_MIN_SPREAD := 0.5
## The most of the air any ground takes (0.55 veils the pond's blue).
const VALLEY_MAX_AMOUNT := 0.45
## The valley air's least OKLCH chroma: a colored air, never a gray one.
const VALLEY_MIN_CHROMA := 0.03
## The air pass's far darks (PainterAir): their air's OKLCH lightness and least chroma (the sky's
## hue), the linear luminance knee and where up the screen's ground they start. Their amount is
## the sheet's far-air-amount (far_air_amount()).
const DARKS_L := 0.55
const DARKS_MIN_CHROMA := 0.09
const DARKS_KNEE := 0.22
const DARKS_FROM := 0.35
## The share of the void's colour (in linear light) the vignette takes away at the screen's
## corners: from VOID_COLOR beside the board to about sRGB (10, 8, 29) in the corners.
const VOID_VIGNETTE := 0.85
## The void beside the board: a deep indigo a step LIGHTER than the rock's ink (its top about sRGB
## (21, 20, 27), its side (13, 12, 17)), so the ink slab is the darkest shape on screen and the
## board stands out as a silhouette. The mood's sky tone (oklch 0.14) read as black, about sRGB
## (5, 5, 26), 1.03:1 against the slab's side, which left the vignette unseen.
const VOID_COLOR := Color8(40, 32, 80)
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
	&"fog_enabled",
	&"fog_light_color",
	&"fog_density",
	&"fog_height_density",
	&"fog_sky_affect",
]
## Sun properties Painted writes (and restores). The rotation only moves where the sheet's
## key-min or moon-el aims the key away from the level's sun (key_rotation()), and the shadow
## opacity only fades through the blue hour (key_shadow()).
const SUN_PROPS: Array[StringName] = [
	&"light_color", &"light_energy", &"shadow_blur", &"rotation", &"shadow_opacity"
]

## How long the valley air takes to follow an edit's new ground range (set_ground(), eased).
const GROUND_EASE_S := 0.8
## The valley air's relief (air_relief()): the typical dry ground's depth
## above the lowest dry ground (meters) at which the air starts and at which it is full, and the
## share a raised landform alone gives, full at a spread of RELIEF_PEAK_FULL meters (0.3: a 6.5 m
## hill on a flat meadow warms it visibly but gently).
const RELIEF_DEPTH_FROM := 0.15
const RELIEF_DEPTH_FULL := 0.75
const RELIEF_PEAK_SHARE := 0.3
const RELIEF_PEAK_FULL := 12.0
## The valley air's least profile depth (meters) and its share of the strength without relief.
const AIR_MIN_DEPTH := 1.75
const AIR_BASE_SHARE := 0.5
## Global shader uniforms publishing the active mood's shade/lit tones to matte miniature shaders
## (project.godot [shader_globals]).
const TOKEN_SHADE_GLOBAL := &"painted_token_shade"
const TOKEN_LIT_GLOBAL := &"painted_token_lit"
const TOKEN_TONE_GLOBAL := &"painted_token_tone"
const DEFAULT_TOKEN_SHADE := Vector4(0.32, 0.36, 0.72, 0.48)
const DEFAULT_TOKEN_LIT := Vector4(1.06, 1.0, 0.84, 0.22)
const DEFAULT_TOKEN_TONE := Vector4(0.48, 1.0, 1.0, 0.0)
## Drifting soft cloud shadow global uniform (`scale, strength, drift_x, drift_z`).
const CLOUD_SHADOW_GLOBAL := &"cloud_shadow"
const CLOUD_SHADOW_SCALE := 0.026
const CLOUD_DRIFT_MPS := 1.4
const DEFAULT_CLOUD_SHADOW := Vector4(CLOUD_SHADOW_SCALE, 0.0, 0.0, 0.0)

## Mirrors the last painted_token_* globals pushed to RenderingServer (readable in headless tests).
static var published_token_tones: Dictionary = {
	TOKEN_SHADE_GLOBAL: DEFAULT_TOKEN_SHADE,
	TOKEN_LIT_GLOBAL: DEFAULT_TOKEN_LIT,
	TOKEN_TONE_GLOBAL: DEFAULT_TOKEN_TONE,
}
## Mirrors the last cloud_shadow global pushed to RenderingServer (readable in headless tests).
static var published_cloud_shadow: Vector4 = DEFAULT_CLOUD_SHADOW

## What the last take() drew: {"sheet", "mood", "elevation", "tones"} ({} while released).
var applied: Dictionary = {}
## The map's ground height range (lowest, highest; world meters) the valley air settles in.
var ground := Vector2.ZERO
## The map's world bounds (passed to PainterAir for perspective radial reach).
var map_bounds := AABB()
## The valley air's relief (0 to 1, air_relief()) its strength takes, eased with the ground.
var relief := 1.0
## The published sun's weight while the key is aimed away from the level's sun (the true sun's:
## the fire's lights and the plants' ambient cut follow the real time of day), -1 otherwise.
var key_weight := -1.0
## The air pass (null until the valley air first draws); LevelEnvironmentManager puts it in the
## WorldEnvironment's compositor.
var air: PainterAir = null

var _env: Environment = null
var _env_saved: Dictionary = {}
var _sun: DirectionalLight3D = null
var _sun_saved: Dictionary = {}
var _sky: Sky = null
var _material: ShaderMaterial = null
var _sky_style: String = RenderStyle.DEFAULT_SKY_STYLE
var _weather: Dictionary = {}
var _base_cloud_cover: float = 0.55
## An eased set_ground()'s tween (null when none).
var _ease: Tween = null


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
	var true_elevation := elevation
	elevation = PainterSheet.clock_elevation(sheet, mood, elevation)
	var tones := PainterSheet.tones(sheet, mood, elevation)
	if sun != null:
		if sun != _sun:
			release_sun()
			_sun = sun
		if _sun_saved.is_empty():
			_sun_saved = _snapshot(sun, SUN_PROPS)
	if env != null:
		if env != _env:
			release_env()
			_env = env
		if _env_saved.is_empty():
			_env_saved = _snapshot(env, ENV_PROPS)
		_apply_env(env, tones, sheet, mood, elevation, true_elevation)
	if sun != null:
		_apply_sun(sun, tones)
		_aim_key(sun, sheet, mood, elevation, float(tones["sun-energy"]))
		sync_shadow_bounds(map_bounds)
	PainterFireTint.apply(tones)
	_apply_token_tones(sheet, mood, elevation, tones)
	applied = {"sheet": sheet_id, "mood": mood, "elevation": elevation, "tones": tones}
	return true


## Puts the Environment back as it was before the first take() since the last release.
func release_env() -> void:
	if air != null:
		air.share = 0.0
		air.darks = 0.0
		air.cloud_strength = 0.0
		air.sync_globals()
	clear_cloud_shadow()
	if is_instance_valid(_env) and not _env_saved.is_empty():
		_restore(_env, _env_saved)
	_env_saved = {}
	_env = null
	if _sun_saved.is_empty():
		applied = {}
		PainterFireTint.clear()
		_clear_token_tones()


## Puts the sun back as it was before the first take() since the last release.
func release_sun() -> void:
	if is_instance_valid(_sun):
		ShadowCascades.clear_tactical_map(_sun)
		if not _sun_saved.is_empty():
			_restore(_sun, _sun_saved)
	_sun_saved = {}
	_sun = null
	key_weight = -1.0
	if _env_saved.is_empty():
		applied = {}
		PainterFireTint.clear()
		_clear_token_tones()


## Updates [member map_bounds] and publishes the world horizontal extent onto the active sun light
## so ShadowCascades can engage single-cascade orthographic shadows on large maps (>= 250 m).
func sync_shadow_bounds(bounds: AABB) -> void:
	if bounds.size.x > 0.0:
		map_bounds = bounds
	if is_instance_valid(_sun):
		var ext := maxf(map_bounds.size.x, map_bounds.size.z)
		ShadowCascades.mark_tactical_map(_sun, ext)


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


## Updates the active multi-style procedural skybox preset (`painted`, `illustrated`, `realistic`,
## `dark_fantasy`) and pushes its 7-uniform profile immediately when the sky material exists.
func set_sky_style(style_id: String) -> void:
	_sky_style = style_id if RenderStyle.is_sky_style(style_id) else RenderStyle.DEFAULT_SKY_STYLE
	if _material != null:
		_apply_sky_style_uniforms()


## Updates weather reactivity on the painted sky (rain, snow, wind -> effective cloud cover and
## storm optical-depth darkness) immediately when the sky material exists.
func set_weather(weather: Dictionary) -> void:
	_weather = weather.duplicate()
	if _material != null:
		_apply_weather_uniforms()


## Unclamped unit vector toward the true astronomical sun (DefaultSun frame, bypassing key-min).
static func sky_sun_direction(elevation_deg: float, azimuth_deg: float) -> Vector3:
	var rot := Vector3(-deg_to_rad(elevation_deg), deg_to_rad(azimuth_deg), 0.0)
	return Basis.from_euler(rot).z.normalized()


## Unit vector toward the moon on the opposite azimuth, rising smoothly as the sun sinks.
static func sky_moon_direction(elevation_deg: float, azimuth_deg: float) -> Vector3:
	var moon_el := clampf(-elevation_deg * 2.2 + 16.0, -30.0, 48.0)
	var moon_az := fposmod(azimuth_deg + 180.0, 360.0)
	return sky_sun_direction(moon_el, moon_az)


## Effective cloud coverage and storm darkness for [param base_cover] under [param weather].
## Returns exact base_cover and 0.0 storm darkness when rain, snow and wind are all 0. Pure.
static func weather_cloud_params(base_cover: float, weather: Dictionary) -> Dictionary:
	var rain := clampf(float(weather.get("rain_intensity", 0.0)), 0.0, 1.0)
	var snow := clampf(float(weather.get("snow_intensity", 0.0)), 0.0, 1.0)
	var wind := clampf(float(weather.get("wind_intensity", 0.0)), 0.0, 1.0)
	return {
		"effective_cloud_cover":
		clampf(base_cover + 0.45 * maxf(rain, snow) + 0.15 * wind, 0.0, 0.98),
		"cloud_storm_darkness": clampf(0.65 * rain + 0.30 * snow, 0.0, 0.85),
	}


func _apply_env(
	env: Environment,
	tones: Dictionary,
	sheet: Dictionary,
	mood: String,
	elevation: float,
	true_elevation: float = elevation
) -> void:
	var sky := _painted_sky()
	_material.set_shader_parameter(&"zenith_color", tones["sky"])
	_material.set_shader_parameter(&"horizon_color", tones["horizon"])
	_material.set_shader_parameter(&"glow_color", tones["sun"])
	_material.set_shader_parameter(&"foot_color", foot_color(sheet, mood, elevation))
	_material.set_shader_parameter(
		&"glow_amount", GLOW_AMOUNT * clampf(float(tones["sun-energy"]), 0.0, 1.0)
	)
	_apply_celestial_directions(sheet, mood, elevation, true_elevation)
	# The eye view's hills and clouds (drawn only while EyeSky sets eye_on), in the mood's tones.
	var backdrop := PainterBackdrop.uniforms(sheet, mood, elevation)
	for key: StringName in backdrop:
		_material.set_shader_parameter(key, backdrop[key])
	_base_cloud_cover = float(backdrop.get(&"cloud_cover", 0.55))
	_apply_weather_uniforms()
	_apply_sky_style_uniforms()
	# An enclosed place stands in a void (painter_sky.gdshader): VOID_COLOR, a step lighter than
	# the rock's ink, under a soft vignette, with no sky, far ground or backdrop.
	var enclosed := PainterSheet.is_enclosed(sheet, mood)
	_material.set_shader_parameter(&"void_on", 1.0 if enclosed else 0.0)
	_material.set_shader_parameter(&"void_color", VOID_COLOR)
	_material.set_shader_parameter(&"void_vignette", VOID_VIGNETTE)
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
	if float(tones["fog-density"]) >= 0.0:
		env.fog_density = float(tones["fog-density"])
	if float(tones["fog-sky"]) >= 0.0:
		env.fog_sky_affect = clampf(float(tones["fog-sky"]), 0.0, 1.0)
	if enclosed:
		env.fog_enabled = false
		env.fog_height_density = 0.0
	_apply_valley(env, sheet, mood, elevation, tones["haze"])


## Remembers the map's ground range [param span] (lowest, highest; world meters) for the valley
## air (MapViewFit.refit through LevelEnvironmentManager.set_valley_ground) and redraws the valley
## air while Painted holds the Environment with its own sky on (not over the eye view's): at once,
## or with [param eased] (an edit that moved the range) over GROUND_EASE_S. The air's height
## profile, its share and the far darks' middle all hang on the range, so a carve below the lowest
## ground (a map's first river or fall) would re-tone the whole view in one frame. [param relief_to]
## is the map's relief (air_relief()), eased with the range.
func set_ground(span: Vector2, eased := false, relief_to := 1.0) -> void:
	if _ease != null and _ease.is_valid():
		_ease.kill()
	_ease = null
	if ground.is_equal_approx(span) and is_equal_approx(relief, relief_to):
		return
	var tree := Engine.get_main_loop() as SceneTree
	var to := Vector3(span.x, span.y, relief_to)
	if not eased or not _drawn() or tree == null:
		_draw_air(to)
		return
	_ease = tree.create_tween()
	_ease.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_ease.tween_method(_draw_air, Vector3(ground.x, ground.y, relief), to, GROUND_EASE_S)


# An eased set_ground()'s every step: the ground range (x, y) and the relief (z).
func _draw_air(to: Vector3) -> void:
	relief = to.z
	_draw_ground(Vector2(to.x, to.y))


## The share of the valley air's strength (0 to 1) a map takes whose typical (median) dry ground
## sits [param depth] meters above its lowest dry ground (carved beds and their shoulders left out)
## and whose ground spreads [param spread] meters above that floor: a valley (the typical ground
## well above the floor) takes the full air; a flat meadow, a painted river in it or not, beside a
## raised landform only up to RELIEF_PEAK_SHARE, more the higher it rises (one raised hill must
## not re-tone the whole flat meadow). Pure.
static func air_relief(depth: float, spread: float) -> float:
	var typical := smoothstep(RELIEF_DEPTH_FROM, RELIEF_DEPTH_FULL, depth)
	var peak := RELIEF_PEAK_SHARE * smoothstep(VALLEY_MIN_SPREAD, RELIEF_PEAK_FULL, spread)
	return maxf(typical, peak)


## The relief (air_relief()) of a map whose air spans [param span] (world; lowest, highest) and
## whose typical dry ground sits [param dry_depth] meters above its lowest (MapViewFit.dry_depth):
## 1 (the full air) when there is no measure (below 0: a map without a ground grid). Pure.
static func relief_of(span: Vector2, dry_depth: float) -> float:
	return 1.0 if dry_depth < 0.0 else air_relief(dry_depth, span.y - span.x)


## True while an eased set_ground() is still on its way. Read by tests.
func easing_ground() -> bool:
	return _ease != null and _ease.is_valid() and _ease.is_running()


# True while the valley air is Painted's own to redraw (see set_ground()).
func _drawn() -> bool:
	return (
		is_instance_valid(_env)
		and not _env_saved.is_empty()
		and not applied.is_empty()
		and _env.sky == _sky
	)


# The valley air redrawn over ground range [param span] (an eased set_ground()'s every step).
func _draw_ground(span: Vector2) -> void:
	ground = span
	if not _drawn():
		return
	var sheet: Dictionary = PainterSheet.load_sheet(String(applied["sheet"]))
	var mood := String(applied["mood"])
	var elevation := float(applied["elevation"])
	_apply_valley(_env, sheet, mood, elevation, PainterSheet.tone(sheet, mood, "haze", elevation))


# The fog's color (the mood's haze over the level's own fog) and the air pass's terms.
func _apply_valley(
	env: Environment, sheet: Dictionary, mood: String, elevation: float, haze: Color
) -> void:
	env.fog_light_color = haze
	var amount := valley_air_amount(sheet, mood, elevation)
	var authored := not is_zero_approx(env.fog_height_density)
	var fog := Vector2.ZERO if authored else valley_fog(amount, ground)
	_apply_air(sheet, mood, elevation, fog)
	if air != null:
		air.relief = air_share(relief)


## The share of the valley air's strength (0 to 1) a map of relief [param map_relief] (air_relief())
## takes: AIR_BASE_SHARE everywhere, rising to the full air with the relief. Pure.
static func air_share(map_relief: float) -> float:
	return lerpf(AIR_BASE_SHARE, 1.0, map_relief)


# The air pass (PainterAir): the valley air on the height profile [param fog] (valley_fog();
# Vector2.ZERO: none) in the sheet's valley-air tone, and the far darks toward the sky's hue by the
# sheet's far-air-amount. The painted water draws after the pass, so it takes none of either.
func _apply_air(sheet: Dictionary, mood: String, elevation: float, fog: Vector2) -> void:
	if air == null:
		air = PainterAir.new()
	air.air = lab_of_lch(PainterSheet.lch_of_color(valley_air_color(sheet, mood, elevation)))
	air.top = fog.x
	air.falloff = fog.y
	air.share = 1.0 - exp(-(fog.x - ground.x) * fog.y) if fog.y > 0.0 else 0.0
	var sky := PainterSheet.lch_of_color(PainterSheet.tone(sheet, mood, "sky", elevation))
	air.dark = lab_of_lch(Vector3(DARKS_L, maxf(sky.y, DARKS_MIN_CHROMA), sky.z))
	air.darks = far_air_amount(sheet, mood, elevation)
	air.haze = lab_of_lch(
		PainterSheet.lch_of_color(PainterSheet.tone(sheet, mood, "haze", elevation))
	)
	air.sun_scatter = (
		0.0
		if PainterSheet.is_enclosed(sheet, mood)
		else clampf(float(PainterSheet.number(sheet, mood, "sun-energy", elevation)), 0.0, 1.0)
	)
	air.knee = DARKS_KNEE
	air.far_from = DARKS_FROM
	air.ground_mid = (ground.x + ground.y) * 0.5
	air.map_bounds = map_bounds
	air.cloud_strength = cloud_shadow_strength(sheet, mood, elevation)
	publish_cloud_shadow(air.cloud_strength)


## Soft cloud shadow strength (0..0.18) from `PainterBackdrop`'s cloud cover and daylight sun
## elevation; 0 for enclosed, held (editing), and night moods. Pure.
static func cloud_shadow_strength(sheet: Dictionary, mood: String, elevation: float) -> float:
	if sheet.is_empty() or not sheet.has(mood) or PainterSheet.is_still(sheet, mood):
		return 0.0
	var day := smoothstep(2.0, 12.0, elevation)
	if day <= 0.0:
		return 0.0
	var cover := float(PainterBackdrop.uniforms(sheet, mood, elevation).get(&"cloud_cover", 0.5))
	var share := clampf((cover - 0.35) / 0.55, 0.0, 1.0)
	return clampf(lerpf(0.08, 0.18, share) * day, 0.0, 0.18)


## Active deterministic clock (seconds) for cloud shadow drift: honors `PainterLife.clock_override`
## first, then `Wind.clock()` (which honors `Wind.set_clock_override` in steady render jobs).
static func cloud_shadow_clock() -> float:
	if PainterLife.clock_override >= 0.0:
		return PainterLife.clock_override
	if Wind != null:
		return Wind.clock()
	return 0.0


## Computes the `cloud_shadow` global uniform `(scale, strength, drift_x, drift_z)` for the given
## `strength`, `clock_s`, horizontal wind direction, and motion scale. Pure.
static func cloud_shadow_vector(
	strength: float, clock_s: float, wind_dir_xz: Vector2 = Vector2(0.8, 0.6), motion: float = 1.0
) -> Vector4:
	if strength <= 0.001:
		return DEFAULT_CLOUD_SHADOW
	var dir := (
		wind_dir_xz.normalized() if wind_dir_xz.length_squared() > 1e-6 else Vector2(0.8, 0.6)
	)
	var t := fposmod(clock_s, PainterLife.CLOCK_WRAP)
	var dist := t * CLOUD_DRIFT_MPS * clampf(motion, 0.0, 1.0) * CLOUD_SHADOW_SCALE
	return Vector4(CLOUD_SHADOW_SCALE, clampf(strength, 0.0, 0.25), dir.x * dist, dir.y * dist)


## Publishes `cloud_shadow` using the active deterministic clock and wind direction.
static func publish_cloud_shadow(strength: float) -> Vector4:
	var dir := Vector2(0.8, 0.6)
	var motion := 1.0
	if Wind != null:
		dir = Vector2(cos(Wind.state.dir_angle), sin(Wind.state.dir_angle))
		motion = Wind.motion_scale()
	var vec := cloud_shadow_vector(strength, cloud_shadow_clock(), dir, motion)
	published_cloud_shadow = vec
	RenderingServer.global_shader_parameter_set(CLOUD_SHADOW_GLOBAL, vec)
	return vec


## Clears `cloud_shadow` back to inactive (on Painted release or test teardown).
static func clear_cloud_shadow() -> void:
	published_cloud_shadow = DEFAULT_CLOUD_SHADOW
	RenderingServer.global_shader_parameter_set(CLOUD_SHADOW_GLOBAL, DEFAULT_CLOUD_SHADOW)


## OKLab (L, a, b) of the OKLCH color [param lch] (hue in degrees). Pure.
static func lab_of_lch(lch: Vector3) -> Vector3:
	var rad := deg_to_rad(lch.z)
	return Vector3(lch.x, lch.y * cos(rad), lch.y * sin(rad))


## The far darks' amount (the sheet's far-air-amount, 0 to 1) for [param mood] of [param sheet] at
## a sun [param elevation] degrees up: strong where it reads as depth, a hint at dusk. Pure.
static func far_air_amount(sheet: Dictionary, mood: String, elevation: float) -> float:
	return clampf(PainterSheet.number(sheet, mood, "far-air-amount", elevation), 0.0, 1.0)


## The valley air's tone for [param mood] of [param sheet] at a sun [param elevation] degrees up:
## the sheet's valley-air role, held at VALLEY_MIN_CHROMA or more so it is never a gray. Pure.
static func valley_air_color(sheet: Dictionary, mood: String, elevation: float) -> Color:
	var lch := PainterSheet.tone_lch(sheet, mood, "valley-air", elevation)
	lch.y = maxf(lch.y, VALLEY_MIN_CHROMA)
	return PainterSheet.color_of_lch(lch)


## The share of the valley air the lowest ground takes (the sheet's valley-air-amount, 0 to
## VALLEY_MAX_AMOUNT) for [param mood] of [param sheet] at a sun [param elevation] degrees up. Pure.
static func valley_air_amount(sheet: Dictionary, mood: String, elevation: float) -> float:
	var amount := PainterSheet.number(sheet, mood, "valley-air-amount", elevation)
	return clampf(amount, 0.0, VALLEY_MAX_AMOUNT)


## Godot's height fog for a valley air of [param amount] over a ground spanning [param span]
## (lowest, highest): Vector2(fog_height, fog_height_density), so the fog's amount is [param amount]
## at the lowest ground and 0 at VALLEY_TOP of the spread (at least AIR_MIN_DEPTH deep, so a flat
## map's floor takes the same air before and after a raise). Vector2.ZERO for no valley air. Pure.
static func valley_fog(amount: float, span: Vector2) -> Vector2:
	var spread := span.y - span.x
	var share := clampf(amount, 0.0, VALLEY_MAX_AMOUNT)
	if share <= 0.001:
		return Vector2.ZERO
	var depth := maxf(spread * VALLEY_TOP, AIR_MIN_DEPTH)
	return Vector2(span.x + depth, -log(1.0 - share) / depth)


func _apply_sun(sun: DirectionalLight3D, tones: Dictionary) -> void:
	sun.light_color = tones["sun"]
	sun.light_energy = float(tones["sun-energy"])
	sun.shadow_blur = SHADOW_BLUR


# The key's direction from the remembered (Classic) rotation, so a second take never stacks, and
# through the blue hour its energy and its shadows faded with the ground's lit amount. An enclosed
# or held mood's key stands still at its key-el and key-az whatever the clock; an enclosed one
# publishes no sun (weight 0), so the fire's lights burn as at night. The shadows take the sheet's
# cast-shadow share of the level's darkness.
func _aim_key(
	sun: DirectionalLight3D, sheet: Dictionary, mood: String, elevation: float, energy: float
) -> void:
	var cast := clampf(PainterSheet.number(sheet, mood, "cast-shadow", elevation), 0.0, 1.0)
	var opacity := float(_sun_saved.get(&"shadow_opacity", sun.shadow_opacity)) * cast
	if PainterSheet.is_still(sheet, mood):
		sun.rotation = Vector3(
			-deg_to_rad(PainterSheet.number(sheet, mood, "key-el", elevation)),
			deg_to_rad(PainterSheet.number(sheet, mood, "key-az", elevation)),
			0.0
		)
		sun.shadow_opacity = opacity
		# A held mood's key is a daylight sun; an enclosed one's publishes none.
		key_weight = 0.0 if PainterSheet.is_enclosed(sheet, mood) else clampf(energy, 0.0, 1.0)
		return
	var base := Vector3(_sun_saved.get(&"rotation", sun.rotation))
	var key_min := PainterSheet.number(sheet, mood, "key-min", elevation)
	var moon_el := PainterSheet.number(sheet, mood, "moon-el", elevation)
	var key_max := PainterSheet.number(sheet, mood, "key-max", elevation)
	sun.rotation = key_rotation(base, elevation, key_min, moon_el, key_max)
	key_weight = -1.0
	if key_min <= 0.0 and moon_el <= 0.0:
		sun.shadow_opacity = opacity
		return
	var lit := key_lit(elevation)
	sun.light_energy = energy * (1.0 - KEY_DIP * (1.0 - lit))
	sun.shadow_opacity = opacity * key_shadow(lit)
	var high := smoothstep(0.0, FoliageLight.SUN_HIGH, sin(deg_to_rad(maxf(elevation, 0.0))))
	key_weight = clampf(energy, 0.0, 1.0) * high


## The key light's rotation (radians, DefaultSun's frame: x is minus the elevation, y the azimuth)
## for a sun at [param rotation] standing [param elevation] degrees up, under a sheet's key-min
## and moon-el (degrees), and at most [param key_max] degrees up. Unchanged while key-min and
## moon-el are 0 or the sun stands between key-min and key-max. While the sun is up (above
## KEY_SWITCH) the key stands between key-min and key-max on the sun's azimuth; under it the key
## comes from the far side of the sky at moon-el (or stays the sun under the horizon when moon-el
## is 0). With a moon, the key swings between the two through the blue hour (key_swing()): its
## azimuth turns half round, continuing the sun's way across the sky, while its height goes from
## the sun's side to moon-el, so the lit side of every crown travels round it and never flips
## (roofs, yards and props show their shade tone there: key_lit()). Pure.
static func key_rotation(
	rotation: Vector3, elevation: float, key_min: float, moon_el: float, key_max: float = 90.0
) -> Vector3:
	if elevation >= KEY_SWITCH and elevation > key_max:
		return Vector3(-deg_to_rad(key_max), rotation.y, rotation.z)
	if key_min <= 0.0 and moon_el <= 0.0:
		return rotation
	var sun_side := rotation
	if elevation < key_min:
		sun_side = Vector3(-deg_to_rad(key_min), rotation.y, rotation.z)
	if moon_el <= 0.0:
		return rotation if elevation < KEY_SWITCH else sun_side
	var t := key_swing(elevation)
	if t <= 0.0:
		return sun_side
	var height := lerpf(-sun_side.x, deg_to_rad(moon_el), t)
	return Vector3(-height, fposmod(rotation.y + PI * t, TAU), rotation.z)


## How far the key has swung from the sun's side (0) to the moon's (1) for a sun [param elevation]
## degrees up: 0 above SWING_FROM, 1 under SWING_TO, eased between. Pure.
static func key_swing(elevation: float) -> float:
	return smoothstep(SWING_FROM, SWING_TO, elevation)


## The share of the level's shadow opacity the key keeps at a lit amount [param lit] (key_lit()):
## gone at 0 and full by KEY_SHADOW, so the shadows other surfaces read from the map (water, trees,
## props) are under half opacity through the key's swing. Pure.
static func key_shadow(lit: float) -> float:
	return smoothstep(0.0, KEY_SHADOW, lit)


## How much of the key's light the painted ground, plants, grass marks, buildings, yards and props
## show (0 to 1; tree crowns do not read it) for a sun
## [param elevation] degrees up: 1 by day and night, falling to 0 over SUN_FADE degrees down to
## the horizon, held at 0 for BLUE_HOLD degrees under it (KEY_SWITCH at its middle) and rising to
## 1 over MOON_FADE degrees as the moon's light comes in. Pure.
static func key_lit(elevation: float) -> float:
	if elevation >= KEY_SWITCH:
		return smoothstep(0.0, SUN_FADE, elevation)
	return smoothstep(-BLUE_HOLD, -BLUE_HOLD - MOON_FADE, elevation)


## key_lit() for a mood of a sheet that aims the key (moon-el or key-min set), 1 otherwise: a sheet
## without them keeps the level's sun and so has no blue hour. Pure.
static func key_lit_in(sheet: Dictionary, mood: String, elevation: float) -> float:
	var aims := PainterSheet.number(sheet, mood, "moon-el", elevation) > 0.0
	if not aims and PainterSheet.number(sheet, mood, "key-min", elevation) <= 0.0:
		return 1.0
	return key_lit(elevation)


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


func _apply_celestial_directions(
	sheet: Dictionary, mood: String, elevation: float, true_elevation: float
) -> void:
	var sun_el := true_elevation
	var sun_az := 135.0
	if PainterSheet.is_still(sheet, mood):
		sun_el = PainterSheet.number(sheet, mood, "key-el", elevation)
		sun_az = PainterSheet.number(sheet, mood, "key-az", elevation)
	elif is_instance_valid(_sun) and _sun.visible and not _sun_saved.is_empty():
		sun_az = rad_to_deg(Vector3(_sun_saved[&"rotation"]).y)
	_material.set_shader_parameter(&"sky_sun_dir", sky_sun_direction(sun_el, sun_az))
	_material.set_shader_parameter(&"sky_moon_dir", sky_moon_direction(sun_el, sun_az))
	_material.set_shader_parameter(&"sky_sun_valid", 1.0)


func _apply_weather_uniforms() -> void:
	var params := weather_cloud_params(_base_cloud_cover, _weather)
	_material.set_shader_parameter(&"cloud_cover", float(params["effective_cloud_cover"]))
	_material.set_shader_parameter(&"cloud_storm_darkness", float(params["cloud_storm_darkness"]))


func _apply_sky_style_uniforms() -> void:
	var profile := RenderStyle.sky_style_uniforms(_sky_style)
	for key: StringName in profile:
		_material.set_shader_parameter(key, profile[key])


func _painted_sky() -> Sky:
	if _sky == null:
		_material = ShaderMaterial.new()
		_material.shader = load(SKY_SHADER) as Shader
		_material.set_meta(EyeSky.PAINTED_LOOK_SKY_META, true)
		_material.set_shader_parameter(&"cloud_noise_lut", SkyNoiseLut.texture())
		_sky = Sky.new()
		_sky.sky_material = _material
		_sky.process_mode = Sky.PROCESS_MODE_INCREMENTAL
		_sky.radiance_size = Sky.RADIANCE_SIZE_128
	return _sky


## Linear shade tint (rgb + pull in a), lit tint (rgb + lift in a), and tone tuple
## (shade_floor, key_lit, cast_scale, active) for matte miniature shaders under `mood` at
## `elevation`. Pure.
static func token_tone_values(
	sheet: Dictionary, mood: String, elevation: float, tones: Dictionary
) -> Dictionary:
	var shade_hue := PainterSheet.number(sheet, mood, "shade-hue", elevation)
	var shade_pull := PainterSheet.number(sheet, mood, "shade-pull", elevation)
	var shade_depth := PainterSheet.number(sheet, mood, "shade-depth", elevation)
	var lit_hue := PainterSheet.number(sheet, mood, "lit-hue", elevation)
	var lit_pull := PainterSheet.number(sheet, mood, "lit-pull", elevation)
	var lit_lift := PainterSheet.number(sheet, mood, "lit-lift", elevation)
	var sun_lch := PainterSheet.lch_of_color(tones.get("sun", Color.WHITE) as Color)
	var amb_lin := (tones.get("ambient", Color.WHITE) as Color).srgb_to_linear()

	var sh_c := (
		PainterSheet
		. color_of_lch(Vector3(0.70, minf(0.115, 0.06 + 0.055 * shade_pull), shade_hue))
		. srgb_to_linear()
	)
	var amb_lum := maxf(0.2126 * amb_lin.r + 0.7152 * amb_lin.g + 0.0722 * amb_lin.b, 1e-4)
	var amb_n := Vector3(
		minf(1.2, 0.52 * amb_lin.r / amb_lum),
		minf(1.2, 0.52 * amb_lin.g / amb_lum),
		minf(1.2, 0.52 * amb_lin.b / amb_lum)
	)
	var sh_rgb := Vector3(sh_c.r, sh_c.g, sh_c.b).lerp(amb_n, 0.32)
	var pull := clampf(0.34 + 0.20 * shade_pull + 0.40 * maxf(0.0, 0.66 - shade_depth), 0.32, 0.66)

	var sun_c := (
		PainterSheet
		. color_of_lch(Vector3(0.94, minf(sun_lch.y * 0.62, 0.075), sun_lch.z))
		. srgb_to_linear()
	)
	var lh_c := (
		PainterSheet
		. color_of_lch(Vector3(0.94, minf(lit_pull * maxf(lit_lift, 0.04) * 0.35, 0.060), lit_hue))
		. srgb_to_linear()
	)
	var lit_raw := Vector3(sun_c.r, sun_c.g, sun_c.b).lerp(Vector3(lh_c.r, lh_c.g, lh_c.b), 0.38)
	var lit_lum := maxf(0.2126 * lit_raw.x + 0.7152 * lit_raw.y + 0.0722 * lit_raw.z, 1e-4)
	var lit_rgb := Vector3(
		minf(1.24, lit_raw.x / lit_lum),
		minf(1.24, lit_raw.y / lit_lum),
		minf(1.24, lit_raw.z / lit_lum)
	)
	var lift := clampf(lit_lift * 0.95 + sun_lch.y * 0.85, 0.08, 0.32)
	var shade_floor := clampf(shade_depth * shade_depth * 1.08 + 0.01, 0.42, 0.78)
	var cast_scale := clampf(PainterSheet.number(sheet, mood, "cast-shadow", elevation), 0.0, 1.0)
	return {
		TOKEN_SHADE_GLOBAL: Vector4(sh_rgb.x, sh_rgb.y, sh_rgb.z, pull),
		TOKEN_LIT_GLOBAL: Vector4(lit_rgb.x, lit_rgb.y, lit_rgb.z, lift),
		TOKEN_TONE_GLOBAL:
		Vector4(shade_floor, key_lit_in(sheet, mood, elevation), cast_scale, 1.0),
	}


static func _apply_token_tones(
	sheet: Dictionary, mood: String, elevation: float, tones: Dictionary
) -> void:
	var out := token_tone_values(sheet, mood, elevation, tones)
	for name: StringName in out:
		published_token_tones[name] = out[name]
		RenderingServer.global_shader_parameter_set(name, out[name])


static func _clear_token_tones() -> void:
	var defaults := {
		TOKEN_SHADE_GLOBAL: DEFAULT_TOKEN_SHADE,
		TOKEN_LIT_GLOBAL: DEFAULT_TOKEN_LIT,
		TOKEN_TONE_GLOBAL: DEFAULT_TOKEN_TONE,
	}
	for name: StringName in defaults:
		published_token_tones[name] = defaults[name]
		RenderingServer.global_shader_parameter_set(name, defaults[name])


static func _snapshot(target: Object, props: Array[StringName]) -> Dictionary:
	var out := {}
	for prop in props:
		out[prop] = target.get(prop)
	return out


static func _restore(target: Object, saved: Dictionary) -> void:
	for prop: StringName in saved:
		target.set(prop, saved[prop])
