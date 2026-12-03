extends GutTest
## Card tree-settle: the painted trees' eased changes (PainterTreeSettle: a landing's dropped trees
## shrink out, its new trees grow in, a kept tree is not touched, a change of direction starts from
## the size reached) and the brush window's duck and hop (CanopyFade, painter_tree.gdshaderinc).

const FRAME := 1.0 / 60.0
## Folders the glass-stencil walk skips: vendored, generated or data, with no shader of ours.
const _SKIP_DIRS := ["addons", "procgen", "libraries", "native", "docs", "tests", "export"]


## The fade's windows are static: a script earlier in the shard (any orbit-view frame with a brush
## asked) can leave the steady window part open, and one step closes at most STEADY_MAX_STEP.
func before_each() -> void:
	CanopyFade.reset_windows()


func after_each() -> void:
	CanopyFade.clear_brush()
	CanopyFade.step_brush(10.0)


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


func test_the_brush_ghosts_each_tree_on_its_own_stamp_and_a_hop_eases() -> void:
	var host := PainterTrees.new()
	var near := Vector3i(0, 0, 0)
	var far := Vector3i(9, 0, 9)
	host.trees[near] = {"row": 0, "pos": Vector3(0.5, 0, 0.5), "species": "oak", "bush": false}
	host.trees[far] = {"row": 1, "pos": Vector3(40, 0, 40), "species": "oak", "bush": false}
	host.cells[Vector2i(0, 0)] = {"keys": {near: true}}
	host.cells[Vector2i(8, 8)] = {"keys": {far: true}}
	var settle := host.settle()
	var back := Vector3(0, 1, 1).normalized()
	var mode := PainterTreeSettle.window_mode
	PainterTreeSettle.window_mode = PainterTreeSettle.WindowMode.GHOST
	settle.brush(Transform3D.IDENTITY, Vector4(0, 0, 0, 3), back)
	assert_eq(settle.ducked_count(), 1, "only the tree under the ring fades")
	assert_true(settle.ghosting(0), "on its own stamp")
	assert_false(settle.ghosts.has(1))
	var g := PainterTreeSettle.ghost_at(settle.ghosts[0], PainterTreeSettle.clock())
	assert_almost_eq(g, 0.0, 0.1, "it starts as drawn: no one-frame fade")
	# A hop to a far new stroke: the tree there fades, the one left behind comes back.
	settle.brush(Transform3D.IDENTITY, Vector4(40, 0, 40, 3), back)
	assert_eq(settle.ducked_count(), 1)
	assert_true(settle.ghosting(1), "the tree at the new place fades")
	assert_false(settle.ghosting(0), "the tree left behind comes back")
	settle.brush(Transform3D.IDENTITY, Vector4.ZERO, back)
	assert_eq(settle.ducked_count(), 0, "let go: every tree comes back")
	assert_false(settle.ghosting(1))
	settle.clear()
	PainterTreeSettle.window_mode = mode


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
	var mode := PainterTreeSettle.window_mode
	PainterTreeSettle.window_mode = PainterTreeSettle.WindowMode.GHOST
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
	PainterTreeSettle.window_mode = mode


func test_the_ghost_hangs_its_glass_wash_and_takes_it_off() -> void:
	var base := ShaderMaterial.new()
	base.shader = load(PainterTrees.BLOCKIN_SHADER) as Shader
	base.set_shader_parameter(&"kind10", 1.0)
	PainterTreeSettle.glass(base, true)
	var wash := base.next_pass as ShaderMaterial
	assert_not_null(wash, "the wash pass")
	assert_eq(wash.shader.resource_path, PainterTreeSettle.GLASS_BLOCK_SHADER)
	assert_eq(float(wash.get_shader_parameter(&"kind10")), 1.0, "a copy of its material")
	assert_null(wash.next_pass, "round 11: the wash alone, no depth mask before it")
	assert_eq(float(base.get_shader_parameter(&"ghost_glass")), 1.0, "its camera pass drops ghosts")
	PainterTreeSettle.glass(base, true)
	assert_same(base.next_pass, wash, "once while ghosts stand")
	PainterTreeSettle.glass(base, false)
	assert_null(base.next_pass, "off once the last ghost is back")
	assert_eq(float(base.get_shader_parameter(&"ghost_glass")), 0.0)
	var burn := ShaderMaterial.new()
	burn.shader = load(PainterTrees.BLOCKIN_BURN_SHADER) as Shader
	PainterTreeSettle.glass(burn, true)
	assert_null(burn.next_pass, "no glass variant: the screen dither stays")
	for path in [PainterTreeSettle.GLASS_BLOCK_SHADER, PainterTreeSettle.GLASS_STROKE_SHADER]:
		var src := FileAccess.get_file_as_string(path)
		assert_string_contains(src, "depth_draw_never", path)
		assert_string_contains(src, "#define TREE_GLASS", path)
	for body in ["painter_tree_stroke_body", "painter_tree_blockin_body"]:
		var src := FileAccess.get_file_as_string("res://painter/shaders/%s.gdshaderinc" % body)
		assert_string_contains(src, "tree_glass_drawn(v_ghost, INV_VIEW_MATRIX)", body)
		assert_string_contains(src, "ALPHA = tree_glass_alpha(v_ghost, FRAGCOORD.xy);", body)


## Round 11: every uniform write on a built tree material reaches its glass wash, hung or kept, so
## a wash and its base never disagree (round 10's pop came from a glass pass the base's writes
## missed or a depth mask no wash matched).
func test_every_uniform_write_reaches_the_glass_wash() -> void:
	var base := ShaderMaterial.new()
	base.shader = load(PainterTrees.BLOCKIN_SHADER) as Shader
	PainterTreeSettle.glass(base, true)
	var wash := base.next_pass as ShaderMaterial
	PainterTreeSettle.set_param(base, &"lod_level", 0.25)
	assert_eq(float(wash.get_shader_parameter(&"lod_level")), 0.25, "while it hangs")
	PainterTreeSettle.glass(base, false)
	PainterTreeSettle.set_param(base, &"lod_level", 0.75)
	assert_eq(float(wash.get_shader_parameter(&"lod_level")), 0.75, "kept level while off")
	PainterTreeSettle.glass(base, true)
	assert_same(base.next_pass, wash, "the kept wash hangs again")
	var trees := FileAccess.get_file_as_string("res://painter/trees/painter_trees.gd")
	for uniform_name in ["lod_level", "crown_occ", "palette", "role_params", "deposit"]:
		assert_false(
			trees.contains('m.set_shader_parameter(&"%s"' % uniform_name),
			"%s goes through PainterTreeSettle.set_param" % uniform_name
		)
	for path in [PainterTreeSettle.GLASS_BLOCK_SHADER, PainterTreeSettle.GLASS_STROKE_SHADER]:
		var src := FileAccess.get_file_as_string(path)
		assert_false(src.contains("glass_mask"), "no mask pass: " + path)
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_false(inc.contains("glass_mask"), "no mask uniform")


## Round 13: both glass passes draw a pixel once through the stencil (value GLASS_STENCIL, read and
## written), with no depth writes and a luminous tint, and no other shader, material or script in
## the
## project uses that stencil value.
func test_the_glass_wash_takes_each_pixel_once_through_its_own_stencil() -> void:
	var mode := "stencil_mode read, write, compare_not_equal, %d;" % PainterTreeSettle.GLASS_STENCIL
	var glass := [PainterTreeSettle.GLASS_BLOCK_SHADER, PainterTreeSettle.GLASS_STROKE_SHADER]
	for path: String in glass:
		assert_string_contains(FileAccess.get_file_as_string(path), mode, path)
	assert_ne(PainterTreeSettle.GLASS_STENCIL, TokenGhost.GROUND_STENCIL, "not the ground's value")
	for body in ["painter_tree_stroke_body", "painter_tree_blockin_body"]:
		var src := FileAccess.get_file_as_string("res://painter/shaders/%s.gdshaderinc" % body)
		assert_string_contains(src, "ALBEDO = tree_glass_tint(ALBEDO, v_ghost);", body)
	var files: Array[String] = []
	_collect("res://", files)
	assert_gt(files.size(), 50, "the walk found the project's shaders and scripts")
	var value := ", %d;" % PainterTreeSettle.GLASS_STENCIL
	var ref := "stencil_reference = %d" % PainterTreeSettle.GLASS_STENCIL
	var others: Array[String] = []
	for path: String in files:
		if path in glass:
			continue
		for line in FileAccess.get_file_as_string(path).split("\n"):
			var text := line.strip_edges()
			if (text.begins_with("stencil_mode") and text.ends_with(value)) or text.contains(ref):
				others.append("%s: %s" % [path, text])
	assert_eq(others, [] as Array[String], "nothing else uses the glass stencil value")


## Round 14: the change between drawn and ghost is a cross-fade. The camera pass gives up a pixel
## exactly where the wash takes it: both call tree_glass_pixel with the same share (v_ghost, read
## once per body from tree_tex texel 6 on water_clock) and FRAGCOORD, so the two cannot disagree.
func test_the_camera_pass_and_the_wash_split_pixels_by_one_rule() -> void:
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	inc = inc.replace("\r\n", "\n")
	assert_string_contains(inc, "return bayer16(frag / world_px_cell()) < ghost;")
	assert_string_contains(inc, "if (tree_glass_pixel(ghost, frag)) {\n\t\t\tdiscard;")
	assert_string_contains(inc, "if (!tree_glass_pixel(ghost, frag)) {\n\t\tdiscard;")
	assert_eq(inc.count("tree_glass_pixel("), 3, "defined once, called by the two passes only")
	for body in ["painter_tree_stroke_body", "painter_tree_blockin_body"]:
		var src := FileAccess.get_file_as_string("res://painter/shaders/%s.gdshaderinc" % body)
		src = src.replace("\r\n", "\n")
		assert_eq(src.count("v_ghost = "), 1, body + ": one share per tree")
		assert_string_contains(src, "ALPHA = tree_glass_alpha(v_ghost, FRAGCOORD.xy);", body)
		assert_string_contains(src, "tree_ghost(v_ghost, v_wp", body)
		assert_string_contains(src, "FRAGCOORD.xy, INV_VIEW_MATRIX)", body)


## Round 16's shared rule, tightened in round 17: a steady window (cutaway, parting) eases in and
## out over at least 14 frames, no frame carrying more than a fifth of the change, and shows nothing
## before it is asked for.
func test_the_steady_windows_ease_over_fourteen_frames_at_most_a_fifth_a_frame() -> void:
	for mode: PainterTreeSettle.WindowMode in [
		PainterTreeSettle.WindowMode.CUTAWAY, PainterTreeSettle.WindowMode.PARTING
	]:
		var ease := PainterTreeSettle.window_ease(mode)
		CanopyFade.clear_brush()
		CanopyFade.step_steady(10.0, ease.x, ease.y)
		assert_eq(CanopyFade.steady_strength(), 0.0, "nothing before the press")
		CanopyFade.set_brush(Vector3(1.0, 0.0, 2.0), 3.0)
		for opening: bool in [true, false]:
			if not opening:
				CanopyFade.clear_brush()
			var frames := 0
			var last := CanopyFade.steady_strength()
			var worst := 0.0
			while frames < 200:
				var shown := CanopyFade.step_steady(FRAME, ease.x, ease.y)
				var s := CanopyFade.steady_strength()
				worst = maxf(worst, absf(s - last))
				last = s
				frames += 1
				if (opening and s >= 1.0) or (not opening and shown == Vector4.ZERO):
					break
			assert_gte(frames, 14, "%d %s: eases over 14 frames or more" % [mode, opening])
			assert_lte(worst, 0.2, "%d %s: no frame over a fifth" % [mode, opening])
	assert_eq(PainterTreeSettle.window_ease(PainterTreeSettle.WindowMode.GHOST), Vector2.ZERO)
	assert_eq(PainterTreeSettle.window_ease(PainterTreeSettle.WindowMode.HOLE), Vector2.ZERO)
	assert_true(CanopyFade.held_only, "no window on hover by default")


## Round 17 (critic P2, the press snap): the press's long frames (round 16's b_pond film: 30, 60 and
## 41 ms, then about 17) no longer open the cutaway half way in one frame. Each frame moves the ease
## at most STEADY_MAX_STEP, so the opening still spans 14 frames or more and no frame carries more
## than a fifth of it, however long a frame takes.
func test_the_cutaway_eases_open_across_the_press_hitch() -> void:
	var ease := PainterTreeSettle.window_ease(PainterTreeSettle.WindowMode.CUTAWAY)
	CanopyFade.clear_brush()
	CanopyFade.step_steady(10.0, ease.x, ease.y)
	CanopyFade.set_brush(Vector3(1.0, 0.0, 2.0), 3.0)
	var dts: Array[float] = [0.0305, 0.0595, 0.0408, 0.5]
	var last := 0.0
	var worst := 0.0
	var frames := 0
	while frames < 200 and last < 1.0:
		var dt: float = dts[frames] if frames < dts.size() else FRAME
		CanopyFade.step_steady(dt, ease.x, ease.y)
		var s := CanopyFade.steady_strength()
		worst = maxf(worst, s - last)
		last = s
		frames += 1
	assert_gte(frames, 14, "the opening spans 14 frames or more")
	assert_lte(worst, 0.2, "no press frame carries more than a fifth (worst %.3f)" % worst)
	CanopyFade.clear_brush()
	CanopyFade.step_steady(10.0, ease.x, ease.y)


## Round 18 (critic P1 and P2): the cutaway's disc edge moves (front = sqrt of the strength, the
## shader's `front = r * sqrt(s)`), so its open area (front squared) follows the capped ease. Across
## the press hitch and the release, each way spans 10 frames or more, no frame opens or closes more
## than a fifth of the disc, the close starts on the first frame after the release, and the last
## frame of each way is at most 1.5 times the frame before it (no leftover snap).
func test_the_cutaway_edge_grows_out_and_shrinks_in_without_a_snap() -> void:
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_string_contains(inc, "float front = r * sqrt(s);")
	assert_almost_eq(CanopyFade.cutaway_front(0.25), 0.5, 0.0001)
	assert_eq(CanopyFade.cutaway_front(0.0), 0.0)
	assert_eq(CanopyFade.cutaway_front(2.0), 1.0)
	var ease := PainterTreeSettle.window_ease(PainterTreeSettle.WindowMode.CUTAWAY)
	CanopyFade.clear_brush()
	# The capped ease closes at most STEADY_MAX_STEP a frame, so shut it frame by frame.
	for i in 40:
		CanopyFade.step_steady(FRAME, ease.x, ease.y)
	assert_eq(CanopyFade.steady_strength(), 0.0, "shut before the press")
	var dts: Array[float] = [0.0305, 0.0595, 0.0408]
	for opening: bool in [true, false]:
		if opening:
			CanopyFade.set_brush(Vector3(1.0, 0.0, 2.0), 3.0)
		else:
			CanopyFade.clear_brush()
		var area := pow(CanopyFade.cutaway_front(CanopyFade.steady_strength()), 2.0)
		var steps: Array[float] = []
		while steps.size() < 200:
			var dt: float = dts[steps.size()] if opening and steps.size() < dts.size() else FRAME
			CanopyFade.step_steady(dt, ease.x, ease.y)
			var now := pow(CanopyFade.cutaway_front(CanopyFade.steady_strength()), 2.0)
			steps.append(absf(now - area))
			area = now
			if (opening and area >= 1.0) or (not opening and area <= 0.0):
				break
		var label := "open" if opening else "close"
		assert_gte(steps.size(), 10, "%s spans 10 frames or more" % label)
		assert_lte(steps.max(), 0.2, "%s: no frame over a fifth of the disc" % label)
		assert_gt(steps[0], 0.0, "%s starts on the first frame" % label)
		var n := steps.size()
		assert_lte(steps[n - 1], 1.5 * steps[n - 2], "%s ends without a snap" % label)


## Round 17: the cutaway (B) is the default window, in the CPU switch and in the shaders' uniform
## default; the ghost (A) and the parting (C) stay behind the switch until the owner picks.
func test_the_cutaway_is_the_default_window() -> void:
	assert_eq(PainterTreeSettle.window_mode, PainterTreeSettle.WindowMode.CUTAWAY)
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_string_contains(inc, "uniform float window_mode = 2.0;")
	assert_eq(PainterTreeSettle.WindowMode.size(), 4, "A and C kept behind the switch")


## tree-window-soft (owner, 2026-12-03: "the softer edge is better"): the cutaway's rim is round
## 16's soft oval, 30% of the disc wide, thinned by one unstructured threshold per screen pixel
## (interleaved gradient noise, no bayer grid), with no leaf-clump keys.
func test_the_cutaway_rim_is_a_soft_oval_by_a_pixel_threshold() -> void:
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_string_contains(inc, "const float TREE_CUTAWAY_EDGE = 0.3;")
	assert_string_contains(inc, "void tree_cutaway(vec3 vertex_view, mat4 inv_view_matrix, vec2 frag)")
	assert_string_contains(inc, "if (cutaway_ign(frag) < cut) {")
	assert_false(inc.contains("bayer16(frag) < cut"), "no bayer grid on the cutaway's rim")
	assert_false(inc.contains("TREE_CUTAWAY_CLUMP"), "no leaf-clump keys")
	assert_false(inc.contains("TREE_CUTAWAY_CARD"), "no leaf-card nudge")


## Round 16 A: a tree joins the ghost by its crown covering the ring on screen, not only its foot.
func test_crown_depth_takes_a_crown_over_the_column_and_not_one_behind() -> void:
	var back := Vector3(0.0, 1.0, 1.0).normalized()
	var window := Vector4(0.0, 0.0, 0.0, 2.0)
	assert_almost_eq(PainterTreeSettle.crown_depth(back * 8.0, 3.0, window, back), 1.0, 0.001)
	assert_eq(PainterTreeSettle.crown_depth(Vector3(9.0, 6.0, 4.0), 2.0, window, back), 0.0)
	assert_eq(PainterTreeSettle.crown_depth(-back * 8.0, 3.0, window, back), 0.0, "behind")


## Round 16: each mode's switch reaches the shaders (window_mode) and both bodies call B and C.
func test_every_window_mode_reaches_both_tree_bodies() -> void:
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_string_contains(inc, "uniform float window_mode = 2.0;")
	assert_string_contains(inc, "void tree_cutaway(")
	assert_string_contains(inc, "vec3 tree_part(")
	# tree-window-soft: both bodies thin the rim by the same screen-pixel threshold.
	for body: String in ["painter_tree_blockin_body", "painter_tree_stroke_body"]:
		var src := FileAccess.get_file_as_string("res://painter/shaders/%s.gdshaderinc" % body)
		assert_string_contains(src, "tree_cutaway(VERTEX, INV_VIEW_MATRIX, FRAGCOORD.xy);", body)
		assert_string_contains(src, "wp += tree_part(", body)
	var trees := FileAccess.get_file_as_string("res://painter/trees/painter_trees.gd")
	assert_string_contains(trees, '_set_all(&"window_mode"')


func _collect(dir_path: String, out: Array[String]) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for sub in dir.get_directories():
		if not sub.begins_with(".") and not sub in _SKIP_DIRS:
			_collect(dir_path.path_join(sub), out)
	for f in dir.get_files():
		if f.get_extension() in ["gdshader", "gdshaderinc", "tres", "tscn", "gd"]:
			out.append(dir_path.path_join(f))
