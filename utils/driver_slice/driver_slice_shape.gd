class_name DriverSliceShape
extends RefCounted

## The driver deformed into one figure's rest shape: the families' proportion field (a port of
## the spike's cd.Shape). Each bone gets an affine map scaled along and across its own axis
## (length, width, depth) or uniformly (head, hands, feet); joint heads chain through the parent's
## map; vertices blend the maps by skin weight; the field's displacement is smoothed over the
## driver surface (smooth_passes), and a uniform scale sets the height with the floor at y = 0.

var data: DriverSliceData
## Rest vertices, bone heads and tails of this figure.
var v: PackedVector3Array = PackedVector3Array()
var h: PackedVector3Array = PackedVector3Array()
var t: PackedVector3Array = PackedVector3Array()
## Each bone's linear map, height scale included (carries accent parts and offsets).
var s: Array[Basis] = []
var height_scale := 1.0
var floor_y := 0.0


## Family weights ({"Storybook": 0.5, "Hulking": 0.5}, summing to 1) as one parameter set;
## `extra` multiplies factors (the player's dials).
static func mix_params(
	slice: DriverSliceData, weights: Dictionary, extra: Dictionary = {}
) -> Dictionary:
	var families: Dictionary = slice.index["families"]
	# A name outside the table ("Neutral") is the driver as it is, at its own height.
	var neutral: Dictionary = slice.index["neutral"].duplicate()
	neutral["height"] = float(slice.index.get("neutral_height", 0.0))
	var out := {"height": 0.0}
	for k in neutral:
		out[k] = 0.0
	for fam in weights:
		var w := float(weights[fam])
		var table: Dictionary = families.get(fam, neutral)
		for k in out:
			out[k] += w * float(table.get(k, neutral.get(k, 0.0)))
	for k in extra:
		out[k] = float(out.get(k, 1.0)) * float(extra[k])
	return out


static func build(slice: DriverSliceData, params: Dictionary) -> DriverSliceShape:
	var shape := DriverSliceShape.new()
	shape.data = slice
	shape._build(params)
	return shape


func _build(params: Dictionary) -> void:
	var nb := data.bones.size()
	var h0 := data.drv_h
	var t0 := data.drv_t
	s.resize(nb)
	var hn := PackedVector3Array()
	var tn := PackedVector3Array()
	hn.resize(nb)
	tn.resize(nb)
	for i in nb:
		s[i] = _bone_map(params, i, h0[i], t0[i])
		var p := data.parents[i]
		hn[i] = h0[i] if p < 0 else hn[p] + s[p] * (h0[i] - h0[p])
		tn[i] = hn[i] + s[i] * (t0[i] - h0[i])
	var v0 := data.drv_v
	var vn := PackedVector3Array()
	vn.resize(v0.size())
	for vi in v0.size():
		var acc := Vector3.ZERO
		for k in 6:
			var j := data.drv_wi[6 * vi + k]
			var w := data.drv_ww[6 * vi + k]
			if w > 0.0:
				acc += (hn[j] + s[j] * (v0[vi] - h0[j])) * w
		vn[vi] = acc
	var passes := int(data.index.get("smooth_passes", 0))
	if passes > 0:
		var lap := data.sparse("lap")
		var d := PackedVector3Array()
		d.resize(vn.size())
		for vi in vn.size():
			d[vi] = vn[vi] - v0[vi]
		for _k in passes:
			d = DriverSliceData.apply(lap, d, d.size())
		for vi in vn.size():
			vn[vi] = v0[vi] + d[vi]
	var lo := INF
	var hi := -INF
	for p in vn:
		lo = minf(lo, p.y)
		hi = maxf(hi, p.y)
	floor_y = lo
	var target := float(params.get("height", 0.0))
	height_scale = target / (hi - lo) if target > 0.0 else 1.0
	v = _fix(vn)
	h = _fix(hn)
	t = _fix(tn)
	for i in nb:
		s[i] = s[i] * height_scale


func _fix(points: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(points.size())
	for i in points.size():
		var p := points[i]
		out[i] = Vector3(p.x, p.y - floor_y, p.z) * height_scale
	return out


## Points authored on the neutral driver, carried by one bone's map (an accent part).
func carry(bone: int, points: PackedVector3Array) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(points.size())
	for i in points.size():
		out[i] = h[bone] + s[bone] * (points[i] - data.drv_h[bone])
	return out


## Points bound to the driver (a garment's or the test base's): each at its driver triangle's
## barycentric point plus its offset in the triangle's (e1, e2, n) frame, on this shape.
func bound(
	tri: PackedInt32Array, bary: PackedVector3Array, off: PackedVector3Array
) -> PackedVector3Array:
	return bound_on(v, data.drv_f, tri, bary, off)


## Points bound to any surface (`verts`, counter-clockwise `faces`) the same way: the driver, or
## the test base for garments bound to it.
static func bound_on(
	verts: PackedVector3Array,
	faces: PackedInt32Array,
	tri: PackedInt32Array,
	bary: PackedVector3Array,
	off: PackedVector3Array
) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(tri.size())
	for i in tri.size():
		var a := verts[faces[3 * tri[i]]]
		var b := verts[faces[3 * tri[i] + 1]]
		var c := verts[faces[3 * tri[i] + 2]]
		var e1 := (b - a).normalized()
		var n := (b - a).cross(c - a).normalized()
		var e2 := n.cross(e1)
		var w := bary[i]
		out[i] = a * w.x + b * w.y + c * w.z + e1 * off[i].x + e2 * off[i].y + n * off[i].z
	return out


func _bone_map(params: Dictionary, i: int, head: Vector3, tail: Vector3) -> Basis:
	var sc := _bone_scales(params, i)
	if sc.x == sc.y and sc.y == sc.z:
		return Basis.from_scale(sc)
	var r := bone_frame(head, tail)
	return r * Basis.from_scale(sc) * r.transposed()


func _bone_scales(params: Dictionary, i: int) -> Vector3:
	var g := data.groups[i]
	var name := data.bones[i]
	match g:
		"head":
			return Vector3.ONE * float(params["head"])
		"hand":
			return Vector3.ONE * float(params["hand"])
		"foot":
			return Vector3.ONE * float(params["foot"])
		"neck":
			var hs := sqrt(float(params["head"]))
			return Vector3(hs, float(params["neck"]), hs)
		"upperarm", "lowerarm":
			return _sym(params["arm_g"], params["arm_len"])
		"thigh", "calf":
			return _sym(params["leg_g"], params["leg_len"])
	if name == "clavicle_l" or name == "clavicle_r":
		return _sym(params["chest_d"], params["chest_w"])
	match g:
		"chest":
			return Vector3(params["chest_w"], params["torso_len"], params["chest_d"])
		"belly":
			return Vector3(params["belly_w"], params["torso_len"], params["belly_d"])
		"hips":
			return Vector3(params["hips_w"], params["torso_len"], params["hips_d"])
	return Vector3.ONE


static func _sym(across: float, along: float) -> Vector3:
	return Vector3(across, along, across)


## Columns: across (width), along the bone, across (depth); as the spike's cd.bone_frame.
static func bone_frame(head: Vector3, tail: Vector3) -> Basis:
	var u := tail - head
	u = u.normalized() if u.length() > 1e-9 else Vector3.UP
	var ref := Vector3(0, 0, 1) if absf(u.z) < 0.9 else Vector3(1, 0, 0)
	var x := u.cross(ref).normalized()
	if x.x < 0.0 and absf(u.y) > 0.5:
		x = -x
	var z := x.cross(u)
	return Basis(x, u, z)
