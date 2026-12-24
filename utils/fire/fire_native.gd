class_name FireNative
extends RefCounted

## Thin ClassDB bridge to native/src/fire_native.{h,cpp} (TTFireNative), wrapping pure C++17
## native/core/fire_core.{h,cpp} with strict version + capability checks and a 100% clean
## GDScript fallback for every operation when the native extension is absent.
##
## GDScript never names TTFireNative as a type identifier so every script parses cleanly
## without the native library and the start-up script graph never grows.

const NATIVE_CLASS := &"TTFireNative"
const NATIVE_VERSION := "ttfire 1 sparse dirty_state clusters spread"
const REQUIRED_CAPS: Array[String] = ["sparse_plan", "dirty_state", "clusters", "spread_sim"]
const MAX_STATE_TEXELS := 512

static var _mutex := Mutex.new()
static var _cached: Object = null
static var _checked := false
static var _force_fallback := false


## True when TTFireNative is loaded and reports the exact expected version and capabilities.
static func is_available() -> bool:
	if _force_fallback:
		return false
	return _get_instance() != null


## The loaded native version string, or empty when unavailable.
static func native_version() -> String:
	var inst := _get_instance()
	if inst == null:
		return ""
	return String(inst.call(&"version"))


## Capabilities reported by TTFireNative, or empty when unavailable.
static func capabilities() -> PackedStringArray:
	var inst := _get_instance()
	if inst == null:
		return PackedStringArray()
	return inst.call(&"capabilities")


## Forces the GDScript fallback path (for parity tests; restore in after_each).
static func set_force_fallback(forced: bool) -> void:
	_force_fallback = forced


## Resets the cached singleton probe (for tests).
static func reset_cache() -> void:
	_mutex.lock()
	_cached = null
	_checked = false
	_mutex.unlock()


static func _get_instance() -> Object:
	if _force_fallback:
		return null
	_mutex.lock()
	if _checked:
		var cached := _cached
		_mutex.unlock()
		return cached
	_checked = true
	if ClassDB.class_exists(NATIVE_CLASS):
		var obj: Object = ClassDB.instantiate(NATIVE_CLASS)
		if obj != null and String(obj.call(&"version")) == NATIVE_VERSION:
			var caps: PackedStringArray = obj.call(&"capabilities")
			var ok := true
			for req in REQUIRED_CAPS:
				if not caps.has(req):
					ok = false
					break
			if ok:
				_cached = obj
	var out := _cached
	_mutex.unlock()
	return out


## Compact RG8 fire_state texture dimensions (1 texel/m, capped at MAX_STATE_TEXELS = 512 ->
## <= 0.5 MB VRAM even on 512 m maps). Pure.
static func state_size_for(extent_m: Vector2) -> Vector2i:
	return Vector2i(
		clampi(ceili(extent_m.x), 8, MAX_STATE_TEXELS),
		clampi(ceili(extent_m.y), 8, MAX_STATE_TEXELS)
	)


## Sample padding around a diff block that FireFires' LatticeWindow + PLACE_WARP can read. Pure.
static func block_pad_samples(step: Vector2) -> int:
	var min_step := maxf(minf(step.x, step.y), 1e-4)
	var reach_m := (
		FireField.PLACE_WARP.y
		+ (float(FireFires.MARGIN) + 1.0 + FireField.JITTER) * FireField.FLAME_SPACING_M
	)
	return ceili(reach_m / min_step) + 2


## Fast check whether any sample inside diff block `block` (grown by `pad_samples`) has
## `fire_mask >= ember_min`. Exact early-out for empty blocks.
static func block_has_fire(
	fire_mask: PackedByteArray,
	samples_x: int,
	samples_z: int,
	block: Vector2i,
	pad_samples: int,
	ember_min: int = FireField.EMBER_MIN
) -> bool:
	var inst := _get_instance()
	if inst != null:
		return bool(
			inst.call(
				&"block_has_fire",
				fire_mask,
				samples_x,
				samples_z,
				block.x,
				block.y,
				MaskStroke.BLOCK,
				pad_samples,
				ember_min
			)
		)
	return _block_has_fire_gd(fire_mask, samples_x, samples_z, block, pad_samples, ember_min)


static func _block_has_fire_gd(
	fire_mask: PackedByteArray,
	samples_x: int,
	samples_z: int,
	block: Vector2i,
	pad_samples: int,
	ember_min: int
) -> bool:
	if fire_mask.size() != samples_x * samples_z or samples_x <= 0 or samples_z <= 0:
		return false
	var rx0 := block.x * MaskStroke.BLOCK
	var rz0 := block.y * MaskStroke.BLOCK
	if rx0 < 0 or rz0 < 0 or rx0 >= samples_x or rz0 >= samples_z:
		return false
	var x0 := maxi(rx0 - pad_samples, 0)
	var z0 := maxi(rz0 - pad_samples, 0)
	var x1 := mini(mini(rx0 + MaskStroke.BLOCK, samples_x) + pad_samples, samples_x)
	var z1 := mini(mini(rz0 + MaskStroke.BLOCK, samples_z) + pad_samples, samples_z)
	for z in range(z0, z1):
		var row := z * samples_x
		for x in range(x0, x1):
			if fire_mask[row + x] >= ember_min:
				return true
	return false


## Sparse active-block scanner: returns only diff blocks intersecting `sample_rect` whose padded
## window contains at least one sample >= `ember_min`, in deterministic row order.
static func find_active_blocks(
	fire_mask: PackedByteArray,
	samples_x: int,
	samples_z: int,
	sample_rect: Rect2i,
	pad_samples: int,
	ember_min: int = FireField.EMBER_MIN
) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if fire_mask.size() != samples_x * samples_z or samples_x <= 0 or samples_z <= 0:
		return out
	var inst := _get_instance()
	if inst != null:
		var flat: PackedInt32Array = inst.call(
			&"find_active_blocks",
			fire_mask,
			samples_x,
			samples_z,
			sample_rect,
			MaskStroke.BLOCK,
			pad_samples,
			ember_min
		)
		@warning_ignore("integer_division")
		for k in flat.size() / 2:
			out.append(Vector2i(flat[k * 2], flat[k * 2 + 1]))
		return out
	return _find_active_blocks_gd(
		fire_mask, samples_x, samples_z, sample_rect, pad_samples, ember_min
	)


static func _find_active_blocks_gd(
	fire_mask: PackedByteArray,
	samples_x: int,
	samples_z: int,
	sample_rect: Rect2i,
	pad_samples: int,
	ember_min: int
) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var rect := sample_rect.intersection(Rect2i(0, 0, samples_x, samples_z))
	if not rect.has_area():
		return out
	var bs := MaskStroke.BLOCK
	@warning_ignore("integer_division")
	var b_cols := (samples_x + bs - 1) / bs
	@warning_ignore("integer_division")
	var b_rows := (samples_z + bs - 1) / bs
	@warning_ignore("integer_division")
	var bx0 := rect.position.x / bs
	@warning_ignore("integer_division")
	var bz0 := rect.position.y / bs
	@warning_ignore("integer_division")
	var bx1 := (rect.end.x - 1) / bs
	@warning_ignore("integer_division")
	var bz1 := (rect.end.y - 1) / bs
	# Fast 8-byte word scan skips zero runs across sparse 512 m maps.
	var hot := PackedByteArray()
	hot.resize(b_cols * b_rows)
	var any_hot := false
	var scan_x0 := maxi(bx0 * bs - pad_samples, 0)
	var scan_z0 := maxi(bz0 * bs - pad_samples, 0)
	var scan_x1 := mini((bx1 + 1) * bs + pad_samples, samples_x)
	var scan_z1 := mini((bz1 + 1) * bs + pad_samples, samples_z)
	var total_bytes := fire_mask.size()
	var aligned_bytes := total_bytes - (total_bytes & 7)
	var words := fire_mask.slice(0, aligned_bytes).to_int64_array()
	for z in range(scan_z0, scan_z1):
		var row := z * samples_x
		@warning_ignore("integer_division")
		var rbz := z / bs
		var x := scan_x0
		var end_x := scan_x1
		while x < end_x and ((row + x) & 7) != 0:
			if fire_mask[row + x] >= ember_min:
				@warning_ignore("integer_division")
				hot[rbz * b_cols + (x / bs)] = 1
				any_hot = true
			x += 1
		while x + 8 <= end_x and (row + x + 8) <= aligned_bytes:
			@warning_ignore("integer_division")
			if words[(row + x) >> 3] != 0:
				for k in 8:
					if fire_mask[row + x + k] >= ember_min:
						@warning_ignore("integer_division")
						hot[rbz * b_cols + ((x + k) / bs)] = 1
						any_hot = true
			x += 8
		while x < end_x:
			if fire_mask[row + x] >= ember_min:
				@warning_ignore("integer_division")
				hot[rbz * b_cols + (x / bs)] = 1
				any_hot = true
			x += 1
	if not any_hot:
		return out
	@warning_ignore("integer_division")
	var pad_blocks := (pad_samples + bs - 1) / bs
	for bz in range(bz0, bz1 + 1):
		var hz0 := maxi(bz - pad_blocks, 0)
		var hz1 := mini(bz + pad_blocks, b_rows - 1)
		for bx in range(bx0, bx1 + 1):
			var hx0 := maxi(bx - pad_blocks, 0)
			var hx1 := mini(bx + pad_blocks, b_cols - 1)
			var near_hot := false
			for hz in range(hz0, hz1 + 1):
				for hx in range(hx0, hx1 + 1):
					if hot[hz * b_cols + hx] != 0:
						near_hot = true
						break
				if near_hot:
					break
			if (
				near_hot
				and _block_has_fire_gd(
					fire_mask, samples_x, samples_z, Vector2i(bx, bz), pad_samples, ember_min
				)
			):
				out.append(Vector2i(bx, bz))
	return out


## Plans diff block `block` of `doc` via C++17 TTFireNative when available, else returns null
## so FireFires.plan_block executes its GDScript path.
static func plan_block(doc: MapDocument, block: Vector2i) -> Variant:
	var inst := _get_instance()
	if inst == null:
		return null
	return inst.call(
		&"plan_block",
		doc.fire_mask,
		doc.heights,
		doc.water_dressing,
		doc.samples_x(),
		doc.samples_z(),
		doc.extent_m(),
		doc.sample_step(),
		doc.map_seed,
		block.x,
		block.y
	)


## Incrementally updates only `dirty` texels of RG8 `heat_bytes` (2 bytes/texel) from
## `(heat, pools)`. Cuts 512 m per-dab packing from 104.3 ms -> < 0.5 ms.
static func pack_heat_bytes_rect(
	heat: PackedFloat32Array,
	pools: PackedFloat32Array,
	grid_size: Vector2i,
	dirty: Rect2i,
	heat_full_m: float,
	prev_bytes: PackedByteArray
) -> PackedByteArray:
	var inst := _get_instance()
	if inst != null:
		return inst.call(
			&"pack_heat_bytes_rect", heat, pools, grid_size, dirty, heat_full_m, prev_bytes
		)
	var count := grid_size.x * grid_size.y
	var out: PackedByteArray
	if prev_bytes.size() == count * 2:
		out = prev_bytes.duplicate()
	else:
		out = PackedByteArray()
		out.resize(count * 2)
	if heat.size() != count or count <= 0:
		return out
	var clip := dirty.intersection(Rect2i(Vector2i.ZERO, grid_size))
	if not clip.has_area():
		return out
	var scale := 255.0 / heat_full_m
	var with_pools := pools.size() == count
	for z in range(clip.position.y, clip.end.y):
		var row := z * grid_size.x
		for x in range(clip.position.x, clip.end.x):
			var idx := row + x
			out[idx * 2] = clampi(roundi(heat[idx] * scale), 0, 255)
			out[idx * 2 + 1] = clampi(roundi(pools[idx] * 255.0), 0, 255) if with_pools else 0
	return out


## Incrementally updates only `dirty` texels of the compact `<= 512x512` (<= 0.5 MB) RG8
## `fire_state` texture: R = active fire intensity, G = char progression (dried -> coal -> ash ->
## blackened).
# gdlint: disable=function-arguments-number
static func pack_fire_state_rect(
	fire_mask: PackedByteArray,
	char_mask: PackedByteArray,
	mask_size: Vector2i,
	heat: PackedFloat32Array,
	pools: PackedFloat32Array,
	heat_size: Vector2i,
	state_size: Vector2i,
	extent_m: Vector2,
	dirty: Rect2i,
	heat_full_m: float,
	prev_bytes: PackedByteArray
) -> PackedByteArray:
	var inst := _get_instance()
	if inst != null:
		return inst.call(
			&"pack_fire_state_rect",
			fire_mask,
			char_mask,
			mask_size,
			heat,
			pools,
			heat_size,
			state_size,
			extent_m,
			dirty,
			heat_full_m,
			prev_bytes
		)
	return _pack_fire_state_rect_gd(
		fire_mask,
		char_mask,
		mask_size,
		heat,
		pools,
		heat_size,
		state_size,
		extent_m,
		dirty,
		heat_full_m,
		prev_bytes
	)


# gdlint: disable=function-arguments-number
static func _pack_fire_state_rect_gd(
	fire_mask: PackedByteArray,
	char_mask: PackedByteArray,
	mask_size: Vector2i,
	heat: PackedFloat32Array,
	pools: PackedFloat32Array,
	heat_size: Vector2i,
	state_size: Vector2i,
	extent_m: Vector2,
	dirty: Rect2i,
	heat_full_m: float,
	prev_bytes: PackedByteArray
) -> PackedByteArray:
	var state_n := state_size.x * state_size.y
	var out: PackedByteArray
	if prev_bytes.size() == state_n * 2:
		out = prev_bytes.duplicate()
	else:
		out = PackedByteArray()
		out.resize(state_n * 2)
	if state_n <= 0:
		return out
	var clip := dirty.intersection(Rect2i(Vector2i.ZERO, state_size))
	if not clip.has_area():
		return out
	var has_mask := fire_mask.size() == mask_size.x * mask_size.y and mask_size.x >= 2
	var has_char := char_mask.size() == mask_size.x * mask_size.y and mask_size.x >= 2
	var has_heat := heat.size() == heat_size.x * heat_size.y and heat_size.x >= 2
	var has_pools := pools.size() == heat_size.x * heat_size.y and heat_size.x >= 2
	var inv_sw := 1.0 / float(state_size.x)
	var inv_sh := 1.0 / float(state_size.y)
	var inv_full := 1.0 / maxf(heat_full_m, 1e-6)
	var step_mx := extent_m.x / float(maxi(mask_size.x - 1, 1))
	var step_mz := extent_m.y / float(maxi(mask_size.y - 1, 1))
	var ring_sx := 1.6 / maxf(step_mx, 0.05)
	var ring_sz := 1.6 / maxf(step_mz, 0.05)
	for z in range(clip.position.y, clip.end.y):
		var vz := (float(z) + 0.5) * inv_sh
		var mz := vz * float(maxi(mask_size.y - 1, 0))
		var hz := vz * float(maxi(heat_size.y - 1, 0))
		var row := z * state_size.x
		for x in range(clip.position.x, clip.end.x):
			var vx := (float(x) + 0.5) * inv_sw
			var mx := vx * float(maxi(mask_size.x - 1, 0))
			var hx := vx * float(maxi(heat_size.x - 1, 0))
			var mask_val := (
				FireField._bilinear(fire_mask, mask_size.x, mask_size.y, Vector2(mx, mz))
				if has_mask
				else 0.0
			)
			var mask_n := mask_val / 255.0
			var char_ext := (
				FireField._bilinear(char_mask, mask_size.x, mask_size.y, Vector2(mx, mz)) / 255.0
				if has_char
				else 0.0
			)
			var pool_v := (
				clampf(_bilinear_f32(pools, heat_size.x, heat_size.y, hx, hz), 0.0, 1.0)
				if has_pools
				else 0.0
			)
			var heat_v := (
				clampf(_bilinear_f32(heat, heat_size.x, heat_size.y, hx, hz) * inv_full, 0.0, 1.0)
				if has_heat
				else 0.0
			)
			var o := (row + x) * 2
			if mask_n <= 0.002 and char_ext <= 0.002 and pool_v <= 0.002 and heat_v <= 0.002:
				var near_m := 0.0
				if has_mask:
					near_m = (
						maxf(
							maxf(
								FireField._bilinear(
									fire_mask, mask_size.x, mask_size.y, Vector2(mx + ring_sx, mz)
								),
								FireField._bilinear(
									fire_mask, mask_size.x, mask_size.y, Vector2(mx - ring_sx, mz)
								)
							),
							maxf(
								FireField._bilinear(
									fire_mask, mask_size.x, mask_size.y, Vector2(mx, mz + ring_sz)
								),
								FireField._bilinear(
									fire_mask, mask_size.x, mask_size.y, Vector2(mx, mz - ring_sz)
								)
							)
						)
						/ 255.0
					)
				out[o] = 0
				out[o + 1] = (
					0
					if near_m <= 0.05
					else clampi(roundi(clampf((near_m - 0.05) / 0.55, 0.0, 1.0) * 62.0), 0, 255)
				)
				continue
			var ember_lo := float(FireField.EMBER_MIN) * 0.65
			var ember_t := clampf((mask_val - ember_lo) / (255.0 - ember_lo), 0.0, 1.0)
			var fire_i := clampf(maxf(pool_v * 0.92 + heat_v * 0.25, ember_t * 0.55), 0.0, 1.0)
			var derived := 0.0
			if mask_n > 0.01 or pool_v > 0.02 or heat_v > 0.02:
				var burn_s := clampf(maxf(mask_n, maxf(pool_v * 0.85, heat_v * 0.75)), 0.0, 1.0)
				if burn_s < 0.16:
					derived = (burn_s / 0.16) * 0.25
				else:
					derived = 0.25 + clampf((burn_s - 0.16) / 0.84, 0.0, 1.0) * 0.55
			var char_p := clampf(maxf(derived, char_ext), 0.0, 1.0)
			out[o] = clampi(roundi(fire_i * 255.0), 0, 255)
			out[o + 1] = clampi(roundi(char_p * 255.0), 0, 255)
	return out


static func _bilinear_f32(grid: PackedFloat32Array, w: int, h: int, fx: float, fz: float) -> float:
	fx = clampf(fx, 0.0, float(w - 1))
	fz = clampf(fz, 0.0, float(h - 1))
	var x0 := mini(floori(fx), w - 2)
	var z0 := mini(floori(fz), h - 2)
	var tx := fx - x0
	var tz := fz - z0
	var i := z0 * w + x0
	var top := lerpf(grid[i], grid[i + 1], tx)
	var bot := lerpf(grid[i + w], grid[i + w + 1], tx)
	return lerpf(top, bot, tz)


## Fast C++ FireClusters computation (`burning` + `spots`), or null when unavailable so callers
## run the GDScript FireClusters path.
static func compute_clusters(flames: PackedFloat32Array, cell_m := FireClusters.CELL_M) -> Variant:
	var inst := _get_instance()
	if inst == null:
		return null
	return inst.call(&"compute_clusters", flames, cell_m)


## Deterministic 4 Hz fixed-step spread / fuel burnout / char progression / rain+water douse step.
## Uses TTFireNative when available and an exact bit-identical GDScript fallback otherwise.
# gdlint: disable=function-arguments-number
static func step_spread(
	fire_in: PackedByteArray,
	char_in: PackedByteArray,
	fuel_in: PackedByteArray,
	wet_mask: PackedByteArray,
	grid_size: Vector2i,
	map_seed: int,
	tick_index: int,
	dt: float,
	wind: Vector2,
	rain_intensity: float
) -> Dictionary:
	var inst := _get_instance()
	if inst != null:
		return inst.call(
			&"step_spread",
			fire_in,
			char_in,
			fuel_in,
			wet_mask,
			grid_size,
			map_seed,
			tick_index,
			dt,
			wind,
			rain_intensity
		)
	return _step_spread_gd(
		fire_in,
		char_in,
		fuel_in,
		wet_mask,
		grid_size,
		map_seed,
		tick_index,
		dt,
		wind,
		rain_intensity
	)


# gdlint: disable=function-arguments-number
static func _step_spread_gd(
	fire_in: PackedByteArray,
	char_in: PackedByteArray,
	fuel_in: PackedByteArray,
	wet_mask: PackedByteArray,
	grid_size: Vector2i,
	map_seed: int,
	tick_index: int,
	dt: float,
	wind: Vector2,
	rain_intensity: float
) -> Dictionary:
	var w := grid_size.x
	var h := grid_size.y
	var n := w * h
	if w <= 0 or h <= 0 or fire_in.size() != n or char_in.size() != n or fuel_in.size() != n:
		return {
			"fire": fire_in,
			"char_progress": char_in,
			"fuel": fuel_in,
			"changed_rect": Rect2i(),
			"active_cells": 0,
		}
	var fire := fire_in.duplicate()
	var ch := char_in.duplicate()
	var fuel := fuel_in.duplicate()
	var has_wet := wet_mask.size() == n
	var dt_c := clampf(dt, 0.01, 1.0)
	var rain := clampf(rain_intensity, 0.0, 1.0)
	var wind_len := wind.length()
	var wind_dir := wind / wind_len if wind_len > 1e-4 else Vector2.ZERO
	var wind_str := clampf(wind_len, 0.0, 2.0)
	var rain_spread_mul := 1.0 - 0.85 * rain
	var rain_douse := rain * 58.0 * dt_c
	var dx_arr: Array[int] = [-1, 0, 1, -1, 1, -1, 0, 1]
	var dz_arr: Array[int] = [-1, -1, -1, 0, 0, 1, 1, 1]
	var inv_d: Array[float] = [0.70710678, 1.0, 0.70710678, 1.0, 1.0, 0.70710678, 1.0, 0.70710678]
	var min_x := w
	var min_z := h
	var max_x := -1
	var max_z := -1
	var active := 0
	for z in h:
		var row := z * w
		for x in w:
			var idx := row + x
			var old_fire := fire_in[idx]
			var old_char := ch[idx]
			var old_fuel := fuel[idx]
			if has_wet and wet_mask[idx] >= FireField.WET_LINE_MIN:
				if old_fire != 0:
					fire[idx] = 0
					min_x = mini(min_x, x)
					min_z = mini(min_z, z)
					max_x = maxi(max_x, x)
					max_z = maxi(max_z, z)
				continue
			var new_fire := old_fire
			var new_char := old_char
			var new_fuel := old_fuel
			if old_fire >= FireField.EMBER_MIN:
				var burn_rate := maxi(1, roundi((float(old_fire) / 255.0) * 14.0 * dt_c))
				new_fuel = maxi(0, new_fuel - burn_rate)
				var char_step := maxi(1, roundi((float(old_fire) / 255.0) * 26.0 * dt_c))
				new_char = mini(255, new_char + char_step)
				if new_fuel > 48 and rain < 0.35:
					var grow := roundi((18.0 + 10.0 * wind_str) * (1.0 - rain) * dt_c)
					new_fire = mini(255, new_fire + grow)
				elif new_fuel <= 48:
					var decay := maxi(2, roundi(36.0 * dt_c))
					new_fire = maxi(0, new_fire - decay)
				if rain > 0.01:
					new_fire = maxi(0, new_fire - roundi(rain_douse))
				if new_fire < FireField.EMBER_MIN:
					new_fire = 0
					new_char = maxi(new_char, 210)
			elif old_fuel > 0 and rain_spread_mul > 0.05:
				var heat_in := 0.0
				for k in 8:
					var nx := x + dx_arr[k]
					var nz := z + dz_arr[k]
					if nx < 0 or nx >= w or nz < 0 or nz >= h:
						continue
					var nf := fire_in[nz * w + nx]
					if nf < FireField.FLAME_MIN:
						continue
					var to_x := float(-dx_arr[k]) * inv_d[k]
					var to_z := float(-dz_arr[k]) * inv_d[k]
					var align := to_x * wind_dir.x + to_z * wind_dir.y
					var bias := (
						1.0 + 1.4 * align * wind_str
						if align >= 0.0
						else maxf(0.35, 1.0 + 0.55 * align * wind_str)
					)
					heat_in += (float(nf) / 255.0) * inv_d[k] * bias
				if heat_in > 0.25:
					new_char = mini(64, maxi(new_char, roundi(heat_in * 24.0)))
					var prob := clampf(
						(
							heat_in
							* 0.22
							* rain_spread_mul
							* (float(old_fuel) / 255.0)
							* (dt_c / 0.25)
						),
						0.0,
						0.95
					)
					var roll := MaskBrush.sample_noise(
						map_seed ^ (tick_index * 2654435761), (x * 73856093) ^ (z * 19349663)
					)
					if roll < prob:
						new_fire = FireField.FLAME_MIN + int(roll * 31.0)
						new_char = maxi(new_char, 68)
			elif old_fire > 0:
				new_fire = 0
			new_fire = clampi(new_fire, 0, 255)
			new_char = clampi(new_char, 0, 255)
			new_fuel = clampi(new_fuel, 0, 255)
			if new_fire >= FireField.EMBER_MIN:
				active += 1
			if new_fire != old_fire or new_char != old_char or new_fuel != old_fuel:
				fire[idx] = new_fire
				ch[idx] = new_char
				fuel[idx] = new_fuel
				min_x = mini(min_x, x)
				min_z = mini(min_z, z)
				max_x = maxi(max_x, x)
				max_z = maxi(max_z, z)
	var changed := (
		Rect2i(min_x, min_z, max_x - min_x + 1, max_z - min_z + 1)
		if max_x >= min_x and max_z >= min_z
		else Rect2i()
	)
	return {
		"fire": fire,
		"char_progress": ch,
		"fuel": fuel,
		"changed_rect": changed,
		"active_cells": active,
	}
