class_name LightToolPane
extends VBoxContainer

## The Light tool's pane in AuthoringPanel: the lead line, four picture tiles (Torch, Lamp, Hearth,
## Daylight) under the caption "Next light" (what a press places) or "This light" (a picked light,
## whose kind a tile changes), and Delete light, a pebble that is the house's tan off pill while
## nothing is picked. Under an open-sky mood one caption line under the tiles says where lights
## show (follow_sky). What a press does is said at the hand, in the hint row (LightBrush).
##
## Each tile's picture is an engine crop of its kind lit in the test dungeon under the dark mood,
## with its source in it (PICTURE_DIR, cropped from a windowed render job's frame at PICTURE's
## size); a kind without one falls back to a picture of its pool drawn in code. Built in
## code; every interactive Control is named. Nothing in the pane is wider than the card: the tiles'
## least width is small and TileRow shares the row's width among them.

## A kind tile was picked (MapLightIO.KINDS).
signal kind_selected(kind: String)
## The Delete button was pressed.
signal delete_requested

## The engine crops, one `<kind>.png` each.
const PICTURE_DIR := "res://assets/light_tiles/"
## A tile's least size: four share the card's inner width (about 310 px at 1280x720).
const TILE_SIZE := Vector2(56, 82)
## The drawn fallback picture's size, and the crops' (the job writes them at this size).
const PICTURE := Vector2i(56, 44)
const CORNER_PX := 6
const LABELS := {"torch": "Torch", "lamp": "Lamp", "hearth": "Hearth", "shaft": "Daylight"}
const TIPS := {
	"torch": "A torch: a warm fan of light. Set by a wall, it hangs on the wall",
	"lamp": "A lamp: a lantern's round warm pool",
	"hearth": "A hearth: a fire's wide warm floor",
	"shaft": "Daylight: a pale patch falling from above",
}
const NEXT_CAPTION := "Next light"
const PICKED_CAPTION := "This light"
const OPEN_SKY := "Lights glow indoors and outdoors at dusk or night."

var kinds: TileField
var delete_button: Pebble
var sky_note: Label

var _sky: LightPoolField = null


func _init() -> void:
	name = "LightPane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	theme_type_variation = &"BoxContainerSnug"
	var header := MenuHeader.new()
	header.name = "LightHeader"
	var tool := ToolRegistry.find(LightTool.ID)
	header.setup(tool.label, tool.summary)
	add_child(header)
	kinds = TileField.new()
	kinds.name = "LightKindField"
	kinds.caption = NEXT_CAPTION
	kinds.tiles.photo_icons = true
	kinds.tiles.tile_min_size = TILE_SIZE
	kinds.tiles.columns = 4
	for k in MapLightIO.KINDS:
		kinds.tiles.add_tile(StringName(k), LABELS[k], "", TIPS[k], picture(k))
	kinds.tiles.select(&"torch")
	kinds.tiles.selection_changed.connect(
		func(id: StringName) -> void: kind_selected.emit(String(id))
	)
	add_child(kinds)
	sky_note = Label.new()
	sky_note.name = "LightSkyNote"
	sky_note.text = OPEN_SKY
	sky_note.theme_type_variation = &"Caption"
	sky_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sky_note.custom_minimum_size = Vector2(1, 0)
	sky_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sky_note.visible = false
	add_child(sky_note)
	delete_button = Pebble.make("Delete light", "x")
	delete_button.name = "LightDelete"
	# The tan plate when off (Pebble.on_desk): an off action reads off, never brighter than live.
	delete_button.on_desk = true
	delete_button.disabled = true
	delete_button.hint = "Pick a light to delete it."
	delete_button.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	delete_button.pressed.connect(func() -> void: delete_requested.emit())
	add_child(delete_button)
	set_process(false)


func _process(_delta: float) -> void:
	if _sky != null:
		sky_note.visible = not _sky.is_active()


## Shows the open-sky caption while `field` does not read the pools (an open-sky mood).
func follow_sky(field: LightPoolField) -> void:
	_sky = field
	set_process(field != null)
	_process(0.0)


## Shows `kind`'s tile picked, without emitting kind_selected.
func select_kind(kind: String) -> void:
	kinds.tiles.select(StringName(kind))


## Follows the pick: light `id` (or -1) of `kind`: the caption, the picked tile and Delete.
func show_picked(id: int, kind: String) -> void:
	delete_button.disabled = id < 0
	delete_button.hint = (
		"Pick a light to delete it." if id < 0 else "Delete the picked light (Delete)"
	)
	kinds.caption = PICKED_CAPTION if id >= 0 else NEXT_CAPTION
	select_kind(kind)


## `kind`'s tile picture: its engine crop (PICTURE_DIR), else drawn().
static func picture(kind: String) -> Texture2D:
	var path := PICTURE_DIR + kind + ".png"
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	return drawn(kind)


## The fallback picture of `kind`'s pool on a dark floor, rounded: its preset's colour, strength
## and reach. Pure.
static func drawn(kind: String) -> ImageTexture:
	var p: Dictionary = MapLightIO.PRESETS[kind]
	var color: Color = p["color"]
	var reach := float(p["radius"]) / 6.2 * PICTURE.y * 0.62
	var firm := float(LightPoolField.KINDS.get(kind, {}).get("firm", 0.0))
	var img := Image.create(PICTURE.x, PICTURE.y, false, Image.FORMAT_RGBA8)
	var center := Vector2(PICTURE.x * 0.5, PICTURE.y * 0.56)
	for y in PICTURE.y:
		for x in PICTURE.x:
			var d := Vector2(x + 0.5 - center.x, (y + 0.5 - center.y) * 1.45).length() / reach
			var w := clampf(1.0 - d, 0.0, 1.0)
			w = lerpf(w, smoothstep(0.0, 0.12, 1.0 - d), firm) * float(p["strength"])
			img.set_pixel(
				x, y, LightMarks.DARK.lightened(0.07).lerp(color, smoothstep(0.0, 0.35, w))
			)
	return ImageTexture.create_from_image(RoomToolPane.rounded(img, CORNER_PX))
