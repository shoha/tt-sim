extends GutTest

## The room card over a table (RoomDrawer, the plates' width) holds everything it shows inside
## its own rect, and the closed card shows nothing. Round 8 found the play form's code row (a
## Steam code's chip, Copy and Invite: 288 canvas units in a 180 column) stretching the panel's
## anchored layout past the card, so Add a map, the shelf names and the move ran past its right
## edge, and the closed card, parked one card's width left of the canvas, showed them at the
## canvas's left edge with a focus ring. Each case opens the card in a SubViewport of the canvas.

## The canvas of 720p at Auto (1.40), and 1080p.
const CANVASES: Array[Vector2i] = [Vector2i(1371, 771), Vector2i(1920, 1080)]
## Layout rounding.
const SLACK_PX := 0.5
## Longer than the card's slide.
const SLIDE_S := 0.6
## A Steam lobby code at full length.
const STEAM_ID := 109775244321098765

var _host: SubViewport


func before_each() -> void:
	_host = SubViewport.new()
	_host.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child_autofree(_host)


## Open, at 720 and at 1080, hosted (a full Steam code) and the GM with a long map name selected
## (the move then names it): every control that shows lies inside the card.
func test_every_child_lies_inside_the_open_card() -> void:
	for canvas in CANVASES:
		_host.size = canvas
		var drawer := _room_card()
		drawer.panel.show_session(_session("mill"), "enet-1", true)
		drawer.panel.set_code(LobbyCode.encode(STEAM_ID))
		drawer.panel.select("hollow")
		drawer.show_save(true, true)
		drawer.open()
		await wait_seconds(SLIDE_S)
		var card := drawer._panel.get_global_rect()
		assert_almost_eq(card.size.x, RoomDrawer.WIDTH, SLACK_PX, "%s: the card's width" % canvas)
		assert_true(drawer.panel.action_button.is_visible_in_tree(), "%s: the move shows" % canvas)
		assert_true(drawer.panel.code_label.is_visible_in_tree(), "%s: the code shows" % canvas)
		var shown := _shown_controls(drawer._panel)
		assert_gt(shown.size(), 10, "%s: the card's controls are walked" % canvas)
		for control in shown:
			var rect := control.get_global_rect()
			var where := "%s: %s %s" % [canvas, drawer._panel.get_path_to(control), rect]
			assert_true(card.grow(SLACK_PX).encloses(rect), "%s inside the card %s" % [where, card])
		drawer.get_parent().free()


## Closed, the card draws nothing and takes no focus or clicks: it hides once its close finishes
## and shows again as it opens.
func test_the_closed_card_hides_and_lets_go_of_focus() -> void:
	_host.size = CANVASES[0]
	var drawer := _room_card()
	drawer.panel.show_session(_session("mill"), "enet-1", true)
	drawer.panel.select("hollow")
	assert_false(drawer._panel.visible, "hidden before it first opens")
	drawer.open()
	assert_true(drawer._panel.visible, "shown as it opens")
	await wait_seconds(SLIDE_S)
	drawer.panel.action_button.grab_focus()
	drawer.close()
	await wait_seconds(SLIDE_S)
	assert_false(drawer._panel.visible, "hidden once closed")
	var focus := _host.gui_get_focus_owner()
	assert_true(focus == null or not drawer._panel.is_ancestor_of(focus), "and holds no focus")
	drawer.open()
	assert_true(drawer._panel.visible, "shown again as it opens")


func _room_card() -> RoomDrawer:
	var layer := CanvasLayer.new()
	_host.add_child(layer)
	var drawer := RoomDrawer.new()
	drawer.connect_network = false
	drawer.theme = ThemeColors.glass_theme()
	drawer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(drawer)
	return drawer


## Every control under `root` that shows and has a size.
func _shown_controls(root: Node) -> Array[Control]:
	var found: Array[Control] = []
	for child in root.get_children():
		var control := child as Control
		if control == null or not control.is_visible_in_tree():
			continue
		if control.size.x > 0.0 and control.size.y > 0.0:
			found.append(control)
		found.append_array(_shown_controls(control))
	return found


## A session at table `table`: four players and three maps, one with a long name.
func _session(table: String) -> Dictionary:
	var shelf := []
	var specs := [
		["hollow", "Mossy Hollow, the long way round past the mill"],
		["mill", "Old Mill"],
		["fen", "Fen Crossing"],
	]
	for spec in specs:
		shelf.append({"folder": spec[0], "map_path": "", "hashes": {}, "name": spec[1]})
	var players := {}
	var names := ["Marigold", "Ranger", "Starling", "Wren"]
	for i in names.size():
		players["enet-%d" % (i + 1)] = {"name": names[i], "peer_id": i + 1}
	return {
		"open": false,
		"table": table,
		"shelf": shelf,
		"players": players,
		"holdings": {"enet-1": ["hollow", "mill", "fen"], "enet-2": ["hollow"]},
	}
