extends RefCounted

## Render-job probe (`call` op) for the look study's probe P2, cliffs (card look-cliffs, branch
## only: docs/research/2026-11-29-painted-earth-water/look_study.md section 1). Three arms on one
## view: main (today's rock role), A (the ground shader paints a face as planes: `cliff_arm` 1 on
## the painted ground's materials) and B (a rock kit: plantgen's rocks from the core library
## dressed along each riser, face-oriented, scaled to the riser and sunk at its foot, small stones
## below as scree; the face behind them dark, `cliff_arm` 2). B is built into its own saved level
## (`kit`), so its rocks go through the real play path: the authored scatter, the painted prop
## shader, contact and dabs. step.action:
##   save {folder, replace}   saves the open authoring map as a PREFIX test level.
##   kit {folder, seed, replace}  adds the kit's rows to the open map's scatter and saves it as
##                            `folder` (after `save` of the plain map: the kit is not undone).
##   arm {arm}                sets cliff_arm on every painted ground material (0, 1, 2) and shows
##                            the kit's rocks only for arm 2 (a kit level's in-run A/B).
##   tris                     the kit's instances and triangles, beside the whole scatter's.
##   cleanup                  deletes every PREFIX level.

const PREFIX := "_look-cliffs_"
## The kit: boulders for the faces, medium rocks for low risers and the face's ledges, small
## stones for the scree. None is in the temperate forest's rules, so their nodes are the kit's.
const BOULDERS: Array[String] = [
	"Rock_Boulder_summer_02_alpine_meadow",
	"Rock_Boulder_summer_03_alpine_meadow",
	"Rock_Boulder_summer_07_boreal_taiga",
]
const MEDIUM: Array[String] = [
	"Rock_Medium_summer_06_alpine_meadow",
	"Rock_Medium_summer_07_alpine_meadow",
	"Rock_Medium_summer_08_alpine_meadow",
]
const SMALL: Array[String] = ["Stone_Small_summer_04", "Stone_Small_summer_05"]
## A face: ground steeper than this rise over run (about 45 degrees) on the document's heights.
const FACE_GRAD := 1.0
## Where a face ends, going up or down it: ground under this rise over run.
const FLAT_GRAD := 0.45
## Risers lower than this (m) take no kit.
const MIN_RISE_M := 0.5
## How far (m) the march looks for a face's foot and top.
const MARCH_M := 8.0
const MARCH_STEP_M := 0.2
## A rock's height as a share of its riser's (random in the range), its most height (m), and the
## share of its height sunk below the foot.
const RISE_SHARE := Vector2(0.55, 0.95)
const MAX_ROCK_M := 3.4
const SINK := 0.18
## Faces taller than this (m) also take a ledge rock half way up, pushed this share of its depth
## into the face.
const LEDGE_RISE_M := 3.0
const LEDGE_SINK := 0.45
## Scree stones per foot rock, and how far (in riser heights, clamped in metres) they run out.
const SCREE_N := Vector2i(3, 6)
const SCREE_RUN := Vector2(0.4, 2.4)
## How near (m) to water the kit goes (_wet).
const WET_M := 1.4

static var _aabbs: Dictionary = {}
static var _ids: Dictionary = {}


static func run(base: Node, step: Dictionary) -> String:
	match String(step.get("action", "")):
		"save":
			return _save(base, String(step.get("folder", "")), bool(step.get("replace", false)))
		"kit":
			return _kit(base, step)
		"arm":
			return _arm(base, int(step.get("arm", 0)))
		"tris":
			return _tris(base)
		"cleanup":
			return _cleanup()
	return "unknown action %s" % step.get("action", "")


static func _save(base: Node, folder: String, replace: bool) -> String:
	var ctrl: AuthoringController = base.get("_authoring_controller")
	if ctrl == null or not folder.begins_with(PREFIX):
		return "no authoring controller, or not a %s folder" % PREFIX
	ctrl.call("_sync_document")
	return _write(ctrl, folder, replace)


static func _write(ctrl: AuthoringController, folder: String, replace: bool) -> String:
	var path := LevelManager.folder_path(folder)
	if DirAccess.dir_exists_absolute(path):
		if not replace:
			return "folder %s exists; not touching it (replace: true overwrites)" % folder
		LevelManager.delete_level_folder(path)
	DirAccess.make_dir_recursive_absolute(path)
	var saved := ctrl.level.duplicate(true) as LevelData
	saved.level_name = folder
	saved.level_folder = folder
	var ok := AuthoringController.write_level(saved, ctrl.document, null)
	return "saved %s: %s" % [folder, str(ok)]


## Deletes every PREFIX level, nothing else.
static func _cleanup() -> String:
	var dir := DirAccess.open(LevelManager.levels_dir)
	if dir == null:
		return "no levels folder"
	var removed := PackedStringArray()
	for folder in dir.get_directories():
		if folder.begins_with(PREFIX):
			LevelManager.delete_level_folder(LevelManager.folder_path(folder))
			removed.append(folder)
	return "removed %d: %s" % [removed.size(), str(removed)]


# ---------------------------------------------------------------------------------------------
# Arm switch and counts
# ---------------------------------------------------------------------------------------------


static func _arm(base: Node, arm: int) -> String:
	var mats := {}
	for node in base.get_tree().root.find_children("*", "GeometryInstance3D", true, false):
		var gi := node as GeometryInstance3D
		var candidates: Array = [gi.material_override]
		var mi := gi as MeshInstance3D
		if mi != null and mi.mesh != null:
			for s in mi.mesh.get_surface_count():
				candidates.append(mi.get_surface_override_material(s))
		for m: Variant in candidates:
			var sm := m as ShaderMaterial
			if sm != null and sm.shader != null and "painter_ground" in sm.shader.resource_path:
				mats[sm.get_instance_id()] = sm
	for sm: ShaderMaterial in mats.values():
		sm.set_shader_parameter(&"cliff_arm", arm)
	var shown := 0
	for mm in _kit_nodes(base):
		mm.visible = arm == 2
		shown += 1
	return "cliff_arm %d on %d materials; kit nodes %d %s" % [
		arm, mats.size(), shown, "shown" if arm == 2 else "hidden"
	]


static func _kit_nodes(base: Node) -> Array[MultiMeshInstance3D]:
	var out: Array[MultiMeshInstance3D] = []
	var stems: Array[String] = []
	for id: String in BOULDERS + MEDIUM + SMALL:
		stems.append(id.validate_node_name())
	for node in base.get_tree().root.find_children("*", "MultiMeshInstance3D", true, false):
		for stem in stems:
			if String(node.name).contains(stem):
				out.append(node as MultiMeshInstance3D)
				break
	return out


static func _tris(base: Node) -> String:
	var kit := {}
	for mm in _kit_nodes(base):
		kit[mm.get_instance_id()] = true
	var totals := {"kit_inst": 0, "kit_tris": 0, "all_inst": 0, "all_tris": 0}
	for node in base.get_tree().root.find_children("*", "MultiMeshInstance3D", true, false):
		var mmi := node as MultiMeshInstance3D
		if mmi.multimesh == null or mmi.multimesh.mesh == null:
			continue
		var n := mmi.multimesh.visible_instance_count
		if n < 0:
			n = mmi.multimesh.instance_count
		var tris := n * _mesh_tris(mmi.multimesh.mesh)
		totals.all_inst += n
		totals.all_tris += tris
		if kit.has(mmi.get_instance_id()):
			totals.kit_inst += n
			totals.kit_tris += tris
	return (
		"kit %d instances %d triangles; all scatter MultiMeshes %d instances %d triangles"
		% [totals.kit_inst, totals.kit_tris, totals.all_inst, totals.all_tris]
	)


static func _mesh_tris(mesh: Mesh) -> int:
	var tris := 0
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var index: Variant = arrays[Mesh.ARRAY_INDEX]
		if index is PackedInt32Array and not (index as PackedInt32Array).is_empty():
			tris += (index as PackedInt32Array).size() / 3
		else:
			tris += (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size() / 3
	return tris


# ---------------------------------------------------------------------------------------------
# The kit placer
# ---------------------------------------------------------------------------------------------


## Walks the open map's faces and adds the kit's rows: a foot rock every so often along each
## riser (spacing by the riser's height), a ledge rock on tall faces, scree stones in a cone below
## each foot rock. Saves the map as `folder`.
static func _kit(base: Node, step: Dictionary) -> String:
	var ctrl: AuthoringController = base.get("_authoring_controller")
	var folder := String(step.get("folder", ""))
	if ctrl == null or not folder.begins_with(PREFIX):
		return "no authoring controller, or not a %s folder" % PREFIX
	ctrl.call("_sync_document")
	var doc := ctrl.document
	var rng := RandomNumberGenerator.new()
	rng.seed = int(step.get("seed", 7))
	var faces := _face_points(doc)
	_shuffle(faces, rng)
	var accepted: Array[Vector3] = []  # x, z, spacing
	var rows := {}
	var counts := {"foot": 0, "ledge": 0, "scree": 0, "faces": faces.size()}
	for p: Vector2 in faces:
		var g := _grad(doc, p)
		if g.length() < FACE_GRAD:
			continue
		var down := -g.normalized()
		var foot := _march(doc, p, down)
		var top := _march(doc, p, -down)
		var rise := _h(doc, top) - _h(doc, foot)
		if rise < MIN_RISE_M:
			continue
		if _wet(doc, foot) or _wet(doc, p):
			continue
		var spacing := clampf(rise * 0.8, 1.0, 3.2)
		var free := true
		for a in accepted:
			if Vector2(a.x, a.y).distance_to(foot) < minf(spacing, a.z):
				free = false
				break
		if not free:
			continue
		accepted.append(Vector3(foot.x, foot.y, spacing))
		var target := minf(rise * rng.randf_range(RISE_SHARE.x, RISE_SHARE.y), MAX_ROCK_M)
		var pool := BOULDERS if target > 1.1 else MEDIUM
		var asset := pool[rng.randi() % pool.size()]
		# The foot rock stands a little up the face from its foot, its back in the face.
		var at := foot - down * minf(foot.distance_to(p) * 0.35, 0.6)
		_add(rows, asset, _row(asset, at, _h(doc, foot), down, target, SINK, rng))
		counts.foot += 1
		if rise > LEDGE_RISE_M:
			var mid := foot.lerp(top, rng.randf_range(0.4, 0.6))
			var ledge_h := minf(rise * rng.randf_range(0.3, 0.45), MAX_ROCK_M * 0.8)
			var ledge := BOULDERS[rng.randi() % BOULDERS.size()]
			var mid_at := mid + down * 0.3
			_add(rows, ledge, _row(ledge, mid_at, _h(doc, mid), down, ledge_h, LEDGE_SINK, rng))
			counts.ledge += 1
		# The scree: a cone of small stones out from the foot.
		var tangent := Vector2(-down.y, down.x)
		for k in rng.randi_range(SCREE_N.x, SCREE_N.y):
			var run_m := clampf(rise * rng.randf_range(0.15, 0.6), SCREE_RUN.x, SCREE_RUN.y)
			var side := rng.randf_range(-0.5, 0.5) * (0.6 + run_m * 0.6)
			var s_at := foot + down * run_m + tangent * side
			if _grad(doc, s_at).length() > FACE_GRAD or _wet(doc, s_at):
				continue
			var small := SMALL[rng.randi() % SMALL.size()] if rng.randf() < 0.7 else MEDIUM[0]
			var size := rng.randf_range(0.18, 0.5) * (1.0 - run_m / (SCREE_RUN.y * 1.6))
			_add(rows, small, _row(small, s_at, _h(doc, s_at), down, size, 0.12, rng))
			counts.scree += 1
	var missing := PackedStringArray()
	for asset: String in rows:
		# Rows are made on the row grid (MapRowsCodec), as the generator's are.
		var flat: PackedFloat32Array = rows[asset]
		MapDocumentIO.snap_rows(flat)
		var key := _palette_id(asset)
		if key.is_empty():
			missing.append(asset)
			continue
		doc.scatter[key] = flat
	if not missing.is_empty():
		push_warning("look_cliffs kit: not in the palette: %s" % ", ".join(missing))
	var line := _write(ctrl, folder, bool(step.get("replace", false)))
	return "kit: %d face samples, %d foot rocks, %d ledge rocks, %d scree stones; %s" % [
		counts.faces, counts.foot, counts.ledge, counts.scree, line
	]


## True within WET_M of a water body's course (a river's half width added) or outline: the kit
## keeps out of the water and off a fall's lip.
static func _wet(doc: MapDocument, p: Vector2) -> bool:
	for body in doc.water_bodies:
		for i in body.points.size():
			var half := body.half_widths[i] if i < body.half_widths.size() else 0.0
			if p.distance_to(body.points[i]) < half + WET_M:
				return true
	return false


## Every other sample whose gradient passes FACE_GRAD, as map points.
static func _face_points(doc: MapDocument) -> Array[Vector2]:
	var out: Array[Vector2] = []
	for z in range(2, doc.samples_z() - 2, 2):
		for x in range(2, doc.samples_x() - 2, 2):
			var p := doc.sample_to_world(Vector2(x, z))
			if _grad(doc, p).length() >= FACE_GRAD:
				out.append(p)
	return out


static func _shuffle(points: Array[Vector2], rng: RandomNumberGenerator) -> void:
	for i in range(points.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var t := points[i]
		points[i] = points[j]
		points[j] = t


## From `p` along `dir` until the ground is gentler than FLAT_GRAD (the face's foot going down,
## its top going up), at most MARCH_M.
static func _march(doc: MapDocument, p: Vector2, dir: Vector2) -> Vector2:
	var q := p
	var walked := 0.0
	while walked < MARCH_M:
		q += dir * MARCH_STEP_M
		walked += MARCH_STEP_M
		if _grad(doc, q).length() < FLAT_GRAD:
			return q
	return q


## One kit row: `asset` at map point `at`, its base `sink` of its height below `ground_y`, its
## height `target` m, its broad side along the contour (local x along it, local z out of the face
## along `down`), turned a little and leaned back into the face.
static func _row(
	asset: String,
	at: Vector2,
	ground_y: float,
	down: Vector2,
	target: float,
	sink: float,
	rng: RandomNumberGenerator
) -> PackedFloat32Array:
	var box := _aabb(asset)
	var s := target / maxf(box.size.y, 0.05)
	var stretch := rng.randf_range(1.0, 1.25)
	var out_dir := Vector3(down.x, 0.0, down.y)
	# along x up = out of the face: a right-handed frame.
	var along := Vector3(down.y, 0.0, -down.x)
	var basis := Basis(along, Vector3.UP, out_dir).orthonormalized()
	basis = Basis(Vector3.UP, rng.randf_range(-0.35, 0.35)) * basis
	basis = Basis(along, -rng.randf_range(0.05, 0.25)) * basis
	var q := basis.get_rotation_quaternion()
	var scale := Vector3(s, s * stretch, s)
	var y := ground_y - sink * target - box.position.y * scale.y
	return PackedFloat32Array([at.x, y, at.y, q.x, q.y, q.z, q.w, scale.x, scale.y, scale.z])


## The palette's id for a library asset id (the palette keys assets by biome, "<biome>/<asset>";
## a bare id resolves to nothing, and its rows were dropped at load). "" when none has it.
static func _palette_id(bare: String) -> String:
	if _ids.has(bare):
		return _ids[bare]
	var found := ""
	for key: String in PaletteLibrary.get_palette(PaletteLibrary.DEFAULT_ROOT)["assets"]:
		if key == bare or key.ends_with("/" + bare):
			found = key
			break
	_ids[bare] = found
	return found


static func _add(rows: Dictionary, asset: String, row: PackedFloat32Array) -> void:
	# Read, grow and store back: a packed array read out of a Dictionary is a copy, so appending to
	# it in place left every asset's rows empty (the first kit level saved assets of no rows).
	var flat: PackedFloat32Array = rows.get(asset, PackedFloat32Array())
	flat.append_array(row)
	rows[asset] = flat


static func _aabb(asset: String) -> AABB:
	if not _aabbs.has(asset):
		var resolved := PaletteLibrary.resolve(_palette_id(asset))
		var mesh := resolved.get("mesh") as Mesh
		_aabbs[asset] = mesh.get_aabb() if mesh != null else AABB(Vector3(-0.5, 0, -0.5), Vector3.ONE)
	return _aabbs[asset]


## The document's height at map point `p`, bilinear between samples.
static func _h(doc: MapDocument, p: Vector2) -> float:
	var s := doc.world_to_sample(p)
	var x0 := clampi(floori(s.x), 0, doc.samples_x() - 2)
	var z0 := clampi(floori(s.y), 0, doc.samples_z() - 2)
	var fx := clampf(s.x - x0, 0.0, 1.0)
	var fz := clampf(s.y - z0, 0.0, 1.0)
	var h := doc.heights
	var a := lerpf(h[doc.sample_index(x0, z0)], h[doc.sample_index(x0 + 1, z0)], fx)
	var b := lerpf(h[doc.sample_index(x0, z0 + 1)], h[doc.sample_index(x0 + 1, z0 + 1)], fx)
	return lerpf(a, b, fz)


## The height gradient (rise over run per axis) at `p`, by central differences one sample apart.
static func _grad(doc: MapDocument, p: Vector2) -> Vector2:
	var st := doc.sample_step()
	var gx := (_h(doc, p + Vector2(st.x, 0.0)) - _h(doc, p - Vector2(st.x, 0.0))) / (2.0 * st.x)
	var gz := (_h(doc, p + Vector2(0.0, st.y)) - _h(doc, p - Vector2(0.0, st.y))) / (2.0 * st.y)
	return Vector2(gx, gz)
