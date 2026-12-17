extends GutTest

## Room water: the water under the light pools mirrors the light-pool field's sources
## (LightPoolField.mirror_sources, handed to the water material by PainterWater) and draws through
## room_water.gdshaderinc, the one path under light_pool_on.

const WATER_SHADER := "res://painter/shaders/painter_water.gdshader"
const ROOM_INC := "res://painter/shaders/room_water.gdshaderinc"


func test_mirror_sources_pack_largest_first_and_pad() -> void:
	var field := LightPoolField.new()
	var hearth := {"position": Vector2(1, 2), "radius": 3.0, "kind": "hearth"}
	field.set_light("a", hearth)
	field.set_light("b", {"position": Vector3(4, 0, 5), "radius": 6.0, "strength": 0.9})
	var out := field.mirror_sources(4)
	var src: PackedVector4Array = out["src"]
	var col: PackedVector4Array = out["col"]
	assert_eq(src.size(), 4)
	assert_eq(col.size(), 4)
	assert_eq(src[0], Vector4(4, LightPoolField.FLAME_Y["torch"], 5, 6.0), "the larger source first")
	assert_eq(src[1], Vector4(1, LightPoolField.FLAME_Y["hearth"], 2, 3.0))
	assert_almost_eq(col[0].w, 0.9, 1e-6)
	assert_eq(src[2], Vector4.ZERO, "padded with no source")


func test_revision_moves_with_every_change() -> void:
	var field := LightPoolField.new()
	var r0 := field.revision
	field.set_light("a", {"position": Vector2.ZERO, "radius": 3.0})
	assert_gt(field.revision, r0)
	var r1 := field.revision
	field.set_light("a", {"position": Vector2.ZERO, "radius": 3.0})
	assert_eq(field.revision, r1, "an unchanged record is no change")
	field.remove_light("a")
	assert_gt(field.revision, r1)


func test_room_uniforms_match_the_include() -> void:
	var inc := FileAccess.get_file_as_string(ROOM_INC)
	for uniform: StringName in PainterWater.ROOM_SRC_UNIFORMS:
		assert_true(inc.contains("uniform vec4 %s[RW_SRC]" % uniform), "declares %s" % uniform)
	assert_true(inc.contains("#define RW_SRC %d" % LightPoolField.MIRROR_MAX))


func test_water_draws_room_water_under_the_pools_only() -> void:
	var code := FileAccess.get_file_as_string(WATER_SHADER)
	assert_true(code.contains('#include "%s"' % ROOM_INC))
	assert_false(code.contains("pond_probe"), "no probe switch")
	assert_false(code.contains("lp_water("), "one path under the pools")
	var at := code.find("room_water(world_pos")
	var gate := code.rfind("if (light_pool_on > 0.0)", at)
	assert_gt(gate, -1, "room water is drawn only inside the light_pool_on branch")
	assert_eq(code.count("room_water("), 1)
	assert_eq(code.count("rw_frame("), 1)
