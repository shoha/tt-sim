class_name MapCaveIO
extends RefCounted

## Cave mouth & overhang records of a map (`MapDocument.caves`), stored in `caves.json` inside
## `map.ttmap`. Each cave pairs with a `TerraCore.HOLE` (kind 20) primitive in `TerraDoc` and is
## rendered by `CaveView` via `CaveOverhangCollar`.
##
## Record shape:
##   {"id": int, "hole_id": int, "center": Vector2, "yaw": float, "width": float, "depth": float,
##    "floor_y": float, "arch_height": float, "roof_y": float}

const ENTRY := "caves.json"
const VERSION := 1
const MAX_CAVES := 32
const MAX_ID := 65535
const MIN_WIDTH_M := 2.0
const MAX_WIDTH_M := 12.0
const MIN_DEPTH_M := 3.0
const MAX_DEPTH_M := 16.0
const MIN_ARCH_M := 1.8
const MAX_ARCH_M := 6.0


## Creates a normalized cave record.
static func record(
	id: int,
	hole_id: int,
	center: Vector2,
	yaw: float = 0.0,
	width: float = 4.6,
	depth: float = 6.4,
	floor_y: float = 0.0,
	arch_height: float = 2.9,
	roof_y: float = 4.3
) -> Dictionary:
	return {
		"id": id,
		"hole_id": hole_id,
		"center": center,
		"yaw": wrapf(yaw, -PI, PI),
		"width": clampf(width, MIN_WIDTH_M, MAX_WIDTH_M),
		"depth": clampf(depth, MIN_DEPTH_M, MAX_DEPTH_M),
		"floor_y": floor_y,
		"arch_height": clampf(arch_height, MIN_ARCH_M, MAX_ARCH_M),
		"roof_y": roof_y,
	}


## Converts a cave record to the spec Dictionary accepted by `CaveOverhangCollar`.
static func collar_spec(cave: Dictionary) -> Dictionary:
	return (
		CaveOverhangCollar
		. merged_spec(
			{
				"center": cave["center"],
				"yaw": float(cave.get("yaw", 0.0)),
				"width": float(cave["width"]),
				"depth": float(cave["depth"]),
				"floor_y": float(cave["floor_y"]),
				"arch_height": float(cave["arch_height"]),
				"roof_y": float(cave["roof_y"]),
			}
		)
	)


## Smallest free id in 1..MAX_ID, or -1 if full.
static func free_id(caves: Array[Dictionary]) -> int:
	var taken := {}
	for c in caves:
		taken[int(c["id"])] = true
	for id in range(1, MAX_ID + 1):
		if not taken.has(id):
			return id
	return -1


## Index of cave `id` in `caves`, or -1.
static func index_of(caves: Array[Dictionary], id: int) -> int:
	for i in caves.size():
		if int(caves[i]["id"]) == id:
			return i
	return -1


## Adds `caves.json` to `entries` when `doc.caves` is non-empty.
static func serialize(doc: MapDocument, entries: Dictionary) -> void:
	if doc.caves.is_empty():
		return
	entries[ENTRY] = JSON.stringify(list_json(doc.caves), "", false, true).to_utf8_buffer()


## First validation problem in `doc.caves`, or "".
static func problem(doc: MapDocument) -> String:
	if doc.caves.is_empty():
		return ""
	var read: Variant = list_from(list_json(doc.caves), doc.extent_m())
	return read if read is String else ""


## Parses `caves.json` into `doc.caves` with untrusted-input checks.
static func parse(blobs: Dictionary, doc: MapDocument, warn_log: MapDocumentIO._WarningLog) -> void:
	if not blobs.has(ENTRY):
		return
	var data: Variant = MapDocumentIO._json(blobs[ENTRY], ENTRY, warn_log)
	if data == null:
		return
	var read: Variant = list_from(data, doc.extent_m())
	if read is String:
		warn_log.add("%s: %s; the caves are ignored" % [ENTRY, read])
		return
	doc.caves = read


## Serializes `caves` to plain JSON-ready Dictionary.
static func list_json(caves: Array[Dictionary]) -> Dictionary:
	var out: Array = []
	for c in caves:
		var center: Vector2 = c["center"]
		(
			out
			. append(
				{
					"id": int(c["id"]),
					"hole_id": int(c.get("hole_id", 0)),
					"center": [center.x, center.y],
					"yaw": float(c.get("yaw", 0.0)),
					"width": float(c["width"]),
					"depth": float(c["depth"]),
					"floor_y": float(c["floor_y"]),
					"arch_height": float(c["arch_height"]),
					"roof_y": float(c["roof_y"]),
				}
			)
		)
	return {"version": VERSION, "caves": out}


## Validates and reads `data` into `Array[Dictionary]`, or returns an error String.
static func list_from(data: Variant, extent: Vector2) -> Variant:
	if not data is Dictionary:
		return "not a JSON object"
	var ver: Variant = data.get("version")
	if not (ver is int or ver is float) or int(ver) != VERSION:
		return "unsupported caves version"
	var raw: Variant = data.get("caves")
	if not raw is Array:
		return "caves is not an array"
	var arr := raw as Array
	if arr.size() > MAX_CAVES:
		return "more than %d caves" % MAX_CAVES
	var half := extent * 0.5 + Vector2(2.0, 2.0)
	var seen := {}
	var out: Array[Dictionary] = []
	for item: Variant in arr:
		if not item is Dictionary:
			return "cave entry is not an object"
		var d := item as Dictionary
		var id := int(d.get("id", -1))
		if id < 1 or id > MAX_ID or seen.has(id):
			return "cave id out of range or repeated"
		seen[id] = true
		var hole_id := int(d.get("hole_id", -1))
		if hole_id < 0 or hole_id > 0x7FFFFFFF:
			return "cave hole_id out of range"
		var c_raw: Variant = d.get("center")
		if not c_raw is Array or (c_raw as Array).size() != 2:
			return "cave center is not [x, z]"
		var cx := float((c_raw as Array)[0])
		var cz := float((c_raw as Array)[1])
		if not (is_finite(cx) and is_finite(cz)) or absf(cx) > half.x or absf(cz) > half.y:
			return "cave center is off the map"
		var yaw := float(d.get("yaw", 0.0))
		var width := float(d.get("width", 0.0))
		var depth := float(d.get("depth", 0.0))
		var floor_y := float(d.get("floor_y", 0.0))
		var arch_h := float(d.get("arch_height", 0.0))
		var roof_y := float(d.get("roof_y", 0.0))
		for v in [yaw, width, depth, floor_y, arch_h, roof_y]:
			if not is_finite(v) or absf(v) > MapDocument.MAX_ABS_HEIGHT_M:
				return "cave numeric field not finite or out of range"
		if width < MIN_WIDTH_M or width > MAX_WIDTH_M:
			return "cave width out of range"
		if depth < MIN_DEPTH_M or depth > MAX_DEPTH_M:
			return "cave depth out of range"
		if arch_h < MIN_ARCH_M or arch_h > MAX_ARCH_M:
			return "cave arch_height out of range"
		(
			out
			. append(
				{
					"id": id,
					"hole_id": hole_id,
					"center": Vector2(cx, cz),
					"yaw": yaw,
					"width": width,
					"depth": depth,
					"floor_y": floor_y,
					"arch_height": arch_h,
					"roof_y": roof_y,
				}
			)
		)
	return out
