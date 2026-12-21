extends GutTest

## GroundClipmap edit-region emission, strip partitioning, and idle strip viewport release.

const BIOME := "grassland_meadow_summer_s1"

var _edits: Array[Rect2i] = []


func _terrain() -> AuthoredTerrain:
	var biome := PaletteLibrary.biome(BIOME)
	var doc := MapDocument.create_flat(Vector2i(16, 16), String(biome.ground_surface), "", 1234)
	doc.biome_ids = PackedStringArray([BIOME])
	var level := Node3D.new()
	add_child_autofree(level)
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, true, {})
	level.add_child(terrain)
	return terrain


func test_an_empty_replan_emits_no_edit() -> void:
	var terrain := _terrain()
	terrain.ground_edited.connect(func(r: Rect2i) -> void: _edits.append(r))
	_edits.clear()
	terrain.update_ground_region(Rect2i())
	assert_true(_edits.is_empty(), "a re-plan that redrew no sample (a Paint stroke's end)")
	terrain.update_ground_region(Rect2i(2, 3, 4, 5))
	assert_eq(_edits, [Rect2i(2, 3, 4, 5)] as Array[Rect2i], "a refreshed rectangle is emitted")


func test_a_strip_draws_in_parts_and_its_viewports_go_when_idle() -> void:
	var terrain := _terrain()
	var cm := GroundClipmap.new()
	cm.terrain = terrain
	terrain.add_child(cm)
	var plain := load("res://painter/shaders/painter_ground.gdshader") as Shader
	var mat := ShaderMaterial.new()
	mat.shader = plain
	cm.set_target(
		mat,
		load("res://painter/shaders/painter_ground_bake.gdshader") as Shader,
		load("res://painter/shaders/painter_ground_clip.gdshader") as Shader,
		plain
	)
	cm._levels[2] = cm._make_level(2)
	var job := GroundClipmapPlan.next_job(Rect2i(), Rect2i(-4, -4, 8, 8))
	assert_true(cm._begin_job(2, job), "the strips are made for the job")
	assert_eq(cm.strip_viewport_count(), 4)
	assert_eq(cm._parts.size(), 2, "a whole strip is two parts")
	assert_eq(cm.texels_baked, GroundClipmapPlan.PART_TEXELS, "one part drawn")
	cm._stage = 0
	cm._job = {}
	cm._release_idle(1.0)
	assert_eq(cm.strip_viewport_count(), 4, "kept while recently busy")
	cm._release_idle(GroundClipmap.STRIPS_IDLE_S)
	assert_eq(cm.strip_viewport_count(), 0, "freed once idle")
	assert_true(cm._begin_job(2, job), "and made again on demand")
	assert_eq(cm.strip_viewport_count(), 4)
