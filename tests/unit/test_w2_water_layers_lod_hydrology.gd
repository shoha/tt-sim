extends GutTest

## Regression, parity, and benchmark suite for W2:
## 1. Pure C++17 Priority-Flood spring/basin hydrology (`water_hydrology_core.{h,cpp}` via
##    TTWaterBodiesNative) + bit-exact GDScript fallback, saddle fill, dam breach re-routing,
##    version() capability validation & mismatch fallback, and < 10 ms @ 512x512 benchmark.
## 2. Elevated WaterLayer & BallisticWaterfall persistence inside MapWaterIO (splines.json with
##    strict MapDocumentIO._integer/_number validation, hostile JSON refusal, legacy compat).
## 3. PainterWater auto-toning from core.sheet, shared continuous wave_clock_t, WaterRippleRegistry
##    elevation filtering (abs(token.y - layer.level_y) < 1.2 m in both directions), and clean
##    detach/teardown on map switch & release.
## 4. WaterToolPane & WaterEditor Elevated Pool/Waterfall & Spring/Fill Basin authoring + undo/redo.
## 5. Coarse 2x2 & far 4x4 PainterWaterTiles LOD merging (>= 4x draw-call reduction at mid-far,
##    16x at overview), hysteresis, live dirty updates, exact triangle conservation & clean detach.

const TEMP_DIR := "user://test_w2_water_layers_lod_hydrology"
const METAL_BUILTIN_VARYINGS := 15
const WATER_SHADERS: Array[String] = [
	"res://painter/shaders/painter_water.gdshader",
	"res://painter/shaders/painter_water_layer.gdshader",
	"res://painter/shaders/painter_ballistic_waterfall.gdshader",
	"res://painter/shaders/painter_waterfall.gdshader",
	"res://painter/shaders/painter_waterfall_mist.gdshader",
]

var _water_shader: Shader = null
var _fall_shader: Shader = null


func before_all() -> void:
	DirAccess.make_dir_recursive_absolute(TEMP_DIR)


func after_all() -> void:
	var dir := DirAccess.open(TEMP_DIR)
	if dir != null:
		for file_name in dir.get_files():
			dir.remove(file_name)
	DirAccess.remove_absolute(TEMP_DIR)


func before_each() -> void:
	WaterBodiesNative.force_gdscript = false
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	WaterRippleRegistry.clear()
	PainterSheet.clear_cache()
	_water_shader = WaterGlbUtils.water_material().shader
	_fall_shader = AuthoredWater.fall_material().shader


func after_each() -> void:
	WaterBodiesNative.force_gdscript = false
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	WaterRippleRegistry.clear()
	WaterGlbUtils.water_material().shader = _water_shader
	AuthoredWater.fall_material().shader = _fall_shader


func _make_bowl_heights(
	nx: int, nz: int, cx: int, cz: int, east_notch: float, south_notch: float
) -> PackedFloat32Array:
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	for z in nz:
		for x in nx:
			var r_inf := maxi(absi(x - cx), absi(z - cz))
			var elev := 0.0
			if r_inf < 8:
				elev = 0.5 * float(r_inf)
			elif r_inf == 8:
				elev = 10.0
			else:
				elev = maxf(0.0, 3.0 - 0.35 * float(r_inf - 8))
			h[z * nx + x] = elev
	h[cz * nx + (cx + 8)] = east_notch
	h[(cz + 8) * nx + cx] = south_notch
	return h


func _make_bowl_doc(east_notch: float = 4.0, south_notch: float = 6.5) -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(12, 12), "grass_meadow", "w2", 7)
	var nx := doc.samples_x()
	var nz := doc.samples_z()
	@warning_ignore("integer_division")
	var cx := nx / 2
	@warning_ignore("integer_division")
	var cz := nz / 2
	doc.heights = _make_bowl_heights(nx, nz, cx, cz, east_notch, south_notch)
	return doc


func _make_synthetic_tile_built(tx: int, tz: int, tile_size_m: float = 8.0) -> Dictionary:
	# 2 triangles per tile on a world-positioned horizontal quad at y = 0.0 in WaterFieldMesh format.
	var x0 := float(tx) * tile_size_m
	var z0 := float(tz) * tile_size_m
	var x1 := x0 + tile_size_m
	var z1 := z0 + tile_size_m
	var verts := PackedVector3Array(
		[
			Vector3(x0, 0.0, z0),
			Vector3(x1, 0.0, z0),
			Vector3(x0, 0.0, z1),
			Vector3(x1, 0.0, z1),
		]
	)
	var norms := PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP, Vector3.UP])
	var uvs := PackedVector2Array(
		[Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(0.0, 1.0), Vector2(1.0, 1.0)]
	)
	var c0 := PackedFloat32Array()
	var c1 := PackedFloat32Array()
	var c2 := PackedFloat32Array()
	for _k in 4:
		c0.append_array([0.8, 0.2, 2.0, 0.0])
		c1.append_array([0.0, WaterFieldMesh.FIELD_FLAG, 0.0, 0.0])
		c2.append_array([0.8, 0.0, 0.0, 0.0])
	var indices := PackedInt32Array([0, 1, 2, 1, 3, 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_CUSTOM0] = c0
	arrays[Mesh.ARRAY_CUSTOM1] = c1
	arrays[Mesh.ARRAY_CUSTOM2] = c2
	arrays[Mesh.ARRAY_INDEX] = indices
	return {
		"arrays": arrays,
		"aabb": AABB(Vector3(x0, -0.1, z0), Vector3(tile_size_m, 0.2, tile_size_m)),
		"vertices": 4,
		"triangles": 2,
	}


func _empty_tile_built() -> Dictionary:
	return {"arrays": [], "aabb": AABB(), "vertices": 0, "triangles": 0}


# --- 1. Priority-Flood Hydrology: Saddle Fill, Dam Breach, Parity, Version & Benchmark ---


func test_priority_flood_saddle_fill_dam_breach_and_native_gdscript_parity() -> void:
	var nx := 33
	var nz := 33
	var cx := 16
	var cz := 16
	var h := _make_bowl_heights(nx, nz, cx, cz, 4.0, 6.5)
	var args := {
		"heights": h,
		"size": Vector2i(nx, nz),
		"origin": Vector2(-8.0, -8.0),
		"step": Vector2(0.5, 0.5),
		"seed": Vector2i(cx, cz),
	}

	WaterBodiesNative.force_gdscript = false
	var native_res := WaterHydrology.solve_spring_basin(args)
	WaterBodiesNative.force_gdscript = true
	var gd_res := WaterHydrology.solve_spring_basin(args)
	WaterBodiesNative.force_gdscript = false

	# Exact parity between C++17 native and GDScript fallback across every output field.
	assert_true(native_res["valid"] and gd_res["valid"], "both native and GDScript valid")
	assert_true(native_res["has_basin"] and gd_res["has_basin"], "enclosed bowl detected")
	assert_true(native_res["spills_over"] and gd_res["spills_over"], "fills to spill saddle")
	assert_almost_eq(float(native_res["saddle_y"]), 4.0, 1e-6, "exact lowest saddle 4.0 m")
	assert_almost_eq(
		float(native_res["surface_y"]), float(gd_res["surface_y"]), 1e-6, "surface_y parity"
	)
	assert_eq(native_res["saddle_cell"], Vector2i(cx + 8, cz), "saddle sits at east notch")
	assert_eq(native_res["saddle_cell"], gd_res["saddle_cell"], "saddle_cell parity")
	assert_eq(int(native_res["flooded_count"]), 225, "exact 15x15 = 225 flooded cells")
	assert_eq(native_res["flooded_count"], gd_res["flooded_count"], "flooded_count parity")
	assert_eq(native_res["bounds"], gd_res["bounds"], "bounds parity")
	assert_true(
		(
			(native_res["flooded_mask"] as PackedByteArray)
			== (gd_res["flooded_mask"] as PackedByteArray)
		),
		"flooded_mask bit-exact parity"
	)
	assert_eq(
		(native_res["spill_path"] as PackedVector2Array).size(),
		(gd_res["spill_path"] as PackedVector2Array).size(),
		"spill_path length parity"
	)
	assert_gt((native_res["spill_path"] as PackedVector2Array).size(), 4, "spill path exits")

	# Dam breach: carve south wall (z = cz+4..cz+8) down to 2.0 m -> lake drains & re-routes south.
	for z in range(cz + 4, cz + 9):
		h[z * nx + cx] = 2.0
	for z in range(cz + 9, nz):
		h[z * nx + cx] = maxf(0.0, 1.8 - 0.2 * float(z - (cz + 9)))
	args["heights"] = h

	var breach_native := WaterHydrology.solve_spring_basin(args)
	WaterBodiesNative.force_gdscript = true
	var breach_gd := WaterHydrology.solve_spring_basin(args)
	WaterBodiesNative.force_gdscript = false

	assert_almost_eq(float(breach_native["surface_y"]), 2.0, 1e-6, "dam breach drains to 2.0 m")
	assert_eq(int(breach_native["flooded_count"]), 49, "breached lake shrinks to 7x7 = 49 cells")
	assert_gt((breach_native["saddle_cell"] as Vector2i).y, cz, "saddle moves to south breach")
	assert_true(
		(
			(breach_native["flooded_mask"] as PackedByteArray)
			== (breach_gd["flooded_mask"] as PackedByteArray)
		),
		"breached dam native vs GDScript mask bit-exact parity"
	)


func test_hydrology_version_capability_validation_and_512x512_benchmark() -> void:
	if not WaterBodiesNative.available():
		pending("TTWaterBodiesNative not loaded")
		return
	assert_true(
		WaterBodiesNative.hydrology_active(), "hydrology capability active on matching version"
	)
	assert_true(
		WaterBodiesNative.version().contains(WaterBodiesNative.CAPABILITY_HYDROLOGY),
		"version stamp exposes hydrology capability token"
	)

	# Simulate stale v2 binary lacking `hydrology` -> must fall back cleanly to GDScript!
	WaterBodiesNative.expected_version = "ttwater 2 cut bodies rgba16f_tiles flow_sdf debris"
	WaterBodiesNative.reset_cache()
	assert_false(WaterBodiesNative.available(), "mismatched version disables native")
	assert_false(WaterBodiesNative.hydrology_active(), "mismatched version disables hydrology")
	var tiny_h := _make_bowl_heights(21, 21, 10, 10, 4.0, 6.0)
	var fallback := WaterHydrology.solve_spring_basin(
		{"heights": tiny_h, "size": Vector2i(21, 21), "seed": Vector2i(10, 10)}
	)
	assert_true(fallback["valid"] and fallback["has_basin"], "stale binary falls back to GDScript")
	WaterBodiesNative.expected_version = WaterBodiesNative.EXPECTED_VERSION
	WaterBodiesNative.reset_cache()
	assert_true(WaterBodiesNative.hydrology_active(), "restored version re-enables native")

	# 512x512 Priority-Flood benchmark (native vs GDScript).
	var nx := 512
	var nz := 512
	var h := PackedFloat32Array()
	h.resize(nx * nz)
	for z in nz:
		var dz := float(z - 256)
		var row := z * nx
		for x in nx:
			var dx := float(x - 256)
			var r := sqrt(dx * dx + dz * dz)
			var elev := (
				(r / 90.0) * 8.0
				if r < 90.0
				else (12.0 if r < 110.0 else maxf(0.0, 5.0 - (r - 110.0) * 0.03))
			)
			elev += 0.35 * sin(float(x) * 0.07) * cos(float(z) * 0.07)
			h[row + x] = elev
	for x in range(315, 376):
		h[256 * nx + x] = 5.5 if x <= 345 else (5.5 - 0.08 * float(x - 345))

	var bench_args := {
		"heights": h,
		"size": Vector2i(nx, nz),
		"origin": Vector2(-256.0, -256.0),
		"step": Vector2(1.0, 1.0),
		"seed": Vector2i(256, 256),
	}
	var best_native_ms := INF
	var res_n := {}
	for _i in 3:
		var t0 := Time.get_ticks_usec()
		res_n = WaterHydrology.solve_spring_basin(bench_args)
		var ms := float(Time.get_ticks_usec() - t0) / 1000.0
		best_native_ms = minf(best_native_ms, ms)

	WaterBodiesNative.force_gdscript = true
	var t0_gd := Time.get_ticks_usec()
	var res_gd := WaterHydrology.solve_spring_basin(bench_args)
	var gd_ms := float(Time.get_ticks_usec() - t0_gd) / 1000.0
	WaterBodiesNative.force_gdscript = false

	assert_true(res_n["valid"] and res_n["has_basin"], "512x512 native solve valid")
	assert_almost_eq(float(res_n["saddle_y"]), 5.5, 0.01, "512x512 saddle hits 5.5 m")
	assert_eq(res_n["flooded_count"], res_gd["flooded_count"], "512x512 native == GDScript count")
	assert_lt(
		best_native_ms,
		TimingBudget.limit(10.0),
		"512x512 native Priority-Flood < 10 ms (got %.2f ms)" % best_native_ms
	)
	(
		gut
		. p(
			(
				"W2 Priority-Flood 512x512: native=%.2f ms, gdscript=%.2f ms (%.1fx speedup, flooded=%d)"
				% [
					best_native_ms,
					gd_ms,
					gd_ms / maxf(best_native_ms, 0.001),
					int(res_n["flooded_count"])
				]
			)
		)
	)


# --- 2. WaterLayer & BallisticWaterfall Persistence & Hostile JSON Validation ---


func test_elevated_water_persistence_round_trip_and_legacy_compat() -> void:
	# Elevated-only map (zero Layer 0 water_bodies) still serializes & round-trips through ZIP!
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "w2", 42)
	var layers: Array[Dictionary] = [
		{
			"id": 1,
			"kind": "ribbon",
			"layer_index": 1,
			"level_y": 4.2,
			"depth_m": 0.55,
			"half_width_m": 1.25,
			"flow_speed": 1.4,
			"energy": 0.4,
			"points": [[-8.0, 0.0], [0.0, 0.0], [8.0, 0.0]],
			"with_masonry": true,
		},
		{
			"id": 2,
			"kind": "basin",
			"layer_index": 2,
			"level_y": 6.0,
			"depth_m": 0.5,
			"flow_speed": 0.45,
			"energy": 0.25,
			"center": [5.0, -4.0],
			"radius_x": 2.4,
			"radius_z": 1.8,
			"outflow_dir": [0.0, 1.0],
		},
	]
	var falls: Array[Dictionary] = [
		{
			"id": 1,
			"brink": [5.0, 6.0, -2.2],
			"launch_dir": [0.0, 1.0],
			"launch_speed": 2.4,
			"brink_width": 2.2,
			"plunge_y": -0.25,
			"energy": 0.9,
		},
	]
	MapWaterIO.set_water_layers(doc, layers)
	MapWaterIO.set_ballistic_waterfalls(doc, falls)

	var path := TEMP_DIR.path_join("elevated_water.ttmap")
	assert_eq(MapDocumentIO.write(doc, path), OK, "elevated-only map writes cleanly")
	var loaded := MapDocumentIO.read(path)
	assert_eq(loaded["warnings"], PackedStringArray(), "clean round-trip has zero warnings")
	var read_doc: MapDocument = loaded["document"]
	assert_not_null(read_doc)
	var read_layers := MapWaterIO.water_layers_of(read_doc)
	var read_falls := MapWaterIO.ballistic_waterfalls_of(read_doc)
	assert_eq(read_layers.size(), 2, "both elevated WaterLayers restored")
	assert_eq(String(read_layers[0]["kind"]), "ribbon")
	assert_true(bool(read_layers[0].get("with_masonry", false)), "masonry flag preserved")
	assert_almost_eq(float(read_layers[0]["level_y"]), 4.2, 1e-5)
	assert_eq(String(read_layers[1]["kind"]), "basin")
	assert_eq(read_falls.size(), 1, "BallisticWaterfall restored")
	assert_almost_eq(float(read_falls[0]["launch_speed"]), 2.4, 1e-5)
	assert_almost_eq(float(read_falls[0]["plunge_y"]), -0.25, 1e-5)

	# Backward compatibility: legacy splines.json without elevated keys loads with 0 warnings,
	# and a document without elevated water writes neither extra key.
	var plain := MapDocument.create_flat(Vector2i(12, 12), "grass_meadow", "w2", 1)
	plain.water_bodies.append(WaterBody.pond(1, WaterBody.Depth.WAIST, -0.5))
	var packed := MapDocumentIO.serialize(plain)
	assert_eq(packed["error"], "")
	var splines_json: Dictionary = JSON.parse_string(
		(packed["entries"][MapWaterIO.SPLINES_ENTRY] as PackedByteArray).get_string_from_utf8()
	)
	assert_false(splines_json.has("water_layers"), "no water_layers key when empty")
	assert_false(splines_json.has("ballistic_waterfalls"), "no ballistic_waterfalls key when empty")
	var parsed := MapDocumentIO.parse(packed["entries"])
	assert_eq(parsed["warnings"], PackedStringArray(), "legacy splines loads with 0 warnings")
	assert_true(MapWaterIO.water_layers_of(parsed["document"]).is_empty())
	assert_true(MapWaterIO.ballistic_waterfalls_of(parsed["document"]).is_empty())


func _basin_json(overrides: Dictionary = {}) -> Dictionary:
	var d := {
		"id": 1,
		"kind": "basin",
		"layer_index": 1,
		"level_y": 3.0,
		"depth_m": 0.5,
		"flow_speed": 0.5,
		"energy": 0.25,
		"center": [0, 0],
		"radius_x": 1.5,
		"radius_z": 1.5,
		"outflow_dir": [0, 1],
	}
	d.merge(overrides, true)
	return d


func _fall_json(overrides: Dictionary = {}) -> Dictionary:
	var d := {
		"id": 1,
		"brink": [0, 4, 0],
		"launch_dir": [0, 1],
		"launch_speed": 2.0,
		"brink_width": 2.0,
		"plunge_y": 0.0,
		"energy": 0.8,
	}
	d.merge(overrides, true)
	return d


func test_hostile_elevated_water_json_strict_validation_refusal() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "w2", 3)
	var base_entries: Dictionary = MapDocumentIO.serialize(doc)["entries"]

	var hostile_layers := [
		42,
		_basin_json({"id": true}),
		_basin_json({"id": 1.5}),
		_basin_json({"id": 2, "kind": "ocean"}),
		_basin_json({"id": 3, "layer_index": 99}),
		_basin_json({"id": 4, "level_y": "5.0"}),
		_basin_json({"id": 5, "level_y": 9999.0}),
		_basin_json({"id": 6, "center": [999, 0]}),
		_basin_json({"id": 11, "outflow_dir": [1e40, 0.0]}),
		_basin_json({"id": 12, "outflow_dir": [1e20, 0.0]}),
		{
			"id": 7,
			"kind": "ribbon",
			"layer_index": 1,
			"level_y": 3.0,
			"depth_m": 0.5,
			"half_width_m": 1.0,
			"flow_speed": 1.0,
			"energy": 0.3,
			"points": [[0, 0]],
		},
		{
			"id": 8,
			"kind": "ribbon",
			"layer_index": 1,
			"level_y": 3.0,
			"depth_m": 0.5,
			"half_width_m": 1.0,
			"flow_speed": 1.0,
			"energy": 0.3,
			"points": [[0, 0], [2, 0]],
			"with_masonry": "yes",
		},
		_basin_json({"id": 10}),
		_basin_json({"id": 10, "level_y": 4.0}),
	]
	var hostile_falls := [
		"bad",
		_fall_json({"id": 0}),
		_fall_json({"id": 2, "brink": [0, 2, 0], "plunge_y": 3.0}),
		_fall_json({"id": 3, "launch_dir": [0, 0]}),
		_fall_json({"id": 4, "launch_speed": true}),
		_fall_json({"id": 5, "launch_dir": [1e40, 0.0]}),
		_fall_json({"id": 6, "launch_dir": [1e20, 0.0]}),
		_fall_json({"id": 9}),
	]
	var entries := base_entries.duplicate()
	entries[MapWaterIO.SPLINES_ENTRY] = (
		JSON
		. stringify(
			{
				"version": 1,
				"bodies": [],
				"water_layers": hostile_layers,
				"ballistic_waterfalls": hostile_falls,
			}
		)
		. to_utf8_buffer()
	)
	var parsed := MapDocumentIO.parse(entries)
	assert_not_null(parsed["document"], "hostile water entries never crash map load")
	assert_eq(MapWaterIO.water_layers_of(parsed["document"]).size(), 1, "only valid layer kept")
	assert_eq(int(MapWaterIO.water_layers_of(parsed["document"])[0]["id"]), 10)
	assert_eq(
		MapWaterIO.ballistic_waterfalls_of(parsed["document"]).size(), 1, "only valid fall kept"
	)
	assert_eq(int(MapWaterIO.ballistic_waterfalls_of(parsed["document"])[0]["id"]), 9)
	assert_gt((parsed["warnings"] as PackedStringArray).size(), 10, "every hostile entry warned")

	# Writer refuses invalid elevated records cleanly.
	(
		MapWaterIO
		. set_ballistic_waterfalls(
			doc,
			[
				{
					"id": 1,
					"brink": [0.0, 1.0, 0.0],
					"launch_dir": [0.0, 1.0],
					"launch_speed": 2.0,
					"brink_width": 2.0,
					"plunge_y": 2.0,
					"energy": 0.8,
				}
			]
		)
	)
	var bad_write := MapDocumentIO.serialize(doc)
	assert_ne(bad_write["error"], "", "writer refuses upward waterfall")
	assert_true((bad_write["entries"] as Dictionary).is_empty())


# --- 3. PainterWater Elevated Wiring, Auto-Toning, Clock & Elevation-Filtered Ripples ---


func test_painter_water_attaches_tones_clocks_and_tears_down_elevated_water() -> void:
	var doc_a := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "w2", 11)
	(
		MapWaterIO
		. set_water_layers(
			doc_a,
			[
				{
					"id": 1,
					"kind": "ribbon",
					"layer_index": 1,
					"level_y": 4.2,
					"depth_m": 0.55,
					"half_width_m": 1.25,
					"flow_speed": 1.2,
					"energy": 0.35,
					"points": [[-6.0, 0.0], [6.0, 0.0]],
				}
			]
		)
	)
	(
		MapWaterIO
		. set_ballistic_waterfalls(
			doc_a,
			[
				{
					"id": 1,
					"brink": [6.0, 4.2, 0.0],
					"launch_dir": [1.0, 0.0],
					"launch_speed": 2.2,
					"brink_width": 2.2,
					"plunge_y": 0.0,
					"energy": 0.85,
				}
			]
		)
	)
	var map_a := Node3D.new()
	map_a.name = "LevelMapA"
	add_child_autofree(map_a)
	map_a.add_child(AuthoredTerrain.create(doc_a))

	var pw := PainterWater.new()
	assert_true(pw.paint(map_a, {"sheet": "core", "mood": "summer", "elevation": 55.0}))
	assert_eq(pw.elevated_layers().size(), 1, "elevated WaterLayer built under map_a")
	assert_eq(pw.elevated_waterfalls().size(), 1, "BallisticWaterfall built under map_a")
	assert_eq(WaterRippleRegistry.registered_layer_count(), 1, "WaterLayer registered with ripples")

	# Auto-toning matches PainterWater.tones(core, summer, 55.0).
	var sheet := PainterSheet.load_sheet("core")
	var summer_tones := PainterWater.tones(sheet, "summer", 55.0)
	var layer := pw.elevated_layers()[0]
	var wf := pw.elevated_waterfalls()[0]
	assert_eq(layer.material.get_shader_parameter(&"p_mid"), summer_tones[&"p_mid"])
	assert_eq(wf.curtain_material.get_shader_parameter(&"p_foam"), summer_tones[&"p_foam"])

	# Re-toning on mood change updates elevated WaterLayer & BallisticWaterfall in place.
	pw.paint(map_a, {"sheet": "core", "mood": "dusk", "elevation": 10.0})
	var dusk_tones := PainterWater.tones(sheet, "dusk", 10.0)
	assert_eq(layer.material.get_shader_parameter(&"p_mid"), dusk_tones[&"p_mid"])
	assert_eq(wf.plunge_material.get_shader_parameter(&"p_shallow"), dusk_tones[&"p_shallow"])

	# Continuous shared wave_clock_t propagates to Layer 0, WaterLayer, and BallisticWaterfall.
	pw.water_material().set_shader_parameter(&"wave_speed", 1.2)
	pw.clock_t = 2.0
	pw.advance_clock(0.5)  # rate = 1.2 / 0.6 = 2.0 -> wave_clock_t = 2.0 + 1.0 = 3.0
	assert_almost_eq(pw.wave_clock_t, 3.0, 1e-4)
	assert_almost_eq(float(layer.material.get_shader_parameter(&"p_clock")), 3.0, 1e-4)
	assert_almost_eq(float(wf.curtain_material.get_shader_parameter(&"p_clock")), 3.0, 1e-4)
	assert_almost_eq(float(wf.mist_material.get_shader_parameter(&"p_clock")), 3.0, 1e-4)

	# Clean teardown on map switch and release (zero lingering nodes or ripple registrations).
	var map_b := Node3D.new()
	map_b.name = "LevelMapB"
	add_child_autofree(map_b)
	map_b.add_child(AuthoredTerrain.create(MapDocument.create_flat(Vector2i(8, 8), "", "w2", 2)))
	pw.paint(map_b, {"sheet": "core", "mood": "summer", "elevation": 45.0})
	assert_null(map_a.get_node_or_null(PainterWater.ELEVATED_NODE_NAME), "map_a elevated freed")
	assert_false(map_a.has_meta(PainterWater.ELEVATED_SYNC_META), "map_a sync meta removed")
	assert_eq(WaterRippleRegistry.registered_layer_count(), 0, "old WaterLayer unregistered")
	pw.release()
	assert_eq(pw.elevated_layers().size(), 0)
	assert_eq(pw.elevated_waterfalls().size(), 0)


func test_water_ripple_registry_elevation_filtering_isolates_stacked_water() -> void:
	# Overhead aqueduct at y = 4.2 m spanning x in [-8, 8], z in [-1.25, 1.25] above Layer 0 (y=0).
	var aqueduct := WaterLayer.create_ribbon(
		PackedVector2Array([Vector2(-8.0, 0.0), Vector2(8.0, 0.0)]), 4.2, 1.25, 0.55, 1.2, 0.35, 1
	)
	add_child_autofree(aqueduct)
	WaterRippleRegistry.register_layer(aqueduct)

	# Token A wading in Layer 0 river directly underneath the aqueduct (y = 0.0 m).
	var token_lower := Node3D.new()
	add_child_autofree(token_lower)
	token_lower.global_position = Vector3(1.0, 0.0, 0.0)
	WaterRippleRegistry.register(token_lower.get_instance_id(), token_lower)

	# Token B wading inside the overhead aqueduct (y = 4.1 m).
	var token_upper := Node3D.new()
	add_child_autofree(token_upper)
	token_upper.global_position = Vector3(-2.0, 4.1, 0.2)
	WaterRippleRegistry.register(token_upper.get_instance_id(), token_upper)

	# Token C wading in a distant Layer 0 mountain stream at y = 4.1 m (outside aqueduct footprint!).
	var token_hillside := Node3D.new()
	add_child_autofree(token_hillside)
	token_hillside.global_position = Vector3(14.0, 4.1, 12.0)
	WaterRippleRegistry.register(token_hillside.get_instance_id(), token_hillside)

	# Aqueduct gets ONLY token_upper (abs(4.1 - 4.2) = 0.1 < 1.2 m & inside footprint).
	var aq_pts := WaterRippleRegistry.build_disturbance_array_for_layer(aqueduct)
	assert_eq(aq_pts.size(), WaterRippleRegistry.MAX_LAYER_DISTURBANCE_POINTS)
	assert_eq(aq_pts[0].w, 1.0, "upper token ripples aqueduct")
	assert_almost_eq(aq_pts[0].x, -2.0, 1e-4)
	assert_almost_eq(aq_pts[0].y, 0.2, 1e-4)
	assert_eq(aq_pts[1].w, 0.0, "lower river & distant hillside tokens NEVER ripple aqueduct")

	# Layer 0 gets token_lower and token_hillside, NEVER token_upper from the overhead aqueduct!
	var l0_pts := WaterRippleRegistry.build_disturbance_array()
	var active_l0: Array[Vector2] = []
	for p: Vector4 in l0_pts:
		if p.w > 0.5:
			active_l0.append(Vector2(p.x, p.y))
	assert_eq(active_l0.size(), 2, "Layer 0 sees lower river + distant hillside, excludes aqueduct")
	assert_true(Vector2(1.0, 0.0) in active_l0, "lower river token ripples Layer 0")
	assert_true(Vector2(14.0, 12.0) in active_l0, "distant hillside token ripples Layer 0")
	assert_false(Vector2(-2.0, 0.2) in active_l0, "overhead aqueduct token NEVER ripples Layer 0")

	# Explicit 1.2 m elevation band boundary check.
	var at_band_in := Node3D.new()
	var at_band_out := Node3D.new()
	add_child_autofree(at_band_in)
	add_child_autofree(at_band_out)
	at_band_in.global_position = Vector3(3.0, 5.39, 0.0)  # |5.39 - 4.2| = 1.19 < 1.2
	at_band_out.global_position = Vector3(4.0, 5.41, 0.0)  # |5.41 - 4.2| = 1.21 >= 1.2
	WaterRippleRegistry.register(at_band_in.get_instance_id(), at_band_in)
	WaterRippleRegistry.register(at_band_out.get_instance_id(), at_band_out)
	var by_elev := WaterRippleRegistry.build_disturbance_array(4.2)
	var xs: Array[float] = []
	for p: Vector4 in by_elev:
		if p.w > 0.5:
			xs.append(p.x)
	assert_true(3.0 in xs, "1.19 m inside 1.2 m band included")
	assert_false(4.0 in xs, "1.21 m outside 1.2 m band excluded")

	# flush_disturbances pushes to both Layer 0 and aqueduct material cleanly.
	WaterRippleRegistry.flush_disturbances()
	var pushed: Array = aqueduct.material.get_shader_parameter(&"layer_disturbance_points")
	assert_eq((pushed[0] as Vector4).w, 1.0, "flush pushed active ripple to WaterLayer shader")


# --- 4. Authoring UI & WaterEditor Undo/Redo ---


func test_water_tool_pane_and_water_editor_undo_redo() -> void:
	# WaterToolPane exposes Springs & Elevated controls while keeping defaults collapsed.
	var pane := WaterToolPane.new()
	add_child_autofree(pane)
	assert_not_null(pane.features_foldout, "WaterFeatures foldout exists")
	assert_false(pane.features_foldout.expanded, "WaterFeatures starts collapsed")
	assert_not_null(pane.feature_field, "WaterFeatureField mode tiles exist")
	var emitted_modes: Array[int] = []
	pane.feature_mode_selected.connect(func(m: int) -> void: emitted_modes.append(m))
	(pane.feature_field.tiles.get_node("water_mode_spring") as Button).toggled.emit(true)
	assert_eq(emitted_modes, [WaterBrush.FeatureMode.SPRING_BASIN])
	assert_eq(pane.get_feature_mode(), WaterBrush.FeatureMode.SPRING_BASIN)

	# WaterEditor elevated pool/waterfall & Spring/Fill Basin authoring with full undo/redo!
	var doc := _make_bowl_doc(4.0, 6.5)
	var map := Node3D.new()
	map.name = "LevelMap"
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var hist := AuthoringHistory.new()
	var editor := AuthoringEditor.create(doc, map, hist)

	var pw := PainterWater.new()
	pw.paint(map, {"sheet": "core", "mood": "summer", "elevation": 50.0})

	# 4a. Add elevated WaterLayer -> live PainterWater sync -> undo -> redo.
	var lid := (
		editor
		. water
		. add_water_layer(
			{
				"kind": "basin",
				"level_y": 5.0,
				"center": [0.0, 0.0],
				"radius_x": 2.0,
				"radius_z": 2.0,
				"outflow_dir": [0.0, 1.0],
			}
		)
	)
	assert_gt(lid, 0, "elevated pool added")
	assert_eq(MapWaterIO.water_layers_of(doc).size(), 1)
	assert_eq(pw.elevated_layers().size(), 1, "PainterWater synced synchronously")
	assert_eq(hist.undo(), "Add elevated water", "undo elevated pool")
	assert_eq(MapWaterIO.water_layers_of(doc).size(), 0)
	assert_eq(pw.elevated_layers().size(), 0, "PainterWater removed node on undo")
	assert_eq(hist.redo(), "Add elevated water", "redo elevated pool")
	assert_eq(MapWaterIO.water_layers_of(doc).size(), 1)
	assert_eq(pw.elevated_layers().size(), 1, "PainterWater restored node on redo")

	# 4b. Add BallisticWaterfall -> undo -> redo.
	var wfid := (
		editor
		. water
		. add_ballistic_waterfall(
			{
				"brink": [0.0, 5.0, 2.0],
				"launch_dir": [0.0, 1.0],
				"launch_speed": 2.2,
				"brink_width": 2.0,
				"plunge_y": 0.5,
			}
		)
	)
	assert_gt(wfid, 0, "ballistic waterfall added")
	assert_eq(pw.elevated_waterfalls().size(), 1)
	assert_eq(hist.undo(), "Add ballistic waterfall")
	assert_eq(pw.elevated_waterfalls().size(), 0)
	assert_eq(hist.redo(), "Add ballistic waterfall")
	assert_eq(pw.elevated_waterfalls().size(), 1)

	# 4c. Priority-Flood Spring / Fill Basin -> floods bowl to 4.0 m -> undo -> redo.
	var fill := editor.water.fill_spring_basin(Vector3.ZERO, 0.0, WaterBody.Depth.WAIST)
	assert_gt(int(fill.get("body_id", -1)), 0, "spring basin created pond WaterBody")
	assert_almost_eq(
		float(fill["surface_y"]), 4.0, 1e-5, "spring filled bowl to exact 4.0 m saddle"
	)
	assert_eq(doc.water_bodies.size(), 1)
	assert_gt(doc.pond_mask.size(), 0)
	var pond_samples_after := doc.pond_mask.size() - doc.pond_mask.count(0)
	assert_eq(pond_samples_after, int(fill["flooded_count"]), "pond_mask matches flooded cells")
	assert_eq(hist.undo(), "Fill spring basin", "undo spring fill restores dry bowl")
	assert_eq(doc.water_bodies.size(), 0)
	assert_true(doc.pond_mask.is_empty())
	assert_eq(hist.redo(), "Fill spring basin", "redo spring fill restores flooded bowl")
	assert_eq(doc.water_bodies.size(), 1)
	assert_eq(doc.pond_mask.size() - doc.pond_mask.count(0), pond_samples_after)

	pw.release()


# --- 5. Coarse 2x2 & Far 4x4 Water-Tile LOD Merging, Hysteresis & Dirty Updates ---


func test_coarse_water_tile_lod_draw_call_reduction_hysteresis_dirty_and_detach() -> void:
	var host := Node3D.new()
	add_child_autofree(host)
	var mat := ShaderMaterial.new()
	mat.shader = load(PainterWater.SHADER) as Shader

	# Build a 16x16 grid of 256 wet fine tiles (128m x 128m dense water sheet, 16m per 2x2 cell).
	var tile_rects: Array[Rect2i] = []
	var built_list: Array[Dictionary] = []
	for tz in 16:
		for tx in 16:
			tile_rects.append(
				Rect2i(tx * PainterWaterTiles.TILE, tz * PainterWaterTiles.TILE, 32, 32)
			)
			built_list.append(_make_synthetic_tile_built(tx, tz, 8.0))

	var tiles := PainterWaterTiles.new()
	assert_true(tiles.install(host, tile_rects, built_list, mat, true, 0.5))
	assert_eq(tiles.nodes.size(), 256, "256 wet fine tiles installed")
	assert_eq(tiles.visible_draw_calls(), 256, "baseline near: 256 fine draw calls")
	assert_eq(tiles.visible_triangles(), tiles.triangles, "near triangles conserved")

	# Mid-far distance (y = 75 m above grid center -> all tiles 75..105 m away: 2x2 coarse band!).
	var center := Vector3(64.0, 0.0, 64.0)
	var t0 := Time.get_ticks_usec()
	var mid := tiles.update_lod(center + Vector3(0.0, 75.0, 0.0), 0.0, true)
	var coarse_build_ms := float(Time.get_ticks_usec() - t0) / 1000.0
	assert_eq(int(mid["coarse"]), 64, "256 fine tiles merge into 64 coarse 2x2 meshes")
	assert_eq(int(mid["fine"]), 0)
	assert_eq(int(mid["far"]), 0)
	assert_eq(int(mid["draw_calls"]), 64, "exact 4.0x draw-call cut in 2x2 coarse LOD (256 -> 64)")
	assert_eq(tiles.visible_triangles(), tiles.triangles, "2x2 coarse preserves every triangle")

	# Hysteresis check: move camera slightly closer to y = 42 m (between COARSE_EXIT 40 & ENTER 48)
	# -> center tiles stay in coarse 2x2 without flickering back to fine!
	var center_c2 := Vector2i(4, 4)
	var hys := tiles.update_lod(Vector3(72.0, 42.0, 72.0), 0.0, true)
	assert_true(tiles._coarse_active.has(center_c2), "hysteresis keeps coarse active in 40..48 m")
	assert_eq(tiles.visible_triangles(), tiles.triangles, "mixed LOD preserves every triangle")
	assert_lt(int(hys["draw_calls"]), 256)

	# Far overview distance (y = 180 m -> all tiles >= 180 m: 4x4 far band -> 16x reduction!).
	var far := tiles.update_lod(center + Vector3(0.0, 180.0, 0.0), 0.0, true)
	assert_eq(int(far["far"]), 16, "256 fine tiles merge into 16 far 4x4 meshes")
	assert_eq(
		int(far["draw_calls"]), 16, "exact 16.0x draw-call cut at overview (256 -> 16 <= 120)"
	)
	assert_eq(tiles.visible_triangles(), tiles.triangles, "4x4 far preserves every triangle")

	# Live dirty update while in 4x4 far LOD (y = 180 m): drying a tile rebuilds far_nodes in place.
	var one_dry_rects: Array[Rect2i] = [Rect2i(0, 0, 32, 32)]
	var one_dry_built: Array[Dictionary] = [_empty_tile_built()]
	assert_true(tiles.install(host, one_dry_rects, one_dry_built, mat, true, 0.5))
	assert_eq(tiles.visible_draw_calls(), 16, "4x4 far stays at 16 draw calls after partial dry")
	assert_eq(tiles.visible_triangles(), tiles.triangles, "far dirty edit conserves every triangle")

	# Now drop below FAR_EXIT_M (y = 65 m -> all 4x4 corners <= 94 m < 98 m -> pure 2x2 coarse LOD)
	# and dry out two more tiles in group (0,0) leaving only fine tile (1,1).
	var coarse_all := tiles.update_lod(center + Vector3(0.0, 65.0, 0.0), 0.0, true)
	assert_eq(int(coarse_all["far"]), 0, "below FAR_EXIT_M leaves 4x4 far LOD cleanly")
	assert_eq(int(coarse_all["coarse"]), 64, "all 64 groups active in 2x2 coarse LOD")
	var dry_rects: Array[Rect2i] = [
		Rect2i(32, 0, 32, 32),
		Rect2i(0, 32, 32, 32),
	]
	var dry_built: Array[Dictionary] = [
		_empty_tile_built(),
		_empty_tile_built(),
	]
	assert_true(tiles.install(host, dry_rects, dry_built, mat, true, 0.5))
	# Group (0,0) now has only 1 wet fine tile left (1,1) -> drops coarse node, shows that 1 fine tile!
	assert_false(tiles.coarse_nodes.has(Vector2i(0, 0)), "single-member 2x2 drops coarse node")
	assert_true(
		(tiles.nodes[Vector2i(1, 1)] as MeshInstance3D).visible, "remaining fine tile visible"
	)
	assert_eq(tiles.visible_triangles(), tiles.triangles, "dirty edit conserves every triangle")
	assert_eq(tiles.visible_draw_calls(), 64, "63 coarse + 1 fine = 64 draw calls")

	# Re-wet a dried tile inside active 2x2 coarse group (0,0) -> rebuilds coarse & keeps hidden fine.
	var rewet_rects: Array[Rect2i] = [Rect2i(0, 0, 32, 32), Rect2i(32, 0, 32, 32)]
	var rewet_built: Array[Dictionary] = [
		_make_synthetic_tile_built(0, 0, 8.0),
		_make_synthetic_tile_built(1, 0, 8.0),
	]
	assert_true(tiles.install(host, rewet_rects, rewet_built, mat, true, 0.5))
	tiles.update_lod(center + Vector3(0.0, 65.0, 0.0), 0.0, true)
	assert_true(tiles.coarse_nodes.has(Vector2i(0, 0)), "re-wetted 2x2 group rebuilds coarse mesh")
	assert_false(
		(tiles.nodes[Vector2i(0, 0)] as MeshInstance3D).visible, "member fine stays hidden"
	)
	assert_eq(tiles.visible_triangles(), tiles.triangles, "re-wet conserves every triangle")

	# Back to near camera (y = 5 m above corner): restores fine tiles near camera.
	tiles.update_lod(Vector3(16.0, 5.0, 16.0), 0.0, true)
	assert_true((tiles.nodes[Vector2i(1, 1)] as MeshInstance3D).visible)
	assert_eq(tiles.visible_triangles(), tiles.triangles, "return to fine conserves triangles")

	var lod_msg := (
		"W2 Water-Tile LOD (256 wet tiles): fine=%d dc -> 2x2 coarse=%d dc (%.1fx, %.2f ms)"
		+ " -> 4x4 far=%d dc (%.1fx)"
	)
	(
		gut
		. p(
			(
				lod_msg
				% [
					256,
					int(mid["draw_calls"]),
					256.0 / float(mid["draw_calls"]),
					coarse_build_ms,
					int(far["draw_calls"]),
					256.0 / float(far["draw_calls"]),
				]
			)
		)
	)

	# Clean detach leaves zero child nodes under host and zero leaks.
	tiles.free_all()
	assert_null(tiles.holder)
	assert_eq(host.get_child_count(), 0, "free_all() cleanly removes holder and all LOD meshes")
	assert_eq(tiles.nodes.size(), 0)
	assert_eq(tiles.coarse_nodes.size(), 0)
	assert_eq(tiles.far_nodes.size(), 0)


# --- 6. Metal Varying Ceiling Guard (<= 21/31 Metal slots across all water shaders) ---


func test_all_water_shaders_stay_within_21_metal_varying_slots() -> void:
	for path: String in WATER_SHADERS:
		var user_varyings := 0
		for line: String in FileAccess.get_file_as_string(path).split("\n"):
			if line.strip_edges().begins_with("varying "):
				user_varyings += 1
		var total_slots := METAL_BUILTIN_VARYINGS + user_varyings
		assert_lte(
			total_slots, 21, "%s uses %d/31 Metal varying slots (<= 21)" % [path, total_slots]
		)


# --- 7. Rework Regression Guards (TerraSession Spring, Overflow Dirs, Wave Speed, Basin Bake,
#        Play EventsPane Visibility & Scaled/Offset Map Coordinates) ---


func _settle_terra(editor: AuthoringEditor, session: TerraSession, wf: PainterWaterField) -> void:
	editor.finish_height_work()
	for _i in 120:
		editor.step_height_work()
		if session.is_ready() and not wf.updating() and not editor.has_height_work():
			break
		await get_tree().process_frame
	wf.finish_update()


func test_fill_spring_basin_on_terra_session_renders_persists_and_undoes() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass_meadow", "w2", 19)
	var terra := TerraDoc.new()
	terra.add(TerraCore.PLANE, PackedFloat32Array([4.0, 0.0, 0.0]))
	terra.add(TerraCore.HILL, PackedFloat32Array([0.0, 0.0, -3.5, 8.0, 2.0]))
	doc.terra = terra

	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child_autofree(root)
	var session := root.get_node("TerraSession") as TerraSession
	assert_not_null(session, "TerraSession built on section map")

	var pw := PainterWater.new()
	assert_true(pw.paint(root, {"sheet": "core", "mood": "summer", "elevation": 50.0}))
	var wf := pw.field()
	assert_not_null(wf.source, "PainterWaterField draws from TerraSession derive")

	var hist := AuthoringHistory.new()
	var editor := AuthoringEditor.create(doc, root, hist)
	assert_true(editor.terra.active(), "TerraEditor active on TerraSession map")

	# Fill spring basin through TerraEditor -> visible PainterWaterField tiles, 0 B ground.before.
	var res := editor.water.fill_spring_basin(Vector3.ZERO, 0.0, WaterBody.Depth.WAIST)
	var prim_id := int(res.get("prim_id", -1))
	assert_gt(prim_id, 0, "spring basin committed as TerraDoc primitive")
	assert_lt(hist.held_bytes(), 4096, "TerraEditor spring gesture stores 0 B ground.before")
	await _settle_terra(editor, session, wf)
	assert_not_null(wf.node, "PainterWaterField rendered visible water tiles on TerraSession")
	assert_gt(int(wf.counts.get("triangles", 0)), 100, "visible water tile triangles > 100")
	assert_false(doc.water_bodies.is_empty(), "TerraBridge.swap_water populated doc.water_bodies")
	assert_gt(doc.pond_mask.size() - doc.pond_mask.count(0), 0, "doc.pond_mask holds wet cells")

	# Subsequent unrelated sculpt stroke does NOT wipe the spring basin.
	editor.terra.begin_gesture()
	var stroke_edit := {
		"op": "add",
		"kind": TerraCore.STROKE,
		"data": PackedFloat32Array([10.0, 10.0, 2.0, 0.4, 0.0]),
	}
	assert_gt(editor.terra.edit(stroke_edit), 0)
	editor.terra.end_gesture("Sculpt")
	await _settle_terra(editor, session, wf)
	assert_false(doc.water_bodies.is_empty(), "spring basin survives subsequent TerraSession edit")
	assert_gt(int(wf.counts.get("triangles", 0)), 100, "water tiles stay visible after edit")

	# Save and reload preserves the TerraCore.POND primitive and derived water.
	var save_path := TEMP_DIR.path_join("terra_spring.ttmap")
	assert_eq(MapDocumentIO.write(doc, save_path), OK, "TerraSession spring map writes cleanly")
	var reloaded := MapDocumentIO.read(save_path)
	assert_eq(reloaded["warnings"], PackedStringArray(), "reload has zero warnings")
	var rdoc: MapDocument = reloaded["document"]
	assert_not_null(rdoc.terra)
	assert_false(
		(rdoc.terra as TerraDoc).find(prim_id).is_empty(), "POND primitive survived reload"
	)

	# Undo removes stroke, then second undo removes spring basin and drains PainterWaterField.
	assert_eq(hist.undo(), "Sculpt")
	assert_eq(hist.undo(), "Fill spring basin")
	await _settle_terra(editor, session, wf)
	assert_true(doc.water_bodies.is_empty(), "undo drains spring basin completely")
	assert_null(wf.node, "undo removes PainterWaterField tiles cleanly")

	# Redo restores visible PainterWaterField tiles.
	assert_eq(hist.redo(), "Fill spring basin")
	await _settle_terra(editor, session, wf)
	assert_not_null(wf.node, "redo restores visible PainterWaterField tiles")
	assert_gt(int(wf.counts.get("triangles", 0)), 100)
	pw.release()


func test_hostile_float32_overflow_directions_refused_on_write_and_read() -> void:
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "w2", 5)
	for bad_dir: Array in [[1e40, 0.0], [1e20, 0.0], [0.0, -1e25]]:
		MapWaterIO.set_water_layers(doc, [_basin_json({"outflow_dir": bad_dir})])
		MapWaterIO.set_ballistic_waterfalls(doc, [])
		assert_ne(MapDocumentIO.serialize(doc)["error"], "", "writer refuses overflow outflow_dir")
		MapWaterIO.set_water_layers(doc, [])
		MapWaterIO.set_ballistic_waterfalls(doc, [_fall_json({"launch_dir": bad_dir})])
		assert_ne(MapDocumentIO.serialize(doc)["error"], "", "writer refuses overflow launch_dir")


func test_elevated_wave_speed_linear_and_basin_from_record_mesh_attributes() -> void:
	# 1. WaterLayer.from_record bakes custom flow_speed=3.5 & energy=0.9 into basin CUSTOM0/CUSTOM1.
	var rec := _basin_json({"id": 7, "flow_speed": 3.5, "energy": 0.9})
	var basin := WaterLayer.from_record(rec)
	add_child_autofree(basin)
	var arrays := basin.mesh_node.mesh.surface_get_arrays(0)
	var c0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var c1: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM1]
	assert_gt(c0.size(), 16)
	assert_almost_eq(c0[1], 0.9, 1e-4, "basin center CUSTOM0.y bakes record energy=0.9")
	assert_almost_eq(c1[2], 3.5, 1e-4, "basin center CUSTOM1.z bakes record flow_speed=3.5")
	assert_almost_eq(c0[5], 0.9, 1e-4, "basin ring CUSTOM0.y bakes record energy=0.9")
	assert_almost_eq(c1[6], 3.5, 1e-4, "basin ring CUSTOM1.z bakes record flow_speed=3.5")

	# 2. PainterWater leaves elevated materials' wave_speed at WAVE_SPEED_DEFAULT (0.6) even when
	#    Layer 0 wave_speed = 1.8 (3x) so p_clock = wave_clock_t scales linearly, never 9x.
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "w2", 6)
	MapWaterIO.set_water_layers(doc, [rec])
	MapWaterIO.set_ballistic_waterfalls(doc, [_fall_json({"id": 3})])
	var map := Node3D.new()
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))
	var pw := PainterWater.new()
	pw.paint(map, {"sheet": "core", "mood": "summer", "elevation": 50.0})
	pw.water_material().set_shader_parameter(&"wave_speed", 1.8)
	pw.paint(map, {"sheet": "core", "mood": "dusk", "elevation": 20.0})
	var layer := pw.elevated_layers()[0]
	var wf := pw.elevated_waterfalls()[0]
	assert_almost_eq(
		float(layer.material.get_shader_parameter(&"wave_speed")),
		PainterWater.WAVE_SPEED_DEFAULT,
		1e-5,
		"WaterLayer keeps default wave_speed (0.6) under 3x slider"
	)
	assert_almost_eq(
		float(wf.curtain_material.get_shader_parameter(&"wave_speed")),
		PainterWater.WAVE_SPEED_DEFAULT,
		1e-5,
		"BallisticWaterfall curtain keeps default wave_speed (0.6)"
	)
	assert_almost_eq(
		float(wf.plunge_material.get_shader_parameter(&"wave_speed")),
		PainterWater.WAVE_SPEED_DEFAULT,
		1e-5,
		"BallisticWaterfall plunge keeps default wave_speed (0.6)"
	)
	pw.clock_t = 1.0
	pw.advance_clock(0.5)
	assert_almost_eq(
		float(layer.material.get_shader_parameter(&"p_clock")),
		2.5,
		1e-4,
		"p_clock advances linearly by 0.5 * (1.8 / 0.6) = 1.5 s"
	)
	pw.release()


func test_play_events_pane_hides_authoring_only_springs_and_elevated_foldout() -> void:
	var play_pane := WaterToolPane.new(true)
	var auth_pane := WaterToolPane.new(false)
	add_child_autofree(play_pane)
	add_child_autofree(auth_pane)
	assert_false(
		play_pane.features_foldout.visible,
		"Play-mode EventsPane hides authoring-only Springs & Elevated foldout"
	)
	assert_true(
		auth_pane.features_foldout.visible,
		"Authoring WaterToolPane shows Springs & Elevated foldout"
	)


func test_scaled_and_offset_map_coordinates_for_ripples_lod_and_placement() -> void:
	# LevelMap placed with non-identity scale (2.0) and offset (10, 5, -10).
	var doc := MapDocument.create_flat(Vector2i(16, 16), "grass_meadow", "w2", 8)
	var map := Node3D.new()
	map.name = "LevelMap"
	map.position = Vector3(10.0, 5.0, -10.0)
	map.scale = Vector3(2.0, 2.0, 2.0)
	add_child_autofree(map)
	map.add_child(AuthoredTerrain.create(doc))

	# 1. Elevation-filtered WaterRippleRegistry evaluates in layer-local map space, emits world XZ.
	var aqueduct := WaterLayer.create_ribbon(
		PackedVector2Array([Vector2(-4.0, 0.0), Vector2(4.0, 0.0)]), 4.0, 1.25, 0.55, 1.2, 0.35, 1
	)
	map.add_child(aqueduct)
	WaterRippleRegistry.register_layer(aqueduct)

	# World (12, 12.9, -10) -> map-local (1.0, 3.95, 0.0): inside aqueduct (level_y=4.0)!
	var upper := Node3D.new()
	add_child_autofree(upper)
	upper.global_position = Vector3(12.0, 12.9, -10.0)
	WaterRippleRegistry.register(upper.get_instance_id(), upper)

	# World (12, 5.0, -10) -> map-local (1.0, 0.0, 0.0): in Layer 0 river below aqueduct!
	var lower := Node3D.new()
	add_child_autofree(lower)
	lower.global_position = Vector3(12.0, 5.0, -10.0)
	WaterRippleRegistry.register(lower.get_instance_id(), lower)

	var aq_pts := WaterRippleRegistry.build_disturbance_array_for_layer(aqueduct)
	assert_eq(aq_pts[0].w, 1.0, "scaled/offset upper token ripples aqueduct")
	assert_almost_eq(aq_pts[0].x, 12.0, 1e-4, "uniform emits world X for shader world_pos.xz")
	assert_almost_eq(aq_pts[0].y, -10.0, 1e-4, "uniform emits world Z for shader world_pos.xz")
	assert_eq(aq_pts[1].w, 0.0, "lower Layer 0 token excluded in local space")
	var l0_pts := WaterRippleRegistry.build_disturbance_array()
	assert_eq(l0_pts[0].w, 1.0, "lower token ripples Layer 0")
	assert_eq(l0_pts[1].w, 0.0, "upper aqueduct token excluded from Layer 0")

	# 2. WaterBrush._place_elevated_layer & _place_ballistic_waterfall honor map_offset & map_scale.
	var editor := AuthoringEditor.create(doc, map, AuthoringHistory.new())
	var brush := WaterBrush.new()
	brush.elevation_offset_m = 3.0
	# World hit at map-local (1, 1, 0) -> world (12, 7, -10).
	brush.gesture.begin(Vector3(12.0, 7.0, -10.0))
	brush._place_elevated_layer(editor, 2.0)
	var layers := MapWaterIO.water_layers_of(doc)
	assert_eq(layers.size(), 1)
	assert_almost_eq(
		float(layers[0]["level_y"]), 4.0, 1e-4, "elevated level_y uses to_map().y (1 + 3 = 4)"
	)
	brush.gesture.begin(Vector3(12.0, 7.0, -10.0))
	brush._place_ballistic_waterfall(editor, 2.0)
	var falls := MapWaterIO.ballistic_waterfalls_of(doc)
	assert_eq(falls.size(), 1)
	assert_almost_eq(
		float((falls[0]["brink"] as Array)[1]), 4.0, 1e-4, "waterfall brink.y uses to_map().y"
	)

	# 3. PainterWater._tick_tile_lod converts camera position & ortho size into holder local space.
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 120.0  # / map_scale(2.0) = 60.0 -> 60 * 0.85 = 51 m >= COARSE_ENTER_M (48 m)!
	add_child_autofree(cam)
	cam.make_current()
	cam.global_position = Vector3(10.0, 15.0, -10.0)  # local (0, 5, 0) -> close, ortho drives LOD
	var mat := ShaderMaterial.new()
	mat.shader = load(PainterWater.SHADER) as Shader
	var pw := PainterWater.new()
	pw.paint(map, {"sheet": "core", "mood": "summer", "elevation": 45.0})
	var tiles := PainterWaterTiles.new()
	var rects: Array[Rect2i] = []
	var built: Array[Dictionary] = []
	for tz in 2:
		for tx in 2:
			rects.append(Rect2i(tx * 32, tz * 32, 32, 32))
			built.append(_make_synthetic_tile_built(tx, tz, 8.0))
	tiles.install(map, rects, built, mat, false, 0.5)
	pw.field()._tiles = tiles
	pw._tick_tile_lod()
	assert_eq(tiles.visible_draw_calls(), 1, "scaled ortho camera engages 2x2 coarse LOD (4 -> 1)")
	tiles.free_all()
	pw.field()._tiles = null
	pw.release()
