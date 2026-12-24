class_name AuthoringTemplateApplier
extends RefCounted

## Applies any of the 5 Encounter Diorama / 5-Room Dungeon templates inside Authoring with full
## single-step `AuthoringHistory` undo/redo and live scene refresh.
##
## Also owns the lightweight AuthoringController wiring for the Encounter Templates card and Map
## Export dialog so `authoring_controller.gd` remains strictly under the 1000-code-line ceiling.

const EXPORT_DIALOG_SCRIPT := "res://utils/export/map_export_dialog.gd"


## Wires `AuthoringPanel`'s Templates & Export utility pebbles and Templates card onto `controller`.
static func wire_controller(controller: AuthoringController) -> void:
	if controller == null or controller.panel == null:
		return
	var panel := controller.panel
	var card := panel.templates_card()
	if not panel.templates_pressed.is_connected(_on_templates_pressed.bind(controller)):
		panel.templates_pressed.connect(_on_templates_pressed.bind(controller))
	if not panel.export_pressed.is_connected(_on_export_pressed.bind(controller)):
		panel.export_pressed.connect(_on_export_pressed.bind(controller))
	if card != null and not card.apply_requested.is_connected(_on_apply_requested.bind(controller)):
		card.apply_requested.connect(_on_apply_requested.bind(controller))


## Applies `template_id` with `seed_value` onto `doc` and records one atomic undoable entry on
## `history`. Pure-document callers (unit tests) may omit `on_applied`; Authoring passes a
## live-refresh callback that updates `level.look` and scene nodes.
static func apply_with_history(
	doc: MapDocument,
	history: AuthoringHistory,
	template_id: String,
	seed_value: int,
	palette_root: String = PaletteLibrary.DEFAULT_ROOT,
	on_applied: Callable = Callable()
) -> Dictionary:
	if doc == null or not EncounterDioramaGenerator.is_valid_template(template_id):
		return {"ok": false, "error": "Invalid template or map document."}
	if doc.has_base_map:
		return {
			"ok": false, "error": "Encounter templates require an authored map (not a GLB base)."
		}

	var before := capture_full_snapshot(doc)
	var report := EncounterDioramaGenerator.apply_to_document(
		doc, template_id, seed_value, palette_root
	)
	if not bool(report.get("ok", false)):
		restore_full_snapshot(doc, before)
		return report

	var after := capture_full_snapshot(doc)
	var label := "Apply %s" % EncounterDioramaGenerator.display_name(template_id)
	if history != null:
		(
			history
			. record(
				{
					"label": label,
					"undo": _restore_and_notify.bind(doc, before, on_applied),
					"redo": _restore_and_notify.bind(doc, after, on_applied),
					"bytes": _snapshot_bytes(before) + _snapshot_bytes(after),
				}
			)
		)
	if on_applied.is_valid():
		on_applied.call()
	return report


## Captures a complete deep snapshot of `doc` (heights, masks, biomes, surfaces, water, crossings,
## walls, structures, settlements, rooms, lights, caves, buildings, fire, scatter, props, terra).
static func capture_full_snapshot(doc: MapDocument) -> Dictionary:
	var bodies: Array[WaterBody] = []
	for b in doc.water_bodies:
		bodies.append(b.copy())
	var crossings: Array[Crossing] = []
	for c in doc.crossings:
		crossings.append(c.copy())
	var walls: Array[Wall] = []
	for w in doc.walls:
		walls.append(w.copy())
	var structures: Array[Structure] = []
	for s in doc.structures:
		structures.append(s.copy())
	var settlements: Array[Settlement] = []
	for st in doc.settlements:
		settlements.append(st.copy())
	var lights: Array[Dictionary] = []
	for l in doc.lights:
		lights.append(l.duplicate(true))
	var caves: Array[Dictionary] = []
	for cv in doc.caves:
		caves.append(cv.duplicate(true))
	var buildings: Array[Dictionary] = []
	for bd in doc.buildings:
		buildings.append(bd.duplicate(true))
	var rooms_copy: RefCounted = null
	if doc.rooms is RoomPlan:
		rooms_copy = (doc.rooms as RoomPlan).copy()
	return {
		"map_seed": doc.map_seed,
		"base_surface": doc.base_surface,
		"heights": doc.heights.duplicate(),
		"scatter": _copy_rows(doc.scatter),
		"props": _copy_rows(doc.props),
		"mass_anchors": doc.mass_anchors.duplicate(true),
		"erase_mask": doc.erase_mask.duplicate(),
		"biome_ids": doc.biome_ids.duplicate(),
		"biome_slots": doc.biome_slots.duplicate(),
		"biome_density": doc.biome_density.duplicate(),
		"surface_ids": doc.surface_ids.duplicate(),
		"surface_weights": doc.surface_weights.duplicate(),
		"water_bodies": bodies,
		"pond_mask": doc.pond_mask.duplicate(),
		"water_flow": doc.water_flow.duplicate(),
		"water_flow_size": doc.water_flow_size,
		"water_flow_stamp": doc.water_flow_stamp,
		"water_dressing": doc.water_dressing.duplicate(),
		"crossings": crossings,
		"walls": walls,
		"structures": structures,
		"settlements": settlements,
		"rooms": rooms_copy,
		"lights": lights,
		"caves": caves,
		"buildings": buildings,
		"fire_mask": doc.fire_mask.duplicate(),
		"hole_mask": doc.hole_mask.duplicate(),
		"terra": doc.terra.duplicate() if doc.terra != null else null,
		"terra_kept": doc.terra_kept.duplicate(true),
	}


## Restores a previously captured full document snapshot onto `doc` in place.
static func restore_full_snapshot(doc: MapDocument, snap: Dictionary) -> void:
	if doc == null or snap.is_empty():
		return
	doc.map_seed = int(snap.get("map_seed", doc.map_seed))
	doc.base_surface = String(snap.get("base_surface", doc.base_surface))
	doc.heights = (snap.get("heights", PackedFloat32Array()) as PackedFloat32Array).duplicate()
	doc.scatter = _copy_rows(snap.get("scatter", {}) as Dictionary)
	doc.props = _copy_rows(snap.get("props", {}) as Dictionary)
	doc.mass_anchors = (snap.get("mass_anchors", {}) as Dictionary).duplicate(true)
	doc.erase_mask = (snap.get("erase_mask", PackedByteArray()) as PackedByteArray).duplicate()
	doc.biome_ids = (snap.get("biome_ids", PackedStringArray()) as PackedStringArray).duplicate()
	doc.biome_slots = (snap.get("biome_slots", PackedByteArray()) as PackedByteArray).duplicate()
	doc.biome_density = (
		(snap.get("biome_density", PackedByteArray()) as PackedByteArray).duplicate()
	)
	doc.surface_ids = (
		(snap.get("surface_ids", PackedStringArray()) as PackedStringArray).duplicate()
	)
	doc.surface_weights = (
		(snap.get("surface_weights", PackedByteArray()) as PackedByteArray).duplicate()
	)
	var bodies: Array[WaterBody] = []
	for b: WaterBody in snap.get("water_bodies", []):
		bodies.append(b.copy())
	doc.water_bodies = bodies
	doc.pond_mask = (snap.get("pond_mask", PackedByteArray()) as PackedByteArray).duplicate()
	doc.water_flow = (snap.get("water_flow", PackedByteArray()) as PackedByteArray).duplicate()
	doc.water_flow_size = snap.get("water_flow_size", Vector2i.ZERO) as Vector2i
	doc.water_flow_stamp = String(snap.get("water_flow_stamp", ""))
	doc.water_dressing = (
		(snap.get("water_dressing", PackedByteArray()) as PackedByteArray).duplicate()
	)
	var crossings: Array[Crossing] = []
	for c: Crossing in snap.get("crossings", []):
		crossings.append(c.copy())
	doc.crossings = crossings
	var walls: Array[Wall] = []
	for w: Wall in snap.get("walls", []):
		walls.append(w.copy())
	doc.walls = walls
	var structures: Array[Structure] = []
	for s: Structure in snap.get("structures", []):
		structures.append(s.copy())
	doc.structures = structures
	var settlements: Array[Settlement] = []
	for st: Settlement in snap.get("settlements", []):
		settlements.append(st.copy())
	doc.settlements = settlements
	var r: Variant = snap.get("rooms", null)
	doc.rooms = (r as RoomPlan).copy() if r is RoomPlan else null
	var lights: Array[Dictionary] = []
	for l: Dictionary in snap.get("lights", []):
		lights.append(l.duplicate(true))
	doc.lights = lights
	var caves: Array[Dictionary] = []
	for cv: Dictionary in snap.get("caves", []):
		caves.append(cv.duplicate(true))
	doc.caves = caves
	var buildings: Array[Dictionary] = []
	for bd: Dictionary in snap.get("buildings", []):
		buildings.append(bd.duplicate(true))
	doc.buildings = buildings
	doc.fire_mask = (snap.get("fire_mask", PackedByteArray()) as PackedByteArray).duplicate()
	doc.hole_mask = (snap.get("hole_mask", PackedByteArray()) as PackedByteArray).duplicate()
	var t: Variant = snap.get("terra", null)
	doc.terra = (t as TerraDocBase).duplicate() if t is TerraDocBase else null
	doc.terra_kept = (snap.get("terra_kept", {}) as Dictionary).duplicate(true)


static func _restore_and_notify(doc: MapDocument, snap: Dictionary, on_applied: Callable) -> void:
	restore_full_snapshot(doc, snap)
	if on_applied.is_valid():
		on_applied.call()


static func _on_templates_pressed(controller: AuthoringController) -> void:
	if controller == null or controller.panel == null:
		return
	if controller.document != null and controller.document.has_base_map:
		UIManager.show_toast(
			"Encounter templates are available on authored maps.", UIManager.TOAST_INFO, 4.0
		)
		return
	var card := controller.panel.templates_card()
	if card != null:
		card.toggle()


static func _on_apply_requested(
	template_id: String, seed_value: int, controller: AuthoringController
) -> void:
	if controller == null or controller.document == null or controller.history == null:
		return
	if controller.document.has_base_map:
		UIManager.show_toast(
			"Encounter templates are available on authored maps.", UIManager.TOAST_INFO, 4.0
		)
		return
	_finish_in_progress_gestures(controller)
	var before_look: Dictionary = controller.level.look.duplicate(true) if controller.level else {}
	var after_look := EncounterDioramaGenerator.recommended_look(template_id)
	var before_snap := capture_full_snapshot(controller.document)
	var report := EncounterDioramaGenerator.apply_to_document(
		controller.document, template_id, seed_value
	)
	if not bool(report.get("ok", false)):
		restore_full_snapshot(controller.document, before_snap)
		UIManager.show_toast(
			String(report.get("error", "Could not apply template.")), UIManager.TOAST_WARNING, 4.0
		)
		return
	var after_snap := capture_full_snapshot(controller.document)
	var label := "Apply %s" % EncounterDioramaGenerator.display_name(template_id)
	(
		controller
		. history
		. record(
			{
				"label": label,
				"undo": _apply_live.bind(controller, before_snap, before_look),
				"redo": _apply_live.bind(controller, after_snap, after_look),
				"bytes": _snapshot_bytes(before_snap) + _snapshot_bytes(after_snap),
			}
		)
	)
	_apply_live(controller, after_snap, after_look)
	UIManager.show_toast(
		(
			"%s generated (seed %d)."
			% [EncounterDioramaGenerator.display_name(template_id), seed_value]
		),
		UIManager.TOAST_SUCCESS,
		3.5
	)


static func _finish_in_progress_gestures(controller: AuthoringController) -> void:
	if controller.editor == null:
		return
	controller.editor.commit_prop_edit()
	if controller.editor.is_stroking():
		controller.editor.cancel_stroke()
	if controller.editor.terra != null:
		controller.editor.terra.sculpt.finish_end()
		controller.editor.terra.finish_work()


static func _apply_live(
	controller: AuthoringController, snap: Dictionary, target_look: Dictionary
) -> void:
	if not is_instance_valid(controller) or controller.document == null:
		return
	_finish_in_progress_gestures(controller)
	restore_full_snapshot(controller.document, snap)
	if controller.level != null:
		controller.level.look = target_look.duplicate(true)
		controller.offer = MapOffer.of_look(controller.level.look)
	# Refresh live geometry/nodes BEFORE env.set_look() so PainterGlbMap scans only live nodes.
	_refresh_live_nodes(controller)
	if controller.level != null:
		var env := controller.get_environment_manager()
		if env != null:
			env.set_look(controller.level.look)
	if controller.panel != null:
		controller.panel.apply_offer(controller.offer)
		controller.panel.set_remix_available(AuthoringSeedRemix.can_remix(controller.document))
	controller._refresh_tools()
	controller._refresh_layers_pane()
	controller.mark_edited()


static func _refresh_live_nodes(controller: AuthoringController) -> void:
	var doc := controller.document
	var root := controller.map_root
	if not is_instance_valid(root) or doc == null:
		return
	# Rebind TerraSession so sculpt/paint/water tools track the newly generated or restored terra.
	var old_session := root.get_node_or_null(TerraSession.NODE_NAME) as TerraSession
	if is_instance_valid(old_session):
		root.remove_child(old_session)
		old_session.free()
	if doc.terra != null and TerraCore.native_available():
		MapSourceLoader.add_terra_session(root, doc)
	var full_rect := Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	var terrain := root.get_node_or_null("AuthoredTerrain") as AuthoredTerrain
	if is_instance_valid(terrain):
		terrain.rebuild_chunks(terrain.chunk_cells())
		terrain.update_collision()
		terrain.refresh_skirt()
		terrain.update_ground_region(full_rect)
		var mat := terrain.get_material()
		if mat != null:
			mat.set_shader_parameter("breakup_seed", doc.map_seed & 0x7fffffff)
		terrain.refresh_water_dressing(full_rect)
	AuthoredWater.refresh_map(root, doc)
	var walls := root.get_node_or_null(NodePath(AuthoredWalls.NODE_NAME)) as AuthoredWalls
	if is_instance_valid(walls):
		walls.refresh(doc)
	elif not doc.walls.is_empty():
		MapSourceLoader.add_authored_walls(root, doc)
	var structs := (
		root.get_node_or_null(NodePath(AuthoredStructures.NODE_NAME)) as AuthoredStructures
	)
	if is_instance_valid(structs):
		structs.refresh(doc)
	elif not doc.structures.is_empty():
		MapSourceLoader.add_authored_structures(root, doc)
	AuthoredSettlements.refresh_map(root, doc)
	var crossings := (
		root.get_node_or_null(NodePath(AuthoredCrossings.NODE_NAME)) as AuthoredCrossings
	)
	if is_instance_valid(crossings):
		crossings.refresh(doc)
	elif not doc.crossings.is_empty():
		MapSourceLoader.add_authored_crossings(root, doc, true)
	var bm := root.get_node_or_null(NodePath(BuildingManager.NODE_NAME)) as BuildingManager
	if is_instance_valid(bm):
		bm.sync(doc)
	elif not doc.buildings.is_empty():
		MapSourceLoader.add_building_manager(root, doc)
	var cv := root.get_node_or_null(NodePath(CaveView.NODE_NAME)) as CaveView
	if is_instance_valid(cv):
		cv.sync(doc)
	var rv := root.get_node_or_null(NodePath(RoomView.NODE_NAME)) as RoomView
	if is_instance_valid(rv):
		rv.rebuild()
	elif doc.rooms != null:
		MapSourceLoader.add_room_view(root, doc)
	var lv := root.get_node_or_null(NodePath(LightView.NODE_NAME)) as LightView
	if is_instance_valid(lv):
		lv.rebuild()
	var ff := root.get_node_or_null(NodePath(FireField.NODE_NAME)) as FireField
	if is_instance_valid(ff):
		ff.rebuild()
	if is_instance_valid(controller.scatter):
		controller.scatter.clear()
		controller.scatter.attach_document(doc)
		if not doc.biome_ids.is_empty():
			controller.scatter.request_region(Rect2(-doc.extent_m() * 0.5, doc.extent_m()))
	if is_instance_valid(controller.props):
		controller.props.clear()
		controller.props.set_cells(AuthoredScatter.rows_by_cell_of(doc.props), false)


static func _on_export_pressed(controller: AuthoringController) -> void:
	if controller == null or not is_instance_valid(controller):
		return
	var dialog_script: GDScript = load(EXPORT_DIALOG_SCRIPT)
	if dialog_script != null:
		dialog_script.call("open_for_authoring", controller)


static func _copy_rows(source: Dictionary) -> Dictionary[String, PackedFloat32Array]:
	var out: Dictionary[String, PackedFloat32Array] = {}
	for asset_id in source:
		out[String(asset_id)] = (source[asset_id] as PackedFloat32Array).duplicate()
	return out


static func _snapshot_bytes(snap: Dictionary) -> int:
	var total := 256
	total += (snap.get("heights", PackedFloat32Array()) as PackedFloat32Array).size() * 4
	total += (snap.get("biome_slots", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("biome_density", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("surface_weights", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("pond_mask", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("fire_mask", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("water_dressing", PackedByteArray()) as PackedByteArray).size()
	total += (snap.get("water_flow", PackedByteArray()) as PackedByteArray).size()
	var rows: Dictionary = snap.get("scatter", {})
	for asset_id in rows:
		total += (rows[asset_id] as PackedFloat32Array).size() * 4
	var prows: Dictionary = snap.get("props", {})
	for asset_id in prows:
		total += (prows[asset_id] as PackedFloat32Array).size() * 4
	return total
