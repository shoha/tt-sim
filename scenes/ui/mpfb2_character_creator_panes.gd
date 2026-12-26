extends RefCounted

## Builders for the Paper-themed Archetypes, Body, Colors, and Stance panes of the
## MPFB2 Character Creator (Hair & Face, Clothing, and Gear panes live in lazy-loaded
## scenes/ui/mpfb2_character_creator_gear_panes.gd):
## 1. Archetypes (Genre SegmentPills + 19 tabletop cards + Surprise me)
## 2. Body (ONLY the 7 macro sliders from CharacterCreatorRecipe.SLIDER_DEFS + Reset body)
## 6. Colors (10 skin swatches + 8 semantic swatch rows + Face Mark tint + ColorPickerButton)
## 7. Stance (tabletop stances + sculpted miniature base plinth picker)
##
## Loaded lazily by path from mpfb2_character_creator.gd so nothing here enters the
## startup script graph. Uses only Paper theme variations & primitives (0 theme bypasses).

const MOODS_PATH := "res://utils/mpfb2_preview_moods.gd"

const ARCHETYPE_GENRES := [
	[&"all", "All", "Show all 19 tabletop archetypes"],
	[&"fantasy", "Fantasy", "Show heroic fantasy classes"],
	[&"folk", "Folk", "Show everyday folk, bards, and wanderers"],
	[&"scifi", "Sci-Fi", "Show sci-fi operatives"],
]

const BASE_ICONS: Dictionary = {
	"none": "circle-off",
	"stone": "stone",
	"wood": "log",
	"brass": "circle-dashed",
}

const ARCHETYPE_CARD_MIN_H := 102.0
const ARCHETYPE_RING_INSET_X := 6.0
const ARCHETYPE_RING_INSET_TOP := 8.0
const ARCHETYPE_RING_INSET_BOTTOM := 6.0
const PANE_ACTION_MIN_H := 36.0
const SWATCH_TILE_SIZE := Vector2(36, 36)
const SWATCH_GAP_PX := 6.0
const SWATCH_MAX_COLS := 7
const STANCE_TILE_SIZE := Vector2(124, 40)
const BASE_TILE_SIZE := Vector2(124, 44)
const SLIDER_LABEL_WIDTH := 88.0
const PICKER_RIM := 4.0
const PICKER_RADIUS := 6


## Small painted palette preview (3 dots: primary, accent, skin) for each archetype card.
class PaletteDots:
	extends Control

	const DOT_RADIUS := 5.5
	const DOT_STEP := 14.0
	const RIM_WIDTH := 1.2

	var colors: Array[Color] = []

	func _init(palette: Array[Color]) -> void:
		colors = palette
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(44.0, 16.0)
		size_flags_vertical = Control.SIZE_SHRINK_CENTER

	func _draw() -> void:
		var rim := ThemeColors.of(self, ThemeColors.EDGE)
		var cy := size.y * 0.5
		for i in colors.size():
			var cx := DOT_RADIUS + 2.0 + float(i) * DOT_STEP
			var center := Vector2(cx, cy)
			draw_circle(center, DOT_RADIUS, colors[i], true, -1.0, true)
			draw_arc(center, DOT_RADIUS, 0.0, TAU, 24, rim, RIM_WIDTH, true)


## Builds Tab 1: Genre SegmentPills + 19 one-click tabletop archetype cards + Surprise me.
static func build_archetypes_pane(on_pick: Callable, on_surprise: Callable) -> Dictionary:
	var pane := _pane_box("ArchetypesPane")
	var surprise_btn := _pane_action_button(
		"SurpriseButton",
		"Surprise me",
		"wand",
		"Roll a fresh random tabletop miniature",
		on_surprise
	)
	pane.add_child(_title_row("Archetypes", surprise_btn))
	pane.add_child(_caption("Start from a tabletop hero, or roll a surprise miniature."))

	var genre_pills := SegmentPills.new()
	genre_pills.name = "ArchetypeGenrePills"
	for spec in ARCHETYPE_GENRES:
		genre_pills.add_segment(spec[0] as StringName, String(spec[1]), String(spec[2]))
	genre_pills.select(&"all")
	pane.add_child(genre_pills)

	var grid := GridContainer.new()
	grid.name = "ArchetypeGrid"
	grid.columns = 2
	grid.theme_type_variation = &"FactsGrid"
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pane.add_child(grid)

	var group := ButtonGroup.new()
	group.allow_unpress = false
	var buttons: Dictionary = {}
	var genres_by_id: Dictionary = {}
	for arch in CharacterCreatorRecipe.ARCHETYPE_DEFS:
		var aid := String(arch.id)
		var card := _archetype_card(arch, group, on_pick)
		grid.add_child(card)
		buttons[aid] = card
		genres_by_id[aid] = String(arch.get("genre", "fantasy"))

	var apply_genre := func(genre_id: StringName) -> void:
		var key := String(genre_id)
		for aid in buttons.keys():
			var card := buttons[aid] as Control
			card.visible = (key == "all") or (String(genres_by_id.get(aid, "fantasy")) == key)

	genre_pills.segment_selected.connect(
		func(id: StringName) -> void:
			AudioManager.play(&"tick")
			apply_genre.call(id)
	)

	return {
		"pane": pane,
		"buttons": buttons,
		"surprise_button": surprise_btn,
		"genre_pills": genre_pills,
		"apply_genre": apply_genre,
	}


## Builds Tab 2: ONLY the 7 concise body-type sliders from SLIDER_DEFS + Reset body.
static func build_body_pane(on_slider: Callable, on_reset: Callable) -> Dictionary:
	var pane := _pane_box("BodyTypePane")
	var reset_btn := _pane_action_button(
		"ResetBodyButton",
		"Reset body",
		"restore",
		"Reset all seven body sliders to balanced defaults",
		on_reset
	)
	pane.add_child(_title_row("Body", reset_btn))
	pane.add_child(
		_caption("Seven macro proportions shape your hero while keeping tabletop miniature scale.")
	)

	var rows: Dictionary = {}
	for def in CharacterCreatorRecipe.SLIDER_DEFS:
		var sid := String(def.id)
		var row := PropertyRow.new()
		row.name = String(def.label).replace(" ", "") + "Row"
		row.label = String(def.label)
		row.min_value = float(def.min)
		row.max_value = float(def.max)
		row.step = float(def.step)
		row.hint_low = String(def.low_label)
		row.hint_high = String(def.high_label)
		if def.has("mid_label"):
			row.ticks = [{"value": 0.0, "label": String(def.mid_label)}]
		row.label_min_width = SLIDER_LABEL_WIDTH
		row.value_changed.connect(func(v: float) -> void: on_slider.call(sid, v))
		pane.add_child(row)
		rows[sid] = row

	return {"pane": pane, "rows": rows, "reset_button": reset_btn}


## Builds Tab 6: 9 semantic painted swatch rows + Face Mark tint + custom ColorPickerButton.
static func build_colors_pane(on_color: Callable) -> Dictionary:
	var moods: Variant = load(MOODS_PATH)
	var pane := _pane_box("ColorsPane")
	pane.add_child(_title_row("Colors", null))
	pane.add_child(_caption("Pick a curated painted tone or tune any custom shade."))

	var swatch_rows: Dictionary = {}
	var pickers: Dictionary = {}
	for cdef in CharacterCreatorRecipe.COLOR_SLOTS:
		var cid := String(cdef.id)
		var label_text := String(cdef.label)
		var field := VBoxContainer.new()
		field.name = cid.capitalize().replace(" ", "") + "ColorField"
		field.theme_type_variation = &"BoxContainerTight"
		field.mouse_filter = Control.MOUSE_FILTER_IGNORE
		field.add_child(_caption(label_text))

		var row := HBoxContainer.new()
		row.name = "Row"
		row.theme_type_variation = &"BoxContainerSnug"
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE

		var tiles := TileRow.new()
		tiles.name = "Swatches"
		tiles.photo_icons = true
		tiles.tile_min_size = SWATCH_TILE_SIZE
		var swatches: Array = cdef.swatches
		var row_cols := mini(swatches.size(), SWATCH_MAX_COLS)
		var row_lines := ceili(float(swatches.size()) / float(maxi(row_cols, 1)))
		tiles.custom_minimum_size = Vector2(
			float(row_cols) * SWATCH_TILE_SIZE.x + float(maxi(row_cols - 1, 0)) * SWATCH_GAP_PX,
			float(row_lines) * SWATCH_TILE_SIZE.y + float(maxi(row_lines - 1, 0)) * SWATCH_GAP_PX
		)
		tiles.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		for hex_v in swatches:
			var hex := String(hex_v).strip_edges().to_lower()
			var tile := tiles.add_tile(StringName(hex), "", "", hex, moods.swatch_texture(hex))
			tile.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
		tiles.selection_changed.connect(
			func(id: StringName) -> void: on_color.call(cid, String(id))
		)
		row.add_child(tiles)

		var sep := VSeparator.new()
		sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(sep)

		var picker := _custom_color_picker(cid, label_text, on_color)
		row.add_child(picker)

		var custom_lbl := Label.new()
		custom_lbl.name = "CustomLabel"
		custom_lbl.text = "Custom"
		custom_lbl.theme_type_variation = &"Caption"
		custom_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(custom_lbl)

		field.add_child(row)
		pane.add_child(field)
		swatch_rows[cid] = tiles
		pickers[cid] = picker

	return {"pane": pane, "swatch_rows": swatch_rows, "pickers": pickers}


## Builds Tab 7: Tabletop stance picker + sculpted Miniature Base selector.
static func build_stance_pane(on_stance: Callable, on_base: Callable) -> Dictionary:
	var pane := _pane_box("StanceBasePane")
	pane.add_child(_title_row("Stance & Base", null))

	pane.add_child(_caption("Tabletop stance"))
	var seated_note := _caption("Seated in Mobility Chair — upper-body stances auto-adapt.")
	seated_note.name = "SeatedStanceNote"
	seated_note.visible = false
	pane.add_child(seated_note)
	var stance_tiles := TileRow.new()
	stance_tiles.name = "StanceTiles"
	stance_tiles.columns = 2
	stance_tiles.tile_min_size = STANCE_TILE_SIZE
	stance_tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for sdef in CharacterCreatorRecipe.STANCE_DEFS:
		var sid := String(sdef.id)
		stance_tiles.add_tile(StringName(sid), String(sdef.label), "", String(sdef.label))
	stance_tiles.selection_changed.connect(func(id: StringName) -> void: on_stance.call(String(id)))
	pane.add_child(stance_tiles)

	pane.add_child(HSeparator.new())

	pane.add_child(_caption("Miniature base"))
	var base_tiles := TileRow.new()
	base_tiles.name = "BaseTiles"
	base_tiles.columns = 2
	base_tiles.tile_min_size = BASE_TILE_SIZE
	base_tiles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for bdef in CharacterCreatorRecipe.BASE_STYLE_DEFS:
		var bid := String(bdef.id)
		var icon_name := String(BASE_ICONS.get(bid, "stone"))
		base_tiles.add_tile(StringName(bid), String(bdef.label), icon_name, String(bdef.label))
	base_tiles.selection_changed.connect(func(id: StringName) -> void: on_base.call(String(id)))
	pane.add_child(base_tiles)

	return {
		"pane": pane,
		"stance_tiles": stance_tiles,
		"base_tiles": base_tiles,
		"seated_stance_note": seated_note,
	}


static func _pane_box(node_name: String) -> VBoxContainer:
	var pane := VBoxContainer.new()
	pane.name = node_name
	pane.theme_type_variation = &"BoxContainerSnug"
	pane.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return pane


static func _title_row(title: String, trailing: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.name = "TitleRow"
	row.theme_type_variation = &"BoxContainerSnug"
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var label := Label.new()
	label.name = "Title"
	label.text = title
	label.theme_type_variation = &"H3"
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(label)
	if trailing != null:
		row.add_child(trailing)
	return row


static func _pane_action_button(
	node_name: String,
	label: String,
	icon_name: String,
	tooltip: String,
	callback: Callable,
) -> Button:
	var btn := Button.new()
	btn.name = node_name
	btn.text = label
	btn.icon = IconButton.load_icon(icon_name)
	btn.tooltip_text = tooltip
	btn.theme_type_variation = &"Tile"
	btn.custom_minimum_size = Vector2(0.0, PANE_ACTION_MIN_H)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.pressed.connect(callback)
	return btn


static func _caption(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


static func _archetype_card(arch: Dictionary, group: ButtonGroup, on_pick: Callable) -> Button:
	var aid := String(arch.id)
	var card := Button.new()
	card.name = "Archetype_" + aid
	card.toggle_mode = true
	card.button_group = group
	card.theme_type_variation = &"PictureTile"
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.custom_minimum_size = Vector2(0.0, ARCHETYPE_CARD_MIN_H)
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	card.focus_mode = Control.FOCUS_NONE
	card.tooltip_text = String(arch.description)
	card.set_meta("ui_silent", true)

	var margin := MarginContainer.new()
	margin.name = "Pad"
	margin.theme_type_variation = &"CardText"
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.offset_left = ARCHETYPE_RING_INSET_X
	margin.offset_top = ARCHETYPE_RING_INSET_TOP
	margin.offset_right = -ARCHETYPE_RING_INSET_X
	margin.offset_bottom = -ARCHETYPE_RING_INSET_BOTTOM
	card.add_child(margin)
	PickRingOverlay.attach(card)

	var col := VBoxContainer.new()
	col.name = "Column"
	col.theme_type_variation = &"BoxContainerTight"
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(col)

	var top := HBoxContainer.new()
	top.name = "Top"
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(top)

	var title := Label.new()
	title.name = "Title"
	title.text = String(arch.label)
	title.theme_type_variation = &"H3"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top.add_child(title)

	var cdict: Dictionary = arch.get("colors", {})
	var dots: Array[Color] = [
		Color.html(String(cdict.get("primary", "#28478a"))),
		Color.html(String(cdict.get("accent", "#e0b842"))),
		Color.html(String(cdict.get("skin", "#d6ab8c"))),
	]
	top.add_child(PaletteDots.new(dots))

	var desc := Label.new()
	desc.name = "Description"
	desc.text = String(arch.description)
	desc.theme_type_variation = &"Caption"
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(desc)

	card.toggled.connect(
		func(pressed: bool) -> void:
			if pressed:
				AudioManager.play(&"tick")
				on_pick.call(aid)
	)
	return card


static func _custom_color_picker(
	cid: String, label_text: String, on_color: Callable
) -> ColorPickerButton:
	var picker := ColorPickerButton.new()
	picker.name = "CustomColor"
	picker.theme_type_variation = &"Tile"
	picker.edit_alpha = false
	picker.custom_minimum_size = SWATCH_TILE_SIZE
	picker.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	picker.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	picker.tooltip_text = "Custom %s color" % label_text.to_lower()
	var swatch_box := StyleBoxFlat.new()
	swatch_box.set_corner_radius_all(PICKER_RADIUS)
	picker.draw.connect(
		func() -> void:
			swatch_box.bg_color = picker.color
			var rim := Vector2(PICKER_RIM, PICKER_RIM)
			var rect := Rect2(rim, (picker.size - rim * 2.0).max(Vector2.ZERO))
			picker.draw_style_box(swatch_box, rect)
	)
	picker.color_changed.connect(
		func(c: Color) -> void: on_color.call(cid, CharacterCreatorRecipe.color_to_hex(c))
	)
	return picker
