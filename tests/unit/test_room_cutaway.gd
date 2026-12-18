extends GutTest

## RoomCutaway and RoomView's cutaway (docs/systems/rooms.md "The look"): which sides stand whole
## for a plan and a view, what a run is drawn from (a stub, a whole wall and a ghost), the sides'
## states the wall shaders read and their fade, the stub's one source, and what the view leaves
## alone (the light's occluders, picking, shadows, the plan view, a map without rooms).

## A view at the home pitch's elevation (30 degrees) looking along `dir` on the ground.
const TAN_30 := 0.57735


func _view(dir: Vector2) -> Vector3:
	var d := dir.normalized()
	return Vector3(d.x, d.y, 1.0 / TAN_30)


func _plan(rooms: Array[Rect2], corridors: Array = []) -> RoomPlan:
	var p := RoomPlan.new()
	p.base_y = 0.0
	for i in rooms.size():
		p.rooms.append(RoomPlan.rect_room(i + 1, rooms[i]))
	for i in corridors.size():
		p.corridors.append(RoomPlan.corridor(10 + i, corridors[i][0], corridors[i][1]))
	return p


## {side midpoint: whole} for every side of every run of `p` seen along `v`.
func _sides(p: RoomPlan, v: Vector3) -> Dictionary:
	var d := p.derive()
	var cut := RoomCutaway.new(d["holes"])
	var out := {}
	for run: Dictionary in d["runs"]:
		var pts: PackedVector2Array = run["points"]
		var whole := cut.whole_sides(run, v, 3.0)
		for k in whole.size():
			var mid := (pts[k] + pts[(k + 1) % pts.size()]) * 0.5
			out[mid.snapped(Vector2(0.5, 0.5))] = whole[k] == 1
	return out


func test_a_single_room_cuts_the_walls_toward_the_camera_at_every_yaw() -> void:
	var p := _plan([Rect2(0, 0, 8, 7)])
	var north := Vector2(4, 0)
	var south := Vector2(4, 7)
	var west := Vector2(0, 3.5)
	var east := Vector2(8, 3.5)
	# Looking along +z the camera stands at -z: the z = 0 wall is near, the sides edge-on.
	var cases := [
		[Vector2(0, 1), [north, west, east], [south]],
		[Vector2(0, -1), [south, west, east], [north]],
		[Vector2(1, 0), [west, north, south], [east]],
		[Vector2(-1, 0), [east, north, south], [west]],
	]
	for c: Array in cases:
		var s := _sides(p, _view(c[0]))
		for m: Vector2 in c[1]:
			assert_false(s[m], "looking %s the side at %s is a stub" % [c[0], m])
		for m: Vector2 in c[2]:
			assert_true(s[m], "looking %s the side at %s stands whole" % [c[0], m])


func test_a_diagonal_view_cuts_both_near_sides() -> void:
	var s := _sides(_plan([Rect2(0, 0, 8, 7)]), _view(Vector2(1, 1)))
	assert_false(s[Vector2(4, 0)], "near")
	assert_false(s[Vector2(0, 3.5)], "near")
	assert_true(s[Vector2(4, 7)], "far")
	assert_true(s[Vector2(8, 3.5)], "far")


func test_the_wall_between_two_rooms_is_a_stub_from_both_sides() -> void:
	var p := _plan([Rect2(0, 0, 8, 7), Rect2(0, 8, 8, 7)])
	var s := _sides(p, _view(Vector2(0, 1)))
	assert_false(s[Vector2(4, 7)], "the near room's far wall hides the far room's floor")
	assert_false(s[Vector2(4, 8)], "the far room's near wall")
	assert_true(s[Vector2(4, 15)], "the far room's far wall stands whole")
	s = _sides(p, _view(Vector2(0, -1)))
	assert_false(s[Vector2(4, 8)], "turned round, the far room's far wall hides the near room")
	assert_true(s[Vector2(4, 0)], "and the near room's far wall stands")


func test_a_corridor_wall_with_a_room_behind_it_is_a_stub() -> void:
	var corr := [PackedVector2Array([Vector2(-1, -2.5), Vector2(9, -2.5)]), 2.0]
	var p := _plan([Rect2(0, 0, 8, 7)], [corr])
	var s := _sides(p, _view(Vector2(0, 1)))
	assert_false(s[Vector2(4, -1.5)], "the corridor's side toward the room hides the room")
	assert_false(s[Vector2(4, -3.5)], "the corridor's near side")
	assert_false(s[Vector2(4, 0)], "the room's near wall")
	assert_true(s[Vector2(4, 7)], "the room's far wall")
	s = _sides(p, _view(Vector2(0, -1)))
	assert_false(s[Vector2(4, 0)], "the room's wall with the corridor behind it")
	assert_true(s[Vector2(4, -3.5)], "the corridor's far side stands whole")


func test_straight_down_every_side_stands_whole() -> void:
	assert_eq(RoomCutaway.view_of(Vector3.DOWN), Vector3.ZERO)
	var s := _sides(_plan([Rect2(0, 0, 8, 7), Rect2(0, 8, 8, 7)]), Vector3.ZERO)
	for m: Vector2 in s:
		assert_true(s[m], "the side at %s" % m)
	var v := RoomCutaway.view_of(Vector3(0, -0.5, 0.866))
	assert_almost_eq(v.z, 1.732, 0.01, "a 30 degree elevation hides 1.73 m per meter of height")


func _view_node(p: RoomPlan) -> RoomView:
	var doc := MapDocument.create_flat(Vector2i(40, 40), "grass", "v", 9)
	doc.rooms = p
	var view := RoomView.create(doc)
	add_child_autofree(view)
	# The test drives the view by hand: no camera, no frames.
	view.set_process(false)
	view.rebuild()
	return view


## Each run's mesh instances: {"stub", "whole", "ghost"} -> MeshInstance3D.
func _parts(view: RoomView, ri: int) -> Dictionary:
	return {
		"stub": view.get_node("Walls/%d_stub" % ri),
		"whole": view.get_node("Walls/%d_whole" % ri),
		"ghost": view.get_node("Ghosts/%d_ghost" % ri),
	}


## The share each side stands as the wall shaders read it (the sides texture's second row).
func _texture_states(view: RoomView) -> Array[PackedFloat32Array]:
	var out: Array[PackedFloat32Array] = []
	for ri in view.runs.size():
		var row := PackedFloat32Array()
		for k in (view.standing()[ri]).size():
			row.append(view._sides_img.get_pixel(k, ri * 2 + 1).r)
		out.append(row)
	return out


func test_the_stub_has_one_source() -> void:
	var view := _view_node(_plan([Rect2(0, 0, 8, 7)]))
	assert_almost_eq(view.cut().y, RoomLook.STUB_M, 1e-6, "the ink cap stands at the stub")
	var parts := _parts(view, 0)
	var stub := parts["stub"] as MeshInstance3D
	var whole := parts["whole"] as MeshInstance3D
	assert_almost_eq(stub.mesh.get_aabb().end.y, RoomLook.STUB_M, 0.1, "the stub mesh at STUB_M")
	assert_almost_eq(whole.mesh.get_aabb().end.y, 3.0, 0.1, "the whole mesh at the ceiling")
	assert_almost_eq(
		float(stub.get_instance_shader_parameter(&"cut_y")), RoomLook.STUB_M, 1e-4, "the ghost's foot"
	)


func test_a_run_draws_its_stub_its_whole_wall_and_a_ghost_that_nothing_reads() -> void:
	var view := _view_node(_plan([Rect2(0, 0, 8, 7)]))
	var parts := _parts(view, 0)
	assert_eq(int((parts["stub"] as MeshInstance3D).get_instance_shader_parameter(&"part")), 0)
	assert_eq(int((parts["whole"] as MeshInstance3D).get_instance_shader_parameter(&"part")), 1)
	var ghost := parts["ghost"] as MeshInstance3D
	assert_eq(ghost.mesh, (parts["whole"] as MeshInstance3D).mesh, "the ghost is the whole mesh")
	assert_eq(ghost.cast_shadow, GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "it casts no shadow")
	var mat := ghost.get_surface_override_material(0) as ShaderMaterial
	assert_eq(mat.shader.resource_path, RoomView.GHOST_DEPTH_SHADER, "a depth pass first")
	var colour := mat.next_pass as ShaderMaterial
	assert_eq(colour.shader.resource_path, RoomView.GHOST_SHADER, "then its colour")
	assert_string_contains(colour.shader.code, "blend_mix", "blended over what is behind it")
	assert_gt(ghost.sorting_offset, 0.0, "drawn after the other see-through things")
	assert_almost_eq(
		float(mat.get_shader_parameter("corner_m")), RoomCutaway.CORNER_M, 1e-6, "one corner rule"
	)
	assert_eq(
		view.find_children("*", "CollisionObject3D", true, false).size(), 0, "nothing to pick or hit"
	)


func test_the_ghost_is_one_faint_glass_look_with_no_selector() -> void:
	var view := _view_node(_plan([Rect2(0, 0, 8, 7)]))
	var ghost := _parts(view, 0)["ghost"] as MeshInstance3D
	var colour := (ghost.get_surface_override_material(0) as ShaderMaterial).next_pass
	var code := (colour as ShaderMaterial).shader.code
	assert_string_contains(code, "const float GHOST_ALPHA = 0.10;", "the whole wall at 10%")
	var names := (colour as ShaderMaterial).shader.get_shader_uniform_list().map(
		func(u: Dictionary) -> String: return String(u["name"])
	)
	assert_gt(names.size(), 0, "the uniform list was read")
	for uname: String in names:
		assert_false(uname.contains("look"), "no uniform selects a look: %s" % uname)
		assert_false(uname.contains("strength"), "no uniform sets a strength: %s" % uname)
	assert_false("ghost_strength" in view, "RoomView has no strength to set")
	assert_false("fade_s" in view, "nor a fade length to set")
	assert_eq(RoomView.FADE_S, 0.2, "one fade, 0.2 s")


func test_a_turn_fades_the_sides_in_place_and_leaves_the_occluders() -> void:
	var view := _view_node(_plan([Rect2(0, 0, 8, 7), Rect2(0, 8, 8, 7)]))
	var occ := view.occluders.duplicate()
	var before := _parts(view, 0)
	assert_eq(view.look_from(Vector3.ZERO), 0, "the test has no camera: it starts straight down")
	assert_eq(_texture_states(view), view.standing(), "the shaders read the sides as they stand")
	var changed := view.look_from(_view(Vector2(0, 1)))
	assert_gt(changed, 0, "the near sides start their fade")
	assert_true(view.is_fading(), "they fade, they do not pop")
	view._clock += RoomView.FADE_S * 0.5
	view._advance()
	var mid := view.standing()
	assert_true(mid.any(func(row: PackedFloat32Array) -> bool: return Array(row).any(
		func(s: float) -> bool: return s > 0.05 and s < 0.95)), "half way, a side stands between")
	assert_eq(_texture_states(view), mid, "the shaders read the fade")
	view._clock += RoomView.FADE_S
	view._advance()
	assert_false(view.is_fading(), "the fade ends")
	assert_eq(_texture_states(view), view.standing())
	var after := _parts(view, 0)
	for k: String in before:
		assert_same(after[k], before[k], "the %s is the same instance: nothing is rebuilt" % k)
	var stubs := 0
	for row in view.standing():
		for share in row:
			stubs += 1 if share == 0.0 else 0
	# The near room's two walls across the view, the far room's near wall, and four edge-on sides.
	assert_eq(stubs, 7, "the cut sides")
	assert_eq(view.occluders, occ, "the light's occluders are the plan's, whatever the view")


func test_a_side_fades_over_fade_s() -> void:
	var view := _view_node(_plan([Rect2(0, 0, 8, 7)]))
	view.look_from(Vector3.ZERO)
	view._clock += 1.0
	view._advance()
	view.look_from(_view(Vector2(0, 1)))
	view._clock += RoomView.FADE_S - 0.02
	view._advance()
	assert_true(view.is_fading(), "still fading just before FADE_S")
	view._clock += 0.02 + 1.0e-3
	view._advance()
	assert_false(view.is_fading(), "settled after FADE_S")


## The test dungeon of the cutaway's render jobs: two joined rooms, a tavern, a third room and two
## corridors, one with bends.
func _dungeon() -> RoomPlan:
	var rooms: Array[Rect2] = [
		Rect2(-14, -8, 10, 9), Rect2(-10, -1, 7, 6), Rect2(4, -8, 8, 6), Rect2(6, 2, 6, 7)
	]
	var corridors := [
		[PackedVector2Array([Vector2(-5, -5), Vector2(5, -5)]), 2.6],
		[PackedVector2Array([Vector2(-4, 3), Vector2(1, 3), Vector2(1, 6.5), Vector2(7, 6.5)]), 2.4],
	]
	return _plan(rooms, corridors)


func test_the_drawn_walls_and_the_aimed_walls_agree() -> void:
	var plans: Array[RoomPlan] = [
		_dungeon(),
		_plan([Rect2(0, 0, 8, 7), Rect2(0, 8, 8, 7)]),
		_plan([Rect2(0, 0, 8, 7)], [[PackedVector2Array([Vector2(-1, -2.5), Vector2(9, -2.5)]), 2.0]]),
	]
	var corners := 0
	for p in plans:
		var view := _view_node(p)
		var aim := LightFloor.from(p, null)
		for i in 8:
			var a := TAU * (i + 0.5) / 8.0
			var v := _view(Vector2(cos(a), sin(a)))
			view.look_from(v)
			view._clock += 1.0
			view._advance()
			aim._stand_sides(v)
			var mismatch := 0
			var aimed: Array[PackedVector2Array] = []
			for ri in view.runs.size():
				var run := view.runs[ri]
				var pts: PackedVector2Array = run["points"]
				var answer := aim._cutaway.whole_sides(run, v, view._whole_h(run))
				# Per run: where runs meet, one run's whole end lies on another run's line.
				var spans := RoomCutaway.whole_spans(run, answer)
				aimed.append_array(spans)
				var shares := PackedFloat32Array()
				for k in answer.size():
					var ends := view._sides_img.get_pixel(k, ri * 2)
					var b := pts[(k + 1) % pts.size()]
					assert_almost_eq(Vector2(ends.r, ends.g), pts[k], Vector2.ONE * 1e-4, "side ends")
					assert_almost_eq(Vector2(ends.b, ends.a), b, Vector2.ONE * 1e-4, "side ends")
					shares.append(view._sides_img.get_pixel(k, ri * 2 + 1).r)
					assert_eq(shares[k], float(answer[k]), "the drawn side is RoomCutaway's answer")
				for k in answer.size():
					var s := pts[k]
					var e := pts[(k + 1) % pts.size()]
					var n := ceili(s.distance_to(e) / 0.1)
					for j in range(1, n):
						var q := s.lerp(e, float(j) / n)
						var drawn := RoomCutaway.share_at(run, shares, q) >= 0.999
						if drawn and answer[k] == 0:
							corners += 1
						if drawn != _on_spans(spans, q):
							mismatch += 1
			assert_eq(mismatch, 0, "drawn and aimed agree along every side, view %s" % v)
			assert_eq(aim._whole, aimed, "the hand aims at those spans")
	gut.p("points a whole side's corner owns on a cut side: %d" % corners)
	assert_gt(corners, 0, "the test meets whole corners on cut sides")


func _on_spans(spans: Array[PackedVector2Array], q: Vector2) -> bool:
	for s in spans:
		if Geometry2D.get_closest_point_to_segment(q, s[0], s[1]).distance_to(q) < 1e-3:
			return true
	return false


func test_a_map_without_rooms_has_the_cut_off() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	var view := RoomView.create(doc)
	add_child_autofree(view)
	view.rebuild()
	assert_eq(view.cut(), Vector4.ZERO, "the room cut published is off")
	assert_eq(view.get_node("Walls").get_child_count(), 0)
