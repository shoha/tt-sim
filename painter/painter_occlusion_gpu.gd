class_name PainterOcclusionGpu
extends RefCounted

## Main-RD zero-readback GPU compute host for PainterOcclusion's contact-occlusion field
## (`occ_map`, RGBA16F Texture2DRD). Runs `painter_occ_bin.glsl` + `painter_occ_raster.glsl`
## on `RenderingServer.get_rendering_device()` via `call_on_render_thread()`, eliminating
## CPU-side 16 MB float / 8 MB RGBAH shadow copies and ImageTexture upload stalls.
##
## Threading & Vulkan teardown safety:
## - All RD RIDs and `Texture2DRD.texture_rd_rid` mutations are owned exclusively by the render
##   thread inside `_RtHost`; the main thread passes immutable per-dispatch value snapshots and
##   reads/writes only mutex-guarded lifecycle flags (`alive`, `failed`, `last_error`) with the
##   mutex never held across RenderingServer/RenderingDevice calls.
## - Replaced buffers/textures (on resize/grow) and released hosts never call `rd.free_rid()` in
##   the same frame they were bound: RIDs enter a 2-frame deferred free ring (strict reverse
##   dependency order: uniform sets -> buffers & texture -> pipelines -> shaders) and flush
##   cleanly on shutdown (`flush_deferred_frees()`) so 0 RD RIDs leak at exit.
## - Falls back cleanly to C++17 `occlusion_core` when `RenderingServer.get_rendering_device()`
##   is null (headless CI, Compatibility renderer), when `force_cpu` is enabled, or on any
##   render-thread pipeline/allocation failure.

const BIN_SHADER := "res://painter/shaders/painter_occ_bin.glsl"
const RASTER_SHADER := "res://painter/shaders/painter_occ_raster.glsl"
const TILE_SIZE := 16
const MAX_PER_TILE := 256
const MARK_STRIDE_BYTES := 48
const MIN_MARKS_CAPACITY_BYTES := MARK_STRIDE_BYTES * 64
## Minimum rendered frames to wait after unbinding before calling `rd.free_rid()`.
const DEFER_FREE_FRAMES := 2

## Test/benchmark seam: disables Main-RD GPU compute even when a RenderingDevice exists.
static var force_cpu := false

static var _deferred_mutex := Mutex.new()
static var _deferred_batches: Array[Dictionary] = []
static var _exiting := false
static var _ticker_connected := false
static var _exit_connected := false
static var _warm_mutex := Mutex.new()
static var _warmed := false

var _tex_rd: Texture2DRD = null
var _host: _RtHost = null
var _spirv_sent := false
var _size := Vector2i.ZERO
var _dispatch_count := 0


## Thread-safe cross-thread handle: mutex-guarded lifecycle flags + render-thread-only RIDs.
class _RtHost:
	extends RefCounted

	# Render-thread-exclusive resources (never read or written on the main thread after _init).
	var tex_rd: Texture2DRD = null
	var s_bin := RID()
	var p_bin := RID()
	var s_ras := RID()
	var p_ras := RID()
	var b_marks := RID()
	var marks_cap := 0
	var b_counts := RID()
	var b_indices := RID()
	var max_tiles := 0
	var tex_occ := RID()
	var size := Vector2i.ZERO
	var u_bin := RID()
	var u_ras := RID()

	var _mutex := Mutex.new()
	var _alive := true
	var _failed := false
	var _last_error := ""

	func _init(rd_texture: Texture2DRD) -> void:
		tex_rd = rd_texture

	func is_alive() -> bool:
		_mutex.lock()
		var v := _alive
		_mutex.unlock()
		return v

	func mark_dead() -> void:
		_mutex.lock()
		_alive = false
		_mutex.unlock()

	func is_failed() -> bool:
		_mutex.lock()
		var v := _failed
		_mutex.unlock()
		return v

	func fail(reason: String) -> void:
		_mutex.lock()
		_failed = true
		_last_error = reason
		_mutex.unlock()

	func error_message() -> String:
		_mutex.lock()
		var msg := _last_error
		_mutex.unlock()
		return msg


## Synchronized box for test/probe texture readbacks across multi-threaded rendering.
class _ReadbackBox:
	extends RefCounted

	var sem := Semaphore.new()
	var bytes := PackedByteArray()


func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE:
		return
	if _host != null:
		_host.mark_dead()
		var stale := _host
		_host = null
		_tex_rd = null
		var frame := Engine.get_process_frames()
		RenderingServer.call_on_render_thread(PainterOcclusionGpu._retire_on_rt.bind(stale, frame))
		PainterOcclusionGpu._ensure_deferred_pump.call_deferred()


## True when Main-RD GPU compute is available and not disabled by `force_cpu`.
static func available() -> bool:
	return not force_cpu and RenderingServer.get_rendering_device() != null


## Pre-compiles both compute shader pipelines on the Main RenderingDevice during graphics warmup
## so the first map load pays no cold PSO compilation hitch on Vulkan/Metal. Safe to call
## repeatedly; no-op headless or when `force_cpu` is enabled.
static func warm_pipelines() -> bool:
	if not available():
		return false
	_warm_mutex.lock()
	var already := _warmed
	_warm_mutex.unlock()
	if already:
		return true
	var bin_spirv := _load_spirv(BIN_SHADER)
	var ras_spirv := _load_spirv(RASTER_SHADER)
	if bin_spirv == null or ras_spirv == null:
		return false
	RenderingServer.call_on_render_thread(
		PainterOcclusionGpu._warm_pipelines_on_rt.bind(bin_spirv, ras_spirv)
	)
	return true


## True once `warm_pipelines()` has compiled both compute PSOs on the Main RenderingDevice.
static func is_warmed() -> bool:
	_warm_mutex.lock()
	var v := _warmed
	_warm_mutex.unlock()
	return v


## Total RD RIDs currently queued in the 2-frame deferred free ring (tests & shutdown diagnostics).
static func pending_deferred_frees() -> int:
	_deferred_mutex.lock()
	var total := 0
	for batch: Dictionary in _deferred_batches:
		total += (batch["rids"] as Array).size()
	_deferred_mutex.unlock()
	return total


## True once process shutdown has started (`begin_shutdown()` / `root.tree_exiting`).
static func is_exiting() -> bool:
	_deferred_mutex.lock()
	var v := _exiting
	_deferred_mutex.unlock()
	return v


## Latches shutdown mode so any subsequent `_retire_on_rt()` frees RD RIDs directly on the render
## thread instead of deferring into a pump that will never tick again, then flushes pending frees.
## Called from `root.tree_exiting`, `Root._exit_tree()`, and benchmark shutdown hooks (never by
## mid-process `flush_deferred_frees()` test calls).
static func begin_shutdown() -> void:
	_deferred_mutex.lock()
	_exiting = true
	_deferred_mutex.unlock()
	var tree := Engine.get_main_loop() as SceneTree
	if (
		_exit_connected
		and tree != null
		and tree.root != null
		and tree.root.tree_exiting.is_connected(PainterOcclusionGpu.begin_shutdown)
	):
		tree.root.tree_exiting.disconnect(PainterOcclusionGpu.begin_shutdown)
	_exit_connected = false
	flush_deferred_frees()


## Test-only seam: clears the shutdown latch after a test verifies direct-free shutdown teardown.
static func _reset_shutdown_for_test() -> void:
	_deferred_mutex.lock()
	_exiting = false
	_deferred_mutex.unlock()


## Immediately flushes all queued deferred RD frees on the render thread (called at engine exit
## and in teardown tests before `RenderingDevice::finalize()`).
static func flush_deferred_frees() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		if (
			_ticker_connected
			and tree.process_frame.is_connected(PainterOcclusionGpu._on_deferred_frame)
		):
			tree.process_frame.disconnect(PainterOcclusionGpu._on_deferred_frame)
	_ticker_connected = false
	if RenderingServer.get_rendering_device() == null:
		_deferred_mutex.lock()
		_deferred_batches.clear()
		_deferred_mutex.unlock()
		return
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._flush_all_deferred_on_rt)


## The live Texture2DRD bound to `occ_map`, or null until the first GPU dispatch.
func texture() -> Texture2DRD:
	return _tex_rd


## True once a Texture2DRD has been allocated and not failed on the render thread.
func is_ready() -> bool:
	return _tex_rd != null and _host != null and not _host.is_failed()


## True when an asynchronous render-thread failure was recorded on this host.
func has_failed() -> bool:
	return _host != null and _host.is_failed()


## Last recorded render-thread failure message, or empty string.
func last_error() -> String:
	return _host.error_message() if _host != null else ""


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
	var bin_spirv: RDShaderSPIRV = null
	var ras_spirv: RDShaderSPIRV = null
	if _host == null:
		bin_spirv = _load_spirv(BIN_SHADER)
		ras_spirv = _load_spirv(RASTER_SHADER)
		if bin_spirv == null or ras_spirv == null:
			return false
		_tex_rd = Texture2DRD.new()
		# Materialize Texture2DRD's RenderingServer texture_rid on the main thread before any
		# render-thread bind so set_texture_rd_rid() only performs texture_replace().
		_tex_rd.get_rid()
		_host = _RtHost.new(_tex_rd)
		_spirv_sent = false
		_ensure_exit_hook()
	if _host.is_failed():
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
		"frame": Engine.get_process_frames(),
		"bin_spirv": bin_spirv if not _spirv_sent else null,
		"ras_spirv": ras_spirv if not _spirv_sent else null,
	}
	req.make_read_only()
	_spirv_sent = true
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._dispatch_on_rt.bind(_host, req))
	return not _host.is_failed()


## Detaches Texture2DRD and retires all RD resources on the render thread through the 2-frame
## deferred free ring in strict reverse dependency order. Caller must unbind `occ_map` from all
## ShaderMaterials before calling release().
func release() -> void:
	_size = Vector2i.ZERO
	_spirv_sent = false
	_tex_rd = null
	if _host == null:
		return
	_host.mark_dead()
	var stale := _host
	_host = null
	var frame := Engine.get_process_frames()
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._retire_on_rt.bind(stale, frame))
	_ensure_deferred_pump()


## Test seam: simulates an asynchronous render-thread failure on this host to exercise fallback
## recovery without mutating process-wide switches.
func _simulate_rt_failure_for_test(reason: String = "simulated vulkan error") -> void:
	if _host == null:
		return
	var target := _host
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._fail_host_on_rt.bind(target, reason))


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
## called on the production hot path). Synchronized via Semaphore for multi-threaded rendering.
func readback_bytes_sync() -> PackedByteArray:
	if _host == null or not available() or _host.is_failed():
		return PackedByteArray()
	var box := _ReadbackBox.new()
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._readback_on_rt.bind(_host, box))
	box.sem.wait()
	return box.bytes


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
	var req := {
		"origin": origin,
		"size": size,
		"step_m": step_m,
		"mark_count": mark_count,
		"rect": active,
	}
	_encode_passes(rd, p_bin, u_bin, p_ras, u_ras, b_counts, req)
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


# --- Deferred free ring (main-thread pump + render-thread execution) ----------------------


static func _enqueue_deferred_on_rt(rids: Array[RID], enqueue_frame: int) -> void:
	var valid: Array[RID] = []
	for rid: RID in rids:
		if rid.is_valid():
			valid.append(rid)
	if valid.is_empty():
		return
	_deferred_mutex.lock()
	var exiting := _exiting
	if not exiting:
		(
			_deferred_batches
			. append(
				{
					"rids": valid,
					"frames_left": DEFER_FREE_FRAMES,
					"last_tick_frame": enqueue_frame,
				}
			)
		)
	_deferred_mutex.unlock()
	if exiting:
		_free_rids_on_rt(valid)
		return
	PainterOcclusionGpu._ensure_deferred_pump.call_deferred()


static func _ensure_exit_hook() -> void:
	if _exit_connected:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if (
		tree != null
		and tree.root != null
		and not tree.root.tree_exiting.is_connected(PainterOcclusionGpu.begin_shutdown)
	):
		tree.root.tree_exiting.connect(PainterOcclusionGpu.begin_shutdown, CONNECT_ONE_SHOT)
		_exit_connected = true


static func _ensure_deferred_pump() -> void:
	_ensure_exit_hook()
	if pending_deferred_frees() == 0:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	if (
		not _ticker_connected
		and not tree.process_frame.is_connected(PainterOcclusionGpu._on_deferred_frame)
	):
		tree.process_frame.connect(PainterOcclusionGpu._on_deferred_frame)
		_ticker_connected = true


static func _on_deferred_frame() -> void:
	if pending_deferred_frees() == 0:
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.process_frame.is_connected(PainterOcclusionGpu._on_deferred_frame):
			tree.process_frame.disconnect(PainterOcclusionGpu._on_deferred_frame)
		_ticker_connected = false
		return
	var frame := Engine.get_process_frames()
	RenderingServer.call_on_render_thread(PainterOcclusionGpu._tick_deferred_on_rt.bind(frame))


static func _tick_deferred_on_rt(current_frame: int) -> void:
	var to_free: Array[RID] = []
	var keep: Array[Dictionary] = []
	_deferred_mutex.lock()
	for batch: Dictionary in _deferred_batches:
		var last_frame := int(batch["last_tick_frame"])
		var left := int(batch["frames_left"])
		if current_frame > last_frame:
			left -= 1
			batch["frames_left"] = left
			batch["last_tick_frame"] = current_frame
		if left <= 0:
			for rid: RID in batch["rids"]:
				to_free.append(rid)
		else:
			keep.append(batch)
	_deferred_batches = keep
	_deferred_mutex.unlock()
	_free_rids_on_rt(to_free)


static func _flush_all_deferred_on_rt() -> void:
	var to_free: Array[RID] = []
	_deferred_mutex.lock()
	for batch: Dictionary in _deferred_batches:
		for rid: RID in batch["rids"]:
			to_free.append(rid)
	_deferred_batches.clear()
	_deferred_mutex.unlock()
	_free_rids_on_rt(to_free)


static func _free_rids_on_rt(rids: Array[RID]) -> void:
	if rids.is_empty():
		return
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	for rid: RID in rids:
		if rid.is_valid():
			rd.free_rid(rid)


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


static func _warm_pipelines_on_rt(bin_sp: RDShaderSPIRV, ras_sp: RDShaderSPIRV) -> void:
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		return
	var s_bin := rd.shader_create_from_spirv(bin_sp)
	var p_bin := rd.compute_pipeline_create(s_bin) if s_bin.is_valid() else RID()
	var s_ras := rd.shader_create_from_spirv(ras_sp)
	var p_ras := rd.compute_pipeline_create(s_ras) if s_ras.is_valid() else RID()
	var ok := s_bin.is_valid() and p_bin.is_valid() and s_ras.is_valid() and p_ras.is_valid()
	for rid: RID in [p_bin, p_ras, s_bin, s_ras]:
		if rid.is_valid():
			rd.free_rid(rid)
	if ok:
		_warm_mutex.lock()
		_warmed = true
		_warm_mutex.unlock()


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


static func _ensure_pipelines(
	rd: RenderingDevice, host: _RtHost, bin_sp: RDShaderSPIRV, ras_sp: RDShaderSPIRV
) -> bool:
	if host.p_bin.is_valid() and host.p_ras.is_valid():
		return true
	if bin_sp == null or ras_sp == null:
		_fail_host_on_rt(host, "missing compute SPIR-V")
		return false
	var s_bin := rd.shader_create_from_spirv(bin_sp)
	var p_bin := rd.compute_pipeline_create(s_bin) if s_bin.is_valid() else RID()
	var s_ras := rd.shader_create_from_spirv(ras_sp)
	var p_ras := rd.compute_pipeline_create(s_ras) if s_ras.is_valid() else RID()
	if not (s_bin.is_valid() and p_bin.is_valid() and s_ras.is_valid() and p_ras.is_valid()):
		for r: RID in [p_bin, p_ras, s_bin, s_ras]:
			if r.is_valid():
				rd.free_rid(r)
		_fail_host_on_rt(host, "compute pipeline creation failed")
		return false
	host.s_bin = s_bin
	host.p_bin = p_bin
	host.s_ras = s_ras
	host.p_ras = p_ras
	_warm_mutex.lock()
	_warmed = true
	_warm_mutex.unlock()
	return true


static func _ensure_buffers(
	rd: RenderingDevice, host: _RtHost, size: Vector2i, need_marks_bytes: int, frame: int
) -> bool:
	var size_changed := host.size != size or not host.tex_occ.is_valid()
	var cap_changed := need_marks_bytes > host.marks_cap or not host.b_marks.is_valid()
	if not size_changed and not cap_changed:
		return host.u_bin.is_valid() and host.u_ras.is_valid()

	# Retire old uniform sets and replaced buffers/texture via the 2-frame deferred free ring so
	# in-flight GPU command buffers never observe descriptor use-after-free on Vulkan.
	var retired: Array[RID] = []
	if host.u_bin.is_valid():
		retired.append(host.u_bin)
		host.u_bin = RID()
	if host.u_ras.is_valid():
		retired.append(host.u_ras)
		host.u_ras = RID()

	if size_changed:
		var old_tex := host.tex_occ
		var old_cnt := host.b_counts
		var old_idx := host.b_indices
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
			_enqueue_deferred_on_rt(retired, frame)
			_fail_host_on_rt(host, "texture or tile buffer allocation failed")
			return false
		if host.tex_rd != null and host.is_alive():
			host.tex_rd.texture_rd_rid = new_tex
		for r: RID in [old_cnt, old_idx, old_tex]:
			if r.is_valid():
				retired.append(r)
		host.tex_occ = new_tex
		host.b_counts = new_cnt
		host.b_indices = new_idx
		host.max_tiles = max_tiles
		host.size = size

	if cap_changed:
		var old_bm := host.b_marks
		var new_cap := maxi(need_marks_bytes, MIN_MARKS_CAPACITY_BYTES)
		if host.marks_cap > 0 and new_cap < host.marks_cap * 2:
			new_cap = host.marks_cap * 2
		var new_bm := rd.storage_buffer_create(new_cap)
		if not new_bm.is_valid():
			_enqueue_deferred_on_rt(retired, frame)
			_fail_host_on_rt(host, "marks buffer allocation failed")
			return false
		if old_bm.is_valid():
			retired.append(old_bm)
		host.b_marks = new_bm
		host.marks_cap = new_cap

	_enqueue_deferred_on_rt(retired, frame)
	var u_bin := _create_bin_uniform_set(
		rd, host.s_bin, host.b_marks, host.b_counts, host.b_indices
	)
	var u_ras := _create_ras_uniform_set(
		rd, host.s_ras, host.b_marks, host.b_counts, host.b_indices, host.tex_occ
	)
	if not (u_bin.is_valid() and u_ras.is_valid()):
		for r: RID in [u_bin, u_ras]:
			if r.is_valid():
				rd.free_rid(r)
		_fail_host_on_rt(host, "uniform set creation failed")
		return false
	host.u_bin = u_bin
	host.u_ras = u_ras
	return true


static func _encode_passes(
	rd: RenderingDevice,
	p_bin: RID,
	u_bin: RID,
	p_ras: RID,
	u_ras: RID,
	b_counts: RID,
	req: Dictionary
) -> void:
	var origin: Vector2 = req["origin"]
	var size: Vector2i = req["size"]
	var step_m := float(req["step_m"])
	var mark_count := int(req["mark_count"])
	var rect: Rect2i = req["rect"]
	var tx := ceili(rect.size.x / float(TILE_SIZE))
	var ty := ceili(rect.size.y / float(TILE_SIZE))
	rd.buffer_clear(b_counts, 0, (tx * ty + 1) * 4)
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
		rd.compute_list_bind_compute_pipeline(cl_bin, p_bin)
		rd.compute_list_bind_uniform_set(cl_bin, u_bin, 0)
		rd.compute_list_set_push_constant(cl_bin, pc, pc.size())
		rd.compute_list_dispatch(cl_bin, ceili(mark_count / 64.0), 1, 1)
		rd.compute_list_end()
	var cl_ras := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl_ras, p_ras)
	rd.compute_list_bind_uniform_set(cl_ras, u_ras, 0)
	rd.compute_list_set_push_constant(cl_ras, pc, pc.size())
	rd.compute_list_dispatch(cl_ras, tx, ty, 1)
	rd.compute_list_end()


static func _dispatch_on_rt(host: _RtHost, req: Dictionary) -> void:
	if not host.is_alive() or host.is_failed():
		return
	var frame := int(req["frame"])
	var rd := RenderingServer.get_rendering_device()
	if rd == null:
		_fail_host_on_rt(host, "RenderingDevice unavailable on render thread")
		return
	var bin_sp: RDShaderSPIRV = req["bin_spirv"]
	var ras_sp: RDShaderSPIRV = req["ras_spirv"]
	if not _ensure_pipelines(rd, host, bin_sp, ras_sp):
		return
	var marks_bytes: PackedByteArray = req["marks_bytes"]
	if not _ensure_buffers(rd, host, req["size"], marks_bytes.size(), frame):
		return
	if not marks_bytes.is_empty():
		rd.buffer_update(host.b_marks, 0, marks_bytes.size(), marks_bytes)
	_encode_passes(rd, host.p_bin, host.u_bin, host.p_ras, host.u_ras, host.b_counts, req)


static func _readback_on_rt(host: _RtHost, box: _ReadbackBox) -> void:
	if host.is_alive() and not host.is_failed():
		var rd := RenderingServer.get_rendering_device()
		if rd != null and host.tex_occ.is_valid():
			box.bytes = rd.texture_get_data(host.tex_occ, 0)
	box.sem.post()


## Records render-thread failure without clearing Texture2DRD or retiring bound RIDs: the main
## thread must unbind `occ_map` from every ShaderMaterial first (ordered ahead of `_retire_on_rt`
## in RenderingServer's FIFO command queue), then call `release()` (or drop via PREDELETE).
static func _fail_host_on_rt(host: _RtHost, reason: String) -> void:
	host.fail(reason)
	host.mark_dead()


static func _retire_on_rt(host: _RtHost, frame: int) -> void:
	host.mark_dead()
	if host.tex_rd != null:
		host.tex_rd.texture_rd_rid = RID()
		host.tex_rd = null
	# Strict reverse dependency order: uniform sets -> buffers & texture -> pipelines -> shaders.
	var rids: Array[RID] = [
		host.u_bin,
		host.u_ras,
		host.b_marks,
		host.b_counts,
		host.b_indices,
		host.tex_occ,
		host.p_bin,
		host.p_ras,
		host.s_bin,
		host.s_ras,
	]
	host.u_bin = RID()
	host.u_ras = RID()
	host.b_marks = RID()
	host.b_counts = RID()
	host.b_indices = RID()
	host.tex_occ = RID()
	host.p_bin = RID()
	host.p_ras = RID()
	host.s_bin = RID()
	host.s_ras = RID()
	host.marks_cap = 0
	host.max_tiles = 0
	host.size = Vector2i.ZERO
	_enqueue_deferred_on_rt(rids, frame)
