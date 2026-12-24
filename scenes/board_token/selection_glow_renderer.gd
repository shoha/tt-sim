class_name SelectionGlowRenderer
extends Node3D

## Renders a depth-projected, terrain-conforming selection/hover contour ring around tokens.
##
## Uses a compact BoxMesh decal volume with selection_glow.gdshader (hint_depth_texture world
## reconstruction) so hover/selection rings wrap cleanly over slopes, hills, ramps, and stairs
## without clipping flat quads. Still uses 1 MeshInstance3D (0 extra nodes).
##
## LIFECYCLE:
## Created by BoardTokenFactory and attached to each token's RigidBody3D.
## The glow is hidden by default and shown/hidden via show_glow()/hide_glow().
##
## INTEGRATION:
## BoardToken has is_highlighted property and set_highlighted() method that
## controls this renderer. BoardTokenController triggers highlight on mouse hover.
##
## CUSTOMIZATION:
## - Size automatically calculated from token's collision bounds
## - Color can be changed via set_glow_color()
## - Pulse animation controlled by shader parameters
##
## EXAMPLE USAGE:
##   # Via BoardToken (preferred):
##   token.set_highlighted(true)
##   token.set_highlight_color(Color.CYAN)
##
##   # Direct access:
##   token.get_selection_glow().show_glow()
##   token.get_selection_glow().set_glow_color(Color.RED)

const GLOW_SHADER = preload("res://shaders/selection_glow.gdshader")

## Default glow color (golden yellow, reduced intensity for a subtler hover)
const DEFAULT_GLOW_COLOR = Color(1.0, 0.8, 0.2, 0.6)

## Duration of the fade in/out animation
const FADE_DURATION: float = 0.12

## Vertical half-extent bounds (meters) of the terrain-conforming depth decal box.
const DECAL_HALF_HEIGHT_MIN: float = 0.75
const DECAL_HALF_HEIGHT_MAX: float = 1.6

## Size multiplier for the glow relative to the token
@export var size_multiplier: float = 1.2

## Maximum glow size in world units (caps the indicator for large tokens)
@export var max_size: float = 1.6

## Vertical offset from token base (slightly above ground to prevent z-fighting)
@export var ground_offset: float = 0.02

var _glow_mesh_instance: MeshInstance3D
var _glow_material: ShaderMaterial
var _base_size: float = 1.0
var _fade_tween: Tween
var _target_glow_color: Color = DEFAULT_GLOW_COLOR


func _ready() -> void:
	_create_glow_mesh()
	hide_glow(true)


func _create_glow_mesh() -> void:
	# Create shader material
	_glow_material = ShaderMaterial.new()
	_glow_material.shader = GLOW_SHADER
	_glow_material.set_shader_parameter("glow_color", DEFAULT_GLOW_COLOR)
	_glow_material.set_shader_parameter("falloff", 2.5)
	_glow_material.set_shader_parameter("pulse_speed", 1.5)
	_glow_material.set_shader_parameter("pulse_amount", 0.15)

	# Compact 2x2x2 decal volume: scaled to (radius, half_height, radius) at the token's base
	# so selection_glow.gdshader projects onto slopes, ramps, and stairs via hint_depth_texture.
	var box := BoxMesh.new()
	box.size = Vector3(2.0, 2.0, 2.0)

	# Create mesh instance
	_glow_mesh_instance = MeshInstance3D.new()
	_glow_mesh_instance.mesh = box
	_glow_mesh_instance.material_override = _glow_material
	_glow_mesh_instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	add_child(_glow_mesh_instance)


## Update the glow size based on the token's collision bounds
## Call this after the token is fully set up or when scale changes
func update_size_from_collision(collision_shape: CollisionShape3D) -> void:
	if not collision_shape or not collision_shape.shape:
		return

	# Get the AABB of the collision shape to determine token footprint
	var aabb: AABB = collision_shape.shape.get_debug_mesh().get_aabb()

	# Use the larger of X or Z extent for the glow radius
	var max_horizontal_extent = max(aabb.size.x, aabb.size.z)
	_base_size = clampf(max_horizontal_extent * size_multiplier, 0.35, max_size)
	var half_h := clampf(_base_size * 0.9, DECAL_HALF_HEIGHT_MIN, DECAL_HALF_HEIGHT_MAX)

	# Center decal volume at the bottom of the collision shape
	var bottom_y = aabb.position.y + ground_offset
	_glow_mesh_instance.position = Vector3(0, bottom_y, 0)

	# Scale the decal box to match horizontal radius & vertical projection span
	_glow_mesh_instance.scale = Vector3(_base_size, half_h, _base_size)


## Show the selection glow with a smooth fade-in
func show_glow() -> void:
	if not _glow_mesh_instance or not _glow_material:
		return

	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()

	_glow_mesh_instance.show()
	var start_color := Color(_target_glow_color.r, _target_glow_color.g, _target_glow_color.b, 0.0)
	_glow_material.set_shader_parameter("glow_color", start_color)

	_fade_tween = create_tween()
	(
		_fade_tween
		. tween_method(_set_glow_alpha, 0.0, _target_glow_color.a, FADE_DURATION)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_OUT)
	)


## Hide the selection glow with a smooth fade-out
## Set immediate to true to skip the animation (e.g. during initialization)
func hide_glow(immediate: bool = false) -> void:
	if not _glow_mesh_instance or not _glow_material:
		return

	if _fade_tween and _fade_tween.is_valid():
		_fade_tween.kill()

	if immediate:
		_set_glow_alpha(0.0)
		_glow_mesh_instance.hide()
		return

	_fade_tween = create_tween()
	(
		_fade_tween
		. tween_method(_set_glow_alpha, _get_glow_alpha(), 0.0, FADE_DURATION)
		. set_trans(Tween.TRANS_CUBIC)
		. set_ease(Tween.EASE_IN)
	)
	_fade_tween.tween_callback(_glow_mesh_instance.hide)


## Set the glow alpha (used by fade tweens)
func _set_glow_alpha(alpha: float) -> void:
	if _glow_material:
		var color: Color = _glow_material.get_shader_parameter("glow_color")
		color.a = alpha
		_glow_material.set_shader_parameter("glow_color", color)


## Get the current glow alpha
func _get_glow_alpha() -> float:
	if _glow_material:
		var color: Color = _glow_material.get_shader_parameter("glow_color")
		return color.a
	return 0.0


## Set the glow color
func set_glow_color(color: Color) -> void:
	if _glow_material:
		_target_glow_color = color
		_glow_material.set_shader_parameter("glow_color", color)
