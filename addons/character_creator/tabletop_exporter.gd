class_name TabletopExporter
extends RefCounted

## Exports an assembled & morphed CharacterAssembler to a standalone .glb via
## GLTFDocument + GLTFState conforming to tt-sim's BoardTokenFactory contract:
##   Root (Node3D)
##     Armature (Node3D)
##       Skeleton3D (Skeleton3D)
##         BaseBody (MeshInstance3D)
##         Garment_* (MeshInstance3D)
##     AnimationPlayer (AnimationPlayer, tracks like Armature/Skeleton3D:<bone>)
## 1m = 1 unit, Y-up.


static func build_export_scene(
	assembler: CharacterAssembler,
	bake_cutout_material: bool = true
) -> Node3D:
	if assembler == null or assembler.skeleton == null or assembler.armature == null:
		push_error("TabletopExporter: assembler has no loaded character")
		return null

	# Ensure transient living-idle blink/breathing overlays are zeroed for clean glTF export.
	if assembler.living_idle != null and is_instance_valid(assembler.living_idle):
		assembler.living_idle.reset_to_neutral()

	var export_root := Node3D.new()
	export_root.name = "CharacterToken"

	var exp_armature := Node3D.new()
	exp_armature.name = "Armature"
	exp_armature.transform = assembler.armature.transform
	export_root.add_child(exp_armature)

	var exp_skeleton := Skeleton3D.new()
	exp_skeleton.name = "Skeleton3D"
	exp_skeleton.transform = assembler.skeleton.transform
	exp_armature.add_child(exp_skeleton)

	# Copy all bones with their current morphed rest & pose transforms.
	var src_skel := assembler.skeleton
	var bone_count := src_skel.get_bone_count()
	for bi in range(bone_count):
		exp_skeleton.add_bone(src_skel.get_bone_name(bi))
	for bi in range(bone_count):
		exp_skeleton.set_bone_parent(bi, src_skel.get_bone_parent(bi))
	for bi in range(bone_count):
		var rest := src_skel.get_bone_rest(bi)
		exp_skeleton.set_bone_rest(bi, rest)
	exp_skeleton.reset_bone_poses()

	# Copy base body and all equipped garment meshes with current blend shape weights & Skins.
	for src_mi in assembler.get_all_character_meshes():
		var exp_mi := MeshInstance3D.new()
		exp_mi.name = src_mi.name
		exp_mi.mesh = src_mi.mesh
		exp_mi.transform = src_mi.transform
		if src_mi.skin != null:
			exp_mi.skin = src_mi.skin.duplicate() as Skin

		exp_skeleton.add_child(exp_mi)
		exp_mi.skeleton = NodePath("..")

		# Preserve current blend shape weights.
		for bs_i in range(src_mi.get_blend_shape_count()):
			exp_mi.set_blend_shape_value(bs_i, src_mi.get_blend_shape_value(bs_i))

		# Preserve surface materials; convert base body ShaderMaterial to a standard
		# glTF-exportable ALPHA_SCISSOR StandardMaterial3D so covered skin stays hidden in tt-sim.
		if src_mi == assembler.body_mesh and bake_cutout_material and assembler.mask_compositor != null:
			var baked_mat := _create_export_body_material(assembler)
			exp_mi.set_surface_override_material(0, baked_mat)
		elif src_mi.mesh != null:
			for surf_idx in range(src_mi.mesh.get_surface_count()):
				var mat := src_mi.get_active_material(surf_idx)
				if mat != null:
					exp_mi.set_surface_override_material(surf_idx, mat.duplicate() as Material)

	# Copy AnimationPlayer and its animation libraries (ensuring tt-sim battlewait01 alias).
	if assembler.animation_player != null:
		var exp_anim := AnimationPlayer.new()
		exp_anim.name = "AnimationPlayer"
		export_root.add_child(exp_anim)
		exp_anim.root_node = NodePath("..")
		for lib_name in assembler.animation_player.get_animation_library_list():
			var src_lib := assembler.animation_player.get_animation_library(lib_name)
			if src_lib != null:
				var dup_lib := src_lib.duplicate(true) as AnimationLibrary
				if lib_name == &"" and dup_lib.has_animation(&"idle") and not dup_lib.has_animation(&"battlewait01"):
					var idle_dup := dup_lib.get_animation(&"idle").duplicate(true) as Animation
					idle_dup.loop_mode = Animation.LOOP_LINEAR
					dup_lib.add_animation(&"battlewait01", idle_dup)
				exp_anim.add_animation_library(lib_name, dup_lib)

	return export_root


static func export_glb(assembler: CharacterAssembler, output_path: String) -> Error:
	var export_root := build_export_scene(assembler)
	if export_root == null:
		return ERR_INVALID_DATA

	var dir_path := output_path.get_base_dir()
	if not dir_path.is_empty():
		var abs_dir := ProjectSettings.globalize_path(dir_path)
		if not DirAccess.dir_exists_absolute(abs_dir):
			var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
			if mk_err != OK:
				export_root.free()
				return mk_err

	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	var append_err := gltf.append_from_scene(export_root, state)
	if append_err != OK:
		export_root.free()
		push_error("TabletopExporter: GLTFDocument.append_from_scene failed (err=%d)" % append_err)
		return append_err

	var abs_out := ProjectSettings.globalize_path(output_path)
	var write_err := gltf.write_to_filesystem(state, abs_out)
	export_root.free()
	if write_err != OK:
		push_error("TabletopExporter: GLTFDocument.write_to_filesystem failed for %s (err=%d)" % [abs_out, write_err])
	return write_err


static func _create_export_body_material(assembler: CharacterAssembler) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.resource_name = "BaseBodySkin"
	mat.roughness = 0.55
	mat.metallic = 0.0

	var masked_ratio := assembler.mask_compositor.get_masked_pixel_ratio(0.5)
	if masked_ratio > 0.0:
		var rgba_img := assembler.mask_compositor.build_inverted_alpha_image(assembler.skin_color, 0.5)
		mat.albedo_color = Color.WHITE
		mat.albedo_texture = ImageTexture.create_from_image(rgba_img)
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
		mat.alpha_scissor_threshold = 0.5
	else:
		mat.albedo_color = assembler.skin_color

	return mat
