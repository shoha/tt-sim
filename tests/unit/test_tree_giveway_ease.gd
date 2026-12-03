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


## Round 19 (tree-settle): the release's trees grow back by depth, the deepest last, so a stroke's
## trees spread over about 0.8 s instead of starting in one frame; over trees of every depth the
## share that rises each 60 fps frame starts small, never jumps by more than 1.5x the frame before
## once it shows, stays under a tenth, and the rise takes at least 30 frames.
func test_the_release_regrows_the_deepest_last_over_half_a_second() -> void:
	var stagger := PainterTrees.WATER_STAGGER_S
	var last := PainterTreeSettle.REGROW_STAGGER_S
	assert_almost_eq(PainterTreeSettle.regrow_wait(0.0), last, 1e-6, "deepest last")
	assert_eq(PainterTreeSettle.regrow_wait(stagger), 0.0, "the shallowest at once")
	var waits: Array[float] = []
	for i in 13:
		waits.append(PainterTreeSettle.regrow_wait(stagger * i / 12.0))
	for i in range(1, waits.size()):
		assert_true(waits[i] <= waits[i - 1], "a shallower tree never waits longer (%d)" % i)
	var risen: Array[float] = []
	for f in 90:
		var t := f / 60.0
		var sum := 0.0
		for w in waits:
			sum += 1.0 - PainterTreeSettle.keep(t - w) if t >= w else 0.0
		risen.append(sum / waits.size())
	assert_almost_eq(risen[89], 1.0, 1e-6, "every tree back by 1.5 s")
	var frames := 0
	var worst := 0.0
	for f in range(1, risen.size()):
		var d := risen[f] - risen[f - 1]
		assert_true(d >= -1e-9, "never shrinks back (frame %d)" % f)
		worst = maxf(worst, d)
		frames += 1 if d > 0.002 else 0
		if risen[f - 1] - (risen[f - 2] if f >= 2 else 0.0) > 0.01:
			var before := risen[f - 1] - (risen[f - 2] if f >= 2 else 0.0)
			assert_lt(d, before * 1.5, "no frame over 1.5x the one before (frame %d)" % f)
	assert_lt(risen[1], 0.01, "the first frame moves almost nothing (%.4f)" % risen[1])
	assert_lt(worst, 0.1, "no frame carries a tenth of the regrow (%.3f)" % worst)
	assert_gt(frames, 30, "the regrow takes at least 30 frames (%d)" % frames)


## Round 19: the give-way's release fade on the plants eases from rest and settles
## (WaterGrid.release_ease, (1 - u)^3 (1 + 3 u)), no longer a quad ease-out at full speed.
func test_the_release_fade_starts_and_ends_at_rest() -> void:
	assert_eq(WaterGrid.release_ease(0.0), 1.0, "full strength at the start")
	assert_eq(WaterGrid.release_ease(1.0), 0.0, "none at the end")
	assert_gt(WaterGrid.release_ease(1.0 / 48.0), 0.99, "its first 60 fps frame moves under 1%")
	assert_lt(WaterGrid.release_ease(47.0 / 48.0), 0.001, "its last frame moves almost nothing")
	assert_gte(WaterGrid.RELEASE_FADE_S, 0.5, "at least 30 frames at 60 fps")
	var prev := 1.0
	for i in range(1, 49):
		var s := WaterGrid.release_ease(i / 48.0)
		assert_true(s <= prev, "never back up (%d)" % i)
		assert_lt(prev - s, 0.05, "no frame over a twentieth (%d)" % i)
		prev = s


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
