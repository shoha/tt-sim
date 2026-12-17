class_name PoolTokenShadows
extends RefCounted

## The shadow a token casts on the floor under the light pools (docs/systems/painter.md "Light
## pools and enclosed moods").
##
## Under an enclosed mood the directional key gives nothing, so a token standing in a pool casts no
## shadow of the engine's and floats on the paint. The painted ground draws two marks for it instead
## (painter_ground_body.gdshaderinc, the pools' branch): a soft dark contact ellipse around its feet
## everywhere, and in a pool a cast shadow that takes the floor back to the room's shade tone. This
## class works out the cast shadow per token: its direction points away from the source that gives
## the most light at the token's feet (`LightPoolField.brightest`, occluders included; not the
## nearest source, and not the summed field's slope, which a wall's cut or a second pool can turn
## toward the light), its length is measured in the token's own footprints (its diameter) and grows
## with the token's distance from that source (a light farther off is lower, so the shadow is
## longer), capped so a big token's shadow never blots out the pool it stands in, and its strength
## follows the pool at the feet, so in shade there is none. The direction is kept in shade too
## (strength 0): the contact shadow leans along it. PainterOcclusion uploads the result beside the
## tokens' feet (`tok_cast`), one vec4 a token: xy the shadow's reach in map XZ meters (its
## direction times its length), z unused, w its strength (0 to 1).

## The shadow's length in footprints (the token's diameter) at its source and at the source's
## radius: a shadow 2.6 m long plus 1.5 radii read as a wedge 1.5 times Venusaur's width covering a
## third of the hearth's pool.
const LENGTH_FOOTPRINTS := Vector2(0.75, 1.5)
## The pool strengths at the feet over which the cast shadow comes in.
const FADE_IN := Vector2(0.06, 0.25)


## The cast shadow of each token (`tokens`: xy its map XZ, z its radius in meters, w its feet's
## height) in `field`: one Vector4 each (see the header). All zero while the field is off. Pure but
## for reading the field.
static func casts(tokens: PackedVector4Array, field: LightPoolField) -> PackedVector4Array:
	var out := PackedVector4Array()
	out.resize(tokens.size())
	if field == null or not field.is_active() or field.count() == 0:
		return out
	for i in tokens.size():
		var t := tokens[i]
		out[i] = cast_at(Vector2(t.x, t.y), t.z, field)
	return out


## The cast shadow of a token of radius `radius` standing at map XZ `at` in `field` (see the
## header). Zero where no source reaches or where the token stands on its source.
static func cast_at(at: Vector2, radius: float, field: LightPoolField) -> Vector4:
	var src := field.brightest(at)
	if src.is_empty():
		return Vector4.ZERO
	var off: Vector2 = at - Vector2(src["xz"])
	var d := off.length()
	if d < 0.05:
		return Vector4.ZERO
	var away := off / d
	var reach := clampf(d / maxf(float(src["radius"]), 0.1), 0.0, 1.0)
	var length := lerpf(LENGTH_FOOTPRINTS.x, LENGTH_FOOTPRINTS.y, reach) * 2.0 * maxf(radius, 0.05)
	var k := smoothstep(FADE_IN.x, FADE_IN.y, field.sample(at).a)
	return Vector4(away.x * length, away.y * length, 0.0, k)
