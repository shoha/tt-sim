extends GutTest

## WaterPane (Painted mode): Motion tile presets plus the five live Painted water uniforms
## (wave_speed, foam_strength, flow_strength, foam_edge_sensitivity, disturbance_ripple_radius).
## Dead Classic Look/Color/Clarity/refraction controls are removed.


func _pane() -> WaterPane:
	var pane := WaterPane.new()
	add_child_autofree(pane)
	return pane


func _state() -> LevelVisualState:
	var state := LevelVisualState.new()
	state.water = WaterSettings.from_style("realistic")
	return state


func test_round_trip_every_field() -> void:
	var pane := _pane()
	var state := _state()
	state.water.wave_speed = 1.75
	state.water.foam_edge_sensitivity = 2.4
	pane.load_state(state)
	var out := LevelVisualState.new()
	pane.write_state(out)
	assert_eq(out.water.to_dict(), state.water.to_dict())
	out.water.wave_speed = 9.0
	assert_ne(pane._water.wave_speed, 9.0, "write_state hands out a copy")


func test_load_selects_matching_motion_tile_and_hides_custom() -> void:
	var pane := _pane()
	pane.load_state(_state())
	assert_eq(pane._motion_tiles.selected, &"gentle")
	assert_false(pane._motion_tiles._tiles[&"custom"].visible)


func test_dead_classic_look_color_and_clarity_controls_are_removed() -> void:
	var pane := _pane()
	assert_false(pane.get("_look_tiles") != null, "Classic Look tiles removed")
	assert_false(pane.get("_palette_tiles") != null, "Classic Color palette tiles removed")
	assert_false(pane.get("_clarity_row") != null, "Classic Clarity slider removed")
	assert_eq(
		pane._rows.keys(),
		[
			"wave_speed",
			"foam_strength",
			"flow_strength",
			"foam_edge_sensitivity",
			"disturbance_ripple_radius",
		]
	)


func test_motion_row_edit_flips_motion_to_custom() -> void:
	var pane := _pane()
	pane.load_state(_state())
	watch_signals(pane)
	pane._on_row_changed(2.0, "wave_speed")
	assert_almost_eq(pane._water.wave_speed, 2.0, 0.001)
	assert_eq(pane._motion_tiles.selected, &"custom")
	assert_true(pane._motion_tiles._tiles[&"custom"].visible)
	var emitted: Array = get_signal_parameters(pane, "water_changed")
	assert_almost_eq(float(emitted[0]["wave_speed"]), 2.0, 0.001)
	assert_signal_emitted(pane, "changed")


func test_motion_tile_applies_preset_and_hides_custom() -> void:
	var pane := _pane()
	pane.load_state(_state())
	pane._on_row_changed(2.0, "wave_speed")
	assert_eq(pane._motion_tiles.selected, &"custom")
	watch_signals(pane)
	pane._on_motion_selected(&"rough")
	assert_eq(pane._motion_tiles.selected, &"rough")
	assert_false(pane._motion_tiles._tiles[&"custom"].visible)
	assert_almost_eq(pane._rows["wave_speed"].value, 1.4, 0.001)
	assert_almost_eq(pane._rows["flow_strength"].value, 1.4, 0.001)
	assert_signal_emitted(pane, "water_changed")
	assert_signal_emitted(pane, "changed")


func test_selecting_custom_is_not_an_edit() -> void:
	var pane := _pane()
	pane.load_state(_state())
	watch_signals(pane)
	pane._on_motion_selected(&"custom")
	assert_signal_not_emitted(pane, "water_changed")
	assert_signal_not_emitted(pane, "changed")


func test_load_state_emits_nothing() -> void:
	var pane := _pane()
	watch_signals(pane)
	pane.load_state(_state())
	assert_signal_not_emitted(pane, "changed")
	assert_signal_not_emitted(pane, "water_changed")


func test_detail_rows_and_defaults_button_work() -> void:
	var pane := _pane()
	pane.load_state(LevelVisualState.new())
	assert_true(pane._clear_button.disabled, "Defaults disabled at default water")
	pane._on_row_changed(2.5, "foam_edge_sensitivity")
	assert_false(pane._clear_button.disabled, "Defaults enabled once edited")
	assert_almost_eq(pane._water.foam_edge_sensitivity, 2.5, 0.001)
	pane._on_defaults_pressed()
	assert_true(pane._clear_button.disabled)
	assert_almost_eq(
		pane._water.foam_edge_sensitivity, WaterSettings.default().foam_edge_sensitivity, 0.001
	)


func test_current_row_belongs_to_motion() -> void:
	var pane := _pane()
	pane.load_state(_state())
	assert_true(pane._rows.has("flow_strength"), "Current row exists")
	pane._on_motion_selected(&"rough")
	assert_almost_eq(pane._rows["flow_strength"].value, 1.4, 0.001)
	pane._on_row_changed(0.5, "flow_strength")
	assert_almost_eq(pane._water.flow_strength, 0.5, 0.001)
	assert_eq(pane._motion_tiles.selected, &"custom")
