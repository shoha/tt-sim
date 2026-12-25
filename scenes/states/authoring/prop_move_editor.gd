class_name PropMoveEditor
extends RefCounted

## Multi-cell drag-move support for hand-placed props (`AuthoringEditor.prop_move`).
##
## Dragging an already-placed prop in PlaceTool smoothly repositions it on the terrain (or room
## floor on an enclosed map), preserving its yaw and scale, re-bedding its footing drop for the
## new slope, and handling moves across 10 m ScatterChunker cell boundaries cleanly. The whole
## drag records as one undoable `"Move"` entry on AuthoringHistory; Escape/RMB mid-drag cancels
## cleanly and restores every touched cell.

## World-meter influence margin around rivers for Bridson obstacle wrap & V-wake (max w_wrap 3 m +
## max wake_len 8.5 m). Moved obstacle props outside river bounds + margin skip flow rebake.
const OBSTACLE_WATER_MARGIN_M := 10.0

var _owner: WeakRef = null
## cell: Vector2i -> deep copy of cell rows before the drag began.
var _before_cells: Dictionary = {}
var _active: bool = false


static func create(editor: AuthoringEditor) -> PropMoveEditor:
	var mover := PropMoveEditor.new()
	mover._owner = weakref(editor)
	return mover


func _editor() -> AuthoringEditor:
	return _owner.get_ref() as AuthoringEditor if _owner != null else null


## True while a prop drag-move is in progress.
func is_moving() -> bool:
	return _active


## Moves placed prop `handle` (`{"asset_id", "row", ...}`) to world point `hit` with ground
## normal `normal`, keeping its yaw and scale and re-bedding its footing drop. Handles both
## same-cell and cross-cell moves. Returns the updated handle (or `handle` unchanged if refused).
func move(handle: Dictionary, hit: Vector3, normal: Vector3) -> Dictionary:
	var editor := _editor()
	if editor == null or not is_instance_valid(editor.props) or handle.is_empty():
		return handle
	var doc := editor.document
	if doc != null and doc.rooms != null:
		if RoomGround.standing_at(doc, editor.to_map_xz(hit)) > RoomGround.STANDING_M:
			return handle
		if LightMarks.on_stand(doc.lights, editor.to_map_xz(hit)):
			return handle
	editor.heights.finish_keep(true)
	var old_row: PackedFloat32Array = handle.get("row", PackedFloat32Array())
	var asset_id := String(handle.get("asset_id", ""))
	if old_row.size() < PropRows.STRIDE or asset_id == "":
		return handle
	var old_cell := PropRows.cell_of(old_row)
	var old_rows := _cell_rows(editor, old_cell)
	var index := PropRows.index_of(old_rows, handle)
	if index < 0:
		return handle

	var rule := editor.rule_for_asset(asset_id)
	var prop_scale: float = old_row[7]
	var yaw := PropRows.row_yaw(old_row)
	var align_normal := String(rule.get("align", "upright")) == "normal"
	var local_normal := normal.normalized()
	if is_instance_valid(editor.map_root):
		local_normal = (editor.map_root.global_transform.basis.inverse() * normal).normalized()
	var footing := GroundSnap.footing_radius(rule) * prop_scale
	var drop := GroundSnap.footing_drop(doc, editor.to_map_xz(hit), footing) if doc != null else 0.0
	var bed := editor.to_map(hit) - Vector3(0.0, drop, 0.0)
	var moved_row := PropRows.make_row(bed, local_normal, align_normal, yaw, prop_scale)
	var new_cell := PropRows.cell_of(moved_row)

	if not _active:
		editor.commit_prop_edit()
		_active = true
		_before_cells.clear()
	if not _before_cells.has(old_cell):
		_before_cells[old_cell] = old_rows.duplicate(true)
	if new_cell != old_cell and not _before_cells.has(new_cell):
		_before_cells[new_cell] = _cell_rows(editor, new_cell).duplicate(true)

	editor.props.complete_growth()
	if new_cell == old_cell:
		old_rows[asset_id] = PropRows.replaced(old_rows[asset_id], index, moved_row)
		editor.props.set_cells({old_cell: old_rows}, false)
	else:
		var removed: PackedFloat32Array = PropRows.removed(old_rows[asset_id], index)
		if removed.is_empty():
			old_rows.erase(asset_id)
		else:
			old_rows[asset_id] = removed
		var new_rows := _cell_rows(editor, new_cell)
		var joined: PackedFloat32Array = new_rows.get(asset_id, PackedFloat32Array()).duplicate()
		joined.append_array(moved_row)
		new_rows[asset_id] = joined
		editor.props.set_cells({old_cell: old_rows, new_cell: new_rows}, false)

	var radius := (
		PropRows.pick_extent(editor.pick_radius(asset_id), prop_scale) * editor.map_scale()
	)
	return {"asset_id": asset_id, "row": moved_row, "radius": radius}


## Commits the active drag-move as one `"Move"` entry on AuthoringHistory.
func commit() -> void:
	if not _active:
		return
	var editor := _editor()
	var before_cells := _before_cells.duplicate(true)
	_before_cells.clear()
	_active = false
	if editor == null or before_cells.is_empty():
		return

	var changed_before := {}
	var changed_after := {}
	var total_bytes := 0
	var obstacle_changed := false
	for cell: Vector2i in before_cells:
		var before: Dictionary = before_cells[cell]
		var after := _cell_rows(editor, cell)
		if PropRows.same_rows(before, after):
			continue
		changed_before[cell] = before
		changed_after[cell] = after
		total_bytes += PropRows.rows_bytes(before) + PropRows.rows_bytes(after)
		if WaterEditor.has_obstacle_prop_diff(before, after):
			obstacle_changed = true

	if changed_before.is_empty():
		return

	if changed_before.size() == 1:
		var only_cell: Vector2i = changed_before.keys()[0]
		(
			editor
			. history
			. record(
				{
					"label": "Move",
					"undo": editor.set_prop_cell.bind(only_cell, changed_before[only_cell]),
					"redo": editor.set_prop_cell.bind(only_cell, changed_after[only_cell]),
					"bytes": total_bytes,
				}
			)
		)
	else:
		(
			editor
			. history
			. record(
				{
					"label": "Move",
					"undo": apply_cells.bind(changed_before),
					"redo": apply_cells.bind(changed_after),
					"bytes": total_bytes,
				}
			)
		)

	if obstacle_changed and touches_river(editor.document, changed_before, changed_after):
		_refresh_water_obstacles(editor)
	editor.edited.emit()


## Cancels the active drag-move, restoring every touched cell without recording history.
func cancel() -> void:
	if not _active:
		return
	var editor := _editor()
	var restore := _before_cells.duplicate(true)
	_before_cells.clear()
	_active = false
	if editor != null and is_instance_valid(editor.props) and not restore.is_empty():
		editor.props.set_cells(restore, false)


## Applies a multi-cell prop snapshot (undo/redo of a cross-cell Move).
func apply_cells(cells: Dictionary) -> void:
	var editor := _editor()
	if editor == null or not is_instance_valid(editor.props):
		return
	var obstacle_changed := false
	var before_cells := {}
	var payload := {}
	for cell: Vector2i in cells:
		var before := _cell_rows(editor, cell)
		var after: Dictionary = (cells[cell] as Dictionary).duplicate(true)
		before_cells[cell] = before
		payload[cell] = after
		if WaterEditor.has_obstacle_prop_diff(before, after):
			obstacle_changed = true
	editor.props.set_cells(payload, true)
	if obstacle_changed and touches_river(editor.document, before_cells, payload):
		_refresh_water_obstacles(editor)


## True when any obstacle prop row that changed between `before_cells` and `after_cells` sits
## within `OBSTACLE_WATER_MARGIN_M` of any river body in `doc`. Pure and fast (skips hashing
## 16.8 MB heights and rebuilding map-wide flow for off-river prop drags).
static func touches_river(
	doc: MapDocument, before_cells: Dictionary, after_cells: Dictionary
) -> bool:
	if doc == null or not WaterFlowBaker.has_river(doc):
		return false
	var river_boxes := WaterFlowBaker.river_bounds(doc, OBSTACLE_WATER_MARGIN_M)
	if river_boxes.is_empty():
		return false
	var seen_cells := {}
	for cell: Vector2i in before_cells:
		seen_cells[cell] = true
	for cell: Vector2i in after_cells:
		seen_cells[cell] = true
	for cell: Vector2i in seen_cells:
		var before: Dictionary = before_cells.get(cell, {})
		var after: Dictionary = after_cells.get(cell, {})
		var asset_ids := {}
		for asset_id: String in before:
			if WaterFlowBaker.is_obstacle_asset(asset_id):
				asset_ids[asset_id] = true
		for asset_id: String in after:
			if WaterFlowBaker.is_obstacle_asset(asset_id):
				asset_ids[asset_id] = true
		for asset_id: String in asset_ids:
			var a: PackedFloat32Array = before.get(asset_id, PackedFloat32Array())
			var b: PackedFloat32Array = after.get(asset_id, PackedFloat32Array())
			if a == b:
				continue
			if _diff_rows_hit_boxes(a, b, river_boxes) or _diff_rows_hit_boxes(b, a, river_boxes):
				return true
	return false


static func _diff_rows_hit_boxes(
	rows: PackedFloat32Array, other: PackedFloat32Array, river_boxes: Array[Rect2]
) -> bool:
	var stride := MapDocument.ROW_STRIDE
	@warning_ignore("integer_division")
	var count := rows.size() / stride
	@warning_ignore("integer_division")
	var other_count := other.size() / stride
	for k in count:
		var off := k * stride
		var px := rows[off]
		var pz := rows[off + 2]
		var sx := absf(rows[off + 7])
		var sz := absf(rows[off + 9])
		if _row_present(other, other_count, stride, rows, off):
			continue
		var r := clampf(maxf(sx, sz) * 0.55, 0.25, 3.0)
		var box := Rect2(Vector2(px - r, pz - r), Vector2(r * 2.0, r * 2.0))
		for rb: Rect2 in river_boxes:
			if box.intersects(rb, true):
				return true
	return false


static func _row_present(
	other: PackedFloat32Array, other_count: int, stride: int, rows: PackedFloat32Array, off: int
) -> bool:
	for j in other_count:
		var o := j * stride
		var same := true
		for m in stride:
			if other[o + m] != rows[off + m]:
				same = false
				break
		if same:
			return true
	return false


static func _cell_rows(editor: AuthoringEditor, cell: Vector2i) -> Dictionary:
	return editor.props.cell_rows(cell).duplicate(true) if is_instance_valid(editor.props) else {}


static func _refresh_water_obstacles(editor: AuthoringEditor) -> void:
	if editor.document == null or not is_instance_valid(editor.props):
		return
	editor.document.props = editor.props.rows_by_asset()
	if editor.water != null:
		editor.water.refresh_flow()
