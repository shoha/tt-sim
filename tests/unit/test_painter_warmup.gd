extends GutTest

## The painted look's warm-up (PainterWarmup): it covers every painter shader the painter draws, its
## copied shader paths are the owners' and its vertex layouts make the surface formats the real
## producers make (and the ones measured on a live Painted level).

const MEASURED_GROUND := 0x800001037
const MEASURED_LIT := 0x80000101f
const MEASURED_TREE := 0x800001031
## CUSTOM1 is one float (the ledge width); TEX_UV carries a log end's disc.
const MEASURED_MANNER := 0x80004f0ff
const MEASURED_YARD := 0x80000100f


func _format_of(sample: Dictionary) -> int:
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(
		Mesh.PRIMITIVE_TRIANGLES, sample.arrays, [], {}, int(sample.get("flags", 0))
	)
	return mesh.surface_get_format(0)


func _sample_named(sample_name: String) -> Dictionary:
	for sample in PainterWarmup.collect(false) + PainterWarmup.collect(true):
		if sample.name == sample_name:
			return sample
	return {}


func test_every_painter_shader_is_warmed() -> void:
	var covered := PainterWarmup.covered_shaders()
	var dir := DirAccess.open("res://painter/shaders")
	assert_not_null(dir)
	var found := 0
	for file in dir.get_files():
		if file.ends_with(".gdshader"):
			found += 1
			assert_true(
				covered.has("res://painter/shaders/" + file),
				"%s is in PainterWarmup.covered_shaders()" % file
			)
	assert_eq(found, covered.size(), "no covered shader is missing from painter/shaders")


func test_every_drawn_shader_has_a_sample() -> void:
	var named := {}
	for sample in PainterWarmup.collect(false) + PainterWarmup.collect(true):
		named[(sample.material as ShaderMaterial).shader.resource_path] = true
	for path in PainterWarmup.covered_shaders():
		if path != PainterWarmup.SKY:
			assert_true(named.has(path), "%s has a warm-up sample" % path)


func test_the_copied_constants_are_the_owners() -> void:
	assert_eq(PainterWarmup.GROUND, PainterSurfaces.GROUND_SHADER)
	assert_eq(PainterWarmup.GROUND_BAKE, PainterSurfaces.GROUND_BAKE_SHADER)
	assert_eq(PainterWarmup.GROUND_CLIP, PainterSurfaces.GROUND_CLIP_SHADER)
	assert_eq(PainterWarmup.GROUND_CLIP_FAST, PainterSurfaces.GROUND_CLIP_FAST_SHADER)
	assert_eq(PainterWarmup.GROUND_DAB, PainterSurfaces.DAB_SHADER)
	assert_eq(PainterWarmup.DAB_FLAGS, PainterDabs.FORMAT)
	assert_eq(PainterWarmup.TERRAIN_CASTER, TerrainBackCaster.SHADER)
	assert_eq(PainterWarmup.PLANT, PainterSurfaces.PLANT_SHADER)
	assert_eq(PainterWarmup.GRASS_MARK, PainterGrassMarks.SHADER)
	assert_eq(PainterWarmup.GRASS_MARK_NOSTENCIL, PainterGrassMarks.SHADER_NO_STENCIL)
	assert_eq(PainterWarmup.SOLID, PainterSurfaces.SOLID_SHADER)
	assert_eq(PainterWarmup.STRUCTURE, PainterBuildings.SHADER)
	assert_eq(PainterWarmup.YARD, PainterBuildings.YARD_SHADER)
	assert_eq(PainterWarmup.YARD_GROUND, PainterBuildings.YARD_GROUND_SHADER)
	assert_eq(PainterWarmup.PROP, PainterVillage.PROP_SHADER)
	assert_eq(PainterWarmup.MANNER, PainterMannerHost.SHADER)
	assert_eq(PainterWarmup.TREE_STROKE, PainterTrees.STROKE_SHADER)
	assert_eq(PainterWarmup.TREE_BLOCKIN, PainterTrees.BLOCKIN_SHADER)
	assert_eq(PainterWarmup.TREE_STROKE_BARE, PainterTrees.STROKE_BARE_SHADER)
	assert_eq(PainterWarmup.TREE_BLOCKIN_BARE, PainterTrees.BLOCKIN_BARE_SHADER)
	assert_eq(PainterWarmup.TREE_BLOCKIN_FAST, PainterTreeFast.SHADER)
	assert_eq(PainterWarmup.TREE_BLOCKIN_FAST_BARE, PainterTreeFast.BARE_SHADER)
	assert_eq(PainterWarmup.TREE_IMPOSTOR, PainterTreeImpostor.SHADER)
	assert_eq(PainterWarmup.TREE_BAKE_BLOCKIN, PainterTreeImpostorBake.BAKE_BLOCKIN_SHADER)
	assert_eq(PainterWarmup.TREE_BAKE_STROKE, PainterTreeImpostorBake.BAKE_STROKE_SHADER)
	assert_eq(PainterWarmup.WATER, PainterWater.SHADER)
	assert_eq(PainterWarmup.WATERFALL, PainterWater.FALL_SHADER)
	assert_eq(PainterWarmup.WATER_LAYER, WaterLayer.SHADER_PATH)
	assert_eq(PainterWarmup.BALLISTIC_WATERFALL, BallisticWaterfall.CURTAIN_SHADER)
	assert_eq(PainterWarmup.WATERFALL_MIST, BallisticWaterfall.MIST_SHADER)
	assert_eq(PainterWarmup.CAVE_ROCK, CaveOverhangCollar.SHADER_PATH)
	assert_eq(PainterWarmup.SKY, PainterScene.SKY_SHADER)
	assert_eq(PainterWarmup.MANNER_FLAGS, PainterMannerMesh.FORMAT)
	assert_eq(PainterWarmup.FRAME_FLAGS, WaterFallFrames.FORMAT)
	assert_eq(PainterWarmup.BALLISTIC_FALL_FLAGS, BallisticWaterfall.FORMAT)
	assert_eq(PainterWarmup.DEFAULT_SHEET, RenderStyle.DEFAULT_SHEET)


func test_the_layouts_make_the_measured_formats() -> void:
	assert_eq(_format_of(_sample_named("ground")), MEASURED_GROUND)
	assert_eq(_format_of(_sample_named("ground_plain")), _format_of(_sample_named("solid_plain")))
	assert_eq(_format_of(_sample_named("plant_lit")), MEASURED_LIT)
	assert_eq(_format_of(_sample_named("solid_lit")), MEASURED_LIT)
	# A structure surface's (StructureGeometry.surface_arrays, UV2 included).
	assert_eq(
		_format_of(_sample_named("structure")),
		_format_of({"arrays": StructureWarmup.quad_arrays()}),
		"structure"
	)
	assert_eq(_format_of(_sample_named("tree_stroke")), MEASURED_TREE)
	assert_eq(_format_of(_sample_named("tree_stroke_bare")), MEASURED_TREE)
	assert_eq(_format_of(_sample_named("manner")), MEASURED_MANNER)
	assert_eq(_format_of(_sample_named("yard")), MEASURED_YARD)
	assert_eq(_format_of(_sample_named("yard_ground")), MEASURED_YARD)


func test_the_layouts_match_the_real_producers() -> void:
	assert_eq(
		_format_of(_sample_named("tree_stroke")),
		PainterTreeMeshes.strokes(0, 1).surface_get_format(0),
		"tree strokes"
	)
	assert_eq(
		_format_of(_sample_named("tree_blockin")),
		PainterTreeMeshes.block(1).surface_get_format(0),
		"tree blocks"
	)
	assert_eq(
		_format_of(_sample_named("tree_impostor")),
		PainterTreeImpostor.quad_mesh().surface_get_format(0),
		"tree impostor"
	)
	var chunk: Dictionary = TerrainMeshBuilder.warmup_samples()[0]
	assert_eq(_format_of(_sample_named("ground")), _format_of(chunk), "ground chunk")
	# The authored water surface and the falls carry the fall frames (WaterFallFrames).
	var water := AuthoredWater.warmup_samples()
	assert_eq(_format_of(_sample_named("water_framed")), _format_of(water[0]), "water surface")
	assert_eq(_format_of(_sample_named("waterfall")), _format_of(water[1]), "falls")
	# A manner mesh drawn from a structure surface (PainterMannerMesh.build, its ledge widths).
	var quad := StructureWarmup.quad_arrays()
	var tags := PackedInt32Array()
	tags.resize((quad[Mesh.ARRAY_VERTEX] as PackedVector3Array).size())
	tags.fill(-1)
	var manner := PainterMannerMesh.build(quad, tags, PackedStringArray(), {}, {})
	assert_eq(
		_format_of(_sample_named("manner")),
		_format_of({"arrays": manner.draw, "flags": PainterMannerMesh.FORMAT}),
		"manner mesh"
	)
	# A cell of the small stones' dabs (PainterDabs, its own shader).
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.new()
	terrain.document = MapDocument.create_flat(Vector2i(8, 8), "grass", "test", 7)
	map.add_child(terrain)
	var dabs := PainterDabs.new()
	dabs.sync(map, terrain, ShaderMaterial.new(), [PainterSites.site(0.5, 0.5, 0.2, 0.0, 0.1)])
	var cell := dabs.holder().get_child(0) as MeshInstance3D
	assert_eq(_format_of(_sample_named("ground_dab")), cell.mesh.surface_get_format(0), "dabs")
	dabs.clear()


func test_headless_is_ready_and_starts_nothing() -> void:
	if PainterWarmup.available():
		pending("a window can draw: the warm-up would start")
		return
	PainterWarmup.start()
	PainterWarmup.request(true)
	assert_true(PainterWarmup.is_ready(true))


## The engine's sun shadow tier setter clears every 3D shader's pipelines even for the tier
## already set, so re-applying it at each map load while the warm-up's workers build the new
## world's pipelines fails with "Invalid Task ID" at the workers' mesh_create_from_surfaces. The
## tier is set only when it changes (SunShadowQuality.set_quality).
func test_the_sun_shadow_tier_is_set_only_when_it_changes() -> void:
	SunShadowQuality.reset()
	var fresh := SunShadowQuality.current()
	assert_eq(fresh, int(ProjectSettings.get_setting(SunShadowQuality.SETTING)), "the project's")
	assert_false(SunShadowQuality.set_quality(fresh), "the tier in force: no engine call")
	var other := RenderingServer.SHADOW_QUALITY_HARD
	assert_ne(other, fresh)
	assert_true(SunShadowQuality.set_quality(other), "a new tier is set")
	assert_eq(SunShadowQuality.current(), other)
	assert_false(SunShadowQuality.set_quality(other), "and not again")
	assert_true(SunShadowQuality.set_quality(fresh))
	SunShadowQuality.reset()


## Every script of the game sets the tier through SunShadowQuality, so a map load never calls the
## engine's setter with the tier in force.
func test_nothing_calls_the_engine_tier_setter_directly() -> void:
	var direct := "RenderingServer.directional_soft_shadow_filter_set_quality("
	var callers: Array[String] = []
	var roots := ["res://autoloads", "res://scenes", "res://utils", "res://painter", "res://tools"]
	for root: String in roots:
		_scripts_calling(root, direct, callers)
	assert_eq(callers, ["res://utils/sun_shadow_quality.gd"], "only SunShadowQuality calls it")


## The scripts under `dir` with a code line holding `text`; a render job's gitignored `local`
## folder (probes) is left out.
func _scripts_calling(dir: String, text: String, out: Array[String]) -> void:
	for sub: String in DirAccess.get_directories_at(dir):
		if sub != "local":
			_scripts_calling(dir.path_join(sub), text, out)
	for file: String in DirAccess.get_files_at(dir):
		if not file.ends_with(".gd"):
			continue
		var path := dir.path_join(file)
		for line: String in FileAccess.get_file_as_string(path).split("\n"):
			if line.contains(text) and not line.strip_edges().begins_with("#"):
				out.append(path)
				break
