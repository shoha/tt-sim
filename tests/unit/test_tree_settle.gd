extends GutTest
## Card tree-settle: the painted trees' eased changes (PainterTreeSettle: a landing's dropped trees
## shrink out, its new trees grow in, a kept tree is not touched, a change of direction starts from
## the size reached) and the brush window's duck and hop (CanopyFade, painter_tree.gdshaderinc).

const FRAME := 1.0 / 60.0


func after_each() -> void:
	CanopyFade.clear_brush()
	CanopyFade.step_brush(10.0)
	PainterTreeSettle.window_mode = PainterTreeSettle.WINDOW_GHOST


## A host with trees `at` (key -> foot, rows in order) in cell (0, 0) (CELL_M 5).
func _host_with(at: Array) -> PainterTrees:
	var host := PainterTrees.new()
	var keys := {}
	for i in at.size():
		var key := Vector3i(i, 0, 0)
		host.trees[key] = {"row": i, "pos": at[i], "species": "oak", "bush": false}
		keys[key] = true
	host.cells[Vector2i(0, 0)] = {"keys": keys}
	return host


func test_keep_has_soft_ends_and_a_long_tail() -> void:
	var ease := PainterTrees.WATER_EASE_S
	assert_eq(PainterTreeSettle.keep(0.0), 1.0, "whole at its stamp")
	assert_eq(PainterTreeSettle.keep(ease), 0.0, "gone at the ease's end")
	var last := 1.0
	var worst := 0.0
	var t := 0.0
	while t <= ease + FRAME:
		var k := PainterTreeSettle.keep(t)
		assert_true(k <= last + 1e-6, "never grows back while it shrinks")
		worst = maxf(worst, last - k)
		last = k
		t += FRAME
	assert_lt(worst, 0.1, "no frame takes a tenth of the tree at 60 fps")
	# The tail: the last 40 percent of the height takes more than 40 percent of the time.
	assert_lt(PainterTreeSettle.since_for(0.4), ease * 0.5, "the tail is long")
	assert_lt(PainterTreeSettle.keep(ease * 0.95), 0.01, "and soft at its end")
	assert_lt(PainterTreeSettle.keep(ease * 0.98) - PainterTreeSettle.keep(ease), 0.002)


func test_since_for_inverts_keep() -> void:
	for k in [0.0, 0.1, 0.35, 0.5, 0.8, 1.0]:
		var s := PainterTreeSettle.since_for(k)
		assert_almost_eq(PainterTreeSettle.keep(s), float(k), 1e-4, "keep(since_for(%s))" % k)


func test_leave_then_stay_turns_round_without_a_jump() -> void:
	var host := PainterTrees.new()
	var key := Vector3i(3, 0, 4)
	host.trees[key] = {"row": 0, "pos": Vector3.ZERO, "species": "oak", "bush": false}
	var settle := host.settle()
	settle.arrive(0)
	var grow: float = settle.stamps[0]
	assert_lt(grow, 0.0, "an arriving tree grows (a negative stamp)")
	assert_almost_eq(PainterTreeSettle.keep_at(grow, -grow), 0.0, 1e-4, "from its foot")
	# Half way through its grow, it leaves: the shrink starts from the size it reached.
	var now := -grow + PainterTrees.WATER_EASE_S * 0.5
	var reached := PainterTreeSettle.keep_at(grow, now)
	settle.stamps[0] = grow
	settle.leave(key)
	var shrink: float = settle.stamps[0]
	assert_gt(shrink, 0.0, "a leaving tree shrinks (a positive stamp)")
	assert_eq(settle.leaving_count(), 1)
	# (leave reads the clock now; the stamp it wrote keeps the size the tree has at that moment.)
	var at := PainterTreeSettle.clock()
	assert_almost_eq(
		PainterTreeSettle.keep_at(shrink, at),
		PainterTreeSettle.keep_at(grow, at),
		0.02,
		"the turn keeps the size"
	)
	settle.stay(key)
	assert_eq(settle.leaving_count(), 0, "wanted again: no longer leaving")
	var back: float = settle.stamps.get(0, 0.0)
	assert_true(back <= 0.0, "it grows back")
	assert_between(reached, 0.0, 1.0)
	settle.clear()


func test_a_water_shrink_keeps_its_running_stamp() -> void:
	var host := PainterTrees.new()
	var settle := host.settle()
	settle.water(2, 100.0)
	settle.water(2, 200.0)
	assert_eq(settle.stamps[2], 100.0, "a second landing does not restart a running give-way")
	assert_true(settle.shrinking(2))
	settle.forget(Vector3i.ZERO, 2)
	assert_false(settle.stamps.has(2), "an erased row forgets its stamp")


func test_describe_names_kept_left_and_arrived() -> void:
	var a := Vector3i(1, 0, 1)
	var b := Vector3i(2, 0, 2)
	var c := Vector3i(3, 0, 3)
	var trees := {
		a: {"pos": Vector3(1, 0, 1), "species": "birch"},
		b: {"pos": Vector3(2, 0, 2), "species": "pine"},
	}
	var fresh := {
		a: {"pos": Vector3(1, 0, 1), "species": "birch"},
		c: {"pos": Vector3(3, 0, 3), "species": "apple"},
	}
	var line := PainterTreeSettle.describe([a, b], fresh, trees)
	assert_string_contains(line, "kept 1")
	assert_string_contains(line, "left 1 [pine@2.0,2.0]")
	assert_string_contains(line, "arrived 1 [apple@3.0,3.0]")


func test_the_brush_window_hops_by_closing_then_opening() -> void:
	CanopyFade.set_brush(Vector3(0, 0, 0), 3.0)
	CanopyFade.step_brush(1.0)
	var open := CanopyFade.step_brush(FRAME)
	assert_almost_eq(open.w, 3.0, 1e-4, "open at the first stroke")
	CanopyFade.set_brush(Vector3(20, 0, 0), 3.0)
	var last := open
	var moved_at := -1.0
	var t := 0.0
	while t < 0.6:
		var w := CanopyFade.step_brush(FRAME)
		t += FRAME
		assert_lt(absf(w.w - last.w), 0.75, "the radius never jumps in one frame")
		if w.w > 0.0 and last.w > 0.0:
			assert_almost_eq(w.x, last.x, 1e-4, "the centre never jumps while the window is open")
		if moved_at < 0.0 and w.x > 10.0:
			moved_at = t
		last = w
	assert_between(moved_at, CanopyFade.BRUSH_HOP_S - 0.05, CanopyFade.BRUSH_HOP_S + 0.05)
	assert_almost_eq(last.x, 20.0, 1e-4, "it ends at the new stroke")
	assert_almost_eq(last.w, 3.0, 1e-4, "open again")
	assert_false(CanopyFade.hops(Vector4(0, 0, 0, 3), Vector4(0.5, 0, 0, 3)), "a gliding brush moves")


func test_every_tree_body_ducks_on_its_own_stamp() -> void:
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_false(inc.contains("tree_brush_keep"), "the window's duck is a stamp, not a radius sweep")
	assert_string_contains(inc, "canopy_brush.w > 0.0 && brush_duck < 0.5", "old window: off only")
	for body in ["painter_tree_stroke_body", "painter_tree_blockin_body"]:
		var src := FileAccess.get_file_as_string("res://painter/shaders/%s.gdshaderinc" % body)
		assert_string_contains(src, "if (tree_keep_live())", body)
		assert_string_contains(src, "float wk = live_tree_keep(MODEL_MATRIX[3].xyz", body)
		assert_false(src.contains("tree_brush_keep"), body)
		assert_string_contains(src, "live_tree_ghost(texelFetch(tree_tex, ivec2(6, ", body)
		# Both bodies wash and open the ghost through tree_ghost at a world point (round 4).
		assert_string_contains(src, "tree_ghost(v_ghost, v_wp", body)
		assert_string_contains(src, ", FRAGCOORD.xy, INV_VIEW_MATRIX));", body)
	assert_string_contains(
		inc,
		"const float TREE_GHOST_EASE_S = %s;" % PainterTreeSettle.GHOST_EASE_S,
		"the shaders' ghost ease is the CPU's"
	)
	assert_eq(PainterTrees.GHOST_TEXEL, 27, "texel 6 w, which the pack leaves 0")


func test_duck_depth_takes_the_disc_and_the_column_to_the_camera() -> void:
	var back := Vector3(0, 1, 1).normalized()
	var ring := Vector4(0, 0, 0, 2)
	assert_almost_eq(PainterTreeSettle.duck_depth(Vector3.ZERO, ring, back), 1.0, 1e-4, "foot in")
	var front := PainterTreeSettle.duck_depth(Vector3(0, 0, 3.5), ring, back)
	assert_almost_eq(front, 1.0, 1e-4, "a stem 3.5 m up stands in the column to the camera")
	var behind := PainterTreeSettle.duck_depth(Vector3(0, 0, -3.5), ring, back)
	assert_almost_eq(behind, 0.0, 1e-4, "a tree behind the ring stays")
	assert_eq(PainterTreeSettle.duck_depth(Vector3.ZERO, Vector4.ZERO, back), 0.0, "let go")


func test_the_brush_ducks_each_tree_on_its_own_stamp_and_a_hop_eases() -> void:
	PainterTreeSettle.window_mode = PainterTreeSettle.WINDOW_SHRINK_R2
	var host := PainterTrees.new()
	var near := Vector3i(0, 0, 0)
	var far := Vector3i(9, 0, 9)
	host.trees[near] = {"row": 0, "pos": Vector3(0.5, 0, 0.5), "species": "oak", "bush": false}
	host.trees[far] = {"row": 1, "pos": Vector3(40, 0, 40), "species": "oak", "bush": false}
	host.cells[Vector2i(0, 0)] = {"keys": {near: true}}
	host.cells[Vector2i(8, 8)] = {"keys": {far: true}}
	var settle := host.settle()
	var back := Vector3(0, 1, 1).normalized()
	settle.brush(Transform3D.IDENTITY, Vector4(0, 0, 0, 3), back)
	assert_eq(settle.ducked_count(), 1, "only the tree under the ring ducks")
	assert_true(settle.shrinking(0), "on its own stamp")
	assert_false(settle.stamps.has(1))
	var k := PainterTreeSettle.keep_at(settle.stamps[0], PainterTreeSettle.clock())
	assert_almost_eq(k, 1.0, 0.05, "it starts from its full size: no one-frame duck")
	# A hop to a far new stroke: the tree there ducks, the one left behind grows back.
	settle.brush(Transform3D.IDENTITY, Vector4(40, 0, 40, 3), back)
	assert_eq(settle.ducked_count(), 1)
	assert_true(settle.shrinking(1), "the tree at the new place ducks")
	assert_true(settle.stamps.get(0, 0.0) <= 0.0, "the tree left behind grows back")
	settle.brush(Transform3D.IDENTITY, Vector4.ZERO, back)
	assert_eq(settle.ducked_count(), 0, "let go: every tree grows back")
	assert_false(settle.shrinking(1))
	settle.clear()


func test_the_ghost_eases_in_and_out_and_inverts() -> void:
	var ease := PainterTreeSettle.GHOST_EASE_S
	assert_eq(PainterTreeSettle.ghost_level(0.0), 0.0, "as drawn at its stamp")
	assert_eq(PainterTreeSettle.ghost_level(ease), 1.0, "a full ghost at the ease's end")
	assert_between(ease, 0.15, 0.3, "about a fifth of a second")
	var last := 0.0
	var worst := 0.0
	var t := 0.0
	while t <= ease + FRAME:
		var g := PainterTreeSettle.ghost_level(t)
		assert_true(g >= last - 1e-6, "never comes back while it fades")
		worst = maxf(worst, g - last)
		last = g
		t += FRAME
	assert_lt(worst, 0.15, "no frame takes more than 15 percent of the fade at 60 fps")
	for g in [0.0, 0.2, 0.5, 0.9, 1.0]:
		var s := PainterTreeSettle.ghost_since(g)
		assert_almost_eq(PainterTreeSettle.ghost_level(s), float(g), 1e-4, "ghost_since(%s)" % g)
	assert_almost_eq(PainterTreeSettle.ghost_at(-10.0, 10.0 + ease), 0.0, 1e-6, "back by the end")


func test_the_ghost_window_fades_trees_in_place_and_lets_them_back() -> void:
	var host := _host_with([Vector3(0.5, 0, 0.5)])
	var settle := host.settle()
	var back := Vector3(0, 1, 1).normalized()
	settle.brush(Transform3D.IDENTITY, Vector4(0, 0, 0, 3), back)
	assert_eq(settle.ducked_count(), 1, "the window reaches the tree")
	assert_true(settle.ghosting(0), "it fades to its ghost")
	assert_false(settle.shrinking(0), "and does not move: no shrink stamp")
	assert_true(settle.stamps.is_empty())
	assert_true(settle.has_ghosts(), "the camera masses keep the dithering shader")
	var g := PainterTreeSettle.ghost_at(settle.ghosts[0], PainterTreeSettle.clock())
	assert_almost_eq(g, 0.0, 0.1, "from as drawn: no one-frame fade")
	settle.brush(Transform3D.IDENTITY, Vector4.ZERO, back)
	assert_false(settle.ghosting(0), "let go: it comes back")
	assert_lt(float(settle.ghosts.get(0, 0.0)), 0.0, "on its own stamp, from where it was")
	settle.clear()


func test_the_shrink_window_goes_back_to_front_and_returns_front_to_back() -> void:
	PainterTreeSettle.window_mode = PainterTreeSettle.WINDOW_SHRINK
	# Row 0 stands near the camera's side of the ring (+z, back axis toward +y +z), row 1 behind it.
	var host := _host_with([Vector3(0.5, 0, 4.5), Vector3(0.5, 0, 0.2)])
	var settle := host.settle()
	var back := Vector3(0, 1, 1).normalized()
	settle.brush(Transform3D.IDENTITY, Vector4(0, 0, 0, 6), back)
	assert_eq(settle.ducked_count(), 2)
	var lead: float = settle.stamps[0] - settle.stamps[1]
	assert_between(lead, 0.03, 0.07, "the tree behind starts first, the front one waits")
	# Both gone: the front one comes back first.
	var past := PainterTreeSettle.clock() - 10.0
	settle.stamps[0] = past
	settle.stamps[1] = past
	settle.brush(Transform3D.IDENTITY, Vector4.ZERO, back)
	var front_start: float = -settle.stamps[0]
	var back_start: float = -settle.stamps[1]
	assert_lt(front_start, back_start, "the regrow runs front to back")
	settle.clear()
