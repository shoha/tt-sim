class_name VisibilityNative
extends RefCounted

## Thin ClassDB bridge to native/src/visibility_native.{h,cpp} (TTVisibilityNative), which wraps
## the pure engine-agnostic C++17 visibility_core.{h,cpp} library.
##
## GDScript never names TTVisibilityNative as a type identifier so every script parses cleanly even
## when the native extension has not been built, and the start-up script graph never grows.

const NATIVE_CLASS := &"TTVisibilityNative"
const NATIVE_VERSION := "ttvis 2 sweep2d los3d lightpool outlines bitset"

const HIT_NONE := 0
const HIT_WALL := 1
const HIT_SLAB := 2

static var _mutex := Mutex.new()
static var _cached: Object = null
static var _checked := false


## True when the native extension is loaded and exposes the expected TTVisibilityNative version.
static func is_available() -> bool:
	return _get_instance() != null


## The native TTVisibilityNative version string, or empty when unavailable.
static func native_version() -> String:
	var inst := _get_instance()
	if inst == null:
		return ""
	return String(inst.call(&"version"))


## Resets the cached singleton probe (used by tests if needed).
static func reset_cache() -> void:
	_mutex.lock()
	_cached = null
	_checked = false
	_mutex.unlock()


## Returns the raw TTVisibilityNative instance when available, or null.
static func native_instance() -> Object:
	return _get_instance()


static func _get_instance() -> Object:
	_mutex.lock()
	if _checked:
		var cached := _cached
		_mutex.unlock()
		return cached
	_checked = true
	if ClassDB.class_exists(NATIVE_CLASS):
		var obj: Object = ClassDB.instantiate(NATIVE_CLASS)
		if obj != null and String(obj.call(&"version")) == NATIVE_VERSION:
			_cached = obj
	var out := _cached
	_mutex.unlock()
	return out


## Exact 2D angular-sweep visibility polygon around `origin` up to `max_radius` against `segments`
## (pairs [a0, b0, a1, b1, ...] in map XZ). Returns ordered CCW vertices.
static func visibility_polygon_2d(
	origin: Vector2, max_radius: float, segments: PackedVector2Array
) -> PackedVector2Array:
	var inst := _get_instance()
	if inst != null:
		return inst.call(&"visibility_polygon_2d", origin, max_radius, segments)
	return _fallback_circle_poly(origin, max_radius)


## Exact 2D line-of-sight query between `origin` and `target` against `segments`.
static func test_los_2d(origin: Vector2, target: Vector2, segments: PackedVector2Array) -> bool:
	var inst := _get_instance()
	if inst != null:
		return bool(inst.call(&"test_los_2d", origin, target, segments))
	for i in range(0, segments.size() - 1, 2):
		var hit: Variant = Geometry2D.segment_intersects_segment(
			origin, target, segments[i], segments[i + 1]
		)
		if hit != null:
			var p: Vector2 = hit
			if p.distance_squared_to(origin) > 1e-8 and p.distance_squared_to(target) > 1e-8:
				return false
	return true


## Exact double-precision point-in-polygon check matching the C++ sweep boundary rules.
static func point_in_polygon_2d(
	point: Vector2, polygon: PackedVector2Array, include_boundary := true
) -> bool:
	var inst := _get_instance()
	if inst != null:
		return bool(inst.call(&"point_in_polygon_2d", point, polygon, include_boundary))
	return Geometry2D.is_point_in_polygon(point, polygon)


## Exact 3D eye-to-target segment intersection against vertical `wall_quads` (stride-7 floats:
## [ax, az, bx, bz, y_min, y_max, id, ...]) and horizontal `slabs` ([{y, thickness, outline,
## openings, id}]). Returns {visible, hit_t, hit_point, hit_kind, hit_id}.
static func test_los_3d(
	eye: Vector3, target: Vector3, wall_quads: PackedFloat32Array, slabs: Array
) -> Dictionary:
	var inst := _get_instance()
	if inst != null:
		return inst.call(&"test_los_3d", eye, target, wall_quads, slabs)
	return {
		"visible": true,
		"hit_t": 1.0,
		"hit_point": target,
		"hit_kind": HIT_NONE,
		"hit_id": -1,
	}


## Projects visible portions of upper-floor `openings` (at `slab_y`) from `eye` down onto
## `target_y`, clipped first by `upper_vis_poly` and then by `lower_segments`'s visibility polygon.
static func project_opening_visibility_2d(
	eye: Vector3,
	slab_y: float,
	target_y: float,
	max_radius: float,
	upper_vis_poly: PackedVector2Array,
	openings: Array,
	lower_segments: PackedVector2Array
) -> Array:
	var inst := _get_instance()
	if inst != null:
		return inst.call(
			&"project_opening_visibility_2d",
			eye,
			slab_y,
			target_y,
			max_radius,
			upper_vis_poly,
			openings,
			lower_segments
		)
	return []


## Fast C++ exact-visibility RGBA8 light-pool rasterizer for a dirty texel rectangle.
static func raster_light_pools_rect(
	grid_size: Vector2i,
	origin: Vector2,
	texel_m: float,
	dirty_rect: Rect2i,
	lights: Array,
	segments: PackedVector2Array,
	interior_mask: PackedByteArray,
	rgba_in: PackedByteArray,
	wall_soft_m := 0.2,
	near_m := 0.2
) -> PackedByteArray:
	var inst := _get_instance()
	if inst != null:
		return inst.call(
			&"raster_light_pools_rect",
			grid_size,
			origin,
			texel_m,
			dirty_rect,
			lights,
			segments,
			interior_mask,
			rgba_in,
			wall_soft_m,
			near_m
		)
	return rgba_in


## Fast C++ exact-visibility RGBA8 light-pool rasterizer with closed polygon `outlines` (size >= 3):
## a light strictly inside an outline is not stopped by it, while lights outside it are occluded.
static func raster_light_pools_outlines(
	grid_size: Vector2i,
	origin: Vector2,
	texel_m: float,
	dirty_rect: Rect2i,
	lights: Array,
	segments: PackedVector2Array,
	outlines: Array,
	rgba_in: PackedByteArray,
	wall_soft_m := 0.2,
	near_m := 0.2
) -> PackedByteArray:
	var inst := _get_instance()
	if inst != null:
		return inst.call(
			&"raster_light_pools_rect",
			grid_size,
			origin,
			texel_m,
			dirty_rect,
			lights,
			segments,
			PackedByteArray(),
			rgba_in,
			wall_soft_m,
			near_m,
			outlines
		)
	return rgba_in


## OR-rasterizes 2D `polygons` into a packed 1-bit-per-texel row-major bitset of `grid_size` over
## `[origin, origin + extent]`. Falls back to exact GDScript scanline fill when native is absent.
static func raster_polygons_bitset(
	grid_size: Vector2i,
	origin: Vector2,
	extent: Vector2,
	polygons: Array,
	bitset_in: PackedByteArray
) -> PackedByteArray:
	var inst := _get_instance()
	if inst != null:
		return inst.call(&"raster_polygons_bitset", grid_size, origin, extent, polygons, bitset_in)
	return _fallback_raster_polygons_bitset(grid_size, origin, extent, polygons, bitset_in)


static func _fallback_raster_polygons_bitset(
	grid_size: Vector2i,
	origin: Vector2,
	extent: Vector2,
	polygons: Array,
	bitset_in: PackedByteArray
) -> PackedByteArray:
	var gw := grid_size.x
	var gh := grid_size.y
	if gw <= 0 or gh <= 0 or extent.x <= 1e-6 or extent.y <= 1e-6:
		return PackedByteArray()
	var total := gw * gh
	var byte_count := (total + 7) >> 3
	var bits := bitset_in.duplicate()
	if bits.size() != byte_count:
		bits.resize(byte_count)
		bits.fill(0)
	var step_z := extent.y / float(gh)
	var inv_x := float(gw) / extent.x
	var inv_z := float(gh) / extent.y
	for raw_poly in polygons:
		if not raw_poly is PackedVector2Array:
			continue
		var poly: PackedVector2Array = raw_poly
		var n := poly.size()
		if n < 3:
			continue
		var min_z := poly[0].y
		var max_z := poly[0].y
		for i in range(1, n):
			min_z = minf(min_z, poly[i].y)
			max_z = maxf(max_z, poly[i].y)
		if max_z <= origin.y or min_z >= origin.y + extent.y:
			continue
		var iz0 := clampi(floori((min_z - origin.y) * inv_z - 0.5), 0, gh - 1)
		var iz1 := clampi(ceili((max_z - origin.y) * inv_z - 0.5), 0, gh - 1)
		for iz in range(iz0, iz1 + 1):
			var pz := origin.y + (float(iz) + 0.5) * step_z
			var xs: Array[float] = []
			var j := n - 1
			for i in n:
				var a := poly[j]
				var b := poly[i]
				if (a.y > pz) != (b.y > pz):
					xs.append(a.x + (pz - a.y) * (b.x - a.x) / (b.y - a.y))
				j = i
			if xs.size() < 2:
				continue
			xs.sort()
			var row_base := iz * gw
			for k in range(0, xs.size() - 1, 2):
				var ix0 := clampi(floori((xs[k] - origin.x) * inv_x - 0.5) + 1, 0, gw)
				var ix1 := clampi(ceili((xs[k + 1] - origin.x) * inv_x - 0.5), 0, gw)
				for ix in range(ix0, ix1):
					var bit := row_base + ix
					bits[bit >> 3] = bits[bit >> 3] | (1 << (bit & 7))
	return bits


static func _fallback_circle_poly(origin: Vector2, radius: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	if radius <= 1e-6:
		return out
	var sides := 32
	out.resize(sides)
	for i in sides:
		var th := (float(i) / float(sides)) * TAU
		out[i] = origin + Vector2(cos(th), sin(th)) * radius
	return out
