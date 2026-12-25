class_name WaterFlowBaker
extends RefCounted

## Bakes the map-wide flow map of a MapDocument's rivers: pure C++17 Bridson curl-free SDF
## obstacle-wrapping flow (`water_flow_core.{h,cpp}` via WaterBodiesNative) with an exact GDScript
## fallback whenever the native library is absent or version-mismatched. Deterministic; the RG8
## velocity map ships in MapDocument.water_flow, and live/baked RGBA8 maps additionally pack
## analytical obstacle bow-wave (B) and downstream V-wake/shear (A) masks for
## painter_water.gdshader.
##
## Frame (the contract with painter_water.gdshader's water_flow()):
##   texel (i, j) is image column i, row j (row 0 is the first row of the Image, sampled at v near
##   0); its center is u = (i + 0.5) / nx, v = (j + 0.5) / nz, map x = u * W - W/2, z = v * H - H/2.
##   R, G = (flow x, -flow z) * 0.5 + 0.5 as bytes (round(value * 255)); |f| is the 0..1 speed.
##   RGBA8 additionally packs B = upstream bow-wave proximity (0..255) and A = V-wake (0..255).

## Bump whenever bake() gives a different flow for the same document: every stored flow then goes
## stale and is rebaked at its next load.
const BAKE_VERSION := 2
## Hex digits of a stamp (owned by MapWaterIO so map I/O does not name WaterFlowBaker).
const STAMP_LENGTH := MapWaterIO.FLOW_STAMP_LENGTH
## Nominal texel size: about the default sample spacing (a 200 ft map bakes 244 x 244).
const TEXEL_M := 0.25
const MIN_TEXELS := 8
## Largest bake per axis; the reader accepts up to MapDocument.MAX_FLOW_TEXELS.
const MAX_BAKE_TEXELS := 512
## IDW and smoothing constants.
const IDW_EPSILON := 1e-3
const SMOOTHING_M := 0.75
const BANK_FADE_PASSES_AT_512 := 3
## The byte of zero flow.
const STILL := 128
## The border texels copy the flow of the texel this many in from the edge (_encode).
const EDGE_INSET_TEXELS := 1
## Flat obstacle stride passed to TTWaterBodiesNative: [kind, cx, cz, rx, rz, cy, sy].
const OBSTACLE_STRIDE := 7
const _OBSTACLE_PROP_TOKENS: Array[String] = [
	"rock", "boulder", "stone", "pillar", "pier", "stump", "log", "dock", "post"
]


## Texels per axis for a map of `extent` meters: extent / TEXEL_M rounded up, clamped to
## MIN_TEXELS..MAX_BAKE_TEXELS.
static func resolution_for(extent: Vector2) -> Vector2i:
	return Vector2i(
		clampi(ceili(extent.x / TEXEL_M - 1e-6), MIN_TEXELS, MAX_BAKE_TEXELS),
		clampi(ceili(extent.y / TEXEL_M - 1e-6), MIN_TEXELS, MAX_BAKE_TEXELS)
	)


## Target resolution for a live flow texture sourced from a `grid_size` sample grid: preserves exact
## 1:1 grid size up to MAX_BAKE_TEXELS (512) and caps larger grids (e.g. 512 m 2049x2049 -> 512x512)
## so live river wrapping & GPU upload stay <= 1 MB instead of 16.8 MB.
static func live_flow_size(grid_size: Vector2i) -> Vector2i:
	if grid_size.x <= 0 or grid_size.y <= 0:
		return Vector2i.ZERO
	if grid_size.x <= MAX_BAKE_TEXELS and grid_size.y <= MAX_BAKE_TEXELS:
		return grid_size
	var scale := float(MAX_BAKE_TEXELS) / float(maxi(grid_size.x, grid_size.y))
	return Vector2i(
		clampi(roundi(float(grid_size.x) * scale), MIN_TEXELS, MAX_BAKE_TEXELS),
		clampi(roundi(float(grid_size.y) * scale), MIN_TEXELS, MAX_BAKE_TEXELS)
	)


## Area-averages RG8 water flow down to `dst_size` (native C++17 when active, clean GDScript
## fallback). Returns `rg_flow` directly when `src_size == dst_size`.
static func downsample_flow_rg8(
	rg_flow: PackedByteArray, src_size: Vector2i, dst_size: Vector2i
) -> PackedByteArray:
	if src_size.x <= 0 or src_size.y <= 0 or dst_size.x <= 0 or dst_size.y <= 0:
		return PackedByteArray()
	if src_size == dst_size:
		return rg_flow
	if rg_flow.size() < src_size.x * src_size.y * 2:
		return PackedByteArray()
	var native := WaterBodiesNative.downsample_flow_rg8(rg_flow, src_size, dst_size)
	if native.size() == dst_size.x * dst_size.y * 2:
		return native
	var out := PackedByteArray()
	out.resize(dst_size.x * dst_size.y * 2)
	var sx_scale := float(src_size.x) / float(dst_size.x)
	var sz_scale := float(src_size.y) / float(dst_size.y)
	for j in dst_size.y:
		var z0 := clampi(floori(j * sz_scale), 0, src_size.y - 1)
		var z1 := clampi(ceili((j + 1) * sz_scale), z0 + 1, src_size.y)
		for i in dst_size.x:
			var x0 := clampi(floori(i * sx_scale), 0, src_size.x - 1)
			var x1 := clampi(ceili((i + 1) * sx_scale), x0 + 1, src_size.x)
			var sr := 0
			var sg := 0
			var moving := 0
			for sz in range(z0, z1):
				var row := sz * src_size.x
				for sx in range(x0, x1):
					var k := (row + sx) * 2
					var rb := int(rg_flow[k])
					var gb := int(rg_flow[k + 1])
					if rb != STILL or gb != STILL:
						sr += rb
						sg += gb
						moving += 1
			var dk := (j * dst_size.x + i) * 2
			if moving > 0:
				@warning_ignore("integer_division")
				out[dk] = (sr + (moving >> 1)) / moving
				@warning_ignore("integer_division")
				out[dk + 1] = (sg + (moving >> 1)) / moving
			else:
				out[dk] = STILL
				out[dk + 1] = STILL
	return out


## Downsamples shore SDF (max per block so narrow channels stay wet) for capped live obstacle wrap.
static func downsample_shore_sdf(
	shore: PackedFloat32Array, src_size: Vector2i, dst_size: Vector2i
) -> PackedFloat32Array:
	if src_size.x <= 0 or src_size.y <= 0 or dst_size.x <= 0 or dst_size.y <= 0:
		return PackedFloat32Array()
	if src_size == dst_size:
		return shore
	if shore.size() < src_size.x * src_size.y:
		return PackedFloat32Array()
	var native := WaterBodiesNative.downsample_shore_sdf(shore, src_size, dst_size)
	if native.size() == dst_size.x * dst_size.y:
		return native
	var out := PackedFloat32Array()
	out.resize(dst_size.x * dst_size.y)
	var sx_scale := float(src_size.x) / float(dst_size.x)
	var sz_scale := float(src_size.y) / float(dst_size.y)
	for j in dst_size.y:
		var z0 := clampi(floori(j * sz_scale), 0, src_size.y - 1)
		var z1 := clampi(ceili((j + 1) * sz_scale), z0 + 1, src_size.y)
		for i in dst_size.x:
			var x0 := clampi(floori(i * sx_scale), 0, src_size.x - 1)
			var x1 := clampi(ceili((i + 1) * sx_scale), x0 + 1, src_size.x)
			var best := -INF
			for sz in range(z0, z1):
				var row := sz * src_size.x
				for sx in range(x0, x1):
					var v := shore[row + sx]
					if v > best:
						best = v
			out[j * dst_size.x + i] = best
	return out


## World-space XZ bounding rects of every river body in `doc`, grown by `margin_m` past bank reach.
static func river_bounds(doc: MapDocument, margin_m: float = 10.0) -> Array[Rect2]:
	var out: Array[Rect2] = []
	if doc == null:
		return out
	for body in doc.water_bodies:
		if not body.is_river() or body.points.is_empty():
			continue
		var widest := WaterBody.MIN_HALF_WIDTH_M
		for hw in body.half_widths:
			widest = maxf(widest, hw)
		out.append(
			WaterGeometry.bounds(body.points, widest + WaterGeometry.RIVER_BANK_M + margin_m)
		)
	return out


## Merged world XZ AABB covering all rivers from `doc`, live `rivers`, and `snap["records"]`
## grown by `margin_m` past bank reach (empty Rect2 when no river exists).
static func merged_river_region(
	doc: MapDocument, rivers: Array[Dictionary] = [], snap: Dictionary = {}, margin_m: float = 10.0
) -> Rect2:
	var region := Rect2()
	var has := false
	for r: Dictionary in rivers:
		var pts: PackedVector2Array = r.get("points", PackedVector2Array())
		if pts.is_empty():
			continue
		var lo := pts[0]
		var hi := pts[0]
		for p in pts:
			lo = lo.min(p)
			hi = hi.max(p)
		var pad := float(r.get("hw", 2.0)) + WaterGeometry.RIVER_BANK_M + margin_m
		var box := Rect2(lo - Vector2(pad, pad), (hi - lo) + Vector2(pad * 2.0, pad * 2.0))
		region = box if not has else region.merge(box)
		has = true
	for r: Dictionary in (snap.get("records", {}) as Dictionary).get("rivers", []):
		var raw: PackedFloat32Array = r.get("pts", PackedFloat32Array())
		if raw.size() < 2:
			continue
		var lo := Vector2(raw[0], raw[1])
		var hi := lo
		for k in range(2, raw.size() - 1, 2):
			var p := Vector2(raw[k], raw[k + 1])
			lo = lo.min(p)
			hi = hi.max(p)
		var pad := float(r.get("hw", 2.0)) + WaterGeometry.RIVER_BANK_M + margin_m
		var box := Rect2(lo - Vector2(pad, pad), (hi - lo) + Vector2(pad * 2.0, pad * 2.0))
		region = box if not has else region.merge(box)
		has = true
	for box in river_bounds(doc, margin_m):
		region = box if not has else region.merge(box)
		has = true
	return region if has else Rect2()


## Bank-fade pass count scaled by the longer axis.
static func bank_fade_passes(size: Vector2i) -> int:
	return maxi(1, roundi(BANK_FADE_PASSES_AT_512 * maxi(size.x, size.y) / 512.0))


## Packs one circular river obstacle (boulder, bridge pile, stepping stone) into 7 floats.
static func pack_circle(cx: float, cz: float, radius: float) -> PackedFloat32Array:
	return PackedFloat32Array([0.0, cx, cz, radius, radius, 1.0, 0.0])


## Packs one oriented-box river obstacle (bridge pier abutment, structure base) into 7 floats.
static func pack_obb(
	cx: float, cz: float, half_x: float, half_z: float, yaw_rad: float
) -> PackedFloat32Array:
	return PackedFloat32Array([1.0, cx, cz, half_x, half_z, cos(yaw_rad), sin(yaw_rad)])


## Collects static river obstacles (bridge piers/stepping stones, structure footprints, solid rock
## props) from `doc` as flat OBSTACLE_STRIDE floats. When `region` has area, skips obstacles whose
## XZ footprint misses `region`. Pure and thread-safe (reads only MapDocument).
static func collect_obstacles(doc: MapDocument, region: Rect2 = Rect2()) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	if doc == null:
		return out
	var filter := region.has_area()
	# Crossings: stepping stones, plank bridge pile bents, and stone arch abutments.
	for crossing in doc.crossings:
		if crossing == null:
			continue
		var span := crossing.span_m()
		if span <= 0.0:
			continue
		if filter:
			var cbox := Rect2(crossing.start, Vector2.ZERO).expand(crossing.end).grow(
				maxf(crossing.width_m, 2.0)
			)
			if not cbox.intersects(region, true):
				continue
		var d := crossing.direction()
		var left := Vector2(-d.y, d.x)
		if crossing.kind == Crossing.Kind.STONES:
			for stone: Dictionary in CrossingGeometry.stone_layout(doc, crossing):
				var at: Vector2 = stone["at"]
				var r := clampf(float(stone["radius"]), 0.2, 1.5)
				out.append_array(pack_circle(at.x, at.y, r))
		elif crossing.kind == Crossing.Kind.PLANK:
			var bents := maxi(2, ceili(span / 3.5) + 1)
			var half_w := maxf(crossing.width_m * 0.42, 0.25)
			for b in bents:
				var u := lerpf(0.35, maxf(span - 0.35, 0.35), float(b) / float(maxi(bents - 1, 1)))
				var center := crossing.start + d * u
				var p_l := center + left * half_w
				var p_r := center - left * half_w
				out.append_array(pack_circle(p_l.x, p_l.y, 0.26))
				out.append_array(pack_circle(p_r.x, p_r.y, 0.26))
		elif crossing.kind == Crossing.Kind.ARCH:
			var yaw := atan2(d.y, d.x)
			var half_w := maxf(crossing.width_m * 0.52, 0.4)
			var abut_half := minf(0.45, span * 0.2)
			var abut_offsets: Array[float] = [
				abut_half + 0.15, maxf(span - abut_half - 0.15, abut_half + 0.15)
			]
			for u: float in abut_offsets:
				var at := crossing.start + d * u
				out.append_array(pack_obb(at.x, at.y, abut_half, half_w, yaw))
	# Structures: closed plan polygons approximated by edge-0-aligned OBBs.
	for structure in doc.structures:
		if structure == null or structure.footprint.size() < 3:
			continue
		var fp := structure.footprint
		var edge := fp[1] - fp[0]
		var elen := edge.length()
		var ax := edge / elen if elen > 1e-4 else Vector2(1.0, 0.0)
		var ay := Vector2(-ax.y, ax.x)
		var min_u := INF
		var max_u := -INF
		var min_v := INF
		var max_v := -INF
		for p in fp:
			var u := p.dot(ax)
			var v := p.dot(ay)
			min_u = minf(min_u, u)
			max_u = maxf(max_u, u)
			min_v = minf(min_v, v)
			max_v = maxf(max_v, v)
		var rx := maxf((max_u - min_u) * 0.5, 0.2)
		var rz := maxf((max_v - min_v) * 0.5, 0.2)
		var c := ax * ((min_u + max_u) * 0.5) + ay * ((min_v + max_v) * 0.5)
		if filter:
			var rmax := sqrt(rx * rx + rz * rz)
			if not Rect2(c - Vector2(rmax, rmax), Vector2(rmax * 2.0, rmax * 2.0)).intersects(
				region, true
			):
				continue
		out.append_array(PackedFloat32Array([1.0, c.x, c.y, rx, rz, ax.x, ax.y]))
	# Hand-placed solid river props (boulders, rocks, pillars, docks, stumps).
	var stride := MapDocument.ROW_STRIDE
	var prop_keys: Array[String] = []
	for asset_id: String in doc.props:
		if is_obstacle_asset(asset_id):
			prop_keys.append(asset_id)
	prop_keys.sort()
	for asset_id: String in prop_keys:
		var rows: PackedFloat32Array = doc.props[asset_id]
		var count := int(rows.size() / stride)
		for k in count:
			var off := k * stride
			var px := rows[off]
			var pz := rows[off + 2]
			var sx := absf(rows[off + 7])
			var sz := absf(rows[off + 9])
			var r := clampf(maxf(sx, sz) * 0.55, 0.25, 3.0)
			if filter:
				if (
					px + r < region.position.x
					or px - r > region.end.x
					or pz + r < region.position.y
					or pz - r > region.end.y
				):
					continue
			out.append_array(pack_circle(px, pz, r))
	return out


## The RG8 flow map of `doc` at `size` texels (resolution_for() by default): size.x * size.y * 2
## bytes, routed through pure C++17 water_flow_core when available (exact GDScript fallback when
## absent or version-mismatched).
static func bake(doc: MapDocument, size: Vector2i = Vector2i.ZERO) -> PackedByteArray:
	return _bake_internal(doc, size, collect_obstacles(doc), false)


## The full RGBA8 flow+obstacle map of `doc` at `size` texels: size.x * size.y * 4 bytes packing
## (vx, -vz, bow_wave, wake_mask), merging document obstacles with any `extra_obstacles`.
static func bake_rgba8(
	doc: MapDocument,
	size: Vector2i = Vector2i.ZERO,
	extra_obstacles: PackedFloat32Array = PackedFloat32Array()
) -> PackedByteArray:
	var obs := collect_obstacles(doc)
	if not extra_obstacles.is_empty():
		obs.append_array(extra_obstacles)
	return _bake_internal(doc, size, obs, true)


## Wraps an existing RG8 flow field (such as TerraWaterField.flow) around `obstacles` via Bridson
## curl-free SDF modulation into RGBA8 (vx, -vz, bow_wave, wake_mask). Uses pure C++17
## water_flow_core when available and falls back cleanly to GDScript when absent or stale.
static func wrap_flow_rgba8(
	rg_flow: PackedByteArray,
	size: Vector2i,
	origin: Vector2,
	step: Vector2,
	obstacles: PackedFloat32Array,
	shore_sdf: PackedFloat32Array = PackedFloat32Array(),
	wet_mask: PackedByteArray = PackedByteArray(),
	edge_inset: int = 0
) -> PackedByteArray:
	if size.x <= 0 or size.y <= 0 or rg_flow.size() < size.x * size.y * 2:
		return PackedByteArray()
	if WaterBodiesNative.flow_active():
		var args := {
			"size": size,
			"origin": origin,
			"step": step,
			"rg_flow": rg_flow,
			"obstacles": obstacles,
			"edge_inset": edge_inset,
		}
		if shore_sdf.size() >= size.x * size.y:
			args["shore_sdf"] = shore_sdf
		elif wet_mask.size() >= size.x * size.y:
			args["wet_mask"] = wet_mask
		var native_out := WaterBodiesNative.wrap_water_flow_rgba8(args)
		if native_out.size() == size.x * size.y * 4:
			return native_out
	return _wrap_flow_gdscript(
		rg_flow, size, origin, step, obstacles, shore_sdf, wet_mask, edge_inset
	)


## The stamp of everything bake() reads from `doc`: STAMP_LENGTH hex digits of SHA-256. Pure and
## thread-safe.
static func stamp(doc: MapDocument) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	var head := PackedFloat64Array(
		[
			BAKE_VERSION,
			doc.size_cells.x,
			doc.size_cells.y,
			doc.cell_size_m,
			doc.sample_spacing_m,
			doc.tier_height_m,
			doc.map_seed,
		]
	)
	ctx.update(head.to_byte_array())
	if not doc.heights.is_empty():
		ctx.update(doc.heights.to_byte_array())
	if not doc.pond_mask.is_empty():
		ctx.update(doc.pond_mask)
	var bodies: Array = []
	for body in doc.water_bodies:
		bodies.append(MapWaterIO.body_json(body))
	ctx.update(JSON.stringify(bodies, "", false, true).to_utf8_buffer())
	var obs := collect_obstacles(doc)
	if not obs.is_empty():
		ctx.update(obs.to_byte_array())
	return ctx.finish().hex_encode().left(STAMP_LENGTH)


## True when `doc` has a river (a flow map to bake).
static func has_river(doc: MapDocument) -> bool:
	for body in doc.water_bodies:
		if body.is_river():
			return true
	return false


## The flow `doc` should carry: {"flow", "size", "stamp"}, the bake at resolution_for() or, with
## no river, no flow at all.
static func baked(doc: MapDocument) -> Dictionary:
	var now := stamp(doc)
	if not has_river(doc):
		return {"flow": PackedByteArray(), "size": Vector2i.ZERO, "stamp": now}
	var size := resolution_for(doc.extent_m())
	return {"flow": bake(doc, size), "size": size, "stamp": now}


## True when the flow `doc` carries is the one baked() would give: its stamp matches and it is
## present exactly when a river runs.
static func is_fresh(doc: MapDocument, now: String = "") -> bool:
	var current := now if now != "" else stamp(doc)
	return doc.water_flow_stamp == current and doc.water_flow.is_empty() != has_river(doc)


## {} when the flow of `doc` is fresh (the stamp's cost only), else baked(doc).
static func refreshed(doc: MapDocument) -> Dictionary:
	if is_fresh(doc, stamp(doc)):
		return {}
	return baked(doc)


## Writes a baked() or refreshed() result into `doc` (nothing for {}).
static func store(doc: MapDocument, result: Dictionary) -> void:
	if result.is_empty():
		return
	doc.water_flow = result["flow"]
	doc.water_flow_size = result["size"]
	doc.water_flow_stamp = result["stamp"]


## refreshed() and store() on the calling thread. True when it baked.
static func ensure(doc: MapDocument) -> bool:
	var result := refreshed(doc)
	store(doc, result)
	return not result.is_empty()


## The baked data as an Image for the water material: FORMAT_RGBA8 when 4 bytes/texel, else
## FORMAT_RG8 (no mipmaps).
static func to_image(data: PackedByteArray, size: Vector2i) -> Image:
	return MapWaterIO.flow_to_image(data, size)


# --- internal bake & GDScript fallback ------------------------------------------------


static func _bake_internal(
	doc: MapDocument, size: Vector2i, obstacles: PackedFloat32Array, rgba8: bool
) -> PackedByteArray:
	var texels := size if size.x > 0 and size.y > 0 else resolution_for(doc.extent_m())
	var extent := doc.extent_m()
	var step := extent / Vector2(texels)
	var origin := -extent * 0.5 + step * 0.5
	var passes := bank_fade_passes(texels)
	if WaterBodiesNative.flow_active():
		var native_bytes := _bake_native(doc, texels, origin, step, passes, obstacles, rgba8)
		var expected := texels.x * texels.y * (4 if rgba8 else 2)
		if native_bytes.size() == expected:
			return native_bytes
	return _bake_gdscript(doc, texels, origin, step, passes, obstacles, rgba8)


static func _bake_native(
	doc: MapDocument,
	texels: Vector2i,
	origin: Vector2,
	step: Vector2,
	passes: int,
	obstacles: PackedFloat32Array,
	rgba8: bool
) -> PackedByteArray:
	var doc_size := Vector2i(doc.samples_x(), doc.samples_z())
	var fed := WaterGeometry.fed_ponds(doc)
	var pond_levels := PackedFloat32Array()
	var has_pond := false
	var rivers: Array = []
	for body in doc.water_bodies:
		if not body.is_river():
			if not has_pond:
				pond_levels.resize(WaterBody.MAX_ID + 1)
				pond_levels.fill(WaterGeometry.DRY)
				has_pond = true
			pond_levels[body.id] = body.level_m
			continue
		var course := WaterGeometry.river_course(body)
		var flush := WaterGeometry.flush_ends(doc.water_bodies, body)
		(
			rivers
			. append(
				{
					"points": course[0],
					"half_widths": course[1],
					"speed": body.speed,
					"bank_m": WaterGeometry.RIVER_BANK_M,
					"level_m": body.level_m,
					"fed_pond_id": int(fed.get(body.id, 0)),
					"flush_start": flush.x != 0,
					"flush_end": flush.y != 0,
				}
			)
		)
	var sheets_dict := WaterMeshBuilder.flow_sheets(doc)
	for at in WaterFalls.footprint(doc):
		sheets_dict[at] = true
	var doc_sheets := PackedByteArray()
	if not sheets_dict.is_empty():
		doc_sheets.resize(doc_size.x * doc_size.y)
		for at: int in sheets_dict:
			if at >= 0 and at < doc_sheets.size():
				doc_sheets[at] = 1
	var args := {
		"size": texels,
		"origin": origin,
		"step": step,
		"doc_heights": doc.heights,
		"doc_sheets": doc_sheets,
		"pond_mask": doc.pond_mask,
		"pond_levels": pond_levels,
		"doc_size": doc_size,
		"doc_origin": -doc.extent_m() * 0.5,
		"doc_step": doc.sample_step(),
		"dry_sentinel": WaterGeometry.DRY,
		"rivers": rivers,
		"obstacles": obstacles,
		"smoothing_m": SMOOTHING_M,
		"bank_fade_passes": passes,
		"edge_inset": EDGE_INSET_TEXELS,
		"rgba8": rgba8,
	}
	return WaterBodiesNative.bake_water_flow(args)


static func _bake_gdscript(
	doc: MapDocument,
	texels: Vector2i,
	origin: Vector2,
	step: Vector2,
	passes: int,
	obstacles: PackedFloat32Array,
	rgba8: bool
) -> PackedByteArray:
	var fade := _box_blur(_wet(doc, texels, origin, step), texels, passes)
	var field := _river_field(doc, texels, origin, step)
	var radius := Vector2i(roundi(SMOOTHING_M / step.x), roundi(SMOOTHING_M / step.y))
	var flow_x: PackedFloat32Array = field[0]
	var flow_z: PackedFloat32Array = field[1]
	if texels.x > 1:
		flow_x = _box_mean(flow_x, texels, radius)
		flow_z = _box_mean(flow_z, texels, radius)
	var bow := PackedFloat32Array()
	var wake := PackedFloat32Array()
	if not obstacles.is_empty():
		var wrapped := _apply_bridson_gdscript(
			flow_x, flow_z, fade, texels, origin, step, obstacles
		)
		bow = wrapped["bow"]
		wake = wrapped["wake"]
	return _encode(flow_x, flow_z, fade, bow, wake, texels, EDGE_INSET_TEXELS, rgba8)


static func _wrap_flow_gdscript(
	rg_flow: PackedByteArray,
	size: Vector2i,
	origin: Vector2,
	step: Vector2,
	obstacles: PackedFloat32Array,
	shore_sdf: PackedFloat32Array,
	wet_mask: PackedByteArray,
	edge_inset: int
) -> PackedByteArray:
	var count := size.x * size.y
	var vx := PackedFloat32Array()
	var vz := PackedFloat32Array()
	var fade := PackedFloat32Array()
	vx.resize(count)
	vz.resize(count)
	fade.resize(count)
	var has_shore := shore_sdf.size() >= count
	var has_wet := wet_mask.size() >= count
	for k in count:
		var rb := int(rg_flow[k * 2])
		var gb := int(rg_flow[k * 2 + 1])
		vx[k] = 0.0 if rb == STILL else (float(rb) / 255.0) * 2.0 - 1.0
		vz[k] = 0.0 if gb == STILL else -((float(gb) / 255.0) * 2.0 - 1.0)
		if has_shore:
			fade[k] = 1.0 if shore_sdf[k] > 0.0 else 0.0
		elif has_wet:
			fade[k] = 1.0 if wet_mask[k] != 0 else 0.0
		else:
			fade[k] = 1.0 if (rb != STILL or gb != STILL) else 0.0
	var bow := PackedFloat32Array()
	var wake := PackedFloat32Array()
	if not obstacles.is_empty():
		var wrapped := _apply_bridson_gdscript(vx, vz, fade, size, origin, step, obstacles)
		bow = wrapped["bow"]
		wake = wrapped["wake"]
	return _encode(vx, vz, fade, bow, wake, size, edge_inset, true)


## Exact GDScript mirror of water_flow_core.cpp's apply_bridson_obstacle_wrap() used when the
## native GDExtension is absent or version-mismatched.
@warning_ignore("integer_division")
static func _apply_bridson_gdscript(
	vx: PackedFloat32Array,
	vz: PackedFloat32Array,
	fade: PackedFloat32Array,
	size: Vector2i,
	origin: Vector2,
	step: Vector2,
	obstacles: PackedFloat32Array
) -> Dictionary:
	var nx := size.x
	var nz := size.y
	var count := nx * nz
	var bow := PackedFloat32Array()
	var wake := PackedFloat32Array()
	bow.resize(count)
	wake.resize(count)
	var obs_count := obstacles.size() / OBSTACLE_STRIDE
	if nx < 3 or nz < 3 or obs_count <= 0:
		return {"bow": bow, "wake": wake}
	var inv_sx := 1.0 / maxf(step.x, 1e-6)
	var inv_sz := 1.0 / maxf(step.y, 1e-6)
	var phi_num := PackedFloat32Array()
	var phi_wt := PackedFloat32Array()
	var phi_wake := PackedFloat32Array()
	var dirty_x0 := nx
	var dirty_x1 := -1
	var dirty_z0 := nz
	var dirty_z1 := -1
	const RING_COS: Array[float] = [
		1.0, 0.70710678, 0.0, -0.70710678, -1.0, -0.70710678, 0.0, 0.70710678
	]
	const RING_SIN: Array[float] = [
		0.0, 0.70710678, 1.0, 0.70710678, 0.0, -0.70710678, -1.0, -0.70710678
	]
	for m in obs_count:
		var o := m * OBSTACLE_STRIDE
		var is_obb := obstacles[o] >= 0.5
		var cx := obstacles[o + 1]
		var cz := obstacles[o + 2]
		var rx := obstacles[o + 3]
		var rz := obstacles[o + 4]
		var cy := obstacles[o + 5]
		var sy := obstacles[o + 6]
		if rx <= 0.0 or rz <= 0.0:
			continue
		var r_eff := clampf((0.5 * (rx + rz)) if is_obb else rx, 0.25, 4.0)
		var r_max := sqrt(rx * rx + rz * rz) if is_obb else maxf(rx, 0.1)
		var w_wrap := clampf(r_eff * 1.45, 0.75, 3.0)
		var sum_u := 0.0
		var sum_w := 0.0
		var sum_wt := 0.0
		var ring_r := r_max + 0.55 * w_wrap
		for s in 9:
			var px := cx if s == 8 else cx + RING_COS[s] * ring_r
			var pz := cz if s == 8 else cz + RING_SIN[s] * ring_r
			var smp := _sample_vel_gd(vx, vz, fade, nx, nz, origin, inv_sx, inv_sz, px, pz)
			var wt := (0.5 if s == 8 else 1.0) * smp.z
			sum_u += smp.x * wt
			sum_w += smp.y * wt
			sum_wt += wt
		if sum_wt <= 1e-4:
			continue
		var uk := sum_u / sum_wt
		var wk := sum_w / sum_wt
		var speed_k := sqrt(uk * uk + wk * wk)
		if speed_k < 0.02:
			continue
		if phi_num.is_empty():
			phi_num.resize(count)
			phi_wt.resize(count)
			phi_wake.resize(count)
		var tx := uk / speed_k
		var tz := wk / speed_k
		var perp_x := -tz
		var perp_z := tx
		var bow_reach := clampf(r_eff * 0.95, 0.45, 1.35)
		var wake_len := clampf(r_eff * (3.2 + 2.5 * speed_k), 1.6, 8.5)
		var speed_bow_k := smoothstep(0.05, 0.45, speed_k)
		var speed_wake_k := smoothstep(0.08, 0.45, speed_k)
		var base_pad := r_max + maxf(w_wrap, bow_reach) + 2.0 * maxf(step.x, step.y)
		var wake_lat := r_max + 0.65 * wake_len + 2.0 * maxf(step.x, step.y)
		var tip_x := cx + tx * wake_len
		var tip_z := cz + tz * wake_len
		var min_x := minf(cx - base_pad, minf(cx, tip_x) - wake_lat)
		var max_x := maxf(cx + base_pad, maxf(cx, tip_x) + wake_lat)
		var min_z := minf(cz - base_pad, minf(cz, tip_z) - wake_lat)
		var max_z := maxf(cz + base_pad, maxf(cz, tip_z) + wake_lat)
		var x0 := clampi(floori((min_x - origin.x) * inv_sx), 0, nx - 1)
		var x1 := clampi(ceili((max_x - origin.x) * inv_sx), 0, nx - 1)
		var z0 := clampi(floori((min_z - origin.y) * inv_sz), 0, nz - 1)
		var z1 := clampi(ceili((max_z - origin.y) * inv_sz), 0, nz - 1)
		if x0 > x1 or z0 > z1:
			continue
		dirty_x0 = mini(dirty_x0, x0)
		dirty_x1 = maxi(dirty_x1, x1)
		dirty_z0 = mini(dirty_z0, z0)
		dirty_z1 = maxi(dirty_z1, z1)
		var wake_sigma := maxf(r_eff, 0.35)
		var wake_amp := 0.42 * speed_k * wake_sigma
		var cell_diag := step.length()
		for j in range(z0, z1 + 1):
			var wz := origin.y + j * step.y
			var dz := wz - cz
			var row := j * nx
			for i in range(x0, x1 + 1):
				var wx := origin.x + i * step.x
				var dx := wx - cx
				var d := _sd_obs_gd(is_obb, dx, dz, rx, rz, cy, sy)
				var idx := row + i
				var wet_f := fade[idx]
				if d < w_wrap:
					var t := clampf(d / w_wrap, 0.0, 1.0)
					var oma := 1.0 - t * (2.0 - t)
					phi_num[idx] -= oma * (uk * dz - wk * dx)
					phi_wt[idx] += oma
				var along := dx * tx + dz * tz
				var across_s := dx * perp_x + dz * perp_z
				if along > 0.0 and along < wake_len and d > 0.0:
					var q := across_s / wake_sigma
					if absf(q) < 4.0:
						var s_n := along / wake_len
						var sp := sin(PI * s_n)
						var ramp_d := smoothstep(0.0, 0.55 * r_eff, d)
						phi_wake[idx] += -wake_amp * (q * exp(-0.5 * q * q)) * (sp * sp) * ramp_d
				if wet_f > 0.0 and d >= -0.35 * cell_diag and d < bow_reach:
					var nrm := _obs_normal_gd(is_obb, dx, dz, rx, rz, cy, sy)
					var up_dot := clampf(-(tx * nrm.x + tz * nrm.y), 0.0, 1.0)
					var collar := 1.0 - smoothstep(0.0, bow_reach, maxf(d, 0.0))
					var bow_k := collar * (0.28 + 0.72 * up_dot * up_dot) * speed_bow_k * wet_f
					if bow_k > bow[idx]:
						bow[idx] = bow_k
				if wet_f > 0.0 and along > 0.0 and along < wake_len and d > -0.25 * cell_diag:
					var s_n := along / wake_len
					var abs_a := absf(across_s)
					var arm_c := r_eff * (0.78 + 0.42 * (along / wake_sigma))
					var arm_w := maxf(0.32, 0.45 * r_eff + 0.16 * along)
					var arm := 1.0 - smoothstep(0.0, arm_w, absf(abs_a - arm_c))
					var core := (
						(1.0 - smoothstep(0.0, arm_c * 0.95, abs_a))
						* (1.0 - smoothstep(0.0, 0.55, s_n))
						* 0.55
					)
					var env := smoothstep(0.0, 0.12, s_n) * (1.0 - smoothstep(0.35, 1.0, s_n))
					var wk_k := maxf(arm, core) * env * speed_wake_k * wet_f
					if wk_k > wake[idx]:
						wake[idx] = wk_k
	if phi_num.is_empty() or dirty_x0 > dirty_x1 or dirty_z0 > dirty_z1:
		return {"bow": bow, "wake": wake}
	for j in range(maxi(dirty_z0 - 1, 0), mini(dirty_z1 + 1, nz - 1) + 1):
		var row := j * nx
		for i in range(maxi(dirty_x0 - 1, 0), mini(dirty_x1 + 1, nx - 1) + 1):
			var idx := row + i
			var pw := phi_num[idx]
			if phi_wt[idx] > 1.0:
				pw /= phi_wt[idx]
			phi_num[idx] = pw + phi_wake[idx]
	var inv_2dx := 0.5 * inv_sx
	var inv_2dz := 0.5 * inv_sz
	for j in range(maxi(dirty_z0, 1), mini(dirty_z1, nz - 2) + 1):
		var row := j * nx
		for i in range(maxi(dirty_x0, 1), mini(dirty_x1, nx - 2) + 1):
			vx[row + i] += (phi_num[(j + 1) * nx + i] - phi_num[(j - 1) * nx + i]) * inv_2dz
			vz[row + i] -= (phi_num[row + i + 1] - phi_num[row + i - 1]) * inv_2dx
	return {"bow": bow, "wake": wake}


static func _sd_obs_gd(
	is_obb: bool, dx: float, dz: float, rx: float, rz: float, cy: float, sy: float
) -> float:
	if not is_obb:
		return sqrt(dx * dx + dz * dz) - rx
	var lx := absf(dx * cy + dz * sy) - rx
	var lz := absf(-dx * sy + dz * cy) - rz
	var ox := maxf(lx, 0.0)
	var oz := maxf(lz, 0.0)
	return sqrt(ox * ox + oz * oz) + minf(maxf(lx, lz), 0.0)


static func _obs_normal_gd(
	is_obb: bool, dx: float, dz: float, rx: float, rz: float, cy: float, sy: float
) -> Vector2:
	if not is_obb:
		var len := sqrt(dx * dx + dz * dz)
		return Vector2(dx / len, dz / len) if len > 1e-5 else Vector2(1.0, 0.0)
	var eps := 0.02
	var gx := (
		_sd_obs_gd(true, dx + eps, dz, rx, rz, cy, sy)
		- _sd_obs_gd(true, dx - eps, dz, rx, rz, cy, sy)
	)
	var gz := (
		_sd_obs_gd(true, dx, dz + eps, rx, rz, cy, sy)
		- _sd_obs_gd(true, dx, dz - eps, rx, rz, cy, sy)
	)
	var len := sqrt(gx * gx + gz * gz)
	return Vector2(gx / len, gz / len) if len > 1e-5 else Vector2(cy, sy)


static func _sample_vel_gd(
	vx: PackedFloat32Array,
	vz: PackedFloat32Array,
	fade: PackedFloat32Array,
	nx: int,
	nz: int,
	origin: Vector2,
	inv_sx: float,
	inv_sz: float,
	px: float,
	pz: float
) -> Vector3:
	var gx := clampf((px - origin.x) * inv_sx, 0.0, float(nx - 1))
	var gz := clampf((pz - origin.y) * inv_sz, 0.0, float(nz - 1))
	var x0 := mini(int(gx), maxi(nx - 2, 0))
	var z0 := mini(int(gz), maxi(nz - 2, 0))
	var x1 := mini(x0 + 1, nx - 1)
	var z1 := mini(z0 + 1, nz - 1)
	var fx := gx - x0
	var fz := gz - z0
	var w00 := (1.0 - fx) * (1.0 - fz)
	var w10 := fx * (1.0 - fz)
	var w01 := (1.0 - fx) * fz
	var w11 := fx * fz
	var k00 := z0 * nx + x0
	var k10 := z0 * nx + x1
	var k01 := z1 * nx + x0
	var k11 := z1 * nx + x1
	return Vector3(
		vx[k00] * w00 + vx[k10] * w10 + vx[k01] * w01 + vx[k11] * w11,
		vz[k00] * w00 + vz[k10] * w10 + vz[k01] * w01 + vz[k11] * w11,
		fade[k00] * w00 + fade[k10] * w10 + fade[k01] * w01 + fade[k11] * w11
	)


## True when a hand-placed prop asset id counts as a static river flow obstacle.
static func is_obstacle_asset(asset_id: String) -> bool:
	var low := asset_id.to_lower()
	for token in _OBSTACLE_PROP_TOKENS:
		if low.contains(token):
			return true
	return false


## 1.0 where a texel is wet, else 0.0.
static func _wet(
	doc: MapDocument, texels: Vector2i, origin: Vector2, step: Vector2
) -> PackedFloat32Array:
	var at_level := WaterGeometry.levels(doc)
	var wet := PackedFloat32Array()
	wet.resize(texels.x * texels.y)
	var any := false
	for level in at_level:
		if level != WaterGeometry.DRY:
			any = true
			break
	if not any:
		return wet
	var width := doc.samples_x()
	var sheets := WaterMeshBuilder.cascades(doc)
	for at in WaterFalls.footprint(doc):
		sheets[at] = true
	for j in texels.y:
		for i in texels.x:
			var xz := origin + Vector2(i, j) * step
			var sample := doc.world_to_sample(xz).round()
			var at := int(sample.y) * width + int(sample.x)
			var level := at_level[at]
			if level != WaterGeometry.DRY and WaterGeometry.ground_at(doc, xz) < level:
				wet[j * texels.x + i] = 1.0
			elif sheets.has(at):
				wet[j * texels.x + i] = 1.0
	return wet


## The blended river field before smoothing: [flow_x, flow_z] per texel.
static func _river_field(
	doc: MapDocument, texels: Vector2i, origin: Vector2, step: Vector2
) -> Array:
	var count := texels.x * texels.y
	var weight_sum := PackedFloat32Array()
	var sum_x := PackedFloat32Array()
	var sum_z := PackedFloat32Array()
	weight_sum.resize(count)
	sum_x.resize(count)
	sum_z.resize(count)
	var bank := WaterGeometry.RIVER_BANK_M
	for body in doc.water_bodies:
		if not body.is_river():
			continue
		var course := WaterGeometry.river_course(body)
		var field := WaterGeometry.nearest_field(course[0], course[1], origin, step, texels, bank)
		var rect: Rect2i = field["rect"]
		var distance: PackedFloat32Array = field["distance"]
		var half_width: PackedFloat32Array = field["half_width"]
		var tangent_x: PackedFloat32Array = field["tangent_x"]
		var tangent_z: PackedFloat32Array = field["tangent_z"]
		for j in rect.size.y:
			var row := (rect.position.y + j) * texels.x + rect.position.x
			for i in rect.size.x:
				var k := j * rect.size.x + i
				var d := distance[k]
				if d > half_width[k] + bank:
					continue
				var w := 1.0 / ((d + IDW_EPSILON) * (d + IDW_EPSILON))
				weight_sum[row + i] += w
				sum_x[row + i] += w * tangent_x[k] * body.speed
				sum_z[row + i] += w * tangent_z[k] * body.speed
	for k in count:
		if weight_sum[k] > 0.0:
			sum_x[k] /= weight_sum[k]
			sum_z[k] /= weight_sum[k]
	return [sum_x, sum_z]


## `passes` rounds of a 3x3 box blur with replicated edges.
static func _box_blur(
	values: PackedFloat32Array, texels: Vector2i, passes: int
) -> PackedFloat32Array:
	var out := values
	for _pass in passes:
		out = _box_mean(out, texels, Vector2i.ONE)
	return out


## The mean over a (2 radius.x + 1) x (2 radius.y + 1) window with replicated edges.
static func _box_mean(
	values: PackedFloat32Array, texels: Vector2i, radius: Vector2i
) -> PackedFloat32Array:
	var width := texels.x
	var depth := texels.y
	var rows := values
	if radius.x > 0:
		rows = PackedFloat32Array()
		rows.resize(values.size())
		var window := 2 * radius.x + 1
		for j in depth:
			var base := j * width
			var sum := 0.0
			for d in range(-radius.x, radius.x + 1):
				sum += values[base + clampi(d, 0, width - 1)]
			for i in width:
				rows[base + i] = sum / window
				sum += values[base + mini(i + radius.x + 1, width - 1)]
				sum -= values[base + maxi(i - radius.x, 0)]
	if radius.y <= 0:
		return rows
	var out := PackedFloat32Array()
	out.resize(values.size())
	var tall := 2 * radius.y + 1
	for i in width:
		var sum := 0.0
		for d in range(-radius.y, radius.y + 1):
			sum += rows[clampi(d, 0, depth - 1) * width + i]
		for j in depth:
			out[j * width + i] = sum / tall
			sum += rows[mini(j + radius.y + 1, depth - 1) * width + i]
			sum -= rows[maxi(j - radius.y, 0) * width + i]
	return out


## Clamp |F| to 1, apply the bank fade, pack (x, -z) into RG8 or (x, -z, bow, wake) into RGBA8.
static func _encode(
	flow_x: PackedFloat32Array,
	flow_z: PackedFloat32Array,
	fade: PackedFloat32Array,
	bow: PackedFloat32Array,
	wake: PackedFloat32Array,
	texels: Vector2i,
	edge_inset: int,
	rgba8: bool
) -> PackedByteArray:
	var stride := 4 if rgba8 else 2
	var out := PackedByteArray()
	out.resize(texels.x * texels.y * stride)
	var inset := clampi(edge_inset, 0, maxi((mini(texels.x, texels.y) - 1) >> 1, 0))
	var has_bow := bow.size() >= texels.x * texels.y
	var has_wake := wake.size() >= texels.x * texels.y
	for j in texels.y:
		var sj := clampi(j, inset, texels.y - 1 - inset)
		for i in texels.x:
			var k := (j * texels.x + i) * stride
			var src := sj * texels.x + clampi(i, inset, texels.x - 1 - inset)
			if fade[src] <= 0.0:
				out[k] = STILL
				out[k + 1] = STILL
				continue
			var f := Vector2(flow_x[src], -flow_z[src])
			var length := f.length()
			if length > 1.0:
				f /= length
			f *= fade[src]
			out[k] = clampi(roundi((f.x * 0.5 + 0.5) * 255.0), 0, 255)
			out[k + 1] = clampi(roundi((f.y * 0.5 + 0.5) * 255.0), 0, 255)
			if rgba8:
				out[k + 2] = (
					clampi(roundi(clampf(bow[src], 0.0, 1.0) * 255.0), 0, 255) if has_bow else 0
				)
				out[k + 3] = (
					clampi(roundi(clampf(wake[src], 0.0, 1.0) * 255.0), 0, 255) if has_wake else 0
				)
	return out
