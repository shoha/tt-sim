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
		var shape := DriverSliceShape.build(_slice, DriverSliceShape.mix_params(_slice, {fam: 1.0}))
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


## Punch_Cross holds its guard fists in Storybook's large head: without the fist goal they sink
## in (3.7 cm measured), with it none is left inside the trunk or head proxies.
func test_fist_goal_clears_punch_guard() -> void:
	var shape := DriverSliceShape.build(
		_slice, DriverSliceShape.mix_params(_slice, {"Storybook": 1.0})
	)
	DriverSliceClips.fist_goal = false
	var off := DriverSliceClips.make(shape)
	off.bake(["punch01"])
	DriverSliceClips.fist_goal = true
	var on := DriverSliceClips.make(shape)
	on.bake(["punch01"])
	assert_gt(float(off.report["punch01"]["fist_inside_cm"]), 1.0, "the guard sinks in without it")
	assert_eq(float(on.report["punch01"]["fist_inside_cm"]), 0.0, "the goal clears every frame")
	assert_gt(int(on.report["punch01"]["fist_frames"]), 0)


## On Stout's short legs the source walk dips the swinging foot's toe about 13 cm under the
## floor. Without foot IK the lock lifts the whole body by it (9 cm of bob); with it, no sole
## sinks, the planted foot stays down, and the bob is the clip's own (2.5 cm).
func test_foot_ik_keeps_the_stout_walk_on_the_floor() -> void:
	var shape := DriverSliceShape.build(
		_slice, DriverSliceShape.mix_params(_slice, {"Stout": 1.0})
	)
	DriverSliceClips.foot_ik = false
	var off := DriverSliceClips.make(shape)
	off.bake(["walk01"])
	DriverSliceClips.foot_ik = true
	var on := DriverSliceClips.make(shape)
	on.bake(["walk01"])
	var g_off: Array = off.report["walk01"]["ground_m"]
	var g_on: Array = on.report["walk01"]["ground_m"]
	assert_gt(float(g_off[1]) - float(g_off[0]), 0.06, "the body bobs without it")
	assert_lt(float(g_on[1]) - float(g_on[0]), 0.035, "the bob is the clip's own")
	assert_eq(float(on.report["walk01"]["sole_sink_cm"]), 0.0, "no sole under the floor")
	assert_lt(float(on.report["walk01"]["sole_float_cm"]), 0.5, "the planted foot stays down")


## The test base's head and hands are lofted from the body's own boundary rings, so a bare figure's
## skin is closed: no edge has only one triangle (a seam that opened would show the ground).
func test_test_base_skin_is_closed() -> void:
	for style in ["round", "long"]:
		var fig := DriverSliceFigure.build(
			_slice, {"families": {"Hulking": 1.0}, "outfit": "", "base": "test", "head_style": style}
		)
		var arrays := fig.mesh_instance.mesh.surface_get_arrays(0)
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var tb: Dictionary = _slice.index["test_base"]
		var n_skin := int(tb["n_vis"]) + _slice.ints("tb_%s_tri" % style).size()
		var uses := {}
		for k in range(0, idx.size(), 3):
			if idx[k] >= n_skin or idx[k + 1] >= n_skin or idx[k + 2] >= n_skin:
				continue
			for e in 3:
				var a := idx[k + e]
				var b := idx[k + (e + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				uses[key] = int(uses.get(key, 0)) + 1
		var open := 0
		for key in uses:
			if uses[key] == 1:
				open += 1
		assert_eq(open, 0, "%s head: the skin has no open edge" % style)
		fig.free()


## With the test base the fist goal uses the proxies the mesh ships; the Storybook guard sinks in
## without it (9 cm) and clears with it.
func test_fist_goal_uses_shipped_proxies() -> void:
	var shape := DriverSliceShape.build(
		_slice, DriverSliceShape.mix_params(_slice, {"Storybook": 1.0})
	)
	DriverSliceClips.fist_goal = false
	var off := DriverSliceClips.make(shape, {"base": "test"})
	off.bake(["punch01"])
	DriverSliceClips.fist_goal = true
	var on := DriverSliceClips.make(shape, {"base": "test"})
	on.bake(["punch01"])
	assert_gt(float(off.report["punch01"]["fist_inside_cm"]), 5.0, "the guard sinks into the head")
	assert_eq(float(on.report["punch01"]["fist_inside_cm"]), 0.0, "the goal clears every frame")


## The robe's covers drop more of the body under it than the robe's own triangles add (about
## 9.2k bare, 8.2k robed, with one ring of body kept at the robe's open edges).
func test_robe_covers_the_body_under_it() -> void:
	var bare := DriverSliceFigure.build(_slice, {"families": {"Storybook": 1.0}, "outfit": ""})
	var robe := DriverSliceFigure.build(_slice, {"families": {"Storybook": 1.0}, "outfit": "robe"})
	assert_lt(robe.triangles, bare.triangles - 500, "covered body triangles are not drawn")
	bare.free()
	robe.free()
