class_name PainterOcclusionGpu
extends RefCounted

## Main-RD zero-readback GPU compute host for PainterOcclusion's contact-occlusion field
## (`occ_map`, RGBA16F Texture2DRD). Runs `painter_occ_bin.glsl` + `painter_occ_raster.glsl`
## on `RenderingServer.get_rendering_device()` via `call_on_render_thread()`, eliminating
## CPU-side 16 MB float / 8 MB RGBAH shadow copies and ImageTexture upload stalls.
##
## Falls back cleanly to C++17 `occlusion_core` when `RenderingServer.get_rendering_device()`
## is null (headless CI, Compatibility renderer) or when `force_cpu` is enabled for testing.
## All RD RIDs are owned in a detached Dictionary and freed on the render thread in strict
## reverse dependency order (uniform sets -> buffers & texture -> pipelines -> shaders).

const BIN_SHADER := "res://painter/shaders/painter_occ_bin.glsl"
const RASTER_SHADER := "res://painter/shaders/painter_occ_raster.glsl"
const TILE_SIZE := 16
const MAX_PER_TILE := 256
const MARK_STRIDE_BYTES := 48
const MIN_MARKS_CAPACITY_BYTES := MARK_STRIDE_BYTES * 64

## Test/benchmark seam: disables Main-RD GPU compute even when a RenderingDevice exists.
static var force_cpu := false

var _tex_rd: Texture2DRD = null
var _state: Dictionary = {}
var _size := Vector2i.ZERO
var _dispatch_count := 0


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	if _tex_rd != null:
		_tex_rd.texture_rd_rid = RID()
	if not _state.is_empty():
		_state["alive"] = false
		_state.erase("tex_rd")
		var stale := _state
		_state = {}
		RenderingServer.call_on_render_thread(PainterOcclusionGpu._free_state_on_rt.bind(stale))


## True when Main-RD GPU compute is available and not disabled by `force_cpu`.
static func available() -> bool:
	return not force_cpu and RenderingServer.get_rendering_device() != null


## The live Texture2DRD bound to `occ_map`, or null until the first GPU dispatch.
func texture() -> Texture2DRD:
	return _tex_rd


## True once a Texture2DRD has been allocated and not failed on the render thread.
func is_ready() -> bool:
	return _tex_rd != null and not _state.is_empty() and not bool(_state.get("failed", false))


## Current texture dimensions in texels.
func current_size() -> Vector2i:
	return _size


## Number of GPU compute dispatches issued since creation or last release().
func dispatch_count() -> int:
	return _dispatch_count


## Dispatches tile-binned contact occlusion rasterization for `rect` (or the whole `size` grid
## when `rect` has no area) onto the Main RenderingDevice. Returns true when scheduled cleanly.
func dispatch(
	origin: Vector2,
	size: Vector2i,
	step_m: float,
	marks_flat: PackedFloat32Array,
	rect: Rect2i = Rect2i()
) -> bool:
	if not available() or size.x <= 0 or size.y <= 0 or step_m <= 0.0:
		return false
	if _state.is_empty():
		var bin_spirv := _load_spirv(BIN_SHADER)
		var ras_spirv := _load_spirv(RASTER_SHADER)
		if bin_spirv == null or ras_spirv == null:
			return false
		_tex_rd = Texture2DRD.new()
		_state = {
			"alive": true,
			"failed": false,
			"bin_spirv": bin_spirv,
			"ras_spirv": ras_spirv,
			"s_bin": RID(),
			"p_bin": RID(),
			"s_ras": RID(),
			"p_ras": RID(),
			"b_marks": RID(),
			"marks_cap": 0,
			"b_counts": RID(),
			"b_indices": RID(),
			"max_tiles": 0,
			"tex_occ": RID(),
			"size": Vector2i.ZERO,
			"u_bin": RID(),
			"u_ras": RID(),
			"tex_rd": _tex_rd,
		}
	if bool(_state.get("failed", false)):
		return false
	var full := Rect2i(Vector2i.ZERO, size)
	var active := full if (not rect.has_area() or size != _size) else rect.intersection(full)
	if not active.has_area():
		return true
	@warning_ignore("integer_division")
	var mark_count := marks_flat.size() / 12
	var marks_bytes := marks_flat.to_byte_array() if mark_count > 0 else PackedByteArray()
	_size = size
	_dispatch_count += 1
	var req := {
		"origin": origin,
		"size": size,
		"step_m": step_m,
		"mark_count": mark_count,
		"marks_bytes": marks_bytes,
		"rect": active,
	}
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._dispatch_on_rt.bind(_state, req))
	return not bool(_state.get("failed", false))


## Detaches Texture2DRD and frees all RD resources in strict reverse dependency order on the render
## thread. Caller must unbind `occ_map` from all ShaderMaterials before calling release().
func release() -> void:
	_size = Vector2i.ZERO
	if _tex_rd != null:
		_tex_rd.texture_rd_rid = RID()
		_tex_rd = null
	if _state.is_empty():
		return
	_state["alive"] = false
	_state.erase("tex_rd")
	var stale := _state
	_state = {}
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._free_state_on_rt.bind(stale))


## Validates both production #[compute] GLSL shaders (works under --headless CI via RDShaderFile).
static func validate_shaders() -> Dictionary:
	var out := {}
	for key: String in ["bin", "raster"]:
		var path := BIN_SHADER if key == "bin" else RASTER_SHADER
		var exists := FileAccess.file_exists(path)
		var info := {
			"path": path,
			"exists": exists,
			"has_compute_tag": false,
			"has_version_450": false,
			"rd_shader_loaded": false,
			"base_error": "",
			"compile_error": "",
			"spirv_bytes": 0,
		}
		if exists:
			var raw := FileAccess.get_file_as_string(path)
			info["has_compute_tag"] = raw.strip_edges().begins_with("#[compute]")
			info["has_version_450"] = raw.contains("#version 450")
			var sf := load(path) as RDShaderFile
			if sf != null:
				info["rd_shader_loaded"] = true
				info["base_error"] = sf.get_base_error()
				var sp := sf.get_spirv()
				if sp != null:
					info["compile_error"] = sp.compile_error_compute
					info["spirv_bytes"] = sp.bytecode_compute.size()
		out[key] = info
	return out


## Reads back the live Main-RD texture bytes on the render thread (tests/parity probes only; never
## called on the production hot path).
func readback_bytes_sync() -> PackedByteArray:
	if _state.is_empty() or not available():
		return PackedByteArray()
	var box := {"bytes": PackedByteArray()}
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._readback_on_rt.bind(_state, box))
	return box["bytes"]


## One-shot Local-RD execution of the production shaders for headless-safe GPU parity tests.
static func run_local_once(
	marks_flat: PackedFloat32Array,
	origin: Vector2,
	size: Vector2i,
	step_m: float,
	rect: Rect2i = Rect2i()
) -> Dictionary:
	var rd := RenderingServer.create_local_rendering_device()
	if rd == null:
		return {"available": false}
	var bin_spirv := _load_spirv(BIN_SHADER, rd)
	var ras_spirv := _load_spirv(RASTER_SHADER, rd)
	if bin_spirv == null or ras_spirv == null:
		rd.free()
		return {"available": true, "ok": false, "error": "SPIR-V compilation failed"}
	var s_bin := rd.shader_create_from_spirv(bin_spirv)
	var p_bin := rd.compute_pipeline_create(s_bin)
	var s_ras := rd.shader_create_from_spirv(ras_spirv)
	var p_ras := rd.compute_pipeline_create(s_ras)
	@warning_ignore("integer_division")
	var mark_count := marks_flat.size() / 12
	var mb := marks_flat.to_byte_array() if mark_count > 0 else PackedByteArray()
	var cap := maxi(mb.size(), MIN_MARKS_CAPACITY_BYTES)
	var init_b := mb
	if init_b.size() < cap:
		init_b = mb.duplicate()
		init_b.resize(cap)
	var max_tiles := ceili(size.x / float(TILE_SIZE)) * ceili(size.y / float(TILE_SIZE))
	var b_marks := rd.storage_buffer_create(cap, init_b)
	var b_counts := rd.storage_buffer_create((maxi(1, max_tiles) + 1) * 4)
	var b_indices := rd.storage_buffer_create(maxi(1, max_tiles) * MAX_PER_TILE * 4)
	var tex_occ := _create_occ_texture(rd, size, false)
	var u_bin := _create_bin_uniform_set(rd, s_bin, b_marks, b_counts, b_indices)
	var u_ras := _create_ras_uniform_set(rd, s_ras, b_marks, b_counts, b_indices, tex_occ)
	var full := Rect2i(Vector2i.ZERO, size)
	var active := rect.intersection(full) if rect.has_area() else full
	var ctx := {
		"p_bin": p_bin,
		"u_bin": u_bin,
		"p_ras": p_ras,
		"u_ras": u_ras,
		"b_counts": b_counts,
	}
	var req := {
		"origin": origin,
		"size": size,
		"step_m": step_m,
		"mark_count": mark_count,
		"rect": active,
	}
	_encode_passes(rd, ctx, req)
	rd.submit()
	rd.sync()
	var tx := ceili(active.size.x / float(TILE_SIZE))
	var ty := ceili(active.size.y / float(TILE_SIZE))
	var ov_bytes := rd.buffer_get_data(b_counts, tx * ty * 4, 4)
	var overflow := ov_bytes.decode_u32(0) if ov_bytes.size() == 4 else 0
	var bytes := rd.texture_get_data(tex_occ, 0)
	for rid: RID in [
		u_bin, u_ras, b_marks, b_counts, b_indices, tex_occ, p_bin, p_ras, s_bin, s_ras
	]:
		if rid.is_valid():
			rd.free_rid(rid)
	rd.free()
	return {"available": true, "ok": true, "bytes": bytes, "overflow": overflow}


# --- Render-thread static helpers (never capture instance `self`) -------------------------


static func _load_spirv(path: String, rd: RenderingDevice = null) -> RDShaderSPIRV:
	var sf := load(path) as RDShaderFile
	if sf != null and sf.get_base_error().is_empty():
		var sp := sf.get_spirv()
		if (
			sp != null
			and sp.compile_error_compute.is_empty()
			and not sp.bytecode_compute.is_empty()
		):
			return sp
	if rd == null:
		rd = RenderingServer.get_rendering_device()
	if rd == null or not FileAccess.file_exists(path):
		return null
	var src := RDShaderSource.new()
	src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	src.source_compute = FileAccess.get_file_as_string(path).trim_prefix("#[compute]")
	var compiled := rd.shader_compile_spirv_from_source(src)
	if compiled == null or not compiled.compile_error_compute.is_empty():
		return null
	return compiled


static func _uniform(binding: int, utype: RenderingDevice.UniformType, rid: RID) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = utype
	u.binding = binding
	u.add_id(rid)
	return u


static func _create_occ_texture(rd: RenderingDevice, size: Vector2i, sampling: bool) -> RID:
	var tf := RDTextureFormat.new()
	tf.width = size.x
	tf.height = size.y
	tf.format = RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	var usage := (
		RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT
	)
	if sampling:
		usage |= RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
	tf.usage_bits = usage
	return rd.texture_create(tf, RDTextureView.new(), [])


static func _create_bin_uniform_set(
	rd: RenderingDevice, s_bin: RID, b_marks: RID, b_counts: RID, b_indices: RID
) -> RID:
	var ub := RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	var items: Array[RDUniform] = [
		_uniform(0, ub, b_marks),
		_uniform(1, ub, b_counts),
		_uniform(2, ub, b_indices),
	]
	return rd.uniform_set_create(items, s_bin, 0)


static func _create_ras_uniform_set(
	rd: RenderingDevice, s_ras: RID, b_marks: RID, b_counts: RID, b_indices: RID, tex_occ: RID
) -> RID:
	var ub := RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER
	var ui := RenderingDevice.UNIFORM_TYPE_IMAGE
	var items: Array[RDUniform] = [
		_uniform(0, ub, b_marks),
		_uniform(1, ub, b_counts),
		_uniform(2, ub, b_indices),
		_uniform(3, ui, tex_occ),
	]
	return rd.uniform_set_create(items, s_ras, 0)


static func _ensure_pipelines(rd: RenderingDevice, st: Dictionary) -> bool:
	if (st["p_bin"] as RID).is_valid() and (st["p_ras"] as RID).is_valid():
		return true
	var bin_sp: RDShaderSPIRV = st.get("bin_spirv")
	var ras_sp: RDShaderSPIRV = st.get("ras_spirv")
	if bin_sp == null or ras_sp == null:
		st["failed"] = true
		return false
	var s_bin := rd.shader_create_from_spirv(bin_sp)
	var p_bin := rd.compute_pipeline_create(s_bin) if s_bin.is_valid() else RID()
	var s_ras := rd.shader_create_from_spirv(ras_sp)
	var p_ras := rd.compute_pipeline_create(s_ras) if s_ras.is_valid() else RID()
	st["s_bin"] = s_bin
	st["p_bin"] = p_bin
	st["s_ras"] = s_ras
	st["p_ras"] = p_ras
	st.erase("bin_spirv")
	st.erase("ras_spirv")
	if not (s_bin.is_valid() and p_bin.is_valid() and s_ras.is_valid() and p_ras.is_valid()):
		st["failed"] = true
		_free_state_on_rt(st)
		return false
	return true


static func _ensure_buffers(
	rd: RenderingDevice, st: Dictionary, size: Vector2i, need_marks_bytes: int
) -> bool:
	var old_size: Vector2i = st["size"]
	var old_cap: int = st["marks_cap"]
	var size_changed := old_size != size or not (st["tex_occ"] as RID).is_valid()
	var cap_changed := need_marks_bytes > old_cap or not (st["b_marks"] as RID).is_valid()
	if not size_changed and not cap_changed:
		return (st["u_bin"] as RID).is_valid() and (st["u_ras"] as RID).is_valid()
	# Free uniform sets first (strict reverse dependency order).
	for key: String in ["u_bin", "u_ras"]:
		var urid: RID = st[key]
		if urid.is_valid():
			rd.free_rid(urid)
			st[key] = RID()
	if size_changed:
		var old_tex: RID = st["tex_occ"]
		var old_cnt: RID = st["b_counts"]
		var old_idx: RID = st["b_indices"]
		var max_tiles := maxi(
			1, ceili(size.x / float(TILE_SIZE)) * ceili(size.y / float(TILE_SIZE))
		)
		var new_tex := _create_occ_texture(rd, size, true)
		var new_cnt := rd.storage_buffer_create((max_tiles + 1) * 4)
		var new_idx := rd.storage_buffer_create(max_tiles * MAX_PER_TILE * 4)
		if not (new_tex.is_valid() and new_cnt.is_valid() and new_idx.is_valid()):
			for r: RID in [new_tex, new_cnt, new_idx]:
				if r.is_valid():
					rd.free_rid(r)
			st["failed"] = true
			return false
		var tex_rd: Texture2DRD = st.get("tex_rd")
		if tex_rd != null:
			tex_rd.texture_rd_rid = new_tex
		for r: RID in [old_cnt, old_idx, old_tex]:
			if r.is_valid():
				rd.free_rid(r)
		st["tex_occ"] = new_tex
		st["b_counts"] = new_cnt
		st["b_indices"] = new_idx
		st["max_tiles"] = max_tiles
		st["size"] = size
	if cap_changed:
		var old_bm: RID = st["b_marks"]
		var new_cap := maxi(need_marks_bytes, MIN_MARKS_CAPACITY_BYTES)
		if old_cap > 0 and new_cap < old_cap * 2:
			new_cap = old_cap * 2
		var new_bm := rd.storage_buffer_create(new_cap)
		if not new_bm.is_valid():
			st["failed"] = true
			return false
		if old_bm.is_valid():
			rd.free_rid(old_bm)
		st["b_marks"] = new_bm
		st["marks_cap"] = new_cap
	var u_bin := _create_bin_uniform_set(
		rd, st["s_bin"], st["b_marks"], st["b_counts"], st["b_indices"]
	)
	var u_ras := _create_ras_uniform_set(
		rd, st["s_ras"], st["b_marks"], st["b_counts"], st["b_indices"], st["tex_occ"]
	)
	st["u_bin"] = u_bin
	st["u_ras"] = u_ras
	if not (u_bin.is_valid() and u_ras.is_valid()):
		st["failed"] = true
		return false
	return true


static func _encode_passes(rd: RenderingDevice, st: Dictionary, req: Dictionary) -> void:
	var origin: Vector2 = req["origin"]
	var size: Vector2i = req["size"]
	var step_m := float(req["step_m"])
	var mark_count := int(req["mark_count"])
	var rect: Rect2i = req["rect"]
	var tx := ceili(rect.size.x / float(TILE_SIZE))
	var ty := ceili(rect.size.y / float(TILE_SIZE))
	rd.buffer_clear(st["b_counts"], 0, (tx * ty + 1) * 4)
	var p := PackedInt32Array(
		[0, 0, 0, mark_count, size.x, size.y, rect.position.x, rect.position.y]
	)
	p.append_array([rect.end.x, rect.end.y, tx, ty])
	var pc := p.to_byte_array()
	pc.encode_float(0, origin.x)
	pc.encode_float(4, origin.y)
	pc.encode_float(8, step_m)
	if mark_count > 0:
		var cl_bin := rd.compute_list_begin()
		rd.compute_list_bind_compute_pipeline(cl_bin, st["p_bin"])
		rd.compute_list_bind_uniform_set(cl_bin, st["u_bin"], 0)
		rd.compute_list_set_push_constant(cl_bin, pc, pc.size())
		rd.compute_list_dispatch(cl_bin, ceili(mark_count / 64.0), 1, 1)
		rd.compute_list_end()
	var cl_ras := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl_ras, st["p_ras"])
	rd.compute_list_bind_uniform_set(cl_ras, st["u_ras"], 0)
	rd.compute_list_set_push_constant(cl_ras, pc, pc.size())
	rd.compute_list_dispatch(cl_ras, tx, ty, 1)
	rd.compute_list_end()


static func _dispatch_on_rt(st: Dictionary, req: Dictionary) -> void:
	if not bool(st.get("alive", false)) or bool(st.get("failed", false)):
		return
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		st["failed"] = true
		return
	if not _ensure_pipelines(rd, st):
		return
	var marks_bytes: PackedByteArray = req["marks_bytes"]
	if not _ensure_buffers(rd, st, req["size"], marks_bytes.size()):
		return
	if not marks_bytes.is_empty():
		rd.buffer_update(st["b_marks"], 0, marks_bytes.size(), marks_bytes)
	_encode_passes(rd, st, req)


static func _readback_on_rt(st: Dictionary, box: Dictionary) -> void:
	if not bool(st.get("alive", false)):
		return
	var rd := RenderingServer.get_rendering_device()
	var tex_occ: RID = st.get("tex_occ", RID())
	if rd != null and tex_occ.is_valid():
		box["bytes"] = rd.texture_get_data(tex_occ, 0)


static func _free_state_on_rt(st: Dictionary) -> void:
	var rd := RenderingServer.get_rendering_device()
	# Strict reverse dependency order: uniform sets -> buffers & texture -> pipelines -> shaders.
	var order: Array[String] = [
		"u_bin",
		"u_ras",
		"b_marks",
		"b_counts",
		"b_indices",
		"tex_occ",
		"p_bin",
		"p_ras",
		"s_bin",
		"s_ras"
	]
	for key: String in order:
		var rid: RID = st.get(key, RID())
		if rid.is_valid():
			if rd != null:
				rd.free_rid(rid)
			st[key] = RID()
	st["alive"] = false
	st["marks_cap"] = 0
	st["max_tiles"] = 0
	st["size"] = Vector2i.ZERO
	st.erase("bin_spirv")
	st.erase("ras_spirv")
	st.erase("tex_rd")
