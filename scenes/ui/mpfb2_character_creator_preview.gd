extends Control

## Interactive painted miniature turntable stage for the MPFB2 Character Creator.
##
## Renders a live Mpfb2TokenView standing on a warm sculpted diorama plinth inside an
## MSAA 4x SubViewport with drag-to-orbit rotation, smooth Full-Body / Portrait camera
## framing, and a 3-mood Board Mood lighting & ambient switcher (Summer, Dusk, Tavern).
## Loaded lazily by path from mpfb2_character_creator.gd so neither this stage nor
## addons/character_creator/ enters the startup script graph.

const MOODS_PATH := "res://utils/mpfb2_preview_moods.gd"
const MPFB2_VIEW_PATH := "res://scenes/board_token/mpfb2_token_view.gd"
const SOFTBOX_SKY_PATH := "res://addons/character_creator/shaders/studio_softbox_sky.gdshader"

const CAMERA_FOV_DEG := 26.0
const FULL_PITCH_DEG := 11.0
const PORTRAIT_PITCH_DEG := 2.0
const FULL_YAW_START_RAD := 0.34
const PORTRAIT_FACING_RAD := 0.16
const REAR_FACING_RAD := PI - 0.42
const TURN_RAD_PER_S := 0.22
const RESUME_DELAY_S := 2.5
const DRAG_RAD_PER_PX := 0.011
const EASE_RATE := 6.0

const FULL_HEIGHT_MARGIN := 1.24
const FULL_WIDTH_MARGIN := 1.34
const PORTRAIT_HALF_SPAN_M := 0.40
const PORTRAIT_HAT_EXTRA_SPAN_M := 0.12
const HEAD_CENTER_OFFSET_M := 0.06
const HEAD_HAT_OFFSET_M := 0.06
const DEFAULT_HEAD_Y_M := 1.32

const PLINTH_RADIUS_TOP_M := 0.68
const PLINTH_RADIUS_BOTTOM_M := 0.74
const PLINTH_HEIGHT_M := 0.09
const PLINTH_SEGMENTS := 40
const SHADOW_DISC_RADIUS_M := 0.64

var recipe: Dictionary = {}
var view: Node3D = null
var current_mood: StringName = &"summer"
var portrait_mode := false
var rear_view := false
var turning := true
var applies := 0

var _moods: Variant = null
var _backdrop: TextureRect
var _viewport: SubViewport
var _camera: Camera3D
var _environment: Environment
var _sky_material: ShaderMaterial
var _sun_key: DirectionalLight3D
var _fill_light: DirectionalLight3D
var _rim_light: DirectionalLight3D
var _plinth_top_mat: StandardMaterial3D
var _plinth_rim_mat: StandardMaterial3D
var _shadow_mat: StandardMaterial3D
var _pivot: Node3D

var _bounds: Dictionary = {}
var _head_y := DEFAULT_HEAD_Y_M
var _blend := 0.0
var _dragging := false
var _resume_at_s := 0.0
var _portrait_settled := false
var _rear_settled := false


func _ready() -> void:
	_moods = load(MOODS_PATH)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_MOVE
	clip_contents = true

	_backdrop = TextureRect.new()
	_backdrop.name = "Backdrop"
	_backdrop.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_backdrop.stretch_mode = TextureRect.STRETCH_SCALE
	_backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_backdrop)

	var container := SubViewportContainer.new()
	container.name = "StageContainer"
	container.stretch = true
	container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(container)

	_viewport = SubViewport.new()
	_viewport.name = "PreviewViewport"
	_viewport.own_world_3d = true
	_viewport.transparent_bg = true
	_viewport.msaa_3d = Viewport.MSAA_4X
	_viewport.use_debanding = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	container.add_child(_viewport)

	_build_stage()
	resized.connect(_place_camera)
	set_mood(current_mood)
	if not recipe.is_empty():
		set_recipe(recipe)
	_place_camera()


## Applies `new_recipe` to the live Mpfb2TokenView on the turntable stage.
func set_recipe(new_recipe: Dictionary) -> void:
	recipe = CharacterCreatorRecipe.normalized(new_recipe)
	if _pivot == null:
		return
	if view == null or not is_instance_valid(view):
		var view_script: Variant = load(MPFB2_VIEW_PATH)
		if view_script == null:
			return
		view = view_script.new()
		view.keep_live_morphs = true
		_pivot.add_child(view)
	if view.apply_recipe(recipe):
		applies += 1
		if _moods != null:
			view.set_ambient_override(_moods.ambient_override_color(current_mood), 1.0)
			var mp: Dictionary = _moods.gouache_mood_params(current_mood)
			view.set_mood_override(
				mp["shade_tint"] as Vector4, mp["lit_tint"] as Vector4, float(mp["shade_floor"])
			)
		_refresh_metrics()
		_place_camera()


## Switches the stage lighting, sky softboxes, diorama plinth, backdrop, and miniature
## ambient_override to `mood_id` (&"summer", &"dusk", or &"tavern").
func set_mood(mood_id: StringName) -> void:
	if _moods == null:
		_moods = load(MOODS_PATH)
	var def: Dictionary = _moods.mood_def(mood_id)
	current_mood = def.id as StringName
	if _backdrop != null:
		_backdrop.texture = _moods.backdrop_texture(current_mood)
	if _sun_key != null:
		_sun_key.light_color = Color.html(String(def.sun_color))
		_sun_key.light_energy = float(def.sun_energy)
		_sun_key.rotation = _light_euler(float(def.sun_azimuth_deg), float(def.sun_elevation_deg))
	if _fill_light != null:
		_fill_light.light_color = Color.html(String(def.fill_color))
		_fill_light.light_energy = float(def.fill_energy)
		_fill_light.rotation = _light_euler(
			float(def.fill_azimuth_deg), float(def.fill_elevation_deg)
		)
	if _rim_light != null:
		_rim_light.light_color = Color.html(String(def.rim_color))
		_rim_light.light_energy = float(def.rim_energy)
		_rim_light.rotation = _light_euler(float(def.rim_azimuth_deg), float(def.rim_elevation_deg))
	if _environment != null:
		_environment.ambient_light_color = Color.html(String(def.ambient_color))
		_environment.ambient_light_energy = float(def.ambient_energy)
	if _sky_material != null:
		_sky_material.set_shader_parameter(&"bg_zenith", Color.html(String(def.sky_zenith)))
		_sky_material.set_shader_parameter(&"bg_horizon", Color.html(String(def.sky_horizon)))
		_sky_material.set_shader_parameter(&"bg_ground", Color.html(String(def.sky_ground)))
		_sky_material.set_shader_parameter(&"key_box_color", Color.html(String(def.key_box_color)))
		_sky_material.set_shader_parameter(&"key_box_energy", float(def.key_box_energy))
		_sky_material.set_shader_parameter(
			&"fill_box_color", Color.html(String(def.fill_box_color))
		)
		_sky_material.set_shader_parameter(&"fill_box_energy", float(def.fill_box_energy))
		_sky_material.set_shader_parameter(&"rim_box_color", Color.html(String(def.rim_box_color)))
		_sky_material.set_shader_parameter(&"rim_box_energy", float(def.rim_box_energy))
	if _plinth_top_mat != null:
		_plinth_top_mat.albedo_color = Color.html(String(def.plinth_top))
	if _plinth_rim_mat != null:
		_plinth_rim_mat.albedo_color = Color.html(String(def.plinth_rim))
	if _shadow_mat != null:
		_shadow_mat.albedo_texture = _moods.floor_shadow_texture(current_mood)
	if view != null and is_instance_valid(view):
		view.set_ambient_override(_moods.ambient_override_color(current_mood), 1.0)
		var mp: Dictionary = _moods.gouache_mood_params(current_mood)
		view.set_mood_override(
			mp["shade_tint"] as Vector4, mp["lit_tint"] as Vector4, float(mp["shade_floor"])
		)


## Eases the camera smoothly between Full-Body (`false`) and Portrait (`true`).
func set_portrait(on: bool) -> void:
	if on:
		rear_view = false
		_rear_settled = false
	elif rear_view:
		rear_view = false
		_rear_settled = false
	if portrait_mode == on:
		return
	portrait_mode = on
	_portrait_settled = false
	_resume_at_s = 0.0


## Eases the turntable smoothly to a rear-3/4 view to inspect backpacks, quivers, and wings.
func set_rear_view(on: bool) -> void:
	if on:
		portrait_mode = false
		_portrait_settled = false
	if rear_view == on and not on:
		return
	rear_view = on
	_rear_settled = false
	_resume_at_s = 0.0


## Immediately snaps the camera blend and facing angle (for deterministic captures/tests).
func snap_camera(yaw_rad: float = NAN) -> void:
	_blend = 1.0 if portrait_mode else 0.0
	if _pivot != null:
		if not is_nan(yaw_rad):
			_pivot.rotation.y = yaw_rad
		elif portrait_mode:
			_pivot.rotation.y = PORTRAIT_FACING_RAD
		elif rear_view:
			_pivot.rotation.y = REAR_FACING_RAD
	_place_camera()


## Sets turntable yaw in radians directly (tests & scripted captures).
func set_turntable_yaw(yaw_rad: float) -> void:
	if _pivot != null:
		_pivot.rotation.y = yaw_rad


## Computes camera framing parameters {focus, distance, pitch} at blend `t` (0=full, 1=portrait).
func camera_pose_at(t: float) -> Dictionary:
	var aspect := size.x / size.y if size.y > 0.0 else 0.72
	var top := float(_bounds.get("top", 1.62))
	var bottom := -PLINTH_HEIGHT_M * 0.85
	var half_h := maxf((top - bottom) * 0.5, 0.78)
	var tan_half := tan(deg_to_rad(CAMERA_FOV_DEG * 0.5))
	var full_dist_v := (half_h * FULL_HEIGHT_MARGIN) / tan_half
	var reach := maxf(float(_bounds.get("reach", 0.36)), PLINTH_RADIUS_BOTTOM_M)
	var full_dist_h := (reach * FULL_WIDTH_MARGIN) / maxf(tan_half * aspect, 0.12)
	var full_dist := maxf(full_dist_v, full_dist_h)
	var full_focus := Vector3(0.0, (top + bottom) * 0.5 + 0.02, 0.0)

	var garments: Dictionary = recipe.get("garments", {})
	var props: Dictionary = recipe.get("props", {})
	var head_g := String(garments.get("head", ""))
	var head_p := String(props.get("head", ""))
	var head_f := String(props.get("head_feature", ""))
	var has_tall_hat := (
		head_g == "hat_wizard"
		or head_p in ["hat_wide_brim", "hat_tricorn", "helm_horned_viking"]
		or not head_f.is_empty()
	)
	var portrait_span := PORTRAIT_HALF_SPAN_M + (PORTRAIT_HAT_EXTRA_SPAN_M if has_tall_hat else 0.0)
	var head_y := _live_head_y()
	var focus_y := head_y + HEAD_CENTER_OFFSET_M + (HEAD_HAT_OFFSET_M if has_tall_hat else 0.0)
	var portrait_dist_v := portrait_span / tan_half
	var portrait_dist_h := (portrait_span * 0.90) / maxf(tan_half * aspect, 0.12)
	var portrait_dist := maxf(portrait_dist_v, portrait_dist_h)
	var portrait_focus := Vector3(0.0, focus_y, 0.0)

	var eased := smoothstep(0.0, 1.0, clampf(t, 0.0, 1.0))
	return {
		"focus": full_focus.lerp(portrait_focus, eased),
		"distance": lerpf(full_dist, portrait_dist, eased),
		"pitch": lerpf(FULL_PITCH_DEG, PORTRAIT_PITCH_DEG, eased),
	}


func _build_stage() -> void:
	_environment = Environment.new()
	_environment.background_mode = Environment.BG_CLEAR_COLOR
	_environment.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	_environment.tonemap_exposure = 1.0
	_environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_environment.glow_enabled = false
	_environment.fog_enabled = false

	var sky_shader := load(SOFTBOX_SKY_PATH) as Shader
	if sky_shader != null:
		_sky_material = ShaderMaterial.new()
		_sky_material.shader = sky_shader
		var sky := Sky.new()
		sky.sky_material = _sky_material
		_environment.sky = sky

	_camera = Camera3D.new()
	_camera.name = "Camera3D"
	_camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	_camera.fov = CAMERA_FOV_DEG
	_camera.near = 0.05
	_camera.far = 40.0
	_camera.environment = _environment
	_viewport.add_child(_camera)

	_sun_key = DirectionalLight3D.new()
	_sun_key.name = "SunKey"
	_sun_key.shadow_enabled = true
	_sun_key.shadow_blur = 1.6
	_sun_key.directional_shadow_max_distance = 12.0
	_sun_key.light_cull_mask = 3
	_viewport.add_child(_sun_key)

	# Keep secondary fill/rim lights strictly on layer 2 (diorama plinth) so the matte
	# gouache miniature on layer 1 receives exactly one directional key light, matching the board.
	_fill_light = DirectionalLight3D.new()
	_fill_light.name = "MoodFill"
	_fill_light.shadow_enabled = false
	_fill_light.light_cull_mask = 2
	_viewport.add_child(_fill_light)

	_rim_light = DirectionalLight3D.new()
	_rim_light.name = "MoodRim"
	_rim_light.shadow_enabled = false
	_rim_light.light_cull_mask = 2
	_viewport.add_child(_rim_light)

	_pivot = Node3D.new()
	_pivot.name = "Turntable"
	_pivot.rotation.y = FULL_YAW_START_RAD
	_viewport.add_child(_pivot)

	_build_diorama_plinth()


func _build_diorama_plinth() -> void:
	_plinth_top_mat = StandardMaterial3D.new()
	_plinth_top_mat.roughness = 0.88
	_plinth_top_mat.metallic = 0.04

	_plinth_rim_mat = StandardMaterial3D.new()
	_plinth_rim_mat.roughness = 0.84
	_plinth_rim_mat.metallic = 0.08

	var plinth := MeshInstance3D.new()
	plinth.name = "StagePlinth"
	plinth.mesh = _build_plinth_mesh()
	plinth.layers = 2
	plinth.set_surface_override_material(0, _plinth_top_mat)
	plinth.set_surface_override_material(1, _plinth_rim_mat)
	plinth.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_viewport.add_child(plinth)

	_shadow_mat = StandardMaterial3D.new()
	_shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_shadow_mat.disable_receive_shadows = true

	var quad := PlaneMesh.new()
	quad.size = Vector2(SHADOW_DISC_RADIUS_M, SHADOW_DISC_RADIUS_M) * 2.0
	var shadow_disc := MeshInstance3D.new()
	shadow_disc.name = "FloorShadow"
	shadow_disc.mesh = quad
	shadow_disc.material_override = _shadow_mat
	shadow_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shadow_disc.position.y = 0.002
	_viewport.add_child(shadow_disc)


static func _build_plinth_mesh() -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var st_top := SurfaceTool.new()
	st_top.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3.ZERO
	for i in PLINTH_SEGMENTS:
		var a0 := TAU * float(i) / float(PLINTH_SEGMENTS)
		var a1 := TAU * float(i + 1) / float(PLINTH_SEGMENTS)
		var p0 := Vector3(cos(a0) * PLINTH_RADIUS_TOP_M, 0.0, sin(a0) * PLINTH_RADIUS_TOP_M)
		var p1 := Vector3(cos(a1) * PLINTH_RADIUS_TOP_M, 0.0, sin(a1) * PLINTH_RADIUS_TOP_M)
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(center)
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(p0)
		st_top.set_normal(Vector3.UP)
		st_top.add_vertex(p1)
	st_top.commit(mesh)

	var st_rim := SurfaceTool.new()
	st_rim.begin(Mesh.PRIMITIVE_TRIANGLES)
	var dr := PLINTH_RADIUS_BOTTOM_M - PLINTH_RADIUS_TOP_M
	var dy := PLINTH_HEIGHT_M
	for i in PLINTH_SEGMENTS:
		var a0 := TAU * float(i) / float(PLINTH_SEGMENTS)
		var a1 := TAU * float(i + 1) / float(PLINTH_SEGMENTS)
		var c0 := cos(a0)
		var s0 := sin(a0)
		var c1 := cos(a1)
		var s1 := sin(a1)
		var n0 := Vector3(c0 * dy, dr, s0 * dy).normalized()
		var n1 := Vector3(c1 * dy, dr, s1 * dy).normalized()
		var b0 := Vector3(
			c0 * PLINTH_RADIUS_BOTTOM_M, -PLINTH_HEIGHT_M, s0 * PLINTH_RADIUS_BOTTOM_M
		)
		var b1 := Vector3(
			c1 * PLINTH_RADIUS_BOTTOM_M, -PLINTH_HEIGHT_M, s1 * PLINTH_RADIUS_BOTTOM_M
		)
		var t0 := Vector3(c0 * PLINTH_RADIUS_TOP_M, 0.0, s0 * PLINTH_RADIUS_TOP_M)
		var t1 := Vector3(c1 * PLINTH_RADIUS_TOP_M, 0.0, s1 * PLINTH_RADIUS_TOP_M)
		st_rim.set_normal(n0)
		st_rim.add_vertex(b0)
		st_rim.set_normal(n1)
		st_rim.add_vertex(b1)
		st_rim.set_normal(n1)
		st_rim.add_vertex(t1)
		st_rim.set_normal(n0)
		st_rim.add_vertex(b0)
		st_rim.set_normal(n1)
		st_rim.add_vertex(t1)
		st_rim.set_normal(n0)
		st_rim.add_vertex(t0)
	st_rim.commit(mesh)
	return mesh


static func _light_euler(azimuth_deg: float, elevation_deg: float) -> Vector3:
	return Vector3(-deg_to_rad(elevation_deg), deg_to_rad(azimuth_deg), 0.0)


func _refresh_metrics() -> void:
	if view == null or not is_instance_valid(view):
		return
	_bounds = view.measure_bounds()
	_head_y = _live_head_y()


func _live_head_y() -> float:
	var fallback := maxf(float(_bounds.get("top", 1.56)) - 0.24, 0.95)
	if view == null or not is_instance_valid(view):
		return fallback
	var base_h := CharacterCreatorRecipe.base_height_m(
		String(recipe.get("base_style", CharacterCreatorRecipe.DEFAULT_BASE_STYLE))
	)
	var asm: Variant = view.get("assembler")
	if asm != null and asm.skeleton != null:
		var skel: Skeleton3D = asm.skeleton
		var head_idx := skel.find_bone("head")
		if head_idx >= 0:
			var posed_y := skel.get_bone_global_pose(head_idx).origin.y
			if posed_y > 0.3:
				return posed_y + base_h
			return skel.get_bone_global_rest(head_idx).origin.y + base_h
	return fallback


func _place_camera() -> void:
	if _camera == null:
		return
	var pose := camera_pose_at(_blend)
	var focus: Vector3 = pose.focus
	var dist := float(pose.distance)
	var pitch_rad := deg_to_rad(float(pose.pitch))
	var offset := Vector3(0.0, sin(pitch_rad) * dist, cos(pitch_rad) * dist)
	_camera.position = focus + offset
	_camera.look_at(focus, Vector3.UP)
	if view != null and is_instance_valid(view) and view.has_method(&"set_look_target"):
		if portrait_mode and _blend > 0.35:
			view.call(&"set_look_target", true, _camera.global_position)
		else:
			view.call(&"set_look_target", false, Vector3.ZERO)


func _process(delta: float) -> void:
	if _pivot == null:
		return
	var target := 1.0 if portrait_mode else 0.0
	_blend = move_toward(_blend, target, delta * EASE_RATE * 0.45)
	if not _dragging:
		if _resume_at_s > 0.0:
			_resume_at_s -= delta
		elif portrait_mode:
			if not _portrait_settled:
				var step := 1.0 - exp(-delta * EASE_RATE)
				_pivot.rotation.y = lerp_angle(_pivot.rotation.y, PORTRAIT_FACING_RAD, step)
				if absf(angle_difference(_pivot.rotation.y, PORTRAIT_FACING_RAD)) < 0.01:
					_portrait_settled = true
		elif rear_view:
			if not _rear_settled:
				var step := 1.0 - exp(-delta * EASE_RATE)
				_pivot.rotation.y = lerp_angle(_pivot.rotation.y, REAR_FACING_RAD, step)
				if absf(angle_difference(_pivot.rotation.y, REAR_FACING_RAD)) < 0.01:
					_rear_settled = true
		elif turning:
			_pivot.rotation.y += TURN_RAD_PER_S * delta
	_place_camera()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_dragging = event.pressed
		if event.pressed:
			_portrait_settled = true
			_rear_settled = true
		else:
			_resume_at_s = RESUME_DELAY_S
		accept_event()
	elif event is InputEventMouseMotion and _dragging and _pivot != null:
		_pivot.rotation.y += event.relative.x * DRAG_RAD_PER_PX
		accept_event()
