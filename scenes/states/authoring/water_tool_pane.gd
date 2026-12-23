class_name WaterToolPane
extends VBoxContainer

## The Water tool's pane in AuthoringPanel: Ankle / Waist / Deep tiles with a hint
## line saying what the depth means for tokens, the Width row under the header, and an Advanced
## foldout with the flow speed (values hidden, like the other panes). The shape (River or Pond) is
## the hub's top tabs in AuthoringPanel (WaterTool.tabs; Tab on the board
## switches it too), so the authoring pane has no shape field; the Events pane (play) has no tabs
## and builds the pane with_shapes, adding the River and Pond tiles (ShapeField; select_shape()).
## No numbers in the main flow: the width is Shift+wheel, and the depth a tile. Where water cannot
## be made (a dressed Blender map, an older map) the hub's River and Pond tabs are disabled
## (AuthoringPanel.set_water_available), so this pane is not shown there. Built in code; every
## interactive Control is named.

## A tile was picked: the shape (WaterBrush.Shape, with_shapes only) or the depth (WaterBody.Depth).
signal shape_selected(shape: int)
signal depth_selected(depth: int)
## An Advanced row moved: the full width (meters) or the flow speed (WaterBody speed).
signal width_changed(width: float)
signal speed_changed(speed: float)
## Springs & Elevated authoring mode and parameters (wired via WaterTool.connect_pane).
signal feature_mode_selected(mode: int)
signal elevation_offset_changed(offset_m: float)
signal spring_max_depth_changed(max_depth_m: float)
signal waterfall_speed_changed(speed: float)

const TILE_SIZE := Vector2(64, 56)
const FEATURE_TILES: Array[Dictionary] = [
	{
		"mode": WaterBrush.FeatureMode.STANDARD,
		"id": &"water_mode_standard",
		"label": "Surface",
		"icon": "droplet",
		"hint": "Standard river or pond water carved into the ground.",
	},
	{
		"mode": WaterBrush.FeatureMode.SPRING_BASIN,
		"id": &"water_mode_spring",
		"label": "Spring Fill",
		"icon": "landform-valley",
		"hint": "Click a valley or depression to flood it up to its lowest spill saddle.",
	},
	{
		"mode": WaterBrush.FeatureMode.ELEVATED_POOL,
		"id": &"water_mode_elevated_pool",
		"label": "Elevated",
		"icon": "arrow-bar-up",
		"hint": "Click for an elevated pool or drag an aqueduct; Ctrl + click removes it.",
	},
	{
		"mode": WaterBrush.FeatureMode.BALLISTIC_WATERFALL,
		"id": &"water_mode_waterfall",
		"label": "Waterfall",
		"icon": "mist",
		"hint":
		"Click or drag from a brink to pour a ballistic waterfall; Ctrl + click removes it.",
	},
]
## The Shape field's tiles (ShapeField: the line shape first, its icons ShapeField's).
const SHAPE_TILES: Array[Dictionary] = [
	{
		"shape": WaterBrush.Shape.RIVER,
		"id": &"water_river",
		"label": "River",
		"tooltip":
		"Draw a river: it flows the way you draw it, always downhill; a steep drop makes a waterfall",
	},
	{
		"shape": WaterBrush.Shape.POND,
		"id": &"water_pond",
		"label": "Pond",
		"tooltip": "Paint a pond or a lake: still water in a basin",
	},
]
const DEPTH_TILES: Array[Dictionary] = [
	{
		"depth": WaterBody.Depth.ANKLE,
		"id": &"water_ankle",
		"label": "Ankle",
		"icon": "shoe",
		"hint": "Ankle deep: a stream tokens wade across.",
	},
	{
		"depth": WaterBody.Depth.WAIST,
		"id": &"water_waist",
		"label": "Waist",
		"icon": "walk",
		"hint": "Waist deep: tokens wade, slowly.",
	},
	{
		"depth": WaterBody.Depth.DEEP,
		"id": &"water_deep",
		"label": "Deep",
		"icon": "swimming",
		"hint": "Deep: tokens swim, floating at the surface.",
	},
]
## The lead says enough to start; HINT_MORE (behind "More") is the rest.
const HINT_RIVER := "Draw a river from where the water comes to where it goes."
const HINT_POND := "Paint an area to make a pond; start inside one to grow it."
const HINT_MORE := (
	"A river falls by itself over a steep drop. Start inside a pond to grow it. Shift + scroll or"
	+ " [ and ] set the width. Hold Ctrl as you press to erase water; the ground stays carved"
	+ " (Sculpt's Smooth fills a dry channel). Sculpting never makes or moves a waterfall:"
	+ " erase the river and draw it again. Tab switches the shape."
)

var shape_field: TileField
var depth_field: TileField
var feature_field: TileField
var features_foldout: Foldout

var _hint: Label
var _shape: int = WaterBrush.Shape.RIVER
var _feature_mode: int = WaterBrush.FeatureMode.STANDARD
## The pond's Size row (the panel hands it in; a river has its Width row instead).
var _pond_row: Control
var _more: Foldout
var _depth_hint: Label
var _feature_hint: Label
var _width_row: PropertyRow
var _speed_row: PropertyRow
var _elevation_row: PropertyRow
var _spring_depth_row: PropertyRow
var _waterfall_speed_row: PropertyRow
## In Paint's order (use_paint_order): the lead lives in More at the foot.
var _paint_order := false


func _init(with_shapes: bool = false) -> void:
	name = "WaterPane"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 8)
	var header := MenuHeader.new()
	header.name = "WaterHeader"
	header.setup("Water", "Rivers, streams and ponds.")
	add_child(header)
	# One lead, then the width (or the pond's size) and the rest behind More.
	_hint = _caption("WaterHint", HINT_RIVER)
	add_child(_hint)
	add_child(_width())
	_more = AuthoringChrome.more_foldout("WaterHintMore", HINT_MORE)
	add_child(_more)
	if with_shapes:
		shape_field = ShapeField.build("WaterShapeField", SHAPE_TILES[0], SHAPE_TILES[1])
		shape_field.tiles.select(&"water_river")
		shape_field.tiles.selection_changed.connect(
			func(id: StringName) -> void:
				for tile in SHAPE_TILES:
					if tile.id == id:
						show_shape(int(tile.shape))
						shape_selected.emit(int(tile.shape))
		)
		add_child(shape_field)
	depth_field = _tiles("WaterDepthField", "Depth", DEPTH_TILES, "hint")
	depth_field.tiles.selection_changed.connect(
		func(id: StringName) -> void:
			for tile in DEPTH_TILES:
				if tile.id == id:
					_depth_hint.text = String(tile.hint)
					depth_selected.emit(int(tile.depth))
	)
	add_child(depth_field)
	_depth_hint = _caption("WaterDepthHint", "")
	add_child(_depth_hint)
	select_depth(WaterBody.Depth.WAIST)
	add_child(_advanced())
	add_child(_features())
	if with_shapes:
		# Play-mode EventsPane wires River/Pond only; hide authoring-only Springs & Elevated controls.
		features_foldout.visible = false
	select_feature_mode(WaterBrush.FeatureMode.STANDARD)


## Takes the pond's Size row (built by the panel, which keeps it following the brush) and puts it
## where the river's Width row is, shown only on the Pond tab.
func set_pond_row(row: Control) -> void:
	_pond_row = row
	add_child(row)
	move_child(row, _width_row.get_index() + 1)  # in the river's place, before More
	show_shape(_shape)


## Puts the pane in Paint's order (the authoring panel's pane only, the play
## Events pane keeps the order above): the header hidden (the card's title row names the tool), the
## depth tiles and their hint, the width (or the pond's size) row, Advanced, then More at the foot
## holding the lead. Call after set_pond_row.
func use_paint_order() -> void:
	_paint_order = true
	var header := get_child(0) as Control
	header.visible = false
	var order: Array[Node] = [header, depth_field, _depth_hint, _width_row]
	if _pond_row != null:
		order.append(_pond_row)
	order.append(get_node(^"WaterAdvanced"))
	order.append(features_foldout)
	order.append(_more)
	for i in order.size():
		move_child(order[i], i)
	_place_hint()


## What the pane shows for `shape` (RIVER or POND): its own lead, and the river's Width slider only
## on River (a pond has the Size slider: a brush radius, not a channel).
func show_shape(shape: int) -> void:
	_shape = shape
	var river := shape == WaterBrush.Shape.RIVER
	_width_row.visible = river or _pond_row == null
	if _pond_row != null:
		_pond_row.visible = not river
	_hint.text = HINT_RIVER if river else HINT_POND


## Selects a shape tile without emitting shape_selected (a pane built with_shapes).
func select_shape(shape: int) -> void:
	show_shape(shape)
	if shape_field == null:
		return
	for tile in SHAPE_TILES:
		if int(tile.shape) == shape:
			shape_field.tiles.select(tile.id)


## Selects a depth tile (and its hint) without emitting depth_selected.
func select_depth(depth: int) -> void:
	for tile in DEPTH_TILES:
		if int(tile.depth) == depth:
			depth_field.tiles.select(tile.id)
			_depth_hint.text = String(tile.hint)


## Shows the exact width (meters, the full channel) and flow, without signals.
func set_values(width: float, speed: float) -> void:
	_width_row.set_value_no_signal(width)
	_speed_row.set_value_no_signal(speed)


## Selects a Springs & Elevated feature mode without emitting feature_mode_selected.
func select_feature_mode(mode: int) -> void:
	_feature_mode = mode
	if feature_field != null:
		for tile in FEATURE_TILES:
			if int(tile.mode) == mode:
				feature_field.tiles.select(tile.id)
				if _feature_hint != null:
					_feature_hint.text = String(tile.hint)
				break
	_update_feature_rows()


## Current Springs & Elevated feature mode (WaterBrush.FeatureMode).
func get_feature_mode() -> int:
	return _feature_mode


## Updates the Springs & Elevated parameter sliders without emitting signals.
func set_feature_values(elevation_m: float, spring_depth_m: float, waterfall_speed: float) -> void:
	if _elevation_row != null:
		_elevation_row.set_value_no_signal(elevation_m)
	if _spring_depth_row != null:
		_spring_depth_row.set_value_no_signal(spring_depth_m)
	if _waterfall_speed_row != null:
		_waterfall_speed_row.set_value_no_signal(waterfall_speed)


## In Paint's order the lead lives in More at the foot, first.
func _place_hint() -> void:
	if not _paint_order:
		return
	var home: Node = _more.body if _more.body != null else _more
	if _hint.get_parent() != home:
		_hint.get_parent().remove_child(_hint)
		home.add_child(_hint)
	home.move_child(_hint, 0)


func _tiles(node_name: String, caption: String, tiles: Array[Dictionary], tip: String) -> TileField:
	var field := TileField.new()
	field.name = node_name
	field.caption = caption
	field.tiles.tile_min_size = TILE_SIZE
	field.tiles.columns = tiles.size()
	for tile in tiles:
		field.tiles.add_tile(tile.id, String(tile.label), String(tile.icon), String(tile[tip]))
	return field


func _caption(node_name: String, text: String) -> Label:
	var label := Label.new()
	label.name = node_name
	label.text = text
	label.theme_type_variation = &"Caption"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	return label


## The Width row, in the main flow under the header with the depth tiles (the basics: what the
## water is and how wide): the full channel, twice the brush radius.
func _width() -> PropertyRow:
	_width_row = PropertyRow.new()
	_width_row.name = "WaterWidth"
	_width_row.label = "Width"
	# Stacked as every drawer slider row is: the label over a full-width slider.
	_width_row.stacked = true
	_width_row.min_value = 2.0 * WaterBody.MIN_HALF_WIDTH_M
	_width_row.max_value = 2.0 * WaterBody.MAX_HALF_WIDTH_M
	_width_row.step = 0.1
	_width_row.value = 2.0 * BrushTool.session_radius
	_width_row.hint_low = "Stream"
	_width_row.hint_high = "River"
	_width_row.formatter = func(value: float) -> String: return "%.1f m" % value
	_width_row.value_changed.connect(func(value: float) -> void: width_changed.emit(value))
	return _width_row


## The Advanced foldout: the flow speed.
func _advanced() -> Foldout:
	var foldout := Foldout.new()
	foldout.name = "WaterAdvanced"
	foldout.title = "Advanced"
	_speed_row = PropertyRow.new()
	_speed_row.name = "WaterFlow"
	_speed_row.label = "Flow"
	_speed_row.stacked = true
	_speed_row.min_value = 0.0
	_speed_row.max_value = WaterBody.MAX_SPEED
	_speed_row.step = 0.05
	_speed_row.value = WaterBody.DEFAULT_SPEED
	_speed_row.hint_low = "Still"
	_speed_row.hint_high = "Rushing"
	_speed_row.value_changed.connect(func(value: float) -> void: speed_changed.emit(value))
	foldout.add_child(_speed_row)
	return foldout


## The Springs & Elevated foldout: Spring/Fill Basin (Priority-Flood) and detached elevated
## WaterLayer pools/aqueducts + BallisticWaterfall placement.
func _features() -> Foldout:
	features_foldout = Foldout.new()
	features_foldout.name = "WaterFeatures"
	features_foldout.title = "Springs & Elevated"
	feature_field = TileField.new()
	feature_field.name = "WaterFeatureField"
	feature_field.caption = "Mode"
	feature_field.tiles.tile_min_size = TILE_SIZE
	feature_field.tiles.columns = 2
	for tile in FEATURE_TILES:
		feature_field.tiles.add_tile(
			tile.id, String(tile.label), String(tile.icon), String(tile.hint)
		)
	feature_field.tiles.selection_changed.connect(
		func(id: StringName) -> void:
			for tile in FEATURE_TILES:
				if tile.id == id:
					_feature_mode = int(tile.mode)
					_feature_hint.text = String(tile.hint)
					_update_feature_rows()
					feature_mode_selected.emit(_feature_mode)
	)
	features_foldout.add_child(feature_field)
	_feature_hint = _caption("WaterFeatureHint", "")
	features_foldout.add_child(_feature_hint)

	_elevation_row = PropertyRow.new()
	_elevation_row.name = "WaterElevation"
	_elevation_row.label = "Elevation"
	_elevation_row.stacked = true
	_elevation_row.min_value = 0.5
	_elevation_row.max_value = 12.0
	_elevation_row.step = 0.25
	_elevation_row.value = 3.5
	_elevation_row.hint_low = "Low"
	_elevation_row.hint_high = "Cliff"
	_elevation_row.formatter = func(value: float) -> String: return "+%.2f m" % value
	_elevation_row.value_changed.connect(
		func(value: float) -> void: elevation_offset_changed.emit(value)
	)
	features_foldout.add_child(_elevation_row)

	_spring_depth_row = PropertyRow.new()
	_spring_depth_row.name = "WaterSpringDepth"
	_spring_depth_row.label = "Max depth"
	_spring_depth_row.stacked = true
	_spring_depth_row.min_value = 0.0
	_spring_depth_row.max_value = 15.0
	_spring_depth_row.step = 0.25
	_spring_depth_row.value = 0.0
	_spring_depth_row.hint_low = "Saddle"
	_spring_depth_row.hint_high = "Deep"
	_spring_depth_row.formatter = func(value: float) -> String:
		return "Saddle" if value <= 0.01 else "%.2f m" % value
	_spring_depth_row.value_changed.connect(
		func(value: float) -> void: spring_max_depth_changed.emit(value)
	)
	features_foldout.add_child(_spring_depth_row)

	_waterfall_speed_row = PropertyRow.new()
	_waterfall_speed_row.name = "WaterFallSpeed"
	_waterfall_speed_row.label = "Throw speed"
	_waterfall_speed_row.stacked = true
	_waterfall_speed_row.min_value = 0.5
	_waterfall_speed_row.max_value = 8.0
	_waterfall_speed_row.step = 0.1
	_waterfall_speed_row.value = 2.2
	_waterfall_speed_row.hint_low = "Drop"
	_waterfall_speed_row.hint_high = "Arc"
	_waterfall_speed_row.formatter = func(value: float) -> String: return "%.1f m/s" % value
	_waterfall_speed_row.value_changed.connect(
		func(value: float) -> void: waterfall_speed_changed.emit(value)
	)
	features_foldout.add_child(_waterfall_speed_row)
	return features_foldout


func _update_feature_rows() -> void:
	if _elevation_row != null:
		_elevation_row.visible = (
			_feature_mode == WaterBrush.FeatureMode.ELEVATED_POOL
			or _feature_mode == WaterBrush.FeatureMode.BALLISTIC_WATERFALL
		)
	if _spring_depth_row != null:
		_spring_depth_row.visible = _feature_mode == WaterBrush.FeatureMode.SPRING_BASIN
	if _waterfall_speed_row != null:
		_waterfall_speed_row.visible = (_feature_mode == WaterBrush.FeatureMode.BALLISTIC_WATERFALL)
