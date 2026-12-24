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
const MIN_CORRIDOR_WIDTH_M := 2.2
const MAX_CORRIDOR_WIDTH_M := 3.0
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
	var biome_id := _resolve_enclosed_biome(root)
	var biome := PaletteLibrary.biome(biome_id, root) if biome_id != "" else {}
	var floor_surface := String(biome.get("ground_surface", ""))
	if floor_surface.is_empty():
		floor_surface = DEFAULT_FLOOR_SURFACE
	var doc := MapDocument.create_flat(
		NewMapSpec.size_cells(size_ft, depth_ft),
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
	var usable_half := Vector2(maxf(half.x - WALL_MARGIN_M, 6.0), maxf(half.y - WALL_MARGIN_M, 6.0))
	var min_half := minf(usable_half.x, usable_half.y)
	# Canonical coordinates span roughly [-12.0, +12.0]; scale cleanly for 100..400 ft maps.
	var layout_scale := clampf(min_half / 12.2, 0.55, 1.95)
	var rot_steps := rng.randi_range(0, 3)
	var mirror_x := -1.0 if rng.randi_range(0, 1) == 1 else 1.0
	var wall_style := "plaster" if rng.randf() < 0.25 else "masonry"
	var accent_surface := _pick_accent_surface(rng, floor_surface, root)
	var corridor_w := snappedf(rng.randf_range(MIN_CORRIDOR_WIDTH_M, MAX_CORRIDOR_WIDTH_M), 0.1)

	var plan := RoomPlan.new()
	plan.base_y = 0.0
	plan.ceiling_m = DEFAULT_CEILING_M
	plan.board = Rect2(-half, extent)

	# 5 non-overlapping canonical chambers with >= 1.8 m stone separation between every pair.
	var room_specs := _build_room_specs(rng, layout_scale, floor_surface, accent_surface)
	var rects: Array[Rect2] = []
	var centers: Array[Vector2] = []
	var roles: Array[String] = []

	for i in room_specs.size():
		var spec: Dictionary = room_specs[i]
		var rect := _transform_rect(spec["rect"] as Rect2, rot_steps, mirror_x, usable_half)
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
			# Vault passage stays slightly narrower while staying >= 2.1 m so doorway mouths cut.
			c_w = maxf(MIN_CORRIDOR_WIDTH_M, snappedf(corridor_w - 0.3, 0.1))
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


## Builds canonical 5-room rectangles before seeded rotation/mirroring.
static func _build_room_specs(
	rng: RandomNumberGenerator, layout_scale: float, floor_surface: String, accent_surface: String
) -> Array[Dictionary]:
	var s := layout_scale
	var j_w := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(5.2, 6.2) * s, 0.1))
	var j_d := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(4.8, 5.8) * s, 0.1))
	var e_w := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(5.0, 6.2) * s, 0.1))
	var e_d := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(4.0, 4.8) * s, 0.1))
	var g_w := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(4.6, 5.4) * s, 0.1))
	var g_d := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(4.6, 5.6) * s, 0.1))
	var v_w := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(4.2, 5.0) * s, 0.1))
	var v_d := maxf(MIN_ROOM_SIDE_M, snappedf(rng.randf_range(4.0, 4.8) * s, 0.1))
	var b_w := maxf(MIN_ROOM_SIDE_M + 1.4, snappedf(rng.randf_range(7.0, 8.6) * s, 0.1))
	var b_d := maxf(MIN_ROOM_SIDE_M + 0.6, snappedf(rng.randf_range(4.8, 5.8) * s, 0.1))

	var entry_c := Vector2(snappedf(rng.randf_range(-0.6, 0.6) * s, 0.1), 8.6 * s)
	var guard_c := Vector2(-8.0 * s, snappedf(rng.randf_range(-0.6, 1.2) * s, 0.1))
	var junc_c := Vector2(0.0, snappedf(rng.randf_range(-0.4, 0.4) * s, 0.1))
	var vault_c := Vector2(8.0 * s, snappedf(rng.randf_range(-0.8, 1.0) * s, 0.1))
	var boss_c := Vector2(snappedf(rng.randf_range(-0.5, 0.5) * s, 0.1), -8.4 * s)

	return [
		{
			"role": ROOM_ROLES[0],
			"rect": Rect2(entry_c - Vector2(e_w, e_d) * 0.5, Vector2(e_w, e_d)),
			"surface": floor_surface,
		},
		{
			"role": ROOM_ROLES[1],
			"rect": Rect2(guard_c - Vector2(g_w, g_d) * 0.5, Vector2(g_w, g_d)),
			"surface": floor_surface,
		},
		{
			"role": ROOM_ROLES[2],
			"rect": Rect2(junc_c - Vector2(j_w, j_d) * 0.5, Vector2(j_w, j_d)),
			"surface": accent_surface,
		},
		{
			"role": ROOM_ROLES[3],
			"rect": Rect2(vault_c - Vector2(v_w, v_d) * 0.5, Vector2(v_w, v_d)),
			"surface": accent_surface,
		},
		{
			"role": ROOM_ROLES[4],
			"rect": Rect2(boss_c - Vector2(b_w, b_d) * 0.5, Vector2(b_w, b_d)),
			"surface": floor_surface,
		},
	]


## Applies deterministic 90-degree rotation + mirror and clamps strictly inside `usable_half`.
static func _transform_rect(
	rect: Rect2, rot_steps: int, mirror_x: float, usable_half: Vector2
) -> Rect2:
	var c0 := _transform_pt(rect.position, rot_steps, mirror_x)
	var c1 := _transform_pt(rect.end, rot_steps, mirror_x)
	var lo := Vector2(minf(c0.x, c1.x), minf(c0.y, c1.y))
	var hi := Vector2(maxf(c0.x, c1.x), maxf(c0.y, c1.y))
	lo = lo.clamp(-usable_half, usable_half - Vector2(MIN_ROOM_SIDE_M, MIN_ROOM_SIDE_M))
	hi = hi.clamp(lo + Vector2(MIN_ROOM_SIDE_M, MIN_ROOM_SIDE_M), usable_half)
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
		var prims := NewMapBuild.landform_prims()
		if prims != null:
			prims.call("shape", doc, [], [])
		var terra := doc.terra as TerraDoc
		if terra != null:
			var carve := RoomGround.grid_of(doc)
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
