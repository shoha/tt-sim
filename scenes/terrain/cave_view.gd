class_name CaveView
extends Node3D

## Scene host for a map's `CaveOverhangCollar` children, synced from `MapDocument.caves`.
## Supports live mid-sculpt visual resnap (`resnap_intersecting(..., false)`), full collision
## resnap on stroke release (`resnap_intersecting(..., true)`), and non-destructive Cutaway View
## (`set_cutaway(enabled)`).

const NODE_NAME := "CaveView"

var cutaway: bool = false
var sheet_id: String = RenderStyle.DEFAULT_SHEET
var mood: String = RenderStyle.SEASON_SUMMER
var elevation: float = 45.0
var _collars: Dictionary = {}  # cave_id: int -> CaveOverhangCollar
var _specs: Dictionary = {}  # cave_id: int -> Dictionary (signature for skip-unchanged)
var _doc: MapDocument = null
var _environment: LevelEnvironmentManager = null


func _exit_tree() -> void:
	disconnect_environment()


static func create(doc: MapDocument) -> CaveView:
	var view := CaveView.new()
	view.name = NODE_NAME
	view._doc = doc
	view.sync(doc, true)
	return view


## Returns the CaveView child on `root`, or null.
static func of_map(root: Node3D) -> CaveView:
	if not is_instance_valid(root):
		return null
	return root.get_node_or_null(NodePath(NODE_NAME)) as CaveView


## Returns the CaveView child on `root`, creating one when missing.
static func ensure_on(root: Node3D, doc: MapDocument) -> CaveView:
	var existing := of_map(root)
	if existing != null:
		return existing
	var view := create(doc)
	root.add_child(view)
	return view


## Reconciles CaveOverhangCollar children against `doc.caves`.
func sync(doc: MapDocument, rebuild_collision: bool = true) -> void:
	_doc = doc
	if doc == null:
		return
	var keep := {}
	for cave: Dictionary in doc.caves:
		var id := int(cave["id"])
		keep[id] = true
		var spec := MapCaveIO.collar_spec(cave)
		var existing: CaveOverhangCollar = _collars.get(id)
		if existing != null and is_instance_valid(existing):
			if _specs.get(id) != spec:
				existing.spec = spec
				existing.resnap(doc, rebuild_collision)
				_specs[id] = spec.duplicate(true)
			existing.set_cutaway(cutaway)
		else:
			var col := CaveOverhangCollar.create(doc, spec)
			col.name = "CaveCollar_%d" % id
			col.apply_sheet_tones(sheet_id, mood, elevation)
			col.set_cutaway(cutaway)
			add_child(col)
			_collars[id] = col
			_specs[id] = spec.duplicate(true)
	for id: int in _collars.keys():
		if not keep.has(id):
			var stale: CaveOverhangCollar = _collars[id]
			_collars.erase(id)
			_specs.erase(id)
			if is_instance_valid(stale):
				stale.queue_free()


## Resnaps every collar to `doc`'s live heights (`rebuild_collision = false` mid-stroke).
func resnap_all(doc: MapDocument, rebuild_collision: bool = false) -> int:
	_doc = doc
	if doc == null or _collars.is_empty():
		return 0
	var count := 0
	for col: CaveOverhangCollar in _collars.values():
		if is_instance_valid(col):
			col.resnap(doc, rebuild_collision)
			count += 1
	return count


## Resnaps only collars whose bounds intersect `world_rect` (map-frame XZ meters).
func resnap_intersecting(
	doc: MapDocument, world_rect: Rect2, rebuild_collision: bool = false
) -> int:
	_doc = doc
	if doc == null or _collars.is_empty() or not world_rect.has_area():
		return 0
	var count := 0
	for col: CaveOverhangCollar in _collars.values():
		if not is_instance_valid(col):
			continue
		if CaveOverhangCollar.spec_bounds(col.spec).intersects(world_rect, true):
			col.resnap(doc, rebuild_collision)
			count += 1
	return count


## Updates sheet rock/floor tones across every collar to match the level's active season/mood.
func apply_look(p_sheet: String, p_mood: String, p_elevation: float = 45.0) -> void:
	sheet_id = p_sheet if not p_sheet.is_empty() else RenderStyle.DEFAULT_SHEET
	mood = p_mood if not p_mood.is_empty() else RenderStyle.SEASON_SUMMER
	elevation = p_elevation
	for col: CaveOverhangCollar in _collars.values():
		if is_instance_valid(col):
			col.apply_sheet_tones(sheet_id, mood, elevation)


## Subscribes this CaveView to live `painted_look_changed` updates from `env` so Play and
## Authoring edits to Season, Mood, or Time-of-Day re-tone cave rock immediately, and applies
## `env`'s current painted look right away. Idempotent when already connected to `env`.
func connect_environment(env: LevelEnvironmentManager) -> void:
	if env == null:
		disconnect_environment()
		return
	if (
		_environment == env
		and _environment.painted_look_changed.is_connected(_on_painted_look_changed)
	):
		return
	disconnect_environment()
	_environment = env
	_environment.painted_look_changed.connect(_on_painted_look_changed)
	var state := _environment.painted_state()
	if not state.is_empty():
		_on_painted_look_changed(state)
	else:
		var style := _environment.get_render_style()
		apply_look(
			String(style.get("sheet", "")),
			String(style.get("mood", "")),
			_environment.current_sun_elevation()
		)


## Unsubscribes from the bound LevelEnvironmentManager's `painted_look_changed` signal.
func disconnect_environment() -> void:
	if is_instance_valid(_environment):
		if _environment.painted_look_changed.is_connected(_on_painted_look_changed):
			_environment.painted_look_changed.disconnect(_on_painted_look_changed)
	_environment = null


func _on_painted_look_changed(state: Dictionary) -> void:
	if state.is_empty():
		return
	apply_look(
		String(state.get("sheet", "")),
		String(state.get("mood", "")),
		float(state.get("elevation", 45.0))
	)


## Non-destructively toggles Cutaway View across every cave overhang collar (hides overhang roofs
## visually without mutating collision, MapDocument, or TerraDoc).
func set_cutaway(enabled: bool) -> void:
	cutaway = enabled
	for col: CaveOverhangCollar in _collars.values():
		if is_instance_valid(col):
			col.set_cutaway(enabled)


func collar(id: int) -> CaveOverhangCollar:
	return _collars.get(id) as CaveOverhangCollar


func collar_count() -> int:
	return _collars.size()
