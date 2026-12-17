class_name RoomToolPane
extends VBoxContainer

## The Rooms tool's pane in AuthoringPanel (docs/systems/rooms.md "The tool"). On a map without an
## enclosed floor it is an empty state with one action, "Fill the map with rock". With a floor:
## the wall style as two picture tiles (Masonry, Plaster), captioned "Next room's walls" with
## nothing picked and "This room's walls" with a room picked (restyled at once), and the Delete
## button, always there and disabled while nothing is picked. The pane has a fixed lead and a
## fixed height: nothing in it moves while the pointer moves over the world, since what a press
## will do is in the bottom hint row (RoomBrush.key_chips). The tiles' pictures are drawn in code
## from the walls' own tones, with rounded corners. The gestures are on the map; nothing here is a
## number. Built in code; every interactive Control is named.

## "Fill the map with rock" was pressed.
signal start_requested
## A wall style tile was picked ("masonry" or "plaster").
signal style_selected(wall: String)
## The picked room or corridor's Delete was pressed.
signal delete_requested

const TILE_SIZE := Vector2(72, 64)
const SWATCH_PX := Vector2i(96, 64)
const CORNER_PX := 8
const STYLE_TILES: Array[Dictionary] = [
	{
		"wall": "masonry",
		"id": &"room_wall_masonry",
		"label": "Masonry",
		"tooltip": "Masonry: big dressed stone blocks, a dungeon's walls",
	},
	{
		"wall": "plaster",
		"id": &"room_wall_plaster",
		"label": "Plaster",
		"tooltip": "Plaster: pale panels between dark timbers, a cellar's or an inn's walls",
	},
]
const EMPTY_TITLE := "No rooms yet"
const EMPTY_NOTE := (
	"Rooms are carved out of solid rock. This covers the whole map; Undo brings it back."
)
const START := "Fill the map with rock"
const NEXT_CAPTION := "Next room's walls"
const PICKED_CAPTION := "This room's walls"
const CORRIDOR_CAPTION := "This corridor's walls"

var style_field: TileField
var start_button: Button
var delete_button: Button

var _empty: VBoxContainer
var _floor: VBoxContainer


func _init() -> void:
	name = "RoomPane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 8)
	var header := MenuHeader.new()
	header.name = "RoomHeader"
	header.setup("Rooms", "Carve rooms, corridors and doorways out of the rock.")
	add_child(header)
	_build_empty()
	_build_floor()
	show_state(false, "masonry", "")


func _build_empty() -> void:
	_empty = VBoxContainer.new()
	_empty.name = "RoomEmptyCard"
	_empty.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_empty.theme_type_variation = &"BoxContainerSnug"
	var picture := TextureRect.new()
	picture.name = "RoomEmptyIcon"
	picture.texture = IconButton.load_icon("wall")
	picture.custom_minimum_size = Vector2(48, 48)
	picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	picture.self_modulate = ThemeColors.of(self, ThemeColors.TEXT_SOFT)
	_empty.add_child(picture)
	var title := Label.new()
	title.name = "RoomEmptyTitle"
	title.text = EMPTY_TITLE
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.add_child(title)
	var note := _caption("RoomEmptyNote", EMPTY_NOTE)
	note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.add_child(note)
	start_button = Button.new()
	start_button.name = "RoomStartButton"
	start_button.text = START
	start_button.theme_type_variation = &"Primary"
	start_button.tooltip_text = EMPTY_NOTE
	start_button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	start_button.pressed.connect(func() -> void: start_requested.emit())
	_empty.add_child(start_button)
	add_child(_empty)


func _build_floor() -> void:
	_floor = VBoxContainer.new()
	_floor.name = "RoomFloor"
	_floor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_floor.add_theme_constant_override("separation", 8)
	style_field = TileField.new()
	style_field.name = "RoomStyleField"
	style_field.caption = NEXT_CAPTION
	style_field.tiles.photo_icons = true
	style_field.tiles.tile_min_size = TILE_SIZE
	style_field.tiles.columns = STYLE_TILES.size()
	for tile in STYLE_TILES:
		style_field.tiles.add_tile(
			tile.id,
			String(tile.label),
			"",
			String(tile.tooltip),
			swatch(String(tile.wall))
		)
	style_field.tiles.selection_changed.connect(
		func(id: StringName) -> void:
			for tile in STYLE_TILES:
				if tile.id == id:
					style_selected.emit(String(tile.wall))
	)
	_floor.add_child(style_field)
	delete_button = Button.new()
	delete_button.name = "RoomDeleteButton"
	delete_button.text = "Delete room"
	delete_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	delete_button.pressed.connect(func() -> void: delete_requested.emit())
	_floor.add_child(delete_button)
	add_child(_floor)


## Shows the pane for a map with (`has_floor`) or without a floor, wall style `wall` picked and the
## picked thing (`picked`: "room", "corridor" or "" for none). Only words and the button's state
## change; nothing is shown or hidden on a floor, so the pane keeps its height.
func show_state(has_floor: bool, wall: String, picked: String) -> void:
	_empty.visible = not has_floor
	_floor.visible = has_floor
	for tile in STYLE_TILES:
		if String(tile.wall) == wall:
			style_field.tiles.select(tile.id)
	match picked:
		"room":
			style_field.caption = PICKED_CAPTION
		"corridor":
			style_field.caption = CORRIDOR_CAPTION
		_:
			style_field.caption = NEXT_CAPTION
	delete_button.text = "Delete corridor" if picked == "corridor" else "Delete room"
	delete_button.disabled = picked == ""
	delete_button.tooltip_text = (
		"Pick a room or corridor to delete it."
		if picked == ""
		else "Delete the picked %s (Delete). Undo brings it back." % picked
	)


## A small drawn picture of wall style `wall` with rounded corners: masonry as staggered courses of
## large blocks with darker joints, plaster as pale panels between dark timbers, in the walls' own
## lit tones (RoomView.WALL_KINDS).
static func swatch(wall: String) -> ImageTexture:
	var img := Image.create(SWATCH_PX.x, SWATCH_PX.y, false, Image.FORMAT_RGBA8)
	if wall == "plaster":
		var panel: Color = RoomView.WALL_KINDS["plaster"][0]
		var wood: Color = RoomView.WALL_KINDS["wood"][0]
		img.fill(panel)
		for x in [0, 30, 62, 92]:
			img.fill_rect(Rect2i(x, 0, 5, SWATCH_PX.y), wood)
		img.fill_rect(Rect2i(0, 0, SWATCH_PX.x, 5), wood)
		img.fill_rect(Rect2i(0, SWATCH_PX.y - 10, SWATCH_PX.x, 10), wood)
		img.fill_rect(Rect2i(35, 8, 26, 3), panel.lightened(0.12))
		return ImageTexture.create_from_image(rounded(img, CORNER_PX))
	var stone: Color = RoomView.WALL_KINDS["masonry"][0]
	img.fill(stone.darkened(0.45))
	var course := 16
	for row in SWATCH_PX.y / course + 1:
		var offset := 0 if row % 2 == 0 else -18
		var x := offset
		var k := row * 3
		while x < SWATCH_PX.x:
			var w := 30 + (k * 7) % 12
			var tone := stone.lightened(0.04 * ((k * 5) % 3)).darkened(0.05 * ((k * 3) % 2))
			img.fill_rect(Rect2i(x + 2, row * course + 2, w - 3, course - 3), tone)
			x += w
			k += 1
	return ImageTexture.create_from_image(rounded(img, CORNER_PX))


## `img` with its corners cut round at radius `r` pixels (transparent outside, a one-pixel soft
## edge), as the card pictures' rounded corners. Changes and returns `img`.
static func rounded(img: Image, r: int) -> Image:
	img.convert(Image.FORMAT_RGBA8)
	var w := img.get_width()
	var h := img.get_height()
	for y in h:
		for x in w:
			var cx := clampi(x, r, w - 1 - r)
			var cy := clampi(y, r, h - 1 - r)
			var d := Vector2(x - cx, y - cy).length()
			if d > r - 1.0:
				var c := img.get_pixel(x, y)
				c.a *= clampf(r - d, 0.0, 1.0)
				img.set_pixel(x, y, c)
	return img


func _caption(node_name: String, text: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label
