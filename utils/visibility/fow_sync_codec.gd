class_name FowSyncCodec
extends RefCounted

## Compact wire serialization for live Fog of War state and explored-bitset deltas (P2P and
## late-joiner sync).
##
## Format: [u8 FORMAT][u8 kind][u32 raw_size, little-endian][zstd of var_to_bytes(payload)].
## Three packet kinds:
##   - FULL: enabled, default_radius_m, resolution, bounds, per-floor packed explored bitsets
##   - DELTA: one floor's XOR difference between prior and new bitsets (zstd compresses a single
##     manual GM brush stroke from 8 KiB down to ~30-60 bytes)
##   - SETTINGS: enabled + default_radius_m toggle without touching explored bitsets
##
## decode() validates untrusted network bytes (magic/format, kind, uncompressed size cap, schema
## types and bounds) and rejects malformed payloads cleanly without throwing.

enum Kind { FULL = 0, DELTA = 1, SETTINGS = 2 }

const FORMAT := 1
const HEADER_BYTES := 6
const COMPRESSION := FileAccess.COMPRESSION_ZSTD
## Cap uncompressed payload at 2 MiB (enough for 16 floors at 1024x1024 explored bitsets).
const MAX_RAW_BYTES := 2 * 1024 * 1024
const MAX_FLOORS := 16
const MIN_RESOLUTION := 32
const MAX_RESOLUTION := 1024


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


## Encodes a compact XOR delta for one floor between `prev_bits` and `next_bits`. Returns empty
## PackedByteArray when inputs differ in size or contain zero changes.
static func encode_delta(
	floor_idx: int, prev_bits: PackedByteArray, next_bits: PackedByteArray
) -> PackedByteArray:
	if floor_idx < 0 or floor_idx >= MAX_FLOORS:
		return PackedByteArray()
	if prev_bits.size() != next_bits.size() or prev_bits.is_empty():
		return PackedByteArray()
	var n := prev_bits.size()
	var xor_bits := PackedByteArray()
	xor_bits.resize(n)
	var any_diff := false
	for i in n:
		var d := prev_bits[i] ^ next_bits[i]
		xor_bits[i] = d
		if d != 0:
			any_diff = true
	if not any_diff:
		return PackedByteArray()
	var payload := {
		"floor": floor_idx,
		"xor": xor_bits,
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


## Applies `xor_bits` onto `base_bits` (returns a new PackedByteArray, or empty on mismatch).
static func apply_xor_delta(
	base_bits: PackedByteArray, xor_bits: PackedByteArray
) -> PackedByteArray:
	if base_bits.size() != xor_bits.size() or base_bits.is_empty():
		return PackedByteArray()
	var n := base_bits.size()
	var out := PackedByteArray()
	out.resize(n)
	for i in n:
		out[i] = base_bits[i] ^ xor_bits[i]
	return out


## Decodes untrusted wire bytes. Returns {"kind": int, "data": Dictionary, "problem": ""}.
## On error, returns {"kind": -1, "data": {}, "problem": reason}.
static func decode(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return _refused("fow packet too short (%d bytes)" % bytes.size())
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
		if not (ba[k] is float or ba[k] is int) or not is_finite(float(ba[k])):
			return _refused("non-finite bounds component")
	var bounds := Rect2(float(ba[0]), float(ba[1]), float(ba[2]), float(ba[3]))
	if bounds.size.x <= 1e-4 or bounds.size.y <= 1e-4:
		return _refused("non-positive bounds extent")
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
			"enabled": bool(dict.get("enabled", false)),
			"default_radius_m": clampf(float(dict.get("default_radius_m", 18.0)), 1.0, 200.0),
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
	var xor_var: Variant = dict.get("xor", null)
	if not floor_var is int or not xor_var is PackedByteArray:
		return _refused("invalid delta fields")
	var fi := int(floor_var)
	var xor_bits: PackedByteArray = xor_var
	if fi < 0 or fi >= MAX_FLOORS or xor_bits.is_empty():
		return _refused("delta floor or xor invalid")
	return {
		"kind": Kind.DELTA,
		"data": {"floor": fi, "xor": xor_bits},
		"problem": "",
	}


static func _validate_settings(dict: Dictionary) -> Dictionary:
	if not dict.has("enabled") or not dict.has("default_radius_m"):
		return _refused("missing settings fields")
	var rad := float(dict.get("default_radius_m", 18.0))
	if not is_finite(rad):
		return _refused("non-finite default_radius_m")
	return {
		"kind": Kind.SETTINGS,
		"data":
		{
			"enabled": bool(dict["enabled"]),
			"default_radius_m": clampf(rad, 1.0, 200.0),
		},
		"problem": "",
	}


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
