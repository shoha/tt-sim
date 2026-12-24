class_name FowSyncCodec
extends RefCounted

## Compact wire serialization for live Fog of War state and directional explored-bitset deltas
## (P2P and late-joiner sync).
##
## Format: [u8 FORMAT][u8 kind][u32 raw_size, little-endian][zstd of var_to_bytes(payload)].
## Three packet kinds:
##   - FULL: enabled, default_radius_m, resolution, bounds, per-floor packed explored bitsets
##   - DELTA: one floor's directional reveal (OR) or hide (AND-NOT) mask (idempotent across
##     concurrent client exploration; zstd compresses a single GM brush stroke to ~30-60 bytes)
##   - SETTINGS: enabled + default_radius_m toggle without touching explored bitsets
##
## decode() strictly validates untrusted network bytes (compressed size cap, format, kind, raw
## size cap, strict bool/numeric types, finite checks, and coordinate/extent/floor/resolution
## bounds) and rejects malformed or hostile payloads cleanly without throwing.

enum Kind { FULL = 0, DELTA = 1, SETTINGS = 2 }
enum DeltaOp { REVEAL = 1, HIDE = 2 }

const FORMAT := 1
const HEADER_BYTES := 6
const COMPRESSION := FileAccess.COMPRESSION_ZSTD
## Hard wire-size cap before decompression (blocks oversized packets early).
const MAX_COMPRESSED_BYTES := 256 * 1024
## Cap uncompressed payload at 512 KiB (covers up to 16 floors at 512x512 with headroom while
## blocking multi-megabyte zstd bombs).
const MAX_RAW_BYTES := 512 * 1024
const MAX_FLOORS := 16
const MIN_RESOLUTION := 32
const MAX_RESOLUTION := 512
## Maximum absolute world coordinate or map extent accepted in untrusted FoW bounds (meters).
const MAX_BOUNDS_COORD_M := 4096.0
const MAX_BOUNDS_EXTENT_M := 4096.0


## Encodes a full Fog of War snapshot (settings + per-floor explored bitsets from
## `FowField.serialize_explored()`).
static func encode_full(
	enabled: bool, default_radius_m: float, explored_state: Dictionary
) -> PackedByteArray:
	var raw_floors: Array = explored_state.get("floors", [])
	var floors: Array[PackedByteArray] = []
	for f in raw_floors:
		if f is PackedByteArray:
			floors.append((f as PackedByteArray).duplicate())
	var b: Rect2 = explored_state.get("bounds", Rect2(-16.0, -16.0, 32.0, 32.0))
	var payload := {
		"enabled": enabled,
		"default_radius_m": default_radius_m,
		"resolution": int(explored_state.get("resolution", FowField.DEFAULT_RESOLUTION)),
		"bounds": [b.position.x, b.position.y, b.size.x, b.size.y],
		"floors": floors,
	}
	return _encode_payload(Kind.FULL, payload)


## Encodes a compact directional brush delta for one floor between `prev_bits` and `next_bits`:
##   - `reveal == true`: `mask = next & ~prev` (applied on receiver via OR; never un-explores)
##   - `reveal == false`: `mask = prev & ~next` (applied on receiver via AND-NOT; never reveals)
## Returns an empty PackedByteArray when inputs differ in size or contain zero directional changes.
static func encode_delta(
	floor_idx: int, prev_bits: PackedByteArray, next_bits: PackedByteArray, reveal: bool = true
) -> PackedByteArray:
	if floor_idx < 0 or floor_idx >= MAX_FLOORS:
		return PackedByteArray()
	if prev_bits.size() != next_bits.size() or prev_bits.is_empty():
		return PackedByteArray()
	var n := prev_bits.size()
	var mask_bits := PackedByteArray()
	mask_bits.resize(n)
	var any_diff := false
	for i in n:
		var d := (
			(next_bits[i] & (~prev_bits[i] & 0xFF))
			if reveal
			else (prev_bits[i] & (~next_bits[i] & 0xFF))
		)
		mask_bits[i] = d
		if d != 0:
			any_diff = true
	if not any_diff:
		return PackedByteArray()
	var payload := {
		"floor": floor_idx,
		"op": DeltaOp.REVEAL if reveal else DeltaOp.HIDE,
		"mask": mask_bits,
	}
	return _encode_payload(Kind.DELTA, payload)


## Encodes settings-only change (enable/disable or default vision radius).
static func encode_settings(enabled: bool, default_radius_m: float) -> PackedByteArray:
	return _encode_payload(
		Kind.SETTINGS,
		{
			"enabled": enabled,
			"default_radius_m": default_radius_m,
		}
	)


## Applies directional `mask_bits` (`DeltaOp.REVEAL` = OR, `DeltaOp.HIDE` = AND-NOT) onto
## `base_bits`. Returns a new PackedByteArray, or empty on size/op mismatch.
static func apply_directional_delta(
	base_bits: PackedByteArray, mask_bits: PackedByteArray, op: int
) -> PackedByteArray:
	if base_bits.size() != mask_bits.size() or base_bits.is_empty():
		return PackedByteArray()
	if op != DeltaOp.REVEAL and op != DeltaOp.HIDE:
		return PackedByteArray()
	var n := base_bits.size()
	var out := PackedByteArray()
	out.resize(n)
	if op == DeltaOp.REVEAL:
		for i in n:
			out[i] = base_bits[i] | mask_bits[i]
	else:
		for i in n:
			out[i] = base_bits[i] & (~mask_bits[i] & 0xFF)
	return out


## Decodes untrusted wire bytes. Returns {"kind": int, "data": Dictionary, "problem": ""}.
## On error, returns {"kind": -1, "data": {}, "problem": reason}.
static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return _refused("fow packet too short (%d bytes)" % bytes.size())
	if bytes.size() > MAX_COMPRESSED_BYTES:
		return _refused("fow packet too large (%d bytes)" % bytes.size())
	if bytes.decode_u8(0) != FORMAT:
		return _refused("fow format %d != %d" % [bytes.decode_u8(0), FORMAT])
	var kind := bytes.decode_u8(1)
	if not Kind.values().has(kind):
		return _refused("unknown fow packet kind %d" % kind)
	var raw_size := bytes.decode_u32(2)
	if raw_size < 1 or raw_size > MAX_RAW_BYTES:
		return _refused("fow raw size %d outside 1..%d" % [raw_size, MAX_RAW_BYTES])
	var raw := bytes.slice(HEADER_BYTES).decompress(raw_size, COMPRESSION)
	if raw.size() != raw_size:
		return _refused("fow inflate size mismatch (%d != %d)" % [raw.size(), raw_size])
	var parsed: Variant = bytes_to_var(raw)
	if not parsed is Dictionary:
		return _refused("fow payload is not a dictionary")
	var dict: Dictionary = parsed
	match kind:
		Kind.FULL:
			return _validate_full(dict)
		Kind.DELTA:
			return _validate_delta(dict)
		Kind.SETTINGS:
			return _validate_settings(dict)
	return _refused("unhandled fow packet kind %d" % kind)


static func _validate_full(dict: Dictionary) -> Dictionary:
	var enabled_var: Variant = dict.get("enabled", null)
	if not enabled_var is bool:
		return _refused("invalid enabled flag")
	var rad_var: Variant = dict.get("default_radius_m", null)
	if not _is_finite_number(rad_var):
		return _refused("invalid default_radius_m")
	var res_var: Variant = dict.get("resolution", null)
	if not res_var is int:
		return _refused("missing resolution")
	var res := int(res_var)
	if res < MIN_RESOLUTION or res > MAX_RESOLUTION:
		return _refused("resolution %d out of range" % res)
	var bounds_var: Variant = dict.get("bounds", null)
	if not bounds_var is Array or (bounds_var as Array).size() != 4:
		return _refused("invalid bounds")
	var ba: Array = bounds_var
	for k in 4:
		if not _is_finite_number(ba[k]):
			return _refused("non-finite bounds component")
	var bounds := Rect2(float(ba[0]), float(ba[1]), float(ba[2]), float(ba[3]))
	if (
		absf(bounds.position.x) > MAX_BOUNDS_COORD_M
		or absf(bounds.position.y) > MAX_BOUNDS_COORD_M
		or bounds.size.x <= 1e-4
		or bounds.size.y <= 1e-4
		or bounds.size.x > MAX_BOUNDS_EXTENT_M
		or bounds.size.y > MAX_BOUNDS_EXTENT_M
	):
		return _refused("bounds out of allowed range")
	var floors_var: Variant = dict.get("floors", null)
	if not floors_var is Array:
		return _refused("invalid floors list")
	var raw_floors: Array = floors_var
	if raw_floors.is_empty() or raw_floors.size() > MAX_FLOORS:
		return _refused("floor count %d out of range" % raw_floors.size())
	var expected_bytes := (res * res + 7) >> 3
	var floors: Array[PackedByteArray] = []
	for f in raw_floors:
		if not f is PackedByteArray or (f as PackedByteArray).size() != expected_bytes:
			return _refused("floor bitset size mismatch")
		floors.append(f as PackedByteArray)
	return {
		"kind": Kind.FULL,
		"data":
		{
			"enabled": bool(enabled_var),
			"default_radius_m": clampf(float(rad_var), 1.0, 200.0),
			"explored":
			{
				"resolution": res,
				"bounds": bounds,
				"floors": floors,
			},
		},
		"problem": "",
	}


static func _validate_delta(dict: Dictionary) -> Dictionary:
	var floor_var: Variant = dict.get("floor", null)
	var op_var: Variant = dict.get("op", null)
	var mask_var: Variant = dict.get("mask", null)
	if not floor_var is int or not op_var is int or not mask_var is PackedByteArray:
		return _refused("invalid delta fields")
	var fi := int(floor_var)
	var op := int(op_var)
	var mask_bits: PackedByteArray = mask_var
	var max_floor_bytes := (MAX_RESOLUTION * MAX_RESOLUTION + 7) >> 3
	if (
		fi < 0
		or fi >= MAX_FLOORS
		or (op != DeltaOp.REVEAL and op != DeltaOp.HIDE)
		or mask_bits.is_empty()
		or mask_bits.size() > max_floor_bytes
	):
		return _refused("delta floor, op, or mask invalid")
	return {
		"kind": Kind.DELTA,
		"data": {"floor": fi, "op": op, "mask": mask_bits},
		"problem": "",
	}


static func _validate_settings(dict: Dictionary) -> Dictionary:
	var enabled_var: Variant = dict.get("enabled", null)
	if not enabled_var is bool:
		return _refused("invalid enabled flag")
	var rad_var: Variant = dict.get("default_radius_m", null)
	if not _is_finite_number(rad_var):
		return _refused("invalid default_radius_m")
	return {
		"kind": Kind.SETTINGS,
		"data":
		{
			"enabled": bool(enabled_var),
			"default_radius_m": clampf(float(rad_var), 1.0, 200.0),
		},
		"problem": "",
	}


static func _is_finite_number(v: Variant) -> bool:
	return (v is float or v is int) and is_finite(float(v))


static func _encode_payload(kind: int, payload: Dictionary) -> PackedByteArray:
	var raw := var_to_bytes(payload)
	var out := PackedByteArray()
	out.resize(HEADER_BYTES)
	out.encode_u8(0, FORMAT)
	out.encode_u8(1, kind)
	out.encode_u32(2, raw.size())
	out.append_array(raw.compress(COMPRESSION))
	return out


static func _refused(reason: String) -> Dictionary:
	return {"kind": -1, "data": {}, "problem": reason}
