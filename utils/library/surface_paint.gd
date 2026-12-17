class_name SurfacePaint
extends RefCounted

## A surface's stated paint: how the painted ground draws a surface when the surface says so
## itself, instead of the ground reading the surface's id (docs/systems/library.md "Surfaces").
## Pure functions, no scene tree.
##
## The model. A library surface's `surface.json` may carry a `paint` block:
##   {"role": "floor", "kind": "<pattern kind>", "tones": [[r, g, b]] or [[r, g, b], [r, g, b]],
##    "scale_m": <number>}
## `role` says which part of the painted ground draws it: `floor`, a floor laid wall to wall (an
## indoor room's), which paints in the ground's path slots (GroundRoles role `path`). `kind` is the
## pattern (a name in GroundRoles.PATH_KINDS; an unknown one draws as the plain band). `tones` is
## one or two LINEAR colours: the floor's middle tone, or a two-tone pattern's two (the chequer's
## dark and light tile). The painted ground draws exactly these under the mood's light
## (PainterGroundPaths.tones): it does not pull them toward the sheet's path tone. `scale_m` is the
## pattern's size in meters (a chequer tile's side, an ashlar course, a board's width, a slab's
## width, the earth's patch). No other key is read. The block is optional; a surface without it
## paints by the word rules of GroundRoles, as every outdoor surface does.
##
## plantgen's library check accepts the same shape and rejects any other, so a block that reaches
## tt-sim from core is well formed; checked() still guards a user library's.

## The roles a block may state.
const ROLES: Array[String] = ["floor"]
const KEYS: Array[String] = ["role", "kind", "tones", "scale_m"]
## The largest pattern size a block may state (meters).
const MAX_SCALE_M := 16.0
const MAX_TEXT := 32


## The block `value` (a surface.json's `paint`) as {role, kind, tones: Array of Color (linear),
## scale_m}, or {} when it is not one: then a warning naming `where` is appended to `warnings`.
## Pure.
static func checked(value: Variant, where: String, warnings: Array) -> Dictionary:
	if value == null:
		return {}
	var bad := func(why: String) -> Dictionary:
		warnings.append("%s: paint %s (ignored)" % [where, why])
		return {}
	if not value is Dictionary:
		return bad.call("is not an object")
	var data: Dictionary = value
	for key: Variant in data:
		if not str(key) in KEYS:
			return bad.call("has an unknown key '%s'" % str(key).left(MAX_TEXT))
	var role: Variant = data.get("role")
	if not role is String or not role in ROLES:
		return bad.call("role must be one of %s" % [ROLES])
	var kind: Variant = data.get("kind")
	if not kind is String or (kind as String).is_empty() or (kind as String).length() > MAX_TEXT:
		return bad.call("kind must be a name")
	var scale: Variant = data.get("scale_m")
	if not (scale is float or scale is int) or not (float(scale) > 0.0 and scale <= MAX_SCALE_M):
		return bad.call("scale_m must be above 0 and at most %s" % MAX_SCALE_M)
	var raw: Variant = data.get("tones")
	if not raw is Array or not (raw as Array).size() in [1, 2]:
		return bad.call("tones must be one or two colours")
	var tones: Array[Color] = []
	for tone: Variant in raw:
		if not _is_colour(tone):
			return bad.call("tones must be three numbers from 0 to 1 each")
		tones.append(Color(float(tone[0]), float(tone[1]), float(tone[2])))
	return {"role": role, "kind": kind, "tones": tones, "scale_m": float(scale)}


## The block `paint` (checked()'s form) as the plain JSON shape a palette entry stores. Pure.
static func to_json(paint: Dictionary) -> Dictionary:
	var tones: Array = []
	for tone: Color in paint["tones"]:
		tones.append([tone.r, tone.g, tone.b])
	return {
		"role": paint["role"], "kind": paint["kind"], "tones": tones, "scale_m": paint["scale_m"]
	}


static func _is_colour(value: Variant) -> bool:
	if not value is Array or (value as Array).size() != 3:
		return false
	for part: Variant in value:
		if not (part is float or part is int) or not is_finite(float(part)):
			return false
		if float(part) < 0.0 or float(part) > 1.0:
			return false
	return true
