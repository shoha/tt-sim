class_name PainterWaterPack
extends RefCounted
## The painted water field's sparse tiled RGBA16F Texture2DArray pool (`fld_a`, `fld_b`, and
## lazily `fld_arr`) plus a compact 2D tile-index LUT (`fld_lut`, FORMAT_RGF).
##
## Instead of uploading whole-map RGBAF ImageTextures on every held stroke (50 MB/frame at 320 m,
## 128 MB/frame at 512 m), the sample grid is partitioned into TILE x TILE (64 x 64) tiles padded
## by PAD = 1 texel on all four sides (66 x 66 FORMAT_RGBAH = 34,848 bytes/layer). Slices are
## allocated ONLY for tiles containing wet water or shore reach, reclaimed when tiles dry out, and
## capped at MAX_SLICES (1,024 — safely under Metal's 2,048 Texture2DArray layer ceiling).
##
## Per-tile flow_u centering: `fld_lut.r` stores `slice + 1` (0 = dry), and `fld_lut.g` stores
## each tile's 32-bit float `u_base` so `fld_b.r` holds `(flow_u - u_base) * w_flow` in RGBA16F
## with < 4 mm precision even on 512 m+ rivers, reconstructed seamlessly in the shader.
## Arrival (`fld_arr`) encodes `(rise, floor(start - arr_base_t), fract(start - arr_base_t), 0)`
## in RGBA16F (< 0.5 ms precision at any p_clock), updated only on dirty tiles via update_layer().

const TILE := 64
const PAD := 1
const LAYER_SIZE := TILE + 2 * PAD
const MAX_SLICES := 1024
const INITIAL_SLICES := 16
const LAYER_BYTES := LAYER_SIZE * LAYER_SIZE * 8
const ARR_NONE_G := -1024.0
const DRY_SHORE_EPS := 1.0e-3

## Test seam: tests set it true so every incremental pack taken is compared tile-for-tile with a
## whole pack of the same field; `checked` counts them and `mismatches` those that differed.
static var verify := false
static var checked := 0
static var mismatches := 0

var tex_a: Texture2DArray = null
var tex_b: Texture2DArray = null
var tex_arr: Texture2DArray = null
var tex_lut: ImageTexture = null

## Telemetry for tests and benchmarks.
var last_upload_bytes := 0
var last_uploaded_tiles := 0
var reclaimed_slices := 0

var _grid_size := Vector2i.ZERO
var _tiles_dim := Vector2i.ZERO
var _capacity := 0
var _next_slice := 0
var _tile_to_slice: Dictionary = {}
var _tile_u_base: Dictionary = {}
var _free_slices := PackedInt32Array()
var _cpu_a: Array[Image] = []
var _cpu_b: Array[Image] = []
var _cpu_arr: Array[Image] = []
var _lut_data := PackedFloat32Array()
var _arr_base_t := 0.0
var _cap_warned := false
var _pending_dirty: Dictionary = {}
var _pending_cleared_arr: Dictionary = {}
var _lut_dirty := false
var _needs_recreate := false


## Whether a follow of a field of `size` may pack only dirty tiles: the pool holds that grid.
func can_band(size: Vector2i) -> bool:
	return _grid_size == size and _capacity > 0


## Number of currently allocated wet/shore slices in the pool.
func active_slices() -> int:
	return _tile_to_slice.size()


## Number of layers currently backing tex_a / tex_b (<= MAX_SLICES).
func allocated_slices() -> int:
	return _capacity


## Tile LUT dimensions (tiles_x, tiles_z).
func lut_size() -> Vector2i:
	return _tiles_dim


## Slice index for tile `tile`, or -1 when dry.
func slice_of(tile: Vector2i) -> int:
	return int(_tile_to_slice.get(tile, -1))


## Per-tile flow_u offset stored in fld_lut.g for `tile` (0.0 when dry or no flow).
func u_base_of(tile: Vector2i) -> float:
	return float(_tile_u_base.get(tile, 0.0))


## Current GPU VRAM footprint of the sparse pool + LUT, in bytes.
func vram_bytes() -> int:
	var arrays := 3 if tex_arr != null else 2
	return _capacity * LAYER_BYTES * arrays + _tiles_dim.x * _tiles_dim.y * 8


## Current arrival clock epoch (arr_base_t uniform).
func arr_base_t() -> float:
	return _arr_base_t


## Whether the lazy arrival Texture2DArray pool is allocated.
func has_arrival_pool() -> bool:
	return tex_arr != null


## Forgets the pool (a rebuild or detach): the next pack is whole.
func clear() -> void:
	tex_a = null
	tex_b = null
	tex_arr = null
	tex_lut = null
	_grid_size = Vector2i.ZERO
	_tiles_dim = Vector2i.ZERO
	_capacity = 0
	_next_slice = 0
	_tile_to_slice.clear()
	_tile_u_base.clear()
	_free_slices = PackedInt32Array()
	_cpu_a.clear()
	_cpu_b.clear()
	_cpu_arr.clear()
	_lut_data = PackedFloat32Array()
	_arr_base_t = 0.0
	last_upload_bytes = 0
	last_uploaded_tiles = 0
	reclaimed_slices = 0
	_cap_warned = false
	_pending_dirty.clear()
	_pending_cleared_arr.clear()
	_lut_dirty = false
	_needs_recreate = false


## Clears this pack's LUT bindings on `material` so a detached or rebuilt field leaves no stale
## `fld_lut` slices behind for live `wg_on` water or another map.
func unbind(material: Material) -> void:
	if material == null or not (material is ShaderMaterial):
		return
	var sm := material as ShaderMaterial
	if tex_lut == null or sm.get_shader_parameter(&"fld_lut") == tex_lut:
		sm.set_shader_parameter(&"fld_lut", null)
		sm.set_shader_parameter(&"fld_tiles", Vector2i.ZERO)


## Dimensions of the tile grid covering sample grid `size`.
static func tile_grid_size(size: Vector2i) -> Vector2i:
	if size.x < 1 or size.y < 1:
		return Vector2i.ZERO
	return Vector2i(ceili(float(size.x) / float(TILE)), ceili(float(size.y) / float(TILE)))


## All tile coordinates in a tile grid of `tiles_dim`.
static func all_tiles(tiles_dim: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for tz in tiles_dim.y:
		for tx in tiles_dim.x:
			out.append(Vector2i(tx, tz))
	return out


## Tile coordinates whose padded (TILE + 2*PAD) region overlaps sample rect `rect`.
@warning_ignore("integer_division")
static func dirty_tiles_of(grid: Vector2i, rect: Rect2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if grid.x < 1 or grid.y < 1 or not rect.has_area():
		return out
	var grown := rect.grow(PAD).intersection(Rect2i(Vector2i.ZERO, grid))
	if not grown.has_area():
		return out
	var dims := tile_grid_size(grid)
	var tx0 := clampi(grown.position.x / TILE, 0, dims.x - 1)
	var tz0 := clampi(grown.position.y / TILE, 0, dims.y - 1)
	var tx1 := clampi((grown.end.x - 1) / TILE, tx0, dims.x - 1)
	var tz1 := clampi((grown.end.y - 1) / TILE, tz0, dims.y - 1)
	for tz in range(tz0, tz1 + 1):
		for tx in range(tx0, tx1 + 1):
			out.append(Vector2i(tx, tz))
	return out


## Packs `f` into sparse RGBA16F tiles (any thread): whole grid when `rect` has no area, else
## only tiles overlapping `rect` (+ PAD halo).
static func pack(f: WaterField, depth_floor: float, rect := Rect2i()) -> Dictionary:
	var is_whole := not rect.has_area()
	var dims := tile_grid_size(f.size)
	var tiles := all_tiles(dims) if is_whole else dirty_tiles_of(f.size, rect)
	var raw := _pack_tiles_raw(f, depth_floor, tiles)
	var packed_tiles := {}
	for tile: Vector2i in tiles:
		var item: Dictionary = raw.get(tile, {"active": false})
		if bool(item.get("active", false)):
			var img_a: Image = item["a"]
			var img_b: Image = item["b"]
			packed_tiles[tile] = {
				"active": true,
				"a": img_a,
				"b": img_b,
				"u_base": float(item.get("u_base", 0.0)),
			}
		elif not is_whole:
			packed_tiles[tile] = {"active": false}
	var out := {
		"whole": is_whole,
		"grid": f.size,
		"tiles": packed_tiles,
	}
	if not is_whole and verify:
		out["verify_whole"] = pack(f, depth_floor)
	return out


## Packs `arr`'s arrival data into RGBA16F tiles (any thread) relative to `base_t`.
## When `target_tiles` is an Array (including empty `[]`), only those tiles are packed; when null,
## all tiles (empty `rect`) or dirty tiles overlapping `rect` are packed.
static func pack_arrival(
	arr: PainterWaterArrival,
	rect: Rect2i,
	base_t: float,
	target_tiles: Variant = null
) -> Dictionary:
	var is_whole := not rect.has_area()
	var tiles: Array[Vector2i] = []
	if target_tiles is Array:
		tiles.assign(target_tiles)
	else:
		var dims := tile_grid_size(arr.size)
		tiles = all_tiles(dims) if is_whole else dirty_tiles_of(arr.size, rect)
	var out_tiles := {}
	if not tiles.is_empty() and arr.data.size() >= arr.size.x * arr.size.y * 2:
		var native := WaterBodiesNative.pack_arrival_tiles(
			arr.data, arr.size, tiles, base_t, PainterWaterArrival.NONE_T, TILE, PAD
		)
		if not native.is_empty():
			for tile: Vector2i in tiles:
				var bytes: PackedByteArray = native.get(tile, PackedByteArray())
				if bytes.size() == LAYER_BYTES:
					out_tiles[tile] = Image.create_from_data(
						LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAH, bytes
					)
		else:
			for tile: Vector2i in tiles:
				out_tiles[tile] = _pack_arrival_tile_gdscript(arr, tile, base_t)
	return {
		"whole": is_whole,
		"grid": arr.size,
		"base_t": base_t,
		"tiles": out_tiles,
	}


## Takes `packed` (pack() of `f`) into the sparse tile pool, updating ONLY dirty wet tiles via
## Texture2DArray.update_layer() and reclaiming dry tile slices. When `upload` is false, pending
## dirty slices and pool-growth state persist until the next `upload = true`, while any LUT
## reclamation to dry is still pushed to `tex_lut` so live `wg_on` water never sees stale slices.
func take(packed: Dictionary, f: WaterField, material: Material, upload: bool) -> void:
	last_upload_bytes = 0
	last_uploaded_tiles = 0
	var is_whole := bool(packed.get("whole", false))
	var packed_tiles: Dictionary = packed.get("tiles", {})
	if is_whole:
		if _grid_size != f.size or _capacity == 0:
			_reset_grid(f.size)
	elif not can_band(f.size):
		return

	# Pass 1: reclaim slices for tiles that are now dry (before allocating new slices).
	if is_whole:
		var to_free: Array[Vector2i] = []
		for tile: Vector2i in _tile_to_slice:
			var item: Variant = packed_tiles.get(tile)
			if item == null or not bool((item as Dictionary).get("active", false)):
				to_free.append(tile)
		for tile in to_free:
			_reclaim_tile(tile)
			_lut_dirty = true
	else:
		for tile: Vector2i in packed_tiles:
			var item: Dictionary = packed_tiles[tile]
			if not bool(item.get("active", false)) and _tile_to_slice.has(tile):
				_reclaim_tile(tile)
				_lut_dirty = true

	# Pass 2: count how many brand-new slices are required and ensure pool capacity.
	var new_needed := 0
	for tile: Vector2i in packed_tiles:
		var item: Dictionary = packed_tiles[tile]
		if bool(item.get("active", false)) and not _tile_to_slice.has(tile):
			new_needed += 1
	var target_total := _tile_to_slice.size() + new_needed
	if _ensure_capacity(target_total):
		_needs_recreate = true

	# Pass 3: stage tile images and accumulate dirty slices for layer uploads.
	for tile: Vector2i in packed_tiles:
		var item: Dictionary = packed_tiles[tile]
		if not bool(item.get("active", false)):
			continue
		var is_new := not _tile_to_slice.has(tile)
		var sl: int
		if is_new:
			sl = _alloc_slice()
			if sl < 0:
				if not _cap_warned:
					_cap_warned = true
					push_warning(
						"PainterWaterPack: reached MAX_SLICES (%d); extra wet tiles skipped"
						% MAX_SLICES
					)
				continue
			_tile_to_slice[tile] = sl
			_tile_u_base[tile] = float(item.get("u_base", 0.0))
			_set_lut_entry(tile, sl + 1, float(item.get("u_base", 0.0)))
			_lut_dirty = true
			if tex_arr != null:
				_cpu_arr[sl] = _blank_arr_image()
				_pending_cleared_arr[sl] = true
		else:
			sl = int(_tile_to_slice[tile])
			var new_u := float(item.get("u_base", 0.0))
			var old_u := float(_tile_u_base.get(tile, 0.0))
			if not is_equal_approx(new_u, old_u):
				_tile_u_base[tile] = new_u
				_set_lut_entry(tile, sl + 1, new_u)
				_lut_dirty = true
		_cpu_a[sl] = item["a"]
		_cpu_b[sl] = item["b"]
		_pending_dirty[sl] = true

	if packed.has("verify_whole"):
		_check(packed["verify_whole"])

	if upload:
		_upload(f, material)
	elif _lut_dirty and tex_lut != null and material is ShaderMaterial:
		_upload_lut(material as ShaderMaterial)


## Uploads dirty arrival tiles into the lazy sparse `fld_arr` Texture2DArray pool and sets arrival
## uniforms on `material`.
func take_arrival(
	packed_arr: Dictionary,
	end_t: float,
	material: Material,
	arr_fallback: PainterWaterArrival = null
) -> void:
	if _capacity == 0 or material == null or not (material is ShaderMaterial):
		return
	var sm := material as ShaderMaterial
	var new_base := float(packed_arr.get("base_t", 0.0))
	var is_whole := bool(packed_arr.get("whole", false))
	var arr_tiles: Dictionary = packed_arr.get("tiles", {})
	var created_arr := false
	if tex_arr == null:
		_cpu_arr.clear()
		var blank := _blank_arr_image()
		for _i in _capacity:
			_cpu_arr.append(blank)
		created_arr = true
		if not is_whole and arr_fallback != null and not _tile_to_slice.is_empty():
			var active_list: Array[Vector2i] = []
			active_list.assign(_tile_to_slice.keys())
			var full := pack_arrival(arr_fallback, Rect2i(), new_base, active_list)
			arr_tiles = full["tiles"]
	elif not is_whole and absf(new_base - _arr_base_t) > 1.0e-4 and arr_fallback != null:
		var active_list: Array[Vector2i] = []
		active_list.assign(_tile_to_slice.keys())
		var full := pack_arrival(arr_fallback, Rect2i(), new_base, active_list)
		arr_tiles = full["tiles"]
	_arr_base_t = new_base

	var updated_slices := PackedInt32Array()
	for tile: Vector2i in arr_tiles:
		var sl: int = _tile_to_slice.get(tile, -1)
		if sl < 0 or sl >= _capacity:
			continue
		var img: Image = arr_tiles[tile]
		if img == null:
			continue
		_cpu_arr[sl] = img
		updated_slices.append(sl)

	if created_arr or tex_arr.get_layers() != _capacity:
		tex_arr = Texture2DArray.new()
		tex_arr.create_from_images(_cpu_arr)
		last_upload_bytes += _capacity * LAYER_BYTES
		_pending_cleared_arr.clear()
	else:
		for sl in updated_slices:
			tex_arr.update_layer(_cpu_arr[sl], sl)
			_pending_cleared_arr.erase(sl)
			last_upload_bytes += LAYER_BYTES

	sm.set_shader_parameter(&"fld_arr", tex_arr)
	sm.set_shader_parameter(&"arr_on", true)
	sm.set_shader_parameter(&"arr_end", end_t)
	sm.set_shader_parameter(&"arr_base_t", _arr_base_t)


func _reset_grid(size: Vector2i) -> void:
	_grid_size = size
	_tiles_dim = tile_grid_size(size)
	_capacity = 0
	_next_slice = 0
	_tile_to_slice.clear()
	_tile_u_base.clear()
	_free_slices = PackedInt32Array()
	_cpu_a.clear()
	_cpu_b.clear()
	_cpu_arr.clear()
	tex_a = null
	tex_b = null
	tex_arr = null
	tex_lut = null
	_lut_data = PackedFloat32Array()
	_lut_data.resize(maxi(_tiles_dim.x * _tiles_dim.y * 2, 2))
	_cap_warned = false
	_pending_dirty.clear()
	_pending_cleared_arr.clear()
	_lut_dirty = false
	_needs_recreate = true


func _ensure_capacity(needed: int) -> bool:
	var capped := mini(needed, MAX_SLICES)
	if _capacity >= maxi(capped, 1):
		return false
	var target := maxi(_capacity, INITIAL_SLICES) if capped > 0 else 1
	while target < capped and target < MAX_SLICES:
		target = mini(target * 2, MAX_SLICES)
	target = clampi(target, 1, MAX_SLICES)
	var blank_a := _blank_a_image()
	var blank_b := _blank_b_image()
	var blank_arr := _blank_arr_image() if tex_arr != null else null
	while _cpu_a.size() < target:
		_cpu_a.append(blank_a)
		_cpu_b.append(blank_b)
		if blank_arr != null:
			_cpu_arr.append(blank_arr)
	_capacity = target
	return true


func _alloc_slice() -> int:
	if not _free_slices.is_empty():
		var sl := _free_slices[_free_slices.size() - 1]
		_free_slices.resize(_free_slices.size() - 1)
		return sl
	if _next_slice < _capacity:
		var sl := _next_slice
		_next_slice += 1
		return sl
	return -1


func _reclaim_tile(tile: Vector2i) -> void:
	var sl: int = _tile_to_slice[tile]
	_tile_to_slice.erase(tile)
	_tile_u_base.erase(tile)
	_set_lut_entry(tile, 0, 0.0)
	_free_slices.append(sl)
	reclaimed_slices += 1


func _set_lut_entry(tile: Vector2i, slice_plus_one: int, u_base: float) -> void:
	if tile.x < 0 or tile.y < 0 or tile.x >= _tiles_dim.x or tile.y >= _tiles_dim.y:
		return
	var idx := (tile.y * _tiles_dim.x + tile.x) * 2
	_lut_data[idx] = float(slice_plus_one)
	_lut_data[idx + 1] = u_base


func _upload(f: WaterField, material: Material) -> void:
	if material == null or not (material is ShaderMaterial):
		return
	var sm := material as ShaderMaterial
	var must_recreate := (
		_needs_recreate
		or tex_a == null
		or tex_b == null
		or tex_a.get_layers() != _capacity
		or tex_b.get_layers() != _capacity
	)
	if must_recreate:
		tex_a = Texture2DArray.new()
		tex_a.create_from_images(_cpu_a)
		tex_b = Texture2DArray.new()
		tex_b.create_from_images(_cpu_b)
		last_upload_bytes += _capacity * LAYER_BYTES * 2
		last_uploaded_tiles = _pending_dirty.size()
		if tex_arr != null:
			tex_arr = Texture2DArray.new()
			tex_arr.create_from_images(_cpu_arr)
			last_upload_bytes += _capacity * LAYER_BYTES
			sm.set_shader_parameter(&"fld_arr", tex_arr)
	else:
		for sl: int in _pending_dirty:
			tex_a.update_layer(_cpu_a[sl], sl)
			tex_b.update_layer(_cpu_b[sl], sl)
		last_uploaded_tiles = _pending_dirty.size()
		last_upload_bytes += _pending_dirty.size() * LAYER_BYTES * 2
		if tex_arr != null:
			if tex_arr.get_layers() != _capacity:
				tex_arr = Texture2DArray.new()
				tex_arr.create_from_images(_cpu_arr)
				last_upload_bytes += _capacity * LAYER_BYTES
				sm.set_shader_parameter(&"fld_arr", tex_arr)
			else:
				for sl: int in _pending_cleared_arr:
					tex_arr.update_layer(_cpu_arr[sl], sl)
					last_upload_bytes += LAYER_BYTES
	_needs_recreate = false
	_pending_dirty.clear()
	_pending_cleared_arr.clear()

	if tex_lut == null or _lut_dirty:
		_upload_lut(sm)

	sm.set_shader_parameter(&"fld_a", tex_a)
	sm.set_shader_parameter(&"fld_b", tex_b)
	sm.set_shader_parameter(&"fld_lut", tex_lut)
	sm.set_shader_parameter(&"fld_tiles", _tiles_dim)
	sm.set_shader_parameter(&"fld_origin", f.origin)
	sm.set_shader_parameter(&"fld_inv_step", Vector2.ONE / f.step)
	sm.set_shader_parameter(&"fld_dim", Vector2(f.size.x, f.size.y))


func _upload_lut(sm: ShaderMaterial) -> void:
	var lw := maxi(_tiles_dim.x, 1)
	var lh := maxi(_tiles_dim.y, 1)
	var lut_img := Image.create_from_data(
		lw, lh, false, Image.FORMAT_RGF, _lut_data.to_byte_array()
	)
	# LUT is tiny (<= 8.7 KB at 512 m) and only uploads when slice assignments or u_base change;
	# recreating keeps both GPU and headless get_image() in sync.
	tex_lut = ImageTexture.create_from_image(lut_img)
	last_upload_bytes += lw * lh * 8
	_lut_dirty = false
	sm.set_shader_parameter(&"fld_lut", tex_lut)
	sm.set_shader_parameter(&"fld_tiles", _tiles_dim)


## Compares the incremental pool state tile-for-tile against a whole pack of the same field.
func _check(whole: Dictionary) -> void:
	checked += 1
	var whole_tiles: Dictionary = whole.get("tiles", {})
	var dims := tile_grid_size(_grid_size)
	for tz in dims.y:
		for tx in dims.x:
			var tile := Vector2i(tx, tz)
			var want: Variant = whole_tiles.get(tile)
			var want_active := want != null and bool((want as Dictionary).get("active", false))
			var have_sl: int = _tile_to_slice.get(tile, -1)
			if want_active != (have_sl >= 0):
				mismatches += 1
				return
			if not want_active:
				continue
			var wa: Image = (want as Dictionary)["a"]
			var wb: Image = (want as Dictionary)["b"]
			var wu := float((want as Dictionary).get("u_base", 0.0))
			if (
				_cpu_a[have_sl].get_data() != wa.get_data()
				or _cpu_b[have_sl].get_data() != wb.get_data()
				or not is_equal_approx(float(_tile_u_base.get(tile, 0.0)), wu)
			):
				mismatches += 1
				return


static func _pack_tiles_raw(
	f: WaterField, depth_floor: float, tiles: Array[Vector2i]
) -> Dictionary:
	if tiles.is_empty():
		return {}
	if WaterBodiesNative.active():
		var native := WaterBodiesNative.pack_water_tiles(
			{
				"size": f.size,
				"w": f.w,
				"ew": f.ew,
				"depth": f.depth,
				"ground": f.ground,
				"energy": f.energy,
				"shore": f.shore,
				"steep": f.steep,
				"flow_u": f.flow_u,
				"foot": f.foot,
				"depth_floor": depth_floor,
				"shore_far": WaterField.SHORE_FAR,
				"no_flow_u": WaterField.NO_FLOW_U,
				"no_foot": WaterFieldStroke.NO_FOOT,
				"tile_size": TILE,
				"pad": PAD,
				"tiles": tiles,
			}
		)
		if not native.is_empty():
			var out := {}
			for tile: Vector2i in tiles:
				var item: Dictionary = native.get(tile, {"active": false})
				if bool(item.get("active", false)):
					var img_a := Image.create_from_data(
						LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAH, item["a"]
					)
					var img_b := Image.create_from_data(
						LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAH, item["b"]
					)
					out[tile] = {
						"active": true,
						"u_base": float(item.get("u_base", 0.0)),
						"a": img_a,
						"b": img_b,
					}
				else:
					out[tile] = {"active": false}
			return out
	return _pack_tiles_gdscript(f, depth_floor, tiles)


## Bit-exact GDScript fallback tile packer (used when TTWaterBodiesNative is absent or forced off).
static func _pack_tiles_gdscript(
	f: WaterField, depth_floor: float, tiles: Array[Vector2i]
) -> Dictionary:
	var out := {}
	var nx := f.size.x
	var nz := f.size.y
	var shore_dry_thresh := -WaterField.SHORE_FAR + DRY_SHORE_EPS
	var flow_thresh := WaterField.NO_FLOW_U * 0.5
	var foot_thresh := WaterFieldStroke.NO_FOOT * 0.5
	var w_arr := f.w
	var ew_arr := f.ew
	var depth_arr := f.depth
	var ground_arr := f.ground
	var energy_arr := f.energy
	var shore_arr := f.shore
	var steep_arr := f.steep
	var flow_arr := f.flow_u
	var foot_arr := f.foot
	for tile in tiles:
		var gx0 := tile.x * TILE - PAD
		var gz0 := tile.y * TILE - PAD
		var active := false
		var has_fall_u := false
		var fall_u_min := INF
		var fall_u_max := -INF
		var has_any_u := false
		var any_u_min := INF
		var any_u_max := -INF
		for lz in LAYER_SIZE:
			var gz := clampi(gz0 + lz, 0, nz - 1)
			var row := gz * nx
			for lx in LAYER_SIZE:
				var gx := clampi(gx0 + lx, 0, nx - 1)
				var idx := row + gx
				var valid_u := flow_arr[idx] > flow_thresh
				var valid_ft := foot_arr[idx] < foot_thresh
				if (
					w_arr[idx] != WaterGeometry.DRY
					or depth_arr[idx] > depth_floor
					or shore_arr[idx] > shore_dry_thresh
					or energy_arr[idx] > 0.0
					or steep_arr[idx] > 0.0
					or valid_u
					or valid_ft
				):
					active = true
				if valid_u:
					var u := flow_arr[idx]
					has_any_u = true
					any_u_min = minf(any_u_min, u)
					any_u_max = maxf(any_u_max, u)
					if valid_ft or steep_arr[idx] > 0.01:
						has_fall_u = true
						fall_u_min = minf(fall_u_min, u)
						fall_u_max = maxf(fall_u_max, u)
		if not active:
			out[tile] = {"active": false}
			continue
		var u_base := 0.0
		if has_fall_u:
			u_base = floorf(0.5 * (fall_u_min + fall_u_max))
		elif has_any_u:
			u_base = floorf(0.5 * (any_u_min + any_u_max))
		var fa := PackedFloat32Array()
		var fb := PackedFloat32Array()
		fa.resize(LAYER_SIZE * LAYER_SIZE * 4)
		fb.resize(LAYER_SIZE * LAYER_SIZE * 4)
		var dst := 0
		for lz in LAYER_SIZE:
			var gz := clampi(gz0 + lz, 0, nz - 1)
			var row := gz * nx
			for lx in LAYER_SIZE:
				var gx := clampi(gx0 + lx, 0, nx - 1)
				var idx := row + gx
				var d: float = (
					ew_arr[idx] - ground_arr[idx]
					if w_arr[idx] != WaterGeometry.DRY
					else depth_arr[idx]
				)
				fa[dst] = maxf(d, depth_floor)
				fa[dst + 1] = energy_arr[idx]
				fa[dst + 2] = shore_arr[idx]
				fa[dst + 3] = steep_arr[idx]
				if flow_arr[idx] > flow_thresh:
					fb[dst] = flow_arr[idx] - u_base
					fb[dst + 1] = 1.0
				if foot_arr[idx] < foot_thresh:
					fb[dst + 2] = foot_arr[idx]
					fb[dst + 3] = 1.0
				dst += 4
		var img_a := Image.create_from_data(
			LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAF, fa.to_byte_array()
		)
		img_a.convert(Image.FORMAT_RGBAH)
		var img_b := Image.create_from_data(
			LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAF, fb.to_byte_array()
		)
		img_b.convert(Image.FORMAT_RGBAH)
		out[tile] = {"active": true, "u_base": u_base, "a": img_a, "b": img_b}
	return out


static func _pack_arrival_tile_gdscript(
	arr: PainterWaterArrival, tile: Vector2i, base_t: float
) -> Image:
	var nx := arr.size.x
	var nz := arr.size.y
	var data := arr.data
	var none_thresh := PainterWaterArrival.NONE_T * 0.5
	var gx0 := tile.x * TILE - PAD
	var gz0 := tile.y * TILE - PAD
	var buf := PackedFloat32Array()
	buf.resize(LAYER_SIZE * LAYER_SIZE * 4)
	var dst := 0
	for lz in LAYER_SIZE:
		var gz := clampi(gz0 + lz, 0, nz - 1)
		var row := gz * nx
		for lx in LAYER_SIZE:
			var gx := clampi(gx0 + lx, 0, nx - 1)
			var idx := (row + gx) * 2
			var rise := data[idx]
			var start := data[idx + 1]
			if start <= none_thresh:
				buf[dst] = 0.0
				buf[dst + 1] = ARR_NONE_G
				buf[dst + 2] = 0.0
				buf[dst + 3] = 0.0
			else:
				var rel := start - base_t
				var fl := floorf(rel)
				buf[dst] = rise
				buf[dst + 1] = fl
				buf[dst + 2] = rel - fl
				buf[dst + 3] = 0.0
			dst += 4
	var img := Image.create_from_data(
		LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAF, buf.to_byte_array()
	)
	img.convert(Image.FORMAT_RGBAH)
	return img


static func _blank_a_image() -> Image:
	var img := Image.create_empty(LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAH)
	img.fill(Color(-0.3, 0.0, -WaterField.SHORE_FAR, 0.0))
	return img


static func _blank_b_image() -> Image:
	var img := Image.create_empty(LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAH)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	return img


static func _blank_arr_image() -> Image:
	var img := Image.create_empty(LAYER_SIZE, LAYER_SIZE, false, Image.FORMAT_RGBAH)
	img.fill(Color(0.0, ARR_NONE_G, 0.0, 0.0))
	return img


## `img` into `tex` (updated in place when the size and format match, else a new texture).
static func fill(tex: ImageTexture, img: Image) -> ImageTexture:
	if (
		tex != null
		and tex.get_width() == img.get_width()
		and tex.get_height() == img.get_height()
		and tex.get_format() == img.get_format()
	):
		tex.update(img)
		return tex
	return ImageTexture.create_from_image(img)
