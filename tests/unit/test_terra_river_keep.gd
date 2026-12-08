extends GutTest
## A river drawn up onto a raised tier keeps its held course through the release (card river-keep,
## 2026-12-03; the owner: nothing may change at the release), and since card river-direction (board
## item 171, rule 1) that course is the drawn order: carved through the tier at the meadow's level.
## The Water tool is driven as a hand
## drives it: the press, one pointer sample per frame along the stroke, a rest at the top,
## then the game's deferred release (end_river, _release, _release_frame, the conversion, _finish)
## stepped frame by frame until the session settles. The held derive's levels, the document's drawn
## river and the written bodies are traced to `TRACE` (the runner's output filter hides prints).
## The sculpted case (card fall-release, 2026-12-03) builds the tier as the Sculpt tool's Tier
## stroke does (a run of tier dabs round three sides of the film's rectangle) and sweeps where the
## pen is pressed on it, the stroke drawn down to the meadow (the c stroke): a river whose source
## lies on the tier keeps the tier's level from its source across the outline's gap (filled, rule 2)
## to the lip, then falls, wherever on the tier it is pressed.

const TIER_Y := 1.5
const CELLS := Vector2i(64, 64)
const TRACE := "user://river_keep_trace.txt"
## The stations traced and compared along the stroke (map XZ indices into _stroke()).
const STATIONS := 7
## Where the pen stops on the sculpted tier (map z): its front half, middle, near and at its back.
const STOPS: Array[float] = [-30.0, -32.0, -34.0, -35.5]

var _rig: TerraRig = null
var _cap := TerraBridgeLive.handover_cap_usec
var _log := PackedStringArray()


func after_each() -> void:
	TerraCore.switch_override = null
	TerraBridgeLive.handover_cap_usec = _cap
	if _rig != null and is_instance_valid(_rig.root):
		_rig.root.free()
	_rig = null


func test_a_river_drawn_up_onto_a_tier_is_carved_through_it_held_and_settled() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	TerraBridgeLive.handover_cap_usec = 60000000
	_rig = await _tier_rig(_corpus_tier())
	assert_true(await TerraRig.settle(get_tree(), [_rig]), "the load settles")
	var e := _rig.editor
	var te := e.terra
	var s := te.session()
	var doc := e.document
	var pts := _stroke()
	var hw := 1.5 * e.map_scale()
	var line := await _hold(pts)
	var held_derive: RefCounted = s._derive
	var held := _river(held_derive)
	_trace("hold end", doc, held, pts)
	assert_true(te.water_live.end_river(line, hw), "the release made a river")
	for i in 600:
		if not te.water_live.is_ending():
			break
		te.step()
		await get_tree().process_frame
	assert_false(te.water_live.is_ending(), "the release finished")
	assert_true(await TerraRig.settle(get_tree(), [_rig]), "the release settles")
	var settled_derive := s.settled_derive()
	_log.append(
		"settled_derive is the held frames' derive: %s" % is_same(settled_derive, held_derive)
	)
	var settled := _river(settled_derive) if settled_derive != null else {}
	_trace("after release", doc, settled, pts)
	var bodies := PackedFloat32Array()
	for k in STATIONS:
		var p := pts[k * (pts.size() - 1) / (STATIONS - 1)]
		bodies.append(WaterGeometry.level_at(doc, p))
	_log.append("bodies' levels, mouth to source: %s" % [bodies])
	_write()
	var hl: PackedFloat32Array = held.get("level", PackedFloat32Array())
	var sl: PackedFloat32Array = settled.get("level", PackedFloat32Array())
	# Rule 1 (card river-direction): drawn from the meadow up onto the tier, the river is carved
	# through the tier at the meadow's level, held and settled: no fall, no reversal.
	assert_false(bool(held.get("flipped", true)), "held: runs as drawn")
	assert_false(bool(settled.get("flipped", true)), "settled: runs as drawn")
	assert_true(hl.size() > 0 and _fall(hl) < 0.75, "held: no fall (%.2f m)" % _fall(hl))
	assert_true(_top(hl) < 0.1, "held: the meadow's level (%.2f)" % _top(hl))
	assert_eq(sl.size(), hl.size(), "the release keeps the held stations")
	var worst := 0.0
	for k in mini(hl.size(), sl.size()):
		worst = maxf(worst, absf(hl[k] - sl[k]))
	assert_true(sl.size() > 0 and worst <= 0.05, "settled within 0.05 m of held (%.3f)" % worst)
	var span: float = Array(bodies).max() - Array(bodies).min()
	assert_true(span < 0.75, "the written bodies stay level (%.2f m)" % span)


func test_a_river_off_a_sculpted_tier_keeps_its_fall_wherever_it_is_pressed() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	TerraCore.switch_override = true
	TerraBridgeLive.handover_cap_usec = 60000000
	var failed := PackedStringArray()
	for stop: float in STOPS:
		_rig = await _tier_rig(_sculpt_tier())
		assert_true(await TerraRig.settle(get_tree(), [_rig]), "the load settles")
		# The c stroke: pressed on the tier at z `stop`, drawn down to the meadow (rule 1: a fall).
		var pts := _stroke(stop)
		pts.reverse()
		await _hold(pts)
		var held := _river(_rig.editor.terra.session()._derive)
		var lv: PackedFloat32Array = held.get("level", PackedFloat32Array())
		_trace("sculpted tier, pen at z %.1f:" % stop, _rig.editor.document, held, pts)
		var ground := PackedStringArray()
		for i in 21:
			var z := -27.0 - 0.5 * i
			ground.append("%.1f:%.2f" % [z, _at(_rig.editor, Vector2(0.0, z)).y])
		_log.append("  ground at x 0: %s" % " ".join(ground))
		_log.append(
			"  levels: %s" % " ".join(Array(lv).map(func(v: float) -> String: return "%.2f" % v))
		)
		# Pressed on the tier and drawn down, the source reach stands within its band (up to
		# REACH_DEAD_BAND_MAX_M, 0.7 m, read from the steep ground ahead) and the freeboard of the
		# tier's top: a river drawn uphill used to be flipped and filled its source to the brim.
		if not (_fall(lv) > 1.0 and _top(lv) > TIER_Y - 0.9):
			failed.append("z %.1f (fall %.2f, source %.2f)" % [stop, _fall(lv), _top(lv)])
		_rig.root.free()
		_rig = null
	_write()
	assert_eq(failed.size(), 0, "held falls kept at every press; lost at %s" % ", ".join(failed))


## A flat 64-cell map with the level prim `tier` (map metres) on its plane.
func _tier_rig(tier: PackedFloat32Array) -> TerraRig:
	var rig := TerraRig.new()
	rig.doc = MapDocument.create_flat(CELLS, "grass", "v", 3)
	var c := TerraCorpus.new()
	c.map_doc = rig.doc
	rig.doc.terra = c.terra
	c.add(TerraCore.PLANE, PackedFloat32Array([0.0, 0.0, 0.0]))
	c.add(TerraCorpus.LEVEL, tier)
	rig.root = await MapSourceLoader.new(get_tree()).build_async("", rig.doc)
	rig._edit_under(self)
	return rig


## A level tier 1.5 m high at x -8..8, z -36..-29: three tier dabs of radius 2.5 across it.
static func _corpus_tier() -> PackedFloat32Array:
	var tier := PackedFloat32Array()
	for z: float in [-34.0, -32.5, -31.0]:
		tier.append_array(PackedFloat32Array([-6.0, z, 6.0, z, 2.5, TIER_Y, 0.0, 1]))
	return tier


## The film's Sculpt Tier stroke: radius 3 round [-8,-36] -> [8,-36] -> [8,-29] -> [-8,-29].
static func _sculpt_tier() -> PackedFloat32Array:
	var corners := [Vector2(-8, -36), Vector2(8, -36), Vector2(8, -29), Vector2(-8, -29)]
	var tier := PackedFloat32Array()
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		tier.append_array(PackedFloat32Array([a.x, a.y, b.x, b.y, 3.0, TIER_Y, 0.0, 1]))
	return tier


## The l stroke in map XZ at 0.3 m: from the meadow at z -11 up onto the tier, the pen stopping at
## z `stop`.
static func _stroke(stop := -34.0) -> PackedVector2Array:
	var corners := [Vector2(0, -11), Vector2(1, -19), Vector2(0.5, -27), Vector2(0, stop)]
	var out := PackedVector2Array([corners[0]])
	for k in range(1, corners.size()):
		var a: Vector2 = corners[k - 1]
		var b: Vector2 = corners[k]
		var steps := maxi(1, ceili(a.distance_to(b) / 0.3))
		for i in range(1, steps + 1):
			out.append(a.lerp(b, float(i) / steps))
	return out


## Draws `pts` as a hand does (the press, one pointer sample per frame), then rests at the top
## until the held derive has landed. Returns the held line (world XZ).
func _hold(pts: PackedVector2Array) -> PackedVector2Array:
	var e := _rig.editor
	var te := e.terra
	var s := te.session()
	te.water_live.on = true
	te.water_live.defer = true
	var hw := 1.5 * e.map_scale()
	assert_true(te.water_live.begin("river", 1, _at(e, pts[0])), "the press is live")
	var line := PackedVector2Array()
	for p in pts:
		var w := _at(e, p)
		line.append(Vector2(w.x, w.z))
		te.water_live.river_frame(line, hw)
		te.step()
		await get_tree().process_frame
	for i in 120:
		if not s.held_pending() and not bool(s._derive.call("is_busy")):
			break
		te.water_live.river_frame(line, hw)
		te.step()
		await get_tree().process_frame
	return line


## World point of map XZ `p` on the ground as drawn now.
static func _at(e: AuthoringEditor, p: Vector2) -> Vector3:
	var w := e.to_world(Vector3(p.x, 0.0, p.y))
	return Vector3(w.x, e.ground_height_at(w), w.z)


static func _river(n: RefCounted) -> Dictionary:
	var rivers: Array = n.call("water_records")["rivers"]
	return rivers[0] if rivers.size() > 0 else {}


static func _fall(levels: PackedFloat32Array) -> float:
	if levels.is_empty():
		return 0.0
	return _top(levels) - Array(levels).min()


## The highest level: the source reach of a river that falls off a tier.
static func _top(levels: PackedFloat32Array) -> float:
	return Array(levels).max() if not levels.is_empty() else -INF


## Logs the drawn river prim (its size, head and tail floats) and the river record's levels.
func _trace(tag: String, doc: MapDocument, river: Dictionary, pts: PackedVector2Array) -> void:
	for p: Dictionary in (doc.terra as TerraDoc).prims:
		if int(p["kind"]) == TerraCore.RIVER_DRAWN:
			var d: PackedFloat32Array = p["data"]
			_log.append(
				(
					"%s prim id %s size %d head %s tail %s"
					% [tag, p.get("id"), d.size(), d.slice(0, 8), d.slice(d.size() - 6)]
				)
			)
	var lv: PackedFloat32Array = river.get("level", PackedFloat32Array())
	var picks := PackedStringArray()
	for k in STATIONS:
		var i := k * (lv.size() - 1) / (STATIONS - 1) if lv.size() > 1 else 0
		picks.append("%d:%.2f" % [i, lv[i] if i < lv.size() else NAN])
	_log.append(
		(
			"%s flipped %s stations %d fall %.2f levels %s (stroke points %d)"
			% [tag, river.get("flipped"), lv.size(), _fall(lv), " ".join(picks), pts.size()]
		)
	)


func _write() -> void:
	var f := FileAccess.open(TRACE, FileAccess.WRITE)
	if f != null:
		f.store_string("\n".join(_log) + "\n")
	for row in _log:
		gut.p(row)
