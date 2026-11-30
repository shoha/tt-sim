extends GutTest
## PainterBankMap (card look-banks round 3): where a graded path moved the ground, the earth banks'
## mask. It covers a path's grade and stops past its reach, takes only unmuted path primitives,
## binds nothing on a map without one, and follows a path that is added.

const PathKind := preload("res://utils/terraform/kinds/path/path_kind.gd")


## The mask's value at map point `p` on a grid of `size` samples `step` apart, first at `origin`.
func _at(img: Image, p: Vector2, origin: Vector2, step: Vector2) -> float:
	var i := Vector2i(roundi((p.x - origin.x) / step.x), roundi((p.y - origin.y) / step.y))
	return img.get_pixelv(i).r


func test_no_path_no_mask() -> void:
	var none: Array[PackedFloat32Array] = []
	var step := Vector2(0.25, 0.25)
	assert_null(PainterBankMap.mask_image(none, Vector2i(40, 40), Vector2(-5, -5), step))


func test_the_mask_covers_the_grade_and_stops_past_its_reach() -> void:
	var step := Vector2(0.25, 0.25)
	var origin := Vector2(-10, -10)
	var line := PackedVector2Array([Vector2(-6, 0), Vector2(6, 0)])
	var paths: Array[PackedFloat32Array] = [PathKind.make(2.0, 0, line)]
	var img := PainterBankMap.mask_image(paths, Vector2i(81, 81), origin, step)
	assert_not_null(img)
	assert_eq(img.get_format(), Image.FORMAT_R8)
	# The tread, the shoulder's middle and its end (half width 1, shoulder 1.2): the grade.
	for z: float in [0.0, 1.0, 1.6, 2.2]:
		assert_gt(_at(img, Vector2(0, z), origin, step), 0.5, "graded at %.1f m" % z)
		assert_gt(_at(img, Vector2(0, -z), origin, step), 0.5, "graded at -%.1f m" % z)
	# Past the reach (half width, shoulder and margin: 2.6 m) and past the line's ends.
	assert_lt(_at(img, Vector2(0, 2.8), origin, step), 0.05, "nothing past the reach")
	assert_lt(_at(img, Vector2(0, 5.0), origin, step), 0.01)
	assert_lt(_at(img, Vector2(9.0, 0.0), origin, step), 0.01, "nothing past the end")


func test_only_unmuted_paths_count() -> void:
	var t := TerraDoc.new()
	t.surfaces = PackedStringArray(["dirt_road_packed"])
	t.add(TerraCore.PLANE, PackedFloat32Array([2.0, 0.0, 0.3]))
	var line := PackedVector2Array([Vector2(0, -5), Vector2(0, 5)])
	t.add(TerraCore.PATH, PathKind.make(1.6, 0, line))
	t.add(TerraCore.PATH, PathKind.make(2.0, 0, line), TerraDoc.MUTED)
	var paths := PainterBankMap.paths_of(t)
	assert_eq(paths.size(), 1, "the plane and the muted path are left out")
	assert_almost_eq(paths[0][0], 1.6, 1e-6)
	# A copy: an edit of the document's array in place does not reach it.
	var data: PackedFloat32Array = t.prims[1]["data"]
	data.append_array(PackedFloat32Array([0.0, 9.0]))
	t.prims[1]["data"] = data
	assert_eq(paths[0].size(), 6, "the kept floats do not follow the document")
	assert_eq(PainterBankMap.paths_of(null).size(), 0)


func test_sync_binds_a_mask_only_with_a_path() -> void:
	var doc := MapDocument.create_flat(Vector2i(14, 9), "grass_meadow", "test", 7)
	var material := ShaderMaterial.new()
	var banks := PainterBankMap.new()
	banks.sync(doc, [material])
	assert_null(banks.texture(), "no terrain document, no mask")
	assert_false(bool(material.get_shader_parameter(&"bank_present")))
	var t := TerraDoc.new()
	t.surfaces = PackedStringArray(["dirt_road_packed"])
	doc.terra = t
	var line := PackedVector2Array([Vector2(-3, 0), Vector2(3, 0)])
	t.add(TerraCore.PATH, PathKind.make(1.6, 0, line))
	banks.sync(doc, [material])
	assert_not_null(banks.texture(), "a path makes a mask")
	assert_true(bool(material.get_shader_parameter(&"bank_present")))
	assert_eq(
		Vector2i(banks.texture().get_size()),
		Vector2i(doc.samples_x(), doc.samples_z()),
		"on the zone map's grid"
	)


func test_the_warm_colour_is_gone_at_dusk() -> void:
	# The sun at 18.5 h stands at 3.75 degrees (DefaultSun), at 13 h at 59.
	assert_lt(PainterBankMap.warmth(3.75), 0.1)
	assert_almost_eq(PainterBankMap.warmth(59.0), 1.0, 1e-6)
