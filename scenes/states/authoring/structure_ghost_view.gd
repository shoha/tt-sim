class_name StructureGhostView
extends RefCounted

## How the Structure tool draws its cursor (StructureBrush.draw_cursor): the ghost lot (its
## footprint, door mark and height ring in the note's tint, the two corners of a lot being sized)
## with the readout pill and the amber or red note beneath it, the building under the pointer
## tinted for a click or red with Ctrl, a plain marker when nothing can be laid, and over a
## selection StructureSelectionView first, the ghost stepping aside over a building or a handle.
## Pure drawing over the brush's state (bar the note, which the brush caches); docs/systems/
## structures.md "The tool".


## The cursor and previews of `brush` on `canvas` (see StructureBrush's header), for the pointer's
## ground point `hit` with Ctrl `erasing`; `units` is [meters per cell, display units per cell,
## label] (the readout's).
static func draw(
	brush: StructureBrush,
	canvas: Control,
	camera: Camera3D,
	editor: AuthoringEditor,
	hit: Vector3,
	erasing: bool,
	units: Array
) -> void:
	if brush.enterable_mode:
		_draw_enterable(brush, canvas, camera, editor, hit, erasing, units)
		return
	var cell_m: float = units[0]
	var per_cell: float = units[1]
	var label: String = units[2]
	var scale := editor.map_scale()
	var drawing := brush.drawing
	var hover_id := brush.hover_id
	var selecting := brush.selected_id >= 0 and not drawing
	if selecting:
		StructureSelectionView.draw(brush, canvas, camera, editor, units)
		# The ghost lot follows over bare ground; it steps aside over a building or a handle.
		if hover_id >= 0 and hover_id != brush.selected_id:
			_draw_hovered(brush, canvas, camera, editor, hit, erasing)
		if not brush.edit.is_empty() or hover_id >= 0 or not brush.hover_handle.is_empty():
			return
		if erasing:
			if hit != Vector3.INF:
				BridgeBrush.draw_marker(canvas, camera, hit, WallBrush.ERASE_TINT)
			return
	elif not drawing and hover_id >= 0:
		_draw_hovered(brush, canvas, camera, editor, hit, erasing)
		# A click on a building selects it, so no lot follows the pointer over one.
		return
	elif erasing and not drawing:
		if hit != Vector3.INF:
			BridgeBrush.draw_marker(canvas, camera, hit, WallBrush.ERASE_TINT)
		return
	if brush.row().is_empty():
		if selecting:
			return
		if hit != Vector3.INF:
			BridgeBrush.draw_marker(canvas, camera, hit, WallBrush.STONE_TINT)
			BridgeBrush.draw_pill(
				canvas,
				camera.unproject_position(hit),
				StructureBrush.NONE_PICKED,
				WallBrush.REFUSED_COLOR
			)
		return
	var plan := brush.ghost_plan()
	if plan.is_empty():
		return
	var ok := brush.problem == "" and (not drawing or brush.preview != null)
	brush.refresh_note(scale, units, ok)
	var note := brush.note
	var level: int = note["level"]
	var tint := StructureNote.ghost_tint(level)
	var high := brush.height_of(brush.ref) / scale
	StructurePlanView.draw_plan(canvas, camera, editor, plan, high, tint, 1.0 if drawing else 0.8)
	if drawing:
		for corner in [brush.from, brush.to]:
			BridgeBrush.draw_marker(canvas, camera, corner, tint)
	var center := brush.ghost_center
	var size := brush.ghost_size
	var ground := WaterGeometry.ground_at(editor.document, center)
	var anchor := editor.to_world(Vector3(center.x, ground, center.y))
	var at := camera.unproject_position(anchor)
	var text := StructureBrush.readout(
		brush.title(), size.x * scale, size.y * scale, cell_m, per_cell, label
	)
	# The name and size always; a note (amber) or the reason a lot cannot stand (red) beneath.
	var lines: Array[Dictionary] = [{"text": text, "color": WallBrush.READOUT_COLOR}]
	if StructureNote.shown(level, String(note["text"]), brush.note_rest.rested()):
		lines.append({"text": note["text"], "color": StructureNote.color(level)})
	StructurePlanView.draw_pills(canvas, at, lines)


## The building under the pointer, tinted (a click selects it), or with Ctrl `erasing` red with a
## pill saying what a click removes.
static func _draw_hovered(
	brush: StructureBrush,
	canvas: Control,
	camera: Camera3D,
	editor: AuthoringEditor,
	hit: Vector3,
	erasing: bool
) -> void:
	var hovered := editor.document.structure(brush.hover_id)
	if hovered == null:
		return
	var strength := 1.0 if erasing else StructureNote.HOVER_STRENGTH
	var tint := WallBrush.ERASE_TINT if erasing else WallBrush.STONE_TINT
	StructurePlanView.draw_plan(canvas, camera, editor, hovered.footprint, 0.0, tint, strength)
	if erasing:
		BridgeBrush.draw_pill(
			canvas,
			camera.unproject_position(hit),
			"Remove " + String(hovered.recipe.get_slice(":", 1)).replace("_", " "),
			WallBrush.REFUSED_COLOR
		)


static func _draw_enterable(
	brush: StructureBrush,
	canvas: Control,
	camera: Camera3D,
	editor: AuthoringEditor,
	hit: Vector3,
	erasing: bool,
	units: Array
) -> void:
	var scale := editor.map_scale()
	if brush.selected_building_id >= 0:
		var sel_rec := editor.buildings.record(brush.selected_building_id)
		var sel_wp := (
			BuildingCatalog.world_plan_for_record(sel_rec) if not sel_rec.is_empty() else null
		)
		if sel_wp != null and not sel_wp.footprint.is_empty():
			StructurePlanView.draw_plan(
				canvas,
				camera,
				editor,
				sel_wp.footprint,
				6.2 / scale,
				StructureBrush.SELECT_TINT,
				1.0
			)
	if brush.hover_building_id >= 0:
		var hrec := editor.buildings.record(brush.hover_building_id)
		var hwp := BuildingCatalog.world_plan_for_record(hrec) if not hrec.is_empty() else null
		if hwp != null and not hwp.footprint.is_empty():
			var h_tint := WallBrush.ERASE_TINT if erasing else WallBrush.STONE_TINT
			StructurePlanView.draw_plan(canvas, camera, editor, hwp.footprint, 0.0, h_tint, 0.9)
			if erasing and hit != Vector3.INF:
				BridgeBrush.draw_pill(
					canvas,
					camera.unproject_position(hit),
					"Remove " + String(hrec.get("name", "Building")),
					WallBrush.REFUSED_COLOR
				)
		return
	if erasing:
		if hit != Vector3.INF:
			BridgeBrush.draw_marker(canvas, camera, hit, WallBrush.ERASE_TINT)
		return
	var plan := brush.enterable_ghost_plan()
	if plan.is_empty():
		return
	StructurePlanView.draw_plan(
		canvas, camera, editor, plan, 6.2 / scale, StructureNote.ghost_tint(0), 0.85
	)
	var meta := BuildingCatalog.blueprint_meta(brush.blueprint_id)
	var sz: Vector2 = meta.get("size_m", Vector2(14.0, 10.0)) as Vector2
	var center := brush.ghost_center
	var ground := WaterGeometry.ground_at(editor.document, center)
	var anchor := editor.to_world(Vector3(center.x, ground, center.y))
	var text := StructureBrush.readout(
		String(meta.get("name", "Enterable Building")),
		sz.x * scale,
		sz.y * scale,
		float(units[0]),
		float(units[1]),
		String(units[2])
	)
	StructurePlanView.draw_pills(
		canvas,
		camera.unproject_position(anchor),
		[{"text": text, "color": WallBrush.READOUT_COLOR}]
	)
