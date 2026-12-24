class_name DiceRoller
extends RefCounted

## Pure RPG dice expression parser, seeded evaluator, bounded roll log, and hardened P2P codec.
##
## Supports standard tabletop notation:
##   - Single/multi dice: `d20`, `1d20`, `2d6+3`, `1d8+1d6+4`, `d100`, `d20-2`
##   - Keep / Drop modifiers: `4d6kh3` (keep highest 3), `2d20kh1` (advantage),
##     `2d20kl1` (disadvantage), `4d6dh1` (drop highest 1), `4d6dl1` (drop lowest 1)
##   - Critical / Fumble detection on d20 rolls
##
## Hard bounds prevent DoS / memory exhaustion from user or hostile P2P input:
##   - <= 100 dice per term, <= 200 total dice per expression, <= 1000 sides, <= 16 terms
##   - Roll log strictly bounded to <= 50 recent entries
##   - Secret GM rolls are excluded from public snapshots and stripped from untrusted client packets

signal roll_logged(entry: Dictionary)
signal log_cleared

const FORMAT := 1
const KIND_SINGLE := 0
const KIND_SNAPSHOT := 1
const HEADER_BYTES := 6
const COMPRESSION := FileAccess.COMPRESSION_ZSTD

const MAX_EXPRESSION_LEN := 128
const MAX_TERMS := 16
const MAX_DICE_PER_TERM := 100
const MAX_TOTAL_DICE := 200
const MIN_SIDES := 2
const MAX_SIDES := 1000
const MAX_MODIFIER_ABS := 100000
const MAX_TOTAL_ABS := 10000000
const MAX_LOG_ENTRIES := 50
const MAX_ROLLER_NAME_LEN := 48
const MAX_ID_LEN := 64
const MAX_BREAKDOWN_LEN := 320
const MAX_SINGLE_WIRE_BYTES := 4096
const MAX_SINGLE_RAW_BYTES := 8192
const MAX_SNAPSHOT_WIRE_BYTES := 32 * 1024
const MAX_SNAPSHOT_RAW_BYTES := 128 * 1024

static var _next_serial: int = 0

var roll_history: Array[Dictionary] = []


## Parses a tabletop RPG dice expression into validated AST terms.
## Returns {"ok": true, "expression": String, "terms": Array[Dictionary], "error": ""}
## or {"ok": false, "expression": "", "terms": [], "error": reason}.
static func parse(expr: String) -> Dictionary:
	var trimmed := expr.strip_edges()
	if trimmed.is_empty():
		return _parse_err("Enter a dice expression (for example 2d6+3 or d20).")
	if trimmed.length() > MAX_EXPRESSION_LEN:
		return _parse_err("Expression too long (max %d characters)." % MAX_EXPRESSION_LEN)
	var compact := trimmed.replace(" ", "").replace("\t", "").to_lower()
	if compact.is_empty():
		return _parse_err("Enter a dice expression (for example 2d6+3 or d20).")

	var terms: Array[Dictionary] = []
	var total_dice := 0
	var pos := 0
	var length := compact.length()
	var expect_term := true

	while pos < length:
		var sign_val := 1
		var ch := compact[pos]
		if ch == "+" or ch == "-":
			if not expect_term:
				return _parse_err("Unexpected operator at position %d." % pos)
			sign_val = -1 if ch == "-" else 1
			pos += 1
			if pos >= length:
				return _parse_err("Expression cannot end with an operator.")
			if compact[pos] == "+" or compact[pos] == "-":
				return _parse_err("Duplicate operator near position %d." % pos)
		elif not expect_term:
			return _parse_err("Expected '+' or '-' near position %d." % pos)

		var start := pos
		while pos < length and compact[pos] != "+" and compact[pos] != "-":
			pos += 1
		var token := compact.substr(start, pos - start)
		if token.is_empty():
			return _parse_err("Missing term near position %d." % start)
		if terms.size() >= MAX_TERMS:
			return _parse_err("Too many terms (max %d)." % MAX_TERMS)

		var parsed_term := _parse_term(token, sign_val)
		if not bool(parsed_term["ok"]):
			return parsed_term
		var term_dict: Dictionary = parsed_term["term"]
		if String(term_dict["kind"]) == "dice":
			total_dice += int(term_dict["count"])
			if total_dice > MAX_TOTAL_DICE:
				return _parse_err("Too many total dice (max %d)." % MAX_TOTAL_DICE)
		terms.append(term_dict)
		expect_term = true

	if terms.is_empty():
		return _parse_err("Enter a dice expression (for example 2d6+3 or d20).")
	return {
		"ok": true,
		"expression": _format_normalized_expression(terms),
		"terms": terms,
		"error": "",
	}


## Evaluates `expr` with optional deterministic `rng` and returns a complete roll entry dictionary.
static func roll(
	expr: String,
	roller_name: String = "Player",
	secret: bool = false,
	rng: RandomNumberGenerator = null,
) -> Dictionary:
	var parsed := parse(expr)
	if not bool(parsed["ok"]):
		return {
			"ok": false,
			"error": String(parsed["error"]),
		}
	var gen := rng
	if gen == null:
		gen = RandomNumberGenerator.new()
		gen.randomize()

	var eval_terms: Array[Dictionary] = []
	var total := 0
	var d20_kept: Array[int] = []

	for i in (parsed["terms"] as Array).size():
		var t: Dictionary = (parsed["terms"] as Array)[i]
		var sign_val := int(t["sign"])

		if String(t["kind"]) == "mod":
			var val := int(t["value"])
			total += sign_val * val
			(
				eval_terms
				. append(
					{
						"kind": "mod",
						"sign": sign_val,
						"value": val,
						"subtotal": sign_val * val,
					}
				)
			)
			continue

		var count := int(t["count"])
		var sides := int(t["sides"])
		var keep_op := String(t["keep_op"])
		var keep_n := int(t["keep_n"])
		var rolls: Array[int] = []
		for _d in count:
			rolls.append(gen.randi_range(1, sides))
		var kept_mask := _compute_kept_mask(rolls, keep_op, keep_n)
		var raw_sum := 0
		for r_idx in rolls.size():
			var r_val := rolls[r_idx]
			if kept_mask[r_idx]:
				raw_sum += r_val
				if sides == 20 and sign_val > 0:
					d20_kept.append(r_val)
		var subtotal := sign_val * raw_sum
		total += subtotal
		(
			eval_terms
			. append(
				{
					"kind": "dice",
					"sign": sign_val,
					"count": count,
					"sides": sides,
					"keep_op": keep_op,
					"keep_n": keep_n,
					"rolls": rolls,
					"kept": kept_mask,
					"subtotal": subtotal,
				}
			)
		)

	var is_crit := d20_kept.size() == 1 and d20_kept[0] == 20
	var is_fumble := d20_kept.size() == 1 and d20_kept[0] == 1
	var breakdown := _format_breakdown(eval_terms)

	_next_serial += 1
	var roll_id := "%d_%d" % [Time.get_ticks_usec(), _next_serial]
	var clean_roller := _clean_str(roller_name, MAX_ROLLER_NAME_LEN)
	if clean_roller.is_empty():
		clean_roller = "Player"

	return {
		"ok": true,
		"error": "",
		"id": roll_id,
		"roller": clean_roller,
		"expression": String(parsed["expression"]),
		"total": total,
		"terms": eval_terms,
		"breakdown": breakdown,
		"is_crit": is_crit,
		"is_fumble": is_fumble,
		"secret": secret,
	}


## Appends a validated roll entry to this instance's bounded log (deduplicating by `id`,
## keeping at most MAX_LOG_ENTRIES = 50 newest entries).
func append_entry(entry: Dictionary) -> bool:
	var roll_id := String(entry.get("id", ""))
	if roll_id.is_empty():
		return false
	for existing in roll_history:
		if String(existing.get("id", "")) == roll_id:
			return false
	roll_history.append(entry.duplicate(true))
	while roll_history.size() > MAX_LOG_ENTRIES:
		roll_history.pop_front()
	roll_logged.emit(entry.duplicate(true))
	return true


## Clears the roll log.
func clear_log() -> void:
	roll_history.clear()
	log_cleared.emit()


## Returns only non-secret entries (for late-joiner P2P catch-up; never leaks GM secret rolls).
func public_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry in roll_history:
		if not bool(entry.get("secret", false)):
			out.append(entry.duplicate(true))
	return out


# =============================================================================
# HARDENED P2P SYNC CODEC
# =============================================================================


## Encodes one roll entry into a compact zstd packet.
static func encode_roll_packet(entry: Dictionary) -> PackedByteArray:
	var clean := _wire_entry(entry)
	var raw := var_to_bytes(clean)
	var out := PackedByteArray()
	out.resize(HEADER_BYTES)
	out.encode_u8(0, FORMAT)
	out.encode_u8(1, KIND_SINGLE)
	out.encode_u32(2, raw.size())
	out.append_array(raw.compress(COMPRESSION))
	return out


## Strictly validates an untrusted single-roll wire packet.
## Returns {"ok": bool, "entry": Dictionary, "problem": String}.
static func decode_roll_packet(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return _decode_err("dice packet too short (%d bytes)" % bytes.size())
	if bytes.size() > MAX_SINGLE_WIRE_BYTES:
		return _decode_err("dice packet too large (%d bytes)" % bytes.size())
	if bytes.decode_u8(0) != FORMAT:
		return _decode_err("dice format %d != %d" % [bytes.decode_u8(0), FORMAT])
	if bytes.decode_u8(1) != KIND_SINGLE:
		return _decode_err("unexpected dice packet kind %d" % bytes.decode_u8(1))
	var raw_size := bytes.decode_u32(2)
	if raw_size < 1 or raw_size > MAX_SINGLE_RAW_BYTES:
		return _decode_err("dice raw size %d outside bounds" % raw_size)
	var raw := bytes.slice(HEADER_BYTES).decompress(raw_size, COMPRESSION)
	if raw.size() != raw_size:
		return _decode_err("dice inflate mismatch (%d != %d)" % [raw.size(), raw_size])
	var parsed: Variant = bytes_to_var(raw)
	if not parsed is Dictionary:
		return _decode_err("dice payload is not a dictionary")
	return _validate_entry(parsed as Dictionary)


## Encodes a public log snapshot (secret entries stripped, capped at MAX_LOG_ENTRIES and
## guaranteed to fit within MAX_SNAPSHOT_RAW_BYTES and MAX_SNAPSHOT_WIRE_BYTES by trimming oldest
## entries if needed).
static func encode_log_snapshot(entries_list: Array[Dictionary]) -> PackedByteArray:
	var wire_list: Array[Dictionary] = []
	for entry in entries_list:
		if bool(entry.get("secret", false)):
			continue
		wire_list.append(_wire_entry(entry))
	if wire_list.size() > MAX_LOG_ENTRIES:
		wire_list = wire_list.slice(wire_list.size() - MAX_LOG_ENTRIES)
	while not wire_list.is_empty():
		var raw := var_to_bytes({"entries": wire_list})
		if raw.size() <= MAX_SNAPSHOT_RAW_BYTES:
			var comp := raw.compress(COMPRESSION)
			if HEADER_BYTES + comp.size() <= MAX_SNAPSHOT_WIRE_BYTES:
				var out := PackedByteArray()
				out.resize(HEADER_BYTES)
				out.encode_u8(0, FORMAT)
				out.encode_u8(1, KIND_SNAPSHOT)
				out.encode_u32(2, raw.size())
				out.append_array(comp)
				return out
		wire_list.pop_front()
	return PackedByteArray()


## Strictly validates an untrusted public log snapshot packet.
## Returns {"ok": bool, "entries": Array[Dictionary], "problem": String}.
static func decode_log_snapshot(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "snapshot too short"}
	if bytes.size() > MAX_SNAPSHOT_WIRE_BYTES:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "snapshot too large"}
	if bytes.decode_u8(0) != FORMAT or bytes.decode_u8(1) != KIND_SNAPSHOT:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "bad snapshot header"}
	var raw_size := bytes.decode_u32(2)
	if raw_size < 1 or raw_size > MAX_SNAPSHOT_RAW_BYTES:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "bad snapshot size"}
	var raw := bytes.slice(HEADER_BYTES).decompress(raw_size, COMPRESSION)
	if raw.size() != raw_size:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "inflate mismatch"}
	var parsed: Variant = bytes_to_var(raw)
	if not parsed is Dictionary:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "not a dictionary"}
	var list_v: Variant = (parsed as Dictionary).get("entries", null)
	if not list_v is Array:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "missing entries"}
	var raw_list := list_v as Array
	if raw_list.size() > MAX_LOG_ENTRIES:
		return {"ok": false, "entries": [] as Array[Dictionary], "problem": "too many entries"}
	var clean_list: Array[Dictionary] = []
	for item in raw_list:
		if not item is Dictionary:
			return {"ok": false, "entries": [] as Array[Dictionary], "problem": "bad entry type"}
		var checked := _validate_entry(item as Dictionary)
		if not bool(checked["ok"]):
			return {"ok": false, "entries": [] as Array[Dictionary], "problem": checked["problem"]}
		var valid_entry: Dictionary = checked["entry"]
		valid_entry["secret"] = false
		clean_list.append(valid_entry)
	return {"ok": true, "entries": clean_list, "problem": ""}


# =============================================================================
# INTERNALS
# =============================================================================


static func _parse_term(token: String, sign_val: int) -> Dictionary:
	var d_idx := token.find("d")
	if d_idx == -1:
		if not _is_digits(token):
			return _parse_err("Invalid token '%s'." % token)
		var mod_val := _parse_bounded_int(token, MAX_MODIFIER_ABS)
		if mod_val < 0:
			return _parse_err("Modifier '%s' exceeds maximum %d." % [token, MAX_MODIFIER_ABS])
		return {"ok": true, "term": {"kind": "mod", "sign": sign_val, "value": mod_val}}

	var count_str := token.substr(0, d_idx)
	var count := 1
	if not count_str.is_empty():
		if not _is_digits(count_str):
			return _parse_err("Invalid die count in '%s'." % token)
		count = _parse_bounded_int(count_str, MAX_DICE_PER_TERM)
		if count < 1 or count > MAX_DICE_PER_TERM:
			return _parse_err("Die count must be between 1 and %d." % MAX_DICE_PER_TERM)

	var rest := token.substr(d_idx + 1)
	if rest.is_empty():
		return _parse_err("Missing die sides in '%s'." % token)

	var sides_end := 0
	while sides_end < rest.length() and _is_digit_char(rest.unicode_at(sides_end)):
		sides_end += 1
	if sides_end == 0:
		return _parse_err("Missing die sides in '%s'." % token)
	var sides_str := rest.substr(0, sides_end)
	var sides := _parse_bounded_int(sides_str, MAX_SIDES)
	if sides < MIN_SIDES or sides > MAX_SIDES:
		return _parse_err("Die sides must be between %d and %d." % [MIN_SIDES, MAX_SIDES])

	var keep_op := ""
	var keep_n := count
	var suffix := rest.substr(sides_end)
	if not suffix.is_empty():
		if suffix.length() < 2:
			return _parse_err("Unknown dice modifier '%s'." % suffix)
		var op := suffix.substr(0, 2)
		if op != "kh" and op != "kl" and op != "dh" and op != "dl":
			return _parse_err("Unknown dice modifier '%s' (use kh, kl, dh, or dl)." % suffix)
		var n_str := suffix.substr(2)
		var n_val := 1
		if not n_str.is_empty():
			if not _is_digits(n_str):
				return _parse_err("Invalid keep/drop count in '%s'." % token)
			n_val = _parse_bounded_int(n_str, MAX_DICE_PER_TERM)
		if n_val < 1 or n_val > count:
			return _parse_err("Keep/drop count %d must be between 1 and %d." % [n_val, count])
		keep_op = op
		keep_n = n_val

	return {
		"ok": true,
		"term":
		{
			"kind": "dice",
			"sign": sign_val,
			"count": count,
			"sides": sides,
			"keep_op": keep_op,
			"keep_n": keep_n,
		},
	}


static func _compute_kept_mask(rolls: Array[int], keep_op: String, keep_n: int) -> Array[bool]:
	var n := rolls.size()
	var kept: Array[bool] = []
	kept.resize(n)
	if keep_op.is_empty():
		kept.fill(true)
		return kept

	var indices: Array[int] = []
	for i in n:
		indices.append(i)
	var desc := keep_op == "kh" or keep_op == "dh"
	indices.sort_custom(
		func(a: int, b: int) -> bool:
			if rolls[a] != rolls[b]:
				return rolls[a] > rolls[b] if desc else rolls[a] < rolls[b]
			return a < b
	)
	var is_drop := keep_op == "dh" or keep_op == "dl"
	kept.fill(is_drop)
	for k in mini(keep_n, n):
		kept[indices[k]] = not is_drop
	return kept


static func _validate_entry(dict: Dictionary) -> Dictionary:
	var id_v: Variant = dict.get("id", null)
	var roller_v: Variant = dict.get("roller", null)
	var expr_v: Variant = dict.get("expression", null)
	var total_v: Variant = dict.get("total", null)
	var breakdown_v: Variant = dict.get("breakdown", null)
	var crit_v: Variant = dict.get("is_crit", null)
	var fumble_v: Variant = dict.get("is_fumble", null)
	var secret_v: Variant = dict.get("secret", null)
	var terms_v: Variant = dict.get("terms", null)
	if (
		not id_v is String
		or not roller_v is String
		or not expr_v is String
		or not total_v is int
		or not breakdown_v is String
		or not crit_v is bool
		or not fumble_v is bool
		or not secret_v is bool
		or not terms_v is Array
	):
		return _decode_err("invalid roll entry field types")

	var roll_id := _clean_str(id_v as String, MAX_ID_LEN)
	var roller := _clean_str(roller_v as String, MAX_ROLLER_NAME_LEN)
	var expr_str := (expr_v as String).strip_edges()
	var total_i := int(total_v)
	if roll_id.is_empty() or roller.is_empty():
		return _decode_err("empty roll id or roller")
	if absi(total_i) > MAX_TOTAL_ABS:
		return _decode_err("roll total out of range")

	var parsed := parse(expr_str)
	if not bool(parsed["ok"]):
		return _decode_err("invalid roll expression: %s" % String(parsed["error"]))

	var raw_terms := terms_v as Array
	var parsed_terms: Array = parsed["terms"]
	if raw_terms.size() != parsed_terms.size() or raw_terms.size() > MAX_TERMS:
		return _decode_err("terms count %d does not match expression" % raw_terms.size())
	var clean_terms: Array[Dictionary] = []
	var computed_total := 0
	var total_dice := 0
	var d20_kept: Array[int] = []
	for idx in raw_terms.size():
		var item: Variant = raw_terms[idx]
		if not item is Dictionary:
			return _decode_err("term is not a dictionary")
		var expected_term: Dictionary = parsed_terms[idx]
		var checked_term := _validate_term(item as Dictionary, expected_term)
		if not bool(checked_term["ok"]):
			return checked_term
		var ct: Dictionary = checked_term["term"]
		if String(ct["kind"]) == "dice":
			total_dice += int(ct["count"])
			if total_dice > MAX_TOTAL_DICE:
				return _decode_err("too many dice in wire terms")
			if int(ct["sides"]) == 20 and int(ct["sign"]) > 0:
				var r_arr: Array[int] = ct["rolls"]
				var k_arr: Array[bool] = ct["kept"]
				for r_i in r_arr.size():
					if k_arr[r_i]:
						d20_kept.append(r_arr[r_i])
		computed_total += int(ct["subtotal"])
		clean_terms.append(ct)
	if computed_total != total_i:
		return _decode_err("roll total %d mismatches terms sum %d" % [total_i, computed_total])
	var expected_crit := d20_kept.size() == 1 and d20_kept[0] == 20
	var expected_fumble := d20_kept.size() == 1 and d20_kept[0] == 1
	var canonical_breakdown := _format_breakdown(clean_terms)

	return {
		"ok": true,
		"entry":
		{
			"ok": true,
			"error": "",
			"id": roll_id,
			"roller": roller,
			"expression": String(parsed["expression"]),
			"total": total_i,
			"terms": clean_terms,
			"breakdown": canonical_breakdown,
			"is_crit": expected_crit,
			"is_fumble": expected_fumble,
			"secret": bool(secret_v),
		},
		"problem": "",
	}


static func _format_breakdown(eval_terms: Array[Dictionary]) -> String:
	var parts: Array[String] = []
	for i in eval_terms.size():
		var t := eval_terms[i]
		var sign_val := int(t["sign"])
		var prefix := ""
		if i == 0:
			prefix = "-" if sign_val < 0 else ""
		else:
			prefix = " - " if sign_val < 0 else " + "
		if String(t["kind"]) == "mod":
			parts.append("%s%d" % [prefix, int(t["value"])])
			continue
		var rolls: Array = t["rolls"]
		var kept_mask: Array = t["kept"]
		var roll_strs: Array[String] = []
		for r_idx in rolls.size():
			var r_val := int(rolls[r_idx])
			if bool(kept_mask[r_idx]):
				roll_strs.append(str(r_val))
			else:
				roll_strs.append("(%d)" % r_val)
		parts.append("%s[%s]" % [prefix, ", ".join(roll_strs)])
	var breakdown := "".join(parts)
	if breakdown.length() > MAX_BREAKDOWN_LEN:
		breakdown = breakdown.substr(0, MAX_BREAKDOWN_LEN - 3) + "..."
	return breakdown


static func _validate_term(d: Dictionary, expected: Dictionary) -> Dictionary:
	var kind_v: Variant = d.get("kind", null)
	var sign_v: Variant = d.get("sign", null)
	var sub_v: Variant = d.get("subtotal", null)
	if not kind_v is String or not sign_v is int or not sub_v is int:
		return _decode_err("invalid term base fields")
	var kind := kind_v as String
	var sign_i := int(sign_v)
	var sub_i := int(sub_v)
	if kind != String(expected["kind"]) or sign_i != int(expected["sign"]):
		return _decode_err("term kind/sign mismatches expression")
	if kind == "mod":
		var val_v: Variant = d.get("value", null)
		if not val_v is int:
			return _decode_err("invalid mod value")
		var val_i := int(val_v)
		if val_i != int(expected["value"]) or sub_i != sign_i * val_i:
			return _decode_err("mod value/subtotal mismatches expression")
		return {
			"ok": true,
			"term": {"kind": "mod", "sign": sign_i, "value": val_i, "subtotal": sub_i},
		}
	var count_v: Variant = d.get("count", null)
	var sides_v: Variant = d.get("sides", null)
	var op_v: Variant = d.get("keep_op", "")
	var kn_v: Variant = d.get("keep_n", null)
	var rolls_v: Variant = d.get("rolls", null)
	var kept_v: Variant = d.get("kept", null)
	if (
		not count_v is int
		or not sides_v is int
		or not op_v is String
		or not kn_v is int
		or not rolls_v is Array
		or not kept_v is Array
	):
		return _decode_err("invalid dice term field types")
	var count_i := int(count_v)
	var sides_i := int(sides_v)
	var op_s := op_v as String
	var kn_i := int(kn_v)
	if (
		count_i != int(expected["count"])
		or sides_i != int(expected["sides"])
		or op_s != String(expected["keep_op"])
		or kn_i != int(expected["keep_n"])
	):
		return _decode_err("dice term parameters mismatch expression")
	var raw_rolls := rolls_v as Array
	var raw_kept := kept_v as Array
	if raw_rolls.size() != count_i or raw_kept.size() != count_i:
		return _decode_err("rolls/kept size mismatch")
	var rolls_clean: Array[int] = []
	var kept_clean: Array[bool] = []
	var kept_sum := 0
	for i in count_i:
		if not raw_rolls[i] is int or not raw_kept[i] is bool:
			return _decode_err("invalid roll element")
		var rv := int(raw_rolls[i])
		if rv < 1 or rv > sides_i:
			return _decode_err("die roll %d out of 1..%d" % [rv, sides_i])
		var kv := bool(raw_kept[i])
		rolls_clean.append(rv)
		kept_clean.append(kv)
		if kv:
			kept_sum += rv
	var expected_kept := _compute_kept_mask(rolls_clean, op_s, kn_i)
	if kept_clean != expected_kept:
		return _decode_err("kept mask mismatches keep/drop rule")
	if sub_i != sign_i * kept_sum:
		return _decode_err("dice term subtotal mismatch")
	return {
		"ok": true,
		"term":
		{
			"kind": "dice",
			"sign": sign_i,
			"count": count_i,
			"sides": sides_i,
			"keep_op": op_s,
			"keep_n": kn_i,
			"rolls": rolls_clean,
			"kept": kept_clean,
			"subtotal": sub_i,
		},
	}


static func _wire_entry(entry: Dictionary) -> Dictionary:
	return {
		"id": String(entry.get("id", "")),
		"roller": String(entry.get("roller", "Player")),
		"expression": String(entry.get("expression", "")),
		"total": int(entry.get("total", 0)),
		"terms": (entry.get("terms", []) as Array).duplicate(true),
		"breakdown": String(entry.get("breakdown", "")),
		"is_crit": bool(entry.get("is_crit", false)),
		"is_fumble": bool(entry.get("is_fumble", false)),
		"secret": bool(entry.get("secret", false)),
	}


static func _format_normalized_expression(terms: Array[Dictionary]) -> String:
	var out := ""
	for i in terms.size():
		var t := terms[i]
		var sign_i := int(t["sign"])
		if i == 0:
			if sign_i < 0:
				out += "-"
		else:
			out += "-" if sign_i < 0 else "+"
		if String(t["kind"]) == "mod":
			out += str(int(t["value"]))
		else:
			var count := int(t["count"])
			var sides := int(t["sides"])
			var op := String(t["keep_op"])
			var kn := int(t["keep_n"])
			var count_prefix := "" if count == 1 and op.is_empty() else str(count)
			out += "%sd%d" % [count_prefix, sides]
			if not op.is_empty():
				out += "%s%d" % [op, kn]
	return out


static func _is_digit_char(code: int) -> bool:
	return code >= 48 and code <= 57


static func _is_digits(s: String) -> bool:
	if s.is_empty():
		return false
	for i in s.length():
		if not _is_digit_char(s.unicode_at(i)):
			return false
	return true


## Parses a non-negative decimal string up to `cap`, returning -1 on overflow or > cap.
static func _parse_bounded_int(s: String, cap: int) -> int:
	if s.is_empty() or s.length() > 10:
		return -1
	var acc := 0
	for i in s.length():
		var digit := s.unicode_at(i) - 48
		if digit < 0 or digit > 9:
			return -1
		acc = acc * 10 + digit
		if acc > cap:
			return -1
	return acc


static func _clean_str(raw: String, max_len: int) -> String:
	var out := ""
	for i in raw.length():
		var code := raw.unicode_at(i)
		if code >= 32 and code != 127:
			out += raw[i]
	out = out.strip_edges()
	if out.length() > max_len:
		out = out.substr(0, max_len).strip_edges()
	return out


static func _parse_err(reason: String) -> Dictionary:
	return {"ok": false, "expression": "", "terms": [] as Array[Dictionary], "error": reason}


static func _decode_err(reason: String) -> Dictionary:
	return {"ok": false, "entry": {}, "problem": reason}
