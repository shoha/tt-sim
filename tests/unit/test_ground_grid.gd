extends GutTest
## The displaced grid (GroundGrid; card terraform-p3-grid; docs/systems/authored_terrain.md "The
## displaced grid"). The grid law: with the switch on, on a map with a terrain section, the load
## draws the ground with the grid and builds no chunk, and after the build, on every frame of a
## held raise across both corpus rivers (TerraBridge.held) and after its release, every tile's
## height layer holds the derive's tile_bytes kind 4 and its rule-field layer kind 5, bit for bit,
## and every tile's AABB spans the derive's tile_range over its vertices. Both looks draw the
## tiles: the Classic ground material and the painted one (PainterSurfaces) carry the grid's
## uniforms, and the painted back-face casters displace with the grid's own caster material.

const CELLS := Vector2i(24, 24)
const MAX_FRAMES := 600
const DABS := 24
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}


func after_each() -> void:
	TerraCore.switch_override = null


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
		var aabb := (tile.mesh as ArrayMesh).custom_aabb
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
	TerraCore.switch_override = true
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


func test_both_looks_draw_the_grid() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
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
