class_name DriverSliceClips
extends RefCounted

## Retargets the exported clips onto one figure's shape and bakes them into an AnimationLibrary
## for its Skeleton3D (bones rest with an identity basis, so a bone's global rotation is its world
## delta). A port of the spike's retarget.py, plus the correction layer it measured:
## - rest alignment by chain: only the upper arms and thighs are turned from the driver's A-pose
##   onto the source's T-pose, and their descendants inherit that turn;
## - Rw_b(t) = delta_b(t) * D_b, the source's world delta (exported in the kit frame) after D_b;
## - the pelvis translation scaled by the ratio of pelvis heights;
## - arm swing: an upper arm whose forearm or hand enters a trunk ellipsoid (chest, belly, hips,
##   sized from this figure's own driver vertices, carried by their bones) swings away along the
##   ellipsoid's normal until 1 cm clear (the spike used mesh tests; ellipsoids are the cheap form);
## - ground lock: the pelvis moves so the lowest sampled body point is on the floor.

const SAMPLE_STRIDE := 4
const GROUND_STRIDE := 4
## Every ARM_STRIDE-th forearm and hand vertex is tested against the trunk.
const ARM_STRIDE := 2
## How near (metres) a forearm or hand joint must come to a trunk ellipsoid before the arm's
## vertices are tested: more than a forearm's or a fist's half-thickness on any family.
const ARM_REACH := 0.12
const CLEARANCE := 0.01
const SWING_STEPS := 8
const SWING_MAX := 1.6
const TRUNK := {"chest": "spine_03", "belly": "spine_02", "hips": "pelvis"}
const NOT_INHERITED := ["Root", "pelvis", "spine_01", "spine_02", "spine_03"]

var shape: DriverSliceShape
var data: DriverSliceData
var d: Array[Basis] = []
var hip_ratio := 1.0
## Per clip: frames, frames corrected by the arm swing, the largest swing (degrees) and the
## ground offsets' range (metres).
var report: Dictionary = {}

var _ground_samples := PackedInt32Array()
var _arm_samples := {}
var _ellipsoids: Array = []
var _in_arm := {}


static func make(fig_shape: DriverSliceShape) -> DriverSliceClips:
	var clips := DriverSliceClips.new()
	clips.shape = fig_shape
	clips.data = fig_shape.data
	clips._prepare()
	return clips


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
	for vi in shape.v.size():
		var region := data.region_name(data.drv_dom_region[vi])
		if vi % SAMPLE_STRIDE == 0 or region.begins_with("foot") or region == "head":
			_ground_samples.append(vi)
		if trunk_pts.has(region):
			(trunk_pts[region] as Array).append(shape.v[vi])
		if vi % ARM_STRIDE != 0:
			continue
		if region == "lowerarm_l" or region == "hand_l":
			left.append(vi)
		elif region == "lowerarm_r" or region == "hand_r":
			right.append(vi)
	arm_pts["l"] = left
	arm_pts["r"] = right
	_arm_samples = arm_pts
	for region in TRUNK:
		var pts := PackedVector3Array(trunk_pts[region])
		_ellipsoids.append(_fit_ellipsoid(pts, int(data.bone_index[TRUNK[region]])))


## An axis-aligned ellipsoid over the 4th to 96th percentile of the points, carried by `bone`.
func _fit_ellipsoid(points: PackedVector3Array, bone: int) -> Dictionary:
	var lo := Vector3.ZERO
	var hi := Vector3.ZERO
	for axis in 3:
		var vals := PackedFloat32Array()
		for p in points:
			vals.append(p[axis])
		vals.sort()
		lo[axis] = vals[int(0.04 * (vals.size() - 1))]
		hi[axis] = vals[int(0.96 * (vals.size() - 1))]
	return {"c": (lo + hi) * 0.5, "r": (hi - lo) * 0.5, "bone": bone}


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


func posed_vertex(vi: int, rw: Array[Basis], hp: PackedVector3Array) -> Vector3:
	var acc := Vector3.ZERO
	for k in 6:
		var w := data.drv_ww[6 * vi + k]
		if w > 0.0:
			var j := data.drv_wi[6 * vi + k]
			acc += (hp[j] + rw[j] * (shape.v[vi] - shape.h[j])) * w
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
		# Pass 1: every frame's pose, arm swing included.
		var poses: Array = []
		for t in frames:
			var pelvis_t := tr[t] * hip_ratio
			var swing := arm_swing(q, t, pelvis_t)
			if float(swing[1]) > 0.0:
				corrected += 1
				worst = maxf(worst, float(swing[1]))
			var rw := world_rotations(q, t, swing[0])
			poses.append([rw, posed_heads(rw, pelvis_t)])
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
			ground[t] = -low
		for k in known.size() - 1:
			var a := known[k]
			var b := known[k + 1]
			for t in range(a + 1, b):
				ground[t] = lerpf(ground[a], ground[b], float(t - a) / float(b - a))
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
			"ground_m": [snappedf(g_sorted[0], 0.001), snappedf(g_sorted[frames - 1], 0.001)],
			"ms": snappedf((Time.get_ticks_usec() - t_start) / 1000.0, 0.1),
		}
	return lib
