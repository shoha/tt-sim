extends GutTest

## Guards the Metal 31-varying ceiling across all 10 Painted shaders that previously failed
## compilation on macOS Metal (Forward Mobile and Forward+):
##   - painter_ground_dab.gdshader (via painter_ground_body.gdshaderinc)
##   - painter_plant.gdshader (via painter_selector.gdshaderinc + painter_flower_marks.gdshaderinc)
##   - painter_structure_manner.gdshader
##   - all 7 painter_tree_blockin*.gdshader variants (via painter_tree_blockin_body.gdshaderinc)
## Godot allocates 15 built-in spatial varyings on Metal, leaving 16 user varyings maximum.

const METAL_TEN: Array[String] = [
	"res://painter/shaders/painter_ground_dab.gdshader",
	"res://painter/shaders/painter_plant.gdshader",
	"res://painter/shaders/painter_structure_manner.gdshader",
	"res://painter/shaders/painter_tree_blockin.gdshader",
	"res://painter/shaders/painter_tree_blockin_fast.gdshader",
	"res://painter/shaders/painter_tree_blockin_burn.gdshader",
	"res://painter/shaders/painter_tree_blockin_glass.gdshader",
	"res://painter/shaders/painter_tree_blockin_bare.gdshader",
	"res://painter/shaders/painter_tree_blockin_fast_bare.gdshader",
	"res://painter/shaders/painter_tree_blockin_bare_burn.gdshader",
	"res://painter/shaders/painter_tree_impostor.gdshader",
	"res://painter/shaders/painter_tree_impostor_bake_blockin.gdshader",
	"res://painter/shaders/painter_tree_impostor_bake_stroke.gdshader",
	"res://painter/shaders/painter_water.gdshader",
	"res://painter/shaders/painter_structure.gdshader",
	"res://painter/shaders/painter_prop.gdshader",
	"res://painter/shaders/painter_yard.gdshader",
	"res://painter/shaders/painter_ground_clip_fast.gdshader",
]

const SELECTOR_SHADERS: Array[String] = [
	"res://painter/shaders/painter_plant.gdshader",
	"res://painter/shaders/painter_solid.gdshader",
	"res://painter/shaders/painter_grass_mark.gdshader",
	"res://painter/shaders/painter_grass_mark_nostencil.gdshader",
	"res://painter/shaders/painter_water_layer.gdshader",
	"res://painter/shaders/painter_ballistic_waterfall.gdshader",
	"res://painter/shaders/painter_cave_rock.gdshader",
]

const TREE_STROKE_SHADERS: Array[String] = [
	"res://painter/shaders/painter_tree_stroke.gdshader",
	"res://painter/shaders/painter_tree_stroke_bare.gdshader",
	"res://painter/shaders/painter_tree_stroke_burn.gdshader",
	"res://painter/shaders/painter_tree_stroke_bare_burn.gdshader",
	"res://painter/shaders/painter_tree_stroke_glass.gdshader",
	"res://painter/shaders/painter_tree_impostor_bake_stroke.gdshader",
]


func _count_varyings(path: String) -> int:
	var count := 0
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		if line.begins_with("varying "):
			count += 1
	return count


func test_all_ten_painted_shaders_and_selector_includers_load_and_compile() -> void:
	for path: String in METAL_TEN:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)
	for path: String in SELECTOR_SHADERS:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)


func test_packed_varying_budgets_preserve_metal_headroom() -> void:
	# Ground body (including PAINTER_DAB's v_site + v_loss): 12 user varyings -> 27/31 Metal slots.
	assert_lte(
		_count_varyings("res://painter/shaders/painter_ground_body.gdshaderinc"),
		12,
		"painter_ground_body user varyings stay <= 12 (27/31 Metal slots with PAINTER_DAB)"
	)
	# Manner shader: 12 user varyings -> 27/31 Metal slots (4 full vec4 slots free for P1c).
	assert_lte(
		_count_varyings("res://painter/shaders/painter_structure_manner.gdshader"),
		12,
		"painter_structure_manner user varyings stay <= 12 (27/31 Metal slots)"
	)
	# Block-in body (shared by all 7 variants + bake): 10 user varyings -> 25/31 Metal slots.
	assert_lte(
		_count_varyings("res://painter/shaders/painter_tree_blockin_body.gdshaderinc"),
		10,
		"painter_tree_blockin_body user varyings stay <= 10 (25/31 Metal slots)"
	)
	# Octahedral tree impostor shader: 11 user varyings -> 26/31 Metal slots (5 slots free).
	assert_lte(
		_count_varyings("res://painter/shaders/painter_tree_impostor.gdshader"),
		11,
		"painter_tree_impostor user varyings stay <= 11 (26/31 Metal slots)"
	)
	# Plant shader across all included files (minus SELECTOR_SOLID's f_plane and
	# FOLIAGE_PAINTED_LIGHT's eye_light, neither active in painter_plant): 11 user varyings -> 26/31.
	var plant_total := (
		_count_varyings("res://painter/shaders/painter_plant.gdshader")
		+ _count_varyings("res://painter/shaders/painter_flower_marks.gdshaderinc")
		+ (_count_varyings("res://painter/shaders/painter_selector.gdshaderinc") - 1)
		+ (_count_varyings("res://shaders/wind_foliage_include.gdshaderinc") - 1)
	)
	assert_lte(
		plant_total, 12, "painter_plant user varyings stay <= 12 (26/31 Metal slots, 5 free)"
	)
	# Painted water shader: 6 user varyings -> 21/31 Metal slots (<= 8 user varyings budget).
	assert_lte(
		_count_varyings("res://painter/shaders/painter_water.gdshader"),
		6,
		"painter_water user varyings stay <= 6 (<= 21/31 Metal slots)"
	)
	assert_lte(
		_count_varyings("res://painter/shaders/painter_water_layer.gdshader"),
		6,
		"painter_water_layer user varyings stay <= 6 (<= 21/31 Metal slots)"
	)
	assert_lte(
		_count_varyings("res://painter/shaders/painter_ballistic_waterfall.gdshader"),
		5,
		"painter_ballistic_waterfall user varyings stay <= 5 (<= 20/31 Metal slots)"
	)
	assert_lte(
		_count_varyings("res://painter/shaders/painter_cave_rock.gdshader"),
		5,
		"painter_cave_rock user varyings stay <= 5 (<= 20/31 Metal slots)"
	)
	assert_lte(
		_count_varyings("res://painter/shaders/painter_grass_mark_body.gdshaderinc"),
		3,
		"painter_grass_mark_body user varyings stay <= 3 (0 new Metal varyings)"
	)
	# Painted structure, prop, and yard shaders (with W1 wet-bank darkening: 0 new varyings).
	assert_lte(
		_count_varyings("res://painter/shaders/painter_structure.gdshader"),
		14,
		"painter_structure user varyings stay <= 14 (29/31 Metal slots)"
	)
	assert_lte(
		_count_varyings("res://painter/shaders/painter_prop.gdshader"),
		10,
		"painter_prop user varyings stay <= 10 (25/31 Metal slots)"
	)
	assert_lte(
		_count_varyings("res://painter/shaders/painter_yard.gdshader"),
		8,
		"painter_yard user varyings stay <= 8 (23/31 Metal slots)"
	)
	# V2 fire / smoke / ember shaders: strictly <= 6 user varyings (<= 21/31 Metal slots).
	for fire_shader: String in [
		"res://shaders/fire_flames.gdshader",
		"res://shaders/fire_smoke_v2.gdshader",
		"res://shaders/fire_embers.gdshader",
	]:
		var sh := load(fire_shader) as Shader
		assert_not_null(sh, "%s loads" % fire_shader)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % fire_shader)
		assert_lte(
			_count_varyings(fire_shader),
			6,
			"%s user varyings stay <= 6 (<= 21/31 Metal slots)" % fire_shader
		)


## Regression guard for Forward+ depth pre-pass DCE in painter_tree_stroke_body.gdshaderinc:
## reading v_col anywhere in fragment()'s ALPHA / discard path (as brush == 15 once did) keeps
## ~400 lines of vertex color/palette/light-pool math alive during Forward+'s depth pre-pass.
func test_painter_tree_stroke_variants_compile_and_keep_v_col_out_of_depth_prepass() -> void:
	for path: String in TREE_STROKE_SHADERS:
		var sh := load(path) as Shader
		assert_not_null(sh, "%s loads" % path)
		assert_true(sh.get_rid().is_valid(), "%s compiles" % path)
	var body_path := "res://painter/shaders/painter_tree_stroke_body.gdshaderinc"
	assert_lte(
		_count_varyings(body_path),
		7,
		"painter_tree_stroke_body user varyings stay <= 7 (0 new Metal varyings)"
	)
	var src := FileAccess.get_file_as_string(body_path)
	var frag_start := src.find("void fragment()")
	assert_gt(frag_start, 0, "void fragment() found in painter_tree_stroke_body.gdshaderinc")
	var frag_end := src.find("void light()", frag_start)
	assert_gt(frag_end, frag_start, "void light() follows void fragment()")
	var frag_body := src.substr(frag_start, frag_end - frag_start)

	var v_col_re := RegEx.create_from_string("\\bv_col\\b")
	var color_only_re := RegEx.create_from_string("^(ALBEDO|EMISSION)\\s*=")
	for raw_line: String in frag_body.split("\n"):
		var code := raw_line.split("//")[0].strip_edges()
		if code.is_empty():
			continue
		if v_col_re.search(code) != null:
			assert_not_null(
				color_only_re.search(code),
				"v_col in fragment() may only feed ALBEDO/EMISSION, never ALPHA/discard: %s" % code
			)

	var brush15_start := frag_body.find("abs(v_brush - 15.0)")
	assert_gt(brush15_start, 0, "brush == 15 branch found")
	var brush15_end := frag_body.find("} else {", brush15_start)
	assert_gt(brush15_end, brush15_start, "brush == 15 branch closes before default else")
	var brush15_code := ""
	for raw_line: String in frag_body.substr(brush15_start, brush15_end - brush15_start).split(
		"\n"
	):
		brush15_code += raw_line.split("//")[0] + "\n"
	assert_true(brush15_code.contains("v_key"), "brush == 15 seeds bristle hash from v_key")
	assert_null(v_col_re.search(brush15_code), "brush == 15 code never references v_col")
