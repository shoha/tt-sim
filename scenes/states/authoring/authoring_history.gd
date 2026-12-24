class_name AuthoringHistory
extends RefCounted

## Stroke-level undo and redo for authoring mode. The drawer's undo and redo items and
## Ctrl+Z / Ctrl+Y go through here, and are disabled while there is nothing to undo or redo.
##
## This is the seam the brush tools record into. An entry is {"label": String, "undo":
## Callable, "redo": Callable}: the brush stores whatever it needs (per-chunk mask diffs,
## per the design) in the two callables' bound arguments, and they re-apply it and
## regenerate the touched chunks. The stack itself never looks inside an entry, so the
## storage format stays the brush's to choose. Every undo and redo is an edit for
## AuthoringSession (the owner marks it), so undoing back to the saved state still counts
## as unsaved.
##
## Memory. An entry may carry "bytes", the size of what its callables hold (a brush
## stroke's compressed mask diff, typically 2 to 20 KB). The oldest entries are dropped
## while the stack holds more than MAX_ENTRIES entries or more than max_bytes in total, so
## a long session of huge strokes cannot grow without bound. The newest entry always stays.
##
## Observers. recorded, undone and redone carry the entry itself, after its action has run:
## the table's live edits (LiveEdits) turn each into ops (LiveEditCodec.ops_of, the before
## side for an undo) without reaching into the stacks.
##
## Groups. Between begin_group() and end_group() every record() goes into one group instead
## of the stack, and end_group() records them as one entry whose "parts" are those entries in
## order: its redo runs theirs in order, its undo theirs in reverse, so one Ctrl+Z takes back
## a change made of several strokes (a fire: the burnt biome, then the ash).

signal changed
## A new entry went onto the undo stack (record()).
signal recorded(entry: Dictionary)
## `entry`'s undo has run (undo()).
signal undone(entry: Dictionary)
## `entry`'s redo has run (redo()).
signal redone(entry: Dictionary)

const MAX_ENTRIES := 100
## Default memory cap across both stacks.
const MAX_BYTES := 64 * 1024 * 1024

var max_bytes: int = MAX_BYTES

var _undo: Array[Dictionary] = []
var _redo: Array[Dictionary] = []
## The entries of the open group (begin_group), or null when none is open.
var _group: Variant = null


## Records a done action. Clears the redo stack; drops the oldest entries past MAX_ENTRIES or
## max_bytes. Inside a group (begin_group) it joins the group instead.
func record(entry: Dictionary) -> void:
	if _group != null:
		(_group as Array).append(entry)
		return
	seal_coalescing()
	_undo.append(entry)
	_redo.clear()
	while _undo.size() > 1 and (_undo.size() > MAX_ENTRIES or held_bytes() > max_bytes):
		_undo.pop_front()
	recorded.emit(entry)
	changed.emit()


## Records a done action, coalescing with the newest undo entry when both carry the same non-empty
## `merge_key` within `merge_window_ms` (for example rapid slider drags or typing a map name): the
## original `undo` side is kept while `redo`, `label`, `bytes` and timestamp advance, so a drag
## produces one undo step instead of dozens. Pass `now_ms >= 0` in tests for deterministic timing.
## If `entry` carries matching `"merge_before"` and `"merge_after"` keys that cancel out to the
## original `"merge_before"` value (e.g. Escape reverting a rename), the coalesced entry is popped.
func record_coalesced(
	entry: Dictionary, merge_key: String, merge_window_ms: int = 800, now_ms: int = -1
) -> void:
	var ts := Time.get_ticks_msec() if now_ms < 0 else now_ms
	if _group == null and merge_key != "" and not _undo.is_empty():
		var top: Dictionary = _undo.back()
		var last_ms := int(top.get("merge_ms", -1))
		if (
			String(top.get("merge_key", "")) == merge_key
			and last_ms >= 0
			and ts - last_ms <= merge_window_ms
		):
			if (
				top.has("merge_before")
				and entry.has("merge_after")
				and top["merge_before"] == entry["merge_after"]
			):
				_undo.pop_back()
				_redo.clear()
				changed.emit()
				return
			top["redo"] = entry.get("redo", Callable())
			top["label"] = entry.get("label", top.get("label", ""))
			top["bytes"] = int(entry.get("bytes", top.get("bytes", 0)))
			top["merge_ms"] = ts
			_redo.clear()
			changed.emit()
			return
	if merge_key != "":
		entry["merge_key"] = merge_key
		entry["merge_ms"] = ts
	record(entry)


## Prevents the next coalesced edit from merging into the newest undo entry (for example when an
## inline rename finishes on Enter or focus exit).
func seal_coalescing() -> void:
	if _undo.is_empty():
		return
	var top: Dictionary = _undo.back()
	top.erase("merge_key")
	top.erase("merge_ms")


## Opens a group: the entries recorded until end_group() become one (see the header).
func begin_group() -> void:
	_group = []


## True while a group is open (begin_group without its end_group): an edit that finds one open
## joins it instead of opening its own, so two edits can make one entry (a plaza moved between
## villages).
func is_grouping() -> bool:
	return _group != null


## Closes the group and records its entries as one entry labeled `label`, {"label", "undo",
## "redo", "parts", "bytes"}, which it returns; a group with nothing in it records nothing
## and returns {}.
func end_group(label: String) -> Dictionary:
	var parts: Array = _group if _group != null else []
	_group = null
	if parts.is_empty():
		return {}
	var held := 0
	for part: Dictionary in parts:
		held += int(part.get("bytes", 0))
	var entry := {
		"label": label,
		"undo": run_parts.bind(parts, false),
		"redo": run_parts.bind(parts, true),
		"parts": parts,
		"bytes": held,
	}
	record(entry)
	return entry


## Runs the redo of every entry of `parts` in order (`is_redo`), or their undo in reverse.
static func run_parts(parts: Array, is_redo: bool) -> void:
	var ordered := parts.duplicate()
	if not is_redo:
		ordered.reverse()
	for part: Dictionary in ordered:
		var action: Callable = part.get("redo" if is_redo else "undo", Callable())
		if action.is_valid():
			action.call()


## Bytes held by every entry that says how much it holds.
func held_bytes() -> int:
	var total := 0
	for stack in [_undo, _redo]:
		for entry in stack:
			total += int(entry.get("bytes", 0))
	return total


func undo_count() -> int:
	return _undo.size()


func can_undo() -> bool:
	return not _undo.is_empty()


func can_redo() -> bool:
	return not _redo.is_empty()


## The label of the entry undo() would take back next, "" when there is none.
func next_undo_label() -> String:
	return "" if _undo.is_empty() else String(_undo.back().get("label", ""))


## The label of the entry redo() would put back next, "" when there is none.
func next_redo_label() -> String:
	return "" if _redo.is_empty() else String(_redo.back().get("label", ""))


## True when `entry` is the one undo() would take back next (an undo toast's entry is undone
## only while nothing newer stands on it).
func is_newest(entry: Dictionary) -> bool:
	return not _undo.is_empty() and is_same(_undo.back(), entry)


## Undoes the newest entry; returns its label, or "" when there was nothing to undo.
func undo() -> String:
	if _undo.is_empty():
		return ""
	var entry: Dictionary = _undo.pop_back()
	entry.erase("merge_ms")
	seal_coalescing()
	var action: Callable = entry.get("undo", Callable())
	if action.is_valid():
		action.call()
	_redo.append(entry)
	undone.emit(entry)
	changed.emit()
	return String(entry.get("label", ""))


## Redoes the newest undone entry; returns its label, or "" when there was nothing to redo.
func redo() -> String:
	if _redo.is_empty():
		return ""
	var entry: Dictionary = _redo.pop_back()
	entry.erase("merge_ms")
	var action: Callable = entry.get("redo", Callable())
	if action.is_valid():
		action.call()
	_undo.append(entry)
	redone.emit(entry)
	changed.emit()
	return String(entry.get("label", ""))


func clear() -> void:
	_undo.clear()
	_redo.clear()
	changed.emit()
