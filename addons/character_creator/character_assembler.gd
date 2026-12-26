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
var _surfaces_merged: bool = false
var _merged_garments_mesh: MeshInstance3D = null
var _merged_hair_mesh: MeshInstance3D = null
var shadow_proxy_mesh: MeshInstance3D = null
var ghost_proxy_mesh: MeshInstance3D = null
var _lod_level: int = 0
var _lod0_meshes: Dictionary = {}  # MeshInstance3D -> ArrayMesh
var _lod1_meshes: Dictionary = {}  # MeshInstance3D -> ArrayMesh (built lazily on first LOD1)
var _lod1_specs: Dictionary = {}  # MeshInstance3D -> {"key", "target", "preserve_uv2_face"}
var _baked_garment_specs: Array[Dictionary] = []  # lightweight metadata only (zero ArrayMesh refs)
var _baked_resolved_morphs: Dictionary = {}
var _baked_tuck_weights: Dictionary = {}
var _baked_props: Dictionary = {}
var _baked_prop_tints: Dictionary = {}
var _baked_sliders: Dictionary = {}
var _baked_garment_slots: Dictionary = {}
var _baked_morph_sig: String = ""
var _baked_tuck_sig: String = ""
var _baked_garment_sig: String = ""
var _baked_replaced_sig: String = ""
var _baked_prop_sig: String = ""
var _live_seated_sig: String = ""
var _live_seated_base_meshes: Dictionary = {}  # slot -> Array[Mesh] (pre-seated base meshes)
var _live_seated_extra_sigs: Dictionary = {}  # slot -> String (limb-cull / override sig)
var _live_tuck_weights: Dictionary = {}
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
	rig_deltas_path: String = DEFAULT_RIG_DELTAS_PATH,
	require_live_morphs: bool = true
) -> Error:
	_clear_character()

	var tpl := Mpfb2AssetCache.get_base_template(base_glb_path, require_live_morphs)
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
	var mask_only := bool(manifest.get("mask_only", false))
	if gid.is_empty() or slot.is_empty() or (glb_path.is_empty() and not mask_only):
		push_error("CharacterAssembler: invalid garment manifest (missing id, slot, or glb_path)")
		return ERR_INVALID_PARAMETER

	# Replace any garment currently occupying the same slot.
	if _equipped_slots.has(slot):
		unequip_slot(slot)

	var attached_meshes: Array[MeshInstance3D] = []
	if not mask_only:
		var tpl := Mpfb2AssetCache.get_garment_template(glb_path, mesh_overrides.is_empty())
		if tpl.is_empty():
			push_error("CharacterAssembler: failed to load garment GLB: %s" % glb_path)
			return ERR_CANT_OPEN

		var mesh_entries: Array = tpl["meshes"]
		if mesh_entries.is_empty():
			push_error("CharacterAssembler: garment GLB contains no MeshInstance3D: %s" % glb_path)
			return ERR_INVALID_DATA

		var use_skin_cache := _base_glb_path == DEFAULT_BASE_BODY_PATH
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
		if mask_path.is_empty() and Mpfb2LimbCuller.is_prosthetic_slot(slot):
			mask_path = Mpfb2LimbCuller.mask_path_for_slot(slot)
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
		if is_instance_valid(mi_v) and mi_v is MeshInstance3D:
			var mi := mi_v as MeshInstance3D
			if mi == _merged_garments_mesh or mi == _merged_hair_mesh:
				continue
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
			if not (is_instance_valid(mi_v) and mi_v is MeshInstance3D):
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
	_clear_merged_and_proxy_meshes()
	Mpfb2PropAttacher.clear_live_props(self)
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


func set_face_mark(mark_index: int, color: Color) -> void:
	if mask_compositor != null:
		mask_compositor.set_face_mark(mark_index, color)


func set_face_style(style_index: int) -> void:
	if mask_compositor != null:
		mask_compositor.set_face_style(style_index)


func set_face_mark_color(color: Color) -> void:
	if mask_compositor != null:
		mask_compositor.set_face_mark_color(color)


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
	_ensure_live_base_meshes()

	set_skin_color(recipe.skin_color)
	set_eye_color(recipe.eye_color)
	set_eyebrow_color(recipe.eyebrow_color)
	set_face_style(CharacterCreatorRecipe.face_style_index(recipe.face_style))
	set_face_mark(CharacterCreatorRecipe.face_mark_index(recipe.face_mark), recipe.face_mark_color)
	set_shading_mode(recipe.shading_mode)
	if mask_compositor != null:
		mask_compositor.set_cutout_enabled(true)
		mask_compositor.begin_batch()
	unequip_all()

	_load_recipe_tints(recipe)

	# Equip garments from catalog in deterministic slot order, clipping live hair meshes when
	# a `hair_mode: "hood_front"` garment or prop is equipped.
	if catalog != null:
		var hood_front_active := false
		var hood_glb_path := ""
		for slot_k in recipe.equipped_garments.keys():
			var hgid := str(recipe.equipped_garments[slot_k])
			if hgid.is_empty() or not catalog.has_garment(hgid):
				continue
			var hm := catalog.get_garment(hgid)
			if Mpfb2HoodHairClipper.is_hood_front_manifest(hm):
				hood_front_active = true
				hood_glb_path = str(hm.get("glb_path", "")).strip_edges()
				break
		if not hood_front_active and not recipe.equipped_props.is_empty():
			var pcat := Mpfb2PropAttacher.shared_catalog()
			for pslot_k in recipe.equipped_props.keys():
				var pid := str(recipe.equipped_props[pslot_k])
				if not pid.is_empty() and pcat.has_prop(pid):
					if Mpfb2HoodHairClipper.is_hood_front_manifest(pcat.get_prop(pid)):
						hood_front_active = true
						break

		var slots: Array = recipe.equipped_garments.keys()
		slots.sort()
		var live_manifests: Dictionary = {}
		for slot in slots:
			var gid := str(recipe.equipped_garments[slot])
			if gid.is_empty():
				continue
			if not catalog.has_garment(gid):
				push_warning(
					"CharacterAssembler.apply_recipe: garment '%s' not found in catalog" % gid
				)
				continue
			live_manifests[str(slot)] = catalog.get_garment(gid)

		var replaced_info := Mpfb2LimbCuller.collect_replaced_bones_from_manifests(live_manifests)
		var has_replaced := not String(replaced_info.get("signature", "")).is_empty()
		var live_sole_slot := Mpfb2LimbCuller.unilateral_leg_prosthetic_slot(live_manifests)
		var live_resolved := (
			morph_controller.resolve_weights(recipe.morph_weights, true)
			if morph_controller != null
			else recipe.morph_weights.duplicate()
		)
		var live_tuck_weights := _compute_tuck_weights_for_manifests(live_manifests)
		_live_tuck_weights = live_tuck_weights.duplicate()
		_live_seated_base_meshes.clear()
		_live_seated_extra_sigs.clear()
		_live_seated_sig = ""

		var live_chair_metrics: Dictionary = {}
		if recipe.equipped_props.has(Mpfb2PropAttacher.MOBILITY_CHAIR_SLOT):
			var live_cid := (
				String(recipe.equipped_props.get(Mpfb2PropAttacher.MOBILITY_CHAIR_SLOT, ""))
				. strip_edges()
			)
			if not live_cid.is_empty():
				# Update skeleton rest poses before seated containment so Live == Baked 1:1.
				set_morphs(recipe.morph_weights, true)
				var pcat_s := Mpfb2PropAttacher.shared_catalog()
				var cman_s := pcat_s.get_prop(live_cid) if pcat_s.has_prop(live_cid) else {}
				live_chair_metrics = Mpfb2PropAttacher.compute_wheelchair_metrics(
					cman_s, recipe.sliders, skeleton
				)
				_live_seated_sig = (
					"%s|%d|%s"
					% [
						live_cid,
						roundi(float(live_chair_metrics.get("seat_half_width", 0.221)) * 1000.0),
						Mpfb2AssetCache.morph_signature(live_resolved),
					]
				)

		var live_sole_drop := 0.0
		if not live_sole_slot.is_empty() and live_manifests.has("feet"):
			live_sole_drop = float(
				(
					_compute_unilateral_sole_match_from_manifests(
						live_manifests["feet"] as Dictionary,
						live_manifests[live_sole_slot] as Dictionary,
						live_sole_slot,
						live_resolved
					)
					. get("drop_y", 0.0)
				)
			)

		for slot in slots:
			var slot_s := str(slot)
			if not live_manifests.has(slot_s):
				continue
			var manifest: Dictionary = live_manifests[slot_s]
			var gid_s := str(manifest.get("id", "")).strip_edges()
			var g_glb := str(manifest.get("glb_path", "")).strip_edges()
			var mesh_ov: Array[Mesh] = []
			var extra_sig := ""
			if hood_front_active and slot_s == "hair":
				mesh_ov = Mpfb2AssetCache.get_or_build_live_hood_clipped_hair_meshes(
					g_glb, hood_glb_path
				)
				extra_sig = "hood"
			elif (
				slot_s == live_sole_slot
				and live_sole_drop < -Mpfb2LimbCuller.FOOTWEAR_SOLE_MATCH_MIN_DROP_M
			):
				mesh_ov = Mpfb2AssetCache.get_or_build_live_sole_matched_prosthetic_meshes(
					g_glb, live_sole_drop
				)
				extra_sig = "sole"
			elif has_replaced and Mpfb2LimbCuller.is_cullable_garment(slot_s, manifest):
				var eff_replaced := Mpfb2LimbCuller.filter_replaced_info_for_garment(
					slot_s, manifest, replaced_info
				)
				var rb_sig := String(eff_replaced.get("signature", ""))
				if not rb_sig.is_empty():
					mesh_ov = Mpfb2AssetCache.get_or_build_live_limb_culled_garment_meshes(
						g_glb, eff_replaced, skeleton
					)
					extra_sig = rb_sig
			if (
				not live_chair_metrics.is_empty()
				and not bool(manifest.get("mask_only", false))
				and Mpfb2SeatedGarmentFitter.needs_containment(gid_s, slot_s, manifest)
			):
				_live_seated_base_meshes[slot_s] = mesh_ov.duplicate()
				_live_seated_extra_sigs[slot_s] = extra_sig
				mesh_ov = (
					Mpfb2AssetCache
					. get_or_build_live_seated_garment_meshes(
						{
							"glb_path": g_glb,
							"id": gid_s,
							"slot": slot_s,
							"manifest": manifest,
							"extra_sig": extra_sig,
						},
						mesh_ov,
						skeleton,
						live_chair_metrics,
						recipe.sliders,
						live_resolved,
						live_tuck_weights
					)
				)
			var eq_err := equip_garment(manifest, mesh_ov, true, true)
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
	# Attach live < 1 ms BoneAttachment3D rigid props for Character Creator preview.
	if not recipe.equipped_props.is_empty():
		Mpfb2PropAttacher.attach_live_props(
			self,
			recipe.equipped_props,
			recipe.prop_material_tints,
			recipe.sliders,
			recipe.equipped_garments,
			shading_mode
		)
	return OK


## Refreshes seated garment containment on live Creator preview meshes when body sliders change
## while a wheelchair stays equipped, keeping Live == Baked parity across slider drags.
func refresh_live_seated_garments(chair_metrics: Dictionary, sliders: Dictionary) -> void:
	if _meshes_baked or skeleton == null or chair_metrics.is_empty() or _equipped_slots.is_empty():
		return
	var morph_weights: Dictionary = (
		morph_controller._morph_weights if morph_controller != null else {}
	)
	var msig := Mpfb2AssetCache.morph_signature(morph_weights)
	var sig := (
		"%s|%d|%s"
		% [
			String(chair_metrics.get("chair_id", "")),
			roundi(float(chair_metrics.get("seat_half_width", 0.221)) * 1000.0),
			msig,
		]
	)
	if sig == _live_seated_sig:
		return
	_live_seated_sig = sig
	var changed_any := false
	for slot_v in _equipped_slots.keys():
		var slot_s := String(slot_v)
		var entry := _equipped_slots[slot_v] as Dictionary
		var gid := String(entry.get("id", ""))
		var manifest := entry.get("manifest", {}) as Dictionary
		if (
			bool(manifest.get("mask_only", false))
			or not Mpfb2SeatedGarmentFitter.needs_containment(gid, slot_s, manifest)
		):
			continue
		var g_glb := String(manifest.get("glb_path", "")).strip_edges()
		if g_glb.is_empty():
			continue
		var base_ov: Array[Mesh] = (
			_live_seated_base_meshes.get(slot_s, [] as Array[Mesh]) as Array[Mesh]
		)
		var extra_sig := String(_live_seated_extra_sigs.get(slot_s, ""))
		var next_meshes := (
			Mpfb2AssetCache
			. get_or_build_live_seated_garment_meshes(
				{
					"glb_path": g_glb,
					"id": gid,
					"slot": slot_s,
					"manifest": manifest,
					"extra_sig": extra_sig,
				},
				base_ov,
				skeleton,
				chair_metrics,
				sliders,
				morph_weights,
				_live_tuck_weights
			)
		)
		var live_mis: Array = entry.get("meshes", []) as Array
		for i in mini(live_mis.size(), next_meshes.size()):
			var mi := live_mis[i] as MeshInstance3D
			var nm := next_meshes[i]
			if mi == null or not is_instance_valid(mi) or nm == null or mi.mesh == nm:
				continue
			var saved_mats: Array[Material] = []
			if mi.mesh != null:
				for s in mi.mesh.get_surface_count():
					saved_mats.append(mi.get_surface_override_material(s))
			mi.mesh = nm
			for s in mini(saved_mats.size(), nm.get_surface_count()):
				if saved_mats[s] != null:
					mi.set_surface_override_material(s, saved_mats[s])
			if morph_controller != null:
				morph_controller._apply_all_blend_shapes_to_mesh(mi)
			changed_any = true
	if changed_any:
		_update_layer_tuck_blend_shapes()


## Applies `recipe` for finalized board tokens and thumbnails: bakes static morphs and
## layer-tuck deltas directly into 0-blendshape ArrayMeshes (cached per morph/garment key),
## strips UV-masked hidden BaseBody triangles, merges opaque garments & hair cards per shader
## family (`<= 3` visible surfaces), builds cached vertex-compacted tabletop `LOD1` meshes and
## a shared low-poly smooth-normal shadow/ghost proxy, and updates Skeleton3D rest poses & Skins.
func apply_recipe_baked(
	recipe: CharacterRecipe,
	catalog: GarmentCatalog = null,
	strip_hidden_body_tris: bool = true,
	disable_cutout_when_stripped: bool = false,
	merge_surfaces: bool = true
) -> Error:
	if recipe == null:
		return ERR_INVALID_PARAMETER
	if skeleton == null:
		var err := load_base_character(
			DEFAULT_BASE_BODY_PATH, DEFAULT_MORPH_MANIFEST_PATH, DEFAULT_RIG_DELTAS_PATH, false
		)
		if err != OK:
			return err

	set_skin_color(recipe.skin_color)
	set_eye_color(recipe.eye_color)
	set_eyebrow_color(recipe.eyebrow_color)
	set_face_style(CharacterCreatorRecipe.face_style_index(recipe.face_style))
	set_face_mark(CharacterCreatorRecipe.face_mark_index(recipe.face_mark), recipe.face_mark_color)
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
				if mask_path.is_empty() and Mpfb2LimbCuller.is_prosthetic_slot(slot_s):
					mask_path = Mpfb2LimbCuller.mask_path_for_slot(slot_s)
				if mask_mode != "none" and not mask_path.is_empty():
					mask_compositor.set_mask_from_path(gid, mask_path)

	if mask_compositor != null:
		mask_compositor.end_batch()
		body_material = mask_compositor.get_bound_material()

	# Bake BaseBody to 0 blendshapes and strip UV-masked hidden triangles directly on CPU arrays
	# (0 intermediate GPU ArrayMesh uploads or readbacks; reuses the single unstripped array if
	# shadow/ghost proxy also misses).
	var mask_combo := mask_compositor.get_mask_combo_key() if mask_compositor != null else ""
	var mask_img: Image = mask_compositor.composite_image if mask_compositor != null else null
	var baked_body: ArrayMesh = null
	var ephemeral_unstripped_body_arrays: Array = []
	if body_mesh != null and _base_body_template_mesh != null:
		baked_body = Mpfb2AssetCache.get_cached_body_mesh(
			_base_glb_path, morph_sig, mask_combo, strip_hidden_body_tris and mask_img != null
		)
		if baked_body == null:
			ephemeral_unstripped_body_arrays = Mpfb2AssetCache.bake_surface_arrays_cpu(
				"b|%s|0|0" % _base_glb_path, _base_body_template_mesh, 0, resolved_morphs
			)
			baked_body = Mpfb2AssetCache.strip_and_cache_body_from_arrays(
				_base_glb_path,
				_base_body_template_mesh,
				ephemeral_unstripped_body_arrays,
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
	var use_merged := merge_surfaces and shading_mode == CharacterRecipe.SHADING_TTSIM_PAINTED
	_baked_garment_specs.clear()
	_baked_resolved_morphs = resolved_morphs.duplicate()
	_baked_tuck_weights = tuck_weights.duplicate()
	_baked_morph_sig = morph_sig
	var tuck_parts := PackedStringArray()
	for tk in tuck_weights.keys():
		if absf(float(tuck_weights[tk])) > 0.0005:
			tuck_parts.append("%s=%.1f" % [String(tk), float(tuck_weights[tk])])
	tuck_parts.sort()
	_baked_tuck_sig = ";".join(tuck_parts)
	var g_parts := PackedStringArray()

	var unmerged_hood_front := false
	var unmerged_hood_frame: Dictionary = {}
	if not use_merged:
		for slot_s in ordered_slots:
			var hm: Dictionary = manifests_by_slot[slot_s]
			if Mpfb2HoodHairClipper.is_hood_front_manifest(hm):
				unmerged_hood_front = true
				var hglb := str(hm.get("glb_path", "")).strip_edges()
				var htpl := Mpfb2AssetCache.get_garment_template(hglb, true)
				if not htpl.is_empty():
					var hverts := PackedVector3Array()
					for he_v in htpl["meshes"]:
						var hmsh := (he_v as Dictionary).get("mesh") as Mesh
						if hmsh != null:
							var hb := Mpfb2AssetCache.bake_mesh_ephemeral(
								hmsh, resolved_morphs, tuck_weights
							)
							for hs in hb.get_surface_count():
								var ha := hb.surface_get_arrays(hs)
								if ha.size() > Mesh.ARRAY_VERTEX:
									hverts.append_array(ha[Mesh.ARRAY_VERTEX] as PackedVector3Array)
					unmerged_hood_frame = Mpfb2HoodHairClipper.compute_hood_frame_from_verts(hverts)
				break

	var replaced_info := Mpfb2LimbCuller.collect_replaced_bones_from_manifests(manifests_by_slot)
	_baked_replaced_sig = String(replaced_info.get("signature", ""))
	var unmerged_bone_map := (
		Mpfb2MeshOptimizer.skeleton_bone_map(skeleton)
		if (not use_merged and not _baked_replaced_sig.is_empty())
		else {}
	)
	var unmerged_sole_slot := (
		Mpfb2LimbCuller.unilateral_leg_prosthetic_slot(manifests_by_slot)
		if (not use_merged and manifests_by_slot.has("feet"))
		else ""
	)
	var unmerged_sole_match: Dictionary = (
		_compute_unilateral_sole_match_from_manifests(
			manifests_by_slot["feet"] as Dictionary,
			manifests_by_slot[unmerged_sole_slot] as Dictionary,
			unmerged_sole_slot,
			resolved_morphs
		)
		if not unmerged_sole_slot.is_empty()
		else {}
	)

	var unmerged_chair_ctx: Dictionary = {}
	var unmerged_seated_bmap: Dictionary = {}
	if not use_merged and recipe.equipped_props.has(Mpfb2PropAttacher.MOBILITY_CHAIR_SLOT):
		var u_cid := (
			String(recipe.equipped_props.get(Mpfb2PropAttacher.MOBILITY_CHAIR_SLOT, ""))
			. strip_edges()
		)
		if not u_cid.is_empty():
			set_morphs(recipe.morph_weights, true)
			var u_pcat := Mpfb2PropAttacher.shared_catalog()
			var u_cman := u_pcat.get_prop(u_cid) if u_pcat.has_prop(u_cid) else {}
			var u_metrics := Mpfb2PropAttacher.compute_wheelchair_metrics(
				u_cman, recipe.sliders, skeleton
			)
			unmerged_chair_ctx = Mpfb2SeatedGarmentFitter.build_seated_context(
				skeleton, u_metrics, recipe.sliders
			)
			unmerged_seated_bmap = Mpfb2MeshOptimizer.skeleton_bone_map(skeleton)

	for slot_s in ordered_slots:
		var manifest: Dictionary = manifests_by_slot[slot_s]
		var gid := str(manifest.get("id", "")).strip_edges()
		g_parts.append("%s=%s" % [slot_s, gid])
		var glb_path := str(manifest.get("glb_path", "")).strip_edges()
		if use_merged:
			(
				_baked_garment_specs
				. append(
					{
						"id": gid,
						"slot": slot_s,
						"glb_path": glb_path,
						"manifest": manifest.duplicate(true),
						"mat_tints":
						(
							(_garment_material_tints[gid] as Dictionary).duplicate()
							if _garment_material_tints.has(gid)
							else {}
						),
						"garment_tint": _garment_tints.get(gid, null),
					}
				)
			)
		else:
			var baked_meshes: Array[Mesh] = []
			if not bool(manifest.get("mask_only", false)):
				var tpl := Mpfb2AssetCache.get_garment_template(glb_path, true)
				var eff_replaced := (
					Mpfb2LimbCuller.filter_replaced_info_for_garment(
						slot_s, manifest, replaced_info
					)
					if (
						not _baked_replaced_sig.is_empty()
						and Mpfb2LimbCuller.is_cullable_garment(slot_s, manifest)
					)
					else {}
				)
				var cull_this := not String(eff_replaced.get("signature", "")).is_empty()
				var unmerged_drop := (
					float(unmerged_sole_match.get("drop_y", 0.0))
					if slot_s == unmerged_sole_slot
					else 0.0
				)
				if not tpl.is_empty():
					var tpl_entries: Array = tpl["meshes"]
					for i in tpl_entries.size():
						var entry := tpl_entries[i] as Dictionary
						var src_mesh: Mesh = entry["mesh"] as Mesh
						var baked := Mpfb2AssetCache.get_or_bake_garment_mesh(
							glb_path, i, src_mesh, resolved_morphs, morph_sig, tuck_weights
						)
						if unmerged_hood_front and slot_s == "hair":
							baked = Mpfb2HoodHairClipper.clip_live_mesh(baked, unmerged_hood_frame)
						elif unmerged_drop < -Mpfb2LimbCuller.FOOTWEAR_SOLE_MATCH_MIN_DROP_M:
							baked = Mpfb2LimbCuller.extend_live_prosthetic_leg_mesh_for_sole_drop(
								baked,
								unmerged_drop,
								float(unmerged_sole_match.get("knee_y", 0.0)),
								float(unmerged_sole_match.get("ankle_y", 0.0))
							)
						elif cull_this:
							baked = Mpfb2LimbCuller.cull_garment_mesh_for_replaced_bones(
								baked,
								entry.get("skin_binds", []) as Array,
								unmerged_bone_map,
								eff_replaced
							)
						if not unmerged_chair_ctx.is_empty():
							var u_mode := Mpfb2SeatedGarmentFitter.classify_garment(
								gid, slot_s, manifest
							)
							if u_mode != Mpfb2SeatedGarmentFitter.MODE_NONE:
								baked = Mpfb2SeatedGarmentFitter.build_live_seated_mesh(
									baked,
									entry.get("skin_binds", []) as Array,
									unmerged_seated_bmap,
									unmerged_chair_ctx,
									u_mode,
									Mpfb2SeatedGarmentFitter.is_flowing_skirt_garment(gid, manifest)
								)
						baked_meshes.append(baked)
			var eq_err := equip_garment(manifest, baked_meshes, true, false)
			if eq_err != OK:
				return eq_err

	_baked_garment_sig = ";".join(g_parts)
	_baked_props = recipe.equipped_props.duplicate(true)
	_baked_prop_tints = recipe.prop_material_tints.duplicate(true)
	_baked_sliders = recipe.sliders.duplicate(true)
	_baked_garment_slots = recipe.equipped_garments.duplicate(true)
	_baked_prop_sig = Mpfb2PropAttacher.prop_signature(
		_baked_props, _baked_sliders, _baked_garment_slots
	)
	_lod_level = 0
	_lod0_meshes.clear()
	_lod1_meshes.clear()
	_lod1_specs.clear()

	if use_merged:
		# Update skeleton rest poses & canonical body Skin before building bone-radial proxy & props.
		set_morphs(recipe.morph_weights, true)
		_install_merged_and_proxy_meshes(
			baked_body, ephemeral_unstripped_body_arrays, resolved_morphs, morph_sig, mask_combo
		)
		_surfaces_merged = true
	else:
		_surfaces_merged = false
		set_morphs(recipe.morph_weights, true)
		if not _baked_props.is_empty():
			Mpfb2PropAttacher.attach_live_props(
				self,
				_baked_props,
				_baked_prop_tints,
				_baked_sliders,
				_baked_garment_slots,
				shading_mode
			)

	_meshes_baked = true
	return OK


func is_baked() -> bool:
	return _meshes_baked


func is_surfaces_merged() -> bool:
	return _surfaces_merged


## Current tabletop mesh LOD level (`0` = full LOD0, `1` = vertex-compacted tabletop LOD1).
func get_tabletop_lod() -> int:
	return _lod_level


## Switches baked board-token meshes between cached `LOD0` (0) and tabletop `LOD1` (1),
## building unseen `LOD1` meshes asynchronously on `WorkerThreadPool` while keeping `LOD0`
## seamlessly rendered until ready (zero main-thread frame hitch).
func set_tabletop_lod(level: int) -> void:
	var clamped := clampi(level, 0, 1)
	if clamped == _lod_level or not _surfaces_merged:
		return
	_lod_level = clamped
	for mi_v in _lod0_meshes.keys():
		if not (is_instance_valid(mi_v) and mi_v is MeshInstance3D):
			continue
		var mi := mi_v as MeshInstance3D
		var target_mesh: ArrayMesh = (
			_request_lod1_for(mi) if clamped == 1 else (_lod0_meshes[mi_v] as ArrayMesh)
		)
		if target_mesh != null and mi.mesh != target_mesh:
			var mat0 := mi.get_surface_override_material(0)
			mi.mesh = target_mesh
			if mat0 != null:
				mi.set_surface_override_material(0, mat0)


func _request_lod1_for(mi: MeshInstance3D) -> ArrayMesh:
	if _lod1_meshes.has(mi):
		return _lod1_meshes[mi] as ArrayMesh
	var lod0 := _lod0_meshes.get(mi) as ArrayMesh
	if lod0 == null or not _lod1_specs.has(mi):
		return lod0
	var spec := _lod1_specs[mi] as Dictionary
	var lod_key := String(spec["key"])
	var waiter := _deliver_async_lod1.bind(weakref(self), weakref(mi), lod0)
	var ready := Mpfb2AssetCache.request_lod1_mesh_async(
		lod_key, lod0, int(spec["target"]), bool(spec["preserve_uv2_face"]), waiter
	)
	if ready != null:
		_lod1_meshes[mi] = ready
		return ready
	return lod0


static func _deliver_async_lod1(
	built: ArrayMesh, asm_ref: WeakRef, mi_ref: WeakRef, expected_lod0: ArrayMesh
) -> void:
	var a_obj: Variant = asm_ref.get_ref() if asm_ref != null else null
	var m_obj: Variant = mi_ref.get_ref() if mi_ref != null else null
	if (
		a_obj is CharacterAssembler
		and is_instance_valid(a_obj)
		and m_obj is MeshInstance3D
		and is_instance_valid(m_obj)
	):
		(a_obj as CharacterAssembler)._on_async_lod1_ready(
			m_obj as MeshInstance3D, expected_lod0, built
		)


func _on_async_lod1_ready(mi: MeshInstance3D, expected_lod0: ArrayMesh, built: ArrayMesh) -> void:
	if built == null or not _surfaces_merged:
		return
	if _lod0_meshes.get(mi) != expected_lod0:
		return
	_lod1_meshes[mi] = built
	if _lod_level == 1 and mi.mesh != built:
		var mat0 := mi.get_surface_override_material(0)
		mi.mesh = built
		if mat0 != null:
			mi.set_surface_override_material(0, mat0)


## Refreshes baked vertex-color tints on merged garment, prop & hair meshes without rebaking
## BaseBody or the shadow/ghost proxy mesh.
func refresh_merged_tints(
	mat_tints: Dictionary, garment_tints: Dictionary = {}, prop_tints: Dictionary = {}
) -> void:
	if not _surfaces_merged or (_baked_garment_specs.is_empty() and _baked_props.is_empty()):
		return
	if _baked_props.has(Mpfb2PropAttacher.MOBILITY_CHAIR_SLOT):
		Mpfb2PropAttacher.ensure_wheelchair_rig(
			skeleton, body_mesh.skin if body_mesh != null else null, _baked_props, _baked_sliders
		)
	_garment_material_tints.clear()
	for gid in mat_tints.keys():
		var sub_v: Variant = mat_tints[gid]
		if sub_v is Dictionary:
			_garment_material_tints[str(gid)] = (sub_v as Dictionary).duplicate()
	_garment_tints = garment_tints.duplicate()
	if not prop_tints.is_empty():
		_baked_prop_tints = prop_tints.duplicate(true)
	for spec in _baked_garment_specs:
		var gid := String(spec["id"])
		spec["mat_tints"] = (
			(_garment_material_tints[gid] as Dictionary).duplicate()
			if _garment_material_tints.has(gid)
			else {}
		)
		spec["garment_tint"] = _garment_tints.get(gid, null)

	var bone_map := Mpfb2MeshOptimizer.skeleton_bone_map(skeleton)
	var merge_key := _merged_color_cache_key()
	var merged := Mpfb2AssetCache.get_cached_merged_garments(merge_key)
	if merged.is_empty():
		var ephemeral_items := _build_ephemeral_garment_items(
			_baked_resolved_morphs, _baked_tuck_weights
		)
		var prop_items := Mpfb2PropAttacher.build_baked_prop_items(
			skeleton, _baked_props, _baked_prop_tints, _baked_sliders, _baked_garment_slots
		)
		merged = Mpfb2AssetCache.get_or_build_merged_garments(
			merge_key, ephemeral_items, bone_map, prop_items, skeleton, _baked_sliders
		)
	var garments_mesh := merged.get("garments_mesh") as ArrayMesh
	var hair_mesh := merged.get("hair_mesh") as ArrayMesh

	if (
		_merged_garments_mesh != null
		and is_instance_valid(_merged_garments_mesh)
		and garments_mesh != null
	):
		_lod0_meshes[_merged_garments_mesh] = garments_mesh
		_lod1_meshes.erase(_merged_garments_mesh)
		var g_tris := _mesh_tri_count(garments_mesh)
		_lod1_specs[_merged_garments_mesh] = {
			"key": "lod1|g|%s" % merge_key,
			"target": Mpfb2MeshOptimizer.lod1_garment_target(g_tris),
			"preserve_uv2_face": false,
		}
		var target_g := (
			_request_lod1_for(_merged_garments_mesh) if _lod_level == 1 else garments_mesh
		)
		var mat0 := _merged_garments_mesh.get_surface_override_material(0)
		_merged_garments_mesh.mesh = target_g
		if mat0 != null:
			_merged_garments_mesh.set_surface_override_material(0, mat0)

	if _merged_hair_mesh != null and is_instance_valid(_merged_hair_mesh) and hair_mesh != null:
		_lod0_meshes[_merged_hair_mesh] = hair_mesh
		_lod1_meshes.erase(_merged_hair_mesh)
		var h_tris := _mesh_tri_count(hair_mesh)
		_lod1_specs[_merged_hair_mesh] = {
			"key": "lod1|h|%s" % merge_key,
			"target": Mpfb2MeshOptimizer.lod1_hair_target(h_tris),
			"preserve_uv2_face": false,
		}
		var target_h := _request_lod1_for(_merged_hair_mesh) if _lod_level == 1 else hair_mesh
		var hmat0 := _merged_hair_mesh.get_surface_override_material(0)
		_merged_hair_mesh.mesh = target_h
		if hmat0 != null:
			_merged_hair_mesh.set_surface_override_material(0, hmat0)


func _build_ephemeral_garment_items(
	resolved_morphs: Dictionary, tuck_weights: Dictionary
) -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	for spec in _baked_garment_specs:
		var glb_path := String(spec["glb_path"])
		var manifest := spec["manifest"] as Dictionary
		var tpl := (
			{}
			if (glb_path.is_empty() or bool(manifest.get("mask_only", false)))
			else Mpfb2AssetCache.get_garment_template(glb_path, false)
		)
		var baked_surfaces: Array = []
		var tpl_entries: Array = []
		if not tpl.is_empty():
			tpl_entries = tpl["meshes"]
			for i in tpl_entries.size():
				var entry := tpl_entries[i] as Dictionary
				var src_mesh: Mesh = entry.get("mesh") as Mesh
				var surf_count := int(
					entry.get(
						"surface_count", src_mesh.get_surface_count() if src_mesh != null else 0
					)
				)
				var surf_list: Array = []
				for s in surf_count:
					var skey := "g|%s|%d|%d" % [glb_path, i, s]
					surf_list.append(
						Mpfb2AssetCache.bake_surface_arrays_cpu(
							skey, src_mesh, s, resolved_morphs, tuck_weights
						)
					)
				baked_surfaces.append(surf_list)
		(
			items
			. append(
				{
					"id": spec["id"],
					"slot": spec["slot"],
					"glb_path": glb_path,
					"manifest": spec["manifest"],
					"baked_surfaces": baked_surfaces,
					"tpl_entries": tpl_entries,
					"mat_tints": spec["mat_tints"],
					"garment_tint": spec["garment_tint"],
				}
			)
		)
	return items


static func _compute_unilateral_sole_match_from_manifests(
	feet_manifest: Dictionary,
	pros_manifest: Dictionary,
	pros_slot: String,
	resolved_morphs: Dictionary
) -> Dictionary:
	var feet_glb := String(feet_manifest.get("glb_path", "")).strip_edges()
	var pros_glb := String(pros_manifest.get("glb_path", "")).strip_edges()
	if feet_glb.is_empty() or pros_glb.is_empty():
		return {}
	var feet_tpl := Mpfb2AssetCache.get_garment_template(feet_glb, false)
	var pros_tpl := Mpfb2AssetCache.get_garment_template(pros_glb, false)
	if feet_tpl.is_empty() or pros_tpl.is_empty():
		return {}
	var feet_entry := (feet_tpl["meshes"] as Array)[0] as Dictionary
	var pros_entry := (pros_tpl["meshes"] as Array)[0] as Dictionary
	var feet_mesh := feet_entry.get("mesh") as Mesh
	var pros_mesh := pros_entry.get("mesh") as Mesh
	var feet_sc := int(
		feet_entry.get("surface_count", feet_mesh.get_surface_count() if feet_mesh != null else 0)
	)
	var pros_sc := int(
		pros_entry.get("surface_count", pros_mesh.get_surface_count() if pros_mesh != null else 0)
	)
	var feet_surfs: Array = []
	for s in feet_sc:
		feet_surfs.append(
			Mpfb2AssetCache.bake_surface_arrays_cpu(
				"g|%s|0|%d" % [feet_glb, s], feet_mesh, s, resolved_morphs
			)
		)
	var pros_surfs: Array = []
	for s in pros_sc:
		pros_surfs.append(
			Mpfb2AssetCache.bake_surface_arrays_cpu(
				"g|%s|0|%d" % [pros_glb, s], pros_mesh, s, resolved_morphs
			)
		)
	var pros_side := "l" if pros_slot == "prosthetic_leg_l" else "r"
	var organic_side := "r" if pros_side == "l" else "l"
	var feet_profile := Mpfb2LimbCuller.measure_footwear_sole_profile(
		feet_surfs, feet_entry.get("skin_binds", []) as Array, organic_side
	)
	return Mpfb2LimbCuller.compute_prosthetic_sole_match(
		feet_profile, pros_surfs, pros_entry.get("skin_binds", []) as Array, pros_side
	)


func _install_merged_and_proxy_meshes(
	baked_body: ArrayMesh,
	ephemeral_unstripped_body_arrays: Array,
	resolved_morphs: Dictionary,
	morph_sig: String,
	mask_combo: String
) -> void:
	var shared_skin: Skin = body_mesh.skin if body_mesh != null else null
	var chair_metrics: Dictionary = {}
	if _baked_props.has(Mpfb2PropAttacher.MOBILITY_CHAIR_SLOT):
		chair_metrics = Mpfb2PropAttacher.ensure_wheelchair_rig(
			skeleton, shared_skin, _baked_props, _baked_sliders
		)
	var bone_map := Mpfb2MeshOptimizer.skeleton_bone_map(skeleton)
	var merge_key := _merged_color_cache_key()
	var proxy_key := (
		"px|%s|%s|%s|%s" % [_base_glb_path, morph_sig, _baked_garment_sig, _baked_tuck_sig]
	)
	if not _baked_replaced_sig.is_empty():
		proxy_key += "|rb:%s" % _baked_replaced_sig
	if not _baked_prop_sig.is_empty():
		proxy_key += "|p:%s" % _baked_prop_sig

	var merged := Mpfb2AssetCache.get_cached_merged_garments(merge_key)
	var proxy_mesh := Mpfb2AssetCache.get_cached_shadow_ghost_proxy(proxy_key)
	var ephemeral_items: Array[Dictionary] = []
	var prop_items: Array[Dictionary] = []
	if merged.is_empty() or proxy_mesh == null:
		ephemeral_items = _build_ephemeral_garment_items(resolved_morphs, _baked_tuck_weights)
		if not _baked_props.is_empty():
			prop_items = Mpfb2PropAttacher.build_baked_prop_items(
				skeleton, _baked_props, _baked_prop_tints, _baked_sliders, _baked_garment_slots
			)
		if not chair_metrics.is_empty():
			Mpfb2SeatedGarmentFitter.fit_baked_garment_items(
				ephemeral_items, bone_map, skeleton, chair_metrics, _baked_sliders
			)
	if merged.is_empty():
		merged = Mpfb2AssetCache.get_or_build_merged_garments(
			merge_key, ephemeral_items, bone_map, prop_items, skeleton, _baked_sliders
		)

	var garments_mesh := merged.get("garments_mesh") as ArrayMesh
	var hair_mesh := merged.get("hair_mesh") as ArrayMesh
	var garment_slots: Array = merged.get("garment_slots", [])
	var hair_slots: Array = merged.get("hair_slots", [])

	if body_mesh != null and baked_body != null:
		_lod0_meshes[body_mesh] = baked_body
		_lod1_specs[body_mesh] = {
			"key": "lod1|b|%s|%s|%s" % [_base_glb_path, morph_sig, mask_combo],
			"target": Mpfb2MeshOptimizer.LOD1_BODY_NONFACE_TARGET_TRIS,
			"preserve_uv2_face": true,
		}
		body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi):
			facial_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if garments_mesh != null:
		var gmi := MeshInstance3D.new()
		gmi.name = "MergedGarments"
		gmi.mesh = garments_mesh
		gmi.skin = shared_skin
		gmi.extra_cull_margin = 1.5
		gmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var gmat := Mpfb2AssetCache.get_shared_merged_garment_material()
		gmi.set_surface_override_material(0, gmat)
		gmi.set_instance_shader_parameter(&"tint_0", Color.WHITE)
		skeleton.add_child(gmi)
		gmi.skeleton = NodePath("..")
		gmi.transform = Transform3D.IDENTITY
		_merged_garments_mesh = gmi
		_lod0_meshes[gmi] = garments_mesh
		var g_tris := _mesh_tri_count(garments_mesh)
		_lod1_specs[gmi] = {
			"key": "lod1|g|%s" % merge_key,
			"target": Mpfb2MeshOptimizer.lod1_garment_target(g_tris),
			"preserve_uv2_face": false,
		}

	if hair_mesh != null:
		var hmi := MeshInstance3D.new()
		hmi.name = "MergedHairCards"
		hmi.mesh = hair_mesh
		hmi.skin = shared_skin
		hmi.extra_cull_margin = 1.5
		hmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var hmat := Mpfb2AssetCache.get_shared_merged_hair_material()
		hmi.set_surface_override_material(0, hmat)
		hmi.set_instance_shader_parameter(&"tint_0", Color.WHITE)
		skeleton.add_child(hmi)
		hmi.skeleton = NodePath("..")
		hmi.transform = Transform3D.IDENTITY
		_merged_hair_mesh = hmi
		_lod0_meshes[hmi] = hair_mesh
		var h_tris := _mesh_tri_count(hair_mesh)
		_lod1_specs[hmi] = {
			"key": "lod1|h|%s" % merge_key,
			"target": Mpfb2MeshOptimizer.lod1_hair_target(h_tris),
			"preserve_uv2_face": false,
		}

	for spec in _baked_garment_specs:
		var slot_s := String(spec["slot"])
		var slot_meshes: Array[MeshInstance3D] = []
		if garment_slots.has(slot_s) and _merged_garments_mesh != null:
			slot_meshes.append(_merged_garments_mesh)
		if hair_slots.has(slot_s) and _merged_hair_mesh != null:
			slot_meshes.append(_merged_hair_mesh)
		_equipped_slots[slot_s] = {
			"id": String(spec["id"]),
			"manifest": (spec["manifest"] as Dictionary).duplicate(true),
			"meshes": slot_meshes,
		}

	# Build & attach shared ~1.5K-2.4K-tri smooth-normal skinned Shadow + Ghost proxy meshes.
	if proxy_mesh == null:
		proxy_mesh = Mpfb2AssetCache.get_or_build_shadow_ghost_proxy(
			proxy_key,
			_base_glb_path,
			_base_body_template_mesh,
			resolved_morphs,
			morph_sig,
			ephemeral_items,
			bone_map,
			skeleton,
			ephemeral_unstripped_body_arrays,
			prop_items
		)
	if proxy_mesh != null and proxy_mesh.get_surface_count() > 0:
		var sp := MeshInstance3D.new()
		sp.name = "ShadowProxy"
		sp.mesh = proxy_mesh
		sp.skin = shared_skin
		sp.extra_cull_margin = 1.5
		sp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		sp.material_override = Mpfb2AssetCache.get_shared_shadow_proxy_material()
		skeleton.add_child(sp)
		sp.skeleton = NodePath("..")
		sp.transform = Transform3D.IDENTITY
		shadow_proxy_mesh = sp

		var gp := MeshInstance3D.new()
		gp.name = "GhostProxy"
		gp.mesh = proxy_mesh
		gp.skin = shared_skin
		gp.extra_cull_margin = 1.5
		gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		gp.visible = false
		skeleton.add_child(gp)
		gp.skeleton = NodePath("..")
		gp.transform = Transform3D.IDENTITY
		ghost_proxy_mesh = gp


func _merged_color_cache_key() -> String:
	var cparts := PackedStringArray()
	for spec in _baked_garment_specs:
		var gid := String(spec["id"])
		var mt: Dictionary = spec.get("mat_tints", {})
		var keys: Array = mt.keys()
		keys.sort()
		var sub := PackedStringArray()
		for k in keys:
			sub.append("%s=%s" % [String(k), (mt[k] as Color).to_html(false)])
		var ft: Variant = spec.get("garment_tint", null)
		if ft is Color:
			sub.append("*=%s" % (ft as Color).to_html(false))
		cparts.append("%s:%s" % [gid, ",".join(sub)])
	var base_key := (
		"%s|%s|%s|%s" % [_baked_morph_sig, _baked_garment_sig, _baked_tuck_sig, ";".join(cparts)]
	)
	if not _baked_replaced_sig.is_empty():
		base_key += "|rb:%s" % _baked_replaced_sig
	if not _baked_prop_sig.is_empty():
		var pt_sig := Mpfb2PropAttacher.prop_tint_signature(_baked_props, _baked_prop_tints)
		base_key += "|p:%s|%s" % [_baked_prop_sig, pt_sig]
	return base_key


static func _mesh_tri_count(mesh: ArrayMesh) -> int:
	if mesh == null or mesh.get_surface_count() == 0:
		return 0
	var idx_len := mesh.surface_get_array_index_len(0)
	if idx_len > 0:
		return idx_len / 3
	var arr := mesh.surface_get_arrays(0)
	if arr.is_empty():
		return 0
	var idx: Variant = arr[Mesh.ARRAY_INDEX]
	if idx is PackedInt32Array:
		return (idx as PackedInt32Array).size() / 3
	return 0


func _clear_merged_and_proxy_meshes() -> void:
	for mi in [_merged_garments_mesh, _merged_hair_mesh, shadow_proxy_mesh, ghost_proxy_mesh]:
		if mi != null and is_instance_valid(mi):
			_clear_mesh_overrides(mi)
			if mi.get_parent() != null:
				mi.get_parent().remove_child(mi)
			mi.free()
	_merged_garments_mesh = null
	_merged_hair_mesh = null
	shadow_proxy_mesh = null
	ghost_proxy_mesh = null
	_surfaces_merged = false
	_lod_level = 0
	_lod0_meshes.clear()
	_lod1_meshes.clear()
	_lod1_specs.clear()
	_baked_garment_specs.clear()
	_baked_resolved_morphs.clear()
	_baked_tuck_weights.clear()
	_baked_props.clear()
	_baked_prop_tints.clear()
	_baked_sliders.clear()
	_baked_garment_slots.clear()
	_baked_replaced_sig = ""
	_baked_prop_sig = ""


func _ensure_live_base_meshes() -> void:
	if _base_body_template_mesh != null and _base_body_template_mesh.get_blend_shape_count() > 0:
		return
	var live_tpl := Mpfb2AssetCache.get_base_template(_base_glb_path, true)
	if live_tpl.is_empty():
		return
	for entry_v in live_tpl["meshes"]:
		var entry := entry_v as Dictionary
		var m := entry["mesh"] as Mesh
		if bool(entry["is_body"]) and body_mesh != null and m != null:
			_base_body_template_mesh = m
			body_mesh.mesh = m
			if body_material != null:
				body_mesh.set_surface_override_material(0, body_material)
		else:
			var mname := String(entry["name"])
			if m != null:
				_base_submesh_templates[mname] = m
				for facial_mi in _base_submeshes:
					if (
						facial_mi != null
						and is_instance_valid(facial_mi)
						and facial_mi.name == mname
					):
						facial_mi.mesh = m


func _restore_live_base_meshes() -> void:
	_clear_merged_and_proxy_meshes()
	_ensure_live_base_meshes()
	if body_mesh != null and _base_body_template_mesh != null:
		body_mesh.mesh = _base_body_template_mesh
		body_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if body_material != null:
			body_mesh.set_surface_override_material(0, body_material)
	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi):
			var tmpl: Mesh = _base_submesh_templates.get(facial_mi.name, null) as Mesh
			if tmpl != null:
				facial_mi.mesh = tmpl
			facial_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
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
			if is_instance_valid(mi) and mi is MeshInstance3D:
				out.append(mi as MeshInstance3D)
	return out


func get_all_character_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if body_mesh != null and is_instance_valid(body_mesh):
		out.append(body_mesh)
	for facial_mi in _base_submeshes:
		if facial_mi != null and is_instance_valid(facial_mi):
			out.append(facial_mi)
	if _surfaces_merged:
		if _merged_garments_mesh != null and is_instance_valid(_merged_garments_mesh):
			out.append(_merged_garments_mesh)
		if _merged_hair_mesh != null and is_instance_valid(_merged_hair_mesh):
			out.append(_merged_hair_mesh)
		return out
	var slots: Array = _equipped_slots.keys()
	slots.sort()
	for slot in slots:
		for mi in get_equipped_meshes(str(slot)):
			if not out.has(mi):
				out.append(mi)
	for pmi in Mpfb2PropAttacher.get_live_prop_meshes(self):
		if not out.has(pmi):
			out.append(pmi)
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
		if not is_instance_valid(mi_v) or not (mi_v is MeshInstance3D):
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
	for mi in [_merged_garments_mesh, _merged_hair_mesh, shadow_proxy_mesh, ghost_proxy_mesh]:
		if mi != null and is_instance_valid(mi):
			_clear_mesh_overrides(mi)
	for slot_key in _equipped_slots.keys():
		var entry: Dictionary = _equipped_slots[slot_key]
		for mi_v in entry.get("meshes", []):
			if is_instance_valid(mi_v) and mi_v is MeshInstance3D:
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
