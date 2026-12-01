class_name SwatchFrame
extends Control

## The mix's round swatch frame over a picture tile (UI mix card 4, the Paint choices): the tile's
## square picture (today's albedo crop, SwatchTextures.palette_thumbnail) shows as a disc, its
## corners laid over in the card's own surface, with a thin rim round it and, while the tile is
## picked, the ink ring a step outside the rim (the mix's pick for a choice, about 3 px clear of
## the disc). The tile draws no box of its own: the disc and the ring are the whole tile but its
## word. The mock's flat colour dabs are not built (the owner: "aren't super indicative").
##
## Model. attach() empties the tile's styleboxes (keeping TOP px above the picture for the ring)
## and adds this as its last child; it redraws whenever the tile does (pressed, hover, disabled).

const NODE_NAME := &"SwatchFrame"
## Room above the picture, so the ring stays on the tile.
const TOP := 6.0
## The rim round the disc, the ink ring's width and its gap outside the disc.
const RIM := 1.5
const RING := 3.0
const RING_GAP := 3.0
## Points per quarter of the corner masks.
const ARC_POINTS := 12
## How far the masks reach past the picture and the disc, px.
const MASK_SPILL := 3.0


## Gives `tile` the round frame (once) and returns it.
static func attach(tile: Button) -> SwatchFrame:
	var existing := tile.get_node_or_null(NodePath(String(NODE_NAME))) as SwatchFrame
	if existing != null:
		return existing
	for state: StringName in [&"normal", &"hover", &"pressed", &"hover_pressed", &"disabled"]:
		var empty := StyleBoxEmpty.new()
		empty.content_margin_top = TOP
		tile.add_theme_stylebox_override(state, empty)
	var square_ring := tile.get_node_or_null(NodePath(String(PickRingOverlay.NODE_NAME)))
	if square_ring != null:
		(square_ring as CanvasItem).visible = false
	var frame := SwatchFrame.new()
	frame.name = NODE_NAME
	tile.add_child(frame)
	return frame


## The disc's centre and radius in the tile's coordinates for a picture of `picture` px drawn at
## the top centre of a tile `tile_w` wide. Pure.
static func disc_of(tile_w: float, picture: Vector2) -> Dictionary:
	var side := minf(picture.x, picture.y)
	return {"centre": Vector2(tile_w * 0.5, TOP + picture.y * 0.5), "radius": side * 0.5}


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var tile := get_parent() as Button
	if tile != null:
		tile.draw.connect(queue_redraw)


func _draw() -> void:
	var tile := get_parent() as Button
	if tile == null or tile.icon == null:
		return
	var disc := disc_of(size.x, tile.icon.get_size())
	var centre: Vector2 = disc["centre"]
	var radius: float = disc["radius"]
	var half := tile.icon.get_size() * 0.5
	var surface := ThemeColors.of(self, ThemeColors.SURFACE)
	# Each corner of the square picture outside the disc, in the card's surface.
	for quarter in 4:
		var from := PI + quarter * PI * 0.5
		var corner := centre + Vector2(
			half.x * (-1.0 if quarter == 0 or quarter == 3 else 1.0),
			half.y * (-1.0 if quarter < 2 else 1.0)
		)
		# The corner point a little past the picture's, so a picture the button draws a pixel off
		# its centre leaves no edge showing (round 2: a dark line by each disc's left side).
		corner += (corner - centre).sign() * MASK_SPILL
		var points := PackedVector2Array([corner])
		for i in ARC_POINTS + 1:
			points.append(centre + Vector2.from_angle(from + PI * 0.5 * i / ARC_POINTS) * radius)
		draw_colored_polygon(points, surface)
	# A band of the surface just outside the disc covers the same sliver where no corner reaches.
	draw_arc(centre, radius + MASK_SPILL * 0.5, 0.0, TAU, 64, surface, MASK_SPILL, true)
	var rim := ThemeColors.of(self, ThemeColors.EDGE)
	draw_arc(centre, radius - RIM * 0.5, 0.0, TAU, 64, rim, RIM, true)
	if tile.button_pressed and not tile.disabled:
		var ring_r := radius + RING_GAP + RING * 0.5
		var ink := ThemeColors.of(self, ThemeColors.SELECTED)
		draw_arc(centre, ring_r, 0.0, TAU, 72, ink, RING, true)
