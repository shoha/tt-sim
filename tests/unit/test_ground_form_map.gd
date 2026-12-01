extends GutTest
## GroundFormMap (card look-relief): the landform map the painted ground's aspect light reads. Its
## size follows the map's extent at about TEXEL_M per texel, its two slopes keep a hill's side and
## lose a bump a bush wide, a worker's build is the synchronous one's bytes, and PainterGroundField
## builds it off the main thread while the ground is edited and binds it beside the shading field.


func _doc(cells: Vector2i) -> MapDocument:
	var doc := MapDocument.new()
	doc.size_cells = cells
	doc.sample_spacing_m = 0.25
	var heights := PackedFloat32Array()
	heights.resize(doc.samples_x() * doc.samples_z())
	doc.heights = heights
	return doc


## A slope of `grade` m/m along x with a 1 m bump one metre across in the middle.
func _slope_doc(cells: int, grade: float) -> MapDocument:
	var doc := _doc(Vector2i(cells, cells))
	var w := doc.samples_x()
	var d := doc.samples_z()
	var step := doc.sample_step().x
	var heights := doc.heights
	for z in d:
		for x in w:
			var bump := 1.0 if (absi(x - w / 2) <= 2 and absi(z - d / 2) <= 2) else 0.0
			heights[z * w + x] = grade * x * step + bump
	doc.heights = heights
	return doc


func _form(doc: MapDocument) -> Image:
	return GroundFormMap.form_image(doc.heights, doc.samples_x(), doc.samples_z(), doc.extent_m())


func test_the_size_follows_the_extent() -> void:
	var doc := _doc(Vector2i(20, 30))
	var img := _form(doc)
	var ext := doc.extent_m()
	assert_eq(img.get_format(), Image.FORMAT_RGBAH)
	assert_eq(img.get_width(), maxi(2, roundi(ext.x / GroundFormMap.TEXEL_M)))
	assert_eq(img.get_height(), maxi(2, roundi(ext.y / GroundFormMap.TEXEL_M)))


func test_both_slopes_keep_a_hill_and_lose_a_small_bump() -> void:
	var img := _form(_slope_doc(30, 0.2))
	var cx := img.get_width() / 2
	var cz := img.get_height() / 2
	var away := img.get_pixel(cx, cz + 5)
	assert_almost_eq(away.r, 0.2, 0.03, "the fine slope along x survives the low pass")
	assert_almost_eq(away.b, 0.2, 0.03, "and the coarse one")
	assert_almost_eq(away.g, 0.0, 0.03, "no slope across it")
	assert_almost_eq(away.a, 0.0, 0.03)
	# Beside the bump (a texel either side of it) the fine slope is bent a little, the coarse less.
	for dx in [-1, 1]:
		var near := img.get_pixel(cx + dx, cz)
		assert_almost_eq(near.r, 0.2, 0.12, "the bump is mostly gone from the fine slope")
		assert_almost_eq(near.b, 0.2, 0.05, "and all but gone from the coarse")


## Card look-relief-polish: the coarse pass clamped at the map's edge, so a plane tilted 0.02 read
## 0.002 at the edge texel of a 45 m map (the soft patches at an authored map's edges).
func test_a_tilted_plane_reads_its_grade_up_to_the_edge() -> void:
	# The edge rows, away from the bump in the middle.
	var img := _form(_slope_doc(46, 0.02))
	for z in [0, 1, img.get_height() - 2, img.get_height() - 1]:
		for x in img.get_width():
			var c := img.get_pixel(x, z)
			assert_almost_eq(c.b, 0.02, 0.003, "the coarse grade at texel (%d, %d)" % [x, z])
			assert_almost_eq(c.r, 0.02, 0.003, "the fine grade at texel (%d, %d)" % [x, z])
			assert_almost_eq(c.a, 0.0, 0.003, "no coarse slope across it at (%d, %d)" % [x, z])


func test_a_worker_build_is_the_synchronous_build() -> void:
	var doc := _slope_doc(24, 0.15)
	var job := GroundFormMap.job(doc)
	var task := WorkerThreadPool.add_task(GroundFormMap.run.bind(job), false, "form test")
	WorkerThreadPool.wait_for_task_completion(task)
	var image: Image = job["image"]
	assert_eq(image.get_data(), _form(doc).get_data())


func test_an_edit_builds_the_form_on_a_worker_and_lands_it() -> void:
	var doc := MapDocument.create_flat(Vector2i(24, 24), "grass_meadow", "test", 7)
	var heights := doc.heights.duplicate()
	for z in doc.samples_z():
		for x in doc.samples_x():
			var p := doc.sample_to_world(Vector2(x, z))
			heights[doc.sample_index(x, z)] = sin(p.x * 0.2) * 2.0
	doc.heights = heights
	var map := Node3D.new()
	add_child_autofree(map)
	var terrain := AuthoredTerrain.create(doc)
	map.add_child(terrain)
	var keeper := PainterGroundField.new()
	keeper.sync(terrain, [])
	assert_false(keeper.building_form(), "a new terrain's first form is built at once")
	var first := keeper.form().texture()
	assert_not_null(first)
	assert_eq(keeper.form().image().get_data(), _form(doc).get_data())
	heights = doc.heights.duplicate()
	for i in heights.size():
		heights[i] = -heights[i]
	doc.heights = heights
	terrain.ground_edited.emit(Rect2i(0, 0, doc.samples_x(), doc.samples_z()))
	# Past the wait between builds (real time: the frames of a headless run are short).
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < PainterGroundField.FORM_EVERY_MS + 20:
		OS.delay_msec(10)
	keeper.sync(terrain, [])
	assert_true(keeper.building_form(), "an edit's form runs on a worker")
	var frames := 0
	while keeper.building_form() and frames < 300:
		await wait_process_frames(1)
		frames += 1
	assert_false(keeper.building_form(), "landed in %d frames" % frames)
	assert_eq(keeper.form().texture(), first, "the same texture object, so bound materials follow")
	assert_eq(keeper.form().image().get_data(), _form(doc).get_data(), "the edited heights' form")
	keeper.release()


func test_the_field_binds_the_form_beside_the_shading_field() -> void:
	var text := FileAccess.get_file_as_string("res://painter/painter_ground_field.gd")
	assert_string_contains(text, 'set_shader_parameter(&"form_map"')
	var body := FileAccess.get_file_as_string("res://painter/shaders/painter_ground_body.gdshaderinc")
	assert_string_contains(body, "uniform sampler2D form_map")
	assert_string_contains(body, "uniform float relief_on = 1.0;")
