extends Node3D

## Live animated MPFB2 miniature view for BoardToken (loaded lazily by path from
## AvatarTokenFactory and AvatarThumbnails so addons/character_creator/ stays out of
## the startup script graph).
##
## Hosts a CharacterAssembler with locked tabletop miniature proportions, wardrobe
## garments, semantic/explicit painterly tints, LivingIdleController, battlewait01
## stance aliasing for BoardTokenAnimationTree, optional sculpted beveled round base
## disc (1.02 m bottom / 0.94 m top dia x 0.060 m tall raising feet +0.060 m), and GM-hidden fade.

const NODE_NAME := "Mpfb2View"
const BASE_MESH_NAME := "MiniatureBase"
const HIDDEN_FADE := 0.5
const HIDDEN_TRANSPARENCY := 0.6
const FOOTPRINT_RADIUS_M := 0.51
const BASE_RADIUS_BOTTOM_M := 0.51
const BASE_SHOULDER_RADIUS_M := 0.495
const BASE_RADIUS_TOP_M := 0.47
const BASE_SHOULDER_Y_M := 0.018
const BASE_HEIGHT_M := 0.060
const BASE_SEGMENTS := 32
const DEFAULT_CROWN_HEADROOM_M := 0.22
const WIZARD_HAT_HEADROOM_M := 0.24
const MIN_FIGURE_HEIGHT_M := 0.90

static var _catalog: GarmentCatalog = null
static var _base_mesh: ArrayMesh = null
static var _base_materials: Dictionary = {}

var assembler: CharacterAssembler = null
var base_mesh_instance: MeshInstance3D = null
var recipe: Dictionary = {}
var is_hidden := false

var _living_idle_enabled := true
var _equipped_garments: Dictionary = {}
var _animation_tree: Node = null
var _ambient_override := Vector4.ZERO


func _init() -> void:
	name = NODE_NAME


func _notification(what: int) -> void:
	if (
		what == NOTIFICATION_ENTER_TREE
		and _animation_tree == null
		and not recipe.is_empty()
		and assembler != null
		and is_instance_valid(assembler)
	):
		_apply_stance(String(recipe.get("stance", CharacterCreatorRecipe.DEFAULT_STANCE)))


## Shared GarmentCatalog loaded once on first MPFB2 character spawn.
static func garment_catalog() -> GarmentCatalog:
	if _catalog == null:
		_catalog = GarmentCatalog.new()
		_catalog.load_catalog()
	return _catalog


## Builds or updates the live MPFB2 miniature from `new_recipe`.
## Incrementally updates morphs, tints, stance and base plinth when garments match.
func apply_recipe(new_recipe: Dictionary) -> bool:
	var norm := CharacterCreatorRecipe.normalized(new_recipe)
	if not _ensure_assembler():
		return false

	var morphs := CharacterCreatorRecipe.resolve_morphs(norm)
	var colors := CharacterCreatorRecipe.resolve_colors(norm)
	var mat_tints := CharacterCreatorRecipe.resolve_garment_material_tints(norm)
	var next_garments: Dictionary = norm.garments

	if _equipped_garments != next_garments or recipe.is_empty():
		var addon_recipe := CharacterRecipe.new()
		addon_recipe.preset_name = String(norm.archetype)
		addon_recipe.skin_color = colors["skin"] as Color
		addon_recipe.eye_color = colors["eyes"] as Color
		addon_recipe.eyebrow_color = colors["eyebrows"] as Color
		addon_recipe.shading_mode = MaterialLibrary.SHADING_TTSIM_PAINTED
		addon_recipe.morph_weights = morphs
		addon_recipe.equipped_garments = next_garments.duplicate(true)
		addon_recipe.garment_material_tints = mat_tints
		var err := assembler.apply_recipe(addon_recipe, garment_catalog())
		if err != OK:
			push_error("Mpfb2TokenView: apply_recipe failed (err=%d)" % err)
			return false
		_equipped_garments = next_garments.duplicate(true)
	else:
		assembler.set_skin_color(colors["skin"] as Color)
		assembler.set_eye_color(colors["eyes"] as Color)
		assembler.set_eyebrow_color(colors["eyebrows"] as Color)
		for gid_v in mat_tints.keys():
			var gid := String(gid_v)
			var sub: Dictionary = mat_tints[gid_v]
			for mname_v in sub.keys():
				assembler.set_garment_material_tint(gid, String(mname_v), sub[mname_v] as Color)
		assembler.set_morphs(morphs, true)

	recipe = norm
	_apply_base_style(String(norm.base_style))
	_apply_stance(String(norm.stance))
	_apply_ambient_override_to_meshes()
	set_hidden(is_hidden)
	return true


## Enables or disables LivingIdleController (false for deterministic thumbnails).
func set_living_idle_enabled(enabled: bool) -> void:
	_living_idle_enabled = enabled
	if assembler != null and is_instance_valid(assembler):
		assembler.living_idle_enabled = enabled


## Associates the BoardTokenAnimationTree driving this miniature's AnimationPlayer.
func bind_animation_tree(anim_tree: Node) -> void:
	_animation_tree = anim_tree


## The CharacterAssembler's AnimationPlayer (null if unavailable).
func animation_player() -> AnimationPlayer:
	if assembler == null or not is_instance_valid(assembler):
		return null
	return assembler.animation_player


## Whether the sculpted miniature base plinth is currently attached.
func has_base_disc() -> bool:
	return base_mesh_instance != null and is_instance_valid(base_mesh_instance)


## Overrides the global figure_ambient uniform on every submesh (used by the Character
## Creator preview stage and thumbnails so an open dark level never dims the preview).
## Pass weight = 0.0 to restore board figure_ambient and interior light pools.
func set_ambient_override(color: Color, weight: float = 1.0) -> void:
	var w := clampf(weight, 0.0, 1.0)
	_ambient_override = Vector4(color.r, color.g, color.b, w)
	_apply_ambient_override_to_meshes()


## Current per-instance ambient override (rgb = ambient color * energy, a = blend weight).
func get_ambient_override() -> Vector4:
	return _ambient_override


## Fades all meshes for the GM's view of a hidden token, or restores full opacity.
## Uses clean shader Bayer dither (hidden_fade) on all painterly ShaderMaterial submeshes
## without stacking Godot's mesh transparency, falling back to mesh transparency only on
## non-shader materials.
func set_hidden(hidden: bool) -> void:
	is_hidden = hidden
	var fade := HIDDEN_FADE if hidden else 0.0
	var mesh_transparency := HIDDEN_TRANSPARENCY if hidden else 0.0
	for mi in _all_meshes():
		if _all_surfaces_are_shader(mi):
			mi.transparency = 0.0
			mi.set_instance_shader_parameter(&"hidden_fade", fade)
		else:
			mi.transparency = mesh_transparency
			if _has_shader_material(mi):
				mi.set_instance_shader_parameter(&"hidden_fade", fade)


func _apply_ambient_override_to_meshes() -> void:
	for mi in _all_meshes():
		if _has_shader_material(mi):
			mi.set_instance_shader_parameter(&"ambient_override", _ambient_override)


static func _all_surfaces_are_shader(mi: MeshInstance3D) -> bool:
	if mi.material_override is ShaderMaterial:
		return true
	if mi.mesh == null or mi.mesh.get_surface_count() == 0:
		return false
	for i in mi.mesh.get_surface_count():
		if not (mi.get_active_material(i) is ShaderMaterial):
			return false
	return true


static func _has_shader_material(mi: MeshInstance3D) -> bool:
	if mi.material_override is ShaderMaterial:
		return true
	if mi.mesh == null:
		return false
	for i in mi.mesh.get_surface_count():
		if mi.get_active_material(i) is ShaderMaterial:
			return true
	return false


## Measures the miniature's vertical extent and footprint in view space (soles/base on y = 0).
## Compatible with AvatarBuilderFraming.fit().
func measure_bounds() -> Dictionary:
	var base_h := CharacterCreatorRecipe.base_height_m(
		String(recipe.get("base_style", CharacterCreatorRecipe.DEFAULT_BASE_STYLE))
	)
	var figure_top := 1.56
	if assembler != null and assembler.skeleton != null:
		var skel := assembler.skeleton
		var head_idx := skel.find_bone("head")
		if head_idx >= 0:
			var head_y := skel.get_bone_global_rest(head_idx).origin.y
			var headroom := DEFAULT_CROWN_HEADROOM_M
			var garments: Dictionary = recipe.get("garments", {})
			if String(garments.get("head", "")) == "hat_wizard":
				headroom += WIZARD_HAT_HEADROOM_M
			figure_top = maxf(head_y + headroom, MIN_FIGURE_HEIGHT_M)
	return {
		"bottom": 0.0,
		"top": figure_top + base_h,
		"reach": FOOTPRINT_RADIUS_M,
	}


## Shared convex capsule around the miniature's footprint with bottom cleanly on y = 0.
func collision_shape() -> ConvexPolygonShape3D:
	var bounds := measure_bounds()
	return AvatarExtent.capsule_shape(float(bounds.reach), float(bounds.top))


func _ensure_assembler() -> bool:
	if assembler != null and is_instance_valid(assembler) and assembler.skeleton != null:
		return true
	assembler = CharacterAssembler.new()
	assembler.name = "CharacterAssembler"
	assembler.living_idle_enabled = _living_idle_enabled
	add_child(assembler)
	var err := assembler.load_base_character()
	if err != OK:
		push_error("Mpfb2TokenView: failed to load MPFB2 base character (err=%d)" % err)
		remove_child(assembler)
		assembler.free()
		assembler = null
		return false
	return true


func _apply_base_style(base_style_id: String) -> void:
	var base_h := CharacterCreatorRecipe.base_height_m(base_style_id)
	if assembler != null and is_instance_valid(assembler):
		assembler.position.y = base_h
	if base_style_id == "none":
		if base_mesh_instance != null and is_instance_valid(base_mesh_instance):
			remove_child(base_mesh_instance)
			base_mesh_instance.free()
		base_mesh_instance = null
		return

	if base_mesh_instance == null or not is_instance_valid(base_mesh_instance):
		base_mesh_instance = MeshInstance3D.new()
		base_mesh_instance.name = BASE_MESH_NAME
		base_mesh_instance.mesh = _base_disc_mesh()
		add_child(base_mesh_instance)

	var mats := _base_materials_for(base_style_id)
	base_mesh_instance.set_surface_override_material(0, mats[0] as Material)
	base_mesh_instance.set_surface_override_material(1, mats[1] as Material)


static func _base_materials_for(base_style_id: String) -> Array[Material]:
	if _base_materials.has(base_style_id):
		return _base_materials[base_style_id]
	var style := CharacterCreatorRecipe.base_style_def(base_style_id)
	var preset := "plinth_%s" % base_style_id
	var top_mat := MaterialLibrary.create_garment_painted_material(
		preset,
		Color.html(String(style.color)),
		null,
		{"metallic": float(style.metallic), "roughness": float(style.roughness)}
	)
	top_mat.resource_name = "MiniatureBaseTop_%s" % base_style_id

	var rim_mat := (
		MaterialLibrary
		. create_garment_painted_material(
			preset,
			Color.html(String(style.rim_color)),
			null,
			{
				"metallic": float(style.metallic),
				"roughness": clampf(float(style.roughness) * 0.92, 0.05, 1.0),
			}
		)
	)
	rim_mat.resource_name = "MiniatureBaseRim_%s" % base_style_id

	var pair: Array[Material] = [top_mat, rim_mat]
	_base_materials[base_style_id] = pair
	return pair


func _apply_stance(stance_id: String) -> void:
	if assembler == null or assembler.animation_player == null:
		return
	var ap := assembler.animation_player
	var src_lib: AnimationLibrary = null
	if assembler.animation_catalog != null:
		src_lib = assembler.animation_catalog.get_animation_library()
	var target_id := stance_id
	if src_lib != null and not src_lib.has_animation(StringName(target_id)):
		target_id = CharacterCreatorRecipe.DEFAULT_STANCE

	# Alias battlewait01 in this token's private AnimationLibrary to the chosen stance
	# so BoardTokenAnimationTree plays the miniature's stance through TokenAnimationLod.
	if src_lib != null and ap.has_animation_library(&""):
		var src_clip: Animation = null
		if src_lib.has_animation(StringName(target_id)):
			src_clip = src_lib.get_animation(StringName(target_id))
		elif src_lib.has_animation(&"battlewait01"):
			src_clip = src_lib.get_animation(&"battlewait01")
		if src_clip != null:
			var dup := src_clip.duplicate(true) as Animation
			dup.loop_mode = Animation.LOOP_LINEAR
			var lib := ap.get_animation_library(&"")
			if lib.has_animation(&"battlewait01"):
				lib.remove_animation(&"battlewait01")
			lib.add_animation(&"battlewait01", dup)

	if _animation_tree != null and is_instance_valid(_animation_tree):
		var anim_tree_node: Variant = _animation_tree.get("tree")
		if anim_tree_node is AnimationTree and (anim_tree_node as AnimationTree).active:
			var playback := (
				(anim_tree_node as AnimationTree).get("parameters/playback")
				as AnimationNodeStateMachinePlayback
			)
			if playback != null:
				playback.start("battlewait01", true)
		return

	# Standalone stage (thumbnails/preview without BoardTokenAnimationTree): drive directly.
	if CharacterCreatorRecipe.is_pose_stance(target_id):
		assembler.apply_pose(target_id)
	else:
		assembler.play_animation(target_id)


func _all_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if base_mesh_instance != null and is_instance_valid(base_mesh_instance):
		out.append(base_mesh_instance)
	if assembler != null and is_instance_valid(assembler):
		out.append_array(assembler.get_all_character_meshes())
	return out


## Sculpted beveled round miniature base plinth (1.02 m bottom dia, 0.94 m top dia,
## 0.060 m height, sitting strictly in y = [0.0, 0.060]). Surface 0 is the top face;
## Surface 1 is the beveled rim and underside.
static func _base_disc_mesh() -> ArrayMesh:
	if _base_mesh != null:
		return _base_mesh
	var mesh := ArrayMesh.new()
	var st_top := SurfaceTool.new()
	st_top.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center_top := Vector3(0.0, BASE_HEIGHT_M, 0.0)
	var top_inv_d := 1.0 / (BASE_RADIUS_TOP_M * 2.0)
	for i in BASE_SEGMENTS:
		var a0 := TAU * float(i) / float(BASE_SEGMENTS)
		var a1 := TAU * float(i + 1) / float(BASE_SEGMENTS)
		var p0 := Vector3(cos(a0) * BASE_RADIUS_TOP_M, BASE_HEIGHT_M, sin(a0) * BASE_RADIUS_TOP_M)
		var p1 := Vector3(cos(a1) * BASE_RADIUS_TOP_M, BASE_HEIGHT_M, sin(a1) * BASE_RADIUS_TOP_M)
		st_top.set_uv(Vector2(0.5, 0.5))
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(center_top)
		st_top.set_uv(Vector2(p0.x * top_inv_d + 0.5, p0.z * top_inv_d + 0.5))
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(p0)
		st_top.set_uv(Vector2(p1.x * top_inv_d + 0.5, p1.z * top_inv_d + 0.5))
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(p1)
	st_top.generate_tangents()
	st_top.commit(mesh)

	var st_rim := SurfaceTool.new()
	st_rim.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rings: Array[Vector2] = [
		Vector2(BASE_RADIUS_BOTTOM_M, 0.0),
		Vector2(BASE_SHOULDER_RADIUS_M, BASE_SHOULDER_Y_M),
		Vector2(BASE_RADIUS_TOP_M, BASE_HEIGHT_M),
	]
	for r_idx in rings.size() - 1:
		var r0 := rings[r_idx].x
		var y0 := rings[r_idx].y
		var r1 := rings[r_idx + 1].x
		var y1 := rings[r_idx + 1].y
		var dr := r0 - r1
		var dy := y1 - y0
		var v_ring0 := float(r_idx) * 0.25
		var v_ring1 := float(r_idx + 1) * 0.25
		for i in BASE_SEGMENTS:
			var a0 := TAU * float(i) / float(BASE_SEGMENTS)
			var a1 := TAU * float(i + 1) / float(BASE_SEGMENTS)
			var u0 := float(i) / float(BASE_SEGMENTS) * 4.0
			var u1 := float(i + 1) / float(BASE_SEGMENTS) * 4.0
			var c0 := cos(a0)
			var s0 := sin(a0)
			var c1 := cos(a1)
			var s1 := sin(a1)
			var n0 := Vector3(c0 * dy, dr, s0 * dy).normalized()
			var n1 := Vector3(c1 * dy, dr, s1 * dy).normalized()
			var v00 := Vector3(c0 * r0, y0, s0 * r0)
			var v10 := Vector3(c1 * r0, y0, s1 * r0)
			var v01 := Vector3(c0 * r1, y1, s0 * r1)
			var v11 := Vector3(c1 * r1, y1, s1 * r1)
			st_rim.set_uv(Vector2(u0, v_ring0))
			st_rim.set_normal(n0)
			st_rim.add_vertex(v00)
			st_rim.set_uv(Vector2(u0, v_ring1))
			st_rim.set_normal(n0)
			st_rim.add_vertex(v01)
			st_rim.set_uv(Vector2(u1, v_ring1))
			st_rim.set_normal(n1)
			st_rim.add_vertex(v11)
			st_rim.set_uv(Vector2(u0, v_ring0))
			st_rim.set_normal(n0)
			st_rim.add_vertex(v00)
			st_rim.set_uv(Vector2(u1, v_ring1))
			st_rim.set_normal(n1)
			st_rim.add_vertex(v11)
			st_rim.set_uv(Vector2(u1, v_ring0))
			st_rim.set_normal(n1)
			st_rim.add_vertex(v10)

	# Watertight bottom cap on y = 0.0.
	var center_bot := Vector3.ZERO
	var bot_inv_d := 1.0 / (BASE_RADIUS_BOTTOM_M * 2.0)
	for i in BASE_SEGMENTS:
		var a0 := TAU * float(i) / float(BASE_SEGMENTS)
		var a1 := TAU * float(i + 1) / float(BASE_SEGMENTS)
		var p0 := Vector3(cos(a0) * BASE_RADIUS_BOTTOM_M, 0.0, sin(a0) * BASE_RADIUS_BOTTOM_M)
		var p1 := Vector3(cos(a1) * BASE_RADIUS_BOTTOM_M, 0.0, sin(a1) * BASE_RADIUS_BOTTOM_M)
		st_rim.set_uv(Vector2(0.5, 0.5))
		st_rim.set_normal(Vector3.DOWN)
		st_rim.add_vertex(center_bot)
		st_rim.set_uv(Vector2(p1.x * bot_inv_d + 0.5, p1.z * bot_inv_d + 0.5))
		st_rim.set_normal(Vector3.DOWN)
		st_rim.add_vertex(p1)
		st_rim.set_uv(Vector2(p0.x * bot_inv_d + 0.5, p0.z * bot_inv_d + 0.5))
		st_rim.set_normal(Vector3.DOWN)
		st_rim.add_vertex(p0)
	st_rim.generate_tangents()
	st_rim.commit(mesh)

	var default_mat := StandardMaterial3D.new()
	default_mat.resource_name = "MiniatureBaseDefault"
	mesh.surface_set_material(0, default_mat)
	mesh.surface_set_material(1, default_mat)

	_base_mesh = mesh
	return _base_mesh
