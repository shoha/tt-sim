class_name DungeonGenerator
extends RefCounted

## Deterministic seedable 5-Room Dungeon generator on an enclosed `MapDocument` (`RoomPlan` +
## `MapLightIO` torches/lamps/hearth + rock & room-cut terrain).
##
## Classic 5-room dungeon pacing:
##   1. Entry Hall (`entry_hall`)         — arrival threshold flanked by wall torches
##   2. Guard Chamber (`guard_chamber`)   — tactical choke-point barracks with patrol torches
##   3. Puzzle / Junction (`puzzle_junction`) — central nexus with inlaid stone floor & lamp
##   4. Vault (`vault`)                   — side treasury chamber behind a narrow doorway
##   5. Boss Chamber (`boss_chamber`)     — grand finale chamber lit by a central hearth & torches
##
## Every seed rotates/mirrors the orientation, varies room proportions, corridor widths, wall
## style (`masonry` / `plaster`), optional flanking loop corridor, and torch placement while
## guaranteeing:
##   - All 5 rooms stay strictly inside the map extent with safe stone rim margin
##   - Non-overlapping room footprints with clean masonry piers between chambers
##   - Connected spanning corridor graph (BFS reaches all 5 rooms) with doorway mouths >= 1.5 m
##   - Every generated document passes `MapRoomIO.problem()`, `MapLightIO.problem()`, and
##     `MapDocumentIO.serialize()` cleanly, with or without the native `TerraDerive` library.

const STREAM_DUNGEON := 0x5D09E01
const DEFAULT_BIOME := "dungeon_summer_s1"
const DEFAULT_FLOOR_SURFACE := "flagstone"
const ACCENT_SURFACES: Array[String] = ["stone_tiles", "cobblestone", "dungeon_ashlar", "flagstone"]
const WALL_MARGIN_M := 2.2
const DEFAULT_CEILING_M := 3.0
const MIN_ROOM_SIDE_M := 4.0
const MIN_SMALL_ROOM_SIDE_M := 2.6
const MAX_ROOM_SIDE_M := 11.5
const MIN_CORRIDOR_WIDTH_M := 2.2
const MIN_SMALL_CORRIDOR_WIDTH_M := 1.65
const MAX_CORRIDOR_WIDTH_M := 3.0
## Maximum enclosed dungeon side in feet so derive rock/cut rasters stay strictly within
## `MapRoomIO.MAX_TILES` (4096) and `MapDocument.MAX_TERRA_FLOATS` (4,194,304).
const MAX_DUNGEON_SIDE_FT := 400
const ROOM_ROLES: Array[String] = [
	"entry_hall",
	"guard_chamber",
	"puzzle_junction",
	"vault",
	"boss_chamber",
]


## Generates a fresh enclosed 5-Room Dungeon `MapDocument` of `size_ft` (x `depth_ft`) from
## `seed_value`. Returns null if `size_ft` fails `NewMapSpec.size_error()`.
static func generate(
	size_ft: int, seed_value: int, root: String = PaletteLibrary.DEFAULT_ROOT, depth_ft: int = 0
) -> MapDocument:
	var refusal := NewMapSpec.size_error(size_ft, depth_ft)
	if refusal != "":
		push_error("DungeonGenerator: " + refusal)
		return null
	var eff_w := mini(size_ft, MAX_DUNGEON_SIDE_FT)
	var eff_d := mini(depth_ft, MAX_DUNGEON_SIDE_FT) if depth_ft > 0 else 0
	var biome_id := _resolve_enclosed_biome(root)
	var biome := PaletteLibrary.biome(biome_id, root) if biome_id != "" else {}
	var floor_surface := String(biome.get("ground_surface", ""))
	if floor_surface.is_empty():
		floor_surface = DEFAULT_FLOOR_SURFACE
	var doc := MapDocument.create_flat(
		NewMapSpec.size_cells(eff_w, eff_d),
		floor_surface,
		PaletteLibrary.palette_version(root),
		seed_value & 0x7fffffff
	)
	if doc == null:
		return null
	populate(doc, seed_value, root)
	return doc


## Populates an existing `MapDocument` in place as an enclosed 5-Room Dungeon. Returns metadata:
## `{"ok": bool, "seed": int, "room_count": int, "corridor_count": int, "light_count": int,
## "roles": Array[String], "connected": bool, "has_loop": bool, "wall_style": String}`.
static func populate(
	doc: MapDocument, seed_value: int, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	if doc == null:
		return {"ok": false, "error": "null document"}
	var clean_seed := seed_value & 0x7fffffff
	doc.map_seed = clean_seed
	var rng := _make_rng(clean_seed)

	var biome_id := _resolve_enclosed_biome(root)
	var biome := PaletteLibrary.biome(biome_id, root) if biome_id != "" else {}
	var floor_surface := String(biome.get("ground_surface", ""))
	if floor_surface.is_empty():
		floor_surface = DEFAULT_FLOOR_SURFACE
	doc.base_surface = floor_surface
	doc.biome_ids = PackedStringArray()
	doc.biome_slots = PackedByteArray()
	doc.biome_density = PackedByteArray()
	doc.surface_ids = PackedStringArray()
	doc.surface_weights = PackedByteArray()
	doc.erase_mask = PackedByteArray()
	doc.scatter = {}
	doc.props = {}
	doc.mass_anchors = {}
	doc.water_bodies = []
	doc.pond_mask = PackedByteArray()
	doc.water_flow = PackedByteArray()
	doc.water_flow_size = Vector2i.ZERO
	doc.water_flow_stamp = ""
	doc.water_dressing = PackedByteArray()
	doc.crossings = []
	doc.walls = []
	doc.structures = []
	doc.settlements = []
	doc.caves = []
	doc.buildings = []
	doc.fire_mask = PackedByteArray()
	doc.hole_mask = PackedByteArray()
	doc.lights = []

	var extent := doc.extent_m()
	var half := extent * 0.5
	var margin := minf(WALL_MARGIN_M, minf(half.x, half.y) * 0.14)
	var usable_half := Vector2(maxf(half.x - margin, 4.0), maxf(half.y - margin, 4.0))
	var min_half := minf(usable_half.x, usable_half.y)
	var rot_steps := rng.randi_range(0, 3)
	var mirror_x := -1.0 if rng.randi_range(0, 1) == 1 else 1.0
	var wall_style := "plaster" if rng.randf() < 0.25 else "masonry"
	var accent_surface := _pick_accent_surface(rng, floor_surface, root)
	var corr_lo := (
		MIN_CORRIDOR_WIDTH_M
		if min_half >= 10.0
		else clampf(min_half * 0.24, MIN_SMALL_CORRIDOR_WIDTH_M, MIN_CORRIDOR_WIDTH_M)
	)
	var corr_hi := maxf(corr_lo + 0.15, minf(MAX_CORRIDOR_WIDTH_M, min_half * 0.3))
	var corridor_w := snappedf(rng.randf_range(corr_lo, corr_hi), 0.1)

	var plan := RoomPlan.new()
	plan.base_y = 0.0
	plan.ceiling_m = DEFAULT_CEILING_M
	plan.board = Rect2(-half, extent)

	# 5 guaranteed-disjoint chambers partitioned across 3x3 bands with >= 0.85 m stone piers.
	var room_specs := _build_room_specs(rng, min_half, floor_surface, accent_surface)
	var rects: Array[Rect2] = []
	var centers: Array[Vector2] = []
	var roles: Array[String] = []

	for i in room_specs.size():
		var spec: Dictionary = room_specs[i]
		var rect := _transform_rect(spec["rect"] as Rect2, rot_steps, mirror_x)
		var rec := RoomPlan.rect_room(plan.next_id(), rect, String(spec["surface"]), wall_style)
		rec["height"] = DEFAULT_CEILING_M
		plan.rooms.append(rec)
		rects.append(rect)
		centers.append(rect.get_center())
		roles.append(String(spec["role"]))

	# Spanning corridor graph connecting all 5 rooms:
	#   0 (Entry Hall) -> 2 (Puzzle Junction)
	#   2 (Puzzle Junction) -> 1 (Guard Chamber)
	#   2 (Puzzle Junction) -> 3 (Vault)
	#   2 (Puzzle Junction) -> 4 (Boss Chamber)
	# Plus deterministic optional loop corridor (Guard Chamber -> Boss Chamber or Entry -> Guard).
	var edges: Array[Vector2i] = [
		Vector2i(0, 2),
		Vector2i(2, 1),
		Vector2i(2, 3),
		Vector2i(2, 4),
	]
	var has_loop := rng.randf() < 0.65
	if has_loop:
		edges.append(Vector2i(1, 4) if rng.randf() < 0.5 else Vector2i(0, 1))

	for edge in edges:
		var pts := _corridor_path(rects[edge.x], rects[edge.y], edge.x == 1 and edge.y == 4)
		var c_w := corridor_w
		if edge.y == 3:
			# Vault passage stays slightly narrower while staying >= 1.65 m so doorway mouths cut.
			c_w = maxf(MIN_SMALL_CORRIDOR_WIDTH_M, snappedf(corridor_w - 0.25, 0.1))
		var corr := RoomPlan.corridor(plan.next_id(), pts, c_w)
		corr["surface"] = floor_surface
		corr["wall"] = wall_style
		corr["height"] = DEFAULT_CEILING_M
		plan.corridors.append(corr)

	# Add explicit doorway openings at the Entry Hall threshold & Vault entrance so both
	# corridor mouths and authored doorway records appear in derive() and .dd2vtt portals.
	var vault_opening_pt := _wall_midpoint_toward(rects[3], centers[2])
	(plan.rooms[3]["openings"] as Array).append(
		RoomPlan.opening(vault_opening_pt, 1.35, RoomPlan.DOOR_HEIGHT_M)
	)
	var boss_opening_pt := _wall_midpoint_toward(rects[4], centers[2])
	(plan.rooms[4]["openings"] as Array).append(
		RoomPlan.opening(boss_opening_pt, 1.8, RoomPlan.DOOR_HEIGHT_M)
	)

	doc.rooms = plan
	_place_dungeon_lights(doc, rects, rng)
	_apply_rock_and_cut(doc, plan)

	return {
		"ok": true,
		"seed": clean_seed,
		"room_count": plan.rooms.size(),
		"corridor_count": plan.corridors.size(),
		"light_count": doc.lights.size(),
		"roles": roles,
		"connected": is_plan_connected(plan),
		"has_loop": has_loop,
		"wall_style": wall_style,
	}


## Verifies via BFS over corridor polylines that every room in `plan` is reachable from room 0.
static func is_plan_connected(plan: RoomPlan) -> bool:
	if plan == null or plan.rooms.is_empty():
		return false
	if plan.rooms.size() == 1:
		return true
	var n := plan.rooms.size()
	var adj: Array[Array] = []
	for _i in n:
		adj.append([])
	for c in plan.corridors:
		var body := RoomPlan.corridor_polygon(c)
		if body.size() < 3:
			continue
		var grown_list := Geometry2D.offset_polygon(body, 0.25, Geometry2D.JOIN_MITER)
		var grown: PackedVector2Array = grown_list[0] if not grown_list.is_empty() else body
		var touched: Array[int] = []
		for i in n:
			var outline: PackedVector2Array = plan.rooms[i]["outline"]
			if not Geometry2D.intersect_polygons(outline, grown).is_empty():
				touched.append(i)
		for a_idx in touched.size():
			for b_idx in range(a_idx + 1, touched.size()):
				var u := touched[a_idx]
				var v := touched[b_idx]
				if not adj[u].has(v):
					adj[u].append(v)
				if not adj[v].has(u):
					adj[v].append(u)
	var visited: Array[bool] = []
	visited.resize(n)
	visited.fill(false)
	var queue: Array[int] = [0]
	visited[0] = true
	var reached := 0
	while not queue.is_empty():
		var cur: int = queue.pop_front()
		reached += 1
		for nxt: int in adj[cur]:
			if not visited[nxt]:
				visited[nxt] = true
				queue.append(nxt)
	return reached == n


## Builds 5 mathematically disjoint chambers partitioned into non-overlapping bands inside
## `[-span, +span]^2` (works cleanly from 50 ft up to 400 ft+ with zero overlaps on any seed).
static func _build_room_specs(
	rng: RandomNumberGenerator, min_half: float, floor_surface: String, accent_surface: String
) -> Array[Dictionary]:
	# Cap active chamber layout footprint so huge maps keep playable room proportions centered.
	var span := minf(min_half, 26.0)
	var gap := clampf(span * 0.14, 0.85, 2.2)
	var row_mid_half := span * 0.34 - gap * 0.5
	var col_mid_half := span * 0.33 - gap * 0.5

	var entry_band := Rect2(
		Vector2(-span * 0.48, row_mid_half + gap), Vector2(span * 0.96, span - (row_mid_half + gap))
	)
	var guard_band := Rect2(
		Vector2(-span, -row_mid_half), Vector2(span - (col_mid_half + gap), row_mid_half * 2.0)
	)
	var junc_band := Rect2(
		Vector2(-col_mid_half, -row_mid_half), Vector2(col_mid_half * 2.0, row_mid_half * 2.0)
	)
	var vault_band := Rect2(
		Vector2(col_mid_half + gap, -row_mid_half),
		Vector2(span - (col_mid_half + gap), row_mid_half * 2.0)
	)
	var boss_band := Rect2(
		Vector2(-span * 0.62, -span), Vector2(span * 1.24, span - (row_mid_half + gap))
	)

	return [
		{
			"role": ROOM_ROLES[0],
			"rect": _fit_room_in_band(entry_band, rng, 0.72, 0.92, MAX_ROOM_SIDE_M * 0.8),
			"surface": floor_surface,
		},
		{
			"role": ROOM_ROLES[1],
			"rect": _fit_room_in_band(guard_band, rng, 0.76, 0.94, MAX_ROOM_SIDE_M * 0.78),
			"surface": floor_surface,
		},
		{
			"role": ROOM_ROLES[2],
			"rect": _fit_room_in_band(junc_band, rng, 0.80, 0.96, MAX_ROOM_SIDE_M * 0.85),
			"surface": accent_surface,
		},
		{
			"role": ROOM_ROLES[3],
			"rect": _fit_room_in_band(vault_band, rng, 0.74, 0.92, MAX_ROOM_SIDE_M * 0.72),
			"surface": accent_surface,
		},
		{
			"role": ROOM_ROLES[4],
			"rect": _fit_room_in_band(boss_band, rng, 0.78, 0.95, MAX_ROOM_SIDE_M),
			"surface": floor_surface,
		},
	]


static func _fit_room_in_band(
	band: Rect2, rng: RandomNumberGenerator, min_fill: float, max_fill: float, max_side: float
) -> Rect2:
	var min_w := minf(band.size.x, MIN_SMALL_ROOM_SIDE_M)
	var min_h := minf(band.size.y, MIN_SMALL_ROOM_SIDE_M)
	var w := clampf(
		snappedf(band.size.x * rng.randf_range(min_fill, max_fill), 0.1),
		min_w,
		minf(band.size.x, max_side)
	)
	var h := clampf(
		snappedf(band.size.y * rng.randf_range(min_fill, max_fill), 0.1),
		min_h,
		minf(band.size.y, max_side)
	)
	var slack_x := maxf(0.0, band.size.x - w)
	var slack_y := maxf(0.0, band.size.y - h)
	var x0 := snappedf(band.position.x + slack_x * rng.randf_range(0.15, 0.85), 0.05)
	var y0 := snappedf(band.position.y + slack_y * rng.randf_range(0.15, 0.85), 0.05)
	return Rect2(Vector2(x0, y0), Vector2(w, h))


## Applies deterministic 90-degree rotation + mirror (band-fitted rects are already strictly inside
## `[-min_half, +min_half]^2`, so rotation preserves disjointness and map bounds identically).
static func _transform_rect(rect: Rect2, rot_steps: int, mirror_x: float) -> Rect2:
	var c0 := _transform_pt(rect.position, rot_steps, mirror_x)
	var c1 := _transform_pt(rect.end, rot_steps, mirror_x)
	var lo := Vector2(minf(c0.x, c1.x), minf(c0.y, c1.y))
	var hi := Vector2(maxf(c0.x, c1.x), maxf(c0.y, c1.y))
	return Rect2(
		Vector2(snappedf(lo.x, 0.05), snappedf(lo.y, 0.05)),
		Vector2(snappedf(hi.x - lo.x, 0.05), snappedf(hi.y - lo.y, 0.05))
	)


static func _transform_pt(pt: Vector2, rot_steps: int, mirror_x: float) -> Vector2:
	var p := Vector2(pt.x * mirror_x, pt.y)
	match rot_steps % 4:
		1:
			return Vector2(-p.y, p.x)
		2:
			return Vector2(-p.x, -p.y)
		3:
			return Vector2(p.y, -p.x)
		_:
			return p


## Builds a clean orthogonal corridor polyline connecting the interiors of `a` and `b`.
static func _corridor_path(a: Rect2, b: Rect2, prefer_l_bend: bool) -> PackedVector2Array:
	var ca := a.get_center()
	var cb := b.get_center()
	var dx := absf(cb.x - ca.x)
	var dy := absf(cb.y - ca.y)
	if not prefer_l_bend and (dx < 1.8 or dy < 1.8):
		if dx < dy:
			var mid_x := snappedf((ca.x + cb.x) * 0.5, 0.05)
			mid_x = clampf(
				mid_x, maxf(a.position.x, b.position.x) + 1.2, minf(a.end.x, b.end.x) - 1.2
			)
			if is_finite(mid_x) and mid_x >= a.position.x and mid_x <= a.end.x:
				return PackedVector2Array([Vector2(mid_x, ca.y), Vector2(mid_x, cb.y)])
		else:
			var mid_y := snappedf((ca.y + cb.y) * 0.5, 0.05)
			mid_y = clampf(
				mid_y, maxf(a.position.y, b.position.y) + 1.2, minf(a.end.y, b.end.y) - 1.2
			)
			if is_finite(mid_y) and mid_y >= a.position.y and mid_y <= a.end.y:
				return PackedVector2Array([Vector2(ca.x, mid_y), Vector2(cb.x, mid_y)])
	# Clean L-bend elbow so corridor meets both room walls cleanly at 90 degrees.
	var elbow := Vector2(ca.x, cb.y) if dx >= dy else Vector2(cb.x, ca.y)
	if ca.distance_to(elbow) < 0.4 or cb.distance_to(elbow) < 0.4:
		return PackedVector2Array([ca, cb])
	return PackedVector2Array([ca, elbow, cb])


static func _wall_midpoint_toward(room: Rect2, target: Vector2) -> Vector2:
	var c := room.get_center()
	var delta := target - c
	if absf(delta.x) >= absf(delta.y):
		return Vector2(room.end.x if delta.x >= 0.0 else room.position.x, c.y)
	return Vector2(c.x, room.end.y if delta.y >= 0.0 else room.position.y)


## Places torches, lamps, and a boss-chamber hearth brazier cleanly inside the 5 chambers.
static func _place_dungeon_lights(
	doc: MapDocument, rects: Array[Rect2], rng: RandomNumberGenerator
) -> void:
	var half := doc.extent_m() * 0.5 - Vector2(1.0, 1.0)
	var specs: Array[Dictionary] = []
	# 0: Entry Hall — flanking welcome torches
	var r0 := rects[0]
	var c0 := r0.get_center()
	specs.append({"kind": "torch", "at": c0 + Vector2(-r0.size.x * 0.28, 0.0), "r": 5.2})
	specs.append({"kind": "torch", "at": c0 + Vector2(r0.size.x * 0.28, 0.0), "r": 5.2})
	# 1: Guard Chamber — warm guard torch
	specs.append({"kind": "torch", "at": rects[1].get_center(), "r": 5.8})
	# 2: Puzzle / Junction Room — central hanging lamp
	specs.append({"kind": "lamp", "at": rects[2].get_center(), "r": 6.8})
	# 3: Vault — focused golden lamp
	specs.append({"kind": "lamp", "at": rects[3].get_center(), "r": 5.2})
	# 4: Boss Chamber — central hearth brazier + two flanking wall torches
	var r4 := rects[4]
	var c4 := r4.get_center()
	specs.append({"kind": "hearth", "at": c4, "r": 7.4})
	specs.append({"kind": "torch", "at": c4 + Vector2(-r4.size.x * 0.32, 0.0), "r": 5.6})
	specs.append({"kind": "torch", "at": c4 + Vector2(r4.size.x * 0.32, 0.0), "r": 5.6})

	for spec in specs:
		var light_id := MapLightIO.free_id(doc.lights)
		if light_id < 0:
			break
		var jitter := Vector2(rng.randf_range(-0.18, 0.18), rng.randf_range(-0.18, 0.18))
		var pt := (spec["at"] as Vector2 + jitter).clamp(-half, half)
		var kind := String(spec["kind"])
		var rec := MapLightIO.record(light_id, kind, pt)
		rec["radius"] = MapLightIO.clamp_radius(kind, float(spec["r"]))
		doc.lights.append(rec)


## Builds rock + room-cut terrain primitives when native TerraDerive is available, and always
## populates `doc.heights` cleanly so rooms have recessed floors and rock walls even without native.
static func _apply_rock_and_cut(doc: MapDocument, plan: RoomPlan) -> void:
	if TerraCore.native_available():
		var carve := RoomGround.grid_of(doc)
		var tile_count := carve.all_tiles().size()
		var floats_per_tile := RoomCarve.TILE * RoomCarve.TILE + RoomCarve.HEADER
		var fits_terra := (
			tile_count <= MapRoomIO.MAX_TILES
			and tile_count * 2 + 32 <= MapDocument.MAX_TERRA_PRIMS
			and (tile_count + 128) * floats_per_tile <= MapDocument.MAX_TERRA_FLOATS
		)
		if fits_terra:
			var prims := NewMapBuild.landform_prims()
			if prims != null:
				prims.call("shape", doc, [], [])
			var terra := doc.terra as TerraDoc
			if terra != null:
				carve.fill(plan.ceiling_m)
				var rocks := RoomGround.rock_rasters(carve)
				plan.rock_ids.clear()
				for tile_idx: int in rocks:
					plan.rock_ids[tile_idx] = terra.add(RoomGround.SCULPT, rocks[tile_idx])
				var cuts := RoomGround.cut_rasters(plan, carve)
				plan.cut_ids.clear()
				for tile_idx: int in cuts:
					plan.cut_ids[tile_idx] = terra.add(RoomGround.SCULPT, cuts[tile_idx])
				var floor_tbl := RoomGround.floor_table(terra, plan)
				terra.surfaces = floor_tbl["names"]
				var coats := RoomGround.floor_coats(plan, carve, floor_tbl["slots"])
				plan.floor_ids.clear()
				for floor_idx: int in coats:
					plan.floor_ids[floor_idx] = terra.add(RoomGround.PAINT, coats[floor_idx])
				var derive := TerraCache.derive_for(terra, doc)
				if derive != null:
					doc.heights = derive.doc_heights()
					terra.derived = TerraCache.make_record(terra, doc, derive)
					TerraBridge.swap_surfaces(doc, derive)
					return
		# Huge existing document (e.g. 512 m): keep terra null so rock rasters never overflow caps.
		doc.terra = null
		plan.rock_ids.clear()
		plan.cut_ids.clear()
		plan.floor_ids.clear()

	# Pure GDScript fallback (when native TerraDerive is not built locally): carve recessed room
	# & corridor floors at base_y inside the ceiling_m rock block and paint accent floor surfaces.
	var holes := plan.holes()
	var boxes: Array[Rect2] = []
	for h in holes:
		var box := Rect2(h[0], Vector2.ZERO) if not h.is_empty() else Rect2()
		for q in h:
			box = box.expand(q)
		boxes.append(box)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var inner := Rect2(-half, doc.extent_m()).grow(-RoomGround.RIM_M)
	var heights := PackedFloat32Array()
	heights.resize(sx * sz)
	for j in sz:
		var wz := -half.y + float(j) * step.y
		for i in sx:
			var wx := -half.x + float(i) * step.x
			var pt := Vector2(wx, wz)
			var is_carved := not inner.has_point(pt)
			if not is_carved:
				for k in holes.size():
					if boxes[k].has_point(pt) and Geometry2D.is_point_in_polygon(pt, holes[k]):
						is_carved = true
						break
			heights[j * sx + i] = plan.base_y if is_carved else plan.base_y + plan.ceiling_m
	doc.heights = heights


static func _resolve_enclosed_biome(root: String) -> String:
	if not PaletteLibrary.biome(DEFAULT_BIOME, root).is_empty():
		return DEFAULT_BIOME
	for biome in PaletteLibrary.biomes(root):
		if PaletteLibrary.is_enclosed(biome):
			return String(biome.get("id", ""))
	return ""


static func _pick_accent_surface(
	rng: RandomNumberGenerator, fallback: String, root: String
) -> String:
	var surfaces := PaletteLibrary.surfaces(root)
	var choices: Array[String] = []
	for name in ACCENT_SURFACES:
		if surfaces.has(name):
			choices.append(name)
	if choices.is_empty():
		return fallback
	return choices[rng.randi_range(0, choices.size() - 1)]


static func _make_rng(seed_value: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = (seed_value ^ STREAM_DUNGEON) & 0x7fffffff
	return rng
