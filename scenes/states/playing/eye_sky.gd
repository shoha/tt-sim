class_name EyeSky
extends RefCounted

## The eye view's painted sky backdrop (painter_sky.gdshader, marked with PAINTED_LOOK_SKY_META).
## While the eye view is active, EyeSky switches the painted sky's eye backdrop on (`eye_on`),
## feeds it the map's skyline silhouette numbers from StreetSkyLook and the map's seed, and caps
## the environment's `fog_sky_affect` at PAINTER_SKY_FOG so hills and clouds stay legible through
## preset fog. Leaving the eye switches `eye_on` back off and restores `fog_sky_affect`.
## No painter script is named here: this file is in the start-up graph (test_boot_graph.gd).

## The meta the painted look marks its sky material with (painter_sky() and SkirtBackdrop read it;
## the look's scene host sets it).
const PAINTED_LOOK_SKY_META := &"painter_sky"
## The painted sky's hills scale the biome's ridge height by this.
const PAINTER_HILL_SCALE := 1.0
## The most the fog may cover the painted sky at the eye (Environment.fog_sky_affect).
const PAINTER_SKY_FOG := 0.5

## Dominant biome id of the map and its seed (set at map load; "" and 0 for none).
var biome: String = ""
var map_seed: int = 0
## Retained for EyeGlide / EyeView compatibility (0 at the eye).
var fog_offset: float = 0.0
var reach: float = 0.0

## The painted look's sky material while its eye backdrop is on (null otherwise), and the skyline
## key (biome and seed) last written to it.
var _painter: ShaderMaterial = null
var _painter_key: String = ""
## The Environment whose fog_sky_affect the painted branch capped, and the value it had.
var _painter_env: Environment = null
var _painter_sky_fog: float = 1.0


func is_active() -> bool:
	return _painter != null


## The painted sky material while its eye backdrop is active (null otherwise).
func material() -> ShaderMaterial:
	return _painter


## Sets the map's dominant biome id and seed (a new look takes effect on the next sync).
func set_map(biome_id: String, seed_value: int) -> void:
	biome = biome_id
	map_seed = seed_value


## Switches the painted sky's eye backdrop on and keeps its skyline and sky-fog cap in sync.
func sync(env: Environment, _to_sun: Vector3) -> void:
	if env == null:
		return
	var painter := painter_sky(env)
	if painter != null:
		_sync_painter(env, painter)
		return
	_leave_painter()


## Switches the painted sky's eye backdrop off and restores fog_sky_affect. Safe when inactive.
func leave() -> void:
	fog_offset = 0.0
	_leave_painter()


## The painted look's sky material on `env` (marked with PAINTED_LOOK_SKY_META), or null.
static func painter_sky(env: Environment) -> ShaderMaterial:
	if env == null or env.background_mode != Environment.BG_SKY or env.sky == null:
		return null
	var mat := env.sky.sky_material as ShaderMaterial
	return mat if mat != null and mat.has_meta(PAINTED_LOOK_SKY_META) else null


## The painted sky's skyline uniforms for a map of `biome_id` and `seed_value`: the biome's
## silhouette (StreetSkyLook: ridge height, lattice, angularity, the tree-line's crowns) and a
## lattice seed shifted by the map's seed, so two maps of one biome have skylines of their own.
static func painter_params(biome_id: String, seed_value: int) -> Dictionary:
	var look := StreetSkyLook.shader_params(biome_id, seed_value, Vector2.ZERO)
	return {
		&"eye_seed": float(look["noise_seed"]),
		&"hill_height_deg": float(look["height_deg"]) * PAINTER_HILL_SCALE,
		&"hill_period": float(look["noise_period"]),
		&"hill_angular": float(look["angular"]),
		&"crown_deg": float(look["teeth_deg"]),
		&"crown_freq": float(look["teeth_freq"]),
		&"crown_shape": float(look["tree_shape"]),
	}


func _sync_painter(env: Environment, painter: ShaderMaterial) -> void:
	if painter != _painter or env != _painter_env:
		_leave_painter()
		_painter = painter
		_painter_env = env
		_painter_sky_fog = env.fog_sky_affect
		env.fog_sky_affect = minf(_painter_sky_fog, PAINTER_SKY_FOG)
	var key := "%s|%d" % [biome, map_seed]
	if key == _painter_key:
		return
	_painter_key = key
	var params := painter_params(biome, map_seed)
	for name: StringName in params:
		painter.set_shader_parameter(name, params[name])
	painter.set_shader_parameter(&"eye_on", 1.0)


func _leave_painter() -> void:
	if _painter != null:
		_painter.set_shader_parameter(&"eye_on", 0.0)
	if _painter_env != null:
		_painter_env.fog_sky_affect = _painter_sky_fog
	_painter = null
	_painter_env = null
	_painter_key = ""
