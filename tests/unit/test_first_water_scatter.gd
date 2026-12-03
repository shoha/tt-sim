extends GutTest

## A local edit stays local in the scatter (card first-water-swap; docs/systems/authored_scatter.md
## "Regions"): over a forest map with a terrain section and its session's Painted stages on (the
## derive writes the wet dressing), the plants and props outside an edit's footprint (its brush
## plus MARGIN_M) are the same assets at the same places before and after it lands, for the map's
## first water (which re-tables the ground's layers and marks the whole grid edited), a second
## water, and a raised hill. The scatter regenerates only what request_region() names; the
## whole-grid ground_edited reaches the ground's followers, never the scatter.

const FOREST := "temperate_forest_summer_s1"
const MAP_CELLS := 24
const SEED := 77
## How far past the brush an edit may move plants: the regenerated area's reach (rules read
## normals, curvature and the dressing a few metres off) and a 2 m tile.
const MARGIN_M := 8.0
## An instance moved further than this, or of another asset, is a change.
const MATCH_M := 0.5
const SETTLE_S := 45.0
const POND_R := 3.0
const FIRST := Vector2(-10, -10)
const SECOND := Vector2(10, 10)
const HILL := Vector2(10, -10)

var _root: Node3D = null
var _e: AuthoringEditor = null


func after_each() -> void:
	TerraCore.switch_override = null
	if is_instance_valid(_root):
		_root.free()
	_root = null
	_e = null


func _map() -> void:
	TerraCore.switch_override = true
	var doc := MapDocument.create_flat(Vector2i(MAP_CELLS, MAP_CELLS), "grass", "fw", SEED)
	doc.terra = TerraDoc.new()
	doc.biome_ids = PackedStringArray([FOREST])
	var slots := PackedByteArray()
	slots.resize(doc.sample_count())
	slots.fill(1)
	var density := PackedByteArray()
	density.resize(doc.sample_count())
	density.fill(200)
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
	assert_not_null(s, "a terra session")
	if s != null:
		assert_true(s.set_painted(), "the Painted stages on")
		assert_true(await _settle(), "the painted derive lands")


## Frames until the editor's work and the scatter's regeneration and growth are done.
func _settle() -> bool:
	var started := Time.get_ticks_msec()
	var quiet := 0
	while Time.get_ticks_msec() - started < SETTLE_S * 1000.0:
		_e.step_height_work()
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
		or _e.water.is_working()
		or (water != null and water.is_refreshing())
		or (s != null and not s.is_ready())
		or _e.scatter.is_regenerating()
		or _e.scatter.is_growing()
	)


## Every placed instance: [asset id, world xz] of the scatter and the props.
func _instances() -> Array:
	var out := []
	for rows: Dictionary in [_e.scatter.rows_by_asset(), _e.props.rows_by_asset()]:
		for asset_id: String in rows:
			var flat: PackedFloat32Array = rows[asset_id]
			for i in range(0, flat.size(), MapDocument.ROW_STRIDE):
				out.append([asset_id, Vector2(flat[i], flat[i + 2])])
	return out


## The instances of `a` with no instance of the same asset within MATCH_M in `b`, outside
## `radius` of `centre`.
func _unmatched(a: Array, b: Array, centre: Vector2, radius: float) -> Array:
	var out := []
	for item: Array in a:
		var at: Vector2 = item[1]
		if at.distance_to(centre) <= radius:
			continue
		var found := false
		for other: Array in b:
			if other[0] == item[0] and (other[1] as Vector2).distance_to(at) <= MATCH_M:
				found = true
				break
		if not found:
			out.append(item)
	return out


## The changes outside the footprint of an edit at `centre` (brush `radius`) between `before`
## and now: [gone or moved, appeared], printed with `what`.
func _changes(what: String, before: Array, centre: Vector2, radius: float) -> int:
	var after := _instances()
	var reach := radius + MARGIN_M
	var gone := _unmatched(before, after, centre, reach)
	var came := _unmatched(after, before, centre, reach)
	var far := 0.0
	for item: Array in gone + came:
		far = maxf(far, (item[1] as Vector2).distance_to(centre))
	var line := (
		"%s: %d before, %d after; past %.1f m: %d gone or moved, %d came (farthest %.1f m)"
		% [what, before.size(), after.size(), reach, gone.size(), came.size(), far]
	)
	gut.p(line)
	return gone.size() + came.size()


func _pond(at: Vector2) -> void:
	var p := Vector3(at.x, 0, at.y)
	assert_true(_e.terra.paint_pond_begin(WaterBody.Depth.WAIST, p), "the pond starts")
	_e.stroke_dab(p, p + Vector3(0.5, 0, 0), POND_R, 0.1)
	_e.flush()
	assert_true(_e.end_stroke(), "the pond lands")
	assert_true(await _settle(), "the pond settles")


func test_a_first_water_keeps_the_scatter_outside_its_footprint() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	await _map()
	assert_true(_e.document.water_dressing.is_empty(), "a dry map")
	var before := _instances()
	assert_gt(before.size(), 100, "a forest")
	await _pond(FIRST)
	assert_false(_e.document.water_dressing.is_empty(), "water now")
	assert_eq(_changes("first water", before, FIRST, POND_R), 0, "the first water stays local")


func test_a_second_water_and_a_hill_keep_the_scatter_outside_their_footprints() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	await _map()
	await _pond(FIRST)
	var before := _instances()
	await _pond(SECOND)
	assert_eq(_changes("second water", before, SECOND, POND_R), 0, "the second water stays local")
	before = _instances()
	var p := Vector3(HILL.x, 0, HILL.y)
	assert_true(_e.begin_height_stroke(HeightBrush.RAISE))
	for i in 6:
		_e.stroke_dab(p, p + Vector3(0.5, 0, 0), POND_R, 1.0)
		_e.flush()
	assert_true(_e.end_stroke())
	assert_true(await _settle(), "the hill settles")
	assert_eq(_changes("hill", before, HILL, POND_R), 0, "the hill stays local")
