class_name PainterWaterDebris
extends RefCounted

## Flow-advected floating water debris (leaves, flower petals, winter ice chips) rendered in a
## single MultiMeshInstance3D (64..256 instances, 1 draw call, < 0.04 ms CPU).
##
## Lazy-loaded by PainterWater on painted maps that hold water. Advects each piece by bilinearly
## sampling the active flow map (RG8 or RGBA8) and bouncing gently off banks using WaterField's
## shore SDF (shore < BANK_BOUNCE_M). Season-tinted directly from core.sheet (Summer green leaves
## & petals, Autumn amber/russet leaves, Winter frosted ice chips). Disabled cleanly on Low water
## quality (water_quality_skip_fine_detail) and on dry maps.

const NODE_NAME := &"PainterWaterDebris"
const MIN_INSTANCES := 64
const MAX_INSTANCES := 256
const BANK_BOUNCE_M := 0.25
const FLOAT_LIFT_M := 0.018
const FLOW_SPEED_SCALE := 0.72
const CALM_DRIFT_M_S := 0.045
const BASE_LEAF_SIZE_M := 0.14
const BUF_STRIDE := 16
const STILL_BYTE := 128

## Shared stylized leaf/petal/ice-chip mesh & material (one draw call across every instance).
static var _shared_mesh: ArrayMesh = null
static var _shared_material: StandardMaterial3D = null

## The single MultiMeshInstance3D attached to the map root (null when detached or dry).
var node: MultiMeshInstance3D = null
## Current active instance count (0 when disabled on Low quality or dry maps).
var instance_count := 0
## Last step() duration in microseconds (for benchmarks and tests).
var last_step_usec := 0

var _map: Node3D = null
var _mm: MultiMesh = null
var _field: WaterField = null
var _flow_bytes := PackedByteArray()
var _flow_size := Vector2i.ZERO
var _flow_stride := 2
var _spawns := PackedVector2Array()
var _palette := PackedColorArray()
var _mood := "summer"
var _last_state: Dictionary = {}
var _phase := 0.0
var _enabled := false
var _paused_low_quality := false
var _enclosed := false

# Flat per-instance state arrays for cache-local advection with zero per-frame allocations.
var _px := PackedFloat32Array()
var _pz := PackedFloat32Array()
var _vx := PackedFloat32Array()
var _vz := PackedFloat32Array()
var _yaw := PackedFloat32Array()
var _spin := PackedFloat32Array()
var _scale := PackedFloat32Array()
var _age := PackedFloat32Array()
var _life := PackedFloat32Array()
var _buf := PackedFloat32Array()
var _rng := RandomNumberGenerator.new()
## Native C++17 DebrisSim handle (> 0 when WaterBodiesNative.debris_active() owns the simulation).
var _native_handle := 0


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _native_handle > 0:
		WaterBodiesNative.debris_destroy(_native_handle)
		_native_handle = 0


## True when Water Quality Low disables fine water detail (debris hides and skips CPU updates).
## Reads the Engine meta mirrored by SettingsMenu/SettingsApply alongside the global shader uniform
## so we never call RenderingServer.global_shader_parameter_get() at runtime (which stalls the GPU).
static func is_low_quality() -> bool:
	return Engine.get_meta(&"water_quality_skip_fine_detail", false) == true


## Season-tinted palette read directly from `sheet` (core.sheet) at `mood` and `elevation`:
## Summer -> fresh green leaves + petals, Autumn -> amber/russet leaves, Winter -> frosted ice.
static func season_palette(sheet: Dictionary, mood: String, elevation: float) -> PackedColorArray:
	var low := mood.to_lower()
	var roles: Array[String]
	if low.contains("winter"):
		roles = ["water-ice", "water-foam", "drift"]
	elif low.contains("autumn"):
		roles = ["dry-leaf", "flower-gold", "leaf", "litter"]
	else:
		roles = ["leaf", "grass", "flower-white", "flower-gold", "flower-rose"]
	var out := PackedColorArray()
	if not sheet.has(mood):
		return PackedColorArray([Color(0.35, 0.58, 0.28), Color(0.95, 0.92, 0.80)])
	for role in roles:
		var c := PainterSheet.tone(sheet, mood, role, elevation)
		out.append(c)
	return out


## True when debris is currently visible and actively stepping.
func is_active() -> bool:
	return (
		_enabled
		and instance_count > 0
		and node != null
		and is_instance_valid(node)
		and node.visible
	)


## Attaches or updates debris for `map`, `field`, active `flow_bytes` (`flow_size`), and sheet
## look `state` (`{"sheet", "mood", "elevation"}`). Disables cleanly on dry maps, enclosed rooms,
## or Low quality, while retaining context so toggling Low -> Medium/High resumes without reload.
func sync(
	map: Node3D,
	field: WaterField,
	flow_bytes: PackedByteArray,
	flow_size: Vector2i,
	state: Dictionary
) -> void:
	_map = map
	_field = field
	_flow_bytes = flow_bytes
	_flow_size = flow_size
	_last_state = state.duplicate()
	if flow_size.x > 0 and flow_size.y > 0 and flow_bytes.size() == flow_size.x * flow_size.y * 4:
		_flow_stride = 4
	else:
		_flow_stride = 2
	var sheet_id := str(state.get("sheet", "core"))
	_mood = str(state.get("mood", "summer"))
	var elevation := float(state.get("elevation", 45.0))
	var sheet := PainterSheet.load_sheet(sheet_id)
	_enclosed = PainterSheet.is_enclosed(sheet, _mood)
	_palette = season_palette(sheet, _mood, elevation)

	if map == null or not is_instance_valid(map) or field == null or _enclosed:
		_paused_low_quality = false
		_disable()
		return
	if is_low_quality():
		_paused_low_quality = true
		_disable()
		return
	_paused_low_quality = false

	_collect_spawns(field)
	if _spawns.is_empty():
		_disable()
		return

	var target_count := clampi(int(_spawns.size() / 3), MIN_INSTANCES, MAX_INSTANCES)
	var lin_palette := _linear_palette(_palette)
	_ensure_node(map, target_count)
	if WaterBodiesNative.debris_active():
		var res := (
			WaterBodiesNative
			. debris_sync(
				_native_handle,
				{
					"count": target_count,
					"size": field.size,
					"origin": field.origin,
					"step": field.step,
					"w": field.w,
					"ew": field.ew,
					"shore": field.shore,
					"flow_bytes": _flow_bytes,
					"flow_size": _flow_size,
					"flow_stride": _flow_stride,
					"spawns": _spawns,
					"palette": lin_palette,
					"is_winter": _mood.to_lower().contains("winter"),
				}
			)
		)
		var nbuf: PackedFloat32Array = res.get("buf", PackedFloat32Array())
		if nbuf.size() == target_count * BUF_STRIDE:
			_native_handle = int(res.get("handle", 0))
			instance_count = target_count
			_buf = nbuf
			_enabled = true
			node.visible = true
			_mm.buffer = _buf
			return
	if _native_handle > 0:
		WaterBodiesNative.debris_destroy(_native_handle)
		_native_handle = 0
	_seed_instances(target_count)
	_enabled = true
	node.visible = true
	_write_buffer_all()


## Updates season tints without respawning particle positions when sun elevation or mood changes.
## Also resumes debris cleanly when leaving an enclosed mood or toggling Low -> Medium/High quality.
func retone(state: Dictionary) -> void:
	_last_state = state.duplicate()
	var sheet_id := str(state.get("sheet", "core"))
	_mood = str(state.get("mood", "summer"))
	var elevation := float(state.get("elevation", 45.0))
	var sheet := PainterSheet.load_sheet(sheet_id)
	var was_enclosed := _enclosed
	_enclosed = PainterSheet.is_enclosed(sheet, _mood)
	_palette = season_palette(sheet, _mood, elevation)
	if _enclosed:
		_paused_low_quality = false
		_disable()
		return
	if is_low_quality():
		_paused_low_quality = true
		_disable()
		return
	if _paused_low_quality or was_enclosed:
		_paused_low_quality = false
		if _map != null and is_instance_valid(_map) and _field != null:
			sync(_map, _field, _flow_bytes, _flow_size, _last_state)
		return
	var lin_palette := _linear_palette(_palette)
	if _native_handle > 0 and WaterBodiesNative.debris_active():
		var nbuf := WaterBodiesNative.debris_retone(_native_handle, lin_palette)
		if nbuf.size() == instance_count * BUF_STRIDE:
			_buf = nbuf
			if _mm != null:
				_mm.buffer = _buf
			return
	if instance_count > 0 and _buf.size() == instance_count * BUF_STRIDE:
		_apply_palette_to_buffer()
		if _mm != null:
			_mm.buffer = _buf


## Advances floating debris by `dt` seconds: bilinearly samples flow, advects positions, bounces
## gently off banks where shore < BANK_BOUNCE_M, and uploads one contiguous MultiMesh buffer.
func step(dt: float) -> void:
	var t0 := Time.get_ticks_usec()
	if _enclosed:
		if _enabled:
			_disable()
		last_step_usec = Time.get_ticks_usec() - t0
		return
	if is_low_quality():
		_paused_low_quality = true
		if _enabled:
			_disable()
		last_step_usec = Time.get_ticks_usec() - t0
		return
	if _paused_low_quality:
		_paused_low_quality = false
		if _map != null and is_instance_valid(_map) and _field != null:
			sync(_map, _field, _flow_bytes, _flow_size, _last_state)
	if not _enabled or instance_count <= 0 or _field == null or _mm == null:
		last_step_usec = Time.get_ticks_usec() - t0
		return
	if dt <= 0.0:
		last_step_usec = Time.get_ticks_usec() - t0
		return
	if _native_handle > 0 and WaterBodiesNative.debris_active():
		var nbuf := WaterBodiesNative.debris_step(_native_handle, dt)
		if nbuf.size() == instance_count * BUF_STRIDE:
			_buf = nbuf
			_mm.buffer = _buf
			last_step_usec = Time.get_ticks_usec() - t0
			return
	var sdt := minf(dt, 0.1)
	_phase += sdt

	var nx := _field.size.x
	var nz := _field.size.y
	if nx < 3 or nz < 3:
		last_step_usec = Time.get_ticks_usec() - t0
		return
	var ox := _field.origin.x
	var oz := _field.origin.y
	var inv_sx := 1.0 / maxf(_field.step.x, 1e-5)
	var inv_sz := 1.0 / maxf(_field.step.y, 1e-5)
	var max_x := ox + float(nx - 1) * _field.step.x
	var max_z := oz + float(nz - 1) * _field.step.y
	var shore_arr := _field.shore
	var ew_arr := _field.ew
	var w_arr := _field.w
	var dry_sentinel := WaterGeometry.DRY * 0.5

	var has_flow := (
		_flow_size.x >= 2
		and _flow_size.y >= 2
		and _flow_bytes.size() == _flow_size.x * _flow_size.y * _flow_stride
	)
	var fw := _flow_size.x
	var fh := _flow_size.y
	var fstride := _flow_stride
	var inv_ext_x := float(fw) / maxf(max_x - ox, 1e-4)
	var inv_ext_z := float(fh) / maxf(max_z - oz, 1e-4)
	var flow_bytes := _flow_bytes

	var px := _px
	var pz := _pz
	var vx := _vx
	var vz := _vz
	var yaw := _yaw
	var spin := _spin
	var scl := _scale
	var age := _age
	var life := _life
	var buf := _buf
	var blend := minf(sdt * 4.5, 1.0)
	var n_spawns := _spawns.size()

	for i in instance_count:
		var a := age[i] + sdt
		var x := px[i]
		var z := pz[i]
		var cvx := vx[i]
		var cvz := vz[i]

		# Recycle expired or out-of-bounds pieces to an upstream wet spawn point.
		if a >= life[i] or x < ox or x > max_x or z < oz or z > max_z:
			if n_spawns > 0:
				var sp := _spawns[_rng.randi_range(0, n_spawns - 1)]
				x = sp.x
				z = sp.y
				a = 0.0
				cvx = 0.0
				cvz = 0.0

		# Sample active flow field (RG8 or RGBA8) bilinearly, falling back to gentle pond drift.
		var tvx := CALM_DRIFT_M_S * cos(_phase * 0.45 + float(i) * 1.13)
		var tvz := CALM_DRIFT_M_S * sin(_phase * 0.37 + float(i) * 0.89)
		if has_flow:
			var fx_f := clampf((x - ox) * inv_ext_x - 0.5, 0.0, float(fw - 1))
			var fz_f := clampf((z - oz) * inv_ext_z - 0.5, 0.0, float(fh - 1))
			var fi0 := mini(int(fx_f), fw - 2)
			var fj0 := mini(int(fz_f), fh - 2)
			var tx := fx_f - float(fi0)
			var tz := fz_f - float(fj0)
			var k00 := (fj0 * fw + fi0) * fstride
			var k10 := k00 + fstride
			var k01 := k00 + fw * fstride
			var k11 := k01 + fstride
			var r0 := lerpf(float(flow_bytes[k00]), float(flow_bytes[k10]), tx)
			var r1 := lerpf(float(flow_bytes[k01]), float(flow_bytes[k11]), tx)
			var g0 := lerpf(float(flow_bytes[k00 + 1]), float(flow_bytes[k10 + 1]), tx)
			var g1 := lerpf(float(flow_bytes[k01 + 1]), float(flow_bytes[k11 + 1]), tx)
			var fx_v := (lerpf(r0, r1, tz) / 255.0) * 2.0 - 1.0
			var fz_v := -((lerpf(g0, g1, tz) / 255.0) * 2.0 - 1.0)
			if fx_v * fx_v + fz_v * fz_v > 0.0004:
				tvx = fx_v * FLOW_SPEED_SCALE
				tvz = fz_v * FLOW_SPEED_SCALE

		cvx = lerpf(cvx, tvx, blend)
		cvz = lerpf(cvz, tvz, blend)
		x += cvx * sdt
		z += cvz * sdt

		# Check shore SDF and gently bounce off banks (shore < BANK_BOUNCE_M).
		var gx := clampi(int((x - ox) * inv_sx + 0.5), 1, nx - 2)
		var gz := clampi(int((z - oz) * inv_sz + 0.5), 1, nz - 2)
		var gidx := gz * nx + gx
		var sh := shore_arr[gidx]
		if w_arr[gidx] <= dry_sentinel or sh <= 0.0:
			if n_spawns > 0:
				var sp := _spawns[_rng.randi_range(0, n_spawns - 1)]
				x = sp.x
				z = sp.y
				a = 0.0
				cvx = 0.0
				cvz = 0.0
				gx = clampi(int((x - ox) * inv_sx + 0.5), 1, nx - 2)
				gz = clampi(int((z - oz) * inv_sz + 0.5), 1, nz - 2)
				gidx = gz * nx + gx
		elif sh < BANK_BOUNCE_M:
			# Shore SDF gradient points inward toward open water.
			var dsh_x := shore_arr[gidx + 1] - shore_arr[gidx - 1]
			var dsh_z := shore_arr[gidx + nx] - shore_arr[gidx - nx]
			var glen := sqrt(dsh_x * dsh_x + dsh_z * dsh_z)
			if glen > 1e-4:
				var in_x := dsh_x / glen
				var in_z := dsh_z / glen
				var push := (BANK_BOUNCE_M - sh) * 0.65
				x += in_x * push
				z += in_z * push
				var vn := cvx * in_x + cvz * in_z
				if vn < 0.0:
					cvx -= 1.6 * vn * in_x
					cvz -= 1.6 * vn * in_z
				gx = clampi(int((x - ox) * inv_sx + 0.5), 1, nx - 2)
				gz = clampi(int((z - oz) * inv_sz + 0.5), 1, nz - 2)
				gidx = gz * nx + gx

		var y := ew_arr[gidx] + FLOAT_LIFT_M
		var cur_yaw := yaw[i] + spin[i] * sdt
		var lf := life[i]
		# Smooth fade-in and fade-out scale envelope at birth & recycling so pieces never pop.
		var env := minf(minf(a / 0.6, (lf - a) / 0.8), 1.0)
		var sc := scl[i] * maxf(env, 0.0)
		var cy := cos(cur_yaw) * sc
		var sy := sin(cur_yaw) * sc

		px[i] = x
		pz[i] = z
		vx[i] = cvx
		vz[i] = cvz
		yaw[i] = cur_yaw
		age[i] = a

		var boff := i * BUF_STRIDE
		buf[boff + 0] = cy
		buf[boff + 1] = 0.0
		buf[boff + 2] = sy
		buf[boff + 3] = x
		buf[boff + 4] = 0.0
		buf[boff + 5] = sc
		buf[boff + 6] = 0.0
		buf[boff + 7] = y
		buf[boff + 8] = -sy
		buf[boff + 9] = 0.0
		buf[boff + 10] = cy
		buf[boff + 11] = z

	_px = px
	_pz = pz
	_vx = vx
	_vz = vz
	_yaw = yaw
	_age = age
	_buf = buf
	_mm.buffer = _buf
	last_step_usec = Time.get_ticks_usec() - t0


## Read-only snapshot of particle `i`'s current XZ position (for tests).
func particle_xz(index: int) -> Vector2:
	if index < 0 or index >= instance_count:
		return Vector2.ZERO
	if _native_handle > 0 and WaterBodiesNative.debris_active():
		return WaterBodiesNative.debris_particle_xz(_native_handle, index)
	return Vector2(_px[index], _pz[index])


## Overrides particle `i`'s position and velocity (for deterministic bank-bounce & advection tests).
func set_particle(index: int, pos: Vector2, vel: Vector2) -> void:
	if index < 0 or index >= instance_count:
		return
	if _native_handle > 0 and WaterBodiesNative.debris_active():
		WaterBodiesNative.debris_set_particle(_native_handle, index, pos, vel)
		return
	_px[index] = pos.x
	_pz[index] = pos.y
	_vx[index] = vel.x
	_vz[index] = vel.y
	_age[index] = 1.0
	_life[index] = 20.0


## Frees the MultiMeshInstance3D and releases all references.
func release() -> void:
	_enabled = false
	_paused_low_quality = false
	_enclosed = false
	instance_count = 0
	if _native_handle > 0:
		WaterBodiesNative.debris_destroy(_native_handle)
		_native_handle = 0
	if node != null and is_instance_valid(node):
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		node.free()
	node = null
	_mm = null
	_map = null
	_field = null
	_flow_bytes = PackedByteArray()
	_flow_size = Vector2i.ZERO
	_spawns = PackedVector2Array()
	_last_state = {}


# --- internals ------------------------------------------------------------------------


func _disable() -> void:
	_enabled = false
	instance_count = 0
	if node != null and is_instance_valid(node):
		node.visible = false
	if _mm != null:
		_mm.visible_instance_count = 0


func _collect_spawns(field: WaterField) -> void:
	_spawns = PackedVector2Array()
	var nx := field.size.x
	var nz := field.size.y
	if nx < 3 or nz < 3 or field.w.size() != nx * nz or field.shore.size() != nx * nz:
		return
	var stride := maxi(1, int(maxi(nx, nz) / 64.0))
	var dry_sentinel := WaterGeometry.DRY * 0.5
	for gz in range(1, nz - 1, stride):
		var row := gz * nx
		var wz := field.origin.y + float(gz) * field.step.y
		for gx in range(1, nx - 1, stride):
			var idx := row + gx
			if field.w[idx] > dry_sentinel and field.shore[idx] >= BANK_BOUNCE_M:
				_spawns.append(Vector2(field.origin.x + float(gx) * field.step.x, wz))


func _ensure_node(map: Node3D, count: int) -> void:
	if node == null or not is_instance_valid(node):
		node = MultiMeshInstance3D.new()
		node.name = NODE_NAME
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.set_meta(Constants.BOUNDS_EXEMPT_META, true)
		_mm = MultiMesh.new()
		_mm.transform_format = MultiMesh.TRANSFORM_3D
		_mm.use_colors = true
		_mm.mesh = _leaf_mesh()
		node.multimesh = _mm
		node.material_override = _leaf_material()
		map.add_child(node)
	elif node.get_parent() != map:
		if node.get_parent() != null:
			node.get_parent().remove_child(node)
		map.add_child(node)
	if _mm.instance_count != count:
		_mm.instance_count = count
	_mm.visible_instance_count = count


func _seed_instances(count: int) -> void:
	instance_count = count
	_px.resize(count)
	_pz.resize(count)
	_vx.resize(count)
	_vz.resize(count)
	_yaw.resize(count)
	_spin.resize(count)
	_scale.resize(count)
	_age.resize(count)
	_life.resize(count)
	_buf.resize(count * BUF_STRIDE)
	_rng.seed = 0x5731D3B5
	var n_spawns := _spawns.size()
	var is_winter := _mood.to_lower().contains("winter")
	for i in count:
		var sp := _spawns[_rng.randi_range(0, n_spawns - 1)]
		_px[i] = sp.x
		_pz[i] = sp.y
		_vx[i] = 0.0
		_vz[i] = 0.0
		_yaw[i] = _rng.randf_range(0.0, TAU)
		_spin[i] = _rng.randf_range(-0.9, 0.9) * (0.35 if is_winter else 1.0)
		_scale[i] = _rng.randf_range(0.75, 1.35) * (1.25 if is_winter else 1.0)
		_life[i] = _rng.randf_range(9.0, 18.0)
		_age[i] = _rng.randf_range(0.8, _life[i] - 1.0)
	_apply_palette_to_buffer()


static func _linear_palette(srgb_palette: PackedColorArray) -> PackedColorArray:
	var out := PackedColorArray()
	out.resize(srgb_palette.size())
	for i in srgb_palette.size():
		out[i] = srgb_palette[i].srgb_to_linear()
	return out


func _apply_palette_to_buffer() -> void:
	var lin := _linear_palette(_palette)
	var n_col := lin.size()
	if n_col == 0:
		return
	for i in instance_count:
		var col := lin[i % n_col]
		var boff := i * BUF_STRIDE
		_buf[boff + 12] = col.r
		_buf[boff + 13] = col.g
		_buf[boff + 14] = col.b
		_buf[boff + 15] = 1.0


func _write_buffer_all() -> void:
	if _field == null or _mm == null:
		return
	var nx := _field.size.x
	var nz := _field.size.y
	var ox := _field.origin.x
	var oz := _field.origin.y
	var inv_sx := 1.0 / maxf(_field.step.x, 1e-5)
	var inv_sz := 1.0 / maxf(_field.step.y, 1e-5)
	var ew_arr := _field.ew
	for i in instance_count:
		var x := _px[i]
		var z := _pz[i]
		var gx := clampi(int((x - ox) * inv_sx + 0.5), 0, nx - 1)
		var gz := clampi(int((z - oz) * inv_sz + 0.5), 0, nz - 1)
		var y := ew_arr[gz * nx + gx] + FLOAT_LIFT_M
		var sc := _scale[i]
		var cy := cos(_yaw[i]) * sc
		var sy := sin(_yaw[i]) * sc
		var boff := i * BUF_STRIDE
		_buf[boff + 0] = cy
		_buf[boff + 1] = 0.0
		_buf[boff + 2] = sy
		_buf[boff + 3] = x
		_buf[boff + 4] = 0.0
		_buf[boff + 5] = sc
		_buf[boff + 6] = 0.0
		_buf[boff + 7] = y
		_buf[boff + 8] = -sy
		_buf[boff + 9] = 0.0
		_buf[boff + 10] = cy
		_buf[boff + 11] = z
	_mm.buffer = _buf


## Shared stylized diamond-oval leaf/petal/ice-chip mesh (6 vertices, 4 triangles).
static func _leaf_mesh() -> ArrayMesh:
	if _shared_mesh != null:
		return _shared_mesh
	var s := BASE_LEAF_SIZE_M
	var verts := PackedVector3Array(
		[
			Vector3(0.0, 0.004, -s),
			Vector3(-s * 0.55, 0.010, -s * 0.2),
			Vector3(s * 0.55, 0.010, -s * 0.2),
			Vector3(-s * 0.45, 0.006, s * 0.45),
			Vector3(s * 0.45, 0.006, s * 0.45),
			Vector3(0.0, 0.0, s),
		]
	)
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	normals.fill(Vector3.UP)
	var indices := PackedInt32Array([0, 2, 1, 1, 2, 4, 1, 4, 3, 3, 4, 5])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	_shared_mesh = ArrayMesh.new()
	_shared_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _shared_mesh


static func _leaf_material() -> StandardMaterial3D:
	if _shared_material != null:
		return _shared_material
	_shared_material = StandardMaterial3D.new()
	_shared_material.vertex_color_use_as_albedo = true
	_shared_material.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	_shared_material.roughness = 1.0
	_shared_material.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
	_shared_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	return _shared_material
