class_name PoolTokenShadows
extends RefCounted

## The shadow a token casts on the floor under the light pools (docs/systems/painter.md "Light
## pools and enclosed moods").
##
## Under an enclosed mood the directional key gives nothing, so a token standing in a pool casts no
## shadow of the engine's and floats on the paint. The painted ground draws two marks for it instead
## (painter_ground_body.gdshaderinc, the pools' branch), both in one dusky violet whose depth
## follows the light, so in a bright pool the pool's colour still glows through:
##
## - a contact shadow: a soft ellipse on the token's collision box, turned with its body (the box's
##   two half extents and its yaw, `body_of`), so a long body is covered from its front feet to
##   its rear, leaning a little away from the light;
## - a cast shadow (optional): a tongue about one footprint wide that starts at the contact's outer
##   edge and runs on, away from the light, fading to nothing at its tip.
##
## A footprint here is the box's SMALLER horizontal extent: a small figure's box is wider than the
## body it carries, and a shadow sized by the larger extent read as a blot about three times the
## figure's width. This class works out the cast per token: its direction points away from the
## source that gives the most light at the token's feet (`LightPoolField.brightest`, occluders
## included; not the nearest source, and not the summed field's slope, which a wall's cut or a
## second pool can turn toward the light), its length beyond the contact grows with the token's
## distance from that source (a light farther off is lower, so the shadow is longer), and its
## strength follows the pool at the feet, so in shade there is none. The direction is kept in shade
## too (strength 0): the contact shadow leans along it. PainterOcclusion uploads the results beside
## the tokens' feet: `tok_cast`, one vec4 a token (xy the cast's length past the contact in map XZ
## meters along its direction, z unused, w its strength 0 to 1), and `tok_body` (`body_of`).

## The cast's length past the contact's edge, in footprints, at its source and at the source's
## radius.
const LENGTH_FOOTPRINTS := Vector2(1.25, 1.5)
## The pool strengths at the feet over which the cast shadow comes in.
const FADE_IN := Vector2(0.06, 0.25)


## A token's body on the floor for the shader (`tok_body`): xy its body's x axis in map XZ (unit),
## z and w its collision box's half extents along that axis and across it, in meters.
static func body_of(basis: Basis, half: Vector2) -> Vector4:
	var ax := Vector2(basis.x.x, basis.x.z)
	ax = ax.normalized() if ax.length() > 1e-4 else Vector2(1.0, 0.0)
	return Vector4(ax.x, ax.y, half.x, half.y)


## A token's footprint radius (meters): its box's smaller half extent, or `radius` when it has no
## box.
static func foot_radius(body: Vector4, radius: float) -> float:
	var r := minf(body.z, body.w)
	return r if r > 0.0 else maxf(radius, 0.05)


## The cast shadow of each token (`tokens`: xy its map XZ, z its radius in meters, w its feet's
## height; `bodies`: body_of each, in the same order, or empty) in `field`: one Vector4 each (see
## the header). All zero outside Mode.ENCLOSED (painter_ground_body only reads tok_cast in enclosed
## mode). Pure but for reading the field.
static func casts(
	tokens: PackedVector4Array, bodies: PackedVector4Array, field: LightPoolField
) -> PackedVector4Array:
	var out := PackedVector4Array()
	out.resize(tokens.size())
	if field == null or not field.is_enclosed() or field.count() == 0:
		return out
	for i in tokens.size():
		var t := tokens[i]
		var body := bodies[i] if i < bodies.size() else Vector4.ZERO
		out[i] = cast_at(Vector2(t.x, t.y), foot_radius(body, t.z), field)
	return out


## The cast shadow of a token whose footprint radius is `radius`, standing at map XZ `at` in
## `field` (see the header). Zero where no source reaches or where the token stands on its source.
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
