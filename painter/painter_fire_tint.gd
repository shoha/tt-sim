class_name PainterFireTint
extends RefCounted

## The fire's colors under a painted mood. The fire's shaders (fire_smoke_book.gdshader's smoke,
## fire_flames.gdshader's flames) keep their own tones as constants and read three global uniforms,
## each a LINEAR tone in rgb and in a the share of it that replaces the constant: the day smoke's
## lit side (fire_smoke_lit, over DAY_LIT), its shade side (fire_smoke_shade, over DAY_SHADE) and
## the flames' cream heart (fire_flame_core, over TONE_CREAM). The sheet's smoke, smoke-shade and
## flame-core roles give the tones and its smoke-tint and flame-core-tint the shares; the root
## holds both shares at 0, so every ordinary mood and Classic draw the constants exactly, and a
## realm (Ember's ash-gold smoke, Fey's lilac) sets a share to repaint its fire. PainterScene
## writes them at every take() and clears them when it releases.

## The global uniforms (project.godot [shader_globals], vec4, default 0).
const SMOKE_LIT := &"fire_smoke_lit"
const SMOKE_SHADE := &"fire_smoke_shade"
const FLAME_CORE := &"fire_flame_core"


## The three globals' values for a mood's [param tones] (PainterSheet.tones): uniform name to
## Vector4 (linear rgb, share clamped 0 to 1). Pure.
static func values(tones: Dictionary) -> Dictionary:
	var smoke := clampf(float(tones.get("smoke-tint", 0.0)), 0.0, 1.0)
	var core := clampf(float(tones.get("flame-core-tint", 0.0)), 0.0, 1.0)
	return {
		SMOKE_LIT: _linear(tones.get("smoke", Color.WHITE), smoke),
		SMOKE_SHADE: _linear(tones.get("smoke-shade", Color.WHITE), smoke),
		FLAME_CORE: _linear(tones.get("flame-core", Color.WHITE), core),
	}


## Writes the globals for a mood's [param tones].
static func apply(tones: Dictionary) -> void:
	var out := values(tones)
	for name: StringName in out:
		RenderingServer.global_shader_parameter_set(name, out[name])


## Puts the globals back at 0: the fire's own tones.
static func clear() -> void:
	for name: StringName in [SMOKE_LIT, SMOKE_SHADE, FLAME_CORE]:
		RenderingServer.global_shader_parameter_set(name, Vector4.ZERO)


static func _linear(color: Color, share: float) -> Vector4:
	if share <= 0.0:
		return Vector4.ZERO
	var c := color.srgb_to_linear()
	return Vector4(c.r, c.g, c.b, share)
