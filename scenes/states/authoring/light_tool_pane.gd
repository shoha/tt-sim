class_name LightToolPane
extends VBoxContainer

## The Light tool's pane in AuthoringPanel: four picture tiles, Torch, Lamp, Hearth and Daylight,
## each a picture of the pool its kind lays on a dark floor (its colour, its reach against the
## others', a fire's soft rim or a shaft's firm patch), and the Delete button, enabled while a
## light is picked. Nothing else: what a press does is said at the hand, in the hint row
## (LightBrush). Built in code; every interactive Control is named.

## A kind tile was picked (MapLightIO.KINDS).
signal kind_selected(kind: String)
## The Delete button was pressed.
signal delete_requested

const TILE_SIZE := Vector2(72, 76)
const PICTURE := Vector2i(64, 48)
const LABELS := {"torch": "Torch", "lamp": "Lamp", "hearth": "Hearth", "shaft": "Daylight"}
const TIPS := {
	"torch": "A torch: a small warm pool. Set by a wall, it hangs on the wall",
	"lamp": "A lamp: a round warm pool",
	"hearth": "A hearth: a large fire's pool, breathing at its edge",
	"shaft": "Daylight: a firm pale patch falling from above",
}

var kinds: TileField
var delete_button: Button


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
	kinds.caption = "Light"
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
	delete_button = Button.new()
	delete_button.name = "LightDelete"
	delete_button.text = "Delete light"
	delete_button.disabled = true
	delete_button.tooltip_text = "Remove the picked light (Delete)"
	delete_button.pressed.connect(func() -> void: delete_requested.emit())
	add_child(delete_button)


## Shows `kind`'s tile picked, without emitting kind_selected.
func select_kind(kind: String) -> void:
	kinds.tiles.select(StringName(kind))


## Enables Delete while a light is picked (`id` >= 0).
func show_picked(id: int) -> void:
	delete_button.disabled = id < 0


## The picture of `kind`'s pool on the dark floor: its preset's colour, strength and reach (the
## largest preset fills the picture), a fire's soft wide rim, a shaft's firm patch. Pure.
static func picture(kind: String) -> ImageTexture:
	var p: Dictionary = MapLightIO.PRESETS[kind]
	var color: Color = p["color"]
	var reach := float(p["radius"]) / 6.2 * PICTURE.y * 0.62
	var firm := float(LightPoolField.KINDS.get(kind, {}).get("firm", 0.0))
	var img := Image.create(PICTURE.x, PICTURE.y, false, Image.FORMAT_RGBA8)
	var center := Vector2(PICTURE.x * 0.5, PICTURE.y * 0.56)
	for y in PICTURE.y:
		for x in PICTURE.x:
			# The floor is seen from above at a slant: the pool is an ellipse, flatter in y.
			var d := Vector2(x + 0.5 - center.x, (y + 0.5 - center.y) * 1.45).length() / reach
			var w := clampf(1.0 - d, 0.0, 1.0)
			w = lerpf(w, smoothstep(0.0, 0.12, 1.0 - d), firm) * float(p["strength"])
			var lit := LightMarks.DARK.lightened(0.07).lerp(color, smoothstep(0.0, 0.35, w))
			var core := LightMarks.FLAME.lightened(0.55) if kind != "shaft" else color.lightened(0.3)
			lit = lit.lerp(core, smoothstep(0.55, 0.95, w) * 0.7)
			img.set_pixel(x, y, lit)
	return ImageTexture.create_from_image(img)
