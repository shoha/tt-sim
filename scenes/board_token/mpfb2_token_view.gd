extends Node3D

## Live animated MPFB2 miniature view for BoardToken (loaded lazily by path from
## AvatarTokenFactory and AvatarThumbnails so addons/character_creator/ stays out of
## the startup script graph).
##
## Hosts a CharacterAssembler with locked tabletop miniature proportions, wardrobe
## garments, semantic/explicit painterly tints, 7-slider MotionProfile, four native
## Godot 4.7 SkeletonModifier3D passes (ProportionPelvisGroundModifier + TwoBoneIK3D,
## TabletopInertiaModifier, LivingMotionModifier + LookAtModifier3D), smooth one-shot
## emote handling, optional sculpted beveled round base disc, and GM-hidden fade.

const NODE_NAME := "Mpfb2View"
const BASE_MESH_NAME := "MiniatureBase"
const CONTACT_SHADOW_NAME := "ContactShadowBlob"
const HIDDEN_FADE := 0.5
const HIDDEN_TRANSPARENCY := 0.6
const FOOTPRINT_RADIUS_M := 0.51
const DEFAULT_CROWN_HEADROOM_M := 0.22
const WIZARD_HAT_HEADROOM_M := 0.24
const MIN_FIGURE_HEIGHT_M := 0.90

const BASE_PLINTH_PATH := "res://utils/mpfb2/mpfb2_base_plinth.gd"
const CONTACT_SHADOW_BATCH_PATH := "res://scenes/board_token/mpfb2_contact_shadow_batch.gd"
const MOTION_PROFILE_PATH := "res://utils/mpfb2/motion_profile.gd"
const GROUND_MODIFIER_PATH := "res://utils/mpfb2/proportion_pelvis_ground_modifier.gd"
const SEATED_MODIFIER_PATH := "res://utils/mpfb2/seated_mobility_modifier.gd"
const INERTIA_MODIFIER_PATH := "res://utils/mpfb2/tabletop_inertia_modifier.gd"
const LIVING_MODIFIER_PATH := "res://utils/mpfb2/living_motion_modifier.gd"
const EXPRESSION_CONTROLLER_PATH := "res://scenes/board_token/mpfb2_expression_controller.gd"

const TABLETOP_EMOTE_MIN_S := 7.0
const TABLETOP_EMOTE_MAX_S := 11.0
const PREVIEW_EMOTE_INTERVAL_S := 4.5
const FLOWING_GARMENT_IDS := Mpfb2MeshOptimizer.FLOWING_GARMENT_IDS
const FLARED_SKIRT_IDS: Array[String] = [
	"robe_archmage",
	"dress_pleated",
	"kilt_highland",
	"coat_noble",
	"torso_kaftan",
	"torso_kimono",
	"torso_hanfu",
	"outer_poncho",
	"legs_hakama",
]
const COLLAPSE_GARMENT_SLOTS: Array[String] = [
	"feet",
	"legs",
	"torso",
	"armor",
	"shoulders",
	"hands",
	"head",
	"accessory",
	"prosthetic_arm_l",
	"prosthetic_arm_r",
	"prosthetic_leg_l",
	"prosthetic_leg_r",
]

static var _catalog: GarmentCatalog = null
static var _base_plinth_script: Variant = null
static var _shadow_batch_script: Variant = null
static var _motion_profile_script: Variant = null
static var _ground_mod_script: Variant = null
static var _seated_mod_script: Variant = null
static var _inertia_mod_script: Variant = null
static var _living_mod_script: Variant = null
static var _expression_ctrl_script: Variant = null

var assembler: CharacterAssembler = null
var base_mesh_instance: MeshInstance3D = null
var contact_shadow_blob: MeshInstance3D = null
var recipe: Dictionary = {}
var motion_profile: Dictionary = {}
var is_hidden := false
## Keep live blendshapes (true for Character Creator interactive sliders; false for finalized
## board tokens and thumbnails so static morphs bake to 0 blendshapes & strip hidden body tris).
var keep_live_morphs := false
## Disable fragment cutout_mask discard on stripped baked BaseBody meshes when visually clean.
var disable_cutout_when_stripped := false

var ground_modifier: SkeletonModifier3D = null
var seated_modifier: SkeletonModifier3D = null
var inertia_modifier: SkeletonModifier3D = null
var living_modifier: SkeletonModifier3D = null
var expression_controller: RefCounted = null

var _living_idle_enabled := true
var _is_dragging := false
var _shadow_batch: MultiMeshInstance3D = null
var _equipped_garments: Dictionary = {}
var _equipped_props: Dictionary = {}
var _baked_mesh_key := ""
var _last_morph_sig := ""
var _animation_tree: Node = null
var _board_token: BoardToken = null
var _ambient_override := Vector4.ZERO
var _mood_shade_override := Vector4(0.32, 0.36, 0.72, 0.48)
var _mood_lit_override := Vector4(1.06, 1.00, 0.84, 0.22)
var _mood_shade_floor_override := 0.48

var _idle_clip_id := "idle"
var _one_shot_stance_id := ""
var _one_shot_hitstop_frames := 0
var _one_shot_hitstop_norm_t := 0.30
var _emote_timer_s := 0.0
var _rng := RandomNumberGenerator.new()


func _init() -> void:
	name = NODE_NAME
	set_notify_transform(true)
	_rng.randomize()


func _notification(what: int) -> void:
	if (
		(what == NOTIFICATION_TRANSFORM_CHANGED or what == NOTIFICATION_VISIBILITY_CHANGED)
		and _shadow_batch != null
		and is_instance_valid(_shadow_batch)
	):
		_shadow_batch.call(&"mark_transform_dirty", self)


func _ready() -> void:
	_update_process_enabled()


func _enter_tree() -> void:
	_connect_board_token()
	if (
		_animation_tree == null
		and not recipe.is_empty()
		and assembler != null
		and is_instance_valid(assembler)
	):
		_apply_stance(String(recipe.get("stance", CharacterCreatorRecipe.DEFAULT_STANCE)))
	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.call("update_floor_clamp_elevation")
	invalidate_ground_slope()
	_sync_contact_shadow_visibility()
	if is_node_ready():
		_update_process_enabled()


func _exit_tree() -> void:
	if _shadow_batch != null and _shadow_batch_script != null:
		_shadow_batch_script.call(&"detach_view", self)
	_disconnect_board_token()
	_disconnect_animation_tree()
	_disconnect_ground_modifier()
	_disconnect_inertia_modifier()
	_disconnect_assembler_signals()


## Releases shared static plinth and contact-shadow GPU resources (called on cache teardown).
static func clear_static_caches() -> void:
	if _shadow_batch_script != null:
		_shadow_batch_script.call("clear_all")
	if _base_plinth_script != null:
		_base_plinth_script.call("clear_caches")


## Shared GarmentCatalog loaded once on first MPFB2 character spawn.
static func garment_catalog() -> GarmentCatalog:
	if _catalog == null:
		_catalog = GarmentCatalog.new()
		_catalog.load_catalog()
	return _catalog


## Builds or updates the live MPFB2 miniature from `new_recipe`.
## Incrementally updates morphs, tints, stance, MotionProfile, and base plinth when garments match.
func apply_recipe(new_recipe: Dictionary) -> bool:
	var norm := CharacterCreatorRecipe.normalized(new_recipe)
	if not _ensure_assembler():
		return false

	var morphs := CharacterCreatorRecipe.resolve_morphs(norm)
	var colors := CharacterCreatorRecipe.resolve_colors(norm)
	var mat_tints := CharacterCreatorRecipe.resolve_garment_material_tints(norm)
	var prop_tints := CharacterCreatorRecipe.resolve_prop_material_tints(norm)
	var next_garments: Dictionary = norm.garments
	var next_props: Dictionary = norm.props
	var morph_sig := Mpfb2AssetCache.morph_signature(morphs)
	var prop_sig := Mpfb2PropAttacher.prop_signature(next_props, norm.sliders, next_garments)
	var mesh_changed := true

	if keep_live_morphs:
		_baked_mesh_key = ""
		if (
			_equipped_garments != next_garments
			or _equipped_props != next_props
			or recipe.is_empty()
			or assembler.is_baked()
		):
			var addon_recipe := Mpfb2PropAttacher.build_addon_recipe(
				norm, morphs, colors, mat_tints
			)
			var err := assembler.apply_recipe(addon_recipe, garment_catalog())
			if err != OK:
				push_error("Mpfb2TokenView: apply_recipe failed (err=%d)" % err)
				return false
			_equipped_garments = next_garments.duplicate(true)
			_equipped_props = next_props.duplicate(true)
		else:
			Mpfb2PropAttacher.apply_view_tints(assembler, colors, mat_tints, prop_tints, norm)
			if morph_sig != _last_morph_sig:
				assembler.set_morphs(morphs, true)
				assembler.call(&"_update_layer_tuck_blend_shapes")
				Mpfb2PropAttacher.update_live_prop_transforms(
					assembler, next_props, norm.sliders, next_garments
				)
			else:
				mesh_changed = false
	else:
		var mesh_key := (
			"%s|%s|%s" % [morph_sig, Mpfb2PropAttacher.garment_signature(next_garments), prop_sig]
		)
		if mesh_key == _baked_mesh_key and not recipe.is_empty() and assembler.is_baked():
			Mpfb2PropAttacher.apply_view_tints(assembler, colors, mat_tints, prop_tints, norm)
			mesh_changed = false
		else:
			var addon_recipe := Mpfb2PropAttacher.build_addon_recipe(
				norm, morphs, colors, mat_tints
			)
			var err := assembler.apply_recipe_baked(
				addon_recipe, garment_catalog(), true, disable_cutout_when_stripped
			)
			if err != OK:
				push_error("Mpfb2TokenView: apply_recipe_baked failed (err=%d)" % err)
				return false
			_baked_mesh_key = mesh_key
			_equipped_garments = next_garments.duplicate(true)
			_equipped_props = next_props.duplicate(true)

	_last_morph_sig = morph_sig
	recipe = norm
	_apply_base_style(String(norm.base_style))
	_ensure_modifiers()
	_ensure_expression_controller()
	Mpfb2PropAttacher.sync_view_controllers(norm, colors, expression_controller, living_modifier)
	_refresh_motion_profile_and_contacts(mesh_changed)
	_apply_stance(String(norm.stance))
	_apply_ambient_override_to_meshes()
	set_hidden(is_hidden)
	invalidate_ground_slope()
	_step_manual_skeleton_now()
	return true


func _contact_garment_signature() -> String:
	var parts := PackedStringArray()
	for slot in COLLAPSE_GARMENT_SLOTS:
		var gid := String(_equipped_garments.get(slot, "")).strip_edges()
		if not gid.is_empty():
			parts.append("%s=%s" % [slot, gid])
	return ";".join(parts)


## Enables or disables living motion (false for deterministic AvatarThumbnails & QA screenshots).
func set_living_idle_enabled(enabled: bool) -> void:
	_living_idle_enabled = enabled
	if assembler != null and is_instance_valid(assembler):
		assembler.living_idle_enabled = enabled
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("instant_snap", not enabled)
		if not enabled:
			ground_modifier.call("request_snap")
	if living_modifier != null and is_instance_valid(living_modifier):
		living_modifier.set("living_enabled", enabled)
	if expression_controller != null:
		expression_controller.call("set_living_enabled", enabled)
	if not enabled and inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.call("reset_to_rest")
	elif (
		enabled
		and _animation_tree != null
		and is_instance_valid(_animation_tree)
		and not _one_shot_stance_id.is_empty()
		and _emote_timer_s <= 0.0
	):
		_emote_timer_s = _rng.randf_range(TABLETOP_EMOTE_MIN_S, TABLETOP_EMOTE_MAX_S)
	_update_process_enabled()


## Associates the BoardTokenAnimationTree driving this miniature's AnimationPlayer,
## coupling Skeleton3D modifiers and expression ticks to TokenAnimationLod.
func bind_animation_tree(anim_tree: Node) -> void:
	_disconnect_animation_tree()
	_animation_tree = anim_tree
	if _animation_tree != null and is_instance_valid(_animation_tree):
		if _animation_tree.has_signal(&"state_requested"):
			if not _animation_tree.is_connected(&"state_requested", _on_animation_state_requested):
				_animation_tree.connect(&"state_requested", _on_animation_state_requested)
		if _animation_tree.has_method(&"set_cadence_scale") and not motion_profile.is_empty():
			_animation_tree.call(&"set_cadence_scale", float(motion_profile.cadence_scale))
		if (
			_animation_tree.has_method(&"bind_manual_skeleton")
			and assembler != null
			and is_instance_valid(assembler)
			and assembler.skeleton != null
		):
			_animation_tree.call(
				&"bind_manual_skeleton", assembler.skeleton, _on_lod_step, set_tabletop_lod
			)
		if _living_idle_enabled and not _one_shot_stance_id.is_empty() and _emote_timer_s <= 0.0:
			_emote_timer_s = _rng.randf_range(TABLETOP_EMOTE_MIN_S, TABLETOP_EMOTE_MAX_S)
	_update_process_enabled()


## The CharacterAssembler's AnimationPlayer (null if unavailable).
func animation_player() -> AnimationPlayer:
	if assembler == null or not is_instance_valid(assembler):
		return null
	return assembler.animation_player


## Whether the sculpted miniature base plinth is currently attached.
func has_base_disc() -> bool:
	return base_mesh_instance != null and is_instance_valid(base_mesh_instance)


## Whether the soft painted ground contact shadow blob is active (when base_style == "none").
func has_contact_shadow() -> bool:
	if _shadow_batch_script == null:
		_shadow_batch_script = load(CONTACT_SHADOW_BATCH_PATH)
	return bool(
		_shadow_batch_script.call(
			&"view_has_shadow",
			self,
			String(recipe.get("base_style", "")),
			has_base_disc(),
			_is_dragging
		)
	)


## Whether this miniature is seated in an equipped `props.mobility_chair`.
func is_seated() -> bool:
	return seated_modifier != null and is_instance_valid(seated_modifier) and seated_modifier.active


## Returns the computed 7-slider MotionProfile Dictionary for this miniature.
func get_motion_profile() -> Dictionary:
	return motion_profile.duplicate()


## Duck-typed tabletop drag lifecycle hooks (called by DraggableToken & BoardTokenController
## without importing MPFB2 scripts into the startup boot graph).
func on_drag_started() -> void:
	_is_dragging = true
	_sync_contact_shadow_visibility()
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("is_dragging", true)
	if living_modifier != null and is_instance_valid(living_modifier):
		living_modifier.set("is_dragging", true)
	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.call("on_drag_started")
	if expression_controller != null:
		expression_controller.call("on_drag_started")
	_touch_animation_lod()
	_step_manual_skeleton_now()


func set_drag_inertia(world_horiz_velocity: Vector3, _delta: float = 0.016) -> void:
	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.call("set_drag_velocity", world_horiz_velocity)


func on_drag_ended(release_velocity: Vector3 = Vector3.ZERO, is_cancel: bool = false) -> void:
	_is_dragging = false
	_sync_contact_shadow_visibility()
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("is_dragging", false)
		ground_modifier.call("invalidate_slope_cache")
	if living_modifier != null and is_instance_valid(living_modifier):
		living_modifier.set("is_dragging", false)
	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.call("on_drag_ended", release_velocity, is_cancel)
	if expression_controller != null:
		expression_controller.call("on_drag_ended")
	_touch_animation_lod()
	_step_manual_skeleton_now()


func on_yaw_snap_started(_delta_rad: float) -> void:
	invalidate_ground_slope()
	_touch_animation_lod()


## Triggers drop landing squash & rebound (connected automatically to BoardToken.token_landed).
func on_token_landed(drop_height: float) -> void:
	invalidate_ground_slope()
	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.call("on_token_landed", drop_height)
	elif expression_controller != null:
		expression_controller.call("on_token_landed", drop_height)
	_touch_animation_lod()
	_step_manual_skeleton_now()


## Marks cached terrain ground-slope raycasts dirty (e.g. after terrain sculpt/refresh).
func invalidate_ground_slope() -> void:
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.call("invalidate_slope_cache")


## Configures optional external world-space look target (e.g. Creator Portrait camera).
func set_look_target(enabled: bool, world_pos: Vector3) -> void:
	if living_modifier != null and is_instance_valid(living_modifier):
		living_modifier.set("use_external_look_target", enabled)
		living_modifier.set("external_look_target_world", world_pos)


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


## Sets per-instance matte gouache mood overrides for isolated preview stages (Character Creator
## Summer / Dusk / Tavern turntables). Active whenever ambient_override.a >= 0.5.
func set_mood_override(shade_tint: Vector4, lit_tint: Vector4, shade_floor: float = 0.48) -> void:
	_mood_shade_override = shade_tint
	_mood_lit_override = lit_tint
	_mood_shade_floor_override = clampf(shade_floor, 0.25, 0.85)
	_apply_ambient_override_to_meshes()


## Current per-instance matte gouache mood override dictionary.
func get_mood_override() -> Dictionary:
	return {
		"shade_tint": _mood_shade_override,
		"lit_tint": _mood_lit_override,
		"shade_floor": _mood_shade_floor_override,
	}


## Switches baked board-token meshes between cached LOD0 (0) and tabletop LOD1 (1).
func set_tabletop_lod(level: int) -> void:
	if keep_live_morphs or assembler == null or not is_instance_valid(assembler):
		return
	assembler.set_tabletop_lod(level)


## Active tabletop mesh LOD level (0 = LOD0, 1 = LOD1).
func get_tabletop_lod() -> int:
	if assembler == null or not is_instance_valid(assembler):
		return 0
	return assembler.get_tabletop_lod()


## Updates tabletop mesh LOD immediately against `camera` (used by probes & tests).
func update_tabletop_lod(camera: Camera3D) -> void:
	if keep_live_morphs or camera == null or assembler == null or not is_instance_valid(assembler):
		return
	var cur := assembler.get_tabletop_lod()
	if camera.projection == Camera3D.PROJECTION_ORTHOGONAL:
		if camera.size >= TokenAnimationLod.MESH_LOD1_ORTHO_SIZE:
			assembler.set_tabletop_lod(1)
		elif camera.size <= TokenAnimationLod.MESH_LOD0_ORTHO_SIZE:
			assembler.set_tabletop_lod(0)
	else:
		var d := global_position.distance_to(camera.global_position)
		if d <= TokenAnimationLod.MESH_LOD0_PERSP_DIST_M:
			assembler.set_tabletop_lod(0)
		elif d >= TokenAnimationLod.MESH_LOD1_PERSP_DIST_M:
			assembler.set_tabletop_lod(1)
		elif cur != 0 and cur != 1:
			assembler.set_tabletop_lod(0)


## The low-poly smooth-normal proxy mesh used by TokenGhost on baked MPFB2 board tokens.
func ghost_proxy() -> MeshInstance3D:
	if assembler == null or not is_instance_valid(assembler):
		return null
	return assembler.ghost_proxy_mesh


## The low-poly SHADOWS_ONLY proxy caster attached to baked MPFB2 board tokens.
func shadow_proxy() -> MeshInstance3D:
	if assembler == null or not is_instance_valid(assembler):
		return null
	return assembler.shadow_proxy_mesh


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
	if (
		assembler != null
		and is_instance_valid(assembler)
		and assembler.shadow_proxy_mesh != null
		and is_instance_valid(assembler.shadow_proxy_mesh)
	):
		assembler.shadow_proxy_mesh.visible = not hidden
	_sync_contact_shadow_visibility()


func _process(delta: float) -> void:
	_step_view(delta)


## Invoked strictly by TokenAnimationLod whenever this board token's AnimationTree advances,
## keeping off-screen tokens at 0 modifier steps and 0 expression ticks per frame.
func _on_lod_step(step_delta: float, _is_full: bool) -> void:
	_step_view(step_delta)


func _step_view(delta: float) -> void:
	_sync_clip_state_to_modifiers(delta)

	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		if bool(inertia_modifier.call("is_settling")):
			_touch_animation_lod()

	if not _living_idle_enabled or _one_shot_stance_id.is_empty() or delta <= 0.0:
		return
	if _emote_timer_s > 0.0:
		_emote_timer_s -= delta
		if _emote_timer_s <= 0.0:
			_trigger_ambient_emote()


func _update_process_enabled() -> void:
	var lod_managed := _animation_tree != null and is_instance_valid(_animation_tree)
	set_process(not lod_managed and _living_idle_enabled)


func _step_manual_skeleton_now() -> void:
	if (
		assembler == null
		or not is_instance_valid(assembler)
		or assembler.skeleton == null
		or not assembler.skeleton.is_inside_tree()
	):
		return
	if (
		assembler.skeleton.modifier_callback_mode_process
		== Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	):
		assembler.skeleton.advance(0.0)


func _sync_clip_state_to_modifiers(delta: float = 0.0) -> void:
	if ground_modifier == null or not is_instance_valid(ground_modifier):
		return
	var active_clip := _resolve_active_clip_id()
	if String(ground_modifier.get("current_clip_id")) != active_clip:
		ground_modifier.set("current_clip_id", active_clip)
		if assembler != null and assembler.animation_catalog != null:
			ground_modifier.set(
				"current_contact_windows",
				assembler.animation_catalog.get_contact_windows(active_clip)
			)
	if living_modifier != null and is_instance_valid(living_modifier):
		living_modifier.set("current_clip_id", active_clip)
	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		if String(inertia_modifier.get("current_clip_id")) != active_clip:
			inertia_modifier.set("current_clip_id", active_clip)
			inertia_modifier.call("sync_hem_scale")
			if not _living_idle_enabled:
				inertia_modifier.call("sync_floor_clamp", true)
		inertia_modifier.call("update_floor_clamp_elevation")

	# Compute normalized clip time [0, 1] for contact-window gating and expression ramping.
	var norm_t := 0.0
	if _has_active_animation_tree():
		if _animation_tree.has_method(&"get_playback"):
			var sm: Variant = _animation_tree.call(&"get_playback")
			if sm is AnimationNodeStateMachinePlayback:
				var pb := sm as AnimationNodeStateMachinePlayback
				var clen := pb.get_current_length()
				if clen > 0.001:
					norm_t = fposmod(pb.get_current_play_position() / clen, 1.0)
	elif assembler != null and assembler.animation_player != null:
		var ap := assembler.animation_player
		var clen := ap.current_animation_length
		if clen <= 0.001 and not String(ap.assigned_animation).is_empty():
			var assigned := ap.get_animation(ap.assigned_animation)
			if assigned != null:
				clen = assigned.length
		if clen > 0.001:
			norm_t = fposmod(ap.current_animation_position / clen, 1.0)
	ground_modifier.set("current_clip_norm_t", norm_t)
	if seated_modifier != null and is_instance_valid(seated_modifier):
		seated_modifier.call("sync_clip_state", active_clip, norm_t)

	if expression_controller != null:
		if delta > 0.0:
			expression_controller.call("step", delta, active_clip, norm_t)
		else:
			expression_controller.call("sync_now", active_clip, norm_t)


func _has_active_animation_tree() -> bool:
	if _animation_tree == null or not is_instance_valid(_animation_tree):
		return false
	var anim_tree_node: Variant = _animation_tree.get("tree")
	return anim_tree_node is AnimationTree and (anim_tree_node as AnimationTree).active


func _resolve_active_clip_id() -> String:
	if _has_active_animation_tree():
		if _animation_tree.has_method(&"get_current_state"):
			var state := String(_animation_tree.call(&"get_current_state"))
			if state == "battlewait01":
				return _idle_clip_id
			if state == "emote01":
				return _one_shot_stance_id if not _one_shot_stance_id.is_empty() else _idle_clip_id
			if not state.is_empty():
				return state
		return _idle_clip_id
	if assembler != null and is_instance_valid(assembler):
		if assembler.animation_player != null:
			var ap := assembler.animation_player
			var ap_cur := String(ap.current_animation)
			if not ap_cur.is_empty():
				return ap_cur
			var ap_assigned := String(ap.assigned_animation)
			if not ap_assigned.is_empty():
				return ap_assigned
		var cur := assembler.get_current_animation()
		if not cur.is_empty():
			return cur
	return _idle_clip_id


func _trigger_ambient_emote() -> void:
	if _one_shot_stance_id.is_empty():
		return
	if _board_token != null and is_instance_valid(_board_token) and not _board_token.is_alive:
		_emote_timer_s = _rng.randf_range(TABLETOP_EMOTE_MIN_S, TABLETOP_EMOTE_MAX_S)
		return
	if ground_modifier != null and bool(ground_modifier.get("is_dragging")):
		_emote_timer_s = 2.0
		return

	if _animation_tree != null and is_instance_valid(_animation_tree):
		if _animation_tree.has_method(&"get_current_state"):
			if String(_animation_tree.call(&"get_current_state")) == "battlewait01":
				if _animation_tree.has_method(&"play_emote"):
					_animation_tree.call(
						&"play_emote", _one_shot_hitstop_frames, _one_shot_hitstop_norm_t
					)
		_emote_timer_s = _rng.randf_range(TABLETOP_EMOTE_MIN_S, TABLETOP_EMOTE_MAX_S)
	elif assembler != null and is_instance_valid(assembler):
		var cadence := float(motion_profile.get("cadence_scale", 1.0))
		assembler.play_animation(_one_shot_stance_id, cadence, 0.22)


func _on_preview_animation_finished(anim_name: StringName) -> void:
	if _animation_tree != null or not _living_idle_enabled:
		return
	if String(anim_name) != _one_shot_stance_id or _one_shot_stance_id.is_empty():
		return
	if assembler != null and is_instance_valid(assembler):
		var cadence := float(motion_profile.get("cadence_scale", 1.0))
		assembler.play_animation(_idle_clip_id, cadence, 0.28)
		_emote_timer_s = PREVIEW_EMOTE_INTERVAL_S


func _apply_ambient_override_to_meshes() -> void:
	for mi in _all_meshes():
		if _has_shader_material(mi):
			mi.set_instance_shader_parameter(&"ambient_override", _ambient_override)
			mi.set_instance_shader_parameter(&"mood_shade_override", _mood_shade_override)
			mi.set_instance_shader_parameter(&"mood_lit_override", _mood_lit_override)
			mi.set_instance_shader_parameter(
				&"mood_shade_floor_override", _mood_shade_floor_override
			)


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
			if is_seated():
				figure_top = float(
					seated_modifier.call("compute_seated_figure_top", skel, headroom)
				)
			else:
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
	var err := assembler.load_base_character(
		CharacterAssembler.DEFAULT_BASE_BODY_PATH,
		CharacterAssembler.DEFAULT_MORPH_MANIFEST_PATH,
		CharacterAssembler.DEFAULT_RIG_DELTAS_PATH,
		keep_live_morphs
	)
	if err != OK:
		push_error("Mpfb2TokenView: failed to load MPFB2 base character (err=%d)" % err)
		remove_child(assembler)
		assembler.free()
		assembler = null
		return false
	if assembler.animation_player != null:
		if not assembler.animation_player.animation_finished.is_connected(
			_on_preview_animation_finished
		):
			assembler.animation_player.animation_finished.connect(_on_preview_animation_finished)
	return true


func _ensure_modifiers() -> void:
	if assembler == null or assembler.skeleton == null:
		return
	var skel := assembler.skeleton
	if _motion_profile_script == null:
		_motion_profile_script = load(MOTION_PROFILE_PATH)
	if _ground_mod_script == null:
		_ground_mod_script = load(GROUND_MODIFIER_PATH)
	if _inertia_mod_script == null:
		_inertia_mod_script = load(INERTIA_MODIFIER_PATH)
	if _living_mod_script == null:
		_living_mod_script = load(LIVING_MODIFIER_PATH)

	# Attach modifiers in exact execution order:
	# 1. ProportionPelvisGroundModifier -> 2. TabletopInertiaModifier
	# -> 3. TwoBoneIK3D + LimitAngularVelocityModifier3D
	# -> 4. LivingMotionModifier -> 5. LookAtModifier3D (neck + head).
	if ground_modifier == null or not is_instance_valid(ground_modifier):
		ground_modifier = _ground_mod_script.new()
		ground_modifier.name = "ProportionPelvisGroundModifier"
		ground_modifier.set("instant_snap", not _living_idle_enabled)
		skel.add_child(ground_modifier)
	if ground_modifier.has_signal(&"ground_normal_changed"):
		if not ground_modifier.is_connected(&"ground_normal_changed", _on_ground_normal_changed):
			ground_modifier.connect(&"ground_normal_changed", _on_ground_normal_changed)

	if inertia_modifier == null or not is_instance_valid(inertia_modifier):
		inertia_modifier = _inertia_mod_script.new()
		inertia_modifier.name = "TabletopInertiaModifier"
		inertia_modifier.set("ground_modifier", ground_modifier)
		skel.add_child(inertia_modifier)
	if inertia_modifier.has_signal(&"landing_impacted"):
		if not inertia_modifier.is_connected(&"landing_impacted", _on_inertia_landing_impacted):
			inertia_modifier.connect(&"landing_impacted", _on_inertia_landing_impacted)

	ground_modifier.call("setup_leg_ik", skel)

	if living_modifier == null or not is_instance_valid(living_modifier):
		living_modifier = _living_mod_script.new()
		living_modifier.name = "LivingMotionModifier"
		living_modifier.set("ground_modifier", ground_modifier)
		living_modifier.set("living_enabled", _living_idle_enabled)
		skel.add_child(living_modifier)
		living_modifier.call("setup_look_at", skel)


func _ensure_expression_controller() -> void:
	if _expression_ctrl_script == null:
		_expression_ctrl_script = load(EXPRESSION_CONTROLLER_PATH)
	if _expression_ctrl_script == null:
		return
	if expression_controller == null:
		expression_controller = _expression_ctrl_script.new()
	if assembler != null and assembler.body_mesh != null:
		expression_controller.call("bind_mesh", assembler.body_mesh)
	var sliders: Dictionary = recipe.get("sliders", {})
	expression_controller.call("set_demeanor", float(sliders.get("demeanor", 0.0)))
	expression_controller.call("set_living_enabled", _living_idle_enabled)
	if _board_token != null and is_instance_valid(_board_token) and not _board_token.is_alive:
		expression_controller.call("on_ko")


func _refresh_motion_profile_and_contacts(mesh_changed: bool = true) -> void:
	if _motion_profile_script != null:
		motion_profile = _motion_profile_script.from_recipe(recipe)
	if assembler == null or assembler.skeleton == null:
		return
	var skel := assembler.skeleton

	if ground_modifier != null and is_instance_valid(ground_modifier):
		if assembler.animation_catalog != null:
			ground_modifier.set(
				"neutral_pelvis_y", assembler.animation_catalog.get_neutral_pelvis_y()
			)
		ground_modifier.set("has_base_disc", has_base_disc())
		if mesh_changed:
			var foot_key := Mpfb2LimbCuller.foot_contact_cache_key(
				_last_morph_sig, _equipped_garments, keep_live_morphs
			)
			var foot_data := Mpfb2AssetCache.get_cached_foot_contacts(foot_key)
			if foot_data.is_empty():
				var foot_meshes := Mpfb2LimbCuller.collect_foot_sole_meshes(assembler)
				foot_data = ground_modifier.call("extract_foot_sole_contacts", skel, foot_meshes)
				Mpfb2AssetCache.store_cached_foot_contacts(foot_key, foot_data)

			var collapse_key := (
				"%s|%s|%s"
				% [
					_last_morph_sig,
					_contact_garment_signature(),
					"live" if keep_live_morphs else "baked",
				]
			)
			var cached_collapse: Variant = Mpfb2AssetCache.get_cached_collapse_contacts(
				collapse_key
			)
			if cached_collapse is Array:
				ground_modifier.call(
					"refresh_rest_contacts",
					skel,
					float(foot_data["sole_bottom_y"]),
					foot_data,
					cached_collapse as Array
				)
			else:
				ground_modifier.call(
					"refresh_rest_contacts", skel, float(foot_data["sole_bottom_y"]), foot_data, []
				)
				ground_modifier.call(
					"set_lazy_collapse_provider", _extract_and_cache_collapse.bind(collapse_key)
				)

	if inertia_modifier != null and is_instance_valid(inertia_modifier):
		inertia_modifier.call("apply_motion_profile", motion_profile)
		inertia_modifier.set("inertia_meshes", _collect_inertia_meshes())
		inertia_modifier.set("flowing_garment_meshes", _collect_flowing_garment_meshes())
		inertia_modifier.set("floor_clamp_meshes", _collect_floor_clamp_meshes())
		inertia_modifier.set("hip_ratio", skel.motion_scale)
		inertia_modifier.call("sync_hem_scale", true)
		inertia_modifier.call("sync_floor_clamp", true)

	if living_modifier != null and is_instance_valid(living_modifier):
		living_modifier.call("apply_motion_profile", motion_profile)
		living_modifier.set("hip_ratio", skel.motion_scale)

	if CharacterCreatorRecipe.has_mobility_chair(recipe) or seated_modifier != null:
		if _seated_mod_script == null:
			_seated_mod_script = load(SEATED_MODIFIER_PATH)
		seated_modifier = _seated_mod_script.call(
			"sync_on_view", self, skel, recipe, ground_modifier, inertia_modifier, living_modifier
		)

	if _animation_tree != null and is_instance_valid(_animation_tree):
		if _animation_tree.has_method(&"set_cadence_scale"):
			_animation_tree.call(
				&"set_cadence_scale", float(motion_profile.get("cadence_scale", 1.0))
			)


func _extract_and_cache_collapse(collapse_key: String) -> Array[Dictionary]:
	var cached: Variant = Mpfb2AssetCache.get_cached_collapse_contacts(collapse_key)
	if cached is Array:
		return cached as Array[Dictionary]
	if (
		assembler == null
		or not is_instance_valid(assembler)
		or assembler.skeleton == null
		or ground_modifier == null
		or not is_instance_valid(ground_modifier)
	):
		return []
	var pts: Array[Dictionary] = ground_modifier.call(
		"extract_collapse_clearances", assembler.skeleton, _collect_collapse_mesh_items()
	)
	Mpfb2AssetCache.store_cached_collapse_contacts(collapse_key, pts)
	return pts


func _collect_collapse_mesh_items() -> Array[Dictionary]:
	var items: Array[Dictionary] = []
	if assembler == null or not is_instance_valid(assembler):
		return items
	if assembler.body_mesh != null and is_instance_valid(assembler.body_mesh):
		items.append({"mi": assembler.body_mesh, "skip_skirt": false})
	var equipped := assembler.get_equipped_garments()
	var seen_merged := false
	var any_flared := false
	for slot in COLLAPSE_GARMENT_SLOTS:
		if FLARED_SKIRT_IDS.has(String(equipped.get(slot, ""))):
			any_flared = true
	for slot in COLLAPSE_GARMENT_SLOTS:
		var skip_skirt := FLARED_SKIRT_IDS.has(String(equipped.get(slot, "")))
		for mi in assembler.get_equipped_meshes(slot):
			if mi.mesh != null and mi.mesh.has_meta(&"merged_garments"):
				if seen_merged:
					continue
				seen_merged = true
				items.append({"mi": mi, "skip_skirt": any_flared})
			else:
				items.append({"mi": mi, "skip_skirt": skip_skirt})
	return items


func _collect_slot_meshes(slots: Array, only_flowing: bool = false) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if assembler == null or not is_instance_valid(assembler):
		return out
	var equipped := assembler.get_equipped_garments()
	var iter_slots: Array = equipped.keys() if only_flowing else slots
	for slot in iter_slots:
		if only_flowing and not CharacterCreatorRecipe.is_flowing_garment(String(equipped[slot])):
			continue
		for mi in assembler.get_equipped_meshes(String(slot)):
			if not out.has(mi):
				out.append(mi)
	return out


func _collect_flowing_garment_meshes() -> Array[MeshInstance3D]:
	return _collect_slot_meshes([], true)


func _collect_inertia_meshes() -> Array[MeshInstance3D]:
	var out := _collect_slot_meshes(["hair"])
	for mi in _collect_flowing_garment_meshes():
		if not out.has(mi):
			out.append(mi)
	return out


func _collect_floor_clamp_meshes() -> Array[MeshInstance3D]:
	var out := _collect_slot_meshes(["hair", "facial_hair"])
	for mi in _collect_flowing_garment_meshes():
		if not out.has(mi):
			out.append(mi)
	Mpfb2PropAttacher.append_prop_floor_clamp_meshes(assembler, _equipped_props, out)
	return out


func _apply_base_style(base_style_id: String) -> void:
	var base_h := CharacterCreatorRecipe.base_height_m(base_style_id)
	if assembler != null and is_instance_valid(assembler):
		assembler.position.y = base_h
	if _base_plinth_script == null:
		_base_plinth_script = load(BASE_PLINTH_PATH)
	if base_style_id == "none":
		if base_mesh_instance != null and is_instance_valid(base_mesh_instance):
			remove_child(base_mesh_instance)
			base_mesh_instance.free()
		base_mesh_instance = null
		_sync_contact_shadow_visibility()
		return

	if base_mesh_instance == null or not is_instance_valid(base_mesh_instance):
		base_mesh_instance = _base_plinth_script.call("make_base_instance")
		add_child(base_mesh_instance)

	_base_plinth_script.call("apply_base_materials", base_mesh_instance, base_style_id)
	_sync_contact_shadow_visibility()


func _sync_contact_shadow_visibility() -> void:
	if _shadow_batch_script == null:
		_shadow_batch_script = load(CONTACT_SHADOW_BATCH_PATH)
	_shadow_batch_script.call(
		&"sync_view",
		self,
		String(recipe.get("base_style", "")),
		has_base_disc(),
		_is_dragging,
		is_hidden,
		keep_live_morphs,
		_board_token != null
	)


func _grounded_idle_for(stance_id: String) -> String:
	var src_lib: AnimationLibrary = (
		assembler.animation_catalog.get_animation_library()
		if assembler != null and assembler.animation_catalog != null
		else null
	)
	if stance_id == "attack_melee" and src_lib != null and src_lib.has_animation(&"combat_idle"):
		return "combat_idle"
	var arch := String(recipe.get("archetype", ""))
	if arch == "paladin" and src_lib != null and src_lib.has_animation(&"idle_proud"):
		return "idle_proud"
	return "idle"


func _apply_stance(stance_id: String) -> void:
	if assembler == null or assembler.animation_player == null:
		return
	var ap := assembler.animation_player
	var cat := assembler.animation_catalog
	var src_lib: AnimationLibrary = cat.get_animation_library() if cat != null else null
	var target_id := stance_id
	if src_lib != null and not src_lib.has_animation(StringName(target_id)):
		target_id = CharacterCreatorRecipe.DEFAULT_STANCE

	var is_one_shot := cat != null and cat.is_one_shot(target_id)
	var cadence := float(motion_profile.get("cadence_scale", 1.0))

	if is_one_shot:
		_idle_clip_id = _grounded_idle_for(target_id)
		_one_shot_stance_id = target_id
		_one_shot_hitstop_frames = cat.get_hitstop_frames(target_id) if cat != null else 0
		_one_shot_hitstop_norm_t = cat.get_hitstop_norm_t(target_id) if cat != null else 0.0
	else:
		_idle_clip_id = target_id
		_one_shot_stance_id = ""
		_one_shot_hitstop_frames = 0
		_one_shot_hitstop_norm_t = 0.0
		_emote_timer_s = 0.0

	# Bind a shared read-only aliased AnimationLibrary for (battlewait01 -> _idle_clip_id,
	# emote01 -> _one_shot_stance_id) so BoardTokenAnimationTree never mutates one-shots
	# and tokens share all 18 Animation clips with zero per-token deep duplication.
	if cat != null:
		var shared_lib := Mpfb2AssetCache.get_aliased_animation_library(
			cat, _idle_clip_id, _one_shot_stance_id
		)
		if shared_lib != null:
			var cur_lib: AnimationLibrary = (
				ap.get_animation_library(&"") if ap.has_animation_library(&"") else null
			)
			if cur_lib != shared_lib:
				if ap.has_animation_library(&""):
					ap.remove_animation_library(&"")
				ap.add_animation_library(&"", shared_lib)

	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.call("request_snap")

	if _animation_tree != null and is_instance_valid(_animation_tree):
		if _animation_tree.has_method(&"set_cadence_scale"):
			_animation_tree.call(&"set_cadence_scale", cadence)
		var anim_tree_node: Variant = _animation_tree.get("tree")
		if anim_tree_node is AnimationTree and (anim_tree_node as AnimationTree).active:
			var playback: AnimationNodeStateMachinePlayback = null
			if _animation_tree.has_method(&"get_playback"):
				playback = (
					_animation_tree.call(&"get_playback") as AnimationNodeStateMachinePlayback
				)
			if playback != null:
				if is_one_shot and _living_idle_enabled:
					playback.start(&"battlewait01", true)
					_animation_tree.call(
						&"play_emote", _one_shot_hitstop_frames, _one_shot_hitstop_norm_t
					)
					_emote_timer_s = _rng.randf_range(TABLETOP_EMOTE_MIN_S, TABLETOP_EMOTE_MAX_S)
				else:
					playback.start(&"battlewait01", true)
		_sync_clip_state_to_modifiers()
		return

	# Standalone stage (Creator preview & Thumbnails without BoardTokenAnimationTree).
	if CharacterCreatorRecipe.is_pose_stance(target_id):
		assembler.apply_pose(target_id)
	elif not _living_idle_enabled:
		# Deterministic thumbnail / QA capture: lock onto exact t = 0.0 so variable frame
		# delta never shifts animated stances (e.g. battlewait01, cast_spell) between runs.
		# Pose one-shot stances onto their grounded idle clip so portrait thumbnails face
		# cleanly forward instead of catching a turned windup frame at t = 0.0.
		var static_clip := _idle_clip_id if is_one_shot else target_id
		assembler.play_animation(static_clip, cadence, 0.0)
		ap.seek(0.0, true)
		assembler.set_animation_paused(true)
	else:
		assembler.play_animation(target_id, cadence, 0.22)
		if is_one_shot:
			_emote_timer_s = 0.0
	_sync_clip_state_to_modifiers()


func _connect_board_token() -> void:
	_disconnect_board_token()
	var node := get_parent()
	while node != null:
		if node is BoardToken:
			_board_token = node as BoardToken
			break
		node = node.get_parent()
	if _board_token == null:
		return
	if not _board_token.token_landed.is_connected(on_token_landed):
		_board_token.token_landed.connect(on_token_landed)
	if not _board_token.highlight_changed.is_connected(_on_token_highlight_changed):
		_board_token.highlight_changed.connect(_on_token_highlight_changed)
	if not _board_token.health_changed.is_connected(_on_token_health_changed):
		_board_token.health_changed.connect(_on_token_health_changed)
	_on_token_highlight_changed(_board_token.is_highlighted)
	if expression_controller != null and not _board_token.is_alive:
		expression_controller.call("on_ko")


func _disconnect_board_token() -> void:
	_safe_disconnect(_board_token, &"token_landed", on_token_landed)
	_safe_disconnect(_board_token, &"highlight_changed", _on_token_highlight_changed)
	_safe_disconnect(_board_token, &"health_changed", _on_token_health_changed)
	_board_token = null


func _disconnect_animation_tree() -> void:
	_safe_disconnect(_animation_tree, &"state_requested", _on_animation_state_requested)
	if (
		_animation_tree != null
		and is_instance_valid(_animation_tree)
		and _animation_tree.has_method(&"bind_manual_skeleton")
	):
		_animation_tree.call(&"bind_manual_skeleton", null, Callable())


func _disconnect_ground_modifier() -> void:
	_safe_disconnect(ground_modifier, &"ground_normal_changed", _on_ground_normal_changed)


func _on_ground_normal_changed(_normal: Vector3) -> void:
	if _shadow_batch != null and is_instance_valid(_shadow_batch):
		_shadow_batch.call(&"mark_transform_dirty", self)


func _disconnect_inertia_modifier() -> void:
	_safe_disconnect(inertia_modifier, &"landing_impacted", _on_inertia_landing_impacted)


func _on_token_health_changed(new_health: int, _max_health: int, previous_health: int) -> void:
	if expression_controller != null:
		expression_controller.call("on_health_changed", new_health, previous_health)


func _on_animation_state_requested(state_name: StringName) -> void:
	if expression_controller == null:
		return
	var resolved := _idle_clip_id
	if state_name == &"emote01" and not _one_shot_stance_id.is_empty():
		resolved = _one_shot_stance_id
	expression_controller.call("on_state_requested", state_name, resolved)


func _on_inertia_landing_impacted(drop_height: float) -> void:
	if expression_controller != null:
		expression_controller.call("on_token_landed", drop_height)


func _disconnect_assembler_signals() -> void:
	var ap: AnimationPlayer = (
		assembler.animation_player if (assembler != null and is_instance_valid(assembler)) else null
	)
	_safe_disconnect(ap, &"animation_finished", _on_preview_animation_finished)


static func _safe_disconnect(obj: Object, sig: StringName, fn: Callable) -> void:
	if obj != null and is_instance_valid(obj) and obj.has_signal(sig) and obj.is_connected(sig, fn):
		obj.disconnect(sig, fn)


func _on_token_highlight_changed(highlighted: bool) -> void:
	if ground_modifier != null and is_instance_valid(ground_modifier):
		ground_modifier.set("is_focused_or_highlighted", highlighted)
	if highlighted and not _one_shot_stance_id.is_empty() and _living_idle_enabled:
		if _animation_tree != null and is_instance_valid(_animation_tree):
			if _animation_tree.has_method(&"get_current_state"):
				if String(_animation_tree.call(&"get_current_state")) == "battlewait01":
					_animation_tree.call(
						&"play_emote", _one_shot_hitstop_frames, _one_shot_hitstop_norm_t
					)


func _touch_animation_lod() -> void:
	if _animation_tree != null and is_instance_valid(_animation_tree):
		if _animation_tree.has_method(&"touch_lod"):
			_animation_tree.call(&"touch_lod")


func _all_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	if base_mesh_instance != null and is_instance_valid(base_mesh_instance):
		out.append(base_mesh_instance)
	if assembler != null and is_instance_valid(assembler):
		out.append_array(assembler.get_all_character_meshes())
	return out
