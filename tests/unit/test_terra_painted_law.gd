extends GutTest
## The derive law (card terraform-p3-held; docs/systems/terraform.md "The bridge"): with the switch
## on, on a map the displaced grid draws, a held core stroke writes nothing into
## MapDocument.heights, and every held reader of the ground reads the derive: after every held frame
## the stroke's live heights (the brush, the snap) and the painted ground's shade texels equal the
## derive's, the bridge's held timers read 0, and after the release the document holds the derive's
## heights (written once, natively in place) with the shade texels still equal. The brush's raycast
## meets the collision at 200 random points once settled. Card terraform-p3-followers adds the held
## followers: the zone map (the derive's zone stage at the load) stays as it was through held frames
## (it reads no heights), an edge stroke's skirt follows every held frame from the derive's mirror,
## and the release's collision tiles build on a worker, the old tiles answering rays until they
## land, then equal to the derive's ground at 200 random samples. Card terraform-p3-falls: a water
## swap's skirt re-add leaves the fed shade field as the derive wrote it. Below, the native halves:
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


## A skirt vertex mirror's stream as bytes (positions, then normal and tangent pairs): the derive's
## (TerraDerive.painted_skirt) or the terrain's kept copy, whose layout is the engine's.
func _skirt_bytes(mirror: Dictionary) -> PackedByteArray:
	return (mirror.positions as PackedFloat32Array).to_byte_array() + (
		(mirror.normals as PackedInt32Array).to_byte_array()
	)


## The zone map without its shore share (RGB of the RGBA8 map): what reads no heights.
func _zone_dry(surfaces: PainterSurfaces) -> PackedByteArray:
	var img := surfaces.zones().zone.duplicate() as Image
	img.convert(Image.FORMAT_RGB8)
	return img.get_data()


## One raise stroke through the editor's routes along map XZ `a` -> `b`, checking the law on every
## held frame (with the rest, card terraform-p3-followers: the zone map's meadow, path and rock
## shares, which read no heights, stay as they were; its shore share follows the wet stage, which
## reads them since card terraform-p3-shore-and-rock); returns the frames that broke it, by reason.
## Leaves the stroke held when
## `release` is false.
func _held_raise(
	rig: TerraRig, surfaces: PainterSurfaces, a: Vector2, b: Vector2, release := true
) -> Dictionary:
	var e := rig.editor
	var s := rig.session()
	var bridge := s.bridge as TerraBridge
	var field := surfaces.ground_field()
	var start := rig.doc.heights.duplicate()
	var zone := _zone_dry(surfaces)
	var broke := {
		"doc": 0, "live": 0, "shade": 0, "timers": 0, "height_at": 0, "ray": 0, "zone": 0
	}
	assert_true(e.begin_height_stroke(HeightBrush.RAISE, 0.0), "the stroke begins")
	for k in FRAMES:
		var p := a.lerp(b, float(k) / FRAMES)
		var q := a.lerp(b, float(k + 1) / FRAMES)
		e.stroke_dab(e.to_world(Vector3(p.x, 0, p.y)), e.to_world(Vector3(q.x, 0, q.y)), 3.0, 1.0 / 30.0)
		e.flush()
		# The frame's pipelined derive lands now rather than on the next frame (TerraBridge.held's
		# `lag`; test_terra_held_pipeline pins that the lag lands the same), so the law is checked
		# on every frame. Not as the stroke's end: the wet dressing waits for that, as in the game.
		bridge.finish_held(false)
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
		# The brush's ray meets the live ground, not the collision the release brings up to date
		# (BrushTool marches raycast_ground while the editor is_sculpting; card terraform-p3-smooth).
		var ray := e.raycast_ground(Vector3(w.x, w.y + 200.0, w.z), Vector3.DOWN)
		var met := not ray.is_empty() and absf(e.to_map(ray.position).y - y) < 1e-3
		broke.ray += 0 if e.is_sculpting() and met else 1
		broke.zone += 0 if _zone_dry(surfaces) == zone else 1
		await get_tree().process_frame
	if release:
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
	var zn: PackedByteArray = s.settled_derive().call("painted_bytes", "ZN", Rect2i())
	if not zn.is_empty():
		assert_eq(surfaces.zones().zone.get_data(), zn, "the zone map is the derive's zone stage")
	for stroke: Array in [[Vector2(-4, -6), Vector2(4, -2)], [Vector2(2, 4), Vector2(-5, 6)]]:
		var copied := field.last_copied
		var broke := await _held_raise(rig, surfaces, stroke[0], stroke[1])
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


## An edge stroke (card terraform-p3-followers): the skirt follows the held frames from the
## derive's own mirror (TerrainSkirt.follow_derive) and so moves mid-stroke; the release hands the
## stroke's collision tiles to a worker (TerrainCollision.flush_async), and until they land a ray
## meets the old tiles; once landed the collision is the derive's ground at RAYS random samples.
func test_an_edge_stroke_moves_the_skirt_and_its_collision_lands_from_a_worker() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	var terrain := rig.root.get_node("AuthoredTerrain") as AuthoredTerrain
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(rig.root, STATE), "the painted look binds")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the load settles")
	surfaces.ground_field().sync(terrain, [surfaces.ground_material()])
	var s := rig.session()
	var width := AuthoredTerrain.skirt_width_m()
	var loaded := TerrainMeshBuilder.skirt_vertex_mirror(rig.doc, width, AuthoredTerrain.SKIRT_FADE_M)
	var skirt := _skirt_bytes(loaded)
	assert_eq(_skirt_bytes(s.settled_derive().call("painted_skirt")), skirt, "the derive's skirt")
	var half := rig.doc.extent_m() * 0.5
	var a := Vector2(-half.x + 0.3, -3.0)
	var follows := TerrainSkirt.held_follows
	var broke := await _held_raise(rig, surfaces, a, Vector2(a.x, 3.0), false)
	for reason in broke:
		assert_eq(broke[reason], 0, "%s on every held frame of the edge stroke" % reason)
	# A headless renderer keeps no vertex stream to read back: the uploads are counted.
	assert_gt(TerrainSkirt.held_follows - follows, FRAMES / 2, "the skirt followed the held frames")
	assert_gt(TerrainSkirt.last_held_vertices, 0, "over the edge's samples")
	var held_skirt := _skirt_bytes(s.settled_derive().call("painted_skirt"))
	assert_ne(held_skirt, skirt, "the derive's skirt moved mid-stroke")
	var collision := terrain.get_node(NodePath(AuthoredTerrain.COLLISION_NAME)) as TerrainCollision
	var mid := rig.doc.world_to_sample(Vector2(a.x, 0.0))
	var at := Vector2i(roundi(mid.x), roundi(mid.y))
	var old := collision.height_at_sample(at.x, at.y)
	var old_ray := _ray_down(rig, Vector2(a.x, 0.0))
	assert_true(rig.editor.end_stroke(), "the stroke is recorded")
	assert_true(collision.is_building(), "the release's tiles build on a worker")
	assert_gt(collision.last_async_tiles, 0, "the stroke's tiles went to it")
	assert_eq(collision.height_at_sample(at.x, at.y), old, "the old tile until it lands")
	assert_almost_eq(_ray_down(rig, Vector2(a.x, 0.0)), old_ray, 1e-4, "a ray meets the old tile")
	for i in 60:
		if not collision.is_building():
			break
		await get_tree().process_frame
	assert_false(collision.is_building(), "the tiles landed")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the release settles")
	assert_gt(_ray_down(rig, Vector2(a.x, 0.0)), old_ray + 0.01, "a ray meets the raised tile")
	# The release refreshed the skirt from the document then written: the bytes the held frames
	# uploaded from the derive (its settle may move them on by the release's own dab).
	var kept: Dictionary = terrain.get("_skirt_mirror")
	assert_eq(_skirt_bytes(kept), _skirt_bytes(s.settled_derive().call("painted_skirt")))
	var truth: PackedFloat32Array = s.settled_derive().call("doc_heights")
	var rng := RandomNumberGenerator.new()
	rng.seed = 2029
	var nx := rig.doc.samples_x()
	var off := 0
	for i in RAYS:
		var x := rng.randi_range(0, nx - 1)
		var z := rng.randi_range(0, rig.doc.samples_z() - 1)
		off += 0 if collision.height_at_sample(x, z) == truth[z * nx + x] else 1
	assert_eq(off, 0, "the collision is the derive's ground at %d random samples" % RAYS)
	surfaces.release()


## A water swap re-adds the skirt (AuthoredTerrain.apply_river_exits) with no height changed (card
## terraform-p3-falls): the fed shade field takes no whole update from the document then, which
## redid every texel a derive had moved (35 to 44 ms of a river release's swap frame at 320 ft),
## and its texels stay the derive's. The zone rebuild the re-add queues runs at once.
func test_a_swap_s_skirt_leaves_a_fed_shade_field_alone() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	var terrain := rig.root.get_node("AuthoredTerrain") as AuthoredTerrain
	var surfaces := PainterSurfaces.new()
	assert_true(surfaces.paint(rig.root, STATE), "the painted look binds")
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the load settles")
	var field := surfaces.ground_field()
	field.sync(terrain, [surfaces.ground_material()])
	assert_true(field.fed(), "the shade field follows the grid's derive")
	await _held_raise(rig, surfaces, Vector2(-4, -6), Vector2(4, -2))
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the release settles")
	var derive := rig.session().settled_derive()
	var shade: PackedByteArray = derive.call("painted_bytes", "SHD", Rect2i())
	assert_eq(field.field().bytes(), shade, "the derive's texels before the swap")
	var wholes := field.whole_updates
	var skirt := terrain.get_skirt()
	terrain.remove_child(skirt)
	terrain.add_child(skirt)
	for i in 3:
		await get_tree().process_frame
	gut.p("zone rebuild after the re-add %.2f ms" % (surfaces.last_zone_usec / 1000.0))
	assert_eq(field.whole_updates, wholes, "no whole update from the document")
	assert_eq(field.field().bytes(), shade, "the texels are still the derive's")
	surfaces.release()


## The world height where a vertical physics ray at map XZ `p` meets the terrain's collision tiles
## (walls and props excluded), NAN for a miss.
func _ray_down(rig: TerraRig, p: Vector2) -> float:
	var e := rig.editor
	var ground := (rig.root.get_node("AuthoredTerrain") as AuthoredTerrain).get_collision_bodies()
	var space := (rig.root as Node3D).get_world_3d().direct_space_state
	var top := e.to_world(Vector3(p.x, 60.0, p.y))
	var query := PhysicsRayQueryParameters3D.create(top, e.to_world(Vector3(p.x, -60.0, p.y)))
	var hit := space.intersect_ray(query)
	while not hit.is_empty() and not hit.collider in ground:
		query.exclude = query.exclude + [hit.rid]
		hit = space.intersect_ray(query)
	return (hit.position as Vector3).y if not hit.is_empty() else NAN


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
