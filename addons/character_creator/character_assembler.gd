class_name CharacterAssembler
extends Node3D

## Runtime character assembler that loads base_body.glb, equips baked garments
## onto the single shared Skeleton3D with remapped Skin resources, synchronizes
## morphs & bone rest deltas via MorphRigController, and hides covered base skin
## via BodyMaskCompositor.

const DEFAULT_BASE_BODY_PATH := "res://assets/base_mesh/base_body.glb"
const DEFAULT_MORPH_MANIFEST_PATH := "res://assets/base_mesh/morph_manifest.json"
const DEFAULT_RIG_DELTAS_PATH := "res://assets/base_mesh/rig_morph_deltas.json"
const DEFAULT_ANIMATION_GLB_PATH := AnimationCatalog.DEFAULT_GLB_PATH
const DEFAULT_ANIMATION_MANIFEST_PATH := AnimationCatalog.DEFAULT_MANIFEST_PATH

var armature: Node3D
var skeleton: Skeleton3D
var animation_player: AnimationPlayer
var animation_catalog: AnimationCatalog
var body_mesh: MeshInstance3D
var eyes_mesh: MeshInstance3D
var eyebrows_mesh: MeshInstance3D
var _base_submeshes: Array[MeshInstance3D] = []
var body_material: ShaderMaterial
var morph_controller: MorphRigController
var mask_compositor: BodyMaskCompositor
var living_idle: LivingIdleController
var living_idle_enabled: bool = true:
	set(value):
		living_idle_enabled = value
		if living_idle != null and is_instance_valid(living_idle):
			living_idle.living_idle_enabled = value
var skin_color: Color = CharacterRecipe.DEFAULT_SKIN_COLOR
var eye_color: Color = CharacterRecipe.DEFAULT_EYE_COLOR
var eyebrow_color: Color = CharacterRecipe.DEFAULT_EYEBROW_COLOR
var shading_mode: String = CharacterRecipe.SHADING_TTSIM_PAINTED

var _equipped_slots: Dictionary = {}  # slot (String) -> { "id": String, "manifest": Dictionary, "meshes": Array[MeshInstance3D] }
var _garment_tints: Dictionary = {}  # garment_id (String) -> Color
var _garment_material_tints: Dictionary = {}  # garment_id (String) -> { material_name (String) -> Color }
var _base_glb_path: String = ""
var _base_body_template_mesh: Mesh = null
var _base_submesh_templates: Dictionary = {}  # node_name -> Mesh
var _meshes_baked: bool = false
var _current_animation: String = ""
var _animation_paused: bool = false
var _base_speed_scale: float = 1.0
var _hitstop_remaining_s: float = 0.0
var _hitstop_triggered_for_play: bool = false
var _hitstop_trigger_time_s: float = -1.0
var _hitstop_duration_s: float = 0.033


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_clear_all_mesh_overrides()


func load_base_character(
	base_glb_path: String = DEFAULT_BASE_BODY_PATH,
	morph_manifest_path: String = DEFAULT_MORPH_MANIFEST_PATH,
	rig_deltas_path: String = DEFAULT_RIG_DELTAS_PATH
) -> Error:
	_clear_character()

	var tpl := Mpfb2AssetCache.get_base_template(base_glb_path)
	if tpl.is_empty():
		push_error("CharacterAssembler: failed to load base GLB: %s" % base_glb_path)
		return ERR_CANT_OPEN

	_base_glb_path = base_glb_path

	# Promote Armature and AnimationPlayer directly under self so tt-sim paths
	# (Armature/Skeleton3D and AnimationPlayer tracks Armature/Skeleton3D:bone)
	# resolve identically on this node.
	var built_armature := Node3D.new()
	built_armature.name = String(tpl["armature_name"])
	built_armature.transform = tpl["armature_transform"] as Transform3D
	add_child(built_armature)
	armature = built_armature

	var built_skeleton := Skeleton3D.new()
	built_skeleton.name = String(tpl["skeleton_name"])
	built_skeleton.transform = tpl["skeleton_transform"] as Transform3D
	var bones: Array = tpl["bones"]
	for bone_v in bones:
		var b := bone_v as Dictionary
		built_skeleton.add_bone(String(b["name"]))
	for bi in bones.size():
		var b := bones[bi] as Dictionary
		var parent_idx := int(b["parent"])
		if parent_idx >= 0:
			built_skeleton.set_bone_parent(bi, parent_idx)
		built_skeleton.set_bone_rest(bi, b["rest"] as Transform3D)
	built_skeleton.reset_bone_poses()
	armature.add_child(built_skeleton)
	skeleton = built_skeleton

	_base_submeshes.clear()
	_base_submesh_templates.clear()
	var body_orig_mat: Material = null
	for entry_v in tpl["meshes"]:
		var entry := entry_v as Dictionary
		var mi := MeshInstance3D.new()
		mi.name = String(entry["name"])
		mi.transform = entry["transform"] as Transform3D
		mi.mesh = entry["mesh"] as Mesh
		# Expand extra_cull_margin so large vertical morphs (style_stout_dwarf, style_chibi)
		# never frustum-cull small facial submeshes (Eyes, Eyebrows, Eyelashes, MouthInterior).
		mi.extra_cull_margin = 1.5
		# Duplicate Skin per instance so morph rig updates never mutate shared templates.
		if entry["skin"] != null:
			mi.skin = (entry["skin"] as Skin).duplicate() as Skin
		skeleton.add_child(mi)
		mi.skeleton = NodePath("..")
		if bool(entry["is_body"]):
			body_mesh = mi
			_base_body_template_mesh = mi.mesh
			var mats: Array = entry["materials"]
			if not mats.is_empty():
				body_orig_mat = mats[0] as Material
		else:
			_base_submeshes.append(mi)
			_base_submesh_templates[mi.name] = mi.mesh
			_duplicate_surface_materials(mi)
			MaterialLibrary.enhance_facial_submesh(
				mi, shading_mode != CharacterRecipe.SHADING_REALISTIC, shading_mode
			)

	if body_mesh == null or body_mesh.mesh == null:
		push_error("CharacterAssembler: base GLB missing base body MeshInstance3D")
		return ERR_INVALID_DATA

	eyes_mesh = skeleton.get_node_or_null("Eyes") as MeshInstance3D
	eyebrows_mesh = skeleton.get_node_or_null("Eyebrows") as MeshInstance3D

	# Configure UV cutout mask compositor and shared body ShaderMaterial.
	mask_compositor = BodyMaskCompositor.new()
	body_material = mask_compositor.create_body_material(skin_color, body_orig_mat, body_mesh)

	# Configure morph + rig controller.
	morph_controller = MorphRigController.new()
	var meta_err := morph_controller.load_metadata(morph_manifest_path, rig_deltas_path)
	if meta_err != OK:
		return meta_err
	morph_controller.bind_skeleton(skeleton)
	morph_controller.register_mesh(body_mesh)
	for facial_mi in _base_submeshes:
		if facial_mi != null:
			morph_controller.register_mesh(facial_mi)

	set_eye_color(eye_color)
	set_eyebrow_color(eyebrow_color)
	set_shading_mode(shading_mode)

	# Attach LivingIdleController only for legacy 3D-eye bases; socketless 2D-atlas heads
	# drive organic blinking via Mpfb2ExpressionController instead.
	var uses_2d_face_atlas := (
		eyes_mesh == null
		and body_material != null
		and bool(body_material.get_shader_parameter("face_atlas_enabled"))
	)
	if not uses_2d_face_atlas:
		living_idle = LivingIdleController.new()
		living_idle.name = "LivingIdleController"
		living_idle.living_idle_enabled = living_idle_enabled
		add_child(living_idle)
		living_idle.bind_assembler(self)

	# Auto-load the production Mixamo animation library when present.
	if (
		FileAccess.file_exists(DEFAULT_ANIMATION_MANIFEST_PATH)
		and FileAccess.file_exists(DEFAULT_ANIMATION_GLB_PATH)
	):
		var anim_err := load_animation_library(
			DEFAULT_ANIMATION_GLB_PATH, DEFAULT_ANIMATION_MANIFEST_PATH
		)
		if anim_err != OK:
			push_warning(
				"CharacterAssembler: failed to auto-load animation library (err=%d)" % anim_err
			)
	elif bool(tpl["has_anim_player"]):
		animation_player = AnimationPlayer.new()
		animation_player.name = String(tpl["anim_player_name"])
		add_child(animation_player)
		animation_player.root_node = NodePath("..")
		if tpl["anim_library"] != null:
			animation_player.add_animation_library(&"", tpl["anim_library"] as AnimationLibrary)

	return OK


func load_animation_library(
	glb_path: String = DEFAULT_ANIMATION_GLB_PATH,
	manifest_path: String = DEFAULT_ANIMATION_MANIFEST_PATH
) -> Error:
	if skeleton == null:
		push_error("CharacterAssembler: call load_base_character() before load_animation_library()")
		return ERR_UNCONFIGURED

	var catalog := Mpfb2AssetCache.get_animation_catalog(manifest_path, glb_path)
	if catalog == null:
		return ERR_CANT_OPEN

	var lib := catalog.get_animation_library()
	if lib == null:
		return ERR_INVALID_DATA

	if animation_player == null or not is_instance_valid(animation_player):
		animation_player = AnimationPlayer.new()
		animation_player.name = "AnimationPlayer"
		add_child(animation_player)
		animation_player.root_node = NodePath("..")

	if animation_player.has_animation_library(&""):
		animation_player.remove_animation_library(&"")
	# Share immutable read-only AnimationLibrary across tokens without duplicating 18 clips.
	animation_player.add_animation_library(&"", lib)
	animation_catalog = catalog
	_current_animation = ""
	_animation_paused = false
	return OK


func get_animation_list() -> PackedStringArray:
	if animation_catalog != null:
		return animation_catalog.get_all_clip_ids()
	if animation_player == null:
		return PackedStringArray()
	var out: PackedStringArray = []
	for cname in animation_player.get_animation_list():
		if cname != "RESET":
			out.append(cname)
	return out


func get_available_animations() -> PackedStringArray:
	return get_animation_list()


func get_pose_list() -> PackedStringArray:
	if animation_catalog != null:
		return animation_catalog.get_pose_ids()
	var out: PackedStringArray = []
	for cname in get_animation_list():
		if cname.begins_with("pose_"):
			out.append(cname)
	return out


func play_animation(anim_name: String, speed: float = 1.0, custom_blend: float = 0.22) -> bool:
	if animation_player == null or not animation_player.has_animation(anim_name):
		push_warning("CharacterAssembler.play_animation: animation '%s' not found" % anim_name)
		return false
	var use_blend := custom_blend
	if _current_animation.is_empty() or not animation_player.is_playing():
		use_blend = 0.0
	_base_speed_scale = speed
	_hitstop_remaining_s = 0.0
	_hitstop_triggered_for_play = false
	_hitstop_trigger_time_s = -1.0
	if animation_catalog != null:
		var hs_frames := animation_catalog.get_hitstop_frames(anim_name)
		if hs_frames > 0:
			var clip := animation_player.get_animation(anim_name)
			if clip != null and clip.length > 0.1:
				var norm_t := animation_catalog.get_hitstop_norm_t(anim_name)
				if norm_t <= 0.0:
					norm_t = 0.30
				_hitstop_trigger_time_s = clip.length * clampf(norm_t, 0.05, 0.95)
				_hitstop_duration_s = clampf(float(hs_frames) * 0.0165, 0.028, 0.045)
	animation_player.speed_scale = speed
	animation_player.play(anim_name, use_blend)
	if use_blend <= 0.0:
		animation_player.advance(0.0)
	_current_animation = anim_name
	_animation_paused = false
	set_process(_hitstop_trigger_time_s >= 0.0)
	return true


func trigger_hitstop(duration_s: float = 0.033) -> void:
	if animation_player == null or not animation_player.is_playing():
		return
	_hitstop_remaining_s = maxf(_hitstop_remaining_s, clampf(duration_s, 0.015, 0.066))
	animation_player.speed_scale = _base_speed_scale * 0.05
	set_process(true)


func _process(delta: float) -> void:
	if animation_player == null or not is_instance_valid(animation_player):
		set_process(false)
		return
	if _hitstop_remaining_s > 0.0:
		_hitstop_remaining_s -= delta
		if _hitstop_remaining_s <= 0.0:
			_hitstop_remaining_s = 0.0
			animation_player.speed_scale = _base_speed_scale
			if _hitstop_triggered_for_play or _hitstop_trigger_time_s < 0.0:
				set_process(false)
		return
	if (
		not _hitstop_triggered_for_play
		and _hitstop_trigger_time_s >= 0.0
		and animation_player.is_playing()
	):
		if animation_player.current_animation_position >= _hitstop_trigger_time_s:
			_hitstop_triggered_for_play = true
			trigger_hitstop(_hitstop_duration_s)
	elif not animation_player.is_playing():
		set_process(false)


func set_animation_paused(paused: bool) -> void:
	_animation_paused = paused
	if animation_player == null:
		return
	if paused:
		animation_player.pause()
	elif not _current_animation.is_empty() and animation_player.has_animation(_current_animation):
		animation_player.play(_current_animation)


func is_animation_paused() -> bool:
	return _animation_paused


func get_current_animation() -> String:
	return _current_animation


func apply_pose(pose_name: String) -> bool:
	if animation_player == null or not animation_player.has_animation(pose_name):
		push_warning("CharacterAssembler.apply_pose: pose '%s' not found" % pose_name)
		return false
	if skeleton != null:
		skeleton.reset_bone_poses()
	animation_player.speed_scale = 1.0
	animation_player.play(pose_name)
	animation_player.seek(0.0, true)
	animation_player.pause()
	_current_animation = pose_name
	_animation_paused = true
	return true


func equip_garment(
	manifest: Dictionary,
	mesh_overrides: Array[Mesh] = [],
	defer_layer_tuck: bool = false,
	apply_mask: bool = true
) -> Error:
	if skeleton == null:
		push_error("CharacterAssembler: call load_base_character() before equip_garment()")
		return ERR_UNCONFIGURED

	var gid := str(manifest.get("id", "")).strip_edges()
	var slot := str(manifest.get("slot", "")).strip_edges()
	var glb_path := str(manifest.get("glb_path", "")).strip_edges()
	if gid.is_empty() or slot.is_empty() or glb_path.is_empty():
		push_error("CharacterAssembler: invalid garment manifest (missing id, slot, or glb_path)")
		return ERR_INVALID_PARAMETER

	# Replace any garment currently occupying the same slot.
	if _equipped_slots.has(slot):
		unequip_slot(slot)

	var tpl := Mpfb2AssetCache.get_garment_template(glb_path)
	if tpl.is_empty():
		push_error("CharacterAssembler: failed to load garment GLB: %s" % glb_path)
		return ERR_CANT_OPEN

	var mesh_entries: Array = tpl["meshes"]
	if mesh_entries.is_empty():
		push_error("CharacterAssembler: garment GLB contains no MeshInstance3D: %s" % glb_path)
		return ERR_INVALID_DATA

	var use_skin_cache := _base_glb_path == DEFAULT_BASE_BODY_PATH
	var attached_meshes: Array[MeshInstance3D] = []
	for i in range(mesh_entries.size()):
		var entry := mesh_entries[i] as Dictionary
		var mi := MeshInstance3D.new()
		if mesh_entries.size() == 1:
			mi.name = "Garment_%s" % gid
		else:
			mi.name = "Garment_%s_%d" % [gid, i]

		if i < mesh_overrides.size() and mesh_overrides[i] != null:
			mi.mesh = mesh_overrides[i]
		else:
			mi.mesh = entry["mesh"] as Mesh

		# Remap Skin binds to the single shared Skeleton3D by bone name.
		if bool(entry["has_skin"]):
			var skin_key := "%s|%d" % [glb_path, i] if use_skin_cache else ""
			mi.skin = Mpfb2AssetCache.build_remapped_skin(
				entry["skin_binds"] as Array, skeleton, skin_key
			)

		# Apply tactile PBR / painterly presets from MaterialLibrary (explicit manifest
		# material_types or smart material-name inference).
		MaterialLibrary.apply_garment_materials(
			mi, manifest, shading_mode != CharacterRecipe.SHADING_REALISTIC, shading_mode
		)

		skeleton.add_child(mi)
		mi.skeleton = NodePath("..")
		mi.transform = Transform3D.IDENTITY

		if morph_controller != null:
			morph_controller.register_mesh(mi)

		attached_meshes.append(mi)

	_equipped_slots[slot] = {
		"id": gid,
		"manifest": manifest.duplicate(true),
		"meshes": attached_meshes,
	}

	# Apply UV cutout mask unless mask_mode is explicitly 'none'.
	if apply_mask and mask_compositor != null:
		var mask_mode := str(manifest.get("mask_mode", "conservative")).strip_edges()
		var mask_path := str(manifest.get("mask_path", "")).strip_edges()
		if mask_mode != "none" and not mask_path.is_empty():
			mask_compositor.set_mask_from_path(gid, mask_path)
			body_material = mask_compositor.get_bound_material()

	# Re-apply any previously configured tint(s) for this garment id.
	if _garment_tints.has(gid):
		_apply_tint_to_slot(_equipped_slots[slot], _garment_tints[gid] as Color)
	if _garment_material_tints.has(gid):
		var mat_map: Dictionary = _garment_material_tints[gid]
		for mat_name in mat_map.keys():
			_apply_tint_to_slot(_equipped_slots[slot], mat_map[mat_name] as Color, str(mat_name))

	# Apply current shading mode to newly equipped garment meshes.
	for mi in attached_meshes:
		_apply_shading_to_mesh(mi, shading_mode)

	# P0-4: Automatically tuck inner garments (e.g. tunic_basic) under equipped armor.
	if not defer_layer_tuck:
		_update_layer_tuck_blend_shapes()

	return OK


func unequip_slot(slot: String) -> void:
	if not _equipped_slots.has(slot):
		return
	var entry: Dictionary = _equipped_slots[slot]
	var gid := str(entry.get("id", ""))
	var meshes: Array = entry.get("meshes", [])
	for mi_v in meshes:
		if mi_v is MeshInstance3D and is_instance_valid(mi_v):
			var mi := mi_v as MeshInstance3D
			if morph_controller != null:
				morph_controller.unregister_mesh(mi)
			_clear_mesh_overrides(mi)
			if mi.get_parent() != null:
				mi.get_parent().remove_child(mi)
			mi.free()
	if mask_compositor != null and not gid.is_empty():
		mask_compositor.remove_mask(gid)
		body_material = mask_compositor.get_bound_material()
	_equipped_slots.erase(slot)
	_update_layer_tuck_blend_shapes()


func _update_layer_tuck_blend_shapes() -> void:
	var armor_equipped := _equipped_slots.has("armor")
	var pauldrons_equipped := _equipped_slots.has("shoulders")
	var outer_id := str((_equipped_slots.get("outer", {}) as Dictionary).get("id", ""))
	var coat_equipped := outer_id == "coat_tactical"
	var skirt_equipped := _equipped_slots.has("dress") or _equipped_slots.has("full_outfit")
	if not skirt_equipped:
		for slot_key in _equipped_slots.keys():
			var m: Dictionary = _equipped_slots[slot_key].get("manifest", {})
			if (
				str(m.get("fit_mode", "")) == "skirt"
				and str(_equipped_slots[slot_key].get("id", "")) != "coat_tactical"
			):
				skirt_equipped = true
				break
	# Tuck inner garments (tunic_basic) cleanly under solid plate armor ONLY — never under
	# open-front coat_tactical, which would pull tunic_basic's chest inward onto bare breasts.
	var armor_tuck := 1.0 if armor_equipped else 0.0
	var skirt_tuck := 1.0 if (skirt_equipped and not armor_equipped and not coat_equipped) else 0.0
	var fit_armor := 1.0 if armor_equipped else 0.0
	var fit_pauldrons := 1.0 if pauldrons_equipped else 0.0
	for slot_key in _equipped_slots.keys():
		var entry: Dictionary = _equipped_slots[slot_key]
		for mi_v in entry.get("meshes", []):
			if not (mi_v is MeshInstance3D and is_instance_valid(mi_v)):
				continue
			var mi := mi_v as MeshInstance3D
			if mi.mesh == null:
				continue
			var idx_a := mi.find_blend_shape_by_name("tuck_under_armor")
			if idx_a >= 0:
				mi.set_blend_shape_value(idx_a, armor_tuck)
			var idx_s := mi.find_blend_shape_by_name("tuck_under_skirt")
			if idx_s >= 0:
				mi.set_blend_shape_value(idx_s, skirt_tuck)
			var idx_foa := mi.find_blend_shape_by_name("fit_over_armor")
			if idx_foa >= 0:
				mi.set_blend_shape_value(idx_foa, fit_armor)
			var idx_fop := mi.find_blend_shape_by_name("fit_over_pauldrons")
			if idx_fop >= 0:
				mi.set_blend_shape_value(idx_fop, fit_pauldrons)


func unequip_all() -> void:
	var slots: Array = _equipped_slots.keys()
	for s in slots:
		unequip_slot(str(s))


func set_morph(morph_id: String, weight: float) -> void:
	if morph_controller != null:
		morph_controller.set_morph(morph_id, weight)


func set_morphs(weights: Dictionary, reset_unspecified: bool = false) -> void:
	if morph_controller != null:
		morph_controller.set_morphs(weights, reset_unspecified)


func set_skin_color(color: Color) -> void:
	skin_color = color
	if mask_compositor != null:
		mask_compositor.set_skin_color(color)


func set_eye_color(color: Color) -> bool:
	eye_color = color
	var applied := false
	if mask_compositor != null:
		mask_compositor.set_face_eye_color(color)
		applied = true
	if _set_mesh_material_albedo(eyes_mesh, "EyeLiving", color, "iris_color"):
		applied = true
	elif _set_mesh_material_albedo(eyes_mesh, "EyeIris", color):
		applied = true
	return applied


func set_eyebrow_color(color: Color) -> bool:
	eyebrow_color = color
	var applied := false
	if mask_compositor != null:
		mask_compositor.set_face_brow_color(color)
		applied = true
	if _set_mesh_material_albedo(eyebrows_mesh, "Eyebrows", color, "hair_color"):
		applied = true
	return applied


func set_shading_mode(mode: String) -> void:
	shading_mode = CharacterRecipe.normalize_shading_mode(mode)
	if mask_compositor != null:
		mask_compositor.set_shading_mode(shading_mode)
		body_material = mask_compositor.get_bound_material()
	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi) and facial_mi.name != "EyeCornea":
			_apply_shading_to_mesh(facial_mi, shading_mode)
	for slot in _equipped_slots.keys():
		for mi in get_equipped_meshes(str(slot)):
			_apply_shading_to_mesh(mi, shading_mode)


func get_shading_mode() -> String:
	return shading_mode


func get_garment_material_tints(garment_id: String) -> Dictionary:
	if _garment_material_tints.has(garment_id):
		return (_garment_material_tints[garment_id] as Dictionary).duplicate(true)
	return {}


func get_all_garment_material_tints() -> Dictionary:
	return _garment_material_tints.duplicate(true)


func set_garment_tint(garment_id: String, color: Color) -> bool:
	_garment_tints[garment_id] = color
	for slot in _equipped_slots.keys():
		var entry: Dictionary = _equipped_slots[slot]
		if str(entry.get("id", "")) == garment_id:
			return _apply_tint_to_slot(entry, color)
	return false


func set_garment_material_tint(garment_id: String, material_name: String, color: Color) -> bool:
	if not _garment_material_tints.has(garment_id):
		_garment_material_tints[garment_id] = {}
	(_garment_material_tints[garment_id] as Dictionary)[material_name] = color
	for slot in _equipped_slots.keys():
		var entry: Dictionary = _equipped_slots[slot]
		if str(entry.get("id", "")) == garment_id:
			return _apply_tint_to_slot(entry, color, material_name)
	return false


func apply_recipe(recipe: CharacterRecipe, catalog: GarmentCatalog = null) -> Error:
	if recipe == null:
		return ERR_INVALID_PARAMETER
	if skeleton == null:
		var err := load_base_character()
		if err != OK:
			return err

	if _meshes_baked:
		_restore_live_base_meshes()

	set_skin_color(recipe.skin_color)
	set_eye_color(recipe.eye_color)
	set_eyebrow_color(recipe.eyebrow_color)
	set_shading_mode(recipe.shading_mode)
	if mask_compositor != null:
		mask_compositor.set_cutout_enabled(true)
		mask_compositor.begin_batch()
	unequip_all()

	_load_recipe_tints(recipe)

	# Equip garments from catalog in deterministic slot order.
	if catalog != null:
		var slots: Array = recipe.equipped_garments.keys()
		slots.sort()
		for slot in slots:
			var gid := str(recipe.equipped_garments[slot])
			if gid.is_empty():
				continue
			if not catalog.has_garment(gid):
				push_warning(
					"CharacterAssembler.apply_recipe: garment '%s' not found in catalog" % gid
				)
				continue
			var manifest := catalog.get_garment(gid)
			var eq_err := equip_garment(manifest, [], true, true)
			if eq_err != OK:
				if mask_compositor != null:
					mask_compositor.end_batch()
				return eq_err

	if mask_compositor != null:
		mask_compositor.end_batch()
		body_material = mask_compositor.get_bound_material()

	# Apply all morph weights (resetting unspecified morphs to 0).
	set_morphs(recipe.morph_weights, true)
	# Re-apply layer tuck blend shapes after morphs & garment equips settle.
	_update_layer_tuck_blend_shapes()
	return OK


## Applies `recipe` for finalized board tokens and thumbnails: bakes static morphs and
## layer-tuck deltas directly into 0-blendshape ArrayMeshes (cached per morph/garment key),
## strips UV-masked hidden BaseBody triangles, and updates Skeleton3D rest poses & Skins.
func apply_recipe_baked(
	recipe: CharacterRecipe,
	catalog: GarmentCatalog = null,
	strip_hidden_body_tris: bool = true,
	disable_cutout_when_stripped: bool = false
) -> Error:
	if recipe == null:
		return ERR_INVALID_PARAMETER
	if skeleton == null:
		var err := load_base_character()
		if err != OK:
			return err

	set_skin_color(recipe.skin_color)
	set_eye_color(recipe.eye_color)
	set_eyebrow_color(recipe.eyebrow_color)
	set_shading_mode(recipe.shading_mode)

	if mask_compositor != null:
		mask_compositor.begin_batch()
	unequip_all()

	_load_recipe_tints(recipe)

	var resolved_morphs := (
		morph_controller.resolve_weights(recipe.morph_weights, true)
		if morph_controller != null
		else recipe.morph_weights.duplicate()
	)
	var morph_sig := Mpfb2AssetCache.morph_signature(resolved_morphs)

	# Resolve garment manifests & active masks once in deterministic slot order.
	var manifests_by_slot: Dictionary = {}
	var ordered_slots: Array = []
	if catalog != null:
		var slots: Array = recipe.equipped_garments.keys()
		slots.sort()
		for slot in slots:
			var gid := str(recipe.equipped_garments[slot])
			if gid.is_empty():
				continue
			if not catalog.has_garment(gid):
				push_warning(
					"CharacterAssembler.apply_recipe_baked: garment '%s' not found in catalog" % gid
				)
				continue
			var manifest := catalog.get_garment(gid)
			var slot_s := str(slot)
			manifests_by_slot[slot_s] = manifest
			ordered_slots.append(slot_s)
			if mask_compositor != null:
				var mask_mode := str(manifest.get("mask_mode", "conservative")).strip_edges()
				var mask_path := str(manifest.get("mask_path", "")).strip_edges()
				if mask_mode != "none" and not mask_path.is_empty():
					mask_compositor.set_mask_from_path(gid, mask_path)

	if mask_compositor != null:
		mask_compositor.end_batch()
		body_material = mask_compositor.get_bound_material()

	# Bake BaseBody to 0 blendshapes and strip UV-masked hidden triangles.
	var mask_combo := mask_compositor.get_mask_combo_key() if mask_compositor != null else ""
	var mask_img: Image = mask_compositor.composite_image if mask_compositor != null else null
	if body_mesh != null and _base_body_template_mesh != null:
		var baked_body := Mpfb2AssetCache.get_or_bake_body_mesh(
			_base_glb_path,
			_base_body_template_mesh,
			resolved_morphs,
			morph_sig,
			mask_combo,
			mask_img,
			strip_hidden_body_tris
		)
		body_mesh.mesh = baked_body
		if body_material != null:
			body_mesh.set_surface_override_material(0, body_material)

	# Bake any legacy facial submeshes to 0 blendshapes as well.
	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi):
			var tmpl: Mesh = _base_submesh_templates.get(facial_mi.name, null) as Mesh
			if tmpl != null:
				var sub_baked := Mpfb2AssetCache.get_or_bake_garment_mesh(
					"%s#%s" % [_base_glb_path, String(facial_mi.name)],
					0,
					tmpl,
					resolved_morphs,
					morph_sig,
					{}
				)
				facial_mi.mesh = sub_baked

	if mask_compositor != null:
		var cutout_on := true
		if mask_combo.is_empty():
			cutout_on = false
		elif strip_hidden_body_tris and disable_cutout_when_stripped:
			cutout_on = false
		mask_compositor.set_cutout_enabled(cutout_on)
		body_material = mask_compositor.get_bound_material()

	var tuck_weights := _compute_tuck_weights_for_manifests(manifests_by_slot)
	for slot_s in ordered_slots:
		var manifest: Dictionary = manifests_by_slot[slot_s]
		var glb_path := str(manifest.get("glb_path", "")).strip_edges()
		var tpl := Mpfb2AssetCache.get_garment_template(glb_path)
		var baked_meshes: Array[Mesh] = []
		if not tpl.is_empty():
			var mesh_entries: Array = tpl["meshes"]
			for i in mesh_entries.size():
				var src_mesh: Mesh = (mesh_entries[i] as Dictionary)["mesh"] as Mesh
				var baked := Mpfb2AssetCache.get_or_bake_garment_mesh(
					glb_path, i, src_mesh, resolved_morphs, morph_sig, tuck_weights
				)
				baked_meshes.append(baked)
		var eq_err := equip_garment(manifest, baked_meshes, true, false)
		if eq_err != OK:
			return eq_err

	_meshes_baked = true
	# Update skeleton rest poses, motion_scale, and all Skin inverse binds in one pass.
	set_morphs(recipe.morph_weights, true)
	return OK


func is_baked() -> bool:
	return _meshes_baked


func _restore_live_base_meshes() -> void:
	if body_mesh != null and _base_body_template_mesh != null:
		body_mesh.mesh = _base_body_template_mesh
		if body_material != null:
			body_mesh.set_surface_override_material(0, body_material)
	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi):
			var tmpl: Mesh = _base_submesh_templates.get(facial_mi.name, null) as Mesh
			if tmpl != null:
				facial_mi.mesh = tmpl
	_meshes_baked = false


func _load_recipe_tints(recipe: CharacterRecipe) -> void:
	_garment_tints.clear()
	for gid in recipe.garment_tints.keys():
		var c: Variant = recipe.garment_tints[gid]
		if c is Color:
			_garment_tints[str(gid)] = c

	_garment_material_tints.clear()
	for gid in recipe.garment_material_tints.keys():
		var sub_v: Variant = recipe.garment_material_tints[gid]
		if sub_v is Dictionary:
			var sub_copy: Dictionary = {}
			for mname in (sub_v as Dictionary).keys():
				if sub_v[mname] is Color:
					sub_copy[str(mname)] = sub_v[mname] as Color
			if not sub_copy.is_empty():
				_garment_material_tints[str(gid)] = sub_copy


static func _compute_tuck_weights_for_manifests(manifests_by_slot: Dictionary) -> Dictionary:
	var armor_equipped := manifests_by_slot.has("armor")
	var pauldrons_equipped := manifests_by_slot.has("shoulders")
	var outer_id := str((manifests_by_slot.get("outer", {}) as Dictionary).get("id", ""))
	var coat_equipped := outer_id == "coat_tactical"
	var skirt_equipped := manifests_by_slot.has("dress") or manifests_by_slot.has("full_outfit")
	if not skirt_equipped:
		for slot_key in manifests_by_slot.keys():
			var m: Dictionary = manifests_by_slot[slot_key]
			if str(m.get("fit_mode", "")) == "skirt" and str(m.get("id", "")) != "coat_tactical":
				skirt_equipped = true
				break
	return {
		"tuck_under_armor": 1.0 if armor_equipped else 0.0,
		"tuck_under_skirt":
		1.0 if (skirt_equipped and not armor_equipped and not coat_equipped) else 0.0,
		"fit_over_armor": 1.0 if armor_equipped else 0.0,
		"fit_over_pauldrons": 1.0 if pauldrons_equipped else 0.0,
	}


func get_equipped_garments() -> Dictionary:
	var out: Dictionary = {}
	for slot in _equipped_slots.keys():
		out[str(slot)] = str((_equipped_slots[slot] as Dictionary).get("id", ""))
	return out


func get_equipped_meshes(slot: String) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if _equipped_slots.has(slot):
		for mi in (_equipped_slots[slot] as Dictionary).get("meshes", []):
			if mi is MeshInstance3D and is_instance_valid(mi):
				out.append(mi as MeshInstance3D)
	return out


func get_all_character_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if body_mesh != null and is_instance_valid(body_mesh):
		out.append(body_mesh)
	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi):
			out.append(facial_mi)
	var slots: Array = _equipped_slots.keys()
	slots.sort()
	for slot in slots:
		for mi in get_equipped_meshes(str(slot)):
			out.append(mi)
	return out


static func load_glb_scene(path: String) -> Node3D:
	var abs_path := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(abs_path):
		var gltf := GLTFDocument.new()
		var state := GLTFState.new()
		var err := gltf.append_from_file(abs_path, state)
		if err == OK:
			var generated := gltf.generate_scene(state)
			if generated is Node3D:
				return generated as Node3D
			if generated != null:
				generated.free()

	if ResourceLoader.exists(path):
		var res := ResourceLoader.load(path)
		if res is PackedScene:
			var inst := (res as PackedScene).instantiate()
			if inst is Node3D:
				return inst as Node3D
			if inst != null:
				inst.free()

	return null


static func _remap_skin_to_skeleton(
	src_skin: Skin, src_skeleton: Skeleton3D, target_skeleton: Skeleton3D
) -> Skin:
	var remapped := Skin.new()
	var bind_count := src_skin.get_bind_count()
	for i in range(bind_count):
		var bname := String(src_skin.get_bind_name(i))
		if bname.is_empty():
			var src_bi := src_skin.get_bind_bone(i)
			if src_skeleton != null and src_bi >= 0 and src_bi < src_skeleton.get_bone_count():
				bname = src_skeleton.get_bone_name(src_bi)
			elif src_bi >= 0 and src_bi < target_skeleton.get_bone_count():
				bname = target_skeleton.get_bone_name(src_bi)

		var target_bi := target_skeleton.find_bone(bname) if not bname.is_empty() else -1
		if target_bi >= 0:
			var pose := target_skeleton.get_bone_global_rest(target_bi).affine_inverse()
			remapped.add_named_bind(bname, pose)
		else:
			# Preserve original bind entry if bone name is not in target skeleton.
			remapped.add_bind(src_skin.get_bind_bone(i), src_skin.get_bind_pose(i))
			if not bname.is_empty():
				remapped.set_bind_name(remapped.get_bind_count() - 1, StringName(bname))
	return remapped


func _apply_tint_to_slot(entry: Dictionary, color: Color, target_material: String = "") -> bool:
	var manifest: Dictionary = entry.get("manifest", {})
	var tint_names: Array = manifest.get("tint_materials", [])
	var meshes: Array = entry.get("meshes", [])
	var applied := false

	for mi_v in meshes:
		if not (mi_v is MeshInstance3D) or not is_instance_valid(mi_v):
			continue
		var mi := mi_v as MeshInstance3D
		if mi.mesh == null:
			continue
		for surf_idx in range(mi.mesh.get_surface_count()):
			var mat := mi.get_surface_override_material(surf_idx)
			var src_mat := mat if mat != null else mi.mesh.surface_get_material(surf_idx)
			if src_mat == null:
				continue
			var should_tint := false
			if not target_material.is_empty():
				should_tint = (src_mat.resource_name == target_material)
			else:
				should_tint = tint_names.is_empty() or tint_names.has(src_mat.resource_name)
			if not should_tint:
				continue
			if src_mat is ShaderMaterial and bool(src_mat.get_meta("uses_instance_tint", false)):
				var slot_idx := int(src_mat.get_meta("tint_slot", 0))
				var param := Mpfb2AssetCache.tint_param_name(slot_idx)
				var cur_v: Variant = mi.get_instance_shader_parameter(param)
				if not (cur_v is Color and (cur_v as Color).is_equal_approx(color)):
					mi.set_instance_shader_parameter(param, color)
				applied = true
				continue
			if mat == null:
				mat = src_mat.duplicate() as Material
				mat.resource_name = src_mat.resource_name
				mi.set_surface_override_material(surf_idx, mat)
			if mat is StandardMaterial3D:
				(mat as StandardMaterial3D).albedo_color = color
				applied = true
			elif mat is ShaderMaterial:
				var smat := mat as ShaderMaterial
				if str(smat.get_meta("material_preset", "")) == "hair_cards":
					smat.set_shader_parameter("hair_color", color)
				else:
					smat.set_shader_parameter("albedo_color", color)
				applied = true

	return applied


static func _duplicate_surface_materials(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	for surf_idx in range(mi.mesh.get_surface_count()):
		var mat := mi.get_active_material(surf_idx)
		if mat != null:
			var dup := mat.duplicate() as Material
			dup.resource_name = mat.resource_name
			mi.set_surface_override_material(surf_idx, dup)


static func _set_mesh_material_albedo(
	mi: MeshInstance3D,
	material_name: String,
	color: Color,
	shader_param_name: String = "albedo_color"
) -> bool:
	if mi == null or not is_instance_valid(mi) or mi.mesh == null:
		return false
	var applied := false
	for surf_idx in range(mi.mesh.get_surface_count()):
		var mat := mi.get_surface_override_material(surf_idx)
		if mat == null:
			mat = mi.mesh.surface_get_material(surf_idx)
			if mat != null:
				mat = mat.duplicate() as Material
				mi.set_surface_override_material(surf_idx, mat)
		if mat == null or mat.resource_name != material_name:
			continue
		if mat is StandardMaterial3D:
			(mat as StandardMaterial3D).albedo_color = color
			applied = true
		elif mat is ShaderMaterial:
			(mat as ShaderMaterial).set_shader_parameter(shader_param_name, color)
			applied = true
	return applied


static func _apply_shading_to_mesh(mi: MeshInstance3D, mode: String) -> void:
	if mi == null or not is_instance_valid(mi) or mi.mesh == null:
		return
	var norm := CharacterRecipe.normalize_shading_mode(mode)
	var is_painted := norm == CharacterRecipe.SHADING_TTSIM_PAINTED
	var is_stylized := norm == CharacterRecipe.SHADING_STYLIZED or is_painted
	for surf_idx in range(mi.mesh.get_surface_count()):
		var mat := mi.get_surface_override_material(surf_idx)
		if mat == null:
			mat = mi.mesh.surface_get_material(surf_idx)
			if mat != null:
				mat = mat.duplicate() as Material
				mi.set_surface_override_material(surf_idx, mat)
		if mat is StandardMaterial3D:
			MaterialLibrary.apply_shading_mode_to_material(mat as StandardMaterial3D, is_stylized)
		elif mat is ShaderMaterial:
			var smat := mat as ShaderMaterial
			if bool(smat.get_meta("shared_immutable", false)):
				if (
					bool(smat.get_shader_parameter("stylized_shading")) == is_stylized
					and bool(smat.get_shader_parameter("ttsim_painted")) == is_painted
				):
					continue
				smat = smat.duplicate() as ShaderMaterial
				smat.remove_meta("shared_immutable")
				mi.set_surface_override_material(surf_idx, smat)
			MaterialLibrary.apply_shading_mode_to_shader_material(smat, is_stylized, is_painted)


func _clear_character() -> void:
	_clear_all_mesh_overrides()
	unequip_all()
	if living_idle != null and is_instance_valid(living_idle):
		remove_child(living_idle)
		living_idle.free()
	if armature != null and is_instance_valid(armature):
		remove_child(armature)
		armature.free()
	if animation_player != null and is_instance_valid(animation_player):
		remove_child(animation_player)
		animation_player.free()
	living_idle = null
	armature = null
	skeleton = null
	animation_player = null
	animation_catalog = null
	body_mesh = null
	eyes_mesh = null
	eyebrows_mesh = null
	_base_submeshes.clear()
	_base_submesh_templates.clear()
	_base_glb_path = ""
	_base_body_template_mesh = null
	_meshes_baked = false
	body_material = null
	morph_controller = null
	mask_compositor = null
	_current_animation = ""
	_animation_paused = false
	_hitstop_remaining_s = 0.0
	_hitstop_trigger_time_s = -1.0
	set_process(false)


func _clear_all_mesh_overrides() -> void:
	if body_mesh != null and is_instance_valid(body_mesh):
		_clear_mesh_overrides(body_mesh)
	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi):
			_clear_mesh_overrides(facial_mi)
	for slot_key in _equipped_slots.keys():
		var entry: Dictionary = _equipped_slots[slot_key]
		for mi_v in entry.get("meshes", []):
			if mi_v is MeshInstance3D and is_instance_valid(mi_v):
				_clear_mesh_overrides(mi_v as MeshInstance3D)


static func _clear_mesh_overrides(mi: MeshInstance3D) -> void:
	if mi == null or not is_instance_valid(mi):
		return
	mi.material_override = null
	mi.material_overlay = null
	if mi.mesh != null:
		for surf_idx in mi.mesh.get_surface_count():
			mi.set_surface_override_material(surf_idx, null)


static func _find_first_by_class(root: Node, cls_name: String) -> Node:
	if root.is_class(cls_name):
		return root
	for child in root.get_children():
		var found := _find_first_by_class(child, cls_name)
		if found != null:
			return found
	return null


static func _clear_owner_recursive(node: Node) -> void:
	node.owner = null
	for child in node.get_children():
		_clear_owner_recursive(child)


static func _collect_meshes(root: Node, out: Array[MeshInstance3D]) -> void:
	if root is MeshInstance3D:
		out.append(root as MeshInstance3D)
	for child in root.get_children():
		_collect_meshes(child, out)
