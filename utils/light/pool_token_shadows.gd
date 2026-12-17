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
## toward the light), its length grows with the token's distance from that source (a light farther
## off is lower, so the shadow is longer), and its strength follows the pool at the feet, so in
## shade there is none. PainterOcclusion uploads the result beside the tokens' feet (`tok_cast`),
## one vec4 a token: xy the shadow's reach in map XZ meters (its direction times its length), z
## unused, w its strength (0 to 1).

## The shadow's length (meters) at the source and at its radius, before the token's own size.
const LENGTH_M := Vector2(0.6, 2.6)
## How many times the token's radius is added to its length.
const SIZE_REACH := 1.5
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
	var length := lerpf(LENGTH_M.x, LENGTH_M.y, reach) + radius * SIZE_REACH
	var k := smoothstep(FADE_IN.x, FADE_IN.y, field.sample(at).a)
	return Vector4(away.x * length, away.y * length, 0.0, k)
