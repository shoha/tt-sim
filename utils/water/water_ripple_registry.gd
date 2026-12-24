class_name WaterRippleRegistry
extends RefCounted

## Tracks tokens currently submerged in any `-water` mesh's WaterZone, and builds the
## fixed-size disturbance-point array pushed onto the shared water ShaderMaterial each
## frame (see WaterZone._process() and water.gdshader's water_disturbance_points
## uniform). Static/shared across the whole game, matching WaterGlbUtils/WaterPresets'
## style -- there's one registry for the whole game, not one per WaterZone, since a
## token submerged via one zone should still show its ripple regardless of which zone
## is the one currently ticking _process().

const MAX_DISTURBANCE_POINTS := 8
const MAX_LAYER_DISTURBANCE_POINTS := 4
## Maximum procedural raindrop ripple impulses filling unused disturbance slots during heavy rain.
const MAX_RAIN_RIPPLES := 4
## Rain intensity threshold above which water surfaces show procedural raindrop ripples.
const RAIN_MIN_INTENSITY := 0.35
## Lifetime (seconds) of each raindrop ripple cycle before picking a new hashed impact point.
const RAIN_CYCLE_S := 1.4
const RAIN_MAX_SPREAD_M := 22.0
## Tokens ripple a water surface only when their vertical height sits within this band of the
## surface's elevation (meters), isolating stacked elevated aqueducts/basins from Layer 0 rivers.
const ELEVATION_BAND_M := 1.2
const DEFAULT_LAYER_TOKEN_RADIUS_M := 0.45
const LAYER_FOOTPRINT_MARGIN_M := 0.5

static var _submerged: Dictionary = {}  # instance_id (int) -> Node3D
static var _refcounts: Dictionary = {}  # instance_id (int) -> int, zones claiming this token
## Active detached elevated water layers (instance_id -> Node3D typed generically to avoid pulling
## WaterLayer into the start-up script graph).
static var _layers: Dictionary = {}
static var _last_push_frame: int = -1  # Engine.get_process_frames() value of the last flush
static var _cleared: bool = true  # true once the all-inactive array has been pushed since empty
## Live procedural raindrop ripple state pushed by WeatherRenderer while raining over water.
static var _rain_intensity: float = 0.0
static var _rain_center: Vector3 = Vector3.ZERO
static var _rain_extent: float = 0.0
static var _rain_clock: float = 0.0


## Updates procedural raindrop ripple inputs from WeatherRenderer (0 intensity clears rain ripples).
static func set_rain_state(
	intensity: float, center: Vector3, half_extent: float, clock_s: float
) -> void:
	var clamped := clampf(intensity, 0.0, 1.0)
	if clamped < RAIN_MIN_INTENSITY:
		if _rain_intensity >= RAIN_MIN_INTENSITY:
			_rain_intensity = 0.0
			_cleared = false
		else:
			_rain_intensity = 0.0
		return
	_rain_intensity = clamped
	_rain_center = center
	_rain_extent = clampf(half_extent, 2.0, RAIN_MAX_SPREAD_M)
	_rain_clock = clock_s
	_cleared = false


## Clears procedural raindrop ripple state (e.g. weather cleared or map unloaded) and resets the
## same-frame push guard when rain was active so an immediate teardown flush always reaches the
## shared water material and elevated layers.
static func clear_rain_state() -> void:
	if _rain_intensity >= RAIN_MIN_INTENSITY or _rain_intensity > 0.0:
		_cleared = false
		_last_push_frame = -1
	_rain_intensity = 0.0
	_rain_center = Vector3.ZERO
	_rain_extent = 0.0
	_rain_clock = 0.0


## Pure deterministic raindrop ripple slots: up to `max_slots` entries of
## Vector4(world_x, world_z, normalized_life_0_1, 1.0) distributed inside `spread_m` around
## `center_xz`. Returns empty when `intensity < RAIN_MIN_INTENSITY`.
static func rain_ripples_at(
	intensity: float, center_xz: Vector2, spread_m: float, clock_s: float, max_slots: int
) -> Array[Vector4]:
	var out: Array[Vector4] = []
	if intensity < RAIN_MIN_INTENSITY or max_slots <= 0 or spread_m <= 0.0:
		return out
	var t := clampf((intensity - RAIN_MIN_INTENSITY) / (1.0 - RAIN_MIN_INTENSITY), 0.0, 1.0)
	var count := mini(max_slots, maxi(1, roundi(lerpf(1.0, float(MAX_RAIN_RIPPLES), t))))
	var radius := clampf(spread_m, 2.0, RAIN_MAX_SPREAD_M)
	for slot in count:
		var phase_raw := clock_s / RAIN_CYCLE_S + float(slot) * 0.371
		var cycle := int(floor(phase_raw))
		var life := clampf(phase_raw - floor(phase_raw), 0.02, 0.98)
		var h1 := _hash01(cycle * 73856093 ^ slot * 19349663 ^ 0x51A7)
		var h2 := _hash01(cycle * 83492791 ^ slot * 2971215073 ^ 0x9E37)
		var angle := h1 * TAU
		var dist := sqrt(h2) * radius
		out.append(
			Vector4(center_xz.x + cos(angle) * dist, center_xz.y + sin(angle) * dist, life, 1.0)
		)
	return out


static func _hash01(seed_val: int) -> float:
	var x := (seed_val ^ (seed_val >> 16)) * 0x45d9f3b
	x = (x ^ (x >> 16)) * 0x45d9f3b
	x = x ^ (x >> 16)
	return float(x & 0xFFFF) / 65535.0


## Registers an elevated water layer (WaterLayer) so flush_disturbances() pushes elevation-filtered
## disturbance points onto it and excludes tokens wading in it from rippling Layer 0 below.
static func register_layer(layer: Node3D) -> void:
	if layer == null or not is_instance_valid(layer):
		return
	_layers[layer.get_instance_id()] = layer
	_cleared = false


## Unregisters an elevated water layer on detach/teardown and clears its disturbance array.
static func unregister_layer(layer: Node3D) -> void:
	if layer == null:
		return
	_layers.erase(layer.get_instance_id())
	if is_instance_valid(layer) and layer.has_method(&"set_disturbances"):
		layer.call(&"set_disturbances", [] as Array[Vector4])


## Number of currently registered valid elevated water layers.
static func registered_layer_count() -> int:
	_prune_freed_layers()
	return _layers.size()


## Register a token as submerged by one zone. Safe to call again for an
## already-registered id -- overwrites with the latest node reference and
## increments the refcount, so a token inside multiple overlapping WaterZones
## stays correctly submerged until it has left all of them (see unregister()).
## Returns true if this is the token's FIRST active zone (refcount 0 -> 1) --
## callers should only trigger entry side-effects (visual sink, splash) on a
## true return, so entering a second overlapping zone doesn't re-trigger them.
static func register(id: int, body: Node3D) -> bool:
	_submerged[id] = body
	var count: int = _refcounts.get(id, 0) + 1
	_refcounts[id] = count
	return count == 1


## Unregister one zone's claim on a token. No-op if the id was never
## registered or already fully unregistered -- tokens can be freed while
## submerged (e.g. deleted mid-drag), and WaterZone's body_exited handler must
## not error in that case. Returns true if this was the token's LAST active
## zone (refcount reached zero) -- callers should only trigger exit
## side-effects (visual un-sink, splash) on a true return, since the token may
## still be inside another overlapping WaterZone.
static func unregister(id: int) -> bool:
	if not _refcounts.has(id):
		return false
	_refcounts[id] -= 1
	if _refcounts[id] > 0:
		return false
	_refcounts.erase(id)
	_submerged.erase(id)
	return true


## Build the fixed-size array pushed to the shared Layer 0 water material's
## water_disturbance_points uniform: up to MAX_DISTURBANCE_POINTS active entries
## (xz = world position, w = 1.0), padded with inactive (w = 0.0) entries.
## When `surface_y` is finite, filters strictly by `abs(token.y - surface_y) < ELEVATION_BAND_M`.
## When `surface_y` is NAN (default Layer 0 flush), excludes tokens captured by any registered
## elevated WaterLayer so wading in an overhead aqueduct never ripples the Layer 0 river below.
static func build_disturbance_array(surface_y: float = NAN) -> Array:
	var filter_y := not is_nan(surface_y)
	var points: Array = []
	for id in _submerged:
		if points.size() >= MAX_DISTURBANCE_POINTS:
			break
		if not is_instance_valid(_submerged[id]):
			continue
		var body: Node3D = _submerged[id]
		var pos := body.global_position
		if filter_y:
			if absf(pos.y - surface_y) >= ELEVATION_BAND_M:
				continue
		elif _claimed_by_elevated_layer(pos):
			continue
		points.append(Vector4(pos.x, pos.z, 0.0, 1.0))
	if (
		not filter_y
		and _rain_intensity >= RAIN_MIN_INTENSITY
		and points.size() < MAX_DISTURBANCE_POINTS
	):
		var free_slots := mini(MAX_RAIN_RIPPLES, MAX_DISTURBANCE_POINTS - points.size())
		var drops := rain_ripples_at(
			_rain_intensity,
			Vector2(_rain_center.x, _rain_center.z),
			_rain_extent,
			_rain_clock,
			free_slots
		)
		for drop: Vector4 in drops:
			points.append(drop)
	while points.size() < MAX_DISTURBANCE_POINTS:
		points.append(Vector4(0.0, 0.0, 0.0, 0.0))
	return points


## Build the fixed-size 4-entry disturbance array for one detached elevated WaterLayer: includes
## only submerged tokens within ELEVATION_BAND_M (1.2 m) vertically of `layer.level_y` and within
## its horizontal footprint (evaluated in `layer`'s local map frame so map_scale / map_offset stay
## exact, while emitting world XZ for painter_water_layer.gdshader's `world_pos.xz`).
static func build_disturbance_array_for_layer(layer: Node3D) -> Array[Vector4]:
	var points: Array[Vector4] = []
	if layer != null and is_instance_valid(layer):
		var level_y := float(layer.get(&"level_y"))
		var has_footprint := layer.has_method(&"contains_xz")
		var in_tree := layer.is_inside_tree()
		var world_radius := DEFAULT_LAYER_TOKEN_RADIUS_M
		if in_tree:
			world_radius *= maxf(layer.global_transform.basis.get_scale().x, 1e-4)
		for id in _submerged:
			if points.size() >= MAX_LAYER_DISTURBANCE_POINTS:
				break
			if not is_instance_valid(_submerged[id]):
				continue
			var body: Node3D = _submerged[id]
			var pos := body.global_position
			var local_pos := layer.to_local(pos) if in_tree else pos
			if absf(local_pos.y - level_y) >= ELEVATION_BAND_M:
				continue
			if (
				has_footprint
				and not bool(
					layer.call(
						&"contains_xz", Vector2(local_pos.x, local_pos.z), LAYER_FOOTPRINT_MARGIN_M
					)
				)
			):
				continue
			points.append(Vector4(pos.x, pos.z, world_radius, 1.0))
		if _rain_intensity >= RAIN_MIN_INTENSITY and points.size() < MAX_LAYER_DISTURBANCE_POINTS:
			var free_slots := mini(2, MAX_LAYER_DISTURBANCE_POINTS - points.size())
			var drops := rain_ripples_at(
				_rain_intensity,
				Vector2(_rain_center.x, _rain_center.z),
				_rain_extent,
				_rain_clock,
				free_slots
			)
			for drop: Vector4 in drops:
				var world_pt := Vector3(drop.x, level_y, drop.y)
				var local_pt := layer.to_local(world_pt) if in_tree else world_pt
				if (
					not has_footprint
					or bool(layer.call(&"contains_xz", Vector2(local_pt.x, local_pt.z), 0.0))
				):
					# Negative z encodes normalized raindrop ring life (-life in [-1, 0]) so
					# painter_water_layer.gdshader draws a delicate expanding ring instead of a
					# wading-token collar and downstream boat V-wake.
					points.append(Vector4(drop.x, drop.y, -drop.z, 1.0))
	while points.size() < MAX_LAYER_DISTURBANCE_POINTS:
		points.append(Vector4.ZERO)
	return points


## True when `pos` sits inside any registered elevated layer's elevation band and XZ footprint.
static func _claimed_by_elevated_layer(pos: Vector3) -> bool:
	if _layers.is_empty():
		return false
	for layer_id in _layers:
		var layer: Node3D = _layers[layer_id]
		if not is_instance_valid(layer):
			continue
		var level_y := float(layer.get(&"level_y"))
		var local_pos := layer.to_local(pos) if layer.is_inside_tree() else pos
		if absf(local_pos.y - level_y) >= ELEVATION_BAND_M:
			continue
		var local_xz := Vector2(local_pos.x, local_pos.z)
		if (
			not layer.has_method(&"contains_xz")
			or bool(layer.call(&"contains_xz", local_xz, LAYER_FOOTPRINT_MARGIN_M))
		):
			return true
	return false


## Push the current disturbance state onto the shared Layer 0 water material and every registered
## elevated WaterLayer, at most once per frame (unless `force` is true for same-frame teardown)
## and only when it actually changed.
static func flush_disturbances(force: bool = false) -> void:
	if not force and Engine.get_process_frames() == _last_push_frame:
		return
	_prune_freed_bodies()
	_prune_freed_layers()
	var has_rain := _rain_intensity >= RAIN_MIN_INTENSITY
	if _submerged.is_empty() and not has_rain:
		if _cleared:
			return
		WaterGlbUtils.push_disturbance_points(build_disturbance_array())
		var empty_layer: Array[Vector4] = [Vector4.ZERO, Vector4.ZERO, Vector4.ZERO, Vector4.ZERO]
		for layer_id in _layers:
			var layer: Node3D = _layers[layer_id]
			if is_instance_valid(layer) and layer.has_method(&"set_disturbances"):
				layer.call(&"set_disturbances", empty_layer)
		_cleared = true
	else:
		WaterGlbUtils.push_disturbance_points(build_disturbance_array())
		for layer_id in _layers:
			var layer: Node3D = _layers[layer_id]
			if is_instance_valid(layer) and layer.has_method(&"set_disturbances"):
				layer.call(&"set_disturbances", build_disturbance_array_for_layer(layer))
		_cleared = false
	_last_push_frame = Engine.get_process_frames()


static func _prune_freed_layers() -> void:
	if _layers.is_empty():
		return
	var freed_ids: Variant = null
	for layer_id in _layers:
		if not is_instance_valid(_layers[layer_id]):
			if freed_ids == null:
				freed_ids = []
			freed_ids.append(layer_id)
	if freed_ids == null:
		return
	for layer_id in freed_ids:
		_layers.erase(layer_id)


## Drop any registered token whose body has been freed without a matching unregister()
## call (e.g. deleted mid-drag while still submerged -- see unregister()'s doc comment).
## Runs before the emptiness check in flush_disturbances() so a single freed body left
## behind can't keep _submerged permanently non-empty and the registry pushing every
## frame forever -- build_disturbance_array() already skips freed bodies per-call, but
## never removed them, so flush_disturbances() alone couldn't tell submerged had truly
## gone empty.
static func _prune_freed_bodies() -> void:
	if _submerged.is_empty():
		return
	# Allocated only once an invalid entry is found, so the idle path stays
	# allocation-free.
	var freed_ids: Variant = null
	for id in _submerged:
		if not is_instance_valid(_submerged[id]):
			if freed_ids == null:
				freed_ids = []
			freed_ids.append(id)
	if freed_ids == null:
		return
	for id in freed_ids:
		_submerged.erase(id)
		_refcounts.erase(id)


## Test-only: clear all registered tokens so tests don't leak state into each other
## (static var persists across test cases within the same run).
static func clear() -> void:
	_submerged.clear()
	_refcounts.clear()
	_layers.clear()
	_last_push_frame = -1
	_cleared = true
	_rain_intensity = 0.0
	_rain_center = Vector3.ZERO
	_rain_extent = 0.0
	_rain_clock = 0.0
