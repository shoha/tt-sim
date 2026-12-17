class_name MapRoomIO
extends RefCounted

## The rooms entry of `map.ttmap`, written and read for MapDocumentIO (which owns the archive,
## the byte caps and the warning log; this class owns the entry's shape and validation), in the
## way MapWallIO does for walls. Summary: docs/systems/rooms.md.
##
##   rooms.json   {"version": 1, "floor": {"base_y", "ceiling_m"}, "rooms": [room, ...],
##                 "corridors": [corridor, ...], "rock": [[tile, id], ...],
##                 "cut": [[tile, id], ...]}
##                room: {"id", "outline": [[x, z], ...], "surface", "wall", "height",
##                       "openings": [{"at": [x, z], "width", "height", "target"}]}
##                corridor: {"id", "points": [[x, z], ...], "width", "surface", "wall", "height"}
##
## A map without a floor writes no entry and reads back with MapDocument.rooms null. The plan is
## one record, read whole: any problem (a field missing or out of range, an id repeated, a point
## off the map, a cap passed) drops the entry with a warning, and the writer refuses a document
## whose plan breaks a rule (problem()). The same reader checks a live "rooms" edit
## (LiveEditReader). Older builds read only their own KNOWN_ENTRIES and load the map without it.

const ENTRY := "rooms.json"
const VERSION := 1
const MAX_ROOMS := 64
const MAX_CORRIDORS := 64
## Corners of one outline, or points of one corridor line.
const MAX_POINTS := 64
const MAX_OPENINGS := 16
## Largest record id.
const MAX_ID := 65535
## The floor's base, either way of 0 (m).
const MAX_BASE_M := 1000.0
## A ceiling, wall height or doorway height (m).
const HEIGHT_RANGE := Vector2(0.5, 20.0)
## A corridor's or doorway's width (m).
const WIDTH_RANGE := Vector2(0.3, 20.0)
## Most raster ids in each table (tiles of the largest derive grid, with room to spare).
const MAX_TILES := 4096
const MAX_TEXT := 64
## TerraDoc.MAX_ID, by value: naming TerraDoc would put the terraform scripts on the start-up
## script graph (docs/systems/lazy_loading.md).
const MAX_PRIM_ID := 0x7FFFFFFF


## Adds rooms.json for `doc` to `entries` (nothing when it has no floor). Assumes problem(doc) is
## "".
static func serialize(doc: MapDocument, entries: Dictionary) -> void:
	if doc.rooms == null:
		return
	entries[ENTRY] = JSON.stringify(plan_json(doc.rooms), "", false, true).to_utf8_buffer()


## The first rule `doc`'s plan breaks, or "".
static func problem(doc: MapDocument) -> String:
	if doc.rooms == null:
		return ""
	var read: Variant = plan_from(plan_json(doc.rooms), doc.extent_m())
	return read if read is String else ""


## Fills doc.rooms from `blobs` (entry name -> bytes, already within their caps) with
## MapDocumentIO's warning log. Never raises.
static func parse(blobs: Dictionary, doc: MapDocument, warn_log: MapDocumentIO._WarningLog) -> void:
	if not blobs.has(ENTRY):
		return
	var data: Variant = MapDocumentIO._json(blobs[ENTRY], ENTRY, warn_log)
	if data == null:
		return
	var read: Variant = plan_from(data, doc.extent_m())
	if read is String:
		warn_log.add("%s: %s; the floor is ignored" % [ENTRY, read])
		return
	doc.rooms = read


## The plan's JSON form, as the document stores it and a live rooms edit carries it.
static func plan_json(plan: RoomPlan) -> Dictionary:
	var rooms: Array = []
	for r in plan.rooms:
		var openings: Array = []
		for o: Dictionary in r["openings"]:
			var at: Vector2 = o["at_xz"]
			openings.append(
				{
					"at": [at.x, at.y],
					"width": o["width"],
					"height": o["height"],
					"target": o["target"],
				}
			)
		rooms.append(
			{
				"id": r["id"],
				"outline": _points_json(r["outline"]),
				"surface": r["surface"],
				"wall": r["wall"],
				"height": r["height"],
				"openings": openings,
			}
		)
	var corridors: Array = []
	for c in plan.corridors:
		corridors.append(
			{
				"id": c["id"],
				"points": _points_json(c["points"]),
				"width": c["width"],
				"surface": c["surface"],
				"wall": c["wall"],
				"height": c["height"],
			}
		)
	return {
		"version": VERSION,
		"floor": {"base_y": plan.base_y, "ceiling_m": plan.ceiling_m},
		"rooms": rooms,
		"corridors": corridors,
		"rock": _ids_json(plan.rock_ids),
		"cut": _ids_json(plan.cut_ids),
		"floor_paint": _ids_json(plan.floor_ids),
	}


## A RoomPlan from untrusted `value` (plan_json()'s form) on a map of `extent` meters, its board
## the map's rect, or a String saying why it was refused.
static func plan_from(value: Variant, extent: Vector2) -> Variant:
	if not value is Dictionary:
		return "not an object"
	var d: Dictionary = value
	if MapDocumentIO._integer(d.get("version"), 0, 1000000) != VERSION:
		return "not a version %d rooms object" % VERSION
	var plan := RoomPlan.new()
	plan.board = Rect2(-extent * 0.5, extent)
	var floor_value: Variant = d.get("floor")
	if not floor_value is Dictionary:
		return "no floor"
	var base: Variant = MapDocumentIO._number(floor_value.get("base_y"))
	var ceiling: Variant = MapDocumentIO._number(floor_value.get("ceiling_m"))
	if base == null or absf(base) > MAX_BASE_M:
		return "the floor's base is not a number within %s m" % MAX_BASE_M
	if ceiling == null or not _in(ceiling, HEIGHT_RANGE):
		return "the ceiling is outside %s..%s m" % [HEIGHT_RANGE.x, HEIGHT_RANGE.y]
	plan.base_y = base
	plan.ceiling_m = ceiling
	var seen := {}
	var rooms: Variant = d.get("rooms", [])
	var corridors: Variant = d.get("corridors", [])
	if not rooms is Array or (rooms as Array).size() > MAX_ROOMS:
		return "rooms is not a list of at most %d" % MAX_ROOMS
	if not corridors is Array or (corridors as Array).size() > MAX_CORRIDORS:
		return "corridors is not a list of at most %d" % MAX_CORRIDORS
	for item: Variant in rooms:
		var r: Variant = _room_from(item, extent, seen)
		if r is String:
			return "a room: " + r
		plan.rooms.append(r)
	for item: Variant in corridors:
		var c: Variant = _corridor_from(item, extent, seen)
		if c is String:
			return "a corridor: " + c
		plan.corridors.append(c)
	for key in ["rock", "cut", "floor_paint"]:
		var ids: Variant = _ids_from(d.get(key, []))
		if ids is String:
			return "%s: %s" % [key, ids]
		if key == "rock":
			plan.rock_ids = ids
		elif key == "cut":
			plan.cut_ids = ids
		else:
			plan.floor_ids = ids
	return plan


static func _room_from(value: Variant, extent: Vector2, seen: Dictionary) -> Variant:
	if not value is Dictionary:
		return "not an object"
	var d: Dictionary = value
	var common: Variant = _common(d, seen)
	if common is String:
		return common
	var outline: Variant = _points(d.get("outline"), extent)
	if outline is String:
		return outline
	if (outline as PackedVector2Array).size() < 3:
		return "an outline needs three corners"
	if absf(RoomPlan.area(outline)) < 0.25:
		return "an outline encloses no floor"
	var openings: Variant = d.get("openings", [])
	if not openings is Array or (openings as Array).size() > MAX_OPENINGS:
		return "openings is not a list of at most %d" % MAX_OPENINGS
	var out: Dictionary = common
	out["outline"] = outline
	out["openings"] = []
	for o: Variant in openings:
		if not o is Dictionary:
			return "an opening is not an object"
		var at: Variant = _points([o.get("at")], extent)
		var width: Variant = MapDocumentIO._number(o.get("width"))
		var height: Variant = MapDocumentIO._number(o.get("height"))
		var target: Variant = o.get("target", "")
		if at is String:
			return "an opening's point: " + at
		if width == null or not _in(width, WIDTH_RANGE):
			return "an opening's width is out of range"
		if height == null or not _in(height, HEIGHT_RANGE):
			return "an opening's height is out of range"
		if not target is String or (target as String).length() > MAX_TEXT:
			return "an opening's target is not a short string"
		out["openings"].append(
			{"at_xz": (at as PackedVector2Array)[0], "width": width, "height": height, "target": target}
		)
	return out


static func _corridor_from(value: Variant, extent: Vector2, seen: Dictionary) -> Variant:
	if not value is Dictionary:
		return "not an object"
	var d: Dictionary = value
	var common: Variant = _common(d, seen)
	if common is String:
		return common
	var points: Variant = _points(d.get("points"), extent)
	if points is String:
		return points
	var line: PackedVector2Array = points
	if line.size() < 2:
		return "a corridor needs two points"
	for i in line.size() - 1:
		if line[i].distance_to(line[i + 1]) < 0.1:
			return "a corridor's segment is shorter than 0.1 m"
	var width: Variant = MapDocumentIO._number(d.get("width"))
	if width == null or not _in(width, WIDTH_RANGE):
		return "the width is outside %s..%s m" % [WIDTH_RANGE.x, WIDTH_RANGE.y]
	var out: Dictionary = common
	out["points"] = line
	out["width"] = width
	return out


## The fields rooms and corridors share: {"id", "surface", "wall", "height"}, or why not. The id
## must not be in `seen` (one id space), and goes into it.
static func _common(d: Dictionary, seen: Dictionary) -> Variant:
	var id: Variant = MapDocumentIO._integer(d.get("id"), 1, MAX_ID)
	if id == null or seen.has(id):
		return "the id is outside 1..%d or used twice" % MAX_ID
	seen[id] = true
	var surface: Variant = d.get("surface")
	if not surface is String or (surface as String).length() > MAX_TEXT:
		return "the surface is not a short string"
	var wall: Variant = d.get("wall")
	if not wall is String or not RoomPlan.WALLS.has(wall):
		return "the wall is not one of %s" % str(RoomPlan.WALLS)
	var height: Variant = MapDocumentIO._number(d.get("height"))
	if height == null or not _in(height, HEIGHT_RANGE):
		return "the height is outside %s..%s m" % [HEIGHT_RANGE.x, HEIGHT_RANGE.y]
	return {"id": id, "surface": surface, "wall": wall, "height": height}


## A point list ([[x, z], ...], at most MAX_POINTS, every point on the map), or why not.
static func _points(value: Variant, extent: Vector2) -> Variant:
	if not value is Array or (value as Array).size() > MAX_POINTS:
		return "not a list of at most %d points" % MAX_POINTS
	var half := extent * 0.5 + Vector2.ONE * MapWaterIO.EXTENT_TOLERANCE_M
	var out := PackedVector2Array()
	for p: Variant in value:
		if not p is Array or (p as Array).size() != 2:
			return "a point is not [x, z]"
		var x: Variant = MapDocumentIO._number(p[0])
		var z: Variant = MapDocumentIO._number(p[1])
		if x == null or z == null or absf(x) > half.x or absf(z) > half.y:
			return "a point is not a number or is off the map"
		out.append(Vector2(x, z))
	return out


## A raster id table ([[tile, id], ...]), or why not.
static func _ids_from(value: Variant) -> Variant:
	if not value is Array or (value as Array).size() > MAX_TILES:
		return "not a list of at most %d pairs" % MAX_TILES
	var out: Dictionary[int, int] = {}
	for pair: Variant in value:
		if not pair is Array or (pair as Array).size() != 2:
			return "a pair is not [tile, id]"
		var tile: Variant = MapDocumentIO._integer(pair[0], 0, MAX_TILES - 1)
		var id: Variant = MapDocumentIO._integer(pair[1], 1, MAX_PRIM_ID)
		if tile == null or id == null or out.has(tile):
			return "a tile or id is out of range, or a tile is listed twice"
		out[tile] = id
	return out


static func _points_json(points: PackedVector2Array) -> Array:
	var out: Array = []
	for p in points:
		out.append([p.x, p.y])
	return out


static func _ids_json(ids: Dictionary[int, int]) -> Array:
	var keys := ids.keys()
	keys.sort()
	var out: Array = []
	for t: int in keys:
		out.append([t, ids[t]])
	return out


static func _in(value: float, span: Vector2) -> bool:
	return value >= span.x and value <= span.y
