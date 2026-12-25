extends GutTest
## The displaced grid (GroundGrid; docs/systems/authored_terrain.md "The
## displaced grid"). The grid law: with the switch on, on a map with a terrain section, the load
## draws the ground with the grid and builds no chunk, and after the build, on every frame of a
## held raise across both corpus rivers (TerraBridge.held) and after its release, every tile's
## height layer holds the derive's tile_bytes kind 4 and its rule-field layer kind 5, bit for bit,
## and every tile's AABB spans the derive's tile_range over its vertices. Both looks draw the
## tiles: the Classic ground material and the painted one (PainterSurfaces) carry the grid's
## uniforms, and the painted back-face casters displace with the grid's own caster material.
## The valley air's range (GroundGrid.air_span): a carved water bed leaves
## the low where the dry ground had it, a raised hill and a dry dig still move it.

const CELLS := Vector2i(24, 24)
const MAX_FRAMES := 600
const DABS := 24
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}

var _prev_mirrors := false


func before_each() -> void:
	_prev_mirrors = GroundGrid.keep_layer_mirrors_for_tests
	GroundGrid.keep_layer_mirrors_for_tests = true


func after_each() -> void:
	GroundGrid.keep_layer_mirrors_for_tests = _prev_mirrors


func _settle(s: TerraSession) -> bool:
	for i in MAX_FRAMES:
		if s.is_ready():
			return true
		await get_tree().process_frame
	return s.is_ready()


## One raise dab on the layout's line across both rivers (test_terra_bridge_law's), `k` of DABS.
func _dab(c: TerraCorpus, k: int) -> PackedFloat32Array:
	return c.dabs([[18.0 + k * 1.0, 20.0 + k * 0.4, 2.5, 0.25, 0]])


## The tiles whose layers or AABB differ from the derive's (an empty list holds the law).
func _broken(grid: GroundGrid, derive: RefCounted) -> Array[String]:
	var out: Array[String] = []
	var counts := grid.tile_counts()
	for t in counts.x * counts.y:
		if grid.layer_bytes(t, GroundGrid.KIND_HEIGHTS) != derive.call("tile_bytes", t, 4):
			out.append("heights %d" % t)
		if grid.layer_bytes(t, GroundGrid.KIND_FIELDS) != derive.call("tile_bytes", t, 5):
			out.append("fields %d" % t)
		var tile: MeshInstance3D = grid.tiles().get(t, null)
		if tile == null:
			continue
		var span: Vector2 = derive.call("tile_range", t, 2)
		var aabb := tile.custom_aabb
		# The AABB stores the size (hi - lo), so its end is hi to a float's rounding.
		var off := absf(aabb.end.y - span.y) > 1e-5 * maxf(1.0, absf(span.y))
		if aabb.position.y != span.x or off or grid.tile_span(t) != span:
			out.append("aabb %d" % t)
	return out


## Vector2(min, max) over every drawn tile's tile_range: what height_range() must answer.
func _range(grid: GroundGrid, derive: RefCounted) -> Vector2:
	var span := Vector2(INF, -INF)
	for t in grid.tiles():
		var r: Vector2 = derive.call("tile_range", t, 2)
		span = Vector2(minf(span.x, r.x), maxf(span.y, r.y))
	return span


func _load() -> Dictionary:
	var c := TerraCorpus.build(CELLS)
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	doc.terra = c.terra
	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child(root)
	var s := root.get_node("TerraSession") as TerraSession
	var terrain := root.get_node("AuthoredTerrain") as AuthoredTerrain
	return {"corpus": c, "doc": doc, "root": root, "session": s, "terrain": terrain}


func test_the_grid_holds_the_derive_through_a_held_raise() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var m := await _load()
	var s: TerraSession = m.session
	var terrain: AuthoredTerrain = m.terrain
	var grid := terrain.ground_grid
	assert_not_null(grid, "the switch-on load draws with the grid")
	if grid == null:
		(m.root as Node).free()
		return
	assert_true(s.painted_on(), "the Painted stages are on")
	assert_eq(terrain.chunk_cells().size(), 0, "no chunk is built")
	var counts := grid.tile_counts()
	assert_eq(grid.tiles().size(), counts.x * counts.y, "a tile for every derive tile")
	assert_eq(_broken(grid, s.settled_derive()), [] as Array[String], "after the build")
	var spans_before := {}
	for t in grid.tiles():
		spans_before[t] = grid.tile_span(t)
	var bridge := s.bridge as TerraBridge
	var c: TerraCorpus = m.corpus
	var id := s.apply({"op": "add", "kind": TerraCore.STROKE, "data": _dab(c, 0)})
	assert_true(await _settle(s), "the press lands")
	var broken := 0
	var uploaded := grid.layers_uploaded
	for k in range(1, DABS):
		assert_eq(bridge.held({"op": "append", "id": id, "data": _dab(c, k)}), id)
		broken += 0 if _broken(grid, s.settled_derive()).is_empty() else 1
		await get_tree().process_frame
	assert_eq(broken, 0, "the law held on every held frame")
	assert_gt(grid.layers_uploaded, uploaded, "the held frames uploaded layers")
	assert_lt(grid.layers_uploaded - uploaded, DABS * counts.x * counts.y, "only touched tiles")
	assert_false(terrain.has_height_work(), "no chunk work queued under the grid")
	s.apply({"op": "append", "id": id, "data": _dab(c, DABS)})
	assert_true(await _settle(s), "the release lands")
	assert_eq(_broken(grid, s.settled_derive()), [] as Array[String], "after the release")
	assert_eq(terrain.chunk_cells().size(), 0, "still no chunk after the release")
	assert_eq(terrain.height_range(), _range(grid, s.settled_derive()), "the range is the tiles'")
	var moved := 0
	for t in grid.tiles():
		moved += 1 if grid.tile_span(t) != spans_before[t] else 0
	assert_gt(moved, 0, "the raise moved some tiles' bounds")
	assert_lt(moved, grid.tiles().size(), "and not all of them")
	var bounds := LevelEnvironmentManager.compute_map_bounds(m.root)
	assert_almost_eq(bounds.end.y, terrain.world_height_range().y, 1e-4, "bounds from the tiles")
	(m.root as Node).free()


## The finished zone map's shore (channel a) at continuous sample `s`, read as the shader reads it
## (bilinear, texel centers at integer samples).
func _finished_shore(zone: Image, s: Vector2) -> float:
	var x0 := int(floor(s.x))
	var z0 := int(floor(s.y))
	var f := s - Vector2(x0, z0)
	var a0 := lerpf(zone.get_pixel(x0, z0).a, zone.get_pixel(x0 + 1, z0).a, f.x)
	var a1 := lerpf(zone.get_pixel(x0, z0 + 1).a, zone.get_pixel(x0 + 1, z0 + 1).a, f.x)
	return lerpf(a0, a1, f.y)


## The held shore law: at a held pond whose wet dressing is the document's (a bed
## disc and a hard-edged sand ring), the ground's held shore read (held_shore, the CPU twin of
## zone_shore while the wet layers are on) matches the finished zone map's shore within 0.12 at
## every quarter sample, where the raw read misses by more than twice as much: the zone
## rebuild after the release moves no sand edge.
func test_the_held_shore_matches_the_finished_zone_map() -> void:
	var doc := MapDocument.create_flat(Vector2i(12, 12), "grass_meadow", "test", 7)
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var wet := PackedByteArray()
	wet.resize(sx * sz * 4)
	var c := Vector2(sx, sz) * 0.5 + Vector2(0.3, -0.4)
	for z in sz:
		for x in sx:
			var d := Vector2(x, z).distance_to(c)
			var i := (z * sx + x) * 4
			wet[i] = 255 if d < 6.0 else 0
			wet[i + 1] = 255 if d >= 6.0 and d < 9.0 else 0
			wet[i + 3] = 255 if d < 7.0 else 0
	doc.water_dressing = wet
	var maps := GroundZoneMaps.new()
	maps.build(doc)
	var held_err := 0.0
	var raw_err := 0.0
	for qz in range(int(c.y - 12.0) * 4, int(c.y + 12.0) * 4):
		for qx in range(int(c.x - 12.0) * 4, int(c.x + 12.0) * 4):
			var s := Vector2(qx, qz) * 0.25
			var want := _finished_shore(maps.zone, s)
			held_err = maxf(held_err, absf(GroundGrid.held_shore(wet, sx, sz, s) - want))
			raw_err = maxf(raw_err, absf(GroundGrid._shore_bilinear(wet, sx, sz, s) - want))
	gut.p("held shore err %.3f, raw err %.3f" % [held_err, raw_err])
	assert_lt(held_err, 0.12, "the held shore is the finished one within 0.12")
	assert_gt(raw_err, held_err * 2.0, "and the unblurred read was not")


## Four tiles at 0..1.5 m, as the c_river_fall film's map (tiles 0..3).
func _flat_ranges() -> PackedVector2Array:
	return PackedVector2Array(
		[Vector2(0.0, 1.5), Vector2(0.0, 1.0), Vector2(0.0, 0.5), Vector2(0.0, 1.2)]
	)


func test_the_air_leaves_carved_water_beds_out_of_its_low() -> void:
	var ranges := _flat_ranges()
	var tiles := PackedInt32Array([0, 1, 2, 3])
	# A river carves tile 2's bed to -1.7 m, its level 0.8 m below the banks.
	ranges[2] = Vector2(-1.7, 0.5)
	var wet := PackedByteArray([0, 0, 1, 0])
	assert_eq(
		GroundGrid.air_span(ranges, tiles, wet, -0.8), Vector2(0.0, 1.5), "the bed is left out"
	)
	# The same ground without the wet flag is a dry dig: the air follows it.
	var dry := PackedByteArray([0, 0, 0, 0])
	assert_eq(GroundGrid.air_span(ranges, tiles, dry, INF), Vector2(-1.7, 1.5), "a dig is counted")


func test_the_air_follows_a_raised_hill_beside_water() -> void:
	var ranges := _flat_ranges()
	ranges[2] = Vector2(-1.7, 0.5)
	ranges[0] = Vector2(0.0, 15.1)
	var wet := PackedByteArray([0, 0, 1, 0])
	var span := GroundGrid.air_span(ranges, PackedInt32Array([0, 1, 2, 3]), wet, -0.8)
	assert_eq(span, Vector2(0.0, 15.1), "a hill moves the high, the bed still left out")


func test_an_all_wet_map_takes_the_water_surface() -> void:
	var ranges := _flat_ranges()
	ranges[0] = Vector2(-2.0, 1.5)
	var tiles := PackedInt32Array([0, 1])
	var wet := PackedByteArray([1, 1, 0, 0])
	assert_eq(GroundGrid.air_span(ranges, tiles, wet, -0.3), Vector2(-0.3, 1.5), "the surface")
	assert_eq(GroundGrid.air_span(ranges, tiles, wet, INF), Vector2(-2.0, 1.5), "no surface: plain")
	assert_eq(GroundGrid.air_span(ranges, PackedInt32Array(), wet, -0.3), Vector2.ZERO, "no tiles")


## A 3 x 3 tile grid, flat at 0..1, as wet_reach and air_span read it.
func _grid_ranges() -> PackedVector2Array:
	var ranges := PackedVector2Array()
	for t in 9:
		ranges.append(Vector2(0.0, 1.0))
	return ranges


func test_wet_reach_marks_the_eight_neighbors_of_water() -> void:
	var wet := PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 0])
	wet[0] = 1
	assert_eq(
		GroundGrid.wet_reach(wet, 3),
		PackedByteArray([1, 1, 0, 1, 1, 0, 0, 0, 0]),
		"a corner tile's neighbors"
	)
	assert_eq(GroundGrid.wet_reach(PackedByteArray([0, 0, 0, 0]), 2), PackedByteArray([0, 0, 0, 0]))


func test_the_air_leaves_a_carved_bank_shoulder_out() -> void:
	# The river stands in tile 1; its carve dips the dry tile 4 beside it 0.34 m (measured).
	var ranges := _grid_ranges()
	ranges[1] = Vector2(-1.65, 1.0)
	ranges[4] = Vector2(-0.34, 1.0)
	var wet := PackedByteArray([0, 1, 0, 0, 0, 0, 0, 0, 0])
	var tiles := PackedInt32Array([0, 1, 2, 3, 4, 5, 6, 7, 8])
	assert_almost_eq(
		GroundGrid.air_span(ranges, tiles, wet, -0.8).x,
		-0.34,
		1e-5,
		"wet flags alone: the shoulder"
	)
	var near := GroundGrid.wet_reach(wet, 3)
	assert_eq(
		GroundGrid.air_span(ranges, tiles, near, -0.8), Vector2(0.0, 1.0), "shoulder left out"
	)


func test_a_dry_dig_and_a_hill_still_move_the_air_beside_water() -> void:
	var ranges := _grid_ranges()
	var tiles := PackedInt32Array([0, 1, 2, 3, 4, 5, 6, 7, 8])
	var near := GroundGrid.wet_reach(PackedByteArray([1, 0, 0, 0, 0, 0, 0, 0, 0]), 3)
	# A 5 m pit two tiles from the pond, with no water in it.
	ranges[8] = Vector2(-5.0, 1.0)
	assert_eq(GroundGrid.air_span(ranges, tiles, near, -0.1).x, -5.0, "the dig moves the low")
	# A 13.6 m hill raised beside the pond.
	ranges[1] = Vector2(0.0, 13.6)
	assert_almost_eq(
		GroundGrid.air_span(ranges, tiles, near, -0.1).y, 13.6, 1e-5, "the hill moves the high"
	)
	# A dry map: the air is the plain range.
	var dry := GroundGrid.wet_reach(PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 0]), 3)
	var span := GroundGrid.air_span(ranges, tiles, dry, INF)
	assert_almost_eq(span, Vector2(-5.0, 13.6), Vector2(1e-5, 1e-5), "dry: plain range")


func test_both_looks_draw_the_grid() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var m := await _load()
	var terrain: AuthoredTerrain = m.terrain
	var grid := terrain.ground_grid
	assert_not_null(grid)
	if grid == null:
		(m.root as Node).free()
		return
	var classic := terrain.get_material()
	assert_true(classic.get_shader_parameter("ground_grid"), "Classic: the grid is on")
	var heights: Texture2DArray = classic.get_shader_parameter("grid_h2")
	assert_not_null(heights, "Classic: the height layers are bound")
	assert_not_null(classic.get_shader_parameter("grid_rf"), "Classic: the rule fields are bound")
	var counts := grid.tile_counts()
	assert_eq(heights.get_layers(), counts.x * counts.y, "a layer per tile")
	for t in grid.tiles():
		assert_eq(grid.tiles()[t].mesh.surface_get_material(0), classic, "tile %d: Classic" % t)
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(m.root, STATE), "the painted look binds")
	var painted := surfaces.ground_material()
	assert_true(painted.get_shader_parameter("ground_grid"), "Painted: the grid is on")
	assert_eq(painted.get_shader_parameter("grid_h2"), heights, "Painted: the same layers")
	var casters := 0
	for t in grid.tiles():
		var tile: MeshInstance3D = grid.tiles()[t]
		assert_eq(tile.material_override, painted, "tile %d: Painted" % t)
		var twin := tile.get_node_or_null(TerrainBackCaster.NAME) as MeshInstance3D
		if twin != null and twin.visible:
			casters += 1
			var caster := twin.material_override as ShaderMaterial
			assert_true(caster.get_shader_parameter("ground_grid"), "the caster displaces")
	assert_gt(casters, 0, "the corpus's relief casts through grid casters")
	surfaces.release()
	for t in grid.tiles():
		assert_null(grid.tiles()[t].material_override, "released")
	(m.root as Node).free()
	assert_false(
		PainterSurfaces.new().siblings()[0].get_shader_parameter("ground_grid"),
		"a painted ground with no grid leaves it off"
	)
