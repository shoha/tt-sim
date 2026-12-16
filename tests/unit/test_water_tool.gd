extends GutTest

## The Water tool: the drawn line's capture and smoothing, width clamps per depth class, the pane,
## the tool on a dressed map (unavailable, and every Water press refused), and the falls at the
## tools on a map loaded with water (Fixtures.tier_fall: the bodies and their carve written
## directly): tokens land on the lip and in the plunge pool, smoothing a face turns the fall back
## into a draped sheet, the ribbon preview of an uphill stroke points downhill, the pointer aims at
## the water surface, and the editor's batch readers answer as their per-point calls. River, Pond
## and erase edits themselves are the terrain core's (test_terra_water_tools and the terra tests).

const DEPTHS: Array[WaterBody.Depth] = [
	WaterBody.Depth.ANKLE, WaterBody.Depth.WAIST, WaterBody.Depth.DEEP
]
## Ground shapes shared with the carve tests.
const Fixtures := preload("res://tests/unit/water_fixtures.gd")


func _new_doc() -> MapDocument:
	return MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)


## An editor over `doc` on a new map root with an AuthoredTerrain, scatter and props.
func _editor(doc: MapDocument, history: AuthoringHistory = null) -> AuthoringEditor:
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	for node_name in [MapSourceLoader.SCATTER_NODE, MapSourceLoader.PROPS_NODE]:
		var node := AuthoredScatter.create()
		node.name = node_name
		node.budget = 1_000_000_000
		node.grow_seconds = 0.0
		map.add_child(node)
	var editor := AuthoringEditor.create(
		doc, map, history if history != null else AuthoringHistory.new()
	)
	editor.scatter.attach_document(doc)
	return editor


func _settle(editor: AuthoringEditor) -> void:
	editor.finish_height_work()
	var water := editor.map_root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	if water != null:
		water.finish_refresh()


func _line(points: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p in points:
		out.append(Vector2(p[0], p[1]))
	return out


func _w(half_width: float) -> PackedFloat32Array:
	return PackedFloat32Array([half_width])


# --- the drawn line --------------------------------------------------------------------------


func test_the_line_is_decimated_by_distance_and_smoothed_keeping_its_ends() -> void:
	var line := PackedVector2Array()
	# A shaky hand: a point every 0.1 m with a 5 cm jitter.
	for k in 100:
		var jitter := 0.05 * (1.0 if k % 2 == 0 else -1.0)
		line = WaterBrush.decimate(line, Vector2(k * 0.1, jitter), WaterBrush.RIVER_DECIMATE_M)
	assert_eq(line[0], Vector2(0.0, 0.05), "the press is the first point")
	for i in line.size() - 1:
		assert_gte(line[i].distance_to(line[i + 1]), WaterBrush.RIVER_DECIMATE_M - 1e-4)
	assert_lt(line.size(), 20, "decimated")
	var smooth := WaterBrush.smooth_line(line)
	assert_eq(smooth[0], line[0], "the smoothed line starts where the press was")
	assert_eq(smooth[-1], line[-1], "and ends where the pointer was")
	var worst := 0.0
	for p in smooth.slice(1, smooth.size() - 1):
		worst = maxf(worst, absf(p.y))
	assert_lte(worst, 0.05 + 1e-6, "smoothing never exaggerates the jitter")
	var zigzag := WaterBrush.smooth_line(_line([[0, 0], [1, 1], [2, -1], [3, 1], [4, 0]]))
	for p in zigzag.slice(1, zigzag.size() - 1):
		assert_lt(absf(p.y), 1.0, "and softens every corner")
	assert_almost_eq(WaterBrush.line_length(_line([[0, 0], [3, 4], [3, 5]])), 6.0, 1e-5)


func test_the_readout_says_shape_depth_and_length() -> void:
	var text := WaterBrush.readout(
		WaterBrush.Shape.RIVER, WaterBody.Depth.WAIST, 12.2, 1.524, 5.0, "ft"
	)
	assert_eq(text, "River  Waist  40 ft")
	var pond := WaterBrush.readout(
		WaterBrush.Shape.POND, WaterBody.Depth.DEEP, 0.0, 1.524, 5.0, "ft"
	)
	assert_eq(pond, "Pond  Deep")
	var brush := WaterBrush.new()
	assert_eq(brush.readout_text(true, 1.524, 5.0, "ft"), "Erase water", "Ctrl held")


func test_width_clamps_to_the_narrowest_channel_of_each_depth() -> void:
	for depth in DEPTHS:
		var narrowest := WaterCarve.min_half_width(depth)
		assert_almost_eq(WaterBrush.radius_for(0.1, depth), narrowest, 1e-5)
		assert_almost_eq(WaterBrush.radius_for(20.0, depth), WaterBody.MAX_HALF_WIDTH_M, 1e-5)
		assert_almost_eq(WaterBrush.radius_for(5.0, depth), maxf(5.0, narrowest), 1e-5)
	# The brush itself may be narrower in the Water tool than the other tools allow.
	var tool := BrushTool.new()
	add_child_autofree(tool)
	tool.use_tool(ToolRegistry.find(WaterTool.ID))
	var water := WaterTool.of(tool)
	water.depth = WaterBody.Depth.ANKLE
	tool.set_radius(0.3)
	assert_almost_eq(tool.get_radius(), 0.3, 1e-5, "below the other tools' MIN_RADIUS")
	var ankle := WaterCarve.min_half_width(WaterBody.Depth.ANKLE)
	assert_almost_eq(water.radius(tool.get_radius()), ankle, 1e-5)
	assert_almost_eq(water.stroke_radius(tool), ankle, 1e-5, "the ring shows the water width")
	water.depth = WaterBody.Depth.DEEP
	var deep := WaterCarve.min_half_width(WaterBody.Depth.DEEP)
	assert_almost_eq(water.radius(tool.get_radius()), deep, 1e-5)
	tool.use_tool(ToolRegistry.find(BiomeTool.ID))
	assert_almost_eq(tool.get_radius(), BrushTool.MIN_RADIUS, 1e-5, "other tools start at 1 m")
	tool.set_radius(BrushTool.DEFAULT_RADIUS)
	assert_almost_eq(WaterCarve.min_half_width(WaterBody.Depth.ANKLE), 0.44, 0.01)
	assert_almost_eq(WaterCarve.min_half_width(WaterBody.Depth.WAIST), 1.33, 0.01)
	assert_almost_eq(WaterCarve.min_half_width(WaterBody.Depth.DEEP), 2.96, 0.01)


func test_the_pane_has_depth_tiles_and_the_shape_is_a_tab() -> void:
	var panel := AuthoringPanel.new()
	add_child_autofree(panel)
	var pane := panel.water_pane
	var strip := panel.hub_tabs(AuthoringPanel.TOOL_WATER)
	for id in [&"river", &"pond"]:
		assert_not_null(strip.tab(id), "%s is a tab of Water" % id)
	assert_null(pane.shape_field, "the authoring pane has no shape field: the tabs are it")
	for id in [&"water_ankle", &"water_waist", &"water_deep"]:
		assert_true(pane.depth_field.tiles.has_tile(id))
	assert_eq(strip.selected, &"river", "River preselected")
	assert_eq(pane.depth_field.tiles.selected, &"water_waist", "waist deep preselected")
	var hint: Label = pane.get_node("WaterDepthHint")
	assert_string_contains(hint.text, "wade")
	var picked := []
	panel.water_depth_selected.connect(func(depth: int) -> void: picked.append(depth))
	(pane.depth_field.tiles.get_node("water_deep") as Button).toggled.emit(true)
	assert_eq(picked, [WaterBody.Depth.DEEP], "a depth tile says which")
	assert_string_contains(hint.text, "swim")
	var advanced: Foldout = pane.get_node("WaterAdvanced")
	assert_false(advanced.expanded, "the flow speed is folded away")


# --- dressed maps -------------------------------------------------------------------------------


## A Blender map's dressing: its ground is the GLB's, so the Water tool is unavailable, every
## Water hook refuses (the core makes water, and a dressing has no session), and the hub stays
## open for Crossing over water already in the document.
func test_on_a_dressed_map_water_is_unavailable() -> void:
	var doc := _new_doc()
	doc.has_base_map = true
	var map := Node3D.new()
	add_child_autofree(map)
	var editor := AuthoringEditor.create(doc, map, AuthoringHistory.new())
	assert_false(WaterTool.new().works_on(editor), "no Water tool on a dressing")
	assert_eq(editor.terra.refusal(), "", "the dressing's other tools are not refused")
	var refused := editor.terra.carve_river(
		_line([[-5, 0], [5, 0]]), _w(1.0), WaterBody.Depth.WAIST
	)
	assert_eq(refused, -1)
	assert_eq(editor.terra.last_refusal, WaterBrush.NO_CARVE, "and says why")
	assert_false(editor.terra.paint_pond_begin(WaterBody.Depth.WAIST, Vector3.ZERO))
	# Water painted over it before (a river in the document) is not erased by a Water press either.
	var widths := PackedFloat32Array([1.0, 1.0])
	var painted: Array[WaterBody] = [
		WaterBody.river(1, _line([[-5, 0], [5, 0]]), widths, WaterBody.Depth.ANKLE, -0.2)
	]
	doc.water_bodies = painted
	assert_false(editor.terra.erase_water_begin(), "no erase")
	var brush := WaterBrush.new()
	assert_false(brush.begin(editor, true, Vector3.ZERO), "a Ctrl press takes no stroke")
	assert_eq(brush.refusal(), WaterBrush.NO_CARVE)
	assert_eq(doc.water_bodies.size(), 1, "the painted water stays")
	assert_false(WaterTool.new().works_on(editor), "no Water tool, even with water in the document")
	var panel := AuthoringPanel.new()
	add_child_autofree(panel)
	var rail: IconRail = panel.get("_rail")
	var item: Button = (rail.get("_buttons") as Dictionary)[AuthoringPanel.TOOL_WATER]
	assert_false(item.disabled, "available by default")
	panel.set_water_available(false, false)
	assert_true(item.disabled, "nothing to carve or cross")
	assert_eq(item.tooltip_text, AuthoringPanel.WATER_UNAVAILABLE_TOOLTIP, "and says why")
	# Water painted over it: the hub stays open for Crossing, River and Pond say why they are off.
	assert_true(WaterTool.has_water_work_on(editor), "a crossing over that water works")
	panel.set_water_available(false, true)
	assert_false(item.disabled, "the hub opens for its Crossing tab")
	var strip := panel.hub_tabs(AuthoringPanel.TOOL_WATER)
	assert_true(strip.tab(&"river").disabled, "River is off")
	assert_true(strip.tab(&"pond").disabled, "Pond is off")
	assert_eq(strip.tab(&"river").tooltip_text, AuthoringPanel.WATER_UNAVAILABLE_TOOLTIP)
	panel.set_water_available(true, true)
	assert_false(item.disabled)
	assert_false(strip.tab(&"river").disabled)


# --- waterfalls -----------------------------------------------------------------------------


## A 150 ft document with the tier band (its top covers z < 0) and a waist river over it along Z,
## written and carved as a loaded map holds it (Fixtures.tier_fall: one fall at the brink), opened
## in an editor with its wet dressing and surface: [doc, editor, the fall].
func _tier_fall_edited(history: AuthoringHistory = null) -> Array:
	var doc := MapDocument.create_flat(Vector2i(30, 30), "grass", "v", 9)
	Fixtures.tier_fall(doc)
	var editor := _editor(doc, history)
	editor.water.refresh()
	_settle(editor)
	var falls := WaterFalls.falls(doc)
	assert_eq(falls.size(), 1, "one fall at the brink")
	return [doc, editor, falls[0] if not falls.is_empty() else {}]


## The cascade (draped sheet) samples of `doc` within `reach` meters of `at`.
func _sheets_near(doc: MapDocument, at: Vector2, reach: float) -> int:
	var count := 0
	var columns := doc.samples_x()
	for i: int in WaterMeshBuilder.cascades(doc):
		var p := doc.sample_to_world(Vector2(i % columns, floori(float(i) / columns)))
		if p.distance_to(at) <= reach:
			count += 1
	return count


func test_tokens_land_in_the_plunge_pool_and_on_the_lip() -> void:
	# Tokens land by a downward ray (WaterSurface.landing_below), so a drop
	# over a fall lands on the lip, on the face or in the plunge pool exactly where it is
	# dropped; nothing slides. The pool is the lower body's water: a wading token stands on its
	# deeper plunge bed.
	var doc := MapDocument.create_flat(Vector2i(30, 30), "grass", "v", 9)
	Fixtures.tier_fall(doc)
	var falls := WaterFalls.falls(doc)
	assert_eq(falls.size(), 1)
	var fall: Dictionary = falls[0]
	var lower: WaterBody = doc.water_bodies[fall.lower_index]
	var root := Node3D.new()
	root.add_child(AuthoredTerrain.create(doc))
	add_child_autofree(root)
	MapSourceLoader.add_authored_water(root, doc, false)
	await get_tree().physics_frame
	var space := root.get_world_3d().direct_space_state
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var drop := float(fall.top) - float(fall.bottom)
	var ground_of := func(p: Vector2) -> float:
		return ScatterGenerator.triangle_height(
			doc.heights, doc.samples_x(), doc.samples_z(), doc.world_to_sample(p)
		)
	var pool := lip + dir * (WaterCarve.fall_foot(drop, lower.depth_m()) + 0.3)
	var bed: float = ground_of.call(pool)
	assert_lt(bed, lower.level_m - lower.depth_m(), "the plunge bed is deeper than the channel")
	var in_pool := WaterSurface.landing_below(space, Vector3(pool.x, 0, pool.y), 5.0)
	assert_ne(in_pool, Vector3.INF, "a landing in the pool")
	assert_almost_eq(in_pool.y, bed, 0.02, "a wading token stands on the plunge bed")
	var surface := WaterSurface.water_below(space, Vector3(pool.x, 0, pool.y), 5.0)
	assert_false(surface.is_empty(), "under the pool's surface")
	assert_almost_eq(float(surface.y), lower.level_m, 0.05, "the lower body's water")
	var on_lip := WaterSurface.landing_below(space, Vector3(lip.x, 0, lip.y), 5.0)
	assert_almost_eq(on_lip.y, ground_of.call(lip), 0.02, "a token on the lip stands on its rock")
	assert_lt(on_lip.y, float(fall.top), "under the upper water's level")
	var face := lip + dir * 0.7
	var on_face := WaterSurface.landing_below(space, Vector3(face.x, 0, face.y), 5.0)
	assert_almost_eq(on_face.y, ground_of.call(face), 0.02, "on the face where it is dropped")
	assert_gt(on_face.y, lower.level_m, "above the pool")
	assert_lt(on_face.y, on_lip.y, "below the lip")


func test_smoothing_a_fall_s_face_turns_it_back_into_a_draped_sheet() -> void:
	var made := _tier_fall_edited()
	var doc: MapDocument = made[0]
	var editor: AuthoringEditor = made[1]
	var fall: Dictionary = made[2]
	var lip: Vector2 = fall.lip
	var dir: Vector2 = fall.dir
	var lower: WaterBody = doc.water_bodies[fall.lower_index]
	var course: PackedVector2Array = WaterGeometry.river_course(lower)[0]
	var search := WaterFalls.face_search(float(fall.top) - float(fall.bottom), fall.half_width)
	assert_gte(WaterFalls.steepest_within(doc, course, search), WaterFalls.FALL_FACE_SLOPE)
	var step := lip + dir * 1.0
	assert_eq(_sheets_near(doc, step, 1.5), 0, "a fall drapes no sheet over its face")
	# Smooth the face and the pool below it (Sculpt's Smooth along the course, as the author
	# would: a stroke across the face alone leaves its own shoulder at the brush's edge, over
	# the plunge bed) until the step lies below the cliff rule; the bodies do not change, so
	# the step is still a drop by the levels.
	assert_true(editor.heights.begin(HeightBrush.SMOOTH, 0.0))
	var from := lip - dir * 2.0
	var to := lip + dir * (search + 2.0)
	for _dab in 30:
		editor.stroke_dab(Vector3(from.x, 0, from.y), Vector3(to.x, 0, to.y), 3.5, 0.25)
		editor.flush()
	assert_true(editor.end_stroke())
	_settle(editor)
	assert_lt(
		WaterFalls.steepest_within(doc, course, search),
		WaterFalls.FALL_FACE_SLOPE,
		"the face lies below the cliff rule"
	)
	assert_eq(WaterFalls.drops(doc.water_bodies).size(), 1, "still a drop by the levels")
	assert_true(WaterFalls.falls(doc).is_empty(), "but no fall on this ground")
	assert_gt(_sheets_near(doc, step, 1.5), 0, "the step drapes a cascade sheet again")
	assert_true((WaterMeshBuilder.build(doc).falls as Array).is_empty(), "no curtain")
	var water := editor.map_root.get_node(AuthoredWater.NODE_NAME) as AuthoredWater
	assert_null(water.get_falls_instance(), "the refreshed surface has no falls node")


func test_an_uphill_stroke_previews_its_flow_downhill() -> void:
	var rising := func(p: Vector2) -> float: return p.x * 0.5
	var drawn := _line([[0, 0], [2, 0], [4, 0]])
	var flow := WaterBrush.flow_line(drawn, rising)
	assert_eq(flow[0], Vector2(4, 0), "reversed: the water starts at the high end")
	assert_eq(flow[-1], Vector2(0, 0))
	var tangent := (flow[1] - flow[0]).normalized()
	var arrow := LineRibbon.chevron(flow[1], tangent, 1.0)
	assert_lt(arrow[1].x, arrow[0].x, "the chevron's tip points downhill")
	assert_lt(arrow[1].x, arrow[2].x)
	assert_almost_eq(arrow[0].y, -arrow[2].y, 1e-6, "barbs either side")
	assert_eq(WaterBrush.flow_line(drawn, func(_p: Vector2) -> float: return 0.0), drawn, "flat")
	var gentle := func(p: Vector2) -> float: return p.x * 0.1
	assert_eq(WaterBrush.flow_line(drawn, gentle), drawn, "a gentle rise keeps its direction")
	assert_eq(WaterBrush.flow_line(_line([[1, 1]]), rising), _line([[1, 1]]), "a point")
	# The editor's reader is the plan's: under existing water it reads that water's level.
	var made := _tier_fall_edited()
	var doc: MapDocument = made[0]
	var editor: AuthoringEditor = made[1]
	var reader := WaterBrush.ground_reader(editor)
	assert_almost_eq(float(reader.call(Vector2(6, -8))), doc.tier_height_m, 0.01, "the tier top")
	var pool: WaterBody = doc.water_bodies[-1]
	var expected := pool.level_m + WaterGeometry.FREEBOARD_M
	assert_almost_eq(float(reader.call(Vector2(0, 8))), expected, 1e-4, "the water's level")
	var uphill := WaterBrush.flow_line(_line([[6, 6], [6, -8]]), reader)
	assert_eq(uphill[0], Vector2(6, -8), "a stroke up the tier runs down it")


## The Water tool aims at what the author sees: over water the pointer's ray stops at the
## water surface, not at the bed under it (a Ctrl bite aimed at a 2 m deep pond landed 2.4 to 3.6 m
## along the view); over dry ground, or a bank inside a river's reach, it keeps the ground.
func test_the_water_tool_aims_at_the_water_surface_not_the_bed() -> void:
	var origin := Vector3(-10.0, 10.0, 0.0)
	var down := Vector3(1.0, -1.0, 0.0).normalized()
	var pond := func(p: Vector3) -> float: return 0.0 if absf(p.x) < 5.0 else -INF
	var near := Vector3.ONE * 1e-4
	var on := WaterBrush.surface_hit(origin, down, Vector3(2.0, -2.0, 0.0), pond)
	assert_almost_eq(on, Vector3.ZERO, near, "the bed at x 2 is seen through the surface at x 0")
	var dry := Vector3(6.0, -6.0, 0.0)
	assert_eq(WaterBrush.surface_hit(origin, down, dry, pond), dry, "dry ground keeps its point")
	var bank := Vector3(-1.0, 1.0, 0.0)
	assert_eq(WaterBrush.surface_hit(origin, down, bank, pond), bank, "a bank over the level")
	# A reach above a step (x under 1.5, level 1) the ray crosses before the lower one's (-1).
	var stepped := func(p: Vector3) -> float:
		return 1.0 if p.x < 1.5 else (-1.0 if p.x < 5.0 else -INF)
	var upper := WaterBrush.surface_hit(origin, down, Vector3(3.0, -3.0, 0.0), stepped)
	assert_almost_eq(upper, Vector3(-1.0, 1.0, 0.0), near, "the higher surface it meets first")
	var level := WaterBrush.surface_hit(origin, Vector3(0, -1, 0), Vector3(-10, -2, 0), pond)
	assert_eq(level, Vector3(-10, -2, 0), "dry straight down")
	# The editor's hook reads the document's water: a ray into the tier fall's pool stops on it.
	var made := _tier_fall_edited()
	var doc: MapDocument = made[0]
	var editor: AuthoringEditor = made[1]
	var pool: WaterBody = doc.water_bodies[-1]
	var bed := Vector3(0.0, 0.0, 8.0)
	bed.y = editor.ground_height_at(bed)
	assert_lt(bed.y, pool.level_m - 0.1, "the pool's bed lies under its water")
	var eye := bed + Vector3(0.0, 10.0, 10.0)
	var ray := (bed - eye).normalized()
	var stop := WaterBrush.new().hit_surface(editor, eye, ray, bed)
	assert_almost_eq(stop.y, pool.level_m, 1e-3, "stops at the pool's level")
	assert_almost_eq(stop.z - bed.z, pool.level_m - bed.y, 1e-3, "short of the bed along the view")
	assert_eq(BrushMode.new().hit_surface(editor, eye, ray, bed), bed, "other tools keep the ground")


## The editor's batch readers answer as their per-point originals:
## LineRibbon.height_reader as ground_height_at (the ribbon's ground), the brush's ground_reader as
## WaterEdit.water_ground_at at the map point, over the tier, the river and the pool below it.
func test_the_editor_readers_answer_as_the_per_point_calls() -> void:
	var made := _tier_fall_edited()
	var doc: MapDocument = made[0]
	var editor: AuthoringEditor = made[1]
	var height_of := LineRibbon.height_reader(editor)
	var reader := WaterBrush.ground_reader(editor)
	var differ := 0
	for j in 41:
		for i in 41:
			var p := Vector3(-15.3 + i * 0.77, 0.0, -15.1 + j * 0.76)
			differ += 0 if height_of.call(p) == editor.ground_height_at(p) else 1
			var xz := Vector2(p.x, p.z)
			var at := editor.to_map_xz(p)
			differ += 0 if reader.call(xz) == WaterEdit.water_ground_at(doc, at) else 1
	assert_eq(differ, 0, "every point the same")
