extends GutTest

## Multi-elevation water: detached elevated WaterLayer ribbons/basins + BallisticWaterfall
## geometry, shader compilation, render-priority ordering contract, reach-local shoreline SDF
## isolation, depth_draw_never enforcement, and ballistic parabola physics.


func test_water_layer_ribbon_and_basin_build_and_shader_compile() -> void:
	var pts := PackedVector2Array([Vector2(-10.0, 0.0), Vector2(0.0, 0.0), Vector2(10.0, 0.0)])
	var aqueduct := WaterLayer.create_ribbon(pts, 4.2, 1.25, 0.55, 1.4, 0.4, 1)
	add_child_autofree(aqueduct)
	aqueduct.apply_sheet_tones("core", "summer", 45.0)
	aqueduct.set_clock(2.5)
	aqueduct.set_disturbances([Vector4(1.0, 0.0, 0.45, 1.0)])

	assert_not_null(aqueduct.mesh_node.mesh, "ribbon mesh built")
	assert_eq(aqueduct.material.render_priority, 1, "Layer 1 priority sits above Layer 0 (0)")
	assert_true(aqueduct.contains_xz(Vector2(0.0, 0.5)), "point inside channel")
	assert_false(aqueduct.contains_xz(Vector2(0.0, 2.5)), "point outside channel")

	# Verify reach-local shore_sdf in CUSTOM0.z is 0 at channel edges and half_width at center.
	var arrays := aqueduct.mesh_node.mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var c0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	assert_gt(verts.size(), 100, "resampled ribbon has smooth vertex density")
	var min_sdf := INF
	var max_sdf := -INF
	for i in verts.size():
		var sdf := c0[i * 4 + 2]
		min_sdf = minf(min_sdf, sdf)
		max_sdf = maxf(max_sdf, sdf)
		assert_almost_eq(verts[i].y, 4.2, 1e-4, "constant elevated water level")
	assert_almost_eq(min_sdf, 0.0, 1e-4, "shore_sdf == 0 at aqueduct wall")
	assert_almost_eq(max_sdf, 1.25, 1e-4, "shore_sdf == half_width at centerline")

	var basin := WaterLayer.create_basin(
		Vector2(6.0, -4.0), 2.4, 2.0, Vector2(0.0, 1.0), 4.0, 0.5, 1
	)
	add_child_autofree(basin)
	basin.apply_sheet_tones("core", "summer", 45.0)
	assert_not_null(basin.mesh_node.mesh, "spring basin mesh built")


func test_ballistic_waterfall_parabola_and_draw_order_contract() -> void:
	var brink := Vector3(6.0, 4.0, -2.0)
	var wf := BallisticWaterfall.create(brink, Vector2(0.0, 1.0), 2.4, 2.4, -0.35, 0.9)
	add_child_autofree(wf)
	wf.apply_sheet_tones("core", "summer", 45.0)
	wf.set_clock(3.0)

	# Verify exact ballistic physics: drop = 4.35 m -> t = sqrt(2 * 4.35 / 9.81) = 0.9417 s.
	var expected_t := sqrt(2.0 * 4.35 / BallisticWaterfall.GRAVITY)
	assert_almost_eq(wf.flight_time, expected_t, 1e-4, "flight time matches sqrt(2h/g)")
	assert_almost_eq(wf.impact_pos.y, -0.35, 1e-4, "impact lands on lower pond surface")
	assert_almost_eq(
		wf.impact_pos.z, brink.z + 2.4 * expected_t, 1e-3, "horizontal throw matches v0 * t"
	)

	# Mid-flight position check at u = 0.5.
	var mid := wf.sample_parabola(0.5)
	assert_almost_eq(mid.y, 4.0 - 0.25 * 4.35, 1e-3, "y(0.5) drops 1/4 of total height")
	assert_almost_eq(mid.z, brink.z + 0.5 * 2.4 * expected_t, 1e-3, "z(0.5) advances half throw")

	# Draw-order contract: Layer 0 (0) < WaterLayer (1) < Curtain (2) < Plunge (3) < Mist (4)
	# < GridOverlay (10).
	assert_lt(0, 1)
	assert_lt(1, wf.curtain_material.render_priority)
	assert_lt(wf.curtain_material.render_priority, wf.plunge_material.render_priority)
	assert_lt(wf.plunge_material.render_priority, wf.mist_material.render_priority)
	assert_lt(wf.mist_material.render_priority, GridOverlay.RENDER_PRIORITY)

	# Verify shader sources enforce depth_draw_never and stay well under Metal's 31-varying cap.
	for path: String in [
		WaterLayer.SHADER_PATH,
		BallisticWaterfall.CURTAIN_SHADER,
		BallisticWaterfall.MIST_SHADER,
		PainterWater.FALL_SHADER,
		CaveOverhangCollar.SHADER_PATH,
	]:
		var src := FileAccess.get_file_as_string(path)
		var varyings := 0
		for line in src.split("\n"):
			if line.strip_edges().begins_with("varying "):
				varyings += 1
		assert_lte(
			varyings, 12, "%s varying count (%d) well below Metal 31 limit" % [path, varyings]
		)
		if path != CaveOverhangCollar.SHADER_PATH:
			assert_string_contains(src, "depth_draw_never", "%s uses depth_draw_never" % path)
			var uses_screen_tex := false
			for line in src.split("\n"):
				var trimmed := line.strip_edges()
				if trimmed.begins_with("uniform ") and trimmed.contains("hint_screen_texture"):
					uses_screen_tex = true
			assert_false(uses_screen_tex, "%s declares no hint_screen_texture" % path)


func test_aqueduct_masonry_builds_trimesh_collision_with_open_arch() -> void:
	var pts := PackedVector2Array([Vector2(-10.0, 0.0), Vector2(10.0, 0.0)])
	var masonry := WaterLayer.build_aqueduct_masonry(pts, 4.2, 1.25, 0.55, 0.45, 0.35, -1.0, 7.5)
	add_child_autofree(masonry)
	await wait_physics_frames(2)
	var space := masonry.get_world_3d().direct_space_state
	# Vertical ray down the center hits aqueduct stone bed at y = 4.2 - 0.55 = 3.65 m.
	var q_bed := PhysicsRayQueryParameters3D.create(
		Vector3(0.0, 8.0, 0.0), Vector3(0.0, -2.0, 0.0), 1
	)
	var hit_bed := space.intersect_ray(q_bed)
	assert_false(hit_bed.is_empty(), "ray hits aqueduct channel bed")
	assert_almost_eq(
		float((hit_bed["position"] as Vector3).y), 3.65, 0.02, "bed height == water_y - bed_depth"
	)
	# Horizontal ray under the central arch (y = 1.0 m) passes freely over the Layer 0 river.
	var q_arch := PhysicsRayQueryParameters3D.create(
		Vector3(0.0, 1.0, -5.0), Vector3(0.0, 1.0, 5.0), 1
	)
	var hit_arch := space.intersect_ray(q_arch)
	assert_true(hit_arch.is_empty(), "open central arch permits clear passage above Layer 0 river")

	# Guard checks: <2 pts or zero-length span returns safely; non-positive basin radii clamp.
	var empty_aq := WaterLayer.build_aqueduct_masonry(
		PackedVector2Array([Vector2.ZERO]), 4.2, 1.25, 0.55
	)
	add_child_autofree(empty_aq)
	assert_eq(empty_aq.get_child_count(), 0, "single-point aqueduct masonry returns safely empty")
	var clamped_basin := WaterLayer.create_basin(
		Vector2.ZERO, -1.0, 0.0, Vector2(1.0, 0.0), 3.0, 0.5, 1
	)
	add_child_autofree(clamped_basin)
	assert_almost_eq(clamped_basin.half_width_m, 0.05, 1e-4, "basin clamps non-positive radii")
