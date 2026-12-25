extends SceneTree

## PERF-6 RenderingDevice GPU compute spike & benchmark harness (docs/GPU_COMPUTE_SPIKE.md).
## Benchmarks Godot 4.7 #[compute] GLSL shaders for SHD and occ_map on Local RenderingDevice
## (upload + dispatch + sync + readback) and Main RenderingDevice zero-readback (Texture2DRD
## bound to a live ShaderMaterial, with adaptive K vs 2K burst timing) against C++17 baselines,
## plus CPU reference baselines for form_map and light_pool_tex.

const SCHEMA_VERSION := 1
const TILE_SIZE := 16
const MAX_PER_TILE := 128
const SHD_REACH := 6
const SHD_STAGES: Array[String] = [
	"shade_blur", "shade_smooth", "shade_gradient", "shade_steep", "shade_pack"
]
const SHADER_PATHS := {
	"shd_blur": "res://tools/bench/shaders/spike_shd_blur.glsl",
	"shd_pack": "res://tools/bench/shaders/spike_shd_pack.glsl",
	"occ_bin": "res://tools/bench/shaders/spike_occ_bin.glsl",
	"occ_raster": "res://tools/bench/shaders/spike_occ_raster.glsl"
}

var _started := false
var _frames := 0
var _start_msec := 0


func _initialize() -> void:
	_start_msec = Time.get_ticks_msec()


func _process(_delta: float) -> bool:
	_frames += 1
	if (Time.get_ticks_msec() - _start_msec) / 1000.0 > 600.0:
		printerr("PERF6| watchdog timeout after 600s")
		quit(3)
		return true
	if not _started and _frames >= 3:
		_started = true
		_run_cli.call_deferred()
	return false


static func _s(rel: String) -> Resource:
	return load("res://" + rel)


static func _r3(v: float) -> float:
	return round(v * 1000.0) / 1000.0


static func safe_mem_mb(raw: float) -> float:
	return -1.0 if (raw < 0.0 or raw > 1.0e15) else _r3(raw / 1048576.0)


static func parse_args(args: PackedStringArray) -> Dictionary:
	var c := {"out_path": "", "iters": 10, "warmup": 3, "frame_iters": 20, "frame_warmup": 8}
	c.merge({"quick": false, "cpu_only": false})
	for a: String in args:
		if a == "--quick":
			c.merge({"quick": true, "iters": 4, "warmup": 1, "frame_iters": 8}, true)
			c["frame_warmup"] = 3
		elif a == "--cpu-only":
			c["cpu_only"] = true
		elif a.begins_with("--out="):
			c["out_path"] = a.substr(6)
		elif a.begins_with("--iters="):
			c["iters"] = maxi(1, int(a.substr(8)))
	return c


static func stats_of(values: PackedFloat64Array) -> Dictionary:
	var n := values.size()
	if n == 0:
		return {"n": 0, "min_ms": 0.0, "mean_ms": 0.0, "median_ms": 0.0, "p95_ms": 0.0}
	var s := Array(values)
	s.sort()
	var total := 0.0
	for v: float in s:
		total += v
	var p95 := mini(n - 1, int(ceil(float(n) * 0.95)) - 1)
	var o := {"n": n, "min_ms": _r3(s[0]), "mean_ms": _r3(total / float(n))}
	o.merge({"median_ms": _r3(s[n / 2]), "p95_ms": _r3(s[p95]), "worst_ms": _r3(s[n - 1])})
	return o


static func _bench_fn(iters: int, warmup: int, fn: Callable) -> Dictionary:
	var arr := PackedFloat64Array()
	for k in warmup + iters:
		var t0 := Time.get_ticks_usec()
		fn.call(k)
		if k >= warmup:
			arr.append((Time.get_ticks_usec() - t0) / 1000.0)
	return stats_of(arr)


static func _time_upload(img: Image, iters: int, warmup: int) -> Dictionary:
	var itex := ImageTexture.create_from_image(img)
	return _bench_fn(iters, warmup, func(_k: int) -> void: itex.update(img))


## Validates an imported #[compute] GLSL shader file (works headless via RDShaderFile).
static func validate_shader_file(path: String) -> Dictionary:
	var ok := FileAccess.file_exists(path)
	var r := {"path": path, "exists": ok, "has_compute_tag": false, "has_version_450": false}
	r.merge({"rd_shader_loaded": false, "base_error": "", "compile_error": "", "spirv_bytes": 0})
	if not ok:
		return r
	var raw := FileAccess.get_file_as_string(path)
	r["has_compute_tag"] = raw.strip_edges().begins_with("#[compute]")
	r["has_version_450"] = raw.contains("#version 450")
	var sf := load(path) as RDShaderFile
	if sf != null:
		r.merge({"rd_shader_loaded": true, "base_error": sf.get_base_error()}, true)
		var sp := sf.get_spirv()
		if sp != null:
			r["compile_error"] = sp.compile_error_compute
			r["spirv_bytes"] = sp.bytecode_compute.size()
	return r


## Compiles a #[compute] GLSL shader onto `rd` (RDShaderFile first, RDShaderSource fallback).
static func compile_compute_shader(rd: RenderingDevice, path: String) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	var sf := load(path) as RDShaderFile
	var spirv: RDShaderSPIRV = null
	if sf != null and sf.get_base_error().is_empty():
		spirv = sf.get_spirv()
	if spirv == null or not spirv.compile_error_compute.is_empty():
		var src := RDShaderSource.new()
		src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
		src.source_compute = FileAccess.get_file_as_string(path).trim_prefix("#[compute]")
		spirv = rd.shader_compile_spirv_from_source(src)
	if spirv == null or not spirv.compile_error_compute.is_empty():
		var err := spirv.compile_error_compute if spirv != null else "null spirv"
		return {"ok": false, "error": err, "shader": RID(), "pipeline": RID(), "compile_ms": 0.0}
	var sh := rd.shader_create_from_spirv(spirv)
	var pi := rd.compute_pipeline_create(sh)
	var ok := sh.is_valid() and pi.is_valid()
	var ms := _r3((Time.get_ticks_usec() - t0) / 1000.0)
	return {"ok": ok, "error": "", "shader": sh, "pipeline": pi, "compile_ms": ms}


## Narrowing halo rectangles for an incremental SHD dirty-rect pass.
static func shd_dirty_halos(out_rect: Rect2i, width: int, depth: int) -> Dictionary:
	var g := Rect2i(0, 0, width, depth)
	var r3 := out_rect.intersection(g)
	return {"blur1": r3.grow(4).intersection(g), "smooth": r3.grow(2).intersection(g), "pack": r3}


## Deterministic terrain heightfield with hills, ridges, valleys, and crisp 1-sample cliff steps.
static func make_heightfield(w: int, d: int, st := 0.25, sv := 1234) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(w * d)
	var ph := float(sv % 97) * 0.13
	var ds := st * 0.055
	var hw := float(w - 1) * 0.5
	var hd := float(d - 1) * 0.5
	for z in d:
		var pz := (float(z) - hd) * st
		var bz := 4.8 * cos(pz * 0.029 - ph * 0.7) + 1.9 * sin(pz * 0.083 + ph)
		var row := z * w
		for x in w:
			var px := (float(x) - hw) * st
			var v := bz + 5.5 * sin(px * 0.025 + ph) + 2.2 * cos(px * 0.071 - ph * 0.5)
			v += 3.0 * sin((float(x) * 0.72 + float(z) * 0.69) * ds)
			var sh := fposmod(float(x) * 0.6 + float(z) * 0.8, 96.0)
			h[row + x] = v + (1.65 if sh > 48.0 else ((sh - 46.0) * 0.825 if sh > 46.0 else 0.0))
	return h


## Deterministic mixed disc + rounded-box contact-occlusion marks matching 512 m forest/village.
static func make_occ_marks(ext_m: float, cnt: int, side := 1024, sv := 1234) -> Dictionary:
	var span := ext_m + 16.0
	var rng := RandomNumberGenerator.new()
	rng.seed = sv
	var rr := rng.randf_range
	var f := PackedFloat32Array()
	f.resize(cnt * 12)
	var he := ext_m * 0.48
	for k in cnt:
		var b := k * 12
		var ang := float(k % 8) * TAU / 8.0
		var cl := k % 4 == 0
		f[b + 2] = cos(ang) * ext_m * 0.24 + rr.call(-14, 14) if cl else rr.call(-he, he)
		f[b + 3] = sin(ang) * ext_m * 0.24 + rr.call(-14, 14) if cl else rr.call(-he, he)
		var kind := k % 10
		if kind < 6:
			f[b + 1] = 0.0 if kind < 4 else 1.0
			f[b + 7] = rr.call(1.6, 4.2) if kind < 4 else rr.call(0.35, 0.72)
			f[b + 9] = 0.62 if kind < 4 else 1.0
		else:
			var bld := kind >= 9
			var hx: float = rr.call(2.2, 5.2) if bld else rr.call(0.45, 1.85)
			var hz: float = rr.call(2.0, 4.6) if bld else rr.call(0.40, 1.65)
			var ih := 0.0 if bld else 1.0 / float(rr.call(0.8, 2.4))
			f[b] = 1.0
			f[b + 4] = rr.call(-PI, PI)
			f[b + 5] = hx
			f[b + 6] = hz
			f[b + 7] = rr.call(1.2, 2.6) if bld else rr.call(0.45, 1.40)
			f[b + 8] = 0.45 if bld else rr.call(0.15, 0.22)
			f[b + 9] = 0.25 if bld else rr.call(0.08, minf(hx, hz) * 0.6)
			f[b + 10] = 0.0 if bld else float(rr.call(-2.0, 8.0)) * ih
			f[b + 11] = ih
	var orig := Vector2(-span * 0.5, -span * 0.5)
	return {
		"marks_flat": f,
		"origin": orig,
		"size": Vector2i(side, side),
		"step_m": maxf(0.25, span / side)
	}


static func _mark_rect(
	f: PackedFloat32Array, idx: int, o: Vector2, sz: Vector2i, st: float
) -> Rect2i:
	var b := idx * 12
	var ex := f[b + 7] + maxf(0.45 * f[b + 7], 0.5 * st)
	var ez := ex
	if f[b] >= 0.5:
		var far := maxf(ex, f[b + 8] + maxf(0.45 * f[b + 8], 0.5 * st))
		var cs := absf(cos(f[b + 4]))
		var sn := absf(sin(f[b + 4]))
		ex = cs * f[b + 5] + sn * f[b + 6] + far
		ez = sn * f[b + 5] + cs * f[b + 6] + far
	var lo := ((Vector2(f[b + 2] - ex, f[b + 3] - ez) - o) / st).floor()
	var hi := ((Vector2(f[b + 2] + ex, f[b + 3] + ez) - o) / st).floor()
	var p0 := Vector2i(clampi(int(lo.x), 0, sz.x - 1), clampi(int(lo.y), 0, sz.y - 1))
	var p1 := Vector2i(clampi(int(hi.x), 0, sz.x - 1), clampi(int(hi.y), 0, sz.y - 1))
	return Rect2i(p0, p1 - p0 + Vector2i.ONE)


## Shifts `mv` marks and returns updated flat buffer + merged dirty rect.
static func perturb_occ_marks(
	sf: PackedFloat32Array, o: Vector2, sz: Vector2i, st: float, mv := 4, sh := 2.0
) -> Dictionary:
	var moved := sf.duplicate()
	var n := moved.size() / 12
	var actual := mini(mv, n)
	var dirty := Rect2i()
	for k in actual:
		var idx := mini(n - 1, k * maxi(1, n / maxi(actual + 1, 2)))
		var r0 := _mark_rect(moved, idx, o, sz, st)
		moved[idx * 12 + 2] += sh
		moved[idx * 12 + 3] += sh * 0.75
		var r1 := _mark_rect(moved, idx, o, sz, st)
		dirty = r0.merge(r1) if not dirty.has_area() else dirty.merge(r0).merge(r1)
	return {"marks_flat": moved, "dirty_rect": dirty, "moved_count": actual}


## Compares two RGBA16F byte buffers over `region` (or full grid): PSNR, MAE, max error, ULP %.
static func compare_rgbah_bytes(
	ref_b: PackedByteArray, test_b: PackedByteArray, w: int, h: int, region := Rect2i()
) -> Dictionary:
	if ref_b.size() != w * h * 8 or test_b.size() != w * h * 8:
		return {"ok": false, "error": "size mismatch"}
	var full := Rect2i(0, 0, w, h)
	var r := region.intersection(full) if region.has_area() else full
	var ch := PackedFloat64Array([0.0, 0.0, 0.0, 0.0])
	var sum_abs := 0.0
	var sum_sq := 0.0
	var rg_sq := 0.0
	var peak := 1.0
	var exact := 0
	var ulp1 := 0
	var bad := 0
	for y in range(r.position.y, r.end.y):
		for x in range(r.position.x, r.end.x):
			var o := (y * w + x) * 8
			for c in 4:
				var co := o + c * 2
				var ru := ref_b.decode_u16(co)
				var tu := test_b.decode_u16(co)
				var rv := ref_b.decode_half(co)
				var tv := test_b.decode_half(co)
				if not is_finite(tv) or not is_finite(rv):
					bad += 1
					continue
				if ru == tu or (rv == 0.0 and tv == 0.0):
					exact += 1
					ulp1 += 1
				elif (ru & 0x8000) == (tu & 0x8000) and absi(ru - tu) <= 1:
					ulp1 += 1
				var ae := absf(rv - tv)
				ch[c] = maxf(ch[c], ae)
				sum_abs += ae
				sum_sq += ae * ae
				rg_sq += ae * ae if c < 2 else 0.0
				peak = maxf(peak, absf(rv))
	var denom := maxf(float(r.get_area() * 4), 1.0)
	var rmse := sqrt(sum_sq / denom)
	var rg_rmse := sqrt(rg_sq / maxf(float(r.get_area() * 2), 1.0))
	var psnr := 999.0 if rmse <= 1.0e-12 else (20.0 * log(peak / rmse) / log(10.0))
	var rg_psnr := 999.0 if rg_rmse <= 1.0e-12 else (20.0 * log(1.0 / rg_rmse) / log(10.0))
	var merr := maxf(maxf(ch[0], ch[1]), maxf(ch[2], ch[3]))
	var out := {"ok": bad == 0, "texels": r.get_area(), "non_finite": bad, "psnr_db": _r3(psnr)}
	out.merge({"rg_psnr_db": _r3(rg_psnr), "max_err": merr, "max_err_rgba": Array(ch)})
	out.merge({"mae": sum_abs / denom, "rmse": rmse})
	out["exact_half_match_pct"] = _r3(100.0 * exact / denom)
	out["within_1_ulp_pct"] = _r3(100.0 * ulp1 / denom)
	return out


static func _make_tex(
	rd: RenderingDevice, w: int, h: int, fmt: int, extra := 0, init_b := PackedByteArray()
) -> RID:
	var tf := RDTextureFormat.new()
	tf.width = w
	tf.height = h
	tf.format = fmt as RenderingDevice.DataFormat
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	var u := (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_UPDATE_BIT
	)
	tf.usage_bits = u | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT | extra
	var data: Array[PackedByteArray] = []
	if not init_b.is_empty():
		data.append(init_b)
	return rd.texture_create(tf, RDTextureView.new(), data)


static func _u(b: int, t: RenderingDevice.UniformType, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = t
	u.binding = b
	u.add_id(rid)
	return u


static func _ctx_free(rd: RenderingDevice, ctx: Dictionary) -> void:
	for rid: RID in ctx.get("rids", []):
		if rid.is_valid():
			rd.free_rid(rid)


static func _run_compute(
	rd: RenderingDevice, pipe: RID, uset: RID, pc: PackedByteArray, gx: int, gy: int
) -> void:
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, pipe)
	rd.compute_list_bind_uniform_set(cl, uset, 0)
	rd.compute_list_set_push_constant(cl, pc, pc.size())
	rd.compute_list_dispatch(cl, gx, gy, 1)
	rd.compute_list_end()


static func _compile_pair(rd: RenderingDevice, k0: String, k1: String) -> Dictionary:
	var c0 := compile_compute_shader(rd, SHADER_PATHS[k0])
	var c1 := compile_compute_shader(rd, SHADER_PATHS[k1])
	if not bool(c0["ok"]) or not bool(c1["ok"]):
		_ctx_free(rd, {"rids": [c0["pipeline"], c0["shader"], c1["pipeline"], c1["shader"]]})
		return {"ok": false, "error": str(c0["error"]) + str(c1["error"])}
	var cms := _r3(float(c0["compile_ms"]) + float(c1["compile_ms"]))
	return {"ok": true, "c0": c0, "c1": c1, "compile_ms": cms}


static func _shd_ctx_create(
	rd: RenderingDevice, w: int, d: int, raw_b: PackedByteArray, samp: bool
) -> Dictionary:
	var pr := _compile_pair(rd, "shd_blur", "shd_pack")
	if not bool(pr["ok"]):
		return pr
	var rf := RenderingDevice.DATA_FORMAT_R32_SFLOAT
	var hf := RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	var t0 := _make_tex(rd, w, d, rf, 0, raw_b)
	var t1 := _make_tex(rd, w, d, rf)
	var t2 := _make_tex(rd, w, d, rf)
	var ts := _make_tex(rd, w, d, hf, RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT if samp else 0)
	var ui := RenderingDevice.UNIFORM_TYPE_IMAGE
	var s0: RID = pr["c0"]["shader"]
	var s1: RID = pr["c1"]["shader"]
	var u1 := rd.uniform_set_create([_u(0, ui, t0), _u(1, ui, t1)], s0, 0)
	var u2 := rd.uniform_set_create([_u(0, ui, t1), _u(1, ui, t2)], s0, 0)
	var up := rd.uniform_set_create([_u(0, ui, t2), _u(1, ui, t0), _u(2, ui, ts)], s1, 0)
	var p0: RID = pr["c0"]["pipeline"]
	var p1: RID = pr["c1"]["pipeline"]
	var rids := [u1, u2, up, t0, t1, t2, ts, p0, s0, p1, s1]
	var out := {"ok": true, "w": w, "d": d, "rids": rids, "tex_raw": t0, "tex_shd": ts}
	out.merge({"compile_ms": pr["compile_ms"], "vram_calc_mb": _r3(w * d * 20 / 1048576.0)})
	out.merge({"p_blur": p0, "p_pack": p1, "u_b1": u1, "u_b2": u2, "u_pk": up})
	return out


static func _shd_ctx_dispatch(rd: RenderingDevice, ctx: Dictionary, st: Vector2, r: Rect2i) -> void:
	var w: int = ctx["w"]
	var d: int = ctx["d"]
	var hl := shd_dirty_halos(r, w, d)
	var specs := [
		[ctx["p_blur"], ctx["u_b1"], hl["blur1"], false],
		[ctx["p_blur"], ctx["u_b2"], hl["smooth"], false],
		[ctx["p_pack"], ctx["u_pk"], hl["pack"], true]
	]
	for sp: Array in specs:
		var pr: Rect2i = sp[2]
		var pi := PackedInt32Array([w, d, pr.position.x, pr.position.y, pr.end.x, pr.end.y, 0, 0])
		var pc := pi.to_byte_array()
		if bool(sp[3]):
			pc.encode_float(24, st.x)
			pc.encode_float(28, st.y)
		_run_compute(rd, sp[0], sp[1], pc, ceili(pr.size.x / 16.0), ceili(pr.size.y / 16.0))


static func _occ_ctx_create(
	rd: RenderingDevice, sz: Vector2i, marks_b: PackedByteArray, samp: bool
) -> Dictionary:
	var pr := _compile_pair(rd, "occ_bin", "occ_raster")
	if not bool(pr["ok"]):
		return pr
	var ib := marks_b if not marks_b.is_empty() else PackedByteArray()
	if ib.is_empty():
		ib.resize(48)
	var mt := ceili(sz.x / float(TILE_SIZE)) * ceili(sz.y / float(TILE_SIZE))
	var bm := rd.storage_buffer_create(ib.size(), ib)
	var bc := rd.storage_buffer_create((mt + 1) * 4)
	var bi := rd.storage_buffer_create(maxi(1, mt) * MAX_PER_TILE * 4)
	var ex := RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT if samp else 0
	var to := _make_tex(rd, sz.x, sz.y, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT, ex)
	var ub := RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	var ui := RenderingDevice.UNIFORM_TYPE_IMAGE
	var s0: RID = pr["c0"]["shader"]
	var s1: RID = pr["c1"]["shader"]
	var p0: RID = pr["c0"]["pipeline"]
	var p1: RID = pr["c1"]["pipeline"]
	var u0: Array[RDUniform] = [_u(0, ub, bm), _u(1, ub, bc), _u(2, ub, bi)]
	var u1: Array[RDUniform] = [_u(0, ub, bm), _u(1, ub, bc), _u(2, ub, bi), _u(3, ui, to)]
	var ubin := rd.uniform_set_create(u0, s0, 0)
	var uras := rd.uniform_set_create(u1, s1, 0)
	var vb := ib.size() + (mt + 1) * 4 + mt * MAX_PER_TILE * 4 + sz.x * sz.y * 8
	var rids := [ubin, uras, bm, bc, bi, to, p0, s0, p1, s1]
	var out := {"ok": true, "size": sz, "max_tiles": mt, "rids": rids, "tex_occ": to}
	out.merge({"compile_ms": pr["compile_ms"], "vram_calc_mb": _r3(vb / 1048576.0)})
	out.merge(
		{"p_bin": p0, "p_ras": p1, "b_marks": bm, "b_counts": bc, "u_bin": ubin, "u_ras": uras}
	)
	return out


static func _occ_ctx_dispatch(
	rd: RenderingDevice, ctx: Dictionary, o: Vector2, st: float, m_cnt: int, r: Rect2i
) -> void:
	var sz: Vector2i = ctx["size"]
	var tx := ceili(r.size.x / float(TILE_SIZE))
	var ty := ceili(r.size.y / float(TILE_SIZE))
	rd.buffer_clear(ctx["b_counts"], 0, (tx * ty + 1) * 4)
	var p := PackedInt32Array([0, 0, 0, m_cnt, sz.x, sz.y, r.position.x, r.position.y])
	p.append_array([r.end.x, r.end.y, tx, ty])
	var pc := p.to_byte_array()
	pc.encode_float(0, o.x)
	pc.encode_float(4, o.y)
	pc.encode_float(8, st)
	if m_cnt > 0:
		_run_compute(rd, ctx["p_bin"], ctx["u_bin"], pc, ceili(m_cnt / 64.0), 1)
	_run_compute(rd, ctx["p_ras"], ctx["u_ras"], pc, tx, ty)


static func _run_local_once(make_ctx: Callable, run_ctx: Callable) -> Dictionary:
	var rd := RenderingServer.create_local_rendering_device()
	if rd == null:
		return {"available": false}
	var ctx: Dictionary = make_ctx.call(rd)
	if not bool(ctx["ok"]):
		rd.free()
		return {"available": true, "ok": false, "error": ctx["error"]}
	var out: Dictionary = run_ctx.call(rd, ctx)
	_ctx_free(rd, ctx)
	rd.free()
	out.merge({"available": true, "ok": true})
	return out


## One-shot SHD local RD execution (returns RGBA16F bytes; available=false when headless).
static func run_shd_local_once(
	heights: PackedFloat32Array, w: int, d: int, step: Vector2, out_rect := Rect2i()
) -> Dictionary:
	var mk := func(rd: RenderingDevice) -> Dictionary:
		return _shd_ctx_create(rd, w, d, heights.to_byte_array(), false)
	var rk := func(rd: RenderingDevice, ctx: Dictionary) -> Dictionary:
		_shd_ctx_dispatch(rd, ctx, step, out_rect if out_rect.has_area() else Rect2i(0, 0, w, d))
		rd.submit()
		rd.sync()
		return {"bytes": rd.texture_get_data(ctx["tex_shd"], 0)}
	return _run_local_once(mk, rk)


## One-shot occ_map local RD execution (returns RGBA16F bytes; available=false when headless).
static func run_occ_local_once(
	sflat: PackedFloat32Array, o: Vector2, sz: Vector2i, st: float, rect := Rect2i()
) -> Dictionary:
	var mk := func(rd: RenderingDevice) -> Dictionary:
		return _occ_ctx_create(rd, sz, sflat.to_byte_array(), false)
	var rk := func(rd: RenderingDevice, ctx: Dictionary) -> Dictionary:
		var r := rect if rect.has_area() else Rect2i(Vector2i.ZERO, sz)
		_occ_ctx_dispatch(rd, ctx, o, st, sflat.size() / 12, r)
		rd.submit()
		rd.sync()
		var ov := rd.buffer_get_data(ctx["b_counts"], int(ctx["max_tiles"]) * 4, 4).decode_u32(0)
		return {"bytes": rd.texture_get_data(ctx["tex_occ"], 0), "overflow": ov}
	return _run_local_once(mk, rk)


# ============================================================================
# CPU C++17 & Local RD Benchmark Suites
# ============================================================================


static func _time_local_rd(
	rd: RenderingDevice, iters: int, warmup: int, up_cb: Callable, disp_cb: Callable, trid: RID
) -> Dictionary:
	var up_a := PackedFloat64Array()
	var gpu_a := PackedFloat64Array()
	var rb_a := PackedFloat64Array()
	var tot_a := PackedFloat64Array()
	var b10_a := PackedFloat64Array()
	var last_b := PackedByteArray()
	for k in warmup + iters:
		var t0 := Time.get_ticks_usec()
		up_cb.call()
		var t1 := Time.get_ticks_usec()
		disp_cb.call()
		rd.submit()
		rd.sync()
		var t2 := Time.get_ticks_usec()
		last_b = rd.texture_get_data(trid, 0)
		var t3 := Time.get_ticks_usec()
		var tb0 := Time.get_ticks_usec()
		for _j in 10:
			disp_cb.call()
		rd.submit()
		rd.sync()
		var tb1 := Time.get_ticks_usec()
		if k >= warmup:
			up_a.append((t1 - t0) / 1000.0)
			gpu_a.append((t2 - t1) / 1000.0)
			rb_a.append((t3 - t2) / 1000.0)
			tot_a.append((t3 - t0) / 1000.0)
			b10_a.append((tb1 - tb0) / 10000.0)
	var out := {"bytes": last_b, "upload": stats_of(up_a), "readback": stats_of(rb_a)}
	out.merge({"dispatch_plus_sync": stats_of(gpu_a), "kernel_10x_amortized": stats_of(b10_a)})
	out["total_roundtrip"] = stats_of(tot_a)
	return out


func _build_shd_corpus(cells: int) -> Dictionary:
	var doc: RefCounted = _s("resources/map_document.gd").new()
	var tc: Variant = _s("utils/terraform/terra_core.gd")
	doc.set("size_cells", Vector2i(cells, cells))
	var step: Vector2 = doc.call("sample_step")
	var ext: Vector2 = doc.call("extent_m")
	var drv: RefCounted = tc.call("make_derive", doc)
	var s := ext.x / 61.0
	var tilt := -0.05 / s
	var o := -Vector2(30.5, 30.5) * s
	drv.call("set_prim", 1, int(tc.get("PLANE")), PackedFloat32Array([2.0 - tilt * o.y, 0.0, tilt]))
	var hk := int(tc.get("HILL"))
	var hs := [[14, 16, 9, 12], [45, 20, 7.5, 10], [20, 44, 6, 8], [48, 48, 5.5, 7]]
	for k in hs.size():
		var hl: Array = hs[k]
		var hp := PackedFloat32Array([o.x + hl[0] * s, o.y + hl[1] * s, hl[2], hl[3] * s, 2.4])
		drv.call("set_prim", 2 + k, hk, hp)
	var dabs := PackedFloat32Array()
	var dr := maxf(1.2, step.x * 4.0)
	for k in 16:
		var t := float(k) / 15.0
		var wx := lerpf(-ext.x * 0.3, ext.x * 0.3, t)
		dabs.append_array([wx, lerpf(-ext.y * 0.15, ext.y * 0.25, t), dr, 2.4, 0.0])
	drv.call("set_prim", 20, int(tc.get("STROKE")), dabs)
	tc.call("set_painted", drv, doc)
	drv.call("derive_full")
	var heights: PackedFloat32Array = drv.call("doc_heights")
	doc.set("heights", heights)
	var out := {"doc": doc, "derive": drv, "width": doc.call("samples_x")}
	out.merge({"depth": doc.call("samples_z"), "step": step, "extent": ext, "heights": heights})
	out["ref_shd"] = drv.call("painted_bytes", "SHD", Rect2i())
	return out


func _sum_shd_ms(usec: Dictionary) -> Dictionary:
	var per := {}
	var sum := 0.0
	for st: String in SHD_STAGES:
		var us := float(usec.get(st, 0))
		per[st] = _r3(us / 1000.0)
		sum += us
	return {"sum_ms": _r3(sum / 1000.0), "stages_ms": per}


func _bench_shd_cpu(corpus: Dictionary, iters: int, warmup: int) -> Dictionary:
	var tc: Variant = _s("utils/terraform/terra_core.gd")
	var drv: RefCounted = corpus["derive"]
	var doc: RefCounted = corpus["doc"]
	var plan: Dictionary = tc.call("painted_plan", doc)
	var w: int = corpus["width"]
	var d: int = corpus["depth"]
	var step: Vector2 = corpus["step"]
	var st_a := PackedFloat64Array()
	var last := {}
	for k in warmup + iters:
		drv.call("set_painted_plan", plan)
		var s := _sum_shd_ms(drv.call("derive").get("usec", {}))
		if k >= warmup:
			st_a.append(float(s["sum_ms"]))
			last = s["stages_ms"]
	var ref_b: PackedByteArray = corpus["ref_shd"]
	var img := Image.create_from_data(w, d, false, Image.FORMAT_RGBAH, ref_b)
	var dirty_out := {}
	var ext: Vector2 = corpus["extent"]
	var sk := int(tc.get("STROKE"))
	var nid := 100
	for side: int in [64, 128, 256]:
		if side >= w - 16:
			continue
		var rad := maxf(2.0, float(side - 16) * step.x * 0.5)
		var da := PackedFloat64Array()
		var dr := Rect2i()
		for k in warmup + iters:
			nid += 1
			var ox := float((k % 5) - 2) * minf(12.0, ext.x * 0.04)
			drv.call("set_prim", nid, sk, PackedFloat32Array([ox, 0.0, rad, 0.35, 0.0]))
			var res: Dictionary = drv.call("derive")
			if k >= warmup:
				da.append(float(_sum_shd_ms(res.get("usec", {}))["sum_ms"]))
				dr = (res.get("painted", {}) as Dictionary).get("SHD", Rect2i())
			drv.call("remove_prim", nid)
			drv.call("derive")
		var dk := "%dx%d" % [side, side]
		dirty_out[dk] = {"actual_rect": [dr.size.x, dr.size.y], "shd_stages": stats_of(da)}
	var tg := Time.get_ticks_usec()
	_s("utils/terrain/ground_shade_field.gd").new().call("bake", doc)
	var out := {"grid": [w, d], "extent_m": _r3(ext.x)}
	out.merge({"shd_bytes_mb": _r3(ref_b.size() / 1048576.0), "cpp_dirty_rects": dirty_out})
	out.merge({"cpp_shd_stages_full": stats_of(st_a), "cpp_shd_stages_breakdown_ms": last})
	out["image_texture_upload_full"] = _time_upload(img, iters, warmup)
	out["gdscript_bake_once_ms"] = _r3((Time.get_ticks_usec() - tg) / 1000.0)
	return out


func _bench_shd_local_rd(corpus: Dictionary, iters: int, warmup: int) -> Dictionary:
	var w: int = corpus["width"]
	var d: int = corpus["depth"]
	var step: Vector2 = corpus["step"]
	var raw_b := (corpus["heights"] as PackedFloat32Array).to_byte_array()
	var mk := func(rd: RenderingDevice) -> Dictionary:
		return _shd_ctx_create(rd, w, d, raw_b, false)
	var rk := func(rd: RenderingDevice, ctx: Dictionary) -> Dictionary:
		var up_fn := func() -> void: rd.texture_update(ctx["tex_raw"], 0, raw_b)
		var dp_fn := func() -> void: _shd_ctx_dispatch(rd, ctx, step, Rect2i(0, 0, w, d))
		var out := _time_local_rd(rd, iters, warmup, up_fn, dp_fn, ctx["tex_shd"])
		out["parity"] = compare_rgbah_bytes(corpus["ref_shd"], out["bytes"], w, d)
		out.erase("bytes")
		out.merge({"compile_ms": ctx["compile_ms"], "vram_calc_mb": ctx["vram_calc_mb"]})
		var dirty_out := {}
		for side: int in [64, 128, 256]:
			if side >= w - 16:
				continue
			var dr := Rect2i((w - side) / 2, (d - side) / 2, side, side)
			var r_fn := func(_k: int) -> void:
				_shd_ctx_dispatch(rd, ctx, step, dr)
				rd.submit()
				rd.sync()
			var res_st := _bench_fn(iters, warmup, r_fn)
			var d_rb := rd.texture_get_data(ctx["tex_shd"], 0)
			var dp := compare_rgbah_bytes(corpus["ref_shd"], d_rb, w, d, dr)
			var u_fn := func(_k: int) -> void:
				rd.texture_update(ctx["tex_raw"], 0, raw_b)
				r_fn.call(0)
			var row := {"resident_dispatch_sync": res_st, "parity_max_err": float(dp["max_err"])}
			row["full_upload_plus_dispatch_sync"] = _bench_fn(iters, warmup, u_fn)
			dirty_out["%dx%d" % [side, side]] = row
		out["dirty_rects"] = dirty_out
		return out
	return _run_local_once(mk, rk)


static func _occ_args(
	o: Vector2, sz: Vector2i, st: float, nm: PackedFloat32Array, pm := PackedFloat32Array()
) -> Dictionary:
	var full := pm.is_empty()
	var a := {"origin": o, "size": sz, "texel_m": st, "prev_origin": o, "new_marks": nm}
	a.merge({"prev_size": Vector2i.ZERO if full else sz, "prev_texel_m": 0.0 if full else st})
	a.merge({"prev_marks": pm, "pack_rgbah": true, "force_pack_rgbah": full})
	return a


func _bench_occ_cpu(corpus: Dictionary, iters: int, warmup: int) -> Dictionary:
	var wb: Variant = _s("utils/terraform/water_bodies_native.gd")
	var o: Vector2 = corpus["origin"]
	var sz: Vector2i = corpus["size"]
	var st: float = corpus["step_m"]
	var flat: PackedFloat32Array = corpus["marks_flat"]
	var data := PackedFloat32Array()
	data.resize(sz.x * sz.y * 4)
	var hold := {"sf": PackedFloat32Array(), "rb": PackedByteArray()}
	var sync_fn := func(_k: int) -> void:
		var res: Dictionary = wb.call("bake_occlusion", _occ_args(o, sz, st, flat), data)
		hold["sf"] = res["sorted_marks"]
		hold["rb"] = res["rgbah"]
	var sync_st := _bench_fn(iters, warmup, sync_fn)
	var sf: PackedFloat32Array = hold["sf"]
	var rb: PackedByteArray = hold["rb"]
	var img := Image.create_from_data(sz.x, sz.y, false, Image.FORMAT_RGBAH, rb)
	var tex := ImageTexture.create_from_image(img)
	var amain := PackedFloat64Array()
	for k in warmup + iters:
		var wd := PackedFloat32Array()
		var box := {"res": {}}
		var tm0 := Time.get_ticks_usec()
		wd.resize(sz.x * sz.y * 4)
		var args := _occ_args(o, sz, st, flat)
		var wfn := func() -> void: box["res"] = wb.call("bake_occlusion", args, wd)
		var task := WorkerThreadPool.add_task(wfn, false, "perf6_occ_async")
		var disp := Time.get_ticks_usec() - tm0
		WorkerThreadPool.wait_for_task_completion(task)
		var tl0 := Time.get_ticks_usec()
		tex.update(
			Image.create_from_data(sz.x, sz.y, false, Image.FORMAT_RGBAH, box["res"]["rgbah"])
		)
		if k >= warmup:
			amain.append((disp + Time.get_ticks_usec() - tl0) / 1000.0)
	var inc_out := {}
	for mv: int in [1, 4]:
		var pert := perturb_occ_marks(sf, o, sz, st, mv, 2.0)
		var mf: PackedFloat32Array = pert["marks_flat"]
		var cur := {"prev": sf, "data": data.duplicate(), "tx": 0}
		var ifn := func(k: int) -> void:
			var ia := _occ_args(o, sz, st, mf if (k % 2 == 0) else sf, cur["prev"])
			var res: Dictionary = wb.call("bake_occlusion", ia, cur["data"])
			cur["prev"] = res["sorted_marks"]
			cur["tx"] = int(res["texels"])
		var dr: Rect2i = pert["dirty_rect"]
		var ist := _bench_fn(iters, warmup, ifn)
		var row := {"dirty_rect": [dr.size.x, dr.size.y], "texels_written": cur["tx"]}
		row["bake_plus_pack"] = ist
		inc_out["move_%d" % mv] = row
	var out := {"grid": [sz.x, sz.y], "step_m": _r3(st), "mark_count": flat.size() / 12}
	out.merge({"occ_bytes_mb": _r3(rb.size() / 1048576.0), "sync_bake_pack": sync_st})
	out.merge({"image_texture_upload": _time_upload(img, iters, warmup), "incremental": inc_out})
	out.merge({"async_main_thread_stall": stats_of(amain), "sorted_flat": sf, "ref_rgbah": rb})
	return out


func _bench_occ_local_rd(
	corpus: Dictionary, sflat: PackedFloat32Array, ref_b: PackedByteArray, iters: int, warmup: int
) -> Dictionary:
	var o: Vector2 = corpus["origin"]
	var sz: Vector2i = corpus["size"]
	var st: float = corpus["step_m"]
	var mc := sflat.size() / 12
	var mb := sflat.to_byte_array()
	var mk := func(rd: RenderingDevice) -> Dictionary: return _occ_ctx_create(rd, sz, mb, false)
	var rk := func(rd: RenderingDevice, ctx: Dictionary) -> Dictionary:
		var up_fn := func() -> void: rd.buffer_update(ctx["b_marks"], 0, mb.size(), mb)
		var dp_fn := func() -> void:
			_occ_ctx_dispatch(rd, ctx, o, st, mc, Rect2i(Vector2i.ZERO, sz))
		var out := _time_local_rd(rd, iters, warmup, up_fn, dp_fn, ctx["tex_occ"])
		out["parity"] = compare_rgbah_bytes(ref_b, out["bytes"], sz.x, sz.y)
		out.erase("bytes")
		var ov := rd.buffer_get_data(ctx["b_counts"], int(ctx["max_tiles"]) * 4, 4).decode_u32(0)
		out.merge({"compile_ms": ctx["compile_ms"], "vram_calc_mb": ctx["vram_calc_mb"]})
		out["tile_overflow"] = ov
		for mv: int in [1, 4]:
			var pert := perturb_occ_marks(sflat, o, sz, st, mv, 2.0)
			var mb2 := (pert["marks_flat"] as PackedFloat32Array).to_byte_array()
			var dr: Rect2i = pert["dirty_rect"]
			var d_fn := func(_k: int) -> void:
				rd.buffer_update(ctx["b_marks"], 0, mb2.size(), mb2)
				_occ_ctx_dispatch(rd, ctx, o, st, mc, dr)
				rd.submit()
				rd.sync()
			out["dirty_%d_marks_upload_sync" % mv] = _bench_fn(iters, warmup, d_fn)
			out["dirty_%d_marks_rect" % mv] = [dr.size.x, dr.size.y]
		return out
	return _run_local_once(mk, rk)


# ============================================================================
# Main RenderingDevice Zero-Readback A/B Harness (Texture2DRD on live quad)
# ============================================================================


func _make_live_quad(host: Node3D) -> ShaderMaterial:
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.position = Vector3(0.0, 0.0, 2.0)
	host.add_child(cam)
	cam.current = true
	var sh := Shader.new()
	sh.code = (
		"shader_type spatial;\nrender_mode unshaded, cull_disabled;\n"
		+ "uniform sampler2D spike_tex : filter_linear, repeat_disable;\n"
		+ "void fragment(){vec4 v=texture(spike_tex,UV);ALBEDO=clamp(abs(v.rgb)*0.5,0.0,1.0);}\n"
	)
	var mat := ShaderMaterial.new()
	mat.shader = sh
	var mi := MeshInstance3D.new()
	mi.mesh = QuadMesh.new()
	mi.material_override = mat
	host.add_child(mi)
	return mat


func _measure_frames(nw: int, ni: int, cb: Callable) -> Dictionary:
	var wall_a := PackedFloat64Array()
	var call_a := PackedFloat64Array()
	var prev_t := Time.get_ticks_usec()
	for k in nw + ni:
		var tc0 := Time.get_ticks_usec()
		if cb.is_valid():
			cb.call()
		var dt := (Time.get_ticks_usec() - tc0) / 1000.0
		await process_frame
		var now_t := Time.get_ticks_usec()
		if k >= nw:
			wall_a.append((now_t - prev_t) / 1000.0)
			call_a.append(dt)
		prev_t = now_t
	return {"wall": stats_of(wall_a), "main_thread_call": stats_of(call_a)}


func _burst_measure(fn: Callable, k: int, nw: int, ni: int) -> float:
	var rt := func() -> void:
		for _j in k:
			fn.call()
	var cb := func() -> void: RenderingServer.call_on_render_thread(rt)
	var res := await _measure_frames(maxi(2, nw / 2), maxi(6, ni / 2), cb)
	return float(res["wall"]["median_ms"])


func _rt_sync(fn: Callable) -> void:
	RenderingServer.call_on_render_thread(fn)
	await process_frame
	await process_frame


func _run_main_rd(mat: ShaderMaterial, init_fn: Callable, build_spec: Callable) -> Dictionary:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return {"available": false}
	for _i in 4:
		await process_frame
	var vk := RenderingServer.RENDERING_INFO_VIDEO_MEM_USED
	var vram0 := safe_mem_mb(float(RenderingServer.get_rendering_info(vk)))
	var box := {"ctx": {}, "b": PackedByteArray()}
	await _rt_sync(func() -> void: box["ctx"] = init_fn.call(rd))
	var ctx: Dictionary = box["ctx"]
	if not bool(ctx.get("ok", false)):
		return {"available": true, "ok": false, "error": ctx.get("error", "init failed")}
	var spec: Dictionary = build_spec.call(rd, ctx)
	var tkey: String = spec["tex_key"]
	var nw: int = spec["nw"]
	var ni: int = spec["ni"]
	var tex_rd := Texture2DRD.new()
	tex_rd.texture_rd_rid = ctx[tkey]
	mat.set_shader_parameter(&"spike_tex", tex_rd)
	await process_frame
	var vram1 := safe_mem_mb(float(RenderingServer.get_rendering_info(vk)))
	var vd := _r3(vram1 - vram0) if (vram0 >= 0.0 and vram1 >= 0.0) else -1.0
	var out := {"available": true, "ok": true, "compile_ms": ctx["compile_ms"], "vram_delta_mb": vd}
	out.merge(
		{"vram_calc_mb": ctx["vram_calc_mb"], "idle": await _measure_frames(nw, ni, Callable())}
	)
	for mname: String in spec["modes"]:
		var mcfg: Dictionary = spec["modes"][mname]
		var fn: Callable = mcfg["fn"]
		var rt_a := PackedFloat64Array()
		var rt1 := func() -> void:
			var t0 := Time.get_ticks_usec()
			fn.call()
			rt_a.append((Time.get_ticks_usec() - t0) / 1000.0)
		var cb1 := func() -> void: RenderingServer.call_on_render_thread(rt1)
		out[mname] = await _measure_frames(nw, ni, cb1)
		out[mname + "_rt_encode"] = stats_of(rt_a)
		var bk := int(mcfg.get("burst_k", 0))
		if bk > 0:
			var wk := await _burst_measure(fn, bk, nw, ni)
			while wk < 20.0 and bk < 512:
				bk *= 2
				wk = await _burst_measure(fn, bk, nw, ni)
			var w2k := await _burst_measure(fn, bk * 2, nw, ni)
			var per := _r3(maxf(0.0, (w2k - wk) / float(bk)))
			out.merge({mname + "_burst_k": bk, mname + "_gpu_per_dispatch_ms": per})
			out.merge({mname + "_burst_k_wall_ms": wk, mname + "_burst_2k_wall_ms": w2k})
	var restore: Callable = spec.get("restore", Callable())
	if restore.is_valid():
		await _rt_sync(restore)
	await _rt_sync(func() -> void: box["b"] = rd.texture_get_data(ctx[tkey], 0))
	var sz: Vector2i = spec["size"]
	out["parity"] = compare_rgbah_bytes(spec["ref"], box["b"], sz.x, sz.y)
	mat.set_shader_parameter(&"spike_tex", null)
	tex_rd.texture_rd_rid = RID()
	await process_frame
	await _rt_sync(func() -> void: _ctx_free(rd, ctx))
	return out


func _bench_shd_main_rd(corpus: Dictionary, mat: ShaderMaterial, cfg: Dictionary) -> Dictionary:
	var w: int = corpus["width"]
	var d: int = corpus["depth"]
	var step: Vector2 = corpus["step"]
	var raw_b := (corpus["heights"] as PackedFloat32Array).to_byte_array()
	var full_r := Rect2i(0, 0, w, d)
	var dr := Rect2i(maxi(0, (w - 128) / 2), maxi(0, (d - 128) / 2), mini(128, w), mini(128, d))
	var init_fn := func(rd: RenderingDevice) -> Dictionary:
		var c := _shd_ctx_create(rd, w, d, raw_b, true)
		if bool(c["ok"]):
			_shd_ctx_dispatch(rd, c, step, full_r)
		return c
	var spec_fn := func(rd: RenderingDevice, ctx: Dictionary) -> Dictionary:
		var bk := 4 if w >= 2000 else 16
		var fn_up := func() -> void:
			rd.texture_update(ctx["tex_raw"], 0, raw_b)
			_shd_ctx_dispatch(rd, ctx, step, full_r)
		var f0 := func() -> void: _shd_ctx_dispatch(rd, ctx, step, full_r)
		var f2 := func() -> void: _shd_ctx_dispatch(rd, ctx, step, dr)
		var modes := {"full_resident": {"fn": f0, "burst_k": bk}}
		modes.merge({"full_with_upload": {"fn": fn_up, "burst_k": bk}})
		modes["dirty_128"] = {"fn": f2, "burst_k": 64}
		var sp := {"tex_key": "tex_shd", "modes": modes, "ref": corpus["ref_shd"]}
		sp.merge({"size": Vector2i(w, d), "nw": cfg["frame_warmup"], "ni": cfg["frame_iters"]})
		return sp
	return await _run_main_rd(mat, init_fn, spec_fn)


func _bench_occ_main_rd(
	corpus: Dictionary,
	sflat: PackedFloat32Array,
	ref_b: PackedByteArray,
	mat: ShaderMaterial,
	cfg: Dictionary
) -> Dictionary:
	var o: Vector2 = corpus["origin"]
	var sz: Vector2i = corpus["size"]
	var st: float = corpus["step_m"]
	var mc := sflat.size() / 12
	var mb := sflat.to_byte_array()
	var full_r := Rect2i(Vector2i.ZERO, sz)
	var p1 := perturb_occ_marks(sflat, o, sz, st, 1, 2.0)
	var m1_b := (p1["marks_flat"] as PackedFloat32Array).to_byte_array()
	var dr1: Rect2i = p1["dirty_rect"]
	var init_fn := func(rd: RenderingDevice) -> Dictionary:
		var c := _occ_ctx_create(rd, sz, mb, true)
		if bool(c["ok"]):
			_occ_ctx_dispatch(rd, c, o, st, mc, full_r)
		return c
	var spec_fn := func(rd: RenderingDevice, ctx: Dictionary) -> Dictionary:
		var restore := func() -> void:
			rd.buffer_update(ctx["b_marks"], 0, mb.size(), mb)
			_occ_ctx_dispatch(rd, ctx, o, st, mc, full_r)
		var dir1 := func() -> void:
			rd.buffer_update(ctx["b_marks"], 0, m1_b.size(), m1_b)
			_occ_ctx_dispatch(rd, ctx, o, st, mc, dr1)
		var bk := 16 if sz.x >= 2000 else 32
		var modes := {
			"full": {"fn": restore, "burst_k": bk}, "dirty_1": {"fn": dir1, "burst_k": 64}
		}
		var sp := {"tex_key": "tex_occ", "modes": modes, "restore": restore, "ref": ref_b}
		sp.merge({"size": sz, "nw": cfg["frame_warmup"], "ni": cfg["frame_iters"]})
		return sp
	return await _run_main_rd(mat, init_fn, spec_fn)


func _bench_form_map_cpu(iters: int, warmup: int) -> Dictionary:
	var gfm: Variant = _s("utils/terrain/ground_form_map.gd")
	var out := {}
	for pair: Array in [[513, 128.0], [1025, 256.0], [2049, 512.06]]:
		var side: int = pair[0]
		var em: float = pair[1]
		var h := make_heightfield(side, side, em / float(side - 1), 1234)
		var hold := {"img": null, "cp": h}
		var dup_st := _bench_fn(iters, warmup, func(_k: int) -> void: hold["cp"] = h.duplicate())
		var f_fn := func(_k: int) -> void:
			hold["img"] = gfm.call("form_image", hold["cp"], side, side, Vector2(em, em))
		var form_st := _bench_fn(iters, warmup, f_fn)
		var img: Image = hold["img"]
		var osz := img.get_size()
		var row := {"extent_m": em, "output_size": [osz.x, osz.y], "worker_form_image": form_st}
		row.merge(
			{"output_kb": _r3(osz.x * osz.y * 8 / 1024.0), "main_thread_heights_copy": dup_st}
		)
		row["main_thread_upload"] = _time_upload(img, iters, warmup)
		out["%dx%d" % [side, side]] = row
	return out


func _bench_light_pool_cpu(iters: int, warmup: int) -> Dictionary:
	var vis: Variant = _s("utils/visibility/visibility_native.gd")
	var sz := Vector2i(1024, 1024)
	var o := Vector2(-256.0, -256.0)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4242
	var segs := PackedVector2Array()
	var polys: Array[PackedVector2Array] = []
	for k in 32:
		var a := Vector2(rng.randf_range(-200, 200), rng.randf_range(-200, 200))
		var ang := rng.randf_range(0.0, TAU)
		segs.append_array([a, a + Vector2(cos(ang), sin(ang)) * rng.randf_range(4.0, 14.0)])
		if k < 16:
			var h := Vector2(rng.randf_range(3, 6), rng.randf_range(3, 5))
			var q := [a - h, a + Vector2(h.x, -h.y), a + h, a + Vector2(-h.x, h.y)]
			polys.append(PackedVector2Array(q))
	var out := {}
	var em := PackedByteArray()
	var fn := &"raster_light_pools_outlines"
	for nl: int in [6, 32, 128]:
		var lights: Array = []
		for k in nl:
			var pt := Vector2(rng.randf_range(-210, 210), rng.randf_range(-210, 210))
			var rec := {"xz": pt, "radius": rng.randf_range(6, 14), "strength": 1.0}
			rec.merge({"color": Color(1.0, 0.72, 0.36), "breathe": 0.05, "firm": 0.15})
			rec["phase"] = k * 0.7
			lights.append(rec)
		var hold := {"b": PackedByteArray()}
		var ff := func(_k: int) -> void:
			hold["b"] = vis.call(fn, sz, o, 0.5, Rect2i(Vector2i.ZERO, sz), lights, segs, polys, em)
		var df := func(_k: int) -> void:
			vis.call(fn, sz, o, 0.5, Rect2i(480, 480, 64, 64), lights, segs, polys, em)
		var full_st := _bench_fn(iters, warmup, ff)
		var img := Image.create_from_data(sz.x, sz.y, false, Image.FORMAT_RGBA8, hold["b"])
		var row := {"grid": [sz.x, sz.y], "bytes_mb": 4.0, "full_raster": full_st}
		row["dirty_64x64_raster"] = _bench_fn(iters, warmup, df)
		row["image_texture_upload"] = _time_upload(img, iters, warmup)
		out["lights_%d" % nl] = row
	return out


func _run_cli() -> void:
	var cfg := parse_args(OS.get_cmdline_user_args())
	var hd := DisplayServer.get_name() == "headless"
	var run_gpu := not hd and not bool(cfg["cpu_only"])
	var iters: int = cfg["iters"]
	var warmup: int = cfg["warmup"]
	var meth := RenderingServer.get_current_rendering_method()
	if not hd:
		Engine.max_fps = 0
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	print("PERF6| start method=%s headless=%s run_gpu=%s" % [meth, str(hd), str(run_gpu)])
	var host := Node3D.new()
	root.add_child(host)
	current_scene = host
	var mat := _make_live_quad(host)
	await process_frame
	var shaders := {}
	for key: String in SHADER_PATHS:
		shaders[key] = validate_shader_file(SHADER_PATHS[key])
	var shd_out := {}
	var shd_cells: Array = [42, 168] if bool(cfg["quick"]) else [42, 84, 168, 336]
	for cells: int in shd_cells:
		var corpus := _build_shd_corpus(cells)
		var gkey := "%dx%d" % [corpus["width"], corpus["depth"]]
		print("PERF6| [SHD %s]..." % gkey)
		var cpu := _bench_shd_cpu(corpus, iters, warmup)
		var lrd := _bench_shd_local_rd(corpus, iters, warmup) if run_gpu else {"available": false}
		var mrd := {"available": false}
		if run_gpu and (cells >= 168 or bool(cfg["quick"])):
			mrd = await _bench_shd_main_rd(corpus, mat, cfg)
		shd_out[gkey] = {"cpu": cpu, "local_rd": lrd, "main_rd": mrd}
	var occ_out := {}
	var occ_cases: Array = [["1024_m2444", 2444, 1024]]
	if not bool(cfg["quick"]):
		occ_cases = [
			["1024_m512", 512, 1024],
			["1024_m2444", 2444, 1024],
			["1024_m10000", 10000, 1024],
			["2048_m2444", 2444, 2048],
			["2048_m10000", 10000, 2048]
		]
	for e: Array in occ_cases:
		var ckey: String = e[0]
		print("PERF6| [occ_map %s]..." % ckey)
		var corpus := make_occ_marks(512.06, int(e[1]), int(e[2]), 1234)
		var cpu := _bench_occ_cpu(corpus, iters, warmup)
		var sf: PackedFloat32Array = cpu["sorted_flat"]
		var rb: PackedByteArray = cpu["ref_rgbah"]
		cpu.erase("sorted_flat")
		cpu.erase("ref_rgbah")
		var lrd := {"available": false}
		var mrd := {"available": false}
		if run_gpu:
			lrd = _bench_occ_local_rd(corpus, sf, rb, iters, warmup)
			if ckey in ["1024_m2444", "1024_m10000", "2048_m2444"]:
				mrd = await _bench_occ_main_rd(corpus, sf, rb, mat, cfg)
		occ_out[ckey] = {"cpu": cpu, "local_rd": lrd, "main_rd": mrd}
	var meta := {"godot_version": Engine.get_version_info().get("string", ""), "headless": hd}
	var os_s := OS.get_name() + " " + OS.get_version()
	meta.merge({"os": os_s, "cpu_count": OS.get_processor_count(), "rendering_method": meth})
	meta.merge({"rendering_driver": RenderingServer.get_current_rendering_driver_name()})
	meta.merge({"gpu_adapter": RenderingServer.get_video_adapter_name()})
	meta["gpu_api_version"] = RenderingServer.get_video_adapter_api_version()
	var report := {"schema_version": SCHEMA_VERSION, "meta": meta, "shaders": shaders}
	report.merge({"shd": shd_out, "occ_map": occ_out})
	report["form_map_cpu"] = _bench_form_map_cpu(iters, warmup)
	report["light_pool_cpu"] = _bench_light_pool_cpu(iters, warmup)
	var out_path: String = cfg["out_path"]
	if not out_path.is_empty():
		var fa := FileAccess.open(out_path, FileAccess.WRITE)
		if fa != null:
			fa.store_string(JSON.stringify(report, "  ") + "\n")
			print("PERF6| wrote %s" % out_path)
	_print_summary(report)
	host.queue_free()
	await process_frame
	quit(0)


func _print_summary(report: Dictionary) -> void:
	var m0: Dictionary = report["meta"]
	print("PERF6| === SUMMARY (%s / %s) ===" % [m0["rendering_method"], m0["gpu_adapter"]])
	for sec: Array in [
		["SHD", "shd", "cpp_shd_stages_full", "full_resident_gpu_per_dispatch_ms"],
		["OCC", "occ_map", "sync_bake_pack", "full_gpu_per_dispatch_ms"]
	]:
		for k: String in report[sec[1]]:
			var r: Dictionary = report[sec[1]][k]
			var l: Dictionary = r["local_rd"]
			var ok_l := bool(l.get("ok", false))
			var c: float = r["cpu"][sec[2]]["median_ms"]
			var lr := float(l["total_roundtrip"]["median_ms"]) if ok_l else -1.0
			var lk := float(l["kernel_10x_amortized"]["median_ms"]) if ok_l else -1.0
			var mg := float((r["main_rd"] as Dictionary).get(sec[3], -1.0))
			print("PERF6| %s %s cpu=%.2f lrd=%.2f k10=%.3f mrd=%.3f" % [sec[0], k, c, lr, lk, mg])
