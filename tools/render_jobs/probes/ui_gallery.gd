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
##   segments, a field, a sentence cut by its ellipsis), two Plates (open past the row cap, and
##   closed), seat discs, and KeyChips placed inside boxes of odd sizes, a corner each.
## - `clear`: remove the page.

const Contrast := preload("res://tools/render_jobs/probes/ui_contrast.gd")

const LAYER_NAME := "UiGallery"
const LAYER := 120
## The desk's wood under the mock's light (mid_mix_desk.gd; tests/unit/test_inset_field.gd): its
## lightest value, and the lit grain. Measurement backdrops, not UI colours.
const WOOD_LIGHT := Color("#D0A46E")
const WOOD_LIT := Color("#C8915E")
const ALL_STATES: Array[String] = ["rest", "hover", "press", "picked", "focus", "disabled"]
const STATES: Array[String] = ["rest", "hover", "press", "focus", "disabled"]
## The Visuals drawer's rail glyphs (level_edit_panel.gd), the P2 hairline report.
const VISUAL_ICONS: Array[String] = [
	"sun", "haze", "contrast", "cloud-rain", "droplet", "grain", "ruler-measure", "wand"
]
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
		"clear":
			_clear(base)
			return "gallery cleared"
	return "unknown action %s" % step.get("action", "")


# --- pages -----------------------------------------------------------------------------------


static func _page(base: Node, backdrop: String) -> String:
	var rows := _start(base, backdrop)
	var tag := backdrop
	_pebble_row(rows, "Pebble", "Settings", "settings", Pebble.Kind.QUIET, ALL_STATES, tag)
	_pebble_row(rows, "Primary", "Start play", "player-play", Pebble.Kind.PRIMARY, STATES, tag)
	_pebble_row(rows, "Ghost", "Got it", "", Pebble.Kind.GHOST, STATES, tag)
	_pebble_row(rows, "Desk", "Library", "folder", Pebble.Kind.DESK, STATES, tag)
	_extras_row(rows, tag)
	_choice_row(rows, tag)
	_toggle_row(rows, tag)
	_field_row(rows, tag)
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
	var long_words := (
		"Hints for every tool you pick, the keys that change it and the gestures that undo it."
	)
	sheet.body.add_child(SettingCard.make("Hints", long_words, CheckButton.new()))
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
	return "gallery cards on %s" % backdrop


## KeyChips placed inside boxes of odd sizes, a corner each (ui_align.gd checks none is tangent).
static func _chip_boxes(parent: Control) -> void:
	var boxes := HBoxContainer.new()
	boxes.add_theme_constant_override(&"separation", 14)
	parent.add_child(boxes)
	var sizes := [
		Vector2(37.5, 23.3),
		Vector2(61.2, 31.7),
		Vector2(44.4, 44.4),
		Vector2(90.6, 28.1),
		Vector2(28.0, 21.0),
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
		var pebble := Pebble.make(words, icon, Pebble.Kind.PICKED if state == "picked" else kind)
		row.add_child(pebble)
		_stage(pebble, state)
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


static func _choice_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Tabs, segments")
	var tabs := TabPebbles.new()
	row.add_child(tabs)
	for id in ["Tokens", "Props", "Mine"]:
		tabs.add_tab(StringName(id), id)
	tabs.select(&"Props")
	for id in ["Tokens", "Props"]:
		var tab := tabs.tab(StringName(id))
		_register_pebble(tab, "%s tab %s" % [tag, id], "rest")
	var segments := SegmentPills.new()
	row.add_child(segments)
	for id in ["Day", "Dusk", "Night"]:
		segments.add_segment(StringName(id), id)
	segments.select(&"Day")
	_stage(segments.segment(&"Night"), "focus")
	var off := SegmentPills.new()
	row.add_child(off)
	for id in ["Low", "High"]:
		off.add_segment(StringName(id), id)
	off.select(&"Low")
	for id in [&"Low", &"High"]:
		off.segment(id).disabled = true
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
		var body := (
			Rect2(36, 15, 10, 6) if not toggle.button_pressed else Rect2(12, 15, 10, 6)
		)
		Contrast.add(
			toggle,
			"%s switch %s" % [tag, state],
			"track",
			func() -> Rect2: return Contrast.local(toggle, body),
			func() -> Rect2: return Contrast.local(toggle, Rect2(-8, 14, 4, 8)),
			not _on_desk() and not toggle.disabled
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
			not _on_desk() and state != "disabled"
		)


static func _field_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Fields, keys")
	for state in ["rest", "search", "focus", "disabled"]:
		var field := InsetField.new()
		field.custom_minimum_size = Vector2(170, 0)
		field.search = state == "search"
		if state == "search":
			field.placeholder_text = "Search tokens"
		else:
			field.text = "KQ4X 7MRD"
		row.add_child(field)
		_stage(field, state)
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
					return Contrast.local(field, Rect2(field.size.x - 14, field.size.y - 12, 6, 6)),
				state != "disabled"
			)
	for key in ["Q", "Ctrl", "Space"]:
		var holder := CenterContainer.new()
		row.add_child(holder)
		var chip := KeyChip.make(key)
		holder.add_child(chip)
		Contrast.add(
			chip,
			"%s key %s rim" % [tag, key],
			"rim",
			func() -> Rect2: return Contrast.local(chip, Rect2(chip.size.x * 0.5, -2, 2, 4)),
			func() -> Rect2: return Contrast.local(chip, Rect2(chip.size.x * 0.5, -9, 4, 4)),
			not _on_desk()
		)


static func _tile_row(rows: VBoxContainer, tag: String) -> void:
	var row := _row(rows, "Picture tiles")
	for state in ["rest", "hover", "picked", "focus", "disabled"]:
		var tile := Button.new()
		tile.theme_type_variation = &"PictureTile"
		tile.toggle_mode = true
		tile.text = "Meadow"
		tile.icon = IconButton.load_icon("plant")
		tile.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tile.vertical_icon_alignment = VERTICAL_ALIGNMENT_TOP
		tile.custom_minimum_size = Vector2(96, 64)
		row.add_child(tile)
		if state == "picked":
			tile.button_pressed = true
		else:
			_stage(tile, state)
		# The picked tile's ring and the focus ring are judged; a resting tile's edge is its picture.
		if state in ["rest", "picked", "focus"]:
			_register_ring(tile, "%s tile %s" % [tag, state], state == "focus", state != "rest")


## The Visuals rail's glyphs as IconRail draws them now (RailGlyph, 24 px, no chip), one active;
## then three at the old 20 px (IconButton) and the tool rail's RailIcon (26 px) beside them.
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
		var old := IconButton.new()
		old.icon_name = name
		old.custom_minimum_size = Vector2(36, 36)
		row.add_child(old)
		_register_icon(old, "%s rail20 %s" % [tag, name])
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
			if control is Slider:
				control.add_theme_icon_override(
					&"grabber", control.get_theme_icon(&"grabber_highlight")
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
			elif control is Range:
				(control as Range).editable = false


## A pebble's words, rim (or focus ring), icon and mass.
static func _register_pebble(pebble: Pebble, name: String, state: String) -> void:
	var words := pebble.words_label()
	var live := state != "disabled"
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
	if state == "focus":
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
