class_name WaterBodiesNative
extends RefCounted

## The one ClassDB door to TTWaterBodiesNative (native/src/water_bodies_native.{h,cpp}, backed by
## pure C++17 water_bodies_core.{h,cpp} in libttcore.a). No script names TTWaterBodiesNative as a
## GDScript type, so every script parses cleanly when the native library is absent and falls back
## bit-for-bit to GDScript.

const CLASS_NAME := "TTWaterBodiesNative"
const EXPECTED_VERSION := (
	"ttwater 4 cut bodies rgba16f_tiles flow_sdf debris hydrology " + "occlusion tile_merge"
)
const CAPABILITY_FLOW_SDF := "flow_sdf"
const CAPABILITY_DEBRIS := "debris"
const CAPABILITY_HYDROLOGY := "hydrology"
const CAPABILITY_OCCLUSION := "occlusion"
const CAPABILITY_TILE_MERGE := "tile_merge"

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


## Whether native pure C++17 PainterOcclusion rasterization & RGBAH packing is active.
static func occlusion_active() -> bool:
	if force_gdscript:
		return false
	var native := _instance()
	return native != null and String(native.call(&"version")).contains(CAPABILITY_OCCLUSION)


## Whether native C++17 water tile array merging & zero-COW rect ops are active.
static func tile_merge_active() -> bool:
	if force_gdscript:
		return false
	var native := _instance()
	return native != null and String(native.call(&"version")).contains(CAPABILITY_TILE_MERGE)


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


## Packs PainterOcclusion's Array-of-12-float marks into a flat PackedFloat32Array for C++17.
static func pack_occlusion_marks(marks: Array) -> PackedFloat32Array:
	var n := marks.size()
	var out := PackedFloat32Array()
	out.resize(n * 12)
	for i in n:
		var m: Array = marks[i]
		var base := i * 12
		for k in 12:
			out[base + k] = float(m[k])
	return out


## Bakes PainterOcclusion marks into `data_target` in place and optionally packs RGBA16F bytes via
## pure C++17 occlusion_core; {} when unavailable or version mismatched.
static func bake_occlusion(args: Dictionary, data_target: PackedFloat32Array) -> Dictionary:
	if not occlusion_active():
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"bake_occlusion", args, data_target)


## Merges cached CPU water tile surface arrays into one combined surface arrays payload natively;
## {} when unavailable or version mismatched.
static func merge_water_tile_arrays(member_arrays: Array) -> Dictionary:
	if not tile_merge_active():
		return {}
	var native := _instance()
	if native == null:
		return {}
	return native.call(&"merge_water_tile_arrays", member_arrays)


## Blits a float32 sub-rect from `src` into `dst` in place (zero full-grid copy when refcount == 1).
static func blit_rect_f32(
	dst: PackedFloat32Array,
	dst_size: Vector2i,
	src: PackedFloat32Array,
	src_size: Vector2i,
	dst_rect: Rect2i,
	src_pos: Vector2i,
	stride: int = 1
) -> bool:
	if not tile_merge_active():
		return false
	var native := _instance()
	if native == null:
		return false
	return bool(
		native.call(&"blit_rect_f32", dst, dst_size, src, src_size, dst_rect, src_pos, stride)
	)


## Crops a float32 sub-rect out of a 2D field natively; empty when unavailable.
static func crop_rect_f32(
	src: PackedFloat32Array, src_size: Vector2i, rect: Rect2i
) -> PackedFloat32Array:
	if not tile_merge_active():
		return PackedFloat32Array()
	var native := _instance()
	if native == null:
		return PackedFloat32Array()
	return native.call(&"crop_rect_f32", src, src_size, rect)


## Crops a byte sub-rect out of a 2D field natively; empty when unavailable.
static func crop_rect_u8(src: PackedByteArray, src_size: Vector2i, rect: Rect2i) -> PackedByteArray:
	if not tile_merge_active():
		return PackedByteArray()
	var native := _instance()
	if native == null:
		return PackedByteArray()
	return native.call(&"crop_rect_u8", src, src_size, rect)


## Copies a dirty rect between two identically sized packed arrays in place natively.
static func copy_field_rect(
	src: Variant, dst: Variant, grid: Vector2i, rect: Rect2i, stride: int = 1
) -> bool:
	if not tile_merge_active():
		return false
	var native := _instance()
	if native == null:
		return false
	return bool(native.call(&"copy_field_rect", src, dst, grid, rect, stride))


## Area-averages RG8 water flow down to `dst_size` natively; empty when unavailable.
static func downsample_flow_rg8(
	rg_flow: PackedByteArray, src_size: Vector2i, dst_size: Vector2i
) -> PackedByteArray:
	if not tile_merge_active():
		return PackedByteArray()
	var native := _instance()
	if native == null:
		return PackedByteArray()
	return native.call(&"downsample_flow_rg8", rg_flow, src_size, dst_size)


## Downsamples shore SDF (max per block so narrow channels stay wet) natively; empty if absent.
static func downsample_shore_sdf(
	shore: PackedFloat32Array, src_size: Vector2i, dst_size: Vector2i
) -> PackedFloat32Array:
	if not tile_merge_active():
		return PackedFloat32Array()
	var native := _instance()
	if native == null:
		return PackedFloat32Array()
	return native.call(&"downsample_shore_sdf", shore, src_size, dst_size)


## Pure GDScript fallback for PainterOcclusion rasterization & dirty-rect diffing (used when
## TTWaterBodiesNative is absent or WaterBodiesNative.force_gdscript is true). Matches C++17
## occlusion_core bit-for-bit.
static func join_occlusion_rects(rects: Array[Rect2i]) -> Array[Rect2i]:
	var out: Array[Rect2i] = []
	for rect: Rect2i in rects:
		if not rect.has_area():
			continue
		var grown := rect
		var k := out.size() - 1
		while k >= 0:
			if out[k].intersects(grown):
				grown = grown.merge(out[k])
				out.remove_at(k)
				k = out.size()
			k -= 1
		out.append(grown)
	return out


static func _occ_soft(reach: float, step: float) -> float:
	return maxf(0.45 * reach, 0.5 * step)


static func _occ_texels(
	origin: Vector2, size: Vector2i, step: float, x: float, z: float, ex: float, ez: float
) -> Rect2i:
	var i0 := maxi(0, floori((x - ex - origin.x) / step))
	var i1 := mini(size.x - 1, floori((x + ex - origin.x) / step))
	var j0 := maxi(0, floori((z - ez - origin.y) / step))
	var j1 := mini(size.y - 1, floori((z + ez - origin.y) / step))
	return Rect2i(i0, j0, maxi(i1 - i0 + 1, 0), maxi(j1 - j0 + 1, 0))


static func _occ_box_span(
	origin: Vector2,
	size: Vector2i,
	step: float,
	x: float,
	z: float,
	yaw: float,
	half: Vector2,
	far: float
) -> Rect2i:
	var cs := absf(cos(yaw))
	var sn := absf(sin(yaw))
	return _occ_texels(
		origin, size, step, x, z, cs * half.x + sn * half.y + far, sn * half.x + cs * half.y + far
	)


static func _occ_mark_span(origin: Vector2, size: Vector2i, step: float, mark: Array) -> Rect2i:
	if mark[0] == 0.0:
		var r: float = mark[7]
		var reach := r + _occ_soft(r, step)
		return _occ_texels(origin, size, step, mark[2], mark[3], reach, reach)
	var rx: float = mark[7]
	var ry: float = mark[8]
	var far := -INF
	if rx >= 0.0:
		far = rx + _occ_soft(rx, step)
	if ry >= 0.0:
		far = maxf(far, ry + _occ_soft(ry, step))
	return _occ_box_span(
		origin, size, step, mark[2], mark[3], mark[4], Vector2(mark[5], mark[6]), far
	)


static func raster_occlusion_disc(
	data: PackedFloat32Array,
	origin: Vector2,
	size: Vector2i,
	step: float,
	win: Rect2i,
	ch: int,
	x: float,
	z: float,
	r: float,
	weight: float = 1.0
) -> void:
	var band := _occ_soft(r, step)
	var reach := r + band
	var span := _occ_texels(origin, size, step, x, z, reach, reach).intersection(win)
	var full := maxf(r - band, 0.0)
	var full2 := full * full
	var reach2 := reach * reach
	for j in range(span.position.y, span.end.y):
		var dz := origin.y + (j + 0.5) * step - z
		var row := j * size.x
		for i in range(span.position.x, span.end.x):
			var dx := origin.x + (i + 0.5) * step - x
			var d2 := dx * dx + dz * dz
			if d2 >= reach2:
				continue
			var v := (1.0 if d2 <= full2 else 1.0 - smoothstep(r - band, reach, sqrt(d2))) * weight
			var at := (row + i) * 4 + ch
			if v > data[at]:
				data[at] = v


static func raster_occlusion_mark(
	data: PackedFloat32Array, origin: Vector2, size: Vector2i, step: float, win: Rect2i, mark: Array
) -> void:
	if mark[0] == 0.0:
		var weight: float = mark[9] if mark[9] > 0.0 else 1.0
		raster_occlusion_disc(
			data, origin, size, step, win, int(mark[1]), mark[2], mark[3], mark[7], weight
		)
		return
	var half := Vector2(mark[5], mark[6])
	var reach := Vector2(mark[7], mark[8])
	var r := clampf(float(mark[9]), 0.0, minf(half.x, half.y))
	var inner := half - Vector2(r, r)
	var lo := Vector2(reach.x - _occ_soft(reach.x, step), reach.y - _occ_soft(reach.y, step))
	var hi := Vector2(
		-INF if reach.x < 0.0 else reach.x + _occ_soft(reach.x, step),
		-INF if reach.y < 0.0 else reach.y + _occ_soft(reach.y, step)
	)
	var far := maxf(hi.x, hi.y)
	var yaw: float = mark[4]
	var cs := cos(yaw)
	var sn := sin(yaw)
	var span := _occ_box_span(origin, size, step, mark[2], mark[3], yaw, half, far).intersection(
		win
	)
	var foot := Vector2(mark[10], mark[11])
	var footed := foot.y > 0.0
	for j in range(span.position.y, span.end.y):
		var dz := origin.y + (j + 0.5) * step - float(mark[3])
		var row := j * size.x
		for i in range(span.position.x, span.end.x):
			var dx := origin.x + (i + 0.5) * step - float(mark[2])
			var lx := absf(dx * cs + dz * sn) - inner.x
			var lz := absf(-dx * sn + dz * cs) - inner.y
			var d := minf(maxf(lx, lz), 0.0) - r
			if lx > 0.0 or lz > 0.0:
				d += sqrt(maxf(lx, 0.0) ** 2 + maxf(lz, 0.0) ** 2)
			if d >= far:
				continue
			var at := (row + i) * 4
			var wrote := false
			if d < hi.x:
				var v := 1.0 if d <= lo.x else 1.0 - smoothstep(lo.x, hi.x, d)
				if v > data[at]:
					data[at] = v
					wrote = true
			if d < hi.y:
				var v := 1.0 if d <= lo.y else 1.0 - smoothstep(lo.y, hi.y, d)
				if v > data[at + 1]:
					data[at + 1] = v
					wrote = true
			if wrote and footed:
				data[at + 2] = foot.x
				data[at + 3] = foot.y


static func bake_occlusion_gdscript(
	origin: Vector2,
	size: Vector2i,
	step: float,
	marks: Array,
	prev_origin: Vector2,
	prev_size: Vector2i,
	prev_step: float,
	prev_marks: Array,
	data: PackedFloat32Array
) -> Dictionary:
	marks.sort()
	var whole := (
		origin != prev_origin
		or size != prev_size
		or not is_equal_approx(step, prev_step)
		or data.size() != size.x * size.y * 4
	)
	var dirty: Array[Rect2i] = []
	if not whole:
		if marks == prev_marks:
			return {"texels": 0, "data": data}
		var before := {}
		for m: Array in prev_marks:
			before[m] = true
		var after := {}
		var rects: Array[Rect2i] = []
		for m: Array in marks:
			after[m] = true
			if not before.has(m):
				rects.append(_occ_mark_span(origin, size, step, m))
		for m: Array in prev_marks:
			if not after.has(m):
				rects.append(_occ_mark_span(origin, size, step, m))
		dirty = [Rect2i(Vector2i.ZERO, size)] if rects.size() > 48 else join_occlusion_rects(rects)
		var area := 0
		for rect: Rect2i in dirty:
			area += rect.get_area()
		whole = area > 0.3 * size.x * size.y
	if whole:
		var fresh := PackedFloat32Array()
		fresh.resize(size.x * size.y * 4)
		var win := Rect2i(Vector2i.ZERO, size)
		for m: Array in marks:
			raster_occlusion_mark(fresh, origin, size, step, win, m)
		return {"texels": size.x * size.y, "data": fresh}
	var texels := 0
	for rect: Rect2i in dirty:
		var count := rect.size.x * 4
		for j in range(rect.position.y, rect.end.y):
			var at := (j * size.x + rect.position.x) * 4
			for k in count:
				data[at + k] = 0.0
		var lo := origin + Vector2(rect.position) * step
		var hi := origin + Vector2(rect.end) * step
		for m: Array in marks:
			var x: float = m[2]
			var z: float = m[3]
			var rch: float = m[5] + m[6] + 1.5 * maxf(m[7], m[8]) + step
			if x + rch < lo.x or x - rch > hi.x or z + rch < lo.y or z - rch > hi.y:
				continue
			raster_occlusion_mark(data, origin, size, step, rect, m)
		texels += rect.get_area()
	return {"texels": texels, "data": data}


## Packs up to 255 tokens into a 2 m spatial tile index grid (2 adjacent RGBA8 texels per tile =
## 8 1-based slots) and a 3 x N RGBA32F data table. Pure helper shared by PainterOcclusion.
static func pack_token_grid(
	tokens: PackedVector4Array,
	casts: PackedVector4Array,
	bodies: PackedVector4Array,
	max_tokens: int = 255,
	tok_tile_m: float = 2.0,
	tok_slots: int = 8,
	tok_grid_max_dim: int = 256
) -> Dictionary:
	var count := mini(tokens.size(), max_tokens)
	if count <= 0:
		return {}
	var boxes := PackedVector4Array()
	boxes.resize(count)
	var lo := Vector2(INF, INF)
	var hi := -lo
	for i in count:
		var t := tokens[i]
		var c := casts[i] if i < casts.size() else Vector4.ZERO
		var b := bodies[i] if i < bodies.size() else Vector4.ZERO
		var r := maxf(t.z, 0.05)
		var pad := maxf(maxf(r * 1.6, (maxf(b.z, b.w) if b.z > 0.0 else r) * 1.85), 0.5) + 0.35
		var end_p := Vector2(t.x, t.y) + (Vector2(c.x, c.y) if c.w > 0.0 else Vector2.ZERO)
		var p0 := Vector2(minf(t.x, end_p.x) - pad, minf(t.y, end_p.y) - pad)
		var p1 := Vector2(maxf(t.x, end_p.x) + pad, maxf(t.y, end_p.y) + pad)
		boxes[i] = Vector4(p0.x, p0.y, p1.x, p1.y)
		lo = lo.min(p0)
		hi = hi.max(p1)
	var ox := floorf(lo.x / tok_tile_m) * tok_tile_m
	var oz := floorf(lo.y / tok_tile_m) * tok_tile_m
	var span := Vector2(maxf(hi.x - ox, tok_tile_m), maxf(hi.y - oz, tok_tile_m))
	var inv_step := 1.0 / maxf(tok_tile_m, maxf(span.x, span.y) / float(tok_grid_max_dim))
	var gw := clampi(int(ceilf(span.x * inv_step)), 1, tok_grid_max_dim)
	var gh := clampi(int(ceilf(span.y * inv_step)), 1, tok_grid_max_dim)
	var grid_bytes := PackedByteArray()
	grid_bytes.resize(gw * gh * tok_slots)
	var data_vecs := PackedVector4Array()
	data_vecs.resize(count * 3)
	for i in count:
		var box := boxes[i]
		var tx0 := clampi(int(floorf((box.x - ox) * inv_step)), 0, gw - 1)
		var tz0 := clampi(int(floorf((box.y - oz) * inv_step)), 0, gh - 1)
		var tx1 := clampi(int(floorf((box.z - ox) * inv_step)), 0, gw - 1)
		var tz1 := clampi(int(floorf((box.w - oz) * inv_step)), 0, gh - 1)
		for tz in range(tz0, tz1 + 1):
			var row := tz * gw
			for tx in range(tx0, tx1 + 1):
				var base := (row + tx) * tok_slots
				for s in tok_slots:
					if grid_bytes[base + s] == 0:
						grid_bytes[base + s] = i + 1
						break
		data_vecs[i * 3] = tokens[i]
		data_vecs[i * 3 + 1] = casts[i] if i < casts.size() else Vector4.ZERO
		data_vecs[i * 3 + 2] = bodies[i] if i < bodies.size() else Vector4.ZERO
	return {
		"origin": Vector2(ox, oz),
		"size": Vector2i(gw, gh),
		"tex_size": Vector2i(gw * 2, gh),
		"inv_step": inv_step,
		"grid_bytes": grid_bytes,
		"data_bytes": data_vecs.to_byte_array(),
	}


## Zero-COW in-place shore distance transform (exact global coordinates, bit-identical to
## WaterFieldNative.shore, mutating `shore_target` in place when refcount == 1).
static func water_shore_inplace(args: Dictionary, shore_target: PackedFloat32Array) -> bool:
	if not tile_merge_active():
		return false
	var native := _instance()
	if native == null:
		return false
	return bool(native.call(&"water_shore_inplace", args, shore_target))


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
