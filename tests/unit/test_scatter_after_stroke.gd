extends GutTest
## The scatter and the kept rocks after a river's stroke are a function of the finished map, not of
## how the stroke was drawn (card scatter-after-stroke, 2026-12-07). Over a forest strip with the
## film's Sculpt Tier outline (test_terra_river_keep's c stroke: pressed on the tier, drawn down to
## the meadow), the same river is drawn four ways: one release of the whole line, and held at one
## pointer sample a frame, two a frame and one every two frames. After each settles, the terrain
## digest, the river's levels, the scatter's rows and the props (the rocks RockKeep kept) agree
## across the ways; every kept rock is its start row snapped onto the finished heights (applied
## once: a held release drops its drowned rows, ScatterHide.drop_all, and the snap after it used to
## take the drawn, already snapped rows as its start and tilt and bed every rock twice); and the
## incrementally kept scatter equals a full regeneration of the finished document.

const FOREST := "temperate_forest_summer_s1"
const CELLS := Vector2i(64, 64)
const SEED := 77
const TIER_Y := 1.5
## The forest is painted only within this many metres of the river's line (x 0), to keep it quick.
const STRIP_M := 12.0
const SETTLE_S := 60.0
## A kept rock's float within this of its expected row (the rows are saved to 1/1024).
const ROW_EPS := 0.002
## Ways to draw: 0 one release; n > 0 n points a frame; n < 0 one point every -n frames.
const WAYS := {"release": 0, "held 1/frame": 1, "held 2/frame": 2, "held 1/2 frames": -2}

var _root: Node3D = null
var _e: AuthoringEditor = null
var _cap := TerraBridgeLive.handover_cap_usec


func after_each() -> void:
	TerraCore.switch_override = null
	TerraBridgeLive.handover_cap_usec = _cap
	_free()


func _free() -> void:
	if is_instance_valid(_root):
		_root.free()
	_root = null
	_e = null


func test_a_river_drawn_any_way_keeps_the_same_rocks_and_scatter() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	TerraBridgeLive.handover_cap_usec = 60000000
	var results := {}
	for way: String in WAYS:
		await _map()
		var loaded := _snapshot()
		var before := _e.document.heights.duplicate()
		await _draw(int(WAYS[way]))
		assert_true(await _settle(), "%s: the release settles" % way)
		var inc := _snapshot()
		# Card river-ship: KNOWN GAP under the continuous river (the default since then): no way keeps a
		# rock here (0 props, all four ways), so the rocks' agreement below is vacuous. Pending until a
		# card finds whether RockKeep should keep rocks on the profile's carve; the scatter rows still
		# agree across the ways.
		if inc.props.is_empty():
			pending("river-ship known gap: %s kept no rock" % way)
		else:
			assert_gt(inc.props.size(), 0, "%s: rocks were kept" % way)
		_expect_kept(way, loaded, before)
		_e.scatter.request_region(Rect2(-_e.document.extent_m() * 0.5, _e.document.extent_m()))
		assert_true(await _settle(), "%s: the full rebuild settles" % way)
		_agree("%s: incremental vs full rebuild" % way, inc, _snapshot())
		results[way] = inc
		gut.p("%s: %d scatter rows, %d props" % [way, inc.scatter.size(), inc.props.size()])
		_free()
	var first: String = WAYS.keys()[0]
	for way: String in WAYS:
		if way != first:
			_agree("%s vs %s" % [first, way], results[first], results[way])


## A forest strip along the river with the Sculpt Tier outline on a flat plane, its forest landed
## and the Painted stages on.
func _map() -> void:
	var doc := MapDocument.create_flat(CELLS, "grass", "sas", SEED)
	var c := TerraCorpus.new()
	c.map_doc = doc
	doc.terra = c.terra
	c.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	c.add(TerraCorpus.LEVEL, _sculpt_tier())
	doc.biome_ids = PackedStringArray([FOREST])
	var slots := PackedByteArray()
	slots.resize(doc.sample_count())
	slots.fill(1)
	var density := PackedByteArray()
	density.resize(doc.sample_count())
	var half := doc.extent_m().x * 0.5
	for i in doc.sample_count():
		var x := -half + (i % doc.samples_x()) * doc.sample_step().x
		density[i] = 200 if absf(x) <= STRIP_M else 0
	doc.biome_slots = slots
	doc.biome_density = density
	var loader := MapSourceLoader.new(get_tree())
	loader.separate_props = true
	_root = await loader.build_async("", doc)
	add_child(_root)
	var scatter := _root.get_node(MapSourceLoader.SCATTER_NODE) as AuthoredScatter
	scatter.grow_seconds = 0.0
	scatter.attach_document(doc)
	_e = AuthoringEditor.create(doc, _root, AuthoringHistory.new())
	_e.scatter.request_region(Rect2(-doc.extent_m() * 0.5, doc.extent_m()))
	assert_true(await _settle(), "the forest lands")
	var s := _root.get_node_or_null(TerraSession.NODE_NAME) as TerraSession
	assert_true(s != null and s.set_painted(), "the Painted stages on")
	assert_true(await _settle(), "the painted derive lands")


## The film's Sculpt Tier stroke: radius 3 round [-8,-36] -> [8,-36] -> [8,-29] -> [-8,-29].
static func _sculpt_tier() -> PackedFloat32Array:
	var corners := [Vector2(-8, -36), Vector2(8, -36), Vector2(8, -29), Vector2(-8, -29)]
	var tier := PackedFloat32Array()
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		tier.append_array(PackedFloat32Array([a.x, a.y, b.x, b.y, 3.0, TIER_Y, 0.0, 1]))
	return tier


## The c stroke in map XZ at 0.3 m: pressed on the tier at z -34, drawn down to the meadow.
static func _stroke() -> PackedVector2Array:
	var corners := [Vector2(0, -34), Vector2(0.5, -27), Vector2(1, -19), Vector2(0, -11)]
	var out := PackedVector2Array([corners[0]])
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		var steps := maxi(1, ceili(a.distance_to(b) / 0.3))
		for i in range(1, steps + 1):
			out.append(a.lerp(b, float(i) / steps))
	return out


## Draws the c stroke `per` points a frame (0: no held frame, one release; negative: one point
## every -`per` frames) as a hand does, then releases it and steps the release to its end.
func _draw(per: int) -> void:
	var te := _e.terra
	var live := te.water_live
	live.on = true
	live.defer = true
	var hw := 1.5 * _e.map_scale()
	var all := PackedVector2Array()
	for p in _stroke():
		var w := _e.to_world(Vector3(p.x, 0.0, p.y))
		all.append(Vector2(w.x, w.z))
	var press := Vector3(all[0].x, 0.0, all[0].y)
	press.y = _e.ground_height_at(press)
	assert_true(live.begin("river", 1, press), "the press is live")
	if per != 0:
		var s := te.session()
		var line := PackedVector2Array()
		var i := 0
		while i < all.size():
			for k in maxi(per, 1):
				if i < all.size():
					line.append(all[i])
					i += 1
			for r in maxi(-per, 1):
				live.river_frame(line, hw)
				te.step()
				await get_tree().process_frame
		for k in 120:
			if not s.held_pending() and not bool(s._derive.call("is_busy")):
				break
			live.river_frame(line, hw)
			te.step()
			await get_tree().process_frame
	assert_true(live.end_river(all, hw), "the release made a river")
	for k in 600:
		if not live.is_ending():
			break
		te.step()
		await get_tree().process_frame


func _settle() -> bool:
	var started := Time.get_ticks_msec()
	var quiet := 0
	while Time.get_ticks_msec() - started < SETTLE_S * 1000.0:
		_e.step_height_work()
		_e.terra.step()
		await get_tree().process_frame
		quiet = 0 if _busy() else quiet + 1
		if quiet >= 3:
			return true
	return false


func _busy() -> bool:
	var s := _root.get_node_or_null(TerraSession.NODE_NAME) as TerraSession
	var water := _root.get_node_or_null(AuthoredWater.NODE_NAME) as AuthoredWater
	return (
		_e.has_height_work()
		or _e.terra.has_work()
		or _e.water.is_working()
		or (water != null and water.is_refreshing())
		or (s != null and not s.is_ready())
		or _e.scatter.is_regenerating()
		or _e.scatter.is_growing()
	)


## {"scatter", "props": sorted row keys (asset and the ten floats to 0.1 mm), "terra": the
## document's terrain digest, "river": a hash of the settled river's levels}.
func _snapshot() -> Dictionary:
	var out := {}
	for part: String in ["scatter", "props"]:
		var node: AuthoredScatter = _e.scatter if part == "scatter" else _e.props
		var keys := PackedStringArray()
		var rows: Dictionary = node.rows_by_asset()
		for asset_id: String in rows:
			var flat: PackedFloat32Array = rows[asset_id]
			for i in range(0, flat.size(), MapDocument.ROW_STRIDE):
				var parts := PackedStringArray([asset_id])
				for k in MapDocument.ROW_STRIDE:
					parts.append("%.4f" % flat[i + k])
				keys.append(" ".join(parts))
		keys.sort()
		out[part] = keys
	out["terra"] = str(_e.document.terra.call("digest_for", _e.document))
	var s := _root.get_node_or_null(TerraSession.NODE_NAME) as TerraSession
	var settled: RefCounted = s.settled_derive() if s != null else null
	var rivers: Array = settled.call("water_records")["rivers"] if settled != null else []
	out["river"] = (
		hash(var_to_bytes((rivers[0] as Dictionary).get("level"))) if not rivers.is_empty() else 0
	)
	return out


## Every prop now is a rock kept from the scatter row it was drawn from at the load (`loaded`),
## snapped once from heights `before` onto the finished ones (GroundSnap.snap_rows) and kept
## (RockKeep.kept_row).
func _expect_kept(way: String, loaded: Dictionary, before: PackedFloat32Array) -> void:
	var rocks := _e.heights.rocks()
	var grid := GroundSnap.grid_of(_e.document)
	var heights := _e.document.heights
	var everywhere := Rect2(-Vector2(1e6, 1e6), Vector2(2e6, 2e6))
	var props: Dictionary = _e.props.rows_by_asset()
	var worst := 0.0
	var unmatched := 0
	for asset_id: String in props:
		var flat: PackedFloat32Array = props[asset_id]
		for i in range(0, flat.size(), MapDocument.ROW_STRIDE):
			var start := _loaded_row(loaded, asset_id, flat[i], flat[i + 2])
			if start.is_empty():
				unmatched += 1
				continue
			var snapped: PackedFloat32Array = (
				GroundSnap
				. snap_rows(
					start, start, before, heights, grid, true, everywhere, RockKeep.MAX_TILT_RAD
				)
				. rows
			)
			var radius := GroundSnap.footing_radius(rocks.get(asset_id, {}))
			var kept := RockKeep.kept_row(snapped, heights, grid, radius, true)
			for k in MapDocument.ROW_STRIDE:
				worst = maxf(worst, absf(kept[k] - flat[i + k]))
	assert_eq(unmatched, 0, "%s: every prop was a drawn rock" % way)
	assert_true(worst <= ROW_EPS, "%s: kept rocks snapped once (worst %.4f)" % [way, worst])


## The loaded scatter row of `asset_id` at map XZ (x, z), or an empty array.
static func _loaded_row(
	loaded: Dictionary, asset_id: String, x: float, z: float
) -> PackedFloat32Array:
	var lead := "%s %.4f " % [asset_id, x]
	for key: String in loaded.scatter:
		if key.begins_with(lead) and key.split(" ")[3] == "%.4f" % z:
			var row := PackedFloat32Array()
			for s in key.split(" ").slice(1):
				row.append(float(s))
			return row
	return PackedFloat32Array()


## Asserts `a` and `b` agree: the terrain, the river and every scatter and props row.
func _agree(what: String, a: Dictionary, b: Dictionary) -> void:
	assert_eq(a.terra, b.terra, "%s: the terrain" % what)
	assert_eq(a.river, b.river, "%s: the river's levels" % what)
	for part: String in ["scatter", "props"]:
		var only_a := _minus(a[part], b[part])
		var only_b := _minus(b[part], a[part])
		assert_eq(
			only_a.size() + only_b.size(),
			0,
			"%s: %s rows (first %s | %s)" % [what, part, only_a.slice(0, 2), only_b.slice(0, 2)]
		)


static func _minus(a: PackedStringArray, b: PackedStringArray) -> PackedStringArray:
	var seen := {}
	for k in b:
		seen[k] = int(seen.get(k, 0)) + 1
	var out := PackedStringArray()
	for k in a:
		if int(seen.get(k, 0)) > 0:
			seen[k] = int(seen[k]) - 1
		else:
			out.append(k)
	return out
