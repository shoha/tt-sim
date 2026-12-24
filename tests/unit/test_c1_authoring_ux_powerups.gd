extends GutTest

## C1 — Authoring UX Powerups end-to-end test suite:
## 1. Atmosphere & Map-Name Undo/Redo (`AuthoringHistory` coalescing + `AuthoringMetaHistory` +
##    live `LevelEnvironmentManager` / `AmbienceDirector` / `AuthoringAtmosphereCard` / title bar).
## 2. In-Authoring Token Staging (`AuthoringTokens` + `AuthoringTokensCard`: add, drag-move,
##    duplicate Ctrl+D, hide ambush, edit name/HP, remove Del/RMB, full undo/redo, persistence).
## 3. Prop Drag-Move (`PlaceBrush` + `PropMoveEditor`: same-cell & cross-cell drag, cancel, undo)
##    + Unified Search, Favorites & Recently Used Strip (`AuthoringPanel`: Biome, Place, Paint).
## 4. Large-Map Presets (300 ft / 400 ft / 512 m) + Visible Seed Controls (`NewMapDialog` &
##    `NewMapCard`) + In-Editor "Remix Seed" (`AuthoringSeedRemix` determinism, preservation, undo).

const TEMP_SETTINGS := "user://test_c1_authoring_ux_powerups.cfg"
const GAME_MAP_SCENE := preload("res://scenes/states/playing/game_map.tscn")
const NEW_MAP_SCENE := preload("res://scenes/states/authoring/new_map_dialog.tscn")
const BIOME := "temperate_forest_summer_s1"

var _saved_scene: Node = null


func before_each() -> void:
	_saved_scene = get_tree().current_scene
	UiPreferences.settings_path = TEMP_SETTINGS
	UiMotion.user_reduce = true
	if FileAccess.file_exists(TEMP_SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_SETTINGS))


func after_each() -> void:
	UIManager.clear_tool_hints()
	UIManager.clear_hints()
	get_tree().current_scene = _saved_scene
	UiMotion.user_reduce = false
	UiPreferences.settings_path = Paths.SETTINGS_PATH
	TerraCore.native_missing_for_tests = false
	TerraCore.native_version_override_for_tests = null
	if FileAccess.file_exists(TEMP_SETTINGS):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_SETTINGS))
	PainterStateReset.reset()


func _make_game_map() -> GameMap:
	var game_map := GAME_MAP_SCENE.instantiate() as GameMap
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	get_tree().current_scene = stand_in
	add_child_autofree(game_map)
	get_tree().current_scene = _saved_scene
	stand_in.free()
	return game_map


func _make_synthetic_token(placement: TokenPlacement) -> BoardToken:
	var model := Node3D.new()
	model.name = "SyntheticModel"
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = "Mesh"
	var box := BoxMesh.new()
	box.size = Vector3(0.6, 1.4, 0.6)
	mesh_inst.mesh = box
	model.add_child(mesh_inst)
	var token := BoardTokenFactory.create_from_scene(model)
	token.pack_id = placement.pack_id
	token.asset_id = placement.asset_id
	token.variant_id = placement.variant_id
	return token


# ============================================================================
# 1. Atmosphere & Map-Name Undo/Redo + Slider Coalescing
# ============================================================================


func test_atmosphere_and_name_undo_redo_with_slider_coalescing() -> void:
	var game_map := _make_game_map()
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	ctrl.setup(game_map)
	ctrl.level = AuthoringController.new_level()
	ctrl.level.level_name = "Whispering Glade"
	ctrl.level.environment_preset = "outdoor_day"
	ctrl.offer = MapOffer.of_look({})
	ctrl.session = AuthoringSession.new()
	ctrl._is_open = true
	ctrl.panel.set_map_name(ctrl.level.level_name)
	game_map.active_map_name = ctrl.level.level_name

	var world := Node3D.new()
	game_map.map_container.add_child(world)
	ctrl.map_root = world
	ctrl._environment.apply_level_environment(ctrl.level, world)
	var ambience := AmbienceDirector.attach(game_map, ctrl._environment, world, ctrl.level)
	assert_not_null(ambience, "AmbienceDirector attached to GameMap")
	var card := ctrl.panel.atmosphere_card()
	card.initialize(ctrl.level, ctrl._environment.get_map_environment_config())

	# 1a. Season / Look change -> discrete undo step
	ctrl._meta_history.apply_look(RenderStyle.season_look(RenderStyle.SEASON_WINTER), 1000)
	assert_eq(ctrl.level.look.get("mood"), "winter")
	assert_eq(ctrl.history.undo_count(), 1)

	# 1b. Rapid 60-step Sun slider drag -> coalesces into ONE undo step!
	for i in range(60):
		var t := 8.0 + float(i) * 0.15
		ctrl._meta_history.apply_sun(DefaultSun.settings_for_time(t), 2000 + i * 16)
	assert_eq(ctrl.history.undo_count(), 2, "60 rapid sun slider ticks coalesce into 1 step")
	assert_almost_eq(ctrl.level.visual_settings.sun.time_of_day, 8.0 + 59.0 * 0.15, 0.001)

	# 1c. Rapid Weather slider drag -> coalesces into ONE undo step and updates AmbienceDirector!
	for i in range(10):
		ctrl._meta_history.apply_weather({"rain_intensity": 0.1 * float(i + 1)}, 4000 + i * 20)
	assert_eq(ctrl.history.undo_count(), 3, "rapid weather slider drag coalesces into 1 step")
	assert_almost_eq(ctrl.level.weather.rain_intensity, 1.0, 0.001)
	var rain_mix: float = float(ambience.bed_targets().get(ProceduralSoundBank.ENV_RAIN, 0.0))
	assert_gt(rain_mix, 0.1, "AmbienceDirector reacts live to heavy rain")

	# 1d. Environment preset change + Fog override drag -> preset discrete, fog coalesced
	ctrl._meta_history.apply_environment("outdoor_overcast", {"fog_enabled": true}, 6000)
	assert_eq(ctrl.history.undo_count(), 4)
	ctrl._meta_history.apply_environment(
		"outdoor_overcast", {"fog_enabled": true, "fog_density": 0.03}, 7000
	)
	ctrl._meta_history.apply_environment(
		"outdoor_overcast", {"fog_enabled": true, "fog_density": 0.08}, 7100
	)
	assert_eq(ctrl.history.undo_count(), 5, "fog override slider drags coalesce into 1 step")

	# 1e. Map Name typing coalesces into ONE undo step, sealed on rename finish
	ctrl.panel.set_map_name("Stormy")
	ctrl._meta_history.apply_name("Stormy", 9000)
	ctrl.panel.set_map_name("Stormy Peak")
	ctrl._meta_history.apply_name("Stormy Peak", 9200)
	assert_eq(ctrl.history.undo_count(), 6, "rapid map rename coalesces into 1 step")
	assert_eq(ctrl.level.level_name, "Stormy Peak")
	assert_eq(game_map.active_map_name, "Stormy Peak")
	ctrl._meta_history.seal_name()

	# Undo Map Name -> restores level.level_name, title pebble, and GameMap.active_map_name
	ctrl.undo()
	assert_eq(ctrl.level.level_name, "Whispering Glade")
	assert_eq(ctrl.panel.get_map_name(), "Whispering Glade")
	assert_eq(game_map.active_map_name, "Whispering Glade")

	# Undo Fog + Tone + Weather + Sun + Season all the way back
	ctrl.undo()  # fog
	assert_false(ctrl.level.environment_overrides.has("fog_density"))
	ctrl.undo()  # tone preset
	assert_eq(ctrl.level.environment_preset, "outdoor_day")
	ctrl.undo()  # weather
	assert_almost_eq(ctrl.level.weather.rain_intensity, 0.0, 0.001)
	var dry_mix: float = float(ambience.bed_targets().get(ProceduralSoundBank.ENV_RAIN, 0.0))
	assert_lt(dry_mix, rain_mix, "AmbienceDirector rain target drops on weather undo")
	ctrl.undo()  # sun
	assert_almost_eq(
		ctrl.level.visual_settings.sun.time_of_day, DefaultSun.DEFAULT_TIME_OF_DAY, 0.01
	)
	ctrl.undo()  # season
	assert_eq(ctrl.level.look, {})
	assert_eq(ctrl._environment.get_render_style().get("mood"), "summer")
	assert_eq(card.sky_pane._season_picker.selected_season(), RenderStyle.SEASON_SUMMER)

	# Redo all 6 steps back forward cleanly!
	for _step in 6:
		ctrl.redo()
	assert_eq(ctrl.level.level_name, "Stormy Peak")
	assert_eq(ctrl.panel.get_map_name(), "Stormy Peak")
	assert_eq(ctrl.level.look.get("mood"), "winter")
	assert_eq(ctrl.level.environment_preset, "outdoor_overcast")
	assert_almost_eq(ctrl.level.weather.rain_intensity, 1.0, 0.001)
	assert_almost_eq(ctrl.level.visual_settings.sun.time_of_day, 8.0 + 59.0 * 0.15, 0.001)
	assert_eq(card.sky_pane._season_picker.selected_season(), RenderStyle.SEASON_WINTER)

	AmbienceDirector.detach(game_map)
	ctrl.teardown()
	await wait_process_frames(2)


func test_coalesced_rename_revert_to_original_pops_noop_entry() -> void:
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	ctrl.level = AuthoringController.new_level()
	ctrl.level.level_name = "Sunlit Glade"
	ctrl._meta_history.apply_name("Typo", 1000)
	assert_eq(ctrl.history.undo_count(), 1)
	# Reverting back to the original name inside the merge window removes the no-op step.
	ctrl._meta_history.apply_name("Sunlit Glade", 1200)
	assert_eq(ctrl.history.undo_count(), 0, "canceling a rename leaves no spurious undo entry")
	assert_eq(ctrl.level.level_name, "Sunlit Glade")


# ============================================================================
# 2. In-Authoring Token Staging (AuthoringTokens + AuthoringTokensCard)
# ============================================================================


func test_in_authoring_token_staging_full_lifecycle_undo_redo_and_persistence() -> void:
	var game_map := _make_game_map()
	var history := AuthoringHistory.new()
	var staging := AuthoringTokens.new(game_map, history)
	staging.token_factory = _make_synthetic_token
	var level := AuthoringController.new_level()
	staging.bind_level(level)

	# Add a token
	var pid := staging.add_token("folk", "knight", "default", Vector3(2.0, 0.0, 1.0), "Goblin", 30)
	assert_ne(pid, "", "add_token returns placement_id")
	assert_eq(staging.tokens.size(), 1)
	assert_eq(level.token_placements.size(), 1)
	assert_eq(staging.selected_id, pid)
	var tok: BoardToken = staging.tokens[pid]
	assert_eq(tok.token_name, "Goblin")
	assert_eq(tok.max_health, 30)
	assert_eq(tok.current_health, 30)
	assert_true(tok.is_visible_to_players)

	# Move token (simulating drag drop) -> records Move token keyed by placement_id
	tok.set_transform_immediate(Vector3(5.0, 0.0, -2.0), Vector3.ZERO, Vector3.ONE)
	tok.transform_changed.emit()
	assert_eq(history.undo_count(), 2)

	# Rename token (coalesced) & Edit HP (coalesced)
	assert_true(staging.set_token_name(pid, "Gob", 1000))
	assert_true(staging.set_token_name(pid, "Goblin Boss", 1100))
	assert_eq(history.undo_count(), 3, "rapid token rename coalesces")
	assert_true(staging.set_token_health(pid, 25, 45, 2000))
	assert_true(staging.set_token_health(pid, 20, 45, 2100))
	assert_eq(history.undo_count(), 4, "rapid token HP edit coalesces")
	assert_eq(tok.token_name, "Goblin Boss")
	assert_eq(tok.current_health, 20)
	assert_eq(tok.max_health, 45)

	# Toggle hidden ambush visibility!
	assert_true(staging.set_token_visible(pid, false))
	assert_false(tok.is_visible_to_players, "hidden encounter ambush flag set on live token")
	assert_false(level.get_token_placement(pid).is_visible_to_players, "synced to TokenPlacement")
	assert_eq(history.undo_count(), 5)

	# Duplicate via Ctrl+D shortcut!
	var ctrl_d := InputEventKey.new()
	ctrl_d.keycode = KEY_D
	ctrl_d.ctrl_pressed = true
	ctrl_d.pressed = true
	assert_true(staging.handle_shortcut(ctrl_d, false), "Ctrl+D duplicates selected token")
	assert_eq(staging.tokens.size(), 2)
	var copy_id := staging.selected_id
	assert_ne(copy_id, pid)
	var copy_tok: BoardToken = staging.tokens[copy_id]
	assert_eq(copy_tok.token_name, "Goblin Boss 2")
	assert_false(copy_tok.is_visible_to_players, "duplicate inherits hidden ambush state")
	assert_eq(copy_tok.max_health, 45)
	assert_eq(history.undo_count(), 6)

	# Verify save persistence round-trip before removal!
	staging.write_placements(level)
	var reloaded := LevelData.from_dict(level.to_dict())
	assert_eq(reloaded.token_placements.size(), 2, "both staged tokens persist in level.json")
	var saved_boss := reloaded.get_token_placement(pid)
	assert_not_null(saved_boss)
	assert_eq(saved_boss.token_name, "Goblin Boss")
	assert_eq(saved_boss.current_health, 20)
	assert_eq(saved_boss.max_health, 45)
	assert_false(saved_boss.is_visible_to_players)

	# Delete duplicate via Delete shortcut
	var del_key := InputEventKey.new()
	del_key.keycode = KEY_DELETE
	del_key.pressed = true
	assert_true(staging.handle_shortcut(del_key, false), "Delete removes selected token")
	assert_eq(staging.tokens.size(), 1)
	assert_eq(level.token_placements.size(), 1)

	# Right-click removal on original token: blocked while a brush is active, allowed when idle
	var brush := game_map.setup_brush_tool()
	brush.activate()
	staging._on_token_right_clicked(tok, Vector2.ZERO, pid)
	assert_eq(staging.tokens.size(), 1, "RMB does not delete token while a brush is active")
	brush.deactivate()
	staging._on_token_right_clicked(tok, Vector2.ZERO, pid)
	assert_eq(staging.tokens.size(), 0, "RMB removes token when no brush is active")
	assert_eq(level.token_placements.size(), 0)

	# Undo RMB remove -> restores boss; Undo Delete -> restores duplicate; then undo Move after
	# remove+restore to prove placement_id-keyed pose history survives re-spawns!
	history.undo()  # restores boss
	assert_eq(staging.tokens.size(), 1)
	assert_true(staging.tokens.has(pid))
	assert_false((staging.tokens[pid] as BoardToken).is_visible_to_players)
	history.undo()  # restores duplicate
	assert_eq(staging.tokens.size(), 2)
	history.undo()  # undoes duplicate creation
	assert_eq(staging.tokens.size(), 1)
	history.undo()  # undoes hide -> visible again
	assert_true((staging.tokens[pid] as BoardToken).is_visible_to_players)
	history.undo()  # undoes HP edit -> 30/30
	assert_eq((staging.tokens[pid] as BoardToken).max_health, 30)
	history.undo()  # undoes rename -> Goblin
	assert_eq((staging.tokens[pid] as BoardToken).token_name, "Goblin")
	history.undo()  # undoes move -> back near (2, 0, 1) even though token was removed & restored!
	var restored_pos := (staging.tokens[pid] as BoardToken).rigid_body.global_position
	assert_almost_eq(restored_pos.x, 2.0, 0.01, "move undo works across remove+restore")
	assert_almost_eq(restored_pos.z, 1.0, 0.01)
	history.undo()  # undoes initial add
	assert_eq(staging.tokens.size(), 0)

	# Redo back up to verify full forward replay
	history.redo()
	assert_eq(staging.tokens.size(), 1)
	staging.clear()
	await wait_process_frames(2)


func test_authoring_tokens_card_ui_bounds_search_and_focus_guard() -> void:
	var game_map := _make_game_map()
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	ctrl.setup(game_map)
	ctrl.level = AuthoringController.new_level()
	ctrl.offer = MapOffer.of_look({})
	ctrl._is_open = true
	ctrl.tokens.token_factory = _make_synthetic_token
	ctrl.tokens.bind_level(ctrl.level)

	var card := ctrl.panel.tokens_card()
	assert_not_null(card)
	assert_lte(AuthoringTokensCard.CARD_WIDTH, 480.0, "Tokens card strictly <= 480 px")
	ctrl.panel.reveal()
	card.open(AuthoringTokensCard.TAB_ADD)
	await wait_process_frames(3)
	assert_eq(ShadowGutter.violations(card), [], "Tokens card has zero ShadowGutter violations")
	assert_gt(card.catalog_list.get_child_count(), 0, "Add tab lists AssetManager pack tokens")

	# Search narrows catalog cleanly
	var total_items := card.catalog_list.get_child_count()
	card.search_edit.text = "cow"
	card.search_edit.text_changed.emit("cow")
	assert_lt(card.catalog_list.get_child_count(), total_items, "catalog search narrows items")
	assert_gt(card.catalog_list.get_child_count(), 0, "built-in beasts pack matches 'cow'")

	# Focus guard: typing Ctrl+D or Delete inside a LineEdit MUST NOT duplicate or delete a token!
	var pid := ctrl.tokens.add_token("beasts", "cow", "default", Vector3.ZERO, "Cow", 20)
	card.show_tab(AuthoringTokensCard.TAB_STAGED)
	await wait_process_frames(2)
	card.name_edit.grab_focus()
	var del_ev := InputEventKey.new()
	del_ev.keycode = KEY_DELETE
	del_ev.pressed = true
	ctrl._unhandled_input(del_ev)
	assert_true(ctrl.tokens.tokens.has(pid), "Delete inside focused LineEdit never deletes token")
	var dup_ev := InputEventKey.new()
	dup_ev.keycode = KEY_D
	dup_ev.ctrl_pressed = true
	dup_ev.pressed = true
	ctrl._unhandled_input(dup_ev)
	assert_eq(ctrl.tokens.tokens.size(), 1, "Ctrl+D inside focused LineEdit never duplicates token")

	# Mutual exclusion with Atmosphere card & Escape closes Tokens card first
	ctrl.panel.atmosphere_card().open()
	assert_false(card.visible, "opening Atmosphere closes Tokens card")
	card.open()
	assert_false(ctrl.panel.atmosphere_card().visible, "opening Tokens closes Atmosphere card")
	ctrl.panel.open()
	await wait_process_frames(2)
	ctrl.panel.request_close()
	assert_false(card.visible, "Escape closes Tokens card first")
	assert_true(ctrl.panel.is_open, "drawer stays open on that Escape")

	ctrl.teardown()
	await wait_process_frames(2)


# ============================================================================
# 3. Prop Drag-Move (PlaceBrush + PropMoveEditor) + Unified Search/Fav/Recent
# ============================================================================


func test_place_brush_drag_move_same_cell_cross_cell_cancel_and_undo() -> void:
	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	add_child_autofree(map_root)
	var props := AuthoredScatter.create()
	props.name = MapSourceLoader.PROPS_NODE
	props.budget = 1_000_000_000
	props.grow_seconds = 0.0
	map_root.add_child(props)
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var history := AuthoringHistory.new()
	var editor := AuthoringEditor.create(doc, map_root, history)

	var rule := editor.species_rule(BIOME, "boulder")
	assert_false(rule.is_empty())
	var placed := editor.place_prop(rule, Vector3(8.5, 0.0, 2.0), Vector3.UP)
	placed = editor.turn_prop(placed, 1.25)
	editor.commit_prop_edit()
	assert_eq(history.undo_count(), 1)
	var original_yaw := PropRows.row_yaw(placed.row)
	var original_scale: float = (placed.row as PackedFloat32Array)[7]

	# Same-cell drag-move via PropMoveEditor
	var moved := editor.prop_move.move(placed, Vector3(9.2, 0.0, 3.0), Vector3.UP)
	editor.commit_prop_edit()
	assert_eq(history.undo_count(), 2, "move records one history entry")
	assert_eq(history.next_undo_label(), "Move")
	assert_almost_eq(editor.prop_position(moved).x, 9.2, 0.02)
	assert_almost_eq(editor.prop_position(moved).z, 3.0, 0.02)
	assert_almost_eq(PropRows.row_yaw(moved.row), original_yaw, 0.01, "move preserves yaw")
	assert_almost_eq((moved.row as PackedFloat32Array)[7], original_scale, 0.001, "preserves scale")

	# Cross-cell drag-move (cell (0,0) -> cell (1,0) across x = 10.0 m boundary!)
	var old_cell := PropRows.cell_of(moved.row)
	var cross := editor.prop_move.move(moved, Vector3(12.5, 0.0, 3.0), Vector3.UP)
	var new_cell := PropRows.cell_of(cross.row)
	assert_ne(old_cell, new_cell, "drag crosses 10 m ScatterChunker cell boundary")
	editor.commit_prop_edit()
	assert_eq(history.undo_count(), 3)
	assert_eq(MapDocument.row_count(props.rows_by_asset()), 1, "exactly one prop after cross-cell")
	assert_false(editor.prop_at(Vector3(12.5, 0.0, 3.0)).is_empty(), "picked at new cell")
	assert_true(editor.prop_at(Vector3(9.2, 0.0, 3.0)).is_empty(), "gone from old cell")

	# Undo cross-cell move -> returns to old cell; Redo -> back in new cell!
	history.undo()
	assert_false(editor.prop_at(Vector3(9.2, 0.0, 3.0)).is_empty(), "undo restores old cell")
	assert_true(editor.prop_at(Vector3(12.5, 0.0, 3.0)).is_empty(), "undo clears new cell")
	history.redo()
	assert_false(editor.prop_at(Vector3(12.5, 0.0, 3.0)).is_empty(), "redo restores new cell")
	assert_true(editor.prop_at(Vector3(9.2, 0.0, 3.0)).is_empty(), "redo clears old cell")

	# Cancel mid-drag -> snaps back and adds zero history entries
	var before_count := history.undo_count()
	editor.prop_move.move(cross, Vector3(-4.0, 0.0, -4.0), Vector3.UP)
	editor.cancel_prop_edit()
	assert_eq(history.undo_count(), before_count, "canceled drag records nothing")
	assert_false(editor.prop_at(Vector3(12.5, 0.0, 3.0)).is_empty(), "canceled drag restores prop")

	# PlaceBrush hover gesture & hint_rows advertise Drag to Move
	var brush_mode := PlaceBrush.new()
	var brush := BrushTool.new()
	add_child_autofree(brush)
	brush.editor = editor
	brush.hit = Vector3(12.5, 0.0, 3.0)
	brush.hit_normal = Vector3.UP
	brush.pointer = Vector2(100.0, 100.0)
	brush.press_position = Vector2(100.0, 100.0)
	brush_mode.press(brush)
	assert_true(brush_mode.took_press(), "pressing over placed prop starts drag-move")
	assert_has(brush_mode.hint_rows(), {"key": "Drag", "action": "Move"})
	brush.pointer = Vector2(130.0, 100.0)
	brush.hit = Vector3(13.5, 0.0, 3.0)
	brush_mode.frame(brush)
	brush_mode.end(brush)
	assert_false(editor.prop_at(Vector3(13.5, 0.0, 3.0)).is_empty(), "PlaceBrush dragged prop")
	assert_eq(history.undo_count(), before_count + 1)
	history.undo()
	assert_false(editor.prop_at(Vector3(12.5, 0.0, 3.0)).is_empty(), "PlaceBrush move undoes")
	UIManager.clear_tool_hints()
	await wait_process_frames(2)


func test_authoring_panel_search_favorites_and_recent_across_biome_place_paint() -> void:
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1371.0, 771.0)
	add_child_autofree(panel)
	panel.ensure_paint_tiles()
	await wait_process_frames(2)

	assert_lte(AuthoringPanel.DRAWER_WIDTH, 480.0, "drawer stays <= 480 px")
	assert_not_null(panel.biome_filter, "Biome pane has unified filter")
	assert_not_null(panel.place_filter, "Place pane has unified filter")
	assert_not_null(panel.paint_filter, "Paint pane has unified filter")

	# Biome: search, favorite star, favorites-only, and recent strip
	panel.biome_filter.set_query("forest")
	var visible_biomes := 0
	for child in panel.biome_field.tiles.get_children():
		if (child as Control).visible:
			visible_biomes += 1
	assert_gt(visible_biomes, 0, "Biome search finds forest")
	assert_lt(visible_biomes, panel.biome_field.tiles.get_child_count(), "hides non-matches")
	panel.biome_filter.set_query("zzzz_no_such_biome")
	assert_true(panel.biome_filter.no_match_label.visible, "shows empty caption on zero matches")
	panel.biome_filter.set_query("")

	panel.select_biome(BIOME)
	panel.biome_filter.record_recent(BIOME)
	assert_true(panel.biome_filter.toggle_favorite(BIOME), "favorite toggled on")
	assert_true(panel.biome_filter.is_favorite(BIOME))
	assert_has(UiPreferences.load_palette_favorites("biome"), BIOME, "persisted via UiPreferences")
	assert_has(UiPreferences.load_palette_recents("biome"), BIOME, "recent persisted cleanly")
	assert_true(panel.biome_filter.recent_box.visible, "recent strip shows when populated")
	panel.biome_filter.set_favorites_only(true)
	var fav_biomes := 0
	for child in panel.biome_field.tiles.get_children():
		if (child as Control).visible:
			fav_biomes += 1
	assert_eq(fav_biomes, 1, "favorites-only filters Biome to starred items")
	panel.biome_filter.set_favorites_only(false)

	# Place: search, favorites, recent pick signal
	panel.place_filter.set_query("oak")
	var matched_place := 0
	for row: TileRow in panel.place_rows.values():
		for child in row.get_children():
			if (child as Control).visible:
				matched_place += 1
	assert_gt(matched_place, 0, "Place search finds oak")
	panel.place_filter.set_query("")
	var oak_id := BIOME + "|oak"
	assert_true(panel.place_filter.toggle_favorite(oak_id))
	panel.place_filter.record_recent(oak_id)
	watch_signals(panel)
	panel.place_filter.item_picked.emit(oak_id)
	assert_signal_emitted_with_parameters(panel, "place_selected", [BIOME, "oak"])

	# Paint: search, favorites, recent pick signal
	panel.paint_filter.set_query("dirt")
	var matched_paint := 0
	for field: TileField in panel.paint_fields.values():
		for child in field.tiles.get_children():
			if (child as Control).visible:
				matched_paint += 1
	assert_gt(matched_paint, 0, "Paint search finds dirt surfaces")
	panel.paint_filter.set_query("")
	var surf := AuthoringPanel.DEFAULT_PAINT_SURFACE
	assert_true(panel.paint_filter.toggle_favorite(surf))
	panel.paint_filter.record_recent(surf)
	panel.paint_filter.item_picked.emit(surf)
	assert_signal_emitted_with_parameters(panel, "paint_selected", [surf])

	# ShadowGutter clean across all three panes even with populated Recent strips!
	panel.reveal()
	panel.open()
	for tool_id: StringName in [
		AuthoringPanel.TOOL_BIOME, AuthoringPanel.TOOL_PLACE, AuthoringPanel.TOOL_PAINT
	]:
		panel.show_tool_pane(tool_id)
		await wait_process_frames(2)
		assert_eq(
			ShadowGutter.violations(panel.tool_pane(tool_id)),
			[],
			"ShadowGutter clean on %s with recent strip" % tool_id
		)
	panel.end_session()


# ============================================================================
# 4. Large-Map Presets (300 ft / 400 ft / 512 m) + Seed Controls + Remix Seed
# ============================================================================


func test_large_map_presets_and_visible_seed_in_new_map_dialog_and_card() -> void:
	# NewMapDialog exposes 300 ft, 400 ft, and 512 m (1680 ft = 336 cells <= MAX_SIZE_CELLS 384)
	var dialog := NEW_MAP_SCENE.instantiate() as NewMapDialog
	add_child_autofree(dialog)
	await wait_process_frames(2)
	for feet in [100, 150, 200, 300, 400, NewMapSpec.SIZE_512M_FT]:
		var tile_id := StringName("size_%d" % feet)
		assert_true(dialog.size_field.tiles.has_tile(tile_id), "NewMapDialog has %d ft" % feet)
	assert_eq(NewMapSpec.size_cells(NewMapSpec.SIZE_512M_FT), Vector2i(336, 336))
	assert_eq(NewMapSpec.size_error(NewMapSpec.SIZE_512M_FT), "")

	dialog._on_size_selected(StringName("size_%d" % NewMapSpec.SIZE_512M_FT))
	assert_eq(dialog.current_spec()["size_ft"], NewMapSpec.SIZE_512M_FT)
	dialog._on_size_selected(&"size_300")
	assert_eq(dialog.current_spec()["size_ft"], 300)
	dialog._on_size_selected(&"size_400")
	assert_eq(dialog.current_spec()["size_ft"], 400)

	# Visible seed input, validation, and Randomize button in NewMapDialog
	assert_not_null(dialog.seed_edit)
	assert_not_null(dialog.seed_randomize_button)
	dialog.seed_edit.text = "987654"
	dialog.seed_edit.text_changed.emit("987654")
	assert_false(dialog.create_button.disabled)
	assert_eq(dialog.current_spec()["seed"], 987654)
	dialog.seed_edit.text = "not_a_seed"
	dialog.seed_edit.text_changed.emit("not_a_seed")
	assert_true(dialog.create_button.disabled, "invalid seed blocks Create")
	assert_true(dialog.seed_error_label.visible)
	dialog.seed_randomize_button.pressed.emit()
	assert_false(dialog.create_button.disabled, "Randomize produces a valid visible seed")
	assert_true(dialog.seed_edit.text.is_valid_int())
	assert_eq(dialog.current_spec()["seed"], dialog.seed_edit.text.to_int())
	assert_eq(ShadowGutter.violations(dialog), [], "NewMapDialog keeps ShadowGutter clean")

	# NewMapCard exposes the same large presets + Randomize seed + lifted perf threshold
	TerraCore.native_version_override_for_tests = TerraCore.NATIVE_VERSION
	var card := NewMapCard.new()
	add_child_autofree(card)
	for feet in [300, 400, NewMapSpec.SIZE_512M_FT]:
		assert_true(
			card.size_field.tiles.has_tile(StringName("size_%d" % feet)),
			"NewMapCard has %d ft preset" % feet
		)
	assert_eq(NewMapCard.size_note(300, 300), "", "300 ft has no obsolete perf warning")
	assert_eq(NewMapCard.size_note(400, 400), "", "400 ft has no obsolete perf warning")
	card.seed_randomize_button.pressed.emit()
	assert_true(card.seed_edit.text.is_valid_int(), "NewMapCard Randomize writes a valid seed")
	assert_eq(card.spec()["seed"], card.seed_edit.text.to_int())


func test_in_editor_remix_seed_determinism_layer_preservation_and_undo_redo() -> void:
	# Build two identical authored documents with a TerraDoc recipe, sculpted prim, painted biome,
	# and hand-placed props/walls to verify determinism + preservation + undo/redo!
	var doc_a := NewMap.create(100, BIOME, 101)
	var doc_b := NewMap.create(100, BIOME, 101)
	for doc: MapDocument in [doc_a, doc_b]:
		var terra := TerraDoc.new()
		terra.add(TerraCore.HILL, PackedFloat32Array([0.0, 0.0, 6.0, 2.0]))
		doc.terra = terra
		doc.props = {
			"temperate_forest_summer_s1/Rock_Boulder_summer_08_temperate_forest":
			PackedFloat32Array([2.0, 0.0, 2.0, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
		}
		doc.walls = [Wall.new()]

	# Dressing GLB map without terrain recipe cannot remix
	var glb_doc := MapDocument.create_flat(Vector2i(10, 10), "", "v", 1)
	glb_doc.has_base_map = true
	assert_false(AuthoringSeedRemix.can_remix(glb_doc))
	assert_true(AuthoringSeedRemix.can_remix(doc_a))

	# Attach live AuthoredScatter so we verify live scene refresh too
	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var scatter := AuthoredScatter.create()
	scatter.grow_seconds = 0.0
	map_root.add_child(scatter)
	scatter.attach_document(doc_a)

	var history := AuthoringHistory.new()
	var orig_seed := doc_a.map_seed
	var orig_prims_count := (doc_a.terra as TerraDoc).prims.size()
	var orig_props := doc_a.props.duplicate(true)
	var orig_walls := doc_a.walls.size()
	var orig_biomes := doc_a.biome_density.duplicate()

	var res_a := AuthoringSeedRemix.remix(doc_a, history, scatter, null, null, 77777)
	var res_b := AuthoringSeedRemix.remix(doc_b, null, null, null, null, 77777)
	assert_true(bool(res_a.get("ok", false)), "Remix Seed succeeds: %s" % res_a.get("error", ""))
	assert_true(bool(res_b.get("ok", false)))
	assert_eq(doc_a.map_seed, 77777)
	assert_eq(doc_a.scatter, doc_b.scatter, "same remixed seed yields deterministic scatter")
	assert_eq(doc_a.heights, doc_b.heights, "same remixed seed yields deterministic heights")
	assert_gt(MapDocument.row_count(doc_a.scatter), 0, "regenerated scatter has instances")
	assert_eq(
		MapDocument.row_count(scatter.rows_by_asset()),
		MapDocument.row_count(doc_a.scatter),
		"live AuthoredScatter updated in place"
	)

	# Sculpted & built layers preserved cleanly
	assert_eq((doc_a.terra as TerraDoc).prims.size(), orig_prims_count, "TerraDoc prims preserved")
	assert_eq(doc_a.props, orig_props, "hand-placed props preserved")
	assert_eq(doc_a.walls.size(), orig_walls, "walls preserved")
	assert_eq(doc_a.biome_density, orig_biomes, "painted biome masks preserved")

	# Different seed produces different scatter
	var remixed_77777 := doc_a.scatter.duplicate(true)
	var res_diff := AuthoringSeedRemix.remix(doc_a, history, scatter, null, null, 88888)
	assert_true(bool(res_diff.get("ok", false)))
	assert_eq(doc_a.map_seed, 88888)
	assert_ne(doc_a.scatter, remixed_77777, "different seed yields new scatter layout")

	# Undo & Redo round-trip!
	assert_eq(history.undo_count(), 2)
	assert_eq(history.next_undo_label(), "Remix seed")
	history.undo()
	assert_eq(doc_a.map_seed, 77777, "first undo restores seed 77777")
	assert_eq(doc_a.scatter, remixed_77777, "first undo restores exact scatter rows")
	history.undo()
	assert_eq(doc_a.map_seed, orig_seed, "second undo restores original seed")
	history.redo()
	assert_eq(doc_a.map_seed, 77777, "redo restores seed 77777")
	assert_eq(doc_a.scatter, remixed_77777)
	history.redo()
	assert_eq(doc_a.map_seed, 88888, "second redo restores seed 88888")
	await wait_process_frames(2)


# ============================================================================
# 5. Review Regression Tests (Rework Round 1)
# ============================================================================


func test_scale_then_immediate_cross_cell_move_undo_leaves_one_prop() -> void:
	var map_root := Node3D.new()
	map_root.name = "LevelMap"
	add_child_autofree(map_root)
	var props := AuthoredScatter.create()
	props.name = MapSourceLoader.PROPS_NODE
	props.budget = 1_000_000_000
	props.grow_seconds = 0.0
	map_root.add_child(props)
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var history := AuthoringHistory.new()
	var editor := AuthoringEditor.create(doc, map_root, history)

	var rule := editor.species_rule(BIOME, "boulder")
	editor.place_prop(rule, Vector3(8.5, 0.0, 2.0), Vector3.UP)
	editor.commit_prop_edit()
	assert_eq(MapDocument.row_count(props.rows_by_asset()), 1)

	var brush_mode := PlaceBrush.new()
	var brush := BrushTool.new()
	add_child_autofree(brush)
	brush.editor = editor
	brush.hit = Vector3(8.5, 0.0, 2.0)
	brush.hit_normal = Vector3.UP
	brush.pointer = Vector2(100.0, 100.0)
	brush.press_position = Vector2(100.0, 100.0)
	brush_mode.frame(brush)

	# Shift+Scroll resize (still uncommitted — before SCALE_COMMIT_SECONDS) then immediate drag
	# across the x = 10.0 m cell boundary.
	brush_mode.step(brush, 2)
	var scaled_size: float = (editor.prop_at(Vector3(8.5, 0.0, 2.0)).row as PackedFloat32Array)[7]
	assert_gt(scaled_size, 1.0, "prop resized before drag")

	brush_mode.press(brush)
	brush.pointer = Vector2(140.0, 100.0)
	brush.hit = Vector3(12.5, 0.0, 2.0)
	brush_mode.frame(brush)
	# Mid-drag Shift+Scroll must be ignored so scale and move never interleave.
	brush_mode.step(brush, 3)
	brush_mode.end(brush)

	assert_eq(MapDocument.row_count(props.rows_by_asset()), 1, "still 1 prop after drag")
	assert_almost_eq(
		(editor.prop_at(Vector3(12.5, 0.0, 2.0)).row as PackedFloat32Array)[7],
		scaled_size,
		0.001,
		"mid-drag step ignored"
	)

	# Undo Move -> 1 prop (NOT 2!) restored in original cell at scaled size.
	assert_eq(history.next_undo_label(), "Move")
	history.undo()
	assert_eq(
		MapDocument.row_count(props.rows_by_asset()),
		1,
		"undoing move after uncommitted scale leaves 1 prop, never duplicates"
	)
	assert_false(editor.prop_at(Vector3(8.5, 0.0, 2.0)).is_empty(), "back in old cell")
	assert_true(editor.prop_at(Vector3(12.5, 0.0, 2.0)).is_empty(), "cleared from new cell")
	assert_almost_eq(
		(editor.prop_at(Vector3(8.5, 0.0, 2.0)).row as PackedFloat32Array)[7],
		scaled_size,
		0.001,
		"keeps scaled size after undoing Move"
	)

	# Undo Scale -> restores original scale 1.0 cleanly.
	assert_eq(history.next_undo_label(), "Scale")
	history.undo()
	assert_eq(MapDocument.row_count(props.rows_by_asset()), 1)
	assert_almost_eq(
		(editor.prop_at(Vector3(8.5, 0.0, 2.0)).row as PackedFloat32Array)[7], 1.0, 0.001
	)
	UIManager.clear_tool_hints()
	await wait_process_frames(2)


func test_coalescing_never_merges_across_intervening_edit_and_undo() -> void:
	var ctrl := AuthoringController.new()
	add_child_autofree(ctrl)
	ctrl.level = AuthoringController.new_level()
	ctrl.offer = MapOffer.of_look({})
	ctrl.session = AuthoringSession.new()
	var world: Node3D = autofree(Node3D.new())
	ctrl._environment.apply_level_environment(ctrl.level, world)

	# Sun1 -> intervening terrain stroke -> Ctrl+Z (undoes stroke) -> Sun2 within 800 ms window.
	ctrl._meta_history.apply_sun(DefaultSun.settings_for_time(9.0), 1000)
	var stroke_state := [0]
	ctrl.history.record(
		{
			"label": "Raise",
			"undo": func() -> void: stroke_state[0] = 0,
			"redo": func() -> void: stroke_state[0] = 1,
		}
	)
	stroke_state[0] = 1
	assert_eq(ctrl.history.undo_count(), 2)

	ctrl.history.undo()  # undoes Raise; Sun1 is back on top of _undo
	assert_eq(stroke_state[0], 0)
	assert_eq(ctrl.history.undo_count(), 1)

	# Sun2 arrives only 100 ms after Sun1, but Sun1 was sealed by both record() and undo().
	ctrl._meta_history.apply_sun(DefaultSun.settings_for_time(17.0), 1100)
	assert_eq(
		ctrl.history.undo_count(),
		2,
		"Sun2 after undoing an intervening edit creates a new undo entry without swallowing Sun1"
	)
	ctrl.history.undo()
	assert_almost_eq(
		ctrl.level.visual_settings.sun.time_of_day, 9.0, 0.01, "undoing Sun2 restores Sun1"
	)
	ctrl.history.undo()
	assert_almost_eq(
		ctrl.level.visual_settings.sun.time_of_day,
		DefaultSun.DEFAULT_TIME_OF_DAY,
		0.01,
		"undoing Sun1 restores original time"
	)
	ctrl._environment.clear()


func test_remix_seed_preserves_and_restores_lakeshore_water_dressing() -> void:
	var doc := NewMap.create(
		100, BIOME, 42, PaletteLibrary.DEFAULT_ROOT, StartingLandform.LAKESHORE
	)
	if doc.terra == null:
		var terra := TerraDoc.new()
		doc.terra = terra
	if doc.water_bodies.is_empty():
		var pond := WaterBody.new()
		pond.id = 1
		pond.level = -0.2
		doc.water_bodies.append(pond)
	WaterDressing.refresh(doc)
	assert_gt(doc.water_dressing.size(), 0, "lakeshore map has non-empty water_dressing")

	var map_root := Node3D.new()
	add_child_autofree(map_root)
	var terrain := AuthoredTerrain.create(doc)
	map_root.add_child(terrain)
	var scatter := AuthoredScatter.create()
	scatter.grow_seconds = 0.0
	map_root.add_child(scatter)
	scatter.attach_document(doc)

	var before_dressing := doc.water_dressing.duplicate()
	var history := AuthoringHistory.new()
	var res := AuthoringSeedRemix.remix(doc, history, scatter, terrain, null, 54321)
	assert_true(bool(res.get("ok", false)), "Remix Seed succeeds on lakeshore map")
	assert_false(terrain.water_dressing_pending(), "terrain refreshed water_dressing on remix")

	var remixed_dressing := doc.water_dressing.duplicate()
	# Mutate doc.water_dressing to verify Undo truly restores the captured snapshot bytes!
	doc.water_dressing = PackedByteArray()
	history.undo()
	assert_eq(doc.water_dressing, before_dressing, "undo restores exact water_dressing bytes")
	assert_false(terrain.water_dressing_pending(), "terrain refreshed water_dressing on undo")

	history.redo()
	assert_eq(doc.water_dressing, remixed_dressing, "redo restores remixed water_dressing bytes")
	assert_false(terrain.water_dressing_pending(), "terrain refreshed water_dressing on redo")
	await wait_process_frames(2)


func test_enclosed_map_hides_and_blocks_outdoor_place_favorites_and_recents() -> void:
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	panel.size = Vector2(1371.0, 771.0)
	add_child_autofree(panel)
	await wait_process_frames(2)

	var outdoor_item := BIOME + "|oak"
	var enclosed_biomes := NewMapDialog.enclosed_biomes(panel.palette_root)
	assert_gt(enclosed_biomes.size(), 0)
	var dungeon_id := String(enclosed_biomes[0]["id"])
	var enclosed_species := AuthoringPanel.place_species(dungeon_id, panel.palette_root)
	assert_gt(enclosed_species.size(), 0)
	var enclosed_item := dungeon_id + "|" + String(enclosed_species[0]["key"])

	panel.place_filter.toggle_favorite(outdoor_item)
	panel.place_filter.record_recent(outdoor_item)
	panel.place_filter.toggle_favorite(enclosed_item)
	panel.place_filter.record_recent(enclosed_item)

	# Switch Place pane to an enclosed map offer.
	panel.offer_place(dungeon_id, true)
	var chip_names: Array[String] = []
	for child in panel.place_filter.recent_flow.get_children():
		chip_names.append(String(child.name))
	assert_false(
		chip_names.has(("Recent_" + outdoor_item).validate_node_name()),
		"outdoor recent/favorite chip hidden on enclosed map"
	)
	assert_true(
		chip_names.has(("Recent_" + enclosed_item).validate_node_name()),
		"enclosed recent/favorite chip stays visible"
	)

	watch_signals(panel)
	panel.pick_place_item(outdoor_item)
	assert_signal_not_emitted(panel, "place_selected", "outdoor item blocked on enclosed map")
	panel.pick_place_item(enclosed_item)
	assert_signal_emitted(panel, "place_selected", "enclosed item still selectable")
	panel.end_session()
	await wait_process_frames(2)


func test_parse_seed_rejects_signed_and_overflow_inputs_without_errors() -> void:
	assert_eq(NewMapSpec.parse_seed(""), -1)
	assert_eq(NewMapSpec.parse_seed("   "), -1)
	assert_eq(NewMapSpec.parse_seed("0"), 0)
	assert_eq(NewMapSpec.parse_seed("2147483647"), 2147483647)
	assert_eq(NewMapSpec.parse_seed("2147483648"), -2, "above 31-bit max rejected")
	assert_eq(NewMapSpec.parse_seed("-0"), -2, "signed -0 rejected")
	assert_eq(NewMapSpec.parse_seed("+42"), -2, "signed +42 rejected")
	assert_eq(NewMapSpec.parse_seed("-3"), -2, "negative rejected")
	assert_eq(
		NewMapSpec.parse_seed("99999999999999999999999"),
		-2,
		"huge numeric string rejected without C++ int64 overflow error"
	)


func test_token_add_trims_whitespace_name_and_write_placements_prunes_removed() -> void:
	var game_map := _make_game_map()
	var history := AuthoringHistory.new()
	var staging := AuthoringTokens.new(game_map, history)
	staging.token_factory = _make_synthetic_token
	var level := AuthoringController.new_level()
	# Pre-existing unspawned placement (e.g. missing remote asset) should be preserved by save.
	var unspawned := TokenPlacement.new()
	unspawned.placement_id = "unspawned_remote"
	unspawned.token_name = "Remote Dragon"
	level.add_token_placement(unspawned)
	staging.bind_level(level)

	var blank_id := staging.add_token("beasts", "cow", "default", Vector3.ZERO, "   ", 20)
	assert_ne(blank_id, "")
	assert_eq(
		(staging.tokens[blank_id] as BoardToken).token_name,
		AssetManager.get_asset_display_name("beasts", "cow"),
		"whitespace-only token_name falls back to display name"
	)
	var trimmed_id := staging.add_token("beasts", "cow", "default", Vector3(2, 0, 0), "  Orc  ", 25)
	assert_eq((staging.tokens[trimmed_id] as BoardToken).token_name, "Orc", "trims edges")

	# Take a separate LevelData snapshot before removing `trimmed_id`, then remove and verify
	# write_placements() prunes `trimmed_id` while keeping `unspawned_remote`!
	var copy_level := LevelData.from_dict(level.to_dict())
	assert_not_null(copy_level.get_token_placement(trimmed_id))
	assert_true(staging.remove_token(trimmed_id))
	staging.write_placements(copy_level)
	assert_null(copy_level.get_token_placement(trimmed_id), "removed token pruned on write")
	assert_not_null(copy_level.get_token_placement(blank_id), "live token preserved")
	assert_not_null(copy_level.get_token_placement("unspawned_remote"), "unspawned preserved")

	staging.clear()
	await wait_process_frames(2)
