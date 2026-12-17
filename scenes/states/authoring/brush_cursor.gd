class_name BrushCursor
extends RefCounted

## BrushTool's cursor: the overlay it is drawn on and the drawing every mode shares. The
## current BrushMode draws the cursor (BrushMode.draw_cursor) with these helpers; the default
## is draw_ring().
##
## The ring lies on the ground at the hit point with the brush radius, conforming to the
## ground (one downward ray per ring point, cached until the brush moves; with `live`, the
## document's own heights every frame, since the ground under a still ring moves while
## sculpting). It is drawn on its own layer (OVERLAY_LAYER) so it stays crisp above the lo-fi
## pass, as one stroke for every brush, at rest and in erase alike (ring_strokes()):
## the tint over a strong ink outline on a soft glow of the tint, the stroke every line tool's
## edge takes, so it reads on bright grass, flames and dark water in either lo-fi theme.
## That layer is under every panel and drawer: the ring belongs to the board, so the glass over
## the board covers it as it covers the ground (a ring on the measure overlay would lie over the
## glass).
## The tint is the mode's (BrushMode.cursor_tint). The ring is an outline only: a fill, drawn on
## this 2D layer, would veil the tree crowns standing in front of the ground it covers. An inner
## ring brightens as dwell builds strength, and a mode's readout (BrushMode.cursor_text) sits in
## a glass chip under the ring. fan_indices() serves the Bridge tool's stone ghosts, filled as
## fans because a conformed outline can cross itself.
## Under the canvas's own drawing lies a glow layer (glow_item()), blended premultiplied, where
## a fill lit by LineRibbon.lit_fill() adds light as well as covering (every line tool's ribbon
## fills there; the fire line's glows over green and a dark wood instead of graying); it is
## cleared at every drawing of the cursor, so what a mode lays there lasts one drawing as its
## lines do.

## Above the world viewport (LAYER_WORLD_VIEWPORT), under the drawers and panels
## (LAYER_GAMEPLAY_MENU, LAYER_AUTHORING), with the hint bar.
const OVERLAY_LAYER := Constants.LAYER_INPUT_HINTS
const RING_SEGMENTS := 48
## Ring points re-conform to the ground when the center moves this fraction of the radius.
const RING_REFRESH := 0.04
const DOWNCAST_HEIGHT := 200.0
## The center dot's under-disc (and the play events' own outlines).
const SHADOW_COLOR := Color(0.05, 0.04, 0.05, 0.55)
## The one erase tint, every brush's (Clear, a Paint, Water or Fire erase, a Bridge erase, a
## Place footing warning, a line tool's erase ribbon): a light salmon toward chalk-pink, so with
## the ink under it it holds 3:1 over flame yellow, a flame's core, ash, night water and bright
## grass (a deeper salmon such as #FF856B reads brown over flames and brick over ash, and a
## night-dimmed ribbon of it fell to about 1.9:1 over the water). An erase is never dimmed at night
## (LineRibbon.ERASE_STYLE), so it need not be lighter: #FFCEC4, light enough to hold 3:1
## dimmed, read near-white beside Thin's cream and Paint's tan rings.
const CLEAR_TINT := Color("#FFB6A8")
## Every ring and every line tool's edge and chevron, lay and erase alike: the tint
## LINE_WIDTH px over INK at INK_ALPHA and INK_WIDTH px, on a glow of the tint at GLOW_ALPHA
## and GLOW_WIDTH px (rings and edges; a chevron has no glow). The ink holds a light tint at 3:1
## over bright ground; the tint holds over dark ground. A 2 px ring over the 0.55 shadow is a
## hairline under 3:1 over bright grass (persimmon about 2.4:1).
const LINE_WIDTH := 2.5
const INK_ALPHA := 0.85
const INK_WIDTH := 5.5
const GLOW_ALPHA := 0.3
const GLOW_WIDTH := 9.0
## The hidden arcs of an occluded ring (draw_occluded_ring): the tint at this share of its
## alpha, this many px wide, with no ink or glow, so they read as a trace behind the wall, not a
## ring on it.
const HIDDEN_ALPHA := 0.45
const HIDDEN_WIDTH := 1.25
## The glass accent: the brush is drawn over the live table, where ember is the action color.
const PLACE_TINT := ThemeColors.EMBER
## The readout under the ring: a glass chip as the rulers' (MapOverlayUtils.draw_chip), this
## far below the ring's lowest point.
const READOUT_GAP_PX := 14.0

## The control the cursor is drawn on, and the camera that projects it.
var canvas: Control = null
var camera: Camera3D = null

var _world_viewport: SubViewport = null
var _canvas_layer: CanvasLayer = null
var _glow_layer: Control = null
var _ring_world := PackedVector3Array()
var _ring_center: Vector3 = Vector3.INF
var _ring_radius: float = -1.0


## Triangle-fan indices filling a closed outline of `outline_count` points (the last one
## repeating the first, as the ring's do) around a center vertex at index `outline_count`:
## drawn with explicit indices, so it never needs triangulating. Pure.
static func fan_indices(outline_count: int) -> PackedInt32Array:
	var indices := PackedInt32Array()
	for i in outline_count - 1:
		indices.append_array([outline_count, i, i + 1])
	return indices


## Creates the overlay under `overlay_parent`, hidden; `on_draw` draws the cursor on `canvas`.
func setup(
	cam: Camera3D, viewport: SubViewport, overlay_parent: Node, on_draw: Callable
) -> void:
	camera = cam
	_world_viewport = viewport
	var overlay: Dictionary = MapOverlayUtils.create_overlay(
		overlay_parent, OVERLAY_LAYER, _on_canvas_draw.bind(on_draw)
	)
	_canvas_layer = overlay.canvas_layer
	canvas = overlay.draw_control
	_glow_layer = Control.new()
	_glow_layer.set_anchors_preset(Control.PRESET_FULL_RECT)
	_glow_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_glow_layer.show_behind_parent = true
	var blend := CanvasItemMaterial.new()
	blend.blend_mode = CanvasItemMaterial.BLEND_MODE_PREMULT_ALPHA
	_glow_layer.material = blend
	canvas.add_child(_glow_layer)
	_canvas_layer.visible = false


## The glow layer's canvas item (the class header), or an invalid RID before setup().
func glow_item() -> RID:
	return _glow_layer.get_canvas_item() if _glow_layer else RID()


func set_visible(visible: bool) -> void:
	if _canvas_layer:
		_canvas_layer.visible = visible


func redraw() -> void:
	if canvas:
		canvas.queue_redraw()


## Every drawing of the canvas: the glow layer cleared, then the cursor drawn (`on_draw`).
func _on_canvas_draw(on_draw: Callable) -> void:
	if _glow_layer:
		RenderingServer.canvas_item_clear(_glow_layer.get_canvas_item())
	on_draw.call()


## The brush ring at `brush.hit` with the stroke radius in `tint`, `text` under it when not
## "", conformed to the document's heights every frame when `live`.
func draw_ring(brush: BrushTool, tint: Color, text: String, live: bool) -> void:
	_conform_ring(brush, brush.hit, brush.mode.stroke_radius(brush), live)
	var outline := _project(_ring_world, Vector3.ZERO, 1.0)
	_stroke_ring(outline, tint)
	if brush.stroking:
		# The half-strength contour, brightening as dwell builds strength.
		var strength := clampf(brush.dwell / BrushTool.DWELL_MAX, 0.0, 1.0)
		var inner := _project(_ring_world, brush.hit, 0.54)
		canvas.draw_polyline(inner, Color(tint, 0.25 + 0.6 * strength), 1.5, true)
	var center := camera.unproject_position(brush.hit)
	canvas.draw_circle(center, 2.5, SHADOW_COLOR)
	canvas.draw_circle(center, 1.5, tint)
	if text != "":
		draw_readout(text, outline)


## Draws `text` in a glass chip (MapOverlayUtils.draw_chip: the hint bar's plum glass, chalk
## caption 14) just below the lowest point of `outline` on screen. A dark film would take the
## board's color (olive over leaves) and its 13 px text would be under the caption floor.
func draw_readout(text: String, outline: PackedVector2Array) -> void:
	if text == "" or outline.is_empty():
		return
	var bottom := -INF
	var center_x := 0.0
	for point in outline:
		bottom = maxf(bottom, point.y)
		center_x += point.x
	center_x /= float(outline.size())
	var size := MapOverlayUtils.chip_size(canvas, text)
	MapOverlayUtils.draw_chip(
		canvas, Vector2(center_x - size.x * 0.5, bottom + READOUT_GAP_PX - 4.0), text
	)


## A flat ring of world `radius` at `center` (a prop's footprint or the Place marker), in the
## ring's stroke. With `through` (the ring stands on a floor hidden behind a wall's stub) it is an
## outline seen through the stub: the glow and the ink whole, the line in dashes.
func draw_flat_ring(center: Vector3, radius: float, tint: Color, through: bool = false) -> void:
	var points := PackedVector2Array()
	for point in flat_ring_world(center, radius):
		points.append(camera.unproject_position(point))
	if not through:
		_stroke_ring(points, tint)
		return
	# The glow and the ink run whole under the dashes, as under every ring, so the hidden ring reads
	# as the same ring against a stub's pale top.
	var strokes := ring_strokes(tint)
	for stroke: Array in strokes.slice(0, 2):
		canvas.draw_polyline(points, stroke[0], stroke[1], true)
	var line: Array = strokes[2]
	for i in range(0, RING_SEGMENTS, 2):
		canvas.draw_polyline(PackedVector2Array([points[i], points[i + 1]]), line[0], line[1], true)


## The world points of a flat ring of `radius` at `center` (RING_SEGMENTS + 1, the last repeating
## the first), lifted 0.05 m off the ground. Pure.
static func flat_ring_world(center: Vector3, radius: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	for i in RING_SEGMENTS + 1:
		var angle := TAU * float(i % RING_SEGMENTS) / float(RING_SEGMENTS)
		out.append(center + Vector3(cos(angle) * radius, 0.05, sin(angle) * radius))
	return out


## A flat ring of world `radius` at `center` that a solid in front of it hides in part: `hidden`
## holds one flag per point of flat_ring_world (non-zero: a wall stands between the camera and that
## point). The seen arcs take the ring's whole stroke; the hidden arcs only a thin faint line of the
## tint (HIDDEN_ALPHA, HIDDEN_WIDTH), so the ring reads as lying behind the wall, as any solid would
## hide it, while its whole shape can still be found.
func draw_occluded_ring(
	center: Vector3, radius: float, tint: Color, hidden: PackedByteArray
) -> void:
	var world := flat_ring_world(center, radius)
	var points := PackedVector2Array()
	for point in world:
		points.append(camera.unproject_position(point))
	var trace := tint
	trace.a *= HIDDEN_ALPHA
	for run: Array in ring_runs(hidden):
		var arc := points.slice(int(run[0]), int(run[1]) + 1)
		if bool(run[2]):
			canvas.draw_polyline(arc, trace, HIDDEN_WIDTH, true)
		else:
			_stroke_ring(arc, tint)


## The runs of `hidden` (one flag per ring point, the last repeating the first) as
## [first index, last index, hidden] each, neighbouring runs sharing their end point, so the arcs
## drawn from them meet without a gap. Pure.
static func ring_runs(hidden: PackedByteArray) -> Array:
	var runs: Array = []
	if hidden.size() < 2:
		return runs
	var start := 0
	for i in range(1, hidden.size()):
		var seg_hidden := hidden[i - 1] != 0 and hidden[i] != 0
		var next_hidden := i < hidden.size() - 1 and hidden[i] != 0 and hidden[i + 1] != 0
		if i == hidden.size() - 1 or seg_hidden != next_hidden:
			runs.append([start, i, seg_hidden])
			start = i
	return runs


## Re-conforms the ring's world points to the ground when the brush moved or resized; with
## `live`, every frame from the document's heights (the ground moves under a still ring while
## sculpting, and the collision only catches up when the stroke ends).
func _conform_ring(brush: BrushTool, center: Vector3, radius: float, live: bool) -> void:
	if live:
		_ring_world.resize(RING_SEGMENTS + 1)
		for i in RING_SEGMENTS + 1:
			var angle := TAU * float(i % RING_SEGMENTS) / float(RING_SEGMENTS)
			var point := center + Vector3(cos(angle), 0.0, sin(angle)) * radius
			point.y = brush.editor.ground_height_at(point) + 0.05
			_ring_world[i] = point
		# Forces the cached path to re-conform when the tool changes.
		_ring_radius = -1.0
		return
	if (
		_ring_world.size() == RING_SEGMENTS + 1
		and is_equal_approx(radius, _ring_radius)
		and _ring_center.distance_to(center) < radius * RING_REFRESH
	):
		return
	_ring_center = center
	_ring_radius = radius
	_ring_world.resize(RING_SEGMENTS + 1)
	var space := _world_viewport.find_world_3d().direct_space_state
	for i in RING_SEGMENTS + 1:
		var angle := TAU * float(i % RING_SEGMENTS) / float(RING_SEGMENTS)
		var point := center + Vector3(cos(angle), 0.0, sin(angle)) * radius
		var ground := DragPlaceController.raycast_terrain_down(
			space, point, center.y + DOWNCAST_HEIGHT
		)
		_ring_world[i] = (ground if ground != Vector3.INF else point) + Vector3.UP * 0.05


## The ring's points on screen, scaled about `pivot` by `scale` (1: the ring itself).
func _project(points: PackedVector3Array, pivot: Vector3, scale: float) -> PackedVector2Array:
	var out := PackedVector2Array()
	for point in points:
		var at := point if scale == 1.0 else pivot + (point - pivot) * scale
		out.append(camera.unproject_position(at))
	return out


func _stroke_ring(points: PackedVector2Array, tint: Color) -> void:
	for stroke: Array in ring_strokes(tint):
		canvas.draw_polyline(points, stroke[0], stroke[1], true)


## A ring's strokes in `tint`, under to over, [color, width] each: the glow, the ink, the line
## (the class header; the stroke a line tool's edge takes, LineRibbon.STYLE). One weight for
## every tint, the erase salmon's as a lay's; a translucent tint fades its ink and glow with
## it. Pure.
static func ring_strokes(tint: Color) -> Array:
	var glow := tint
	glow.a = GLOW_ALPHA * tint.a
	var ink := ThemeColors.INK
	ink.a = INK_ALPHA * tint.a
	return [[glow, GLOW_WIDTH], [ink, INK_WIDTH], [tint, LINE_WIDTH]]
