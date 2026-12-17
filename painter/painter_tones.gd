class_name PainterTones
extends RefCounted

## The painted surfaces' tone ramps, drawn from a sheet's role colors (docs/history/painter_log.md
## "Surfaces"). Pure functions over a compiled sheet (PainterSheet.load_sheet), no scene tree.
##
## The model. A role's color is the MIDDLE of three steps. Its SHADE is its lightness times
## `shade-depth`, its OKLab chroma vector scaled by `shade-keep` (1: all of it) and pulled toward
## the hue `shade-hue` by `shade-pull` (0.085 of chroma per unit), so every shade in a mood leans
## the same way (summer's blue-violet). A low keep with a small pull gives every role one shade
## family whatever its own hue (dusk's lilac); a full keep with a large pull swings a gray role
## to a saturated shade and a role opposite the shade hue to gray (which reads as magenta paths
## and electric blue snow). Its LIT step is `lit-lift` lighter, a little less chroma, its hue
## pulled toward `lit-hue` by `lit-pull`. Each role has two VARIANTS, `value-spread` darker and
## lighter and `hue-spread` degrees either side, which a surface mixes between by a slow world
## noise so a field of one role is never one flat color. A surface may read its own numbers under
## a prefix: the ground its `ground-` depth, keep, pulls, lift and spreads, grass and flowers
## their `grass-` keep, lit pull, lift and spreads (a high sun keeps a lawn green rather than
## lifting it to cream; winter straw spreads from russet to pale straw). A prefixed name the
## sheet's defaults do not list falls back to the plain one. All numbers are the sheet's
## (keyframed, so they follow the sun), none are here. A loose stone on a stated floor is the one
## exception to the pulls: its role is tinted to the floor (PainterSheet.with_floor_stone) and its
## shade and lit steps keep that tint's hue (own_hue_steps), so it stays in the floor's family.

## OKLab chroma per unit of shade-pull (the sheets are tuned against it).
const PULL_CHROMA := 0.085
## A lit step keeps this share of the role's chroma.
const LIT_CHROMA := 0.96
## The lit step's lightness ceiling.
const LIT_MAX_L := 0.985


## [shade0, mid0, lit0, shade1, mid1, lit1] (sRGB Colors) of `role` in `mood` at `elevation`:
## the dark-cool variant first. `prefix` ("ground-", "grass-", "bark-" or "") picks a surface's
## own ramp numbers where the sheet defines them. `derived` (lightness 0 or more) is the middle
## tone to use in place of the role's own, as derived() gives for a dry biome.
## `pull` scales the shade's pull and `shade_lift` adds to its depth (the cliff stone's lighter,
## less violet shade; PainterGroundPaths). `one_hue` gives both variants the middle's hue, so they
## differ in value alone (a far-hue path slot, whose lit step would split two hues apart). A
## floor's tinted role (PainterSheet.keeps_own_hue) takes one hue and own_hue_steps().
static func ramp(
	sheet: Dictionary,
	mood: String,
	role: String,
	elevation: float,
	prefix: String = "",
	derived: Vector3 = Vector3(-1.0, 0.0, 0.0),
	pull: float = 1.0,
	shade_lift: float = 0.0,
	one_hue: bool = false
) -> Array[Color]:
	var base := derived if derived.x >= 0.0 else PainterSheet.tone_lch(sheet, mood, role, elevation)
	var num := func(name: String) -> float:
		var own := prefix + name
		var key := own if own in PainterSheet.DEFAULT_NUMBERS else name
		return PainterSheet.number(sheet, mood, key, elevation)
	var floor_role := PainterSheet.keeps_own_hue(sheet, mood, role)
	var hue_spread: float = 0.0 if one_hue or floor_role else float(num.call("hue-spread"))
	var value_spread: float = num.call("value-spread")
	var shape := {
		"shade-hue": num.call("shade-hue"),
		"shade-pull": float(num.call("shade-pull")) * pull,
		"shade-depth": minf(float(num.call("shade-depth")) + shade_lift, 0.95),
		"shade-keep": num.call("shade-keep"),
		"lit-hue": num.call("lit-hue"),
		"lit-pull": num.call("lit-pull"),
		"lit-lift": num.call("lit-lift"),
	}
	var out: Array[Color] = []
	for variant in 2:
		var side := float(variant) * 2.0 - 1.0
		var lch := Vector3(base.x + side * value_spread, base.y, base.z + side * hue_spread)
		for step: Vector3 in own_hue_steps(lch, shape) if floor_role else steps(lch, shape):
			out.append(PainterSheet.color_of_lch(step))
	return out


## [shade, mid, lit] OKLCH of the middle tone `lch` of a floor's tinted role (a loose stone on a
## stated floor: PainterSheet.keeps_own_hue), all at the middle's hue and chroma: the shade
## `shade-depth` darker, the lit step `lit-lift` lighter. No pull toward the mood's shade or lit
## hue: steps()'s lit turn walks a blue-gray stone through a yellow sun into olive (a dungeon rubble
## top rendered (117, 139, 113) on its (100, 123, 147) body), and the sun's own color still warms
## the lit side when it is drawn (a lit step at 0.85 of the chroma rendered that top a gray cyan,
## (121, 144, 143)). Pure.
static func own_hue_steps(lch: Vector3, shape: Dictionary) -> Array[Vector3]:
	var shade := Vector3(lch.x * float(shape["shade-depth"]), lch.y, lch.z)
	var lit := Vector3(minf(LIT_MAX_L, lch.x + float(shape["lit-lift"])), lch.y, lch.z)
	return [shade, lch, lit]


## The middle tone (OKLCH) of derived role `role` (a key of GroundRoles.DERIVED) in `mood` at
## `elevation`: its base role's tone with the hue turned to `<prefix>-hue`, the chroma times
## `<prefix>-chroma` and the lightness moved by `<prefix>-lift`. Pure.
static func derived(sheet: Dictionary, mood: String, role: String, elevation: float) -> Vector3:
	var spec: Array = GroundRoles.DERIVED[role]
	var base := PainterSheet.tone_lch(sheet, mood, str(spec[0]), elevation)
	var p := str(spec[1])
	var num := func(suffix: String) -> float:
		return PainterSheet.number(sheet, mood, "%s-%s" % [p, suffix], elevation)
	return Vector3(
		clampf(base.x + float(num.call("lift")), 0.05, 0.98),
		base.y * float(num.call("chroma")),
		float(num.call("hue"))
	)


## [shade, mid, lit] OKLCH of the middle tone `lch` under the ramp numbers `shape` (the keys of
## ramp()'s dictionary). Pure.
static func steps(lch: Vector3, shape: Dictionary) -> Array[Vector3]:
	var hb := deg_to_rad(lch.z)
	var hs := deg_to_rad(float(shape["shade-hue"]))
	var pull := float(shape["shade-pull"]) * PULL_CHROMA
	var own := lch.y * float(shape.get("shade-keep", 1.0))
	var sa := own * cos(hb) + pull * cos(hs)
	var sb := own * sin(hb) + pull * sin(hs)
	var shade := Vector3(
		lch.x * float(shape["shade-depth"]),
		Vector2(sa, sb).length(),
		fposmod(rad_to_deg(atan2(sb, sa)), 360.0)
	)
	var turned := lit_turn(lch.z, float(shape["lit-hue"]), float(shape["lit-pull"]))
	var lit := Vector3(
		minf(LIT_MAX_L, lch.x + float(shape["lit-lift"])), lch.y * LIT_CHROMA * turned.y, turned.x
	)
	return [shade, lch, lit]


## The linear-light RGB of `c` as a shader's plain vec3 uniform wants it.
static func linear(c: Color) -> Vector3:
	var lin := c.srgb_to_linear()
	return Vector3(lin.r, lin.g, lin.b)


## `ramp` (six sRGB colors) as six linear vec3s.
static func linear_ramp(colors: Array[Color]) -> PackedVector3Array:
	var out := PackedVector3Array()
	for c in colors:
		out.append(linear(c))
	return out


## The lit step's turn of `hue` toward `target` (degrees) by `amount` (0..1), as (hue, chroma
## share). The two hues are mixed as unit vectors in the OKLab ab plane, never as angles: an angle
## turned the short way round flips side the moment the target passes the point opposite the hue
## (a lilac crown's lit side went from sky blue to salmon in one clock minute while Fey's dawn
## lit-hue swept past it). The vector mix has no such point: as the target crosses the opposite
## hue, the lit hue swings through the role's own hue and the chroma share dips, so the colour moves
## continuously. Up to a target 90 degrees away the share stays 1 and the hue lies within a few
## degrees of an angle turn by `amount`. The share is the mixed vector's length
## over (1 - amount), at most 1: it falls toward 0 only where the two hues nearly cancel. Pure.
static func lit_turn(hue: float, target: float, amount: float) -> Vector2:
	var a := clampf(amount, 0.0, 1.0)
	var mixed := Vector2.from_angle(deg_to_rad(hue)).lerp(Vector2.from_angle(deg_to_rad(target)), a)
	var share := minf(1.0, mixed.length() / maxf(1.0 - a, 0.001))
	if mixed.length() < 1e-6:
		return Vector2(fposmod(hue, 360.0), 0.0)
	return Vector2(fposmod(rad_to_deg(mixed.angle()), 360.0), share)
