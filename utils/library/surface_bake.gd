class_name SurfaceBake
extends RefCounted

## The pure half of the content library's surfaces (design doc 2.7): surface.json metadata
## validation, palette surface entries, and lightweight PNG/WebP header parsing for asset and
## biome thumbnails. No files and no scene tree.

const KINDS: Array[String] = ["albedo", "normal", "orm", "height"]
const INFO_KEYS: Array[String] = [
	"label", "kind", "role", "tile_m", "albedo_mean_linear", "paint"
]
const ROLES: Array[String] = ["ground", "cliff", "built"]
const MIN_SIZE := 4
const MAX_SIZE := 2048
const EXPECTED_SIZE := 1024
const MAX_SURFACES := 64
const MAX_INFO_BYTES := 16384
## Legacy map file extensions tolerated if a user library still contains PBR textures.
const MAP_EXTENSIONS: Array[String] = ["webp", "png"]
const HEADER_BYTES := 33
const PNG_HEADER_BYTES := 33
const PNG_SIGNATURE: PackedByteArray = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
## A WebP's first chunk starts at 12 and its frame header ends by 30 (VP8L by 25).
const WEBP_HEADER_BYTES := 30
const MAX_TEXT := 128
const MIN_TILE_M := 0.001
const MAX_TILE_M := 10000.0


## {ok, width, height, bit_depth, color_type, interlace} of the first PNG_HEADER_BYTES bytes of
## a file, or {ok: false, error}. Never raises.
static func png_header(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() < PNG_HEADER_BYTES:
		return {"ok": false, "error": "not a PNG (too short)"}
	if bytes.slice(0, 8) != PNG_SIGNATURE:
		return {"ok": false, "error": "not a PNG (bad signature)"}
	if bytes.slice(12, 16).get_string_from_ascii() != "IHDR":
		return {"ok": false, "error": "not a PNG (no IHDR)"}
	return {
		"ok": true,
		"width": _be32(bytes, 16),
		"height": _be32(bytes, 20),
		"bit_depth": int(bytes[24]),
		"color_type": int(bytes[25]),
		"interlace": int(bytes[28]),
	}


static func _be32(bytes: PackedByteArray, at: int) -> int:
	return (
		(int(bytes[at]) << 24)
		| (int(bytes[at + 1]) << 16)
		| (int(bytes[at + 2]) << 8)
		| bytes[at + 3]
	)


## {ok, width, height, bit_depth, color_type, interlace} of a WebP's first WEBP_HEADER_BYTES
## bytes, in png_header's terms. Lossless (VP8L), lossy (VP8) and extended (VP8X) files are read;
## an animated one is refused. `length` is the file's size when known, else -1. Never raises.
static func webp_header(bytes: PackedByteArray, length: int = -1) -> Dictionary:
	if bytes.size() < WEBP_HEADER_BYTES:
		return {"ok": false, "error": "not a WebP (too short)"}
	if (
		bytes.slice(0, 4).get_string_from_ascii() != "RIFF"
		or bytes.slice(8, 12).get_string_from_ascii() != "WEBP"
	):
		return {"ok": false, "error": "not a WebP (bad signature)"}
	if length >= 0 and bytes.decode_u32(4) + 8 > length:
		return {"ok": false, "error": "not a WebP (truncated)"}
	var width := 0
	var height := 0
	var alpha := false
	match bytes.slice(12, 16).get_string_from_ascii():
		"VP8L":
			var bits := bytes.decode_u32(21)
			if bytes[20] != 0x2F or (bits >> 29) != 0:
				return {"ok": false, "error": "not a WebP (bad lossless header)"}
			width = (bits & 0x3FFF) + 1
			height = ((bits >> 14) & 0x3FFF) + 1
			alpha = ((bits >> 28) & 1) == 1
		"VP8 ":
			if bytes[23] != 0x9D or bytes[24] != 0x01 or bytes[25] != 0x2A:
				return {"ok": false, "error": "not a WebP (bad lossy header)"}
			width = bytes.decode_u16(26) & 0x3FFF
			height = bytes.decode_u16(28) & 0x3FFF
		"VP8X":
			if (bytes[20] & 0x02) != 0:
				return {"ok": false, "error": "an animated WebP is not a map"}
			alpha = (bytes[20] & 0x10) != 0
			width = _le24(bytes, 24) + 1
			height = _le24(bytes, 27) + 1
		_:
			return {"ok": false, "error": "not a WebP (unknown first chunk)"}
	return {
		"ok": true,
		"width": width,
		"height": height,
		"bit_depth": 8,
		"color_type": 6 if alpha else 2,
		"interlace": 0,
	}


static func _le24(bytes: PackedByteArray, at: int) -> int:
	return int(bytes[at]) | (int(bytes[at + 1]) << 8) | (int(bytes[at + 2]) << 16)


## True when `path` names a legacy surface map file by its extension (MAP_EXTENSIONS, any case).
static func is_map_file(path: String) -> bool:
	return path.get_extension().to_lower() in MAP_EXTENSIONS


## {ok, info, errors, warnings} for the text of a surface.json. `info` is {label, kind, role,
## tile_m} plus albedo_mean_linear (three 0..1 numbers) and the stated paint (SurfacePaint) when
## given; a malformed paint block is a warning and is dropped. A missing tile_m is an error
## (the validator needs it); an absent or unknown role is a warning and reads as ground.
static func check_info(text: String, name: String) -> Dictionary:
	var errors: Array[String] = []
	var warnings: Array[String] = []
	var out := {"ok": false, "info": {}, "errors": errors, "warnings": warnings}
	var where := "surfaces/%s/surface.json" % name
	if text == "":
		errors.append("%s is missing or empty" % where)
		return out
	if text.to_utf8_buffer().size() > MAX_INFO_BYTES:
		errors.append("%s is over %d bytes" % [where, MAX_INFO_BYTES])
		return out
	var json := JSON.new()
	if json.parse(text) != OK or not json.data is Dictionary:
		errors.append("%s is not a valid JSON object" % where)
		return out
	var data: Dictionary = json.data
	for key: Variant in data:
		if not String(key) in INFO_KEYS:
			warnings.append("%s: unknown key '%s' (ignored)" % [where, _short(String(key))])
	var info := {}
	info["label"] = _text(data.get("label"), pretty_name(name))
	info["kind"] = _text(data.get("kind"), "")
	var role: Variant = data.get("role")
	if role is String and role in ROLES:
		info["role"] = role
	else:
		warnings.append("%s: role is missing or unknown; treated as ground" % where)
		info["role"] = "ground"
	var tile: Variant = data.get("tile_m")
	if not (tile is int or tile is float) or not is_finite(float(tile)):
		errors.append("%s: tile_m must be a number" % where)
	elif float(tile) < MIN_TILE_M or float(tile) > MAX_TILE_M:
		errors.append("%s: tile_m must be from %s to %s" % [where, MIN_TILE_M, MAX_TILE_M])
	else:
		info["tile_m"] = float(tile)
	var mean: Variant = data.get("albedo_mean_linear")
	if mean is Array and (mean as Array).size() == 3 and (mean as Array).all(_is_unit):
		info["albedo_mean_linear"] = (mean as Array).map(func(v: Variant) -> float: return float(v))
	elif mean != null:
		warnings.append(
			"%s: albedo_mean_linear must be three numbers from 0 to 1 (ignored)" % where
		)
	var paint := SurfacePaint.checked(data.get("paint"), where, warnings)
	if not paint.is_empty():
		info["paint"] = SurfacePaint.to_json(paint)
	out["info"] = info
	out["ok"] = errors.is_empty()
	return out


static func _is_unit(value: Variant) -> bool:
	return (
		(value is int or value is float) and is_finite(float(value)) and value >= 0 and value <= 1
	)


static func _text(value: Variant, fallback: String) -> String:
	if value is String and String(value).length() <= MAX_TEXT:
		return String(value)
	return fallback


## "crystal_sand" -> "Crystal sand".
static func pretty_name(name: String) -> String:
	var words := name.replace("_", " ").strip_edges()
	return words.substr(0, 1).to_upper() + words.substr(1) if words != "" else name


## The palette surface entry of a library surface: tile_m, kind, role, optional mean linear color,
## optional stated paint, and empty map path fields (Painted mode reads metadata only).
static func palette_entry(
	_runtime_name: String, info: Dictionary, _maps: Array = [], _files: Dictionary = {}
) -> Dictionary:
	var entry := {
		"tile_m": float(info.get("tile_m", 1.0)),
		"kind": String(info.get("kind", "")),
		"role": String(info.get("role", "ground")),
	}
	for kind in KINDS:
		entry[kind] = ""
	if info.has("albedo_mean_linear"):
		entry["albedo_mean_linear"] = (info["albedo_mean_linear"] as Array).duplicate()
	if info.has("paint"):
		entry["paint"] = (info["paint"] as Dictionary).duplicate(true)
	return entry


static func _short(text: String) -> String:
	return text if text.length() <= 48 else text.substr(0, 45) + "..."
