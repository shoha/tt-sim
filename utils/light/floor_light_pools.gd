class_name FloorLightPools
extends RefCounted

## Per-floor light-pool stack supporting open-sky interior lighting (`interior_mask` gating under
## open-sky moods like `summer`, automatic exterior window daylight shafts, and zero cross-floor
## bleed between upper and lower stories).
##
## Uses TTVisibilityNative.raster_light_pools_rect() for exact-visibility sub-millisecond dirty
## updates on door open/close, with a pure GDScript fallback when the native library is absent.

const TEXEL_M := 0.25
const WALL_SOFT_M := 0.2
const NEAR_M := 0.22
const EDGE_REACH := 1.1
## Default room light-pool palette matching core.sheet's :world pool-shade/mid/lit/core
## (#21215c, #574f9e, #f7e6c2, #ffd27a; shade.w = pool-own-hue 0.35), kept here so utils/ never
## imports painter/ classes (test_boot_graph.gd).
const DEFAULT_ROOM_PALETTE: Array[Vector4] = [
	Vector4(0.1294, 0.1294, 0.3608, 0.35),
	Vector4(0.3412, 0.3098, 0.6196, 0.0),
	Vector4(0.9686, 0.9020, 0.7608, 0.0),
	Vector4(1.0000, 0.8235, 0.4784, 0.0),
]

var bounds := Rect2(-16.0, -16.0, 32.0, 32.0)
var grid_size := Vector2i(128, 128)
var texel_m := TEXEL_M
var floor_count := 0
var open_sky_mode := true
var sun_dir := Vector3(0.45, 0.72, 0.52)
var daylight_color := Color(0.84, 0.91, 1.0)

var _plan: BuildingPlan = null
var _floor_rgba: Array[PackedByteArray] = []
var _floor_masks: Array[PackedByteArray] = []
var _floor_lights: Array[Array] = []
var _pool_array: Texture2DArray = null
var _mask_array: Texture2DArray = null
var _last_stats := {"ms": 0.0, "floors_updated": 0, "texels": 0, "native": false}


## Configures the per-floor light pool stack for `plan` over world XZ `world_bounds`.
func setup(
	plan: BuildingPlan,
	world_bounds := Rect2(-16.0, -16.0, 32.0, 32.0),
	step_m := TEXEL_M,
	open_sky := true
) -> void:
	_plan = plan
	bounds = world_bounds
	texel_m = maxf(step_m, 0.05)
	grid_size = Vector2i(
		maxi(1, ceili(maxf(bounds.size.x, texel_m) / texel_m)),
		maxi(1, ceili(maxf(bounds.size.y, texel_m) / texel_m))
	)
	open_sky_mode = open_sky
	rebuild_all()


## Updates the sun direction and daylight tint (refreshes automatic exterior window shafts).
func set_sun(direction: Vector3, color := Color(0.84, 0.91, 1.0)) -> void:
	sun_dir = direction
	daylight_color = color
	if _plan == null:
		return
	rebuild_all()


## Rebuilds every floor's interior mask, light list, and light-pool layer from `_plan`, then
## uploads both Texture2DArrays (updating in place when dimensions and layer count match so
## bound materials stay live).
func rebuild_all() -> Dictionary:
	var t0 := Time.get_ticks_usec()
	if _plan == null:
		return {"ms": 0.0, "floors_updated": 0, "texels": 0, "native": false}
	floor_count = maxi(1, _plan.floor_count())
	var expected_bytes := grid_size.x * grid_size.y * 4
	_floor_rgba.resize(floor_count)
	_floor_masks.resize(floor_count)
	_floor_lights.resize(floor_count)
	for fi in floor_count:
		if _floor_rgba[fi].size() != expected_bytes:
			var rgba := PackedByteArray()
			rgba.resize(expected_bytes)
			rgba.fill(0)
			_floor_rgba[fi] = rgba
		_floor_masks[fi] = _plan.interior_mask_bytes(fi, grid_size, bounds.position, texel_m)
		_floor_lights[fi] = _normalize_lights(fi)
	var full := Rect2i(Vector2i.ZERO, grid_size)
	var texels := 0
	for fi in floor_count:
		texels += _raster_floor(fi, full)
	_upload_arrays()
	_last_stats = {
		"ms": (Time.get_ticks_usec() - t0) / 1000.0,
		"floors_updated": floor_count,
		"texels": texels,
		"native": VisibilityNative.is_available(),
	}
	return _last_stats


## Incrementally updates ONLY the dirty region on `floor_idx` affected by toggling `portal_id`
## (e.g., opening or closing a door). Other floors are untouched (zero cross-floor bleed).
func update_for_portal(portal_id: String) -> Dictionary:
	var t0 := Time.get_ticks_usec()
	if _plan == null:
		return {"ms": 0.0, "floors_updated": 0, "texels": 0, "native": false}
	var p := _plan.get_portal(portal_id)
	if p.is_empty():
		return {"ms": 0.0, "floors_updated": 0, "texels": 0, "native": false}
	var fi := int(p["floor"])
	if fi < 0 or fi >= floor_count:
		return {"ms": 0.0, "floors_updated": 0, "texels": 0, "native": false}
	var p_mid := (Vector2(p["a"]) + Vector2(p["b"])) * 0.5
	var p_half := Vector2(p["a"]).distance_to(Vector2(p["b"])) * 0.5 + 0.5
	var dirty_world := Rect2()
	var any := false
	for l: Dictionary in _floor_lights[fi]:
		var xz: Vector2 = l["xz"]
		var reach := float(l["radius"]) * EDGE_REACH
		if xz.distance_to(p_mid) <= reach + p_half:
			var r := Rect2(xz - Vector2(reach, reach), Vector2(reach, reach) * 2.0)
			dirty_world = r if not any else dirty_world.merge(r)
			any = true
	var texels := 0
	if any:
		var dirty_px := _world_to_pixel_rect(dirty_world)
		texels = _raster_floor(fi, dirty_px)
		_upload_pool_layer(fi)
	_last_stats = {
		"ms": (Time.get_ticks_usec() - t0) / 1000.0,
		"floors_updated": 1 if any else 0,
		"texels": texels,
		"native": VisibilityNative.is_available(),
	}
	return _last_stats


## The uploaded RGBA8 Texture2DArray of per-floor light pools (layer i = floor i).
func get_pool_texture_array() -> Texture2DArray:
	return _pool_array


## The uploaded L8 Texture2DArray of per-floor interior masks (layer i = floor i).
func get_mask_texture_array() -> Texture2DArray:
	return _mask_array


## Shader rect mapping world XZ to texture UV: (origin.x, origin.y, 1/width, 1/height).
func shader_rect() -> Vector4:
	var extent := Vector2(grid_size) * texel_m
	return Vector4(
		bounds.position.x, bounds.position.y, 1.0 / maxf(extent.x, 1e-3), 1.0 / maxf(extent.y, 1e-3)
	)


## Samples floor `floor_idx`'s rastered light pool at map XZ `xz`: Color(r, g, b, strength).
func sample(floor_idx: int, xz: Vector2) -> Color:
	if floor_idx < 0 or floor_idx >= floor_count:
		return Color(0, 0, 0, 0)
	var data := _floor_rgba[floor_idx]
	if data.is_empty():
		return Color(0, 0, 0, 0)
	var t := ((xz - bounds.position) / texel_m).floor()
	if t.x < 0 or t.y < 0 or t.x >= grid_size.x or t.y >= grid_size.y:
		return Color(0, 0, 0, 0)
	var at := (int(t.y) * grid_size.x + int(t.x)) * 4
	return Color8(data[at], data[at + 1], data[at + 2], data[at + 3])


## Samples floor `floor_idx`'s interior mask at map XZ `xz` (0.0 outdoor .. 1.0 indoor).
func sample_interior_mask(floor_idx: int, xz: Vector2) -> float:
	if floor_idx < 0 or floor_idx >= floor_count:
		return 0.0
	var mask := _floor_masks[floor_idx]
	if mask.is_empty():
		return 0.0
	var t := ((xz - bounds.position) / texel_m).floor()
	if t.x < 0 or t.y < 0 or t.x >= grid_size.x or t.y >= grid_size.y:
		return 0.0
	return float(mask[int(t.y) * grid_size.x + int(t.x)]) / 255.0


## Last build / update timing stats.
func stats() -> Dictionary:
	return _last_stats


## Returns the normalized light list currently active on `floor_idx`.
func lights_on_floor(floor_idx: int) -> Array:
	if floor_idx < 0 or floor_idx >= _floor_lights.size():
		return []
	return _floor_lights[floor_idx]


## Publishes a coordinated interior room palette (defaults to core.sheet's room ramp) to shader
## globals without importing painter/ scripts.
static func publish_default_palette(
	palette: Array[Vector4] = DEFAULT_ROOM_PALETTE
) -> Array[Vector4]:
	if palette.size() == LightPoolField.PALETTE_GLOBALS.size():
		LightPoolField.shared().set_palette(palette)
	return palette


func _normalize_lights(floor_idx: int) -> Array:
	var raw := _plan.floor_lights(floor_idx, open_sky_mode, sun_dir, daylight_color)
	var out: Array = []
	for rec in raw:
		var kind := String(rec.get("kind", LightPoolField.DEFAULT_KIND))
		var spec: Dictionary = LightPoolField.KINDS.get(
			kind, LightPoolField.KINDS[LightPoolField.DEFAULT_KIND]
		)
		var id := String(rec.get("id", "l"))
		(
			out
			. append(
				{
					"id": id,
					"xz": Vector2(rec["xz"]),
					"radius": maxf(float(rec.get("radius", 5.0)), 0.1),
					"color": Color(rec.get("color", Color(1.0, 0.7, 0.35))),
					"strength": clampf(float(rec.get("strength", 1.0)), 0.0, 1.0),
					"kind": kind,
					"breathe": float(spec["breathe"]),
					"firm": float(spec["firm"]),
					"phase": float(hash(id) & 0xFFFF) / 65536.0 * TAU,
					"clip_to_interior": bool(rec.get("clip_to_interior", true)),
				}
			)
		)
	return out


func _raster_floor(floor_idx: int, dirty_px: Rect2i) -> int:
	if dirty_px.size.x <= 0 or dirty_px.size.y <= 0:
		return 0
	var expected_bytes := grid_size.x * grid_size.y * 4
	if _floor_rgba[floor_idx].size() != expected_bytes:
		var rgba := PackedByteArray()
		rgba.resize(expected_bytes)
		rgba.fill(0)
		_floor_rgba[floor_idx] = rgba
	var segs := _plan.occluder_segments_2d(floor_idx, true)
	var used_native := false
	if VisibilityNative.is_available():
		var bytes := VisibilityNative.raster_light_pools_rect(
			grid_size,
			bounds.position,
			texel_m,
			dirty_px,
			_floor_lights[floor_idx],
			segs,
			_floor_masks[floor_idx],
			_floor_rgba[floor_idx],
			WALL_SOFT_M,
			NEAR_M
		)
		if bytes.size() == expected_bytes:
			_floor_rgba[floor_idx] = bytes
			used_native = true
	if not used_native:
		_raster_floor_gdscript(floor_idx, dirty_px, segs)
	return dirty_px.size.x * dirty_px.size.y


func _raster_floor_gdscript(floor_idx: int, dirty_px: Rect2i, segs: PackedVector2Array) -> void:
	var data := _floor_rgba[floor_idx]
	var mask := _floor_masks[floor_idx]
	var lights := _floor_lights[floor_idx]
	for j in range(dirty_px.position.y, dirty_px.end.y):
		var pz := bounds.position.y + (float(j) + 0.5) * texel_m
		for i in range(dirty_px.position.x, dirty_px.end.x):
			var px := bounds.position.x + (float(i) + 0.5) * texel_m
			var idx := j * grid_size.x + i
			var at := idx * 4
			var mv := float(mask[idx]) / 255.0
			var keep := 1.0
			var csum := Vector3.ZERO
			var wsum := 0.0
			for l: Dictionary in lights:
				if bool(l["clip_to_interior"]) and mv <= 0.0:
					continue
				var lpos: Vector2 = l["xz"]
				var r := float(l["radius"])
				var d := lpos.distance_to(Vector2(px, pz))
				if d >= r * EDGE_REACH:
					continue
				if not VisibilityNative.test_los_2d(lpos, Vector2(px, pz), segs):
					continue
				var u := clampf(1.0 - d / r, 0.0, 1.0)
				var firm := float(l["firm"])
				var w := lerpf(u, smoothstep(0.0, 0.3, u), firm) * float(l["strength"])
				if bool(l["clip_to_interior"]):
					w *= mv
				w = clampf(w, 0.0, 1.0)
				if w <= 0.0:
					continue
				keep *= 1.0 - w
				var c: Color = l["color"]
				csum += Vector3(c.r, c.g, c.b) * w * w
				wsum += w * w
			if wsum <= 0.0:
				data[at] = 0
				data[at + 1] = 0
				data[at + 2] = 0
				data[at + 3] = 0
			else:
				var v := csum / wsum
				var m := maxf(maxf(v.x, v.y), maxf(v.z, 1e-4))
				data[at] = clampi(roundi(v.x / m * 255.0), 0, 255)
				data[at + 1] = clampi(roundi(v.y / m * 255.0), 0, 255)
				data[at + 2] = clampi(roundi(v.z / m * 255.0), 0, 255)
				data[at + 3] = clampi(roundi((1.0 - keep) * 255.0), 0, 255)
	_floor_rgba[floor_idx] = data


func _world_to_pixel_rect(world_rect: Rect2) -> Rect2i:
	var x0 := clampi(floori((world_rect.position.x - bounds.position.x) / texel_m), 0, grid_size.x)
	var z0 := clampi(floori((world_rect.position.y - bounds.position.y) / texel_m), 0, grid_size.y)
	var x1 := clampi(ceili((world_rect.end.x - bounds.position.x) / texel_m), 0, grid_size.x)
	var z1 := clampi(ceili((world_rect.end.y - bounds.position.y) / texel_m), 0, grid_size.y)
	return Rect2i(x0, z0, maxi(0, x1 - x0), maxi(0, z1 - z0))


func _upload_arrays() -> void:
	var pool_imgs: Array[Image] = []
	var mask_imgs: Array[Image] = []
	for fi in floor_count:
		pool_imgs.append(
			Image.create_from_data(
				grid_size.x, grid_size.y, false, Image.FORMAT_RGBA8, _floor_rgba[fi]
			)
		)
		mask_imgs.append(
			Image.create_from_data(
				grid_size.x, grid_size.y, false, Image.FORMAT_L8, _floor_masks[fi]
			)
		)
	var same_pool := (
		_pool_array != null
		and _pool_array.get_width() == grid_size.x
		and _pool_array.get_height() == grid_size.y
		and _pool_array.get_layers() == floor_count
	)
	if same_pool:
		for fi in floor_count:
			_pool_array.update_layer(pool_imgs[fi], fi)
	else:
		_pool_array = Texture2DArray.new()
		_pool_array.create_from_images(pool_imgs)
	var same_mask := (
		_mask_array != null
		and _mask_array.get_width() == grid_size.x
		and _mask_array.get_height() == grid_size.y
		and _mask_array.get_layers() == floor_count
	)
	if same_mask:
		for fi in floor_count:
			_mask_array.update_layer(mask_imgs[fi], fi)
	else:
		_mask_array = Texture2DArray.new()
		_mask_array.create_from_images(mask_imgs)


func _upload_pool_layer(floor_idx: int) -> void:
	if _pool_array == null:
		_upload_arrays()
		return
	var img := Image.create_from_data(
		grid_size.x, grid_size.y, false, Image.FORMAT_RGBA8, _floor_rgba[floor_idx]
	)
	_pool_array.update_layer(img, floor_idx)
