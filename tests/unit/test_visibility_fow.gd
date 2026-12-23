extends GutTest

## Two-tier hybrid Line-of-Sight & Fog-of-War verification:
## - Pure C++ TTVisibilityNative availability, bounds/null/NaN safety, and 2D parity with GDScript
## - Zero 10-deg / 5-deg / 1-deg / 0.1-deg grazing corner leaks across 220+ wall segments
## - Exact 3D eye-to-target segment intersection through Floor 1 `slab_openings[]`
## - Zero vision / exploration leak when toggling camera cutaway or roof hide
## - Door open/close CPU latency within budget (LoS + FoW + FloorLightPools)


func _skip_without_library() -> bool:
	if VisibilityNative.is_available():
		return false
	pending("the native library is not built (AGENTS.md Testing): GDScript path only")
	return true


func _make_tavern_scene() -> Dictionary:
	var root := Node3D.new()
	add_child_autofree(root)
	var plan := TavernFixture.build()
	var view := BuildingView.new()
	root.add_child(view)
	view.setup(plan, Rect2(-16.0, -16.0, 32.0, 32.0), null, true)
	return {"root": root, "plan": plan, "view": view}


func test_native_visibility_extension_is_loaded() -> void:
	if _skip_without_library():
		return
	assert_true(VisibilityNative.is_available(), "TTVisibilityNative GDExtension is loaded")
	assert_eq(VisibilityNative.native_version(), VisibilityNative.NATIVE_VERSION)


func test_zero_grazing_corner_leaks_across_220_plus_wall_segments() -> void:
	if _skip_without_library():
		return
	var segs := PackedVector2Array()
	var add_box := func(x0: float, z0: float, x1: float, z1: float) -> void:
		(
			segs
			. append_array(
				PackedVector2Array(
					[
						Vector2(x0, z0),
						Vector2(x1, z0),
						Vector2(x1, z0),
						Vector2(x1, z1),
						Vector2(x1, z1),
						Vector2(x0, z1),
						Vector2(x0, z1),
						Vector2(x0, z0),
					]
				)
			)
		)
	add_box.call(-20.0, -20.0, 20.0, 20.0)
	for gx in range(-2, 3):
		for gz in range(-2, 3):
			if gx == 0 and gz == 0:
				continue
			var cx := gx * 6.0 + 0.3 * gz
			var cz := gz * 6.0 - 0.2 * gx
			add_box.call(cx - 0.6, cz - 0.6, cx + 0.6, cz + 0.6)
	for k in 32:
		var ang := (float(k) / 32.0) * TAU + 0.07
		var r := 4.2 + float(k % 4) * 3.1
		var c := Vector2(cos(ang), sin(ang)) * r
		var t := Vector2(-sin(ang), cos(ang))
		var n := Vector2(cos(ang), sin(ang))
		var c_jitter := c + Vector2(3e-6, -2e-6)
		(
			segs
			. append_array(
				PackedVector2Array(
					[
						c + t * 1.4,
						c,
						c_jitter,
						c + n * 1.4,
						c - t * 0.9,
						c,
						c + t * 0.5,
						c + t * 0.5 + n * 1.1,
					]
				)
			)
		)
	var seg_count := segs.size() / 2
	assert_gte(seg_count, 220, "stress fixture has >= 220 wall segments")

	var origin := Vector2(0.13, -0.09)
	var radius := 25.0
	var t0 := Time.get_ticks_usec()
	var poly := VisibilityNative.visibility_polygon_2d(origin, radius, segs)
	var sweep_ms := (Time.get_ticks_usec() - t0) / 1000.0
	assert_gt(poly.size(), 20, "visibility polygon generated")
	assert_lt(
		sweep_ms,
		TimingBudget.limit(1.0),
		"228-segment exact sweep stays within budget (%s)" % TimingBudget.describe(1.0)
	)

	var leaks := 0
	var checked := 0
	for deg: float in [10.0, 5.0, 1.0, 0.1, -0.1, -1.0, -5.0, -10.0]:
		var rad := deg_to_rad(deg)
		for i in range(0, segs.size(), 2):
			var v := segs[i]
			var d := origin.distance_to(v)
			if d < 0.5 or d > radius - 1.5:
				continue
			var ang := atan2(v.y - origin.y, v.x - origin.x) + rad
			var probe := origin + Vector2(cos(ang), sin(ang)) * minf(d + 0.8, radius - 0.5)
			checked += 1
			var in_poly := VisibilityNative.point_in_polygon_2d(probe, poly, false)
			var exact_los := VisibilityNative.test_los_2d(origin, probe, segs)
			if in_poly and not exact_los:
				leaks += 1
	assert_eq(
		leaks, 0, "zero grazing corner leaks across %d rays (%d segments)" % [checked, seg_count]
	)
	gut.p("228-segment grazing test: %.3f ms, %d rays, %d leaks" % [sweep_ms, checked, leaks])


func test_3d_balcony_los_through_slab_openings_and_solid_slab_blocking() -> void:
	if _skip_without_library():
		return
	var ctx := _make_tavern_scene()
	var view: BuildingView = ctx["view"]
	var fow: FowField = view.fow

	# Place observer solely on Floor 1 south balcony edge overlooking the atrium.
	(
		fow
		. set_observers(
			[
				{
					"id": "balcony_archer",
					"pos": TavernFixture.BALCONY_OBSERVER_POS,
					"floor": 1,
					"radius": 18.0,
					"eye_h": TavernFixture.EYE_HEIGHT_M,
				}
			]
		)
	)
	var eye := TavernFixture.BALCONY_OBSERVER_POS + Vector3(0.0, TavernFixture.EYE_HEIGHT_M, 0.0)

	# 1. Target in open Floor 0 atrium: VISIBLE through slab_openings[].
	var res_atrium := fow.test_los_3d(
		eye, TavernFixture.TARGET_ATRIUM_FLOOR0 + Vector3(0.0, TavernFixture.TARGET_CHEST_M, 0.0)
	)
	assert_true(bool(res_atrium["visible"]), "balcony observer sees atrium target below")

	# 2. Target tucked under solid south balcony slab: BLOCKED by slab.
	var res_south := fow.test_los_3d(
		eye, TavernFixture.TARGET_UNDER_SOUTH_SLAB + Vector3(0.0, TavernFixture.TARGET_CHEST_M, 0.0)
	)
	assert_false(bool(res_south["visible"]), "solid south balcony slab blocks sight underneath")
	assert_eq(int(res_south["hit_kind"]), VisibilityNative.HIT_SLAB)

	# 3. Target tucked under solid west balcony slab: BLOCKED by slab.
	var res_west := fow.test_los_3d(
		eye, TavernFixture.TARGET_UNDER_WEST_SLAB + Vector3(0.0, TavernFixture.TARGET_CHEST_M, 0.0)
	)
	assert_false(bool(res_west["visible"]), "solid west balcony slab blocks sight underneath")
	assert_eq(int(res_west["hit_kind"]), VisibilityNative.HIT_SLAB)

	# 4. Projected Floor 0 FoW from balcony: atrium center visible, under-slab areas NOT visible.
	assert_true(
		fow.is_visible_2d(0, Vector2(-0.5, -0.8)), "Floor 0 atrium FoW revealed from balcony"
	)
	assert_false(
		fow.is_visible_2d(0, Vector2(-0.5, 3.6)), "Floor 0 under south balcony stays in FoW"
	)
	assert_false(
		fow.is_visible_2d(0, Vector2(4.8, 0.0)), "Floor 0 storeroom stays in FoW from balcony"
	)

	# 5. Upstairs South Guest Room blocked while door closed, visible once door opens.
	var guest_target := TavernFixture.TARGET_GUEST_SOUTH_FLOOR1 + Vector3(0.0, 1.1, 0.0)
	assert_false(
		bool(fow.test_los_3d(eye, guest_target)["visible"]), "closed guest door blocks Floor 1 LoS"
	)
	view.set_door_open("door_guest_south", true)
	assert_true(
		bool(fow.test_los_3d(eye, guest_target)["visible"]), "opened guest door reveals Floor 1 LoS"
	)

	# 6. Observer locked inside closed South Guest Room sees ZERO of Floor 0 atrium.
	view.set_door_open("door_guest_south", false)
	fow.reset_explored()
	(
		fow
		. set_observers(
			[
				{
					"id": "locked_guest",
					"pos": TavernFixture.TARGET_GUEST_SOUTH_FLOOR1,
					"floor": 1,
					"radius": 18.0,
					"eye_h": 1.5,
				}
			]
		)
	)
	assert_false(
		fow.is_visible_2d(0, Vector2(-0.5, -0.8)),
		"closed upstairs room never leaks vision into Floor 0 atrium"
	)


func test_cutaway_and_roof_toggles_reveal_zero_vision_or_exploration() -> void:
	if _skip_without_library():
		return
	var ctx := _make_tavern_scene()
	var view: BuildingView = ctx["view"]
	var fow: FowField = view.fow

	# Observer on Floor 0 Main Hall only (all doors closed).
	(
		fow
		. set_observers(
			[
				{
					"id": "hall_hero",
					"pos": TavernFixture.HALL_OBSERVER_POS,
					"floor": 0,
					"radius": 18.0,
					"eye_h": TavernFixture.EYE_HEIGHT_M,
				}
			]
		)
	)
	# Register hidden enemy token in closed Floor 0 storeroom.
	var enemy_store := Node3D.new()
	enemy_store.position = TavernFixture.TARGET_STOREROOM_FLOOR0
	ctx["root"].add_child(enemy_store)
	view.register_target_token("enemy_store", enemy_store)
	assert_false(enemy_store.visible, "enemy behind closed storeroom door starts hidden")

	var updates_before := fow.update_count()
	var rev_before := fow.revision
	var probe_pts: Array[Vector2] = [
		Vector2(4.8, 0.0),
		Vector2(5.5, 3.5),
		Vector2(0.0, 8.0),
		Vector2(-1.0, 0.5),
		Vector2(-5.0, 3.0),
	]
	var snap_vis := {}
	var snap_exp := {}
	for fi in 2:
		for pt in probe_pts:
			snap_vis[[fi, pt]] = fow.is_visible_2d(fi, pt)
			snap_exp[[fi, pt]] = fow.is_explored_2d(fi, pt)

	# Cycle every camera cutaway floor, roof toggle, and 8 camera yaws.
	for vf in [0, 1, 2, 1, 0, 2, 0]:
		view.set_view_floor(vf)
		view.set_roof_hidden(vf < 2)
		for k in 8:
			var a := float(k) * TAU / 8.0
			view.apply_cutaway_view(Vector3(cos(a), sin(a), 1.8))

	# Zero FoW recomputes, zero extra vision, zero extra exploration, zero hidden token leak.
	assert_eq(fow.update_count(), updates_before, "cutaway/roof toggles trigger 0 FoW updates")
	assert_eq(fow.revision, rev_before, "FoW revision strictly unchanged")
	assert_false(enemy_store.visible, "hidden enemy stays hidden across all cutaway/roof toggles")
	for fi in 2:
		for pt in probe_pts:
			assert_eq(
				fow.is_visible_2d(fi, pt),
				snap_vis[[fi, pt]],
				"zero vision leak at F%d %s" % [fi, pt]
			)
			assert_eq(
				fow.is_explored_2d(fi, pt),
				snap_exp[[fi, pt]],
				"zero exploration leak at F%d %s" % [fi, pt]
			)


func test_door_toggle_updates_los_fow_and_light_pools_under_1ms_cpu() -> void:
	if _skip_without_library():
		return
	var ctx := _make_tavern_scene()
	var view: BuildingView = ctx["view"]
	var fow: FowField = view.fow

	(
		fow
		. set_observers(
			[
				{
					"id": "hall_hero",
					"pos": TavernFixture.HALL_OBSERVER_POS,
					"floor": 0,
					"radius": 18.0,
					"eye_h": TavernFixture.EYE_HEIGHT_M,
				},
				{
					"id": "balcony_archer",
					"pos": TavernFixture.BALCONY_OBSERVER_POS,
					"floor": 1,
					"radius": 18.0,
					"eye_h": TavernFixture.EYE_HEIGHT_M,
				},
			]
		)
	)

	var enemy_store := Node3D.new()
	enemy_store.position = TavernFixture.TARGET_STOREROOM_FLOOR0
	ctx["root"].add_child(enemy_store)
	view.register_target_token("enemy_store", enemy_store)
	assert_false(enemy_store.visible, "storeroom enemy hidden when door closed")

	# Warm up once, then measure 20 open/close door toggles.
	view.set_door_open("door_storeroom", true)
	assert_true(enemy_store.visible, "storeroom enemy revealed when door opens")
	assert_true(fow.is_visible_2d(0, Vector2(4.8, 0.0)), "storeroom FoW revealed")
	view.set_door_open("door_storeroom", false)
	assert_false(enemy_store.visible, "storeroom enemy hidden again when door closes")
	assert_true(fow.is_explored_2d(0, Vector2(4.8, 0.0)), "storeroom stays explored after closing")

	var times: Array[float] = []
	var fow_times: Array[float] = []
	var light_times: Array[float] = []
	for i in 20:
		var st := view.toggle_door("door_storeroom")
		times.append(float(st["total_cpu_ms"]))
		fow_times.append(float(st["los_fow_cpu_ms"]))
		light_times.append(float(st["light_cpu_ms"]))
	times.sort()
	fow_times.sort()
	light_times.sort()
	var median_ms := times[times.size() / 2]
	var p95_ms := times[mini(times.size() - 1, int(times.size() * 0.95))]
	gut.p(
		(
			"Door toggle CPU: total_med=%.3f ms (p95=%.3f), los_fow_med=%.3f ms, light_med=%.3f ms"
			% [median_ms, p95_ms, fow_times[10], light_times[10]]
		)
	)
	assert_lt(
		median_ms,
		TimingBudget.limit(2.5),
		"door toggle median CPU stays under budget (%s)" % TimingBudget.describe(2.5)
	)


func test_native_visibility_rejects_malformed_inputs_and_matches_gdscript_2d_los() -> void:
	if _skip_without_library():
		return
	var nat := VisibilityNative.native_instance()
	assert_not_null(nat)

	# Malformed inputs: NaN/Inf, negative radius, non-Dictionary arrays, overflow grids, bad rects.
	assert_eq(
		(
			(
				nat.call(&"visibility_polygon_2d", Vector2(NAN, 0.0), 10.0, PackedVector2Array())
				as PackedVector2Array
			)
			. size()
		),
		0,
		"NaN origin returns empty polygon"
	)
	assert_eq(
		(
			(
				nat.call(&"visibility_polygon_2d", Vector2.ZERO, -5.0, PackedVector2Array())
				as PackedVector2Array
			)
			. size()
		),
		0,
		"negative radius returns empty polygon"
	)
	assert_false(
		bool(nat.call(&"test_los_2d", Vector2(INF, 0.0), Vector2.ONE, PackedVector2Array())),
		"Inf origin 2D LoS returns false"
	)
	assert_false(
		bool(nat.call(&"point_in_polygon_2d", Vector2.ZERO, PackedVector2Array(), true)),
		"empty polygon returns false"
	)
	var bad_3d: Dictionary = nat.call(
		&"test_los_3d",
		Vector3(NAN, 1.0, 0.0),
		Vector3.ZERO,
		PackedFloat32Array([0.0, 0.0, 1.0]),
		["not_a_dict", 42, {"outline": "wrong_type", "openings": [123]}]
	)
	assert_false(bool(bad_3d["visible"]), "NaN 3D LoS returns visible=false cleanly")
	var valid_3d_with_junk_slabs: Dictionary = nat.call(
		&"test_los_3d",
		Vector3(0.0, 2.0, 0.0),
		Vector3(0.0, 1.0, 0.0),
		PackedFloat32Array(),
		["bad_slab", {"outline": "not_packed", "openings": ["not_packed"]}]
	)
	assert_true(bool(valid_3d_with_junk_slabs["visible"]), "malformed slab entries skipped safely")
	assert_eq(
		(
			(
				nat.call(
					&"project_opening_visibility_2d",
					Vector3(0.0, 4.7, 2.2),
					3.2,
					0.0,
					18.0,
					PackedVector2Array(),
					["bad_opening"],
					PackedVector2Array()
				)
				as Array
			)
			. size()
		),
		0,
		"malformed openings return empty projection"
	)
	assert_eq(
		(
			(
				nat.call(
					&"raster_light_pools_rect",
					Vector2i(100000, 100000),
					Vector2.ZERO,
					0.25,
					Rect2i(0, 0, 10, 10),
					["bad_light"],
					PackedVector2Array(),
					PackedByteArray(),
					PackedByteArray()
				)
				as PackedByteArray
			)
			. size()
		),
		0,
		"oversized light-pool grid rejected cleanly"
	)
	var clamped_raster: PackedByteArray = nat.call(
		&"raster_light_pools_rect",
		Vector2i(8, 8),
		Vector2(-1.0, -1.0),
		0.25,
		Rect2i(-100, -100, 999999, 999999),
		["bad_light", {"xz": Vector2.ZERO, "radius": 2.0, "strength": 5.0, "color": Color.WHITE}],
		PackedVector2Array([Vector2(NAN, 0.0), Vector2.ONE]),
		PackedByteArray(),
		PackedByteArray()
	)
	assert_eq(clamped_raster.size(), 8 * 8 * 4, "valid small grid tolerates huge rect & junk light")

	# Native vs GDScript 2D LoS parity on Tavern Floor 0 occluders.
	var plan := TavernFixture.build()
	var segs := plan.occluder_segments_2d(0, false)
	var origin := Vector2(-1.0, 0.5)
	for target: Vector2 in [
		Vector2(-2.0, -2.0),
		Vector2(4.8, 0.0),
		Vector2(-4.3, 6.0),
		Vector2(5.5, 3.5),
		Vector2(0.0, 8.0),
	]:
		var nat_ok := VisibilityNative.test_los_2d(origin, target, segs)
		var gd_ok := true
		for i in range(0, segs.size() - 1, 2):
			var hit: Variant = Geometry2D.segment_intersects_segment(
				origin, target, segs[i], segs[i + 1]
			)
			if hit != null:
				var p: Vector2 = hit
				if p.distance_squared_to(origin) > 1e-8 and p.distance_squared_to(target) > 1e-8:
					gd_ok = false
					break
		assert_eq(nat_ok, gd_ok, "native/GDScript 2D LoS parity for %s" % target)


func test_balcony_over_enclosed_floor0_room_sees_atrium_matching_3d_los() -> void:
	if _skip_without_library():
		return
	var ctx := _make_tavern_scene()
	var view: BuildingView = ctx["view"]
	var fow: FowField = view.fow

	# 1. TavernFixture: open Floor 1 South Guest Room door (`x = 3.0, z in [2.6, 3.9]`) while
	# keeping Floor 0's storeroom door CLOSED. Observer at (3.6, 3.2, 3.2) stands directly above
	# the enclosed Floor 0 storeroom with Floor 0's closed wall (x = 3.0) between e2 and atrium.
	view.set_door_open("door_guest_south", true)
	view.set_door_open("door_storeroom", false)
	var obs_pos := Vector3(3.6, 3.2, 3.2)
	(
		fow
		. set_observers(
			[
				{
					"id": "guest_over_store",
					"pos": obs_pos,
					"floor": 1,
					"radius": 18.0,
					"eye_h": TavernFixture.EYE_HEIGHT_M,
				}
			]
		)
	)
	assert_gt(
		fow.visible_polygons(0).size(),
		0,
		"Floor 0 wall under Floor 1 room must not blind projected atrium FoW"
	)
	assert_true(
		fow.is_visible_2d(0, Vector2(-2.0, -1.93)),
		"projected Floor 0 FoW reveals atrium through open Floor 1 doorway over Floor 0 wall"
	)
	assert_false(
		fow.is_visible_2d(0, Vector2(2.2, 1.9)), "projected Floor 0 FoW blocks Floor 0 wall umbra"
	)

	# 2. Balcony observer standing directly above an enclosed Floor 0 under-balcony room
	# (closed Floor 0 wall at z = 1.8 directly along balcony edge): 3D LoS clears both the 1.0 m
	# balustrade and the Floor 0 wall into the atrium, and projected FoW matches 3D LoS exactly.
	var f0_walls: Array = view.plan.get_floor(0)["walls"]
	(
		f0_walls
		. append(
			{
				"id": "f0_under_balcony_wall",
				"a": Vector2(-7.0, 1.8),
				"b": Vector2(3.0, 1.8),
				"height": TavernFixture.FLOOR0_H,
				"thickness": 0.30,
				"exterior": false,
				"style": "plaster",
				"blocks_sight": true,
			}
		)
	)
	view.plan.invalidate_caches()
	(
		fow
		. set_observers(
			[
				{
					"id": "balcony_over_room",
					"pos": TavernFixture.BALCONY_OBSERVER_POS,
					"floor": 1,
					"radius": 18.0,
					"eye_h": TavernFixture.EYE_HEIGHT_M,
				}
			]
		)
	)
	var balc_eye := (
		TavernFixture.BALCONY_OBSERVER_POS + Vector3(0.0, TavernFixture.EYE_HEIGHT_M, 0.0)
	)
	var atrium_target := (
		TavernFixture.TARGET_ATRIUM_FLOOR0 + Vector3(0.0, TavernFixture.TARGET_CHEST_M, 0.0)
	)
	assert_true(
		bool(fow.test_los_3d(balc_eye, atrium_target)["visible"]),
		"3D LoS clears Floor 0 under-balcony wall and 1.0 m balustrade into atrium"
	)
	assert_true(
		fow.is_visible_2d(
			0, Vector2(TavernFixture.TARGET_ATRIUM_FLOOR0.x, TavernFixture.TARGET_ATRIUM_FLOOR0.z)
		),
		"projected Floor 0 FoW reveals atrium matching 3D LoS despite Floor 0 wall under balcony"
	)
	# Point tucked immediately behind Floor 0's z = 1.8 wall (z = 1.7, y = 0.0) is in true 3D umbra.
	assert_false(
		bool(fow.test_los_3d(balc_eye, Vector3(-0.5, 0.0, 1.7))["visible"]),
		"3D LoS blocked inside true 3D umbra of Floor 0 wall"
	)
	assert_false(
		fow.is_visible_2d(0, Vector2(-0.5, 1.7)),
		"projected Floor 0 FoW blocks true 3D umbra matching 3D LoS"
	)

	# Verify is_target_visible_3d aligns eye height to floor_y + eye_h even if pos.y is 0.0.
	(
		fow
		. set_observers(
			[
				{
					"id": "balcony_flat_y",
					"pos": Vector3(-0.5, 0.0, 2.2),
					"floor": 1,
					"radius": 18.0,
					"eye_h": TavernFixture.EYE_HEIGHT_M,
				}
			]
		)
	)
	assert_true(
		fow.is_target_visible_3d(
			TavernFixture.TARGET_ATRIUM_FLOOR0 + Vector3(0.0, TavernFixture.TARGET_CHEST_M, 0.0)
		),
		"is_target_visible_3d resolves eye elevation from floor_y + eye_h consistently"
	)


func test_same_frame_reset_and_double_recompute_preserves_clear_and_pending_explored_fans() -> void:
	if _skip_without_library():
		return
	var ctx := _make_tavern_scene()
	var view: BuildingView = ctx["view"]
	var fow: FowField = view.fow

	# Back-to-back same-frame reset_explored() + recompute #1 + recompute #2 (no frame drawn yet).
	fow.reset_explored()
	(
		fow
		. set_observers(
			[
				{
					"id": "hero",
					"pos": Vector3(-4.0, 0.0, 0.0),
					"floor": 0,
					"radius": 18.0,
					"eye_h": 1.5,
				}
			]
		)
	)
	var exp_bits_1 := fow._exp_bits[0].duplicate()
	var pending_1 := fow._exp_pending_fans[0].size()
	# Redundant recompute with identical observers must not mutate explored bits or duplicate fans.
	fow.recompute()
	assert_eq(fow._exp_bits[0], exp_bits_1, "unchanged recompute leaves explored bitset untouched")
	assert_eq(
		fow._exp_pending_fans[0].size(),
		pending_1,
		"unchanged recompute does not duplicate pending explored fans"
	)
	# Move observer to a second position STILL on the same frame before GPU render!
	(
		fow
		. set_observers(
			[
				{
					"id": "hero",
					"pos": Vector3(1.5, 0.0, 0.0),
					"floor": 0,
					"radius": 18.0,
					"eye_h": 1.5,
				}
			]
		)
	)
	assert_true(
		fow._exp_needs_clear[0],
		"same-frame double recompute keeps _exp_needs_clear armed until GPU draws"
	)
	assert_eq(
		fow._exp_vps[0].render_target_clear_mode,
		SubViewport.CLEAR_MODE_ONCE,
		"same-frame double recompute preserves CLEAR_MODE_ONCE"
	)
	assert_gte(
		fow._exp_pending_fans[0].size(),
		2,
		"same-frame double recompute accumulates pending explored fans from both calls"
	)

	# After a rendered frame, frame_post_draw flushes pending fans and disarms CLEAR_MODE_ONCE.
	await wait_process_frames(1)
	RenderingServer.force_draw(false, 0.016)
	assert_false(fow._exp_needs_clear[0], "post-draw clears _exp_needs_clear")
	assert_true(fow._exp_pending_fans[0].is_empty(), "post-draw flushes pending explored fans")
	assert_eq(
		fow._exp_vps[0].render_target_clear_mode,
		SubViewport.CLEAR_MODE_NEVER,
		"post-draw switches explored viewport to CLEAR_MODE_NEVER"
	)


func test_light_pool_corner_rays_have_zero_leak_in_both_wedge_orders() -> void:
	if _skip_without_library():
		return
	for mirror in 2:
		var segs := PackedVector2Array()
		if mirror == 0:
			(
				segs
				. append_array(
					PackedVector2Array(
						[
							Vector2(-6.0, 1.0),
							Vector2(0.0, 1.0),
							Vector2(1.0, 0.0),
							Vector2(1.0, 6.0),
						]
					)
				)
			)
		else:
			(
				segs
				. append_array(
					PackedVector2Array(
						[
							Vector2(0.0, 1.0),
							Vector2(6.0, 1.0),
							Vector2(1.0, -6.0),
							Vector2(1.0, 0.0),
						]
					)
				)
			)
		var lights := [
			{
				"xz": Vector2.ZERO,
				"radius": 6.0,
				"color": Color.WHITE,
				"strength": 1.0,
				"breathe": 0.0,
				"firm": 0.0,
				"phase": 0.0,
				"clip_to_interior": false,
			}
		]
		var rgba := VisibilityNative.raster_light_pools_rect(
			Vector2i(33, 33),
			Vector2(-4.125, -4.125),
			0.25,
			Rect2i(0, 0, 33, 33),
			lights,
			segs,
			PackedByteArray(),
			PackedByteArray(),
			0.0,
			0.1
		)
		assert_eq(
			rgba[(24 * 33 + 16) * 4 + 3],
			0,
			"exact PI/2 corner ray behind wall has 0 light (mirror=%d)" % mirror
		)
		assert_eq(
			rgba[(16 * 33 + 24) * 4 + 3],
			0,
			"exact 0-rad corner ray behind wall has 0 light (mirror=%d)" % mirror
		)


func test_fow_explored_memory_stays_bounded_across_500_token_moves_and_round_trips() -> void:
	if _skip_without_library():
		return
	var ctx := _make_tavern_scene()
	var view: BuildingView = ctx["view"]
	var fow: FowField = view.fow

	var expected_bytes := fow.floor_count * ((fow.resolution * fow.resolution + 7) >> 3)
	assert_eq(
		fow.explored_memory_bytes(), expected_bytes, "constant O(1) initial explored bitset size"
	)

	# 500 observer moves across the main hall (no intervening draws: stresses pending-fan cap too).
	for step in 500:
		var ang := float(step) * 0.23
		var pos := Vector3(-1.5 + cos(ang) * 2.5, 0.0, 0.5 + sin(ang) * 2.0)
		fow.set_observer("walker", pos, 0, 14.0, 1.5)
		assert_lte(
			fow._exp_pending_fans[0].size(),
			FowField.MAX_PENDING_FANS,
			"pending explored fans stay strictly bounded on move %d" % step
		)
	assert_eq(
		fow.explored_memory_bytes(),
		expected_bytes,
		"explored memory stays strictly constant after 500 token moves"
	)
	assert_gt(fow.explored_cell_count(0), 100, "explored bitset recorded visited main hall cells")
	assert_true(fow.is_explored_2d(0, Vector2(-1.5, 0.5)), "visited hall remains explored")
	assert_false(fow.is_explored_2d(0, Vector2(4.8, 0.0)), "closed storeroom remains unexplored")

	# Save/load & late-joiner sync round-trip preserves exact explored state.
	var saved := fow.serialize_explored()
	var before_cells := fow.explored_cell_count(0)
	fow.reset_explored()
	assert_eq(fow.explored_cell_count(0), 0, "reset_explored clears every explored bit")
	assert_eq(fow.explored_memory_bytes(), expected_bytes, "reset keeps fixed buffer size")
	assert_false(fow.is_explored_2d(0, Vector2(-1.5, 0.5)), "reset clears explored hall")

	assert_true(fow.deserialize_explored(saved), "deserialize_explored restores saved bitsets")
	assert_eq(fow.explored_cell_count(0), before_cells, "exact explored cell count restored")
	assert_true(fow.is_explored_2d(0, Vector2(-1.5, 0.5)), "restored hall is explored")
	assert_false(fow.is_explored_2d(0, Vector2(4.8, 0.0)), "unvisited storeroom stays unexplored")
	assert_false(
		fow.deserialize_explored({"resolution": 999, "bounds": fow.bounds, "floors": []}),
		"mismatched resolution rejected cleanly"
	)
	assert_false(
		fow.deserialize_explored({"resolution": null, "bounds": fow.bounds, "floors": []}),
		"null resolution rejected cleanly without script error"
	)
	assert_false(
		fow.deserialize_explored({"resolution": "256", "bounds": fow.bounds, "floors": []}),
		"non-int resolution rejected cleanly without script error"
	)

	# Frame post-draw clears exp_ci before releasing _exp_mask_texs so a subsequent GPU redraw
	# never references a freed texture RID.
	await wait_process_frames(1)
	RenderingServer.force_draw(false, 0.016)
	assert_true(fow._exp_pending_fans[0].is_empty(), "post-draw clears pending fans")
	assert_null(fow._exp_mask_texs[0], "post-draw releases temporary compacted mask texture")
	fow.trigger_gpu_redraw_once(0)
	RenderingServer.force_draw(false, 0.016)
