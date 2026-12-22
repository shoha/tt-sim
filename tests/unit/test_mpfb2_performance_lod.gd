extends GutTest

## Unit & integration tests for Wave 8.2 MPFB2 avatar performance optimizations:
## (1) Skeleton3D modifiers & Mpfb2ExpressionController gated on TokenAnimationLod
##     (MODIFIER_CALLBACK_MODE_PROCESS_MANUAL): 0 off-screen modifier steps & 0 expression ticks,
##     distance-gated LookAtModifier3D (<= 8 m) and TwoBoneIK3D (<= 10 m), while Creator keeps IDLE.
## (2) Stationary ground-slope raycast caching (base_style == "none"): 0 raycasts after initial
##     settle, clean invalidation on move > 1 mm, yaw > 0.5 deg, drop landing, or explicit refresh.
## (3) Shared immutable ShaderMaterials via packed instance uniforms (<= 10/16 per shader):
##     distinct tokens sharing exact ShaderMaterial RIDs render independent tints, expressions
##     (Attack vs Victory / Cast glow), hidden_fade, and supine floor_clamp_y (0 m vs +2.5 m).

const CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"
const TILE_ATTACK := Vector2(2.0, 0.0)
const TILE_CAST := Vector2(3.0, 0.0)
const TILE_VICTORY := Vector2(2.0, 1.0)

var _old_scene: Node = null
var _scene: Node3D = null
var _cam: Camera3D = null


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node3D.new()
	_scene.name = "Mpfb2PerfLodTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	for node in _scene.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	get_tree().current_scene = _old_scene
	_scene.free()
	_cam = null


func _add_camera(pos: Vector3, target: Vector3, ortho_size: float = 0.0) -> Camera3D:
	var cam := Camera3D.new()
	if ortho_size > 0.0:
		cam.projection = Camera3D.PROJECTION_ORTHOGONAL
		cam.size = ortho_size
	else:
		cam.projection = Camera3D.PROJECTION_PERSPECTIVE
		cam.fov = 50.0
	cam.far = 120.0
	_scene.add_child(cam)
	cam.look_at_from_position(pos, target)
	cam.current = true
	_cam = cam
	return cam


func _spawn_token(recipe: Dictionary, label: String) -> BoardToken:
	var tok := AvatarTokenFactory.create(recipe, label)
	_scene.add_child(tok)
	return tok


func _step_frames(count: int) -> void:
	for _i in count:
		await get_tree().process_frame


# --- 1. Skeleton3D & ExpressionController LOD Gating -----------------------------------------


func test_offscreen_tokens_execute_zero_skeleton_modifier_steps_and_zero_expression_ticks() -> void:
	_add_camera(Vector3(0.0, 12.4, 12.4), Vector3.ZERO, 13.85)
	var tok := _spawn_token(CharacterCreatorRecipe.from_archetype("paladin"), "OffscreenPaladin")
	var view := AvatarTokenFactory.mpfb2_view_of(tok)
	assert_not_null(view)
	var skel: Skeleton3D = view.assembler.skeleton
	var lmod: SkeletonModifier3D = view.living_modifier
	var expr: RefCounted = view.expression_controller

	# Allow TokenAnimationLod (added deferred to viewport) and initial first pose to settle.
	await _step_frames(4)
	assert_eq(
		skel.modifier_callback_mode_process,
		Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL,
		"board token Skeleton3D runs in MODIFIER_CALLBACK_MODE_PROCESS_MANUAL"
	)
	assert_false(view.is_processing(), "LOD-managed Mpfb2TokenView disables per-frame _process()")

	# Park token 500 m off-screen, flush one step so it holds its pose, then count 30 frames.
	tok.rigid_body.position = Vector3(500.0, 0.0, -500.0)
	await _step_frames(3)

	var skel_updates := [0]
	var on_upd := func() -> void: skel_updates[0] += 1
	skel.skeleton_updated.connect(on_upd)
	var breath_before := float(lmod.get("_breath_phase"))
	var expr_before := int(expr.get("step_count"))

	var lod := TokenAnimationLod.for_viewport(get_viewport())
	assert_not_null(lod)
	for _i in 30:
		lod.step(1.0 / 60.0, _cam)
		await get_tree().process_frame

	assert_eq(
		int(skel_updates[0]),
		0,
		"off-screen token executes strictly 0 Skeleton3D modifier updates over 30 frames"
	)
	assert_almost_eq(
		float(lmod.get("_breath_phase")),
		breath_before,
		0.00001,
		"off-screen LivingMotionModifier breath phase does not advance"
	)
	assert_eq(
		int(expr.get("step_count")),
		expr_before,
		"off-screen token executes strictly 0 Mpfb2ExpressionController ticks over 30 frames"
	)

	# Moving back on-screen resumes LOD stepping & expression ticks cleanly.
	tok.rigid_body.position = Vector3.ZERO
	for _i in 10:
		lod.step(1.0 / 60.0, _cam)
		await get_tree().process_frame
	assert_gt(int(skel_updates[0]), 0, "on-screen token resumes Skeleton3D LOD updates")
	assert_gt(int(expr.get("step_count")), expr_before, "on-screen token resumes expression ticks")
	skel.skeleton_updated.disconnect(on_upd)

	# Character Creator preview keeps IDLE mode so live sliders & smooth turntable stay immediate.
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	var preview_skel: Skeleton3D = creator.preview.view.assembler.skeleton
	assert_eq(
		preview_skel.modifier_callback_mode_process,
		Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_IDLE,
		"Character Creator preview keeps Skeleton3D in IDLE mode"
	)
	creator.cancel()


func test_look_at_and_leg_ik_modifiers_are_strictly_distance_gated() -> void:
	# At Tabletop Home Ortho (size = 13.85, dist ~17.6 m), LookAt & TwoBoneIK stay inactive.
	var cam := _add_camera(Vector3(0.0, 12.4, 12.4), Vector3.ZERO, 13.85)
	var tok := _spawn_token(CharacterCreatorRecipe.from_archetype("paladin"), "LodGatePaladin")
	var view := AvatarTokenFactory.mpfb2_view_of(tok)
	var lmod: SkeletonModifier3D = view.living_modifier
	var gmod: SkeletonModifier3D = view.ground_modifier
	var head_look := lmod.get("head_look_at") as LookAtModifier3D
	var neck_look := lmod.get("neck_look_at") as LookAtModifier3D
	var leg_ik := gmod.get("leg_ik") as TwoBoneIK3D
	var leg_lim := gmod.get("leg_vel_limit") as LimitAngularVelocityModifier3D

	await _step_frames(6)
	assert_false(head_look.active, "HeadLookAt disabled at tabletop ortho zoom")
	assert_false(neck_look.active, "NeckLookAt disabled at tabletop ortho zoom")
	assert_false(leg_ik.active, "TwoBoneIK3D inactive on idle flat tabletop token")
	assert_false(leg_lim.active, "LimitAngularVelocityModifier3D inactive on idle flat token")

	# Close-up perspective camera (5 m <= 8 m) activates bounded LookAtModifier3D.
	cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	cam.fov = 45.0
	cam.look_at_from_position(Vector3(0.0, 1.5, 5.0), Vector3(0.0, 1.2, 0.0))
	var lod := TokenAnimationLod.for_viewport(get_viewport())
	for _i in 6:
		lod.step(1.0 / 30.0, cam)
		await get_tree().process_frame
	assert_true(head_look.active, "HeadLookAt active at 5 m close-up perspective camera")
	assert_true(neck_look.active, "NeckLookAt active at 5 m close-up perspective camera")

	# Pulling perspective camera beyond 8 m (12 m) cleanly disables LookAtModifier3D again.
	cam.look_at_from_position(Vector3(0.0, 3.0, 12.0), Vector3(0.0, 1.0, 0.0))
	for _i in 6:
		lod.step(1.0 / 30.0, cam)
		await get_tree().process_frame
	assert_false(head_look.active, "HeadLookAt disabled cleanly beyond 8 m")
	assert_false(neck_look.active, "NeckLookAt disabled cleanly beyond 8 m")


# --- 2. Stationary Ground-Slope Raycast Caching ----------------------------------------------


func test_stationary_ground_slope_raycasts_are_cached_and_invalidate_on_move_or_turn() -> void:
	# Build real StaticBody3D terrain floor on layer 1 so physics raycasts hit geometry.
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40.0, 0.2, 40.0)
	col.shape = box
	col.position = Vector3(0.0, -0.1, 0.0)
	floor_body.add_child(col)
	_scene.add_child(floor_body)

	# Close-up camera within IK_LOD_DISTANCE_M (10 m) so base_style="none" slope probing runs.
	var cam := _add_camera(Vector3(0.0, 2.0, 5.0), Vector3(0.0, 0.8, 0.0))
	var tok := _spawn_token(CharacterCreatorRecipe.from_archetype("paladin"), "SlopePaladin")
	var view := AvatarTokenFactory.mpfb2_view_of(tok)
	var gmod: SkeletonModifier3D = view.ground_modifier
	var skel: Skeleton3D = view.assembler.skeleton
	assert_false(view.has_base_disc(), "Paladin defaults to base_style='none'")

	await _step_frames(4)
	gmod._process_modification_with_delta(0.033)
	var after_settle := int(gmod.get("slope_raycast_count"))
	assert_eq(after_settle, 2, "initial settle emits exactly 2 foot raycasts (L + R)")

	# Stepping 45 frames (~1.5 s, > 12x SLOPE_RAY_INTERVAL_S) while stationary emits 0 raycasts!
	for _i in 45:
		gmod._process_modification_with_delta(0.033)
	assert_eq(
		int(gmod.get("slope_raycast_count")),
		after_settle,
		"stationary token emits strictly 0 ground-slope raycasts over 45 frames"
	)

	# Sub-millimeter micro-jitter (< 1 mm) must NOT invalidate the cache.
	tok.rigid_body.position = Vector3(0.0003, 0.0, 0.0)
	gmod._process_modification_with_delta(0.033)
	assert_eq(
		int(gmod.get("slope_raycast_count")),
		after_settle,
		"sub-1 mm micro-jitter keeps raycast cache valid"
	)

	# Moving > 1 mm invalidates cleanly, casts 2 rays once, then settles back to 0 raycasts.
	tok.rigid_body.position = Vector3(0.50, 0.0, 0.25)
	gmod._process_modification_with_delta(0.033)
	var after_move := int(gmod.get("slope_raycast_count"))
	assert_eq(after_move, after_settle + 2, "moving > 1 mm invalidates and casts 2 foot rays")
	for _i in 20:
		gmod._process_modification_with_delta(0.033)
	assert_eq(
		int(gmod.get("slope_raycast_count")),
		after_move,
		"returns to 0 raycasts while stationary at new position"
	)

	# Rotating > 0.5 deg invalidates cleanly and casts 2 rays.
	tok.rigid_body.rotation.y = deg_to_rad(15.0)
	gmod._process_modification_with_delta(0.033)
	var after_turn := int(gmod.get("slope_raycast_count"))
	assert_eq(after_turn, after_move + 2, "rotating > 0.5 deg invalidates and casts 2 foot rays")

	# Explicit terrain refresh invalidates cleanly.
	view.invalidate_ground_slope()
	gmod._process_modification_with_delta(0.033)
	assert_eq(
		int(gmod.get("slope_raycast_count")),
		after_turn + 2,
		"explicit invalidate_ground_slope() triggers fresh slope raycast"
	)
	assert_true(is_instance_valid(cam) and is_instance_valid(skel))


# --- 3. Shared Immutable ShaderMaterials via Packed Instance Uniforms ------------------------


func test_shared_shader_materials_render_independent_tints_expressions_fade_and_floor_clamp(
) -> void:
	# Verify all 3 MPFB2 shaders stay comfortably under Godot's 16 instance-uniform hard cap.
	var common_src := FileAccess.get_file_as_string(
		"res://addons/character_creator/shaders/ttsim_painted_common.gdshaderinc"
	)
	for spath in [
		"res://addons/character_creator/shaders/body_cutout.gdshader",
		"res://addons/character_creator/shaders/garment_painted.gdshader",
		"res://addons/character_creator/shaders/hair_cards.gdshader",
	]:
		var sh_src := FileAccess.get_file_as_string(spath)
		var inst_count := 0
		for src in [common_src, sh_src]:
			for line in src.split("\n"):
				if line.strip_edges().begins_with("instance uniform "):
					inst_count += 1
		assert_lte(
			inst_count,
			10,
			"%s stays <= 10/16 instance uniforms (got %d)" % [spath.get_file(), inst_count]
		)

	# Spawn 2 Paladins with completely DIFFERENT colors across all 8 semantic color slots.
	var rec_a := CharacterCreatorRecipe.from_archetype("paladin")
	rec_a["colors"]["skin"] = "#ecc5a8"
	rec_a["colors"]["eyes"] = "#2d7be0"
	rec_a["colors"]["hair"] = "#d6a852"
	rec_a["colors"]["primary"] = "#9c4338"
	rec_a["colors"]["secondary"] = "#3e7852"
	rec_a["colors"]["accent"] = "#e8c04e"
	rec_a["colors"]["metal"] = "#bcc7d6"
	rec_a["colors"]["leather"] = "#6e462a"

	var rec_b := CharacterCreatorRecipe.from_archetype("paladin")
	rec_b["colors"]["skin"] = "#7c4f36"
	rec_b["colors"]["eyes"] = "#3fa856"
	rec_b["colors"]["hair"] = "#353d4f"
	rec_b["colors"]["primary"] = "#5b3f8c"
	rec_b["colors"]["secondary"] = "#4c5870"
	rec_b["colors"]["accent"] = "#40d0f0"
	rec_b["colors"]["metal"] = "#7c777c"
	rec_b["colors"]["leather"] = "#4e392a"

	var tok_a := _spawn_token(rec_a, "PaladinRed")
	var tok_b := _spawn_token(rec_b, "PaladinViolet")
	tok_a.rigid_body.position = Vector3(-1.5, 0.0, 0.0)
	tok_b.rigid_body.position = Vector3(1.5, 2.5, 0.0)
	await _step_frames(3)

	var view_a := AvatarTokenFactory.mpfb2_view_of(tok_a)
	var view_b := AvatarTokenFactory.mpfb2_view_of(tok_b)
	var asm_a: CharacterAssembler = view_a.assembler
	var asm_b: CharacterAssembler = view_b.assembler

	# 100% of character surface materials share the EXACT SAME ShaderMaterial RID!
	var meshes_a := asm_a.get_all_character_meshes()
	var meshes_b := asm_b.get_all_character_meshes()
	assert_eq(meshes_a.size(), meshes_b.size(), "same character mesh count")
	var shared_surfs := 0
	var total_surfs := 0
	for i in meshes_a.size():
		var ma := meshes_a[i]
		var mb := meshes_b[i]
		for s in ma.mesh.get_surface_count():
			total_surfs += 1
			var sm_a := ma.get_active_material(s)
			var sm_b := mb.get_active_material(s)
			assert_same(
				sm_a,
				sm_b,
				(
					"%s surf %d shares exact ShaderMaterial resource across distinct-colored tokens"
					% [ma.name, s]
				)
			)
			assert_eq(
				sm_a.get_rid(),
				sm_b.get_rid(),
				"%s surf %d shares exact GPU ShaderMaterial RID" % [ma.name, s]
			)
			if sm_a.get_rid() == sm_b.get_rid():
				shared_surfs += 1
	assert_eq(shared_surfs, total_surfs, "100% of character ShaderMaterials shared")
	assert_lte(
		total_surfs, 4, "merged board token has <= 4 visible surfaces (got %d)" % total_surfs
	)
	assert_gte(total_surfs, 3, "verified BaseBody + MergedGarments + MergedHairCards surfaces")

	# Independent skin, eye, brow, hair, and merged garment tints on shared materials!
	var skin_a: Color = asm_a.body_mesh.get_instance_shader_parameter(&"skin_color")
	var skin_b: Color = asm_b.body_mesh.get_instance_shader_parameter(&"skin_color")
	assert_ne(skin_a, skin_b, "independent skin_color on shared body_cutout material")
	assert_true(skin_a.is_equal_approx(Color.html("#ecc5a8")), "PaladinA skin matches")
	assert_true(skin_b.is_equal_approx(Color.html("#7c4f36")), "PaladinB skin matches")

	var eye_a: Color = asm_a.body_mesh.get_instance_shader_parameter(&"face_eye_color")
	var eye_b: Color = asm_b.body_mesh.get_instance_shader_parameter(&"face_eye_color")
	assert_true(eye_a.is_equal_approx(Color.html("#2d7be0")), "PaladinA blue eyes")
	assert_true(eye_b.is_equal_approx(Color.html("#3fa856")), "PaladinB emerald eyes")

	var cuirass_a := asm_a.get_equipped_meshes("armor")[0]
	var cuirass_b := asm_b.get_equipped_meshes("armor")[0]
	var cols_a: PackedColorArray = cuirass_a.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var cols_b: PackedColorArray = cuirass_b.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	assert_gt(cols_a.size(), 0, "MergedGarments bakes vertex colors for PaladinA")
	assert_eq(cols_a.size(), cols_b.size(), "same merged vertex count for recolored Paladins")
	var saw_diff_tint := false
	for vi in mini(cols_a.size(), cols_b.size()):
		if not cols_a[vi].is_equal_approx(cols_b[vi]):
			saw_diff_tint = true
			break
	assert_true(
		saw_diff_tint,
		"distinct-colored Paladins bake independent vertex tints on 1 shared material"
	)

	# Independent face_state expressions (Attack vs Victory, then Cast glow vs 0) on shared RID!
	view_a.expression_controller.call("sync_now", "attack_melee", 0.42)
	view_b.expression_controller.call("sync_now", "victory", 0.50)
	var st_a: Vector4 = asm_a.body_mesh.get_instance_shader_parameter(&"face_state")
	var st_b: Vector4 = asm_b.body_mesh.get_instance_shader_parameter(&"face_state")
	assert_eq(Vector2(st_a.x, st_a.y), TILE_ATTACK, "PaladinA shows Attack tile")
	assert_eq(Vector2(st_b.x, st_b.y), TILE_VICTORY, "PaladinB shows Victory tile")
	view_a.expression_controller.call("sync_now", "cast_spell", 0.50)
	st_a = asm_a.body_mesh.get_instance_shader_parameter(&"face_state")
	st_b = asm_b.body_mesh.get_instance_shader_parameter(&"face_state")
	assert_eq(Vector2(st_a.x, st_a.y), TILE_CAST, "PaladinA shows Cast tile")
	assert_gt(st_a.z, 0.7, "PaladinA arcane glow active")
	assert_almost_eq(st_b.z, 0.0, 0.001, "PaladinB arcane glow stays 0 on shared material")

	# Independent GM-hidden Bayer fade (PaladinA hidden = 0.5, PaladinB opaque = 0.0).
	tok_a.set_visible_to_players(false)
	assert_almost_eq(
		float(asm_a.body_mesh.get_instance_shader_parameter(&"hidden_fade")),
		0.5,
		0.001,
		"PaladinA GM-hidden fade == 0.5"
	)
	assert_almost_eq(
		float(asm_b.body_mesh.get_instance_shader_parameter(&"hidden_fade")),
		0.0,
		0.001,
		"PaladinB remains opaque (hidden_fade == 0.0) on shared material"
	)

	# Independent floor_clamp_y during supine down01 at y = 0.0 m vs y = +2.5 m!
	var imod_a: SkeletonModifier3D = view_a.inertia_modifier
	var imod_b: SkeletonModifier3D = view_b.inertia_modifier
	imod_a.set("current_clip_id", "down01")
	imod_b.set("current_clip_id", "down01")
	imod_a.call("sync_floor_clamp", true)
	imod_b.call("sync_floor_clamp", true)
	var cloak_a := asm_a.get_equipped_meshes("outer")[0]
	var cloak_b := asm_b.get_equipped_meshes("outer")[0]
	assert_same(
		cloak_a.get_active_material(0),
		cloak_b.get_active_material(0),
		"cloaks share exact ShaderMaterial RID"
	)
	var fc_a: Vector4 = cloak_a.get_instance_shader_parameter(&"instance_floor_clamp")
	var fc_b: Vector4 = cloak_b.get_instance_shader_parameter(&"instance_floor_clamp")
	assert_gt(fc_a.x, 0.99, "PaladinA cloak floor_clamp_weight active")
	assert_gt(fc_b.x, 0.99, "PaladinB cloak floor_clamp_weight active")
	assert_almost_eq(fc_a.y, 0.004, 0.002, "PaladinA floor_clamp_y rests at y = 0.0 m")
	assert_almost_eq(fc_b.y, 2.504, 0.002, "PaladinB floor_clamp_y tracks y = +2.5 m")
