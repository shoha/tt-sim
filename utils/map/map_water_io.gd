class_name MapWaterIO
extends RefCounted

## The water entries of `map.ttmap`, written and read for MapDocumentIO (which owns the
## archive, the byte caps and the warning log; this class owns the water entries' shape
## and validation). Summary: docs/ARCHITECTURE.md "Map document (map.ttmap)".
##
##   splines.json     {"version": 1, "bodies": [body, ...], "flow": flow}
##                    river: {"id", "kind": "river", "depth", "level_m", "speed",
##                            "points": [[x, z], ...], "half_widths": [w, ...],
##                            optional "beyond" / "beyond_up": [[x, z], ...], the course
##                            drawn past the map edge after the last point / before the
##                            first (WaterBody; 1..MAX_BEYOND_POINTS points, each
##                            within the ground skirt's reach of the map), optional
##                            "chutes": true (the terraforming core's water, WaterBody.chutes)
##                    pond:  {"id", "kind": "pond", "depth", "level_m"}
##                    depth is "ankle", "waist" or "deep"; flow (only with a flow map):
##                    {"frame": "map_xz", "size": [nx, nz], "stamp": hex}, the stamp of the
##                    inputs it was baked from (WaterFlowBaker.stamp; a map loads with its flow
##                    rebaked when the stamp is missing or no longer matches)
##   ponds.png        8-bit grayscale on the sample grid: the id of the pond holding each
##                    sample, 0 for none. Needs splines.json.
##   water_flow.png   the baked flow map (WaterFlowBaker), RG8 stored as an RGB PNG with
##                    B = 0, nx x nz texels, in the "map_xz" frame. Needs splines.json.
##
## Everything read is untrusted, as elsewhere in MapDocumentIO: a body with any problem
## (id outside 1..255 or repeated, unknown kind or depth, level NaN, Inf or beyond the
## height cap, a river with fewer than 2 or more than MapDocument.MAX_RIVER_POINTS points,
## a point outside the map, half-widths not one per point or outside the WaterBody range,
## speed outside 0..MAX_SPEED) is skipped with a warning, as are bodies past
## MAX_WATER_BODIES and rivers past MAX_RIVERS; mask bytes naming no pond are cleared; a
## flow map whose metadata is missing or does not match its PNG is dropped. A river's
## course past the edge that is malformed (not a list of [x, z] pairs, empty or longer than
## MAX_BEYOND_POINTS, a point NaN, Inf or further than BEYOND_REACH_M past the map) is
## dropped with a warning and the river kept (its course is then derived). The writer
## refuses a document breaking any of these rules (problem()), so nothing written is
## trimmed on read. Older builds read only their own KNOWN_ENTRIES, so they load a map
## with water as a map without it; a build that predates the course past the edge reads only
## the body keys it knows (_body_from), so it loads a river with "beyond" as the same river
## without it.

const SPLINES_ENTRY := "splines.json"
const PONDS_ENTRY := "ponds.png"
const FLOW_ENTRY := "water_flow.png"
const VERSION := 1
## Hex digits of a baked flow stamp (WaterFlowBaker.STAMP_LENGTH mirrors this).
const FLOW_STAMP_LENGTH := 16
const FLOW_FRAME := "map_xz"
## A point may sit this far outside the map edge (float32 rounding of an edge point).
const EXTENT_TOLERANCE_M := 1e-3
## A river's course past the edge stays within this of the map (the ground skirt's width,
## AuthoredTerrain.skirt_width_m(), with a margin).
const BEYOND_REACH_M := 50.0
const BEYOND_KEYS: Array[String] = ["beyond", "beyond_up"]

## Elevated WaterLayer & BallisticWaterfall persistence stored inside splines.json (and on
## MapDocument meta so MapDocument/MapDocumentIO schemas stay backward-compatible).
const WATER_LAYERS_META := &"water_layers"
const BALLISTIC_WATERFALLS_META := &"ballistic_waterfalls"
const ELEVATED_REV_META := &"elevated_water_rev"
const MAX_WATER_LAYERS := 64
const MAX_BALLISTIC_WATERFALLS := 64
const MAX_LAYER_INDEX := 8
const MAX_EXTRA_ID := 65535
const MIN_LAYER_DEPTH_M := 0.05
const MAX_LAYER_DEPTH_M := 20.0
const MIN_LAYER_HALF_WIDTH_M := 0.2
const MAX_LAYER_HALF_WIDTH_M := 20.0
const MIN_BASIN_RADIUS_M := 0.2
const MAX_BASIN_RADIUS_M := 50.0
const MAX_LAYER_SPEED := 10.0
const MIN_WATERFALL_SPEED := 0.35
const MAX_WATERFALL_SPEED := 25.0
const MIN_WATERFALL_WIDTH_M := 0.4
const MAX_WATERFALL_WIDTH_M := 30.0
const MIN_WATERFALL_DROP_M := 0.25
const MAX_DIR_COMPONENT := 1.0e6
const LAYER_KINDS: Array[String] = ["ribbon", "basin"]


## Elevated WaterLayer records stored on `doc` (empty when the map has none).
static func water_layers_of(doc: MapDocument) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if doc == null or not doc.has_meta(WATER_LAYERS_META):
		return out
	var raw: Variant = doc.get_meta(WATER_LAYERS_META)
	if raw is Array:
		for item: Variant in raw:
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	return out


## Replaces `doc`'s elevated WaterLayer records and bumps the elevated-water revision.
static func set_water_layers(doc: MapDocument, layers: Array[Dictionary]) -> void:
	if doc == null:
		return
	var copy: Array[Dictionary] = []
	for item: Dictionary in layers:
		copy.append(item.duplicate(true))
	if copy.is_empty():
		if doc.has_meta(WATER_LAYERS_META):
			doc.remove_meta(WATER_LAYERS_META)
	else:
		doc.set_meta(WATER_LAYERS_META, copy)
	_bump_elevated_rev(doc)


## BallisticWaterfall records stored on `doc` (empty when the map has none).
static func ballistic_waterfalls_of(doc: MapDocument) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if doc == null or not doc.has_meta(BALLISTIC_WATERFALLS_META):
		return out
	var raw: Variant = doc.get_meta(BALLISTIC_WATERFALLS_META)
	if raw is Array:
		for item: Variant in raw:
			if item is Dictionary:
				out.append((item as Dictionary).duplicate(true))
	return out


## Replaces `doc`'s BallisticWaterfall records and bumps the elevated-water revision.
static func set_ballistic_waterfalls(doc: MapDocument, falls: Array[Dictionary]) -> void:
	if doc == null:
		return
	var copy: Array[Dictionary] = []
	for item: Dictionary in falls:
		copy.append(item.duplicate(true))
	if copy.is_empty():
		if doc.has_meta(BALLISTIC_WATERFALLS_META):
			doc.remove_meta(BALLISTIC_WATERFALLS_META)
	else:
		doc.set_meta(BALLISTIC_WATERFALLS_META, copy)
	_bump_elevated_rev(doc)


## Monotonic revision bumped on every elevated water_layers / ballistic_waterfalls write.
static func elevated_revision(doc: MapDocument) -> int:
	if doc == null or not doc.has_meta(ELEVATED_REV_META):
		return 0
	return int(doc.get_meta(ELEVATED_REV_META, 0))


static func _bump_elevated_rev(doc: MapDocument) -> void:
	doc.set_meta(ELEVATED_REV_META, elevated_revision(doc) + 1)


## Next unused positive integer id for an elevated WaterLayer on `doc`.
static func next_layer_id(doc: MapDocument) -> int:
	var best := 0
	for item: Dictionary in water_layers_of(doc):
		var id: Variant = MapDocumentIO._integer(item.get("id"), 1, MAX_EXTRA_ID)
		if id != null and int(id) > best:
			best = int(id)
	return best + 1


## Next unused positive integer id for a BallisticWaterfall on `doc`.
static func next_waterfall_id(doc: MapDocument) -> int:
	var best := 0
	for item: Dictionary in ballistic_waterfalls_of(doc):
		var id: Variant = MapDocumentIO._integer(item.get("id"), 1, MAX_EXTRA_ID)
		if id != null and int(id) > best:
			best = int(id)
	return best + 1


## Adds the water entries of `doc` to `entries` (nothing when it has no water). Assumes
## problem(doc) is "".
static func serialize(doc: MapDocument, entries: Dictionary) -> void:
	serialize_bodies(doc, entries)
	serialize_grids(doc, entries)


## The splines entry alone: the bodies, elevated water_layers/ballistic_waterfalls and the flow
## map's frame (MapDocumentSnapshot writes it at capture, since it reads the WaterBody objects).
static func serialize_bodies(doc: MapDocument, entries: Dictionary) -> void:
	var layers := water_layers_of(doc)
	var falls := ballistic_waterfalls_of(doc)
	if (
		doc.water_bodies.is_empty()
		and doc.pond_mask.is_empty()
		and doc.water_flow.is_empty()
		and layers.is_empty()
		and falls.is_empty()
	):
		return
	var bodies: Array = []
	for body in doc.water_bodies:
		bodies.append(body_json(body))
	var data := {"version": VERSION, "bodies": bodies}
	if not doc.water_flow.is_empty():
		var size := doc.water_flow_size
		data["flow"] = {
			"frame": FLOW_FRAME, "size": [size.x, size.y], "stamp": doc.water_flow_stamp
		}
	if not layers.is_empty():
		var out_layers: Array = []
		for layer: Dictionary in layers:
			out_layers.append(layer_json(layer))
		data["water_layers"] = out_layers
	if not falls.is_empty():
		var out_falls: Array = []
		for fall: Dictionary in falls:
			out_falls.append(waterfall_json(fall))
		data["ballistic_waterfalls"] = out_falls
	entries[SPLINES_ENTRY] = JSON.stringify(data, "", false, true).to_utf8_buffer()


## Turns packed flow bytes (RG8 or RGBA8) into an Image of `size`.
static func flow_to_image(data: PackedByteArray, size: Vector2i) -> Image:
	var fmt := Image.FORMAT_RGBA8 if data.size() == size.x * size.y * 4 else Image.FORMAT_RG8
	return Image.create_from_data(size.x, size.y, false, fmt, data)


## The flow map and pond PNGs alone. Reads only packed fields, so it runs on any thread.
static func serialize_grids(doc: MapDocument, entries: Dictionary) -> void:
	if not doc.water_flow.is_empty():
		var image := flow_to_image(doc.water_flow, doc.water_flow_size)
		entries[FLOW_ENTRY] = image.save_png_to_buffer()
	if not doc.pond_mask.is_empty():
		var mask := Image.create_from_data(
			doc.samples_x(), doc.samples_z(), false, Image.FORMAT_L8, doc.pond_mask
		)
		entries[PONDS_ENTRY] = mask.save_png_to_buffer()


## The first water rule `doc` breaks, or "" (see the header).
static func problem(doc: MapDocument) -> String:
	var bodies := bodies_problem(doc)
	return bodies if bodies != "" else grids_problem(doc, pond_ids(doc))


## The ids of `doc`'s ponds (id -> true), for grids_problem.
static func pond_ids(doc: MapDocument) -> Dictionary:
	var ponds := {}
	for body in doc.water_bodies:
		if body != null and not body.is_river():
			ponds[body.id] = true
	return ponds


## The first rule of the water bodies themselves `doc` breaks, or "".
static func bodies_problem(doc: MapDocument) -> String:
	if doc.water_bodies.size() > MapDocument.MAX_WATER_BODIES:
		return "more than %d water bodies" % MapDocument.MAX_WATER_BODIES
	var seen := {}
	var rivers := 0
	for body in doc.water_bodies:
		if body == null:
			return "a null water body"
		var reason := body_problem(body, doc.extent_m())
		if reason != "":
			return "water body %d: %s" % [body.id, reason]
		if seen.has(body.id):
			return "water body id %d is used twice" % body.id
		seen[body.id] = true
		if body.is_river():
			rivers += 1
	if rivers > MapDocument.MAX_RIVERS:
		return "more than %d rivers" % MapDocument.MAX_RIVERS
	var layer_err := layers_problem(doc)
	if layer_err != "":
		return layer_err
	return waterfalls_problem(doc)


## Validates every elevated WaterLayer record attached to `doc`, or "".
static func layers_problem(doc: MapDocument) -> String:
	var layers := water_layers_of(doc)
	if layers.size() > MAX_WATER_LAYERS:
		return "more than %d elevated water layers" % MAX_WATER_LAYERS
	var seen := {}
	var extent := doc.extent_m()
	for idx in layers.size():
		var reason := layer_problem(layers[idx], extent)
		if reason != "":
			return "water_layer %d: %s" % [idx, reason]
		var id := int(MapDocumentIO._integer(layers[idx].get("id"), 1, MAX_EXTRA_ID))
		if seen.has(id):
			return "water_layer id %d is used twice" % id
		seen[id] = true
	return ""


## Validates every BallisticWaterfall record attached to `doc`, or "".
static func waterfalls_problem(doc: MapDocument) -> String:
	var falls := ballistic_waterfalls_of(doc)
	if falls.size() > MAX_BALLISTIC_WATERFALLS:
		return "more than %d ballistic waterfalls" % MAX_BALLISTIC_WATERFALLS
	var seen := {}
	var extent := doc.extent_m()
	for idx in falls.size():
		var reason := waterfall_problem(falls[idx], extent)
		if reason != "":
			return "ballistic_waterfall %d: %s" % [idx, reason]
		var id := int(MapDocumentIO._integer(falls[idx].get("id"), 1, MAX_EXTRA_ID))
		if seen.has(id):
			return "ballistic_waterfall id %d is used twice" % id
		seen[id] = true
	return ""


## Validates one elevated WaterLayer dict (strictly via MapDocumentIO._integer/_number), or "".
static func layer_problem(value: Variant, extent: Vector2) -> String:
	if not value is Dictionary:
		return "not an object"
	var d: Dictionary = value
	if MapDocumentIO._integer(d.get("id"), 1, MAX_EXTRA_ID) == null:
		return "id missing or outside 1..%d" % MAX_EXTRA_ID
	var kind: Variant = d.get("kind")
	if not kind is String or not (String(kind) in LAYER_KINDS):
		return "unknown layer kind"
	if MapDocumentIO._integer(d.get("layer_index"), 1, MAX_LAYER_INDEX) == null:
		return "layer_index outside 1..%d" % MAX_LAYER_INDEX
	var level_y: Variant = MapDocumentIO._number(d.get("level_y"))
	if level_y == null or absf(float(level_y)) > MapDocument.MAX_ABS_HEIGHT_M:
		return "level_y missing or out of range"
	var depth_m: Variant = MapDocumentIO._number(d.get("depth_m"))
	if depth_m == null or float(depth_m) < MIN_LAYER_DEPTH_M or float(depth_m) > MAX_LAYER_DEPTH_M:
		return "depth_m outside %s..%s" % [MIN_LAYER_DEPTH_M, MAX_LAYER_DEPTH_M]
	var speed: Variant = MapDocumentIO._number(d.get("flow_speed"))
	if speed == null or float(speed) < 0.0 or float(speed) > MAX_LAYER_SPEED:
		return "flow_speed outside 0..%s" % MAX_LAYER_SPEED
	var energy: Variant = MapDocumentIO._number(d.get("energy"))
	if energy == null or float(energy) < 0.0 or float(energy) > 1.0:
		return "energy outside 0..1"
	var half := extent * 0.5 + Vector2.ONE * EXTENT_TOLERANCE_M
	if String(kind) == "ribbon":
		var hw: Variant = MapDocumentIO._number(d.get("half_width_m"))
		if hw == null or float(hw) < MIN_LAYER_HALF_WIDTH_M or float(hw) > MAX_LAYER_HALF_WIDTH_M:
			return "half_width_m outside %s..%s" % [MIN_LAYER_HALF_WIDTH_M, MAX_LAYER_HALF_WIDTH_M]
		var pts: Variant = d.get("points")
		if not pts is Array:
			return "ribbon needs a points list"
		var arr: Array = pts
		if arr.size() < 2 or arr.size() > MapDocument.MAX_RIVER_POINTS:
			return "ribbon needs 2..%d points" % MapDocument.MAX_RIVER_POINTS
		for pt: Variant in arr:
			var v := _pair_xz(pt)
			if v == Vector2.INF or absf(v.x) > half.x or absf(v.y) > half.y:
				return "a ribbon point is malformed or off the map"
		if d.has("with_masonry") and not d.get("with_masonry") is bool:
			return "with_masonry must be a bool"
		return ""
	# Basin
	var center := _pair_xz(d.get("center"))
	if center == Vector2.INF or absf(center.x) > half.x or absf(center.y) > half.y:
		return "basin center is malformed or off the map"
	var rx: Variant = MapDocumentIO._number(d.get("radius_x"))
	var rz: Variant = MapDocumentIO._number(d.get("radius_z"))
	if (
		rx == null
		or rz == null
		or float(rx) < MIN_BASIN_RADIUS_M
		or float(rx) > MAX_BASIN_RADIUS_M
		or float(rz) < MIN_BASIN_RADIUS_M
		or float(rz) > MAX_BASIN_RADIUS_M
	):
		return "basin radius outside %s..%s" % [MIN_BASIN_RADIUS_M, MAX_BASIN_RADIUS_M]
	var dir := _pair_xz(d.get("outflow_dir"))
	if not _dir_ok(dir):
		return "outflow_dir is malformed, out of range or zero"
	return ""


## Validates one BallisticWaterfall dict (strictly via MapDocumentIO._integer/_number), or "".
static func waterfall_problem(value: Variant, extent: Vector2) -> String:
	if not value is Dictionary:
		return "not an object"
	var d: Dictionary = value
	if MapDocumentIO._integer(d.get("id"), 1, MAX_EXTRA_ID) == null:
		return "id missing or outside 1..%d" % MAX_EXTRA_ID
	var brink := _triple_xyz(d.get("brink"))
	if brink == Vector3.INF:
		return "brink is not a finite [x, y, z] triple"
	var half := extent * 0.5 + Vector2.ONE * EXTENT_TOLERANCE_M
	if (
		absf(brink.x) > half.x
		or absf(brink.z) > half.y
		or absf(brink.y) > MapDocument.MAX_ABS_HEIGHT_M
	):
		return "brink is off the map or out of height range"
	var dir := _pair_xz(d.get("launch_dir"))
	if not _dir_ok(dir):
		return "launch_dir is malformed, out of range or zero"
	var spd: Variant = MapDocumentIO._number(d.get("launch_speed"))
	if spd == null or float(spd) < MIN_WATERFALL_SPEED or float(spd) > MAX_WATERFALL_SPEED:
		return "launch_speed outside %s..%s" % [MIN_WATERFALL_SPEED, MAX_WATERFALL_SPEED]
	var width: Variant = MapDocumentIO._number(d.get("brink_width"))
	if (
		width == null
		or float(width) < MIN_WATERFALL_WIDTH_M
		or float(width) > MAX_WATERFALL_WIDTH_M
	):
		return "brink_width outside %s..%s" % [MIN_WATERFALL_WIDTH_M, MAX_WATERFALL_WIDTH_M]
	var plunge_y: Variant = MapDocumentIO._number(d.get("plunge_y"))
	if plunge_y == null or absf(float(plunge_y)) > MapDocument.MAX_ABS_HEIGHT_M:
		return "plunge_y missing or out of range"
	if brink.y - float(plunge_y) < MIN_WATERFALL_DROP_M:
		return "plunge_y must sit at least %s m below brink.y" % MIN_WATERFALL_DROP_M
	var energy: Variant = MapDocumentIO._number(d.get("energy"))
	if energy == null or float(energy) < 0.0 or float(energy) > 1.0:
		return "energy outside 0..1"
	return ""


## The first rule of the pond mask and the flow map `doc` breaks, or "". `ponds` is
## pond_ids() of the bodies; reads only packed fields otherwise, so it runs on any thread.
static func grids_problem(doc: MapDocument, ponds: Dictionary) -> String:
	if not doc.pond_mask.is_empty():
		if doc.pond_mask.size() != doc.sample_count():
			return "pond_mask does not match the sample grid"
		for value in doc.pond_mask:
			if value != 0 and not ponds.has(value):
				return "pond_mask names %d, which is not a pond" % value
	if doc.water_flow.is_empty():
		return ""
	var size := doc.water_flow_size
	if not _flow_size_ok(size):
		return "water_flow_size %s outside 2..%d" % [size, MapDocument.MAX_FLOW_TEXELS]
	if doc.water_flow.size() != size.x * size.y * 2:
		return "water_flow does not hold %s RG8 texels" % size
	return ""


## What is wrong with `body` in a map of `extent` meters, or "". Shared by the writer and
## the reader.
static func body_problem(body: WaterBody, extent: Vector2) -> String:
	if body.id < 1 or body.id > WaterBody.MAX_ID:
		return "id outside 1..%d" % WaterBody.MAX_ID
	if body.depth < 0 or body.depth >= WaterBody.DEPTH_M.size():
		return "unknown depth class"
	if not _finite(body.level_m) or absf(body.level_m) > MapDocument.MAX_ABS_HEIGHT_M:
		return "level is NaN, Inf or out of range"
	if not body.is_river():
		if body.kind != WaterBody.Kind.POND:
			return "unknown kind"
		if not body.points.is_empty() or not body.half_widths.is_empty():
			return "a pond has no line"
		return ""
	var count := body.points.size()
	if count < 2 or count > MapDocument.MAX_RIVER_POINTS:
		return "%d points, a river needs 2..%d" % [count, MapDocument.MAX_RIVER_POINTS]
	if body.half_widths.size() != count:
		return "half_widths do not match the points"
	if not _finite(body.speed) or body.speed < 0.0 or body.speed > WaterBody.MAX_SPEED:
		return "speed outside 0..%s" % WaterBody.MAX_SPEED
	var half := extent * 0.5 + Vector2.ONE * EXTENT_TOLERANCE_M
	for p in body.points:
		if not (_finite(p.x) and _finite(p.y)) or absf(p.x) > half.x or absf(p.y) > half.y:
			return "a point is NaN, Inf or off the map"
	for w in body.half_widths:
		if not _finite(w) or w < WaterBody.MIN_HALF_WIDTH_M or w > WaterBody.MAX_HALF_WIDTH_M:
			return (
				"a half-width is outside %s..%s m"
				% [WaterBody.MIN_HALF_WIDTH_M, WaterBody.MAX_HALF_WIDTH_M]
			)
	for course in [body.beyond, body.beyond_up]:
		var course_problem := beyond_problem(course, extent)
		if course_problem != "":
			return course_problem
	return ""


## What is wrong with a river's course past the edge `course` (WaterBody.beyond, beyond_up;
## empty is none) in a map of `extent` meters, or "".
static func beyond_problem(course: PackedVector2Array, extent: Vector2) -> String:
	if course.size() > WaterBody.MAX_BEYOND_POINTS:
		return "a course past the edge has more than %d points" % WaterBody.MAX_BEYOND_POINTS
	var reach := extent * 0.5 + Vector2.ONE * BEYOND_REACH_M
	for p in course:
		if not (_finite(p.x) and _finite(p.y)) or absf(p.x) > reach.x or absf(p.y) > reach.y:
			return "a point past the edge is NaN, Inf or too far from the map"
	return ""


## Fills the water fields of `doc` from `blobs` (entry name -> bytes, already within
## their caps) with MapDocumentIO's warning log. Never raises.
static func parse(blobs: Dictionary, doc: MapDocument, warn_log: MapDocumentIO._WarningLog) -> void:
	if not blobs.has(SPLINES_ENTRY):
		for entry_name in [PONDS_ENTRY, FLOW_ENTRY]:
			if blobs.has(entry_name):
				warn_log.add("%s without %s; ignored" % [entry_name, SPLINES_ENTRY])
		return
	var data: Variant = MapDocumentIO._json(blobs[SPLINES_ENTRY], SPLINES_ENTRY, warn_log)
	var version: Variant = null
	if data is Dictionary:
		version = MapDocumentIO._integer(data.get("version"), 0, 1000000)
	if version != VERSION:
		warn_log.add(
			"%s is not a version %d water object; water ignored" % [SPLINES_ENTRY, VERSION]
		)
		return
	var bodies: Variant = data.get("bodies")
	if not bodies is Array:
		warn_log.add("%s needs a bodies list; water ignored" % SPLINES_ENTRY)
		return
	doc.water_bodies = parse_bodies(bodies, doc.extent_m(), warn_log)
	if data.has("water_layers"):
		set_water_layers(
			doc, parse_water_layers(data.get("water_layers"), doc.extent_m(), warn_log)
		)
	if data.has("ballistic_waterfalls"):
		set_ballistic_waterfalls(
			doc,
			parse_ballistic_waterfalls(data.get("ballistic_waterfalls"), doc.extent_m(), warn_log)
		)
	if blobs.has(PONDS_ENTRY):
		_parse_ponds(blobs[PONDS_ENTRY], doc, warn_log)
	if blobs.has(FLOW_ENTRY):
		_parse_flow(blobs[FLOW_ENTRY], data.get("flow"), doc, warn_log)


## Canonical JSON dict for one elevated WaterLayer record (assumes layer_problem() == "").
static func layer_json(record: Dictionary) -> Dictionary:
	var kind := String(record["kind"])
	var out := {
		"id": int(MapDocumentIO._integer(record["id"], 1, MAX_EXTRA_ID)),
		"kind": kind,
		"layer_index": int(MapDocumentIO._integer(record["layer_index"], 1, MAX_LAYER_INDEX)),
		"level_y": float(MapDocumentIO._number(record["level_y"])),
		"depth_m": float(MapDocumentIO._number(record["depth_m"])),
		"flow_speed": float(MapDocumentIO._number(record["flow_speed"])),
		"energy": float(MapDocumentIO._number(record["energy"])),
	}
	if kind == "ribbon":
		out["half_width_m"] = float(MapDocumentIO._number(record["half_width_m"]))
		var pts: Array = []
		for pt: Variant in record["points"]:
			var v := _pair_xz(pt)
			pts.append([v.x, v.y])
		out["points"] = pts
		if record.get("with_masonry", false) == true:
			out["with_masonry"] = true
	else:
		var c := _pair_xz(record["center"])
		var dir := _pair_xz(record["outflow_dir"]).normalized()
		out["center"] = [c.x, c.y]
		out["radius_x"] = float(MapDocumentIO._number(record["radius_x"]))
		out["radius_z"] = float(MapDocumentIO._number(record["radius_z"]))
		out["outflow_dir"] = [dir.x, dir.y]
	return out


## Canonical JSON dict for one BallisticWaterfall record (assumes waterfall_problem() == "").
static func waterfall_json(record: Dictionary) -> Dictionary:
	var brink := _triple_xyz(record["brink"])
	var dir := _pair_xz(record["launch_dir"]).normalized()
	return {
		"id": int(MapDocumentIO._integer(record["id"], 1, MAX_EXTRA_ID)),
		"brink": [brink.x, brink.y, brink.z],
		"launch_dir": [dir.x, dir.y],
		"launch_speed": float(MapDocumentIO._number(record["launch_speed"])),
		"brink_width": float(MapDocumentIO._number(record["brink_width"])),
		"plunge_y": float(MapDocumentIO._number(record["plunge_y"])),
		"energy": float(MapDocumentIO._number(record["energy"])),
	}


## Validates and parses untrusted `water_layers` JSON list; skips malformed entries with warnings.
static func parse_water_layers(
	raw: Variant, extent: Vector2, warn_log: MapDocumentIO._WarningLog
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not raw is Array:
		warn_log.add("%s: water_layers is not a list; ignored" % SPLINES_ENTRY)
		return out
	var list: Array = raw
	if list.size() > MAX_WATER_LAYERS:
		warn_log.add(
			(
				"%s: %d water_layers over the cap of %d ignored"
				% [SPLINES_ENTRY, list.size() - MAX_WATER_LAYERS, MAX_WATER_LAYERS]
			)
		)
	var seen := {}
	for index in mini(list.size(), MAX_WATER_LAYERS):
		var item: Variant = list[index]
		var reason := layer_problem(item, extent)
		if reason != "":
			warn_log.add("%s: water_layer %d skipped: %s" % [SPLINES_ENTRY, index, reason])
			continue
		var canonical := layer_json(item as Dictionary)
		var id := int(canonical["id"])
		if seen.has(id):
			warn_log.add(
				"%s: water_layer %d skipped: id %d is used twice" % [SPLINES_ENTRY, index, id]
			)
			continue
		seen[id] = true
		out.append(canonical)
	return out


## Validates and parses untrusted `ballistic_waterfalls` JSON list; skips bad entries with warnings.
static func parse_ballistic_waterfalls(
	raw: Variant, extent: Vector2, warn_log: MapDocumentIO._WarningLog
) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not raw is Array:
		warn_log.add("%s: ballistic_waterfalls is not a list; ignored" % SPLINES_ENTRY)
		return out
	var list: Array = raw
	if list.size() > MAX_BALLISTIC_WATERFALLS:
		warn_log.add(
			(
				"%s: %d ballistic_waterfalls over the cap of %d ignored"
				% [SPLINES_ENTRY, list.size() - MAX_BALLISTIC_WATERFALLS, MAX_BALLISTIC_WATERFALLS]
			)
		)
	var seen := {}
	for index in mini(list.size(), MAX_BALLISTIC_WATERFALLS):
		var item: Variant = list[index]
		var reason := waterfall_problem(item, extent)
		if reason != "":
			warn_log.add("%s: ballistic_waterfall %d skipped: %s" % [SPLINES_ENTRY, index, reason])
			continue
		var canonical := waterfall_json(item as Dictionary)
		var id := int(canonical["id"])
		if seen.has(id):
			warn_log.add(
				(
					"%s: ballistic_waterfall %d skipped: id %d is used twice"
					% [SPLINES_ENTRY, index, id]
				)
			)
			continue
		seen[id] = true
		out.append(canonical)
	return out


static func _dir_ok(dir: Vector2) -> bool:
	if not dir.is_finite():
		return false
	if absf(dir.x) > MAX_DIR_COMPONENT or absf(dir.y) > MAX_DIR_COMPONENT:
		return false
	var len_sq := dir.length_squared()
	return _finite(len_sq) and len_sq >= 1e-8 and dir.normalized().is_finite()


static func _pair_xz(value: Variant) -> Vector2:
	if not value is Array or (value as Array).size() != 2:
		return Vector2.INF
	var arr: Array = value
	var x: Variant = MapDocumentIO._number(arr[0])
	var z: Variant = MapDocumentIO._number(arr[1])
	if x == null or z == null:
		return Vector2.INF
	var v := Vector2(float(x), float(z))
	return v if v.is_finite() else Vector2.INF


static func _triple_xyz(value: Variant) -> Vector3:
	if not value is Array or (value as Array).size() != 3:
		return Vector3.INF
	var arr: Array = value
	var x: Variant = MapDocumentIO._number(arr[0])
	var y: Variant = MapDocumentIO._number(arr[1])
	var z: Variant = MapDocumentIO._number(arr[2])
	if x == null or y == null or z == null:
		return Vector3.INF
	var v := Vector3(float(x), float(y), float(z))
	return v if v.is_finite() else Vector3.INF


# --- writing ------------------------------------------------------------------------


## One body's JSON form, as the document stores it (and a live water edit carries it).
static func body_json(body: WaterBody) -> Dictionary:
	var out := {
		"id": body.id,
		"kind": WaterBody.KIND_NAMES[body.kind],
		"depth": WaterBody.DEPTH_NAMES[body.depth],
		"level_m": body.level_m,
	}
	if body.is_river():
		var points: Array = []
		for p in body.points:
			points.append([p.x, p.y])
		out["speed"] = body.speed
		out["points"] = points
		out["half_widths"] = Array(body.half_widths)
		for key in BEYOND_KEYS:
			var course: PackedVector2Array = body.get(key)
			if not course.is_empty():
				out[key] = Array(course).map(func(p: Vector2) -> Array: return [p.x, p.y])
		if body.chutes:
			out["chutes"] = true
	return out


# --- reading ------------------------------------------------------------------------


## The bodies of a JSON list (body_json() forms, untrusted) on a map of `extent`: each one the
## rules accept, a warning in `warn_log` for each one dropped.
static func parse_bodies(
	list: Array, extent: Vector2, warn_log: MapDocumentIO._WarningLog
) -> Array[WaterBody]:
	var out: Array[WaterBody] = []
	var seen := {}
	var rivers := 0
	if list.size() > MapDocument.MAX_WATER_BODIES:
		warn_log.add(
			(
				"%s: %d bodies over the cap of %d ignored"
				% [
					SPLINES_ENTRY,
					list.size() - MapDocument.MAX_WATER_BODIES,
					MapDocument.MAX_WATER_BODIES
				]
			)
		)
	for index in mini(list.size(), MapDocument.MAX_WATER_BODIES):
		var parsed: Variant = _body_from(list[index])
		var body: WaterBody = parsed if parsed is WaterBody else null
		if body != null:
			for key in BEYOND_KEYS:
				var course_problem := beyond_problem(body.get(key), extent)
				if course_problem != "":
					warn_log.add(
						"%s: body %d %s dropped: %s" % [SPLINES_ENTRY, index, key, course_problem]
					)
					body.set(key, PackedVector2Array())
		var reason: String = parsed if parsed is String else body_problem(body, extent)
		if reason == "" and seen.has(body.id):
			reason = "id %d is used twice" % body.id
		if reason == "" and body.is_river() and rivers >= MapDocument.MAX_RIVERS:
			reason = "over the cap of %d rivers" % MapDocument.MAX_RIVERS
		if reason != "":
			warn_log.add("%s: body %d skipped: %s" % [SPLINES_ENTRY, index, reason])
			continue
		seen[body.id] = true
		rivers += 1 if body.is_river() else 0
		out.append(body)
	return out


## A WaterBody from one JSON body, or a String saying why its shape is wrong. Values are
## taken as they are (a non-number becomes NAN) and left for body_problem() to judge;
## list sizes are checked before any per-element work.
static func _body_from(value: Variant) -> Variant:
	if not value is Dictionary:
		return "not an object"
	var kind := WaterBody.KIND_NAMES.find(str(value.get("kind", "")))
	if kind < 0:
		return "unknown kind"
	var depth := WaterBody.DEPTH_NAMES.find(str(value.get("depth", "")))
	if depth < 0:
		return "unknown depth class"
	var id: Variant = MapDocumentIO._integer(value.get("id"), 1, WaterBody.MAX_ID)
	if id == null:
		return "id missing or outside 1..%d" % WaterBody.MAX_ID
	var body := WaterBody.new()
	body.id = id
	body.kind = kind as WaterBody.Kind
	body.depth = depth as WaterBody.Depth
	body.level_m = _number_or_nan(value.get("level_m"))
	if body.kind == WaterBody.Kind.POND:
		if value.has("points") or value.has("half_widths"):
			return "a pond has no line"
		return body
	body.speed = _number_or_nan(value.get("speed"))
	var points: Variant = value.get("points")
	var widths: Variant = value.get("half_widths")
	if not points is Array or not widths is Array:
		return "a river needs points and half_widths lists"
	if points.size() < 2 or points.size() > MapDocument.MAX_RIVER_POINTS:
		return "%d points, a river needs 2..%d" % [points.size(), MapDocument.MAX_RIVER_POINTS]
	if widths.size() != points.size():
		return "half_widths do not match the points"
	for p in points:
		if not p is Array or p.size() != 2:
			return "a point is not an [x, z] pair"
		body.points.append(Vector2(_number_or_nan(p[0]), _number_or_nan(p[1])))
	for w in widths:
		body.half_widths.append(_number_or_nan(w))
	for key in BEYOND_KEYS:
		if value.has(key):
			body.set(key, _course_from(value.get(key)))
	body.chutes = value.get("chutes", false) == true
	return body


## A course past the edge from JSON: its points, a NaN point standing in for anything that is
## not an [x, z] pair (beyond_problem() then drops it), or MAX_BEYOND_POINTS + 1 NaN points
## for a list too long or not a list.
static func _course_from(value: Variant) -> PackedVector2Array:
	var out := PackedVector2Array()
	if not value is Array or (value as Array).size() > WaterBody.MAX_BEYOND_POINTS:
		out.resize(WaterBody.MAX_BEYOND_POINTS + 1)
		out.fill(Vector2(NAN, NAN))
		return out
	for p in value:
		if p is Array and (p as Array).size() == 2:
			out.append(Vector2(_number_or_nan(p[0]), _number_or_nan(p[1])))
		else:
			out.append(Vector2(NAN, NAN))
	return out


static func _parse_ponds(
	bytes: PackedByteArray, doc: MapDocument, warn_log: MapDocumentIO._WarningLog
) -> void:
	var mask := MapDocumentIO._parse_mask(bytes, doc, Image.FORMAT_L8, PONDS_ENTRY, warn_log)
	if mask.is_empty():
		return
	var ponds := PackedByteArray()
	ponds.resize(WaterBody.MAX_ID + 1)
	for body in doc.water_bodies:
		if not body.is_river():
			ponds[body.id] = 1
	var cleared := 0
	for i in mask.size():
		if mask[i] != 0 and ponds[mask[i]] == 0:
			mask[i] = 0
			cleared += 1
	if cleared > 0:
		warn_log.add("%s: %d samples name no pond, cleared" % [PONDS_ENTRY, cleared])
	doc.pond_mask = mask


static func _parse_flow(
	bytes: PackedByteArray, meta: Variant, doc: MapDocument, warn_log: MapDocumentIO._WarningLog
) -> void:
	var size := Vector2i.ZERO
	if meta is Dictionary and str(meta.get("frame", "")) == FLOW_FRAME:
		var pair: Variant = meta.get("size")
		if pair is Array and pair.size() == 2:
			var nx: Variant = MapDocumentIO._integer(pair[0], 2, MapDocument.MAX_FLOW_TEXELS)
			var nz: Variant = MapDocumentIO._integer(pair[1], 2, MapDocument.MAX_FLOW_TEXELS)
			if nx != null and nz != null:
				size = Vector2i(nx, nz)
	if size == Vector2i.ZERO:
		warn_log.add("%s has no usable flow metadata; %s ignored" % [SPLINES_ENTRY, FLOW_ENTRY])
		return
	var declared := MapDocumentIO._png_size(bytes)
	if declared != size:
		warn_log.add("%s is %s, its metadata says %s; ignored" % [FLOW_ENTRY, declared, size])
		return
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK or image.get_size() != size:
		warn_log.add("%s could not be decoded; ignored" % FLOW_ENTRY)
		return
	if image.get_format() != Image.FORMAT_RG8:
		image.convert(Image.FORMAT_RG8)
	doc.water_flow = image.get_data()
	doc.water_flow_size = size
	# The stamp of the inputs it was baked from (WaterFlowBaker.stamp); a missing or malformed
	# one reads as "", which no document matches, so the load rebakes it.
	var stamp: Variant = meta.get("stamp", "")
	if stamp is String and stamp.length() == FLOW_STAMP_LENGTH:
		if stamp.is_valid_hex_number():
			doc.water_flow_stamp = stamp


static func _flow_size_ok(size: Vector2i) -> bool:
	var top := MapDocument.MAX_FLOW_TEXELS
	return size.x >= 2 and size.y >= 2 and size.x <= top and size.y <= top


static func _number_or_nan(value: Variant) -> float:
	var number: Variant = MapDocumentIO._number(value)
	return number if number != null else NAN


static func _finite(value: float) -> bool:
	return not is_nan(value) and not is_inf(value)
