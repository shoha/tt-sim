extends RefCounted

## Render-job probe (`call` op): registers the map-building chrome's parts with ui_contrast.gd, so
## its `measure` reads them off the window (UI mix card 4, ui-mix-build round 2: the probe found no
## parts on the building screen in round 1). `action`:
## - `register`: forget every entry, then register what map building shows now: each rail disc's
##   rim (or the picked disc's ink against the parchment), each disc's glyph, each word under a
##   disc, each key chip's letter, the slider tracks of the shown pane, the action pebbles' words
##   and rims over the board, and the name pebble's words. Run it after a tool is picked and before
##   ui_contrast.gd's `measure`.

const Contrast := preload("res://tools/render_jobs/probes/ui_contrast.gd")


static func run(base: Node, step: Dictionary) -> String:
	if String(step.get("action", "register")) != "register":
		return "unknown action %s" % step.get("action", "")
	Contrast.entries.clear()
	var ctrl: Node = base.get("_authoring_controller")
	if ctrl == null or ctrl.get("panel") == null:
		return "build_contrast: no authoring panel"
	var panel: AuthoringPanel = ctrl.get("panel")
	var count := _rail(panel) + _tracks(panel) + _pebbles(panel) + _card_words(panel)
	return "build_contrast: %d parts registered" % count


## The card's words (ui-mix-build r4, ruling 8): the title, the tab words, section captions,
## Small / Large, the lead and captions, the tiles' names, each against its own ground (its rect's
## median), and the picked swatch's ink ring against the card (held to 4.5:1). A word under the
## more-below band is written as `faded` (info): it fades on purpose; one above the band is judged.
static func _card_words(panel: AuthoringPanel) -> int:
	var count := 0
	var band := Rect2()
	for node in panel.find_children("*", "MoreBelowFade", true, false):
		var fade := node as Control
		if fade.is_visible_in_tree() and fade.modulate.a > 0.5:
			band = fade.get_global_rect()
	for node in panel._panel.find_children("*", "Control", true, false):
		var control := node as Control
		if not control.is_visible_in_tree() or control is LineEdit:
			continue
		var words: Callable
		if control is Label and (control as Label).text.strip_edges() != "":
			words = control.get_global_rect
		elif control is Button and (control as Button).text.strip_edges() != "":
			words = _button_words.bind(control)
		else:
			continue
		var rect: Rect2 = words.call()
		var under := band.has_area() and rect.end.y > band.position.y + 2.0
		var text := (control.get("text") as String).replace("\n", " ").left(24)
		var kind := "faded" if under else "text"
		Contrast.add(control, "card %s '%s'" % [control.name, text], kind, words, words)
		count += 1
		var frame := control.get_node_or_null(NodePath(String(SwatchFrame.NODE_NAME)))
		if frame != null and (control as Button).button_pressed:
			var ring := _ring.bind(control, 0.0)
			var card := _ring.bind(control, 6.0)
			Contrast.add(control, "swatch ring %s" % control.name, "ring45", ring, card)
			count += 1
	return count


## A tile's or a tab's words: the strip of the button its text stands in (a picture tile's lower
## part, under its picture; a plain button's whole rect).
static func _button_words(button: Button) -> Rect2:
	var g := button.get_global_rect()
	if button.icon == null:
		return g
	var under := (
		SwatchFrame.TOP + button.icon.get_size().y + 2.0
		if button.get_node_or_null(NodePath(String(SwatchFrame.NODE_NAME))) != null
		else g.size.y * 0.6
	)
	return Rect2(g.position.x + 2.0, g.position.y + under, g.size.x - 4.0, g.size.y - under)


## A strip across the picked swatch's ring at its left (`out` 0), or the card `out` px beyond it.
static func _ring(tile: Button, out: float) -> Rect2:
	var disc := SwatchFrame.disc_of(tile.size.x, tile.icon.get_size())
	var centre: Vector2 = tile.get_global_position() + disc["centre"]
	var ring_r: float = disc["radius"] + SwatchFrame.RING_GAP + SwatchFrame.RING * 0.5
	var x := centre.x - ring_r - out
	return Rect2(x - 1.0, centre.y - 2.0, 2.0, 4.0)


## The rail: per item its disc's rim against the capsule, its glyph, its word and its key chip.
static func _rail(panel: AuthoringPanel) -> int:
	var rail: IconRail = panel._rail
	var capsule: Control = panel._rail_panel
	var count := 0
	for id: StringName in rail._items:
		var cell := rail._items[id] as Control
		if not cell.is_visible_in_tree():
			continue
		var tag := String(id)
		var picked := id == rail.selected
		# A strip across the disc's left edge against the capsule's parchment beside it.
		var disc := func() -> Rect2:
			var r: Rect2 = rail._chip_of(cell)
			return Rect2(rail.get_global_position() + r.position, r.size)
		var edge := func() -> Rect2:
			var d: Rect2 = disc.call()
			return Rect2(d.position.x - 3.0, d.get_center().y - 2.0, 7.0, 4.0)
		var paper := func() -> Rect2:
			var g := capsule.get_global_rect()
			var d: Rect2 = disc.call()
			return Rect2(g.position.x + 3.0, d.get_center().y - 6.0, 4.0, 12.0)
		# A resting disc is a filled pebble, its rim a hairline whose boundary is its fill (an
		# `edge`, info); the picked disc is ink on the parchment, held to 3:1.
		var disc_kind := "rim" if picked else "edge"
		Contrast.add(cell, "disc %s%s" % [tag, " (picked)" if picked else ""], disc_kind, edge, paper)
		var button := rail._buttons[id] as Control
		var glyph := func() -> Rect2:
			var c := button.get_global_rect().get_center()
			return Rect2(c - Vector2(10, 10), Vector2(20, 20))
		var inside := func() -> Rect2:
			var d: Rect2 = disc.call()
			return Rect2(d.position.x + 5.0, d.get_center().y - 2.0, 4.0, 4.0)
		Contrast.add(cell, "glyph %s" % tag, "icon", glyph, inside)
		var word := cell.get_node_or_null(^"Word") as Control
		if word != null and word.visible:
			Contrast.add(cell, "word %s" % tag, "text", word.get_global_rect, paper)
		var chip := rail.item_key_chip(id)
		if chip != null and chip.visible:
			Contrast.add(cell, "key %s" % tag, "text", chip.get_global_rect, chip.get_global_rect)
			Contrast.add(cell, "key plate %s" % tag, "edge", _left_edge.bind(chip), paper)
		count += 5
	return count


## Every visible slider of the shown pane: its track at both ends against the card above it.
static func _tracks(panel: AuthoringPanel) -> int:
	var count := 0
	for node in panel.content_container.find_children("*", "HSlider", true, false):
		var slider := node as HSlider
		if not slider.is_visible_in_tree():
			continue
		var tag := String(slider.get_parent().get_parent().name)
		var low := func() -> Rect2:
			var g := slider.get_global_rect()
			return Rect2(g.position.x + 2.0, g.get_center().y - 1.0, g.size.x * 0.05, 2.0)
		var high := func() -> Rect2:
			var g := slider.get_global_rect()
			return Rect2(g.end.x - 2.0 - g.size.x * 0.05, g.get_center().y - 1.0, g.size.x * 0.05, 2.0)
		var card := func() -> Rect2:
			var g := slider.get_global_rect()
			return Rect2(g.position.x, g.position.y - 6.0, g.size.x, 3.0)
		Contrast.add(slider, "track low %s" % tag, "track", low, card)
		Contrast.add(slider, "track high %s" % tag, "track", high, card)
		count += 2
	return count


## The action pebbles and the name pebble: words against the pebble's fill, rims against the board.
static func _pebbles(panel: AuthoringPanel) -> int:
	var count := 0
	var pebbles: Array[Control] = []
	for item in AuthoringChrome.ACTION_ITEMS:
		pebbles.append(panel.actions().button(StringName(item["id"])))
	var name_pebble := panel.name_pebble()
	for pebble: Control in pebbles:
		if pebble == null or not pebble.is_visible_in_tree():
			continue
		var tag := String(pebble.name)
		var fill := func() -> Rect2:
			var g := pebble.get_global_rect()
			return Rect2(g.position.x + 4.0, g.get_center().y - 4.0, 6.0, 8.0)
		var words := (pebble as Pebble).words_label()
		if words != null and words.is_visible_in_tree():
			# Off words too: softer, still 4.5:1 (ui-mix-build r4, ruling 3).
			Contrast.add(pebble, "pebble words %s" % tag, "text", words.get_global_rect, fill)
		var board := func() -> Rect2:
			var g := pebble.get_global_rect()
			return Rect2(g.position.x - 9.0, g.get_center().y - 4.0, 5.0, 8.0)
		Contrast.add(pebble, "pebble rim %s" % tag, "edge", _left_edge.bind(pebble), board)
		Contrast.add(pebble, "pebble mass %s" % tag, "mass", pebble.get_global_rect, board)
		count += 3
	if name_pebble != null and name_pebble.is_visible_in_tree():
		var plate := func() -> Rect2:
			var g := name_pebble.get_global_rect()
			return Rect2(g.position.x + 4.0, g.get_center().y - 4.0, 6.0, 8.0)
		var words: Array[Control] = [panel.name_edit]
		for node in name_pebble.find_children("*", "Label", true, false):
			if (node as Label).text != "":
				words.append(node)
		for word: Control in words:
			if word != null and word.is_visible_in_tree():
				var tag := "name pebble %s" % word.name
				Contrast.add(name_pebble, tag, "text", word.get_global_rect, plate)
				count += 1
	return count


## A strip across `control`'s left edge, at its middle: its rim against what is beside it.
static func _left_edge(control: Control) -> Rect2:
	var g := control.get_global_rect()
	return Rect2(g.position.x - 2.0, g.get_center().y - 2.0, 6.0, 4.0)
