class_name CameraBookmarks
extends RefCounted

## Director's Cut Camera Bookmarks model, sanitizer, and hardened P2P pull wire codec.
##
## Stores up to MAX_BOOKMARKS (32) named camera poses across all three Play lenses:
##   - "ortho"       (OrbitView: orthographic tabletop pivot, yaw, pitch, ortho_size)
##   - "perspective" (PerspectiveOrbitView: elevated tabletop pivot, yaw, pitch, zoom/distance)
##   - "eye"         (EyeView: street-level 1.6 m walker foot/eye_pos, yaw, pitch, lens fov)
##
## Pure RefCounted so bookmark CRUD, pose sanitization, persistence roundtrips, and hostile
## P2P camera-pull validation are unit-tested cleanly without a scene tree.

signal changed

const FORMAT := 1
const PACKET_KIND_PULL := 1
const HEADER_BYTES := 6
const COMPRESSION := FileAccess.COMPRESSION_ZSTD
const MAX_COMPRESSED_BYTES := 4 * 1024
const MAX_RAW_BYTES := 16 * 1024

const MAX_BOOKMARKS := 32
const MAX_ID_LEN := 48
const MAX_LABEL_LEN := 64
const MAX_COORD_M := 4096.0
const MAX_ABS_YAW_DEG := 3600.0
const MIN_ORTHO_SIZE := 1.0
const MAX_ORTHO_SIZE := 1024.0
const DEFAULT_ORTHO_SIZE := 14.0
const MIN_DISTANCE := 0.5
const MAX_DISTANCE := 4096.0
const DEFAULT_DISTANCE := 21.5
const MIN_TRANSITION_S := 0.0
const MAX_TRANSITION_S := 5.0
const DEFAULT_TRANSITION_S := 1.2

const MODE_ORTHO := "ortho"
const MODE_PERSPECTIVE := "perspective"
const MODE_EYE := "eye"
const ALLOWED_MODES: PackedStringArray = [MODE_ORTHO, MODE_PERSPECTIVE, MODE_EYE]

const MODE_LABELS := {
	MODE_ORTHO: "Ortho",
	MODE_PERSPECTIVE: "Tabletop",
	MODE_EYE: "Eye",
}

var _bookmarks: Array[Dictionary] = []
var _seq: int = 0


## Returns a deep copy of all stored bookmarks in display / hotkey order.
func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for bm in _bookmarks:
		out.append(bm.duplicate(true))
	return out


func count() -> int:
	return _bookmarks.size()


func is_full() -> bool:
	return _bookmarks.size() >= MAX_BOOKMARKS


## Returns a copy of the bookmark matching `bookmark_id`, or empty Dictionary if missing.
func get_bookmark(bookmark_id: String) -> Dictionary:
	for bm in _bookmarks:
		if String(bm["id"]) == bookmark_id:
			return bm.duplicate(true)
	return {}


## Returns a copy of the bookmark at 0-based `index` (for 1-9 quick-jump hotkeys), or empty.
func get_at(index: int) -> Dictionary:
	if index < 0 or index >= _bookmarks.size():
		return {}
	return _bookmarks[index].duplicate(true)


## Adds a new bookmark (auto-generating an id if empty). Returns the stored copy, or empty if
## at MAX_BOOKMARKS or invalid.
func add_bookmark(raw: Dictionary) -> Dictionary:
	if _bookmarks.size() >= MAX_BOOKMARKS:
		return {}
	var candidate := raw.duplicate(true)
	var id_raw := String(candidate.get("id", "")).strip_edges()
	if id_raw.is_empty():
		candidate["id"] = _next_id()
	else:
		# Avoid duplicate IDs by generating a fresh one if already taken.
		if not get_bookmark(id_raw).is_empty():
			candidate["id"] = _next_id()
	var checked := sanitize_bookmark(candidate, false)
	if not bool(checked["ok"]):
		return {}
	var bm: Dictionary = checked["bookmark"]
	_bookmarks.append(bm)
	changed.emit()
	return bm.duplicate(true)


## Updates an existing bookmark's label and/or camera pose fields in place.
## Returns the updated bookmark copy, or empty if not found or invalid.
func update_bookmark(bookmark_id: String, patch: Dictionary) -> Dictionary:
	for i in _bookmarks.size():
		if String(_bookmarks[i]["id"]) == bookmark_id:
			var merged := _bookmarks[i].duplicate(true)
			for key in patch:
				if String(key) != "id":
					merged[key] = patch[key]
			var checked := sanitize_bookmark(merged, false)
			if not bool(checked["ok"]):
				return {}
			_bookmarks[i] = checked["bookmark"]
			changed.emit()
			return _bookmarks[i].duplicate(true)
	return {}


## Renames an existing bookmark. Returns true on change.
func rename_bookmark(bookmark_id: String, new_label: String) -> bool:
	var clean := new_label.strip_edges().left(MAX_LABEL_LEN)
	if clean.is_empty():
		return false
	for i in _bookmarks.size():
		if String(_bookmarks[i]["id"]) == bookmark_id:
			if String(_bookmarks[i]["label"]) == clean:
				return false
			_bookmarks[i]["label"] = clean
			changed.emit()
			return true
	return false


## Deletes a bookmark by ID. Returns true if removed.
func remove_bookmark(bookmark_id: String) -> bool:
	for i in _bookmarks.size():
		if String(_bookmarks[i]["id"]) == bookmark_id:
			_bookmarks.remove_at(i)
			changed.emit()
			return true
	return false


## Removes all bookmarks.
func clear() -> void:
	if _bookmarks.is_empty():
		return
	_bookmarks.clear()
	changed.emit()


## Serializes all bookmarks to JSON-safe Dictionaries (Vector3s as {"x","y","z"}) for LevelData.
func to_serialized_array() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for bm in _bookmarks:
		out.append(serialize_bookmark(bm))
	return out


## Replaces stored bookmarks from an untrusted Array (e.g. LevelData.camera_bookmarks).
func load_from_array(raw: Variant) -> void:
	_bookmarks.clear()
	_seq = 0
	if not raw is Array:
		changed.emit()
		return
	var seen_ids := {}
	for entry in raw as Array:
		if _bookmarks.size() >= MAX_BOOKMARKS:
			break
		if not entry is Dictionary:
			continue
		var checked := sanitize_bookmark(entry as Dictionary, false)
		if not bool(checked["ok"]):
			continue
		var bm: Dictionary = checked["bookmark"]
		var bid := String(bm["id"])
		if seen_ids.has(bid):
			continue
		seen_ids[bid] = true
		_bookmarks.append(bm)
		_advance_seq_past(bid)
	changed.emit()


## Converts a runtime bookmark (Vector3 fields) to a JSON-safe Dictionary.
static func serialize_bookmark(bm: Dictionary) -> Dictionary:
	var target: Vector3 = bm.get("target", Vector3.ZERO) as Vector3
	var eye_pos: Vector3 = bm.get("eye_pos", Vector3.ZERO) as Vector3
	return {
		"id": String(bm.get("id", "")),
		"label": String(bm.get("label", "View")),
		"mode": String(bm.get("mode", MODE_ORTHO)),
		"target": {"x": target.x, "y": target.y, "z": target.z},
		"eye_pos": {"x": eye_pos.x, "y": eye_pos.y, "z": eye_pos.z},
		"yaw": float(bm.get("yaw", CameraRig.HOME_YAW)),
		"pitch": float(bm.get("pitch", CameraRig.HOME_PITCH)),
		"ortho_size": float(bm.get("ortho_size", DEFAULT_ORTHO_SIZE)),
		"distance": float(bm.get("distance", DEFAULT_DISTANCE)),
		"fov": float(bm.get("fov", EyeRig.FOV_DEFAULT)),
		"transition_sec": float(bm.get("transition_sec", DEFAULT_TRANSITION_S)),
	}


## Validates and normalizes a bookmark / camera pose dictionary.
## When `strict_wire` is true (untrusted P2P packets), rejects out-of-range coordinates,
## non-finite floats, wrong types, invalid modes, and oversized raw strings instead of clamping.
## Returns {"ok": bool, "bookmark": Dictionary, "problem": String}.
static func sanitize_bookmark(raw: Variant, strict_wire: bool = true) -> Dictionary:
	if not raw is Dictionary:
		return {"ok": false, "bookmark": {}, "problem": "bookmark must be a Dictionary"}
	var d := raw as Dictionary

	var strs := _parse_bookmark_strings(d, strict_wire)
	if not bool(strs["ok"]):
		return {"ok": false, "bookmark": {}, "problem": String(strs["problem"])}
	var clean_id: String = strs["id"]
	var clean_label: String = strs["label"]
	var mode: String = strs["mode"]

	# Target Vector3 validation.
	var target_res := _parse_vec3(d.get("target", Vector3.ZERO), strict_wire)
	if not bool(target_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "target: " + String(target_res["problem"])}
	var target: Vector3 = target_res["value"]

	# Eye position Vector3 validation.
	var eye_res := _parse_vec3(d.get("eye_pos", target), strict_wire)
	if not bool(eye_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "eye_pos: " + String(eye_res["problem"])}
	var eye_pos: Vector3 = eye_res["value"]

	# Yaw validation.
	var yaw_res := _parse_finite_float(d.get("yaw", CameraRig.HOME_YAW))
	if not bool(yaw_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "yaw must be finite number"}
	var raw_yaw := float(yaw_res["value"])
	if strict_wire and absf(raw_yaw) > MAX_ABS_YAW_DEG:
		return {"ok": false, "bookmark": {}, "problem": "yaw out of range"}
	var yaw := CameraRig.wrap_deg(raw_yaw)

	# Pitch validation (mode-dependent range).
	var default_pitch := EyeRig.PITCH_ENTRY if mode == MODE_EYE else CameraRig.HOME_PITCH
	var pitch_res := _parse_finite_float(d.get("pitch", default_pitch))
	if not bool(pitch_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "pitch must be finite number"}
	var raw_pitch := float(pitch_res["value"])
	var pitch_min := EyeRig.PITCH_MIN if mode == MODE_EYE else CameraRig.MIN_PITCH
	var pitch_max := EyeRig.PITCH_MAX if mode == MODE_EYE else CameraRig.TOP_DOWN_PITCH
	if strict_wire and (raw_pitch < pitch_min - 0.5 or raw_pitch > pitch_max + 0.5):
		return {"ok": false, "bookmark": {}, "problem": "pitch out of range for mode"}
	var pitch := clampf(raw_pitch, pitch_min, pitch_max)

	# Ortho size / zoom validation.
	var size_res := _parse_finite_float(d.get("ortho_size", DEFAULT_ORTHO_SIZE))
	if not bool(size_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "ortho_size must be finite number"}
	var raw_size := float(size_res["value"])
	if strict_wire and (raw_size < MIN_ORTHO_SIZE or raw_size > MAX_ORTHO_SIZE):
		return {"ok": false, "bookmark": {}, "problem": "ortho_size out of range"}
	var ortho_size := clampf(raw_size, MIN_ORTHO_SIZE, MAX_ORTHO_SIZE)

	# Perspective distance validation.
	var default_dist := (
		PerspectiveOrbitView.distance_for_size(ortho_size)
		if mode == MODE_PERSPECTIVE
		else DEFAULT_DISTANCE
	)
	var dist_res := _parse_finite_float(d.get("distance", default_dist))
	if not bool(dist_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "distance must be finite number"}
	var raw_dist := float(dist_res["value"])
	if strict_wire and (raw_dist < MIN_DISTANCE or raw_dist > MAX_DISTANCE):
		return {"ok": false, "bookmark": {}, "problem": "distance out of range"}
	var distance := clampf(raw_dist, MIN_DISTANCE, MAX_DISTANCE)

	# Lens FOV validation (EyeView).
	var fov_res := _parse_finite_float(d.get("fov", EyeRig.FOV_DEFAULT))
	if not bool(fov_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "fov must be finite number"}
	var raw_fov := float(fov_res["value"])
	if strict_wire and (raw_fov < 20.0 or raw_fov > EyeRig.FOV_CEILING):
		return {"ok": false, "bookmark": {}, "problem": "fov out of range"}
	var fov := EyeRig.clamp_lens(raw_fov)

	# Transition duration validation.
	var trans_res := _parse_finite_float(d.get("transition_sec", DEFAULT_TRANSITION_S))
	if not bool(trans_res["ok"]):
		return {"ok": false, "bookmark": {}, "problem": "transition_sec must be finite number"}
	var raw_trans := float(trans_res["value"])
	if strict_wire and (raw_trans < MIN_TRANSITION_S or raw_trans > MAX_TRANSITION_S):
		return {"ok": false, "bookmark": {}, "problem": "transition_sec out of range"}
	var transition_sec := clampf(raw_trans, MIN_TRANSITION_S, MAX_TRANSITION_S)

	return {
		"ok": true,
		"problem": "",
		"bookmark":
		{
			"id": clean_id,
			"label": clean_label,
			"mode": mode,
			"target": target,
			"eye_pos": eye_pos,
			"yaw": yaw,
			"pitch": pitch,
			"ortho_size": ortho_size,
			"distance": distance,
			"fov": fov,
			"transition_sec": transition_sec,
		},
	}


## Encodes a GM "Show Table" camera pull pose into a compact zstd-compressed binary packet.
static func encode_pull_packet(pose: Dictionary) -> PackedByteArray:
	var checked := sanitize_bookmark(pose, false)
	if not bool(checked["ok"]):
		return PackedByteArray()
	var payload := serialize_bookmark(checked["bookmark"])
	var raw := var_to_bytes(payload)
	if raw.is_empty() or raw.size() > MAX_RAW_BYTES:
		return PackedByteArray()
	var compressed := raw.compress(COMPRESSION)
	if compressed.is_empty() or compressed.size() > MAX_COMPRESSED_BYTES:
		return PackedByteArray()
	var out := PackedByteArray()
	out.resize(HEADER_BYTES)
	out[0] = FORMAT
	out[1] = PACKET_KIND_PULL
	out.encode_u32(2, raw.size())
	out.append_array(compressed)
	return out


## Strictly decodes and validates an untrusted P2P camera-pull packet.
## Returns {"ok": bool, "pose": Dictionary, "problem": String}.
static func decode_pull_packet(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return {"ok": false, "pose": {}, "problem": "packet truncated"}
	if bytes.size() > HEADER_BYTES + MAX_COMPRESSED_BYTES:
		return {"ok": false, "pose": {}, "problem": "packet exceeds compressed cap"}
	if bytes[0] != FORMAT:
		return {"ok": false, "pose": {}, "problem": "unsupported packet format"}
	if bytes[1] != PACKET_KIND_PULL:
		return {"ok": false, "pose": {}, "problem": "unexpected packet kind"}
	var raw_len := bytes.decode_u32(2)
	if raw_len == 0 or raw_len > MAX_RAW_BYTES:
		return {"ok": false, "pose": {}, "problem": "uncompressed size out of bounds"}
	var body := bytes.slice(HEADER_BYTES)
	var raw := body.decompress(raw_len, COMPRESSION)
	if raw.size() != raw_len:
		return {"ok": false, "pose": {}, "problem": "decompression failed"}
	var parsed: Variant = bytes_to_var(raw)
	var checked := sanitize_bookmark(parsed, true)
	if not bool(checked["ok"]):
		return {"ok": false, "pose": {}, "problem": String(checked["problem"])}
	return {"ok": true, "pose": checked["bookmark"], "problem": ""}


static func _parse_bookmark_strings(d: Dictionary, strict_wire: bool) -> Dictionary:
	var id_v: Variant = d.get("id", "")
	if not id_v is String:
		return {"ok": false, "problem": "id must be String"}
	var raw_id := id_v as String
	if strict_wire:
		if raw_id.length() > MAX_ID_LEN:
			return {"ok": false, "problem": "id exceeds max length"}
		if raw_id != raw_id.strip_edges():
			return {"ok": false, "problem": "id has padding whitespace"}
	var clean_id := raw_id.strip_edges().left(MAX_ID_LEN)
	if not strict_wire and clean_id.is_empty():
		return {"ok": false, "problem": "empty bookmark id"}

	var label_v: Variant = d.get("label", "View")
	if not label_v is String:
		return {"ok": false, "problem": "label must be String"}
	var raw_label := label_v as String
	if strict_wire:
		if raw_label.length() > MAX_LABEL_LEN:
			return {"ok": false, "problem": "label exceeds max length"}
		if raw_label != raw_label.strip_edges():
			return {"ok": false, "problem": "label has padding whitespace"}
	var clean_label := raw_label.strip_edges().left(MAX_LABEL_LEN)
	if clean_label.is_empty():
		clean_label = "View"

	var mode_v: Variant = d.get("mode", MODE_ORTHO)
	if not mode_v is String:
		return {"ok": false, "problem": "mode must be String"}
	var raw_mode := mode_v as String
	var mode := ""
	if strict_wire:
		if raw_mode.length() > 16 or not ALLOWED_MODES.has(raw_mode):
			return {"ok": false, "problem": "invalid camera mode"}
		mode = raw_mode
	else:
		mode = raw_mode.strip_edges().to_lower()
		if not ALLOWED_MODES.has(mode):
			return {"ok": false, "problem": "invalid camera mode"}
	return {"ok": true, "id": clean_id, "label": clean_label, "mode": mode}


static func _parse_finite_float(value: Variant) -> Dictionary:
	if not (value is float or value is int):
		return {"ok": false, "value": 0.0}
	var f := float(value)
	if not is_finite(f):
		return {"ok": false, "value": 0.0}
	return {"ok": true, "value": f}


static func _parse_vec3(value: Variant, strict_wire: bool) -> Dictionary:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	if value is Vector3:
		var v := value as Vector3
		x = v.x
		y = v.y
		z = v.z
	elif value is Dictionary:
		var d := value as Dictionary
		var rx := _parse_finite_float(d.get("x", null))
		var ry := _parse_finite_float(d.get("y", null))
		var rz := _parse_finite_float(d.get("z", null))
		if not (bool(rx["ok"]) and bool(ry["ok"]) and bool(rz["ok"])):
			return {"ok": false, "value": Vector3.ZERO, "problem": "non-finite or missing axis"}
		x = float(rx["value"])
		y = float(ry["value"])
		z = float(rz["value"])
	else:
		return {"ok": false, "value": Vector3.ZERO, "problem": "must be Vector3 or {x,y,z}"}
	if not (is_finite(x) and is_finite(y) and is_finite(z)):
		return {"ok": false, "value": Vector3.ZERO, "problem": "non-finite coordinate"}
	if absf(x) > MAX_COORD_M or absf(y) > MAX_COORD_M or absf(z) > MAX_COORD_M:
		if strict_wire:
			return {"ok": false, "value": Vector3.ZERO, "problem": "coordinate out of bounds"}
		x = clampf(x, -MAX_COORD_M, MAX_COORD_M)
		y = clampf(y, -MAX_COORD_M, MAX_COORD_M)
		z = clampf(z, -MAX_COORD_M, MAX_COORD_M)
	return {"ok": true, "value": Vector3(x, y, z), "problem": ""}


func _next_id() -> String:
	_seq += 1
	return "bm_%d" % _seq


func _advance_seq_past(bid: String) -> void:
	if bid.begins_with("bm_"):
		var tail := bid.substr(3)
		if tail.is_valid_int():
			_seq = maxi(_seq, tail.to_int())
