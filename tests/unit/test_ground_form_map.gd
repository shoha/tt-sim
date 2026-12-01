extends GutTest
## GroundFormMap (card look-relief): the landform map the painted ground's aspect light reads. Its
## size follows the map's extent at about TEXEL_M per texel, it low-passes a bump a bush wide away
## while a hill's slope survives, and PainterGroundField binds it beside the shading field.


func _doc(cells: Vector2i) -> MapDocument:
	var doc := MapDocument.new()
	doc.size_cells = cells
	doc.sample_spacing_m = 0.25
	var heights := PackedFloat32Array()
	heights.resize(doc.samples_x() * doc.samples_z())
	doc.heights = heights
	return doc


func test_the_size_follows_the_extent() -> void:
	var doc := _doc(Vector2i(20, 30))
	var img := GroundFormMap.form_image(doc)
	var ext := doc.extent_m()
	assert_eq(img.get_format(), Image.FORMAT_RH)
	assert_eq(img.get_width(), maxi(2, roundi(ext.x / GroundFormMap.TEXEL_M)))
	assert_eq(img.get_height(), maxi(2, roundi(ext.y / GroundFormMap.TEXEL_M)))


func test_a_small_bump_fades_and_a_slope_stays() -> void:
	var doc := _doc(Vector2i(30, 30))
	var w := doc.samples_x()
	var d := doc.samples_z()
	var step := doc.sample_step().x
	# A 1 m bump one metre across in the middle, on a slope of 0.2 m/m along x.
	var heights := doc.heights
	for z in d:
		for x in w:
			var bump := 1.0 if (absi(x - w / 2) <= 2 and absi(z - d / 2) <= 2) else 0.0
			heights[z * w + x] = 0.2 * x * step + bump
	doc.heights = heights
	var img := GroundFormMap.form_image(doc)
	var cx := img.get_width() / 2
	var cz := img.get_height() / 2
	var texel := doc.extent_m().x / img.get_width()
	var slope := (img.get_pixel(cx + 2, cz + 5).r - img.get_pixel(cx - 2, cz + 5).r) / (4.0 * texel)
	assert_almost_eq(slope, 0.2, 0.03, "the landform's slope survives the low pass")
	var expected := 0.2 * (cx + 0.5) * texel
	assert_lt(absf(img.get_pixel(cx, cz).r - expected), 0.25, "the bump is mostly gone")


func test_the_field_binds_the_form_beside_the_shading_field() -> void:
	var text := FileAccess.get_file_as_string("res://painter/painter_ground_field.gd")
	assert_string_contains(text, 'set_shader_parameter(&"form_map"')
	var body := FileAccess.get_file_as_string("res://painter/shaders/painter_ground_body.gdshaderinc")
	assert_string_contains(body, "uniform sampler2D form_map")
	assert_string_contains(body, "uniform float relief_on = 1.0;")
