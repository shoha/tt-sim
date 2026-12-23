class_name TerraCorpus
extends RefCounted
## The terraforming test corpus: hills, a valley river with a bend and a tributary that falls
## off a hill and joins it, a pond, a path over a hill, a wall the river crosses, a few paint
## coats and a sculpt stroke. Laid out on a 61 m square drawn from (0, 0) and placed on a map
## document's centered frame (scaled to its extent), so the same corpus serves every map size.
##
## The primitives are a TerraDoc (`terra`), so the corpus is also a real terrain document: the
## map document IO tests save it and read it back. add, append, replace, remove and find are
## the TerraDoc's; make_derive skips muted primitives.

## The 200 ft map the layout was drawn on (40 cells of 5 ft).
const CELLS := 40
## Every terra test's pending reason without the library: CI greps the shard logs for its
## first words, so a library that did not load fails CI rather than passing quietly.
const NO_LIBRARY := "the native library is not built (AGENTS.md Testing): no current TerraDerive"
## The terrace kind's id (utils/terraform/kinds/terrace/).
const TERRACE := 16
## The level kind's id (utils/terraform/kinds/level/).
const LEVEL := 17

var map_doc: MapDocument
## The corpus's terrain document (also set as map_doc.terra).
var terra := TerraDoc.new()
## Meters of map per meter of the 61 m layout, and the layout's origin in world meters.
var scale := 1.0
var origin := Vector2.ZERO


## A corpus on a map of `cells` (x, z), the layout scaled to its x extent and centered.
## `with_extras` false stops after the main river (the base a test grows one primitive at a
## time). `drawn_trib` lays the tributary down as the Water tool draws it (kind 18, as dense as a
## pointer records it, flow +1) in place of the generators' course (kind 4).
static func build(
	cells := Vector2i(CELLS, CELLS), with_extras := true, drawn_trib := false
) -> TerraCorpus:
	var c := TerraCorpus.new()
	c.map_doc = MapDocument.new()
	c.map_doc.size_cells = cells
	c.map_doc.heights.resize(c.map_doc.sample_count())
	c.map_doc.terra = c.terra
	var ext := c.map_doc.extent_m()
	c.scale = ext.x / 61.0
	c.origin = -Vector2(61.0, 61.0) * c.scale * 0.5
	var s := c.scale
	# The plane's base is its height at the map center: the layout's 2.0 at z = 0 tilted by -0.05/m.
	var tilt := -0.05 / s
	c.add(TerraCore.PLANE, PackedFloat32Array([2.0 - tilt * c.origin.y, 0.0, tilt]))
	var valley := [30, 0, 28, 12, 34, 22, 30, 32, 33, 42, 31, 52, 32, 61]
	c.add(TerraCore.RIDGE, c.line([-1.8, 9.0 * s, 1.5], valley))
	for h in [[14, 16, 6.0, 13], [47, 18, 4.0, 11], [19, 46, 3.5, 10], [50, 50, 2.5, 9]]:
		var p := c.at(h[0], h[1])
		c.add(TerraCore.HILL, PackedFloat32Array([p.x, p.y, h[2], h[3] * s, 2.0]))
	var main := [30, 0.5, 28, 12, 34, 22, 30, 32, 33, 42, 31, 52, 32, 60.5]
	c.add(TerraCore.RIVER, c.line([3.0, 0.6], main))
	if not with_extras:
		return c
	var trib := [10, 14, 16, 20, 24, 25, 31.6, 28]
	if drawn_trib:
		c.add(TerraCore.RIVER_DRAWN, c.line([2.0, 0.45, 1.0], pointer(trib)))
	else:
		c.add(TerraCore.RIVER, c.line([2.0, 0.45], trib))
	var ring: Array = []
	for k in 14:
		var a := TAU * k / 14.0
		ring.append(46.0 + cos(a) * 4.5 * (1.0 + 0.12 * sin(3.0 * a)))
		ring.append(34.0 + sin(a) * 4.0)
	c.add(TerraCore.POND, c.line([0.7], ring))
	c.terra.surfaces = PackedStringArray(["dirt_road_packed", "gravel", "cobblestone"])
	c.add(TerraCore.PATH, c.line([1.6, 0], [4, 38, 12, 42, 19, 46, 26, 50]))
	c.add(TerraCore.WALL, c.line([1.2, 0.5], [22, 36, 40, 38]))
	c.add(TerraCore.PAINT, c.coat(1, [[52, 44, 2.5, 0.5], [54, 46, 2.0, 0.5]]))
	c.add(TerraCore.PAINT, c.coat(2, [[42, 29, 2.0, 1.0], [12, 42, 2.0, 1.0]]))
	var stroke: Array = []
	for k in 8:
		stroke.append([38.0 + k * 0.6, 8.0, 2.5, 0.12, 0])
	c.add(TerraCore.STROKE, c.dabs(stroke))
	return c


## The corpus with a terrace stroke (kind 16, the registry's proof kind) stepping the east hill,
## last in the document so it reads the hill and the plane under it.
static func build_terraced(cells := Vector2i(CELLS, CELLS)) -> TerraCorpus:
	var c := build(cells)
	c.add(TERRACE, c.dabs(terrace_dabs(8, 0)))
	return c


## The terraced corpus with the sculpt kinds: a flatten stroke over the west hill, a tier stroke
## and a tier cut on the north-west hill, a smooth stroke over the plane's slope and a folded
## sculpt raster (a bump, made here so the case does not depend on consolidate), and the drawn
## water kinds (add_drawn_water), so every registered kind is in a corpus.
static func build_sculpted(cells := Vector2i(CELLS, CELLS)) -> TerraCorpus:
	var c := build_terraced(cells)
	var flat := PackedFloat32Array()
	var tier := PackedFloat32Array()
	var cut := PackedFloat32Array()
	var smooth: Array = []
	for k in 10:
		flat.append_array(c.capsule(10.0 + k * 0.5, 14.0, 0.5, 0.0, [3.0, 4.5, 0.05, 0]))
		tier.append_array(c.capsule(16.0 + k * 0.3, 44.0, 0.3, 0.0, [2.5, 6.0, 0.0, 1]))
		cut.append_array(c.capsule(22.0, 41.0 + k * 0.3, 0.0, 0.3, [2.0, 4.0, 0.0, 2]))
		smooth.append([40.0 + k * 0.4, 56.0, 3.0, 0.04, 2])
	c.add(LEVEL, flat)
	c.add(LEVEL, tier + cut)
	c.add(TerraCore.STROKE, c.dabs(smooth))
	c.add(TerraCore.SCULPT, c.bump_raster(c.at(8.0, 52.0), 24, 0.4))
	c.add_drawn_water()
	var hole_c := c.at(12.0, 26.0)
	(
		c
		. add(
			TerraCore.HOLE,
			PackedFloat32Array(
				[
					0.0,
					hole_c.x - 1.5,
					hole_c.y - 1.5,
					hole_c.x + 1.5,
					hole_c.y - 1.5,
					hole_c.x + 1.5,
					hole_c.y + 1.5,
					hole_c.x - 1.5,
					hole_c.y + 1.5,
				]
			)
		)
	)
	var ramp_a := c.at(32.0, 44.0)
	var ramp_b := c.at(40.0, 44.0)
	c.add(
		TerraCore.RAMP,
		PackedFloat32Array([ramp_a.x, ramp_a.y, 1.5, ramp_b.x, ramp_b.y, 4.0, 3.0, 1.8, 1.0])
	)
	var cliff_pts := c.line([5.0, 3.0, 4.5, 1.0, 0.8, 0.5], [8.0, 6.0, 15.0, 8.0, 22.0, 6.0])
	c.add(TerraCore.CLIFF, cliff_pts)
	var erode_c := c.at(14.0, 8.0)
	c.add(TerraCore.ERODE, PackedFloat32Array([erode_c.x, erode_c.y, 3.5, 1.2, 36.0, 0.5]))
	return c


## The Water tool's kinds: a river drawn downhill with a pointer curl (flow +1), one drawn
## uphill (flow -1, so it runs against its drawn order), both as dense as a pointer records
## them, and a dabbed pond scribbled in two rows with a dry stroke across it.
func add_drawn_water() -> void:
	var curl := [56, 2, 56, 9, 56.8, 10, 57.8, 9.8, 58, 8.6, 57.2, 7.6, 55.4, 7.4]
	curl.append_array([54.8, 8.4, 55, 10, 55.4, 11.5, 56, 13, 56, 16])
	add(TerraCore.RIVER_DRAWN, line([2.0, 0.45, 1.0], pointer(curl)))
	add(TerraCore.RIVER_DRAWN, line([1.6, 0.4, -1.0], pointer([5, 35, 6.5, 28, 5.5, 21])))
	var pond := PackedFloat32Array([0.6])
	for row: float in [56.0, 58.0]:
		for k in 16:
			pond.append_array(capsule(20.0 + k * 0.5, row, 0.5, 0.0, [1.5 * scale]))
	for k in 10:
		pond.append_array(capsule(24.0, 53.5 + k * 0.6, 0.0, 0.6, [-0.8 * scale]))
	add(TerraCore.POND_DABS, pond)


## Adds to `terra` a river primitive of `kind` along `line` (world XZ; half-width 1.4 m, depth
## 0.6 m): kind 4 as given, kind 18 as dense as a pointer records it, drawn downstream (flow +1).
static func add_river(terra: TerraDoc, kind: int, line: PackedVector2Array) -> void:
	var w := PackedFloat32Array([1.4])
	if kind == TerraCore.RIVER:
		terra.add(kind, TerraWaterTools.river_data(line, w, 0.6))
		return
	var flat: Array = []
	for p in line:
		flat.append_array([p.x, p.y])
	var pts := pointer(flat)
	var dense := PackedVector2Array()
	for k in range(0, pts.size() - 1, 2):
		dense.append(Vector2(pts[k], pts[k + 1]))
	terra.add(kind, TerraWaterTools.drawn_river_data(dense, w, 0.6))


## Layout polyline `pts` (x, z pairs) resampled every 0.6 layout meters, as a pointer records a
## stroke (its corners kept).
static func pointer(pts: Array) -> Array:
	var out: Array = [pts[0], pts[1]]
	for k in range(2, pts.size() - 1, 2):
		var a := Vector2(pts[k - 2], pts[k - 1])
		var b := Vector2(pts[k], pts[k + 1])
		var steps := maxi(1, ceili(a.distance_to(b) / 0.6))
		for s in range(1, steps + 1):
			var p := a.lerp(b, float(s) / steps)
			out.append_array([p.x, p.y])
	return out


## A level dab's floats: the capsule from layout point (x, z) to (x + dx, z + dz), placed, then
## `rest` (radius, target_y, strength, edge) as given.
func capsule(x: float, z: float, dx: float, dz: float, rest: Array) -> PackedFloat32Array:
	var a := at(x, z)
	var b := at(x + dx, z + dz)
	return PackedFloat32Array([a.x, a.y, b.x, b.y] + rest)


## A sculpt raster (kind 9) of `n` squared derive samples whose first sample is the one nearest
## `corner`: a (1 - t^2)^2 bump of `height` meters, no smoothing layer.
func bump_raster(corner: Vector2, n: int, height: float) -> PackedFloat32Array:
	var gd := TerraCore.grid_for(map_doc)
	var size: Vector2i = gd["size"]
	var ext: Vector2 = gd["extent"]
	var step := Vector2(ext.x / (size.x - 1), ext.y / (size.y - 1))
	var i0 := roundi((corner.x + ext.x * 0.5) / step.x)
	var j0 := roundi((corner.y + ext.y * 0.5) / step.y)
	var out := PackedFloat32Array(
		[-ext.x * 0.5 + i0 * step.x, -ext.y * 0.5 + j0 * step.y, step.x, step.y, n, n, 1]
	)
	var half := (n - 1) * 0.5
	for j in n:
		for i in n:
			var t2 := (Vector2(i, j) - Vector2(half, half)).length_squared() / (half * half)
			out.append(height * (1.0 - t2) * (1.0 - t2) if t2 < 1.0 else 0.0)
	return out


## The ids of the oldest run of compose primitives a fold takes: from the first stroke, level or
## terrace, every compose primitive in a row (in document order, other stages skipped) that is one.
func sculpt_run() -> Array[int]:
	var foldable := [TerraCore.STROKE, TERRACE, LEVEL]
	var run: Array[int] = []
	for p in terra.prims:
		var kind := int(p["kind"])
		if TerraKinds.script_for(kind).STAGE != "compose":
			continue
		if kind in foldable:
			run.append(int(p["id"]))
		elif not run.is_empty():
			break
	return run


## The splice that folds the run `ids` into `rasters` (TerraDerive.consolidate's floats) at the
## run's place, new ids from next_id, and the splice that undoes it: {"edit", "inverse"}, each
## {"remove", "insert", "at", "next_id"} for TerraDoc.splice.
func fold_splice(ids: Array[int], rasters: Array) -> Dictionary:
	var at := terra.index_of(ids[0])
	var next := terra.next_id
	var insert: Array = []
	var made: Array = []
	for k in rasters.size():
		insert.append({"id": next + k, "kind": TerraCore.SCULPT, "flags": 0, "data": rasters[k]})
		made.append(next + k)
	var back: Array = []
	for id in ids:
		var p := terra.find(id)
		back.append({"id": id, "kind": p["kind"], "flags": p.get("flags", 0), "data": p["data"]})
	return {
		"edit": {"remove": ids, "insert": insert, "at": at, "next_id": next + rasters.size()},
		"inverse": {"remove": made, "insert": back, "at": at, "next_id": next},
	}


## Applies a fold_splice() side to the document; true when TerraDoc.splice took it.
func splice(s: Dictionary) -> bool:
	return terra.splice(s["remove"], s["insert"], s["at"], s["next_id"])


## `count` terrace dabs from dab `from` of the stroke across the east hill (layout meters).
static func terrace_dabs(count: int, from: int) -> Array:
	var out: Array = []
	for k in range(from, from + count):
		out.append([43.0 + k * 0.9, 15.0 + k * 0.5, 4.0, 0.6, 0.35])
	return out


## A TerraDerive on this corpus's grid with every primitive set, not yet derived (null without
## the library).
func make_derive() -> TerraDeriveFace:
	var n := TerraCore.make_derive(map_doc)
	if n != null:
		for p in terra.prims:
			if not TerraDoc.is_muted(p):
				n.set_prim(p["id"], p["kind"], p["data"])
	return n


## A layout point (meters on the 61 m drawing) in world meters.
func at(x: float, z: float) -> Vector2:
	return origin + Vector2(x, z) * scale


## The water-level law of derive `d` over document `doc` (docs/systems/terraform.md "Water from
## the derive"): every wet sample (WL over H2) stands at one body's level, or, on a chute's ramp,
## ON the chute's line: within `tol` of the record's line interpolated at the sample's nearest point
## on a ramp segment of a river whose channel (its half width, plus one grid step) holds it. Returns
## {"wet", "ramp" (wet samples on a line), "stray" (neither), "worst" (the largest line error of a
## sample off every level), "climbs" (chute line points that rise downstream), "on_line" (per
## derive-grid sample, 1 where it is wet on a chute's line)}.
static func water_law(d: TerraDeriveFace, doc: MapDocument, tol: float) -> Dictionary:
	var records := d.water_records()
	var levels := {}
	var ramps: Array[Dictionary] = []
	var climbs := 0
	for r: Dictionary in records["rivers"]:
		var lv: PackedFloat32Array = r["level"]
		var line: PackedFloat32Array = r.get("chute", PackedFloat32Array())
		var on := false
		for k in lv.size():
			levels[lv[k]] = true
			if k < line.size():
				on = on or absf(line[k] - lv[k]) > 1e-6
				climbs += 1 if k > 0 and line[k] > line[k - 1] + 1e-6 else 0
		if on:
			ramps.append(r)
	for p: Dictionary in records["ponds"]:
		levels[float(p["level"])] = true
	var wl := d.array_bytes("WL").to_float32_array()
	var h2 := d.array_bytes("H2").to_float32_array()
	var w := 2 * (doc.samples_x() - 1) + 1
	var ext := doc.extent_m()
	var step := Vector2(ext.x / (w - 1), ext.y / (2 * (doc.samples_z() - 1)))
	var on_line := PackedByteArray()
	on_line.resize(wl.size())
	var out := {"wet": 0, "ramp": 0, "stray": 0, "worst": 0.0, "climbs": climbs}
	for i in wl.size():
		if not wl[i] > h2[i]:
			continue
		out.wet += 1
		if levels.has(wl[i]):
			continue
		var err := _line_error(
			ramps, Vector2(i % w, i / w) * step - ext * 0.5, wl[i], step.length()
		)
		if err <= tol:
			out.ramp += 1
			on_line[i] = 1
		else:
			out.stray += 1
		if err < INF:
			out.worst = maxf(out.worst, err)
	out["on_line"] = on_line
	return out


## The smallest |`v` - line| over the ramp segments of rivers `ramps` whose channel holds world
## point `p` (within half width plus `slack`), the line interpolated at p's nearest point; INF
## when none does.
static func _line_error(ramps: Array[Dictionary], p: Vector2, v: float, slack: float) -> float:
	var best := INF
	for r in ramps:
		var pts: PackedFloat32Array = r["pts"]
		var lv: PackedFloat32Array = r["level"]
		var line: PackedFloat32Array = r["chute"]
		var reach := float(r["hw"]) + slack
		for k in mini(line.size(), lv.size()) - 1:
			if absf(line[k] - lv[k]) < 1e-6 and absf(line[k + 1] - lv[k + 1]) < 1e-6:
				continue
			var a := Vector2(pts[2 * k], pts[2 * k + 1])
			var ab := Vector2(pts[2 * k + 2], pts[2 * k + 3]) - a
			var t := clampf((p - a).dot(ab) / maxf(ab.length_squared(), 1e-12), 0.0, 1.0)
			if p.distance_to(a + ab * t) <= reach:
				best = minf(best, absf(v - lerpf(line[k], line[k + 1], t)))
	return best


## A line primitive's floats: the header as given, then each layout point placed.
func line(header: Array, pts: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array(header)
	for k in range(0, pts.size() - 1, 2):
		var p := at(pts[k], pts[k + 1])
		out.append(p.x)
		out.append(p.y)
	return out


## A dab list's floats: per dab its layout center placed, the rest as given.
func dabs(list: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	for d: Array in list:
		var p := at(d[0], d[1])
		out.append(p.x)
		out.append(p.y)
		for v in d.slice(2):
			out.append(float(v))
	return out


## A paint coat's floats (kind 8): `surface`, then per [x, z, radius, seconds] a point dab at the
## layout point placed.
func coat(surface: int, list: Array) -> PackedFloat32Array:
	var out := PackedFloat32Array([surface])
	for d: Array in list:
		var p := at(d[0], d[1])
		out.append_array([p.x, p.y, p.x, p.y, float(d[2]), float(d[3])])
	return out


## Adds a primitive at the end of the document and returns its id (TerraDoc.add).
func add(kind: int, data: PackedFloat32Array) -> int:
	return terra.add(kind, data)


## Appends floats (whole dabs) to a primitive (TerraDoc.append).
func append(id: int, data: PackedFloat32Array) -> void:
	terra.append(id, data)


## Replaces a primitive's floats, keeping its place in the order (TerraDoc.replace).
func replace(id: int, data: PackedFloat32Array) -> void:
	terra.replace(id, data)


## Removes a primitive (TerraDoc.remove).
func remove(id: int) -> void:
	terra.remove(id)


## The primitive with `id`, or an empty Dictionary (TerraDoc.find).
func find(id: int) -> Dictionary:
	return terra.find(id)
