extends GutTest
## The derive law (card terraform-p3-held; docs/systems/terraform.md "The bridge"): with the switch
## on, on a map the displaced grid draws, a held core stroke writes nothing into
## MapDocument.heights, and every held reader of the ground reads the derive: after every held frame
## the stroke's live heights (the brush, the snap) and the painted ground's shade texels equal the
## derive's, the bridge's held timers read 0, and after the release the document holds the derive's
## heights (written once, natively in place) with the shade texels still equal. The brush's raycast
## meets the collision at 200 random points once settled. Below, the native halves:
## TerraDerive.write_doc writes in place and only where the bits differ, and a held derive defers
## the rule fields to the next one, which then equals an undeferred derive bit for bit.

const STATE := {"sheet": "core", "mood": "summer", "elevation": 45.0}
const FRAMES := 14
const RAYS := 200

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraCore.switch_override = null
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


func _painted(c: TerraCorpus) -> RefCounted:
	var n := c.make_derive()
	assert_true(TerraCore.set_painted(n, c.map_doc), "the derive takes the plan")
	n.call("derive")  # The plan's first derive runs the Painted stages over the whole map.
	return n


func test_write_doc_writes_in_place_where_the_bits_differ() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := TerraCorpus.build()
	var n := _painted(c)
	var heights: PackedFloat32Array = n.call("doc_heights")
	var alias := heights  # Shared by reference, as the document's holders share its array.
	var w := c.map_doc.samples_x()
	for k in 5:
		heights[(10 + k) * w + 20 + k * 3] += 1.0
	var rect: Rect2i = n.call("write_doc", "H2", Rect2i(), heights)
	assert_eq(rect, Rect2i(20, 10, 13, 5), "the tight rect of the samples that differed")
	assert_eq(alias, n.call("doc_heights"), "written in place: every holder sees it")
	assert_eq(n.call("write_doc", "H2", Rect2i(), heights), Rect2i(), "nothing differs now")
	var texels := PackedByteArray()
	texels.resize((n.call("painted_bytes", "SHD", Rect2i()) as PackedByteArray).size())
	var shade: Rect2i = n.call("write_doc", "SHD", Rect2i(0, 0, w, c.map_doc.samples_z()), texels)
	assert_true(shade.has_area(), "the shade texels were written")
	assert_eq(texels, n.call("painted_bytes", "SHD", Rect2i()), "equal to the stage's bytes")
	var short := PackedFloat32Array([1.0, 2.0])
	assert_eq(n.call("write_doc", "H2", Rect2i(), short), Rect2i(), "another grid: refused")
	assert_eq(short, PackedFloat32Array([1.0, 2.0]), "and left as it was")


func test_a_held_derive_defers_the_rule_fields_exactly() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := TerraCorpus.build()
	var held := _painted(c)
	var plain := _painted(c)
	var id := 9000
	var dab := c.dabs([[20.0, 22.0, 3.0, 0.3, 0]])
	for n: RefCounted in [held, plain]:
		n.call("set_prim", id, TerraCore.STROKE, dab)
		n.call("derive")
	var before: PackedByteArray = held.call("painted_bytes", "RF", Rect2i())
	for k in 6:
		var more := c.dabs([[21.0 + k, 22.5 + k * 0.3, 3.0, 0.3, 0]])
		held.call("append_dabs", id, more)
		plain.call("append_dabs", id, more)
		held.call("set_held", true)
		var result: Dictionary = held.call("derive")
		assert_true(bool(held.call("set_held", false)), "frame %d: a region waits" % k)
		assert_false((result["painted"]["RF"] as Rect2i).has_area(), "frame %d: deferred" % k)
		assert_true((result["painted"]["SHD"] as Rect2i).has_area(), "frame %d: shade live" % k)
		plain.call("derive")
	assert_eq(held.call("painted_bytes", "RF", Rect2i()), before, "the rule fields waited")
	var caught: Dictionary = held.call("derive")
	assert_true((caught["painted"]["RF"] as Rect2i).has_area(), "the next derive runs them")
	assert_false(held.call("set_held", false), "nothing waits after it")
	var a: Dictionary = held.call("digests")
	var b: Dictionary = plain.call("digests")
	for key in ["H2", "SHD", "RF", "SKP", "SKN", "ZN"]:
		assert_eq(a[key], b[key], "%s equals the undeferred derive" % key)


## One raise stroke through the editor's routes along map XZ `a` -> `b`, checking the law on every
## held frame; returns the frames that broke it, by reason.
func _held_raise(rig: TerraRig, field: PainterGroundField, a: Vector2, b: Vector2) -> Dictionary:
	var e := rig.editor
	var s := rig.session()
	var bridge := s.bridge as TerraBridge
	var start := rig.doc.heights.duplicate()
	var broke := {"doc": 0, "live": 0, "shade": 0, "timers": 0, "height_at": 0}
	assert_true(e.begin_height_stroke(HeightBrush.RAISE, 0.0), "the stroke begins")
	for k in FRAMES:
		var p := a.lerp(b, float(k) / FRAMES)
		var q := a.lerp(b, float(k + 1) / FRAMES)
		e.stroke_dab(e.to_world(Vector3(p.x, 0, p.y)), e.to_world(Vector3(q.x, 0, q.y)), 3.0, 1.0 / 30.0)
		e.flush()
		var derive := s.settled_derive()
		if derive == null:
			continue
		var truth: PackedFloat32Array = derive.call("doc_heights")
		broke.doc += 0 if rig.doc.heights == start else 1
		broke.live += 0 if e.heights.live_heights() == truth else 1
		var texels: PackedByteArray = derive.call("painted_bytes", "SHD", Rect2i())
		broke.shade += 0 if field.field().bytes() == texels else 1
		broke.timers += 0 if bridge.last_write_usec + bridge.last_queue_usec == 0 else 1
		var w := e.to_world(Vector3(q.x, 0, q.y))
		var at := rig.doc.world_to_sample(Vector2(q.x, q.y))
		var y := ScatterGenerator.triangle_height(truth, rig.doc.samples_x(), rig.doc.samples_z(), at)
		var brush := e.to_map(Vector3(w.x, e.ground_height_at(w), w.z)).y
		broke.height_at += 0 if absf(brush - y) < 1e-5 else 1
		await get_tree().process_frame
	assert_true(e.end_stroke(), "the stroke is recorded")
	return broke


func test_a_held_raise_reads_the_derive_and_writes_the_document_once() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	var terrain := rig.root.get_node("AuthoredTerrain") as AuthoredTerrain
	assert_not_null(terrain.ground_grid, "the switch-on map draws with the grid")
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(rig.root, STATE), "the painted look binds")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the load settles")
	var field := surfaces.ground_field()
	field.sync(terrain, [surfaces.ground_material()])
	assert_true(field.fed(), "the shade field follows the grid's derive")
	var s := rig.session()
	assert_eq(field.field().bytes(), s.settled_derive().call("painted_bytes", "SHD", Rect2i()))
	for stroke: Array in [[Vector2(-4, -6), Vector2(4, -2)], [Vector2(2, 4), Vector2(-5, 6)]]:
		var copied := field.last_copied
		var broke := await _held_raise(rig, field, stroke[0], stroke[1])
		for reason in broke:
			assert_eq(broke[reason], 0, "%s on every held frame of %s" % [reason, str(stroke)])
		assert_gt(field.last_copied, copied, "the shade field took the derive's texels")
		assert_true(await TerraRig.settle(get_tree(), [rig]), "the release settles")
		var derive := s.settled_derive()
		assert_eq(rig.doc.heights, derive.call("doc_heights"), "the document after the settle")
		assert_eq(
			field.field().bytes(), derive.call("painted_bytes", "SHD", Rect2i()), "the shade after"
		)
		assert_false(bool(derive.call("set_held", false)), "no rule fields wait")
	await _rays_meet_the_collision(rig)
	surfaces.release()


## The brush's raycast (AuthoringEditor.raycast_ground) against the physics raycast on the terrain's
## collision tiles (TerrainCollision) at RAYS random points, slanted as a camera's ray.
func _rays_meet_the_collision(rig: TerraRig) -> void:
	for i in 3:
		await get_tree().physics_frame
	var e := rig.editor
	var ground := (rig.root.get_node("AuthoredTerrain") as AuthoredTerrain).get_collision_bodies()
	var space := (rig.root as Node3D).get_world_3d().direct_space_state
	var rng := RandomNumberGenerator.new()
	rng.seed = 2026
	var half := rig.doc.extent_m() * 0.45
	var far := 0
	var missed := 0
	var worst := 0.0
	for i in RAYS:
		var p := Vector3(rng.randf_range(-half.x, half.x), 0.0, rng.randf_range(-half.y, half.y))
		var dir := Vector3(rng.randf_range(-0.4, 0.4), -1.0, rng.randf_range(-0.4, 0.4)).normalized()
		var from := e.to_world(p) - dir * 40.0
		var ours := e.raycast_ground(from, dir)
		var query := PhysicsRayQueryParameters3D.create(from, from + dir * 200.0)
		var theirs := space.intersect_ray(query)
		# Only the ground's tiles: walls and props carry colliders of their own.
		while not theirs.is_empty() and not theirs.collider in ground:
			query.exclude = query.exclude + [theirs.rid]
			theirs = space.intersect_ray(query)
		if ours.is_empty() or theirs.is_empty():
			missed += 1
			continue
		var d := (ours.position as Vector3).distance_to(theirs.position)
		worst = maxf(worst, d)
		far += 1 if d > 0.01 else 0
	gut.p("raycast vs collision: worst %.5f m over %d rays" % [worst, RAYS])
	assert_eq(missed, 0, "every ray meets both")
	assert_eq(far, 0, "within a centimetre of the collision (worst %.5f m)" % worst)
