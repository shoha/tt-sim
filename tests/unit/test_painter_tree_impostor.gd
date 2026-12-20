extends GutTest

## Unit tests for the hemispherical octahedral G-buffer tree impostor baker, lossless ZSTD cache,
## runtime host (PainterTreeImpostorBake, PainterTreeImpostor), and PainterTrees CELL_M = 10.0 m.

const OAK := "temperate_forest_summer_s1/Tree_Oak_v0"
const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const IMPOSTOR_SHADERS: Array[String] = [
	PainterTreeImpostor.SHADER,
	PainterTreeImpostorBake.BAKE_BLOCKIN_SHADER,
	PainterTreeImpostorBake.BAKE_STROKE_SHADER,
]

var _container: Node3D = null
var _map: Node3D = null


func before_each() -> void:
	PainterSheet.clear_cache()
	PainterTreeImpostor.clear_cache()
	_container = Node3D.new()
	add_child_autofree(_container)
	_map = Node3D.new()
	_map.name = "LevelMap"
	_container.add_child(_map)


func _painted_forest() -> Array:
	var scatter := AuthoredScatter.create()
	scatter.budget = 1_000_000_000
	scatter.grow_seconds = 0.0
	_map.add_child(scatter)
	var rows := PackedFloat32Array(
		[
			1.0,
			0.0,
			1.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.0,
			1.0,
			1.0,
			7.0,
			0.0,
			2.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.0,
			1.0,
			1.0,
			12.0,
			0.0,
			8.0,
			0.0,
			0.0,
			0.0,
			1.0,
			1.0,
			1.0,
			1.0,
		]
	)
	scatter.set_cells({Vector2i(0, 0): {OAK: rows}})
	var surfaces := PainterSurfaces.new()
	surfaces.paint(_map, STATE)
	var trees := surfaces.trees() as PainterTrees
	trees.complete()
	return [surfaces, trees]


func _synthetic_record(species: String, bare: bool = false) -> Dictionary:
	var blank_a := Image.create(
		PainterTreeImpostorBake.ATLAS_PX,
		PainterTreeImpostorBake.ATLAS_PX,
		false,
		Image.FORMAT_RGBA8
	)
	var blank_b := Image.create(
		PainterTreeImpostorBake.ATLAS_PX,
		PainterTreeImpostorBake.ATLAS_PX,
		false,
		Image.FORMAT_RGBA8
	)
	return {
		"species": species,
		"bare": bare,
		"atlas_a": blank_a,
		"atlas_b": blank_b,
		"aabb": AABB(Vector3(-3, 0, -3), Vector3(6, 10, 6)),
		"center": Vector3(0, 5, 0),
		"radius": 6.5,
		"bake_ms": 1.0,
	}


func test_cell_size_is_ten_meters_and_mass_texture_stays_rgbaf() -> void:
	assert_eq(PainterTrees.CELL_M, 10.0, "production tree cell width is 10 m")
	var made := _painted_forest()
	var trees: PainterTrees = made[1]
	# (1, 1) and (7, 2) share cell (0, 0); (12, 8) sits in cell (1, 0).
	assert_eq(trees.cells.size(), 2, "three oaks partition into two 10 m cells")
	var mass_img: Image = trees.call("_layer_image", 0)
	assert_eq(mass_img.get_format(), Image.FORMAT_RGBAF, "mass texture stays FORMAT_RGBAF")
	made[0].release()


func test_hemi_oct_round_trip_covers_upper_hemisphere() -> void:
	var dirs: Array[Vector3] = [
		Vector3(0.0, 1.0, 0.0),
		Vector3(1.0, 0.0, 0.0),
		Vector3(-1.0, 0.0, 0.0),
		Vector3(0.0, 0.0, 1.0),
		Vector3(0.0, 0.0, -1.0),
		Vector3(0.657, 0.368, 0.657).normalized(),
		Vector3(-0.5, 0.7, 0.5).normalized(),
		Vector3(0.3, 0.2, -0.9).normalized(),
	]
	for d in dirs:
		var uv := PainterTreeImpostorBake.hemi_oct_encode(d)
		assert_gte(uv.x, 0.0)
		assert_lte(uv.x, 1.0)
		assert_gte(uv.y, 0.0)
		assert_lte(uv.y, 1.0)
		var back := PainterTreeImpostorBake.hemi_oct_decode(uv)
		assert_gt(back.dot(d), 0.9999, "hemi_oct round-trip for %s" % str(d))
		assert_gte(back.y, -1e-5, "hemi_oct stays in upper hemisphere")


func test_cell_basis_is_orthonormal_at_poles_and_horizon() -> void:
	var step := 1.0 / float(PainterTreeImpostorBake.GRID - 1)
	for iy in PainterTreeImpostorBake.GRID:
		for ix in PainterTreeImpostorBake.GRID:
			var v_dir := PainterTreeImpostorBake.hemi_oct_decode(
				Vector2(float(ix) * step, float(iy) * step)
			)
			var b := PainterTreeImpostorBake.cell_basis(v_dir)
			assert_almost_eq(b.x.length(), 1.0, 1e-4)
			assert_almost_eq(b.y.length(), 1.0, 1e-4)
			assert_almost_eq(b.z.length(), 1.0, 1e-4)
			assert_almost_eq(b.x.dot(b.y), 0.0, 1e-4)
			assert_almost_eq(b.x.dot(b.z), 0.0, 1e-4)
			assert_almost_eq(b.y.dot(b.z), 0.0, 1e-4)
			assert_almost_eq(b.determinant(), 1.0, 1e-4)


func test_pack_and_dilate_preserves_alpha_and_packs_role_and_snow() -> void:
	var img0 := Image.create(8, 8, false, Image.FORMAT_RGBAF)
	var img1 := Image.create(8, 8, false, Image.FORMAT_RGBAF)
	var img2 := Image.create(8, 8, false, Image.FORMAT_RGBAF)
	img0.fill(Color(0.0, 0.0, 0.0, 0.0))
	img1.fill(Color(0.5, 0.5, 0.5, 0.0))
	img2.fill(Color(0.5, 0.0, 0.0, 0.0))
	# One opaque pixel at (4, 4): role=2 (evergreen=0.50), bias=0.6, var=0.4, depth=0.75, snow=0.5
	img0.set_pixel(4, 4, Color(0.5, 0.6, 0.4, 1.0))
	img1.set_pixel(4, 4, Color(0.25, 0.75, 0.5, 1.0))
	img2.set_pixel(4, 4, Color(0.75, 0.5, 0.0, 1.0))
	var out := PainterTreeImpostorBake._pack_and_dilate_cell(img0, img1, img2, 2)
	var a: Image = out[0]
	var b: Image = out[1]
	var ca := a.get_pixel(4, 4)
	var cb := b.get_pixel(4, 4)
	assert_eq(roundi(ca.a * 255.0), 255, "opaque pixel keeps alpha 255")
	var packed_r := roundi(ca.r * 255.0)
	assert_eq(packed_r & 7, 2, "low 3 bits hold role_code 2")
	assert_eq(packed_r >> 3, roundi(0.5 * 31.0), "high 5 bits hold snow_r")
	assert_almost_eq(cb.a, 0.75, 0.01, "atlas_b.a holds depth")
	# Adjacent dilated border pixel inherits RGB/normal/depth while keeping alpha = 0
	var na := a.get_pixel(3, 4)
	var nb := b.get_pixel(3, 4)
	assert_eq(roundi(na.a * 255.0), 0, "dilated border keeps alpha 0")
	assert_eq(roundi(na.r * 255.0), packed_r, "dilated border inherits packed role/snow")
	assert_almost_eq(nb.a, 0.75, 0.01, "dilated border inherits depth")


func test_zstd_disk_cache_round_trip_preserves_transparent_rgb_bytes() -> void:
	var rec := _synthetic_record("oak", false)
	var atlas_a: Image = rec["atlas_a"]
	var atlas_b: Image = rec["atlas_b"]
	# Write both an opaque pixel and a dilated transparent pixel (alpha = 0 with nonzero RGB).
	atlas_a.set_pixel(10, 12, Color8(0x7A, 0x91, 0x44, 0xFF))
	atlas_a.set_pixel(11, 12, Color8(0x7A, 0x91, 0x44, 0x00))
	atlas_b.set_pixel(11, 12, Color8(0x33, 0xCC, 0x80, 0xBF))
	assert_true(PainterTreeImpostorBake.save_cached(rec), "saves to isolated test data root")
	var loaded := PainterTreeImpostorBake.load_cached("oak", false)
	assert_false(loaded.is_empty(), "cache hit loads back")
	assert_eq(loaded["aabb"], rec["aabb"], "AABB round-trips")
	assert_eq(loaded["center"], rec["center"], "center round-trips")
	assert_almost_eq(float(loaded["radius"]), float(rec["radius"]), 1e-5, "radius round-trips")
	var la: Image = loaded["atlas_a"]
	var lb: Image = loaded["atlas_b"]
	assert_eq(la.get_pixel(10, 12), Color8(0x7A, 0x91, 0x44, 0xFF), "opaque texel exact")
	assert_eq(
		la.get_pixel(11, 12),
		Color8(0x7A, 0x91, 0x44, 0x00),
		"dilated alpha=0 texel preserves exact RGB bytes"
	)
	assert_eq(lb.get_pixel(11, 12), Color8(0x33, 0xCC, 0x80, 0xBF), "atlas_b texel exact")
	DirAccess.remove_absolute(
		ProjectSettings.globalize_path(PainterTreeImpostorBake.cache_path("oak", false))
	)


func test_impostor_shaders_compile_against_tree_uniforms() -> void:
	for path: String in IMPOSTOR_SHADERS:
		var sh := load(path) as Shader
		assert_not_null(sh, path)
		var names: Array = []
		for u: Dictionary in sh.get_shader_uniform_list():
			names.append(u["name"])
		for wanted: String in ["palette", "role_params", "row_map", "occ_tex", "tree_tex"]:
			assert_has(names, wanted, "%s reads %s" % [path, wanted])


func test_impostor_hysteresis_shadows_and_fade_suspension() -> void:
	var made := _painted_forest()
	var trees: PainterTrees = made[1]
	trees.impostor.add_baked(_synthetic_record("oak", false))
	trees.impostor.upload_atlases()
	trees.sync_impostor()
	assert_eq(trees.impostor.instance_count(), 3, "all three oaks packed into impostor MultiMesh")

	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	add_child_autofree(cam)

	cam.size = 20.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.active, "inactive below SWAP_ENTER_SIZE")

	# Inside hysteresis band coming from live -> stays inactive.
	cam.size = 23.5
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.active, "stays inactive in hysteresis band while zooming out")

	# Crosses SWAP_ENTER_SIZE (24.0 m) -> activates and preserves all directional shadow casters.
	cam.size = PainterTreeImpostor.SWAP_ENTER_SIZE
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.active, "active at SWAP_ENTER_SIZE (24.0 m)")
	for c: Dictionary in trees.cells.values():
		var ns: Array = c["nodes"]
		assert_false((ns[0] as Node3D).visible, "live camera masses hidden at impostor zoom")
		assert_eq(
			(ns[1] as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
			"limbs stay SHADOWS_ONLY for bit-identical directional shadows"
		)
		assert_eq(
			(ns[PainterTreeFast.SHADOW_NODE] as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY,
			"block-in shadow twin stays SHADOWS_ONLY"
		)
		for k in range(2, 5):
			assert_false(
				(ns[k] as Node3D).visible, "stroke level %d hidden at impostor zoom" % (k - 2)
			)

	# Inside hysteresis band coming from impostor -> stays active (no flip-flop).
	cam.size = 23.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.active, "stays active above SWAP_EXIT_SIZE (22.5 m)")

	# Canopy fade / ghost suspends impostors back to live shaders while active.
	cam.size = 26.0
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), true)
	assert_false(trees.impostor.active, "canopy fade suspends impostors")
	for c: Dictionary in trees.cells.values():
		var ns: Array = c["nodes"]
		assert_true((ns[0] as Node3D).visible, "live masses restored during canopy fade")
		assert_eq(
			(ns[1] as GeometryInstance3D).cast_shadow,
			GeometryInstance3D.SHADOW_CASTING_SETTING_ON,
			"limbs restored during canopy fade"
		)

	# Fade closes at wide zoom -> impostors resume; zooming to SWAP_EXIT_SIZE exits cleanly.
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_true(trees.impostor.active, "impostors resume once fade closes")
	cam.size = PainterTreeImpostor.SWAP_EXIT_SIZE
	trees.impostor.update_zoom(trees, cam, PainterTrees.lod_for(cam.size), false)
	assert_false(trees.impostor.active, "deactivates cleanly at SWAP_EXIT_SIZE (22.5 m)")

	made[0].release()


func test_bare_season_requires_bare_atlas_for_deciduous_and_reuses_conifer() -> void:
	var imp := PainterTreeImpostor.new()
	imp.add_baked(_synthetic_record("oak", false))
	imp.add_baked(_synthetic_record("spruce", false))
	assert_true(imp.has_atlas("oak", false), "oak in-leaf available")
	assert_false(imp.has_atlas("oak", true), "deciduous winter never falls back to summer atlas")
	assert_true(imp.has_atlas("spruce", true), "conifer reuses in-leaf atlas in winter")
	imp.add_baked(_synthetic_record("oak", true))
	assert_true(imp.has_atlas("oak", true), "oak bare atlas recognized once registered")


func test_take_and_drop_update_impostor_instances() -> void:
	var made := _painted_forest()
	var trees: PainterTrees = made[1]
	trees.impostor.add_baked(_synthetic_record("oak", false))
	trees.impostor.upload_atlases()
	trees.sync_impostor()
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = 26.0
	_map.add_child(cam)
	cam.make_current()
	trees.sync_impostor()
	assert_true(trees.impostor.active, "active at 26 m")
	assert_eq(trees.impostor.instance_count(), 3, "three oaks impostored")

	var parent := Node3D.new()
	_map.add_child(parent)
	var actor := trees.take(Vector3(1.0, 0.0, 1.0), parent, false)
	assert_false(actor.is_empty(), "oak taken by event")
	assert_eq(trees.impostor.instance_count(), 2, "taken oak removed from impostor MultiMesh")

	trees.drop_all([actor])
	assert_eq(trees.impostor.instance_count(), 3, "dropped oak restored to impostor MultiMesh")
	made[0].release()


func test_zstd_disk_cache_rejects_and_deletes_corrupt_truncated_garbage_and_nan_files() -> void:
	var rec := _synthetic_record("oak", false)
	# Populate non-zero patterned bytes across both atlases so ZSTD spans multiple blocks and
	# zero-filled fallback bytes on corruption can never match the stored SHA-256 digest.
	var px := PainterTreeImpostorBake.ATLAS_PX
	var pa := PackedByteArray()
	var pb := PackedByteArray()
	pa.resize(px * px * 4)
	pb.resize(px * px * 4)
	for i in range(0, pa.size(), 4):
		pa[i] = (i * 17 + 13) & 255
		pa[i + 1] = (i * 31 + 7) & 255
		pa[i + 2] = (i * 53 + 29) & 255
		pa[i + 3] = 255 if ((i >> 2) & 1) == 0 else 0
		pb[i] = (i * 19 + 41) & 255
		pb[i + 1] = (i * 43 + 11) & 255
		pb[i + 2] = (i * 61 + 3) & 255
		pb[i + 3] = (i * 7 + 97) & 255
	rec["atlas_a"] = Image.create_from_data(px, px, false, Image.FORMAT_RGBA8, pa)
	rec["atlas_b"] = Image.create_from_data(px, px, false, Image.FORMAT_RGBA8, pb)
	var path := PainterTreeImpostorBake.cache_path("oak", false)
	var abs_path := ProjectSettings.globalize_path(path)

	# 1. Truncated ZSTD file is rejected and deleted.
	assert_true(PainterTreeImpostorBake.save_cached(rec))
	var raw := FileAccess.get_file_as_bytes(path)
	var trunc := FileAccess.open(path, FileAccess.WRITE)
	trunc.store_buffer(raw.slice(0, raw.size() / 2))
	trunc.close()
	assert_true(PainterTreeImpostorBake.load_cached("oak", false).is_empty(), "truncated rejected")
	assert_false(FileAccess.file_exists(abs_path), "truncated file deleted")

	# 2. Bit-flipped ZSTD file is rejected and deleted.
	assert_true(PainterTreeImpostorBake.save_cached(rec))
	var flipped := FileAccess.get_file_as_bytes(path)
	flipped[flipped.size() / 2] = flipped[flipped.size() / 2] ^ 0xFF
	var wf := FileAccess.open(path, FileAccess.WRITE)
	wf.store_buffer(flipped)
	wf.close()
	assert_true(
		PainterTreeImpostorBake.load_cached("oak", false).is_empty(), "bit-flipped rejected"
	)
	assert_false(FileAccess.file_exists(abs_path), "bit-flipped file deleted")

	# 3. Garbage non-ZSTD bytes are rejected and deleted.
	var gf := FileAccess.open(path, FileAccess.WRITE)
	gf.store_buffer(PackedByteArray([1, 2, 3, 4, 5, 6, 7, 8, 9, 10]))
	gf.close()
	assert_true(PainterTreeImpostorBake.load_cached("oak", false).is_empty(), "garbage rejected")
	assert_false(FileAccess.file_exists(abs_path), "garbage file deleted")

	# 4. NaN / zero-size bounds refused by save_cached() and rejected+deleted by load_cached().
	var bad_rec := _synthetic_record("oak", false)
	bad_rec["aabb"] = AABB(Vector3(NAN, 0.0, 0.0), Vector3(6.0, 10.0, 6.0))
	assert_false(PainterTreeImpostorBake.save_cached(bad_rec), "save_cached rejects NaN pos")
	bad_rec["aabb"] = AABB(Vector3.ZERO, Vector3(0.0, 10.0, 6.0))
	assert_false(PainterTreeImpostorBake.save_cached(bad_rec), "save_cached rejects zero size")

	# Write a ZSTD file with valid SHA-256 digest over NaN header floats: still rejected.
	DirAccess.make_dir_recursive_absolute(
		ProjectSettings.globalize_path(PainterTreeImpostorBake.cache_dir())
	)
	var nan_hdr := PackedFloat32Array([NAN, 0.0, 0.0, 6.0, 10.0, 6.0, 0.0, 5.0, 0.0, 6.5])
	var nan_hdr_bytes := nan_hdr.to_byte_array()
	var bytes_a: PackedByteArray = (rec["atlas_a"] as Image).get_data()
	var bytes_b: PackedByteArray = (rec["atlas_b"] as Image).get_data()
	var digest := PainterTreeImpostorBake._payload_digest(nan_hdr_bytes, bytes_a, bytes_b)
	var nf := FileAccess.open_compressed(path, FileAccess.WRITE, FileAccess.COMPRESSION_ZSTD)
	nf.store_32(PainterTreeImpostorBake.CACHE_MAGIC)
	nf.store_32(PainterTreeImpostorBake.BAKE_VERSION)
	nf.store_32(PainterTreeImpostorBake.ATLAS_PX)
	nf.store_buffer(nan_hdr_bytes)
	nf.store_buffer(digest)
	nf.store_buffer(bytes_a)
	nf.store_buffer(bytes_b)
	nf.close()
	assert_true(PainterTreeImpostorBake.load_cached("oak", false).is_empty(), "NaN header rejected")
	assert_false(FileAccess.file_exists(abs_path), "NaN cache file deleted")


func test_cache_key_folds_bake_inputs_and_sanitizes_species_filename() -> void:
	var sig := PainterTreeImpostorBake._bake_env_signature()
	assert_eq(sig.length(), 16, "env signature is 16 hex chars")
	var k_unsafe := PainterTreeImpostorBake.cache_key("../bad/sp:name", false)
	assert_false(k_unsafe.contains("/"), "no slash in cache key")
	assert_false(k_unsafe.contains(".."), "no parent traversal in cache key")
	assert_false(k_unsafe.contains(":"), "no colon in cache key")
	var saved_sig := PainterTreeImpostorBake._env_sig
	var k1 := PainterTreeImpostorBake.cache_key("oak", false)
	PainterTreeImpostorBake._env_sig = "0000000000000000"
	var k2 := PainterTreeImpostorBake.cache_key("oak", false)
	PainterTreeImpostorBake._env_sig = saved_sig
	assert_ne(k1, k2, "changing bake shaders/roles/uniforms invalidates cache key")


func test_impostor_shader_uses_t5_foot_and_model_scale_and_bake_guards_live_fades() -> void:
	var imp_src := FileAccess.get_file_as_string(PainterTreeImpostor.SHADER)
	assert_string_contains(imp_src, "texelFetch(tree_tex, ivec2(5, trow), 0)")
	assert_string_contains(imp_src, "length(MODEL_MATRIX[0].xyz)")
	assert_string_contains(imp_src, "center_w - mat3(MODEL_MATRIX) * t5.xyz")

	const Counters := preload("res://tools/perf_budget_counters.gd")
	var bake_defs := {"TREE_BARE": true, "TREE_IMPOSTOR_BAKE": true}
	for path: String in [
		PainterTreeImpostorBake.BAKE_BLOCKIN_SHADER,
		PainterTreeImpostorBake.BAKE_STROKE_SHADER,
	]:
		var active: String = Counters.active_code(path, bake_defs)
		var stages: String = (
			Counters.function_body(active, "vertex")
			+ "\n"
			+ Counters.function_body(active, "fragment")
		)
		for forbidden: String in ["tree_keep_live(", "tree_fades(", "tree_cutaway(", "tree_ghost("]:
			assert_false(
				stages.contains(forbidden), "%s excludes %s during bake" % [path, forbidden]
			)


func test_ensure_material_clears_next_pass_and_retone_updates_newly_materialized_impostor() -> void:
	var made := _painted_forest()
	var trees: PainterTrees = made[1]

	# 1. ensure_material() strips any ghost glass next_pass and zeroes ghost_glass.
	var src := trees.materials()[0].duplicate() as ShaderMaterial
	var glass := ShaderMaterial.new()
	src.next_pass = glass
	src.set_shader_parameter(&"ghost_glass", 1.0)
	var imp := PainterTreeImpostor.new()
	var mat := imp.ensure_material(src)
	assert_null(mat.next_pass, "impostor material never inherits ghost next_pass")
	assert_eq(mat.get_shader_parameter(&"ghost_glass"), 0.0, "ghost_glass cleared")

	# 2. retone() flipping summer -> winter updates a newly materialized impostor material.
	assert_null(trees.impostor.material, "impostor material starts uncreated headless")
	trees.impostor.add_baked(_synthetic_record("oak", false))
	trees.impostor.add_baked(_synthetic_record("oak", true))
	trees.impostor.upload_atlases()
	var sheet := PainterSheet.load_sheet("core")
	trees.retone(sheet, "winter", 20.0)
	assert_not_null(trees.impostor.material, "retone syncs and materializes impostor material")
	assert_eq(
		trees.impostor.material.get_shader_parameter(&"crown_occ"),
		0.0,
		"newly materialized impostor receives winter crown_occ = 0"
	)
	assert_eq(
		trees.impostor.material.get_shader_parameter(&"palette"),
		trees.materials()[0].get_shader_parameter(&"palette"),
		"newly materialized impostor shares winter palette"
	)
	made[0].release()


func test_bake_species_returns_empty_headless_without_leaking_nodes() -> void:
	if DisplayServer.get_name() != "headless":
		pending("headless guard test")
		return
	var before := _map.get_child_count()
	var res := PainterTreeImpostorBake.bake_species(_map, "oak", false)
	assert_true(res.is_empty(), "headless bake_species returns empty dictionary")
	assert_eq(_map.get_child_count(), before, "no leaked SubViewport children")
