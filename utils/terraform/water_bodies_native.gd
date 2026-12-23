class_name WaterBodiesNative
extends RefCounted

## The one ClassDB door to TTWaterBodiesNative (native/src/water_bodies_native.{h,cpp}, backed by
## pure C++17 water_bodies_core.{h,cpp} in libttcore.a). No script names TTWaterBodiesNative as a
## GDScript type, so every script parses cleanly when the native library is absent and falls back
## bit-for-bit to GDScript.

const CLASS_NAME := "TTWaterBodiesNative"
const EXPECTED_VERSION := "ttwater 3 cut bodies rgba16f_tiles flow_sdf debris hydrology"
const CAPABILITY_FLOW_SDF := "flow_sdf"
const CAPABILITY_DEBRIS := "debris"
const CAPABILITY_HYDROLOGY := "hydrology"

## Test/benchmark seam: forces GDScript fallback even when the native library is loaded.
static var force_gdscript := false
## Expected version string checked once in _instance() (test seam for mismatch fallback tests).
static var expected_version := EXPECTED_VERSION

static var _mutex := Mutex.new()
static var _native: Object = null
static var _checked := false


## Whether the native class is registered and matches the expected version stamp.
static func available() -> bool:
	return _instance() != null


## Resets the cached native probe (used by version-mismatch fallback tests).
static func reset_cache() -> void:
	_mutex.lock()
	_native = null
	_checked = false
	_mutex.unlock()


## Whether native water-body cuts and RGBA16F tile packing are active.
static func active() -> bool:
	return not force_gdscript and available()


## Whether native Bridson SDF obstacle-wrapping water flow baking is active (validates both
## version() exact stamp match and the flow_sdf capability token).
static func flow_active() -> bool:
	if force_gdscript:
		return false
	var native := _instance()
	return native != null and String(native.call(&"version")).contains(CAPABILITY_FLOW_SDF)


## Whether native C++17 floating water debris advection is active.
static func debris_active() -> bool:
	if force_gdscript:
		return false
	var native := _instance()
	return native != null and String(native.call(&"version")).contains(CAPABILITY_DEBRIS)


## Whether native C++17 deterministic Priority-Flood spring/basin hydrology is active (validates
## both exact version() stamp match and the hydrology capability token).
static func hydrology_active() -> bool:
	if force_gdscript:
		return false
	var native := _instance()
	return native != null and String(native.call(&"version")).contains(CAPABILITY_HYDROLOGY)


## The loaded library's water-bodies build stamp, or "" when absent.
static func version() -> String:
	var native := _instance()
	return String(native.call(&"version")) if native != null else ""


## Cuts one tile of water collision faces and zones natively; {} when unavailable.
static func cut_tile(
	h: PackedFloat32Array,
	wl: PackedFloat32Array,
	grid: Vector2i,
	origin: Vector2,
	step: Vector2,
	tile: Vector2i,
	tile_size: int = 32
) -> Dictionary:
	if force_gdscript:
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"cut_tile", h, wl, grid, origin, step, tile, tile_size)


## Cuts a batch of tiles natively in one call (Vector2i -> {"faces", "zones"}); {} when unavailable.
static func cut_tiles(
	h: PackedFloat32Array,
	wl: PackedFloat32Array,
	grid: Vector2i,
	origin: Vector2,
	step: Vector2,
	tiles: Array,
	tile_size: int = 32
) -> Dictionary:
	if force_gdscript:
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"cut_tiles", h, wl, grid, origin, step, tiles, tile_size)


## Packs padded RGBA16F fld_a/fld_b tile bytes natively; {} when unavailable.
static func pack_water_tiles(args: Dictionary) -> Dictionary:
	if force_gdscript:
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"pack_water_tiles", args)


## Packs padded RGBA16F fld_arr arrival tile bytes natively; {} when unavailable.
static func pack_arrival_tiles(
	arr_data: PackedFloat32Array,
	grid: Vector2i,
	tiles: Array,
	base_t: float,
	none_t: float = -1.0e9,
	tile_size: int = 64,
	pad: int = 1
) -> Dictionary:
	if force_gdscript:
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"pack_arrival_tiles", arr_data, grid, tiles, base_t, none_t, tile_size, pad)


## Bakes RG8 or RGBA8 Bridson SDF obstacle-wrapping water flow natively; empty when unavailable.
static func bake_water_flow(args: Dictionary) -> PackedByteArray:
	if not flow_active():
		return PackedByteArray()
	var native := _instance()
	if native == null:
		return PackedByteArray()
	return native.call(&"bake_water_flow", args)


## Wraps an existing RG8 flow field around static river obstacles into RGBA8 natively; empty when
## unavailable.
static func wrap_water_flow_rgba8(args: Dictionary) -> PackedByteArray:
	if not flow_active():
		return PackedByteArray()
	var native := _instance()
	if native == null:
		return PackedByteArray()
	return native.call(&"wrap_water_flow_rgba8", args)


static func debris_sync(handle: int, args: Dictionary) -> Dictionary:
	if not debris_active():
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"debris_sync", handle, args)


static func debris_retone(handle: int, palette: PackedColorArray) -> PackedFloat32Array:
	if not debris_active():
		return PackedFloat32Array()
	var native := _instance()
	if native == null:
		return PackedFloat32Array()
	return native.call(&"debris_retone", handle, palette)


static func debris_step(handle: int, dt: float) -> PackedFloat32Array:
	if not debris_active():
		return PackedFloat32Array()
	var native := _instance()
	if native == null:
		return PackedFloat32Array()
	return native.call(&"debris_step", handle, dt)


static func debris_set_particle(handle: int, index: int, pos: Vector2, vel: Vector2) -> void:
	if not debris_active():
		return
	var native := _instance()
	if native != null:
		native.call(&"debris_set_particle", handle, index, pos, vel)


static func debris_particle_xz(handle: int, index: int) -> Vector2:
	if not debris_active():
		return Vector2.ZERO
	var native := _instance()
	if native == null:
		return Vector2.ZERO
	return native.call(&"debris_particle_xz", handle, index)


static func debris_destroy(handle: int) -> void:
	if handle <= 0:
		return
	var native := _instance()
	if native != null:
		native.call(&"debris_destroy", handle)


## Solves deterministic Barnes (2014) Priority-Flood spring/basin flooding & spill-saddle routing
## natively via TTWaterBodiesNative; {} when unavailable or version mismatched.
static func solve_spring_basin(args: Dictionary) -> Dictionary:
	if not hydrology_active():
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"solve_spring_basin", args)


static func _instance() -> Object:
	_mutex.lock()
	if _checked:
		var cached := _native
		_mutex.unlock()
		return cached
	_checked = true
	if ClassDB.class_exists(CLASS_NAME):
		var obj: Object = ClassDB.instantiate(CLASS_NAME)
		if obj != null and String(obj.call(&"version")) == expected_version:
			_native = obj
	var native := _native
	_mutex.unlock()
	return native
