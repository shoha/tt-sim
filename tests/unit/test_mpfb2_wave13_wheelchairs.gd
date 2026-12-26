extends GutTest

## Unit & integration tests for Wave 13-0 Seated Mobility & Animated Wheelchair Foundation
## (Ticket 86):
## 1. Wave 12B P2-4 `weld_buckets` CoW fix: quad-prosthetic + `coat_tactical` proxy <= 2950 tris
## 2. `props.mobility_chair` slot, `VersionGate.PROTOCOL == 12`, PROTOCOL <= 11 compat, 10/16 IU
## 3. 2 procedural wheel axle bones (`wheel_l`, `wheel_r`) under `Root` (0 edits to base_body.glb)
##    + parametric `seat_half_width = maxf(0.21, hip_half_width + 0.035)` + multi-bone merging
##    into `MergedGarments` (+0 board draws, +0 nodes) & `ShadowProxy`/`GhostProxy` (<= 3300 tris)
## 4. Real-time differential wheel spin math (straight, reverse, in-place turn, arc & world move)
## 5. `SeatedMobilityModifier`: pelvis seat lock, `leg_ik.active == false`, seated poses across
##    Neutral/Stout Dwarf/Heavy/Tall Elf/Feminine/prosthetic blade leg, upper-body Mixamo stances,
##    push-rim cadence, seated `down01` KO slump (0 plunge), cloak clearance, oval
##    `ContactShadowBatch` XZ scale (1.05 x 1.15), seated `measure_bounds()` (~1.25 m), `TokenGhost`
## 6. Ethical Randomizer Policy: strictly 0/500 wheelchair hits in `surprise_recipe()`
## 7. Canonical `tools/artist_guides/wheelchair_seat_landmarks.json` schema & plinth bounds check

const BODY_SHADER_PATH := "res://addons/character_creator/shaders/body_cutout.gdshader"
const GARMENT_SHADER_PATH := "res://addons/character_creator/shaders/garment_painted.gdshader"
const COMMON_INC_PATH := "res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"
const MOODS_PATH := "res://utils/mpfb2_preview_moods.gd"
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"
const SEATED_MOD_PATH := "res://utils/mpfb2/seated_mobility_modifier.gd"
const CONTACT_BATCH_PATH := "res://scenes/board_token/mpfb2_contact_shadow_batch.gd"
const LANDMARKS_PATH := "res://tools/artist_guides/wheelchair_seat_landmarks.json"
const SYNTH_CHAIR_ID := "wheelchair_test_rig"
const SYNTH_CHAIR_GLB := "res://assets/props/_synthetic_wheelchair_test_rig.glb"

var _old_scene: Node = null
var _scene: Node3D = null


func before_each() -> void:
	Mpfb2AssetCache.clear_caches()
	CharacterCreatorRecipe.clear_catalog_caches()
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2Wave13WheelchairsTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	get_tree().current_scene = _old_scene
	_scene.free()
	Mpfb2AssetCache.clear_caches()
	CharacterCreatorRecipe.clear_catalog_caches()


static func _count_instance_uniforms(shader_path: String) -> int:
	var common_src := FileAccess.get_file_as_string(COMMON_INC_PATH)
	var sh_src := FileAccess.get_file_as_string(shader_path)
	var count := 0
	for src in [common_src, sh_src]:
		for line in src.split("\n"):
			if line.strip_edges().begins_with("instance uniform "):
				count += 1
	return count


static func _make_box_arrays(center: Vector3, size: Vector3) -> Array:
	var bm := BoxMesh.new()
	bm.size = size
	var arr := bm.get_mesh_arrays()
	var sv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var dv := PackedVector3Array()
	dv.resize(sv.size())
	for i in sv.size():
		dv[i] = sv[i] + center
	arr[Mesh.ARRAY_VERTEX] = dv
	return arr


static func _register_synthetic_wheelchair() -> Dictionary:
	var frame_arr := _make_box_arrays(Vector3(0.0, 0.398, 0.045), Vector3(0.42, 0.045, 0.38))
	var wl_arr := _make_box_arrays(Vector3(0.270, 0.270, -0.085), Vector3(0.036, 0.54, 0.54))
	var wr_arr := _make_box_arrays(Vector3(-0.270, 0.270, -0.085), Vector3(0.036, 0.54, 0.54))
	var p_frame := _make_box_arrays(Vector3(0.0, 0.45, 0.04), Vector3(0.42, 0.32, 0.50))
	var p_wl := _make_box_arrays(Vector3(0.270, 0.270, -0.085), Vector3(0.036, 0.54, 0.54))
	var p_wr := _make_box_arrays(Vector3(-0.270, 0.270, -0.085), Vector3(0.036, 0.54, 0.54))

	var am := ArrayMesh.new()
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, frame_arr)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, wl_arr)
	am.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, wr_arr)
	var mat_f := StandardMaterial3D.new()
	mat_f.resource_name = "ChairWood"
	mat_f.albedo_color = Color(0.48, 0.31, 0.18)
	var mat_w := StandardMaterial3D.new()
	mat_w.resource_name = "ChairSteel"
	mat_w.albedo_color = Color(0.55, 0.60, 0.68)
	am.surface_set_material(0, mat_f)
	am.surface_set_material(1, mat_w)
	am.surface_set_material(2, mat_w)

	var tpl := {
		"glb_path": SYNTH_CHAIR_GLB,
		"visual_mesh": am,
		"visual_surfaces":
		[
			{
				"name": "Frame",
				"node_name": "Frame",
				"bone_name": "",
				"arrays": frame_arr,
				"material_name": "ChairWood",
				"albedo": mat_f.albedo_color,
			},
			{
				"name": "WheelL",
				"node_name": "WheelL",
				"bone_name": "wheel_l",
				"arrays": wl_arr,
				"material_name": "ChairSteel",
				"albedo": mat_w.albedo_color,
			},
			{
				"name": "WheelR",
				"node_name": "WheelR",
				"bone_name": "wheel_r",
				"arrays": wr_arr,
				"material_name": "ChairSteel",
				"albedo": mat_w.albedo_color,
			},
		],
		"materials": [mat_f, mat_w, mat_w],
		"proxy_arrays": p_frame,
		"proxy_parts":
		[
			{"node_name": "ProxyFrame", "bone_name": "", "arrays": p_frame},
			{"node_name": "ProxyWheelL", "bone_name": "wheel_l", "arrays": p_wl},
			{"node_name": "ProxyWheelR", "bone_name": "wheel_r", "arrays": p_wr},
		],
	}
	Mpfb2PropCache.register_synthetic_prop_template(SYNTH_CHAIR_GLB, tpl)

	var manifest := {
		"id": SYNTH_CHAIR_ID,
		"display_name": "Test Rig Wheelchair",
		"slot": "mobility_chair",
		"glb_path": SYNTH_CHAIR_GLB,
		"material_types": {"ChairWood": "wood_grain", "ChairSteel": "metal_steel"},
		"material_roles": {"ChairWood": "wood", "ChairSteel": "metal"},
		"tint_materials": ["ChairWood", "ChairSteel"],
		"aesthetic_tags": ["mobility_aids"],
	}
	var cat := Mpfb2PropAttacher.shared_catalog()
	cat.register_manifest(manifest)
	return cat.get_prop(SYNTH_CHAIR_ID)


func _capture_gpu_skeleton_pose(skel: Skeleton3D, bone_names: Array[String]) -> Dictionary:
	var out: Dictionary = {}
	var fn := func() -> void:
		for bn in bone_names:
			var bi := skel.find_bone(bn)
			if bi >= 0:
				out[bn] = skel.get_bone_global_pose(bi)
	skel.skeleton_updated.connect(fn)
	await get_tree().process_frame
	await get_tree().process_frame
	if skel.skeleton_updated.is_connected(fn):
		skel.skeleton_updated.disconnect(fn)
	return out


# --- 1. Wave 12B P2-4 `weld_buckets` CoW Compaction Fix ---------------------------------------


func test_p2_4_weld_buckets_compacts_quad_prosthetic_plus_coat_tactical_within_cap() -> void:
	var gcat := GarmentCatalog.new()
	gcat.load_catalog()
	var asm := CharacterAssembler.new()
	_scene.add_child(asm)
	assert_eq(asm.load_base_character(), OK)

	var combos := [
		[
			"clockwork+bionic+steel+blade",
			"prosthetic_arm_clockwork_l",
			"prosthetic_arm_bionic_r",
			"prosthetic_leg_steel_l",
			"prosthetic_leg_blade_r",
		],
		[
			"steel+steel+steel+steel",
			"prosthetic_arm_steel_l",
			"prosthetic_arm_steel_r",
			"prosthetic_leg_steel_l",
			"prosthetic_leg_steel_r",
		],
		[
			"clockwork+clockwork+peg+peg",
			"prosthetic_arm_clockwork_l",
			"prosthetic_arm_clockwork_r",
			"prosthetic_leg_peg_l",
			"prosthetic_leg_peg_r",
		],
	]

	for combo in combos:
		var rec := CharacterRecipe.new()
		rec.morph_weights = CharacterCreatorRecipe.LOCKED_MINI_DEFAULTS.duplicate()
		rec.equip_garment("torso", "tunic_basic")
		rec.equip_garment("legs", "trousers_basic")
		rec.equip_garment("outer", "coat_tactical")
		rec.equip_garment("feet", "boots_leather")
		rec.equip_garment("hands", "gloves_gauntlets")
		rec.equip_garment("prosthetic_arm_l", String(combo[1]))
		rec.equip_garment("prosthetic_arm_r", String(combo[2]))
		rec.equip_garment("prosthetic_leg_l", String(combo[3]))
		rec.equip_garment("prosthetic_leg_r", String(combo[4]))

		Mpfb2AssetCache.clear_recipe_caches()
		assert_eq(asm.apply_recipe_baked(rec, gcat, true, false, true), OK)
		assert_not_null(asm.shadow_proxy_mesh, "%s builds shadow_proxy_mesh" % combo[0])
		var parr := asm.shadow_proxy_mesh.mesh.surface_get_arrays(0)
		var ptris := (parr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
		assert_lte(
			ptris,
			Mpfb2MeshOptimizer.PROXY_TOTAL_CAP_TRIS,
			(
				"P2-4 quad-prosthetic (%s) + coat_tactical proxy tris %d <= %d"
				% [combo[0], ptris, Mpfb2MeshOptimizer.PROXY_TOTAL_CAP_TRIS]
			)
		)
		assert_gt(ptris, 1500, "%s proxy keeps full silhouette (%d tris)" % [combo[0], ptris])

	# Also verify live build_prosthetic_proxy_topology compacts steel leg directly (not 1234 tris!).
	var steel_gm := gcat.get_garment("prosthetic_leg_steel_l")
	var steel_tpl := Mpfb2AssetCache.get_garment_template(String(steel_gm["glb_path"]), true)
	var steel_entry := (steel_tpl["meshes"] as Array)[0] as Dictionary
	var steel_mesh := steel_entry["mesh"] as Mesh
	var steel_surfs: Array = []
	for s in steel_mesh.get_surface_count():
		steel_surfs.append(steel_mesh.surface_get_arrays(s))
	var steel_topo := Mpfb2MeshOptimizer.build_prosthetic_proxy_topology(
		steel_surfs, steel_entry["skin_binds"] as Array, 260
	)
	var steel_tris := (steel_topo["indices"] as PackedInt32Array).size() / 3
	assert_lte(
		steel_tris,
		520,
		"prosthetic_leg_steel_l proxy compacts cleanly from 1234 tris (got %d tris)" % steel_tris
	)


# --- 2. `props.mobility_chair` Slot, PROTOCOL = 12, P11 Compat & Uniform Budget ---------------


func test_mobility_chair_slot_protocol_12_p11_compat_and_shader_budget() -> void:
	assert_eq(VersionGate.PROTOCOL, 12, "VersionGate.PROTOCOL bumped to 12 for Wave 13-0")
	assert_eq(
		_count_instance_uniforms(BODY_SHADER_PATH),
		10,
		"body_cutout.gdshader stays strictly at 10/16 instance uniforms"
	)
	assert_eq(
		_count_instance_uniforms(GARMENT_SHADER_PATH),
		10,
		"garment_painted.gdshader stays strictly at 10/16 instance uniforms"
	)
	assert_true(
		CharacterCatalogData.VALID_PROP_SLOT_IDS.has("mobility_chair"),
		"VALID_PROP_SLOT_IDS contains mobility_chair"
	)
	assert_true(
		CharacterCreatorRecipe.is_assistive_slot("mobility_chair"),
		"mobility_chair is recognized as assistive slot"
	)

	var manifest := _register_synthetic_wheelchair()
	assert_eq(String(manifest["attach_bone"]), "Root", "mobility_chair defaults attach_bone=Root")
	assert_true(bool(manifest["assistive_aid"]), "mobility_chair defaults assistive_aid=true")
	assert_true(bool(manifest["proxy_silhouette"]), "mobility_chair defaults proxy_silhouette=true")

	# Legacy PROTOCOL <= 11 recipe (no mobility_chair key, or empty string) stays backward-safe.
	var legacy_p11 := {
		"format": 2,
		"engine": "mpfb2",
		"archetype": "paladin",
		"garments": {"torso": "tunic_basic", "legs": "trousers_basic"},
		"props": {"weapon_main": "sword_longsword", "mobility_chair": ""},
	}
	var norm_p11 := CharacterCreatorRecipe.normalized(legacy_p11)
	assert_false(CharacterCreatorRecipe.has_mobility_chair(norm_p11))
	assert_false((norm_p11["props"] as Dictionary).has("mobility_chair"))

	# Equipped wheelchair round-trips cleanly through normalized().
	var seated_raw := legacy_p11.duplicate(true)
	(seated_raw["props"] as Dictionary)["mobility_chair"] = SYNTH_CHAIR_ID
	var norm_seated := CharacterCreatorRecipe.normalized(seated_raw)
	assert_true(CharacterCreatorRecipe.has_mobility_chair(norm_seated))
	assert_eq(String((norm_seated["props"] as Dictionary)["mobility_chair"]), SYNTH_CHAIR_ID)


# --- 3. Procedural `wheel_l`/`wheel_r` Bones, Parametric Width & +0-Draw Merging --------------


func test_wheel_axle_bones_parametric_width_and_zero_extra_draw_merging() -> void:
	_register_synthetic_wheelchair()
	var gcat := GarmentCatalog.new()
	gcat.load_catalog()

	# A. Standing token keeps strictly 53 canonical bones (0 edits to base_body.glb).
	var asm_stand := CharacterAssembler.new()
	_scene.add_child(asm_stand)
	assert_eq(asm_stand.load_base_character(), OK)
	assert_eq(asm_stand.skeleton.get_bone_count(), 53, "base_body.glb remains strictly 53 bones")
	assert_eq(asm_stand.skeleton.find_bone("wheel_l"), -1)
	assert_eq(asm_stand.skeleton.find_bone("wheel_r"), -1)

	# B. Seated baked board token injects wheel_l & wheel_r under Root, merges into MergedGarments
	#    with +0 extra draws/+0 extra nodes, binds Frame->Root, WheelL->wheel_l, WheelR->wheel_r,
	#    keeps UV2.y == 0.0 on wheelchair surfaces, and uses 3300-tri proxy cap!
	var norm_seat := (
		CharacterCreatorRecipe
		. normalized(
			{
				"sliders":
				{"build": 0.0, "stature": 0.0, "power": 0.25, "frame": 0.0, "lineage": 0.0},
				"garments":
				{
					"torso": "torso_kaftan",
					"outer": "outer_poncho",
					"legs": "trousers_basic",
					"feet": "boots_leather",
				},
				"props": {"mobility_chair": SYNTH_CHAIR_ID},
			}
		)
	)
	var addon_rec := Mpfb2PropAttacher.build_addon_recipe(
		norm_seat,
		CharacterCreatorRecipe.resolve_morphs(norm_seat),
		CharacterCreatorRecipe.resolve_colors(norm_seat),
		CharacterCreatorRecipe.resolve_garment_material_tints(norm_seat)
	)
	var asm_seat := CharacterAssembler.new()
	_scene.add_child(asm_seat)
	assert_eq(asm_seat.apply_recipe_baked(addon_rec, gcat, true, false, true), OK)

	var skel := asm_seat.skeleton
	var root_idx := skel.find_bone("Root")
	var wl_idx := skel.find_bone("wheel_l")
	var wr_idx := skel.find_bone("wheel_r")
	assert_eq(skel.get_bone_count(), 55, "seated skeleton injects exactly 2 procedural wheel bones")
	assert_gte(wl_idx, 53)
	assert_gte(wr_idx, 53)
	assert_eq(skel.get_bone_parent(wl_idx), root_idx, "wheel_l parented directly under Root")
	assert_eq(skel.get_bone_parent(wr_idx), root_idx, "wheel_r parented directly under Root")

	var wl_pos := skel.get_bone_global_rest(wl_idx).origin
	var wr_pos := skel.get_bone_global_rest(wr_idx).origin
	assert_almost_eq(wl_pos.x, -wr_pos.x, 0.0005, "wheel axles are symmetric in X")
	assert_almost_eq(wl_pos.y, 0.270, 0.001, "wheel_l axle at exact wheel_r height")
	assert_almost_eq(wl_pos.z, -0.085, 0.001, "wheel_l axle at exact axle_z")

	# Verify +0 extra board draws & +0 extra nodes (BaseBody + MergedGarments, no live mounts).
	assert_eq(Mpfb2PropAttacher.get_live_prop_meshes(asm_seat).size(), 0, "+0 live prop nodes")
	var visible_meshes := asm_seat.get_all_character_meshes()
	assert_lte(visible_meshes.size(), 3, "baked seated token stays <= 3 skinned draws")
	assert_not_null(asm_seat._merged_garments_mesh)
	assert_eq(
		asm_seat._merged_garments_mesh.skin.get_bind_count(),
		55,
		"shared Skin extended to all 55 binds for wheel_l/wheel_r"
	)

	# Verify MergedGarments contains vertices bound 100% to Root, wheel_l, and wheel_r,
	# and every wheel vertex encodes UV2.y == 0.0 (exempt from seated cloak floor clamp!).
	var g_arr := asm_seat._merged_garments_mesh.mesh.surface_get_arrays(0)
	var g_bones: PackedInt32Array = g_arr[Mesh.ARRAY_BONES]
	var g_weights: PackedFloat32Array = g_arr[Mesh.ARRAY_WEIGHTS]
	var g_uv2: PackedVector2Array = g_arr[Mesh.ARRAY_TEX_UV2]
	var vcount := (g_arr[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
	var n_root := 0
	var n_wl := 0
	var n_wr := 0
	for vi in vcount:
		var b0 := g_bones[vi * 4]
		var w0 := g_weights[vi * 4]
		if w0 > 0.99:
			if b0 == root_idx:
				n_root += 1
				assert_almost_eq(g_uv2[vi].y, 0.0, 0.0001, "chair frame UV2.y == 0.0")
			elif b0 == wl_idx:
				n_wl += 1
				assert_almost_eq(g_uv2[vi].y, 0.0, 0.0001, "wheel_l UV2.y == 0.0")
			elif b0 == wr_idx:
				n_wr += 1
				assert_almost_eq(g_uv2[vi].y, 0.0, 0.0001, "wheel_r UV2.y == 0.0")
	assert_gt(n_root, 0, "MergedGarments holds Root-bound chair frame verts")
	assert_gt(n_wl, 0, "MergedGarments holds wheel_l-bound left wheel verts")
	assert_gt(n_wr, 0, "MergedGarments holds wheel_r-bound right wheel verts")

	# Verify ShadowProxy/GhostProxy includes spinning wheel proxy parts & stays <= 3300 tris.
	assert_not_null(asm_seat.shadow_proxy_mesh)
	assert_not_null(asm_seat.ghost_proxy_mesh)
	var p_arr := asm_seat.shadow_proxy_mesh.mesh.surface_get_arrays(0)
	var p_tris := (p_arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() / 3
	assert_lte(
		p_tris,
		Mpfb2MeshOptimizer.PROXY_TOTAL_CAP_TRIS_WHEELCHAIR,
		"wheelchair proxy tris %d <= 3300" % p_tris
	)
	var p_bones: PackedInt32Array = p_arr[Mesh.ARRAY_BONES]
	assert_true(p_bones.has(wl_idx), "ShadowProxy/GhostProxy skins left wheel to wheel_l")
	assert_true(p_bones.has(wr_idx), "ShadowProxy/GhostProxy skins right wheel to wheel_r")

	# C. Parametric seat-width scaling across Slender Elf, Neutral, Heavy & Stout Dwarf.
	var m_elf := Mpfb2PropAttacher.compute_wheelchair_metrics(
		{}, {"build": -0.8, "stature": 0.4, "frame": -0.4, "lineage": -1.0}
	)
	var m_neu := Mpfb2PropAttacher.compute_wheelchair_metrics(
		{}, {"build": 0.0, "stature": 0.0, "frame": 0.0, "lineage": 0.0}
	)
	var m_heavy := Mpfb2PropAttacher.compute_wheelchair_metrics(
		{}, {"build": 1.0, "stature": 0.0, "frame": 0.5, "lineage": 0.0}
	)
	var m_dwarf := Mpfb2PropAttacher.compute_wheelchair_metrics(
		{}, {"build": 0.45, "stature": -0.55, "frame": 0.45, "lineage": 1.0}
	)
	for m in [m_elf, m_neu, m_heavy, m_dwarf]:
		assert_almost_eq(
			float(m["seat_half_width"]),
			maxf(0.21, float(m["hip_half_width"]) + 0.035),
			0.0002,
			"exact parametric seat_half_width formula"
		)
		var outer_w := 2.0 * (float(m["axle_x"]) + 0.028)
		assert_lte(outer_w, 0.661, "outer wheelchair width %.3f m <= 0.66 m" % outer_w)
	assert_gt(float(m_heavy["seat_half_width"]), float(m_neu["seat_half_width"]))
	assert_gt(float(m_dwarf["seat_half_width"]), float(m_neu["seat_half_width"]))
	assert_gt(float(m_dwarf["axle_x"]), float(m_elf["axle_x"]))

	# D. Live preview (keep_live_morphs = true) mounts Root + wheel_l + wheel_r parts cleanly.
	var asm_live := CharacterAssembler.new()
	_scene.add_child(asm_live)
	assert_eq(asm_live.apply_recipe(addon_rec, gcat), OK)
	var live_props := Mpfb2PropAttacher.get_live_prop_meshes(asm_live)
	assert_eq(live_props.size(), 3, "live preview mounts Frame(Root) + WheelL + WheelR parts")


# --- 4. Differential Wheel Spin Math (Straight / Reverse / Turn-in-Place / Arc / Live) --------


func test_differential_wheel_spin_math_and_live_bone_rotation() -> void:
	var mod_script: Variant = load(SEATED_MOD_PATH)
	var r := 0.270
	var ht := 0.280

	# Straight forward 1.0 m -> both wheels spin equally forward by +1.0 / r.
	var d_straight: Vector2 = mod_script.call("compute_differential_wheel_deltas", 1.0, 0.0, ht, r)
	assert_almost_eq(d_straight.x, 1.0 / r, 0.0001)
	assert_almost_eq(d_straight.y, 1.0 / r, 0.0001)

	# Reverse -0.5 m -> both wheels spin backward equally.
	var d_rev: Vector2 = mod_script.call("compute_differential_wheel_deltas", -0.5, 0.0, ht, r)
	assert_almost_eq(d_rev.x, -0.5 / r, 0.0001)
	assert_almost_eq(d_rev.y, -0.5 / r, 0.0001)

	# In-place left turn (dyaw = +PI/2, ds = 0) -> left spins backward, right spins forward!
	var d_turn: Vector2 = mod_script.call("compute_differential_wheel_deltas", 0.0, PI * 0.5, ht, r)
	assert_almost_eq(d_turn.x, -(PI * 0.5 * ht) / r, 0.0001)
	assert_almost_eq(d_turn.y, +(PI * 0.5 * ht) / r, 0.0001)
	assert_almost_eq(d_turn.x, -d_turn.y, 0.0001)

	# Leftward arc (R = 1.0 m, dyaw = +0.5 rad, ds = 0.5 m): outer right spins faster than inner left.
	var d_arc: Vector2 = mod_script.call("compute_differential_wheel_deltas", 0.5, 0.5, ht, r)
	assert_gt(d_arc.y, d_arc.x, "outer right wheel rotates faster on left arc")
	assert_almost_eq(d_arc.x, (0.5 - 0.5 * ht) / r, 0.0001)
	assert_almost_eq(d_arc.y, (0.5 + 0.5 * ht) / r, 0.0001)

	# Live world-space movement & yaw turn drive `wheel_l` and `wheel_r` bone poses differentially.
	_register_synthetic_wheelchair()
	var view: Node3D = load(MPFB2_VIEW_PATH).new()
	view.keep_live_morphs = false
	view.set_living_idle_enabled(false)
	_scene.add_child(view)
	var rec := CharacterCreatorRecipe.normalized({"props": {"mobility_chair": SYNTH_CHAIR_ID}})
	assert_true(view.apply_recipe(rec))
	var smod: SkeletonModifier3D = view.seated_modifier
	var skel: Skeleton3D = view.assembler.skeleton
	await get_tree().process_frame
	smod.call("reset_wheel_motion")
	await get_tree().process_frame

	# Move forward 0.54 m along +Z and turn left +45 deg in world space.
	view.position += Vector3(0.0, 0.0, 0.54)
	view.rotation.y += deg_to_rad(45.0)
	var posed := await _capture_gpu_skeleton_pose(skel, ["wheel_l", "wheel_r"])
	var ang_l := float(smod.get("wheel_angle_l"))
	var ang_r := float(smod.get("wheel_angle_r"))
	assert_gt(ang_r, ang_l, "left turn + forward move spins right wheel further than left")
	assert_gt(ang_r, 1.5, "right wheel accumulated forward spin (%.2f rad)" % ang_r)
	var wl_xf: Transform3D = posed["wheel_l"]
	var wr_xf: Transform3D = posed["wheel_r"]
	assert_false(
		wl_xf.basis.is_equal_approx(wr_xf.basis),
		"live wheel_l and wheel_r bone global bases reflect differential spin"
	)


# --- 5. Seated Pose, IK Off, Prosthetics, Push-Rim, KO Slump, Cloak, Shadow & Bounds ----------


func test_seated_modifier_pose_ik_off_ko_slump_cloak_shadow_and_bounds() -> void:
	_register_synthetic_wheelchair()
	var view_script: Variant = load(MPFB2_VIEW_PATH)
	var view: Node3D = view_script.new()
	view.keep_live_morphs = false
	view.set_living_idle_enabled(false)
	_scene.add_child(view)

	# First measure standing bounds for comparison.
	var stand_rec := (
		CharacterCreatorRecipe
		. normalized(
			{
				"garments":
				{
					"torso": "torso_kaftan",
					"outer": "outer_poncho",
					"legs": "trousers_basic",
					"feet": "boots_leather",
				},
				"stance": "battlewait01",
				"base_style": "none",
			}
		)
	)
	assert_true(view.apply_recipe(stand_rec))
	assert_false(view.is_seated())
	var stand_top := float(view.measure_bounds()["top"])
	assert_gt(stand_top, 1.55, "standing Neutral figure_top > 1.55 m")

	# Equip wheelchair + flowing kaftan/poncho + Wave 12B blade prosthetic!
	var seat_rec := stand_rec.duplicate(true)
	(seat_rec["garments"] as Dictionary)["prosthetic_leg_l"] = "prosthetic_leg_blade_l"
	(seat_rec["props"] as Dictionary)["mobility_chair"] = SYNTH_CHAIR_ID
	assert_true(view.apply_recipe(seat_rec))
	assert_true(view.is_seated())

	var skel: Skeleton3D = view.assembler.skeleton
	var gmod: SkeletonModifier3D = view.ground_modifier
	var smod: SkeletonModifier3D = view.seated_modifier
	var imod: SkeletonModifier3D = view.inertia_modifier

	# Standing TwoBoneIK3D MUST stay disabled while seated (even after landing squash!).
	view.on_token_landed(0.5)
	var idle_pose := await _capture_gpu_skeleton_pose(
		skel, ["pelvis", "spine_03", "head", "thigh_l", "calf_l", "foot_l", "hand_l", "hand_r"]
	)
	assert_true(bool(gmod.get("seated_override")), "ground_modifier.seated_override is true")
	assert_false(
		(gmod.get("leg_ik") as TwoBoneIK3D).active, "TwoBoneIK3D stays disabled while seated"
	)

	var pel_p: Vector3 = (idle_pose["pelvis"] as Transform3D).origin
	var kn_p: Vector3 = (idle_pose["calf_l"] as Transform3D).origin
	var ft_p: Vector3 = (idle_pose["foot_l"] as Transform3D).origin
	assert_almost_eq(pel_p.y, 0.490, 0.035, "pelvis locked cleanly onto seat cushion")
	assert_gt(kn_p.z, pel_p.z + 0.25, "knee extends forward cleanly over seat cushion edge")
	assert_gt(ft_p.y, 0.085, "ankle rests above footrest (no foot-through-floor stretch)")
	assert_lt(ft_p.y, 0.24, "ankle stays down on footrest")

	# Seated cloak clearance active above footrests!
	assert_almost_eq(float(imod.get("last_floor_clamp_weight")), 1.0, 0.01)
	assert_gt(
		float(imod.get("last_floor_clamp_y")),
		float(smod.get("footrest_y")),
		"seated cloak floor_clamp_y sits cleanly above footrests"
	)

	# Seated measure_bounds() figure_top (~1.25 m, noticeably below standing).
	var seat_top := float(view.measure_bounds()["top"])
	assert_lt(seat_top, stand_top - 0.25, "seated measure_bounds().top drops below standing")
	assert_between(seat_top, 1.15, 1.35, "Neutral seated figure_top ~= 1.25 m (%.3f)" % seat_top)

	# Local ContactShadowBlob receives 1.05 x 1.15 oval XZ scale.
	var blob: MeshInstance3D = view.contact_shadow_blob
	assert_not_null(blob, "standalone preview keeps ContactShadowBlob")
	assert_almost_eq(blob.scale.x, 1.05, 0.001, "seated shadow X scale == 1.05")
	assert_almost_eq(blob.scale.z, 1.15, 0.001, "seated shadow Z scale == 1.15")

	# Rhythmic seated push-rim arm cadence moves hands forward during walk power stroke.
	smod.call("sync_clip_state", "walk", 0.0)
	var walk_start := await _capture_gpu_skeleton_pose(skel, ["hand_l", "hand_r"])
	smod.call("sync_clip_state", "walk", 0.50)
	var walk_mid := await _capture_gpu_skeleton_pose(skel, ["hand_l", "hand_r"])
	assert_gt(
		(walk_mid["hand_l"] as Transform3D).origin.z,
		(walk_start["hand_l"] as Transform3D).origin.z + 0.08,
		"push-rim power stroke drives hands forward along wheel rim"
	)

	# Seated KO slump (`down01`): pelvis stays on seat, head bows forward, ZERO supine floor plunge!
	smod.call("sync_clip_state", "down01", 1.0)
	var ko_pose := await _capture_gpu_skeleton_pose(
		skel, ["pelvis", "spine_03", "head", "hand_l", "hand_r", "foot_l", "foot_r"]
	)
	var ko_pel := (ko_pose["pelvis"] as Transform3D).origin
	var ko_head := (ko_pose["head"] as Transform3D).origin
	assert_almost_eq(ko_pel.y, pel_p.y, 0.02, "KO slump keeps pelvis firmly on seat cushion")
	assert_gt(ko_head.z, (idle_pose["head"] as Transform3D).origin.z + 0.15, "KO head bows forward")
	assert_lt(ko_head.y, (idle_pose["head"] as Transform3D).origin.y - 0.10, "KO head droops down")
	for bn in ko_pose.keys():
		var by := (ko_pose[bn] as Transform3D).origin.y
		assert_gt(by, 0.10, "KO bone %s stays above floor (y=%.3f, 0 supine plunge)" % [bn, by])

	# Verify batched board ContactShadowBatch & TokenGhost seated ray heights on a BoardToken!
	var token := AvatarTokenFactory.create(seat_rec, "WheelchairHero")
	assert_not_null(token)
	_scene.add_child(token)
	await get_tree().process_frame
	var batch: MultiMeshInstance3D = load(CONTACT_BATCH_PATH).call(
		"find_for_viewport", get_viewport()
	)
	assert_not_null(batch, "board seated token joins shared ContactShadowBatch (+0 draws)")
	batch.call("flush")
	var last_xfs: Array = batch.get("_last_transforms") as Array
	assert_gt(last_xfs.size(), 0, "ContactShadowBatch recorded live transform")
	var bxf: Transform3D = last_xfs[0] as Transform3D
	assert_almost_eq(bxf.basis.x.length(), 1.05, 0.01, "batched shadow X scale == 1.05")
	assert_almost_eq(bxf.basis.z.length(), 1.15, 0.01, "batched shadow Z scale == 1.15")

	var ghost_h := TokenGhost._token_sample_heights(token)
	assert_lt(ghost_h.y, TokenGhost.HEAD_HEIGHT_M, "TokenGhost lowers head ray height when seated")
	assert_lt(
		ghost_h.x, TokenGhost.CHEST_HEIGHT_M, "TokenGhost lowers chest ray height when seated"
	)
	_scene.remove_child(token)
	token.free()


# --- 6. Ethical Randomizer Policy: 0/500 Wheelchair Hits (Real 142-Item Catalog) --------------


func test_ethical_randomizer_never_rolls_wheelchairs_in_500_trials() -> void:
	var pcat := PropCatalog.new()
	assert_eq(
		pcat.load_catalog(), 61, "PropCatalog discovers all 61 real props incl. 3 wheelchairs"
	)
	var gcat := GarmentCatalog.new()
	assert_eq(gcat.load_catalog(), 81, "GarmentCatalog discovers all 81 real garments (142 total)")
	for cid in ["chair_wood_iron", "chair_clockwork_brass", "chair_all_terrain"]:
		assert_true(pcat.has_prop(cid), "real catalog includes %s" % cid)
		assert_true(
			bool(pcat.get_prop(cid).get("assistive_aid", false)),
			"%s declares assistive_aid=true" % cid
		)
	var moods: Variant = load(MOODS_PATH)
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261301
	var chair_hits := 0
	var any_aid_hits := 0
	for _i in 500:
		var rec: Dictionary = moods.call("surprise_recipe", rng, pcat, gcat)
		if CharacterCreatorRecipe.has_mobility_chair(rec):
			chair_hits += 1
		var props: Dictionary = rec.get("props", {})
		for pslot in props.keys():
			if (
				CharacterCreatorRecipe.is_assistive_slot(String(pslot))
				or CharacterCreatorRecipe.is_assistive_prop(String(props[pslot]), pcat)
			):
				any_aid_hits += 1
		var garments: Dictionary = rec.get("garments", {})
		for gslot in garments.keys():
			if (
				CharacterCreatorRecipe.is_assistive_slot(String(gslot))
				or CharacterCreatorRecipe.is_assistive_garment(String(garments[gslot]), gcat)
			):
				any_aid_hits += 1
	assert_eq(chair_hits, 0, "Ethical Randomizer Policy: strictly 0/500 wheelchair hits")
	assert_eq(
		any_aid_hits,
		0,
		"Ethical Randomizer Policy: strictly 0/500 assistive aid hits across all 142 items"
	)


# --- 7. Canonical Wheelchair Seat & Axle Landmarks JSON ---------------------------------------


func test_wheelchair_seat_landmarks_json_exists_and_fits_inside_plinth() -> void:
	assert_true(FileAccess.file_exists(LANDMARKS_PATH), "wheelchair_seat_landmarks.json exists")
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LANDMARKS_PATH))
	assert_true(parsed is Dictionary, "landmarks JSON parses as Dictionary")
	var doc := parsed as Dictionary
	var env: Dictionary = doc.get("plinth_envelope", {})
	assert_lte(float(env.get("verified_max_outer_width_m", 9.0)), 0.661, "width <= 0.66 m")
	assert_lte(float(env.get("verified_total_length_m", 9.0)), 0.861, "length <= 0.86 m")
	assert_lt(
		float(env.get("verified_max_radial_corner_m", 9.0)),
		0.51,
		"all corners strictly inside 1.02 m (0.51 m radius) plinth"
	)
	var presets: Dictionary = doc.get("presets", {})
	for pname in ["neutral", "stout_dwarf", "heavy", "tall_elf"]:
		assert_true(presets.has(pname), "landmarks JSON includes preset %s" % pname)
		var pdata := presets[pname] as Dictionary
		assert_gt(
			float(pdata.get("hip_to_armrest_clearance_m", 0.0)),
			0.025,
			"%s hip-to-armrest clearance > 2.5 cm" % pname
		)
		var ko: Dictionary = pdata.get("seated_ko_slump", {})
		assert_gt(float(ko.get("min_bone_y_m", 0.0)), 0.10, "%s KO min_bone_y > 10 cm" % pname)


# --- 8. Wave 13-2 Full Integration: 3 Real Wheelchairs, 143-Entry Pack & Arcane Navigator -----


func test_all_three_real_wheelchairs_143_pack_and_arcane_navigator_integrate_cleanly() -> void:
	var gcat := GarmentCatalog.new()
	assert_eq(gcat.load_catalog(), 81, "GarmentCatalog discovers all 81 garments")
	var pcat := PropCatalog.new()
	assert_eq(pcat.load_catalog(), 61, "PropCatalog discovers all 61 props (58 + 3 wheelchairs)")
	assert_true(Mpfb2BoardPack.is_available(), "143-entry mpfb2_board_pack is available")
	assert_eq(
		(Mpfb2BoardPack._pack_toc.get("entries", {}) as Dictionary).size(),
		143,
		"mpfb2_board_pack holds all 143 entries (base_body + 81 garments + 61 props)"
	)

	var chair_ids: Array[String] = [
		"chair_wood_iron",
		"chair_clockwork_brass",
		"chair_all_terrain",
	]
	for cid in chair_ids:
		assert_true(pcat.has_prop(cid), "PropCatalog has %s" % cid)
		var pm := pcat.get_prop(cid)
		assert_eq(String(pm.get("slot", "")), "mobility_chair", "%s slot is mobility_chair" % cid)
		assert_true(bool(pm.get("assistive_aid", false)), "%s has assistive_aid=true" % cid)
		assert_true(bool(pm.get("proxy_silhouette", false)), "%s has proxy_silhouette=true" % cid)
		assert_true(
			Mpfb2BoardPack.has_entry(String(pm.get("glb_path", ""))),
			"%s packed in mpfb2_board_pack" % cid
		)
		var rec := CharacterCreatorRecipe.from_archetype("paladin")
		rec["props"]["mobility_chair"] = cid
		var tok := AvatarTokenFactory.create(rec, "Board_%s" % cid)
		_scene.add_child(tok)
		var view := AvatarTokenFactory.mpfb2_view_of(tok)
		var asm: CharacterAssembler = view.assembler
		assert_true(view.is_seated(), "%s seats board token" % cid)
		assert_between(asm.get_all_character_meshes().size(), 2, 3, "%s keeps <= 3 draws" % cid)
		assert_not_null(asm.shadow_proxy_mesh, "%s builds ShadowProxy" % cid)
		assert_not_null(asm.ghost_proxy_mesh, "%s builds GhostProxy" % cid)
		var p_idx := (
			asm.shadow_proxy_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX] as PackedInt32Array
		)
		var p_tris := p_idx.size() / 3
		assert_lte(
			p_tris,
			Mpfb2MeshOptimizer.PROXY_TOTAL_CAP_TRIS_WHEELCHAIR,
			(
				"%s ShadowProxy %d <= %d cap"
				% [cid, p_tris, Mpfb2MeshOptimizer.PROXY_TOTAL_CAP_TRIS_WHEELCHAIR]
			)
		)
		_scene.remove_child(tok)
		tok.free()

	# Verify all 19 archetypes normalize cleanly with zero slot conflicts & Arcane Navigator has
	# a distinct primary palette and full seated board rendering.
	assert_eq(CharacterCreatorRecipe.ARCHETYPE_DEFS.size(), 19, "all 19 archetypes defined")
	var nav_rec := CharacterCreatorRecipe.from_archetype("arcane_navigator")
	assert_eq(String(nav_rec.props.mobility_chair), "chair_clockwork_brass")
	assert_eq(String(nav_rec.garments.head), "head_turban")
	assert_eq(String(nav_rec.garments.torso), "torso_kaftan")
	assert_eq(String(nav_rec.props.face_accessory), "glasses_round")
	assert_eq(String(nav_rec.props.weapon_main), "wand_crystal")
	assert_eq(String(nav_rec.props.weapon_offhand), "offhand_spellbook")
	assert_true(CharacterCreatorRecipe.has_mobility_chair(nav_rec))
	var nav_primary := String((nav_rec.colors as Dictionary).get("primary", "")).to_lower()
	for adef in CharacterCreatorRecipe.ARCHETYPE_DEFS:
		var aid := String(adef["id"])
		var norm := CharacterCreatorRecipe.normalized(CharacterCreatorRecipe.from_archetype(aid))
		assert_eq(String(norm.archetype), aid, "%s normalizes without drift" % aid)
		if aid != "arcane_navigator":
			assert_ne(
				String((norm.colors as Dictionary).get("primary", "")).to_lower(),
				nav_primary,
				"arcane_navigator primary %s distinct from %s" % [nav_primary, aid]
			)

	var nav_tok := AvatarTokenFactory.create(nav_rec, "ArcaneNavigator")
	_scene.add_child(nav_tok)
	var nav_view := AvatarTokenFactory.mpfb2_view_of(nav_tok)
	var nav_asm: CharacterAssembler = nav_view.assembler
	assert_true(nav_view.is_seated(), "Arcane Navigator spawns seated")
	assert_between(nav_asm.get_all_character_meshes().size(), 2, 3, "Arcane Navigator <= 3 draws")
	assert_gte(nav_asm.skeleton.find_bone("wheel_l"), 0, "Arcane Navigator has wheel_l")
	assert_gte(nav_asm.skeleton.find_bone("wheel_r"), 0, "Arcane Navigator has wheel_r")
	_scene.remove_child(nav_tok)
	nav_tok.free()


# --- 9. Wave 13 QA Rework 1 Regressions (P1-1, P1-2, P2-1, P2-2) ------------------------------


static func _cpu_skin_live_mesh(mi: MeshInstance3D, skel: Skeleton3D) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var baked := ArrayMesh.new()
	mi.bake_mesh_from_current_blend_shape_mix(baked)
	var bcount := mi.skin.get_bind_count()
	var mats: Array[Transform3D] = []
	mats.resize(bcount)
	var is_arm := PackedByteArray()
	is_arm.resize(bcount)
	for k in bcount:
		var bn := String(mi.skin.get_bind_name(k))
		var bi := skel.find_bone(bn) if not bn.is_empty() else mi.skin.get_bind_bone(k)
		mats[k] = (
			skel.get_bone_global_pose(bi) * mi.skin.get_bind_pose(k)
			if bi >= 0
			else Transform3D.IDENTITY
		)
		for pfx in Mpfb2SeatedGarmentFitter.ARM_BONE_PREFIXES:
			if bn.begins_with(pfx):
				is_arm[k] = 1
				break
	for s in mi.mesh.get_surface_count():
		var orig := mi.mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = baked.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = orig[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = orig[Mesh.ARRAY_WEIGHTS]
		var vcount := verts.size()
		var stride := bones.size() / maxi(vcount, 1)
		for i in vcount:
			var v := verts[i]
			var p := Vector3.ZERO
			var wsum := 0.0
			var aw := 0.0
			var base := i * stride
			for j in mini(stride, 4):
				var w := weights[base + j]
				if w > 0.0001:
					var k := bones[base + j]
					if k >= 0 and k < bcount:
						p += (mats[k] * v) * w
						wsum += w
						if is_arm[k] != 0:
							aw += w
			out.append({"p": p / wsum if wsum > 0.0001 else v, "arm_w": aw / maxf(wsum, 0.0001)})
	return out


func test_p1_1_seated_garment_containment_and_live_baked_parity() -> void:
	var view: Node3D = load(MPFB2_VIEW_PATH).new()
	view.keep_live_morphs = true
	view.set_living_idle_enabled(false)
	_scene.add_child(view)

	# A. Arcane Navigator #19 (`torso_kaftan` on `chair_clockwork_brass`) Live vs Baked parity
	#    plus strict lateral armrest, wheel, backrest, and under-seat containment!
	var nav_rec := CharacterCreatorRecipe.from_archetype("arcane_navigator")
	assert_true(view.apply_recipe(nav_rec))
	var nav_skel: Skeleton3D = view.assembler.skeleton
	var nav_pts: Array[Dictionary] = []
	var nav_fn := func() -> void:
		if nav_pts.is_empty():
			var mi: MeshInstance3D = view.assembler.get_equipped_meshes("torso")[0]
			nav_pts.assign(_cpu_skin_live_mesh(mi, nav_skel))
	nav_skel.skeleton_updated.connect(nav_fn)
	await get_tree().process_frame
	await get_tree().process_frame
	if nav_skel.skeleton_updated.is_connected(nav_fn):
		nav_skel.skeleton_updated.disconnect(nav_fn)
	assert_gt(nav_pts.size(), 500, "captured posed Arcane Navigator kaftan vertices")
	var seat_hw := float(view.seated_modifier.get("seat_half_width"))
	var arm_inner_x := seat_hw * 0.965
	var nav_arm_clip := 0
	var nav_back_clip := 0
	var nav_max_z := -99.0
	for rec_pt in nav_pts:
		var p := rec_pt["p"] as Vector3
		var aw := float(rec_pt["arm_w"])
		nav_max_z = maxf(nav_max_z, p.z)
		if aw < 0.35 and p.y > 0.05 and p.y < 0.66 and p.z > -0.25 and p.z < 0.30:
			if absf(p.x) > arm_inner_x:
				nav_arm_clip += 1
		if aw < 0.35 and p.y > 0.42 and p.y < 0.88 and absf(p.x) < seat_hw and p.z < -0.155:
			nav_back_clip += 1
	assert_eq(nav_arm_clip, 0, "Arcane Navigator kaftan skirt stays inside armrests/wheels")
	assert_eq(nav_back_clip, 0, "Arcane Navigator kaftan stays forward of backrest")
	assert_lt(nav_max_z, 0.50, "Arcane Navigator kaftan drapes over shins (z < 0.50 m)")

	# Live == Baked parity on Arcane Navigator torso_kaftan (< 0.1 mm).
	var baked_view: Node3D = load(MPFB2_VIEW_PATH).new()
	baked_view.keep_live_morphs = false
	baked_view.set_living_idle_enabled(false)
	_scene.add_child(baked_view)
	assert_true(baked_view.apply_recipe(nav_rec))
	var live_mi: MeshInstance3D = view.assembler.get_equipped_meshes("torso")[0]
	var live_baked := ArrayMesh.new()
	live_mi.bake_mesh_from_current_blend_shape_mix(live_baked)
	var live_v: PackedVector3Array = live_baked.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var merged_v: PackedVector3Array = (
		baked_view.assembler._merged_garments_mesh.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	)
	var grid := {}
	for v in merged_v:
		var k := Vector3i(roundi(v.x * 100.0), roundi(v.y * 100.0), roundi(v.z * 100.0))
		(grid.get_or_add(k, []) as Array).append(v)
	var max_diff := 0.0
	for v in live_v:
		var ck := Vector3i(roundi(v.x * 100.0), roundi(v.y * 100.0), roundi(v.z * 100.0))
		var best := 999.0
		for dx in [-1, 0, 1]:
			for dy in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					for bv in grid.get(ck + Vector3i(dx, dy, dz), []):
						best = minf(best, v.distance_to(bv))
		max_diff = maxf(max_diff, best)
	assert_lt(max_diff, 0.0005, "Arcane Navigator Live == Baked kaftan diff %.4f m" % max_diff)
	_scene.remove_child(baked_view)
	baked_view.free()

	# B. `outer_poncho`, `cloak_traveler`, and `coat_tactical` containment.
	for spec in [
		["outer_poncho", "chair_all_terrain", false],
		["cloak_traveler", "chair_wood_iron", true],
		["coat_tactical", "chair_clockwork_brass", false],
	]:
		var rec := (
			CharacterCreatorRecipe
			. normalized(
				{
					"garments":
					{"torso": "tunic_basic", "legs": "trousers_basic", "outer": spec[0]},
					"props": {"mobility_chair": spec[1]},
					"stance": "idle",
				}
			)
		)
		assert_true(view.apply_recipe(rec))
		var skel: Skeleton3D = view.assembler.skeleton
		var pts: Array[Dictionary] = []
		var fn := func() -> void:
			if pts.is_empty():
				pts.assign(
					_cpu_skin_live_mesh(view.assembler.get_equipped_meshes("outer")[0], skel)
				)
		skel.skeleton_updated.connect(fn)
		await get_tree().process_frame
		await get_tree().process_frame
		if skel.skeleton_updated.is_connected(fn):
			skel.skeleton_updated.disconnect(fn)
		var g_arm := 0
		var g_back := 0
		var g_behind := 0
		for rec_pt in pts:
			var p := rec_pt["p"] as Vector3
			if float(rec_pt["arm_w"]) >= 0.35:
				continue
			if p.y > 0.05 and p.y < 0.66 and p.z > -0.25 and p.z < 0.30 and absf(p.x) > 0.214:
				g_arm += 1
			if p.y > 0.42 and p.y < 0.86 and absf(p.x) < 0.22:
				if p.z < -0.155 and p.z > -0.201:
					g_back += 1
				elif p.z <= -0.201:
					g_behind += 1
		assert_eq(g_arm, 0, "%s stays inside armrests & wheels" % spec[0])
		assert_eq(g_back, 0, "%s does not pierce backrest slats" % spec[0])
		if bool(spec[2]):
			assert_gt(g_behind, 400, "%s drapes cleanly behind backrest" % spec[0])


func test_p1_2_seated_back_item_props_clear_backrest_with_zero_intersection() -> void:
	var view: Node3D = load(MPFB2_VIEW_PATH).new()
	view.keep_live_morphs = true
	view.set_living_idle_enabled(false)
	_scene.add_child(view)
	var props_to_check: Array[String] = [
		"pack_adventurer_bedroll",
		"quiver_arrows",
		"pack_baby_carrier",
		"satchel_alchemist",
		"wings_angelic",
		"wings_bat_fiend",
		"wings_fairy",
	]
	for cid in ["chair_wood_iron", "chair_clockwork_brass", "chair_all_terrain"]:
		var back_rear_z := (
			Mpfb2PropAttacher.ALL_TERRAIN_BACKREST_REAR_Z_M
			if cid == "chair_all_terrain"
			else Mpfb2PropAttacher.DEFAULT_BACKREST_REAR_Z_M
		)
		for pid in props_to_check:
			var rec := (
				CharacterCreatorRecipe
				. normalized(
					{
						"garments": {"torso": "tunic_basic", "legs": "trousers_basic"},
						"props": {"mobility_chair": cid, "back_item": pid},
						"stance": "idle",
					}
				)
			)
			assert_true(view.apply_recipe(rec))
			var skel: Skeleton3D = view.assembler.skeleton
			var stats: Array = []
			var fn := func() -> void:
				if not stats.is_empty():
					return
				var in_back := 0
				var min_z := 99.0
				var max_z := -99.0
				var max_r := 0.0
				var attach_bone := ""
				for pmi in Mpfb2PropAttacher.get_live_prop_meshes(view.assembler):
					if String(pmi.get_meta(&"prop_id", "")) != pid:
						continue
					attach_bone = (pmi.get_parent() as BoneAttachment3D).bone_name
					var gxf := (
						skel.get_bone_global_pose(skel.find_bone(attach_bone)) * pmi.transform
					)
					for s in pmi.mesh.get_surface_count():
						for v in pmi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]:
							var wp: Vector3 = gxf * (v as Vector3)
							min_z = minf(min_z, wp.z)
							max_z = maxf(max_z, wp.z)
							max_r = maxf(max_r, sqrt(wp.x * wp.x + wp.z * wp.z))
							if (
								wp.y >= 0.425
								and wp.y <= 0.885
								and absf(wp.x) <= 0.235
								and wp.z >= back_rear_z
								and wp.z <= -0.150
							):
								in_back += 1
				stats.append([attach_bone, in_back, min_z, max_z, max_r])
			skel.skeleton_updated.connect(fn)
			await get_tree().process_frame
			await get_tree().process_frame
			if skel.skeleton_updated.is_connected(fn):
				skel.skeleton_updated.disconnect(fn)
			var r: Array = stats[0]
			assert_eq(int(r[1]), 0, "%s on %s has 0 backrest intersection" % [pid, cid])
			if pid == "pack_baby_carrier":
				assert_eq(String(r[0]), "spine_03", "baby carrier stays on spine_03")
				assert_gt(float(r[2]), 0.04, "baby carrier sits cleanly on front chest")
			elif pid.begins_with("wings_"):
				assert_eq(String(r[0]), "spine_03", "%s stays on spine_03" % pid)
				assert_lt(float(r[3]), back_rear_z, "%s clears backrest rear on %s" % [pid, cid])
			else:
				assert_eq(String(r[0]), "Root", "%s hangs on chair Root" % pid)
				assert_lt(float(r[3]), back_rear_z, "%s hangs behind backrest on %s" % [pid, cid])
				assert_lt(float(r[4]), 0.51, "%s on %s fits inside 0.51 m plinth" % [pid, cid])


func test_p2_1_seated_push_rim_walk_forearms_clear_armrests() -> void:
	var view: Node3D = load(MPFB2_VIEW_PATH).new()
	view.keep_live_morphs = false
	view.set_living_idle_enabled(false)
	_scene.add_child(view)
	for spec in [
		["Neutral", {}],
		["StoutDwarf", {"build": 0.45, "stature": -0.55, "frame": 0.45, "lineage": 1.0}],
		["Heavy", {"build": 1.0, "stature": 0.2, "frame": 0.6, "lineage": 0.0}],
	]:
		var rec := CharacterCreatorRecipe.normalized(
			{"sliders": spec[1], "props": {"mobility_chair": "chair_wood_iron"}, "stance": "idle"}
		)
		assert_true(view.apply_recipe(rec))
		var skel: Skeleton3D = view.assembler.skeleton
		var smod: SkeletonModifier3D = view.seated_modifier
		var arm_outer_x := float(smod.get("seat_half_width")) * (0.234 / 0.210)
		for phase in [0.05, 0.25, 0.35, 0.58, 0.80]:
			smod.call("sync_clip_state", "walk", phase)
			var posed := await _capture_gpu_skeleton_pose(skel, ["lowerarm_l", "hand_l"])
			var el := (posed["lowerarm_l"] as Transform3D).origin
			var ha := (posed["hand_l"] as Transform3D).origin
			for k in 9:
				var sp := el.lerp(ha, float(k) / 8.0)
				if sp.y <= 0.665:
					assert_gt(sp.x, arm_outer_x + 0.020, "%s t=%.2f clear" % [spec[0], phase])


func test_p2_2_max_all_sliders_wheelchairs_preserve_positive_frame_wheel_clearance() -> void:
	var pcat := Mpfb2PropAttacher.shared_catalog()
	var max_sliders := {"build": 1.0, "stature": 1.0, "frame": -1.0, "lineage": 1.0}
	for cid in ["chair_wood_iron", "chair_clockwork_brass", "chair_all_terrain"]:
		var manifest := pcat.get_prop(cid)
		var m := Mpfb2PropAttacher.compute_wheelchair_metrics(manifest, max_sliders)
		assert_almost_eq(float(m["hip_half_width"]), 0.235, 0.0005)
		var ws := float(m["width_scale"])
		var dx := float(m["axle_x"]) - float(m["base_axle_x"])
		var tpl := Mpfb2PropCache.get_prop_template(String(manifest["glb_path"]))
		var f_pts: Array[Vector3] = []
		var w_pts: Array[Vector3] = []
		var max_r := 0.0
		for sr in tpl["visual_surfaces"]:
			var bn := String((sr as Dictionary).get("bone_name", ""))
			for p in (sr as Dictionary)["arrays"][Mesh.ARRAY_VERTEX]:
				var v := p as Vector3
				var off_hub := Vector2(v.y - 0.27, v.z + 0.085).length() > 0.048
				if bn == "wheel_l":
					max_r = maxf(max_r, sqrt((v.x + dx) * (v.x + dx) + v.z * v.z))
					if off_hub:
						w_pts.append(Vector3(v.x + dx, v.y, v.z))
				elif bn.is_empty():
					max_r = maxf(max_r, sqrt((v.x * ws) * (v.x * ws) + v.z * v.z))
					if v.x > 0.18 and v.y < 0.56 and off_hub:
						f_pts.append(Vector3(v.x * ws, v.y, v.z))
		var min_gap := 999.0
		for v in f_pts:
			for w in w_pts:
				if absf(w.y - v.y) < 0.025 and absf(w.z - v.z) < 0.025:
					min_gap = minf(min_gap, w.x - v.x)
		assert_gt(min_gap, 0.005, "%s max-sliders gap %.2f mm > 5 mm" % [cid, min_gap * 1000.0])
		assert_lt(max_r, 0.510, "%s max-sliders plinth %.4f < 0.510 m" % [cid, max_r])
