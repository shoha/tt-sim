class_name PainterTreeBase
extends RefCounted
## The painted trees' shared helpers: the species dictionary, the stem line, the strand, leaf pad
## and conifer tier masses, the crown envelope and the room fit. Pure functions: masses out, no
## color, no mesh. PainterTreeSkeleton, PainterTreeCrown and PainterTreeGrowth build the trees
## with them; `PainterTreeGrowth.tree()` is the generator entry.
##
## Context axes of a tree, each valid along its whole range:
##   age       0 whip .. 0.3 young .. 0.6 mature (fullest) .. 1 old: limbs LOST (snags), a dead
##             top or stag-headed limb above the leaf, heavier limbs, flared base, a hollow
##   openness  0 forest-grown (tall clean bole with stubs, high narrow crown, limbs angled up)
##             .. 1 open-grown (short bole, low heavy spreading limbs, crown wider than tall)
##   lean      Vector2: the stem leans that way and the whole crown goes with it
##   side      Vector2: the crown reaches further that way and less the other
##   vigor    pad size and how many side branches a limb carries
##   room      8 floats (optional): free radius per compass sector; in a closed stand a limb
##             reaches into a gap and stops where it meets the neighbor
## A tree GROWS along age: all random draws are taken up front and every limb has a fixed
## place and birth age, so a small change of any axis is a small change of the tree.
## Wind: a limb and everything it carries share one phase, and a strand's weight rises from
## the stem's to the pad's along its length (params.wind .. params.wind_tip).

const W_PAD: float = 0.6


## A form number: `props[key]` read as a float (a number or its text), else `fallback`.
static func num(props: Dictionary, key: String, fallback: float) -> float:
	if not props.has(key):
		return fallback
	var text := str(props[key])
	return text.to_float() if text.is_valid_float() else fallback


## The species dictionary of a form row's `props`: every form number with its default.
static func species_of(props: Dictionary) -> Dictionary:
	return {
		"height": num(props, "height", 8.0),
		"spread": num(props, "spread", 0.6),
		"girth": num(props, "girth", 0.4),
		"limbs": num(props, "limbs", 6.0),
		"limb_angle": num(props, "limb-angle", 55.0),
		"leader": num(props, "leader", 0.5),
		"clump": num(props, "clump", 1.0),
		"clump_flat": num(props, "clump-flat", 0.8),
		"droop": num(props, "droop", 0.2),
		"weep": num(props, "weep", 0.0),
		"vigor": num(props, "vigor", num(props, "vigour", 0.85)),
		"crook": num(props, "crook", 0.4),
		"bole": num(props, "bole", 1.0),
		"widest": num(props, "widest", 0.35),
		"top": num(props, "top", 2.0),
		"dense": num(props, "dense", 0.4),
		"tiers": num(props, "tiers", 8.0),
		"plates": num(props, "plates", 0.0)
	}


static func _stem_at(y: float, h: float, lean: Vector2, wob: Vector2, amp: float) -> Vector3:
	var u: float = y / maxf(h, 0.01)
	var off: Vector2 = lean * h * 0.55 * pow(maxf(u, 0.0), 1.25)
	off += Vector2(sin(u * 5.0 + wob.x), sin(u * 4.1 + wob.y)) * amp * minf(u, 1.2)
	return Vector3(off.x, y, off.y)


static func _strand(
	pts: PackedVector3Array, radii: PackedFloat32Array, phase: float, w0: float, w1: float
) -> PainterTreeMass:
	return PainterTreeMass.make(
		PainterTreeMass.Shape.STRAND,
		Transform3D.IDENTITY,
		Vector3.ONE,
		PainterTreeMass.Role.BARK,
		{
			"pts": pts,
			"radii": radii,
			"level": 1,
			"spacing": 0.26,
			"wind": w0,
			"wind_tip": w1,
			"phase": phase
		}
	)


static func _pad(
	c: Vector3, r: Vector3, form: int, center: Vector3, phase: float, hang: bool
) -> PainterTreeMass:
	var params: Dictionary = {
		"form": form, "center": center, "spacing": 0.4, "wind": W_PAD, "phase": phase
	}
	if hang:
		params["grain"] = Vector3.DOWN
	return PainterTreeMass.make(
		PainterTreeMass.Shape.ELLIPSOID,
		Transform3D(Basis.IDENTITY, c),
		r,
		PainterTreeMass.Role.LEAF,
		params
	)


## The crown's profile: radius (0..1) at height v (0 crown base .. 1 top). `widest` is where
## it is widest, `top_p` the roundness above that (1 a cone, 2 a dome, 3.5 a flat-topped box).
static func _env(v: float, widest: float, top_p: float, base_r: float) -> float:
	if v < widest:
		var t: float = v / maxf(widest, 0.01)
		return lerpf(base_r, 1.0, t * (2.0 - t))
	var s: float = clampf((v - widest) / maxf(1.0 - widest, 0.01), 0.0, 1.0)
	return pow(maxf(1.0 - pow(s, top_p), 0.0), 1.0 / top_p)


## In a closed stand a limb takes the room there is: it reaches into a gap and stops where
## the neighbor's crown begins. Open-grown trees ignore their neighbors.
static func _fit_room(reach: float, az: float, room: PackedFloat32Array, open: float) -> float:
	if room.size() != 8:
		return reach
	var f: float = fposmod(az, TAU) / TAU * 8.0
	var i0: int = int(f) % 8
	var r: float = lerpf(room[i0], room[(i0 + 1) % 8], f - floorf(f))
	var closed_reach: float = clampf(r * 1.12, reach * 0.55, reach * 1.75)
	return lerpf(closed_reach, reach, smoothstep(0.35, 0.85, open))


static func _tier(
	c: Vector3,
	basis: Basis,
	r: Vector3,
	form: int,
	center: Vector3,
	apex: Vector3,
	droop: float,
	phase: float,
	frond: float = 1.0
) -> PainterTreeMass:
	return PainterTreeMass.make(
		PainterTreeMass.Shape.ELLIPSOID,
		Transform3D(basis, c),
		r,
		PainterTreeMass.Role.LEAF,
		{
			"form": form,
			"center": center,
			"spacing": 0.4,
			"wind": 0.45,
			"phase": phase,
			"evergreen": 1.0,
			"frond": frond,
			"radial": apex,
			"droop": droop
		}
	)
