class_name DirectorPane
extends VBoxContainer

## Director's Cut Drawer UI (`PlayHud.director_card`, <= 480.0 px, ThemeColors only).
##
## Hosts Camera Bookmarks (`Save View`, `Jump`, `Show Table`, `Update`, `Delete`, `1-9` hotkey
## labels), Encounter Scene Beats (`Capture Beat`, 4 built-in presets + custom beats, `Play Beat`,
## `Delete`), and universal Tabletop controls (`Return to Tabletop`, `Stop Glide`, and Player
## `Allow GM Camera Pull` preference). Self-binds to `DirectorController` so
## `GameplayMenuController` stays cleanly under the 1000-code-line ceiling.

const BOOKMARKS_LIST_H := 104.0
const BEATS_LIST_H := 116.0

var return_tabletop_button: Button
var cancel_pull_button: Button
var allow_pull_check: CheckBox

var gm_sections: VBoxContainer
var bookmarks_count_label: Label
var bookmark_name_edit: LineEdit
var save_view_button: Button
var bookmarks_scroll: ScrollContainer
var bookmarks_list: VBoxContainer

var beats_count_label: Label
var beat_name_edit: LineEdit
var capture_beat_button: Button
var beat_music_option: OptionButton
var beat_bookmark_option: OptionButton
var beat_include_hidden_check: CheckBox
var beats_scroll: ScrollContainer
var beats_list: VBoxContainer

var _controller: DirectorController = null
var _bookmark_option_ids: Array[String] = [""]
var _updating: bool = false


func _init() -> void:
	name = "DirectorPane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerSnug"


func _ready() -> void:
	var header := MenuHeader.new()
	header.name = "DirectorHeader"
	header.setup("Director's Cut", "Camera shots, Eye-View reveals & scene beats.")
	add_child(header)

	var nav_row := HBoxContainer.new()
	nav_row.name = "DirectorNavRow"
	nav_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	nav_row.theme_type_variation = &"BoxContainerSnug"
	add_child(nav_row)

	return_tabletop_button = Button.new()
	return_tabletop_button.name = "ReturnToTabletopButton"
	return_tabletop_button.text = "Return to Tabletop"
	return_tabletop_button.icon = IconButton.load_icon("home")
	return_tabletop_button.theme_type_variation = &"Secondary"
	return_tabletop_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return_tabletop_button.pressed.connect(_on_return_tabletop_pressed)
	nav_row.add_child(return_tabletop_button)

	cancel_pull_button = Button.new()
	cancel_pull_button.name = "CancelPullButton"
	cancel_pull_button.text = "Stop (Esc)"
	cancel_pull_button.theme_type_variation = &"Secondary"
	cancel_pull_button.visible = false
	cancel_pull_button.pressed.connect(_on_cancel_pull_pressed)
	nav_row.add_child(cancel_pull_button)

	allow_pull_check = CheckBox.new()
	allow_pull_check.name = "AllowGmPullCheck"
	allow_pull_check.text = "Allow GM camera pull"
	allow_pull_check.tooltip_text = "Let the GM smoothly glide your camera during Show Table reveals"
	allow_pull_check.button_pressed = true
	allow_pull_check.toggled.connect(_on_allow_pull_toggled)
	add_child(allow_pull_check)

	gm_sections = VBoxContainer.new()
	gm_sections.name = "DirectorGmSections"
	gm_sections.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gm_sections.theme_type_variation = &"BoxContainerSnug"
	add_child(gm_sections)

	_build_bookmarks_section(gm_sections)

	var sep := HSeparator.new()
	gm_sections.add_child(sep)

	_build_beats_section(gm_sections)
	sync_from_controller()


func _exit_tree() -> void:
	_disconnect_controller()


## Binds (or rebinds) this pane directly to `ctrl` and syncs UI state immediately.
func bind_controller(ctrl: DirectorController) -> void:
	if _controller == ctrl:
		sync_from_controller()
		return
	_disconnect_controller()
	_controller = ctrl
	if is_instance_valid(_controller):
		if not _controller.bookmarks_changed.is_connected(sync_from_controller):
			_controller.bookmarks_changed.connect(sync_from_controller)
		if not _controller.beats_changed.is_connected(sync_from_controller):
			_controller.beats_changed.connect(sync_from_controller)
		if not _controller.pull_preference_changed.is_connected(_on_ctrl_pull_pref_changed):
			_controller.pull_preference_changed.connect(_on_ctrl_pull_pref_changed)
		if not _controller.transition_state_changed.is_connected(_on_ctrl_transition_changed):
			_controller.transition_state_changed.connect(_on_ctrl_transition_changed)
		if not _controller.scene_beat_played.is_connected(_on_ctrl_scene_beat_played):
			_controller.scene_beat_played.connect(_on_ctrl_scene_beat_played)
	sync_from_controller()


## Refreshes every list, counter, toggle, and role gate from the bound DirectorController.
func sync_from_controller(_arg: Variant = null) -> void:
	if not is_node_ready():
		return
	_updating = true
	var is_gm := NetworkManager.has_gm_access()
	if gm_sections != null:
		gm_sections.visible = is_gm
	if allow_pull_check != null:
		allow_pull_check.visible = not is_gm
		var allow := _controller.allow_gm_camera_pull if is_instance_valid(_controller) else true
		allow_pull_check.set_pressed_no_signal(allow)
	if cancel_pull_button != null:
		cancel_pull_button.visible = (
			is_instance_valid(_controller) and _controller.is_transitioning()
		)

	var bms: Array[Dictionary] = []
	if is_instance_valid(_controller):
		bms = _controller.bookmarks.list()
	if bookmarks_count_label != null:
		bookmarks_count_label.text = (
			"Shots (%d/%d) · Keys 1-9" % [bms.size(), CameraBookmarks.MAX_BOOKMARKS]
		)
	if save_view_button != null:
		save_view_button.disabled = bms.size() >= CameraBookmarks.MAX_BOOKMARKS
	_rebuild_bookmarks_list(bms)
	_sync_beat_bookmark_options(bms)

	var all_beats: Array[Dictionary] = (
		_controller.beats.list_all()
		if is_instance_valid(_controller)
		else SceneBeats.builtin_presets()
	)
	if beats_count_label != null:
		beats_count_label.text = "Scene Beats (%d/%d)" % [all_beats.size(), SceneBeats.MAX_BEATS]
	if capture_beat_button != null:
		capture_beat_button.disabled = all_beats.size() >= SceneBeats.MAX_BEATS
	if beat_include_hidden_check != null:
		var hidden_n := _controller.count_hidden_tokens() if is_instance_valid(_controller) else 0
		beat_include_hidden_check.text = "Reveal GM-hidden tokens (%d)" % hidden_n
	_rebuild_beats_list(all_beats)
	_updating = false


func _build_bookmarks_section(parent: VBoxContainer) -> void:
	var hdr := HBoxContainer.new()
	hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr.theme_type_variation = &"BoxContainerSnug"
	parent.add_child(hdr)

	var title := Label.new()
	title.theme_type_variation = &"H3"
	title.text = "Camera Bookmarks"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	bookmarks_count_label = Label.new()
	bookmarks_count_label.name = "BookmarksCountLabel"
	bookmarks_count_label.theme_type_variation = &"Caption"
	bookmarks_count_label.text = "Shots (0/32)"
	hdr.add_child(bookmarks_count_label)

	var capture_row := HBoxContainer.new()
	capture_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	capture_row.theme_type_variation = &"BoxContainerSnug"
	parent.add_child(capture_row)

	bookmark_name_edit = LineEdit.new()
	bookmark_name_edit.name = "BookmarkNameEdit"
	bookmark_name_edit.placeholder_text = "Shot name (e.g. Cliff Boss)..."
	bookmark_name_edit.max_length = CameraBookmarks.MAX_LABEL_LEN
	bookmark_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bookmark_name_edit.text_submitted.connect(_on_save_view_submitted)
	capture_row.add_child(bookmark_name_edit)

	save_view_button = Button.new()
	save_view_button.name = "SaveViewButton"
	save_view_button.text = "Save View"
	save_view_button.icon = IconButton.load_icon("photo")
	save_view_button.theme_type_variation = &"Primary"
	save_view_button.pressed.connect(_on_save_view_pressed)
	capture_row.add_child(save_view_button)

	bookmarks_scroll = ScrollContainer.new()
	bookmarks_scroll.name = "BookmarksScroll"
	bookmarks_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	bookmarks_scroll.custom_minimum_size = Vector2(0.0, BOOKMARKS_LIST_H)
	parent.add_child(bookmarks_scroll)

	bookmarks_list = VBoxContainer.new()
	bookmarks_list.name = "BookmarksList"
	bookmarks_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bookmarks_list.theme_type_variation = &"BoxContainerSnug"
	bookmarks_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var bm_gutter := ShadowGutter.wrap(bookmarks_scroll, ShadowGutter.Kind.BUTTON)
	bm_gutter.add_child(bookmarks_list)


func _build_beats_section(parent: VBoxContainer) -> void:
	var hdr := HBoxContainer.new()
	hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hdr.theme_type_variation = &"BoxContainerSnug"
	parent.add_child(hdr)

	var title := Label.new()
	title.theme_type_variation = &"H3"
	title.text = "Scene Beats"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	hdr.add_child(title)

	beats_count_label = Label.new()
	beats_count_label.name = "BeatsCountLabel"
	beats_count_label.theme_type_variation = &"Caption"
	beats_count_label.text = "Scene Beats (4/24)"
	hdr.add_child(beats_count_label)

	var cap_row := HBoxContainer.new()
	cap_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap_row.theme_type_variation = &"BoxContainerSnug"
	parent.add_child(cap_row)

	beat_name_edit = LineEdit.new()
	beat_name_edit.name = "BeatNameEdit"
	beat_name_edit.placeholder_text = "Beat name (e.g. Ambush)..."
	beat_name_edit.max_length = SceneBeats.MAX_LABEL_LEN
	beat_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	beat_name_edit.text_submitted.connect(_on_capture_beat_submitted)
	cap_row.add_child(beat_name_edit)

	capture_beat_button = Button.new()
	capture_beat_button.name = "CaptureBeatButton"
	capture_beat_button.text = "Capture Beat"
	capture_beat_button.theme_type_variation = &"Secondary"
	capture_beat_button.pressed.connect(_on_capture_beat_pressed)
	cap_row.add_child(capture_beat_button)

	var opt_row := HBoxContainer.new()
	opt_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	opt_row.theme_type_variation = &"BoxContainerSnug"
	parent.add_child(opt_row)

	beat_music_option = OptionButton.new()
	beat_music_option.name = "BeatMusicOption"
	beat_music_option.tooltip_text = "Music mood played when this beat fires"
	beat_music_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for track: String in SceneBeats.ALLOWED_MUSIC_TRACKS:
		beat_music_option.add_item(String(SceneBeats.MUSIC_TRACK_LABELS.get(track, track)))
	opt_row.add_child(beat_music_option)

	beat_bookmark_option = OptionButton.new()
	beat_bookmark_option.name = "BeatBookmarkOption"
	beat_bookmark_option.tooltip_text = "Optional camera bookmark to glide to on Play Beat"
	beat_bookmark_option.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	beat_bookmark_option.add_item("No Camera")
	opt_row.add_child(beat_bookmark_option)

	beat_include_hidden_check = CheckBox.new()
	beat_include_hidden_check.name = "BeatIncludeHiddenCheck"
	beat_include_hidden_check.text = "Reveal GM-hidden tokens (0)"
	beat_include_hidden_check.tooltip_text = (
		"Bundle currently GM-hidden tokens into this beat " + "so Play Beat reveals them together"
	)
	parent.add_child(beat_include_hidden_check)

	beats_scroll = ScrollContainer.new()
	beats_scroll.name = "BeatsScroll"
	beats_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	beats_scroll.custom_minimum_size = Vector2(0.0, BEATS_LIST_H)
	parent.add_child(beats_scroll)

	beats_list = VBoxContainer.new()
	beats_list.name = "BeatsList"
	beats_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	beats_list.theme_type_variation = &"BoxContainerSnug"
	beats_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var beats_gutter := ShadowGutter.wrap(beats_scroll, ShadowGutter.Kind.BUTTON)
	beats_gutter.add_child(beats_list)


func _rebuild_bookmarks_list(bms: Array[Dictionary]) -> void:
	if bookmarks_list == null:
		return
	for child in bookmarks_list.get_children():
		bookmarks_list.remove_child(child)
		child.queue_free()
	if bms.is_empty():
		var empty := Label.new()
		empty.theme_type_variation = &"Caption"
		empty.text = "Save a camera angle above to jump or Show Table."
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		bookmarks_list.add_child(empty)
		return
	for idx in bms.size():
		var bm := bms[idx]
		var bid := String(bm.get("id", ""))
		var lbl := String(bm.get("label", "View"))
		var mode := String(bm.get("mode", CameraBookmarks.MODE_ORTHO))
		var mode_tag := String(CameraBookmarks.MODE_LABELS.get(mode, "Ortho"))
		var key_prefix := "[%d] " % (idx + 1) if idx < 9 else ""

		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.theme_type_variation = &"BoxContainerSnug"

		var jump_btn := Button.new()
		jump_btn.text = "%s%s (%s)" % [key_prefix, lbl, mode_tag]
		jump_btn.tooltip_text = "Jump to %s" % lbl
		jump_btn.theme_type_variation = &"Secondary"
		jump_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		jump_btn.clip_text = true
		jump_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		jump_btn.pressed.connect(_on_jump_bookmark.bind(bid))
		row.add_child(jump_btn)

		var show_btn := Button.new()
		show_btn.text = "Show"
		show_btn.tooltip_text = "Show Table: smoothly glide all players to %s" % lbl
		show_btn.theme_type_variation = &"Secondary"
		show_btn.pressed.connect(_on_show_table_bookmark.bind(bid))
		row.add_child(show_btn)

		var upd_btn := Button.new()
		upd_btn.text = "Upd"
		upd_btn.tooltip_text = (
			"Update %s to current camera view (and rename if name box is filled)" % lbl
		)
		upd_btn.theme_type_variation = &"Secondary"
		upd_btn.pressed.connect(_on_update_bookmark.bind(bid))
		row.add_child(upd_btn)

		var del_btn := Button.new()
		del_btn.text = "×"
		del_btn.tooltip_text = "Delete bookmark %s" % lbl
		del_btn.theme_type_variation = &"Secondary"
		del_btn.pressed.connect(_on_delete_bookmark.bind(bid))
		row.add_child(del_btn)

		bookmarks_list.add_child(row)


func _rebuild_beats_list(all_beats: Array[Dictionary]) -> void:
	if beats_list == null:
		return
	for child in beats_list.get_children():
		beats_list.remove_child(child)
		child.queue_free()
	for beat in all_beats:
		var bid := String(beat.get("id", ""))
		var lbl := String(beat.get("label", "Scene Beat"))
		var is_builtin := bool(beat.get("built_in", false))
		var reveal_arr: Variant = beat.get("reveal_token_ids", [])
		var reveal_n := (reveal_arr as Array).size() if reveal_arr is Array else 0
		var has_cam := not String(beat.get("bookmark_id", "")).is_empty()
		var suffix_parts := PackedStringArray()
		if has_cam:
			suffix_parts.append("Cam")
		if reveal_n > 0:
			suffix_parts.append("+%d" % reveal_n)
		var display := lbl
		if not suffix_parts.is_empty():
			display = "%s [%s]" % [lbl, ", ".join(suffix_parts)]

		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.theme_type_variation = &"BoxContainerSnug"

		var play_btn := Button.new()
		play_btn.text = display
		play_btn.icon = IconButton.load_icon("player-play")
		play_btn.tooltip_text = "Play Beat: %s" % lbl
		play_btn.theme_type_variation = &"Secondary"
		play_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		play_btn.clip_text = true
		play_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		play_btn.pressed.connect(_on_play_beat.bind(bid))
		row.add_child(play_btn)

		if not is_builtin:
			var del_btn := Button.new()
			del_btn.text = "×"
			del_btn.tooltip_text = "Delete beat %s" % lbl
			del_btn.theme_type_variation = &"Secondary"
			del_btn.pressed.connect(_on_delete_beat.bind(bid))
			row.add_child(del_btn)

		beats_list.add_child(row)


func _sync_beat_bookmark_options(bms: Array[Dictionary]) -> void:
	if beat_bookmark_option == null:
		return
	var prev_id := ""
	var prev_idx := beat_bookmark_option.selected
	if prev_idx >= 0 and prev_idx < _bookmark_option_ids.size():
		prev_id = _bookmark_option_ids[prev_idx]
	beat_bookmark_option.clear()
	_bookmark_option_ids = [""]
	beat_bookmark_option.add_item("No Camera")
	var restore_idx := 0
	for bm in bms:
		var bid := String(bm.get("id", ""))
		_bookmark_option_ids.append(bid)
		beat_bookmark_option.add_item(String(bm.get("label", "View")))
		if bid == prev_id:
			restore_idx = _bookmark_option_ids.size() - 1
	beat_bookmark_option.select(restore_idx)


func _disconnect_controller() -> void:
	if is_instance_valid(_controller):
		if _controller.bookmarks_changed.is_connected(sync_from_controller):
			_controller.bookmarks_changed.disconnect(sync_from_controller)
		if _controller.beats_changed.is_connected(sync_from_controller):
			_controller.beats_changed.disconnect(sync_from_controller)
		if _controller.pull_preference_changed.is_connected(_on_ctrl_pull_pref_changed):
			_controller.pull_preference_changed.disconnect(_on_ctrl_pull_pref_changed)
		if _controller.transition_state_changed.is_connected(_on_ctrl_transition_changed):
			_controller.transition_state_changed.disconnect(_on_ctrl_transition_changed)
		if _controller.scene_beat_played.is_connected(_on_ctrl_scene_beat_played):
			_controller.scene_beat_played.disconnect(_on_ctrl_scene_beat_played)
	_controller = null


func _on_ctrl_pull_pref_changed(_allow: bool) -> void:
	sync_from_controller()


func _on_ctrl_transition_changed(_active: bool) -> void:
	sync_from_controller()


func _on_ctrl_scene_beat_played(_beat: Dictionary, _revealed: Array[String]) -> void:
	sync_from_controller()


func _on_return_tabletop_pressed() -> void:
	if is_instance_valid(_controller):
		_controller.return_to_tabletop(true)


func _on_cancel_pull_pressed() -> void:
	if is_instance_valid(_controller):
		_controller.interrupt_transition(true)


func _on_allow_pull_toggled(on: bool) -> void:
	if not _updating and is_instance_valid(_controller):
		_controller.set_allow_gm_camera_pull(on, true)


func _on_save_view_submitted(_text: String) -> void:
	_on_save_view_pressed()


func _on_save_view_pressed() -> void:
	if not is_instance_valid(_controller):
		return
	var lbl := bookmark_name_edit.text if bookmark_name_edit != null else ""
	var created := _controller.capture_bookmark(lbl)
	if not created.is_empty() and bookmark_name_edit != null:
		bookmark_name_edit.text = ""


func _on_jump_bookmark(bid: String) -> void:
	if is_instance_valid(_controller):
		_controller.jump_to_bookmark(bid, true)


func _on_show_table_bookmark(bid: String) -> void:
	if is_instance_valid(_controller):
		_controller.broadcast_pull_bookmark(bid, true)


func _on_update_bookmark(bid: String) -> void:
	if not is_instance_valid(_controller):
		return
	var new_lbl := bookmark_name_edit.text.strip_edges() if bookmark_name_edit != null else ""
	var updated := _controller.update_bookmark_to_current(bid, new_lbl)
	if not updated.is_empty() and not new_lbl.is_empty() and bookmark_name_edit != null:
		bookmark_name_edit.text = ""


func _on_delete_bookmark(bid: String) -> void:
	if is_instance_valid(_controller):
		_controller.delete_bookmark(bid)


func _on_capture_beat_submitted(_text: String) -> void:
	_on_capture_beat_pressed()


func _on_capture_beat_pressed() -> void:
	if not is_instance_valid(_controller):
		return
	var lbl := beat_name_edit.text if beat_name_edit != null else ""
	var music_idx := beat_music_option.selected if beat_music_option != null else 0
	var music_track := (
		SceneBeats.ALLOWED_MUSIC_TRACKS[music_idx]
		if music_idx >= 0 and music_idx < SceneBeats.ALLOWED_MUSIC_TRACKS.size()
		else SceneBeats.MUSIC_AUTO
	)
	var bm_idx := beat_bookmark_option.selected if beat_bookmark_option != null else 0
	var bm_id := (
		_bookmark_option_ids[bm_idx] if bm_idx >= 0 and bm_idx < _bookmark_option_ids.size() else ""
	)
	var inc_hidden := (
		beat_include_hidden_check.button_pressed if beat_include_hidden_check != null else false
	)
	var created := _controller.capture_beat(lbl, music_track, bm_id, inc_hidden)
	if not created.is_empty() and beat_name_edit != null:
		beat_name_edit.text = ""


func _on_play_beat(bid: String) -> void:
	if is_instance_valid(_controller):
		_controller.play_beat(bid, true)


func _on_delete_beat(bid: String) -> void:
	if is_instance_valid(_controller):
		_controller.delete_beat(bid)
