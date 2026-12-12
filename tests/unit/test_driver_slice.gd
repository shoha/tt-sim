extends GutTest

## The driver slice (docs/research/2026-12-12-character-design, branch driver-slice): a family
## blend lands exactly on its height with the floor at 0, the pelvis where the spike's Python
## reference puts it, and a recipe builds a skinned figure with its spawn clip baked and the
## others baked on first use.

const PELVIS := {"Storybook": 0.790, "Heroic": 0.979, "Hulking": 1.082}

var _slice: DriverSliceData


func before_all() -> void:
	_slice = DriverSliceData.load_default()


func test_data_loads() -> void:
	assert_not_null(_slice)
	assert_eq(_slice.bones.size(), 53)
	assert_eq(_slice.drv_v.size(), 1229)


func test_families_hit_height_and_pelvis() -> void:
	var families: Dictionary = _slice.index["families"]
	for fam in PELVIS:
		var shape := DriverSliceShape.build(
			_slice, DriverSliceShape.mix_params(_slice, {fam: 1.0})
		)
		var lo := INF
		var hi := -INF
		for p in shape.v:
			lo = minf(lo, p.y)
			hi = maxf(hi, p.y)
		assert_almost_eq(lo, 0.0, 1e-4, "%s floor" % fam)
		assert_almost_eq(hi, float(families[fam]["height"]), 1e-4, "%s height" % fam)
		var pelvis := shape.h[_slice.bone_index["pelvis"]].y
		assert_almost_eq(pelvis, float(PELVIS[fam]), 2e-3, "%s pelvis" % fam)


func test_blend_is_between() -> void:
	var p := DriverSliceShape.mix_params(_slice, {"Storybook": 0.5, "Hulking": 0.5})
	assert_almost_eq(float(p["height"]), 1.85, 1e-6)


func test_figure_builds_with_spawn_clip() -> void:
	var fig := DriverSliceFigure.build(_slice, {"families": {"Heroic": 1.0}, "outfit": "viking"})
	assert_eq(fig.skeleton.get_bone_count(), 53)
	assert_gt(fig.triangles, 5000)
	assert_true(fig.player.has_animation(&"battlewait01"))
	assert_false(fig.player.has_animation(&"walk01"), "walk is baked on first use")
	assert_gt(fig.ensure_clip("walk01"), 0.0)
	assert_true(fig.player.has_animation(&"walk01"))
	assert_eq(fig.ensure_clip("walk01"), 0.0, "a baked clip is not baked again")
	fig.free()


## The robe's covers drop more of the body under it than the robe's own triangles add (about
## 9.2k bare, 8.2k robed, with one ring of body kept at the robe's open edges).
func test_robe_covers_the_body_under_it() -> void:
	var bare := DriverSliceFigure.build(_slice, {"families": {"Storybook": 1.0}, "outfit": ""})
	var robe := DriverSliceFigure.build(_slice, {"families": {"Storybook": 1.0}, "outfit": "robe"})
	assert_lt(robe.triangles, bare.triangles - 500, "covered body triangles are not drawn")
	bare.free()
	robe.free()
