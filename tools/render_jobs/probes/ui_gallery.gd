extends RefCounted

## Render-job probe (`call` op): the gallery of the UI mix's primitives (plan
## 2026-11-30-ui-mix-build card 2; jobs/ui_primitives_look.json, a regression job). One page
## covers the window over whatever screen is up, so every primitive in every state (rest, hover,
## press, picked, focus, disabled) is seen at the window's size on one backdrop. Each control
## registers the parts probes/ui_contrast.gd measures; probes/ui_align.gd finds the pebbles,
## SettingCards and placed KeyChips by class.
##
## Hover and press are staged by giving a control its hover or pressed stylebox as its normal
## one, focus by a child that draws the control's focus stylebox over it as the engine does, so
## several states show at once and no real pointer or focus is needed. `action`:
## - `page` (`backdrop` "sheet", "parchment", "wood_light" or "wood_lit"): the controls page (the
##   paper leaf on the sheet, the pebble leaf on the others).
## - `cards` (`backdrop`, default "sheet"): a SheetPanel of SettingCards (a switch, a slider,
##   segments, a field, a long sentence wrapped to two lines, a slider that cannot act), two
##   Plates (open past the row cap, and closed), seat discs, KeyChips placed inside boxes of odd
##   sizes, a corner each, and Cards at rest, picked, focused and both.
## On the desk's wood (`page` on "wood_light" or "wood_lit") only the kinds DeskRule allows are
## laid out, and the page reports whether it kept the rule.
## - `clear`: remove the page.

const Contrast := preload("res://tools/render_jobs/probes/ui_contrast.gd")

const LAYER_NAME := "UiGallery"
const LAYER := 120
## The desk's wood under the mock's light (mid_mix_desk.gd; tests/unit/test_inset_field.gd): its
## lightest value, and the lit grain. Measurement backdrops, not UI colours.
const WOOD_LIGHT := Color("#D0A46E")
const WOOD_LIT := Color("#C8915E")
const ALL_STATES: Array[String] = [
	"rest", "hover", "press", "picked", "picked focus", "focus", "disabled"
]
const STATES: Array[String] = ["rest", "hover", "press", "focus", "disabled"]
const TILE_STATES: Array[String] = [
	"rest", "hover", "picked", "focus", "picked focus", "disabled"
]
## The Visuals drawer's rail glyphs (level_edit_panel.gd) and its footer's Show values gauge.
const VISUAL_ICONS: Array[String] = [
	"sun", "haze", "contrast", "cloud-rain", "droplet", "grain", "ruler-measure", "wand", "gauge"
]
## A real picture for the picture tiles: a biome's thumbnail from the shipped core library.
const PICTURE := "res://libraries/core/thumbnails/grassland_meadow.jpg"
const PICTURE_SIZE := Vector2i(88, 44)
const ROW_GAP := 20
const LABEL_W := 128.0

## The backdrop of the page being built: on the desk's wood only the parts that sit there (words,
## glyphs, the field's rim, focus) are held to a target; the rest is written as info.
static var _surface := "sheet"


static func run(base: Node, step: Dictionary) -> String:
	match String(step.get("action", "page")):
		"page":
			return _page(base, String(step.get("backdrop", "sheet")))
		"cards":
			return _cards(base, String(step.get("backdrop", "sheet")))
		"extras":
			return _extras(base)
		"point":
			return _point(base, String(step.get("target", "PointerPebble")))
		"clear":
			_clear(base)
			return "gallery cleared"
	return "unknown action %s" % step.get("action", "")


# --- pages -----------------------------------------------------------------------------------


## On the desk's wood the page shows only the kinds DeskRule allows (round 3), and checks it.
static func _page(base: Node, backdrop: String) -> String:
	var rows := _start(base, backdrop)
	var tag := backdrop
	_pebble_row(rows, "Pebble", "Settings", "settings", Pebble.Kind.QUIET, ALL_STATES, tag)
	_pebble_row(rows, "Primary", "Start play", "player-play", Pebble.Kind.PRIMARY, STATES, tag)
	if not _on_desk():
		_pebble_row(rows, "Ghost", "Got it", "", Pebble.Kind.GHOST, STATES, tag)
	_pebble_row(rows, "Desk", "Library", "folder", Pebble.Kind.DESK, STATES, tag)
	_extras_row(rows, tag)
	if _on_desk():
		_desk_extras_row(rows, tag)
		# The desk's pebbles keep a paper plate when they cannot act (ruling 1, round 4).
		DeskRule.mark(rows)
		var faults := DeskRule.violations(rows)
		return (
			"gallery page on %s: %d contrast parts; desk rule %s"
			% [backdrop, Contrast.entries.size(), "kept" if faults.is_empty() else str(faults)]
		)
	_choice_row(rows, tag)
	_toggle_row(rows, tag)
	_field_row(rows, tag)
	_segment_tile_row(rows, tag)
	_tile_row(rows, tag)
	_rail_row(rows, tag)
	return "gallery page on %s: %d contrast parts" % [backdrop, Contrast.entries.size()]


static func _cards(base: Node, backdrop: String) -> String:
	var rows := _start(base, backdrop)
	var line := HBoxContainer.new()
	line.add_theme_constant_override(&"separation", 32)
	rows.add_child(line)
	var sheet := SheetPanel.new()
	sheet.custom_minimum_size = Vector2(640, 0)
	sheet.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	line.add_child(sheet)
	sheet.setup("Table", "How the board looks and sounds", true)
	sheet.body.add_theme_constant_override(&"separation", 12)
	var on := CheckButton.new()
	on.button_pressed = true
	sheet.body.add_child(SettingCard.make("Show grid", "Lines over the board every five feet.", on))
	var slider := HSlider.new()
	slider.custom_minimum_size = Vector2(220, 0)
	slider.value = 60
	sheet.body.add_child(SettingCard.make("Volume", "Music and effects together.", slider))
	var segments := SegmentPills.new()
	for id in ["Off", "Soft", "Sharp"]:
		segments.add_segment(StringName(id), id)
	segments.select(&"Soft")
	sheet.body.add_child(SettingCard.make("Shadows", "How soft the shadows fall.", segments))
	var field := InsetField.new()
	field.text = "Rowan"
	field.custom_minimum_size = Vector2(200, 0)
	sheet.body.add_child(SettingCard.make("Name", "", field))
	# Real copy long enough to wrap: the sentence takes two lines and the card grows (round 3).
	var long_words := (
		"Hints for every tool you pick, the keys that change it and the gestures that undo it,"
		+ " shown under the board while you work."
	)
	sheet.body.add_child(SettingCard.make("Hints", long_words, CheckButton.new()))
	var off_slider := HSlider.new()
	off_slider.custom_minimum_size = Vector2(220, 0)
	off_slider.value = 30
	_stage(off_slider, "disabled")
	sheet.body.add_child(SettingCard.make("Fog", "Off while Weather is clear.", off_slider))
	var side := VBoxContainer.new()
	side.add_theme_constant_override(&"separation", ROW_GAP)
	line.add_child(side)
	var plates := HBoxContainer.new()
	plates.add_theme_constant_override(&"separation", 20)
	side.add_child(plates)
	var names := PackedStringArray(
		["Marigold", "Old Bear", "Wren", "Pip", "Hollow Knight", "Fennel", "Ash", "Brook", "Moss"]
	)
	for open in [true, false]:
		var plate := Plate.new()
		plate.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		plates.add_child(plate)
		plate.setup("Rowan the Long-Named" if open else "Ida", 2 if open else 4)
		plate.set_tokens(names if open else names.slice(0, 3))
		plate.open = open
	var discs := HBoxContainer.new()
	discs.add_theme_constant_override(&"separation", 10)
	side.add_child(discs)
	var players := ["Ann", "Bo", "Cy", "Dee", "Eli", "Fay", "Gus", "Hal"]
	for i in players.size():
		discs.add_child(SeatDisc.make(players[i], i))
	_chip_boxes(side)
	_card_picks(side)
	return "gallery cards on %s" % backdrop


## The sheet's extras (round 4): the Settings sections' three picks side by side (ruling 13: A the
## ink pill, B the ink folder tab on its rule, C the sunken well with an ink tick; B is
## SettingsMenu.SECTION_PICK), each on a SheetPanel as wide as the real sheet's column, and the
## focused slider at its two ends and its middle.
static func _extras(base: Node) -> String:
	var rows := _start(base, "sheet")
	var picks := _row(rows, "Section pick")
	var looks := {"A  pill": 0, "B  folder tab (default)": 1, "C  well": 2}
	for title: String in looks:
		var column := VBoxContainer.new()
		column.add_theme_constant_override(&"separation", 6)
		picks.add_child(column)
		_caption(column, title)
		var sheet := PanelContainer.new()
		sheet.theme_type_variation = &"SheetPanel"
		column.add_child(sheet)
		var body := VBoxContainer.new()
		body.add_theme_constant_override(&"separation", 12)
		sheet.add_child(body)
		# The rail in the real sheet's SectionRailMargin, so the rule's ends and the pill's reach
		# follow the same layout as Settings (round 4c).
		var margin := MarginContainer.new()
		margin.theme_type_variation = &"SectionRailMargin"
		body.add_child(margin)
		var rail := IconRail.new()
		rail.show_labels = true
		rail.focusable = true
		rail.pick_look = int(looks[title]) as IconRail.PickLook
		margin.add_child(rail)
		for spec in [["Audio", "volume"], ["Graphics", "photo"], ["Grid", "grid-dots"]]:
			rail.add_item(StringName(spec[0]), spec[1], spec[0])
		rail.select(&"Audio")
		var heading := Label.new()
		heading.text = "Volume"
		heading.theme_type_variation = &"Heading"
		body.add_child(heading)
	# A pebble the real pointer rests on (the job's `point` step), beside one at rest.
	var pointer := _row(rows, "Under the pointer")
	_caption(pointer, "real pointer")
	var under := Pebble.make("Settings", "settings")
	under.name = "PointerPebble"
	pointer.add_child(under)
	_caption(pointer, "at rest")
	pointer.add_child(Pebble.make("Settings", "settings"))
	var sliders := _row(rows, "Slider focus")
	_caption(sliders, "at 0, middle, 1")
	for value in [0.0, 50.0, 100.0]:
		var slider := HSlider.new()
		slider.custom_minimum_size = Vector2(180, 0)
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.value = value
		sliders.add_child(slider)
		_stage_slider_focus(slider)
	return "gallery extras: section picks A B C, focused sliders"


## Moves the pointer (a parsed motion event, never the OS cursor) onto the middle of the page's
## control named `target`, so it shows its real hover.
static func _point(base: Node, target: String) -> String:
	var layer := base.get_tree().root.get_node_or_null(LAYER_NAME)
	var control := layer.find_child(target, true, false) as Control if layer else null
	if control == null:
		return "no %s on the page" % target
	var at := base.get_viewport().get_final_transform() * control.get_global_rect().get_center()
	var motion := InputEventMouseMotion.new()
	motion.position = at
	motion.global_position = at
	Input.parse_input_event(motion)
	return "pointer on %s at %s" % [target, str(at)]


## A slider drawn as focused without the page's one real focus: the lit knob and the SliderFocus
## ring at its rect_for().
static func _stage_slider_focus(slider: HSlider) -> void:
	slider.add_theme_icon_override(&"grabber", slider.get_theme_icon(&"grabber_highlight"))
	var ring := Control.new()
	ring.name = "FocusRing"
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ring.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ring.draw.connect(
		func() -> void:
			ring.draw_style_box(
				slider.get_theme_stylebox(&"panel", &"SliderFocusRing"),
				SliderFocus.rect_for(slider, slider.size)
			)
	)
	slider.add_child(ring)


## Cards (the level and avatar cards' variation): at rest, picked (the ink ring inside the edge),
## focused (the double ring outside) and both (round 3).
static func _card_picks(parent: Control) -> void:
	var line := HBoxContainer.new()
	line.add_theme_constant_override(&"separation", 18)
	parent.add_child(line)
	for state in ["rest", "picked", "focus", "picked focus"]:
		var card := Button.new()
		card.theme_type_variation = &"Card"
		card.toggle_mode = true
		card.text = state.capitalize()
		card.custom_minimum_size = Vector2(112, 72)
		line.add_child(card)
		PickRingOverlay.attach(card)
		card.button_pressed = state.begins_with("picked")
		if state.ends_with("focus"):
			_stage(card, "focus")
		if state == "picked":
			_register_inner_ring(card, "%s card picked inner ring" % _surface)


## KeyChips placed inside boxes of odd sizes, a corner each (ui_align.gd checks none is tangent).
static func _chip_boxes(parent: Control) -> void:
	var boxes := HBoxContainer.new()
	boxes.add_theme_constant_override(&"separation", 14)
	parent.add_child(boxes)
	# Odd sizes that fit at 8 px, and two (36 x 32, 52.7 x 35.5) that only fit nearer the floor;
	# none too small (place_inside reports that as a fault now, round 3).
	var sizes := [
		Vector2(44.5, 40.3),
		Vector2(61.2, 41.7),
		Vector2(44.4, 44.4),
		Vector2(90.6, 38.1),
		Vector2(36.0, 32.0),
		Vector2(120.25, 60.75),
		Vector2(52.7, 35.5),
		Vector2(70.3, 40.9),
	]
	var corners := [CORNER_BOTTOM_RIGHT, CORNER_TOP_LEFT, CORNER_TOP_RIGHT, CORNER_BOTTOM_LEFT]
	var keys := ["Q", "Ctrl", "1", "Tab"]
	for i in sizes.size():
		var box := Control.new()
		box.custom_minimum_size = sizes[i]
		box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
		box.draw.connect(
			func() -> void:
				var rect := Rect2(Vector2.ZERO, box.size)
				box.draw_rect(rect, ThemeColors.of(box, ThemeColors.PANE))
				box.draw_rect(rect, ThemeColors.of(box, ThemeColors.EDGE), false, 1.0)
		)
		boxes.add_child(box)
		var chip := KeyChip.make(String(keys[i % keys.size()]))
		box.add_child(chip)
		chip.place_inside(box, corners[i % corners.size()])


# --- rows ------------------------------------------------------------------------------------


static func _pebble_row(
	rows: VBoxContainer,
	title: String,
	words: String,
	icon: String,
	kind: Pebble.Kind,
	states: Array[String],
	tag: String
) -> void:
	var row := _row(rows, title)
	for state in states:
		var picked := state.begins_with("picked")
		var pebble := Pebble.make(words, icon, Pebble.Kind.PICKED if picked else kind)
		row.add_child(pebble)
		_stage(pebble, "focus" if state.ends_with("focus") else state)
		_register_pebble(pebble, "%s %s %s" % [tag, title, state], state)


static func _extras_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Pebble kit")
	var counted := Pebble.make("Tokens", "users")
	counted.count = 12
	counted.chevron = true
	row.add_child(counted)
	var open := Pebble.make("Open", "", Pebble.Kind.QUIET)
	open.chevron = true
	open.chevron_down = true
	row.add_child(open)
	var alone := Pebble.make("", "x")
	row.add_child(alone)
	var alone_picked := Pebble.make("", "leaf", Pebble.Kind.PICKED)
	row.add_child(alone_picked)
	var cut := Pebble.make("The Hollow Under Old Mill Bridge", "map")
	cut.max_width = 180.0
	row.add_child(cut)
	var done := Pebble.make("Done", "", Pebble.Kind.PRIMARY)
	row.add_child(done)
	for pebble: Pebble in [counted, open, alone, alone_picked, cut, done]:
		_register_pebble(pebble, "%s kit %s" % [tag, pebble.words], "rest")
	_seat_discs(row, tag)


## Seat discs, each initial registered as words on its disc (4.5:1, round 3).
static func _seat_discs(row: HBoxContainer, tag: String) -> void:
	var players := ["Ann", "Bo", "Cy", "Dee", "Eli", "Fay"]
	for i in players.size():
		var disc := SeatDisc.make(players[i], i)
		disc.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(disc)
		Contrast.add(
			disc,
			"%s seat %d letter %s" % [tag, i, disc.initial],
			"text",
			func() -> Rect2: return Contrast.local(disc, Rect2(7, 6, 10, 12)),
			func() -> Rect2: return Contrast.local(disc, Rect2(3, 10, 2, 4))
		)


## The desk's own row: the KeyChips (rims and keys) the rule allows on the wood.
static func _desk_extras_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Keys")
	for key in ["Q", "Ctrl", "Space"]:
		var holder := CenterContainer.new()
		row.add_child(holder)
		var chip := KeyChip.make(key)
		holder.add_child(chip)
		_register_key(chip, tag, key)


static func _choice_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Tabs, segments")
	# Labelled in order (round 4): tabs rest, picked, press; segments picked, hover, focus, press.
	_caption(row, "rest picked press")
	var tabs := TabPebbles.new()
	row.add_child(tabs)
	for id in ["Tokens", "Props", "Mine"]:
		tabs.add_tab(StringName(id), id)
	tabs.select(&"Props")
	_stage(tabs.tab(&"Mine"), "press")
	for id in ["Tokens", "Props", "Mine"]:
		var tab := tabs.tab(StringName(id))
		_register_pebble(tab, "%s tab %s" % [tag, id], "rest")
	_caption(row, "picked hover focus press")
	var segments := SegmentPills.new()
	row.add_child(segments)
	for id in ["Day", "Dusk", "Night", "Dawn"]:
		segments.add_segment(StringName(id), id)
	segments.select(&"Day")
	_stage(segments.segment(&"Dusk"), "hover")
	_stage(segments.segment(&"Night"), "focus")
	_stage(segments.segment(&"Dawn"), "press")
	_caption(row, "off:")
	var off := SegmentPills.new()
	row.add_child(off)
	for id in ["Low", "High"]:
		off.add_segment(StringName(id), id)
	off.select(&"Low")
	for id in [&"Low", &"High"]:
		off.segment(id).disabled = true
		_register_text(off.segment(id), "%s segment %s disabled" % [tag, id])
	for id in [&"Day", &"Dusk", &"Night"]:
		var button := segments.segment(id)
		_register_text(button, "%s segment %s" % [tag, id])
		_register_ring(button, "%s segment %s" % [tag, id], id == &"Night", not _on_desk())


static func _toggle_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Switch, slider")
	for state in ["off", "on", "focus", "hover", "disabled off", "disabled on"]:
		var toggle := CheckButton.new()
		toggle.button_pressed = state in ["on", "focus", "hover", "disabled on"]
		row.add_child(toggle)
		if state.begins_with("disabled"):
			toggle.disabled = true
		elif state == "focus" or state == "hover":
			_stage(toggle, state)
		# The switch's track body clear of the knob: the knob stands at the off end or the on end.
		# The switch sits flush right in its box (4 px pads above and below, round 3).
		var body := (
			Rect2(32, 15, 10, 6) if not toggle.button_pressed else Rect2(8, 15, 10, 6)
		)
		if toggle.disabled:
			# A disabled switch is hollow: its outline across the track's top edge holds 3:1.
			Contrast.add(
				toggle,
				"%s switch %s outline" % [tag, state],
				"rim",
				func() -> Rect2: return Contrast.local(toggle, Rect2(22, 3, 4, 4)),
				func() -> Rect2: return Contrast.local(toggle, Rect2(-8, 14, 4, 8)),
				not _on_desk()
			)
		else:
			Contrast.add(
				toggle,
				"%s switch %s" % [tag, state],
				"track",
				func() -> Rect2: return Contrast.local(toggle, body),
				func() -> Rect2: return Contrast.local(toggle, Rect2(-8, 14, 4, 8)),
				not _on_desk()
			)
		if state == "focus":
			_register_ring(toggle, "%s switch focus" % tag, true)
	for state in ["rest", "hover", "focus", "disabled"]:
		var slider := HSlider.new()
		slider.custom_minimum_size = Vector2(150, 0)
		slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		slider.value = 40
		row.add_child(slider)
		if state == "focus":
			# A slider draws no focus box: focus lights its knob (_knob_lit), so it takes the
			# page's one real focus rather than an overlay.
			slider.focus_mode = Control.FOCUS_ALL
			slider.grab_focus.call_deferred()
		else:
			_stage(slider, state)
		Contrast.add(
			slider,
			"%s slider %s unfilled" % [tag, state],
			"rim",
			func() -> Rect2:
				return Contrast.local(slider, Rect2(slider.size.x * 0.85, 0, 2, slider.size.y)),
			func() -> Rect2: return Contrast.local(slider, Rect2(slider.size.x * 0.85, -10, 4, 6)),
			not _on_desk()
		)
		if state == "focus":
			_register_ring(slider, "%s slider focus" % tag, true)


static func _field_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Fields, keys")
	for state in ["rest", "search", "focus", "error", "disabled"]:
		var field := InsetField.new()
		field.custom_minimum_size = Vector2(170, 0)
		field.search = state == "search"
		field.error = state == "error"
		if state == "search":
			field.placeholder_text = "Search tokens"
		else:
			field.text = "KQ4X 7MRD"
		row.add_child(field)
		_stage(field, state)
		# A disabled field's faint rim is exempt from 3:1 (C6 as amended 2026-11-30); its words
		# are not.
		Contrast.add(
			field,
			"%s field %s rim" % [tag, state],
			"ring" if state == "focus" else "rim",
			func() -> Rect2:
				var top := -6.0 if state == "focus" else -3.0
				return Contrast.local(field, Rect2(field.size.x * 0.5, top, 2, 6)),
			func() -> Rect2: return Contrast.local(field, Rect2(field.size.x * 0.5, -14, 4, 5)),
			state != "disabled"
		)
		if state != "search":
			Contrast.add(
				field,
				"%s field %s words" % [tag, state],
				"text",
				func() -> Rect2: return Contrast.local(field, Rect2(14, 10, 70, field.size.y - 20)),
				func() -> Rect2:
					return Contrast.local(field, Rect2(field.size.x - 14, field.size.y - 12, 6, 6))
			)
	for key in ["Q", "Ctrl", "Space"]:
		var holder := CenterContainer.new()
		row.add_child(holder)
		var chip := KeyChip.make(key)
		holder.add_child(chip)
		_register_key(chip, tag, key)


static func _register_key(chip: KeyChip, tag: String, key: String) -> void:
	Contrast.add(
		chip,
		"%s key %s rim" % [tag, key],
		"rim",
		func() -> Rect2: return Contrast.local(chip, Rect2(chip.size.x * 0.5, -2, 2, 4)),
		func() -> Rect2: return Contrast.local(chip, Rect2(chip.size.x * 0.5, -9, 4, 4)),
		not _on_desk()
	)


## Icon-over-word choice tiles (the Sun pane's Sunlight and Shadows): segments, so the Tile
## variation, picked by the ink fill with a cream glyph (round 3's one pick rule).
static func _segment_tile_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Segment tiles")
	for state in TILE_STATES:
		var tile := _tile(&"Tile", "Sunlight", IconButton.load_icon("sun"), state)
		row.add_child(tile)
		_stage_tile(tile, state)
		_register_tile_glyph(tile, "%s segment tile %s glyph" % [tag, state])


## Picture tiles (a biome's thumbnail, a paint's crop): picked by the ink ring inside the edge,
## focus the double ring outside, both together on one; and one glyph tile picked, whose glyph
## stays ink under a ring pick (round 3 P1).
static func _tile_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Picture tiles")
	var picture := _picture()
	for state in TILE_STATES:
		var tile := _tile(&"PictureTile", "Meadow", picture, state)
		row.add_child(tile)
		_stage_tile(tile, state)
		# A picked tile's outer edge is its rest rim (round 4: a band of fill stands between it and
		# the ring); its pick is the inner ring below.
		if state in ["focus", "picked focus"]:
			_register_ring(tile, "%s tile %s" % [tag, state], true, true)
		if state == "picked":
			_register_inner_ring(tile, "%s tile picked inner ring" % tag)
	# A tile with no picture shows the placeholder picture (round 4, ruling 3), picked.
	var placeholder := PlaceholderPicture.make("Plant", PICTURE_SIZE)
	var plant := _tile(&"PictureTile", "Plant", placeholder, "picked")
	row.add_child(plant)
	_stage_tile(plant, "picked")


static func _tile(
	variation: StringName, words: String, picture: Texture2D, state: String
) -> Button:
	var tile := Button.new()
	tile.theme_type_variation = variation
	tile.toggle_mode = true
	tile.text = words
	tile.icon = picture
	tile.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	tile.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
	tile.custom_minimum_size = Vector2(104, 80)
	tile.tooltip_text = state
	if variation == &"PictureTile" and picture and picture.get_width() > 40:
		tile.add_theme_constant_override(&"icon_max_width", picture.get_width())
	if variation == &"PictureTile":
		# The ring over the picture's frame, as TileRow lays it (round 4, ruling 2).
		PickRingOverlay.attach(tile)
	return tile


static func _stage_tile(tile: Button, state: String) -> void:
	if state.begins_with("picked"):
		tile.button_pressed = true
	if state.ends_with("focus"):
		_stage(tile, "focus")
	elif state in ["hover", "disabled"]:
		_stage(tile, state)


## The shipped meadow thumbnail cropped to PICTURE_SIZE's shape, or a glyph if it is missing.
static func _picture() -> Texture2D:
	var image := Image.load_from_file(ProjectSettings.globalize_path(PICTURE))
	if image == null or image.is_empty():
		return IconButton.load_icon("plant")
	var want := float(PICTURE_SIZE.x) / float(PICTURE_SIZE.y)
	var w := image.get_width()
	var h := image.get_height()
	var crop := Rect2i(0, 0, w, h)
	if float(w) / float(h) > want:
		crop = Rect2i(int((w - h * want) * 0.5), 0, int(h * want), h)
	else:
		crop = Rect2i(0, int((h - w / want) * 0.5), w, int(w / want))
	var region := image.get_region(crop)
	region.resize(PICTURE_SIZE.x, PICTURE_SIZE.y, Image.INTERPOLATE_LANCZOS)
	return ImageTexture.create_from_image(region)


## A tile's glyph (its icon box at the top middle) against the tile's own fill at its side.
static func _register_tile_glyph(tile: Button, name: String) -> void:
	Contrast.add(
		tile,
		name,
		"icon",
		func() -> Rect2: return Contrast.local(tile, Rect2(tile.size.x * 0.5 - 12, 8, 24, 24)),
		func() -> Rect2: return Contrast.local(tile, Rect2(10, tile.size.y * 0.5, 4, 4))
	)


## The pick ring inside a tile's edge: a strip across it at the top middle (the rim, the band of
## fill and the ring 4 px in), against the backdrop.
static func _register_inner_ring(tile: Button, name: String) -> void:
	Contrast.add(
		tile,
		name,
		"ring",
		func() -> Rect2: return Contrast.local(tile, Rect2(tile.size.x * 0.5 - 1, 1, 2, 7)),
		func() -> Rect2: return Contrast.local(tile, Rect2(tile.size.x * 0.5 - 2, -15, 4, 5))
	)


## The Visuals rail's glyphs as IconRail draws them (RailGlyph, 24 px, no chip), one active, the
## footer's gauge last; then the tool rail's RailIcon (26 px) beside them. No rail draws at 20 px
## any more (round 2 moved the bare rails to 24), so the old 20 px reference row is gone.
static func _rail_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Rail glyphs")
	for i in VISUAL_ICONS.size():
		var button := IconButton.new()
		button.icon_name = VISUAL_ICONS[i]
		button.heavy_glyph = true
		button.custom_minimum_size = Vector2(36, 36)
		row.add_child(button)
		button.active = i == 1
		_register_icon(button, "%s rail %s%s" % [tag, VISUAL_ICONS[i], " active" if i == 1 else ""])
	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(24, 0)
	row.add_child(spacer)
	for name in ["sun", "haze", "cloud-rain"]:
		var big := IconButton.new()
		big.icon_name = name
		big.rail_glyph = true
		big.custom_minimum_size = Vector2(40, 40)
		row.add_child(big)
		_register_icon(big, "%s rail26 %s" % [tag, name])


# --- building blocks -------------------------------------------------------------------------


## A fresh page on `backdrop`: its rows' column.
static func _start(base: Node, backdrop: String) -> VBoxContainer:
	_clear(base)
	Contrast.entries.clear()
	_surface = backdrop
	var layer := CanvasLayer.new()
	layer.name = LAYER_NAME
	layer.layer = LAYER
	base.get_tree().root.add_child(layer)
	var page := ColorRect.new()
	page.name = "Page"
	page.color = _backdrop(backdrop)
	page.theme = ThemeColors.paper_theme() if backdrop == "sheet" else ThemeColors.glass_theme()
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.add_child(page)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 24)
	page.add_child(margin)
	var rows := VBoxContainer.new()
	rows.add_theme_constant_override(&"separation", ROW_GAP)
	margin.add_child(rows)
	return rows


static func _backdrop(backdrop: String) -> Color:
	match backdrop:
		"parchment":
			return ThemeColors.PARCHMENT
		"wood_light":
			return WOOD_LIGHT
		"wood_lit":
			return WOOD_LIT
	return ThemeColors.SHEET


static func _on_desk() -> bool:
	return _surface.begins_with("wood")


static func _clear(base: Node) -> void:
	var layer := base.get_tree().root.get_node_or_null(LAYER_NAME)
	if layer:
		base.get_tree().root.remove_child(layer)
		layer.queue_free()


## A caption in `row` naming the states that follow it.
static func _caption(row: Control, words: String) -> Label:
	var label := Label.new()
	label.text = words
	label.theme_type_variation = &"Caption"
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	return label


static func _row(rows: VBoxContainer, title: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override(&"separation", 18)
	rows.add_child(row)
	var label := Label.new()
	label.text = title
	label.theme_type_variation = &"Caption"
	label.custom_minimum_size = Vector2(LABEL_W, 0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	return row


## Shows `control` in `state`: hover and press by its own stylebox as its normal one, focus by a
## child drawing its focus stylebox, disabled as the control's own.
static func _stage(control: Control, state: String) -> void:
	match state:
		"hover", "press":
			var box := control.get_theme_stylebox(&"hover" if state == "hover" else &"pressed")
			control.add_theme_stylebox_override(&"normal", box)
			if state == "press" and control is Button:
				# A button held down draws its pressed words too (a segment's press is its ink).
				control.add_theme_color_override(
					&"font_color", control.get_theme_color(&"font_pressed_color")
				)
				control.add_theme_color_override(
					&"icon_normal_color", control.get_theme_color(&"icon_pressed_color")
				)
			if state == "hover" and control is BaseButton:
				# A toggled control under the pointer draws its hover_pressed box.
				control.add_theme_stylebox_override(
					&"pressed", control.get_theme_stylebox(&"hover_pressed")
				)
			if control is Slider:
				control.add_theme_icon_override(
					&"grabber", control.get_theme_icon(&"grabber_highlight")
				)
				control.add_theme_stylebox_override(
					&"grabber_area", control.get_theme_stylebox(&"grabber_area_highlight")
				)
		"focus":
			var ring := Control.new()
			ring.name = "FocusRing"
			ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
			ring.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
			var box := control.get_theme_stylebox(&"focus")
			ring.draw.connect(
				func() -> void: ring.draw_style_box(box, Rect2(Vector2.ZERO, ring.size))
			)
			control.add_child(ring)
		"disabled":
			if control is BaseButton:
				(control as BaseButton).disabled = true
			elif control is LineEdit:
				(control as LineEdit).editable = false
			elif control is Slider:
				# The engine has no disabled track: a slider that cannot act takes SliderOff.
				(control as Slider).editable = false
				control.theme_type_variation = &"SliderOff"


## A pebble's words, rim (or focus ring), icon and mass.
static func _register_pebble(pebble: Pebble, name: String, state: String) -> void:
	var words := pebble.words_label()
	# Words are judged on every ground in every state (round 4, ruling 1: no text row is ever
	# info); on the desk a disabled pebble keeps its paper plate, so its words sit on paper.
	var live := true
	if not pebble.words.is_empty():
		Contrast.add(
			pebble,
			name + " words",
			"text",
			func() -> Rect2: return words.get_global_rect(),
			func() -> Rect2: return Contrast.local(pebble, Rect2(5, pebble.size.y * 0.5 - 3, 5, 6)),
			live
		)
	var icon := pebble.get_node_or_null(^"Icon") as TextureRect
	if icon and icon.visible:
		Contrast.add(
			pebble,
			name + " icon",
			"icon",
			func() -> Rect2: return icon.get_global_rect(),
			func() -> Rect2: return Contrast.local(pebble, Rect2(5, pebble.size.y * 0.5 - 3, 5, 6)),
			live
		)
	# A filled pebble's boundary is its fill; its rim is the board-shade hairline (an edge).
	if state.ends_with("focus"):
		_register_ring(pebble, name, true)
	else:
		_register_ring(pebble, name, false, false)
	Contrast.add(
		pebble,
		name,
		"mass",
		func() -> Rect2: return pebble.get_global_rect(),
		func() -> Rect2: return Rect2()
	)


## A plain Button's words (its content box) against its own fill at the left end.
static func _register_text(button: Button, name: String) -> void:
	Contrast.add(
		button,
		name + " words",
		"text",
		func() -> Rect2:
			return Contrast.local(button, Rect2(10, 8, button.size.x - 20, button.size.y - 16)),
		func() -> Rect2: return Contrast.local(button, Rect2(4, button.size.y * 0.5 - 2, 3, 4))
	)


## The rim across `control`'s top edge at its middle, or with `focus` the ring outside it, against
## the backdrop above.
## `judged` false writes the rim as an edge, held to no target.
static func _register_ring(control: Control, name: String, focus: bool, judged := true) -> void:
	var kind := "ring" if focus else ("rim" if judged else "edge")
	Contrast.add(
		control,
		name + (" focus ring" if focus else " rim"),
		kind,
		func() -> Rect2:
			var top := -6.0 if focus else -3.0
			return Contrast.local(control, Rect2(control.size.x * 0.5 - 1, top, 2, 6)),
		func() -> Rect2: return Contrast.local(control, Rect2(control.size.x * 0.5 - 2, -15, 4, 5))
	)


## An icon button's glyph (its icon box, centred) against the button's own top middle.
static func _register_icon(button: IconButton, name: String) -> void:
	Contrast.add(
		button,
		name,
		"icon",
		func() -> Rect2:
			var side := float(button.get_theme_constant(&"icon_max_width"))
			return Contrast.local(
				button, Rect2((button.size - Vector2(side, side)) * 0.5, Vector2(side, side))
			),
		func() -> Rect2: return Contrast.local(button, Rect2(button.size.x * 0.5 - 2, 2, 4, 3))
	)
