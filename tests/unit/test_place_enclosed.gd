extends GutTest
## The Place tool on an enclosed map (docs/systems/rooms.md "Place on an enclosed map"), over a new
## dungeon map on the terrain core with its rock and seed room (AuthoringController.start_enclosed):
## the pointer's point is the hand's aim through the near wall (LightFloor.aim): the floor under the
## hand over a near stub or the ink cap, never the room's far side; the wall's foot over a far
## wall's face; calm as the hand walks across each wall; refused far out on the rock. A piece set on
## a floor stands at the floor's height; nothing is placed on rock; a click beside a scaled piece
## places; a placement undoes, redoes, saves and reopens; a placed light's stand is refused, by the
## ring and by place_prop, and the Click chip says why. The refused ring is the board's red with no
## glow; the drawn ring glides over a jump of the point and is the point itself on the floor, whole
## and in the look it left until it arrives, and never glides under reduce motion; a ring behind a
## stub has two looks. The pane offers the enclosed places only,
## the map's own leading with a piece picked, and a picked tile's closed group opens. On an open map
## the pointer's point, the hint row and the pane are as they were. Saved under DIR, removed after
## each test.

const DIR := "user://_moods-place_/"
const PATH := DIR + "place.ttmap"
## How close a height must be to the floor (m).
const TOLERANCE_M := 0.02
## The core library's dungeon.
const DUNGEON := "dungeon_summer_s1"
## The table camera's pitch at the home view (degrees).
const HOME_PITCH_DEG := 21.6

var _rigs: Array[TerraRig] = []


func before_each() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_each() -> void:
	TerraRig.free_all(_rigs)
	for file_name in DirAccess.get_files_at(DIR):
		DirAccess.remove_absolute(DIR + file_name)
	DirAccess.remove_absolute(DIR.trim_suffix("/"))


## A new dungeon map with its rock and seed room (8 x 7 m at the middle), settled; null (pending)
## without the native library.
func _dungeon() -> TerraRig:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return null
	var doc := NewMap.create(100, DUNGEON, 77)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the map loads")
	assert_true(AuthoringController.start_enclosed(rig.editor), "filled")
	rig.history.clear()
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the rock lands")
	return rig


## The pointer's point under a ray straight down onto map point `xz` (map frame).
func _aim(mode: PlaceBrush, rig: TerraRig, xz: Vector2) -> Vector3:
	var origin := rig.editor.to_world(Vector3(xz.x, 40.0, xz.y))
	var below := rig.editor.to_world(Vector3(xz.x, 0.0, xz.y))
	return rig.editor.to_map(mode.hit_surface(rig.editor, origin, below - origin, below))


## The pointer's point for a hand at map point `hand` seen along the home view (a camera to the
## south-east looking down at HOME_PITCH_DEG): the seed room's east (x = 4) and south (z = 3.5)
## walls face the camera and stand as stubs, its west and north walls stand whole.
func _aim_home(mode: PlaceBrush, rig: TerraRig, hand: Vector3) -> Vector3:
	var pitch := deg_to_rad(HOME_PITCH_DEG)
	var dir := Vector3(-cos(pitch) * sqrt(0.5), -sin(pitch), -cos(pitch) * sqrt(0.5))
	var origin := rig.editor.to_world(hand - dir * 60.0)
	var ahead := rig.editor.to_world(hand + dir * 60.0)
	return rig.editor.to_map(mode.hit_surface(rig.editor, origin, ahead - origin, ahead))


func _base(rig: TerraRig) -> float:
	return (rig.doc.rooms as RoomPlan).base_y


func _rule(rig: TerraRig) -> Dictionary:
	var lead := PlaceTool.lead_biome(rig.doc, rig.editor.palette_root)
	return rig.editor.species_rule(lead, "rock")


func test_the_aim_stands_on_the_floor_and_slides_off_a_wall_without_a_jump() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var base := _base(rig)
	var centre := _aim(mode, rig, Vector2(1.0, 0.5))
	assert_false(mode.refused, "a floor is never refused")
	assert_almost_eq(centre.y, base, TOLERANCE_M, "on the floor")
	assert_almost_eq(Vector2(centre.x, centre.z), Vector2(1.0, 0.5), Vector2.ONE * 0.01, "under it")
	# The hand crosses the seed room's east wall (x = 4) onto the rock in 0.1 m steps.
	var last := Vector3.INF
	var biggest := 0.0
	for i in 19:
		var at := _aim(mode, rig, Vector2(3.0 + 0.1 * i, 1.0))
		assert_false(mode.refused, "within the reach at x %.1f" % (3.0 + 0.1 * i))
		assert_almost_eq(at.y, base, TOLERANCE_M, "never up on the rock's top")
		assert_lte(at.x, 4.0 - LightFloor.INSET_M + 0.01, "clear of the wall")
		if last != Vector3.INF:
			biggest = maxf(biggest, at.distance_to(last))
		last = at
	assert_lt(biggest, 0.5, "the ring glides along the wall (largest step %.2f m)" % biggest)
	var far := _aim(mode, rig, Vector2(10.0, 9.0))
	assert_true(mode.refused, "far out on the rock: refused")
	assert_almost_eq(far.y, base + RoomLook.STUB_M, TOLERANCE_M, "the dot is on the ink cap")


func test_the_hand_over_a_near_stub_aims_at_the_floor_under_it_never_the_far_floor() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var base := _base(rig)
	# The hand on the south stub's top: the floor under it, 1 m down along the view (2.5 m on).
	var stub := _aim_home(mode, rig, Vector3(1.0, base + RoomLook.STUB_M, 3.5))
	assert_false(mode.refused, "a floor under the hand")
	assert_true(mode.through, "hidden behind the stub: an outline")
	assert_almost_eq(stub.y, base, TOLERANCE_M, "on the floor")
	var run := 1.0 / tan(deg_to_rad(HOME_PITCH_DEG)) * sqrt(0.5)
	var under := Vector2(1.0 - run, 3.5 - run)
	assert_lt(Vector2(stub.x, stub.z).distance_to(under), 0.1, "straight under the hand")
	assert_gt(stub.z, 0.0, "never the room's far side")
	# The hand on the ink cap just outside the east stub: the floor behind it.
	var cap := _aim_home(mode, rig, Vector3(4.3, base + RoomLook.STUB_M, 0.0))
	assert_false(mode.refused)
	assert_true(mode.through)
	assert_gt(cap.x, 1.5, "the near side of the room")
	# On the seen floor nothing is hidden and the point is the hand's.
	var open := _aim_home(mode, rig, Vector3(-2.0, base, -2.0))
	assert_false(mode.through, "seen")
	assert_lt(Vector2(open.x, open.z).distance_to(Vector2(-2.0, -2.0)), 0.01)


func test_the_hand_on_a_far_wall_holds_the_point_at_its_foot() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var base := _base(rig)
	for h in [0.5, 1.5, 2.5]:
		var at := _aim_home(mode, rig, Vector3(-4.0, base + h, 0.5))
		assert_false(mode.refused, "the west wall's face at %.1f m" % h)
		assert_almost_eq(at.y, base, TOLERANCE_M)
		assert_lt(Vector2(at.x, at.z).distance_to(Vector2(-4.0, 0.5)), 0.7, "its foot at %.1f m" % h)


## The largest step of the point as the hand's floor point walks across a wall in 0.1 m steps
## along `step` from `start`, and how many steps were refused.
func _walk(mode: PlaceBrush, rig: TerraRig, start: Vector2, step: Vector2) -> Vector2:
	var base := _base(rig)
	var last := Vector3.INF
	var biggest := 0.0
	var refused := 0
	for i in 31:
		var xz := start + step * 0.1 * i
		var at := _aim_home(mode, rig, Vector3(xz.x, base, xz.y))
		if mode.refused:
			refused += 1
			last = Vector3.INF
			continue
		assert_almost_eq(at.y, base, TOLERANCE_M, "on the floor at %s" % str(xz))
		if last != Vector3.INF:
			biggest = maxf(biggest, at.distance_to(last))
		last = at
	return Vector2(biggest, refused)


func test_a_walk_across_each_wall_keeps_the_point_calm_and_far_out_refuses() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	var walks := {
		"east stub": [Vector2(2.5, 0.0), Vector2(1, 0)],
		"south stub": [Vector2(0.0, 2.0), Vector2(0, 1)],
		"west wall": [Vector2(-2.5, 0.0), Vector2(-1, 0)],
		"north wall": [Vector2(0.0, -2.0), Vector2(0, -1)],
	}
	for wall: String in walks:
		var w: Array = walks[wall]
		var got := _walk(mode, rig, w[0], w[1])
		assert_lt(got.x, 0.25, "%s: largest step %.2f m" % [wall, got.x])
	var base := _base(rig)
	_aim_home(mode, rig, Vector3(12.0, base + RoomLook.STUB_M, 10.0))
	assert_true(mode.refused, "far out on the rock: refused")


func test_a_piece_on_the_floor_stands_at_its_height_and_none_goes_on_rock() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var rule := _rule(rig)
	assert_false(rule.is_empty(), "the dungeon offers its rock")
	var mode := PlaceBrush.new()
	var slid := rig.editor.to_world(_aim(mode, rig, Vector2(4.6, -1.0)))
	var handle := rig.editor.place_prop(rule, slid, Vector3.UP)
	rig.editor.commit_prop_edit()
	assert_false(handle.is_empty(), "placed on the floor by the wall")
	var row: PackedFloat32Array = handle.get("row", PackedFloat32Array())
	if row.size() > 2:
		assert_almost_eq(row[1], _base(rig), TOLERANCE_M, "at the floor's height")
		var ground := rig.session().height_at(row[0], row[2])
		assert_almost_eq(row[1], ground, TOLERANCE_M, "on the ground drawn there")
	var rock := rig.editor.to_world(Vector3(10.0, _base(rig) + 3.0, 9.0))
	assert_true(rig.editor.place_prop(rule, rock, Vector3.UP).is_empty(), "nothing on rock")
	assert_eq(rig.history.undo_count(), 1, "one placement recorded")


func test_a_click_beside_a_scaled_piece_places_and_one_on_it_takes_it() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var rule := _rule(rig)
	var centre := rig.editor.to_world(Vector3(-1.0, _base(rig), -1.0))
	var placed := rig.editor.place_prop(rule, centre, Vector3.UP)
	placed = rig.editor.scale_prop(placed, 3.0)
	rig.editor.commit_prop_edit()
	var mode := PlaceBrush.new()
	_aim(mode, rig, Vector2(0.0, 0.0))
	var extent := float(rig.editor.prop_at(centre).get("radius", 0.0))
	assert_gt(extent, 0.0, "the piece is there")
	var on := centre + Vector3(extent * 0.3, 0.0, 0.0)
	var beside := centre + Vector3(extent * 0.8, 0.0, 0.0)
	assert_false(rig.editor.prop_at(beside).is_empty(), "beside it is within its pick extent")
	assert_false(mode.pick_at(rig.editor, on).is_empty(), "the hand on the piece takes it")
	assert_true(mode.pick_at(rig.editor, beside).is_empty(), "beside it a click places")


func test_a_placement_undoes_redoes_saves_and_reopens() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var rule := _rule(rig)
	var at := rig.editor.to_world(Vector3(-2.0, _base(rig), 1.0))
	assert_false(rig.editor.place_prop(rule, at, Vector3.UP).is_empty())
	rig.editor.commit_prop_edit()
	assert_false(rig.editor.prop_at(at).is_empty(), "placed")
	rig.history.undo()
	assert_true(rig.editor.prop_at(at).is_empty(), "undone")
	rig.history.redo()
	assert_false(rig.editor.prop_at(at).is_empty(), "redone")
	var placed := rig.editor.props.rows_by_asset()
	rig.doc.props = placed
	assert_eq(MapDocumentIO.write(rig.doc, PATH), OK)
	var opened := await TerraRig.open(self, PATH)
	assert_not_null(opened, "the map reopens")
	if opened == null:
		return
	_rigs.append(opened)
	assert_true(await TerraRig.settle(get_tree(), [opened]))
	assert_eq(opened.doc.props, placed, "the same pieces, where they were")


func test_an_open_map_aims_at_its_ground_with_the_base_hint_row() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var rig := await TerraRig.over(self, doc)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]))
	var mode := PlaceBrush.new()
	var ground := Vector3(1.5, 0.25, -2.0)
	var origin := ground + Vector3(0, 30, 0)
	assert_eq(mode.hit_surface(rig.editor, origin, Vector3.DOWN, ground), ground, "the ground")
	assert_false(mode.refused)
	mode.rule = {"key": "boulder"}
	assert_eq(
		mode.hint_rows(),
		[
			{"key": "Click", "action": "Place boulder"},
			{"key": "Drag", "action": "Turn it"},
			{"key": "Shift + Scroll", "action": PlaceBrush.RESIZE_TEXT},
		],
		"the row says what a click places and how a piece is resized"
	)
	# The Thin / Clear ring stands on the terrain hit, as on main.
	var thin := ThinBrush.new()
	assert_eq(thin.hit_surface(rig.editor, origin, Vector3.DOWN, ground), ground, "thin: the ground")
	# A piece is taken anywhere over its pick extent, as on main (no floor: pick_at is prop_at).
	var rule := rig.editor.species_rule("temperate_forest_summer_s1", "rock")
	var placed := rig.editor.place_prop(rule, ground, Vector3.UP)
	rig.editor.commit_prop_edit()
	assert_false(placed.is_empty(), "placed on open ground")
	var extent := float(rig.editor.prop_at(ground).get("radius", 0.0))
	var edge := ground + Vector3(extent * 0.8, 0.0, 0.0)
	assert_false(rig.editor.prop_at(edge).is_empty())
	assert_eq(mode.pick_at(rig.editor, edge), rig.editor.prop_at(edge), "the edge takes the piece")


func test_the_hint_row_names_the_piece_a_click_places() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	mode.rule = _rule(rig)
	_aim(mode, rig, Vector2(0.0, 0.0))
	var name := AuthoringPanel.place_label(mode.rule, rig.editor.palette_root).to_lower()
	assert_eq(mode.hint_rows()[0], {"key": "Click", "action": "Place " + name})
	assert_string_ends_with(name, "rock")
	_aim(mode, rig, Vector2(10.0, 9.0))
	var off := mode.hint_rows()
	assert_eq(off.size(), 3, "far out on the rock the chips stay, so the row keeps its width")
	for row: Dictionary in off:
		assert_true(bool(row.get("off", false)), "%s reads off" % row["key"])
	assert_eq(PlaceBrush.REFUSED_TINT, ThemeColors.REFUSAL_RED, "refused in the board's red")


func test_the_thin_ring_lies_on_the_floor_the_hand_aims_at() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var thin := ThinBrush.new()
	var base := _base(rig)
	for x: float in [1.0, 3.5, 3.9, 4.3]:
		var origin := rig.editor.to_world(Vector3(x, 40.0, 1.0))
		var below := rig.editor.to_world(Vector3(x, 0.0, 1.0))
		var at := rig.editor.to_map(thin.hit_surface(rig.editor, origin, below - origin, below))
		assert_almost_eq(at.y, base, TOLERANCE_M, "on the floor at x %.1f, never the rock's top" % x)
	var origin := rig.editor.to_world(Vector3(10.0, 40.0, 9.0))
	var below := rig.editor.to_world(Vector3(10.0, 0.0, 9.0))
	var far := rig.editor.to_map(thin.hit_surface(rig.editor, origin, below - origin, below))
	assert_almost_eq(far.y, base + RoomLook.STUB_M, TOLERANCE_M, "far out: on the ink cap")


func test_pieces_of_one_key_in_two_enclosed_places_say_which() -> void:
	var root := PaletteLibrary.DEFAULT_ROOT
	var by_key := {}
	for biome_id in _enclosed_ids(root):
		for rule: Dictionary in AuthoringPanel.place_species(biome_id, root):
			var key := String(rule.get("key", ""))
			var labels: Array = by_key.get(key, [])
			labels.append(AuthoringPanel.place_label(rule, root))
			by_key[key] = labels
	var shared := 0
	for key: String in by_key:
		var labels: Array = by_key[key]
		if labels.size() < 2:
			continue
		shared += 1
		var unique := {}
		for label: String in labels:
			unique[label] = true
		assert_eq(unique.size(), labels.size(), "%s reads apart: %s" % [key, labels])
	assert_gt(shared, 0, "the dungeon and the cave share keys (rock, stones)")
	var open_rule := {"key": "boulder"}
	assert_eq(AuthoringPanel.place_label(open_rule, root), "Boulder", "no assets: the key's label")
	for rule: Dictionary in AuthoringPanel.place_species("alpine_meadow_summer_s1", root):
		var key := String(rule.get("key", ""))
		assert_eq(
			AuthoringPanel.place_label(rule, root),
			AuthoringPanel.species_label(key),
			"an open biome's %s keeps its key's label" % key
		)


## WCAG relative luminance of `c` (sRGB).
func _luminance(c: Color) -> float:
	var lin := func(v: float) -> float:
		return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)
	return 0.2126 * lin.call(c.r) + 0.7152 * lin.call(c.g) + 0.0722 * lin.call(c.b)


func _contrast(a: Color, b: Color) -> float:
	var la := _luminance(a)
	var lb := _luminance(b)
	return (maxf(la, lb) + 0.05) / (minf(la, lb) + 0.05)


func test_the_refusal_red_holds_against_the_ink_and_the_void() -> void:
	var red := ThemeColors.REFUSAL_RED
	assert_gte(_contrast(red, ThemeColors.INK), 3.0, "over the ring's ink underlay")
	assert_gte(_contrast(red, Color("#1A1424")), 3.0, "over the void")
	assert_gt(red.r, red.g * 2.0, "a red")
	assert_eq(LightBrush.REFUSED_TINT, red, "the Light tool's refused mark shares it")
	assert_eq(CollapseMode.REFUSED_TINT, ThemeColors.CHALK_SOFT, "Play's event brushes stay chalk")


func test_the_ring_glides_over_a_jump_and_never_lags_on_the_floor() -> void:
	var dt := 1.0 / 60.0
	# On the floor the point and the hand's level point move together: the ring is the point.
	var state := PlaceBrush.glide({}, Vector3.ZERO, Vector3(0, 1, 0), dt)
	for i in 30:
		var p := Vector3(0.2 * i, 0.0, 0.0)
		state = PlaceBrush.glide(state, p, p + Vector3(0, 1, 0), dt)
		assert_eq(state["at"], p, "on the point at step %d" % i)
	# The point jumps 2 m while the hand's level point moves 0.05 m: the ring eases over GLIDE_S.
	var from: Vector3 = state["at"]
	var level: Vector3 = state["level"]
	var to := from + Vector3(0.0, 0.0, 2.0)
	var biggest := 0.0
	var last := from
	var frames := 0
	while frames < 30:
		level += Vector3(0.05, 0.0, 0.0)
		to += Vector3(0.05, 0.0, 0.0)
		state = PlaceBrush.glide(state, to, level, dt)
		var at: Vector3 = state["at"]
		biggest = maxf(biggest, at.distance_to(last))
		last = at
		frames += 1
		if at == to:
			break
	# The ease-out's first 60 fps frame covers about 20% of the way (0.39 m of 2 m).
	assert_lt(biggest, 0.5,"no step near the 2 m jump (largest %.2f m)" % biggest)
	assert_almost_eq(frames, int(ceil(PlaceBrush.GLIDE_S / dt)), 1, "over about GLIDE_S")
	# On a far wall's face the point holds at the foot while the level point races up the wall: no
	# glide starts, so a glide that was running ends on time and the ring stays on the point.
	var foot := to + Vector3(-1.0, 0.0, 0.0)
	state = PlaceBrush.glide(state, foot, level, dt)
	for i in 12:
		level += Vector3(0.0, 0.0, -0.8)
		state = PlaceBrush.glide(state, foot, level, dt)
	assert_eq(state["at"], foot, "on the foot while the hand climbs the face")
	# A slow frame advances the glide by GLIDE_FRAME_S at most, so it is never skipped.
	state = PlaceBrush.glide(state, to + Vector3(0, 0, 3), level, 1.0)
	assert_ne(state["at"], to + Vector3(0, 0, 3), "a one-second frame does not end the glide")


func test_the_glide_keeps_the_look_it_left_and_is_whole_until_it_arrives() -> void:
	var dt := 1.0 / 60.0
	var level := Vector3(0, 1, 0)
	var state := PlaceBrush.glide({}, Vector3.ZERO, level, dt)
	var floor_look := {"refused": false, "stand": false}
	var shows := PlaceBrush.shown_look(floor_look, floor_look, state)
	# The point jumps 2 m onto a refused spot: the ring keeps the floor's look all the way.
	var to := Vector3(0.0, 0.0, 2.0)
	var refused_look := {"refused": true, "stand": false}
	var frames := 0
	while frames < 30:
		state = PlaceBrush.glide(state, to, level, dt)
		shows = PlaceBrush.shown_look(shows, refused_look, state)
		if not PlaceBrush.is_gliding(state):
			break
		frames += 1
		assert_false(bool(shows["refused"]), "not red before it arrives (frame %d)" % frames)
		assert_true(PlaceBrush.ring_is_whole(state), "drawn whole over the world (frame %d)" % frames)
	assert_gt(frames, 3, "it glided")
	assert_true(bool(shows["refused"]), "red once it arrives")
	assert_false(PlaceBrush.ring_is_whole(state), "dashed through a stub again once arrived")


func test_the_glide_holds_the_chips_and_the_tint_on_the_mode() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var mode := PlaceBrush.new()
	mode.rule = _rule(rig)
	_aim(mode, rig, Vector2(10.0, 9.0))
	assert_true(mode.refused, "far out on the rock")
	# Mid-glide from the floor: the live point is refused, the ring and the row are not yet.
	var state := PlaceBrush.glide({}, Vector3.ZERO, Vector3.ZERO, 1.0 / 60.0)
	state = PlaceBrush.glide(state, Vector3(0, 0, 2), Vector3.ZERO, 1.0 / 60.0)
	mode.set("_glide", state)
	mode.set("_shows", {"refused": false, "stand": false})
	assert_false(mode.shows_refused(), "the ring is not red while it glides")
	for row: Dictionary in mode.hint_rows():
		assert_false(bool(row.get("off", false)), "%s stays live while it glides" % row["key"])
	mode.set("_glide", {})
	assert_true(mode.shows_refused(), "red when no glide runs")


func test_reduce_motion_never_glides() -> void:
	var dt := 1.0 / 60.0
	var state := PlaceBrush.glide({}, Vector3.ZERO, Vector3.ZERO, dt, 0.0)
	state = PlaceBrush.glide(state, Vector3(0, 0, 2), Vector3.ZERO, dt, 0.0)
	assert_eq(state["at"], Vector3(0, 0, 2), "on the point at once")
	assert_false(PlaceBrush.is_gliding(state), "no glide")


func test_the_glide_eases_out_fast_first_and_settles_at_the_hand() -> void:
	assert_almost_eq(PlaceBrush.ease_out(0.0), 0.0, 1e-6)
	assert_almost_eq(PlaceBrush.ease_out(1.0), 1.0, 1e-6)
	assert_almost_eq(PlaceBrush.ease_out(0.5), 0.75, 1e-6, "three quarters in its first half")
	assert_almost_eq(PlaceBrush.ease_out(0.1), 0.19, 1e-6, "a fifth in its first tenth: 1 - (1 - x)^2")
	assert_eq(PlaceBrush.GLIDE_S, UiMotion.STATE_S, "as long as a state change")
	# Frame by frame at 60 fps the steps shrink: the arrival settles.
	var dt := 1.0 / 60.0
	var state := PlaceBrush.glide({}, Vector3.ZERO, Vector3.ZERO, dt)
	state = PlaceBrush.glide(state, Vector3(0, 0, 4), Vector3.ZERO, dt)
	var last: Vector3 = state["at"]
	var steps: Array[float] = [last.z]
	while PlaceBrush.is_gliding(state):
		state = PlaceBrush.glide(state, Vector3(0, 0, 4), Vector3.ZERO, dt)
		steps.append((state["at"] as Vector3).z - last.z)
		last = state["at"]
	for i in range(1, steps.size()):
		assert_lte(steps[i], steps[i - 1] + 1e-5, "step %d no longer than the one before" % i)
	assert_eq(last, Vector3(0, 0, 4), "at the hand")


## A Light tool brush on `rig`'s editor at the home view, its hand at map point `hand`: the foot
## (map frame) and whether it is refused.
func _light_aim(rig: TerraRig, hand: Vector3) -> Array:
	var brush := LightBrush.new()
	var pitch := deg_to_rad(HOME_PITCH_DEG)
	var dir := Vector3(-cos(pitch) * sqrt(0.5), -sin(pitch), -cos(pitch) * sqrt(0.5))
	var origin := rig.editor.to_world(hand - dir * 60.0)
	var ahead := rig.editor.to_world(hand + dir * 60.0)
	var at := rig.editor.to_map(brush.hit_surface(rig.editor, origin, ahead - origin, ahead))
	return [at, brush.refused, brush.through]


func test_the_light_tool_aims_as_place_does_and_refuses_only_rock_and_a_stand() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var base := _base(rig)
	var place := PlaceBrush.new()
	# The near strip of floor, 1 m inside the south and east stubs, the centre and a far wall's
	# side: allowed, and the foot is Place's aimed point for the same ray.
	var hands: Array[Vector2] = [
		Vector2(0, 2.5), Vector2(3, 0), Vector2(2.5, 2), Vector2(0, 0), Vector2(-3, 0)
	]
	for xz: Vector2 in hands:
		var hand := Vector3(xz.x, base, xz.y)
		var got := _light_aim(rig, hand)
		assert_false(got[1], "allowed at %s" % xz)
		var placed := _aim_home(place, rig, hand)
		assert_lt((got[0] as Vector3).distance_to(placed), 1e-3, "Place's point at %s" % xz)
		assert_lt(Vector2(got[0].x, got[0].z).distance_to(xz), 0.01, "under the hand at %s" % xz)
	assert_true(_light_aim(rig, Vector3(0, base, 2.5))[2], "the near strip is seen through the stub")
	# Far out on the rock: refused, as Place.
	assert_true(_light_aim(rig, Vector3(10, base + RoomLook.STUB_M, 9))[1], "rock: refused")
	# On another light's stand: refused.
	var lights: Array[Dictionary] = [MapLightIO.record(1, "hearth", Vector2(2, -1.5))]
	rig.doc.lights = lights
	assert_true(_light_aim(rig, Vector3(2.7, base, -1.5))[1], "a hearth's stand: refused")
	assert_false(_light_aim(rig, Vector3(0, base, 0))[1], "the floor beside it: allowed")


func test_a_ring_behind_a_stub_has_two_looks_and_the_refused_ring_has_no_glow() -> void:
	assert_eq(PlaceBrush.stub_look, PlaceBrush.STUB_DASHED, "dashed through the stub by default")
	assert_ne(PlaceBrush.STUB_DASHED, PlaceBrush.STUB_PEEK, "the peek is the other look")
	var strokes := BrushCursor.refused_strokes()
	assert_eq(strokes.size(), 2, "ink and line only: no glow")
	assert_eq((strokes[0][0] as Color).a, 1.0, "the ink band at full strength")
	assert_lt(float(strokes[1][1]), BrushCursor.LINE_WIDTH, "a thinner line than a live ring's")
	assert_eq(strokes[1][0], ThemeColors.REFUSAL_RED)


func test_a_light_stand_refuses_a_piece_and_reads_off() -> void:
	var rig := await _dungeon()
	if rig == null:
		return
	var rule := _rule(rig)
	var lamp := Vector2(-1.5, 1.0)
	var lights: Array[Dictionary] = [MapLightIO.record(1, "lamp", lamp)]
	rig.doc.lights = lights
	var mode := PlaceBrush.new()
	mode.rule = rule
	var on := _aim(mode, rig, lamp + Vector2(0.2, 0.1))
	assert_true(mode.refused, "the lamp's stand is refused")
	assert_almost_eq(on.y, _base(rig), TOLERANCE_M, "the ring stays on the floor there")
	for row: Dictionary in mode.hint_rows():
		assert_true(bool(row.get("off", false)), "%s reads off on the stand" % row["key"])
	assert_eq(mode.hint_rows()[0]["action"], PlaceBrush.STAND_TEXT, "the Click chip says why")
	assert_eq(PlaceBrush.STAND_TEXT, "A light stands here")
	var stand := rig.editor.to_world(Vector3(lamp.x, _base(rig), lamp.y))
	assert_true(rig.editor.place_prop(rule, stand, Vector3.UP).is_empty(), "nothing on the stand")
	# Inside the pool but off the stand a piece is placed.
	_aim(mode, rig, lamp + Vector2(1.2, 0.0))
	assert_false(mode.refused, "beside the stand, in its light")
	var beside := rig.editor.to_world(Vector3(lamp.x + 1.2, _base(rig), lamp.y))
	assert_false(rig.editor.place_prop(rule, beside, Vector3.UP).is_empty(), "placed beside it")
	rig.editor.commit_prop_edit()


# -- The pane ---------------------------------------------------------------------------------


func _panel() -> AuthoringPanel:
	var host := Control.new()
	host.size = Vector2(1371.0, 771.0)
	add_child_autofree(host)
	var panel := AuthoringPanel.new()
	panel.theme = AuthoringChrome.surface_theme()
	host.add_child(panel)
	panel.show_tool_pane(AuthoringPanel.TOOL_PLACE)
	return panel


func _enclosed_ids(root: String) -> Array[String]:
	var ids: Array[String] = []
	for entry in PaletteLibrary.biomes(root):
		if PaletteLibrary.ENCLOSED_TAG in (entry.get("tags", []) as Array):
			ids.append(String(entry["id"]))
	return ids


func test_an_enclosed_map_offers_its_own_pieces_first_and_no_trees() -> void:
	var panel := _panel()
	var root := panel.palette_root
	var doc := NewMap.create(100, DUNGEON, 77)
	var lead := PlaceTool.lead_biome(doc, root)
	assert_eq(lead, DUNGEON, "the dungeon's own pieces lead")
	var key := panel.offer_place(lead, true)
	assert_eq(key, String(AuthoringPanel.place_species(lead, root)[0]["key"]), "its first is picked")
	assert_eq((panel.place_rows[lead] as TileRow).selected, StringName(lead + "|" + key))
	var enclosed := _enclosed_ids(root)
	for biome_id: String in panel._place_foldouts:
		var shown: bool = (panel._place_foldouts[biome_id] as Foldout).visible
		assert_eq(shown, biome_id in enclosed, "%s shown only if enclosed" % biome_id)
	var others := panel._place_others as Foldout
	assert_eq(others.title, AuthoringPanel.OTHER_PLACES)
	assert_almost_eq(
		others.body.offset_left, Foldout.NEST_INDENT, 0.5, "its groups stand one level in"
	)
	assert_true(panel.place_note.visible, "the note says what a click does")
	assert_eq(panel.place_note.text, "Click a room's floor to place a piece.", "one line")
	# Back to an open map: every group shows again under Other biomes, the note goes.
	assert_eq(panel.offer_place("", false), "")
	for biome_id: String in panel._place_foldouts:
		assert_true((panel._place_foldouts[biome_id] as Foldout).visible, biome_id)
	assert_eq(others.title, AuthoringPanel.OTHER_BIOMES)
	assert_false(panel.place_note.visible)


func test_a_picked_tile_in_a_closed_group_opens_its_group() -> void:
	var panel := _panel()
	var root := panel.palette_root
	var lead := PlaceTool.lead_biome(NewMap.create(100, DUNGEON, 77), root)
	panel.offer_place(lead, true)
	var others := panel._place_others as Foldout
	var other_id := ""
	for biome_id: String in _enclosed_ids(root):
		if biome_id != lead and panel.place_rows.has(biome_id):
			other_id = biome_id
	if other_id == "":
		pending("the library has one enclosed place")
		return
	var group := panel._place_foldouts[other_id] as Foldout
	assert_true(others.is_ancestor_of(group), "under Other places")
	others.expanded = false
	group.expanded = false
	var key := String(AuthoringPanel.place_species(other_id, root)[0]["key"])
	var row := panel.place_rows[other_id] as TileRow
	var id := StringName(other_id + "|" + key)
	row.select(id)
	row.selection_changed.emit(id)
	assert_true(group.expanded, "its group opens")
	assert_true(others.expanded, "and Other places with it")
