class_name PoolTokenShadows
extends RefCounted

## The shadow a token casts on the floor under the light pools (docs/systems/painter.md "Light
## pools and enclosed moods").
##
## Under an enclosed mood the directional key gives nothing, so a token standing in a pool casts no
## shadow of the engine's and floats on the paint. The painted ground draws two marks for it in the
## room's shade instead (painter_ground_body.gdshaderinc, the pools' branch): a soft contact shadow
## under its feet everywhere, and a soft cast shadow on the floor away from the nearest source. This
## class works out the cast shadow per token from the light-pool field: its direction is down the
## field's gradient (away from the brightest nearby source), its length grows as the token stands
## farther out in the pool (a weaker pool: a lower light, a longer shadow), and its strength fades
## with the pool, so outside every pool there is none. PainterOcclusion uploads the result beside
## the tokens' feet (`tok_cast`), one vec4 a token: xy the shadow's reach in map XZ meters (its
## direction times its length), z unused, w its strength (0 to 1).

## The shadow's length (meters) at a pool's heart and at its rim, before the token's own size.
const LENGTH_M := Vector2(0.5, 2.2)
## How many times the token's radius is added to its length.
const SIZE_REACH := 1.2
## The step (meters) over which the field's gradient is read.
const GRAD_M := 0.5
## The pool strengths over which the cast shadow comes in.
const FADE_IN := Vector2(0.04, 0.22)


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
## header). Zero where the field is flat (outside every pool or at a source's heart).
static func cast_at(at: Vector2, radius: float, field: LightPoolField) -> Vector4:
	var s := field.sample(at).a
	var g := Vector2(
		field.sample(at + Vector2(GRAD_M, 0.0)).a - field.sample(at - Vector2(GRAD_M, 0.0)).a,
		field.sample(at + Vector2(0.0, GRAD_M)).a - field.sample(at - Vector2(0.0, GRAD_M)).a
	)
	if g.length() < 1e-3:
		return Vector4.ZERO
	var away := -g.normalized()
	var length := lerpf(LENGTH_M.y, LENGTH_M.x, s) + radius * SIZE_REACH
	var k := smoothstep(FADE_IN.x, FADE_IN.y, s) * smoothstep(0.004, 0.02, g.length())
	return Vector4(away.x * length, away.y * length, 0.0, k)
