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
	var count := _rail(panel) + _tracks(panel) + _pebbles(panel)
	return "build_contrast: %d parts registered" % count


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
			var judged := not (pebble as Button).disabled
			Contrast.add(pebble, "pebble words %s" % tag, "text", words.get_global_rect, fill, judged)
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
