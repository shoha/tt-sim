class_name DriverSliceShape
extends RefCounted

## The driver deformed into one figure's rest shape: the families' proportion field (a port of
## the Python prototype's cd.Shape). Each bone gets an affine map scaled along and across its own
## axis (length, width, depth) or uniformly (head, hands, feet); joint heads chain through the
## parent's map; vertices blend the maps by skin weight; the field's displacement is smoothed
## over the driver surface (smooth_passes), refitted edge by edge where the blend folds it
## (fit_mu: _fit_edges), and a uniform scale sets the height with the floor at y = 0.

## The edge fit's conjugate gradient (_fit_edges): at most this many iterations, stopping when the
## squared residual summed over the vertices falls under the tolerance (140-180
## iterations on the families, about 70 ms).
const FIT_ITERATIONS := 400
const FIT_TOLERANCE := 1e-14
const MEMO_SIZE := 64

static var _memo: Dictionary = {}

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


## A shape is never changed after it is built, so figures with the same parameters share one: the
## edge fit costs about 80 ms a shape. Emptied when it holds MEMO_SIZE (a crowd of distinct dials).
static func build(slice: DriverSliceData, params: Dictionary) -> DriverSliceShape:
	var key := "%d %s" % [slice.get_instance_id(), var_to_str(params)]
	if _memo.has(key):
		return _memo[key]
	var shape := DriverSliceShape.new()
	shape.data = slice
	shape._build(params)
	if _memo.size() >= MEMO_SIZE:
		_memo.clear()
	_memo[key] = shape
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
	var mu := float(data.index.get("fit_mu", 0.0))
	if mu > 0.0:
		vn = _fit_edges(vn, hn, tn, mu)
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


## The shape refitted to its bone maps edge by edge (cd.fit_edges, the Python original, says why):
## the positions whose edges best match each edge's mean blended linear map applied to the neutral
## edge, held to the blended shape `vn` by `mu`, by conjugate gradient from `vn`; the bones (`hn`,
## `tn`, shifted in place) follow the skin they weight.
func _fit_edges(
	vn: PackedVector3Array, hn: PackedVector3Array, tn: PackedVector3Array, mu: float
) -> PackedVector3Array:
	var v0 := data.drv_v
	var n := v0.size()
	var m: Array[Basis] = []
	m.resize(n)
	for vi in n:
		var acc := Basis(Vector3.ZERO, Vector3.ZERO, Vector3.ZERO)
		for k in 6:
			var w := data.drv_ww[6 * vi + k]
			if w > 0.0:
				var bs := s[data.drv_wi[6 * vi + k]]
				acc = Basis(acc.x + bs.x * w, acc.y + bs.y * w, acc.z + bs.z * w)
		m[vi] = acc
	var nbr: Array = data._cached("drv_neighbors", _neighbors)
	var b := PackedVector3Array()
	b.resize(n)
	for i in n:
		var js: PackedInt32Array = nbr[i]
		var e := Vector3.ZERO
		for j in js:
			var mm := Basis(m[i].x + m[j].x, m[i].y + m[j].y, m[i].z + m[j].z)
			e += (mm * (v0[j] - v0[i])) * 0.5
		b[i] = vn[i] * mu - e
	var x := vn.duplicate()
	var r := _sub(b, _screened(nbr, x, mu))
	var p := r.duplicate()
	var rr := _dots(r, r)
	for _it in FIT_ITERATIONS:
		if rr.x + rr.y + rr.z < FIT_TOLERANCE:
			break
		var ap := _screened(nbr, p, mu)
		var pap := _dots(p, ap)
		var alpha := Vector3(_ratio(rr.x, pap.x), _ratio(rr.y, pap.y), _ratio(rr.z, pap.z))
		var rr2 := Vector3.ZERO
		for i in n:
			x[i] += alpha * p[i]
			r[i] -= alpha * ap[i]
			rr2 += r[i] * r[i]
		var beta := Vector3(_ratio(rr2.x, rr.x), _ratio(rr2.y, rr.y), _ratio(rr2.z, rr.z))
		rr = rr2
		for i in n:
			p[i] = r[i] + beta * p[i]
	# each bone by the mean move of the skin it weights (weight squared); one weighting none by its
	# parent's (parents come first)
	var nb := data.bones.size()
	var num := PackedVector3Array()
	num.resize(nb)
	var den := PackedFloat32Array()
	den.resize(nb)
	for vi in n:
		var d := x[vi] - vn[vi]
		for k in 6:
			var w := data.drv_ww[6 * vi + k]
			if w > 0.0:
				var j := data.drv_wi[6 * vi + k]
				num[j] += d * w * w
				den[j] += w * w
	var shift := PackedVector3Array()
	shift.resize(nb)
	for i in nb:
		var par := data.parents[i]
		if den[i] > 1e-9:
			shift[i] = num[i] / den[i]
		elif par >= 0:
			shift[i] = shift[par]
		hn[i] += shift[i]
		tn[i] += shift[i]
	return x


## Each driver vertex's neighbors along the faces' edges.
func _neighbors() -> Array:
	var sets := []
	sets.resize(data.drv_v.size())
	for i in sets.size():
		sets[i] = {}
	var f := data.drv_f
	for k in range(0, f.size(), 3):
		for a in 3:
			var i := f[k + a]
			var j := f[k + (a + 1) % 3]
			sets[i][j] = true
			sets[j][i] = true
	var out := []
	for st in sets:
		out.append(PackedInt32Array(st.keys()))
	return out


## (deg + mu) z_i - sum of z over i's neighbors: the screened system's matrix applied to z.
static func _screened(nbr: Array, z: PackedVector3Array, mu: float) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.resize(z.size())
	for i in z.size():
		var js: PackedInt32Array = nbr[i]
		var acc := z[i] * (js.size() + mu)
		for j in js:
			acc -= z[j]
		out[i] = acc
	return out


static func _sub(a: PackedVector3Array, b: PackedVector3Array) -> PackedVector3Array:
	var out := a.duplicate()
	for i in out.size():
		out[i] -= b[i]
	return out


static func _dots(a: PackedVector3Array, b: PackedVector3Array) -> Vector3:
	var acc := Vector3.ZERO
	for i in a.size():
		acc += a[i] * b[i]
	return acc


static func _ratio(a: float, b: float) -> float:
	return a / b if absf(b) > 1e-30 else 0.0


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


## Columns: across (width), along the bone, across (depth); as the Python prototype's cd.bone_frame.
static func bone_frame(head: Vector3, tail: Vector3) -> Basis:
	var u := tail - head
	u = u.normalized() if u.length() > 1e-9 else Vector3.UP
	var ref := Vector3(0, 0, 1) if absf(u.z) < 0.9 else Vector3(1, 0, 0)
	var x := u.cross(ref).normalized()
	if x.x < 0.0 and absf(u.y) > 0.5:
		x = -x
	var z := x.cross(u)
	return Basis(x, u, z)
