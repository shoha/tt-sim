extends GutTest
## Card tree-giveway-ease: a painted tree the held water reaches gives way over
## PainterTrees.WATER_EASE_S instead of in one frame, its start staggered by the water's depth at
## its foot, and its masses, limbs, crown strokes and stems shrink by the one keep (both tree
## shaders read live_tree_keep and shrink every point into the foot).

const TREE_INC := "res://painter/shaders/painter_tree.gdshaderinc"
const STROKE_BODY := "res://painter/shaders/painter_tree_stroke_body.gdshaderinc"
const BLOCKIN_BODY := "res://painter/shaders/painter_tree_blockin_body.gdshaderinc"


func test_ease_runs_over_its_seconds_with_no_pop() -> void:
	assert_eq(PainterTrees.water_keep(0.0), 1.0, "whole at its stamp")
	assert_eq(PainterTrees.water_keep(-0.2), 1.0, "whole while it waits")
	assert_eq(PainterTrees.water_keep(PainterTrees.WATER_EASE_S), 0.0, "gone at the ease's end")
	assert_between(PainterTrees.WATER_EASE_S, 0.3, 0.5, "the card's 0.3 to 0.5 s")
	var prev := 1.0
	var worst := 0.0
	var t := 0.0
	while t <= PainterTrees.WATER_EASE_S + 0.05:
		var k := PainterTrees.water_keep(t)
		assert_true(k <= prev + 1e-6, "never grows back while it gives way (%.3f s)" % t)
		worst = maxf(worst, prev - k)
		prev = k
		t += 1.0 / 60.0
	# A one-frame collapse moved 1.0; the eased one moves at most a sixth of the tree a frame.
	assert_lt(worst, 0.17, "the largest one-frame step at 60 fps (%.3f)" % worst)
	var late := PainterTrees.water_keep(PainterTrees.WATER_EASE_S * 0.9)
	assert_lt(late, 0.05, "the last frames move the least")


func test_stagger_takes_the_deepest_first() -> void:
	var deep := PainterTrees.water_delay(PainterTrees.WATER_STAGGER_DEPTH + 0.2)
	var just := PainterTrees.water_delay(ScatterHide.DEPTH_M)
	assert_eq(deep, 0.0, "deep water: at once")
	assert_almost_eq(just, PainterTrees.WATER_STAGGER_S, 1e-6, "only just covered: the longest wait")
	var prev := INF
	for i in 12:
		var d := ScatterHide.DEPTH_M + i * 0.05
		var wait := PainterTrees.water_delay(d)
		assert_true(wait <= prev, "a deeper foot never waits longer (%.2f m)" % d)
		prev = wait


func test_shader_ease_matches_the_cpu_twin() -> void:
	var src := FileAccess.get_file_as_string(TREE_INC)
	assert_string_contains(src, "const float TREE_WATER_EASE_S = %.2f;" % PainterTrees.WATER_EASE_S)
	assert_string_contains(src, "uniform float %s" % PainterTrees.WATER_CLOCK)
	assert_eq(PainterTrees.WATER_TEXEL, 7 * 4 + 3, "the stamp is texel 7 w")


## Trunk and branches follow the crown: the block-in (masses and limbs) and the strokes (crown
## strokes and stems) both shrink by live_tree_keep, and neither keeps its own binary collapse.
func test_every_tree_part_reads_the_one_keep() -> void:
	for path: String in [STROKE_BODY, BLOCKIN_BODY]:
		var src := FileAccess.get_file_as_string(path)
		assert_string_contains(src, "live_tree_keep(MODEL_MATRIX[3].xyz, texelFetch(tree_tex, ivec2(7,")
		assert_string_contains(src, "live_tree_shrink(VERTEX,")
		var own := src.contains("live_water_keep(MODEL_MATRIX")
		assert_false(own, "%s: no binary collapse of its own" % path)


func test_stamp_row_texel_is_free_in_the_tree_row() -> void:
	var d := {
		"crown_c": Vector3.ZERO,
		"crown_r": Vector3.ONE,
		"n_ell": 1,
		"n_seg": 0,
		"seg_base": 0,
		"slot_base": 0,
		"n_slots": 4,
		"has_crown": true,
		"multi": false,
		"aabb": AABB(Vector3.ZERO, Vector3.ONE),
		"sh_base": 0,
		"n_shadow": 0,
		"n_live": 4,
	}
	var row := PainterTreePack.tree_row(d, 0, 0, 0, 0.0, 0.0, 0.0, 0.0)
	assert_eq(row.size(), PainterTreePack.TREE_W * 4)
	assert_eq(row[PainterTrees.WATER_TEXEL], 0.0, "tree_row leaves the stamp's float 0")
