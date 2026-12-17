extends GutTest

## The driver slice: a family blend lands exactly on its height with the floor at 0, the pelvis
## where the Python reference puts it, and a recipe builds a skinned figure with its spawn clip
## baked and the others baked on first use.

## cd.Shape(smooth=8, fit=0.003): the edge fit lifts the head off the neck it was folded into, and
## the height then lowers the pelvis 1-2 cm (without the fit: 0.790, 0.979, 1.082).
const PELVIS := {"Storybook": 0.772, "Heroic": 0.967, "Hulking": 1.062}

var _slice: DriverSliceData


func before_all() -> void:
	_slice = DriverSliceData.load_default()


func test_data_loads() -> void:
	assert_not_null(_slice)
	assert_eq(_slice.bones.size(), 53)
	assert_eq(_slice.drv_v.size(), 1229)


func test_families_hit_height_and_pelvis() -> void:
	var families: Dictionary = _slice.index["families"]
	for fam in PELVIS:
		var shape := DriverSliceShape.build(_slice, DriverSliceShape.mix_params(_slice, {fam: 1.0}))
		var lo := INF
		var hi := -INF
		for p in shape.v:
			lo = minf(lo, p.y)
			hi = maxf(hi, p.y)
		assert_almost_eq(lo, 0.0, 1e-4, "%s floor" % fam)
		assert_almost_eq(hi, float(families[fam]["height"]), 1e-4, "%s height" % fam)
		var pelvis := shape.h[_slice.bone_index["pelvis"]].y
		assert_almost_eq(pelvis, float(PELVIS[fam]), 2e-3, "%s pelvis" % fam)


## No family's drawn body is folded: no face of the visible (subdivided) body turns over from the
## neutral one's (DriverSliceShape._fit_edges; before it, Toy's throat had 70 turned over, Stout's
## 36; the coarse driver under it keeps 2 on Toy that the subdivision smooths away).
func test_families_are_not_folded() -> void:
	var f := _slice.ints("body_F")
	var op := _slice.sparse("op")
	var nv := int(_slice.index["test_base"]["n_vis"])
	var v0 := DriverSliceData.apply(op, _slice.drv_v, nv)
	for fam in _slice.index["families"]:
		var shape := DriverSliceShape.build(_slice, DriverSliceShape.mix_params(_slice, {fam: 1.0}))
		var v := DriverSliceData.apply(op, shape.v, nv)
		var turned := 0
		for k in range(0, f.size(), 3):
			var n0 := (v0[f[k + 1]] - v0[f[k]]).cross(v0[f[k + 2]] - v0[f[k]])
			var n := (v[f[k + 1]] - v[f[k]]).cross(v[f[k + 2]] - v[f[k]])
			if n.dot(n0) < 0.0:
				turned += 1
		assert_eq(turned, 0, "%s faces turned over" % fam)


func test_blend_is_between() -> void:
	var p := DriverSliceShape.mix_params(_slice, {"Storybook": 0.5, "Hulking": 0.5})
	assert_almost_eq(float(p["height"]), 1.85, 1e-6)


func test_figure_builds_with_spawn_clip() -> void:
	var fig := DriverSliceFigure.build(_slice, {"families": {"Heroic": 1.0}, "outfit": "viking"})
	assert_eq(fig.skeleton.get_bone_count(), 53)
	assert_gt(fig.triangles, 5000)
	assert_true(fig.player.has_animation(&"battlewait01"))
	assert_false(fig.player.has_animation(&"walk01"), "walk is baked on first use")
	assert_gt(fig.ensure_clip("walk01"), 0.0)
	assert_true(fig.player.has_animation(&"walk01"))
	assert_eq(fig.ensure_clip("walk01"), 0.0, "a baked clip is not baked again")
	fig.free()


## bone_pose (what the QA tool and the converter's pose bake read) is the pose the skeleton draws
## when the AnimationPlayer holds the clip there.
func test_bone_pose_is_the_drawn_pose() -> void:
	var fig := DriverSliceFigure.build(_slice, {"families": {"Hulking": 1.0}, "base": "test"})
	add_child_autofree(fig)
	fig.pose_at("punch01", 0.4)
	var pose := fig.bone_pose("punch01", 0.4)
	var worst_r := 0.0
	var worst_h := 0.0
	for i in fig.skeleton.get_bone_count():
		var g := fig.skeleton.get_bone_global_pose(i)
		var r: Basis = pose[0][i]
		for k in 3:
			worst_r = maxf(worst_r, (g.basis[k] - r[k]).length())
		worst_h = maxf(worst_h, (g.origin - pose[1][i]).length())
	assert_lt(worst_r, 1e-4, "rotations")
	assert_lt(worst_h, 1e-4, "joint heads (m)")
	var rest_h: PackedVector3Array = fig.bone_pose("rest", 0.0)[1]
	var off := 0.0
	for i in rest_h.size():
		off = maxf(off, (rest_h[i] - fig.shape.h[i]).length())
	assert_lt(off, 1e-6, "rest holds the figure's own joint heads")


## The skin under an outfit is pulled in by at most SKIN_PULL along its normal, the full depth
## somewhere under the cloth and none where the outfit leaves it bare (the head); without a pull
## the drawn skin is the base itself.
func test_skin_pull_sinks_covered_skin_only() -> void:
	var r := {"families": {"Hulking": 1.0}, "outfit": "viking", "base": "test"}
	var fig := DriverSliceFigure.build(_slice, r)
	add_child_autofree(fig)
	var rest := fig.base_rest()
	var drawn: PackedVector3Array = fig.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var deepest := 0.0
	var head_moved := 0.0
	var head := fig.shape.h[int(_slice.bone_index["head"])]
	for i in rest.size():
		var d := rest[i].distance_to(drawn[i])
		deepest = maxf(deepest, d)
		if rest[i].y > head.y + 0.03:
			head_moved = maxf(head_moved, d)
	assert_almost_eq(deepest, DriverSliceFigure.SKIN_PULL, 1e-4, "full depth under the cloth")
	assert_eq(head_moved, 0.0, "the bare head stays")
	r["skin_pull"] = 0.0
	var flat := DriverSliceFigure.build(_slice, r)
	add_child_autofree(flat)
	var flat_v: PackedVector3Array = flat.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var moved := 0.0
	for i in rest.size():
		moved = maxf(moved, flat.base_rest()[i].distance_to(flat_v[i]))
	assert_eq(moved, 0.0, "no pull, no move")


## Punch_Cross holds its guard fists in Storybook's large head: without the fist goal they sink
## in (3.7 cm measured), with it none is left inside the trunk or head proxies.
func test_fist_goal_clears_punch_guard() -> void:
	var shape := DriverSliceShape.build(
		_slice, DriverSliceShape.mix_params(_slice, {"Storybook": 1.0})
	)
	DriverSliceClips.fist_goal = false
	var off := DriverSliceClips.make(shape)
	off.bake(["punch01"])
	DriverSliceClips.fist_goal = true
	var on := DriverSliceClips.make(shape)
	on.bake(["punch01"])
	assert_gt(float(off.report["punch01"]["fist_inside_cm"]), 1.0, "the guard sinks in without it")
	assert_eq(float(on.report["punch01"]["fist_inside_cm"]), 0.0, "the goal clears every frame")
	assert_gt(int(on.report["punch01"]["fist_frames"]), 0)


## On Stout's short legs the source walk dips the swinging foot's toe about 13 cm under the
## floor. Without foot IK the lock lifts the whole body by it (9 cm of bob); with it, no sole
## sinks, the planted foot stays down, and the bob is the clip's own (2.5 cm).
func test_foot_ik_keeps_the_stout_walk_on_the_floor() -> void:
	var shape := DriverSliceShape.build(
		_slice, DriverSliceShape.mix_params(_slice, {"Stout": 1.0})
	)
	DriverSliceClips.foot_ik = false
	var off := DriverSliceClips.make(shape)
	off.bake(["walk01"])
	DriverSliceClips.foot_ik = true
	var on := DriverSliceClips.make(shape)
	on.bake(["walk01"])
	var g_off: Array = off.report["walk01"]["ground_m"]
	var g_on: Array = on.report["walk01"]["ground_m"]
	assert_gt(float(g_off[1]) - float(g_off[0]), 0.06, "the body bobs without it")
	assert_lt(float(g_on[1]) - float(g_on[0]), 0.035, "the bob is the clip's own")
	assert_eq(float(on.report["walk01"]["sole_sink_cm"]), 0.0, "no sole under the floor")
	assert_lt(float(on.report["walk01"]["sole_float_cm"]), 0.5, "the planted foot stays down")


## The test base's head and hands are lofted from the body's own boundary rings, so a bare figure's
## skin is closed: no edge has only one triangle (a seam that opened would show the ground).
func test_test_base_skin_is_closed() -> void:
	for style in ["round", "long"]:
		var fig := DriverSliceFigure.build(
			_slice, {"families": {"Hulking": 1.0}, "outfit": "", "base": "test", "head_style": style}
		)
		var arrays := fig.mesh_instance.mesh.surface_get_arrays(0)
		var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var tb: Dictionary = _slice.index["test_base"]
		var n_skin := int(tb["n_vis"]) + _slice.ints("tb_%s_tri" % style).size()
		var uses := {}
		for k in range(0, idx.size(), 3):
			if idx[k] >= n_skin or idx[k + 1] >= n_skin or idx[k + 2] >= n_skin:
				continue
			for e in 3:
				var a := idx[k + e]
				var b := idx[k + (e + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				uses[key] = int(uses.get(key, 0)) + 1
		var open := 0
		for key in uses:
			if uses[key] == 1:
				open += 1
		assert_eq(open, 0, "%s head: the skin has no open edge" % style)
		fig.free()


## With the test base the fist goal uses the proxies the mesh ships; the Storybook guard sinks in
## without it (9 cm) and clears with it.
func test_fist_goal_uses_shipped_proxies() -> void:
	var shape := DriverSliceShape.build(
		_slice, DriverSliceShape.mix_params(_slice, {"Storybook": 1.0})
	)
	DriverSliceClips.fist_goal = false
	var off := DriverSliceClips.make(shape, {"base": "test"})
	off.bake(["punch01"])
	DriverSliceClips.fist_goal = true
	var on := DriverSliceClips.make(shape, {"base": "test"})
	on.bake(["punch01"])
	assert_gt(float(off.report["punch01"]["fist_inside_cm"]), 5.0, "the guard sinks into the head")
	assert_eq(float(on.report["punch01"]["fist_inside_cm"]), 0.0, "the goal clears every frame")


## Garments bound to the test base keep their clearance from the skin that is drawn on a family far
## from Neutral; bound to the driver, the sleeves sink into Hulking's forearms (its visible skin
## is the driver's subdivision, which the driver's offsets do not follow).
func test_garments_bound_to_the_test_base_clear_the_skin() -> void:
	var inside := {}
	for bind in ["driver", "base"]:
		var fig := DriverSliceFigure.build(
			_slice,
			{"families": {"Hulking": 1.0}, "outfit": "viking", "base": "test", "garment_bind": bind}
		)
		assert_eq(fig.is_garments_on_base(), bind == "base", "%s binding chosen" % bind)
		inside[bind] = _garment_vertices_inside(fig)
		fig.free()
	assert_gt(int(inside["driver"]), 5, "driver-bound sleeves sink in")
	assert_eq(int(inside["base"]), 0, "base-bound garments clear the skin")


## Carried garments move with the fit of their source body onto the base (register.py): the
## boots, made for MakeHuman's smaller foot, enclose the base's. Carried by the old one-way fit
## they covered 118 of the 260 foot vertices, and toes and instep showed through.
func test_carried_boots_enclose_the_base_foot() -> void:
	var boots := {}
	for g in _slice.index["garments"]:
		if String(g["name"]) == "boots":
			boots = g
	var regions: Array = _slice.index["regions"]
	var foot := [regions.find("foot_l"), regions.find("foot_r")]
	var dom := _slice.ints("drv_dom_region")
	var drv_f := _slice.ints("drv_F")
	var parent := _slice.ints("body_parent")
	var keep := _slice.raw("tb_keep")
	var hidden := DriverSliceFigure._enclosed(_slice, [boots])
	var n_foot := 0
	var n_hidden := 0
	var bf := 0
	for fi in parent.size():
		if keep[fi] == 0:
			continue
		var t := parent[fi]
		var on_foot := true
		for m in 3:
			on_foot = on_foot and dom[drv_f[3 * t + m]] in foot
		if on_foot:
			n_foot += 1
			n_hidden += hidden[bf]
		bf += 1
	gut.p("boots enclose %d of %d foot faces" % [n_hidden, n_foot])
	assert_gt(n_foot, 100, "the foot region found")
	assert_gt(n_hidden, n_foot * 9 / 10, "the boots enclose the foot")


## Robe and boots share a declared layer; the export orders them from their bindings (the robe
## stands farther off the shins), so the boots hide under the skirt and the skirt lifts over them.
## Unordered, the boots came through the robe behind the calves in every pose.
func test_same_layer_garments_are_ordered_by_their_shapes() -> void:
	var garments := {}
	for g in _slice.index["garments"]:
		garments[String(g["name"])] = g
	var robe: Dictionary = garments["robe"]
	var boots: Dictionary = garments["boots"]
	assert_eq(int(robe["layer"]), int(boots["layer"]), "one declared layer")
	assert_true(boots["under"].has(robe["key"]), "the boots are worn under the robe")
	assert_true(robe["over"].has(boots["key"]), "the robe lifts over the boots")
	assert_false(robe["under"].has(boots["key"]), "and not the other way round")


## The shader's cloth lead steps by a part's place in the stack: the robe one step in front of the
## boots it is worn over, the tunic and boots in front of the pants.
func test_layer_ranks_follow_the_worn_order() -> void:
	var garments := {}
	for g in _slice.index["garments"]:
		garments[String(g["name"])] = g
	var robe_fit := [garments["robe"], garments["boots"]]
	assert_eq(DriverSliceFigure._rank(garments["boots"], robe_fit), 1, "boots innermost")
	assert_eq(DriverSliceFigure._rank(garments["robe"], robe_fit), 2, "robe over the boots")
	var viking := [garments["pants"], garments["boots"], garments["tunic"]]
	assert_eq(DriverSliceFigure._rank(garments["pants"], viking), 1, "pants innermost")
	assert_eq(DriverSliceFigure._rank(garments["boots"], viking), 2, "boots over the pants")
	assert_eq(DriverSliceFigure._rank(garments["tunic"], viking), 2, "tunic over the pants")


func test_base_bound_outfits_hide_only_the_skin_they_enclose() -> void:
	var garments := {}
	for g in _slice.index["garments"]:
		garments[String(g["name"])] = g
	var n_extra := _slice.ints("tb_F").size() / 3
	for outfit_name in ["viking", "robe"]:
		var outfit := []
		for name in _slice.index["outfits"][outfit_name]:
			outfit.append(garments[String(name)])
		var all := DriverSliceFigure._enclosed(_slice, outfit)
		var hidden := 0
		for h in all:
			hidden += h
		var n := all.size()
		assert_between(hidden, n / 4, n * 3 / 4, "%s hides part of the body" % outfit_name)
		# the head and mittens start at the neck and the wrist, which a collar and a cuff enclose
		var extra_hidden := 0
		for i in range(n - n_extra, n):
			extra_hidden += all[i]
		gut.p("%s hides %d of %d, %d of %d extra" % [outfit_name, hidden, n, extra_hidden, n_extra])
		assert_lt(extra_hidden, n_extra / 10, "%s leaves the head and hands drawn" % outfit_name)
		# each garment alone hides no face the whole outfit shows (the masks only add up)
		for g in outfit:
			var one := DriverSliceFigure._enclosed(_slice, [g])
			var extra := 0
			for i in n:
				extra += int(one[i] == 1 and all[i] == 0)
			assert_eq(extra, 0, "%s alone hides nothing %s shows" % [g["name"], outfit_name])


func test_garments_authored_on_the_base_layer_over_each_other() -> void:
	var garments := {}
	for g in _slice.index["garments"]:
		garments[String(g["name"])] = g
	var smock: Dictionary = garments["smock"]
	var trews: Dictionary = garments["trews"]
	assert_true(smock.get("base_only", false), "authored garments have no driver binding")
	var outfit := [trews, smock]
	# the smock's mask over the trews records the waist it encloses; the runtime hides those faces
	# less a kept ring. Since enclosure is measured over the clips' poses too (a raised arm lifts
	# the smock's hem) the band is too thin to survive the ring, and the trews are drawn whole:
	# drawing more of an inner garment risks show-through, hiding too much leaves holes.
	var faces := _slice.ints(String(trews["key"]) + "_bF")
	var mask := _slice.raw(String(trews["under"][smock["key"]]))
	var all := (1 << int(_slice.index["test_base"]["view_dirs"])) - 1
	var enclosed := 0
	for i in faces.size() / 3:
		enclosed += int(mask.decode_u16(2 * i) == all)
	assert_between(enclosed, 1, faces.size() / 6, "the smock encloses a band of the trews' waist")
	var drawn := DriverSliceFigure._uncovered(_slice, faces, trews, outfit)
	var alone := DriverSliceFigure._uncovered(_slice, faces, trews, [trews])
	assert_eq(alone.size(), faces.size(), "trews alone are drawn whole")
	assert_gt(drawn.size(), faces.size() / 2, "the legs below the smock stay drawn")
	# the smock rises over the trews where they show, by no more than a few centimeters
	var off := _slice.vec3(String(smock["key"]) + "_boff")
	var lifted := DriverSliceFigure._lifted(_slice, off, smock, outfit)
	var most := 0.0
	for i in off.size():
		assert_eq(lifted[i].x, off[i].x)
		most = maxf(most, lifted[i].z - off[i].z)
	assert_between(most, 0.001, 0.05, "the smock's largest lift over the trews")
	var fig := DriverSliceFigure.build(
		_slice, {"families": {"Hulking": 1.0}, "outfit": "authored", "base": "test"}
	)
	assert_eq(_garment_vertices_inside(fig), 0, "authored garments clear Hulking's skin at rest")
	fig.free()
	var on_driver := DriverSliceFigure.build(
		_slice, {"outfit": "authored", "base": "test", "garment_bind": "driver"}
	)
	assert_eq(on_driver._outfit(_slice).size(), 0, "a driver-bound figure leaves them out")
	on_driver.free()


## Garment vertices more than 2 mm inside the skin at rest: the signed distance to the closest
## point on the skin's triangles within 4 cm, signed by that triangle's normal when the point is
## inside it, by the smooth normal interpolated there when it is on an edge (a face normal
## misjudges an edge; the smooth normal misjudges a face whose corners are shared with faces
## turned the other way, as at a mitten's wrist, where it put a cuff 6 mm outside at -6 mm).
## A vertex the sign puts inside counts only if the rays agree (_inside_by_rays): at a sharp
## edge of Hulking's wrist the smooth normal put a tunic vertex 8 mm in that every ray found
## outside (2026-12-16).
func _garment_vertices_inside(fig: DriverSliceFigure) -> int:
	var arrays := fig.mesh_instance.mesh.surface_get_arrays(0)
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	# the skin the garments were fit to, before the skin pull (DriverSliceFigure._pulled): on the
	# pulled skin a cloth point between two limbs can take the other limb as its nearest surface
	var rest := fig.base_rest()
	for i in rest.size():
		pos[i] = rest[i]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var f := fig.skin_faces
	var nrm := PackedVector3Array()
	nrm.resize(pos.size())
	var grid := {}
	for k in range(0, f.size(), 3):
		var fn := (pos[f[k + 2]] - pos[f[k]]).cross(pos[f[k + 1]] - pos[f[k]])
		for m in 3:
			nrm[f[k + m]] += fn
			var key := Vector3i((pos[f[k + m]] / 0.04).floor())
			if not grid.has(key):
				grid[key] = PackedInt32Array()
			grid[key].append(k)
	var cloth := []
	for slot in ["primary", "secondary", "leather"]:
		cloth.append(AvatarPalette.slot_u(slot))
	var count := 0
	for gi in pos.size():
		if not uvs[gi].x in cloth:
			continue
		var g := pos[gi]
		var c := Vector3i((g / 0.04).floor())
		var best := 0.04
		var signed := 0.0
		for dx in [-1, 0, 1]:
			for dy in [-1, 0, 1]:
				for dz in [-1, 0, 1]:
					for k in grid.get(c + Vector3i(dx, dy, dz), PackedInt32Array()):
						var a := pos[f[k]]
						var b := pos[f[k + 1]]
						var cc := pos[f[k + 2]]
						var q := _closest_on_triangle(g, a, b, cc)
						if g.distance_to(q) < best:
							best = g.distance_to(q)
							var w := Geometry3D.get_triangle_barycentric_coords(q, a, b, cc)
							var n := (cc - a).cross(b - a)
							if minf(w.x, minf(w.y, w.z)) < 0.01:
								n = nrm[f[k]] * w.x + nrm[f[k + 1]] * w.y + nrm[f[k + 2]] * w.z
							signed = best if (g - q).dot(n) >= 0.0 else -best
		if signed < -0.002 and _inside_by_rays(g, pos, f):
			count += 1
	return count


## Whether p is inside the closed skin as the converter judges it (garment_convert._inside): the
## first skin face a ray from p meets is met from behind, by at least two of three fixed rays.
static func _inside_by_rays(p: Vector3, pos: PackedVector3Array, f: PackedInt32Array) -> bool:
	var votes := 0
	for d in [Vector3(0.31, 0.90, 0.31), Vector3(-0.6, -0.2, 0.77), Vector3(0.7, -0.5, -0.5)]:
		var dir: Vector3 = d.normalized()
		var near := INF
		var back := false
		for k in range(0, f.size(), 3):
			var a := pos[f[k]]
			var b := pos[f[k + 1]]
			var c := pos[f[k + 2]]
			var hit: Variant = Geometry3D.ray_intersects_triangle(p, dir, a, b, c)
			if hit != null and p.distance_to(hit) < near:
				near = p.distance_to(hit)
				back = (c - a).cross(b - a).dot(dir) > 0.0
		if back:
			votes += 1
	return votes >= 2


static func _closest_on_triangle(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var n := (b - a).cross(c - a).normalized()
	var q := p - n * n.dot(p - a)
	var w := Geometry3D.get_triangle_barycentric_coords(q, a, b, c)
	if w.x >= 0.0 and w.y >= 0.0 and w.z >= 0.0:
		return q
	var best := Geometry3D.get_closest_point_to_segment(p, a, b)
	for e in [[b, c], [c, a]]:
		var s := Geometry3D.get_closest_point_to_segment(p, e[0], e[1])
		if p.distance_squared_to(s) < p.distance_squared_to(best):
			best = s
	return best


## The robe's covers drop more of the body under it than the robe's own triangles add (about
## 9.2k bare, 8.2k robed, with one ring of body kept at the robe's open edges).
func test_robe_covers_the_body_under_it() -> void:
	var bare := DriverSliceFigure.build(_slice, {"families": {"Storybook": 1.0}, "outfit": ""})
	var robe := DriverSliceFigure.build(_slice, {"families": {"Storybook": 1.0}, "outfit": "robe"})
	assert_lt(robe.triangles, bare.triangles - 500, "covered body triangles are not drawn")
	bare.free()
	robe.free()


## A base file's skin (base_mesh.py) is bound to the visible body (test_base "host" "visible",
## n_vis 0): the test base's kept body re-expressed that way, each vertex bound at its own corner
## of a visible-body face with no offset, lands where the scripted base draws it, on Hulking, with
## its skin weights.
func test_base_bound_to_the_visible_body_draws_where_the_body_is() -> void:
	var slice := DriverSliceData.new()
	assert_true(slice.read(DriverSliceData.DEFAULT_ROOT), "the slice reads")
	var body_f := slice.ints("body_F")
	var keep := slice.raw("tb_keep")
	var body_bi := slice.ints("body_bi")
	var body_bw := slice.floats("body_bw")
	var remap := {}
	var faces := PackedInt32Array()
	for t in keep.size():
		if keep[t] == 1:
			for k in 3:
				var v := body_f[3 * t + k]
				if not remap.has(v):
					remap[v] = remap.size()
				faces.append(remap[v])
	var tri := PackedInt32Array()
	var bary := PackedVector3Array()
	var bi := PackedInt32Array()
	var bw := PackedFloat32Array()
	tri.resize(remap.size())
	bary.resize(remap.size())
	var corner := [Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1)]
	for t in body_f.size() / 3:
		for k in 3:
			var v := body_f[3 * t + k]
			if remap.has(v):
				tri[remap[v]] = t
				bary[remap[v]] = corner[k]
	var order := remap.keys()
	for v in order:
		bi.append_array(body_bi.slice(4 * v, 4 * v + 4))
		bw.append_array(body_bw.slice(4 * v, 4 * v + 4))
	var off := PackedVector3Array()
	off.resize(remap.size())
	var none := PackedByteArray()
	none.resize(keep.size())
	slice._cache["b:tb_keep"] = none
	slice._cache["i:tb_F"] = faces
	slice._cache["i:tb_round_tri"] = tri
	slice._cache["v:tb_round_bary"] = bary
	slice._cache["v:tb_round_off"] = off
	slice._cache["i:tb_round_bi"] = bi
	slice._cache["f:tb_round_bw"] = bw
	var tb: Dictionary = slice.index["test_base"]
	tb.merge({"n_vis": 0, "host": "visible", "styles": ["round"], "features": []}, true)
	var recipe := {"families": {"Hulking": 1.0}, "base": "test", "outfit": ""}
	var scripted := DriverSliceFigure.build(_slice, recipe)
	var hosted := DriverSliceFigure.build(slice, recipe)
	var a := scripted.mesh_instance.mesh.surface_get_arrays(0)
	var b := hosted.mesh_instance.mesh.surface_get_arrays(0)
	var a_v: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
	var b_v: PackedVector3Array = b[Mesh.ARRAY_VERTEX]
	var a_bones: PackedInt32Array = a[Mesh.ARRAY_BONES]
	var b_bones: PackedInt32Array = b[Mesh.ARRAY_BONES]
	var worst := 0.0
	var bones_differ := 0
	for v in order:
		var i: int = remap[v]
		worst = maxf(worst, a_v[v].distance_to(b_v[i]))
		if a_bones.slice(4 * v, 4 * v + 4) != b_bones.slice(4 * i, 4 * i + 4):
			bones_differ += 1
	assert_lt(worst, 1e-5, "drawn where the visible body is (worst %.7f m)" % worst)
	assert_eq(bones_differ, 0, "skinned as the visible body")
	assert_eq(hosted.part_record[0].drawn.size(), faces.size(), "every face drawn")
	scripted.free()
	hosted.free()


## A garment the index marks `hang` (a cloak over the arms) turns the figure's limb push on, its
## vertices alone marked for it (COLOR.b), with a capsule radius per limb; an unmarked outfit
## leaves the push off. The kirtle is marked in a private copy of the slice.
func test_hung_garment_is_pushed_off_the_limbs_only_when_marked() -> void:
	var slice := DriverSliceData.new()
	assert_true(slice.read(DriverSliceData.DEFAULT_ROOT), "the slice reads")
	var recipe := {"families": {"Hulking": 1.0}, "base": "test", "outfit": "kirtle"}
	for g in slice.index["garments"]:
		g.erase("push")  # the kirtle's skirt drape is pushed too (its own test below)
	var plain := DriverSliceFigure.build(slice, recipe)
	assert_false(plain.hung, "nothing hung without the index's hang")
	var plain_mat: ShaderMaterial = plain.mesh_instance.material_override
	assert_ne(plain_mat.get_shader_parameter("limb_push"), true, "the push is off")
	plain.free()
	for g in slice.index["garments"]:
		if String(g["name"]) == "kirtle":
			g["hang"] = true
	var fig := DriverSliceFigure.build(slice, recipe)
	assert_true(fig.hung, "the kirtle marked hung")
	var mat: ShaderMaterial = fig.mesh_instance.material_override
	assert_eq(mat.get_shader_parameter("limb_push"), true, "the push is on")
	assert_eq(fig.limb_radii.size(), DriverSliceFigure.LIMB_PUSH.size(), "a radius per limb")
	for r in fig.limb_radii:
		assert_between(r, DriverSliceFigure.LIMB_PUSH_GAP + 0.01, 0.25, "a limb's radius")
	var colors: PackedColorArray = fig.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var n := colors.size()
	for i in fig.part_record.size():
		var rec: Dictionary = fig.part_record[i]
		var end := n if i + 1 == fig.part_record.size() else int(fig.part_record[i + 1].base)
		var want := String(rec.name) == "kirtle"
		for v in range(int(rec.base), end):
			if DriverSliceFigure.is_hung(colors, v) != want:
				fail_test("%s vertex %d marked %s" % [rec.name, v, not want])
				fig.free()
				return
	var caps := fig.limb_capsules(fig.shape.h)
	assert_eq((caps[0] as PackedVector4Array).size(), fig.limb_radii.size(), "the shader's capsules")
	fig.free()


## A skirt's drape (the index's `push`: the vertices garment_convert._draped weighted to both legs)
## is pushed off the limbs, and nothing else of the figure: the habit's hem, not its sleeves.
func test_skirt_drape_alone_is_pushed_off_the_limbs() -> void:
	var slice := DriverSliceData.new()
	assert_true(slice.read(DriverSliceData.DEFAULT_ROOT), "the slice reads")
	var listed := {}
	for g in slice.index["garments"]:
		if g.has("push"):
			listed[String(g["name"])] = slice.ints(String(g["push"]))
	assert_true(listed.has("habit"), "the habit's drape is listed")
	var recipe := {"families": {"Toy": 1.0}, "base": "test", "outfit": "habit"}
	var fig := DriverSliceFigure.build(slice, recipe)
	assert_true(fig.hung, "the push is on")
	var colors: PackedColorArray = fig.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var marked := 0
	for i in fig.part_record.size():
		var rec: Dictionary = fig.part_record[i]
		var end := colors.size() if i + 1 == fig.part_record.size() else int(fig.part_record[i + 1].base)
		var want := {}
		for v in listed.get(String(rec.name), PackedInt32Array()):
			want[int(rec.base) + v] = true
		for v in range(int(rec.base), end):
			if DriverSliceFigure.is_hung(colors, v) != want.has(v):
				fail_test("%s vertex %d marked %s" % [rec.name, v, not want.has(v)])
				fig.free()
				return
			marked += int(want.has(v))
	assert_gt(marked, 100, "the hem's vertices marked")
	fig.free()


## A rigid piece (garment_convert.py "rigid pieces", the "rigid" index entry) is drawn as modeled,
## carried by its bone's map on each family (no bending: every distance in it scales by one
## factor), skinned to that bone alone, and hides none of the skin. The piece is injected into a
## private copy of the slice: a small cap of six points round the neutral head.
func test_rigid_piece_is_carried_by_its_bone() -> void:
	var slice := DriverSliceData.new()
	assert_true(slice.read(DriverSliceData.DEFAULT_ROOT), "the slice reads")
	var head := int(slice.bone_index["head"])
	var c := slice.drv_h[head] + Vector3(0.0, 0.12, 0.01)
	var pts := PackedVector3Array()
	for d in [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.BACK, Vector3.FORWARD]:
		pts.append(c + d * Vector3(0.11, 0.06, 0.12))
	var faces := PackedInt32Array(
		[0, 2, 4, 2, 1, 4, 1, 3, 4, 3, 0, 4, 2, 0, 5, 1, 2, 5, 3, 1, 5, 0, 3, 5]
	)
	slice._cache["v:rig_rV"] = pts
	slice._cache["i:rig_rF"] = faces
	slice.index["garments"].append(
		{
			"name": "rigcap",
			"key": "rig",
			"slot": "metal",
			"layer": 4,
			"base_only": true,
			"rigid": true,
			"bone": "head"
		}
	)
	slice.index["outfits"]["rigtest"] = ["rigcap"]
	var factors := []
	for family in ["Willow", "Hulking"]:
		var recipe := {"families": {family: 1.0}, "base": "test"}
		var bare := DriverSliceFigure.build(slice, recipe.merged({"outfit": ""}))
		var fig := DriverSliceFigure.build(slice, recipe.merged({"outfit": "rigtest"}))
		var rec: Dictionary = {}
		for r in fig.part_record:
			if r.name == "rigcap":
				rec = r
		assert_false(rec.is_empty(), "%s draws the rigid piece" % family)
		var arrays := fig.mesh_instance.mesh.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
		var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
		var carried := fig.shape.carry(head, pts)
		var base := int(rec.base)
		for i in pts.size():
			assert_almost_eq(verts[base + i], carried[i], Vector3.ONE * 1e-5, "carried by the head")
			assert_eq(bones[4 * (base + i)], head, "skinned to the head")
			assert_almost_eq(weights[4 * (base + i)], 1.0, 1e-6, "alone")
		var f := verts[base].distance_to(verts[base + 1]) / pts[0].distance_to(pts[1])
		for pair in [[2, 3], [4, 5], [0, 2], [1, 5]]:
			var d := verts[base + pair[0]].distance_to(verts[base + pair[1]])
			assert_almost_eq(d / pts[pair[0]].distance_to(pts[pair[1]]), f, 1e-4, "not bent")
		factors.append(f)
		assert_eq(fig.part_record[0].drawn.size(), bare.part_record[0].drawn.size(), "hides no skin")
		bare.free()
		fig.free()
	assert_ne(factors[0], factors[1], "scaled with each family's head")
