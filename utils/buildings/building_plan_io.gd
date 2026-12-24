class_name BuildingPlanIO
extends RefCounted

## Strict untrusted serialization and deserialization for enterable multi-story buildings:
##   - `BuildingPlan` JSON codec (`serialize_plan` / `deserialize_plan`)
##   - `MapDocumentIO` `buildings.json` entry (`serialize` / `parse` / `problem` / `list_json` /
##     `list_from`), strictly enforcing <= 16 buildings, <= 4 stories, finite numbers, integer
##     bounds, and bool flags (0 bytes written on maps without enterable buildings)
##   - Compact zstd P2P door state sync codec (`encode_door_sync` / `decode_door_sync`).

const ENTRY := "buildings.json"
const VERSION := 1
const MAX_BUILDINGS := 16
const MAX_STORIES := 4
const MAX_ID := 65535
const MAX_PORTALS := 64
const MAX_WALLS_PER_FLOOR := 64
const MAX_ROOMS_PER_FLOOR := 32
const MAX_LIGHTS_PER_FLOOR := 32
const MAX_OPENINGS_PER_FLOOR := 16
const MAX_PROPS_PER_FLOOR := 32
const MAX_POLY_VERTS := 64
const MAX_NAME_LEN := 80
const MAX_ID_LEN := 64
const MAX_PLAN_COORD_M := 64.0
const MAX_ROOF_RISE_M := 20.0

const VALID_PORTAL_KINDS := [
	BuildingPlan.PORTAL_DOOR,
	BuildingPlan.PORTAL_WINDOW,
	BuildingPlan.PORTAL_ARCHWAY,
	BuildingPlan.PORTAL_STAIR,
]
const VALID_WALL_STYLES := ["masonry", "plaster", "wood", "balustrade"]
const VALID_PROP_MATS := ["stone", "wood", "ember"]
const VALID_LIGHT_KINDS := ["hearth", "lamp", "torch", "shaft"]

const DOOR_SYNC_MAGIC := "BDOR"
const DOOR_SYNC_VERSION := 1
const DOOR_SYNC_HEADER_BYTES := 9
const DOOR_SYNC_MAX_COMPRESSED := 16384
const DOOR_SYNC_MAX_RAW := 65536
const DOOR_SYNC_MAX_ENTRIES := 256


## Adds `buildings.json` to `entries` only when `doc.buildings` is non-empty (0 bytes otherwise).
static func serialize(doc: MapDocument, entries: Dictionary) -> void:
	if doc.buildings.is_empty():
		return
	entries[ENTRY] = JSON.stringify(list_json(doc.buildings), "", true, true).to_utf8_buffer()


## First validation problem in `doc.buildings`, or `""`.
static func problem(doc: MapDocument) -> String:
	if doc.buildings.is_empty():
		return ""
	var read: Variant = list_from(list_json(doc.buildings), doc.extent_m())
	return read if read is String else ""


## Parses `buildings.json` into `doc.buildings` with strict untrusted-input checks.
static func parse(blobs: Dictionary, doc: MapDocument, warn_log: MapDocumentIO._WarningLog) -> void:
	if not blobs.has(ENTRY):
		return
	var data: Variant = MapDocumentIO._json(blobs[ENTRY], ENTRY, warn_log)
	if data == null:
		return
	var read: Variant = list_from(data, doc.extent_m())
	if read is String:
		warn_log.add("%s: %s; the buildings are ignored" % [ENTRY, read])
		return
	doc.buildings = read


## Serializes `buildings` into a deterministic JSON-ready Dictionary.
static func list_json(buildings: Array[Dictionary]) -> Dictionary:
	var out: Array = []
	for b in buildings:
		var center: Vector2 = b["center"]
		var item := {
			"id": int(b["id"]),
			"blueprint": String(b.get("blueprint", BuildingCatalog.BLUEPRINT_CUSTOM)),
			"name": String(b.get("name", "")),
			"center": [_q(center.x), _q(center.y)],
			"yaw": _q(float(b.get("yaw", 0.0))),
			"base_y": _q(float(b.get("base_y", 0.0))),
		}
		var states: Dictionary = b.get("door_states", {})
		if not states.is_empty():
			var clean_states := {}
			var keys := states.keys()
			keys.sort()
			for pid in keys:
				var st: Dictionary = states[pid]
				clean_states[String(pid)] = {
					"open": bool(st.get("open", false)),
					"locked": bool(st.get("locked", false)),
				}
			item["door_states"] = clean_states
		if b.has("plan") and b["plan"] is Dictionary:
			item["plan"] = b["plan"]
		out.append(item)
	return {"version": VERSION, "buildings": out}


## Strictly validates `data` into `Array[Dictionary]`, or returns an error `String`.
static func list_from(data: Variant, extent: Vector2) -> Variant:
	if not data is Dictionary:
		return "not a JSON object"
	var d := data as Dictionary
	if MapDocumentIO._integer(d.get("version"), 0, 1000000) != VERSION:
		return "unsupported buildings version"
	var raw: Variant = d.get("buildings")
	if not raw is Array:
		return "buildings is not an array"
	var arr := raw as Array
	if arr.size() > MAX_BUILDINGS:
		return "more than %d enterable buildings" % MAX_BUILDINGS
	var seen := {}
	var out: Array[Dictionary] = []
	for item: Variant in arr:
		var parsed: Variant = _record_from(item, extent, seen)
		if parsed is String:
			return parsed
		out.append(parsed)
	return out


static func _record_from(item: Variant, extent: Vector2, seen: Dictionary) -> Variant:
	if not item is Dictionary:
		return "building entry is not an object"
	var d := item as Dictionary
	var id: Variant = MapDocumentIO._integer(d.get("id"), 1, MAX_ID)
	if id == null or seen.has(id):
		return "building id out of range or repeated"
	seen[id] = true
	var bp_raw: Variant = d.get("blueprint")
	if not bp_raw is String:
		return "building blueprint is not a string"
	var bp := String(bp_raw)
	if not BuildingCatalog.has_blueprint(bp) and bp != BuildingCatalog.BLUEPRINT_CUSTOM:
		return "unknown building blueprint '%s'" % bp.substr(0, 32)
	var name_raw: Variant = d.get("name", "")
	if not name_raw is String or String(name_raw).length() > MAX_NAME_LEN:
		return "building name invalid or too long"
	var center: Variant = _parse_vec2(d.get("center"), maxf(extent.x, extent.y) * 0.5 + 8.0)
	if center == null:
		return "building center is not a finite [x, z]"
	var half := extent * 0.5 + Vector2(2.0, 2.0)
	var c_vec := center as Vector2
	if absf(c_vec.x) > half.x or absf(c_vec.y) > half.y:
		return "building center is off the map"
	var yaw: Variant = MapDocumentIO._number(d.get("yaw", 0.0))
	var base_y: Variant = MapDocumentIO._number(d.get("base_y", 0.0))
	if yaw == null or base_y == null:
		return "building yaw or base_y is not finite"
	if absf(float(yaw)) > TAU * 4.0 or absf(float(base_y)) > MapDocument.MAX_ABS_HEIGHT_M:
		return "building yaw or base_y out of range"
	var states: Variant = _parse_door_states(d.get("door_states", {}))
	if states is String:
		return states
	var rec := {
		"id": int(id),
		"blueprint": bp,
		"name": String(name_raw),
		"center": c_vec,
		"yaw": wrapf(float(yaw), -PI, PI),
		"base_y": float(base_y),
		"door_states": states,
	}
	if d.has("plan"):
		var parsed_plan: Variant = deserialize_plan(d["plan"])
		if parsed_plan is String:
			return "building plan: %s" % parsed_plan
		rec["plan"] = serialize_plan(parsed_plan as BuildingPlan)
	elif bp == BuildingCatalog.BLUEPRINT_CUSTOM:
		return "custom building requires a valid plan"
	return rec


## Encodes `plan` into a compact, deterministic JSON-ready Dictionary.
static func serialize_plan(plan: BuildingPlan) -> Dictionary:
	var floors_out: Array = []
	for f: Dictionary in plan.floors:
		floors_out.append(_encode_floor(f, plan.footprint))
	var portals_out: Array = []
	for p: Dictionary in plan.portals:
		portals_out.append(_encode_portal(p))
	var chim: Vector2 = plan.roof.get("chimney", Vector2.ZERO)
	return {
		"name": plan.name,
		"footprint": _encode_poly(plan.footprint),
		"roof":
		{
			"base_y": _q(float(plan.roof.get("base_y", 6.2))),
			"ridge_y": _q(float(plan.roof.get("ridge_y", 8.6))),
			"overhang": _q(float(plan.roof.get("overhang", 0.65))),
			"axis": String(plan.roof.get("axis", "x")),
			"chimney": [_q(chim.x), _q(chim.y)],
		},
		"floors": floors_out,
		"portals": portals_out,
	}


static func _encode_floor(f: Dictionary, fallback_fp: PackedVector2Array) -> Dictionary:
	var openings_out: Array = []
	for op: PackedVector2Array in f.get("slab_openings", []):
		openings_out.append(_encode_poly(op))
	var rooms_out: Array = []
	for r: Dictionary in f.get("rooms", []):
		(
			rooms_out
			. append(
				{
					"id": String(r.get("id", "")),
					"name": String(r.get("name", "")),
					"outline": _encode_poly(r.get("outline", PackedVector2Array())),
					"surface": String(r.get("surface", "tavern_planks")),
					"interior": bool(r.get("interior", true)),
				}
			)
		)
	var walls_out: Array = []
	for w: Dictionary in f.get("walls", []):
		var wa: Vector2 = w["a"]
		var wb: Vector2 = w["b"]
		(
			walls_out
			. append(
				{
					"id": String(w.get("id", "")),
					"a": [_q(wa.x), _q(wa.y)],
					"b": [_q(wb.x), _q(wb.y)],
					"height": _q(float(w.get("height", 3.0))),
					"thickness": _q(float(w.get("thickness", 0.35))),
					"exterior": bool(w.get("exterior", false)),
					"style": String(w.get("style", "masonry")),
					"blocks_sight": bool(w.get("blocks_sight", true)),
				}
			)
		)
	var lights_out: Array = []
	for l: Dictionary in f.get("lights", []):
		var xz: Vector2 = l["xz"]
		var col: Color = l.get("color", Color(1.0, 0.78, 0.42))
		(
			lights_out
			. append(
				{
					"id": String(l.get("id", "")),
					"xz": [_q(xz.x), _q(xz.y)],
					"radius": _q(float(l.get("radius", 5.0))),
					"color": [_q(col.r), _q(col.g), _q(col.b)],
					"strength": _q(float(l.get("strength", 0.9))),
					"kind": String(l.get("kind", "lamp")),
				}
			)
		)
	var out := {
		"index": int(f["index"]),
		"floor_y": _q(float(f["floor_y"])),
		"ceiling_h": _q(float(f.get("ceiling_h", 3.0))),
		"slab_thickness": _q(float(f.get("slab_thickness", BuildingPlan.DEFAULT_SLAB_THICKNESS))),
		"slab_outline": _encode_poly(f.get("slab_outline", fallback_fp)),
		"slab_openings": openings_out,
		"rooms": rooms_out,
		"walls": walls_out,
		"lights": lights_out,
	}
	if f.has("stairs") and f["stairs"] is Dictionary:
		var st: Dictionary = f["stairs"]
		var sr: Rect2 = st["rect"]
		var sd: Vector2 = st.get("direction", Vector2(0.0, -1.0))
		out["stairs"] = {
			"rect": [_q(sr.position.x), _q(sr.position.y), _q(sr.size.x), _q(sr.size.y)],
			"from_y": _q(float(st["from_y"])),
			"to_y": _q(float(st["to_y"])),
			"direction": [_q(sd.x), _q(sd.y)],
		}
	if f.has("props") and f["props"] is Array:
		var props_out: Array = []
		for pr: Dictionary in f["props"]:
			var bmin: Vector3 = pr["min"]
			var bmax: Vector3 = pr["max"]
			(
				props_out
				. append(
					{
						"name": String(pr.get("name", "Prop")),
						"min": [_q(bmin.x), _q(bmin.y), _q(bmin.z)],
						"max": [_q(bmax.x), _q(bmax.y), _q(bmax.z)],
						"mat": String(pr.get("mat", "wood")),
					}
				)
			)
		out["props"] = props_out
	return out


static func _encode_portal(p: Dictionary) -> Dictionary:
	var pa: Vector2 = p["a"]
	var pb: Vector2 = p["b"]
	var inw: Vector2 = p.get("inward", Vector2.ZERO)
	return {
		"id": String(p["id"]),
		"kind": String(p["kind"]),
		"floor": int(p["floor"]),
		"to_floor": int(p.get("to_floor", p["floor"])),
		"a": [_q(pa.x), _q(pa.y)],
		"b": [_q(pb.x), _q(pb.y)],
		"sill_y": _q(float(p.get("sill_y", 0.0))),
		"head_y": _q(float(p.get("head_y", 2.2))),
		"open": bool(p.get("open", false)),
		"locked": bool(p.get("locked", false)),
		"exterior": bool(p.get("exterior", false)),
		"inward": [_q(inw.x), _q(inw.y)],
		"label": String(p.get("label", p["id"])),
	}


## Strictly validates `data` and builds a `BuildingPlan`, or returns an error `String`.
static func deserialize_plan(data: Variant) -> Variant:
	if not data is Dictionary:
		return "plan is not an object"
	var d := data as Dictionary
	var name_v: Variant = d.get("name", "")
	if not name_v is String or String(name_v).length() > MAX_NAME_LEN:
		return "plan name invalid"
	var fp: Variant = _parse_poly(d.get("footprint"))
	if fp is String:
		return "footprint: %s" % fp
	var roof_parsed: Variant = _parse_roof(d.get("roof"))
	if roof_parsed is String:
		return "roof: %s" % roof_parsed
	var raw_floors: Variant = d.get("floors")
	if not raw_floors is Array:
		return "floors is not an array"
	var f_arr := raw_floors as Array
	if f_arr.is_empty() or f_arr.size() > MAX_STORIES:
		return "floor count must be 1..%d" % MAX_STORIES
	var floors: Array[Dictionary] = []
	var seen_idx := {}
	for fi in f_arr.size():
		var parsed_f: Variant = _parse_floor(f_arr[fi], f_arr.size(), seen_idx)
		if parsed_f is String:
			return "floor %d: %s" % [fi, parsed_f]
		floors.append(parsed_f)
	floors.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool: return int(a["index"]) < int(b["index"])
	)
	for i in floors.size():
		if int(floors[i]["index"]) != i:
			return "floor indices must be contiguous 0..%d" % (floors.size() - 1)
	var raw_portals: Variant = d.get("portals", [])
	if not raw_portals is Array:
		return "portals is not an array"
	var p_arr := raw_portals as Array
	if p_arr.size() > MAX_PORTALS:
		return "more than %d portals" % MAX_PORTALS
	var portals: Array[Dictionary] = []
	var seen_pids := {}
	for item: Variant in p_arr:
		var parsed_p: Variant = _parse_portal(item, floors.size(), seen_pids)
		if parsed_p is String:
			return "portal: %s" % parsed_p
		portals.append(parsed_p)
	var plan := BuildingPlan.new()
	plan.name = String(name_v)
	plan.footprint = fp as PackedVector2Array
	plan.roof = roof_parsed as Dictionary
	plan.floors = floors
	plan.portals = portals
	return plan


## Encodes door state entries (`[{"b": int, "p": String, "o": bool, "l": bool}]`) into a compact
## zstd-compressed P2P wire packet.
static func encode_door_sync(entries: Array[Dictionary]) -> PackedByteArray:
	var capped: Array = []
	for e in entries:
		if capped.size() >= DOOR_SYNC_MAX_ENTRIES:
			break
		(
			capped
			. append(
				{
					"b": int(e.get("b", 0)),
					"p": String(e.get("p", "")).substr(0, MAX_ID_LEN),
					"o": bool(e.get("o", false)),
					"l": bool(e.get("l", false)),
				}
			)
		)
	var payload := JSON.stringify({"v": DOOR_SYNC_VERSION, "doors": capped}, "", true, true)
	var raw := payload.to_utf8_buffer()
	var comp := raw.compress(FileAccess.COMPRESSION_ZSTD)
	var out := PackedByteArray()
	out.resize(DOOR_SYNC_HEADER_BYTES)
	var magic := DOOR_SYNC_MAGIC.to_ascii_buffer()
	for i in 4:
		out[i] = magic[i]
	out.encode_u8(4, DOOR_SYNC_VERSION)
	out.encode_u32(5, raw.size())
	out.append_array(comp)
	return out


## Strictly decodes and validates a P2P door sync packet: `{"ok": bool, "doors": Array, "problem"}`.
static func decode_door_sync(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < DOOR_SYNC_HEADER_BYTES or bytes.size() > DOOR_SYNC_MAX_COMPRESSED:
		return {"ok": false, "doors": [], "problem": "door sync packet size out of bounds"}
	if bytes.slice(0, 4).get_string_from_ascii() != DOOR_SYNC_MAGIC:
		return {"ok": false, "doors": [], "problem": "bad door sync magic"}
	if bytes.decode_u8(4) != DOOR_SYNC_VERSION:
		return {"ok": false, "doors": [], "problem": "unsupported door sync version"}
	var raw_len := bytes.decode_u32(5)
	if raw_len <= 0 or raw_len > DOOR_SYNC_MAX_RAW:
		return {"ok": false, "doors": [], "problem": "door sync raw size out of bounds"}
	var raw := bytes.slice(DOOR_SYNC_HEADER_BYTES).decompress(raw_len, FileAccess.COMPRESSION_ZSTD)
	if raw.size() != raw_len:
		return {"ok": false, "doors": [], "problem": "door sync decompression failed"}
	var json := JSON.new()
	if json.parse(raw.get_string_from_utf8()) != OK or not json.data is Dictionary:
		return {"ok": false, "doors": [], "problem": "door sync payload is not valid JSON"}
	var d := json.data as Dictionary
	if MapDocumentIO._integer(d.get("v"), 0, 1000) != DOOR_SYNC_VERSION:
		return {"ok": false, "doors": [], "problem": "door sync version mismatch"}
	var raw_doors: Variant = d.get("doors")
	if not raw_doors is Array:
		return {"ok": false, "doors": [], "problem": "doors is not an array"}
	var arr := raw_doors as Array
	if arr.size() > DOOR_SYNC_MAX_ENTRIES:
		return {"ok": false, "doors": [], "problem": "too many door sync entries"}
	var out: Array[Dictionary] = []
	for item: Variant in arr:
		if not item is Dictionary:
			return {"ok": false, "doors": [], "problem": "door entry is not an object"}
		var ed := item as Dictionary
		var bid: Variant = MapDocumentIO._integer(ed.get("b"), 0, MAX_ID)
		var pid: Variant = ed.get("p")
		var o_v: Variant = ed.get("o")
		var l_v: Variant = ed.get("l")
		if (
			bid == null
			or not pid is String
			or String(pid).is_empty()
			or String(pid).length() > MAX_ID_LEN
			or not o_v is bool
			or not l_v is bool
		):
			return {"ok": false, "doors": [], "problem": "door entry fields invalid"}
		out.append({"b": int(bid), "p": String(pid), "o": bool(o_v), "l": bool(l_v)})
	return {"ok": true, "doors": out, "problem": ""}


static func _parse_roof(raw: Variant) -> Variant:
	if not raw is Dictionary:
		return "not an object"
	var d := raw as Dictionary
	var base_y: Variant = MapDocumentIO._number(d.get("base_y"))
	var ridge_y: Variant = MapDocumentIO._number(d.get("ridge_y"))
	var overhang: Variant = MapDocumentIO._number(d.get("overhang", 0.65))
	var chim: Variant = _parse_vec2(d.get("chimney", [0.0, 0.0]), MAX_PLAN_COORD_M)
	var axis: Variant = d.get("axis", "x")
	if base_y == null or ridge_y == null or overhang == null or chim == null:
		return "numeric field invalid"
	if not axis is String or (String(axis) != "x" and String(axis) != "z"):
		return "axis invalid"
	if (
		absf(float(base_y)) > MapDocument.MAX_ABS_HEIGHT_M
		or absf(float(ridge_y)) > MapDocument.MAX_ABS_HEIGHT_M
		or float(ridge_y) < float(base_y)
		or float(ridge_y) - float(base_y) > MAX_ROOF_RISE_M
	):
		return "roof heights invalid"
	if float(overhang) < 0.0 or float(overhang) > 3.0:
		return "overhang out of range"
	return {
		"base_y": float(base_y),
		"ridge_y": float(ridge_y),
		"overhang": float(overhang),
		"axis": String(axis),
		"chimney": chim as Vector2,
	}


static func _parse_floor(raw: Variant, total_floors: int, seen_idx: Dictionary) -> Variant:
	if not raw is Dictionary:
		return "not an object"
	var d := raw as Dictionary
	var idx: Variant = MapDocumentIO._integer(d.get("index"), 0, total_floors - 1)
	if idx == null or seen_idx.has(idx):
		return "index out of range or repeated"
	seen_idx[idx] = true
	var fy: Variant = MapDocumentIO._number(d.get("floor_y"))
	var ch: Variant = MapDocumentIO._number(d.get("ceiling_h"))
	var thick: Variant = MapDocumentIO._number(
		d.get("slab_thickness", BuildingPlan.DEFAULT_SLAB_THICKNESS)
	)
	if fy == null or ch == null or thick == null:
		return "elevation field not finite"
	if absf(float(fy)) > MapDocument.MAX_ABS_HEIGHT_M or float(ch) < 1.5 or float(ch) > 12.0:
		return "floor_y or ceiling_h out of range"
	if float(thick) < 0.02 or float(thick) > 1.5:
		return "slab_thickness out of range"
	var outline: Variant = _parse_poly(d.get("slab_outline"))
	if outline is String:
		return "slab_outline: %s" % outline
	var openings: Array[PackedVector2Array] = []
	var raw_ops: Variant = d.get("slab_openings", [])
	if not raw_ops is Array or (raw_ops as Array).size() > MAX_OPENINGS_PER_FLOOR:
		return "slab_openings invalid"
	for op_v: Variant in raw_ops as Array:
		var op: Variant = _parse_poly(op_v)
		if op is String:
			return "slab_opening: %s" % op
		openings.append(op as PackedVector2Array)
	var rooms: Variant = _parse_rooms(d.get("rooms", []))
	if rooms is String:
		return rooms
	var walls: Variant = _parse_walls(d.get("walls", []))
	if walls is String:
		return walls
	var lights: Variant = _parse_lights(d.get("lights", []))
	if lights is String:
		return lights
	var out := {
		"index": int(idx),
		"floor_y": float(fy),
		"ceiling_h": float(ch),
		"slab_thickness": float(thick),
		"slab_outline": outline as PackedVector2Array,
		"slab_openings": openings,
		"rooms": rooms,
		"walls": walls,
		"lights": lights,
	}
	if d.has("stairs"):
		var st: Variant = _parse_stairs(d["stairs"])
		if st is String:
			return "stairs: %s" % st
		out["stairs"] = st
	if d.has("props"):
		var props: Variant = _parse_props(d["props"])
		if props is String:
			return "props: %s" % props
		out["props"] = props
	return out


static func _parse_rooms(raw: Variant) -> Variant:
	if not raw is Array or (raw as Array).size() > MAX_ROOMS_PER_FLOOR:
		return "rooms invalid"
	var out: Array[Dictionary] = []
	for item: Variant in raw as Array:
		if not item is Dictionary:
			return "room is not an object"
		var r := item as Dictionary
		var rid: Variant = r.get("id", "")
		var rname: Variant = r.get("name", "")
		var surf: Variant = r.get("surface", "tavern_planks")
		var inter: Variant = r.get("interior", true)
		if (
			not rid is String
			or String(rid).length() > MAX_ID_LEN
			or not rname is String
			or String(rname).length() > MAX_NAME_LEN
			or not surf is String
			or String(surf).length() > MAX_ID_LEN
			or not inter is bool
		):
			return "room metadata invalid"
		var poly: Variant = _parse_poly(r.get("outline"))
		if poly is String:
			return "room outline: %s" % poly
		(
			out
			. append(
				{
					"id": String(rid),
					"name": String(rname),
					"outline": poly,
					"surface": String(surf),
					"interior": bool(inter),
				}
			)
		)
	return out


static func _parse_walls(raw: Variant) -> Variant:
	if not raw is Array or (raw as Array).size() > MAX_WALLS_PER_FLOOR:
		return "walls invalid"
	var out: Array[Dictionary] = []
	for item: Variant in raw as Array:
		if not item is Dictionary:
			return "wall is not an object"
		var w := item as Dictionary
		var wid: Variant = w.get("id", "")
		var wa: Variant = _parse_vec2(w.get("a"), MAX_PLAN_COORD_M)
		var wb: Variant = _parse_vec2(w.get("b"), MAX_PLAN_COORD_M)
		var wh: Variant = MapDocumentIO._number(w.get("height"))
		var wt: Variant = MapDocumentIO._number(w.get("thickness", 0.35))
		var ext: Variant = w.get("exterior", false)
		var style: Variant = w.get("style", "masonry")
		var blocks: Variant = w.get("blocks_sight", true)
		if (
			not wid is String
			or String(wid).length() > MAX_ID_LEN
			or wa == null
			or wb == null
			or wh == null
			or wt == null
			or not ext is bool
			or not blocks is bool
			or not style is String
			or not (String(style) in VALID_WALL_STYLES)
		):
			return "wall entry invalid"
		if float(wh) <= 0.05 or float(wh) > 12.0 or float(wt) <= 0.02 or float(wt) > 3.0:
			return "wall dimensions out of range"
		(
			out
			. append(
				{
					"id": String(wid),
					"a": wa as Vector2,
					"b": wb as Vector2,
					"height": float(wh),
					"thickness": float(wt),
					"exterior": bool(ext),
					"style": String(style),
					"blocks_sight": bool(blocks),
				}
			)
		)
	return out


static func _parse_lights(raw: Variant) -> Variant:
	if not raw is Array or (raw as Array).size() > MAX_LIGHTS_PER_FLOOR:
		return "lights invalid"
	var out: Array[Dictionary] = []
	for item: Variant in raw as Array:
		if not item is Dictionary:
			return "light is not an object"
		var l := item as Dictionary
		var lid: Variant = l.get("id", "")
		var xz: Variant = _parse_vec2(l.get("xz"), MAX_PLAN_COORD_M)
		var rad: Variant = MapDocumentIO._number(l.get("radius"))
		var strength: Variant = MapDocumentIO._number(l.get("strength", 0.9))
		var kind: Variant = l.get("kind", "lamp")
		var col_raw: Variant = l.get("color")
		if (
			not lid is String
			or String(lid).length() > MAX_ID_LEN
			or xz == null
			or rad == null
			or strength == null
			or not kind is String
			or not (String(kind) in VALID_LIGHT_KINDS)
			or not col_raw is Array
			or (col_raw as Array).size() != 3
		):
			return "light entry invalid"
		var ca := col_raw as Array
		var cr: Variant = MapDocumentIO._number(ca[0])
		var cg: Variant = MapDocumentIO._number(ca[1])
		var cb: Variant = MapDocumentIO._number(ca[2])
		if cr == null or cg == null or cb == null:
			return "light color invalid"
		if float(rad) < 0.2 or float(rad) > 30.0 or float(strength) < 0.0 or float(strength) > 2.0:
			return "light range invalid"
		var col := Color(
			clampf(float(cr), 0.0, 1.0), clampf(float(cg), 0.0, 1.0), clampf(float(cb), 0.0, 1.0)
		)
		(
			out
			. append(
				{
					"id": String(lid),
					"xz": xz as Vector2,
					"radius": float(rad),
					"color": col,
					"strength": clampf(float(strength), 0.0, 1.0),
					"kind": String(kind),
				}
			)
		)
	return out


static func _parse_stairs(raw: Variant) -> Variant:
	if not raw is Dictionary:
		return "not an object"
	var st := raw as Dictionary
	var r_raw: Variant = st.get("rect")
	if not r_raw is Array or (r_raw as Array).size() != 4:
		return "rect invalid"
	var ra := r_raw as Array
	var vals: Array[float] = []
	for k in 4:
		var n: Variant = MapDocumentIO._number(ra[k])
		if n == null or absf(float(n)) > MAX_PLAN_COORD_M:
			return "rect value invalid"
		vals.append(float(n))
	if vals[2] <= 0.1 or vals[3] <= 0.1:
		return "rect size invalid"
	var from_y: Variant = MapDocumentIO._number(st.get("from_y"))
	var to_y: Variant = MapDocumentIO._number(st.get("to_y"))
	var dir: Variant = _parse_vec2(st.get("direction", [0.0, -1.0]), 10.0)
	if from_y == null or to_y == null or dir == null:
		return "elevations or direction invalid"
	if (
		absf(float(from_y)) > MapDocument.MAX_ABS_HEIGHT_M
		or absf(float(to_y)) > MapDocument.MAX_ABS_HEIGHT_M
	):
		return "elevations out of range"
	return {
		"rect": Rect2(vals[0], vals[1], vals[2], vals[3]),
		"from_y": float(from_y),
		"to_y": float(to_y),
		"direction": dir as Vector2,
	}


static func _parse_props(raw: Variant) -> Variant:
	if not raw is Array or (raw as Array).size() > MAX_PROPS_PER_FLOOR:
		return "props invalid"
	var out: Array[Dictionary] = []
	for item: Variant in raw as Array:
		if not item is Dictionary:
			return "prop is not an object"
		var pr := item as Dictionary
		var pname: Variant = pr.get("name", "Prop")
		var mat: Variant = pr.get("mat", "wood")
		var bmin: Variant = _parse_vec3(pr.get("min"))
		var bmax: Variant = _parse_vec3(pr.get("max"))
		if (
			not pname is String
			or String(pname).length() > MAX_ID_LEN
			or not mat is String
			or not (String(mat) in VALID_PROP_MATS)
			or bmin == null
			or bmax == null
		):
			return "prop entry invalid"
		(
			out
			. append(
				{
					"name": String(pname),
					"min": bmin as Vector3,
					"max": bmax as Vector3,
					"mat": String(mat),
				}
			)
		)
	return out


static func _parse_portal(raw: Variant, floor_count: int, seen_pids: Dictionary) -> Variant:
	if not raw is Dictionary:
		return "not an object"
	var p := raw as Dictionary
	var pid: Variant = p.get("id")
	if (
		not pid is String
		or String(pid).is_empty()
		or String(pid).length() > MAX_ID_LEN
		or seen_pids.has(pid)
	):
		return "id invalid or duplicate"
	seen_pids[pid] = true
	var kind: Variant = p.get("kind")
	if not kind is String or not (String(kind) in VALID_PORTAL_KINDS):
		return "kind invalid"
	var fi: Variant = MapDocumentIO._integer(p.get("floor"), 0, floor_count - 1)
	var to_fi: Variant = MapDocumentIO._integer(p.get("to_floor", fi), 0, floor_count - 1)
	if fi == null or to_fi == null:
		return "floor out of bounds"
	var pa: Variant = _parse_vec2(p.get("a"), MAX_PLAN_COORD_M)
	var pb: Variant = _parse_vec2(p.get("b"), MAX_PLAN_COORD_M)
	var inw: Variant = _parse_vec2(p.get("inward", [0.0, 0.0]), 10.0)
	var sill: Variant = MapDocumentIO._number(p.get("sill_y", 0.0))
	var head: Variant = MapDocumentIO._number(p.get("head_y", 2.2))
	var open_v: Variant = p.get("open", false)
	var locked_v: Variant = p.get("locked", false)
	var ext_v: Variant = p.get("exterior", false)
	var label_v: Variant = p.get("label", pid)
	if (
		pa == null
		or pb == null
		or inw == null
		or sill == null
		or head == null
		or not open_v is bool
		or not locked_v is bool
		or not ext_v is bool
		or not label_v is String
		or String(label_v).length() > MAX_NAME_LEN
	):
		return "fields invalid"
	if float(sill) < 0.0 or float(head) <= float(sill) or float(head) > 12.0:
		return "sill_y/head_y out of range"
	return {
		"id": String(pid),
		"kind": String(kind),
		"floor": int(fi),
		"to_floor": int(to_fi),
		"a": pa as Vector2,
		"b": pb as Vector2,
		"sill_y": float(sill),
		"head_y": float(head),
		"open": bool(open_v),
		"locked": bool(locked_v),
		"exterior": bool(ext_v),
		"inward": inw as Vector2,
		"label": String(label_v),
	}


static func _parse_door_states(raw: Variant) -> Variant:
	if raw == null:
		return {}
	if not raw is Dictionary:
		return "door_states is not an object"
	var d := raw as Dictionary
	if d.size() > MAX_PORTALS:
		return "too many door_states entries"
	var out := {}
	for key: Variant in d:
		if not key is String or String(key).is_empty() or String(key).length() > MAX_ID_LEN:
			return "door_states key invalid"
		var val: Variant = d[key]
		if not val is Dictionary:
			return "door_states value is not an object"
		var vd := val as Dictionary
		var o_v: Variant = vd.get("open", false)
		var l_v: Variant = vd.get("locked", false)
		if not o_v is bool or not l_v is bool:
			return "door_states open/locked must be bool"
		out[String(key)] = {"open": bool(o_v), "locked": bool(l_v)}
	return out


static func _encode_poly(poly: PackedVector2Array) -> Array:
	var out: Array = []
	for p in poly:
		out.append([_q(p.x), _q(p.y)])
	return out


static func _parse_poly(raw: Variant) -> Variant:
	if not raw is Array:
		return "not an array"
	var arr := raw as Array
	if arr.size() < 3 or arr.size() > MAX_POLY_VERTS:
		return "vertex count must be 3..%d" % MAX_POLY_VERTS
	var poly := PackedVector2Array()
	for item: Variant in arr:
		var pt: Variant = _parse_vec2(item, MAX_PLAN_COORD_M)
		if pt == null:
			return "vertex not finite [x, z]"
		poly.append(pt as Vector2)
	return poly


static func _parse_vec2(raw: Variant, max_abs: float) -> Variant:
	if not raw is Array or (raw as Array).size() != 2:
		return null
	var arr := raw as Array
	var x: Variant = MapDocumentIO._number(arr[0])
	var y: Variant = MapDocumentIO._number(arr[1])
	if x == null or y == null or absf(float(x)) > max_abs or absf(float(y)) > max_abs:
		return null
	return Vector2(float(x), float(y))


static func _parse_vec3(raw: Variant) -> Variant:
	if not raw is Array or (raw as Array).size() != 3:
		return null
	var arr := raw as Array
	var x: Variant = MapDocumentIO._number(arr[0])
	var y: Variant = MapDocumentIO._number(arr[1])
	var z: Variant = MapDocumentIO._number(arr[2])
	if (
		x == null
		or y == null
		or z == null
		or absf(float(x)) > MAX_PLAN_COORD_M
		or absf(float(y)) > MapDocument.MAX_ABS_HEIGHT_M
		or absf(float(z)) > MAX_PLAN_COORD_M
	):
		return null
	return Vector3(float(x), float(y), float(z))


static func _q(v: float) -> float:
	return snappedf(v, 0.0001)
