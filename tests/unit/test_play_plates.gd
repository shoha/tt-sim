extends GutTest

## The play HUD's plates (PlayPlatesModel, PlayPlates): tokens grouped by owner
## through the CONTROL grants, Unowned last, your own plate first and open, the cap with "and N
## more", a player never sees a hidden token, seat colors stable across a rejoin, and the column
## fitting six players and a GM with 20 tokens on the 1280x720 logical canvas.


func _token(token_name: String, id: String, shown := true) -> BoardToken:
	var token := BoardToken.new()
	token.token_name = token_name
	token.network_id = id
	token.is_visible_to_players = shown
	# Not in the tree: a BoardToken asks for its factory once it enters one.
	autofree(token)
	return token


func _players(count: int, you_at: int = 0) -> Array[Dictionary]:
	var names := ["Hana", "Oskar", "Mira", "Tomas", "Lin", "Bartholomew Longname", "Ada", "Kit"]
	var out: Array[Dictionary] = []
	for i in count:
		out.append({"id": "s%d" % i, "name": names[i], "gm": i == 0, "you": i == you_at})
	return out


func test_tokens_group_by_owner_with_unowned_last() -> void:
	var tokens := [_token("Eevee", "a"), _token("Pikachu", "b"), _token("Goblin", "c")]
	var rows := TokenRosterModel.rows(tokens, true, Callable())
	var owners := {"a": ["s0"], "b": ["s1"], "c": []}
	var plates := PlayPlatesModel.plates(rows, _players(3), owners, ["s0", "s1", "s2"])
	var ids: Array = plates.map(func(p: Dictionary) -> String: return p.id)
	assert_eq(ids, ["s0", "s1", "s2", PlayPlatesModel.UNOWNED], "you first, Unowned last")
	assert_eq(plates[0].rows.size(), 1)
	assert_eq(plates[0].rows[0]["name"], "Eevee")
	assert_eq(plates[1].rows[0]["name"], "Pikachu")
	assert_eq(plates[2].rows.size(), 0, "a player with nothing still has a plate")
	assert_eq(plates[3].name, PlayWords.say(&"unowned"))
	assert_eq(plates[3].rows[0]["name"], "Goblin")
	assert_eq(plates[3].seat, -1, "Unowned wears no seat color")
	assert_eq(plates[0].role, PlayWords.say(&"host_you"))
	assert_eq(plates[1].role, "")


func test_your_plate_comes_first_for_a_player() -> void:
	var rows := TokenRosterModel.rows([_token("Eevee", "a")], false, Callable())
	var plates := PlayPlatesModel.plates(rows, _players(3, 2), {"a": ["s2"]}, ["s0", "s1", "s2"])
	assert_eq(plates[0].id, "s2")
	assert_eq(plates[0].role, PlayWords.say(&"you"))
	assert_eq(plates[1].role, PlayWords.say(&"host"))
	assert_eq(plates.size(), 3, "no Unowned plate when every token has an owner")


func test_a_token_two_players_control_sits_on_both_plates() -> void:
	var rows := TokenRosterModel.rows([_token("Horse", "h")], true, Callable())
	var plates := PlayPlatesModel.plates(rows, _players(2), {"h": ["s0", "s1"]}, ["s0", "s1"])
	assert_eq(plates[0].rows.size(), 1)
	assert_eq(plates[1].rows.size(), 1)


func test_a_player_never_sees_a_hidden_token() -> void:
	var tokens := [_token("Spy", "x", false), _token("Eevee", "a")]
	var as_player := TokenRosterModel.rows(tokens, false, Callable())
	var plates := PlayPlatesModel.plates(as_player, _players(2, 1), {}, ["s0", "s1"])
	var listed := 0
	for plate in plates:
		for row: Dictionary in plate.rows:
			assert_ne(row["name"], "Spy", "hidden from a player on any plate")
			listed += 1
	assert_eq(listed, 1)
	var as_gm := TokenRosterModel.rows(tokens, true, Callable())
	var gm_plates := PlayPlatesModel.plates(as_gm, _players(2), {}, ["s0", "s1"])
	var unowned: Dictionary = gm_plates[-1]
	assert_eq(unowned.rows.size(), 2, "the GM sees it")
	assert_true(unowned.rows.any(func(r: Dictionary) -> bool: return r["hidden"]), "marked")


func test_seat_colors_stay_across_a_rejoin() -> void:
	# The session keeps a player who left (peer 0) in its list, so the order is unchanged.
	var order := ["s0", "s1", "s2"]
	var before := PlayPlatesModel.plates([] as Array[Dictionary], _players(3), {}, order)
	var left := _players(3)
	left.remove_at(1)
	var while_away := PlayPlatesModel.plates([] as Array[Dictionary], left, {}, order)
	var after := PlayPlatesModel.plates([] as Array[Dictionary], _players(3), {}, order)
	assert_eq(before[1].seat, 1)
	assert_eq(while_away[1].id, "s2")
	assert_eq(while_away[1].seat, 2, "Mira keeps her seat while Oskar is away")
	assert_eq(after[1].seat, before[1].seat, "Oskar's seat, and color, come back with him")
	assert_eq(SeatColors.of(after[1].seat), SeatColors.of(before[1].seat))


func test_solo_is_one_plate_with_every_token() -> void:
	var rows := TokenRosterModel.rows([_token("A", "a"), _token("B", "b")], true, Callable())
	var plates := PlayPlatesModel.plates(rows, [] as Array[Dictionary], {}, [], true, "Hana")
	assert_eq(plates.size(), 1)
	assert_eq(plates[0].rows.size(), 2)
	assert_true(plates[0].you)


func test_time_words_name_the_part_of_day_and_the_weather() -> void:
	assert_eq(PlayWords.time_words(15.0, 0.0, 0.0, 0.0, 0.0), "Afternoon", "no clear sky claimed")
	assert_eq(PlayWords.time_words(6.0, 0.6, 0.0, 0.0, 0.0), "Dawn, rain")
	assert_eq(PlayWords.time_words(23.0, 0.0, 0.5, 0.0, 0.0), "Night, snow")
	assert_eq(PlayWords.fmt(&"set_by", ["Hana"]), "Set by Hana")


## Six players and a GM with 20 tokens on the 1280x720 logical canvas (914x514 virtual at Auto
## 1.40): every plate one width, the GM's capped with "and N more", the column held above the
## bottom pebbles (it scrolls past them).
func test_six_players_and_a_gm_with_20_tokens_fit_720() -> void:
	var tokens: Array = []
	var owners := {}
	for i in 20:
		tokens.append(_token("Goblin", "g%d" % i))
		owners["g%d" % i] = ["s0"]
	for i in range(1, 6):
		tokens.append(_token("Hero %d" % i, "p%d" % i))
		owners["p%d" % i] = ["s%d" % i]
	var party := {"players": _players(6), "order": ["s0", "s1", "s2", "s3", "s4", "s5"]}
	party["owners"] = owners
	party["solo"] = false
	var canvas := Control.new()
	canvas.size = Vector2(914, 514)
	canvas.theme = ThemeColors.glass_theme()
	add_child_autofree(canvas)
	var hud := PlayHud.new()
	canvas.add_child(hud)
	var source := func() -> Array: return tokens
	var gm := func() -> bool: return true
	hud.plates.setup(source, gm, func() -> Dictionary: return party)
	hud.plates.refresh()
	await wait_physics_frames(3)
	var plate_nodes := hud.plates.plate_nodes()
	assert_eq(plate_nodes.size(), 6, "six players, no Unowned")
	for plate in plate_nodes:
		assert_almost_eq(plate.size.x, Plate.WIDTH, 0.5, "every plate one width")
	assert_true(plate_nodes[0].open, "your own plate is open")
	assert_gt(plate_nodes[0].more_count(), 0, "the GM's 20 tokens cap with and N more")
	assert_false(plate_nodes[1].open, "the others are closed")
	var column := hud.plates.get_global_rect()
	assert_lte(
		column.end.y, hud.measure_pebble.get_global_rect().position.y, "above the bottom row"
	)
	assert_gte(column.position.y, hud.name_pebble.get_global_rect().end.y, "under the name pebble")


## The GM's twenty tokens opened whole ("and N more"): the list scrolls inside a capped plate, and
## that plate and every closed plate under it stay whole above the bottom row (G9, UI_TASTE.md).
func test_the_gm_plate_opened_whole_scrolls_and_the_closed_plates_stay_in_view() -> void:
	var hud := await _gm_with_20_tokens()
	var plate_nodes := hud.plates.plate_nodes()
	(plate_nodes[0].find_child("MoreButton", true, false) as Button).pressed.emit()
	await wait_physics_frames(6)
	plate_nodes = hud.plates.plate_nodes()
	assert_true(plate_nodes[0].show_all, "the whole list is open")
	assert_true(plate_nodes[0].list_capped(), "it scrolls inside the plate")
	var floor_y := hud.measure_pebble.get_global_rect().position.y
	for plate in plate_nodes:
		assert_lte(plate.get_global_rect().end.y, floor_y + 0.5, "%s whole on show" % plate.name)
	var outer := hud.plates.get_v_scroll_bar()
	assert_lte(outer.max_value - outer.page, 0.5, "the column itself does not scroll")


## A token row's face disc is FACE wide (about 28 px at 720) and the row reserves all of it.
func test_a_token_row_reserves_the_whole_face() -> void:
	var hud := await _gm_with_20_tokens()
	var row := hud.plates.plate_nodes()[0].find_child("Token0", true, false) as Button
	assert_eq(PlayPlates.FACE, 30.0, "the mock's face")
	assert_eq(float(row.icon.get_width()), PlayPlates.FACE, "the row's room for it")
	assert_gte(float(row.get_theme_constant(&"icon_max_width")), PlayPlates.FACE, "never cut down")


## The compass is one pebble disc whose vermilion needle turns with the view; a click on the
## disc opens the turn and tilt card under it and the disc stays put. Tooltips never mention the
## removed "N" letter and omit street-view (V) text when street_allowed is false.
func test_the_play_compass_is_one_disc_that_turns_with_the_view() -> void:
	var hud := await _gm_with_20_tokens()
	var compass := CameraCompass.new()
	hud.get_parent().add_child(compass)
	await wait_physics_frames(3)
	compass.on_drawers_moved()
	var disc := (CameraCompass.FOLD_RADIUS + 4.0) * 2.0
	assert_eq(compass.size, Vector2(disc, disc), "the disc alone")
	assert_eq(compass.button_at(compass.size * 0.5 + Vector2(-46, 60)), 0, "no buttons closed")
	var disc_tip := compass._get_tooltip(compass._dial_center())
	assert_false(disc_tip.contains("toward the N"), "stale N reference removed")
	assert_string_contains(disc_tip, "red point")
	for yaw in [0.0, 90.0, 225.0]:
		compass.set_yaw(yaw)
		assert_almost_eq(compass.needle_angle(), CameraRig.north_angle(yaw), 0.0001, "turns")
	assert_ne(
		CameraRig.north_angle(0.0), CameraRig.north_angle(90.0), "a turned view turns the needle"
	)
	var right := compass.position.x + compass.size.x
	compass.toggle_card()
	assert_true(compass.is_card_open(), "the card is out")
	assert_eq(compass.size.x, CameraCompass.FOLD_WIDTH, "as wide as the tilt row")
	assert_almost_eq(compass.position.x + compass.size.x, right, 0.5, "the disc stays put")
	var turn_y := (CameraCompass.FOLD_RADIUS + 4.0) * 2.0 + CameraCompass.FOLD_GAP
	turn_y += CameraCompass.FOLD_PAD + CameraCompass.BUTTON_RADIUS
	var left_button := Vector2(compass.size.x * 0.5 - CameraCompass.TILT_REACH, turn_y)
	assert_eq(compass.button_at(left_button), -1, "the turn left button in the card")
	var flatter_pt := Vector2(
		compass.size.x * 0.5 - CameraCompass.TILT_REACH, compass._tilt_row_y()
	)
	var steeper_pt := Vector2(
		compass.size.x * 0.5 + CameraCompass.TILT_REACH, compass._tilt_row_y()
	)
	assert_string_contains(compass._get_tooltip(flatter_pt), "(V)", "play mentions street view")
	assert_string_contains(compass._get_tooltip(steeper_pt), "(V)", "play mentions street view")
	compass.street_allowed = false
	assert_false(compass._get_tooltip(flatter_pt).contains("(V)"), "authoring omits street view")
	assert_false(compass._get_tooltip(steeper_pt).contains("(V)"), "authoring omits street view")
	compass.toggle_card()
	assert_false(compass.is_card_open(), "and closes again")


func _gm_with_20_tokens() -> PlayHud:
	var tokens: Array = []
	var owners := {}
	for i in 20:
		tokens.append(_token("Goblin", "g%d" % i))
		owners["g%d" % i] = ["s0"]
	for i in range(1, 6):
		tokens.append(_token("Hero %d" % i, "p%d" % i))
		owners["p%d" % i] = ["s%d" % i]
	var party := {"players": _players(6), "order": ["s0", "s1", "s2", "s3", "s4", "s5"]}
	party["owners"] = owners
	party["solo"] = false
	var canvas := Control.new()
	canvas.size = Vector2(914, 514)
	canvas.theme = ThemeColors.glass_theme()
	add_child_autofree(canvas)
	var hud := PlayHud.new()
	canvas.add_child(hud)
	var source := func() -> Array: return tokens
	var gm := func() -> bool: return true
	hud.plates.setup(source, gm, func() -> Dictionary: return party)
	hud.plates.refresh()
	await wait_physics_frames(3)
	return hud
