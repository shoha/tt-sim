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
var _current_animation: String = ""
var _animation_paused: bool = false
var _base_speed_scale: float = 1.0
var _hitstop_remaining_s: float = 0.0
var _hitstop_triggered_for_play: bool = false
var _hitstop_trigger_time_s: float = -1.0
var _hitstop_duration_s: float = 0.033


func load_base_character(
	base_glb_path: String = DEFAULT_BASE_BODY_PATH,
	morph_manifest_path: String = DEFAULT_MORPH_MANIFEST_PATH,
	rig_deltas_path: String = DEFAULT_RIG_DELTAS_PATH
) -> Error:
	_clear_character()

	var loaded := load_glb_scene(base_glb_path)
	if loaded == null:
		push_error("CharacterAssembler: failed to load base GLB: %s" % base_glb_path)
		return ERR_CANT_OPEN

	# Promote Armature and AnimationPlayer directly under self so tt-sim paths
	# (Armature/Skeleton3D and AnimationPlayer tracks Armature/Skeleton3D:bone)
	# resolve identically on this node.
	var src_armature := loaded.find_child("Armature", true, false) as Node3D
	var src_anim := _find_first_by_class(loaded, "AnimationPlayer") as AnimationPlayer
	if src_armature == null:
		loaded.free()
		push_error("CharacterAssembler: base GLB missing 'Armature' node")
		return ERR_INVALID_DATA

	src_armature.get_parent().remove_child(src_armature)
	_clear_owner_recursive(src_armature)
	add_child(src_armature)
	armature = src_armature

	if src_anim != null:
		src_anim.get_parent().remove_child(src_anim)
		_clear_owner_recursive(src_anim)
		add_child(src_anim)
		src_anim.root_node = NodePath("..")
		animation_player = src_anim

	loaded.free()

	skeleton = _find_first_by_class(armature, "Skeleton3D") as Skeleton3D
	if skeleton == null:
		push_error("CharacterAssembler: base GLB missing Skeleton3D")
		return ERR_INVALID_DATA

	body_mesh = skeleton.get_node_or_null("BaseBody") as MeshInstance3D
	if body_mesh == null:
		body_mesh = _find_first_by_class(skeleton, "MeshInstance3D") as MeshInstance3D
	if body_mesh == null or body_mesh.mesh == null:
		push_error("CharacterAssembler: base GLB missing base body MeshInstance3D")
		return ERR_INVALID_DATA

	eyes_mesh = skeleton.get_node_or_null("Eyes") as MeshInstance3D
	eyebrows_mesh = skeleton.get_node_or_null("Eyebrows") as MeshInstance3D
	_base_submeshes.clear()
	for child in skeleton.get_children():
		if child is MeshInstance3D and child != body_mesh:
			_base_submeshes.append(child as MeshInstance3D)

	# Duplicate Skin per instance so morph rig updates never mutate shared resources.
	# Expand extra_cull_margin so large vertical morphs (style_stout_dwarf, style_chibi)
	# never frustum-cull small facial submeshes (Eyes, Eyebrows, Eyelashes, MouthInterior).
	body_mesh.extra_cull_margin = 1.5
	if body_mesh.skin != null:
		body_mesh.skin = body_mesh.skin.duplicate() as Skin
	for facial_mi in _base_submeshes:
		if facial_mi != null:
			facial_mi.extra_cull_margin = 1.5
			if facial_mi.skin != null:
				facial_mi.skin = facial_mi.skin.duplicate() as Skin
			_duplicate_surface_materials(facial_mi)
			MaterialLibrary.enhance_facial_submesh(
				facial_mi, shading_mode != CharacterRecipe.SHADING_REALISTIC, shading_mode
			)

	# Configure UV cutout mask compositor and body ShaderMaterial.
	mask_compositor = BodyMaskCompositor.new()
	var orig_mat: Material = null
	if body_mesh.mesh.get_surface_count() > 0:
		orig_mat = body_mesh.get_active_material(0)
	body_material = mask_compositor.create_body_material(skin_color, orig_mat)
	body_mesh.set_surface_override_material(0, body_material)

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

	return OK


func load_animation_library(
	glb_path: String = DEFAULT_ANIMATION_GLB_PATH,
	manifest_path: String = DEFAULT_ANIMATION_MANIFEST_PATH
) -> Error:
	if skeleton == null:
		push_error("CharacterAssembler: call load_base_character() before load_animation_library()")
		return ERR_UNCONFIGURED

	var catalog := AnimationCatalog.new()
	var err := catalog.load_catalog(manifest_path, glb_path)
	if err != OK:
		return err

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
	animation_player.add_animation_library(&"", lib.duplicate(true) as AnimationLibrary)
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


func equip_garment(manifest: Dictionary) -> Error:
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

	var garment_scene := load_glb_scene(glb_path)
	if garment_scene == null:
		push_error("CharacterAssembler: failed to load garment GLB: %s" % glb_path)
		return ERR_CANT_OPEN

	var src_skeleton := _find_first_by_class(garment_scene, "Skeleton3D") as Skeleton3D
	var found_meshes: Array[MeshInstance3D] = []
	_collect_meshes(garment_scene, found_meshes)

	if found_meshes.is_empty():
		garment_scene.free()
		push_error("CharacterAssembler: garment GLB contains no MeshInstance3D: %s" % glb_path)
		return ERR_INVALID_DATA

	var attached_meshes: Array[MeshInstance3D] = []
	for i in range(found_meshes.size()):
		var mi := found_meshes[i]
		if mi.get_parent() != null:
			mi.get_parent().remove_child(mi)
		_clear_owner_recursive(mi)

		# Give deterministic unique node name under Skeleton3D.
		if found_meshes.size() == 1:
			mi.name = "Garment_%s" % gid
		else:
			mi.name = "Garment_%s_%d" % [gid, i]

		# Remap Skin binds to the single shared Skeleton3D by bone name.
		if mi.skin != null:
			mi.skin = _remap_skin_to_skeleton(mi.skin, src_skeleton, skeleton)

		# Duplicate surface materials per instance so tinting is isolated,
		# then apply tactile PBR presets from MaterialLibrary (explicit manifest
		# material_types or smart material-name inference).
		_duplicate_surface_materials(mi)
		MaterialLibrary.apply_garment_materials(
			mi, manifest, shading_mode != CharacterRecipe.SHADING_REALISTIC, shading_mode
		)

		skeleton.add_child(mi)
		mi.skeleton = NodePath("..")
		mi.transform = Transform3D.IDENTITY

		if morph_controller != null:
			morph_controller.register_mesh(mi)

		attached_meshes.append(mi)

	garment_scene.free()

	_equipped_slots[slot] = {
		"id": gid,
		"manifest": manifest.duplicate(true),
		"meshes": attached_meshes,
	}

	# Apply UV cutout mask unless mask_mode is explicitly 'none'.
	var mask_mode := str(manifest.get("mask_mode", "conservative")).strip_edges()
	var mask_path := str(manifest.get("mask_path", "")).strip_edges()
	if mask_mode != "none" and not mask_path.is_empty() and mask_compositor != null:
		mask_compositor.set_mask_from_path(gid, mask_path)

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
			if mi.get_parent() != null:
				mi.get_parent().remove_child(mi)
			mi.free()
	if mask_compositor != null and not gid.is_empty():
		mask_compositor.remove_mask(gid)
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

	set_skin_color(recipe.skin_color)
	set_eye_color(recipe.eye_color)
	set_eyebrow_color(recipe.eyebrow_color)
	set_shading_mode(recipe.shading_mode)
	unequip_all()

	# Store tints before equipping so newly equipped garments pick them up immediately.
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
			var eq_err := equip_garment(manifest)
			if eq_err != OK:
				return eq_err

	# Apply all morph weights (resetting unspecified morphs to 0).
	set_morphs(recipe.morph_weights, true)
	# Re-apply layer tuck blend shapes after morphs & garment equips settle.
	_update_layer_tuck_blend_shapes()
	return OK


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
			if mat == null:
				mat = mi.mesh.surface_get_material(surf_idx)
				if mat != null:
					mat = mat.duplicate() as Material
					mi.set_surface_override_material(surf_idx, mat)
			if mat == null:
				continue
			var should_tint := false
			if not target_material.is_empty():
				should_tint = (mat.resource_name == target_material)
			else:
				should_tint = tint_names.is_empty() or tint_names.has(mat.resource_name)
			if not should_tint:
				continue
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
			MaterialLibrary.apply_shading_mode_to_shader_material(
				mat as ShaderMaterial, is_stylized, is_painted
			)


func _clear_character() -> void:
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
	body_material = null
	morph_controller = null
	mask_compositor = null
	_current_animation = ""
	_animation_paused = false
	_hitstop_remaining_s = 0.0
	_hitstop_trigger_time_s = -1.0
	set_process(false)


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
