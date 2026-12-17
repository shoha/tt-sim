extends GutTest

## The mood-set fire and roof numbers: PainterFireTint's globals (the smoke's two sides and the
## flames' heart) and PainterBuildings.paint_turn_share. The root defaults must reproduce the
## shaders' own constants exactly (share 0, turn 1) in every ordinary mood; a realm sets them.

const REALMS := ["otherworld.ember", "otherworld.fey"]


func test_core_sheet_lints_with_the_new_names() -> void:
	var text := FileAccess.get_file_as_string("res://painter/sheets/core.sheet")
	assert_eq(PainterSheet.lint(PainterSheet.parse(text)), PackedStringArray())
	for name in ["smoke", "smoke-shade", "flame-core"]:
		assert_true(PainterSheet.DEFAULT_ROLES.has(name), name)
	for name in ["paint-turn", "smoke-tint", "flame-core-tint"]:
		assert_true(PainterSheet.DEFAULT_NUMBERS.has(name), name)


func test_ordinary_moods_draw_the_shaders_own_tones() -> void:
	var sheet := PainterSheet.load_sheet("core")
	for mood: String in PainterSheet.MOODS:
		if REALMS.has(mood):
			continue
		for el in [-10.0, 5.0, 40.0]:
			var tones := PainterSheet.tones(sheet, mood, PainterSheet.clock_elevation(sheet, mood, el))
			for v: Vector4 in PainterFireTint.values(tones).values():
				assert_eq(v, Vector4.ZERO, "%s @%s" % [mood, el])
			assert_eq(PainterBuildings.paint_turn_share(sheet, mood, el), 1.0, mood)


func test_root_roles_hold_the_shader_constants() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var tones := PainterSheet.tones(sheet, "summer", 40.0)
	var want := {
		"smoke": Color(0.86, 0.81, 0.76),
		"smoke-shade": Color(0.44, 0.47, 0.62),
		"flame-core": Color(1.0, 0.88, 0.55),
	}
	for role: String in want:
		var lin: Color = (tones[role] as Color).srgb_to_linear()
		var c: Color = want[role]
		assert_almost_eq(Vector3(lin.r, lin.g, lin.b), Vector3(c.r, c.g, c.b), Vector3.ONE * 0.01, role)


func test_realms_set_their_fire_and_ember_its_roof_turn() -> void:
	var sheet := PainterSheet.load_sheet("core")
	var ember := PainterFireTint.values(PainterSheet.tones(sheet, "otherworld.ember", 40.0))
	assert_eq(ember[PainterFireTint.SMOKE_LIT].w, 1.0)
	assert_eq(ember[PainterFireTint.FLAME_CORE].w, 1.0)
	var lit: Vector4 = ember[PainterFireTint.SMOKE_LIT]
	assert_gt(lit.x, lit.z, "Ember's smoke is warm, not the cool gray")
	var fey := PainterFireTint.values(PainterSheet.tones(sheet, "otherworld.fey", 40.0))
	assert_eq(fey[PainterFireTint.SMOKE_LIT].w, 1.0)
	var share := PainterBuildings.paint_turn_share(sheet, "otherworld.ember", 40.0)
	assert_between(share, 0.0, 0.99)
	assert_eq(PainterBuildings.paint_turn_share(sheet, "otherworld.fey", 40.0), 1.0)


func test_the_shaders_read_the_globals() -> void:
	var smoke := FileAccess.get_file_as_string("res://shaders/fire_smoke_book.gdshader")
	assert_string_contains(smoke, "global uniform vec4 fire_smoke_lit")
	assert_string_contains(smoke, "global uniform vec4 fire_smoke_shade")
	var flames := FileAccess.get_file_as_string("res://shaders/fire_flames.gdshader")
	assert_string_contains(flames, "global uniform vec4 fire_flame_core")
	var common := FileAccess.get_file_as_string(
		"res://painter/shaders/painter_structure_common.gdshaderinc"
	)
	assert_string_contains(common, "uniform float paint_turn_share = 1.0")
	for name in [&"fire_smoke_lit", &"fire_smoke_shade", &"fire_flame_core"]:
		assert_true(ProjectSettings.has_setting("shader_globals/" + name), name)
