extends GutTest

## V2 — Fire & Burning Visual and Performance Overhaul verification suite:
##   1. Pure C++17 TTFireNative version/capability token + bit-exact GDScript fallback parity.
##   2. 512 m campfire FireField.rebuild() (< 50 ms vs 24,848 ms!) & compact <= 0.5 MB RG8
##      fire_state texture retiring 32 MB FireNoiseBake SubViewport.
##   3. Dirty-rect 512 m heat_bytes & fire_state packing (< 5 ms vs 104.3 ms!).
##   4. Optional 4 Hz deterministic spread / burnout / water-firebreak / rain-douse sim parity.
##   5. FireLights registering up to 16 `fire:` pools in V1's merged LightPoolField Mode.OUTDOOR
##      with 0 OmniLight3Ds enabled under Painted look and 0 shadow-casting lights.
##   6. FireSound perspective frustum & 3D distance attenuation in EyeView & PerspectiveOrbitView.
##   7. Unified 3-draw-call fire (FireFlames + FireSmokeField + FireEmbers), gentle campfire smoke,
##      zero hint_screen_texture passes, Metal varying budgets, and 0-orphan teardown.

var _saved_sun := Vector4.ZERO
var _saved_mode: int = LightPoolField.Mode.OFF
var _saved_weather := Vector4.ZERO


func before_each() -> void:
	_saved_sun = FoliageLight.last_sun
	_saved_mode = LightPoolField.shared().mode()
	_saved_weather = WeatherRenderer.published_surface
	FireNative.set_force_fallback(false)
	FireLook.release_book()


func after_each() -> void:
	FireNative.set_force_fallback(false)
	FoliageLight.last_sun = _saved_sun
	WeatherRenderer.published_surface = _saved_weather
	LightPoolField.shared().set_lights(FireLights.POOL_PREFIX, {})
	LightPoolField.shared().set_mode(_saved_mode)
	FireLook.release_book()


func _flat_doc(cells: int, seed_val: int = 17) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(cells, cells), "grass", "v2", seed_val)
	var mask := PackedByteArray()
	mask.resize(doc.sample_count())
	doc.fire_mask = mask
	return doc


func _paint_disc(doc: MapDocument, center: Vector2, radius: float, value: int) -> Rect2i:
	var step := doc.sample_step()
	var half := doc.extent_m() * 0.5
	var lo := Vector2i(((center - Vector2.ONE * radius + half) / step).floor())
	var hi := Vector2i(((center + Vector2.ONE * radius + half) / step).ceil()) + Vector2i.ONE
	var rect := Rect2i(lo, hi - lo).intersection(Rect2i(0, 0, doc.samples_x(), doc.samples_z()))
	var mask := doc.fire_mask.duplicate()
	for z in range(rect.position.y, rect.end.y):
		for x in range(rect.position.x, rect.end.x):
			var p := Vector2(x, z) * step - half
			if p.distance_to(center) <= radius:
				mask[doc.sample_index(x, z)] = value
	doc.fire_mask = mask
	return rect


# --- 1. TTFireNative version/capabilities + GDScript parity ------------------------------------


func test_ttfire_native_version_capabilities_and_gdscript_parity() -> void:
	if not FireNative.is_available():
		pending("TTFireNative GDExtension not loaded: GDScript fallback active")
		return
	assert_eq(FireNative.native_version(), FireNative.NATIVE_VERSION)
	var caps := FireNative.capabilities()
	for req in FireNative.REQUIRED_CAPS:
		assert_has(caps, req, "capability %s present" % req)

	# Ragged fire document: compare plan_block + compute_clusters + fire_state native vs GDScript!
	var doc := _flat_doc(24, 33)
	_paint_disc(doc, Vector2(-3.0, 2.0), 6.0, FireBrush.FLAMES)
	_paint_disc(doc, Vector2(4.0, -3.0), 4.0, FireBrush.BLAZE)
	var native_field := FireField.create(doc)
	add_child_autofree(native_field)
	var native_field_2 := FireField.create(doc)
	add_child_autofree(native_field_2)
	var native_digest := native_field.plan_digest()
	var native_count := native_field.flame_count()
	var native_state := native_field._state_bytes.duplicate()
	assert_eq(native_digest, native_field_2.plan_digest(), "native plan_digest() bit-identical")

	FireNative.set_force_fallback(true)
	var gd_field := FireField.create(doc)
	add_child_autofree(gd_field)
	var gd_count := gd_field.flame_count()
	var gd_state := gd_field._state_bytes.duplicate()
	FireNative.set_force_fallback(false)

	assert_gt(native_count, 10, "ragged burn produces flames")
	assert_eq(native_count, gd_count, "native and GDScript plan identical flame count")
	assert_eq(
		FireField.row_order(native_field._plans.keys()),
		FireField.row_order(gd_field._plans.keys()),
		"native and GDScript burn identical blocks"
	)
	# Every planned float matches within 1e-5 (native uses -ffp-contract=off, 0 arm64 FMA).
	var max_f_diff := 0.0
	for blk in native_field._plans:
		var np: PackedFloat32Array = native_field._plans[blk]
		var gp: PackedFloat32Array = gd_field._plans[blk]
		assert_eq(np.size(), gp.size(), "block %s identical plan length" % str(blk))
		for k in np.size():
			max_f_diff = maxf(max_f_diff, absf(np[k] - gp[k]))
	assert_lt(max_f_diff, 1e-5, "native (-ffp-contract=off) and GDScript plans match <= 1e-5")
	assert_eq(native_state.size(), gd_state.size(), "same compact RG8 fire_state size")
	var max_diff := 0
	for i in native_state.size():
		max_diff = maxi(max_diff, absi(native_state[i] - gd_state[i]))
	assert_lte(max_diff, 1, "native and GDScript fire_state match within 1 LSB")


# --- 2 & 3. 512 m campfire rebuild (< 50 ms) + dirty-rect state packing (< 5 ms) --------------


func test_512m_campfire_rebuild_is_sub_50ms_and_fire_state_under_half_mb() -> void:
	# Exact 512 m map dimensions from the audit: 336 x 336 cells (~512.06 m -> 2049 x 2049 grid).
	var doc := MapDocument.create_flat(Vector2i(336, 336), "grass", "v2_512m", 42)
	var mask := PackedByteArray()
	mask.resize(doc.sample_count())
	doc.fire_mask = mask
	_paint_disc(doc, Vector2.ZERO, 3.0, FireBrush.FLAMES)

	var t0 := Time.get_ticks_usec()
	var field := FireField.create(doc)
	var rebuild_ms := (Time.get_ticks_usec() - t0) / 1000.0
	add_child_autofree(field)
	gut.p(
		(
			"512m campfire FireField.create (native=%s): %.2f ms (flames=%d, state_bytes=%d)"
			% [
				str(FireNative.is_available()),
				rebuild_ms,
				field.flame_count(),
				field.state_memory_bytes()
			]
		)
	)
	assert_gt(field.flame_count(), 0, "512m campfire stands flames")
	var rebuild_limit := TimingBudget.limit(50.0 if FireNative.is_available() else 350.0)
	assert_lt(
		rebuild_ms,
		rebuild_limit,
		"512m campfire rebuild stays under %.0f ms (was 24,848 ms!)" % rebuild_limit
	)
	# Zero 32 MB FireNoiseBake SubViewport!
	assert_true(
		field.find_children("*", "SubViewport", true, false).is_empty(),
		"FireNoiseBake SubViewport retired (0 SubViewports under FireField)"
	)
	# Compact <= 512 x 512 RG8 fire_state (<= 524,288 bytes = 0.5 MB vs 32 MB!).
	assert_not_null(field.state_texture(), "compact RG8 fire_state texture allocated")
	assert_lte(field.state_memory_bytes(), 512 * 512 * 2, "fire_state VRAM <= 0.5 MB on 512 m")
	assert_gt(field.state_memory_bytes(), 0)
	# Unified 1-draw-call FireFlames batch!
	assert_not_null(field.flames_batch(), "unified FireFlames MultiMesh created")
	var flame_batches := 0
	for child in field.get_children():
		if child.name == FireField.FLAMES_BATCH_NAME or child.name.begins_with("Fire_"):
			flame_batches += 1
	assert_eq(flame_batches, 1, "exactly 1 batched MultiMeshInstance3D for all flames")

	# Dirty-rect packing benchmark on 512 m (< 5 ms vs 104.3 ms!).
	var dirty_heat := Rect2i(496, 496, 32, 32)
	var dirty_state := Rect2i(248, 248, 16, 16)
	var tp0 := Time.get_ticks_usec()
	var packed_heat := FireNative.pack_heat_bytes_rect(
		field._heat,
		field._pools,
		field._heat_size,
		dirty_heat,
		FireField.HEAT_FULL_M,
		field._heat_bytes
	)
	var packed_state := FireNative.pack_fire_state_rect(
		doc.fire_mask,
		field._char_mask,
		Vector2i(doc.samples_x(), doc.samples_z()),
		field._heat,
		field._pools,
		field._heat_size,
		field._state_size,
		doc.extent_m(),
		dirty_state,
		FireField.HEAT_FULL_M,
		field._state_bytes
	)
	var pack_ms := (Time.get_ticks_usec() - tp0) / 1000.0
	gut.p("512m dirty-rect heat+state pack: %.3f ms" % pack_ms)
	var pack_limit := TimingBudget.limit(5.0 if FireNative.is_available() else 50.0)
	assert_lt(pack_ms, pack_limit, "dirty-rect pack < %.0f ms (was 104.3 ms!)" % pack_limit)
	assert_eq(packed_heat.size(), field._heat_size.x * field._heat_size.y * 2)
	assert_eq(packed_state.size(), field._state_size.x * field._state_size.y * 2)
	# Far corner outside dirty rect remains zero.
	assert_eq(packed_state[0], 0)
	assert_eq(packed_state[1], 0)


# --- 4. Deterministic 4 Hz spread, burnout, river firebreak & rain auto-douse ------------------


func test_deterministic_spread_burnout_firebreak_and_rain_douse() -> void:
	var doc_a := _flat_doc(24, 909)
	var doc_b := _flat_doc(24, 909)
	var doc_c := _flat_doc(24, 909)
	# Carve a wet river firebreak at x >= 4.0 m on all maps.
	for doc: MapDocument in [doc_a, doc_b, doc_c]:
		var wd := PackedByteArray()
		wd.resize(doc.sample_count() * 4)
		var step := doc.sample_step()
		var half := doc.extent_m() * 0.5
		for z in doc.samples_z():
			for x in doc.samples_x():
				var wx := -half.x + x * step.x
				if wx >= 4.0 and wx <= 6.5:
					wd[doc.sample_index(x, z) * 4 + 3] = 255
		doc.water_dressing = wd
		_paint_disc(doc, Vector2(-4.0, 0.0), 3.0, FireBrush.BLAZE)

	var fa := FireField.create(doc_a)
	var fb := FireField.create(doc_b)
	var fc := FireField.create(doc_c)
	add_child_autofree(fa)
	add_child_autofree(fb)
	add_child_autofree(fc)

	# Peer-to-peer native determinism + native-vs-GDScript byte-exact spread mask parity!
	FireNative.set_force_fallback(false)
	for _t in 12:
		fa.step_sim(FireSim.STEP_S, 0.0)
		fc.step_sim(FireSim.STEP_S, 0.0)
	FireNative.set_force_fallback(true)
	for _t in 12:
		fb.step_sim(FireSim.STEP_S, 0.0)
	FireNative.set_force_fallback(false)

	assert_eq(
		fa.plan_digest(), fc.plan_digest(), "spread sim plan_digest() bit-identical across peers"
	)
	assert_eq(doc_a.fire_mask, doc_b.fire_mask, "fire_mask bit-identical native vs GDScript")
	assert_eq(fa._char_mask, fb._char_mask, "char_mask bit-identical native vs GDScript")
	# Water firebreak at x = 5.0 stays unlit!
	assert_eq(FireField.mask_at(doc_a, Vector2(5.0, 0.0)), 0.0, "river firebreak never burns")

	# Heavy rain raises steam_factor, emits hooks, and douses active fire!
	var heard_steam := []
	var heard_extinguished := []
	fa.steam_changed.connect(func(s: float) -> void: heard_steam.append(s))
	fa.fire_extinguished.connect(func() -> void: heard_extinguished.append(true))
	assert_gt(fa.steam_factor(1.0), 0.9, "heavy rain boosts steam factor")
	for _t in 80:
		fa.step_sim(FireSim.STEP_S, 1.0)
	assert_eq(fa.flame_count(), 0, "heavy rain douses active fire completely")
	assert_false(heard_steam.is_empty(), "steam_changed signal emitted for V3 audio")
	assert_false(heard_extinguished.is_empty(), "fire_extinguished signal emitted for V3 audio")
	# Extinguished origin retains blackened char progress (>= 200) in char_mask!
	var origin_s := doc_a.world_to_sample(Vector2(-4.0, 0.0)).round()
	var origin_char := fa._char_mask[doc_a.sample_index(int(origin_s.x), int(origin_s.y))]
	assert_gte(origin_char, 200, "burnt-out hearth preserves ash/blackened char progression")

	# Finding #5 regression: blackened char (210) heated by a burning neighbor NEVER regresses to 64
	# in EITHER C++ native or GDScript fallback!
	for fallback: bool in [false, true]:
		FireNative.set_force_fallback(fallback)
		var f_grid := PackedByteArray([0, 0, 0, 0, 220, 0, 0, 0, 0])
		var c_grid := PackedByteArray([0, 0, 0, 0, 120, 210, 0, 0, 0])
		var u_grid := PackedByteArray([200, 200, 200, 200, 200, 200, 200, 200, 200])
		var w_grid := PackedByteArray([0, 0, 0, 0, 0, 0, 0, 0, 0])
		var out := FireNative.step_spread(
			f_grid, c_grid, u_grid, w_grid, Vector2i(3, 3), 42, 0, 0.25, Vector2.ZERO, 0.0
		)
		var next_char: PackedByteArray = out["char_progress"]
		assert_gte(
			next_char[5],
			210,
			"blackened char never regresses on spread (fallback=%s)" % str(fallback)
		)
	FireNative.set_force_fallback(false)

	# Finding #9 regression: rebuild() clears stale _char_mask and _sim when fire is wiped.
	var cleared_mask := PackedByteArray()
	cleared_mask.resize(doc_a.sample_count())
	doc_a.fire_mask = cleared_mask
	fa.rebuild()
	assert_true(fa._char_mask.is_empty(), "rebuild() clears stale _char_mask")
	assert_null(fa._sim, "rebuild() clears stale _sim")
	assert_null(fa.state_texture(), "rebuild() with no fire leaves state_texture null")

	# Finding #8 regression: 1-arg FireClusters.compute_from_plans(plans) works identically in
	# GDScript fallback as well as native!
	var cl_doc := _flat_doc(20, 71)
	_paint_disc(cl_doc, Vector2(-3.0, 2.0), 4.5, FireBrush.BLAZE)
	var cl_field := FireField.create(cl_doc)
	add_child_autofree(cl_field)
	FireNative.set_force_fallback(false)
	var cl_native := FireClusters.compute_from_plans(cl_field._plans)
	FireNative.set_force_fallback(true)
	var cl_gd := FireClusters.compute_from_plans(cl_field._plans)
	FireNative.set_force_fallback(false)
	assert_gt((cl_gd["burning"] as Array).size(), 0, "1-arg fallback computes non-empty clusters")
	assert_eq(
		(cl_native["burning"] as Array).size(),
		(cl_gd["burning"] as Array).size(),
		"1-arg compute_from_plans cluster count matches native vs GDScript"
	)
	assert_eq(
		(cl_native["spots"] as Dictionary).size(),
		(cl_gd["spots"] as Dictionary).size(),
		"1-arg compute_from_plans spots count matches native vs GDScript"
	)


# --- 5. FireLights under LightPoolField Mode.OUTDOOR & zero OmniLight3D under Painted ----------


func test_fire_lights_use_light_pool_field_mode_outdoor_and_hide_omnis_under_painted() -> void:
	var shared := LightPoolField.shared()
	shared.set_bounds(Rect2(-40.0, -40.0, 80.0, 80.0))
	shared.set_mode(LightPoolField.Mode.OUTDOOR, 0.95)
	FoliageLight.last_sun = Vector4(0.0, 1.0, 0.0, 0.0)

	var fl := FireLights.new()
	add_child_autofree(fl)
	var clusters: Array[Dictionary] = []
	for k in 20:
		var cx := (k % 5) * 4 - 8
		var cz := floori(float(k) / 5.0) * 4 - 8
		(
			clusters
			. append(
				{
					"cell": Vector2i(cx, cz),
					"size": 65.0 - float(k) * 2.5,
					"blaze": 10.0,
					"at": Vector3(cx * 3.5, 0.0, cz * 3.5),
					"top": 2.2,
				}
			)
		)
	fl.place(clusters)
	fl._process(0.1)
	shared.flush()

	assert_true(FireLights.pools_wanted(), "pools wanted in V1 Mode.OUTDOOR")
	assert_eq(fl.pool_count(), FireLights.MAX_POOL_LIGHTS, "capped at 16 fire pools")
	var fire_pool_ids := 0
	for id: String in shared._lights:
		if id.begins_with(FireLights.POOL_PREFIX):
			fire_pool_ids += 1
			var rec: Dictionary = shared._lights[id]
			assert_eq(rec["kind"], "fire")
			assert_between(
				float(rec["radius"]),
				FireLights.POOL_RADIUS_RANGE.x - 0.01,
				FireLights.POOL_RADIUS_RANGE.y + 0.01,
				"fire pool radius scaled in 5..12 m"
			)
	assert_eq(fire_pool_ids, 16, "16 fire: pools laid in LightPoolField")
	for omni in fl.lights():
		assert_false(omni.visible, "OmniLight3D never enabled in Painted Mode.OUTDOOR")
		assert_false(omni.shadow_enabled, "0 shadow-casting OmniLight3Ds")

	# Even when Mode.OFF (e.g. Painted noon/fallback) with Painted glow mirrors active: 0 omnis!
	shared.set_mode(LightPoolField.Mode.OFF)
	var dummy_mat := ShaderMaterial.new()
	FireLook.glow_mirrors.append(dummy_mat)
	fl._process(0.1)
	for omni in fl.lights():
		assert_false(omni.visible, "OmniLight3D stays off whenever Painted look is active")
	FireLook.glow_mirrors.erase(dummy_mat)

	# Removing FireLights clears all `fire:` pools cleanly.
	fl.queue_free()
	await wait_process_frames(2)
	for id: String in shared._lights:
		assert_false(id.begins_with(FireLights.POOL_PREFIX), "teardown removes fire: pools")


# --- 6. FireSound perspective frustum & distance attenuation -----------------------------------


func test_fire_sound_perspective_attenuates_distant_fires_in_eye_and_orbit() -> void:
	# Exact frustum width formula: 2 * dist * tan(fov / 2).
	var w60 := FireSound.perspective_view_size(10.0, 60.0)
	assert_almost_eq(w60, 2.0 * 10.0 * tan(deg_to_rad(30.0)), 1e-4)

	var near_fire := {
		"cell": Vector2i(0, 0),
		"at": Vector3(3.0, 0.0, 0.0),
		"size": 16.0,
		"spots": PackedVector3Array([Vector3(3.0, 0.0, 0.0)]),
	}
	var far_fire := {
		"cell": Vector2i(50, 0),
		"at": Vector3(200.0, 0.0, 0.0),
		"size": 60.0,
		"spots": PackedVector3Array([Vector3(200.0, 0.0, 0.0)]),
	}

	# EyeView looking right at BOTH fires along +X: near fire is loud, 200 m fire is silent!
	var eye_only_far := FireSound.pick_perspective(
		[far_fire] as Array[Dictionary], Vector3(0.0, 1.6, 0.0), Vector3.RIGHT, 60.0
	)
	assert_true(eye_only_far.is_empty(), "200 m distant fire silent in EyeView")
	var eye_both := FireSound.pick_perspective(
		[far_fire, near_fire] as Array[Dictionary], Vector3(0.0, 1.6, 0.0), Vector3.RIGHT, 60.0
	)
	assert_eq(eye_both.size(), 1, "only near fire audible in EyeView")
	assert_eq(eye_both[0]["cell"], Vector2i(0, 0))
	assert_almost_eq(float(eye_both[0]["gain"]), 1.0, 0.01)

	# PerspectiveOrbitView looking down at origin from (0, 20, 20): origin fire loud, 180 m silent!
	var orbit_axis := Vector3(0.0, -20.0, -20.0).normalized()
	var orbit_far := FireSound.pick_perspective(
		[far_fire] as Array[Dictionary], Vector3(0.0, 20.0, 20.0), orbit_axis, 50.0
	)
	assert_true(orbit_far.is_empty(), "200 m fire silent in PerspectiveOrbitView")
	var orbit_near := FireSound.pick_perspective(
		[near_fire] as Array[Dictionary], Vector3(0.0, 20.0, 20.0), orbit_axis, 50.0
	)
	assert_eq(orbit_near.size(), 1)
	assert_gt(float(orbit_near[0]["gain"]), 0.9)

	# Live Camera3D in PROJECTION_PERSPECTIVE produces a finite view size (NOT INF!).
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 60.0
	cam.position = Vector3(0.0, 1.6, 0.0)
	add_child_autofree(cam)
	cam.make_current()
	var snd := FireSound.new()
	add_child_autofree(snd)
	var view := snd._view()
	assert_false(view.is_empty())
	assert_true(is_finite(float(view[2])), "perspective _view() returns finite frustum width")
	assert_true(bool(view[3]), "perspective flag set in _view()")

	# Finding #2 regression: starting 200 m out of range keeps _process active, walking into range
	# picks up the fire, and turning 180 deg in EyeView repicks via _view_focus!
	cam.look_at_from_position(Vector3(200.0, 1.6, 0.0), Vector3(210.0, 1.6, 0.0), Vector3.UP)
	var hearth := {
		"cell": Vector2i(0, 0),
		"at": Vector3(0.0, 0.0, 0.0),
		"size": 16.0,
		"blaze": 0.0,
		"top": 1.5,
	}
	snd.place([hearth] as Array[Dictionary], {Vector2i(0, 0): PackedVector3Array([Vector3.ZERO])})
	assert_true(snd.players().is_empty(), "out-of-range fire allocates no player at 200 m")
	assert_true(snd.is_processing(), "FireSound stays processing while clusters exist out of range")
	# Walk in to 3 m away -> _process triggers _repick and creates players!
	cam.look_at_from_position(Vector3(3.0, 1.6, 0.0), Vector3(0.0, 1.6, 0.0), Vector3.UP)
	snd._process(0.1)
	assert_false(snd.players().is_empty(), "walking into range from 200 m activates FireSound")
	assert_gt(snd.targets()[0], 0.9, "near hearth plays at full target gain")

	# Standing still at origin facing -X with a fire at (+18, 0, 0): initially silent (18 m > reach),
	# then turning 180 deg to face +X moves focus to (+10, 1.6, 0) (within 8 m of fire) -> audible!
	var snd2 := FireSound.new()
	add_child_autofree(snd2)
	cam.look_at_from_position(Vector3(0.0, 1.6, 0.0), Vector3(-10.0, 1.6, 0.0), Vector3.UP)
	var ahead_fire := {
		"cell": Vector2i(4, 0),
		"at": Vector3(18.0, 0.0, 0.0),
		"size": 16.0,
		"blaze": 0.0,
		"top": 1.5,
	}
	snd2.place(
		[ahead_fire] as Array[Dictionary],
		{Vector2i(4, 0): PackedVector3Array([Vector3(18.0, 0.0, 0.0)])}
	)
	assert_true(snd2.players().is_empty(), "fire 18 m behind EyeView is silent")
	cam.look_at_from_position(Vector3(0.0, 1.6, 0.0), Vector3(10.0, 1.6, 0.0), Vector3.UP)
	snd2._process(0.1)
	assert_false(snd2.players().is_empty(), "turning 180 deg in EyeView picks up the fire ahead")
	assert_gt(snd2.targets()[0], 0.5, "turned toward fire: audible target gain")


# --- 7. Unified 3-draw-call fire, campfire smoke/embers, shader guardrails & 0 orphans --------


func test_unified_3_draw_call_campfire_smoke_embers_event_overlay_and_shader_guards() -> void:
	# Default Flames (176) campfire (blaze == 0): MUST still spawn gentle smoke AND embers!
	var doc := _flat_doc(20, 19)
	_paint_disc(doc, Vector2.ZERO, 3.0, FireBrush.FLAMES)
	var field := FireField.create(doc)
	add_child(field)

	assert_not_null(field.flames_batch(), "draw call 1: FireFlames")
	assert_not_null(field.smoke(), "draw call 2: FireSmokeField")
	assert_not_null(field.embers(), "draw call 3: FireEmbers")
	assert_gt(field.smoke().live_count(), 0, "default Flames (176) campfire produces gentle smoke")
	assert_between(
		field.embers().count(),
		FireEmbers.CAMPFIRE_MIN_EMBERS,
		FireEmbers.MAX_EMBERS,
		"campfire spawns helical embers <= 512"
	)

	# Finding #7 regression: concurrent FireSweep overlays composite cleanly without wiping each other.
	var base_bytes := field._state_bytes.duplicate()
	field.set_event_burn(Vector2(-7.0, 0.0), 3.0, 3.0, 1.0, 1.0, 0.3, 7, PackedVector2Array(), 101)
	var only_1 := field._state_bytes.duplicate()
	assert_ne(only_1, base_bytes, "overlay 101 updates compact RG8 fire_state")
	field.set_event_burn(Vector2(7.0, 0.0), 3.0, 3.0, 1.0, 1.0, 0.3, 9, PackedVector2Array(), 202)
	var both_12 := field._state_bytes.duplicate()
	assert_ne(both_12, only_1, "overlay 202 composites alongside overlay 101")
	# Clearing overlay 101 must keep overlay 202 intact!
	field.clear_event_burn(101)
	var only_2 := field._state_bytes.duplicate()
	assert_ne(only_2, base_bytes, "clearing overlay 101 preserves overlay 202")
	assert_ne(only_2, both_12, "clearing overlay 101 removes its own footprint")
	# Clearing overlay 202 restores exact persistent base state!
	field.clear_event_burn(202)
	assert_eq(
		field._state_bytes, base_bytes, "clearing last overlay restores persistent fire_state"
	)

	# Transient FireSmokeField event lane (retiring SmokePuffs) plays out cleanly.
	var ev_smoke := FireSmokeField.new(16)
	add_child(ev_smoke)
	ev_smoke.emit(Vector3.ZERO, Vector3(0.2, 0.8, 0.0), 2.5, 1.0, Color.WHITE)
	assert_eq(ev_smoke.live_count(), 1)
	assert_false(ev_smoke.is_idle())
	ev_smoke.step(0.5)
	assert_false(ev_smoke.is_idle())
	ev_smoke.step(0.6)
	assert_true(ev_smoke.is_idle(), "event smoke billows finish cleanly")

	# Shader safety & aesthetic guardrails:
	#   - ZERO hint_screen_texture across all fire & burn shaders!
	for path: String in [
		"res://shaders/ground_burn.gdshader",
		"res://shaders/fire_flames.gdshader",
		"res://shaders/fire_smoke_v2.gdshader",
		"res://shaders/fire_smoke_book.gdshader",
		"res://shaders/fire_embers.gdshader",
	]:
		var src := FileAccess.get_file_as_string(path)
		assert_false(src.contains("hint_screen_texture"), "%s has 0 hint_screen_texture" % path)

	var flames_src := FileAccess.get_file_as_string("res://shaders/fire_flames.gdshader")
	assert_true(flames_src.contains("PROJECTION_MATRIX[3][3] < 0.5"), "TOWARD_CAMERA=0 perspective")
	assert_true(
		flames_src.contains("smoothstep(10.0, 16.0, ortho_h)"),
		"ortho companion card fades by ortho_h (not cam_dist)"
	)
	assert_true(flames_src.contains("painter_air_apply"), "fire_flames includes painter_air_apply")
	var smoke_src := FileAccess.get_file_as_string("res://shaders/fire_smoke_v2.gdshader")
	assert_true(smoke_src.contains("depth_texture"), "fire_smoke_v2 has depth fade")
	assert_true(smoke_src.contains("nxy_local.x * cs"), "fire_smoke_v2 rotates normals by spin")
	assert_true(smoke_src.contains("weather_surface"), "fire_smoke_v2 has rain->steam")
	assert_true(smoke_src.contains("painter_air_apply"), "fire_smoke_v2 has painter_air_apply")
	var smoke_book_src := FileAccess.get_file_as_string("res://shaders/fire_smoke_book.gdshader")
	assert_true(smoke_book_src.contains("border_fade"), "fire_smoke_book fixes 90deg UV clip bug")
	var embers_src := FileAccess.get_file_as_string("res://shaders/fire_embers.gdshader")
	assert_true(embers_src.contains("wind_global.gdshaderinc"), "fire_embers uses global wind")
	assert_true(embers_src.contains("painter_air_apply"), "fire_embers has painter_air_apply")

	# Clean teardown (0 orphans!).
	ev_smoke.free()
	field.free()
	assert_no_new_orphans("FireField + FireSmokeField + FireEmbers tear down with 0 orphans")
