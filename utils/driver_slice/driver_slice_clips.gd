class_name DriverSliceClips
extends RefCounted

## Retargets the exported clips onto one figure's shape and bakes them into an AnimationLibrary
## for its Skeleton3D (bones rest with an identity basis, so a bone's global rotation is its world
## delta). A port of the Python prototype's retarget.py, plus the correction layer measured on it:
## - rest alignment by chain: only the upper arms and thighs are turned from the driver's A-pose
##   onto the source's T-pose, and their descendants inherit that turn;
## - Rw_b(t) = delta_b(t) * D_b, the source's world delta (exported in the kit frame) after D_b;
## - the pelvis translation scaled by the ratio of pelvis heights;
## - arm swing: an upper arm whose forearm or hand enters a trunk ellipsoid (chest, belly, hips,
##   sized from this figure's own driver vertices, carried by their bones) swings away along the
##   ellipsoid's normal until 1 cm clear (mesh tests would be exact; ellipsoids are the cheap form);
## - fist contact goal: each fist (the mitten accent, as a sphere fitted on this figure) is kept
##   FIST_CLEARANCE outside every trunk ellipsoid and the accent head's (the part that varies
##   most between families, and where a guard holds its fists) by a two-bone IK reach (upper
##   arm and forearm turn, the elbow stays in the clip's plane, the hand keeps its world
##   orientation). The push runs along the proxy's normal, which moves a guard's fist sideways
##   to the temple; keeping a clip's intent needs a push direction of its own. The swing
##   owns the forearm and the goal owns the fist: a swing to clear fists held at the chest
##   (Punch_Cross) throws the arm sideways and still does not clear them (measured);
## - ground lock: the pelvis moves so the lowest sampled body point, or the planted foot's sole
##   (the foot with the lower ankle), is on the floor;
## - foot IK: a sole still below the floor (on short legs the source's swing does not lift a
##   long foot clear: Stout's toe dipped 13 cm under and the lock lifted the whole body) lifts
##   its ankle by the same two-bone reach, the foot keeping its world orientation.

const SAMPLE_STRIDE := 4
const GROUND_STRIDE := 4
## Every ARM_STRIDE-th forearm and hand vertex is tested against the trunk.
const ARM_STRIDE := 2
## How near (meters) a forearm or hand joint must come to a trunk ellipsoid before the arm's
## vertices are tested: more than a forearm's or a fist's half-thickness on any family.
const ARM_REACH := 0.12
const CLEARANCE := 0.01
const SWING_STEPS := 8
const SWING_MAX := 1.6
## Gap (meters) kept between a fist's sphere and the trunk ellipsoids, and IK passes per frame
## (a goal pushed out of one ellipsoid may land in another).
const FIST_CLEARANCE := 0.01
const FIST_PASSES := 3
## The accent head's proxy: its bounding ellipsoid shrunk to sit on the face rather than past
## the tapered jaw.
const HEAD_PROXY_SCALE := 0.95
const TRUNK := {"chest": "spine_03", "belly": "spine_02", "hips": "pelvis"}
const NOT_INHERITED := ["Root", "pelvis", "spine_01", "spine_02", "spine_03"]

## Off bakes the clips without the fist goal (before/after probes).
static var fist_goal := true
## Off bakes without foot IK: the ground lock then takes the lowest point of either foot.
static var foot_ik := true

var shape: DriverSliceShape
var data: DriverSliceData
var d: Array[Basis] = []
var hip_ratio := 1.0
var opts: Dictionary = {}
## Per clip: frames, frames corrected by the arm swing, the largest swing (degrees) and the
## ground offsets' range (meters).
var report: Dictionary = {}

var _ground_samples := PackedInt32Array()
var _arm_samples := {}
var _ellipsoids: Array = []
var _in_arm := {}
## Per side: the fist sphere ({"c": center in the figure's rest frame, "r": radius}) and the arm
## bones (upper arm, forearm, hand) with, per bone, which of them it descends from.
var _fist := {}
## What a fist keeps clear of: the trunk ellipsoids and the accent head's.
var _fist_proxies: Array = []
var _chain := {}
## Per side: the leg as a _reach chain (thigh, calf, foot) and the foot's vertices.
var _leg := {}
var _foot_samples := {}
var _foot_reach := {}
## The surface the corrections sample (ground, feet, forearms, trunk ellipsoids): the figure's
## drawn skin when make() is given it, else the driver. Rest positions on this figure, _k bones
## and weights per vertex, and each vertex's region. Contacts are between the figure's own
## volumes (DESIGN.md rule 4): a base thicker than the driver keeps the arms out of its own trunk,
## and feet bigger than the driver's stand on the floor.
var _rest := PackedVector3Array()
var _wi := PackedInt32Array()
var _ww := PackedFloat32Array()
var _k := 6
var _regions := PackedStringArray()
## Finger bone -> the rotation taking the source's rest joint frame onto this figure's (see
## joint_maps); empty for an export without the source's joint heads (src_head).
var _joint_a := {}


## `opts` is the figure's recipe (head_style, mitten_scale pick the parts the fist and head
## proxies are fitted to) or, for probes, `proxy_source: "driver"`: proxies fitted to the
## driver's own head and hand regions under the family's shape, independent of the placeholder
## accents. `skin`: the figure's drawn skin ({"v": rest vertices on this figure, "bi", "bw": 4
## bones and weights per vertex, "faces": the faces drawing it}); empty, the driver is sampled.
static func make(
	fig_shape: DriverSliceShape, opts: Dictionary = {}, skin: Dictionary = {}
) -> DriverSliceClips:
	var clips := DriverSliceClips.new()
	clips.shape = fig_shape
	clips.data = fig_shape.data
	clips.opts = opts
	clips._sample(skin)
	clips._prepare()
	return clips


## Sets the sampled surface (_rest, _wi, _ww, _k, _regions): `skin`'s vertices that its faces
## use, each in the region of its most weighted bone; else the driver's, in its dominant region.
func _sample(skin: Dictionary) -> void:
	if skin.is_empty():
		_rest = shape.v
		_wi = data.drv_wi
		_ww = data.drv_ww
		_k = 6
		_regions.resize(_rest.size())
		for vi in _rest.size():
			_regions[vi] = data.region_name(data.drv_dom_region[vi])
		return
	_rest = skin["v"]
	_wi = skin["bi"]
	_ww = skin["bw"]
	_k = 4
	var bone_regions: Array = data.index.get("bone_regions", [])
	if bone_regions.is_empty():
		# an export without bone_regions: each bone in the region of the driver vertices it
		# weights most (drv_dom_region is the region of a vertex's most weighted bone)
		bone_regions.resize(data.bones.size())
		bone_regions.fill("")
		for vi in data.drv_v.size():
			var best := 0
			for k in 6:
				if data.drv_ww[6 * vi + k] > data.drv_ww[6 * vi + best]:
					best = k
			bone_regions[data.drv_wi[6 * vi + best]] = data.region_name(data.drv_dom_region[vi])
	var used := PackedByteArray()
	used.resize(_rest.size())
	for f in PackedInt32Array(skin["faces"]):
		used[f] = 1
	_regions.resize(_rest.size())
	for vi in _rest.size():
		if used[vi] == 0:
			_regions[vi] = ""  # not drawn (the visible body's hidden head and hands)
			continue
		var best := 0
		for k in 4:
			if _ww[4 * vi + k] > _ww[4 * vi + best]:
				best = k
		var j := _wi[4 * vi + best]
		_regions[vi] = String(bone_regions[j]) if j < bone_regions.size() else ""


func _prepare() -> void:
	var nb := data.bones.size()
	var src_dir := data.vec3("src_dir")
	var roots: Array = data.index["chain_roots"]
	d.resize(nb)
	for i in nb:
		d[i] = Basis.IDENTITY
		var name := data.bones[i]
		var p := data.parents[i]
		if name in roots:
			var tgt := shape.t[i] - shape.h[i]
			if tgt.length() > 1e-6 and src_dir[i].length() > 1e-6:
				d[i] = Basis(Quaternion(tgt.normalized(), src_dir[i].normalized()))
		elif p >= 0 and not (data.bones[p] in NOT_INHERITED):
			d[i] = d[p]
	_joint_a = joint_maps(data, shape)
	var pelvis := int(data.bone_index["pelvis"])
	hip_ratio = shape.h[pelvis].y / float(data.index["src_pelvis_height"])
	for side in ["l", "r"]:
		var up := int(data.bone_index["upperarm_" + side])
		var arm := PackedByteArray()
		arm.resize(nb)
		for i in nb:
			var j := i
			while j >= 0 and j != up:
				j = data.parents[j]
			arm[i] = 1 if j == up else 0
		_in_arm[side] = arm
	var trunk_pts := {"chest": [], "belly": [], "hips": []}
	var arm_pts := {"l": PackedInt32Array(), "r": PackedInt32Array()}
	var left := PackedInt32Array()
	var right := PackedInt32Array()
	var foot_l := PackedInt32Array()
	var foot_r := PackedInt32Array()
	# A skin denser than the driver is sampled at the driver's density: every thin-th vertex (the
	# scripted base's skin has 3.3 times the driver's vertices; sampled whole, a Toy figure's
	# spawn clip baked in 45 ms instead of 16 to 26).
	var drawn := 0
	for region in _regions:
		if region != "":
			drawn += 1
	var thin := maxi(1, roundi(float(drawn) / data.drv_v.size()))
	for vi in _rest.size():
		var region := _regions[vi]
		if region == "" or vi % thin != 0:
			continue
		if region == "foot_l":
			foot_l.append(vi)
		elif region == "foot_r":
			foot_r.append(vi)
		elif vi % (SAMPLE_STRIDE * thin) == 0 or region == "head":
			_ground_samples.append(vi)
		if trunk_pts.has(region):
			(trunk_pts[region] as Array).append(_rest[vi])
		if vi % (ARM_STRIDE * thin) != 0:
			continue
		if region == "lowerarm_l":
			left.append(vi)
		elif region == "lowerarm_r":
			right.append(vi)
	arm_pts["l"] = left
	arm_pts["r"] = right
	_foot_samples = {"l": foot_l, "r": foot_r}
	_arm_samples = arm_pts
	for region in TRUNK:
		var pts := PackedVector3Array(trunk_pts[region])
		_ellipsoids.append(_fit_ellipsoid(pts, int(data.bone_index[TRUNK[region]])))
	_fist_proxies = _ellipsoids.duplicate()
	var head := int(data.bone_index["head"])
	if _shipped_proxies():
		var tb: Dictionary = data.index["test_base"]
		var style := String(opts.get("head_style", "round"))
		var hp: Dictionary = tb["proxies"]["head"].get(style, tb["proxies"]["head"]["round"])
		_fist_proxies.append(_carry_proxy(hp))
	elif _driver_proxies():
		var head_pts := PackedVector3Array()
		for vi in shape.v.size():
			if data.region_name(data.drv_dom_region[vi]) == "head":
				head_pts.append(shape.v[vi])
		_fist_proxies.append(_fit_ellipsoid(head_pts, head))
	else:
		for a in data.accents_for(opts):
			if String(a["name"]) == "head":
				var pts := shape.carry(head, data.accent_rest(a, opts))
				var fitted := _fit_ellipsoid(pts, head, 0.0)
				# Its sides taper toward the jaw; the box's ellipsoid would bulge past the chin.
				fitted["r"] = Vector3(fitted["r"]) * HEAD_PROXY_SCALE
				_fist_proxies.append(fitted)
	for side in ["l", "r"]:
		_fist[side] = _fit_fist(side)
		_chain[side] = _make_chain("upperarm_" + side, "lowerarm_" + side, "hand_" + side)
		_leg[side] = _make_chain("thigh_" + side, "calf_" + side, "foot_" + side)
		# Only the foot's underside (below half the ankle's height at rest) can be its lowest point
		# within the angles a foot turns through.
		var ankle := shape.h[int(_leg[side]["hd"])]
		var reach := 0.0
		var under := PackedInt32Array()
		for vi in _foot_samples[side]:
			reach = maxf(reach, _rest[vi].distance_to(ankle))
			if _rest[vi].y < 0.5 * ankle.y:
				under.append(vi)
		_foot_reach[side] = reach
		_foot_samples[side] = under


## A two-bone chain for _reach: the three bones and, per bone, which of them it descends from.
func _make_chain(up_name: String, lo_name: String, hd_name: String) -> Dictionary:
	var nb := data.bones.size()
	var up := int(data.bone_index[up_name])
	var lo := int(data.bone_index[lo_name])
	var hd := int(data.bone_index[hd_name])
	var under_up := PackedByteArray()
	var under_lo := PackedByteArray()
	var under_hd := PackedByteArray()
	under_up.resize(nb)
	under_lo.resize(nb)
	under_hd.resize(nb)
	for i in nb:
		under_up[i] = 1 if _descends(i, up) else 0
		under_lo[i] = 1 if _descends(i, lo) else 0
		under_hd[i] = 1 if _descends(i, hd) else 0
	return {
		"up": up, "lo": lo, "hd": hd,
		"under_up": under_up, "under_lo": under_lo, "under_hd": under_hd,
	}


func _descends(i: int, ancestor: int) -> bool:
	var j := i
	while j >= 0 and j != ancestor:
		j = data.parents[j]
	return j == ancestor


func _driver_proxies() -> bool:
	return String(opts.get("proxy_source", "accent")) == "driver"


## A test-base figure uses the contact proxies its mesh ships (section 13: authored with the
## parts, not fitted at runtime).
func _shipped_proxies() -> bool:
	return String(opts.get("base", "driver")) == "test" and not _driver_proxies()


## A shipped proxy ({"c": neutral-frame center, "r": radii or radius, "bone"}) carried by its
## bone's map onto this figure: the center carried, each radius as the carried length of that
## axis. Returns {"c", "r", "bone"} with r a Vector3 (an ellipsoid) or a float (a sphere).
func _carry_proxy(p: Dictionary) -> Dictionary:
	var bone := int(data.bone_index[String(p["bone"])])
	var c := Vector3(p["c"][0], p["c"][1], p["c"][2])
	var pts := PackedVector3Array([c])
	var radii := Vector3.ZERO
	if p["r"] is float:
		radii = Vector3.ONE * float(p["r"])
	else:
		radii = Vector3(p["r"][0], p["r"][1], p["r"][2])
	pts.append_array(
		[c + Vector3(radii.x, 0, 0), c + Vector3(0, radii.y, 0), c + Vector3(0, 0, radii.z)]
	)
	var q := shape.carry(bone, pts)
	var r := Vector3((q[1] - q[0]).length(), (q[2] - q[0]).length(), (q[3] - q[0]).length())
	if p["r"] is float:
		return {"c": q[0], "r": (r.x + r.y + r.z) / 3.0, "bone": bone}
	return {"c": q[0], "r": r, "bone": bone}


## The fist as a sphere centered on its points' mean, radius their mean distance from it: the
## mitten accent carried onto this figure (the thumb left out), or with driver proxies the
## driver's own hand region under the family's shape.
func _fit_fist(side: String) -> Dictionary:
	var hd := int(data.bone_index["hand_" + side])
	var pts := PackedVector3Array()
	if _shipped_proxies():
		var fp := _carry_proxy(data.index["test_base"]["proxies"]["fist"][side])
		return {"c": fp["c"], "r": fp["r"]}
	if _driver_proxies():
		for vi in shape.v.size():
			if data.region_name(data.drv_dom_region[vi]) == "hand_" + side:
				pts.append(shape.v[vi])
	else:
		for a in data.index["accents"]:
			if String(a["name"]) == "mitten_" + side:
				pts = shape.carry(hd, data.accent_rest(a, opts))
	if pts.is_empty():
		return {"c": shape.h[hd], "r": 0.04}
	var c := Vector3.ZERO
	for p in pts:
		c += p
	c /= float(pts.size())
	var r := 0.0
	for p in pts:
		r += p.distance_to(c)
	return {"c": c, "r": r / float(pts.size())}


## An axis-aligned ellipsoid over the `tail` to 1 - `tail` percentile of the points (trunk
## regions: 4 %, so a stray vertex does not set it), carried by `bone`.
func _fit_ellipsoid(points: PackedVector3Array, bone: int, tail: float = 0.04) -> Dictionary:
	var lo := Vector3.ZERO
	var hi := Vector3.ZERO
	for axis in 3:
		var vals := PackedFloat32Array()
		for p in points:
			vals.append(p[axis])
		vals.sort()
		lo[axis] = vals[int(tail * (vals.size() - 1))]
		hi[axis] = vals[int((1.0 - tail) * (vals.size() - 1))]
	return {"c": (lo + hi) * 0.5, "r": (hi - lo) * 0.5, "bone": bone}


## Finger bone -> A, the rotation taking the source's rest joint frame onto `fig_shape`'s: a
## port of retarget.joint_maps. World deltas carry a finger's bend about the source's axes, and
## chain alignment leaves the driver's A-pose hand 50 to 57 degrees off the source's T-pose hand,
## so the source's hinge axes landed 38 to 55 degrees off the fingers and half a fist's curl came
## out as a twist along the finger. A finger takes the source's joint rotation relative to its
## parent instead, conjugated by A: Rw_b = Rw_parent A_b (Q_parent^-1 Q_b) A_b^T. A frame is the
## bone's direction and the palm's normal, built the same way on both rigs (their rolls differ).
static func joint_maps(slice: DriverSliceData, fig_shape: DriverSliceShape) -> Dictionary:
	var out := {}
	var src_head := slice.vec3("src_head")
	var src_dir := slice.vec3("src_dir")
	if src_head.size() != slice.bones.size():
		return out
	var bi: Dictionary = slice.bone_index
	for side in ["l", "r"]:
		var need := ["hand_", "index_01_", "pinky_01_", "middle_01_"]
		var ids := []
		for b in need:
			var name: String = b + side
			if not bi.has(name) or src_dir[int(bi[name])].length() < 1e-6:
				break
			ids.append(int(bi[name]))
		if ids.size() < need.size():
			continue
		var n_tgt := _palm(fig_shape.h, ids)
		var n_src := _palm(src_head, ids)
		for f in ["thumb", "index", "middle", "ring", "pinky"]:
			for seg in ["01", "02", "03"]:
				var name := "%s_%s_%s" % [f, seg, side]
				if not bi.has(name):
					continue
				var i := int(bi[name])
				if slice.parents[i] < 0 or src_dir[i].length() < 1e-6:
					continue
				var ft := _joint_frame(fig_shape.t[i] - fig_shape.h[i], n_tgt)
				var fs := _joint_frame(src_dir[i], n_src)
				if ft != Basis() and fs != Basis():
					out[i] = ft * fs.transposed()
	return out


## The palm's normal from joint heads `p`: the middle knuckle's line from the wrist across the
## index-to-pinky knuckles (`ids`: hand, index_01, pinky_01, middle_01).
static func _palm(p: PackedVector3Array, ids: Array) -> Vector3:
	var along: Vector3 = p[ids[3]] - p[ids[0]]
	var across: Vector3 = p[ids[1]] - p[ids[2]]
	return along.cross(across).normalized()


## Columns (x, y, z): y along `dir`, z the palm's normal made square to it; the identity when
## the bone runs nearly along the normal.
static func _joint_frame(dir: Vector3, palm: Vector3) -> Basis:
	var y := dir.normalized()
	var z := palm - palm.dot(y) * y
	if z.length() < 0.3:
		return Basis()
	z = z.normalized()
	return Basis(y.cross(z), y, z)


## World delta rotations for one frame of a clip, with `extra` (side -> Basis) premultiplied onto
## that side's arm chain.
func world_rotations(q: PackedFloat32Array, t: int, extra: Dictionary) -> Array[Basis]:
	var nb := data.bones.size()
	var rw: Array[Basis] = []
	rw.resize(nb)
	for i in nb:
		var o := 4 * (t * nb + i)
		if q[o] == -1.0 and q[o + 1] == -1.0 and q[o + 2] == -1.0 and q[o + 3] == -1.0:
			rw[i] = rw[data.parents[i]] if data.parents[i] >= 0 else Basis.IDENTITY
		elif _joint_a.has(i):
			# a finger: the source's joint rotation, carried onto this figure's joint frame
			var op := 4 * (t * nb + data.parents[i])
			var qp := Quaternion(q[op], q[op + 1], q[op + 2], q[op + 3])
			var qi := Quaternion(q[o], q[o + 1], q[o + 2], q[o + 3])
			var a: Basis = _joint_a[i]
			rw[i] = rw[data.parents[i]] * a * Basis(qp.inverse() * qi) * a.transposed()
		else:
			rw[i] = Basis(Quaternion(q[o], q[o + 1], q[o + 2], q[o + 3])) * d[i]
	for side in extra:
		var arm: PackedByteArray = _in_arm[side]
		for i in nb:
			if arm[i] == 1:
				rw[i] = extra[side] * rw[i]
	return rw


func posed_heads(rw: Array[Basis], pelvis_t: Vector3) -> PackedVector3Array:
	var nb := data.bones.size()
	var hp := PackedVector3Array()
	hp.resize(nb)
	for i in nb:
		var p := data.parents[i]
		if p < 0:
			hp[i] = shape.h[i]
		elif data.bones[i] == "pelvis":
			hp[i] = shape.h[i] + pelvis_t
		else:
			hp[i] = hp[p] + rw[p] * (shape.h[i] - shape.h[p])
	return hp


## Sampled vertex `vi` (_rest) skinned into a pose.
func posed_vertex(vi: int, rw: Array[Basis], hp: PackedVector3Array) -> Vector3:
	var acc := Vector3.ZERO
	for k in _k:
		var w := _ww[_k * vi + k]
		if w > 0.0:
			var j := _wi[_k * vi + k]
			acc += (hp[j] + rw[j] * (_rest[vi] - shape.h[j])) * w
	return acc


## Whether a forearm or hand joint (head, or the hand's tail) is within ARM_REACH of a trunk
## ellipsoid's surface: only then are the arm's vertices tested.
func _arm_near(side: String, rw: Array[Basis], hp: PackedVector3Array) -> bool:
	var lower := int(data.bone_index["lowerarm_" + side])
	var hand := int(data.bone_index["hand_" + side])
	var tip := hp[hand] + rw[hand] * (shape.t[hand] - shape.h[hand])
	for p in [hp[lower], hp[hand], tip, (hp[lower] + hp[hand]) * 0.5]:
		for e in _ellipsoids:
			var b: int = e["bone"]
			var r: Vector3 = e["r"]
			var c: Vector3 = hp[b] + rw[b] * (Vector3(e["c"]) - shape.h[b])
			var local: Vector3 = (rw[b].transposed() * (Vector3(p) - c)) / r
			if (local.length() - 1.0) * minf(r.x, minf(r.y, r.z)) < ARM_REACH:
				return true
	return false


## The deepest arm sample inside a trunk ellipsoid: [depth, point, outward normal], or [].
func _deepest(side: String, rw: Array[Basis], hp: PackedVector3Array) -> Array:
	var best := []
	var best_depth := 0.0
	for vi in _arm_samples[side]:
		var p := posed_vertex(vi, rw, hp)
		for e in _ellipsoids:
			var b: int = e["bone"]
			var r: Vector3 = e["r"]
			var c: Vector3 = hp[b] + rw[b] * (Vector3(e["c"]) - shape.h[b])
			var local: Vector3 = (rw[b].transposed() * (p - c)) / r
			var len_q := local.length()
			if len_q >= 1.0 or len_q < 1e-6:
				continue
			var depth := (1.0 - len_q) * (r * (local / len_q)).length()
			if depth > best_depth:
				best_depth = depth
				best = [depth, p, (rw[b] * (local / r)).normalized()]
	return best


## The arm swings for one frame: side -> Basis (identity when clear) and the total angle.
func arm_swing(q: PackedFloat32Array, t: int, pelvis_t: Vector3) -> Array:
	var extra := {}
	var total := 0.0
	for side in ["l", "r"]:
		var swing := Basis.IDENTITY
		var angle_sum := 0.0
		var up := int(data.bone_index["upperarm_" + side])
		for _step in SWING_STEPS:
			var trial := extra.duplicate()
			trial[side] = swing
			var rw := world_rotations(q, t, trial)
			var hp := posed_heads(rw, pelvis_t)
			if not _arm_near(side, rw, hp):
				break
			var hit := _deepest(side, rw, hp)
			if hit.is_empty() or angle_sum >= SWING_MAX:
				break
			var arm: Vector3 = Vector3(hit[1]) - hp[up]
			var axis := arm.cross(Vector3(hit[2]))
			if axis.length() < 1e-6:
				break
			var angle := (float(hit[0]) + CLEARANCE) / maxf(arm.length(), 0.05)
			swing = Basis(axis.normalized(), angle) * swing
			angle_sum += angle
		if angle_sum > 0.0:
			extra[side] = swing
		total = maxf(total, angle_sum)
	return [extra, total]


## How far (meters) the fist on `side` must move out to be FIST_CLEARANCE clear of the trunk, and
## the direction: [need, outward normal], need <= 0 when clear. The distance to an ellipsoid is
## taken along its radius through the fist's center (exact on a sphere, close on these).
func _fist_need(side: String, rw: Array[Basis], hp: PackedVector3Array) -> Array:
	var chain: Dictionary = _chain[side]
	var hd: int = chain["hd"]
	var fist: Dictionary = _fist[side]
	var p: Vector3 = hp[hd] + rw[hd] * (Vector3(fist["c"]) - shape.h[hd])
	var best := [0.0, Vector3.ZERO]
	for e in _fist_proxies:
		var b: int = e["bone"]
		var r: Vector3 = e["r"]
		var c: Vector3 = hp[b] + rw[b] * (Vector3(e["c"]) - shape.h[b])
		var local: Vector3 = (rw[b].transposed() * (p - c)) / r
		var len_q := local.length()
		if len_q < 1e-6:
			continue
		var dist := (len_q - 1.0) * (r * (local / len_q)).length()
		var need := float(fist["r"]) + FIST_CLEARANCE - dist
		if need > float(best[0]):
			best = [need, (rw[b] * (local / r)).normalized()]
	return best


## Moves the end joint of `chain` (an arm's wrist or a leg's ankle) by `delta` with a two-bone
## reach: the middle joint stays in the plane of root, new end and old middle; the two bones
## turn by the least rotation; the end bone and everything under it keep their world
## orientation. Edits `rw` in place.
func _reach(chain: Dictionary, rw: Array[Basis], hp: PackedVector3Array, delta: Vector3) -> void:
	var up: int = chain["up"]
	var lo: int = chain["lo"]
	var hd: int = chain["hd"]
	var s := hp[up]
	var e := hp[lo]
	var w := hp[hd]
	var a := (e - s).length()
	var b := (w - e).length()
	var to := w + delta - s
	var dist := clampf(to.length(), absf(a - b) + 1e-4, a + b - 1e-4)
	var u := to.normalized()
	var pole := (e - s) - u * (e - s).dot(u)
	if pole.length() < 1e-6:
		return
	pole = pole.normalized()
	var cos_a := clampf((a * a + dist * dist - b * b) / (2.0 * a * dist), -1.0, 1.0)
	var e2 := s + (u * cos_a + pole * sqrt(1.0 - cos_a * cos_a)) * a
	var w2 := s + u * dist
	var r1 := Basis(Quaternion((e - s).normalized(), (e2 - s).normalized()))
	var r2 := Basis(Quaternion((r1 * (w - e)).normalized(), (w2 - e2).normalized()))
	var under_up: PackedByteArray = chain["under_up"]
	var under_lo: PackedByteArray = chain["under_lo"]
	var under_hd: PackedByteArray = chain["under_hd"]
	for i in rw.size():
		if under_up[i] == 0 or under_hd[i] == 1:
			continue
		rw[i] = (r2 * r1 * rw[i]) if under_lo[i] == 1 else (r1 * rw[i])


## A floor under the foot's lowest point: its ankle's height less its reach (the farthest foot
## vertex from the ankle). Above the floor, the foot cannot touch it, and posing it is skipped.
func _sole_bound(hp: PackedVector3Array, side: String) -> float:
	return hp[int(_leg[side]["hd"])].y - float(_foot_reach[side])


## The lowest point (y, before the ground lock) of the foot on `side` in this pose.
func _sole(rw: Array[Basis], hp: PackedVector3Array, side: String) -> float:
	var low := INF
	for vi in _foot_samples[side]:
		low = minf(low, posed_vertex(vi, rw, hp).y)
	return low


## Keeps both fists clear of the trunk for one posed frame; returns the largest move (meters).
## Edits `rw` and `hp` in place.
func clear_fists(rw: Array[Basis], hp: PackedVector3Array, pelvis_t: Vector3) -> float:
	var moved := 0.0
	for side in ["l", "r"]:
		for _pass in FIST_PASSES:
			var need := _fist_need(side, rw, hp)
			if float(need[0]) <= 1e-4:
				break
			_reach(_chain[side], rw, hp, Vector3(need[1]) * float(need[0]))
			var fresh := posed_heads(rw, pelvis_t)
			for i in hp.size():
				hp[i] = fresh[i]
			moved = maxf(moved, float(need[0]))
	return moved


## Bakes `clip_names` into `lib` (a new library when none is given) and returns it.
func bake(clip_names: Array, lib: AnimationLibrary = null) -> AnimationLibrary:
	if lib == null:
		lib = AnimationLibrary.new()
	var nb := data.bones.size()
	var pelvis := int(data.bone_index["pelvis"])
	var clips: Dictionary = data.index["clips"]
	for clip_name in clip_names:
		var info: Dictionary = clips[clip_name]
		var key := String(info["key"])
		var q := data.floats(key + "_q")
		var tr := data.vec3(key + "_t")
		var frames := int(info["frames"])
		var fps := float(info["fps"])
		var anim := Animation.new()
		anim.length = maxf(float(frames - 1) / fps, 1.0 / fps)
		anim.loop_mode = Animation.LOOP_LINEAR if bool(info["loop"]) else Animation.LOOP_NONE
		var tracks := PackedInt32Array()
		for i in nb:
			var track := anim.add_track(Animation.TYPE_ROTATION_3D)
			anim.track_set_path(track, NodePath("Skeleton3D:" + data.bones[i]))
			tracks.append(track)
		var pos_track := anim.add_track(Animation.TYPE_POSITION_3D)
		anim.track_set_path(pos_track, NodePath("Skeleton3D:pelvis"))
		var t_start := Time.get_ticks_usec()
		var corrected := 0
		var worst := 0.0
		# Pass 1: every frame's pose, arm swing and fist goal included.
		var poses: Array = []
		var fist_frames := 0
		var fist_push := 0.0
		var fist_left := 0.0
		for t in frames:
			var pelvis_t := tr[t] * hip_ratio
			var swing := arm_swing(q, t, pelvis_t)
			if float(swing[1]) > 0.0:
				corrected += 1
				worst = maxf(worst, float(swing[1]))
			var rw := world_rotations(q, t, swing[0])
			var hp := posed_heads(rw, pelvis_t)
			if fist_goal:
				var push := clear_fists(rw, hp, pelvis_t)
				if push > 0.0:
					fist_frames += 1
					fist_push = maxf(fist_push, push)
			for side in ["l", "r"]:
				fist_left = maxf(fist_left, float(_fist_need(side, rw, hp)[0]))
			poses.append([rw, hp])
		# Pass 2: the ground lock on every GROUND_STRIDE-th frame and the last; it moves slowly.
		var ground := PackedFloat32Array()
		ground.resize(frames)
		var known := PackedInt32Array()
		for t in range(0, frames, GROUND_STRIDE):
			known.append(t)
		if known[known.size() - 1] != frames - 1:
			known.append(frames - 1)
		for t in known:
			var low := INF
			for vi in _ground_samples:
				low = minf(low, posed_vertex(vi, poses[t][0], poses[t][1]).y)
			if foot_ik:
				# The planted foot (the lower ankle) and the body set the floor; the other
				# foot is lifted by the reach below if it sinks.
				var hp_t: PackedVector3Array = poses[t][1]
				var l_ankle := hp_t[int(_leg["l"]["hd"])].y
				var r_ankle := hp_t[int(_leg["r"]["hd"])].y
				low = minf(low, _sole(poses[t][0], hp_t, "l" if l_ankle <= r_ankle else "r"))
			else:
				low = minf(low, minf(_sole(poses[t][0], poses[t][1], "l"),
						_sole(poses[t][0], poses[t][1], "r")))
			ground[t] = -low
		for k in known.size() - 1:
			var a := known[k]
			var b := known[k + 1]
			for t in range(a + 1, b):
				ground[t] = lerpf(ground[a], ground[b], float(t - a) / float(b - a))
		# Pass 2b: foot IK on every frame; a sole below the floor lifts its ankle.
		var foot_frames := 0
		var foot_lift := 0.0
		var sink := 0.0
		var float_h := 0.0
		for t in frames:
			var rw: Array[Basis] = poses[t][0]
			var hp: PackedVector3Array = poses[t][1]
			var lifted_any := false
			# Per side the sole's height over the floor (a lower bound when the foot is high).
			var soles := []
			for side in ["l", "r"]:
				var sole := _sole_bound(hp, side) + ground[t]
				if sole <= 0.0:
					sole = _sole(rw, hp, side) + ground[t]
					if foot_ik and sole < -1e-4:
						# The lift raises the ankle with the foot's orientation kept: the sole
						# rises by the same amount unless the leg's reach clamps it.
						_reach(_leg[side], rw, hp, Vector3(0, -sole, 0))
						var fresh := posed_heads(rw, hp[pelvis] - shape.h[pelvis])
						for i in hp.size():
							hp[i] = fresh[i]
						foot_lift = maxf(foot_lift, -sole)
						lifted_any = true
						sole = _sole(rw, hp, side) + ground[t]
				soles.append(sole)
			if lifted_any:
				foot_frames += 1
			sink = maxf(sink, -minf(soles[0], soles[1]))
			float_h = maxf(float_h, minf(soles[0], soles[1]))
		# Pass 3: keys. Bone rotations are local (parent^-1 * world); the pelvis carries the lock.
		var root := data.parents[pelvis]
		for t in frames:
			var rw: Array[Basis] = poses[t][0]
			var hp: PackedVector3Array = poses[t][1]
			var time := float(t) / fps
			for i in nb:
				var p := data.parents[i]
				var local := rw[i] if p < 0 else rw[p].transposed() * rw[i]
				anim.rotation_track_insert_key(
					tracks[i], time, local.orthonormalized().get_rotation_quaternion()
				)
			var lifted := hp[pelvis] + Vector3(0, ground[t], 0)
			anim.position_track_insert_key(
				pos_track, time, rw[root].transposed() * (lifted - shape.h[root])
			)
		lib.add_animation(StringName(clip_name), anim)
		var g_sorted := ground.duplicate()
		g_sorted.sort()
		report[clip_name] = {
			"frames": frames,
			"swung_frames": corrected,
			"max_swing_deg": snappedf(rad_to_deg(worst), 0.1),
			"fist_frames": fist_frames,
			"fist_push_cm": snappedf(fist_push * 100.0, 0.1),
			"fist_inside_cm": snappedf(maxf(fist_left - FIST_CLEARANCE, 0.0) * 100.0, 0.1),
			"ground_m": [snappedf(g_sorted[0], 0.001), snappedf(g_sorted[frames - 1], 0.001)],
			"foot_frames": foot_frames,
			"foot_lift_cm": snappedf(foot_lift * 100.0, 0.1),
			"sole_sink_cm": snappedf(sink * 100.0, 0.1),
			"sole_float_cm": snappedf(float_h * 100.0, 0.1),
			"ms": snappedf((Time.get_ticks_usec() - t_start) / 1000.0, 0.1),
		}
	return lib
