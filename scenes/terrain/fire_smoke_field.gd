class_name FireSmokeField
extends MultiMeshInstance3D

## Unified V2 painterly gouache smoke field (1 single batched MultiMesh draw call):
##   - Persistent plume lane (`place(clusters)`): up to MAX_SITES (24) fire sites x BILLOWS_PER_SITE
##     (6) GPU-animated rising, expanding, wind-drifted gouache billow cards (0 per-frame CPU cost),
##     covering BOTH tall dense wildfire plumes AND gentle wispy smoke over default Flames (176)
##     campfires!
##   - Transient event billow lane (`emit()` + `step(delta)`): drop-in replacement for SmokePuffs'
##     44-card opaque gravel crowns in FireSweep and StructureBurn (44x fewer triangles, soft depth
##     melt, fire-lit night undersides, smooth UV border fade, rain -> pale steam).

const NODE_NAME := "FireSmokeField"
const SHADER := preload("res://shaders/fire_smoke_v2.gdshader")
const MAX_SITES := 24
const BILLOWS_PER_SITE := 6
const DEFAULT_EVENT_SLOTS := 112
const MAX_TOTAL_BILLOWS := 256
const MERGE_M := 6.5
const LIFE_S := 9.0
const LIFE_VARY := 0.14
const BORN_AT := 0.35
const RISE := 3.4
const LEAN := 0.45
const UNIT_SMALL := 0.65
const FULL_SIZE := 55.0
const GROW := 1.35

static var _material: ShaderMaterial = null
static var _quad: QuadMesh = null

var capacity: int = MAX_TOTAL_BILLOWS
var _sites: Array[Dictionary] = []
var _persistent_count: int = 0
var _event_capacity: int = 0
var _clock := 0.0
var _born := PackedFloat32Array()
var _life := PackedFloat32Array()
var _size := PackedFloat32Array()
var _seed := PackedFloat32Array()
var _density := PackedFloat32Array()
var _from := PackedVector3Array()
var _velocity := PackedVector3Array()
var _next_event := 0
var _live_events := 0
var _persistent_buf := PackedFloat32Array()


func _init(event_pool_size: int = 0) -> void:
	name = NODE_NAME
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	material_override = material()
	_event_capacity = clampi(event_pool_size, 0, MAX_TOTAL_BILLOWS)
	if _event_capacity > 0:
		capacity = _event_capacity
	else:
		capacity = mini(MAX_SITES * BILLOWS_PER_SITE, MAX_TOTAL_BILLOWS)
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = billow_quad()
	mm.instance_count = capacity
	mm.visible_instance_count = 0
	multimesh = mm
	if _event_capacity > 0:
		_init_event_arrays(_event_capacity)
		extra_cull_margin = 8.0


func _init_event_arrays(pool: int) -> void:
	_born.resize(pool)
	_life.resize(pool)
	_size.resize(pool)
	_seed.resize(pool)
	_density.resize(pool)
	_from.resize(pool)
	_velocity.resize(pool)
	_born.fill(-1.0)
	_density.fill(0.85)


func _exit_tree() -> void:
	if multimesh != null:
		multimesh.visible_instance_count = 0


## Shared painterly smoke QuadMesh (1 quad per billow card, 2 triangles).
static func billow_quad() -> QuadMesh:
	if _quad == null:
		_quad = QuadMesh.new()
		_quad.size = Vector2.ONE
	return _quad


## Shared V2 smoke ShaderMaterial (drawn just behind flames, depth-melted, rain->steam).
static func material() -> ShaderMaterial:
	if _material == null:
		_material = ShaderMaterial.new()
		_material.shader = SHADER
		_material.render_priority = -1
		_material.set_shader_parameter("rise", RISE)
		_material.set_shader_parameter("lean", LEAN)
	return _material


## Sets the map's fallback wind heading (used when global wind motion scale is 0).
static func set_wind(map_seed: int) -> void:
	material().set_shader_parameter("lean_dir", FireLook.wind_for(map_seed).normalized())


## Places GPU-animated persistent smoke plumes over `clusters` (both wildfires AND gentle
## Flames-band campfires!). Zero per-frame CPU cost.
func place(clusters: Array[Dictionary]) -> void:
	_sites = clusters.duplicate()
	var merged := sites_for(_sites)
	_persistent_count = mini(merged.size() * BILLOWS_PER_SITE, capacity)
	if _persistent_count <= 0:
		_persistent_buf = PackedFloat32Array()
		if _live_events == 0:
			multimesh.visible_instance_count = 0
		return
	_persistent_buf = instance_buffer(merged, capacity)
	multimesh.buffer = _persistent_buf
	custom_aabb = bounds(merged)
	multimesh.visible_instance_count = _persistent_count


## Emits one transient event smoke billow (drop-in replacement for SmokePuffs.emit).
func emit(
	at: Vector3, velocity: Vector3, size: float, life: float, _color: Color = Color.WHITE
) -> void:
	if _event_capacity <= 0:
		return
	var slot := _next_event
	_next_event = (_next_event + 1) % _event_capacity
	if _born[slot] < 0.0:
		_live_events += 1
	_born[slot] = _clock
	_life[slot] = maxf(life, 0.05)
	_size[slot] = maxf(size, 0.25)
	_from[slot] = at
	_velocity[slot] = velocity
	_seed[slot] = fmod(_clock * 7.31 + slot * 0.618034, 1.0)
	_density[slot] = clampf(0.55 + 0.35 * clampf(size / 4.0, 0.0, 1.0), 0.45, 0.92)
	_place_event_slot(slot, 0.0, 0.0)
	multimesh.visible_instance_count = _event_capacity


## Advances all transient event smoke billows by `delta` seconds.
func step(delta: float) -> void:
	_clock += delta
	if _live_events == 0 or _event_capacity <= 0:
		return
	for slot in _event_capacity:
		if _born[slot] < 0.0:
			continue
		var age := _clock - _born[slot]
		var k := age / _life[slot]
		if k >= 1.0:
			_born[slot] = -1.0
			_live_events -= 1
			multimesh.set_instance_transform(slot, _hidden())
			continue
		_place_event_slot(slot, age, k)
	if _live_events == 0:
		multimesh.visible_instance_count = 0


func is_idle() -> bool:
	return _live_events == 0 and _persistent_count == 0


func live_count() -> int:
	return _live_events if _event_capacity > 0 else _persistent_count


func site_count() -> int:
	return _sites.size()


func sites() -> Array[Dictionary]:
	return _sites


func _place_event_slot(slot: int, age: float, k: float) -> void:
	var pos := _from[slot] + _velocity[slot] * age * (1.0 - 0.45 * k)
	var radius := _size[slot] * 0.55
	var xform := Transform3D(Basis.from_scale(Vector3.ONE * radius), pos)
	multimesh.set_instance_transform(slot, xform)
	# Event lane marker: custom.w = -1.0, custom.x = seed, custom.y = -density, custom.z = age 0..1.
	multimesh.set_instance_custom_data(slot, Color(_seed[slot], -_density[slot], k, -1.0))


static func _hidden() -> Transform3D:
	return Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.ZERO)


## Merges clusters within MERGE_M of a larger site and caps at MAX_SITES. Pure.
static func sites_for(clusters: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for cluster in clusters:
		var at: Vector3 = cluster["at"]
		var into := -1
		for k in out.size():
			var host: Vector3 = out[k]["at"]
			if Vector2(host.x - at.x, host.z - at.z).length() <= MERGE_M:
				into = k
				break
		if into < 0:
			out.append(cluster.duplicate())
			continue
		var site := out[into]
		site["size"] = float(site["size"]) + float(cluster["size"])
		site["blaze"] = float(site.get("blaze", 0.0)) + float(cluster.get("blaze", 0.0))
		site["top"] = maxf(float(site["top"]), float(cluster["top"]))
	return out.slice(0, MAX_SITES)


## Plume scale unit (meters) for `site`: smaller and gentler on default campfires, taller on blazes.
static func column_unit(site: Dictionary) -> float:
	var sz := float(site["size"])
	var is_blaze := float(site.get("blaze", 0.0)) >= FireClusters.SMOKE_MIN_SIZE
	var share := clampf(sz / FULL_SIZE, 0.0, 1.0)
	var grow := clampf(sqrt(maxf(sz, 0.1) / FULL_SIZE), 1.0, GROW)
	var base := maxf(float(site["top"]), 0.85) * lerpf(UNIT_SMALL, 1.0, share) * grow
	return base if is_blaze else base * 0.72


## Smoke density (0..1) for `site`: gentle pale wisps (~0.42..0.58) for campfires, dense
## (~0.75..1.0) for roaring blazes. Pure.
static func site_density(site: Dictionary) -> float:
	var blaze := float(site.get("blaze", 0.0))
	if blaze >= FireClusters.SMOKE_MIN_SIZE:
		return clampf(0.76 + 0.24 * clampf(blaze / 40.0, 0.0, 1.0), 0.76, 1.0)
	var sz := float(site["size"])
	return clampf(0.36 + 0.24 * clampf(sz / 18.0, 0.0, 1.0), 0.36, 0.60)


## Source point of `site`'s plume (down inside the tallest flame tongue). Pure.
static func source(site: Dictionary) -> Vector3:
	if site.has("peak"):
		var peak: Vector3 = site["peak"]
		return peak + Vector3(0.0, float(site.get("peak_top", site["top"])) * BORN_AT, 0.0)
	var at: Vector3 = site["at"]
	return at + Vector3(0.0, float(site["top"]) * BORN_AT, 0.0)


## Builds the flat MultiMesh instance buffer (capacity * 16 floats) for `site_list`. Pure.
static func instance_buffer(
	site_list: Array[Dictionary], slot_capacity: int = MAX_SITES * BILLOWS_PER_SITE
) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(slot_capacity * FireLook.INSTANCE_FLOATS)
	var cursor := 0
	for s_idx in site_list.size():
		var site := site_list[s_idx]
		var unit := column_unit(site)
		var at := source(site)
		var dens := site_density(site)
		var life := LIFE_S * (1.0 + LIFE_VARY * (fmod(s_idx * 0.618034 + 0.31, 1.0) * 2.0 - 1.0))
		for k in BILLOWS_PER_SITE:
			if cursor >= slot_capacity:
				break
			var i := cursor * FireLook.INSTANCE_FLOATS
			out[i] = unit
			out[i + 3] = at.x
			out[i + 5] = unit
			out[i + 7] = at.y
			out[i + 10] = unit
			out[i + 11] = at.z
			out[i + 12] = fmod(float(k) / float(BILLOWS_PER_SITE) + s_idx * 0.381966, 1.0)
			out[i + 13] = fmod(float(cursor) * 0.618034 + 0.17, 1.0)
			out[i + 14] = life
			out[i + 15] = dens
			cursor += 1
	return out


## Conservative bounding AABB covering all persistent plumes at maximum storm lean. Pure.
static func bounds(site_list: Array[Dictionary]) -> AABB:
	if site_list.is_empty():
		return AABB()
	var box := AABB()
	var reach := 0.0
	for idx in site_list.size():
		var at := source(site_list[idx])
		box = AABB(at, Vector3.ZERO) if idx == 0 else box.expand(at)
		reach = maxf(reach, column_unit(site_list[idx]))
	var side := reach * (maxf(LEAN, WindDrift.SMOKE_LEAN_MAX) * RISE + 2.2)
	var top := reach * (RISE * 1.35 + 2.0)
	return AABB(
		box.position - Vector3(side, reach * 0.8, side),
		box.size + Vector3(side * 2.0, top + reach * 0.8, side * 2.0)
	)
