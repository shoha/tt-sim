class_name LightEditor
extends RefCounted

## AuthoringEditor's edits of the map's light sources (`AuthoringEditor.lights`; the model is
## docs/systems/lights.md): adding, changing and deleting a placed light. Map XZ in and out.
##
## Each edit replaces MapDocument.lights whole and is one history entry whose parts are the list's
## JSON form before and after (MapLightIO.list_json); apply_list() is both its undo and redo and the
## live "lights" edit a peer applies, so the document, its undo and every peer hold the same list by
## construction. Every edit is checked against MapLightIO's rules first and refused whole
## (last_refusal, last_problem). The map's LightView follows the list into the pool field and draws
## the stand-in marks; a held drag never writes the document until its release (LightBrush).

## Why the last edit made nothing (last_refusal).
const REFUSED_MISSING := &"missing"
const REFUSED_FULL := &"full"
const REFUSED_INVALID := &"invalid"

## Why the last edit made nothing, or &"".
var last_refusal: StringName = &""
## Why MapLightIO refused the last invalid list, or "".
var last_problem: String = ""
## The editor (weak: it owns this object).
var _owner: WeakRef = null


static func create(editor: AuthoringEditor) -> LightEditor:
	var lights := LightEditor.new()
	lights._owner = weakref(editor)
	# Map building: the map's LightView shows the marks an author needs (daylight's foot glyph).
	var root := editor.map_root if is_instance_valid(editor.map_root) else null
	var view := root.get_node_or_null(NodePath(LightView.NODE_NAME)) as LightView if root else null
	if view != null:
		view.authoring = true
	return lights


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor


## A deep copy of the document's records.
func records() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l in _editor().document.lights:
		out.append(l.duplicate(true))
	return out


## The record with id `id` (a copy), or {}.
func record(id: int) -> Dictionary:
	var lights := _editor().document.lights
	var i := MapLightIO.index_of(lights, id)
	return lights[i].duplicate(true) if i >= 0 else {}


## Adds a light of `kind` at map point `at`, its kind's preset whole; `changes` (any of position
## `at`, `height`, `radius`, `color`, `strength`) overrides the preset. Returns the new id, or -1
## with last_refusal set.
func add_light(kind: String, at: Vector2, changes: Dictionary = {}) -> int:
	var list := records()
	var id := MapLightIO.free_id(list)
	if id < 0 or list.size() >= MapLightIO.MAX_LIGHTS:
		_refuse(REFUSED_FULL)
		return -1
	var r := MapLightIO.record(id, kind, at)
	_merge(r, changes)
	list.append(r)
	return id if _change("Place light", list) else -1


## Changes light `id`: any of `at` (map XZ), `height`, `radius` (clamped to its kind's bounds),
## `color`, `strength` and `kind` in `changes`. A new kind keeps the light's place and takes the
## kind's preset for the rest unless `changes` sets it.
func change_light(id: int, changes: Dictionary) -> bool:
	var list := records()
	var i := MapLightIO.index_of(list, id)
	if i < 0:
		return _refuse(REFUSED_MISSING)
	var r: Dictionary = list[i]
	if changes.has("kind") and String(changes["kind"]) != String(r["kind"]):
		r = MapLightIO.record(id, String(changes["kind"]), r["at"])
	_merge(r, changes)
	list[i] = r
	return _change("Change light", list)


## Deletes light `id`.
func delete_light(id: int) -> bool:
	var list := records()
	var i := MapLightIO.index_of(list, id)
	if i < 0:
		return _refuse(REFUSED_MISSING)
	list.remove_at(i)
	return _change("Delete light", list)


## Puts the list of JSON form `json` (MapLightIO.list_json) into the document: the undo and redo
## of an edit, and a live lights edit. A form MapLightIO refuses leaves the document as it is (a
## live edit was checked before it got here).
func apply_list(json: Dictionary) -> void:
	var doc := _editor().document
	var read: Variant = MapLightIO.list_from(json, doc.extent_m())
	if read is Array:
		doc.lights = read
	else:
		push_warning("LightEditor: refused a list: %s" % read)


## `changes` onto record `r`: the radius clamped to the kind's bounds.
static func _merge(r: Dictionary, changes: Dictionary) -> void:
	for key in ["at", "height", "radius", "color", "strength"]:
		if changes.has(key):
			r[key] = changes[key]
	r["radius"] = MapLightIO.clamp_radius(String(r["kind"]), float(r["radius"]))
	r["height"] = clampf(float(r["height"]), 0.0, MapLightIO.MAX_HEIGHT_M)
	r["strength"] = clampf(float(r["strength"]), 0.0, 1.0)


## Records the document's list becoming `after`: one history entry (see the header). False with
## last_refusal set when the list breaks a rule MapLightIO holds.
func _change(label: String, after: Array[Dictionary]) -> bool:
	last_refusal = &""
	last_problem = ""
	var e := _editor()
	var doc := e.document
	var wanted := MapLightIO.list_json(after)
	var problem: Variant = MapLightIO.list_from(wanted, doc.extent_m())
	if problem is String:
		last_problem = problem
		return _refuse(REFUSED_INVALID)
	e.commit_prop_edit()
	if e.is_stroking():
		e.end_stroke()
	var before := MapLightIO.list_json(doc.lights)
	apply_list(wanted)
	(
		e
		. history
		. record(
			{
				"label": label,
				"undo": apply_list.bind(before),
				"redo": apply_list.bind(wanted),
				"bytes": var_to_bytes(before).size() + var_to_bytes(wanted).size(),
			}
		)
	)
	e.edited.emit()
	return true


func _refuse(why: StringName) -> bool:
	last_refusal = why
	return false
