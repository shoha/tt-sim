class_name EncounterDioramaGenerator
extends RefCounted

## Deterministic seedable table-ready encounter diorama & dungeon generators.
##
## Five one-click presets composing tt-sim's native map primitives (`StartingLandform`,
## `LandformPrims`, `PathKind`, `WaterBody`, `Crossing`, `Wall`, `Structure`, `BuildingCatalog`,
## `RoomPlan`, `MapLightIO`, `fire_mask`, painted surfaces, and feathered biome cover):
##   1. `roadside_ambush`    — Winding benched forest road, flanking rocky ambush ridges,
##                             overturned wagon/crate cover, low stone wall, and lookout campfire
##   2. `riverside_hamlet`   — Gentle river valley, stone arch bridge crossing, village lane,
##                             timber cottages, paddock fence, and bridgehead lanterns
##   3. `ruined_watchtower`  — Hilltop plateau with enterable 2-Story Watchtower (`BuildingPlan`),
##                             broken masonry curtain walls, approach path, and beacon brazier
##   4. `campfire_clearing`  — Feathered forest glade, low stone ring, roaring campfire with ash,
##                             camp woodpile/crates, and cover logs/boulders
##   5. `five_room_dungeon`  — Enclosed `RoomPlan` 5-room dungeon (`DungeonGenerator`) with
##                             corridors, doorways, torches, lamps, and boss hearth brazier
##
## Works cleanly both with and without the native `TerraDerive` library and produces documents
## guaranteed to pass `MapDocumentIO.serialize()`.

const ROADSIDE_AMBUSH := "roadside_ambush"
const RIVERSIDE_HAMLET := "riverside_hamlet"
const RUINED_WATCHTOWER := "ruined_watchtower"
const CAMPFIRE_CLEARING := "campfire_clearing"
const FIVE_ROOM_DUNGEON := "five_room_dungeon"

const PRESETS: Array[String] = [
	ROADSIDE_AMBUSH,
	RIVERSIDE_HAMLET,
	RUINED_WATCHTOWER,
	CAMPFIRE_CLEARING,
	FIVE_ROOM_DUNGEON,
]

const METADATA := {
	ROADSIDE_AMBUSH:
	{
		"name": "Roadside Ambush",
		"caption": "Winding forest road between rocky ridges, wagon cover & lookout fire",
		"biome_id": "temperate_forest_summer_s1",
		"landform": StartingLandform.VALLEY,
		"default_size_ft": 150,
		"enclosed": false,
		"season": RenderStyle.SEASON_SUMMER,
	},
	RIVERSIDE_HAMLET:
	{
		"name": "Riverside Hamlet",
		"caption": "Valley river with stone arch bridge, village cottages & warm lanterns",
		"biome_id": "grassland_meadow_summer_s1",
		"landform": StartingLandform.VALLEY,
		"default_size_ft": 150,
		"enclosed": false,
		"season": RenderStyle.SEASON_SUMMER,
	},
	RUINED_WATCHTOWER:
	{
		"name": "Ruined Watchtower",
		"caption": "Hilltop plateau, enterable 2-story watchtower, ruined walls & beacon",
		"biome_id": "temperate_forest_summer_s1",
		"landform": StartingLandform.HILLTOP,
		"default_size_ft": 150,
		"enclosed": false,
		"season": RenderStyle.SEASON_AUTUMN,
	},
	CAMPFIRE_CLEARING:
	{
		"name": "Campfire Clearing",
		"caption": "Feathered woodland glade, stone fire ring, glowing hearth & camp cover",
		"biome_id": "temperate_forest_summer_s1",
		"landform": StartingLandform.FLAT,
		"default_size_ft": 100,
		"enclosed": false,
		"season": RenderStyle.SEASON_SUMMER,
	},
	FIVE_ROOM_DUNGEON:
	{
		"name": "5-Room Dungeon",
		"caption": "Entry, guard, puzzle junction, vault & boss chambers with torches",
		"biome_id": DungeonGenerator.DEFAULT_BIOME,
		"landform": StartingLandform.FLAT,
		"default_size_ft": 100,
		"enclosed": true,
		"season": "",
	},
}

const STREAM_PRESET := 0x6C2A51F
const ROAD_SURFACE := "dirt_road_packed"
const COBBLE_SURFACE := "cobblestone"
const FLAGSTONE_SURFACE := "flagstone"
const ASH_SURFACE := "ash"
const GRAVEL_SURFACE := "gravel"
const DIRT_SURFACE := "dirt"


## True when `template_id` is one of the 5 built-in encounter presets.
static func is_valid_template(template_id: String) -> bool:
	return METADATA.has(template_id)


## True when `template_id` generates an enclosed dungeon map.
static func is_enclosed_template(template_id: String) -> bool:
	if not METADATA.has(template_id):
		return false
	return bool((METADATA[template_id] as Dictionary).get("enclosed", false))


## Display name for `template_id`, or "" if unknown.
static func display_name(template_id: String) -> String:
	if not METADATA.has(template_id):
		return ""
	return String((METADATA[template_id] as Dictionary).get("name", ""))


## One-line caption for `template_id`, or "" if unknown.
static func caption(template_id: String) -> String:
	if not METADATA.has(template_id):
		return ""
	return String((METADATA[template_id] as Dictionary).get("caption", ""))


## Recommended `LevelData.look` dictionary for `template_id` and optional `season` override.
static func recommended_look(template_id: String, season: String = "") -> Dictionary:
	if is_enclosed_template(template_id):
		return RenderStyle.enclosed_look()
	var picked := season
	if not RenderStyle.is_season_mood(picked) and METADATA.has(template_id):
		picked = String(
			(METADATA[template_id] as Dictionary).get("season", RenderStyle.SEASON_SUMMER)
		)
	if RenderStyle.is_season_mood(picked):
		return RenderStyle.season_look(picked)
	return RenderStyle.season_look(RenderStyle.SEASON_SUMMER)


## Generates a fresh `MapDocument` for `template_id` at `size_ft` (x `depth_ft`) with `seed_value`.
## Returns null when `template_id` is unknown or `size_ft` fails `NewMapSpec.size_error()`.
static func generate(
	template_id: String,
	size_ft: int,
	seed_value: int,
	root: String = PaletteLibrary.DEFAULT_ROOT,
	depth_ft: int = 0,
	biome_override: String = ""
) -> MapDocument:
	if not is_valid_template(template_id):
		push_error("EncounterDioramaGenerator: unknown template '%s'" % template_id)
		return null
	var refusal := NewMapSpec.size_error(size_ft, depth_ft)
	if refusal != "":
		push_error("EncounterDioramaGenerator: " + refusal)
		return null
	var clean_seed := seed_value & 0x7fffffff
	if template_id == FIVE_ROOM_DUNGEON:
		return DungeonGenerator.generate(size_ft, clean_seed, root, depth_ft)
	var meta: Dictionary = METADATA[template_id]
	var biome_id := DioramaCanvas.resolve_open_biome(
		biome_override if biome_override != "" else String(meta["biome_id"]), root
	)
	var biome := PaletteLibrary.biome(biome_id, root) if biome_id != "" else {}
	var base_surf := String(biome.get("ground_surface", ""))
	if base_surf.is_empty():
		base_surf = NewMap.BARE_SURFACE
	var doc := MapDocument.create_flat(
		NewMapSpec.size_cells(size_ft, depth_ft),
		base_surf,
		PaletteLibrary.palette_version(root),
		clean_seed
	)
	if doc == null:
		return null
	apply_to_document(doc, template_id, clean_seed, root, biome_id)
	return doc


## Populates an existing `MapDocument` in place with `template_id` and `seed_value`, preserving
## `doc.size_cells` and `doc.cell_size_m`. Returns summary metadata dictionary.
static func apply_to_document(
	doc: MapDocument,
	template_id: String,
	seed_value: int,
	root: String = PaletteLibrary.DEFAULT_ROOT,
	biome_override: String = ""
) -> Dictionary:
	if doc == null or not is_valid_template(template_id):
		return {"ok": false, "error": "Invalid template or document."}
	var clean_seed := seed_value & 0x7fffffff
	if template_id == FIVE_ROOM_DUNGEON:
		var dun := DungeonGenerator.populate(doc, clean_seed, root)
		dun["template"] = FIVE_ROOM_DUNGEON
		return dun

	DioramaCanvas.reset_document(doc, clean_seed)
	var meta: Dictionary = METADATA[template_id]
	var biome_id := DioramaCanvas.resolve_open_biome(
		biome_override if biome_override != "" else String(meta["biome_id"]), root
	)
	var biome := PaletteLibrary.biome(biome_id, root) if biome_id != "" else {}
	var base_surf := String(biome.get("ground_surface", ""))
	doc.base_surface = base_surf if base_surf != "" else NewMap.BARE_SURFACE

	var rng := _make_rng(clean_seed, template_id)
	var report := {}
	match template_id:
		ROADSIDE_AMBUSH:
			report = _build_roadside_ambush(doc, biome_id, clean_seed, rng, root)
		RIVERSIDE_HAMLET:
			report = _build_riverside_hamlet(doc, biome_id, clean_seed, rng, root)
		RUINED_WATCHTOWER:
			report = _build_ruined_watchtower(doc, biome_id, clean_seed, rng, root)
		CAMPFIRE_CLEARING:
			report = _build_campfire_clearing(doc, biome_id, clean_seed, rng, root)
	report["ok"] = true
	report["template"] = template_id
	report["seed"] = clean_seed
	report["biome_id"] = biome_id
	return report


# =============================================================================
# 1. ROADSIDE AMBUSH
# =============================================================================


static func _build_roadside_ambush(
	doc: MapDocument, biome_id: String, seed_val: int, rng: RandomNumberGenerator, root: String
) -> Dictionary:
	var half := doc.extent_m() * 0.5
	var span := minf(half.x, half.y)
	var angle := rng.randf_range(-0.45, 0.45) + (PI * 0.5 if rng.randi_range(0, 1) == 1 else 0.0)
	var dir := Vector2(cos(angle), sin(angle))
	var perp := Vector2(-dir.y, dir.x)

	var road_pts := DioramaCanvas.make_winding_line(
		doc, -dir * (span * 0.92), dir * (span * 0.92), 9, span * 0.14, rng
	)
	var ridge_offset := clampf(span * 0.44, 6.5, 16.0)
	var ridge_radius := clampf(span * 0.42, 6.0, 15.0)
	var ridge_a := StartingLandform.clamped(
		doc, perp * ridge_offset + dir * rng.randf_range(-span * 0.18, span * 0.18), 3.0
	)
	var ridge_b := StartingLandform.clamped(
		doc, -perp * ridge_offset + dir * rng.randf_range(-span * 0.18, span * 0.18), 3.0
	)
	var hills := [
		{"at": ridge_a, "radius": ridge_radius, "height": rng.randf_range(2.4, 3.6)},
		{"at": ridge_b, "radius": ridge_radius * 0.9, "height": rng.randf_range(2.0, 3.2)},
	]
	DioramaCanvas.shape_outdoor_terrain(doc, hills, [], road_pts, 3.2, ROAD_SURFACE, root)

	if biome_id != "":
		NewMap.paint_starting_cover(
			doc,
			biome_id,
			Vector2.ZERO,
			{"line": road_pts, "half_width": 4.2, "rise": 5.5},
			[{"at": road_pts[road_pts.size() / 2], "radius": 6.5}]
		)
		DioramaCanvas.clear_cover_along_line(doc, road_pts, 2.8, 2.0)

	DioramaCanvas.paint_surface_line(
		doc, DioramaCanvas.pick_surface(ROAD_SURFACE, DIRT_SURFACE, root), road_pts, 3.4, 1.1
	)

	var mid_idx := road_pts.size() / 2
	var ambush_pt := road_pts[mid_idx]
	var road_tan := (
		(road_pts[mini(mid_idx + 1, road_pts.size() - 1)] - road_pts[maxi(mid_idx - 1, 0)])
		. normalized()
	)
	var road_yaw := atan2(road_tan.x, road_tan.y) + rng.randf_range(0.35, 0.85)
	DioramaCanvas.try_place_structure(
		doc, "core:farm_wagon", ambush_pt + perp * 0.6, 4.2, 2.2, road_yaw, seed_val ^ 11, biome_id
	)
	DioramaCanvas.try_place_structure(
		doc,
		"core:crate_stack",
		ambush_pt - perp * 2.2 + road_tan * 2.0,
		2.0,
		1.8,
		road_yaw + 0.5,
		seed_val ^ 17,
		biome_id
	)
	DioramaCanvas.try_place_structure(
		doc,
		"core:barrel",
		ambush_pt + perp * 2.4 - road_tan * 1.8,
		1.4,
		1.4,
		road_yaw - 0.3,
		seed_val ^ 23,
		biome_id
	)

	var wall_center := ambush_pt + perp * clampf(span * 0.28, 4.8, 8.5)
	var wall_pts := PackedVector2Array(
		[
			StartingLandform.clamped(doc, wall_center - road_tan * 3.6 + perp * 0.4, 2.0),
			StartingLandform.clamped(doc, wall_center, 2.0),
			StartingLandform.clamped(doc, wall_center + road_tan * 3.6 + perp * 0.6, 2.0),
		]
	)
	DioramaCanvas.try_place_wall(doc, Wall.Kind.STONE, wall_pts, false, 0.95, biome_id)

	var camp_pt := StartingLandform.clamped(
		doc, ambush_pt - perp * clampf(span * 0.32, 5.2, 9.0) - road_tan * 2.5, 2.5
	)
	DioramaCanvas.paint_surface_disc(
		doc, DioramaCanvas.pick_surface(ASH_SURFACE, DIRT_SURFACE, root), camp_pt, 1.5, 0.7
	)
	DioramaCanvas.paint_fire_disc(doc, camp_pt, 0.95, 215)
	DioramaCanvas.add_light(doc, "hearth", camp_pt, 6.2)
	DioramaCanvas.add_light(doc, "torch", ambush_pt + perp * 3.2, 5.2)

	return {
		"road_points": road_pts.size(),
		"structures": doc.structures.size(),
		"walls": doc.walls.size(),
	}


# =============================================================================
# 2. RIVERSIDE HAMLET
# =============================================================================


static func _build_riverside_hamlet(
	doc: MapDocument, biome_id: String, seed_val: int, rng: RandomNumberGenerator, root: String
) -> Dictionary:
	var half := doc.extent_m() * 0.5
	var span := minf(half.x, half.y)
	var flip := -1.0 if rng.randi_range(0, 1) == 1 else 1.0
	var river_dir := Vector2(cos(0.28 * flip), sin(0.28 * flip)).normalized()
	var across := Vector2(-river_dir.y, river_dir.x)

	var river_pts := DioramaCanvas.make_winding_line(
		doc, -river_dir * (span * 0.95), river_dir * (span * 0.95), 11, span * 0.12, rng
	)
	var river_hw := clampf(span * 0.12, 2.0, 3.2)
	var mid_idx := river_pts.size() / 2
	var bridge_at := river_pts[mid_idx]
	var bridge_tan := (
		(river_pts[mini(mid_idx + 1, river_pts.size() - 1)] - river_pts[maxi(mid_idx - 1, 0)])
		. normalized()
	)
	var bridge_across := Vector2(-bridge_tan.y, bridge_tan.x)

	var lane_pts := PackedVector2Array(
		[
			StartingLandform.clamped(doc, bridge_at - bridge_across * (span * 0.85), 1.5),
			StartingLandform.clamped(doc, bridge_at - bridge_across * (river_hw + 2.5), 1.5),
			bridge_at,
			StartingLandform.clamped(doc, bridge_at + bridge_across * (river_hw + 2.5), 1.5),
			StartingLandform.clamped(doc, bridge_at + bridge_across * (span * 0.85), 1.5),
		]
	)

	var river_spec := StartingLandform.river(river_pts, river_hw, WaterBody.Depth.WAIST)
	var valley_hills := [
		{
			"at": StartingLandform.clamped(doc, across * (span * 0.72), 2.5),
			"radius": span * 0.55,
			"height": rng.randf_range(1.2, 2.0),
		},
		{
			"at": StartingLandform.clamped(doc, -across * (span * 0.72), 2.5),
			"radius": span * 0.55,
			"height": rng.randf_range(1.2, 2.0),
		},
	]
	DioramaCanvas.shape_outdoor_terrain(
		doc, valley_hills, [river_spec], PackedVector2Array(), 0.0, "", root
	)

	var crossing_placed := StartingLandform.place_crossing(
		doc, bridge_at, bridge_tan, Crossing.Kind.ARCH, biome_id
	)
	if crossing_placed.get("crossing") == null:
		var a_bank := StartingLandform.clamped(
			doc, bridge_at - bridge_across * (river_hw + 2.6), 1.5
		)
		var b_bank := StartingLandform.clamped(
			doc, bridge_at + bridge_across * (river_hw + 2.6), 1.5
		)
		StartingLandform.span_crossing(doc, a_bank, b_bank, Crossing.Kind.ARCH, biome_id)

	var cobble := DioramaCanvas.pick_surface(COBBLE_SURFACE, ROAD_SURFACE, root)
	var plaza_center := StartingLandform.clamped(
		doc, bridge_at + bridge_across * clampf(river_hw + 5.6, 7.5, 11.5), 4.0
	)
	DioramaCanvas.paint_surface_line(
		doc, DioramaCanvas.pick_surface(ROAD_SURFACE, DIRT_SURFACE, root), lane_pts, 2.8, 0.9
	)
	DioramaCanvas.paint_surface_disc(doc, cobble, plaza_center, 4.2, 1.2)

	if biome_id != "":
		NewMap.paint_starting_cover(
			doc,
			biome_id,
			plaza_center,
			{"line": river_pts, "half_width": river_hw + 3.5, "rise": 5.5},
			[{"at": plaza_center, "radius": 8.5}, {"at": bridge_at, "radius": 6.5}]
		)
		DioramaCanvas.clear_cover_along_line(doc, lane_pts, 2.6, 1.5)
		DioramaCanvas.clear_cover_disc(doc, plaza_center, 7.0, 2.0)

	var lane_yaw := atan2(bridge_across.x, bridge_across.y)
	var cottage_offsets: Array[Dictionary] = [
		{
			"recipe": "core:thatched_cottage",
			"at": plaza_center + bridge_tan * 5.2 + bridge_across * 1.4,
			"w": 6.4,
			"d": 5.0,
			"yaw": lane_yaw + PI * 0.5,
		},
		{
			"recipe": "core:cottage",
			"at": plaza_center - bridge_tan * 5.4 + bridge_across * 1.2,
			"w": 6.2,
			"d": 4.8,
			"yaw": lane_yaw - PI * 0.5,
		},
		{
			"recipe": "core:barn",
			"at": bridge_at - bridge_across * (river_hw + 6.4) + bridge_tan * 4.5,
			"w": 7.0,
			"d": 5.2,
			"yaw": lane_yaw,
		},
		{
			"recipe": "core:well",
			"at": plaza_center - bridge_tan * 0.8,
			"w": 1.8,
			"d": 1.8,
			"yaw": lane_yaw,
		},
	]
	for idx in cottage_offsets.size():
		var item: Dictionary = cottage_offsets[idx]
		var pt := StartingLandform.clamped(doc, item["at"] as Vector2, 4.2)
		if not WaterGeometry.is_wet_at(doc, pt):
			DioramaCanvas.try_place_structure(
				doc,
				String(item["recipe"]),
				pt,
				float(item["w"]),
				float(item["d"]),
				float(item["yaw"]),
				seed_val ^ (31 + idx * 13),
				biome_id
			)

	var fence_base := StartingLandform.clamped(
		doc, bridge_at - bridge_across * (river_hw + 4.8) - bridge_tan * 3.8, 2.5
	)
	var fence_pts := PackedVector2Array(
		[
			StartingLandform.clamped(doc, fence_base - bridge_across * 3.6, 1.8),
			fence_base,
			StartingLandform.clamped(doc, fence_base - bridge_tan * 4.2, 1.8),
		]
	)
	DioramaCanvas.try_place_wall(doc, Wall.Kind.FENCE, fence_pts, false, 1.0, biome_id)

	DioramaCanvas.add_light(
		doc,
		"lamp",
		StartingLandform.clamped(doc, bridge_at + bridge_across * (river_hw + 2.2), 1.5),
		6.0
	)
	DioramaCanvas.add_light(
		doc,
		"lamp",
		StartingLandform.clamped(doc, bridge_at - bridge_across * (river_hw + 2.2), 1.5),
		5.6
	)
	DioramaCanvas.add_light(doc, "lamp", plaza_center + bridge_tan * 1.6, 6.8)

	return {
		"water_bodies": doc.water_bodies.size(),
		"crossings": doc.crossings.size(),
		"structures": doc.structures.size(),
	}


# =============================================================================
# 3. RUINED WATCHTOWER
# =============================================================================


static func _build_ruined_watchtower(
	doc: MapDocument, biome_id: String, seed_val: int, rng: RandomNumberGenerator, root: String
) -> Dictionary:
	var half := doc.extent_m() * 0.5
	var span := minf(half.x, half.y)
	var crown_center := Vector2(
		rng.randf_range(-span * 0.1, span * 0.1), rng.randf_range(-span * 0.1, span * 0.1)
	)
	var crown_radius := clampf(span * 0.42, 7.2, 11.5)
	var hill_radius := clampf(span * 0.78, 12.0, 22.0)
	var crown_height := snappedf(rng.randf_range(3.0, 4.0), 0.1)

	var approach_angle := rng.randf_range(0.0, TAU)
	var approach_dir := Vector2(cos(approach_angle), sin(approach_angle))
	var path_pts := PackedVector2Array(
		[
			StartingLandform.clamped(doc, crown_center + approach_dir * (span * 0.88), 1.8),
			StartingLandform.clamped(doc, crown_center + approach_dir * (crown_radius + 3.2), 1.8),
			StartingLandform.clamped(doc, crown_center + approach_dir * (crown_radius * 0.55), 1.8),
		]
	)
	var form_hints := [
		{
			"type": "plateau_hill",
			"at": crown_center,
			"radius": hill_radius,
			"crown_radius": crown_radius,
			"height": crown_height,
		}
	]
	DioramaCanvas.shape_outdoor_terrain(doc, form_hints, [], path_pts, 2.6, GRAVEL_SURFACE, root)

	DioramaCanvas.paint_surface_disc(
		doc,
		DioramaCanvas.pick_surface(FLAGSTONE_SURFACE, COBBLE_SURFACE, root),
		crown_center,
		crown_radius * 0.75,
		1.8
	)
	DioramaCanvas.paint_surface_line(
		doc, DioramaCanvas.pick_surface(GRAVEL_SURFACE, ROAD_SURFACE, root), path_pts, 2.4, 0.9
	)

	if biome_id != "":
		NewMap.paint_starting_cover(
			doc, biome_id, crown_center, {}, [{"at": crown_center, "radius": crown_radius + 2.5}]
		)
		DioramaCanvas.clear_cover_disc(doc, crown_center, crown_radius + 1.2, 2.2)
		DioramaCanvas.clear_cover_along_line(doc, path_pts, 2.0, 1.2)

	var tower_yaw := snappedf(approach_angle + PI, 0.05)
	var tower_y := WaterGeometry.ground_at(doc, crown_center)
	doc.buildings.append(
		BuildingCatalog.record(
			1,
			BuildingCatalog.BLUEPRINT_WATCHTOWER,
			crown_center,
			tower_yaw,
			tower_y,
			"Ruined Watchtower"
		)
	)

	var wall_r := crown_radius * 0.86
	for arc_i in 2:
		var base_a := approach_angle + 0.85 + float(arc_i) * 2.45
		var arc_pts := PackedVector2Array()
		for step_k in 4:
			var a := base_a + float(step_k) * 0.52
			arc_pts.append(
				StartingLandform.clamped(doc, crown_center + Vector2(cos(a), sin(a)) * wall_r, 1.8)
			)
		DioramaCanvas.try_place_wall(
			doc, Wall.Kind.STONE, arc_pts, false, rng.randf_range(1.25, 1.75), biome_id
		)

	var side_dir := Vector2(-approach_dir.y, approach_dir.x)
	var brazier_at := StartingLandform.clamped(
		doc, crown_center + approach_dir * (crown_radius * 0.62) + side_dir * 2.4, 2.0
	)
	DioramaCanvas.paint_surface_disc(
		doc, DioramaCanvas.pick_surface(ASH_SURFACE, DIRT_SURFACE, root), brazier_at, 1.35, 0.6
	)
	DioramaCanvas.paint_fire_disc(doc, brazier_at, 0.9, 230)
	DioramaCanvas.add_light(doc, "hearth", brazier_at, 7.2)
	DioramaCanvas.add_light(
		doc,
		"torch",
		StartingLandform.clamped(doc, crown_center - approach_dir * (crown_radius * 0.68), 2.0),
		5.4
	)
	DioramaCanvas.try_place_structure(
		doc,
		"core:crate_stack",
		StartingLandform.clamped(doc, crown_center + side_dir * (crown_radius * 0.58), 2.5),
		2.0,
		1.8,
		tower_yaw,
		seed_val ^ 41,
		biome_id
	)

	return {
		"buildings": doc.buildings.size(), "walls": doc.walls.size(), "lights": doc.lights.size()
	}


# =============================================================================
# 4. CAMPFIRE CLEARING
# =============================================================================


static func _build_campfire_clearing(
	doc: MapDocument, biome_id: String, seed_val: int, rng: RandomNumberGenerator, root: String
) -> Dictionary:
	var half := doc.extent_m() * 0.5
	var span := minf(half.x, half.y)
	var glade_center := Vector2(
		rng.randf_range(-span * 0.08, span * 0.08), rng.randf_range(-span * 0.08, span * 0.08)
	)
	var glade_r := clampf(span * 0.44, 6.0, 10.0)

	var knolls: Array[Dictionary] = []
	var knoll_count := 4
	var base_a := rng.randf_range(0.0, TAU)
	for k in knoll_count:
		var a := base_a + float(k) * (TAU / float(knoll_count)) + rng.randf_range(-0.25, 0.25)
		var dist := clampf(span * 0.72, glade_r + 3.0, span - 2.5)
		(
			knolls
			. append(
				{
					"at":
					StartingLandform.clamped(
						doc, glade_center + Vector2(cos(a), sin(a)) * dist, 2.2
					),
					"radius": clampf(span * 0.34, 4.5, 9.0),
					"height": rng.randf_range(0.65, 1.45),
				}
			)
		)
	DioramaCanvas.shape_outdoor_terrain(doc, knolls, [], PackedVector2Array(), 0.0, "", root)

	if biome_id != "":
		NewMap.paint_starting_cover(
			doc, biome_id, glade_center, {}, [{"at": glade_center, "radius": glade_r}]
		)
		DioramaCanvas.clear_cover_disc(doc, glade_center, glade_r * 0.72, 2.4)

	DioramaCanvas.paint_surface_disc(
		doc, DioramaCanvas.pick_surface(DIRT_SURFACE, GRAVEL_SURFACE, root), glade_center, 3.6, 1.4
	)
	DioramaCanvas.paint_surface_disc(
		doc, DioramaCanvas.pick_surface(ASH_SURFACE, DIRT_SURFACE, root), glade_center, 1.4, 0.55
	)
	DioramaCanvas.paint_fire_disc(doc, glade_center, 0.95, 240)
	DioramaCanvas.add_light(doc, "hearth", glade_center, 7.6)

	var ring_a := rng.randf_range(0.0, TAU)
	var ring_pts := PackedVector2Array()
	for s_i in 5:
		var a := ring_a + float(s_i) * 0.42
		ring_pts.append(
			StartingLandform.clamped(doc, glade_center + Vector2(cos(a), sin(a)) * 2.1, 1.5)
		)
	DioramaCanvas.try_place_wall(doc, Wall.Kind.STONE, ring_pts, false, 0.52, biome_id)

	var camp_items: Array[Dictionary] = [
		{"recipe": "core:woodpile", "angle": ring_a + 2.3, "dist": 3.8, "w": 2.2, "d": 1.4},
		{"recipe": "core:bench", "angle": ring_a + 3.2, "dist": 3.2, "w": 2.2, "d": 0.9},
		{"recipe": "core:crate_stack", "angle": ring_a + 4.3, "dist": 4.2, "w": 2.0, "d": 1.6},
		{"recipe": "core:barrel", "angle": ring_a + 5.1, "dist": 3.9, "w": 1.4, "d": 1.4},
	]
	for idx in camp_items.size():
		var item: Dictionary = camp_items[idx]
		var a := float(item["angle"])
		var pt := StartingLandform.clamped(
			doc, glade_center + Vector2(cos(a), sin(a)) * float(item["dist"]), 2.5
		)
		DioramaCanvas.try_place_structure(
			doc,
			String(item["recipe"]),
			pt,
			float(item["w"]),
			float(item["d"]),
			a + PI * 0.5,
			seed_val ^ (53 + idx * 17),
			biome_id
		)

	DioramaCanvas.place_clearing_props(doc, biome_id, glade_center, glade_r * 0.78, rng, root)
	DioramaCanvas.add_light(
		doc,
		"torch",
		StartingLandform.clamped(
			doc, glade_center + Vector2(cos(ring_a + 4.0), sin(ring_a + 4.0)) * 4.6, 1.5
		),
		4.8
	)

	return {
		"structures": doc.structures.size(),
		"walls": doc.walls.size(),
		"lights": doc.lights.size(),
	}


static func _make_rng(seed_val: int, template_id: String) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	var tag := 0
	for i in template_id.length():
		tag = ((tag * 31) + template_id.unicode_at(i)) & 0x7fffffff
	rng.seed = (seed_val ^ STREAM_PRESET ^ tag) & 0x7fffffff
	return rng
