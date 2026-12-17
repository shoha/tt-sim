class_name MapLightIO
extends RefCounted

## The light sources of a map (docs/systems/lights.md): the record, its presets per kind, and the
## `lights.json` entry of `map.ttmap`, written and read for MapDocumentIO (which owns the archive,
## the byte caps and the warning log; this class owns the entry's shape and validation), as
## MapRoomIO does for the enclosed floor.
##
## A record (MapDocument.lights holds them, in the order they were placed) is
##   {"id": int, "kind": one of PRESETS, "at": Vector2 (map XZ), "height": float (m over the
##    ground or floor under it), "radius": float (m), "color": Color, "strength": float (0..1)}
## and the entry is
##   lights.json  {"version": 1, "lights": [{"id", "kind", "at": [x, z], "height", "radius",
##                 "color": [r, g, b], "strength"}, ...]}
##
## The kind sets what a source looks like and how its pool falls (LightPoolField.KINDS): a torch
## is small and warm and stands on or by a wall, a lamp medium and round, a hearth large and
## breathing, a daylight shaft a firm pale patch. A new light takes its kind's preset whole; the
## author changes where it stands and how far it reaches, within the kind's RADIUS bounds.
##
## A map without lights writes no entry. The list is read whole: any problem (a field missing or
## out of range, an id repeated, a point off the map, a cap passed) drops the entry with a
## warning, and the writer refuses a document whose list breaks a rule (problem()). The same reader
## checks a live "lights" edit (LiveEditReader).

const ENTRY := "lights.json"
const VERSION := 1
const MAX_LIGHTS := 128
const MAX_ID := 65535
## The tallest a source may stand over the ground under it (m).
const MAX_HEIGHT_M := 10.0
## Each kind's preset: the values the drawn-room studies lit their rooms with (a torch by a door
## at 5 m, a hearth at 6.2 m and 0.95, a shaft at 3.8 m), and the height its stand-in mark holds
## its light at.
const PRESETS := {
	"torch":
	{"radius": 5.0, "color": Color(1.0, 0.70, 0.34), "strength": 1.0, "height": 1.35},
	"lamp":
	{"radius": 5.0, "color": Color(1.0, 0.78, 0.45), "strength": 1.0, "height": 1.6},
	"hearth":
	{"radius": 6.2, "color": Color(1.0, 0.50, 0.19), "strength": 0.95, "height": 0.0},
	"shaft":
	{"radius": 3.8, "color": Color(0.70, 0.83, 1.0), "strength": 0.95, "height": 0.0},
}
## The kinds in the order the tool's pane shows them.
const KINDS: Array[String] = ["torch", "lamp", "hearth", "shaft"]
## The radius each kind may take (m): a torch never floods a hall, a hearth never shrinks to a
## candle.
const RADIUS := {
	"torch": Vector2(2.0, 8.0),
	"lamp": Vector2(2.0, 9.0),
	"hearth": Vector2(3.0, 10.0),
	"shaft": Vector2(1.5, 7.0),
}


## A new record of `kind` at map point `at` with id `id`: the kind's preset whole.
static func record(id: int, kind: String, at: Vector2) -> Dictionary:
	var p: Dictionary = PRESETS.get(kind, PRESETS["torch"])
	return {
		"id": id,
		"kind": kind if PRESETS.has(kind) else "torch",
		"at": at,
		"height": float(p["height"]),
		"radius": float(p["radius"]),
		"color": p["color"],
		"strength": float(p["strength"]),
	}


## `radius` clamped to `kind`'s bounds (RADIUS). Pure.
static func clamp_radius(kind: String, radius: float) -> float:
	var span: Vector2 = RADIUS.get(kind, RADIUS["torch"])
	return clampf(radius, span.x, span.y)


## The smallest id 1..MAX_ID that no record of `lights` holds, or -1 when every id is taken.
static func free_id(lights: Array[Dictionary]) -> int:
	var taken := {}
	for l in lights:
		taken[int(l["id"])] = true
	for id in range(1, MAX_ID + 1):
		if not taken.has(id):
			return id
	return -1


## The index of the record with id `id` in `lights`, or -1.
static func index_of(lights: Array[Dictionary], id: int) -> int:
	for i in lights.size():
		if int(lights[i]["id"]) == id:
			return i
	return -1


## The record as LightPoolField.set_light takes it: {position (map XZ), radius, color, strength,
## kind}.
static func pool_of(l: Dictionary) -> Dictionary:
	return {
		"position": l["at"],
		"radius": l["radius"],
		"color": l["color"],
		"strength": l["strength"],
		"kind": l["kind"],
	}


## Adds lights.json for `doc` to `entries` (nothing when it has no lights). Assumes problem(doc)
## is "".
static func serialize(doc: MapDocument, entries: Dictionary) -> void:
	if doc.lights.is_empty():
		return
	entries[ENTRY] = JSON.stringify(list_json(doc.lights), "", false, true).to_utf8_buffer()


## The first rule `doc`'s lights break, or "".
static func problem(doc: MapDocument) -> String:
	if doc.lights.is_empty():
		return ""
	var read: Variant = list_from(list_json(doc.lights), doc.extent_m())
	return read if read is String else ""


## Fills doc.lights from `blobs` (entry name -> bytes, already within their caps) with
## MapDocumentIO's warning log. Never raises.
static func parse(blobs: Dictionary, doc: MapDocument, warn_log: MapDocumentIO._WarningLog) -> void:
	if not blobs.has(ENTRY):
		return
	var data: Variant = MapDocumentIO._json(blobs[ENTRY], ENTRY, warn_log)
	if data == null:
		return
	var read: Variant = list_from(data, doc.extent_m())
	if read is String:
		warn_log.add("%s: %s; the lights are ignored" % [ENTRY, read])
		return
	doc.lights = read


## The list's JSON form, as the document stores it and a live lights edit carries it.
static func list_json(lights: Array[Dictionary]) -> Dictionary:
	var out: Array = []
	for l in lights:
		var at: Vector2 = l["at"]
		var c: Color = l["color"]
		out.append(
			{
				"id": l["id"],
				"kind": l["kind"],
				"at": [at.x, at.y],
				"height": l["height"],
				"radius": l["radius"],
				"color": [c.r, c.g, c.b],
				"strength": l["strength"],
			}
		)
	return {"version": VERSION, "lights": out}


## The records from untrusted `value` (list_json()'s form) on a map of `extent` meters, or a
## String saying why they were refused.
static func list_from(value: Variant, extent: Vector2) -> Variant:
	if not value is Dictionary:
		return "not an object"
	var d: Dictionary = value
	if MapDocumentIO._integer(d.get("version"), 0, 1000000) != VERSION:
		return "not a version %d lights object" % VERSION
	var items: Variant = d.get("lights", [])
	if not items is Array or (items as Array).size() > MAX_LIGHTS:
		return "lights is not a list of at most %d" % MAX_LIGHTS
	var out: Array[Dictionary] = []
	var seen := {}
	for item: Variant in items:
		var l: Variant = _light_from(item, extent, seen)
		if l is String:
			return "a light: " + l
		out.append(l)
	return out


static func _light_from(value: Variant, extent: Vector2, seen: Dictionary) -> Variant:
	if not value is Dictionary:
		return "not an object"
	var d: Dictionary = value
	var id: Variant = MapDocumentIO._integer(d.get("id"), 1, MAX_ID)
	if id == null or seen.has(id):
		return "the id is outside 1..%d or used twice" % MAX_ID
	seen[id] = true
	var kind: Variant = d.get("kind")
	if not kind is String or not PRESETS.has(kind):
		return "the kind is not one of %s" % str(KINDS)
	var at: Variant = d.get("at")
	if not at is Array or (at as Array).size() != 2:
		return "the point is not [x, z]"
	var x: Variant = MapDocumentIO._number(at[0])
	var z: Variant = MapDocumentIO._number(at[1])
	var half := extent * 0.5 + Vector2.ONE * MapWaterIO.EXTENT_TOLERANCE_M
	if x == null or z == null or absf(x) > half.x or absf(z) > half.y:
		return "the point is not a number or is off the map"
	var height: Variant = MapDocumentIO._number(d.get("height"))
	if height == null or height < 0.0 or height > MAX_HEIGHT_M:
		return "the height is outside 0..%s m" % MAX_HEIGHT_M
	var radius: Variant = MapDocumentIO._number(d.get("radius"))
	var span: Vector2 = RADIUS[kind]
	if radius == null or radius < span.x or radius > span.y:
		return "a %s's radius is outside %s..%s m" % [kind, span.x, span.y]
	var strength: Variant = MapDocumentIO._number(d.get("strength"))
	if strength == null or strength < 0.0 or strength > 1.0:
		return "the strength is outside 0..1"
	var c: Variant = d.get("color")
	if not c is Array or (c as Array).size() != 3:
		return "the colour is not [r, g, b]"
	var rgb: Array[float] = []
	for v: Variant in c:
		var n: Variant = MapDocumentIO._number(v)
		if n == null or n < 0.0 or n > 1.0:
			return "a colour channel is outside 0..1"
		rgb.append(n)
	return {
		"id": id,
		"kind": kind,
		"at": Vector2(x, z),
		"height": height,
		"radius": radius,
		"color": Color(rgb[0], rgb[1], rgb[2]),
		"strength": strength,
	}
