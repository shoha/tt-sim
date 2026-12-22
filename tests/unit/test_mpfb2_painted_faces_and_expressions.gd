extends GutTest

## Unit & integration tests for Ticket 37:
## - Production smooth socketless 3D head (assets/base_mesh/base_body.glb): 53 bones, 50 morphs,
##   distortion-free front-face UV2 channel, and zero retired Eye/EyeTearLine/MouthInterior meshes.
## - Production 2D painted gouache/ink face atlas & R/G/B tint masks (2048x1024, 4x2 grid).
## - Live Eye Color & Hair/Brow Color swatch propagation to body_cutout.gdshader uniforms.
## - Lazy-loaded action-synced Mpfb2ExpressionController across all 8 frames, Demeanor baseline,
##   organic randomized blinks, drag pickup focus, heavy drop thud micro-wince, KO hold, revive
##   wake-up blink, and live Mpfb2CharacterCreator stance preview.

const CREATOR_PATH := "res://scenes/ui/mpfb2_character_creator.gd"
const EXPR_CTRL_PATH := "res://scenes/board_token/mpfb2_expression_controller.gd"
const BODY_SHADER_PATH := "res://addons/character_creator/shaders/body_cutout.gdshader"
const FACE_ATLAS_PATH := "res://assets/materials/face_atlas_2d.png"
const FACE_MASK_PATH := "res://assets/materials/face_atlas_2d_mask.png"

const TILE_IDLE := Vector2(0.0, 0.0)
const TILE_COMBAT := Vector2(1.0, 0.0)
const TILE_ATTACK := Vector2(2.0, 0.0)
const TILE_CAST := Vector2(3.0, 0.0)
const TILE_HURT := Vector2(0.0, 1.0)
const TILE_KO := Vector2(1.0, 1.0)
const TILE_VICTORY := Vector2(2.0, 1.0)
const TILE_BLINK := Vector2(3.0, 1.0)

const RETIRED_SUBMESHES: Array[String] = [
	"Eyes",
	"Eyebrows",
	"Eyelashes",
	"EyeTearLine",
	"EyeCornea",
	"MouthInterior",
]

var _old_scene: Node = null
var _scene: Node = null


func before_each() -> void:
	_old_scene = get_tree().current_scene
	_scene = Node.new()
	_scene.name = "Mpfb2PaintedFaceTestScene"
	get_tree().root.add_child(_scene)
	get_tree().current_scene = _scene


func after_each() -> void:
	for node in _scene.find_children("ColorRect", "ColorRect", true, false):
		UIManager.unregister_overlay(node as Control)
	get_tree().current_scene = _old_scene
	_scene.free()


func _spawn_token(archetype_id: String = "paladin") -> BoardToken:
	var recipe := CharacterCreatorRecipe.from_archetype(archetype_id)
	var token := AvatarTokenFactory.create(recipe, archetype_id.capitalize())
	_scene.add_child(token)
	return token


func _make_body_material() -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(BODY_SHADER_PATH) as Shader
	return mat


# --- 1. Production socketless 3D head -----------------------------------------------------------


func test_socketless_base_body_preserves_53_bones_morphs_uv2_and_retires_eye_meshes() -> void:
	var token := _spawn_token("paladin")
	var view := AvatarTokenFactory.mpfb2_view_of(token)
	assert_not_null(view)
	var asm: CharacterAssembler = view.assembler
	assert_not_null(asm)
	assert_not_null(asm.skeleton)
	assert_not_null(asm.body_mesh)

	# All 53 bones preserved with key rig hierarchy intact.
	assert_eq(asm.skeleton.get_bone_count(), 53, "socketless base_body keeps exact 53 bones")
	for bname in [
		"pelvis", "spine_01", "spine_02", "spine_03", "neck_01", "head", "foot_l", "foot_r"
	]:
		assert_gte(asm.skeleton.find_bone(bname), 0, "bone '%s' present" % bname)

	# All 50 morph targets from morph_manifest.json preserved on the live base_body.glb template,
	# while finalized board tokens bake static morphs to 0 blendshapes for GPU efficiency.
	var manifest_text := FileAccess.get_file_as_string("res://assets/base_mesh/morph_manifest.json")
	var manifest: Dictionary = JSON.parse_string(manifest_text)
	var morph_list: Array = manifest.get("morphs", [])
	assert_eq(morph_list.size(), 50, "manifest defines 50 morphs")
	var live_asm := CharacterAssembler.new()
	_scene.add_child(live_asm)
	assert_eq(live_asm.load_base_character(), OK, "live base_body.glb loads")
	for entry in morph_list:
		var mid := String((entry as Dictionary).get("id", ""))
		assert_gte(
			live_asm.body_mesh.find_blend_shape_by_name(mid),
			0,
			"live BaseBody preserves morph '%s'" % mid
		)
	assert_eq(
		asm.body_mesh.get_blend_shape_count(),
		0,
		"board token BaseBody bakes static morphs to 0 blendshapes"
	)

	# Zero retired legacy facial submeshes (Eyes, Eyebrows, Eyelashes, EyeTearLine, MouthInterior).
	for sub_name in RETIRED_SUBMESHES:
		assert_null(
			asm.skeleton.get_node_or_null(sub_name),
			"retired submesh '%s' removed from production base_body.glb" % sub_name
		)

	# BaseBody carries both UV0 (garment cutout) and UV2 (front-face 2D atlas) channels cleanly.
	var arrays := asm.body_mesh.mesh.surface_get_arrays(0)
	var uv0: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var uv2: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV2]
	assert_gt(uv0.size(), 10000, "UV0 array populated")
	assert_eq(uv2.size(), uv0.size(), "UV2 array matches vertex count")

	var inside_face := 0
	var outside_face := 0
	for uv in uv2:
		if uv.x > 0.01 and uv.x < 0.99 and uv.y > 0.01 and uv.y < 0.99:
			inside_face += 1
		elif uv.x < 0.0 or uv.x > 1.0 or uv.y < 0.0 or uv.y > 1.0:
			outside_face += 1
	assert_gt(
		inside_face, 1000, "front-face UV2 covers socketless face dome (%d verts)" % inside_face
	)
	assert_gt(
		outside_face,
		5000,
		"non-face body UV2 safely parked outside [0,1] (%d verts)" % outside_face
	)


# --- 2. 2D Face Atlas & Tint Mask textures ------------------------------------------------------


func test_face_atlas_and_tint_mask_load_at_2048x1024_with_valid_channels() -> void:
	var atlas_tex := MaterialLibrary.load_texture(FACE_ATLAS_PATH)
	var mask_tex := MaterialLibrary.load_texture(FACE_MASK_PATH)
	assert_not_null(atlas_tex, "face_atlas_2d.png loads")
	assert_not_null(mask_tex, "face_atlas_2d_mask.png loads")
	if atlas_tex == null or mask_tex == null:
		return

	var atlas_img := atlas_tex.get_image()
	var mask_img := mask_tex.get_image()
	assert_true(atlas_img.has_mipmaps(), "face atlas imports with mipmaps enabled")
	assert_true(mask_img.has_mipmaps(), "face mask imports with mipmaps enabled")
	if atlas_img.is_compressed():
		atlas_img.decompress()
	if mask_img.is_compressed():
		mask_img.decompress()

	assert_eq(atlas_img.get_size(), Vector2i(2048, 1024), "face atlas is 2048x1024 (4x2 x 512px)")
	assert_eq(mask_img.get_size(), Vector2i(2048, 1024), "face mask is 2048x1024 (4x2 x 512px)")

	# Verify each of the 8 tiles has painted artwork + brow tint (G); open-eye tiles have iris (R);
	# ONLY tile (3,0) Cast carries arcane eye-glow mask (B).
	for row in 2:
		for col in 4:
			var stats := _sample_tile_stats(atlas_img, mask_img, col, row)
			assert_gt(int(stats.opaque), 50, "tile (%d,%d) has painted face artwork" % [col, row])
			assert_gt(int(stats.brow), 10, "tile (%d,%d) has G-channel brow tint mask" % [col, row])
			var is_open_eye := row == 0
			if is_open_eye:
				assert_gt(
					int(stats.iris),
					10,
					"open-eye tile (%d,%d) has R-channel iris tint mask" % [col, row]
				)
			var is_cast := col == 3 and row == 0
			if is_cast:
				assert_gt(int(stats.glow), 10, "Cast tile (3,0) has B-channel arcane glow mask")
			else:
				assert_eq(
					int(stats.glow),
					0,
					"non-Cast tile (%d,%d) keeps B-channel arcane glow zero" % [col, row]
				)


func _sample_tile_stats(atlas: Image, mask: Image, col: int, row: int) -> Dictionary:
	var x0 := col * 512
	var y0 := row * 512
	var opaque := 0
	var iris := 0
	var brow := 0
	var glow := 0
	for dy in range(16, 496, 8):
		for dx in range(16, 496, 8):
			if atlas.get_pixel(x0 + dx, y0 + dy).a > 0.2:
				opaque += 1
			var mp := mask.get_pixel(x0 + dx, y0 + dy)
			if mp.r > 0.25:
				iris += 1
			if mp.g > 0.25:
				brow += 1
			if mp.b > 0.25:
				glow += 1
	return {"opaque": opaque, "iris": iris, "brow": brow, "glow": glow}


# --- 3. Live Eye & Hair/Brow color shader tinting -----------------------------------------------


func test_eye_and_hair_color_changes_update_body_cutout_shader_uniforms_live() -> void:
	var token := _spawn_token("paladin")
	var view := AvatarTokenFactory.mpfb2_view_of(token)
	var mat: ShaderMaterial = view.assembler.body_material
	assert_not_null(mat, "BaseBody ShaderMaterial present")
	assert_true(bool(mat.get_shader_parameter("face_atlas_enabled")), "2D face atlas enabled")
	assert_eq(mat.get_shader_parameter("face_atlas_grid"), Vector2(4.0, 2.0))

	# Switch Eye & Hair colors through AvatarTokenFactory.set_recipe and verify live uniforms.
	var custom := CharacterCreatorRecipe.from_archetype("paladin")
	custom["colors"]["eyes"] = "#3fa856"
	custom["colors"]["hair"] = "#a84820"
	assert_true(AvatarTokenFactory.set_recipe(token, custom))

	var expected_colors := CharacterCreatorRecipe.resolve_colors(custom)
	var eye_u: Color = mat.get_shader_parameter("face_eye_color")
	var brow_u: Color = mat.get_shader_parameter("face_brow_color")
	var exp_eye: Color = expected_colors["eyes"]
	var exp_brow: Color = expected_colors["eyebrows"]
	assert_almost_eq(eye_u.r, exp_eye.r, 0.002, "face_eye_color.r matches emerald swatch")
	assert_almost_eq(eye_u.g, exp_eye.g, 0.002, "face_eye_color.g matches emerald swatch")
	assert_almost_eq(eye_u.b, exp_eye.b, 0.002, "face_eye_color.b matches emerald swatch")
	assert_almost_eq(
		brow_u.r, exp_brow.r, 0.002, "face_brow_color.r matches contrast-floored auburn"
	)
	assert_almost_eq(
		brow_u.g, exp_brow.g, 0.002, "face_brow_color.g matches contrast-floored auburn"
	)
	assert_almost_eq(
		brow_u.b, exp_brow.b, 0.002, "face_brow_color.b matches contrast-floored auburn"
	)

	# Verify live updates inside Mpfb2CharacterCreator swatch clicks as well.
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	creator.pick_color("eyes", "#8b4ee8")
	creator.pick_color("hair", "#353d4f")
	var pmat: ShaderMaterial = creator.preview.view.assembler.body_material
	var peye: Color = pmat.get_shader_parameter("face_eye_color")
	var exp_violet := Color.html("#8b4ee8")
	assert_almost_eq(peye.r, exp_violet.r, 0.002, "creator Eye Color swatch updates face_eye_color")
	assert_almost_eq(peye.b, exp_violet.b, 0.002, "creator Eye Color swatch updates face_eye_color")
	creator.cancel()


# --- 4. ExpressionController state machine & gameplay integration -------------------------------


func test_expression_controller_maps_all_eight_frames_demeanor_and_action_ramps() -> void:
	var ctrl_script: Variant = load(EXPR_CTRL_PATH)
	assert_not_null(ctrl_script, "mpfb2_expression_controller.gd loads by path")
	var ctrl: RefCounted = ctrl_script.new()
	var mat := _make_body_material()
	ctrl.call("bind_material", mat)
	ctrl.call("set_rng_seed", 42)

	# Demeanor baseline: Warm/Balanced (>= -0.35) -> Idle; Fierce (< -0.35) -> Combat.
	ctrl.call("set_demeanor", 0.25)
	for clip in ["idle", "idle_proud", "walk", "walk_proud", "walk_heavy", "run", "pose_relaxed"]:
		ctrl.call("sync_now", clip, 0.25)
		assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "warm %s -> Idle" % clip)
		assert_almost_eq(float(mat.get_shader_parameter("face_arcane_glow")), 0.0, 0.001)

	ctrl.call("set_demeanor", -0.50)
	for clip in ["idle", "walk", "run", "pose_relaxed"]:
		ctrl.call("sync_now", clip, 0.25)
		assert_eq(
			mat.get_shader_parameter("face_atlas_tile"), TILE_COMBAT, "fierce %s -> Combat" % clip
		)

	# Combat / Heroic clips always select Combat even with Warm demeanor.
	ctrl.call("set_demeanor", 0.75)
	for clip in ["combat_idle", "pose_heroic"]:
		ctrl.call("sync_now", clip, 0.25)
		assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_COMBAT, "%s -> Combat" % clip)

	# attack_melee ramps Combat -> Attack across slash window -> Combat.
	ctrl.call("sync_now", "attack_melee", 0.05)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_COMBAT, "attack windup -> Combat")
	ctrl.call("sync_now", "attack_melee", 0.42)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"), TILE_ATTACK, "attack slash -> Battle Cry"
	)
	ctrl.call("sync_now", "attack_melee", 0.88)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_COMBAT, "attack recovery -> Combat")

	# cast_spell selects Cast + luminous arcane eye glow peaking across cast peak.
	ctrl.call("sync_now", "cast_spell", 0.50)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_CAST, "cast_spell -> Cast")
	assert_gt(
		float(mat.get_shader_parameter("face_arcane_glow")),
		0.80,
		"cast_spell activates arcane eye luminescence"
	)

	# damage01 -> instant Hurt (> <) recoil, zero glow.
	ctrl.call("sync_now", "damage01", 0.10)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_HURT, "damage01 -> Hurt (> <)")
	assert_almost_eq(float(mat.get_shader_parameter("face_arcane_glow")), 0.0, 0.001)

	# victory -> Victory (^ ^), wave -> friendly smile / Victory accent across peak.
	ctrl.call("sync_now", "victory", 0.50)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_VICTORY, "victory -> Joy (^ ^)")
	ctrl.call("sync_now", "wave", 0.05)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "wave entry -> friendly smile"
	)
	ctrl.call("sync_now", "wave", 0.48)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_VICTORY, "wave peak -> Joy accent")

	# KO holds across down01_start & down01 until revive() smoothly wakes via a blink.
	ctrl.call("sync_now", "down01_start", 0.30)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_KO, "down01_start -> KO")
	ctrl.call("step", 6.0, "down01", 0.50)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"), TILE_KO, "down01 holds KO without blinking"
	)

	ctrl.call("on_revive")
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_BLINK, "revive wakes via Blink")
	# Even if AnimationTree is mid-crossfade out of down01 on next frame, stay waking cleanly.
	ctrl.call("step", 0.05, "down01", 0.55)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"),
		TILE_BLINK,
		"wake blink holds through crossfade"
	)
	ctrl.call("step", 0.16, "idle", 0.10)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "wakes cleanly to Idle baseline"
	)


func test_organic_blink_drag_focus_and_heavy_drop_thud_wince() -> void:
	var ctrl_script: Variant = load(EXPR_CTRL_PATH)
	var ctrl: RefCounted = ctrl_script.new()
	var mat := _make_body_material()
	ctrl.call("bind_material", mat)
	ctrl.call("set_rng_seed", 1337)
	ctrl.call("set_demeanor", 0.0)

	# Step in 0.05s increments across 6.5s: organic blink MUST occur within [2.5..5.5s] and recover.
	var blink_frames := 0
	var returned_to_idle := false
	for _i in 130:
		ctrl.call("step", 0.05, "idle", 0.0)
		var tile: Vector2 = mat.get_shader_parameter("face_atlas_tile")
		if tile == TILE_BLINK:
			blink_frames += 1
		elif blink_frames > 0 and tile == TILE_IDLE:
			returned_to_idle = true
			break
	assert_between(
		blink_frames, 1, 5, "organic 0.12s blink fires briefly (frames=%d)" % blink_frames
	)
	assert_true(returned_to_idle, "eye opens cleanly back to Idle after blink")

	# Disabling living motion (AvatarThumbnails / deterministic mode) suppresses all random blinks.
	ctrl.call("set_living_enabled", false)
	for _i in 120:
		ctrl.call("step", 0.05, "idle", 0.0)
		assert_eq(
			mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "no blinks when living=false"
		)
	ctrl.call("set_living_enabled", true)

	# Drag pickup shows focused Combat expression; drag end restores Idle.
	ctrl.call("on_drag_started")
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_COMBAT, "drag pickup -> focused")
	ctrl.call("on_drag_ended")
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "drag end -> Idle")

	# Light landing (< 0.30m) does NOT wince; heavy drop thud (>= 0.30m) triggers micro-wince.
	ctrl.call("on_token_landed", 0.15)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "light drop 0.15m -> no wince"
	)
	ctrl.call("on_token_landed", 0.35)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"), TILE_HURT, "heavy drop 0.35m -> micro-wince"
	)
	ctrl.call("step", 0.22, "idle", 0.0)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "recovers cleanly after thud")


func test_live_board_token_and_character_creator_sync_expressions() -> void:
	var token := _spawn_token("tavern_bard")
	var view := AvatarTokenFactory.mpfb2_view_of(token)
	var mat: ShaderMaterial = view.assembler.body_material
	assert_not_null(view.expression_controller, "Mpfb2TokenView wires ExpressionController")

	# Warm bard starts at Idle baseline.
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE)

	# BoardToken health transitions drive Hurt -> KO -> Revive wake-blink immediately.
	token.take_damage(-20)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_HURT, "BoardToken damage -> Hurt")

	token.take_damage(-200)
	assert_false(token.is_alive)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_KO, "BoardToken lethal hit -> KO")
	# Explicit health-driven KO must remain locked even if AnimationTree briefly reports battlewait01.
	view.expression_controller.call("step", 0.05, "battlewait01", 0.10)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"),
		TILE_KO,
		"explicit KO holds across state machine blend frames"
	)

	token.revive()
	assert_true(token.is_alive)
	assert_eq(
		mat.get_shader_parameter("face_atlas_tile"), TILE_BLINK, "BoardToken revive -> wake blink"
	)

	# Heavy landing via BoardToken.token_landed drives micro-wince through TabletopInertiaModifier.
	view.expression_controller.call("step", 0.20, "idle", 0.0)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_IDLE)
	token.token_landed.emit(0.42)
	assert_eq(mat.get_shader_parameter("face_atlas_tile"), TILE_HURT, "token_landed 0.42m -> wince")

	# Character Creator stance clicks & Demeanor slider update live preview expressions immediately.
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	var pmat: ShaderMaterial = creator.preview.view.assembler.body_material

	creator.pick_stance("cast_spell")
	assert_eq(pmat.get_shader_parameter("face_atlas_tile"), TILE_CAST, "creator Cast Spell -> Cast")
	assert_gt(float(pmat.get_shader_parameter("face_arcane_glow")), 0.1, "creator Cast Spell glows")

	creator.pick_stance("victory")
	assert_eq(pmat.get_shader_parameter("face_atlas_tile"), TILE_VICTORY, "creator Victory -> Joy")

	creator.pick_stance("combat_idle")
	assert_eq(
		pmat.get_shader_parameter("face_atlas_tile"), TILE_COMBAT, "creator Combat Ready -> Combat"
	)

	creator.pick_stance("idle")
	creator.set_slider("demeanor", -0.80)
	creator.flush_pending_sliders()
	assert_eq(pmat.get_shader_parameter("face_atlas_tile"), TILE_COMBAT, "creator Fierce -> Combat")

	creator.set_slider("demeanor", 0.80)
	creator.flush_pending_sliders()
	assert_eq(pmat.get_shader_parameter("face_atlas_tile"), TILE_IDLE, "creator Warm -> Idle")
	creator.cancel()


func test_thumbnail_poses_archmage_forward_and_plinth_disables_fold_ink() -> void:
	var view_script: Variant = load("res://scenes/board_token/mpfb2_token_view.gd")
	var view: Node3D = view_script.new()
	view.set_living_idle_enabled(false)
	_scene.add_child(view)
	var archmage := CharacterCreatorRecipe.from_archetype("archmage")
	assert_true(view.apply_recipe(archmage), "Archmage deterministic thumbnail view builds")
	assert_null(view.assembler.living_idle, "retired LivingIdleController omitted on 2D face atlas")
	assert_eq(
		view.assembler.get_current_animation(),
		"idle",
		"deterministic thumbnail poses one-shot cast_spell onto grounded forward idle"
	)

	# Verify optional stone/wood/brass plinths suppress fold_ink so bevel rims render speckle-free.
	for style_id in ["stone", "wood", "brass"]:
		var r := CharacterCreatorRecipe.from_archetype("paladin")
		r["base_style"] = style_id
		assert_true(view.apply_recipe(r), "apply base_style=%s" % style_id)
		var disc: MeshInstance3D = view.base_mesh_instance
		assert_not_null(disc, "plinth mesh present for %s" % style_id)
		for surf_idx in 2:
			var smat := disc.get_active_material(surf_idx) as ShaderMaterial
			assert_not_null(smat, "plinth %s surface %d uses ShaderMaterial" % [style_id, surf_idx])
			assert_almost_eq(
				float(smat.get_shader_parameter("fold_ink_strength")),
				0.0,
				0.0001,
				"plinth %s surface %d suppresses fold_ink" % [style_id, surf_idx]
			)
		# Verify beveled rim triangles face outward (CW front face matches vertex normals).
		if style_id == "stone":
			var rim_arrays := disc.mesh.surface_get_arrays(1)
			var verts: PackedVector3Array = rim_arrays[Mesh.ARRAY_VERTEX]
			var norms: PackedVector3Array = rim_arrays[Mesh.ARRAY_NORMAL]
			for t in range(0, verts.size(), 3):
				var face_cross := (verts[t + 1] - verts[t]).cross(verts[t + 2] - verts[t])
				var avg_n := (norms[t] + norms[t + 1] + norms[t + 2]).normalized()
				assert_lt(
					face_cross.dot(avg_n),
					0.0,
					"plinth rim tri %d uses outward CW front-face winding" % (t / 3)
				)
