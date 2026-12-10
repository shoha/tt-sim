extends GutTest
## The painted water from the derive (card terraform-p3-water; PainterWaterField's source,
## TerraWaterField.take, PainterWaterTiles). With the switch on, on the corpus map with its bridge:
## the field PainterWaterField draws is the derive's (TerraWaterField), it follows a held raise
## across both corpus rivers frame by frame (the bridge hands every land() to follow(), the update
## runs on a worker) and, once the release has landed, equals a whole build of the settled derive
## bit for bit, its tiles drawing exactly the whole mesh's triangles. The tiles of a whole build
## carry exactly the whole mesh's vertices.

const CELLS := Vector2i(24, 24)
const MAX_FRAMES := 600
const DABS := 24
const STRESS := 40
## A follow job's input keys (PainterWaterField._start_source_job), sorted.
const INPUT_KEYS := [
	"arrival",
	"band",
	"doc",
	"instant",
	"now",
	"rect",
	"sample",
	"seq",
	"settled",
	"snap",
	"source",
	"timed",
]
const KEYS: Array[String] = [
	"w", "ew", "depth", "energy", "steep", "shore", "lateral", "flow_u", "foot", "owner"
]


func after_each() -> void:
	TerraCore.switch_override = null
	PainterWaterPack.verify = false


func _settle(s: TerraSession, wf: PainterWaterField) -> bool:
	for i in MAX_FRAMES:
		if s.is_ready() and not wf.updating():
			return true
		await get_tree().process_frame
	return s.is_ready()


## One raise dab across both rivers (test_terra_bridge_law's line), `k` of DABS.
func _dab(c: TerraCorpus, k: int) -> PackedFloat32Array:
	return c.dabs([[18.0 + k * 0.6, 20.0 + k * 0.25, 2.5, 0.25, 0]])


## gut.p, and the line appended to user://test_terra_water_follow.txt (the numbers outlive the run).
func _report(line: String) -> void:
	gut.p(line)
	var path := "user://test_terra_water_follow.txt"
	var mode := FileAccess.READ_WRITE if FileAccess.file_exists(path) else FileAccess.WRITE
	var file := FileAccess.open(path, mode)
	if file != null:
		file.seek_end()
		file.store_line(line)


func _material() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(PainterWater.SHADER) as Shader
	return m


## The corpus map under the switch: [root, session, corpus].
func _map() -> Array:
	TerraCore.switch_override = true
	var c := TerraCorpus.build(CELLS)
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	doc.terra = c.terra
	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child(root)
	return [root, root.get_node("TerraSession") as TerraSession, c, doc]


## Whether `wf`'s field equals a whole build of `derive` on `doc` (every key), with the tiles'
## triangles the whole mesh's.
func _equals_build(wf: PainterWaterField, derive: Object, doc: MapDocument, label: String) -> void:
	var fresh := TerraWaterField.build(derive, doc)
	for key in KEYS:
		assert_true(wf.field.get(key) == fresh.field.get(key), "%s: %s equals a build" % [label, key])
	var whole := WaterFieldMesh.build(fresh.field)
	assert_eq(wf.counts.get("triangles", -1), whole.triangles, label + ": the tiles draw the mesh")


func test_the_tiles_carry_the_whole_mesh() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var m: Array = await _map()
	var s: TerraSession = m[1]
	var f := TerraWaterField.build(s.settled_derive(), m[3]).field
	var whole := WaterFieldMesh.build(f)
	var tiles := PainterWaterTiles.tiles_of(f, Rect2i(Vector2i.ZERO, f.size))
	var built := WaterFieldNative.mesh_tiles(WaterFieldNative.instance(), f, tiles)
	var arrays: Array = whole.arrays
	var by_pos := {}
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var c0: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM0]
	var c1: PackedFloat32Array = arrays[Mesh.ARRAY_CUSTOM1]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	for i in verts.size():
		by_pos[verts[i]] = [normals[i], c0.slice(i * 4, i * 4 + 4), c1.slice(i * 4, i * 4 + 4)]
	var triangles := 0
	var off := 0
	for b: Dictionary in built:
		triangles += int(b.triangles)
		if b.arrays.is_empty():
			continue
		var tv: PackedVector3Array = b.arrays[Mesh.ARRAY_VERTEX]
		var tn: PackedVector3Array = b.arrays[Mesh.ARRAY_NORMAL]
		var t0: PackedFloat32Array = b.arrays[Mesh.ARRAY_CUSTOM0]
		var t1: PackedFloat32Array = b.arrays[Mesh.ARRAY_CUSTOM1]
		for i in tv.size():
			var want: Array = by_pos.get(tv[i], [])
			var got := [tn[i], t0.slice(i * 4, i * 4 + 4), t1.slice(i * 4, i * 4 + 4)]
			off += 0 if want == got else 1
	_report("whole %d triangles in %d tiles" % [whole.triangles, tiles.size()])
	assert_gt(whole.triangles, 1000, "the corpus has water")
	assert_eq(triangles, whole.triangles, "the tiles draw every triangle once")
	assert_eq(off, 0, "every tile vertex is the whole mesh's")
	(m[0] as Node).free()


func test_the_water_follows_a_held_raise_and_lands_as_a_build() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var m: Array = await _map()
	var root: Node3D = m[0]
	var s: TerraSession = m[1]
	var c: TerraCorpus = m[2]
	var doc: MapDocument = m[3]
	var bridge := s.bridge as TerraBridge
	# Card river-perf: every follow's band of the textures, blitted in, equals the whole pack.
	PainterWaterPack.verify = true
	PainterWaterPack.checked = 0
	PainterWaterPack.mismatches = 0
	var wf := PainterWaterField.new()
	assert_true(wf.attach(root, _material()), "the field draws the map")
	assert_not_null(wf.source, "a section map's field comes from the derive")
	assert_eq(bridge.water_view(), wf, "the bridge hands its landings to the field")
	assert_not_null(wf.node, "the water is drawn")
	_equals_build(wf, s.settled_derive(), doc, "the attach")
	var id := s.apply({"op": "add", "kind": TerraCore.STROKE, "data": _dab(c, 0)})
	assert_true(await _settle(s, wf), "the press lands")
	_equals_build(wf, s.settled_derive(), doc, "the press")
	var moved := 0
	var followed := 0
	var stale := 0
	var checked := 0
	var takes := PackedFloat32Array()
	var lands := PackedFloat32Array()
	for k in range(1, DABS):
		# The depth: a raise lifts the bed under the river's level (the level itself moves only past
		# its reach's dead band).
		var before := wf.field.depth
		assert_eq(bridge.held({"op": "append", "id": id, "data": _dab(c, k)}), id)
		takes.append(float(wf.timings.get("take", 0.0)))
		# Card river-ship: with the continuous river (the default) the raise across the corpus rivers
		# forms a fall on its first dabs, and a held landing that forms a fall draws in its own frame
		# on the main thread (PainterWaterField.follow, _land_now): handed over as surely as a job.
		var forming: bool = wf.source.get("fall_forming") == true
		followed += 1 if wf.updating() or forming or wf.field.depth != before else 0
		# Headless frames outrun the worker: every other frame waits for its landing, the rest go on
		# while it runs (the follows meanwhile merge into one).
		for i in 100 if k % 2 == 0 else 1:
			await get_tree().process_frame
			if not wf.updating():
				break
		if k % 2 == 0 and not wf.updating():
			# Landed: the field is the held derive's, as a whole build of it.
			var fresh := TerraWaterField.build(s.settled_derive(), doc)
			stale += 0 if wf.field.depth == fresh.field.depth and wf.field.w == fresh.field.w else 1
			checked += 1
		if wf.field.depth != before:
			moved += 1
			lands.append(float(wf.timings.get("mesh", 0.0)) + float(wf.timings.get("textures", 0.0)))
	takes.sort()
	lands.sort()
	_report(
		(
			"held: %d frames followed on a worker, the field moved on %d; take median %.3f ms, "
			+ "landing (tiles + textures) median %.3f max %.3f ms; last worker %s"
		)
		% [
			followed,
			moved,
			takes[takes.size() / 2],
			lands[lands.size() / 2] if lands else 0.0,
			lands[-1] if lands else 0.0,
			wf.timings.get("worker", {}),
		]
	)
	assert_gt(followed, DABS / 2, "the held frames hand their derive to the field")
	assert_gt(moved, 0, "the water moves mid-stroke (the raise lifts a bank under a river)")
	assert_gt(checked, DABS / 4, "held frames landed while the stroke went on")
	assert_eq(stale, 0, "every landed held frame is the held derive's water")
	wf.finish_update()
	_equals_build(wf, s.settled_derive(), doc, "the last held frame")
	assert_eq(s.apply({"op": "append", "id": id, "data": _dab(c, DABS)}), id)
	assert_true(await _settle(s, wf), "the release lands")
	wf.finish_update()
	_equals_build(wf, s.settled_derive(), doc, "the release")
	_report("bands checked %d, differing %d" % [PainterWaterPack.checked, PainterWaterPack.mismatches])
	assert_gt(PainterWaterPack.checked, 0, "the follows packed bands")
	assert_eq(PainterWaterPack.mismatches, 0, "every band merged equals the whole pack")
	wf.detach()
	assert_null(bridge.water_view(), "a detached field lets the bridge go")
	root.free()


## Card water-job-race: held follows back to back while their jobs run (a second follow merged
## into the next one meanwhile, waiting() reading the input while the task runs, every fourth
## landed early by finish_update()), every landing checked before it lands: the input still
## read-only with exactly its launch keys (nothing written after the launch), and a completed
## task's output holding the update's time and a Rect2i changed. The race it guards (main-thread
## writes into the dictionary the worker filled) is timing-dependent; this test does not
## reproduce it deterministically on the old
## code, it pins who owns which dictionary.
func test_back_to_back_follows_share_no_dictionary_with_the_worker() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var m: Array = await _map()
	var root: Node3D = m[0]
	var s: TerraSession = m[1]
	var c: TerraCorpus = m[2]
	var bridge := s.bridge as TerraBridge
	var wf := PainterWaterField.new()
	assert_true(wf.attach(root, _material()), "the field draws the map")
	var id := s.apply({"op": "add", "kind": TerraCore.STROKE, "data": _dab(c, 0)})
	assert_true(await _settle(s, wf), "the press lands")
	var started := 0
	var landed := 0
	var checked := 0
	var bad := 0
	var reads := 0
	var at_once := 0
	for k in STRESS:
		bridge.held({"op": "append", "id": id, "data": _dab(c, 1 + k % (DABS - 1))})
		if not wf.updating():
			# Card river-ship: a frame forming a fall lands on the main thread (no job to race).
			at_once += 1 if wf.source.get("fall_forming") == true else 0
			await _settle(s, wf)
			continue
		started += 1
		bridge.held({"op": "append", "id": id, "data": _dab(c, 1 + (k + 1) % (DABS - 1))})
		if k % 4 == 3:
			wf.finish_update()
			landed += 1
		while wf.updating():
			var until := Time.get_ticks_msec() + 10000
			while not WorkerThreadPool.is_task_completed(wf._task) and Time.get_ticks_msec() < until:
				reads += 1 if wf.waiting() else 0
				OS.delay_msec(1)
			var keys := wf._job.keys()
			keys.sort()
			bad += 0 if wf._job.is_read_only() and keys == INPUT_KEYS else 1
			if WorkerThreadPool.is_task_completed(wf._task):
				var out := wf._out
				bad += 0 if out.has("ms") and out.get("changed") is Rect2i else 1
				checked += 1
			wf.finish_update()
			landed += 1
		await _settle(s, wf)
	gut.p(
		(
			"stress: %d follows started, %d forming at once, %d landed (%d checked on completion), "
			+ "%d waiting reads"
		)
		% [started, at_once, landed, checked, reads]
	)
	# Card river-ship: the frames forming a fall land at once (the 190 model formed none here), so
	# the jobs are the rest: the held frames start jobs or land at once, and the jobs are checked.
	assert_gt(started + at_once, STRESS / 2, "the held frames start jobs or land a forming fall")
	assert_gt(started, 0, "the held frames start jobs")
	assert_gte(checked * 2, started, "completed jobs were checked before landing")
	assert_eq(bad, 0, "every input stayed read-only and every output has ms and a Rect2i changed")
	wf.detach()
	root.free()
