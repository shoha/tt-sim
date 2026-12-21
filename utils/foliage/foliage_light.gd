class_name FoliageLight
extends RefCounted

## Publishes the active sun direction and height-weighted intensity onto the `foliage_sun`
## global shader parameter (`project.godot [shader_globals]`).
## LevelEnvironmentManager calls publish_sun() whenever it configures the sun (map load, the
## Sun pane, time of day, every live or networked apply); PainterScene calls publish_weight()
## so fire lights and Painted systems track the true sun elevation even when the key light is
## raised or switched to the moon.

## The global shader parameter: xyz the unit direction toward the sun (world), w its weight.
const GLOBAL_SUN := &"foliage_sun"
## Published when no sun lights the map (sun off and no map light): straight up, weight 0.
const NO_SUN := Vector4(0.0, 1.0, 0.0, 0.0)
## shadow_caster_push (meters) on a tree's alpha-scissor leaf cards: at the shader's 0.6 the
## small clump cards and pine needle cards showed shadow stipple over their lit sides.
const LEAF_SHADOW_PUSH := 2.0
## The sun's height (the up component of the direction toward it, about 30 degrees) from
## which it weighs fully.
const SUN_HIGH := 0.5

## The last value publish_sun() wrote. RenderingServer.global_shader_parameter_get() is
## editor-only (it returns null in a running project), so tests and Painted code read this.
static var last_sun := Vector4(0.0, 1.0, 0.0, 1.0)


## The foliage_sun value for `light`: the unit direction toward it (its +Z axis in world
## space) and its weight, its energy clamped to 0..1 times how high it stands (0 at the
## horizon, full from SUN_HIGH up), or 0 while it is hidden. A null light gives NO_SUN. Pure
## apart from reading the node.
static func sun_value(light: DirectionalLight3D) -> Vector4:
	if light == null:
		return NO_SUN
	var basis := light.global_basis if light.is_inside_tree() else light.basis
	var to_sun := basis.z.normalized()
	var weight := 0.0
	if light.visible:
		weight = clampf(light.light_energy, 0.0, 1.0) * smoothstep(0.0, SUN_HIGH, to_sun.y)
	return Vector4(to_sun.x, to_sun.y, to_sun.z, weight)


## Publishes `light` (or NO_SUN for null) as the foliage_sun global.
static func publish_sun(light: DirectionalLight3D) -> void:
	last_sun = sun_value(light)
	RenderingServer.global_shader_parameter_set(GLOBAL_SUN, last_sun)


## Re-publishes the last sun's direction with `weight` in place of its own (PainterScene's aimed
## key: the moon or a raised dusk key keeps the true sun's weight, so the fire's lights and the
## plants' ambient cut still follow the time of day).
static func publish_weight(weight: float) -> void:
	last_sun.w = weight
	RenderingServer.global_shader_parameter_set(GLOBAL_SUN, last_sun)
