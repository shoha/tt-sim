extends GutTest

## Regression guards for A2:
## - wave_speed uniform presence and active usage in painter_water.gdshader
## - painter_water.gdshader Metal varying budget (<= 8 user / <= 31 total) and hot-path guards
## - TerraWaterField.take() dirty-rect update, patch coalescing and bit-exact parity
## - TerraWaterField._moved_stretch() / _moved_pair() incremental prefix dirtying on river append
## - Live river water_flow_map upload, water_flow_present toggle across all tiles, and AuthoredWater
##   skipping wasted mesh/flow work when drawn == false on Painted TerraSession maps

const WATER_SHADER := "res://painter/shaders/painter_water.gdshader"
const ROOM_INC := "res://painter/shaders/room_water.gdshaderinc"
const METAL_BUILTIN_VARYINGS := 15
const CELLS := Vector2i(24, 24)
const MAX_FRAMES := 600
const FIELD_KEYS: Array[String] = [
	"w", "ew", "depth", "energy", "steep", "shore", "lateral", "flow_u", "foot", "owner"
]


func _count_varyings(path: String) -> int:
	var count := 0
	for line: String in FileAccess.get_file_as_string(path).split("\n"):
		if line.begins_with("varying "):
			count += 1
	return count


func _settle(s: TerraSession, wf: PainterWaterField) -> bool:
	for i in MAX_FRAMES:
		if s.is_ready() and not wf.updating():
			return true
		await get_tree().process_frame
	return s.is_ready() and not wf.updating()


func test_painter_water_wave_speed_uniform_and_usage() -> void:
	var sh := load(WATER_SHADER) as Shader
	assert_not_null(sh, "painter_water.gdshader loads")
	assert_true(sh.get_rid().is_valid(), "painter_water.gdshader compiles")
	var names := PackedStringArray()
	for u: Dictionary in sh.get_shader_uniform_list():
		names.append(str(u["name"]))
	assert_true(names.has("wave_speed"), "wave_speed uniform is declared")
	assert_true(names.has("p_wave_clock"), "p_wave_clock uniform is declared")
	var src := FileAccess.get_file_as_string(WATER_SHADER)
	var wt_at := src.find("float wt()")
	assert_gt(wt_at, -1, "wt() exists")
	var wt_end := src.find("}", wt_at)
	var wt_body := src.substr(wt_at, wt_end - wt_at)
	assert_true(wt_body.contains("p_wave_clock"), "wt() reads continuous p_wave_clock when set")
	assert_true(wt_body.contains("wave_speed"), "wt() falls back to wave_speed-scaled p_clock")
	assert_true(wt_body.contains("p_clock"), "wt() references p_clock fallback")
	assert_true(
		src.contains(
			"room_water(world_pos, sd, frame, framed, lp, INV_VIEW_MATRIX[3].xyz, to_cam, wt(),"
		),
		"room_water sway uses wt()"
	)
	# Arrival must keep reading raw p_clock so rise timings stay independent of Speed slider.
	var arr_at := src.find("float arr_left(")
	var arr_end := src.find("}", arr_at)
	var arr_body := src.substr(arr_at, arr_end - arr_at)
	assert_true(arr_body.contains("p_clock"), "arr_left() uses raw p_clock")
	assert_false(arr_body.contains("wt()"), "arr_left() does not scale arrival by wave_speed")


func test_painter_water_wave_clock_is_continuous_and_pauses_in_place() -> void:
	var host := PainterWater.new()
	assert_true(host.paint(null, {"sheet": "core", "mood": "summer", "elevation": 60.0}))
	var water := host.water_material()
	water.set_shader_parameter(PainterWater.WAVE_SPEED_UNIFORM, PainterWater.WAVE_SPEED_DEFAULT)
	# Setting clock_t pins both raw clock_t and wave_clock_t (render-job probe contract).
	host.clock_t = 10.0
	assert_almost_eq(host.clock_t, 10.0, 1e-6)
	assert_almost_eq(host.wave_clock_t, 10.0, 1e-6)
	# Default speed (0.6): 1:1 advance.
	host.advance_clock(0.5)
	assert_almost_eq(host.clock_t, 10.5, 1e-5)
	assert_almost_eq(host.wave_clock_t, 10.5, 1e-5)
	assert_almost_eq(float(water.get_shader_parameter(PainterWater.WAVE_CLOCK_UNIFORM)), 10.5, 1e-5)
	# Speed raised to 1.8 (3x) at clock_t > 0: advances continuously from 10.5 with zero phase jump.
	water.set_shader_parameter(PainterWater.WAVE_SPEED_UNIFORM, 1.8)
	host.advance_clock(0.2)
	assert_almost_eq(host.clock_t, 10.7, 1e-5)
	assert_almost_eq(host.wave_clock_t, 11.1, 1e-5)
	assert_almost_eq(float(water.get_shader_parameter(PainterWater.WAVE_CLOCK_UNIFORM)), 11.1, 1e-5)
	# Speed lowered to 0.0: pauses in place at 11.1 (never jumps to 0.0 or scrubs backwards).
	water.set_shader_parameter(PainterWater.WAVE_SPEED_UNIFORM, 0.0)
	host.advance_clock(0.5)
	assert_almost_eq(host.clock_t, 11.2, 1e-5, "raw arrival clock still advances")
	assert_almost_eq(host.wave_clock_t, 11.1, 1e-5, "wave_clock_t pauses in place at Speed = 0")
	# Speed raised to 0.3 (0.5x): resumes smoothly forward from 11.1.
	water.set_shader_parameter(PainterWater.WAVE_SPEED_UNIFORM, 0.3)
	host.advance_clock(0.4)
	assert_almost_eq(host.wave_clock_t, 11.3, 1e-5, "wave_clock_t resumes continuously")
	host.release()
	assert_null(
		water.get_shader_parameter(PainterWater.WAVE_CLOCK_UNIFORM),
		"p_wave_clock cleared on release"
	)
	water.set_shader_parameter(PainterWater.WAVE_SPEED_UNIFORM, null)


func test_painter_water_metal_varyings_and_hot_path_guards() -> void:
	var src := FileAccess.get_file_as_string(WATER_SHADER)
	var user_varyings := _count_varyings(WATER_SHADER)
	assert_lte(user_varyings, 8, "painter_water user varyings <= 8 (got %d)" % user_varyings)
	assert_lte(
		user_varyings + METAL_BUILTIN_VARYINGS,
		31,
		(
			"painter_water total Metal varyings <= 31 (got %d)"
			% (user_varyings + METAL_BUILTIN_VARYINGS)
		)
	)
	assert_false(src.contains("v_f0"), "dead v_f0 varying is deleted")
	var lp_at := src.find("if (light_pool_on > 0.0)")
	var stroke_at := src.find("stroke_layer(p,")
	assert_gt(lp_at, -1, "light_pool_on branch exists")
	assert_gt(stroke_at, lp_at, "room water branches before outdoor stroke_layer pass")
	assert_true(
		src.contains("if (sd > RW_WET.y)"),
		"rw_frame is skipped on dry/rim room-water pixels where opaque == 0"
	)
	assert_true(
		src.contains("bool need_lap = !fieldv || (fz > 0.0 &&"),
		"flat field shorelines skip dead shore_foam lap taps and hashes"
	)
	var room_inc := FileAccess.get_file_as_string(ROOM_INC)
	assert_true(
		room_inc.contains("const int RW_CHORD_STEPS = 8;"),
		"rw_reach uses bounded 8-step SDF sphere tracing"
	)


func test_moved_stretch_incremental_prefix_dirties_only_growing_tip() -> void:
	var f := WaterField.new()
	f.size = Vector2i(1001, 1001)
	f.origin = Vector2(-125.0, -125.0)
	f.step = Vector2(0.25, 0.25)
	var pts_a := PackedFloat32Array()
	var chute_a := PackedFloat32Array()
	for k in 300:
		pts_a.append_array([-100.0 + k * 0.6, 0.0])
		chute_a.append(2.0 - k * 0.005)
	var pts_b := pts_a.duplicate()
	var chute_b := chute_a.duplicate()
	for k in range(300, 304):
		pts_b.append_array([-100.0 + k * 0.6, 0.0])
		chute_b.append(2.0 - k * 0.005)
	var rec_a := {"id": 1, "hw": 2.0, "depth": 0.5, "pts": pts_a, "chute": chute_a}
	var rec_b := {"id": 1, "hw": 2.0, "depth": 0.5, "pts": pts_b, "chute": chute_b}
	var whole := TerraWaterField._moved_stretch(rec_b, {}, f)
	var stretch_inc := TerraWaterField._moved_stretch(rec_b, rec_a, f)
	var pair_inc := TerraWaterField._moved_pair(rec_a, rec_b, f)
	assert_true(stretch_inc.has_area(), "appending points produces a non-empty dirty rect")
	assert_lt(
		stretch_inc.size.x * 6,
		whole.size.x,
		(
			"_moved_stretch dirties only the growing tip (%d cols vs whole %d)"
			% [stretch_inc.size.x, whole.size.x]
		)
	)
	assert_lt(
		pair_inc.size.x * 6,
		whole.size.x,
		(
			"_moved_pair dirties only the growing tip (%d cols vs whole %d)"
			% [pair_inc.size.x, whole.size.x]
		)
	)
	# Changing river half-width still dirties the full river.
	var rec_wide := rec_b.duplicate()
	rec_wide["hw"] = 3.0
	var wide_rect := TerraWaterField._moved_stretch(rec_wide, rec_a, f)
	assert_eq(wide_rect.size.x, whole.size.x + 8, "hw change dirties the full river")
	# _moved_own_falls catches fall_w change on an unchanged fall even when a second fall is added.
	var f0 := PackedFloat32Array([-60.0, 0.0, 1.0, 0.0, 2.0, 0.5, 2.0])
	var f1 := PackedFloat32Array([40.0, 0.0, 1.0, 0.0, 1.5, 0.0, 2.0])
	var ra_f := {"own_falls": f0, "fall_w": PackedFloat32Array([0.4])}
	var rb_f := {"own_falls": f0 + f1, "fall_w": PackedFloat32Array([0.9, 0.2])}
	var own_rect := TerraWaterField._moved_own_falls(
		ra_f, rb_f, PackedFloat32Array([2.0]), PackedFloat32Array([3.0]), 2.0, f
	)
	var c0 := Vector2i((Vector2(-60.0, 0.0) - f.origin) / f.step)
	var c1 := Vector2i((Vector2(40.0, 0.0) - f.origin) / f.step)
	assert_true(own_rect.has_point(c0), "unchanged fall with changed fall_w is dirtied")
	assert_true(own_rect.has_point(c1), "newly added fall is dirtied")


func test_terra_water_field_take_dirty_rect_and_incremental_river_parity() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(64, 64)
	doc.cell_size_m = 1.5
	doc.sample_spacing_m = 0.25
	var nx := doc.samples_x()
	var nz := doc.samples_z()
	doc.heights.resize(nx * nz)
	var gd := TerraCore.grid_for(doc)
	var derive := TerraCore.make_derive_grid(gd["size"], gd["extent"])
	derive.set_prim(1, TerraCore.PLANE, PackedFloat32Array([2.0, -0.01, 0.0]))
	var pts := PackedFloat32Array([2.0, 0.5, 1.0])
	var x := -36.0
	while x <= 20.0:
		pts.append_array([x, 4.0 * sin(x * 0.08)])
		x += 0.6
	derive.set_prim(10, TerraCore.RIVER_DRAWN, pts)
	derive.derive_full()
	var wf := TerraWaterField.new()
	var took0 := wf.take(derive, doc)
	wf.update_from(took0["snap"], doc, took0["rect"])
	# Unchanged derive with empty dirty hints returns empty rect and empty patches.
	var idle := wf.take(derive, doc, Rect2i(), Rect2i())
	assert_false(
		(idle["rect"] as Rect2i).has_area(), "empty hints + unchanged records -> empty rect"
	)
	assert_true((idle["snap"]["patches"] as Array).is_empty(), "idle take copies zero patches")
	# Held extension of the river tip by 2.4 m using derive's h2_rect / wl_rect.
	derive.set_held(true)
	var pts2 := pts.duplicate()
	for k in range(1, 5):
		var xx := 20.0 + k * 0.6
		pts2.append_array([xx, 4.0 * sin(xx * 0.08)])
	derive.set_prim(10, TerraCore.RIVER_DRAWN, pts2)
	var res: Dictionary = derive.derive()
	var h2_doc := TerraBridge.doc_rect(res.get("h2_rect", Rect2i()))
	var wl_doc := TerraBridge.doc_rect(res.get("wl_rect", Rect2i()))
	var took1 := wf.take(derive, doc, h2_doc, wl_doc)
	var rect1: Rect2i = took1["rect"]
	assert_true(rect1.has_area(), "held extension dirties the tip")
	assert_false(
		(took1["snap"] as Dictionary).has("h"), "incremental take sends patches, not full h"
	)
	var full_span := int(ceil(58.4 / doc.sample_step().x))
	assert_lt(
		rect1.size.x * 2,
		full_span,
		(
			"held extension rect (%d cols) is much narrower than full river (%d cols)"
			% [rect1.size.x, full_span]
		)
	)
	wf.update_from(took1["snap"], doc, rect1)
	var fresh1 := TerraWaterField.build(derive, doc)
	for key in FIELD_KEYS:
		assert_true(wf.field.get(key) == fresh1.field.get(key), "step 1 %s equals full build" % key)
	assert_true(wf.flow == fresh1.flow, "step 1 flow equals full build")
	# Two consecutive takes coalesced via merge_snap() before one update_from() also equal build.
	var pts3 := pts2.duplicate()
	for k in range(5, 8):
		var xx := 20.0 + k * 0.6
		pts3.append_array([xx, 4.0 * sin(xx * 0.08)])
	derive.set_prim(10, TerraCore.RIVER_DRAWN, pts3)
	var res2: Dictionary = derive.derive()
	var took2 := wf.take(
		derive,
		doc,
		TerraBridge.doc_rect(res2.get("h2_rect", Rect2i())),
		TerraBridge.doc_rect(res2.get("wl_rect", Rect2i()))
	)
	var pts4 := pts3.duplicate()
	for k in range(8, 11):
		var xx := 20.0 + k * 0.6
		pts4.append_array([xx, 4.0 * sin(xx * 0.08)])
	derive.set_prim(10, TerraCore.RIVER_DRAWN, pts4)
	var res3: Dictionary = derive.derive()
	var took3 := wf.take(
		derive,
		doc,
		TerraBridge.doc_rect(res3.get("h2_rect", Rect2i())),
		TerraBridge.doc_rect(res3.get("wl_rect", Rect2i()))
	)
	var merged_snap := TerraWaterField.merge_snap(took2["snap"], took3["snap"])
	var merged_rect := MaskBrush.merge_rect(took2["rect"], took3["rect"])
	wf.update_from(merged_snap, doc, merged_rect)
	var fresh3 := TerraWaterField.build(derive, doc)
	for key in FIELD_KEYS:
		assert_true(wf.field.get(key) == fresh3.field.get(key), "coalesced %s equals build" % key)
	assert_true(wf.flow == fresh3.flow, "coalesced flow equals build")


func test_live_river_flow_upload_tile_toggle_and_authored_water_skip() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([1.0, -0.005, 0.0]))
	terra.add(TerraCore.POND_DABS, PackedFloat32Array([0.6, -8.0, -8.0, -6.0, -6.0, 3.0]))
	var doc := MapDocument.create_flat(CELLS, "grass", "flow_test", 1)
	doc.terra = terra
	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child(root)
	var session := root.get_node("TerraSession") as TerraSession
	var water := root.get_node(AuthoredWater.NODE_NAME) as AuthoredWater
	var mat := ShaderMaterial.new()
	mat.shader = load(WATER_SHADER) as Shader
	var wf := PainterWaterField.new()
	assert_true(wf.attach(root, mat), "PainterWaterField attaches to pond-only TerraSession map")
	assert_true(water.derived, "AuthoredWater is derived beside TerraSession")
	assert_false(water.drawn, "AuthoredWater.drawn is false while Painted field draws")
	assert_not_null(wf._tiles, "source mode uses tiled meshes")
	assert_gt(wf._tiles.nodes.size(), 0, "pond created active tiles")
	for tile_node: MeshInstance3D in wf._tiles.nodes.values():
		assert_false(
			bool(tile_node.get_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM)),
			"pond-only tile starts with water_flow_present == false"
		)
	assert_null(
		mat.get_shader_parameter(WaterGlbUtils.FLOW_MAP_PARAM),
		"pond-only map uploads no water_flow_map"
	)
	# AuthoredWater.refresh_map skips WaterMeshBuilder + WaterFlowBaker when drawn == false and
	# clears stale doc.water_flow when no rivers exist so saves do not keep stale water_flow.png.
	doc.water_flow = PackedByteArray([128, 128, 128, 128, 128, 128, 128, 128])
	doc.water_flow_size = Vector2i(2, 2)
	doc.water_flow_stamp = "0123456789abcdef"
	AuthoredWater.refresh_map(root, doc, true)
	water.finish_refresh()
	assert_eq(water.last_bake_usec, 0, "AuthoredWater skips WaterFlowBaker when drawn == false")
	assert_null(water.get_mesh_instance(), "no discarded surface mesh built when drawn == false")
	assert_null(water.get_falls_instance(), "no discarded falls mesh built when drawn == false")
	assert_eq(
		water.levels.size(), doc.sample_count(), "levels still populated for GroundHeightField"
	)
	assert_true(doc.water_flow.is_empty(), "stale water_flow cleared when no rivers remain")
	assert_eq(doc.water_flow_size, Vector2i.ZERO, "stale water_flow_size cleared")
	assert_eq(doc.water_flow_stamp, "", "stale water_flow_stamp cleared")
	# Add a live river (doc.water_flow remains empty; live flow comes straight from TerraWaterField).
	doc.water_flow = PackedByteArray()
	doc.water_flow_size = Vector2i.ZERO
	var river_data := PackedFloat32Array([1.8, 0.5, 1.0])
	for k in 20:
		river_data.append_array([-12.0 + k * 1.2, 6.0])
	var rid := session.apply({"op": "add", "kind": TerraCore.RIVER_DRAWN, "data": river_data})
	assert_gt(rid, 0, "river primitive added")
	assert_true(await _settle(session, wf), "river landing settles")
	var flow_tex := mat.get_shader_parameter(WaterGlbUtils.FLOW_MAP_PARAM) as ImageTexture
	assert_not_null(
		flow_tex, "live river immediately uploads TerraWaterField.flow to water_flow_map"
	)
	assert_eq(Vector2i(flow_tex.get_size()), wf.field.size, "flow texture matches field grid")
	var img := flow_tex.get_image()
	assert_eq(img.get_data(), wf.source.flow, "uploaded flow pixels match TerraWaterField.flow")
	var moving := 0
	var raw := wf.source.flow
	for i in range(0, raw.size(), 2):
		if absi(int(raw[i]) - 128) > 4 or absi(int(raw[i + 1]) - 128) > 4:
			moving += 1
	assert_gt(moving, 20, "river flow map holds non-still directional vectors")
	assert_gt(wf._tiles.nodes.size(), 1, "pond + river tiles active")
	for tile_node: MeshInstance3D in wf._tiles.nodes.values():
		assert_true(
			bool(tile_node.get_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM)),
			"every active tile (including pre-existing pond tile) enables water_flow_present"
		)
	# Remove the river: remaining pond tiles flip water_flow_present back to false and flow clears.
	assert_eq(session.apply({"op": "remove", "id": rid}), rid, "river removed")
	assert_true(await _settle(session, wf), "river removal settles")
	assert_gt(wf._tiles.nodes.size(), 0, "pond tiles remain after river removal")
	for tile_node: MeshInstance3D in wf._tiles.nodes.values():
		assert_false(
			bool(tile_node.get_instance_shader_parameter(WaterGlbUtils.FLOW_PRESENT_PARAM)),
			"remaining pond tile flips water_flow_present back to false"
		)
	assert_null(
		mat.get_shader_parameter(WaterGlbUtils.FLOW_MAP_PARAM),
		"water_flow_map cleared after last river removed"
	)
	wf.detach()
	assert_true(water.drawn, "detach restores AuthoredWater.drawn")
	water.finish_refresh()
	assert_not_null(water.get_mesh_instance(), "Classic/drawn surface returns on detach")
	root.free()
