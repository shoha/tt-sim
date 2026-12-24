class_name TacticalSyncCodec
extends RefCounted

## Strictly validated compact wire codecs for G3 live tactical tabletop sync:
##   - CHANNEL_PING: shared networked pings & GM Focus Beacons
##   - CHANNEL_AOE: live targeting previews (~12 Hz), pinned spell zone add/remove/clear,
##     and late-joiner snapshots
##   - CHANNEL_PINS: numbered map annotations & Room/Trap/Clue/Quest/Secret pins with
##     strict server/GM-side stripping of `gm_only` pins before Player broadcast
##
## Wire framing matches FowSyncCodec:
##   [u8 FORMAT][u8 kind][u32 raw_size, little-endian][zstd(var_to_bytes(payload))]
##
## Security contract:
##   - Every numeric, boolean, string, array, and vector field is type-checked strictly
##     (never cast untrusted Variants like null/Array/Dictionary/NaN/Inf).
##   - All world coordinates are rejected outside [-4096, 4096] m.
##   - Hard caps on compressed bytes (64 KiB), inflated bytes (256 KiB), pinned zones
##     (<= 32), map pins (<= 128), and every string length.
##   - `filter_pins_for_players()` / `encode_pins_snapshot_for_players()` strip all
##     `gm_only: true` pins strictly before encoding so Players never receive secret notes.

enum PingKind { PULSE = 1 }
enum AoeKind { LIVE = 1, PIN_UPSERT = 2, PIN_REMOVE = 3, PIN_CLEAR = 4, SNAPSHOT = 5 }
enum MapPinKind { UPSERT = 1, REMOVE = 2, CLEAR = 3, SNAPSHOT = 4 }

const FORMAT: int = 1
const HEADER_BYTES: int = 6
const COMPRESSION: int = FileAccess.COMPRESSION_ZSTD
const MAX_COMPRESSED_BYTES: int = 64 * 1024
const MAX_RAW_BYTES: int = 256 * 1024

const CHANNEL_PING := "ping"
const CHANNEL_AOE := "aoe"
const CHANNEL_PINS := "pins"

const MAX_COORD_M: float = 4096.0
const MAX_SENDER_NAME_LEN: int = 40
const MAX_PINNED_ZONES: int = AoeTemplate.MAX_PINNED_ZONES
const MAX_MAP_PINS: int = 128
const MAX_PIN_ID_LEN: int = 48
const MAX_PIN_TITLE_LEN: int = 64
const MAX_PIN_BODY_LEN: int = 512
const MAX_PIN_NUMBER: int = 999

const PIN_CATEGORIES: PackedStringArray = ["room", "trap", "clue", "quest", "secret"]

# =============================================================================
# PING CODEC
# =============================================================================


## Encodes a shared ping (or GM focus beacon) into compact wire bytes.
static func encode_ping(
	pos: Vector3, beacon: bool, sender_peer: int, sender_name: String, color_idx: int
) -> PackedByteArray:
	var clean_pos := AoeTemplate.clamp_vec3(pos)
	var clean_name := _sanitize_text(sender_name, MAX_SENDER_NAME_LEN)
	var payload := {
		"pos": [clean_pos.x, clean_pos.y, clean_pos.z],
		"beacon": beacon,
		"peer": maxi(0, sender_peer),
		"name": clean_name,
		"color": posmod(color_idx, ThemeColors.SEATS.size()),
	}
	return _encode_packet(PingKind.PULSE, payload)


## Decodes and strictly validates an untrusted ping packet.
static func decode_ping(bytes: PackedByteArray) -> Dictionary:
	var unpacked := _decode_packet(bytes)
	if String(unpacked["problem"]) != "":
		return unpacked
	if int(unpacked["kind"]) != PingKind.PULSE:
		return _refused("unexpected ping kind %d" % int(unpacked["kind"]))
	var d: Dictionary = unpacked["payload"]
	var pos_res := _read_vec3(d.get("pos", null))
	if not bool(pos_res["ok"]):
		return _refused(String(pos_res["problem"]))
	var beacon_v: Variant = d.get("beacon", null)
	if not beacon_v is bool:
		return _refused("invalid ping beacon flag")
	var peer_v: Variant = d.get("peer", null)
	if not peer_v is int or int(peer_v) < 0:
		return _refused("invalid ping sender peer")
	var name_v: Variant = d.get("name", null)
	if not name_v is String or (name_v as String).length() > MAX_SENDER_NAME_LEN:
		return _refused("invalid ping sender name")
	var color_v: Variant = d.get("color", null)
	if not color_v is int:
		return _refused("invalid ping color index")
	return {
		"kind": PingKind.PULSE,
		"data":
		{
			"position": pos_res["value"] as Vector3,
			"beacon": bool(beacon_v),
			"sender_peer": int(peer_v),
			"sender_name": _sanitize_text(name_v as String, MAX_SENDER_NAME_LEN),
			"color_idx": posmod(int(color_v), ThemeColors.SEATS.size()),
		},
		"problem": "",
	}


# =============================================================================
# AOE TEMPLATE & PINNED ZONE CODEC
# =============================================================================


## Encodes a live AoE targeting preview packet (`active = false` clears remote preview).
static func encode_aoe_live(
	peer_id: int, sender_name: String, active: bool, spec: Dictionary = {}
) -> PackedByteArray:
	var payload := {
		"peer": maxi(0, peer_id),
		"name": _sanitize_text(sender_name, MAX_SENDER_NAME_LEN),
		"active": active,
	}
	if active:
		payload["spec"] = _serialize_aoe_spec(spec)
	return _encode_packet(AoeKind.LIVE, payload)


## Encodes adding or updating a single persistent/pinned spell zone.
static func encode_aoe_pin_upsert(zone: Dictionary) -> PackedByteArray:
	var serialized := _serialize_pinned_zone(zone)
	if serialized.is_empty():
		return PackedByteArray()
	return _encode_packet(AoeKind.PIN_UPSERT, {"zone": serialized})


## Encodes removing one pinned spell zone by id.
static func encode_aoe_pin_remove(zone_id: String) -> PackedByteArray:
	var clean_id := _sanitize_id(zone_id, AoeTemplate.MAX_ID_LEN)
	if clean_id == "":
		return PackedByteArray()
	return _encode_packet(AoeKind.PIN_REMOVE, {"id": clean_id})


## Encodes clearing all pinned spell zones.
static func encode_aoe_pin_clear() -> PackedByteArray:
	return _encode_packet(AoeKind.PIN_CLEAR, {})


## Encodes a full late-joiner snapshot of all pinned zones (capped at MAX_PINNED_ZONES).
static func encode_aoe_snapshot(zones: Array) -> PackedByteArray:
	var out: Array[Dictionary] = []
	for raw in zones:
		if out.size() >= MAX_PINNED_ZONES:
			break
		if raw is Dictionary:
			var ser := _serialize_pinned_zone(raw as Dictionary)
			if not ser.is_empty():
				out.append(ser)
	return _encode_packet(AoeKind.SNAPSHOT, {"zones": out})


## Decodes and strictly validates an untrusted AoE sync packet.
static func decode_aoe(bytes: PackedByteArray) -> Dictionary:
	var unpacked := _decode_packet(bytes)
	if String(unpacked["problem"]) != "":
		return unpacked
	var kind := int(unpacked["kind"])
	var d: Dictionary = unpacked["payload"]
	match kind:
		AoeKind.LIVE:
			return _validate_aoe_live(d)
		AoeKind.PIN_UPSERT:
			var z_res := _validate_pinned_zone(d.get("zone", null))
			if not bool(z_res["ok"]):
				return _refused(String(z_res["problem"]))
			return {"kind": AoeKind.PIN_UPSERT, "data": {"zone": z_res["value"]}, "problem": ""}
		AoeKind.PIN_REMOVE:
			var id_v: Variant = d.get("id", null)
			if not _is_valid_id(id_v, AoeTemplate.MAX_ID_LEN):
				return _refused("invalid pinned zone id")
			return {"kind": AoeKind.PIN_REMOVE, "data": {"id": String(id_v)}, "problem": ""}
		AoeKind.PIN_CLEAR:
			return {"kind": AoeKind.PIN_CLEAR, "data": {}, "problem": ""}
		AoeKind.SNAPSHOT:
			var raw_list: Variant = d.get("zones", null)
			if not raw_list is Array:
				return _refused("invalid aoe snapshot zones list")
			var arr := raw_list as Array
			if arr.size() > MAX_PINNED_ZONES:
				return _refused("aoe snapshot exceeds max %d zones" % MAX_PINNED_ZONES)
			var zones: Array[Dictionary] = []
			for entry in arr:
				var z_res := _validate_pinned_zone(entry)
				if not bool(z_res["ok"]):
					return _refused(String(z_res["problem"]))
				zones.append(z_res["value"] as Dictionary)
			return {"kind": AoeKind.SNAPSHOT, "data": {"zones": zones}, "problem": ""}
	return _refused("unknown aoe packet kind %d" % kind)


static func _validate_aoe_live(d: Dictionary) -> Dictionary:
	var peer_v: Variant = d.get("peer", null)
	if not peer_v is int or int(peer_v) < 0:
		return _refused("invalid aoe live peer")
	var name_v: Variant = d.get("name", null)
	if not name_v is String or (name_v as String).length() > MAX_SENDER_NAME_LEN:
		return _refused("invalid aoe live sender name")
	var active_v: Variant = d.get("active", null)
	if not active_v is bool:
		return _refused("invalid aoe live active flag")
	var spec := {}
	if bool(active_v):
		var s_res := _validate_aoe_spec(d.get("spec", null))
		if not bool(s_res["ok"]):
			return _refused(String(s_res["problem"]))
		spec = s_res["value"] as Dictionary
	return {
		"kind": AoeKind.LIVE,
		"data":
		{
			"peer": int(peer_v),
			"name": _sanitize_text(name_v as String, MAX_SENDER_NAME_LEN),
			"active": bool(active_v),
			"spec": spec,
		},
		"problem": "",
	}


static func _serialize_aoe_spec(spec: Dictionary) -> Dictionary:
	var origin: Vector3 = AoeTemplate.clamp_vec3(spec.get("origin", Vector3.ZERO))
	return {
		"shape": clampi(int(spec.get("shape", AoeTemplate.Shape.SPHERE)), 0, AoeTemplate.Shape.RAY),
		"origin": [origin.x, origin.y, origin.z],
		"radius":
		clampf(float(spec.get("radius", 1.0)), AoeTemplate.MIN_RADIUS_M, AoeTemplate.MAX_RADIUS_M),
		"yaw": wrapf(float(spec.get("yaw", 0.0)), -PI, PI),
		"angle_deg":
		clampf(
			float(spec.get("angle_deg", AoeTemplate.DEFAULT_CONE_ANGLE_DEG)),
			AoeTemplate.MIN_CONE_ANGLE_DEG,
			AoeTemplate.MAX_CONE_ANGLE_DEG
		),
		"width":
		clampf(
			float(spec.get("width", AoeTemplate.DEFAULT_RAY_WIDTH_M)),
			AoeTemplate.MIN_WIDTH_M,
			AoeTemplate.MAX_WIDTH_M
		),
		"height":
		clampf(
			float(spec.get("height", AoeTemplate.DEFAULT_CYLINDER_HEIGHT_M)),
			AoeTemplate.MIN_HEIGHT_M,
			AoeTemplate.MAX_HEIGHT_M
		),
		"anchored_edge": bool(spec.get("anchored_edge", true)),
	}


static func _validate_aoe_spec(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {"ok": false, "problem": "aoe spec is not a dictionary"}
	var d := raw as Dictionary
	var shape_v: Variant = d.get("shape", null)
	if (
		not shape_v is int
		or int(shape_v) < AoeTemplate.Shape.SPHERE
		or int(shape_v) > AoeTemplate.Shape.RAY
	):
		return {"ok": false, "problem": "invalid aoe shape"}
	var origin_res := _read_vec3(d.get("origin", null))
	if not bool(origin_res["ok"]):
		return origin_res
	var rad_v: Variant = d.get("radius", null)
	if not _is_finite_number(rad_v):
		return {"ok": false, "problem": "invalid aoe radius"}
	var rad := float(rad_v)
	if rad < AoeTemplate.MIN_RADIUS_M or rad > AoeTemplate.MAX_RADIUS_M:
		return {"ok": false, "problem": "aoe radius out of range"}
	var yaw_v: Variant = d.get("yaw", null)
	if not _is_finite_number(yaw_v):
		return {"ok": false, "problem": "invalid aoe yaw"}
	var ang_v: Variant = d.get("angle_deg", null)
	if not _is_finite_number(ang_v):
		return {"ok": false, "problem": "invalid aoe angle_deg"}
	var ang := float(ang_v)
	if ang < AoeTemplate.MIN_CONE_ANGLE_DEG or ang > AoeTemplate.MAX_CONE_ANGLE_DEG:
		return {"ok": false, "problem": "aoe angle_deg out of range"}
	var w_v: Variant = d.get("width", null)
	if not _is_finite_number(w_v):
		return {"ok": false, "problem": "invalid aoe width"}
	var w := float(w_v)
	if w < AoeTemplate.MIN_WIDTH_M or w > AoeTemplate.MAX_WIDTH_M:
		return {"ok": false, "problem": "aoe width out of range"}
	var h_v: Variant = d.get("height", null)
	if not _is_finite_number(h_v):
		return {"ok": false, "problem": "invalid aoe height"}
	var h := float(h_v)
	if h < AoeTemplate.MIN_HEIGHT_M or h > AoeTemplate.MAX_HEIGHT_M:
		return {"ok": false, "problem": "aoe height out of range"}
	var edge_v: Variant = d.get("anchored_edge", null)
	if not edge_v is bool:
		return {"ok": false, "problem": "invalid aoe anchored_edge flag"}
	return {
		"ok": true,
		"value":
		{
			"shape": int(shape_v),
			"origin": origin_res["value"] as Vector3,
			"radius": rad,
			"yaw": wrapf(float(yaw_v), -PI, PI),
			"angle_deg": ang,
			"width": w,
			"height": h,
			"anchored_edge": bool(edge_v),
		},
	}


static func _serialize_pinned_zone(zone: Dictionary) -> Dictionary:
	var id := _sanitize_id(String(zone.get("id", "")), AoeTemplate.MAX_ID_LEN)
	if id == "":
		return {}
	var spec: Variant = zone.get("spec", {})
	if not spec is Dictionary:
		return {}
	return {
		"id": id,
		"label": _sanitize_text(String(zone.get("label", "")), AoeTemplate.MAX_LABEL_LEN),
		"tint": AoeTemplate.sanitize_tint(zone.get("tint", AoeTemplate.DEFAULT_TINT)),
		"owner_peer": maxi(0, int(zone.get("owner_peer", 0))),
		"spec": _serialize_aoe_spec(spec as Dictionary),
	}


static func _validate_pinned_zone(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {"ok": false, "problem": "pinned zone is not a dictionary"}
	var d := raw as Dictionary
	var id_v: Variant = d.get("id", null)
	if not _is_valid_id(id_v, AoeTemplate.MAX_ID_LEN):
		return {"ok": false, "problem": "invalid pinned zone id"}
	var label_v: Variant = d.get("label", null)
	if not label_v is String or (label_v as String).length() > AoeTemplate.MAX_LABEL_LEN:
		return {"ok": false, "problem": "invalid pinned zone label"}
	var tint_v: Variant = d.get("tint", null)
	if not tint_v is String or not AoeTemplate.ALLOWED_TINTS.has(tint_v as String):
		return {"ok": false, "problem": "invalid pinned zone tint"}
	var owner_v: Variant = d.get("owner_peer", null)
	if not owner_v is int or int(owner_v) < 0:
		return {"ok": false, "problem": "invalid pinned zone owner_peer"}
	var spec_res := _validate_aoe_spec(d.get("spec", null))
	if not bool(spec_res["ok"]):
		return spec_res
	return {
		"ok": true,
		"value":
		{
			"id": String(id_v),
			"label": _sanitize_text(label_v as String, AoeTemplate.MAX_LABEL_LEN),
			"tint": tint_v as String,
			"owner_peer": int(owner_v),
			"spec": spec_res["value"] as Dictionary,
		},
	}


# =============================================================================
# MAP PINS CODEC (WITH STRICT GM-ONLY STRIPPING)
# =============================================================================


## Strictly strips all `gm_only: true` pins from `pins` before transmitting to Players.
## Returns a brand-new array of duplicated shared pins so callers can never leak secret notes.
static func filter_pins_for_players(pins: Array) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for raw in pins:
		if out.size() >= MAX_MAP_PINS:
			break
		if not raw is Dictionary:
			continue
		var p := raw as Dictionary
		if bool(p.get("gm_only", false)):
			continue
		var copy := p.duplicate(true)
		copy["gm_only"] = false
		out.append(copy)
	return out


## Encodes a single shared pin upsert for Players. Refuses (returns empty PackedByteArray)
## if `pin.gm_only` is true, guaranteeing a GM-only pin can NEVER be encoded for Players.
static func encode_pin_upsert_for_players(pin: Dictionary) -> PackedByteArray:
	if bool(pin.get("gm_only", false)):
		return PackedByteArray()
	var serialized := _serialize_pin(pin, true)
	if serialized.is_empty():
		return PackedByteArray()
	return _encode_packet(MapPinKind.UPSERT, {"pin": serialized})


## Encodes a pin upsert sent from a Client to the Host (always forces `gm_only = false`).
static func encode_client_pin_upsert(pin: Dictionary) -> PackedByteArray:
	var serialized := _serialize_pin(pin, true)
	if serialized.is_empty():
		return PackedByteArray()
	return _encode_packet(MapPinKind.UPSERT, {"pin": serialized})


## Encodes removing a single map pin by id.
static func encode_pin_remove(pin_id: String) -> PackedByteArray:
	var clean_id := _sanitize_id(pin_id, MAX_PIN_ID_LEN)
	if clean_id == "":
		return PackedByteArray()
	return _encode_packet(MapPinKind.REMOVE, {"id": clean_id})


## Encodes clearing all shared map pins.
static func encode_pin_clear() -> PackedByteArray:
	return _encode_packet(MapPinKind.CLEAR, {})


## Encodes a full map pins snapshot strictly stripped of all `gm_only` pins for Player peers.
static func encode_pins_snapshot_for_players(pins: Array) -> PackedByteArray:
	var safe_pins := filter_pins_for_players(pins)
	var out: Array[Dictionary] = []
	for p in safe_pins:
		var ser := _serialize_pin(p, true)
		if not ser.is_empty():
			out.append(ser)
	return _encode_packet(MapPinKind.SNAPSHOT, {"pins": out})


## Decodes and strictly validates an untrusted map pin sync packet.
static func decode_pins(bytes: PackedByteArray) -> Dictionary:
	var unpacked := _decode_packet(bytes)
	if String(unpacked["problem"]) != "":
		return unpacked
	var kind := int(unpacked["kind"])
	var d: Dictionary = unpacked["payload"]
	match kind:
		MapPinKind.UPSERT:
			var res := _validate_pin(d.get("pin", null))
			if not bool(res["ok"]):
				return _refused(String(res["problem"]))
			return {"kind": MapPinKind.UPSERT, "data": {"pin": res["value"]}, "problem": ""}
		MapPinKind.REMOVE:
			var id_v: Variant = d.get("id", null)
			if not _is_valid_id(id_v, MAX_PIN_ID_LEN):
				return _refused("invalid map pin id")
			return {"kind": MapPinKind.REMOVE, "data": {"id": String(id_v)}, "problem": ""}
		MapPinKind.CLEAR:
			return {"kind": MapPinKind.CLEAR, "data": {}, "problem": ""}
		MapPinKind.SNAPSHOT:
			var raw_list: Variant = d.get("pins", null)
			if not raw_list is Array:
				return _refused("invalid map pins snapshot list")
			var arr := raw_list as Array
			if arr.size() > MAX_MAP_PINS:
				return _refused("map pins snapshot exceeds max %d" % MAX_MAP_PINS)
			var pins: Array[Dictionary] = []
			for entry in arr:
				var res := _validate_pin(entry)
				if not bool(res["ok"]):
					return _refused(String(res["problem"]))
				pins.append(res["value"] as Dictionary)
			return {"kind": MapPinKind.SNAPSHOT, "data": {"pins": pins}, "problem": ""}
	return _refused("unknown map pins packet kind %d" % kind)


static func _serialize_pin(pin: Dictionary, force_public: bool) -> Dictionary:
	var id := _sanitize_id(String(pin.get("id", "")), MAX_PIN_ID_LEN)
	if id == "":
		return {}
	var pos: Vector3 = AoeTemplate.clamp_vec3(pin.get("position", Vector3.ZERO))
	var cat := String(pin.get("category", "room"))
	if not PIN_CATEGORIES.has(cat):
		cat = "room"
	return {
		"id": id,
		"pos": [pos.x, pos.y, pos.z],
		"title": _sanitize_text(String(pin.get("title", "")), MAX_PIN_TITLE_LEN),
		"body": _sanitize_multiline(String(pin.get("body", "")), MAX_PIN_BODY_LEN),
		"category": cat,
		"number": clampi(int(pin.get("number", 0)), 0, MAX_PIN_NUMBER),
		"gm_only": false if force_public else bool(pin.get("gm_only", false)),
		"author_peer": maxi(0, int(pin.get("author_peer", 0))),
		"author_name": _sanitize_text(String(pin.get("author_name", "")), MAX_SENDER_NAME_LEN),
	}


static func _validate_pin(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return {"ok": false, "problem": "map pin is not a dictionary"}
	var d := raw as Dictionary
	var id_v: Variant = d.get("id", null)
	if not _is_valid_id(id_v, MAX_PIN_ID_LEN):
		return {"ok": false, "problem": "invalid map pin id"}
	var pos_res := _read_vec3(d.get("pos", null))
	if not bool(pos_res["ok"]):
		return pos_res
	var title_v: Variant = d.get("title", null)
	if not title_v is String or (title_v as String).length() > MAX_PIN_TITLE_LEN:
		return {"ok": false, "problem": "invalid map pin title"}
	var body_v: Variant = d.get("body", null)
	if not body_v is String or (body_v as String).length() > MAX_PIN_BODY_LEN:
		return {"ok": false, "problem": "invalid map pin body"}
	var cat_v: Variant = d.get("category", null)
	if not cat_v is String or not PIN_CATEGORIES.has(cat_v as String):
		return {"ok": false, "problem": "invalid map pin category"}
	var num_v: Variant = d.get("number", null)
	if not num_v is int or int(num_v) < 0 or int(num_v) > MAX_PIN_NUMBER:
		return {"ok": false, "problem": "invalid map pin number"}
	var gm_v: Variant = d.get("gm_only", null)
	if not gm_v is bool:
		return {"ok": false, "problem": "invalid map pin gm_only flag"}
	var peer_v: Variant = d.get("author_peer", null)
	if not peer_v is int or int(peer_v) < 0:
		return {"ok": false, "problem": "invalid map pin author_peer"}
	var aname_v: Variant = d.get("author_name", null)
	if not aname_v is String or (aname_v as String).length() > MAX_SENDER_NAME_LEN:
		return {"ok": false, "problem": "invalid map pin author_name"}
	return {
		"ok": true,
		"value":
		{
			"id": String(id_v),
			"position": pos_res["value"] as Vector3,
			"title": _sanitize_text(title_v as String, MAX_PIN_TITLE_LEN),
			"body": _sanitize_multiline(body_v as String, MAX_PIN_BODY_LEN),
			"category": cat_v as String,
			"number": int(num_v),
			"gm_only": bool(gm_v),
			"author_peer": int(peer_v),
			"author_name": _sanitize_text(aname_v as String, MAX_SENDER_NAME_LEN),
		},
	}


# =============================================================================
# SHARED BINARY FRAMING & PRIMITIVE VALIDATORS
# =============================================================================


static func _encode_packet(kind: int, payload: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(payload)
	var out := PackedByteArray()
	out.resize(HEADER_BYTES)
	out.encode_u8(0, FORMAT)
	out.encode_u8(1, kind)
	out.encode_u32(2, raw.size())
	out.append_array(raw.compress(COMPRESSION))
	return out


static func _decode_packet(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return _refused("tactical packet too short (%d bytes)" % bytes.size())
	if bytes.size() > MAX_COMPRESSED_BYTES:
		return _refused("tactical packet too large (%d bytes)" % bytes.size())
	if bytes.decode_u8(0) != FORMAT:
		return _refused("tactical format %d != %d" % [bytes.decode_u8(0), FORMAT])
	var kind := bytes.decode_u8(1)
	var raw_size := bytes.decode_u32(2)
	if raw_size < 1 or raw_size > MAX_RAW_BYTES:
		return _refused("tactical raw size %d out of range" % raw_size)
	var raw := bytes.slice(HEADER_BYTES).decompress(raw_size, COMPRESSION)
	if raw.size() != raw_size:
		return _refused("tactical inflate size mismatch (%d != %d)" % [raw.size(), raw_size])
	var parsed: Variant = bytes_to_var(raw)
	if not parsed is Dictionary:
		return _refused("tactical payload is not a dictionary")
	return {"kind": kind, "payload": parsed as Dictionary, "problem": ""}


static func _read_vec3(raw: Variant) -> Dictionary:
	if not raw is Array or (raw as Array).size() != 3:
		return {"ok": false, "problem": "invalid 3D coordinate array"}
	var arr := raw as Array
	for i in 3:
		if not _is_finite_number(arr[i]):
			return {"ok": false, "problem": "non-finite coordinate component"}
	var v := Vector3(float(arr[0]), float(arr[1]), float(arr[2]))
	if absf(v.x) > MAX_COORD_M or absf(v.y) > MAX_COORD_M or absf(v.z) > MAX_COORD_M:
		return {"ok": false, "problem": "coordinate exceeds %.0f m bound" % MAX_COORD_M}
	return {"ok": true, "value": v}


static func _is_finite_number(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))


static func _is_valid_id(v: Variant, max_len: int) -> bool:
	if not v is String:
		return false
	var raw := v as String
	if raw.is_empty() or raw.length() > max_len:
		return false
	return raw.strip_edges() == raw


static func _sanitize_id(s: String, max_len: int) -> String:
	var clean := s.strip_edges()
	if clean.length() > max_len:
		clean = clean.left(max_len)
	return clean


static func _sanitize_text(s: String, max_len: int) -> String:
	var clean := s.replace("\r", " ").replace("\n", " ").strip_edges()
	if clean.length() > max_len:
		clean = clean.left(max_len)
	return clean


static func _sanitize_multiline(s: String, max_len: int) -> String:
	var clean := s.replace("\r\n", "\n").replace("\r", "\n").strip_edges()
	if clean.length() > max_len:
		clean = clean.left(max_len)
	return clean


static func _refused(reason: String) -> Dictionary:
	return {"kind": -1, "data": {}, "problem": reason}
