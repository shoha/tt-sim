class_name SkyNoiseLut
extends RefCounted

## Procedural seamless 256x256 RGBA8 cloud noise lookup table for painter_sky.gdshader.
##
## Generated deterministically once on first use (no checked-in binary/LFS assets, ~256 KB VRAM
## plus mip chain) and cached for the process lifetime:
##   - R: low-frequency Perlin-Worley billow base shape
##   - G: mid-frequency inverted Worley cellular erosion detail
##   - B: high-frequency wispy billow FBM
##   - A: stretched fibrous cirrus curl base
##
## Kept inside painter/ and referenced only by PainterScene so it stays off the start-up script
## graph (tests/unit/test_boot_graph.gd).

const SIZE := 256
const HALF_SIZE := SIZE >> 1
const HALF_MASK := HALF_SIZE - 1
const STRIPES := 8
const SEAM_SKIRT := 0.08

const SEED_BASE := 104729
const SEED_WORLEY := 224737
const SEED_BILLOW := 350377
const SEED_CIRRUS := 479909

static var _image: Image = null
static var _texture: ImageTexture = null
static var _last_build_usec: int = 0


## Returns the cached seamless 256x256 RGBA8 Image (generating it once on first call).
static func image() -> Image:
	if _image == null:
		_image = build_image()
	return _image


## Returns the cached ImageTexture backed by the seamless 256x256 RGBA8 LUT.
static func texture() -> ImageTexture:
	if _texture == null:
		_texture = ImageTexture.create_from_image(image())
	return _texture


## Microseconds spent inside the most recent build_image() call.
static func last_build_usec() -> int:
	return _last_build_usec


## Releases cached Image/ImageTexture references (primarily for deterministic test measurement).
static func clear_cache() -> void:
	_texture = null
	_image = null


## Builds a fresh deterministic seamless 256x256 RGBA8 cloud noise LUT image with mipmaps.
static func build_image() -> Image:
	var t0 := Time.get_ticks_usec()
	var noises := _make_noises()
	var inverts: Array[bool] = [false, true, false, false]
	# Worley cellular cells span ~33 px at 256x256, so generating G at 128x128 and periodically
	# bilinear-upsampling in _pack_stripe keeps zero wrap seam while cutting build time < 5 ms.
	var dims: Array[int] = [SIZE, HALF_SIZE, SIZE, SIZE]
	var channels: Array[Image] = [null, null, null, null]
	var on_main := OS.get_thread_caller_id() == OS.get_main_thread_id()

	if on_main:
		var gen_task := WorkerThreadPool.add_group_task(
			func(idx: int) -> void:
				var d: int = dims[idx]
				channels[idx] = noises[idx].get_seamless_image(
					d, d, inverts[idx], false, SEAM_SKIRT, true
				),
			4,
			-1,
			true
		)
		WorkerThreadPool.wait_for_group_task_completion(gen_task)
	else:
		for idx in 4:
			var d: int = dims[idx]
			channels[idx] = noises[idx].get_seamless_image(
				d, d, inverts[idx], false, SEAM_SKIRT, true
			)

	var dr := channels[0].get_data()
	var dg := channels[1].get_data()
	var db := channels[2].get_data()
	var da := channels[3].get_data()

	var stripes: Array[PackedByteArray] = []
	stripes.resize(STRIPES)
	var rows_per_stripe := SIZE / STRIPES

	if on_main:
		var pack_task := WorkerThreadPool.add_group_task(
			func(s: int) -> void:
				stripes[s] = _pack_rows(dr, dg, db, da, s * rows_per_stripe, rows_per_stripe),
			STRIPES,
			-1,
			true
		)
		WorkerThreadPool.wait_for_group_task_completion(pack_task)
	else:
		for s in STRIPES:
			stripes[s] = _pack_rows(dr, dg, db, da, s * rows_per_stripe, rows_per_stripe)

	var bytes := PackedByteArray()
	for s in STRIPES:
		bytes.append_array(stripes[s])

	var out := Image.create_from_data(SIZE, SIZE, false, Image.FORMAT_RGBA8, bytes)
	out.generate_mipmaps()
	_last_build_usec = Time.get_ticks_usec() - t0
	return out


static func _make_noises() -> Array[FastNoiseLite]:
	var base := FastNoiseLite.new()
	base.seed = SEED_BASE
	base.noise_type = FastNoiseLite.TYPE_SIMPLEX
	base.fractal_type = FastNoiseLite.FRACTAL_NONE
	base.frequency = 0.015

	var worley := FastNoiseLite.new()
	worley.seed = SEED_WORLEY
	worley.noise_type = FastNoiseLite.TYPE_CELLULAR
	worley.cellular_distance_function = FastNoiseLite.DISTANCE_EUCLIDEAN_SQUARED
	worley.cellular_return_type = FastNoiseLite.RETURN_DISTANCE
	worley.fractal_type = FastNoiseLite.FRACTAL_NONE
	# Doubled frequency on HALF_SIZE matches 0.030 cell wavelength at 256x256.
	worley.frequency = 0.060

	var billow := FastNoiseLite.new()
	billow.seed = SEED_BILLOW
	billow.noise_type = FastNoiseLite.TYPE_SIMPLEX
	billow.fractal_type = FastNoiseLite.FRACTAL_NONE
	billow.frequency = 0.056

	var cirrus := FastNoiseLite.new()
	cirrus.seed = SEED_CIRRUS
	cirrus.noise_type = FastNoiseLite.TYPE_SIMPLEX
	cirrus.fractal_type = FastNoiseLite.FRACTAL_NONE
	cirrus.frequency = 0.024

	return [base, worley, billow, cirrus]


static func _pack_rows(
	dr: PackedByteArray,
	dg: PackedByteArray,
	db: PackedByteArray,
	da: PackedByteArray,
	start_row: int,
	row_count: int
) -> PackedByteArray:
	var words := PackedInt32Array()
	words.resize(row_count * SIZE)
	var out_idx := 0
	for r_off in row_count:
		var y := start_row + r_off
		var row_base := y * SIZE
		var y0 := y >> 1
		var g_row0 := y0 * HALF_SIZE
		if (y & 1) == 0:
			for x0 in HALF_SIZE:
				var x1 := (x0 + 1) & HALF_MASK
				var g0 := dg[g_row0 + x0]
				var g1 := (g0 + dg[g_row0 + x1]) >> 1
				var i0 := row_base + (x0 << 1)
				var i1 := i0 + 1
				var r0 := (dr[i0] * 5 + g0 * 3) >> 3
				var r1 := (dr[i1] * 5 + g1 * 3) >> 3
				words[out_idx] = r0 | (g0 << 8) | (db[i0] << 16) | (da[i0] << 24)
				words[out_idx + 1] = r1 | (g1 << 8) | (db[i1] << 16) | (da[i1] << 24)
				out_idx += 2
		else:
			var g_row1 := ((y0 + 1) & HALF_MASK) * HALF_SIZE
			for x0 in HALF_SIZE:
				var x1 := (x0 + 1) & HALF_MASK
				var a0 := dg[g_row0 + x0]
				var a1 := dg[g_row0 + x1]
				var b0 := dg[g_row1 + x0]
				var b1 := dg[g_row1 + x1]
				var g0 := (a0 + b0) >> 1
				var g1 := (a0 + a1 + b0 + b1) >> 2
				var i0 := row_base + (x0 << 1)
				var i1 := i0 + 1
				var r0 := (dr[i0] * 5 + g0 * 3) >> 3
				var r1 := (dr[i1] * 5 + g1 * 3) >> 3
				words[out_idx] = r0 | (g0 << 8) | (db[i0] << 16) | (da[i0] << 24)
				words[out_idx + 1] = r1 | (g1 << 8) | (db[i1] << 16) | (da[i1] << 24)
				out_idx += 2
	return words.to_byte_array()
