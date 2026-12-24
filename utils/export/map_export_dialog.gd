class_name MapExportDialog
extends AnimatedCanvasLayerPanel

## Modal export dialog for Play and Authoring modes:
##   1. Universal VTT (`.dd2vtt`, format 0.3) — calibrated grid, `RoomPlan` + W2 `BuildingPlan`
##      `line_of_sight` walls & `portals`, `LightEditor` + `FireLights` lights, and base64 PNG
##   2. Standalone Top-Down Orthographic Battlemap PNG (`<= 4096 px`)
##   3. HUD-Free Gouache Diorama Postcard PNG from `PerspectiveOrbitView`, `EyeView`, or `OrbitView`
##
## Built strictly with ThemeColors-compliant primitives (`MenuHeader`, `SegmentedTabs`, `LineEdit`,
## `OptionButton`, `CheckBox`, `AnimatedButton`) with zero color literals or theme overrides.

signal export_completed(result: Dictionary)
signal closed

const MODE_DD2VTT := &"dd2vtt"
const MODE_PNG := &"battlemap_png"
const MODE_POSTCARD := &"postcard"
const SHEET_WIDTH := 520.0
const PPG_CHOICES: Array[Dictionary] = [
	{"label": "70 px / square (Standard VTT)", "ppg": 70},
	{"label": "140 px / square (Foundry HD)", "ppg": 140},
	{"label": "200 px / square (Print)", "ppg": 200},
	{"label": "256 px / square (Ultra)", "ppg": 256},
]

var document: MapDocument = null
var map_root: Node3D = null
var game_map: GameMap = null
var map_name: String = "Untitled map"
var export_root: String = Dd2vttExporter.DEFAULT_EXPORT_DIR
var building_floor_idx: int = 0
## Optional test/caller override image (used for headless postcard or battlemap tests).
var override_image: Image = null

var header: MenuHeader
var mode_tabs: SegmentedTabs
var filename_edit: LineEdit
var ppg_option: OptionButton
var border_check: CheckBox
var resolution_label: Label
var path_label: Label
var error_label: Label
var cancel_button: Button
var export_button: Button

var _mode: StringName = MODE_DD2VTT
var _closing: bool = false
var _exporting: bool = false
var _ppg_row: HBoxContainer
var _body: VBoxContainer
var _panel: PanelContainer


func _init() -> void:
	name = "MapExportDialog"
	layer = Constants.LAYER_DIALOG

	var scrim := Scrim.new()
	scrim.name = "ColorRect"
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(scrim)

	var center := CenterContainer.new()
	center.name = "CenterContainer"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	_panel = PanelContainer.new()
	_panel.name = "PanelContainer"
	_panel.custom_minimum_size = Vector2(SHEET_WIDTH, 0.0)
	center.add_child(_panel)

	var margin := MarginContainer.new()
	margin.name = "DialogMargin"
	margin.theme_type_variation = &"DialogMargin"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.add_child(margin)

	_body = VBoxContainer.new()
	_body.name = "Body"
	_body.theme_type_variation = &"BoxContainerSpaced"
	_body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(_body)


## Opens the export dialog bound to Play mode's active `LevelPlayController`.
static func open_for_play(host: Node, lpc: LevelPlayController) -> MapExportDialog:
	if host == null or lpc == null:
		return null
	var dlg := MapExportDialog.new()
	dlg.document = lpc.loaded_map_document
	dlg.map_root = lpc.loaded_map_instance
	dlg.game_map = lpc.get_game_map()
	if lpc.active_level_data != null and not lpc.active_level_data.level_name.is_empty():
		dlg.map_name = lpc.active_level_data.level_name
	if is_instance_valid(dlg.game_map) and is_instance_valid(dlg.game_map.building_play_controller):
		dlg.building_floor_idx = maxi(
			0, dlg.game_map.building_play_controller.active_cutaway_floor()
		)
	var target: Node = host
	if host.is_inside_tree():
		target = host.get_tree().root
	target.add_child(dlg)
	return dlg


## Opens the export dialog bound to Authoring mode's active `AuthoringController`.
static func open_for_authoring(controller: AuthoringController) -> MapExportDialog:
	if controller == null:
		return null
	var dlg := MapExportDialog.new()
	dlg.document = controller.document
	dlg.map_root = controller.map_root
	dlg.game_map = controller.game_map()
	if controller.level != null and not controller.level.level_name.is_empty():
		dlg.map_name = controller.level.level_name
	var target: Node = controller
	if controller.is_inside_tree():
		target = controller.get_tree().root
	target.add_child(dlg)
	return dlg


func _on_panel_ready() -> void:
	header = MenuHeader.new()
	header.name = "Header"
	header.setup(
		"Export map & postcard",
		"Export a calibrated Universal VTT battlemap, top-down PNG, or HUD-free diorama postcard.",
		true
	)
	header.close_requested.connect(_on_cancel_pressed)
	_body.add_child(header)

	mode_tabs = SegmentedTabs.new()
	mode_tabs.name = "ExportModeTabs"
	mode_tabs.add_tab(
		MODE_DD2VTT, "Universal VTT", "Standard .dd2vtt JSON with walls, doors & lights"
	)
	mode_tabs.add_tab(MODE_PNG, "Battlemap PNG", "High-resolution top-down orthographic PNG")
	mode_tabs.add_tab(MODE_POSTCARD, "Diorama Postcard", "HUD-free stylized gouache view PNG")
	mode_tabs.select(_mode)
	mode_tabs.tab_selected.connect(_on_mode_selected)
	_body.add_child(mode_tabs)

	var name_row := HBoxContainer.new()
	name_row.name = "FilenameRow"
	name_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	name_row.theme_type_variation = &"BoxContainerSnug"
	_body.add_child(name_row)

	var name_lbl := Label.new()
	name_lbl.name = "FilenameLabel"
	name_lbl.text = "Filename"
	name_lbl.theme_type_variation = &"Caption"
	name_row.add_child(name_lbl)

	filename_edit = LineEdit.new()
	filename_edit.name = "FilenameEdit"
	filename_edit.text = Dd2vttExporter.sanitize_filename(map_name)
	filename_edit.placeholder_text = "map_export"
	filename_edit.max_length = Dd2vttExporter.MAX_FILENAME_LEN
	filename_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filename_edit.text_changed.connect(_on_inputs_changed)
	name_row.add_child(filename_edit)

	_ppg_row = HBoxContainer.new()
	_ppg_row.name = "PpgRow"
	_ppg_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ppg_row.theme_type_variation = &"BoxContainerSnug"
	_body.add_child(_ppg_row)

	var ppg_lbl := Label.new()
	ppg_lbl.name = "PpgLabel"
	ppg_lbl.text = "Resolution"
	ppg_lbl.theme_type_variation = &"Caption"
	_ppg_row.add_child(ppg_lbl)

	ppg_option = OptionButton.new()
	ppg_option.name = "PpgOption"
	ppg_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for i in PPG_CHOICES.size():
		ppg_option.add_item(String(PPG_CHOICES[i]["label"]), i)
	ppg_option.select(1)  # 140 px default
	ppg_option.item_selected.connect(_on_ppg_selected)
	_ppg_row.add_child(ppg_option)

	border_check = CheckBox.new()
	border_check.name = "PostcardBorderCheck"
	border_check.text = "Frame postcard with painted parchment border"
	border_check.button_pressed = true
	border_check.visible = false
	_body.add_child(border_check)

	resolution_label = Label.new()
	resolution_label.name = "ResolutionSummary"
	resolution_label.theme_type_variation = &"Caption"
	resolution_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	resolution_label.custom_minimum_size = Vector2(1.0, 0.0)
	_body.add_child(resolution_label)

	path_label = Label.new()
	path_label.name = "OutputPathLabel"
	path_label.theme_type_variation = &"Caption"
	path_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	path_label.custom_minimum_size = Vector2(1.0, 0.0)
	_body.add_child(path_label)

	error_label = Label.new()
	error_label.name = "ExportErrorLabel"
	error_label.theme_type_variation = &"CaptionDanger"
	error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_label.custom_minimum_size = Vector2(1.0, 0.0)
	error_label.visible = false
	_body.add_child(error_label)

	_body.add_child(HSeparator.new())

	var footer := HBoxContainer.new()
	footer.name = "Footer"
	footer.alignment = BoxContainer.ALIGNMENT_END
	footer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	footer.theme_type_variation = &"BoxContainerSpaced"
	_body.add_child(footer)

	cancel_button = AnimatedButton.new()
	cancel_button.name = "CancelButton"
	cancel_button.text = "Cancel"
	cancel_button.theme_type_variation = &"Secondary"
	cancel_button.custom_minimum_size = Vector2(110.0, 0.0)
	cancel_button.set_meta("ui_silent", true)
	cancel_button.pressed.connect(_on_cancel_pressed)
	footer.add_child(cancel_button)

	export_button = AnimatedButton.new()
	export_button.name = "ExportButton"
	export_button.text = "Export"
	export_button.theme_type_variation = &"Primary"
	export_button.custom_minimum_size = Vector2(128.0, 0.0)
	export_button.set_meta("ui_silent", true)
	export_button.pressed.connect(_on_export_pressed)
	footer.add_child(export_button)

	UIManager.register_overlay($ColorRect as Control)
	_refresh_summary()


func _exit_tree() -> void:
	super._exit_tree()
	if has_node("ColorRect"):
		UIManager.unregister_overlay($ColorRect as Control)


func _on_after_animate_in() -> void:
	if export_button != null:
		export_button.grab_focus()


func _on_after_animate_out() -> void:
	if has_node("ColorRect"):
		UIManager.unregister_overlay($ColorRect as Control)
	closed.emit()
	queue_free()


func _stagger_targets() -> Array[Control]:
	return UiMotion.visible_children(_body)


## Switches active export mode (`MODE_DD2VTT`, `MODE_PNG`, or `MODE_POSTCARD`).
func select_mode(mode_id: StringName) -> void:
	_mode = mode_id
	if mode_tabs != null:
		mode_tabs.select(mode_id)
	_refresh_summary()


## Currently selected pixels-per-grid value.
func selected_ppg() -> int:
	if ppg_option == null or ppg_option.selected < 0 or ppg_option.selected >= PPG_CHOICES.size():
		return Dd2vttExporter.DEFAULT_PIXELS_PER_GRID
	return int(PPG_CHOICES[ppg_option.selected]["ppg"])


## Executes the currently configured export synchronously/async and returns the result Dictionary.
func run_export_async() -> Dictionary:
	if _exporting:
		return {"ok": false, "error": "Export already in progress."}
	var ext := Dd2vttExporter.EXT_DD2VTT if _mode == MODE_DD2VTT else Dd2vttExporter.EXT_PNG
	var raw := filename_edit.text.strip_edges() if filename_edit != null else ""
	var check := Dd2vttExporter.validate_export_path(raw, ext, export_root)
	if not bool(check["ok"]):
		_show_error(String(check["error"]))
		return check

	_exporting = true
	if export_button != null:
		export_button.disabled = true

	var result := {}
	var ppg := selected_ppg()
	match _mode:
		MODE_DD2VTT:
			var res := Dd2vttExporter.compute_resolution(document, ppg)
			var img := override_image
			if img == null:
				img = await Dd2vttExporter.render_topdown_image_async(
					document, map_root, get_tree(), res["image_size"] as Vector2i
				)
			result = Dd2vttExporter.export_dd2vtt_to_file(
				document, raw, img, ppg, export_root, building_floor_idx
			)
		MODE_PNG:
			var res := Dd2vttExporter.compute_resolution(document, ppg)
			var img := override_image
			if img == null:
				img = await Dd2vttExporter.render_topdown_image_async(
					document, map_root, get_tree(), res["image_size"] as Vector2i
				)
			result = Dd2vttExporter.export_battlemap_png(document, raw, img, ppg, export_root)
		MODE_POSTCARD:
			var frame := override_image
			if frame == null:
				frame = Dd2vttExporter.capture_viewport_frame(game_map)
			if frame == null and document != null:
				frame = Dd2vttExporter.render_topdown_image_fallback(document, Vector2i(1280, 720))
			var with_border := border_check == null or border_check.button_pressed
			result = Dd2vttExporter.export_postcard_png(
				frame, raw, map_name, with_border, export_root
			)

	_exporting = false
	if export_button != null:
		export_button.disabled = false
	if bool(result.get("ok", false)):
		_show_error("")
		UIManager.show_success("Exported %s" % String(result.get("path", "")).get_file())
		export_completed.emit(result)
	else:
		_show_error(String(result.get("error", "Export failed.")))
	return result


func _on_mode_selected(tab_id: StringName) -> void:
	_mode = tab_id
	_refresh_summary()


func _on_ppg_selected(_idx: int) -> void:
	_refresh_summary()


func _on_inputs_changed(_text: String) -> void:
	_refresh_summary()


func _refresh_summary() -> void:
	var is_postcard := _mode == MODE_POSTCARD
	if _ppg_row != null:
		_ppg_row.visible = not is_postcard
	if border_check != null:
		border_check.visible = is_postcard

	var ext := Dd2vttExporter.EXT_DD2VTT if _mode == MODE_DD2VTT else Dd2vttExporter.EXT_PNG
	var raw := filename_edit.text.strip_edges() if filename_edit != null else ""
	var check := Dd2vttExporter.validate_export_path(raw, ext, export_root)

	if resolution_label != null:
		if is_postcard:
			var lens := _current_lens_name()
			resolution_label.text = (
				"Captures the current HUD-free %s frame (clamped <= %d px)."
				% [lens, Dd2vttExporter.MAX_EXPORT_PX]
			)
		else:
			var res := Dd2vttExporter.compute_resolution(document, selected_ppg())
			var sz: Vector2i = res["image_size"]
			var clamp_note := (
				" (clamped <= %d px)" % Dd2vttExporter.MAX_EXPORT_PX if bool(res["clamped"]) else ""
			)
			var extra := " + walls, doors & lights" if _mode == MODE_DD2VTT else ""
			resolution_label.text = (
				"Output: %d × %d px (%s px/sq)%s%s"
				% [sz.x, sz.y, str(res["pixels_per_grid"]), clamp_note, extra]
			)

	if path_label != null:
		path_label.text = (
			"Saves to: %s" % String(check["path"])
			if bool(check["ok"])
			else "Folder: %s/" % export_root
		)
	_show_error("" if bool(check["ok"]) else String(check["error"]))
	if export_button != null and not _exporting:
		export_button.disabled = not bool(check["ok"])


func _current_lens_name() -> String:
	if is_instance_valid(game_map):
		var cam := game_map.get_camera_controller()
		if cam != null:
			if cam.is_eye_view():
				return "Eye View"
			if cam.is_perspective_orbit():
				return "Perspective Tabletop"
	return "Tabletop View"


func _show_error(message: String) -> void:
	if error_label == null:
		return
	error_label.text = message
	error_label.visible = not message.is_empty()


func _on_export_pressed() -> void:
	if _closing or _exporting:
		return
	var res := await run_export_async()
	if bool(res.get("ok", false)) and not _closing:
		_closing = true
		AudioManager.play(&"confirm")
		animate_out()


func _on_cancel_pressed() -> void:
	if _closing:
		return
	_closing = true
	AudioManager.play(&"cancel")
	animate_out()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		_on_cancel_pressed()
		get_viewport().set_input_as_handled()
