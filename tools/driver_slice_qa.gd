extends SceneTree

## Garment QA for the driver slice (docs/research/2026-12-12-character-design/DESIGN.md): every
## outfit on every family on the test base, at rest and held in POSES, each figure skinned on the
## CPU from its own baked clips (the keys the GPU plays). Three defects, each an area in cm2, a
## fourth, crack, a length in cm (a garment's open edges across a gap from another of its open
## edges: a seam split in the source; see CRACK_NEAR), and a fifth, cross, an area in cm2 from the
## worst of SHOW_VIEWS (an inner garment seen through an outer one between their points; _shows):
##
##   poke     a garment vertex under a drawn surface it should sit over (the skin, or the outward
##            faces of a garment it is worn over: _worn_over, _outward_faces) by more than TIE:
##            the cloth sinks in and the surface shows;
##   through  a drawn vertex of a lower surface in front of a higher garment's cloth (the cloth
##            faces out between TIE and RAY under it, and no cloth lies over it within RAY): the
##            skin, or the inner garment, shows through the outer one;
##   hole     a face hidden as enclosed (skin under the outfit, an inner garment under outer ones):
##            back faces are culled, so a view of it sees through the figure.
## Each counts only where a camera sees it (_seen): a view no lower than any camera's reaches the
## place past every drawn face. A vertex counts its share of its faces' area (a third of each), a
## face its own, posed. A count per vertex and face would follow the meshes' density: a base
## remeshed to 2.3 times the faces showed about twice the holes on the same garments, and a
## garment modeled finer would show more pokes than a coarse one sunk as deep. A poke counts the
## area of the garment's drawn faces under the surface, its depth taken as linear over each face
## (_sunk_share): a vertex's share overstated it where its faces are long (2026-12-16: the store
## robe's panels run 19 cm, and 6 robe points sunk at their ends read as 559 cm2).
##
##   godot --headless --path <project> --script res://tools/driver_slice_qa.gd -- \
##       [outfits=robe,viking] [families=Toy,Hulking] [data=<dir>] [budget] [json=<path>] \
##       [cross_png=<dir>]
##
## One line per family and outfit (each pose's poke/through/hole/crack/cross), the three worst
## bones, then
## per outfit and pose the totals. `data=`: an export folder to check instead of the installed
## assets.
## `budget`: exit 1 when any one figure in any pose has more of a defect than BUDGET allows
## (`budget=poke:60,through:170,hole:40` sets its own), so an export stops on an asset that needs
## work. `json=`: the areas as a file. The slice's build (tools/character_pipeline/build_slice.py)
## runs it on each export and installs the assets only when it passes.

## The most of each defect (cm2) one figure may show in one pose: the worst figures of the outfits
## that render clean in close-ups on the scripted base (poke 49 on Toy punching in the robe,
## seen from four sides on 2026-12-16 once a poke counted only the area under the surface; through
## 139 on Stout walking in the habit, hole 31 on Hulking in the viking outfit casting), about a
## quarter over.
## crack, cm: the store robe's 39 (Willow, its panels, seen whole from four sides) a quarter over;
## the kirtle's split-seam variant read 324-750 a figure, its mirror variant up to 180.
## cross, cm2: every outfit reading over 10 showed it in renders (2026-12-17: the viking's pants
## through the tunic's hem crouching, 63; the habit's shoes through its hem, 41; the capes' collars,
## 18). After the collar and hem fixes the worst is 34 (the viking crouching, Toy and Stout), the
## clean kirtle, robe and authored outfit 5-17; 40 refuses what the hem fix removed.
const BUDGET := {"poke": 60, "through": 170, "hole": 40, "crack": 50, "cross": 40}

## Square centimeters in a square meter: the defects are measured as area (see the header).
const CM2 := 10000.0
const REACH := 0.04
const EPS := 0.002
## The depth the draw settles in favor of the outer layer (one step of the figure's cloth lead,
## DriverSliceFigure.CLOTH_LEAD; the lead runs along the view ray, this along the normal, so it is
## a measure, not an exact match): pokes and show-through shallower than this are not counted.
const TIE := maxf(EPS, DriverSliceFigure.CLOTH_LEAD)
const CELL := 0.04
const RAY := 0.03
## Views of a place (_seen): HOLE_DIRS directions over a cone of HOLE_CONE degrees about its normal,
## from HOLE_REACH away (the converter's view test uses 16 over 75 degrees within 0.6 m; these
## fall between its directions).
const HOLE_DIRS := 24
const HOLE_CONE := 75.0
const HOLE_REACH := 0.6
## The lowest view a camera takes, as the up part of the direction to it: the table camera looks
## down at least 21.6 degrees (CameraRig.MIN_PITCH); the street camera looks level, and its
## frame's edges a little up. Views from under the figure are no camera's.
const HOLE_LOWEST := -0.2
const POSES := [
	["rest", 0.0],
	["battlewait01", 0.8],
	["walk01", 0.6],
	["punch01", 0.4],
	["spell01", 0.6],
]
const FAMILIES := ["Neutral", "Heroic", "Hulking", "Stout", "Storybook", "Toy", "Willow"]
## crack (cm, a length): a garment's open edges with another of its open edges within CRACK_NEAR
## of the edge's middle, past the faces CRACK_RINGS rings round the edge: the two sides of a seam
## split in the source and simplified island by island (2026-12-17: the kirtle's split-seam and
## mirror variants cracked from neck to waist and passed the three areas above, which count no
## open edge). Counted only where that other edge is the nearest cloth (within a millimeter): the
## store robe's panels overlap, cloth going on past the edge, and no gap shows between them (50-88
## cm a figure read as cracks without this; renders from four sides showed none). Any cloth
## across the edge was the first rule: a clean cape's collar and a sleeve's cuff lie that near
## their own cloth where it bends, and read as cracks.
const CRACK_NEAR := 0.01
const CRACK_RINGS := 2
## cross: the views (degrees: turn round the figure, then down from level) and the rays'
## spacing (m).
const SHOW_VIEWS := [
	Vector2(0, 25), Vector2(60, 25), Vector2(120, 25), Vector2(180, 25), Vector2(240, 25),
	Vector2(300, 25), Vector2(0, 0), Vector2(90, 0), Vector2(180, 0), Vector2(270, 0),
]
const SHOW_STEP := 0.01
## Collision bits: front faces of layer L on bit L (features on FEATURE_BIT), the same faces
## two-sided on bit TWO_SIDED + L.
const FEATURE_BIT := 15
const TWO_SIDED := 16

## `cross_png=<dir>`: each figure and pose's worst view for cross, saved there (gray the surfaces a
## ray meets first, each part its own shade; red the rays counted), named for the figure and pose.
var cross_png := ""
var cross_name := ""


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	var slice := DriverSliceData.load_default()
	for a in args:
		if a.begins_with("data="):
			slice = DriverSliceData.new()
			if not slice.read(a.substr(5)):
				quit(2)
				return
	if slice == null:
		quit(2)
		return
	var outfits: Array = slice.index["outfits"].keys()
	var fams: Array = FAMILIES
	var budget := {}
	var json_path := ""
	for a in args:
		if a.begins_with("outfits="):
			outfits = Array(a.substr(8).split(","))
		elif a.begins_with("families="):
			fams = Array(a.substr(9).split(","))
		elif a == "budget":
			budget = BUDGET
		elif a.begins_with("budget="):
			for kv in a.substr(7).split(","):
				budget[kv.get_slice(":", 0)] = int(kv.get_slice(":", 1))
		elif a.begins_with("json="):
			json_path = a.substr(5)
		elif a.begins_with("cross_png="):
			cross_png = a.substr(10)
	var over := []
	var dirs := _cone(HOLE_DIRS, HOLE_CONE)
	var t0 := Time.get_ticks_msec()
	var totals := {}
	var rows := []
	for outfit in outfits:
		for fam in fams:
			var r := {"families": {fam: 1.0}, "outfit": outfit, "base": "test"}
			var fig := DriverSliceFigure.build(slice, r)
			var line := "%-9s %-8s" % [fam, outfit]
			var worst := {}
			var row := {"family": fam, "outfit": outfit, "poses": {}}
			for p in POSES:
				if p[0] != "rest":
					fig.ensure_clip(p[0])
				cross_name = "%s_%s_%s" % [outfit, fam, p[0]]
				var res := _measure(
					slice, fig, _posed(fig, p[0], p[1]), dirs, _posed(fig, p[0], p[1], true)
				)
				line += (
					" | %s %3d %3d %3d %3d %3d"
					% [String(p[0]).left(5), res.poke, res.through, res.hole, res.crack, res.cross]
				)
				row.poses[p[0]] = {
					"poke": res.poke, "through": res.through, "hole": res.hole, "crack": res.crack,
					"cross": res.cross
				}
				for d in budget:
					if int(res[d]) > int(budget[d]):
						over.append("%s %s %s %s %d" % [fam, outfit, p[0], d, res[d]])
				for b in res.bones:
					worst[b] = int(worst.get(b, 0)) + int(res.bones[b])
				var tk := "%s %s" % [outfit, p[0]]
				if not totals.has(tk):
					totals[tk] = {"poke": 0, "through": 0, "hole": 0, "crack": 0, "cross": 0}
				for d in ["poke", "through", "hole", "crack", "cross"]:
					totals[tk][d] += res[d]
			var top := worst.keys()
			top.sort_custom(func(x, y): return worst[x] > worst[y])
			var tops := []
			for k in mini(3, top.size()):
				tops.append("%s:%d" % [top[k], worst[top[k]]])
			print("QA| %s | %s" % [line, ", ".join(tops)])
			row["bones"] = worst
			rows.append(row)
			fig.free()
	print("QA| totals over %d families (poke through hole crack cross):" % fams.size())
	for tk in totals:
		var t: Dictionary = totals[tk]
		print(
			"QA|   %-22s %4d %4d %4d %4d %4d" % [tk, t.poke, t.through, t.hole, t.crack, t.cross]
		)
	print("QA| %.1f s" % ((Time.get_ticks_msec() - t0) / 1000.0))
	if not json_path.is_empty():
		var f := FileAccess.open(json_path, FileAccess.WRITE)
		var record := {"rows": rows, "totals": totals, "budget": budget, "over": over}
		f.store_string(JSON.stringify(record, "\t"))
		f.close()
	if not budget.is_empty():
		print("QA| budget %s per figure and pose: %s" % [
			budget, "passed" if over.is_empty() else "OVER in %d places" % over.size()])
		for o in over:
			print("QA| OVER %s" % o)
	quit(1 if not over.is_empty() else 0)


## The figure's mesh vertices held at `clip` `time` (rest when "rest"), skinned as the GPU does.
## `unpulled`: the skin where the garments were fit to it, before DriverSliceFigure._pulled.
func _posed(
	fig: DriverSliceFigure, clip: String, time: float, unpulled := false
) -> PackedVector3Array:
	var pose := fig.bone_pose(clip, time)
	var rw: Array[Basis] = pose[0]
	var hp: PackedVector3Array = pose[1]
	var arrays := fig.mesh_instance.mesh.surface_get_arrays(0)
	var pos: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if unpulled:
		var rest := fig.base_rest()
		for vi in rest.size():
			pos[vi] = rest[vi]  # the skin is the mesh's first part
	var bones: PackedInt32Array = arrays[Mesh.ARRAY_BONES]
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS]
	var posed := PackedVector3Array()
	posed.resize(pos.size())
	for vi in pos.size():
		var acc := Vector3.ZERO
		for k in 4:
			var w := weights[4 * vi + k]
			if w > 0.0:
				var j := bones[4 * vi + k]
				acc += (hp[j] + rw[j] * (pos[vi] - fig.shape.h[j])) * w
		posed[vi] = acc
	if fig.hung:
		_push_limbs(fig, posed, arrays[Mesh.ARRAY_COLOR], hp)
	return posed


## The figure shader's limb push on hung cloth (DriverSliceFigure.LIMB_PUSH), as the GPU does it.
func _push_limbs(
	fig: DriverSliceFigure, posed: PackedVector3Array, colors: PackedColorArray, hp: PackedVector3Array
) -> void:
	var caps := fig.limb_capsules(hp)
	var a: PackedVector4Array = caps[0]
	var b: PackedVector3Array = caps[1]
	for v in posed.size():
		if not DriverSliceFigure.is_hung(colors, v):
			continue
		for i in a.size():
			var s := Vector3(a[i].x, a[i].y, a[i].z)
			var d := posed[v] - Geometry3D.get_closest_point_to_segment(posed[v], s, b[i])
			if d.length() < a[i].w and d.length() > 1e-5:
				posed[v] += d * (a[i].w / d.length() - 1.0)


## The three defect counts of one posed figure, and the bones they sit on (each place's vertex's
## first bone). `fit`: the same with the skin unpulled (_posed), which pokes are judged on.
func _measure(
	slice: DriverSliceData,
	fig: DriverSliceFigure,
	posed: PackedVector3Array,
	dirs: Array,
	fit := PackedVector3Array()
) -> Dictionary:
	if fit.is_empty():
		fit = posed
	var bones: PackedInt32Array = fig.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_BONES]
	# Per part, in mesh numbering: every face and the drawn ones (counter-clockwise), its vertices,
	# and smooth normals over its every face.
	var vn := PackedVector3Array()
	vn.resize(posed.size())
	# each vertex's share of its faces' area (a third of each), in cm2
	var va := PackedFloat32Array()
	va.resize(posed.size())
	var parts := []
	for rec in fig.part_record:
		var base := int(rec.base)
		var faces := _shifted(rec.faces, base)
		var drawn := _shifted(rec.drawn, base)
		for k in range(0, faces.size(), 3):
			var a := posed[faces[k]]
			var fn := (posed[faces[k + 1]] - a).cross(posed[faces[k + 2]] - a)
			for m in 3:
				vn[faces[k + m]] += fn
				va[faces[k + m]] += fn.length() * CM2 / 6.0
		var drawn_v := {}
		for f in drawn:
			drawn_v[f] = true
		parts.append({
			"name": rec.name, "layer": int(rec.layer), "base": base, "faces": faces, "drawn": drawn,
			"drawn_v": drawn_v.keys()
		})
	for i in vn.size():
		vn[i] = vn[i].normalized()
	_outward_faces(slice, fig, parts)
	var space := PhysicsServer3D.space_create()
	PhysicsServer3D.space_set_active(space, true)
	var rids := [space]
	var garments := {}
	for g in slice.index["garments"]:
		garments[String(g["name"])] = g
	var bit := 0
	var part_of := {}
	for p in parts:
		# the skin and each garment its own bit, features one between them
		p["bit"] = FEATURE_BIT if p.layer < 0 else bit
		if p.layer >= 0:
			bit += 1
		var front := _body(space, posed, p.drawn, false, p.bit)
		if not front.is_empty():
			part_of[front[0]] = p
		rids.append_array(front)
		rids.append_array(_body(space, posed, p.drawn, true, TWO_SIDED + p.bit))
	assert(bit < FEATURE_BIT, "more parts than collision bits")
	var st := PhysicsServer3D.space_get_direct_state(space)
	var bone_hits := {}
	var poke := 0.0
	var through := 0.0
	var hole := 0.0
	var crack := 0.0
	var cross := 0.0
	for p in parts:
		if p.layer < 0:
			continue
		if p.layer > 0:
			crack += _cracks(posed, p.faces)
		var above := 0
		var below_faces := PackedInt32Array()
		var below_drawn := {}
		for q in parts:
			if q == p or q.layer < 0:
				continue
			if _worn_over(garments, q, p):
				above |= 1 << (TWO_SIDED + q.bit)
			if _worn_over(garments, p, q):
				below_faces.append_array(q.outward)
				for k in range(0, q.drawn.size(), 3):
					below_drawn[Vector3i(q.drawn[k], q.drawn[k + 1], q.drawn[k + 2])] = true
		# poke: this garment's drawn vertices under a lower drawn surface. Near an edge the side is
		# judged by smooth normals over that surface's own faces: over every face of the part, a
		# boot's outer faces and its lining cancel at the rim and point anywhere (2026-12-15: most
		# of the robe's pokes over the store boots were robe points beside the rim, read as sunk).
		if not below_faces.is_empty():
			# Judged on the skin the garments were fit to, its closest face and side there, then the
			# pull credited: on the pulled skin, cloth on a chest sunk an arm's skin pressed onto it
			# took the arm as its closest surface (2026-12-16, Stout's tunic punching: 139 cm2 seen
			# as sunk 3 cm, none drawn).
			var grid := _grid(fit, below_faces)
			var bn := _normals(fit, below_faces)
			# each drawn vertex's depth past TIE under the lower surface: positive where it is sunk and
			# seen, zero where sunk but unseen or under an undrawn face, negative by its clearance
			var depth := {}
			for vi in p.drawn_v:
				var hit := _signed(posed[vi], fit, bn, below_faces, grid)
				var pull := _pull_at(fit, posed, below_faces, hit[1])
				var s: float = hit[0] + pull
				depth[vi] = -minf(s, REACH) - TIE
				if s >= -TIE:
					continue
				depth[vi] = 0.0
				var k: int = hit[1]
				if below_drawn.has(Vector3i(below_faces[k], below_faces[k + 1], below_faces[k + 2])):
					# the lower surface just off its nearest point to the sunk vertex: seen from some
					# camera? (Off the sunk vertex along the face normal it was, which beside an edge
					# lands near the cloth's own surface, and seen past it.)
					var fa := posed[below_faces[k]]
					var fn := (
						(posed[below_faces[k + 1]] - fa).cross(posed[below_faces[k + 2]] - fa).normalized()
					)
					if _seen(st, hit[2] + fn * (0.002 - pull), fn, dirs):
						depth[vi] = -s - TIE
			# the area of the drawn faces under the surface, the depth taken linear over each face
			for k in range(0, p.drawn.size(), 3):
				var f := [p.drawn[k], p.drawn[k + 1], p.drawn[k + 2]]
				var d := [float(depth.get(f[0], -REACH)), float(depth.get(f[1], -REACH)),
					float(depth.get(f[2], -REACH))]
				var share := _sunk_share(d[0], d[1], d[2])
				if share <= 0.0:
					continue
				var a := posed[f[0]]
				var area := (posed[f[1]] - a).cross(posed[f[2]] - a).length() * CM2 / 2.0 * share
				var deepest: int = f[0]
				for m in 3:
					if d[m] > float(depth.get(deepest, -REACH)):
						deepest = f[m]
				poke += area
				_count(bone_hits, slice.bones[bones[4 * deepest]], area)
		# through: this surface's drawn vertices in front of a higher garment's cloth, each along its
		# normal over the surface's outward faces (over every face, a boot's rim takes its lining's
		# too and points anywhere: 2026-12-15, Hulking's boots read as through the robe at the rim)
		if above != 0:
			var front := above >> TWO_SIDED
			var on := _normals(posed, p.outward)
			for vi in p.drawn_v:
				var s := posed[vi]
				var n := on[vi] if on[vi] != Vector3.ZERO else vn[vi]
				var outward := _ray(st, s, s + n * RAY, above)
				if outward:
					continue  # between layers: the outer cloth covers it
				if _ray(st, s - n * TIE, s - n * RAY, front) and _seen(st, s + n * 0.002, n, dirs):
					through += va[vi]
					_count(bone_hits, slice.bones[bones[4 * vi]], va[vi])
		# hole: hidden faces some view reaches
		var shown := {}
		for k in range(0, p.drawn.size(), 3):
			shown[Vector3i(p.drawn[k], p.drawn[k + 1], p.drawn[k + 2])] = true
		if shown.size() * 3 == p.faces.size():
			continue
		for k in range(0, p.faces.size(), 3):
			var f := Vector3i(p.faces[k], p.faces[k + 1], p.faces[k + 2])
			if shown.has(f):
				continue
			var a := posed[f.x]
			var b := posed[f.y]
			var c := posed[f.z]
			var nn := (b - a).cross(c - a)
			if nn.length_squared() < 1e-14:
				continue
			var area := nn.length() * CM2 / 2.0
			nn = nn.normalized()
			var center := (a + b + c) / 3.0
			if _seen(st, center + nn * 0.002, nn, dirs):
				hole += area
				_count(bone_hits, slice.bones[bones[4 * f.x]], area)
	cross = _shows(st, posed, parts, garments, part_of)
	for i in range(1, rids.size()):
		PhysicsServer3D.free_rid(rids[i])  # bodies before their shapes, and both before the space
	PhysicsServer3D.free_rid(space)
	for b in bone_hits:
		bone_hits[b] = roundi(bone_hits[b])
	return {
		"poke": roundi(poke), "through": roundi(through), "hole": roundi(hole),
		"crack": roundi(crack), "cross": roundi(cross), "bones": bone_hits
	}


## cross (cm2): the most area of a lower surface any one view (SHOW_VIEWS) sees in front of the
## outside of a garment worn over it, deeper than TIE and within RAY: rays SHOW_STEP apart over
## the figure, their first drawn face a lower surface's, the upper garment's front faces just
## behind it. Sampled as a camera sees, not by vertex: poke and through test vertices only, and
## missed a raised shoulder's kirtle bulging through a cape's collar between the cape's points
## (2026-12-17, Hulking punching, every kirtle point under the cape). The lines where the two
## surfaces' faces cross were the first try: it read the store robe's clean sleeves (no skin seen
## through them) as crossed more than the cape, where one face's plane or a point along the
## crossing judged how far the lower surface came out. A hem or cuff does not count: past the skin
## or garment showing there, the ray meets the outer garment's inside, its back faces.
func _shows(
	st: PhysicsDirectSpaceState3D, posed: PackedVector3Array, parts: Array, garments: Dictionary,
	part_of: Dictionary
) -> float:
	# per part the bits of the garments worn over it, their front faces, and its drawn faces (by
	# their number in the part's body) that cross one of those garments' or touch one that does
	var uppers := {}
	var crossed := {}
	for q in parts:
		var mask := 0
		var cut := {}
		for p in parts:
			if p != q and p.layer > 0 and q.layer > 0 and _worn_over(garments, p, q):
				mask |= 1 << p.bit
				_crossing_faces(posed, p.drawn, q.drawn, cut)
		uppers[q] = mask
		# the ringed faces themselves, gridded: a ray's hit lies on one of them or not (Jolt
		# reports no face index unless the project turns it on for every query)
		var near := PackedInt32Array()
		for f in _ringed(q.drawn, cut):
			for m in 3:
				near.append(q.drawn[3 * int(f) + m])
		crossed[q] = [near, _grid(posed, near)]
	# every crossing face's corners: only rays through their outlines can count
	var corners := PackedVector3Array()
	for q in crossed:
		for v in crossed[q][0]:
			corners.append(posed[v])
	if corners.is_empty() and cross_png.is_empty():
		return 0.0
	var lo := posed[0]
	var hi := posed[0]
	for v in posed:
		lo = lo.min(v)
		hi = hi.max(v)
	var center := (lo + hi) / 2.0
	var radius := (hi - lo).length() / 2.0
	var cell := SHOW_STEP * SHOW_STEP * CM2
	var steps := int(ceil(radius / SHOW_STEP))
	var worst := 0.0
	var worst_img: Image = null
	for view in SHOW_VIEWS:
		var yaw := deg_to_rad(float(view.x))
		var pitch := deg_to_rad(float(view.y))
		# from a camera `pitch` above level, toward the figure
		var d := -Vector3(sin(yaw) * cos(pitch), sin(pitch), cos(yaw) * cos(pitch))
		var right := d.cross(Vector3.UP).normalized()
		var up := right.cross(d).normalized()
		var area := 0.0
		var img: Image = null
		# the rays to cast: every one (for a picture), or those over a crossing face's outline
		var rays := []
		if not cross_png.is_empty():
			img = Image.create(2 * steps + 1, 2 * steps + 1, false, Image.FORMAT_RGB8)
			img.fill(Color.WHITE)
			for i in range(-steps, steps + 1):
				for j in range(-steps, steps + 1):
					rays.append(Vector2i(i, j))
		else:
			var cells := {}
			for k in range(0, corners.size(), 3):
				var plo := Vector2(INF, INF)
				var phi := Vector2(-INF, -INF)
				for m in 3:
					var r := corners[k + m] - center
					var pt := Vector2(r.dot(right), r.dot(up)) / SHOW_STEP
					plo = plo.min(pt)
					phi = phi.max(pt)
				for i in range(int(floor(plo.x)), int(ceil(phi.x)) + 1):
					for j in range(int(floor(plo.y)), int(ceil(phi.y)) + 1):
						cells[Vector2i(i, j)] = true
			rays = cells.keys()
		for ij in rays:
			var i: int = ij.x
			var j: int = ij.y
			var o := center + right * (i * SHOW_STEP) + up * (j * SHOW_STEP) - d * (radius + 0.5)
			var hit := st.intersect_ray(
				PhysicsRayQueryParameters3D.create(o, o + d * (2.0 * radius + 1.0), (1 << 16) - 1)
			)
			if hit.is_empty():
				continue
			var q: Variant = part_of.get(hit["rid"])
			if img != null:
				# each part its own gray, layer by layer
				var g := 0.25 + 0.6 * float(q.bit if q != null else 0) / FEATURE_BIT
				img.set_pixel(i + steps, steps - j, Color(g, g, g))
			if q == null or int(uppers.get(q, 0)) == 0:
				continue
			var h: Vector3 = hit["position"]
			if not _on_faces(h, posed, crossed[q][0], crossed[q][1]):
				continue  # in front of the garment, not through it (a hand before a sleeve)
			if _ray(st, h + d * TIE, h + d * RAY, uppers[q]):
				area += cell
				if img != null:
					img.set_pixel(i + steps, steps - j, Color.RED)
		if area > worst or worst_img == null:
			worst = maxf(worst, area)
			worst_img = img
	if worst_img != null and worst > 0.0:
		worst_img.save_png(cross_png.path_join(cross_name + ".png"))
	return worst


## Adds to `cut` the number (k / 3) of each face of `lower` that crosses a face of `upper`.
func _crossing_faces(
	posed: PackedVector3Array, upper: PackedInt32Array, lower: PackedInt32Array, cut: Dictionary
) -> void:
	if upper.is_empty() or lower.is_empty():
		return
	var grid := _grid(posed, lower)
	for k in range(0, upper.size(), 3):
		var a := posed[upper[k]]
		var b := posed[upper[k + 1]]
		var c := posed[upper[k + 2]]
		var lo := Vector3i((a.min(b).min(c) / CELL).floor())
		var hi := Vector3i((a.max(b).max(c) / CELL).floor())
		var tried := {}
		for x in range(lo.x, hi.x + 1):
			for y in range(lo.y, hi.y + 1):
				for z in range(lo.z, hi.z + 1):
					for j in grid.get(Vector3i(x, y, z), PackedInt32Array()):
						if tried.has(j) or cut.has(j / 3):
							continue
						tried[j] = true
						var pts := _tri_cut([a, b, c], [posed[lower[j]], posed[lower[j + 1]],
							posed[lower[j + 2]]])
						if pts.size() >= 2:
							cut[j / 3] = true


## Does point h lie on one of `faces` (within 2 mm), found through their `grid`?
func _on_faces(
	h: Vector3, posed: PackedVector3Array, faces: PackedInt32Array, grid: Dictionary
) -> bool:
	for k in grid.get(Vector3i((h / CELL).floor()), PackedInt32Array()):
		var q := _closest(h, posed[faces[k]], posed[faces[k + 1]], posed[faces[k + 2]])
		if h.distance_squared_to(q) < 0.002 * 0.002:
			return true
	return false


## The faces of `faces` numbered in `cut` (k / 3) and those sharing a vertex with one.
static func _ringed(faces: PackedInt32Array, cut: Dictionary) -> Dictionary:
	var verts := {}
	for f in cut:
		for m in 3:
			verts[faces[3 * int(f) + m]] = true
	var out := {}
	for k in range(0, faces.size(), 3):
		if verts.has(faces[k]) or verts.has(faces[k + 1]) or verts.has(faces[k + 2]):
			out[k / 3] = true
	return out


## The points where triangle s's edges pierce triangle t and t's edges pierce s.
static func _tri_cut(s: Array, t: Array) -> Array:
	var pts := []
	for pair in [[s, t], [t, s]]:
		var u: Array = pair[0]
		var v: Array = pair[1]
		for m in 3:
			var hit: Variant = Geometry3D.segment_intersects_triangle(
				u[m], u[(m + 1) % 3], v[0], v[1], v[2]
			)
			if hit != null:
				pts.append(hit)
	return pts


## The length (cm) of `faces`' open edges that have the same faces' cloth within CRACK_NEAR of
## their middle, past CRACK_RINGS rings of faces round the edge (see CRACK_NEAR).
func _cracks(posed: PackedVector3Array, faces: PackedInt32Array) -> float:
	var count := {}
	var by_vert := {}
	for k in range(0, faces.size(), 3):
		for m in 3:
			var a := faces[k + m]
			var b := faces[k + (m + 1) % 3]
			var e := Vector2i(mini(a, b), maxi(a, b))
			count[e] = int(count.get(e, 0)) + 1
			if not by_vert.has(a):
				by_vert[a] = []
			by_vert[a].append(k)
	var grid := _grid(posed, faces)
	var total := 0.0
	for e in count:
		if count[e] != 1:
			continue
		# the faces CRACK_RINGS rings round the edge: its own cloth, not across a gap
		var near := {}
		var verts := {e.x: true, e.y: true}
		for _ring in CRACK_RINGS:
			for v in verts.keys():
				for k in by_vert.get(v, []):
					near[k] = true
					for m in 3:
						verts[faces[k + m]] = true
		# the nearest of this garment's other cloth, and of its other open edges
		var mid := (posed[e.x] + posed[e.y]) / 2.0
		var to_face := INF
		var to_edge := INF
		for k in grid.get(Vector3i((mid / CELL).floor()), PackedInt32Array()):
			if near.has(k):
				continue
			to_face = minf(
				to_face,
				mid.distance_to(_closest(mid, posed[faces[k]], posed[faces[k + 1]], posed[faces[k + 2]]))
			)
			for m in 3:
				var a := faces[k + m]
				var b := faces[k + (m + 1) % 3]
				if count.get(Vector2i(mini(a, b), maxi(a, b)), 0) == 1:
					var q := Geometry3D.get_closest_point_to_segment(mid, posed[a], posed[b])
					to_edge = minf(to_edge, mid.distance_to(q))
		# a gap: the cloth across it ends there. Cloth that goes on past it (the store robe's
		# overlapping panels) covers the edge: nothing shows between.
		if to_edge < CRACK_NEAR and to_edge <= to_face + 0.001:
			total += posed[e.x].distance_to(posed[e.y]) * 100.0
	return total


## Per part its faces a garment worn over it must clear (`outward`): the skin's every face; of a
## garment, the faces turned away from the skin they are bound over, at rest (the converter's
## garment_convert.lift_over keeps the same faces). A lining (turned toward the skin) lies
## inside: at a boot's cuff it is often the boot's nearest face to a robe point just outside,
## which read as sunk under the boot (46 of the robe's 123 pokes were under the boots).
static func _outward_faces(slice: DriverSliceData, fig: DriverSliceFigure, parts: Array) -> void:
	var rest: PackedVector3Array = fig.mesh_instance.mesh.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var skin: Dictionary = parts[0]
	var keys := {}
	for g in slice.index["garments"]:
		keys[String(g["name"])] = String(g["key"])
	for p in parts:
		p["outward"] = p.faces
		if p.layer <= 0 or not keys.has(p.name) or not slice.index["files"].has(keys[p.name] + "_btri"):
			continue
		var btri := slice.ints(keys[p.name] + "_btri")
		var out := PackedInt32Array()
		for k in range(0, p.faces.size(), 3):
			var a := rest[p.faces[k]]
			var fn := (rest[p.faces[k + 1]] - a).cross(rest[p.faces[k + 2]] - a)
			var t := 3 * btri[p.faces[k] - int(p.base)]
			var s := rest[skin.faces[t]]
			var sn := (rest[skin.faces[t + 1]] - s).cross(rest[skin.faces[t + 2]] - s)
			if fn.dot(sn) > 0.0:
				out.append_array([p.faces[k], p.faces[k + 1], p.faces[k + 2]])
		p["outward"] = out


## Smooth normals over `faces` alone (counter-clockwise), for points near their edges.
static func _normals(posed: PackedVector3Array, faces: PackedInt32Array) -> PackedVector3Array:
	var n := PackedVector3Array()
	n.resize(posed.size())
	for k in range(0, faces.size(), 3):
		var a := posed[faces[k]]
		var fn := (posed[faces[k + 1]] - a).cross(posed[faces[k + 2]] - a)
		for m in 3:
			n[faces[k + m]] += fn
	for i in n.size():
		n[i] = n[i].normalized()
	return n


## Is part a worn over part b? Every garment is over the skin. Between garments the exported
## relation decides (b "under" a: the converter's masks and lifts, which also order garments of one
## declared layer from their shapes), else the declared layers; two garments of one layer with no
## relation are each checked as over the other, so wherever they cross shows.
static func _worn_over(garments: Dictionary, a: Dictionary, b: Dictionary) -> bool:
	if b.layer == 0:
		return a.layer > 0
	if a.layer == 0:
		return false
	var ga: Dictionary = garments[a.name]
	var gb: Dictionary = garments[b.name]
	if gb.get("under", {}).has(ga["key"]):
		return true
	if ga.get("under", {}).has(gb["key"]):
		return false
	return a.layer >= b.layer


static func _count(d: Dictionary, key: String, area: float) -> void:
	d[key] = float(d.get(key, 0.0)) + area


static func _shifted(faces: PackedInt32Array, base: int) -> PackedInt32Array:
	var out := faces.duplicate()
	for i in out.size():
		out[i] += base
	return out


## A static body of the counter-clockwise faces on collision bit `bit`, front faces outward
## (rays meet a face from the side its normal points to) or two-sided; [body, shape] to free.
static func _body(
	space: RID, posed: PackedVector3Array, faces: PackedInt32Array, two_sided: bool, bit: int
) -> Array:
	if faces.is_empty():
		return []
	var tris := PackedVector3Array()
	tris.resize(faces.size())
	for k in range(0, faces.size(), 3):
		# Godot's front faces wind clockwise seen from outside.
		tris[k] = posed[faces[k]]
		tris[k + 1] = posed[faces[k + 2]]
		tris[k + 2] = posed[faces[k + 1]]
	var shp := PhysicsServer3D.concave_polygon_shape_create()
	PhysicsServer3D.shape_set_data(shp, {"faces": tris, "backface_collision": two_sided})
	var body := PhysicsServer3D.body_create()
	PhysicsServer3D.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
	PhysicsServer3D.body_add_shape(body, shp)
	PhysicsServer3D.body_set_collision_layer(body, 1 << bit)
	PhysicsServer3D.body_set_space(body, space)
	return [body, shp]


## Does some camera see point o on a surface facing n: a view over the cone `dirs` about n, no
## lower than HOLE_LOWEST, that reaches HOLE_REACH out from o past every drawn face (back faces
## culled)? A defect no camera sees (inside a floor-length skirt's bell, looking up) is not one:
## most of the robe's pokes and show-through over the boots were there, and the
## renders showed none.
static func _seen(st: PhysicsDirectSpaceState3D, o: Vector3, n: Vector3, dirs: Array) -> bool:
	var basis := _frame(n)
	for d in dirs:
		var dw: Vector3 = basis * d
		if dw.y < HOLE_LOWEST:
			continue
		if not _ray(st, o + dw * HOLE_REACH, o, 0xFFFF):
			return true
	return false


static func _ray(st: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3, mask: int) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to, mask)
	return not st.intersect_ray(q).is_empty()


## n unit directions over a cone of `cone` degrees about +z (Fibonacci spiral, half a step turned
## from the converter's so they fall between its directions).
static func _cone(n: int, cone: float) -> Array:
	var out := []
	for i in n:
		var k := i + 0.25
		var cz := 1.0 - (1.0 - cos(deg_to_rad(cone))) * k / n
		var phi := k * PI * (3.0 - sqrt(5.0)) + 0.5
		var r := sqrt(maxf(0.0, 1.0 - cz * cz))
		out.append(Vector3(r * cos(phi), r * sin(phi), cz))
	return out


## A basis taking +z to `n`.
static func _frame(n: Vector3) -> Basis:
	var e1 := n.cross(Vector3.UP if absf(n.y) < 0.9 else Vector3.RIGHT).normalized()
	return Basis(e1, n.cross(e1), n)


## The share of a triangle where a value linear over it (`a`, `b`, `c` at its corners) is positive.
static func _sunk_share(a: float, b: float, c: float) -> float:
	var v := [a, b, c]
	v.sort()
	var lo: float = v[0]
	var mid: float = v[1]
	var hi: float = v[2]
	if hi <= 0.0:
		return 0.0
	if lo > 0.0:
		return 1.0
	if mid <= 0.0:
		# one corner up: the corner triangle cut where each edge from it crosses zero
		return hi * hi / ((hi - lo) * (hi - mid))
	# two corners up: all but the corner triangle at the one down
	return 1.0 - lo * lo / ((hi - lo) * (mid - lo))


func _grid(p: PackedVector3Array, faces: PackedInt32Array) -> Dictionary:
	var grid := {}
	for k in range(0, faces.size(), 3):
		var lo := p[faces[k]].min(p[faces[k + 1]]).min(p[faces[k + 2]])
		var hi := p[faces[k]].max(p[faces[k + 1]]).max(p[faces[k + 2]])
		var a := Vector3i(((lo - Vector3.ONE * REACH) / CELL).floor())
		var b := Vector3i(((hi + Vector3.ONE * REACH) / CELL).floor())
		for x in range(a.x, b.x + 1):
			for y in range(a.y, b.y + 1):
				for z in range(a.z, b.z + 1):
					var key := Vector3i(x, y, z)
					if not grid.has(key):
						grid[key] = PackedInt32Array()
					grid[key].append(k)
	return grid


## How far the face starting at `k` of `faces` lies under where it was fit (`fit`, the skin before
## DriverSliceFigure._pulled; zero off the skin): the mean of its corners'.
static func _pull_at(
	fit: PackedVector3Array, posed: PackedVector3Array, faces: PackedInt32Array, k: int
) -> float:
	if k < 0:
		return 0.0
	var sum := 0.0
	for m in 3:
		sum += fit[faces[k + m]].distance_to(posed[faces[k + m]])
	return sum / 3.0


## [signed distance, face start, closest point] from `g` to the nearest counter-clockwise face
## within REACH: positive outside, signed by the face normal where the closest point is inside the
## face and by the smooth normals `vn` interpolated there on an edge or corner (a face normal
## misjudges points off an edge; smooth normals misjudge a face turned against its neighbors, as at
## a mitten's wrist); [INF, -1, g] when none is near.
func _signed(
	g: Vector3, p: PackedVector3Array, vn: PackedVector3Array, faces: PackedInt32Array,
	grid: Dictionary
) -> Array:
	var cell: Variant = grid.get(Vector3i((g / CELL).floor()))
	if cell == null:
		return [INF, -1, g]
	var best := REACH
	var best_s := INF
	var best_k := -1
	var best_q := g
	for k in cell:
		var a := p[faces[k]]
		var b := p[faces[k + 1]]
		var c := p[faces[k + 2]]
		var q := _closest(g, a, b, c)
		var dist := g.distance_to(q)
		if dist < best:
			best = dist
			best_k = k
			var w := Geometry3D.get_triangle_barycentric_coords(q, a, b, c)
			var n := (
				(b - a).cross(c - a)
				if minf(w.x, minf(w.y, w.z)) >= 0.01
				else vn[faces[k]] * w.x + vn[faces[k + 1]] * w.y + vn[faces[k + 2]] * w.z
			)
			best_s = dist if (g - q).dot(n) >= 0.0 else -dist
			best_q = q
	return [best_s, best_k, best_q]


## Closest point on triangle abc to p (Ericson, Real-Time Collision Detection 5.1.5).
static func _closest(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return a
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return b
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		return a + ab * (d1 / (d1 - d3))
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return c
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		return a + ac * (d2 / (d2 - d6))
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
	var den := 1.0 / (va + vb + vc)
	return a + ab * (vb * den) + ac * (vc * den)
