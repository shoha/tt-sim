class_name TerraLayersPane
extends Foldout

## Non-destructive Terrain Layers foldout for Authoring's Sculpt pane. Lists macro primitives
## from `TerraDoc` (Landforms, Stamps, Rivers, Ponds, Paths, Ramps, Cliffs, Caves, Erosion,
## and baked sculpt rasters) wired to `TerraDoc` / `TerraEditor` mute/unmute, reorder (`move`),
## delete (`remove`), and "Bake older strokes" (`consolidate`), each as one undoable gesture
## preserving the 0 B `ground.before` invariant.

const HillKind := preload("res://utils/terraform/kinds/hill/hill_kind.gd")
const RidgeKind := preload("res://utils/terraform/kinds/ridge/ridge_kind.gd")

## Macro primitive kinds surfaced in the layer stack (excludes base PLANE and raw PAINT coats).
const MACRO_KINDS: Array[int] = [
	TerraCore.HILL,
	TerraCore.RIDGE,
	TerraCore.RIVER,
	TerraCore.POND,
	TerraCore.PATH,
	TerraCore.SCULPT,
	TerraCore.RIVER_DRAWN,
	TerraCore.POND_DABS,
	TerraCore.HOLE,
	TerraCore.RAMP,
	TerraCore.CLIFF,
	TerraCore.ERODE,
]

var _terra_ref: WeakRef = null
var _list: VBoxContainer
var _empty_label: Label
var _strokes_label: Label
var _bake_button: Button
var _entries: Array[Dictionary] = []


func _init() -> void:
	name = "TerraLayersPane"
	title = "Terrain layers"
	title_variation = &"CaptionStrong"
	expanded = false
	_build_layers_ui()


func _build_layers_ui() -> void:
	var margin := MarginContainer.new()
	margin.name = "TerraLayersMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var root_box := VBoxContainer.new()
	root_box.name = "TerraLayersBody"
	root_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_box.theme_type_variation = &"BoxContainerSnug"

	_empty_label = Label.new()
	_empty_label.name = "TerraLayersEmpty"
	_empty_label.text = "No terrain layers yet."
	_empty_label.theme_type_variation = &"Caption"
	root_box.add_child(_empty_label)

	_list = VBoxContainer.new()
	_list.name = "TerraLayersList"
	_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_list.theme_type_variation = &"BoxContainerSnug"
	root_box.add_child(_list)

	var footer := VBoxContainer.new()
	footer.name = "TerraLayersFooter"
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.theme_type_variation = &"BoxContainerSnug"

	_strokes_label = Label.new()
	_strokes_label.name = "TerraLayersStrokesCaption"
	_strokes_label.theme_type_variation = &"Caption"
	footer.add_child(_strokes_label)

	_bake_button = UiActions.secondary("Bake older strokes", "device-floppy", footer)
	_bake_button.name = "BakeOlderStrokesButton"
	_bake_button.tooltip_text = ("Consolidate older sculpt strokes into compact rasters (undoable)")
	_bake_button.pressed.connect(func() -> void: bake_older_strokes())

	root_box.add_child(footer)
	margin.add_child(root_box)
	add_child(margin)
	_sync_bake_footer(null)


## Binds this pane to the open map's `TerraEditor` and populates the list.
func bind(terra_editor: TerraEditor) -> void:
	_terra_ref = weakref(terra_editor) if terra_editor != null else null
	refresh()


## Releases the bound `TerraEditor` and clears all layer rows (called on teardown).
func unbind() -> void:
	_terra_ref = null
	_entries.clear()
	_clear_rows()
	title = "Terrain layers"
	if _empty_label != null:
		_empty_label.visible = true
	_sync_bake_footer(null)


func _terra() -> TerraEditor:
	return _terra_ref.get_ref() as TerraEditor if _terra_ref != null else null


## Macro layer descriptors from `doc` in document order, with display metadata and move bounds.
## Pure.
static func macro_entries(doc: TerraDoc) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if doc == null:
		return out
	var indices: Array[int] = []
	for i in doc.prims.size():
		if int(doc.prims[i].get("kind", -1)) in MACRO_KINDS:
			indices.append(i)
	for pos in indices.size():
		var idx := indices[pos]
		var p: Dictionary = doc.prims[idx]
		var kind := int(p["kind"])
		var id := int(p["id"])
		var data: PackedFloat32Array = p["data"]
		(
			out
			. append(
				{
					"id": id,
					"kind": kind,
					"doc_index": idx,
					"label": _prim_label(kind, data, id),
					"icon": _prim_icon(kind),
					"muted": TerraDoc.is_muted(p),
					"can_move_up": pos > 0,
					"can_move_down": pos + 1 < indices.size(),
				}
			)
		)
	return out


## Live foldable stroke primitive count in `doc` (candidates for "Bake older strokes"). Pure.
static func foldable_count(doc: TerraDoc) -> int:
	if doc == null:
		return 0
	var count := 0
	for p in doc.prims:
		if TerraSculpt.FOLDABLE.has(int(p.get("kind", -1))) and not TerraDoc.is_muted(p):
			count += 1
	return count


## Current macro layer descriptors shown by this pane.
func entries() -> Array[Dictionary]:
	return _entries


## Rebuilds the layer rows and bake footer from the bound `TerraEditor`'s live `TerraDoc`.
func refresh() -> void:
	_clear_rows()
	var te := _terra()
	var s := te.session() if te != null and te.active() else null
	var doc: TerraDoc = s.terra if s != null else null
	_entries = macro_entries(doc)
	title = "Terrain layers (%d)" % _entries.size() if not _entries.is_empty() else "Terrain layers"
	_empty_label.visible = _entries.is_empty()
	for entry in _entries:
		_list.add_child(_make_row(entry))
	_sync_bake_footer(doc)


## Mutes or unmutes primitive `id` as one undoable `TerraEditor` gesture (0 B `ground.before`).
func toggle_mute(id: int) -> bool:
	var te := _terra()
	if te == null or not te.active():
		return false
	# Drain any queued undo/redo before inspecting live `s.terra` state.
	te.begin_gesture()
	var s := te.session()
	var p := s.terra.find(id) if s != null and s.terra != null else {}
	if p.is_empty():
		te.abandon_gesture()
		refresh()
		return false
	var muted := TerraDoc.is_muted(p)
	var op := "unmute" if muted else "mute"
	var label := "Unmute layer" if muted else "Mute layer"
	if te.edit({"op": op, "id": id}) < 0:
		te.abandon_gesture()
		refresh()
		return false
	var g := te.end_gesture(label, {}, true)
	refresh()
	return not g.is_empty()


## Moves macro layer `id` up (`delta < 0`) or down (`delta > 0`) past its neighboring macro layer
## in document order as one undoable `TerraEditor` gesture (0 B `ground.before`).
func move_layer(id: int, delta: int) -> bool:
	var te := _terra()
	if te == null or not te.active() or delta == 0:
		return false
	# Drain any queued undo/redo before inspecting macro indices in `s.terra`.
	te.begin_gesture()
	var s := te.session()
	if s == null or s.terra == null:
		te.abandon_gesture()
		refresh()
		return false
	var rows := macro_entries(s.terra)
	var pos := -1
	for i in rows.size():
		if int(rows[i]["id"]) == id:
			pos = i
			break
	var target_pos := pos + (-1 if delta < 0 else 1)
	if pos < 0 or target_pos < 0 or target_pos >= rows.size():
		te.abandon_gesture()
		refresh()
		return false
	var to_idx := int(rows[target_pos]["doc_index"])
	if te.edit({"op": "move", "id": id, "to": to_idx}) < 0:
		te.abandon_gesture()
		refresh()
		return false
	var g := te.end_gesture("Reorder layer", {}, true)
	refresh()
	return not g.is_empty()


## Deletes macro layer `id` from `TerraDoc` as one undoable `TerraEditor` gesture.
func delete_layer(id: int) -> bool:
	var te := _terra()
	if te == null or not te.active():
		return false
	# Drain any queued undo/redo before validating `id` against `s.terra`.
	te.begin_gesture()
	var s := te.session()
	if s == null or s.terra == null or s.terra.find(id).is_empty():
		te.abandon_gesture()
		refresh()
		return false
	if te.edit({"op": "remove", "id": id}) < 0:
		te.abandon_gesture()
		refresh()
		return false
	var g := te.end_gesture("Delete layer", {}, true)
	refresh()
	return not g.is_empty()


## Consolidates older foldable strokes into compact `SCULPT` rasters as one undoable gesture.
func bake_older_strokes(keep_live: int = 0) -> bool:
	var te := _terra()
	if te == null or not te.active():
		return false
	var ok := te.sculpt.bake_older_strokes(keep_live)
	refresh()
	return ok


func _clear_rows() -> void:
	if _list == null:
		return
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()


func _sync_bake_footer(doc: TerraDoc) -> void:
	if _bake_button == null or _strokes_label == null:
		return
	var run := TerraSculpt.fold_run(doc, 0, 0) if doc != null else ([] as Array[int])
	var count := foldable_count(doc)
	_bake_button.disabled = run.is_empty()
	if count <= 0:
		_strokes_label.text = "No live sculpt strokes to bake"
	elif count == 1:
		_strokes_label.text = "1 live sculpt stroke"
	else:
		_strokes_label.text = "%d live sculpt strokes" % count


func _make_row(entry: Dictionary) -> HBoxContainer:
	var id := int(entry["id"])
	var muted := bool(entry["muted"])
	var row := HBoxContainer.new()
	row.name = "TerraLayerRow_%d" % id
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.theme_type_variation = &"BoxContainerSnug"

	var icon_tex := IconButton.load_icon(String(entry["icon"]))
	if icon_tex != null:
		var badge := TextureRect.new()
		badge.texture = icon_tex
		badge.custom_minimum_size = Vector2(16, 16)
		badge.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		badge.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		if muted:
			badge.modulate.a = 0.45
		row.add_child(badge)

	var label := Label.new()
	label.name = "LayerLabel_%d" % id
	label.text = String(entry["label"]) + (" (muted)" if muted else "")
	label.tooltip_text = label.text
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size = Vector2(1, 0)
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.theme_type_variation = &"Caption"
	if muted:
		label.modulate.a = 0.55
	row.add_child(label)

	var mute_btn := IconButton.new()
	mute_btn.name = "LayerMute_%d" % id
	mute_btn.icon_name = "circle-off" if muted else "contrast"
	mute_btn.tooltip_text = "Unmute layer" if muted else "Mute layer"
	mute_btn.custom_minimum_size = Vector2(26, 26)
	mute_btn.pressed.connect(func() -> void: toggle_mute(id))
	row.add_child(mute_btn)

	var up_btn := IconButton.new()
	up_btn.name = "LayerUp_%d" % id
	up_btn.icon_name = "arrow-bar-up"
	up_btn.tooltip_text = "Move layer earlier"
	up_btn.disabled = not bool(entry["can_move_up"])
	up_btn.custom_minimum_size = Vector2(26, 26)
	up_btn.pressed.connect(func() -> void: move_layer(id, -1))
	row.add_child(up_btn)

	var down_btn := IconButton.new()
	down_btn.name = "LayerDown_%d" % id
	down_btn.icon_name = "chevron-down"
	down_btn.tooltip_text = "Move layer later"
	down_btn.disabled = not bool(entry["can_move_down"])
	down_btn.custom_minimum_size = Vector2(26, 26)
	down_btn.pressed.connect(func() -> void: move_layer(id, 1))
	row.add_child(down_btn)

	var del_btn := IconButton.new()
	del_btn.name = "LayerDelete_%d" % id
	del_btn.icon_name = "x"
	del_btn.tooltip_text = "Delete layer"
	del_btn.custom_minimum_size = Vector2(26, 26)
	del_btn.pressed.connect(func() -> void: delete_layer(id))
	row.add_child(del_btn)

	return row


static func _prim_label(kind: int, data: PackedFloat32Array, id: int) -> String:
	match kind:
		TerraCore.HILL:
			return "%s #%d" % [HillKind.profile_label(data), id]
		TerraCore.RIDGE:
			return "%s #%d" % [RidgeKind.profile_label(data), id]
		TerraCore.RIVER, TerraCore.RIVER_DRAWN:
			return "River #%d" % id
		TerraCore.POND, TerraCore.POND_DABS:
			return "Pond #%d" % id
		TerraCore.PATH:
			return "Path #%d" % id
		TerraCore.SCULPT:
			return "Baked strokes #%d" % id
		TerraCore.HOLE:
			return "Cave #%d" % id
		TerraCore.RAMP:
			return "Ramp #%d" % id
		TerraCore.CLIFF:
			return "Cliff #%d" % id
		TerraCore.ERODE:
			return "Erosion #%d" % id
	return "Layer #%d" % id


static func _prim_icon(kind: int) -> String:
	match kind:
		TerraCore.HILL:
			return "landform-hilltop"
		TerraCore.RIDGE:
			return "mountain"
		TerraCore.RIVER, TerraCore.RIVER_DRAWN:
			return "water-gentle"
		TerraCore.POND, TerraCore.POND_DABS:
			return "droplet"
		TerraCore.PATH:
			return "walk"
		TerraCore.SCULPT:
			return "device-floppy"
		TerraCore.HOLE:
			return "contrast"
		TerraCore.RAMP:
			return "stairs-up"
		TerraCore.CLIFF:
			return "landform-gorge"
		TerraCore.ERODE:
			return "ripple"
	return "mountain"
