extends GutTest

## The arrival motion (utils/scatter_arrival.gd; card motion, 2026-10-20): species wait by size
## class, plants overshoot and ripple out from the brush centre a job carries, rocks drop and
## rebound, a row kept across landings never starts over, and every real wind shader variant
## reads the new uniforms while the burn variant stays as it was. The re-seat (card release-rock-wet
## round 2): a staying tree, bush or kept rock whose row a landing changed eases there.

const BIOME := "temperate_forest_summer_s1"
const OAK := BIOME + "/Tree_Oak_v0"
const BIG_BUDGET := 1_000_000_000
## Seconds per frame of a 70 fps film (the re-seat tests).
const RESEAT_FRAME_S := 1.0 / 70.0
const REAL_VARIANTS := [
	"res://shaders/wind_foliage.gdshader",
	"res://shaders/wind_foliage_no_aa.gdshader",
	"res://shaders/wind_foliage_painted.gdshader",
	"res://shaders/wind_foliage_painted_no_aa.gdshader",
	"res://shaders/wind_foliage_debug_trivial.gdshader",
	"res://shaders/wind_foliage_debug_cheap_lighting.gdshader",
	"res://shaders/wind_foliage_debug_unshaded.gdshader",
]
const BURN := "res://shaders/wind_foliage_burn.gdshader"

var _map: Node3D = null


## A row at (1, y, z), turned about Y by `yaw`, scale `s`, identity 3, 4.
func _seat_row(y: float, yaw: float, s: float, z: float = 2.0) -> PackedFloat32Array:
	var q := Quaternion(Vector3.UP, yaw)
	return PackedFloat32Array([1.0, y, z, q.x, q.y, q.z, q.w, s, 3.0, 4.0])


func test_reseat_row_runs_from_old_to_new_without_a_jump() -> void:
	var a := _seat_row(2.0, 0.0, 1.2)
	var b := _seat_row(1.4, 0.4, 1.0)
	assert_true(ScatterArrival.RESEAT_SECONDS >= 0.5, "a re-seat takes at least half a second")
	var start := ScatterArrival.reseat_row(a, b, 0.0)
	var end := ScatterArrival.reseat_row(a, b, 1.0)
	assert_almost_eq(start[1], 2.0, 1e-5, "starts where the old row stood")
	assert_almost_eq(end[1], 1.4, 1e-5, "ends on the new seat")
	assert_almost_eq(end[7], 1.0, 1e-5, "and at the new scale")
	assert_eq(end[8], 3.0, "the identity is the new row's")
	var worst := 0.0
	var t := 0.0
	var prev := start
	while t < ScatterArrival.RESEAT_SECONDS:
		t += RESEAT_FRAME_S
		var now := ScatterArrival.reseat_row(a, b, t / ScatterArrival.RESEAT_SECONDS)
		worst = maxf(worst, absf(now[1] - prev[1]) / 0.6)
		prev = now
	gut.p("re-seat: largest share of the drop in one 70 fps frame %.3f" % worst)
	assert_lt(worst, 0.1, "no 70 fps frame carries 10 percent of the re-seat")


func test_reseat_pairs_match_staying_rows_by_key() -> void:
	var moved_old := _seat_row(2.0, 0.0, 1.0)
	var moved_new := _seat_row(1.5, 0.2, 1.0)
	var still := _seat_row(0.5, 0.0, 1.0, 9.0)
	var rows := moved_new.duplicate()
	rows.append_array(still)
	var old := moved_old.duplicate()
	old.append_array(still)
	var keys := ScatterRows.row_keys(rows.to_byte_array().to_int32_array())
	var order := PackedInt32Array([1, 0])
	var pairs := ScatterArrival.reseat_pairs(order, keys, rows, old)
	assert_eq(pairs.size(), 1, "only the row the landing changed re-seats")
	assert_eq(pairs[0][0], 1, "by its instance index in the node's order")
	assert_eq((pairs[0][1] as PackedFloat32Array)[1], 2.0, "from its old row")
	var hidden := func(key: int) -> bool: return key == keys[0]
	assert_eq(
		ScatterArrival.reseat_pairs(order, keys, rows, old, hidden).size(),
		0,
		"a row hidden in the water is left alone"
	)
	var fresh := ScatterArrival.reseat_pairs(order, keys, rows, PackedFloat32Array())
	assert_eq(fresh.size(), 0, "nothing to ease from: nothing re-seats")


func before_each() -> void:
	_map = Node3D.new()
	_map.name = "LevelMap"
	add_child_autofree(_map)


func _regen() -> ScatterRegen:
	var doc := MapDocument.create_flat(Vector2i(40, 20), "", "", 11)
	doc.biome_ids = PackedStringArray([BIOME])
	var regen := ScatterRegen.for_document(doc)
	regen.set_biome(BIOME, PaletteLibrary.species(BIOME))
	return regen


## Every job `regen` has left at `now`: cell -> the brush centre its job carried.
func _centres(regen: ScatterRegen, now: int) -> Dictionary:
	var found := {}
	for _i in 100:
		var job := regen.take_job(1, now)
		if job.is_empty():
			break
		found.merge(job.centres, true)
	return found


func _oaks(points: Array) -> PackedFloat32Array:
	var rows := PackedFloat32Array()
	for p: Vector2 in points:
		rows.append_array([p.x, 0.0, p.y, 0.0, 0.0, 0.0, 1.0, 1.0, 1.0, 1.0])
	return rows


## `path`'s source with every #include expanded (each file once).
func _expanded(path: String, seen: Dictionary = {}) -> String:
	if seen.has(path):
		return ""
	seen[path] = true
	var out := PackedStringArray()
	for line in FileAccess.get_file_as_string(path).split("\n"):
		var text := line.strip_edges()
		if text.begins_with("#include"):
			out.append(_expanded(text.get_slice("\"", 1), seen))
		else:
			out.append(line)
	return "\n".join(out)


func test_species_wait_by_size_class() -> void:
	var order := ["large", "medium", "small", "ground"].map(ScatterArrival.stage_of)
	assert_eq(order, [0, 1, 2, 3], "large first, ground cover last")
	assert_eq(ScatterArrival.stage_of("unknown"), 1, "an unknown class counts as medium")
	assert_almost_eq(ScatterArrival.stage_delay(3), 0.36, 1e-6, "ground cover waits 0.36 s")
	assert_eq(ScatterArrival.stage_delay(0), 0.0)
	assert_eq(ScatterArrival.stage_for(OAK, PaletteLibrary.DEFAULT_ROOT), 0, "an oak is large")


func test_plants_overshoot_and_settle() -> void:
	assert_almost_eq(ScatterArrival.back_out(0.0), 0.0, 1e-6)
	assert_almost_eq(ScatterArrival.back_out(1.0), 1.0, 1e-6)
	var peak := 0.0
	for i in 101:
		peak = maxf(peak, ScatterArrival.back_out(i / 100.0))
	assert_between(peak, 1.08, 1.12, "about 10 percent over full size")


## Card water-ring round 4: the tufts a released Water stroke's finished scatter drops while the
## give-way still holds the plants (a settle) inherit the size the held rule gave them and ease out
## from it: no swell, the drawn area (size squared) falling by a smoothstep so the last frames take
## the least (the back ease's collapse put the whole fold in its last two frames).
func test_a_settle_shrink_starts_at_the_held_size_and_eases_out() -> void:
	assert_almost_eq(ScatterArrival.settle_out(0.0), 1.0, 1e-6, "starts at the held size")
	assert_almost_eq(ScatterArrival.settle_out(1.0), 0.0, 1e-6, "ends gone")
	var steps := PackedFloat32Array()
	var last := 1.0
	for i in range(1, 21):
		var area := pow(ScatterArrival.settle_out(i / 20.0), 2.0)
		assert_true(area <= last + 1e-6, "never swells")
		steps.append(last - area)
		last = area
	var peak := 0.0
	for s in steps:
		peak = maxf(peak, s)
	assert_lt(steps[19], peak * 0.25, "the last frame takes the least")
	assert_lt(steps[0], peak * 0.25, "and so does the first")
	var code := _expanded("res://shaders/wind_foliage_grow.gdshaderinc")
	assert_string_contains(code, "return sqrt(1.0 - t * t * (3.0 - 2.0 * t));")
	assert_string_contains(code, "const float GROW_SETTLE = %.1f;" % ScatterArrival.SETTLE_MARK)
	# shrink_out marks a settle's node while the give-way holds the plants, and only then.
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	for held: bool in [true, false]:
		var node := MultiMeshInstance3D.new()
		node.multimesh = mm
		_map.add_child(node)
		var was := ScatterArrival.settling
		ScatterArrival.settling = held
		var tween := node.create_tween()
		ScatterArrival.shrink_out(tween, node, true, [Transform3D()], Vector3.ZERO, 0.0, 1.0)
		ScatterArrival.settling = was
		var clock: Vector2 = node.get_instance_shader_parameter(ScatterArrival.CLOCK_UNIFORM)
		if held:
			var want := -(ScatterArrival.SETTLE_SHRINK_SECONDS + ScatterArrival.SETTLE_MARK)
			assert_almost_eq(clock.y, want, 1e-4, "a settle's shrink")
		else:
			assert_almost_eq(clock.y, -ScatterArrival.LIFE_SHRINK_SECONDS, 1e-4, "a brush's")
		tween.kill()


## Card water-ring-recede: a settle's dropped band recedes from the water outward. Over a fixture
## edge (the bed weight 1 below z 0, easing to 0 over 0.4 m), tufts further from the water wait
## longer, nearest first, the reach found within a quarter metre and the waits spread over the
## stagger; shrink_out hands the shader the stagger's wave and a span that covers it; the shader
## mirrors the march and its constants, and the grass marks sink into their own roots.
func test_a_settle_recedes_from_the_water_outward() -> void:
	var bed_at := func(p: Vector2) -> float: return clampf(1.0 - p.y / 0.4, 0.0, 1.0)
	var crossing := 0.7 * 0.4  # bed weight SETTLE_REACH_BED 0.3 at z 0.28
	var last := -1.0
	var waits := PackedFloat32Array()
	for z: float in [0.1, 0.6, 1.3, 2.1, 2.9, 3.6, 6.0]:
		var reach := ScatterArrival.water_reach(Vector2(1.7, z), bed_at)
		var want := maxf(z - crossing, 0.0)
		if z < 3.6:
			assert_almost_eq(reach, want, 0.25, "reach from z %.1f" % z)
		var wait := ScatterArrival.settle_delay(reach)
		assert_true(wait >= last, "z %.1f waits no less than the one nearer the water" % z)
		last = wait
		waits.append(wait)
	assert_almost_eq(waits[0], 0.0, 1e-6, "the tuft on the water's edge goes first")
	assert_almost_eq(waits[waits.size() - 1], ScatterArrival.SETTLE_STAGGER_SECONDS, 1e-6, "the last")
	assert_between(ScatterArrival.SETTLE_STAGGER_SECONDS, 0.3, 0.4, "the edge sweeps over 0.3-0.4 s")
	assert_gt(waits[3] - waits[1], 0.1, "1.5 m further back waits at least 0.1 s longer")
	# shrink_out: the stagger's wave and a span that covers the longest wait.
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	var node := MultiMeshInstance3D.new()
	node.multimesh = mm
	_map.add_child(node)
	var was := ScatterArrival.settling
	ScatterArrival.settling = true
	var tween := node.create_tween()
	ScatterArrival.shrink_out(tween, node, true, [Transform3D()], Vector3(40, 0, 40), 0.0, 1.0)
	ScatterArrival.settling = was
	var wave: Vector4 = node.get_instance_shader_parameter(ScatterArrival.WAVE_UNIFORM)
	assert_eq(wave, ScatterArrival.settle_wave(), "a settle's wave is the stagger's")
	tween.kill()
	var span := ScatterArrival.SETTLE_SHRINK_SECONDS + ScatterArrival.SETTLE_STAGGER_SECONDS
	# Card release-rock-wet lengthened each instance's ease to 0.55 s (no tuft goes in a few
	# frames); the stagger still ends the whole settle within a second.
	assert_lt(span, 1.0, "the settle ends within a second")
	var code := _expanded("res://shaders/wind_foliage_grow.gdshaderinc")
	var step := ScatterArrival.SETTLE_REACH_STEP
	assert_string_contains(code, "const float GROW_REACH_STEP = %.1f;" % step)
	var steps := ScatterArrival.SETTLE_REACH_STEPS
	assert_string_contains(code, "const int GROW_REACH_STEPS = %d;" % steps)
	var bed := ScatterArrival.SETTLE_REACH_BED
	assert_string_contains(code, "const float GROW_REACH_BED = %.1f;" % bed)
	assert_string_contains(code, "min(grow_water_reach(origin) * grow_wave.z, grow_wave.w)")
	var mark := _expanded("res://painter/shaders/painter_grass_mark.gdshader")
	assert_string_contains(mark, "w = mix(sink, w, kept);")


func test_rocks_drop_and_rebound() -> void:
	assert_almost_eq(ScatterArrival.drop_height(0.0, 1.0), 1.0, 1e-6, "starts at its drop")
	var fall := 1.0 - ScatterArrival.ROCK_SETTLE
	assert_almost_eq(ScatterArrival.drop_height(fall, 1.0), 0.0, 1e-6, "lands")
	var rebound := ScatterArrival.drop_height(fall + ScatterArrival.ROCK_SETTLE * 0.5, 1.0)
	assert_almost_eq(rebound, ScatterArrival.ROCK_REBOUND, 1e-6, "bounces up a little")
	assert_almost_eq(ScatterArrival.drop_height(1.0, 1.0), 0.0, 1e-6, "and settles")
	assert_eq(ScatterArrival.drop_of(0.1), ScatterArrival.ROCK_DROP_MIN_M)
	assert_eq(ScatterArrival.drop_of(10.0), ScatterArrival.ROCK_DROP_MAX_M)
	assert_almost_eq(ScatterArrival.drop_of(1.0), 0.6, 1e-6)


func test_the_ripple_grows_with_distance_and_is_capped() -> void:
	assert_eq(ScatterArrival.ripple_delay(0.0), 0.0)
	assert_almost_eq(ScatterArrival.ripple_delay(2.0), 0.12, 1e-6)
	assert_eq(ScatterArrival.ripple_delay(100.0), ScatterArrival.RIPPLE_MAX_SECONDS)


func test_a_dab_carries_its_centre() -> void:
	var regen := _regen()
	regen.request_region(Rect2(2.0, 2.0, 1.0, 1.0), true, 0)
	var centres := _centres(regen, 0)
	assert_eq(centres.get(Vector2i(0, 0)), Vector2(2.5, 2.5))


func test_a_stroke_carries_the_nearest_point_of_its_path() -> void:
	var regen := _regen()
	for i in 13:  # along z = 5 from x = 1 to x = 37, one dab every 3 m
		regen.request_region(Rect2(0.5 + 3.0 * i, 4.5, 1.0, 1.0), true, i * 10)
	regen.request_region(Rect2(0.0, 0.0, 40.0, 10.0), false, 200)  # a revert: noted, not nearer
	var centres := _centres(regen, 1000)
	assert_eq(centres.get(Vector2i(0, 0)), Vector2(4.0, 5.0), "nearest (5, 5) of cell (0, 0)")
	assert_eq(centres.get(Vector2i(2, 0)), Vector2(25.0, 5.0), "the dab through (25, 5)")


func test_accepted_cells_forget_their_centre() -> void:
	var regen := _regen()
	regen.request_region(Rect2(2.0, 2.0, 1.0, 1.0))
	regen.accept(regen.take_job(1))
	regen.request_region(Rect2(7.0, 7.0, 1.0, 1.0))
	assert_eq(_centres(regen, 0).get(Vector2i(0, 0)), Vector2(7.5, 7.5), "the new edit's own")


func test_a_row_kept_across_landings_does_not_restart() -> void:
	var scatter := AuthoredScatter.create()
	scatter.budget = BIG_BUDGET
	_map.add_child(scatter)
	var cell := Vector2i.ZERO
	var first := _oaks([Vector2(2.0, 2.0), Vector2(8.0, 8.0)])
	scatter.rebuild_cells({cell: {OAK: first}}, true, {cell: Vector2(2.0, 2.0)})
	var entry: Dictionary = (scatter.get("_growing") as Dictionary)[cell][OAK][0]
	var node: MultiMeshInstance3D = entry.node
	var tween: Tween = entry.tween
	tween.custom_step(0.2)
	var wave: Vector4 = node.get_instance_shader_parameter(ScatterArrival.WAVE_UNIFORM)
	assert_eq(Vector2(wave.x, wave.y), Vector2(2.0, 2.0), "ripples from the landing's centre")
	var later := first + _oaks([Vector2(5.0, 5.0)])
	scatter.rebuild_cells({cell: {OAK: later}}, true, {cell: Vector2(9.0, 9.0)})

	var nodes := scatter.get_growing_nodes(cell, OAK)
	assert_eq(nodes.size(), 2, "the new row grows in its own node")
	assert_same(nodes[0], node, "the kept rows keep their node")
	assert_same(entry.tween, tween, "and their tween")
	assert_almost_eq(tween.get_total_elapsed_time(), 0.2, 1e-4, "which carries on")
	var clock: Vector2 = node.get_instance_shader_parameter(ScatterArrival.CLOCK_UNIFORM)
	assert_almost_eq(clock.x, 0.2, 1e-4, "the clock is not set back")
	wave = node.get_instance_shader_parameter(ScatterArrival.WAVE_UNIFORM)
	assert_eq(Vector2(wave.x, wave.y), Vector2(2.0, 2.0), "nor the centre moved")
	var fresh: Vector4 = nodes[1].get_instance_shader_parameter(ScatterArrival.WAVE_UNIFORM)
	assert_eq(Vector2(fresh.x, fresh.y), Vector2(9.0, 9.0), "the new row ripples from its own")


func test_a_row_leaving_mid_arrival_leaves_from_its_size() -> void:
	var tween := create_tween()
	tween.tween_interval(5.0)
	tween.custom_step(0.21)
	var entry := {"arrival": {"delay": 0.0, "at": Vector3.ZERO}, "tween": tween}
	var near := Transform3D(Basis(), Vector3.ZERO)
	var far := Transform3D(Basis(), Vector3(10.0, 0.0, 0.0))  # its ripple (0.35 s) not over
	var shown := ScatterArrival.as_shown(entry, _map, [near, far], true, 1.0)
	assert_eq(shown.size(), 1, "one not yet shown is left out")
	var grown := ScatterArrival.back_out(0.21 / ScatterArrival.LIFE_GROW_SECONDS)
	assert_almost_eq(shown[0].basis.x.x, grown, 1e-4, "the size it reached")
	var rock := ScatterArrival.as_shown(entry, _map, [near], false, 1.0)
	var t := 0.21 / ScatterArrival.ROCK_DROP_SECONDS
	var height := ScatterArrival.drop_height(t, 0.6)
	assert_almost_eq(rock[0].origin.y, height, 1e-4, "a rock where its drop is")
	assert_almost_eq(rock[0].basis.x.x, ScatterArrival.rock_size(t), 1e-4, "at the size it grew to")
	tween.kill()


# Card release-rock-wet: everything a released stroke changes settles over at least half a
# second, and a rock grows from a speck while it drops rather than showing whole in one frame.
func test_arrivals_and_leaves_take_at_least_half_a_second() -> void:
	for seconds: float in [
		ScatterArrival.LIFE_GROW_SECONDS,
		ScatterArrival.LIFE_SHRINK_SECONDS,
		ScatterArrival.SETTLE_SHRINK_SECONDS,
		ScatterArrival.ROCK_DROP_SECONDS,
		ScatterArrival.ROCK_SINK_SECONDS,
	]:
		assert_gte(seconds, 0.5)
	assert_eq(ScatterArrival.rock_size(0.0), 0.0, "a rock starts as nothing")
	assert_eq(ScatterArrival.rock_size(ScatterArrival.ROCK_GROW_SHARE), 1.0, "and is whole")
	var step := 1.0 / (70.0 * ScatterArrival.ROCK_DROP_SECONDS)  # one frame at 70 fps
	var most := 0.0
	var t := 0.0
	while t < 1.0:
		most = maxf(most, ScatterArrival.rock_size(t + step) - ScatterArrival.rock_size(t))
		t += step
	assert_lt(most, 0.1, "no frame carries a tenth of its growth")


func test_every_real_wind_variant_reads_the_arrival_uniforms() -> void:
	for path: String in REAL_VARIANTS:
		var code := _expanded(path)
		assert_string_contains(code, "instance uniform vec4 grow_wave", false)
		assert_string_contains(code, "instance uniform vec2 grow_clock", false)
		# The debug variants scale by grow_scale (the arrival with the per-origin water collapse),
		# directly or through one local; the shaded ones (wind_foliage_main) by the arrival's
		# factor at the plant's origin times the live water's give per vertex (probe
		# water-giveway), through one local they also scale their rest position by (rest_view,
		# treewind). Either way the arrival scales the swayed vertex.
		var scales := code.contains("VERTEX *= grown;")
		var direct := code.contains("VERTEX *= grow_scale(MODEL_MATRIX[3].xyz);")
		var shared := scales and code.contains("float grown = grow_scale(MODEL_MATRIX[3].xyz);")
		var given := (
			scales
			and code.contains("float grown = grow_arrival(MODEL_MATRIX[3].xyz)")
			and code.contains("* live_water_give((MODEL_MATRIX * vec4(rest, 1.0)).xyz)")
		)
		assert_true(direct or shared or given, "%s scales the swayed vertex by the arrival" % path)


func test_the_burn_variant_gains_nothing() -> void:
	var code := _expanded(BURN)
	for uniform_name in ["grow_wave", "grow_clock", "grow_scale"]:
		assert_false(
			code.contains(uniform_name), "the burn shader and its includes never read " + uniform_name
		)
	assert_string_contains(code, "VERTEX *= grow;", false)
