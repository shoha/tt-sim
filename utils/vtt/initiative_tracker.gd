class_name InitiativeTracker
extends RefCounted

## Synced tabletop Initiative & Turn Tracker model + hardened P2P wire codec.
##
## Tracks round number, ordered combatants (`token_id`, `label`, `initiative`, `tiebreak`,
## `hidden_from_players`), active turn index, and active/started state. Pure RefCounted so every
## turn rule, player-visibility filter, and hostile-packet validation case is unit-tested cleanly.

signal changed
signal turn_changed(entry: Dictionary, round_number: int)

const FORMAT := 1
const PACKET_KIND_FULL := 0
const HEADER_BYTES := 6
const COMPRESSION := FileAccess.COMPRESSION_ZSTD
const MAX_COMPRESSED_BYTES := 16 * 1024
const MAX_RAW_BYTES := 64 * 1024
const MAX_ENTRIES := 64
const MAX_LABEL_LEN := 64
const MAX_ID_LEN := 128
const MIN_INITIATIVE := -999
const MAX_INITIATIVE := 999
const MIN_TIEBREAK := -9999
const MAX_TIEBREAK := 9999
const MAX_ROUND := 9999

var started: bool = false
var round_number: int = 1
var active_index: int = -1
var entries: Array[Dictionary] = []


## Adds a combatant (or updates an existing entry with the same non-empty `token_id`).
## Returns the stored entry dictionary, or empty if rejected/at capacity.
func add_entry(
	token_id: String,
	label: String,
	initiative: int = 0,
	tiebreak: int = 0,
	hidden_from_players: bool = false,
) -> Dictionary:
	var clean_id := _clean_str(token_id, MAX_ID_LEN)
	var clean_label := _clean_str(label, MAX_LABEL_LEN)
	if clean_label.is_empty():
		clean_label = "Combatant"
	var clamped_init := clampi(initiative, MIN_INITIATIVE, MAX_INITIATIVE)
	var clamped_tie := clampi(tiebreak, MIN_TIEBREAK, MAX_TIEBREAK)

	if not clean_id.is_empty():
		for i in entries.size():
			if String(entries[i]["token_id"]) == clean_id:
				entries[i]["label"] = clean_label
				entries[i]["initiative"] = clamped_init
				entries[i]["tiebreak"] = clamped_tie
				entries[i]["hidden_from_players"] = hidden_from_players
				changed.emit()
				return entries[i].duplicate()

	if entries.size() >= MAX_ENTRIES:
		return {}

	var entry := {
		"token_id": clean_id,
		"label": clean_label,
		"initiative": clamped_init,
		"tiebreak": clamped_tie,
		"hidden_from_players": hidden_from_players,
	}
	entries.append(entry)
	if started and active_index < 0:
		active_index = 0
	changed.emit()
	return entry.duplicate()


## Removes the combatant at `index`, preserving the active combatant cleanly.
func remove_entry(index: int) -> bool:
	if index < 0 or index >= entries.size():
		return false
	entries.remove_at(index)
	if entries.is_empty():
		active_index = -1
	elif index < active_index:
		active_index -= 1
	elif index == active_index:
		active_index = active_index % entries.size()
	changed.emit()
	return true


## Removes the combatant matching `token_id`, if present.
func remove_by_token_id(token_id: String) -> bool:
	if token_id.is_empty():
		return false
	for i in entries.size():
		if String(entries[i]["token_id"]) == token_id:
			return remove_entry(i)
	return false


## Updates a combatant's initiative (and optionally tiebreak).
func set_entry_initiative(index: int, initiative: int, tiebreak: int = 0) -> bool:
	if index < 0 or index >= entries.size():
		return false
	entries[index]["initiative"] = clampi(initiative, MIN_INITIATIVE, MAX_INITIATIVE)
	entries[index]["tiebreak"] = clampi(tiebreak, MIN_TIEBREAK, MAX_TIEBREAK)
	changed.emit()
	return true


## Marks whether the combatant at `index` is hidden from Players.
func set_entry_hidden(index: int, hidden: bool) -> bool:
	if index < 0 or index >= entries.size():
		return false
	if bool(entries[index]["hidden_from_players"]) == hidden:
		return false
	entries[index]["hidden_from_players"] = hidden
	changed.emit()
	return true


## Updates `hidden_from_players` by `token_id`. Returns true if state changed.
func set_token_hidden(token_id: String, hidden: bool) -> bool:
	if token_id.is_empty():
		return false
	for i in entries.size():
		if String(entries[i]["token_id"]) == token_id:
			return set_entry_hidden(i, hidden)
	return false


## Updates label by `token_id` (e.g. after token rename). Returns true if state changed.
func rename_token(token_id: String, new_label: String) -> bool:
	if token_id.is_empty():
		return false
	var clean := _clean_str(new_label, MAX_LABEL_LEN)
	if clean.is_empty():
		return false
	for i in entries.size():
		if String(entries[i]["token_id"]) == token_id:
			if String(entries[i]["label"]) == clean:
				return false
			entries[i]["label"] = clean
			changed.emit()
			return true
	return false


## Sorts combatants descending by initiative, then tiebreak, then natural label, preserving the
## currently active entry.
func sort_desc() -> void:
	var active_ref: Dictionary = {}
	if active_index >= 0 and active_index < entries.size():
		active_ref = entries[active_index]
	entries.sort_custom(_entry_before)
	if not active_ref.is_empty():
		active_index = entries.find(active_ref)
	elif started and not entries.is_empty():
		active_index = 0
	changed.emit()


## Rolls 1d20 initiative + tiebreaker for every entry, sorts descending, and begins Round 1.
func roll_all(rng: RandomNumberGenerator = null) -> void:
	var gen := rng
	if gen == null:
		gen = RandomNumberGenerator.new()
		gen.randomize()
	for entry in entries:
		entry["initiative"] = gen.randi_range(1, 20)
		entry["tiebreak"] = gen.randi_range(1, 100)
	entries.sort_custom(_entry_before)
	started = not entries.is_empty()
	round_number = 1
	active_index = 0 if started else -1
	changed.emit()
	if started:
		turn_changed.emit(active_entry(), round_number)


## Starts tracking at the current round and first entry (when non-empty).
func start() -> void:
	started = true
	round_number = maxi(round_number, 1)
	if not entries.is_empty() and (active_index < 0 or active_index >= entries.size()):
		active_index = 0
	changed.emit()
	if active_index >= 0:
		turn_changed.emit(active_entry(), round_number)


## Advances to the next combatant's turn, incrementing `round_number` when wrapping to index 0.
func next_turn() -> Dictionary:
	if entries.is_empty():
		return {}
	if not started or active_index < 0:
		start()
		return active_entry()
	active_index += 1
	if active_index >= entries.size():
		active_index = 0
		round_number = mini(round_number + 1, MAX_ROUND)
	var cur := active_entry()
	changed.emit()
	turn_changed.emit(cur, round_number)
	return cur


## Steps back to the previous combatant's turn, decrementing `round_number` (floor 1) on wrap.
func prev_turn() -> Dictionary:
	if entries.is_empty():
		return {}
	if not started or active_index < 0:
		start()
		return active_entry()
	active_index -= 1
	if active_index < 0:
		active_index = entries.size() - 1
		round_number = maxi(round_number - 1, 1)
	var cur := active_entry()
	changed.emit()
	turn_changed.emit(cur, round_number)
	return cur


## Clears all combatants and resets combat to idle Round 1.
func clear() -> void:
	started = false
	round_number = 1
	active_index = -1
	entries.clear()
	changed.emit()


## Returns a copy of the currently active combatant entry, or `{}` if none.
func active_entry() -> Dictionary:
	if not started or active_index < 0 or active_index >= entries.size():
		return {}
	return entries[active_index].duplicate()


## Returns the active combatant's token_id, or `""` when no token is active.
func active_token_id() -> String:
	var cur := active_entry()
	return String(cur.get("token_id", ""))


## Returns a perspective-filtered view of the tracker:
##   - GM view (`is_gm == true`) sees all combatants (with `hidden_from_players` preserved).
##   - Player view (`is_gm == false`) excludes every entry whose `hidden_from_players` is true
##     OR whose `token_id` appears in `extra_hidden_token_ids` (e.g. locally FoW-hidden tokens).
##   - If the active combatant is hidden from Players, `active_index` in the returned view is `-1`
##     so Players never learn when a hidden enemy takes its turn.
func visible_view(is_gm: bool, extra_hidden_token_ids: Dictionary = {}) -> Dictionary:
	if is_gm:
		var gm_entries: Array[Dictionary] = []
		for entry in entries:
			gm_entries.append(entry.duplicate())
		return {
			"started": started,
			"round_number": round_number,
			"active_index": active_index,
			"entries": gm_entries,
		}
	var vis_entries: Array[Dictionary] = []
	var vis_active := -1
	for i in entries.size():
		var entry := entries[i]
		var tid := String(entry["token_id"])
		var is_hidden := (
			bool(entry["hidden_from_players"])
			or (not tid.is_empty() and bool(extra_hidden_token_ids.get(tid, false)))
		)
		if is_hidden:
			continue
		if i == active_index:
			vis_active = vis_entries.size()
		vis_entries.append(entry.duplicate())
	return {
		"started": started,
		"round_number": round_number,
		"active_index": vis_active,
		"entries": vis_entries,
	}


# =============================================================================
# HARDENED P2P SYNC CODEC
# =============================================================================


## Encodes the tracker state into a compact zstd-compressed packet.
## When `strip_hidden` is true (used when the Host broadcasts to Players), GM-hidden entries are
## omitted on the wire so Players cannot sniff hidden ambushers from network packets.
func encode_sync(strip_hidden: bool = false, extra_hidden_ids: Dictionary = {}) -> PackedByteArray:
	var view := visible_view(not strip_hidden, extra_hidden_ids)
	var wire_entries: Array[Dictionary] = []
	for entry: Dictionary in view["entries"]:
		(
			wire_entries
			. append(
				{
					"token_id": String(entry["token_id"]),
					"label": String(entry["label"]),
					"initiative": int(entry["initiative"]),
					"tiebreak": int(entry["tiebreak"]),
					"hidden_from_players": bool(entry["hidden_from_players"]),
				}
			)
		)
	var payload := {
		"started": bool(view["started"]),
		"round_number": int(view["round_number"]),
		"active_index": int(view["active_index"]),
		"entries": wire_entries,
	}
	var raw := var_to_bytes(payload)
	var out := PackedByteArray()
	out.resize(HEADER_BYTES)
	out.encode_u8(0, FORMAT)
	out.encode_u8(1, PACKET_KIND_FULL)
	out.encode_u32(2, raw.size())
	out.append_array(raw.compress(COMPRESSION))
	return out


## Strictly validates untrusted wire bytes. Returns {"ok": bool, "data": Dictionary, "problem": ""}.
static func decode_sync(bytes: PackedByteArray) -> Dictionary:
	if bytes.size() <= HEADER_BYTES:
		return _refused("initiative packet too short (%d bytes)" % bytes.size())
	if bytes.size() > MAX_COMPRESSED_BYTES:
		return _refused("initiative packet too large (%d bytes)" % bytes.size())
	if bytes.decode_u8(0) != FORMAT:
		return _refused("initiative format %d != %d" % [bytes.decode_u8(0), FORMAT])
	if bytes.decode_u8(1) != PACKET_KIND_FULL:
		return _refused("unknown initiative packet kind %d" % bytes.decode_u8(1))
	var raw_size := bytes.decode_u32(2)
	if raw_size < 1 or raw_size > MAX_RAW_BYTES:
		return _refused("initiative raw size %d outside 1..%d" % [raw_size, MAX_RAW_BYTES])
	var raw := bytes.slice(HEADER_BYTES).decompress(raw_size, COMPRESSION)
	if raw.size() != raw_size:
		return _refused("initiative inflate size mismatch (%d != %d)" % [raw.size(), raw_size])
	var parsed: Variant = bytes_to_var(raw)
	if not parsed is Dictionary:
		return _refused("initiative payload is not a dictionary")
	return _validate_payload(parsed as Dictionary)


## Applies validated wire bytes to this tracker. Returns true on success; leaves state untouched
## and returns false on any malformed or hostile payload.
func apply_sync_bytes(bytes: PackedByteArray) -> bool:
	var decoded := decode_sync(bytes)
	if not bool(decoded["ok"]):
		push_warning("InitiativeTracker: refused sync packet: %s" % String(decoded["problem"]))
		return false
	var data: Dictionary = decoded["data"]
	started = bool(data["started"])
	round_number = int(data["round_number"])
	entries = (data["entries"] as Array[Dictionary]).duplicate(true)
	active_index = int(data["active_index"])
	changed.emit()
	if started and active_index >= 0 and active_index < entries.size():
		turn_changed.emit(active_entry(), round_number)
	return true


static func _validate_payload(dict: Dictionary) -> Dictionary:
	var started_v: Variant = dict.get("started", null)
	if not started_v is bool:
		return _refused("invalid started flag")
	var round_v: Variant = dict.get("round_number", null)
	if not round_v is int:
		return _refused("invalid round_number")
	var r_num := int(round_v)
	if r_num < 1 or r_num > MAX_ROUND:
		return _refused("round_number %d out of range" % r_num)
	var entries_v: Variant = dict.get("entries", null)
	if not entries_v is Array:
		return _refused("invalid entries array")
	var raw_entries := entries_v as Array
	if raw_entries.size() > MAX_ENTRIES:
		return _refused("entry count %d exceeds %d" % [raw_entries.size(), MAX_ENTRIES])
	var active_v: Variant = dict.get("active_index", null)
	if not active_v is int:
		return _refused("invalid active_index")
	var a_idx := int(active_v)
	if a_idx < -1 or a_idx >= raw_entries.size():
		return _refused("active_index %d out of range" % a_idx)
	var clean_entries: Array[Dictionary] = []
	for item in raw_entries:
		if not item is Dictionary:
			return _refused("entry is not a dictionary")
		var d := item as Dictionary
		var tid_v: Variant = d.get("token_id", null)
		var lbl_v: Variant = d.get("label", null)
		var init_v: Variant = d.get("initiative", null)
		var tie_v: Variant = d.get("tiebreak", null)
		var hid_v: Variant = d.get("hidden_from_players", null)
		if (
			not tid_v is String
			or not lbl_v is String
			or not init_v is int
			or not tie_v is int
			or not hid_v is bool
		):
			return _refused("invalid entry field types")
		var tid := tid_v as String
		var lbl := _clean_str(lbl_v as String, MAX_LABEL_LEN)
		var init_i := int(init_v)
		var tie_i := int(tie_v)
		if tid.length() > MAX_ID_LEN or lbl.is_empty():
			return _refused("invalid entry id or label")
		if init_i < MIN_INITIATIVE or init_i > MAX_INITIATIVE:
			return _refused("initiative %d out of range" % init_i)
		if tie_i < MIN_TIEBREAK or tie_i > MAX_TIEBREAK:
			return _refused("tiebreak %d out of range" % tie_i)
		(
			clean_entries
			. append(
				{
					"token_id": tid,
					"label": lbl,
					"initiative": init_i,
					"tiebreak": tie_i,
					"hidden_from_players": bool(hid_v),
				}
			)
		)
	return {
		"ok": true,
		"data":
		{
			"started": bool(started_v),
			"round_number": r_num,
			"active_index": a_idx,
			"entries": clean_entries,
		},
		"problem": "",
	}


static func _entry_before(a: Dictionary, b: Dictionary) -> bool:
	var init_a := int(a["initiative"])
	var init_b := int(b["initiative"])
	if init_a != init_b:
		return init_a > init_b
	var tie_a := int(a["tiebreak"])
	var tie_b := int(b["tiebreak"])
	if tie_a != tie_b:
		return tie_a > tie_b
	var cmp := String(a["label"]).naturalnocasecmp_to(String(b["label"]))
	if cmp != 0:
		return cmp < 0
	return String(a["token_id"]) < String(b["token_id"])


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


static func _refused(reason: String) -> Dictionary:
	return {"ok": false, "data": {}, "problem": reason}
