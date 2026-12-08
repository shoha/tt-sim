extends GutTest

## The canopy fades' pure parts (CanopyFade: the brush window and the cut) and the camera's
## near-plane hold over the canopies (CameraController.near_plane_hold). The shader side is judged
## in renders: tools/render_jobs/jobs/pol_trees.json.

## The scene camera's back axis rises 0.368 per metre (21.6 degrees of pitch).
const BACK_Y := 0.36812454


func test_a_long_trail_thins_by_sliding_points_onto_their_chords() -> void:
	# canopy-rest: past TRAIL_SOFT_CAP the trail marks every other point to leave and slides it
	# onto its neighbours' chord over TRAIL_SLIDE_S; nothing leaves in one frame.
	CanopyFade.reset_windows()
	CanopyFade.water_tool = true
	CanopyFade.set_brush(Vector3.ZERO, 1.0)
	for k in CanopyFade.TRAIL_SOFT_CAP + 2:
		CanopyFade.set_brush(Vector3(k * 1.6, 0.0, sin(k * 0.7) * 2.0), 1.0)
		CanopyFade.step_trail(1.0 / 60.0)
	var before := CanopyFade.trail_points().size()
	CanopyFade.step_trail(1.0 / 60.0)
	assert_eq(CanopyFade.trail_points().size(), before, "no point leaves in one frame")
	for f in 60:
		CanopyFade.step_trail(1.0 / 60.0)
	assert_lt(CanopyFade.trail_points().size(), before, "the slid points leave once on their chords")
	CanopyFade.water_tool = false
	CanopyFade.reset_windows()


func test_the_shader_params_never_pad_the_trail_itself() -> void:
	# Packed arrays pass by reference: water_params once padded an empty trail to 32 points in
	# place, so the next stroke's trail ran past its meta (out-of-bounds errors in a render job).
	CanopyFade.reset_windows()
	var params := CanopyFade.water_params()
	assert_eq((params[&"canopy_trail"] as PackedVector4Array).size(), 32, "padded for the shaders")
	assert_eq(CanopyFade.trail_points().size(), 0, "the trail itself stays empty")


func test_the_view_centre_window_is_gone() -> void:
	# Removed 2026-11-16 (review board d_canopy): no setting, no globals, no per-frame ray.
	var source := FileAccess.get_file_as_string("res://scenes/states/playing/canopy_fade.gd")
	for gone: String in ["static var enabled", "func strength(", "func shape(", "view_centre_ground"]:
		assert_false(source.contains(gone), gone)
	var settings := FileAccess.get_file_as_string("res://project.godot")
	assert_false(settings.contains("canopy_fade_centre"), "no centre global")
	assert_false(settings.contains("canopy_fade_shape"), "no shape global")
	assert_true(settings.contains("canopy_fade_view"), "the camera pass mark stays")


func test_the_brush_window_opens_from_its_centre_and_closes_back_in() -> void:
	CanopyFade.clear_brush()
	CanopyFade.step_brush(1.0)
	CanopyFade.set_brush(Vector3(2.0, 1.0, -3.0), 6.0)
	var half := CanopyFade.step_brush(CanopyFade.BRUSH_OPEN_S * 0.5)
	assert_eq(Vector3(half.x, half.y, half.z), Vector3(2.0, 1.0, -3.0), "at the ring")
	assert_almost_eq(half.w, 3.0, 0.0001, "half open: half the radius (smoothstep at 0.5)")
	var open := CanopyFade.step_brush(CanopyFade.BRUSH_OPEN_S)
	assert_almost_eq(open.w, 6.0, 0.0001, "open")
	CanopyFade.clear_brush()
	var closing := CanopyFade.step_brush(CanopyFade.BRUSH_CLOSE_S * 0.25)
	assert_eq(Vector3(closing.x, closing.y, closing.z), Vector3(2.0, 1.0, -3.0), "stays put")
	assert_between(closing.w, 0.1, 6.0, "closing from its edge")
	assert_eq(CanopyFade.step_brush(CanopyFade.BRUSH_CLOSE_S), Vector4.ZERO, "shut")


## Card canopy-water-ship: the linger (A) is the game's behaviour.
func test_the_linger_is_on_by_default() -> void:
	assert_true(CanopyFade.linger, "the linger is on (owner approved, board 169)")
	assert_almost_eq(CanopyFade.linger_hold_s, 3.0, 0.0001, "3 s open after the release")
	assert_almost_eq(CanopyFade.linger_close_s, 1.5, 0.0001, "then 1.5 s closing")


## Card canopy-water A: a held Water stroke's window eases open at the close's rate, a point the
## pen hops to starts shut, a press again within the debounce goes on as one piece, and a close
## starts only once the window has been unwanted for linger_debounce_s.
func test_the_water_trail_eases_and_debounces() -> void:
	var saved := [CanopyFade.linger, CanopyFade.water_tool]
	CanopyFade.linger = true
	CanopyFade.water_tool = true
	CanopyFade.reset_windows()
	CanopyFade.set_brush(Vector3.ZERO, 4.0)
	CanopyFade.step_trail(1.0 / 60.0)
	var first := 1.0 / (60.0 * CanopyFade.linger_close_s)
	assert_almost_eq(CanopyFade.trail_open(), first, 0.000001, "one frame at the close's rate")
	CanopyFade.set_brush(Vector3(20.0, 0.0, 0.0), 4.0)
	var points := CanopyFade.trail_points()
	assert_eq(points.size(), 9, "a 20 m hop fills the jump: 7 points between, at most 8 steps")
	for i in range(1, points.size()):
		assert_almost_eq(CanopyFade.open_of(points[i]), 0.0, 0.000001, "a hop's points start shut")
		assert_false(CanopyFade.is_start(points[i]), "a hop inside a stroke stays one piece")
	CanopyFade.clear_brush()
	CanopyFade.step_trail(0.2)
	CanopyFade.set_brush(Vector3(20.5, 0.0, 0.0), 4.0)
	for p: Vector4 in CanopyFade.trail_points():
		assert_false(CanopyFade.is_start(p), "a press within the debounce keeps one piece")
	CanopyFade.clear_brush()
	CanopyFade.step_trail(CanopyFade.linger_hold_s - 0.1)
	var held := CanopyFade.trail_open()
	CanopyFade.step_trail(0.2)
	assert_eq(CanopyFade.trail_open(), held, "unwanted for about 0.1 s: no close yet")
	CanopyFade.step_trail(0.2)
	assert_lt(CanopyFade.trail_open(), held, "unwanted past the debounce: closing")
	CanopyFade.reset_windows()
	CanopyFade.linger = saved[0]
	CanopyFade.water_tool = saved[1]


## Card canopy-water C round 4: each stroke keeps the ring radius it was drawn with, so a new
## stroke with a larger ring (published as the trail's radius) leaves the earlier window's width
## in metres as it was.
func test_a_new_stroke_resizes_no_earlier_window() -> void:
	var saved := [CanopyFade.linger, CanopyFade.water_tool]
	CanopyFade.linger = true
	CanopyFade.water_tool = true
	CanopyFade.reset_windows()
	CanopyFade.set_brush(Vector3.ZERO, 4.0)
	CanopyFade.step_trail(0.5)
	var p0 := CanopyFade.trail_points()[0]
	var width := CanopyFade.open_of(p0) * CanopyFade.trail_radius()
	assert_almost_eq(width, 4.0, 0.0001, "the first stroke at its own ring")
	CanopyFade.clear_brush()
	CanopyFade.step_trail(1.0)
	CanopyFade.set_brush(Vector3(30.0, 0.0, 0.0), 8.0)
	var points := CanopyFade.trail_points()
	assert_almost_eq(CanopyFade.trail_radius(), 8.0, 0.0001, "the larger ring is published")
	var kept := CanopyFade.open_of(points[0]) * CanopyFade.trail_radius()
	assert_almost_eq(kept, width, 0.0001, "the earlier window keeps its width")
	assert_true(CanopyFade.is_start(points[points.size() - 1]), "the new stroke is its own piece")
	CanopyFade.reset_windows()
	CanopyFade.linger = saved[0]
	CanopyFade.water_tool = saved[1]


## Card canopy-rest, the lantern (owner board 179): with the Water tool up a hover opens the window
## where the cursor is but draws no trail, a press draws it, a hover after a press ends that stroke
## as a release does (its linger starts), and once the tool is put away (the brush let go) the
## window eases shut rather than closing in one frame.
func test_the_lantern_follows_the_hover_and_eases_shut_when_the_tool_is_put_away() -> void:
	var saved := [CanopyFade.linger, CanopyFade.water_tool]
	CanopyFade.linger = true
	CanopyFade.water_tool = true
	CanopyFade.reset_windows()
	CanopyFade.set_brush(Vector3.ZERO, 2.0, false)
	assert_eq(CanopyFade.trail_points().size(), 0, "a hover draws no trail")
	assert_gt(CanopyFade.brush_asked().w, 0.0, "a hover asks for the window")
	CanopyFade.set_brush(Vector3(1.0, 0.0, 0.0), 2.0, false)
	var shown := CanopyFade.step_steady(0.5, 0.3, 0.3)
	assert_eq(Vector3(shown.x, shown.y, shown.z), Vector3(1.0, 0.0, 0.0), "it follows the cursor")
	CanopyFade.set_brush(Vector3(1.5, 0.0, 0.0), 2.0, true)
	var drawn := CanopyFade.trail_points().size()
	assert_gt(drawn, 0, "a press draws the trail")
	CanopyFade.set_brush(Vector3(6.0, 0.0, 0.0), 2.0, false)
	assert_eq(CanopyFade.trail_points().size(), drawn, "hovering on draws nothing more")
	CanopyFade.step_trail(0.5)
	assert_gt(CanopyFade.trail_open(), 0.0, "the released stroke lingers")
	# One STEADY_MAX_STEP at most a call, so the ease runs frame by frame.
	for f in 120:
		CanopyFade.step_steady(1.0 / 60.0, 0.3, 0.3)
	assert_almost_eq(CanopyFade.steady_strength(), 1.0, 0.0001, "the lantern is open")
	# The tool is put away: the brush tool sets water_tool false and lets the brush go.
	CanopyFade.water_tool = false
	CanopyFade.clear_brush()
	CanopyFade.step_steady(1.0 / 60.0, 0.3, 0.3)
	assert_between(CanopyFade.steady_strength(), 0.01, 0.999, "easing shut, not gone in a frame")
	for f in 60:
		CanopyFade.step_steady(1.0 / 60.0, 0.3, 0.3)
	assert_eq(CanopyFade.steady_strength(), 0.0, "shut")
	CanopyFade.reset_windows()
	CanopyFade.linger = saved[0]
	CanopyFade.water_tool = saved[1]


func test_the_resting_window_is_gone() -> void:
	# Card canopy-rest: C and C' (crowns cleared over settled water) were dropped on the owner's
	# word (board 179); the lantern needs no switch.
	var source := FileAccess.get_file_as_string("res://scenes/states/playing/canopy_fade.gd")
	for gone: String in ["probe_rest", "rest_mode", "rest_gate", "rest_points", "func lantern("]:
		assert_false(source.contains(gone), gone)
	var inc := FileAccess.get_file_as_string("res://painter/shaders/painter_tree.gdshaderinc")
	assert_false(inc.contains("canopy_trail_rest"), "no rest uniforms")
	assert_false(inc.contains("tree_rest_gate"), "no per-tree gate")


func test_the_cut_opens_and_closes_apart_from_the_brush_window() -> void:
	CanopyFade.clear_brush()
	CanopyFade.clear_cut()
	CanopyFade.step_brush(1.0)
	CanopyFade.step_cut(1.0)
	CanopyFade.set_cut(Vector3(1.0, 0.5, 4.0), 2.0)
	var half := CanopyFade.step_cut(CanopyFade.BRUSH_OPEN_S * 0.5)
	assert_eq(Vector3(half.x, half.y, half.z), Vector3(1.0, 0.5, 4.0), "at the piece")
	assert_almost_eq(half.w, 1.0, 0.0001, "half open: half the radius")
	assert_almost_eq(CanopyFade.step_cut(CanopyFade.BRUSH_OPEN_S).w, 2.0, 0.0001, "open")
	assert_eq(CanopyFade.step_brush(0.1), Vector4.ZERO, "the brush window stays shut")
	CanopyFade.set_cut(Vector3(1.0, 0.5, 4.0), 0.0)
	assert_eq(CanopyFade.cut_asked().w, 0.0, "a zero radius lets go")
	var closing := CanopyFade.step_cut(CanopyFade.BRUSH_CLOSE_S * 0.25)
	assert_eq(Vector3(closing.x, closing.y, closing.z), Vector3(1.0, 0.5, 4.0), "stays put")
	assert_between(closing.w, 0.1, 2.0, "closing from its edge")
	assert_eq(CanopyFade.step_cut(CanopyFade.BRUSH_CLOSE_S), Vector4.ZERO, "shut")


func test_a_brush_mode_asks_for_no_cut_by_default() -> void:
	var mode := BrushMode.new()
	assert_eq(mode.fade_cut(null), Vector4.ZERO, "only the Village tool's picked piece cuts")


func test_near_plane_hold_is_zero_when_the_origins_already_clear_the_floor() -> void:
	assert_eq(CameraController.near_plane_hold(30.0, 24.0, BACK_Y), 0.0)
	assert_eq(CameraController.near_plane_hold(24.0, 24.0, BACK_Y), 0.0)


func test_near_plane_hold_lifts_the_bottom_origins_onto_the_canopy_floor() -> void:
	# The home zoom's bottom corners stand 1.56 m up (8 m at the centre less 6.92 x 0.93);
	# pulled back by the hold along the view axis they rise to the clearance.
	var floor_y := CameraController.CANOPY_CLEARANCE
	for bottom: float in [1.56, 0.68, 0.5, -3.0]:
		var hold := CameraController.near_plane_hold(bottom, floor_y, BACK_Y)
		assert_gt(hold, 0.0)
		assert_almost_eq(bottom + hold * BACK_Y, floor_y, 0.0001, "bottom %.2f" % bottom)


func test_near_plane_hold_ignores_a_level_camera() -> void:
	assert_eq(CameraController.near_plane_hold(1.0, 24.0, 0.0), 0.0)
