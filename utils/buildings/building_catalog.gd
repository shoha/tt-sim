class_name BuildingCatalog
extends RefCounted

## Enterable multi-story building blueprint catalog, exterior-footprint converter, and record
## helpers. Serialization and P2P door sync wire codecs live in `BuildingPlanIO` (delegated
## cleanly below so callers reach either through one facade). Pure data model: no scene tree.

const ENTRY := BuildingPlanIO.ENTRY
const VERSION := BuildingPlanIO.VERSION
const MAX_BUILDINGS := BuildingPlanIO.MAX_BUILDINGS
const MAX_STORIES := BuildingPlanIO.MAX_STORIES
const MAX_ID := BuildingPlanIO.MAX_ID
const MAX_NAME_LEN := BuildingPlanIO.MAX_NAME_LEN
const MAX_ID_LEN := BuildingPlanIO.MAX_ID_LEN
const DOOR_SYNC_HEADER_BYTES := BuildingPlanIO.DOOR_SYNC_HEADER_BYTES
const DOOR_SYNC_MAX_COMPRESSED := BuildingPlanIO.DOOR_SYNC_MAX_COMPRESSED

const MIN_CONVERT_SIDE_M := 5.0
const MAX_CONVERT_SIDE_M := 22.0
const DEFAULT_FLOOR0_H := 3.2
const DEFAULT_UPPER_H := 3.0

const BLUEPRINT_TAVERN := "tavern"
const BLUEPRINT_WATCHTOWER := "watchtower"
const BLUEPRINT_MANOR := "manor"
const BLUEPRINT_CUSTOM := "custom"

const BLUEPRINTS: Array[Dictionary] = [
	{
		"id": BLUEPRINT_TAVERN,
		"name": "2-Story Tavern",
		"stories": 2,
		"size_m": Vector2(14.0, 10.0),
		"summary": "Main hall, hearth, storeroom, balcony atrium, 2 guest rooms",
	},
	{
		"id": BLUEPRINT_WATCHTOWER,
		"name": "2-Story Watchtower",
		"stories": 2,
		"size_m": Vector2(8.0, 8.0),
		"summary": "Stone guardhouse, armory, stairwell, upper sentry lookout",
	},
	{
		"id": BLUEPRINT_MANOR,
		"name": "2-Story Manor House",
		"stories": 2,
		"size_m": Vector2(16.0, 11.0),
		"summary": "Grand foyer, study, kitchen, gallery atrium, suite & library",
	},
]


## True when `blueprint_id` names one of the built-in multi-story blueprints.
static func has_blueprint(blueprint_id: String) -> bool:
	for bp in BLUEPRINTS:
		if String(bp["id"]) == blueprint_id:
			return true
	return false


## Returns the metadata Dictionary for `blueprint_id`, or `{}` when unknown.
static func blueprint_meta(blueprint_id: String) -> Dictionary:
	for bp in BLUEPRINTS:
		if String(bp["id"]) == blueprint_id:
			return bp
	return {}


## Builds a fresh local-space `BuildingPlan` for `blueprint_id`, or null when unknown.
static func build_blueprint(blueprint_id: String) -> BuildingPlan:
	match blueprint_id:
		BLUEPRINT_TAVERN:
			return TavernFixture.build()
		BLUEPRINT_WATCHTOWER:
			return _build_watchtower()
		BLUEPRINT_MANOR:
			return _build_manor()
	return null


## Returns the map-XZ world footprint of `blueprint_id` placed at `center` with rotation `yaw`.
static func footprint_for(blueprint_id: String, center: Vector2, yaw: float) -> PackedVector2Array:
	var plan := build_blueprint(blueprint_id)
	if plan == null:
		return PackedVector2Array()
	return plan.transformed(center, yaw, 0.0).footprint


## Converts an exterior `Structure` footprint polygon into an oriented multi-story enterable
## `BuildingPlan`. Returns `{"center", "yaw", "plan", "width", "depth"}` or `{}` if invalid.
static func from_footprint(
	footprint: PackedVector2Array, stories: int = 2, label: String = "Enterable Building"
) -> Dictionary:
	if footprint.size() < 3:
		return {}
	for p in footprint:
		if not is_finite(p.x) or not is_finite(p.y):
			return {}
	var centroid := Vector2.ZERO
	for p in footprint:
		centroid += p
	centroid /= float(footprint.size())

	var e0 := footprint[1] - footprint[0]
	e0 = e0.normalized() if e0.length_squared() >= 1e-6 else Vector2(1.0, 0.0)
	var n_a := Vector2(-e0.y, e0.x)
	var mid0 := (footprint[0] + footprint[1]) * 0.5
	var axis_z := (n_a if n_a.dot(mid0 - centroid) >= 0.0 else -n_a).normalized()
	var axis_x := Vector2(axis_z.y, -axis_z.x)
	var yaw := wrapf(atan2(axis_z.x, axis_z.y), -PI, PI)

	var min_x := INF
	var max_x := -INF
	var min_z := INF
	var max_z := -INF
	for p in footprint:
		var rel := p - centroid
		min_x = minf(min_x, rel.dot(axis_x))
		max_x = maxf(max_x, rel.dot(axis_x))
		min_z = minf(min_z, rel.dot(axis_z))
		max_z = maxf(max_z, rel.dot(axis_z))
	var box_center := centroid + axis_x * ((min_x + max_x) * 0.5) + axis_z * ((min_z + max_z) * 0.5)
	var width := clampf(max_x - min_x, MIN_CONVERT_SIDE_M, MAX_CONVERT_SIDE_M)
	var depth := clampf(max_z - min_z, MIN_CONVERT_SIDE_M, MAX_CONVERT_SIDE_M)
	var clean_name := label.strip_edges().substr(0, MAX_NAME_LEN)
	if clean_name.is_empty():
		clean_name = "Enterable Building"
	var plan := _build_generated_plan(clean_name, width, depth, clampi(stories, 1, MAX_STORIES))
	return {"center": box_center, "yaw": yaw, "plan": plan, "width": width, "depth": depth}


## Builds a normalized building placement record for `MapDocument.buildings`.
static func record(
	id: int,
	blueprint: String,
	center: Vector2,
	yaw: float = 0.0,
	base_y: float = 0.0,
	name_label: String = "",
	custom_plan: BuildingPlan = null,
	door_states: Dictionary = {}
) -> Dictionary:
	var bp := (
		blueprint
		if (has_blueprint(blueprint) or blueprint == BLUEPRINT_CUSTOM)
		else BLUEPRINT_CUSTOM
	)
	var clean_name := name_label.strip_edges().substr(0, MAX_NAME_LEN)
	if clean_name.is_empty():
		clean_name = String(blueprint_meta(bp).get("name", "Enterable Building"))
	var rec := {
		"id": id,
		"blueprint": bp,
		"name": clean_name,
		"center": center,
		"yaw": wrapf(yaw, -PI, PI),
		"base_y": base_y,
		"door_states": _clean_door_states(door_states),
	}
	if custom_plan != null:
		rec["plan"] = BuildingPlanIO.serialize_plan(custom_plan)
	return rec


## Smallest free building id in 1..MAX_ID, or -1 when full.
static func free_id(buildings: Array[Dictionary]) -> int:
	if buildings.size() >= MAX_BUILDINGS:
		return -1
	var taken := {}
	for b in buildings:
		taken[int(b.get("id", 0))] = true
	for id in range(1, MAX_ID + 1):
		if not taken.has(id):
			return id
	return -1


## Index of building `id` in `buildings`, or -1.
static func index_of(buildings: Array[Dictionary], id: int) -> int:
	for i in buildings.size():
		if int(buildings[i].get("id", -1)) == id:
			return i
	return -1


## Resolves the local-space `BuildingPlan` for `rec` with saved `door_states` applied.
static func plan_for_record(rec: Dictionary) -> BuildingPlan:
	var plan: BuildingPlan = null
	if rec.has("plan") and rec["plan"] is Dictionary:
		var parsed: Variant = BuildingPlanIO.deserialize_plan(rec["plan"])
		if parsed is BuildingPlan:
			plan = parsed as BuildingPlan
	if plan == null:
		plan = build_blueprint(String(rec.get("blueprint", "")))
	if plan == null:
		return null
	var states: Variant = rec.get("door_states", {})
	if states is Dictionary:
		for pid: Variant in states as Dictionary:
			var st: Variant = (states as Dictionary)[pid]
			if pid is String and st is Dictionary:
				var sd := st as Dictionary
				if sd.has("open") and sd["open"] is bool:
					plan.set_door_open(String(pid), bool(sd["open"]))
				if sd.has("locked") and sd["locked"] is bool:
					plan.set_door_locked(String(pid), bool(sd["locked"]))
	return plan


## Resolves the world/map-space `BuildingPlan` for `rec`.
static func world_plan_for_record(rec: Dictionary) -> BuildingPlan:
	var local_plan := plan_for_record(rec)
	if local_plan == null:
		return null
	return local_plan.transformed(
		rec.get("center", Vector2.ZERO) as Vector2,
		float(rec.get("yaw", 0.0)),
		float(rec.get("base_y", 0.0))
	)


# =============================================================================
# DELEGATED IO & DOOR SYNC ENTRY POINTS
# =============================================================================


static func serialize(doc: MapDocument, entries: Dictionary) -> void:
	BuildingPlanIO.serialize(doc, entries)


static func problem(doc: MapDocument) -> String:
	return BuildingPlanIO.problem(doc)


static func parse(blobs: Dictionary, doc: MapDocument, warn_log: MapDocumentIO._WarningLog) -> void:
	BuildingPlanIO.parse(blobs, doc, warn_log)


static func list_json(buildings: Array[Dictionary]) -> Dictionary:
	return BuildingPlanIO.list_json(buildings)


static func list_from(data: Variant, extent: Vector2) -> Variant:
	return BuildingPlanIO.list_from(data, extent)


static func serialize_plan(plan: BuildingPlan) -> Dictionary:
	return BuildingPlanIO.serialize_plan(plan)


static func deserialize_plan(data: Variant) -> Variant:
	return BuildingPlanIO.deserialize_plan(data)


static func encode_door_sync(entries: Array[Dictionary]) -> PackedByteArray:
	return BuildingPlanIO.encode_door_sync(entries)


static func decode_door_sync(bytes: PackedByteArray) -> Dictionary:
	return BuildingPlanIO.decode_door_sync(bytes)


# =============================================================================
# BUILT-IN BLUEPRINTS (WATCHTOWER, MANOR) & FOOTPRINT GENERATOR
# =============================================================================


static func _build_watchtower() -> BuildingPlan:
	var plan := BuildingPlan.new()
	plan.name = "two_story_watchtower"
	var fp := _rect(-4.0, -4.0, 4.0, 4.0)
	plan.footprint = fp
	plan.roof = _roof(6.2, 8.4, 0.55, Vector2(2.6, -3.2))
	var stair_op := _rect(-3.8, -3.8, -1.6, -0.8)
	var floor0 := _floor(
		0,
		0.0,
		DEFAULT_FLOOR0_H,
		fp,
		[] as Array[PackedVector2Array],
		[
			_room("guardroom", "Guardroom", _rect(-4.0, -4.0, 1.2, 4.0), "flagstone"),
			_room("armory", "Armory", _rect(1.2, -4.0, 4.0, 4.0), "flagstone"),
		],
		(
			_shell_walls("wt_f0", 4.0, 4.0, 3.2, 0.50, "masonry")
			+ [
				_wall(
					"wt_f0_arm", Vector2(1.2, -4.0), Vector2(1.2, 4.0), 3.2, 0.32, false, "masonry"
				)
			]
		),
		[
			_light(
				"wt_f0_brazier", Vector2(-0.8, 0.6), 5.5, Color(1.0, 0.66, 0.28), 0.95, "hearth"
			),
			_light("wt_f0_armory", Vector2(2.6, -2.0), 4.2, Color(1.0, 0.74, 0.38), 0.85, "torch"),
		],
		[
			_prop("GuardTable", Vector3(-1.4, 0.0, 1.0), Vector3(0.4, 0.82, 2.2), "wood"),
			_prop("WeaponRack", Vector3(3.1, 0.0, -2.6), Vector3(3.6, 1.5, -0.4), "wood"),
			_prop("HearthStone", Vector3(1.8, 0.0, -3.7), Vector3(3.4, 1.3, -3.1), "stone"),
		]
	)
	floor0["stairs"] = _stairs(Rect2(-3.8, -3.8, 2.2, 3.0), 0.0, 3.2)
	var floor1 := _floor(
		1,
		3.2,
		DEFAULT_UPPER_H,
		fp,
		[stair_op] as Array[PackedVector2Array],
		[
			_room("lookout", "Lookout Deck", _rect(-4.0, -0.8, 4.0, 4.0), "tavern_planks"),
			_room("captain", "Captain Quarters", _rect(0.4, -4.0, 4.0, -0.2), "tavern_planks"),
		],
		(
			_shell_walls("wt_f1", 4.0, 4.0, 3.0, 0.44, "masonry")
			+ [
				_wall(
					"wt_f1_cw", Vector2(0.4, -4.0), Vector2(0.4, -0.2), 3.0, 0.28, false, "plaster"
				),
				_wall(
					"wt_f1_cs", Vector2(0.4, -0.2), Vector2(4.0, -0.2), 3.0, 0.28, false, "plaster"
				),
				_rail("wt_f1_re", Vector2(-1.6, -3.8), Vector2(-1.6, -0.8)),
				_rail("wt_f1_rs", Vector2(-3.8, -0.8), Vector2(-1.6, -0.8)),
			]
		),
		[
			_light("wt_f1_lamp", Vector2(-0.8, 1.8), 5.5, Color(1.0, 0.80, 0.46), 0.92, "lamp"),
			_light("wt_f1_cap", Vector2(2.2, -2.0), 4.0, Color(1.0, 0.72, 0.42), 0.85, "lamp"),
		],
		[
			_prop("WatchDesk", Vector3(1.6, 3.2, -3.3), Vector3(3.2, 4.0, -2.5), "wood"),
			_prop("SignalBrazier", Vector3(-1.3, 3.2, 2.2), Vector3(-0.3, 3.7, 3.0), "ember"),
		]
	)
	plan.floors = [floor0, floor1]
	plan.portals = [
		_door("door_entry", 0, Vector2(-1.0, 4.0), Vector2(0.8, 4.0), false, true, "Tower Gate"),
		_door("door_armory", 0, Vector2(1.2, -0.2), Vector2(1.2, 1.2), false, false, "Armory Door"),
		_door("door_captain", 1, Vector2(1.4, -0.2), Vector2(2.7, -0.2), false, false, "Captain"),
		_window("wt_w0_n", 0, Vector2(-0.8, -4.0), Vector2(0.4, -4.0), Vector2(0.0, 1.0)),
		_window("wt_w0_e", 0, Vector2(4.0, 0.8), Vector2(4.0, 2.0), Vector2(-1.0, 0.0)),
		_window("wt_w0_w", 0, Vector2(-4.0, 0.8), Vector2(-4.0, 2.0), Vector2(1.0, 0.0)),
		_window("wt_w0_s", 0, Vector2(1.8, 4.0), Vector2(3.0, 4.0), Vector2(0.0, -1.0)),
		_window("wt_w1_n", 1, Vector2(-0.8, -4.0), Vector2(0.2, -4.0), Vector2(0.0, 1.0)),
		_window("wt_w1_e", 1, Vector2(4.0, 1.0), Vector2(4.0, 2.4), Vector2(-1.0, 0.0)),
		_window("wt_w1_s", 1, Vector2(-1.6, 4.0), Vector2(0.2, 4.0), Vector2(0.0, -1.0)),
		_window("wt_w1_w", 1, Vector2(-4.0, 0.8), Vector2(-4.0, 2.4), Vector2(1.0, 0.0)),
		_stair("wt_stair", 0, 1, Vector2(-2.7, -0.8), Vector2(-2.7, -3.6), 3.2),
	]
	return plan


static func _build_manor() -> BuildingPlan:
	var plan := BuildingPlan.new()
	plan.name = "two_story_manor"
	var fp := _rect(-8.0, -5.5, 8.0, 5.5)
	plan.footprint = fp
	plan.roof = _roof(6.2, 9.0, 0.70, Vector2(6.0, -4.8))
	var atrium_op := _rect(-2.6, -1.6, 2.6, 2.0)
	var stair_op := _rect(-1.4, -5.3, 1.4, -2.0)
	var floor0 := _floor(
		0,
		0.0,
		DEFAULT_FLOOR0_H,
		fp,
		[] as Array[PackedVector2Array],
		[
			_room("foyer", "Grand Foyer", _rect(-3.6, -5.5, 3.6, 5.5), "flagstone"),
			_room("study", "West Study", _rect(-8.0, -5.5, -3.6, 5.5), "tavern_planks"),
			_room("kitchen", "East Kitchen", _rect(3.6, -5.5, 8.0, 5.5), "flagstone"),
		],
		(
			_shell_walls("mn_f0", 8.0, 5.5, 3.2, 0.46, "masonry")
			+ [
				_wall(
					"mn_f0_pw", Vector2(-3.6, -5.5), Vector2(-3.6, 5.5), 3.2, 0.30, false, "plaster"
				),
				_wall(
					"mn_f0_pe", Vector2(3.6, -5.5), Vector2(3.6, 5.5), 3.2, 0.30, false, "plaster"
				),
			]
		),
		[
			_light("mn_f0_ch", Vector2(0.0, 0.8), 6.8, Color(1.0, 0.82, 0.48), 0.96, "lamp"),
			_light("mn_f0_st", Vector2(-5.8, 0.2), 5.0, Color(1.0, 0.74, 0.40), 0.86, "lamp"),
			_light("mn_f0_ht", Vector2(5.8, -4.0), 5.8, Color(1.0, 0.62, 0.26), 0.95, "hearth"),
		],
		[
			_prop("BanquetTable", Vector3(-1.4, 0.0, 0.2), Vector3(1.4, 0.82, 2.0), "wood"),
			_prop("StudyDesk", Vector3(-7.0, 0.0, -1.2), Vector3(-5.0, 0.82, 0.4), "wood"),
			_prop("KitchenHearth", Vector3(5.0, 0.0, -5.2), Vector3(7.0, 1.5, -4.5), "stone"),
			_prop("KitchenEmbers", Vector3(5.4, 0.06, -4.9), Vector3(6.6, 0.36, -4.55), "ember"),
		]
	)
	floor0["stairs"] = _stairs(Rect2(-1.4, -5.3, 2.8, 3.3), 0.0, 3.2)
	var floor1 := _floor(
		1,
		3.2,
		DEFAULT_UPPER_H,
		fp,
		[atrium_op, stair_op] as Array[PackedVector2Array],
		[
			_room("gallery", "Upper Gallery", _rect(-3.6, 2.0, 3.6, 5.5), "tavern_planks"),
			_room("library", "West Library", _rect(-8.0, -5.5, -3.6, 5.5), "tavern_planks"),
			_room("master", "Master Suite", _rect(3.6, -5.5, 8.0, 5.5), "tavern_planks"),
		],
		(
			_shell_walls("mn_f1", 8.0, 5.5, 3.0, 0.42, "plaster")
			+ [
				_wall(
					"mn_f1_pw", Vector2(-3.6, -5.5), Vector2(-3.6, 5.5), 3.0, 0.28, false, "plaster"
				),
				_wall(
					"mn_f1_pe", Vector2(3.6, -5.5), Vector2(3.6, 5.5), 3.0, 0.28, false, "plaster"
				),
				_rail("mn_f1_rs", Vector2(-2.6, 2.0), Vector2(2.6, 2.0)),
				_rail("mn_f1_rn", Vector2(-2.6, -1.6), Vector2(2.6, -1.6)),
				_rail("mn_f1_rw", Vector2(-2.6, -1.6), Vector2(-2.6, 2.0)),
				_rail("mn_f1_re", Vector2(2.6, -1.6), Vector2(2.6, 2.0)),
			]
		),
		[
			_light("mn_f1_gal", Vector2(0.0, 3.8), 5.6, Color(1.0, 0.80, 0.46), 0.90, "lamp"),
			_light("mn_f1_lib", Vector2(-5.8, 1.0), 5.0, Color(1.0, 0.74, 0.42), 0.86, "lamp"),
			_light("mn_f1_suite", Vector2(5.8, 1.2), 5.0, Color(1.0, 0.70, 0.46), 0.88, "lamp"),
		],
		[
			_prop("MasterBed", Vector3(5.2, 3.2, 1.8), Vector3(7.4, 3.9, 3.8), "wood"),
			_prop("Bookcase", Vector3(-7.6, 3.2, -3.5), Vector3(-6.9, 5.2, 1.5), "wood"),
		]
	)
	plan.floors = [floor0, floor1]
	plan.portals = [
		_door("door_front", 0, Vector2(-1.1, 5.5), Vector2(1.1, 5.5), false, true, "Front Entry"),
		_door("door_garden", 0, Vector2(5.0, -5.5), Vector2(6.5, -5.5), false, true, "Garden Door"),
		_door("door_study", 0, Vector2(-3.6, 1.6), Vector2(-3.6, 3.0), false, false, "Study Door"),
		_door("door_kitchen", 0, Vector2(3.6, 1.6), Vector2(3.6, 3.0), false, false, "Kitchen"),
		_door("door_library", 1, Vector2(-3.6, 2.4), Vector2(-3.6, 3.8), false, false, "Library"),
		_door("door_master", 1, Vector2(3.6, 2.4), Vector2(3.6, 3.8), false, false, "Master Suite"),
		_window("mn_w0_sw", 0, Vector2(-6.6, 5.5), Vector2(-4.8, 5.5), Vector2(0.0, -1.0)),
		_window("mn_w0_se", 0, Vector2(4.8, 5.5), Vector2(6.6, 5.5), Vector2(0.0, -1.0)),
		_window("mn_w0_w", 0, Vector2(-8.0, -1.0), Vector2(-8.0, 1.0), Vector2(1.0, 0.0)),
		_window("mn_w0_e", 0, Vector2(8.0, -1.0), Vector2(8.0, 1.0), Vector2(-1.0, 0.0)),
		_window("mn_w0_nw", 0, Vector2(-6.4, -5.5), Vector2(-4.8, -5.5), Vector2(0.0, 1.0)),
		_window("mn_w0_ne", 0, Vector2(2.0, -5.5), Vector2(3.2, -5.5), Vector2(0.0, 1.0)),
		_window("mn_w1_sw", 1, Vector2(-6.6, 5.5), Vector2(-4.8, 5.5), Vector2(0.0, -1.0)),
		_window("mn_w1_sc", 1, Vector2(-1.0, 5.5), Vector2(1.0, 5.5), Vector2(0.0, -1.0)),
		_window("mn_w1_se", 1, Vector2(4.8, 5.5), Vector2(6.6, 5.5), Vector2(0.0, -1.0)),
		_window("mn_w1_w", 1, Vector2(-8.0, -1.0), Vector2(-8.0, 1.0), Vector2(1.0, 0.0)),
		_window("mn_w1_e", 1, Vector2(8.0, -1.0), Vector2(8.0, 1.0), Vector2(-1.0, 0.0)),
		_window("mn_w1_nw", 1, Vector2(-6.4, -5.5), Vector2(-4.8, -5.5), Vector2(0.0, 1.0)),
		_stair("mn_stair", 0, 1, Vector2(0.0, -2.0), Vector2(0.0, -5.1), 3.2),
	]
	return plan


static func _build_generated_plan(
	label: String, width: float, depth: float, stories: int
) -> BuildingPlan:
	var plan := BuildingPlan.new()
	plan.name = label
	var hw := width * 0.5
	var hd := depth * 0.5
	var fp := _rect(-hw, -hd, hw, hd)
	plan.footprint = fp
	var top_y := 0.0
	var portals: Array[Dictionary] = []
	var floors: Array[Dictionary] = []
	var st_rect := Rect2(-hw + 0.25, -hd + 0.25, minf(2.2, width * 0.28), minf(3.0, depth * 0.42))
	var st_op := _rect(st_rect.position.x, st_rect.position.y, st_rect.end.x, st_rect.end.y)
	var has_split := width >= 7.5
	var split_x := hw * 0.35

	for fi in stories:
		var ch := DEFAULT_FLOOR0_H if fi == 0 else DEFAULT_UPPER_H
		var fy := top_y
		top_y += ch
		var style := "masonry" if fi == 0 else "plaster"
		var walls := _shell_walls("f%d" % fi, hw, hd, ch, 0.44 if fi == 0 else 0.38, style)
		var rooms: Array[Dictionary] = []
		if has_split:
			walls.append(
				_wall(
					"f%d_p" % fi,
					Vector2(split_x, -hd),
					Vector2(split_x, hd),
					ch,
					0.28,
					false,
					"plaster"
				)
			)
			rooms.append(
				_room("f%d_m" % fi, "Main Room", _rect(-hw, -hd, split_x, hd), "tavern_planks")
			)
			var side_surf := "flagstone" if fi == 0 else "tavern_planks"
			rooms.append(_room("f%d_s" % fi, "Side Room", _rect(split_x, -hd, hw, hd), side_surf))
			var dh := minf(0.65, depth * 0.14)
			portals.append(
				_door(
					"door_f%d_room" % fi,
					fi,
					Vector2(split_x, -dh),
					Vector2(split_x, dh),
					false,
					false,
					"Room Door"
				)
			)
		else:
			rooms.append(_room("f%d_h" % fi, "Hall", fp.duplicate(), "tavern_planks"))

		var openings: Array[PackedVector2Array] = []
		if fi > 0:
			openings.append(st_op.duplicate())
			walls.append(
				_rail("f%d_re" % fi, Vector2(st_rect.end.x, st_rect.position.y), st_rect.end)
			)
			walls.append(
				_rail("f%d_rs" % fi, Vector2(st_rect.position.x, st_rect.end.y), st_rect.end)
			)
		if fi == 0:
			var dw := minf(0.85, width * 0.15)
			portals.append(
				_door("door_front", 0, Vector2(-dw, hd), Vector2(dw, hd), false, true, "Front Door")
			)
		if fi < stories - 1:
			var scx := st_rect.get_center().x
			portals.append(
				_stair(
					"stair_f%d" % fi,
					fi,
					fi + 1,
					Vector2(scx, st_rect.end.y),
					Vector2(scx, st_rect.position.y + 0.2),
					ch
				)
			)
		var ww := minf(0.75, minf(width, depth) * 0.14)
		portals.append(
			_window("win_f%d_w" % fi, fi, Vector2(-hw, -ww), Vector2(-hw, ww), Vector2(1.0, 0.0))
		)
		portals.append(
			_window("win_f%d_e" % fi, fi, Vector2(hw, -ww), Vector2(hw, ww), Vector2(-1.0, 0.0))
		)
		if fi > 0:
			portals.append(
				_window("win_f%d_s" % fi, fi, Vector2(-ww, hd), Vector2(ww, hd), Vector2(0.0, -1.0))
			)

		var lights: Array[Dictionary] = [
			_light(
				"f%d_l0" % fi,
				Vector2(-hw * 0.15, hd * 0.2),
				maxf(4.8, minf(width, depth) * 0.65),
				Color(1.0, 0.78, 0.42),
				0.92,
				"lamp"
			)
		]
		if has_split:
			lights.append(
				_light(
					"f%d_l1" % fi,
					Vector2((split_x + hw) * 0.5, 0.0),
					4.2,
					Color(1.0, 0.72, 0.38),
					0.84,
					"torch"
				)
			)
		var f_dict := _floor(fi, fy, ch, fp, openings, rooms, walls, lights, [])
		if fi < stories - 1:
			f_dict["stairs"] = _stairs(st_rect, fy, fy + ch)
		floors.append(f_dict)

	plan.floors = floors
	plan.portals = portals
	plan.roof = _roof(
		top_y, top_y + clampf(depth * 0.24, 1.6, 3.2), 0.60, Vector2(hw * 0.45, -hd + 0.6)
	)
	return plan


# =============================================================================
# COMPACT BUILDER HELPERS
# =============================================================================


static func _clean_door_states(raw: Dictionary) -> Dictionary:
	var out := {}
	for key: Variant in raw:
		if key is String and not String(key).is_empty() and raw[key] is Dictionary:
			var vd := raw[key] as Dictionary
			out[String(key)] = {
				"open": bool(vd.get("open", false)),
				"locked": bool(vd.get("locked", false)),
			}
	return out


static func _rect(x0: float, z0: float, x1: float, z1: float) -> PackedVector2Array:
	return PackedVector2Array([Vector2(x0, z0), Vector2(x1, z0), Vector2(x1, z1), Vector2(x0, z1)])


static func _roof(base_y: float, ridge_y: float, overhang: float, chimney: Vector2) -> Dictionary:
	return {
		"base_y": base_y,
		"ridge_y": ridge_y,
		"overhang": overhang,
		"axis": "x",
		"chimney": chimney,
	}


static func _floor(
	idx: int,
	fy: float,
	ch: float,
	fp: PackedVector2Array,
	openings: Array[PackedVector2Array],
	rooms: Array,
	walls: Array,
	lights: Array,
	props: Array
) -> Dictionary:
	var d := {
		"index": idx,
		"floor_y": fy,
		"ceiling_h": ch,
		"slab_thickness": BuildingPlan.DEFAULT_SLAB_THICKNESS,
		"slab_outline": fp.duplicate(),
		"slab_openings": openings,
		"rooms": rooms,
		"walls": walls,
		"lights": lights,
	}
	if not props.is_empty():
		d["props"] = props
	return d


static func _shell_walls(
	prefix: String, hw: float, hd: float, h: float, thick: float, style: String
) -> Array[Dictionary]:
	return [
		_wall(prefix + "_n", Vector2(-hw, -hd), Vector2(hw, -hd), h, thick, true, style),
		_wall(prefix + "_e", Vector2(hw, -hd), Vector2(hw, hd), h, thick, true, style),
		_wall(prefix + "_s", Vector2(hw, hd), Vector2(-hw, hd), h, thick, true, style),
		_wall(prefix + "_w", Vector2(-hw, hd), Vector2(-hw, -hd), h, thick, true, style),
	]


static func _room(
	id: String, rname: String, outline: PackedVector2Array, surf: String
) -> Dictionary:
	return {"id": id, "name": rname, "outline": outline, "surface": surf, "interior": true}


static func _wall(
	id: String,
	a: Vector2,
	b: Vector2,
	height: float,
	thickness: float,
	exterior: bool,
	style: String,
	blocks_sight := true
) -> Dictionary:
	return {
		"id": id,
		"a": a,
		"b": b,
		"height": height,
		"thickness": thickness,
		"exterior": exterior,
		"style": style,
		"blocks_sight": blocks_sight,
	}


static func _rail(id: String, a: Vector2, b: Vector2) -> Dictionary:
	return _wall(id, a, b, 1.0, 0.14, false, "balustrade", false)


static func _light(
	id: String, xz: Vector2, radius: float, color: Color, strength: float, kind: String
) -> Dictionary:
	return {
		"id": id,
		"xz": xz,
		"radius": radius,
		"color": color,
		"strength": strength,
		"kind": kind,
	}


static func _prop(pname: String, bmin: Vector3, bmax: Vector3, mat: String) -> Dictionary:
	return {"name": pname, "min": bmin, "max": bmax, "mat": mat}


static func _stairs(rect: Rect2, from_y: float, to_y: float) -> Dictionary:
	return {"rect": rect, "from_y": from_y, "to_y": to_y, "direction": Vector2(0.0, -1.0)}


static func _door(
	id: String, floor_idx: int, a: Vector2, b: Vector2, is_open: bool, exterior: bool, label: String
) -> Dictionary:
	return {
		"id": id,
		"kind": BuildingPlan.PORTAL_DOOR,
		"floor": floor_idx,
		"to_floor": floor_idx,
		"a": a,
		"b": b,
		"sill_y": 0.0,
		"head_y": 2.2,
		"open": is_open,
		"locked": false,
		"exterior": exterior,
		"inward": Vector2.ZERO,
		"label": label,
	}


static func _window(
	id: String, floor_idx: int, a: Vector2, b: Vector2, inward: Vector2
) -> Dictionary:
	return {
		"id": id,
		"kind": BuildingPlan.PORTAL_WINDOW,
		"floor": floor_idx,
		"to_floor": floor_idx,
		"a": a,
		"b": b,
		"sill_y": 1.0,
		"head_y": 2.35,
		"open": true,
		"locked": false,
		"exterior": true,
		"inward": inward,
		"label": id,
	}


static func _stair(
	id: String, from_floor: int, to_floor: int, a: Vector2, b: Vector2, head_y: float
) -> Dictionary:
	return {
		"id": id,
		"kind": BuildingPlan.PORTAL_STAIR,
		"floor": from_floor,
		"to_floor": to_floor,
		"a": a,
		"b": b,
		"sill_y": 0.0,
		"head_y": head_y,
		"open": true,
		"locked": false,
		"exterior": false,
		"inward": Vector2(0.0, -1.0),
		"label": "Stairwell",
	}
