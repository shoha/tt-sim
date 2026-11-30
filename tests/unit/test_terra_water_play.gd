extends GutTest
## The water to play on from the derive (card terraform-p3-water; TerraWaterBodies). With the switch
## on, on the corpus map with its pond made deep: AuthoredWater makes no per-body collision or zone;
## the tile bodies and zones hold the derive's WL; a token dropped in the water lands where
## WaterSurface's depth rule puts it over WL (WL less the draft in the deep pond, the bed in the
## wadeable river), under Classic (AuthoredWater draws its meshes) and under Painted (the field
## draws, AuthoredWater makes no mesh) alike; after a raise across the rivers the bodies follow the
## release and equal a fresh cut of the settled derive.

const CELLS := Vector2i(24, 24)
const MAX_FRAMES := 600
## The corpus pond's depth here: deep enough to float a token (WaterSurface.FLOAT_DEPTH_M).
const POND_DEPTH := 1.9
const TOLERANCE := 0.02


func after_each() -> void:
	TerraCore.switch_override = null


## The corpus map under the switch, its pond deep: [root, session, corpus, doc].
func _map() -> Array:
	TerraCore.switch_override = true
	var c := TerraCorpus.build(CELLS)
	for p: Dictionary in c.terra.prims:
		if int(p["kind"]) == TerraCore.POND:
			var data: PackedFloat32Array = (p["data"] as PackedFloat32Array).duplicate()
			data[0] = POND_DEPTH
			c.replace(int(p["id"]), data)
	var doc := MapDocument.create_flat(CELLS, "grass", "v", 3)
	doc.terra = c.terra
	var root := await MapSourceLoader.new(get_tree()).build_async("", doc)
	add_child(root)
	return [root, root.get_node("TerraSession") as TerraSession, c, doc]


## Waits for the session and the bridge's water to land and the bodies to be cut; lands them.
func _settle(s: TerraSession, bodies: TerraWaterBodies) -> bool:
	for i in MAX_FRAMES:
		if s.is_ready() and not (s.bridge as TerraBridge).water_pending():
			break
		await get_tree().process_frame
	bodies.finish()
	for i in 2:
		await get_tree().physics_frame
	return s.is_ready()


## Two samples of flat water (a 3 x 3 block of samples all wet at one level): the deepest, and one
## wadeable at least 0.15 m deep. {"deep": Vector2i, "wade": Vector2i}, a key missing when none.
func _samples(wl: PackedFloat32Array, h: PackedFloat32Array, doc: MapDocument) -> Dictionary:
	var nx := doc.samples_x()
	var nz := doc.samples_z()
	var out := {}
	var deepest := 0.0
	for z in range(2, nz - 2):
		for x in range(2, nx - 2):
			var at := z * nx + x
			var depth := wl[at] - h[at]
			if depth <= 0.15:
				continue
			var flat := true
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var n := at + dz * nx + dx
					flat = flat and wl[n] > h[n] and absf(wl[n] - wl[at]) < 1e-5
			if not flat:
				continue
			if depth >= WaterSurface.FLOAT_DEPTH_M + 0.1 and depth > deepest:
				deepest = depth
				out["deep"] = Vector2i(x, z)
			elif depth <= WaterSurface.FLOAT_DEPTH_M - 0.2 and not out.has("wade"):
				out["wade"] = Vector2i(x, z)
	return out


## Where a token lands at sample `at` against what the depth rule says over WL there.
func _lands(
	root: Node3D, doc: MapDocument, wl: PackedFloat32Array, h: PackedFloat32Array, at: Vector2i
) -> Dictionary:
	var space := root.get_world_3d().direct_space_state
	var p := doc.sample_to_world(Vector2(at))
	var xz := Vector3(p.x, 0.0, p.y)
	var i := at.y * doc.samples_x() + at.x
	var top := wl[i] + 3.0
	var water := WaterSurface.water_below(space, xz, top)
	var landing := WaterSurface.landing_below(space, xz, top)
	var floats := WaterSurface.floats_for(water.get("floats"), wl[i] - h[i])
	return {
		"surface": float(water.get("y", NAN)),
		"floats_meta": water.get("floats"),
		"y": landing.y,
		"want": WaterSurface.landing_y(h[i], wl[i], floats),
		"wl": wl[i],
		"h": h[i],
	}


## The landings at the deep and the wadeable sample hold the depth rule over WL.
func _check_landings(root: Node3D, doc: MapDocument, derive: Object, label: String) -> void:
	var wl: PackedFloat32Array = derive.call("doc_water")
	var h: PackedFloat32Array = derive.call("doc_heights")
	var picks := _samples(wl, h, doc)
	assert_true(picks.has("deep"), label + ": the deep pond has a flat sample past the float depth")
	assert_true(picks.has("wade"), label + ": the water has a wadeable flat sample")
	for key: String in ["deep", "wade"]:
		if not picks.has(key):
			continue
		var got := _lands(root, doc, wl, h, picks[key])
		gut.p("%s %s: %s" % [label, key, got])
		assert_almost_eq(got["surface"], got["wl"], TOLERANCE, label + ": the surface is WL")
		assert_null(got["floats_meta"], label + ": no float class, the depth decides")
		assert_almost_eq(got["y"], got["want"], TOLERANCE, label + ": the depth rule's landing")
		if key == "deep":
			var want: float = got["wl"] - WaterSurface.DRAFT_M
			assert_almost_eq(got["y"], want, TOLERANCE, label + ": floats WL less the draft")
		else:
			assert_almost_eq(got["y"], got["h"], TOLERANCE, label + ": wades on the bed")


## Per body name its faces.
func _faces(bodies: TerraWaterBodies) -> Dictionary:
	var out := {}
	for body in bodies.bodies():
		var shape := (body.get_child(0) as CollisionShape3D).shape as ConcavePolygonShape3D
		out[String(body.name)] = shape.get_faces()
	return out


func test_a_token_lands_on_the_derived_water_in_both_looks() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var m: Array = await _map()
	var root: Node3D = m[0]
	var s: TerraSession = m[1]
	var doc: MapDocument = m[3]
	var water := root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	var bodies := root.get_node_or_null(TerraWaterBodies.NODE_NAME) as TerraWaterBodies
	assert_not_null(water, "the map has its document's water")
	assert_not_null(bodies, "the load made the water to play on")
	if water == null or bodies == null:
		root.free()
		return
	assert_true(await _settle(s, bodies), "the load settles")
	assert_true(water.derived, "beside a session the water is the derive's")
	var own := 0
	for child in water.get_children():
		own += 1 if child is StaticBody3D or child is WaterZone else 0
	assert_eq(own, 0, "AuthoredWater makes no collision or zone on a section map")
	assert_gt(bodies.bodies().size(), 0, "the tiles carry the water's collision")
	assert_gt(bodies.zones().size(), 0, "and its zones")
	# Classic: AuthoredWater draws its meshes, the play is the derive's.
	assert_not_null(water.get_mesh_instance(), "Classic draws AuthoredWater's surface")
	_check_landings(root, doc, s.settled_derive(), "classic")
	# Painted: the field draws, AuthoredWater makes no mesh; the play is the same.
	var wf := PainterWaterField.new()
	var material := ShaderMaterial.new()
	material.shader = load(PainterWater.SHADER) as Shader
	assert_true(wf.attach(root, material), "the field draws the map")
	assert_false(water.drawn, "the painted field draws instead")
	assert_null(water.get_mesh_instance(), "no surface mesh under Painted")
	assert_null(water.get_falls_instance(), "no falls mesh under Painted")
	_check_landings(root, doc, s.settled_derive(), "painted")
	wf.detach()
	assert_true(water.drawn, "letting the field go draws AuthoredWater again")
	water.finish_refresh()
	assert_not_null(water.get_mesh_instance(), "Classic's surface is back")
	root.free()


func test_the_bodies_follow_a_raise_across_the_rivers() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var m: Array = await _map()
	var root: Node3D = m[0]
	var s: TerraSession = m[1]
	var c: TerraCorpus = m[2]
	var doc: MapDocument = m[3]
	var bodies := root.get_node(TerraWaterBodies.NODE_NAME) as TerraWaterBodies
	assert_true(await _settle(s, bodies), "the load settles")
	var before := _faces(bodies)
	var landed := bodies.landed
	var dabs: Array = []
	for k in 12:
		dabs.append([18.0 + k * 1.2, 20.0 + k * 0.5, 2.5, 0.6, 0])
	s.apply({"op": "add", "kind": TerraCore.STROKE, "data": c.dabs(dabs)})
	assert_true(await _settle(s, bodies), "the raise lands")
	assert_gt(bodies.landed, landed, "the release's tiles landed")
	var after := _faces(bodies)
	assert_ne(after, before, "the raise moved the water's collision")
	var fresh := TerraWaterBodies.new()
	var t0 := Time.get_ticks_usec()
	fresh.follow(s.settled_derive(), doc)
	fresh.finish()
	gut.p(
		(
			"a whole cut: %d tiles with water, %d zones, %.1f ms"
			% [fresh.bodies().size(), fresh.zones().size(), (Time.get_ticks_usec() - t0) / 1000.0]
		)
	)
	assert_eq(after, _faces(fresh), "the followed bodies equal a fresh cut of the settled derive")
	fresh.free()
	root.free()
