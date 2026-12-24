class_name PainterWater
extends RefCounted

## The painted look's water: while a level is drawn Painted, the shared water material and the
## shared waterfall material draw with the painter's shaders (painter/shaders/painter_water.gdshader
## and painter_waterfall.gdshader; docs/history/painter_log.md "Water"), colored from the sheet.
##
## PainterSurfaces makes one (on the first painted map, as it makes PainterBuildings) and
## drives it from LevelEnvironmentManager.painted_look_changed: paint() swaps or re-tones, release()
## puts everything back.
##
## What it swaps, and the exact restore. The SHADER of the two shared materials, not a per-mesh
## override: WaterGlbUtils.water_material() reaches every water mesh (the authored surface, a
## Blender plane, the river ribbon past the edge, every later rebuild) and
## AuthoredWater.fall_material() every fall, and process_water_meshes() would undo a per-mesh
## override. A ShaderMaterial keeps its
## parameters (and a mesh its instance uniforms) across a shader swap, so the
## flow map, the disturbance points, the skirt's uniforms and the level's Motion keys keep working
## under the painted shader (it declares Classic's names for them) and come back untouched. The
## sheet's colors go under p_ names the Classic shader does not read, so apply_water_settings()
## (which pushes water_color, shore_color and foam_color by name) cannot fight the sheet; release()
## clears them, so the materials are as they were.
##
## The surface. A map with authored water draws it as ONE field surface (PainterWaterField: a
## WaterField of the document as one mesh under the field branch of painter_water.gdshader, falls
## included: no curtain mesh), and AuthoredWater's own surface mesh is hidden while it does. The
## falls mesh stays for its mist alone (painter_waterfall.gdshader). A Blender plane and the river
## ribbon past the map edge keep the shader's depth-buffer path. Classic never sees the field.
##
## Tones. Every color is the sheet's: the water-* roles, the horizon for the sky tint, the water
## numbers, and the ground's own ramp ratio for what a cast shadow does to the wash. A new elevation
## re-tones the same materials.

const SHADER := "res://painter/shaders/painter_water.gdshader"
const FALL_SHADER := "res://painter/shaders/painter_waterfall.gdshader"
## Lazy-loaded floating debris pass (1 MultiMeshInstance3D, disabled on Low quality & dry maps).
const DEBRIS_SCRIPT := "res://painter/painter_water_debris.gd"
## Metadata on both materials while they are painted.
const META := &"painter_water"
## Holder node under the map root for elevated WaterLayer and BallisticWaterfall nodes.
const ELEVATED_NODE_NAME := "PaintedElevatedWater"
## Map-root metadata callback allowing WaterEditor to trigger synchronous elevated sync with zero
## static dependency from scenes/ into painter/ (test_boot_graph).
const ELEVATED_SYNC_META := &"_elevated_water_sync"
## The sheet's color roles and the (LINEAR vec3) uniform each sets.
const ROLE_UNIFORMS: Dictionary = {
	"water-shallow": &"p_shallow",
	"water-mid": &"p_mid",
	"water-deep": &"p_deep",
	"water-lit": &"p_lit",
	"water-shade": &"p_shade",
	"water-foam": &"p_foam",
	"water-glint": &"p_glint",
	"water-ice": &"p_ice",
	"horizon": &"p_sky",
	"sky": &"p_zenith",
}
## The sheet's numbers and the (float) uniform each sets.
const NUMBER_UNIFORMS: Dictionary = {
	"water-strokes": &"p_strokes",
	"water-stroke-len": &"p_stroke_len",
	"water-boil": &"p_boil",
	"water-glints": &"p_glints",
	"water-opacity": &"p_opacity",
	"water-foam-width": &"p_foam_w",
	"ice-over": &"p_ice_amt",
}
## The uniform of what a cast shadow does to the wash (a color factor).
const SHADE_UNIFORM := &"p_shade_mul"
## The ground role whose ramp gives the shadow factor.
const SHADE_ROLE := "ground"
## How much of the ground's lit-to-shade ratio the water takes (0 none, 1 all of it).
const SHADE_SHARE := 0.55
## The uniforms the fall shader reads of the sheet's.
const FALL_UNIFORMS: Array[StringName] = [&"p_foam", &"p_sky"]
## The uniform both shaders read the one water clock from.
const CLOCK_UNIFORM := &"p_clock"
## SK1 storm optical-depth darkness uniform synced from PainterScene weather.
const STORM_DARK_UNIFORM := &"p_storm_dark"
## Speed-scaled animation clock uniform (integrated by _tick() using wave_speed / WAVE_SPEED_DEFAULT
## so dragging WaterPane's Speed slider never jumps animation phase or scrubs backwards).
const WAVE_CLOCK_UNIFORM := &"p_wave_clock"
const WAVE_SPEED_UNIFORM := &"wave_speed"
const WAVE_SPEED_DEFAULT := 0.6
## The uniforms that hold the light sources the room water mirrors: (x, flame height, z, radius)
## and (sRGB colour, strength) per source (LightPoolField.mirror_sources).
const ROOM_SRC_UNIFORMS: Array[StringName] = [&"room_src", &"room_src_col"]

## What is drawn now: {"sheet", "mood", "elevation"}, {} while nothing is painted.
var applied: Dictionary = {}
## Current SK1 storm optical-depth darkness (0 clear, up to 0.85 heavy rain/snow).
var storm_darkness: float = 0.0

## The ONE raw water clock (seconds, advanced by the engine's scaled frame time, so
## Engine.time_scale 0 freezes it as it freezes TIME): arrival and fall mist read p_clock, and
## setting clock_t pins both clock_t and wave_clock_t (render-job probes).
var clock_t: float:
	get:
		return _clock_t
	set(value):
		_clock_t = value
		wave_clock_t = value
		_sync_elevated_clock()
## Speed-scaled animation clock integrated by _tick() (advances by dt * wave_speed / 0.6, pauses in
## place at wave_speed = 0, and stays continuous across Speed slider changes).
var wave_clock_t: float = 0.0

var _clock_t: float = 0.0
var _clock_us: int = 0
## The light-pool field's revision the room sources were last handed over at (-1: never).
var _mirror_rev: int = -1
var _water: ShaderMaterial = null
var _fall: ShaderMaterial = null
var _field: PainterWaterField = null
var _field_map: Node3D = null
var _debris: RefCounted = null
var _debris_rev: int = -1
var _elevated_map: Node3D = null
var _elevated_holder: Node3D = null
var _elevated_layers: Array[WaterLayer] = []
var _elevated_waterfalls: Array[BallisticWaterfall] = []
var _elevated_rev: int = -1
var _last_tones: Dictionary = {}


## Paints the shared water and fall materials in `state` ({"sheet", "mood", "elevation"}), or
## re-tones them when they are already painted. `map` is unused (the materials are shared by every
## map). False, touching nothing, when the sheet or the mood is missing.
func paint(map: Node3D, state: Dictionary) -> bool:
	var sheet := PainterSheet.load_sheet(str(state.get("sheet", "")))
	if not sheet.has(str(state.get("mood", ""))):
		return false
	applied = {
		"sheet": str(state["sheet"]),
		"mood": str(state["mood"]),
		"elevation": float(state.get("elevation", 45.0))
	}
	if map != _elevated_map and _elevated_map != null:
		_detach_elevated()
	_swap()
	_retone(sheet)
	_bind_field(map)
	_bind_elevated(map)
	_sync_debris(true)
	return true


## Detaches the water field and elevated water nodes and clears the sheet's tone parameters from
## both shared Painted materials.
func release() -> void:
	_detach_elevated()
	_last_tones.clear()
	if _debris != null:
		_debris.call(&"release")
		_debris = null
	_debris_rev = -1
	if _field != null:
		_field.detach()
		_field_map = null
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_tick):
		tree.process_frame.disconnect(_tick)
	if _water != null:
		for uniform: StringName in ROOM_SRC_UNIFORMS:
			_water.set_shader_parameter(uniform, null)
		_clear_tones(_water)
	_mirror_rev = -1
	if _fall != null:
		_clear_tones(_fall)
	_water = null
	_fall = null
	storm_darkness = 0.0
	applied = {}


## Syncs SK1 storm optical-depth darkness onto Layer 0 water and all elevated water/waterfall nodes
## so stormy skies naturally darken water reflections and soften sun glints.
func set_storm_darkness(darkness: float) -> void:
	storm_darkness = clampf(darkness, 0.0, 1.0)
	_apply_storm_darkness()


## Whether anything is painted.
func is_active() -> bool:
	return not applied.is_empty()


## The shared water material while painted (null otherwise).
func water_material() -> ShaderMaterial:
	return _water


## The shared fall material while painted (null otherwise).
func fall_material() -> ShaderMaterial:
	return _fall


## The field surface host (null before the first painted map).
func field() -> PainterWaterField:
	return _field


## The floating debris pass (null before the first wet painted map).
func debris() -> RefCounted:
	return _debris


## Managed detached elevated WaterLayer nodes currently attached to the painted map.
func elevated_layers() -> Array[WaterLayer]:
	return _elevated_layers


## Managed detached BallisticWaterfall nodes currently attached to the painted map.
func elevated_waterfalls() -> Array[BallisticWaterfall]:
	return _elevated_waterfalls


## Forces a rebuild of elevated WaterLayer and BallisticWaterfall nodes from the map's document.
func sync_elevated() -> void:
	_elevated_rev = -1
	_sync_elevated_nodes()


## Every uniform the sheet's tones set, by name (the clear on release, the tests).
static func tone_uniforms() -> Array[StringName]:
	var out: Array[StringName] = [SHADE_UNIFORM]
	for key: String in ROLE_UNIFORMS:
		out.append(ROLE_UNIFORMS[key])
	for key: String in NUMBER_UNIFORMS:
		out.append(NUMBER_UNIFORMS[key])
	return out


## What a cast shadow does to the wash: the shade color of the ground's ramp over its lit color
## per channel (LINEAR), so the water darkens and cools as the ground beside it does. Pure.
static func shade_factor(sheet: Dictionary, mood: String, elevation: float) -> Vector3:
	var ramp := PainterTones.ramp(sheet, mood, SHADE_ROLE, elevation, "ground-")
	var lit := PainterTones.linear(ramp[2])
	var shade := PainterTones.linear(ramp[0])
	var raw := Vector3(
		clampf(shade.x / maxf(lit.x, 0.001), 0.2, 1.0),
		clampf(shade.y / maxf(lit.y, 0.001), 0.2, 1.0),
		clampf(shade.z / maxf(lit.z, 0.001), 0.2, 1.0)
	)
	# Water is a wash over a bright bed, so a cast shadow dims it less than it dims the ground.
	return Vector3.ONE.lerp(raw, SHADE_SHARE)


## The sheet's tone uniforms for `mood` at `elevation` as {uniform: value}. Pure.
static func tones(sheet: Dictionary, mood: String, elevation: float) -> Dictionary:
	var out := {}
	for role: String in ROLE_UNIFORMS:
		out[ROLE_UNIFORMS[role]] = PainterTones.linear(
			PainterSheet.tone(sheet, mood, role, elevation)
		)
	for prop: String in NUMBER_UNIFORMS:
		out[NUMBER_UNIFORMS[prop]] = PainterSheet.number(sheet, mood, prop, elevation)
	out[SHADE_UNIFORM] = shade_factor(sheet, mood, elevation)
	return out


## Advances the water clocks by `dt` seconds: raw `_clock_t` (for arrival and fall mist) and
## continuous speed-scaled `wave_clock_t` (for surface animation), uploading both to the materials.
func advance_clock(dt: float) -> void:
	var rate := _wave_speed() / WAVE_SPEED_DEFAULT
	_clock_t += dt
	wave_clock_t += dt * rate
	if _water != null:
		_water.set_shader_parameter(CLOCK_UNIFORM, _clock_t)
		_water.set_shader_parameter(WAVE_CLOCK_UNIFORM, wave_clock_t)
		_mirror_sources()
	if _fall != null:
		_fall.set_shader_parameter(CLOCK_UNIFORM, _clock_t)
	_poll_elevated_sync()
	_sync_elevated_clock()
	_tick_tile_lod()
	_sync_debris(false)
	if _debris != null:
		_debris.call(&"step", dt * rate)


func _wave_speed() -> float:
	if _water == null:
		return WAVE_SPEED_DEFAULT
	var v: Variant = _water.get_shader_parameter(WAVE_SPEED_UNIFORM)
	return maxf(float(v), 0.0) if v != null else WAVE_SPEED_DEFAULT


## Advances the one water clock by the scaled frame time and hands it to the water material.
func _tick() -> void:
	var now := Time.get_ticks_usec()
	var dt := clampf((now - _clock_us) / 1.0e6, 0.0, 0.1) * Engine.time_scale
	_clock_us = now
	advance_clock(dt)


## Hands the water material the light sources its room water mirrors (ROOM_SRC_UNIFORMS, from the
## light-pool field every painted surface reads), whenever the field's sources change. The shader
## reads them only under the pools (light_pool_on), so outdoor water never sees them.
func _mirror_sources() -> void:
	var field := LightPoolField.shared()
	if field.revision == _mirror_rev:
		return
	_mirror_rev = field.revision
	var sources := field.mirror_sources()
	_water.set_shader_parameter(ROOM_SRC_UNIFORMS[0], sources["src"])
	_water.set_shader_parameter(ROOM_SRC_UNIFORMS[1], sources["col"])


func _swap() -> void:
	if _water == null:
		_water = WaterGlbUtils.water_material()
		_water.shader = load(SHADER) as Shader
		_water.set_meta(META, true)
		# The face look is read from the geometry (the field's hang share); the shader keeps the
		# parameter, fixed at 1.
		_water.set_shader_parameter(&"p_face_geo", 1.0)
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and not tree.process_frame.is_connected(_tick):
			_clock_us = Time.get_ticks_usec()
			tree.process_frame.connect(_tick)
	if _fall == null:
		_fall = AuthoredWater.fall_material()
		_fall.shader = load(FALL_SHADER) as Shader
		_fall.set_meta(META, true)


## Draws `map`'s water as the field surface (a re-paint of the same map keeps its field).
func _bind_field(map: Node3D) -> void:
	if map == null or (map == _field_map and _field != null and _field.is_attached()):
		return
	if _field == null:
		_field = PainterWaterField.new()
	_field_map = map
	_field.attach(map, _water)
	_debris_rev = -1
	# The water's pipelines compile now, not in the first stroke's held frames.
	PainterWaterWarm.warm(map, _water)


## Lazily loads and syncs floating water debris when the map holds water and look/flow changes.
func _sync_debris(retone_only: bool) -> void:
	if (
		_field == null
		or _field.field == null
		or _field_map == null
		or not is_instance_valid(_field_map)
	):
		return
	var rev := _field.flow_revision
	if rev != _debris_rev:
		_debris_rev = rev
		if _field.node == null and _debris == null:
			return
		if _debris == null:
			var script := load(DEBRIS_SCRIPT) as GDScript
			if script == null:
				return
			_debris = script.new()
		_debris.call(
			&"sync", _field_map, _field.field, _field.flow_bytes, _field.flow_size, applied
		)
	elif retone_only and _debris != null:
		_debris.call(&"retone", applied)


func _clear_tones(material: ShaderMaterial) -> void:
	material.remove_meta(META)
	material.set_shader_parameter(&"p_face_geo", null)
	material.set_shader_parameter(WAVE_CLOCK_UNIFORM, null)
	material.set_shader_parameter(STORM_DARK_UNIFORM, null)
	for uniform in tone_uniforms():
		material.set_shader_parameter(uniform, null)


func _retone(sheet: Dictionary) -> void:
	var values := tones(sheet, applied["mood"], applied["elevation"])
	_last_tones = values
	for uniform: StringName in values:
		_water.set_shader_parameter(uniform, values[uniform])
		if uniform in FALL_UNIFORMS:
			_fall.set_shader_parameter(uniform, values[uniform])
	_apply_storm_darkness()
	_apply_elevated_tones()


func _bind_elevated(map: Node3D) -> void:
	if map == null or not is_instance_valid(map):
		return
	if map != _elevated_map:
		_detach_elevated()
		_elevated_map = map
		_elevated_rev = -1
		map.set_meta(ELEVATED_SYNC_META, Callable(self, &"sync_elevated"))
	_poll_elevated_sync()


func _elevated_document() -> MapDocument:
	if _elevated_map == null or not is_instance_valid(_elevated_map):
		return null
	var terrain := _elevated_map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	return terrain.document if terrain != null else null


func _poll_elevated_sync() -> void:
	var doc := _elevated_document()
	if doc == null:
		if _elevated_holder != null:
			_clear_elevated_nodes()
		return
	var rev := MapWaterIO.elevated_revision(doc)
	if rev != _elevated_rev:
		_sync_elevated_nodes()


func _sync_elevated_nodes() -> void:
	_clear_elevated_nodes()
	var doc := _elevated_document()
	if doc == null or _elevated_map == null or not is_instance_valid(_elevated_map):
		return
	_elevated_rev = MapWaterIO.elevated_revision(doc)
	var layers := MapWaterIO.water_layers_of(doc)
	var falls := MapWaterIO.ballistic_waterfalls_of(doc)
	if layers.is_empty() and falls.is_empty():
		return
	_elevated_holder = Node3D.new()
	_elevated_holder.name = ELEVATED_NODE_NAME
	_elevated_holder.set_meta(Constants.BOUNDS_EXEMPT_META, true)
	_elevated_map.add_child(_elevated_holder)
	for record: Dictionary in layers:
		var layer := WaterLayer.from_record(record)
		layer.attach_water_zone()
		_elevated_holder.add_child(layer)
		WaterRippleRegistry.register_layer(layer)
		_elevated_layers.append(layer)
	for record: Dictionary in falls:
		var wf := BallisticWaterfall.from_record(record)
		_elevated_holder.add_child(wf)
		_elevated_waterfalls.append(wf)
	_apply_elevated_tones()
	_sync_elevated_clock()


func _apply_elevated_tones() -> void:
	if _last_tones.is_empty():
		return
	# Elevated shaders read speed-integrated `wave_clock_t` through `p_clock`; leave their
	# shader `wave_speed` uniform fixed at WAVE_SPEED_DEFAULT so speed scales linearly with zero
	# phase jump on re-tone.
	for layer in _elevated_layers:
		if is_instance_valid(layer):
			layer.apply_tones(_last_tones)
			if layer.material != null:
				layer.material.set_shader_parameter(WAVE_SPEED_UNIFORM, WAVE_SPEED_DEFAULT)
				layer.material.set_shader_parameter(STORM_DARK_UNIFORM, storm_darkness)
	for wf in _elevated_waterfalls:
		if is_instance_valid(wf):
			wf.apply_tones(_last_tones)
			for mat: ShaderMaterial in [wf.curtain_material, wf.plunge_material]:
				if mat != null:
					mat.set_shader_parameter(WAVE_SPEED_UNIFORM, WAVE_SPEED_DEFAULT)
					mat.set_shader_parameter(STORM_DARK_UNIFORM, storm_darkness)


func _apply_storm_darkness() -> void:
	if _water != null:
		_water.set_shader_parameter(STORM_DARK_UNIFORM, storm_darkness)
	for layer in _elevated_layers:
		if is_instance_valid(layer) and layer.material != null:
			layer.material.set_shader_parameter(STORM_DARK_UNIFORM, storm_darkness)
	for wf in _elevated_waterfalls:
		if is_instance_valid(wf):
			for mat: ShaderMaterial in [wf.curtain_material, wf.plunge_material]:
				if mat != null:
					mat.set_shader_parameter(STORM_DARK_UNIFORM, storm_darkness)


func _sync_elevated_clock() -> void:
	for layer in _elevated_layers:
		if is_instance_valid(layer):
			layer.set_clock(wave_clock_t)
	for wf in _elevated_waterfalls:
		if is_instance_valid(wf):
			wf.set_clock(wave_clock_t)


func _clear_elevated_nodes() -> void:
	for layer in _elevated_layers:
		if is_instance_valid(layer):
			var zone := layer.get_node_or_null(^"ElevatedWaterZone") as WaterZone
			if zone != null:
				zone.release_bodies()
			WaterRippleRegistry.unregister_layer(layer)
	_elevated_layers.clear()
	_elevated_waterfalls.clear()
	if _elevated_holder != null and is_instance_valid(_elevated_holder):
		if _elevated_holder.get_parent() != null:
			_elevated_holder.get_parent().remove_child(_elevated_holder)
		_elevated_holder.free()
	_elevated_holder = null


func _detach_elevated() -> void:
	_clear_elevated_nodes()
	if _elevated_map != null and is_instance_valid(_elevated_map):
		if _elevated_map.has_meta(ELEVATED_SYNC_META):
			_elevated_map.remove_meta(ELEVATED_SYNC_META)
	_elevated_map = null
	_elevated_rev = -1


func _tick_tile_lod() -> void:
	if _field == null or _field_map == null or not is_instance_valid(_field_map):
		return
	var tiles := _field.tiles()
	if tiles == null or tiles.holder == null or not is_instance_valid(tiles.holder):
		return
	var vp := _field_map.get_viewport()
	var cam := vp.get_camera_3d() if vp != null else null
	if cam == null:
		return
	var holder := tiles.holder
	var local_cam := (
		holder.to_local(cam.global_position) if holder.is_inside_tree() else cam.global_position
	)
	var map_scale := (
		maxf(holder.global_transform.basis.get_scale().x, 1e-4) if holder.is_inside_tree() else 1.0
	)
	var ortho := cam.size / map_scale if cam.projection == Camera3D.PROJECTION_ORTHOGONAL else 0.0
	tiles.update_lod(local_cam, ortho)
