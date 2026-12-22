class_name WaterBodiesNative
extends RefCounted

## The one ClassDB door to TTWaterBodiesNative (native/src/water_bodies_native.{h,cpp}, backed by
## pure C++17 water_bodies_core.{h,cpp} in libttcore.a). No script names TTWaterBodiesNative as a
## GDScript type, so every script parses cleanly when the native library is absent and falls back
## bit-for-bit to GDScript.

const CLASS_NAME := "TTWaterBodiesNative"
const EXPECTED_VERSION := "ttwater 1 cut bodies rgba16f_tiles"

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
