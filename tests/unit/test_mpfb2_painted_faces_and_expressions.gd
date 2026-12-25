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
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"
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


func _make_body_mesh() -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mat := ShaderMaterial.new()
	mat.shader = load(BODY_SHADER_PATH) as Shader
	mi.material_override = mat
	_scene.add_child(mi)
	return mi


static func _face_tile(mi: MeshInstance3D) -> Vector2:
	var st: Variant = mi.get_instance_shader_parameter(&"face_state")
	if st is Vector4:
		var v := st as Vector4
		return Vector2(v.x, v.y)
	return Vector2.ZERO


static func _face_glow(mi: MeshInstance3D) -> float:
	var st: Variant = mi.get_instance_shader_parameter(&"face_state")
	if st is Vector4:
		return (st as Vector4).z
	return 0.0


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

	# Verify Style B+ non-anime matte sclera (zero pure #FFFFFF eye whites) and zero BC7 R/G
	# channel cross-bleed across the decompressed VRAM mask texture.
	var rg_bleed := 0
	var pure_white_eye_px := 0
	for y in range(0, 1024, 2):
		for x in range(0, 2048, 2):
			var mp := mask_img.get_pixel(x, y)
			if mp.r > 0.05 and mp.g > 0.05:
				rg_bleed += 1
			var tile_y := y % 512
			if y < 512 and tile_y >= 190 and tile_y <= 260:
				var ap := atlas_img.get_pixel(x, y)
				if ap.a > 0.5 and ap.r > 0.96 and ap.g > 0.96 and ap.b > 0.96:
					pure_white_eye_px += 1
	assert_eq(rg_bleed, 0, "decompressed BC7 face mask has zero R/G channel cross-bleed")
	assert_eq(pure_white_eye_px, 0, "open eyes use warm parchment cream (zero #FFFFFF)")

	# Verify shared 3-layer Texture2DArrays + all 3 selectable H4 face style atlas pairs!
	var atlas_arr := MaterialLibrary.get_face_atlas_array()
	var mask_arr := MaterialLibrary.get_face_mask_array()
	assert_not_null(atlas_arr, "shared 3-layer face_atlas Texture2DArray builds")
	assert_not_null(mask_arr, "shared 3-layer face_mask Texture2DArray builds")
	if atlas_arr != null and mask_arr != null:
		assert_eq(atlas_arr.get_layers(), 3, "face_atlas Texture2DArray has 3 style layers")
		assert_eq(mask_arr.get_layers(), 3, "face_mask Texture2DArray has 3 style layers")

	for sdef in CharacterCreatorRecipe.FACE_STYLES:
		var sid := String(sdef["id"])
		var s_atlas := MaterialLibrary.load_texture(String(sdef["atlas"]))
		var s_mask := MaterialLibrary.load_texture(String(sdef["mask"]))
		assert_not_null(s_atlas, "%s atlas loads" % sid)
		assert_not_null(s_mask, "%s mask loads" % sid)
		if s_atlas == null or s_mask == null:
			continue
		var sai := s_atlas.get_image()
		var smi := s_mask.get_image()
		assert_true(sai.has_mipmaps(), "%s atlas has mipmaps" % sid)
		assert_true(smi.has_mipmaps(), "%s mask has mipmaps" % sid)
		if sai.is_compressed():
			sai.decompress()
		if smi.is_compressed():
			smi.decompress()
		assert_eq(sai.get_size(), Vector2i(2048, 1024), "%s atlas 2048x1024" % sid)
		assert_eq(smi.get_size(), Vector2i(2048, 1024), "%s mask 2048x1024" % sid)
		for row in 2:
			for col in 4:
				var st := _sample_tile_stats(sai, smi, col, row)
				assert_gt(int(st.opaque), 50, "%s (%d,%d) has painted artwork" % [sid, col, row])
				assert_gt(int(st.brow), 10, "%s (%d,%d) has brow tint mask" % [sid, col, row])
				if sid != "sculpted_iconic" and row == 0:
					assert_gt(int(st.iris), 10, "%s (%d,%d) has iris tint mask" % [sid, col, row])
				if sid == "sculpted_iconic":
					assert_eq(int(st.iris), 0, "sculpted_iconic (%d,%d) has zero iris" % [col, row])
				if col == 3 and row == 0:
					assert_gt(int(st.glow), 10, "%s Cast (3,0) has B arcane glow" % sid)
				else:
					assert_eq(int(st.glow), 0, "%s (%d,%d) has zero B glow" % [sid, col, row])
		var s_rg := 0
		var s_pw := 0
		for y in range(0, 1024, 4):
			for x in range(0, 2048, 4):
				var mp := smi.get_pixel(x, y)
				if mp.r > 0.05 and mp.g > 0.05:
					s_rg += 1
				var ty := y % 512
				if y < 512 and ty >= 190 and ty <= 260:
					var ap := sai.get_pixel(x, y)
					if ap.a > 0.5 and ap.r > 0.96 and ap.g > 0.96 and ap.b > 0.96:
						s_pw += 1
		assert_eq(s_rg, 0, "%s decompressed mask has zero R/G cross-bleed" % sid)
		assert_eq(s_pw, 0, "%s open eyes have zero pure #FFFFFF pixels" % sid)

	# Verify artist-editable UV2 overlay PNG exists at 2048x1024 with transparent backdrop.
	var guide_img := Image.load_from_file(
		ProjectSettings.globalize_path("res://tools/artist_guides/face_atlas_uv2_guide.png")
	)
	assert_not_null(guide_img, "tools/artist_guides/face_atlas_uv2_guide.png loads cleanly")
	if guide_img != null:
		assert_eq(guide_img.get_size(), Vector2i(2048, 1024), "UV2 guide matches 2048x1024 atlas")
		var transparent_px := 0
		var guide_ink_px := 0
		for y in range(0, 1024, 8):
			for x in range(0, 2048, 8):
				var a := guide_img.get_pixel(x, y).a
				if a < 0.05:
					transparent_px += 1
				elif a > 0.35:
					guide_ink_px += 1
		assert_gt(transparent_px, 10000, "UV2 guide preserves transparent overlay background")
		assert_gt(guide_ink_px, 500, "UV2 guide contains crisp wireframe & landmark overlays")


func test_living_motion_upright_posture_gates_to_idle_and_zeros_on_supine_and_action() -> void:
	var view_script: Variant = load(MPFB2_VIEW_PATH)
	var view: Node3D = view_script.new()
	view.set_living_idle_enabled(false)
	_scene.add_child(view)
	assert_true(view.apply_recipe(CharacterCreatorRecipe.from_archetype("paladin")))

	var skel: Skeleton3D = view.assembler.skeleton
	var ap: AnimationPlayer = view.assembler.animation_player
	var lmod: SkeletonModifier3D = view.living_modifier
	var gmod: SkeletonModifier3D = view.ground_modifier
	var ul_idx := skel.find_bone("upperarm_l")
	var ll_idx := skel.find_bone("lowerarm_l")
	var ur_idx := skel.find_bone("upperarm_r")
	var lr_idx := skel.find_bone("lowerarm_r")
	var snap := {}
	var on_upd := func() -> void:
		var ul_d := (
			(skel.get_bone_global_pose(ll_idx).origin - skel.get_bone_global_pose(ul_idx).origin)
			. normalized()
		)
		var ur_d := (
			(skel.get_bone_global_pose(lr_idx).origin - skel.get_bone_global_pose(ur_idx).origin)
			. normalized()
		)
		snap["abd_l"] = rad_to_deg(atan2(ul_d.x, -ul_d.y))
		snap["abd_r"] = rad_to_deg(atan2(-ur_d.x, -ur_d.y))
		snap["pw"] = float(lmod.get("last_posture_weight"))
		snap["sole"] = float(gmod.call("measure_lowest_sole_y", skel))
	skel.skeleton_updated.connect(on_upd)

	# Paladin pose_heroic relaxes splayed arm hang cleanly while keeping 0 mm sole grounding.
	gmod.set("current_clip_id", "pose_heroic")
	lmod.set("current_clip_id", "pose_heroic")
	lmod.set("posture_enabled", false)
	ap.play("pose_heroic", 0.0)
	ap.seek(0.15, true)
	ap.pause()
	gmod.call("request_snap")
	await get_tree().process_frame
	var off_abd_l := float(snap["abd_l"])
	var off_abd_r := float(snap["abd_r"])

	lmod.set("posture_enabled", true)
	ap.play("pose_heroic", 0.0)
	ap.seek(0.15, true)
	ap.pause()
	gmod.call("request_snap")
	await get_tree().process_frame
	assert_almost_eq(float(snap["pw"]), 1.0, 0.001, "pose_heroic activates upright posture")
	assert_lt(float(snap["abd_l"]), off_abd_l - 4.0, "Paladin left arm relaxes inward >= 4 deg")
	assert_lt(float(snap["abd_r"]), off_abd_r - 4.0, "Paladin right arm relaxes inward >= 4 deg")
	assert_lte(absf(float(snap["sole"])), 0.005, "Paladin sole grounding stays within 5 mm")

	# Supine down01 and action/locomotion clips strictly gate posture weight to 0.0.
	for gated_clip in ["down01", "attack_melee", "walk"]:
		gmod.set("current_clip_id", gated_clip)
		lmod.set("current_clip_id", gated_clip)
		ap.play(gated_clip, 0.0)
		ap.seek(0.2, true)
		ap.pause()
		gmod.call("request_snap")
		await get_tree().process_frame
		assert_almost_eq(
			float(snap["pw"]),
			0.0,
			0.001,
			"%s keeps upright posture weight strictly 0.0" % gated_clip
		)

	skel.skeleton_updated.disconnect(on_upd)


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
	var body_mi: MeshInstance3D = view.assembler.body_mesh
	assert_not_null(mat, "BaseBody ShaderMaterial present")
	assert_not_null(body_mi, "BaseBody MeshInstance3D present")
	assert_true(bool(mat.get_shader_parameter("face_atlas_enabled")), "2D face atlas enabled")
	assert_eq(mat.get_shader_parameter("face_atlas_grid"), Vector2(4.0, 2.0))

	# Switch Eye & Hair colors through AvatarTokenFactory.set_recipe and verify live uniforms.
	var custom := CharacterCreatorRecipe.from_archetype("paladin")
	custom["colors"]["eyes"] = "#3fa856"
	custom["colors"]["hair"] = "#a84820"
	assert_true(AvatarTokenFactory.set_recipe(token, custom))

	var expected_colors := CharacterCreatorRecipe.resolve_colors(custom)
	var eye_u: Color = body_mi.get_instance_shader_parameter(&"face_eye_color")
	var brow_u: Color = body_mi.get_instance_shader_parameter(&"face_brow_color")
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
	var pbody: MeshInstance3D = creator.preview.view.assembler.body_mesh
	var peye: Color = pbody.get_instance_shader_parameter(&"face_eye_color")
	var exp_violet := Color.html("#8b4ee8")
	assert_almost_eq(peye.r, exp_violet.r, 0.002, "creator Eye Color swatch updates face_eye_color")
	assert_almost_eq(peye.b, exp_violet.b, 0.002, "creator Eye Color swatch updates face_eye_color")
	creator.cancel()


# --- 4. ExpressionController state machine & gameplay integration -------------------------------


func test_expression_controller_maps_all_eight_frames_demeanor_and_action_ramps() -> void:
	var ctrl_script: Variant = load(EXPR_CTRL_PATH)
	assert_not_null(ctrl_script, "mpfb2_expression_controller.gd loads by path")
	var ctrl: RefCounted = ctrl_script.new()
	var mi := _make_body_mesh()
	ctrl.call("bind_mesh", mi)
	ctrl.call("set_rng_seed", 42)

	# Demeanor baseline: Warm/Balanced (>= -0.35) -> Idle; Fierce (< -0.35) -> Combat.
	ctrl.call("set_demeanor", 0.25)
	for clip in ["idle", "idle_proud", "walk", "walk_proud", "walk_heavy", "run", "pose_relaxed"]:
		ctrl.call("sync_now", clip, 0.25)
		assert_eq(_face_tile(mi), TILE_IDLE, "warm %s -> Idle" % clip)
		assert_almost_eq(_face_glow(mi), 0.0, 0.001)

	ctrl.call("set_demeanor", -0.50)
	for clip in ["idle", "walk", "run", "pose_relaxed"]:
		ctrl.call("sync_now", clip, 0.25)
		assert_eq(_face_tile(mi), TILE_COMBAT, "fierce %s -> Combat" % clip)

	# Combat / Heroic clips always select Combat even with Warm demeanor.
	ctrl.call("set_demeanor", 0.75)
	for clip in ["combat_idle", "pose_heroic"]:
		ctrl.call("sync_now", clip, 0.25)
		assert_eq(_face_tile(mi), TILE_COMBAT, "%s -> Combat" % clip)

	# attack_melee ramps Combat -> Attack across slash window -> Combat.
	ctrl.call("sync_now", "attack_melee", 0.05)
	assert_eq(_face_tile(mi), TILE_COMBAT, "attack windup -> Combat")
	ctrl.call("sync_now", "attack_melee", 0.42)
	assert_eq(_face_tile(mi), TILE_ATTACK, "attack slash -> Battle Cry")
	ctrl.call("sync_now", "attack_melee", 0.88)
	assert_eq(_face_tile(mi), TILE_COMBAT, "attack recovery -> Combat")

	# cast_spell selects Cast + luminous arcane eye glow peaking across cast peak.
	ctrl.call("sync_now", "cast_spell", 0.50)
	assert_eq(_face_tile(mi), TILE_CAST, "cast_spell -> Cast")
	assert_gt(_face_glow(mi), 0.80, "cast_spell activates arcane eye luminescence")

	# damage01 -> instant Hurt (> <) recoil, zero glow.
	ctrl.call("sync_now", "damage01", 0.10)
	assert_eq(_face_tile(mi), TILE_HURT, "damage01 -> Hurt (> <)")
	assert_almost_eq(_face_glow(mi), 0.0, 0.001)

	# victory -> Victory (^ ^), wave -> friendly smile / Victory accent across peak.
	ctrl.call("sync_now", "victory", 0.50)
	assert_eq(_face_tile(mi), TILE_VICTORY, "victory -> Joy (^ ^)")
	ctrl.call("sync_now", "wave", 0.05)
	assert_eq(_face_tile(mi), TILE_IDLE, "wave entry -> friendly smile")
	ctrl.call("sync_now", "wave", 0.48)
	assert_eq(_face_tile(mi), TILE_VICTORY, "wave peak -> Joy accent")

	# KO holds across down01_start & down01 until revive() smoothly wakes via a blink.
	ctrl.call("sync_now", "down01_start", 0.30)
	assert_eq(_face_tile(mi), TILE_KO, "down01_start -> KO")
	ctrl.call("step", 6.0, "down01", 0.50)
	assert_eq(_face_tile(mi), TILE_KO, "down01 holds KO without blinking")

	ctrl.call("on_revive")
	assert_eq(_face_tile(mi), TILE_BLINK, "revive wakes via Blink")
	# Even if AnimationTree is mid-crossfade out of down01 on next frame, stay waking cleanly.
	ctrl.call("step", 0.05, "down01", 0.55)
	assert_eq(_face_tile(mi), TILE_BLINK, "wake blink holds through crossfade")
	ctrl.call("step", 0.16, "idle", 0.10)
	assert_eq(_face_tile(mi), TILE_IDLE, "wakes cleanly to Idle baseline")


func test_organic_blink_drag_focus_and_heavy_drop_thud_wince() -> void:
	var ctrl_script: Variant = load(EXPR_CTRL_PATH)
	var ctrl: RefCounted = ctrl_script.new()
	var mi := _make_body_mesh()
	ctrl.call("bind_mesh", mi)
	ctrl.call("set_rng_seed", 1337)
	ctrl.call("set_demeanor", 0.0)

	# Step in 0.05s increments across 6.5s: organic blink MUST occur within [2.5..5.5s] and recover.
	var blink_frames := 0
	var returned_to_idle := false
	for _i in 130:
		ctrl.call("step", 0.05, "idle", 0.0)
		var tile := _face_tile(mi)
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
		assert_eq(_face_tile(mi), TILE_IDLE, "no blinks when living=false")
	ctrl.call("set_living_enabled", true)

	# Drag pickup shows focused Combat expression; drag end restores Idle.
	ctrl.call("on_drag_started")
	assert_eq(_face_tile(mi), TILE_COMBAT, "drag pickup -> focused")
	ctrl.call("on_drag_ended")
	assert_eq(_face_tile(mi), TILE_IDLE, "drag end -> Idle")

	# Light landing (< 0.30m) does NOT wince; heavy drop thud (>= 0.30m) triggers micro-wince.
	ctrl.call("on_token_landed", 0.15)
	assert_eq(_face_tile(mi), TILE_IDLE, "light drop 0.15m -> no wince")
	ctrl.call("on_token_landed", 0.35)
	assert_eq(_face_tile(mi), TILE_HURT, "heavy drop 0.35m -> micro-wince")
	ctrl.call("step", 0.22, "idle", 0.0)
	assert_eq(_face_tile(mi), TILE_IDLE, "recovers cleanly after thud")


func test_live_board_token_and_character_creator_sync_expressions() -> void:
	var token := _spawn_token("tavern_bard")
	var view := AvatarTokenFactory.mpfb2_view_of(token)
	var body_mi: MeshInstance3D = view.assembler.body_mesh
	assert_not_null(view.expression_controller, "Mpfb2TokenView wires ExpressionController")

	# Warm bard starts at Idle baseline.
	assert_eq(_face_tile(body_mi), TILE_IDLE)

	# BoardToken health transitions drive Hurt -> KO -> Revive wake-blink immediately.
	token.take_damage(-20)
	assert_eq(_face_tile(body_mi), TILE_HURT, "BoardToken damage -> Hurt")

	token.take_damage(-200)
	assert_false(token.is_alive)
	assert_eq(_face_tile(body_mi), TILE_KO, "BoardToken lethal hit -> KO")
	# Explicit health-driven KO must remain locked even if AnimationTree briefly reports battlewait01.
	view.expression_controller.call("step", 0.05, "battlewait01", 0.10)
	assert_eq(_face_tile(body_mi), TILE_KO, "explicit KO holds across state machine blend frames")

	token.revive()
	assert_true(token.is_alive)
	assert_eq(_face_tile(body_mi), TILE_BLINK, "BoardToken revive -> wake blink")

	# Heavy landing via BoardToken.token_landed drives micro-wince through TabletopInertiaModifier.
	view.expression_controller.call("step", 0.20, "idle", 0.0)
	assert_eq(_face_tile(body_mi), TILE_IDLE)
	token.token_landed.emit(0.42)
	assert_eq(_face_tile(body_mi), TILE_HURT, "token_landed 0.42m -> wince")

	# Character Creator stance clicks & Demeanor slider update live preview expressions immediately.
	var creator_script: Variant = load(CREATOR_PATH)
	var creator: Node = creator_script.open_for_new(_scene)
	var pbody: MeshInstance3D = creator.preview.view.assembler.body_mesh

	creator.pick_stance("cast_spell")
	assert_eq(_face_tile(pbody), TILE_CAST, "creator Cast Spell -> Cast")
	assert_gt(_face_glow(pbody), 0.1, "creator Cast Spell glows")

	creator.pick_stance("victory")
	assert_eq(_face_tile(pbody), TILE_VICTORY, "creator Victory -> Joy")

	creator.pick_stance("combat_idle")
	assert_eq(_face_tile(pbody), TILE_COMBAT, "creator Combat Ready -> Combat")

	creator.pick_stance("idle")
	creator.set_slider("demeanor", -0.80)
	creator.flush_pending_sliders()
	assert_eq(_face_tile(pbody), TILE_COMBAT, "creator Fierce -> Combat")

	creator.set_slider("demeanor", 0.80)
	creator.flush_pending_sliders()
	assert_eq(_face_tile(pbody), TILE_IDLE, "creator Warm -> Idle")
	creator.cancel()


func test_thumbnail_poses_archmage_forward_and_plinth_disables_fold_ink() -> void:
	var view_script: Variant = load(MPFB2_VIEW_PATH)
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


func test_face_styles_share_single_material_rid_and_preserve_marks_across_expressions() -> void:
	# Verify warm hemoglobin skin shading & strict matte PBR constants in body_cutout.gdshader.
	var sh_src := FileAccess.get_file_as_string(BODY_SHADER_PATH)
	assert_true(sh_src.contains("ttsim_skin_gouache_ramp"), "body_cutout uses warm hemoglobin ramp")
	assert_true(
		sh_src.contains("sampler2DArray face_atlas_tex"), "face_atlas_tex is sampler2DArray"
	)
	assert_true(sh_src.contains("ROUGHNESS = 1.0;"), "strict matte ROUGHNESS = 1.0")
	assert_true(sh_src.contains("SPECULAR = 0.0;"), "strict matte SPECULAR = 0.0")

	# Spawn 3 Paladins with the 3 distinct face styles + a face mark: all share 1 body Material RID!
	var rec_min := CharacterCreatorRecipe.from_archetype("paladin")
	rec_min["face_style"] = "minimal_mini"
	rec_min["face_mark"] = "scar_eye"

	var rec_cel := CharacterCreatorRecipe.from_archetype("paladin")
	rec_cel["face_style"] = "graphic_cel"
	rec_cel["face_mark"] = "warpaint_stripes"

	var rec_ico := CharacterCreatorRecipe.from_archetype("paladin")
	rec_ico["face_style"] = "sculpted_iconic"
	rec_ico["face_mark"] = "freckles"

	var t_min := AvatarTokenFactory.create(rec_min, "PalMin")
	var t_cel := AvatarTokenFactory.create(rec_cel, "PalCel")
	var t_ico := AvatarTokenFactory.create(rec_ico, "PalIco")
	_scene.add_child(t_min)
	_scene.add_child(t_cel)
	_scene.add_child(t_ico)

	var v_min := AvatarTokenFactory.mpfb2_view_of(t_min)
	var v_cel := AvatarTokenFactory.mpfb2_view_of(t_cel)
	var v_ico := AvatarTokenFactory.mpfb2_view_of(t_ico)

	var m_min: Material = v_min.assembler.body_mesh.get_active_material(0)
	var m_cel: Material = v_cel.assembler.body_mesh.get_active_material(0)
	var m_ico: Material = v_ico.assembler.body_mesh.get_active_material(0)
	assert_same(
		m_min, m_cel, "minimal_mini and graphic_cel share 1 immutable ShaderMaterial (+0 draws)"
	)
	assert_same(
		m_min, m_ico, "minimal_mini and sculpted_iconic share 1 immutable ShaderMaterial (+0 draws)"
	)

	# Packed face_state.w encodes mark_idx (0..8) + style_idx (0..2) * 16 and survives expressions!
	var st_min: Vector4 = v_min.assembler.body_mesh.get_instance_shader_parameter(&"face_state")
	var st_cel: Vector4 = v_cel.assembler.body_mesh.get_instance_shader_parameter(&"face_state")
	var st_ico: Vector4 = v_ico.assembler.body_mesh.get_instance_shader_parameter(&"face_state")
	assert_eq(int(round(st_min.w)), 1 + 0 * 16, "minimal_mini + scar_eye -> packed w=1")
	assert_eq(int(round(st_cel.w)), 5 + 1 * 16, "graphic_cel + warpaint_stripes -> packed w=21")
	assert_eq(int(round(st_ico.w)), 3 + 2 * 16, "sculpted_iconic + freckles -> packed w=35")

	for clip in [
		"idle", "combat_idle", "attack_melee", "cast_spell", "damage01", "down01", "victory"
	]:
		v_cel.expression_controller.call("sync_now", clip, 0.45)
		var st_after: Vector4 = v_cel.assembler.body_mesh.get_instance_shader_parameter(
			&"face_state"
		)
		assert_eq(
			int(round(st_after.w)),
			5 + 1 * 16,
			"graphic_cel style + mark preserved across expression '%s'" % clip
		)

	# Switching face_style live via AvatarTokenFactory.set_recipe updates packed w without rebake!
	rec_cel["face_style"] = "sculpted_iconic"
	assert_true(AvatarTokenFactory.set_recipe(t_cel, rec_cel))
	var st_swapped: Vector4 = v_cel.assembler.body_mesh.get_instance_shader_parameter(&"face_state")
	assert_eq(int(round(st_swapped.w)), 5 + 2 * 16, "live set_recipe switches face style to Iconic")
