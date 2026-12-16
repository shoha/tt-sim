extends RefCounted

## The water corpus (not a test file itself: GUT only collects
## test_*.gd). Preload it as a const.
##
## A set of drawn water layouts built from DATA, the same every run: the situations an author draws
## (straight and meandering streams, bends, joins, splits, streams into, out of and through ponds,
## falls, crossings, short and long strokes, both ends of the width range, strokes far from the
## map origin and beside its edge) and the ones that broke before (a pond's mouths, a fall into a
## pond, a stream ending short). maps() lists four maps, each a ground shape and its layouts; a
## layout is a cell of the map with its strokes in drawing order. build() draws one map on the
## terrain core, without a pointer, a frame or a worker (so two builds are identical: digest()): a
## river is the pointer path sampled every 5 cm, decimated, ended at the tip and smoothed
## (LineGesture's steps) and added as a drawn river primitive; a pond is its dabs added as a pond
## primitive; the core derives them all at once. Without the native library the maps hold no water.
##
## Readers: the field tests (test_water_field_marks.gd, test_water_field_native.gd) build its maps
## for the painted field's invariants and native parity, and the render job
## tools/render_jobs/jobs/water_corpus.json plays the saved maps, captures every layout and scores
## the frames (tools/render_jobs/water_corpus_detect.gd).

const Fixtures := preload("res://tests/unit/water_fixtures.gd")
const ANKLE := WaterBody.Depth.ANKLE
const WAIST := WaterBody.Depth.WAIST
const DEEP := WaterBody.Depth.DEEP
const BIOME := "temperate_forest_summer_s1"
## The half extent (m) of a layout's cell a view frames.
const CELL_HALF := 9.0
## The distance between the centers of neighboring cells (m).
const CELL_PITCH := 24.0
## The ground of map "steps": terraces stepping down along +x, [x of the cliff, its height].
const STEPS := [[-18.0, 1.0], [0.0, 1.6], [18.0, 2.5]]
## The fall of map "tilt" along +x (m per m).
const TILT := 0.05


## The corpus: [{"name", "size_ft", "ground" ("flat", "tilt", "steps"), "layouts": [{"name", "at"
## (the cell's center), "ops": [{"p": points, "hw", "d"} a river stroke or {"pond": dab points,
## "r", "d"} a pond; points are relative to `at`]}]}].
static func maps() -> Array[Dictionary]:
	# The flat layouts fill two maps: one map of all 22 reached the document's body cap, and its
	# last strokes (the widths, the loop, the long stroke) were refused.
	#
	# Layouts must not touch each other: a stroke end joins water
	# within 1.5 of its half-widths (WaterPorts.snap_reach), so cells stand CELL_PITCH apart
	# (strokes reach 8 m from a cell's center: 8 m between neighbors, three widths of a waist
	# stroke), and the widest brush (10 m half-width, a 15 m reach) is drawn first on its map
	# (flat2) or alone on one (steps_wide).
	var flat := _flat_layouts()
	var wide := [_layout("s_fall_wide", _v(18, 0), [_river([_v(-7, 0), _v(7, 0)], 10.0, DEEP)])]
	return [
		{"name": "flat", "size_ft": 320, "ground": "flat", "layouts": flat.slice(0, 12)},
		{"name": "flat2", "size_ft": 320, "ground": "flat", "layouts": flat.slice(12)},
		{"name": "tilt", "size_ft": 320, "ground": "tilt", "layouts": _tilt_layouts()},
		{"name": "steps", "size_ft": 200, "ground": "steps", "layouts": _steps_layouts()},
		{"name": "steps_wide", "size_ft": 200, "ground": "steps", "layouts": wide},
		{"name": "wood", "size_ft": 200, "ground": "flat", "layouts": _wood_layouts()},
	]


## The map named `name` ({} when there is none).
static func map_named(name: String) -> Dictionary:
	for m in maps():
		if m.name == name:
			return m
	return {}


## The layout `name` of any map, with "map" added ({} when there is none).
static func layout_named(name: String) -> Dictionary:
	for m in maps():
		for l: Dictionary in m.layouts:
			if l.name == name:
				var out := l.duplicate()
				out["map"] = m.name
				return out
	return {}


static func _river(points: Array, hw: float = 1.0, depth: int = WAIST) -> Dictionary:
	return {"p": points, "hw": hw, "d": depth}


static func _pond(points: Array, r: float, depth: int = WAIST) -> Dictionary:
	return {"pond": points, "r": r, "d": depth}


static func _layout(name: String, at: Vector2, ops: Array) -> Dictionary:
	return {"name": name, "at": at, "ops": ops}


## A sine meander from `a` to `b`: `waves` whole waves of amplitude `amp`, a point every meter.
static func _meander(a: Vector2, b: Vector2, amp: float, waves: float) -> Array:
	var out := []
	var n := maxi(2, roundi(a.distance_to(b)))
	var side := (b - a).normalized().orthogonal()
	for i in n + 1:
		var t := float(i) / n
		out.append(a.lerp(b, t) + side * amp * sin(t * TAU * waves))
	return out


static func _v(x: float, z: float) -> Vector2:
	return Vector2(x, z)


static func _flat_layouts() -> Array:
	# Four columns and rows of cells on a 97 m map: centers at -36, -12, 12 and 36.
	var c := func(col: int, row: int) -> Vector2:
		return Vector2(col - 1.5, row - 1.5) * CELL_PITCH
	var ring := []
	for i in 25:
		ring.append(Vector2.from_angle(TAU * i / 24.0) * 5.0)
	return [
		# Map "flat": 12 layouts. f_through_pond's strokes in the map's far corner, 51 m from the
		# origin.
		_layout(
			"f_through_far",
			c.call(0, 0),
			[
				_river([_v(-8, -1.5), _v(-2.6, -0.15)]),
				_river([_v(-1.5, 8), _v(-0.15, 2.6)]),
				_river([_v(3.0, 0.05), _v(8, 2)]),
				_pond([_v(0, 0), _v(0.4, 0)], 3.5, DEEP),
			]
		),
		_layout("f_meander", c.call(1, 0), [_river(_meander(_v(-8, 0), _v(8, 0), 2.5, 1.5))]),
		_layout(
			"f_tight_bends",
			c.call(2, 0),
			[_river([_v(-8, -2), _v(-5, 2), _v(-2, -2), _v(1, 2), _v(4, -2), _v(7, 2)], 0.8)]
		),
		_layout(
			"f_hairpin",
			c.call(3, 0),
			[_river([_v(-6, -3), _v(4.5, -3), _v(6.5, 0), _v(4.5, 3), _v(-6, 3)], 0.8)]
		),
		_layout(
			"f_self_cross",
			c.call(0, 1),
			[_river([_v(-7, -3), _v(4, -3), _v(5, 2), _v(0, 4), _v(-2, 0), _v(-2, -7)], 0.8)]
		),
		_layout(
			"f_y_join",
			c.call(1, 1),
			[_river([_v(-7, 2), _v(7, 2)]), _river([_v(-5, -6), _v(-1, -1), _v(0, 1.6)], 0.7)]
		),
		_layout(
			"f_split",
			c.call(2, 1),
			[_river([_v(-7, 0), _v(0, 0), _v(7, -4)]), _river([_v(0, 0.2), _v(3, 2), _v(7, 4)], 0.8)]
		),
		_layout(
			"f_cross", c.call(0, 2), [_river([_v(-7, 0), _v(7, 0)]), _river([_v(0, -7), _v(0, 7)], 0.8)]
		),
		_layout(
			"f_short",
			c.call(1, 2),
			[_river([_v(-4, -2), _v(-2, -2)], 0.6, ANKLE), _river([_v(1, 2), _v(1.9, 2)], 0.6, ANKLE)]
		),
		# A stream drawn on past the map's east edge (the exit ribbon, not a field surface).
		_layout("f_exit", c.call(3, 1), [_river([_v(-6, -3), _v(0, 0), _v(16, 0)])]),
		_layout("f_pond_only", c.call(2, 2), [_pond([_v(0, 0), _v(0.4, 0)], 3.5, DEEP)]),
		_layout(
			"f_into_pond",
			c.call(3, 2),
			[_river([_v(-8, 0), _v(2.0, 0)]), _pond([_v(3, 0), _v(3.4, 0)], 3.5, DEEP)]
		),
		# Map "flat2": 10 layouts. Both ends of the brush's width range, drawn first (the widest
		# deep river reaches 20 m for water to join, and nothing is there yet), the wide river
		# before the narrowest ankle stream, 14 m apart.
		_layout(
			"f_widths",
			_v(24, 12),
			[
				_river(_meander(_v(-8, 8), _v(8, 8), 1.0, 1.0), 10.0, DEEP),
				_river(_meander(_v(-8, -6), _v(8, -6), 1.0, 2.0), 0.1, ANKLE),
			]
		),
		_layout(
			"f_out_of_pond",
			c.call(0, 0),
			[_pond([_v(-3, 0), _v(-2.6, 0)], 3.5, DEEP), _river([_v(-2, 0), _v(3, 0.5), _v(8, 2)])]
		),
		_layout(
			"f_end_short",
			c.call(1, 0),
			[_river([_v(-8, 0), _v(-1.8, 0)]), _pond([_v(3, 0), _v(3.4, 0)], 2.8)]
		),
		_layout(
			"f_two_inflows",
			c.call(2, 0),
			[
				_pond([_v(2, 0), _v(2.4, 0)], 3.5),
				_river([_v(-8, -5), _v(-3, -3), _v(0.5, -1.5)]),
				_river([_v(-8, 5), _v(-3, 3), _v(0.5, 1.5)]),
			]
		),
		_layout(
			"f_pond_over_stream",
			c.call(3, 0),
			[_river([_v(-8, 0), _v(8, 0)]), _pond([_v(-1, 2.5), _v(-0.6, 2.5)], 3.0, DEEP)]
		),
		_layout(
			"f_pond_chain",
			c.call(0, 1),
			[
				_pond([_v(-5, -3), _v(-4.6, -3)], 2.5),
				_pond([_v(5, 3), _v(5.4, 3)], 2.5),
				_river([_v(-4, -2.4), _v(0, 0), _v(4, 2.4)], 0.7),
			]
		),
		_layout("f_loop", c.call(1, 1), [_river(ring, 0.8)]),
		# The same strokes as f_through_far, on the other map and after other layouts (on map
		# "flat" it would be the 32nd river and beyond: MapDocument.MAX_RIVERS, a join the
		# document has no room for is skipped).
		_layout(
			"f_through_pond",
			c.call(2, 1),
			[
				_river([_v(-8, -1.5), _v(-2.6, -0.15)]),
				_river([_v(-1.5, 8), _v(-0.15, 2.6)]),
				_river([_v(3.0, 0.05), _v(8, 2)]),
				_pond([_v(0, 0), _v(0.4, 0)], 3.5, DEEP),
			]
		),
		# One very long stroke along the map's south side, its ends under 3 m from the east and west
		# edges (its views: the middle and an end).
		_layout("f_long_mid", _v(0, 40), [_river(_meander(_v(-46, 0), _v(46, 0), 1.5, 5.0))]),
		_layout("f_long_end", _v(39, 40), []),
	]


static func _tilt_layouts() -> Array:
	var c := func(col: int, row: int) -> Vector2: return Vector2(col - 1, row - 1) * CELL_PITCH
	return [
		_layout("t_straight", c.call(0, 0), [_river([_v(-7, 0), _v(7, 0)])]),
		_layout("t_meander", c.call(1, 0), [_river(_meander(_v(-8, 0), _v(8, 0), 2.5, 1.5))]),
		_layout("t_across", c.call(2, 0), [_river([_v(0, -7), _v(0, 7)])]),
		_layout("t_uphill", c.call(0, 1), [_river([_v(7, 0), _v(-7, 0)])]),
		_layout(
			"t_through_pond",
			c.call(1, 1),
			[
				_river([_v(-8, -1.5), _v(-4.4, -0.6)]),
				_river([_v(-1.5, -8), _v(-0.6, -4.4)]),
				_river([_v(4.4, 0.6), _v(8, 2)]),
				_pond([_v(0, 0), _v(0.4, 0)], 3.5, DEEP),
			]
		),
		_layout(
			"t_hairpin",
			c.call(2, 1),
			[_river([_v(-6, -4), _v(4.5, -4), _v(6.5, 0), _v(4.5, 4), _v(-6, 4)], 0.8)]
		),
		_layout(
			"t_y_join",
			c.call(0, 2),
			[_river([_v(-7, 2), _v(7, 2)]), _river([_v(-5, -6), _v(-1, -1), _v(0, 1.6)], 0.7)]
		),
		_layout(
			"t_end_short",
			c.call(1, 2),
			[_river([_v(-8, 0), _v(-1.8, 0)]), _pond([_v(3, 0), _v(3.4, 0)], 2.8)]
		),
		_layout(
			"t_cross",
			c.call(2, 2),
			[_river([_v(-7, -3), _v(7, 3)]), _river([_v(-2, -7), _v(2, 7)], 0.8)]
		),
	]


static func _steps_layouts() -> Array:
	var out := []
	for k in STEPS.size():
		var x: float = STEPS[k][0]
		var tag := "s%d" % k
		# A stream over the cliff into its own pool (6.5 m each side: the cliffs stand 18 m apart,
		# and 5 m between two strokes' ends keeps them from joining).
		out.append(_layout(tag + "_fall_pool", _v(x, -22), [_river([_v(-6.5, 0), _v(6.5, 0)])]))
		# A fall straight into a pond: the stream first and the pond dug at the foot (k 0), or the
		# pond first and the stream drawn over the lip into it.
		if k == 0:
			out.append(
				_layout(
					tag + "_fall_pond",
					_v(x, -8),
					[_river([_v(-7, 0), _v(-0.4, 0)]), _pond([_v(4, 0), _v(4.4, 0)], 3.0, DEEP)]
				)
			)
		else:
			out.append(
				_layout(
					tag + "_fall_pond",
					_v(x, -8),
					[_pond([_v(4, 0), _v(4.4, 0)], 3.0, DEEP), _river([_v(-7, 0), _v(4, 0)])]
				)
			)
		# Water against the cliff: a stream along its foot.
		out.append(_layout(tag + "_cliff_foot", _v(x, 5), [_river([_v(1.8, -5), _v(1.8, 5)], 0.8)]))
	out.append(_layout("s_up_cliff", _v(-18, 17), [_river([_v(7, 0), _v(-7, 0)])]))
	out.append(_layout("s_pond_on_lip", _v(0, 17), [_pond([_v(0, 0), _v(0.4, 0)], 3.0)]))
	# (s_fall_wide, the widest stroke over the 2.5 m cliff, has map "steps_wide" to itself.)
	# Stacked falls: one stroke over all three cliffs, 3 m inside the map's south edge.
	out.append(_layout("s_stacked_a", _v(-9, 26.5), [_river([_v(-17, 0), _v(35, 0)])]))
	out.append(_layout("s_stacked_b", _v(12, 26.5), []))
	return out


## The wood: the biome's own trees (generated when the map is first shown in authoring) over a
## meandering stream and a pond; the render job stands the tokens in it.
static func _wood_layouts() -> Array:
	return [
		_layout("w_stream", _v(-12, -8), [_river(_meander(_v(-12, 0), _v(34, 4), 3.0, 2.5))]),
		_layout("w_stream_b", _v(10, -6), []),
		_layout(
			"w_pond",
			_v(0, 12),
			[_pond([_v(0, 0), _v(2, 1)], 4.0, DEEP), _river([_v(-3, -14), _v(-2, -8), _v(-1, -4.6)], 0.8)]
		),
	]


## The ground height of map kind `ground` at `p`, added to the new map's own.
static func ground_at(ground: String, p: Vector2) -> float:
	match ground:
		"tilt":
			return -TILT * p.x
		"steps":
			var h := 0.0
			for s: Array in STEPS:
				h += float(s[1]) * (1.0 - smoothstep(-0.6, 0.6, p.x - float(s[0])))
			return h
	return 0.0


## Builds corpus map `m` (an entry of maps()) on the terrain core: its ground becomes the map's
## terrain section (water_fixtures.gd ground_section()), every river stroke a drawn river primitive
## (TerraWaterTools.drawn_river_data, as the Water tool's River stroke adds one) and every pond a
## dabbed pond primitive (POND_DABS, as its Pond brush lays one), in drawing order, and the section
## is derived once (water_fixtures.gd core_derive()): the heights, bodies and pond mask are the
## derive's. Returns {"doc"}; the doc has no water without the native library
## (TerraCore.native_available()).
static func build(m: Dictionary) -> Dictionary:
	var doc := NewMap.create(int(m.size_ft), BIOME, 1234)
	var heights := doc.heights.duplicate()
	for z in doc.samples_z():
		for x in doc.samples_x():
			var i := doc.sample_index(x, z)
			heights[i] += ground_at(String(m.ground), doc.sample_to_world(Vector2(x, z)))
	doc.heights = heights
	if not TerraCore.native_available():
		return {"doc": doc}
	var terra := Fixtures.section_of(doc)
	for l: Dictionary in m.layouts:
		var at: Vector2 = l.at
		for op: Dictionary in l.ops:
			var depth := int(op.d) as WaterBody.Depth
			var depth_m: float = WaterBody.DEPTH_M[depth]
			if op.has("pond"):
				var path := _moved(op.pond, at)
				var dabs := PackedFloat32Array([depth_m])
				for i in path.size():
					var a := path[maxi(i - 1, 0)]
					dabs.append_array([a.x, a.y, path[i].x, path[i].y, float(op.r)])
				terra.add(TerraCore.POND_DABS, dabs)
				continue
			var hw := WaterBrush.radius_for(float(op.hw), depth)
			var line := gesture_line(_moved(op.p, at), hw)
			var widths := PackedFloat32Array([hw])
			terra.add(
				TerraCore.RIVER_DRAWN, TerraWaterTools.drawn_river_data(line, widths, depth_m)
			)
	Fixtures.core_derive(doc)
	return {"doc": doc}


static func _moved(points: Array, at: Vector2) -> PackedVector2Array:
	var out := PackedVector2Array()
	for p: Vector2 in points:
		out.append(p + at)
	return out


## The line the Water tool hands the carve for a pointer path `raw` at half-width `hw`
## (LineGesture.track and line(): sampled every 5 cm here, never by a frame's length).
static func gesture_line(raw: PackedVector2Array, hw: float) -> PackedVector2Array:
	var spacing := LineGesture.spacing(hw)
	var pts := PackedVector2Array()
	var walked := 0.0
	for i in raw.size() - 1:
		var seg := raw[i].distance_to(raw[i + 1])
		var t := 0.0 if i == 0 else 0.05 - fmod(walked, 0.05)
		while t < seg:
			pts = StrokePath.decimate(pts, raw[i].lerp(raw[i + 1], t / maxf(seg, 1e-9)), spacing)
			t += 0.05
		walked += seg
	return StrokePath.smooth_line(StrokePath.with_tip(pts, raw[-1], StrokePath.DECIMATE_M))


## A hash of what the build made (heights, pond mask, every body's points, widths and level): two
## builds of one map give the same digest.
static func digest(doc: MapDocument) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA1)
	ctx.update(doc.heights.to_byte_array())
	if not doc.pond_mask.is_empty():
		ctx.update(doc.pond_mask)
	for b in doc.water_bodies:
		var head := PackedFloat32Array([b.id, b.level_m])
		ctx.update(head.to_byte_array())
		if not b.points.is_empty():
			ctx.update(b.points.to_byte_array())
			ctx.update(b.half_widths.to_byte_array())
	return ctx.finish().hex_encode().substr(0, 12)


## The foot coordinate WaterFieldStroke.foot_seams makes from `raw` over a whole grid of `size`, by
## its definition, the straightforward way: every sample
## with a foot and an 8-neighbor of the other sign more than FOOT_SEAM_JUMP away is cleared. The
## oracle of the faster pass, which must clear exactly these.
static func seam_rule(raw: PackedFloat32Array, size: Vector2i) -> PackedFloat32Array:
	var none := WaterFieldStroke.NO_FOOT * 0.5
	var out := raw.duplicate()
	for z in size.y:
		for x in size.x:
			var v := raw[z * size.x + x]
			if v >= none:
				continue
			for dz in range(-1, 2):
				for dx in range(-1, 2):
					var xx := x + dx
					var zz := z + dz
					if xx < 0 or zz < 0 or xx >= size.x or zz >= size.y:
						continue
					var o := raw[zz * size.x + xx]
					if o < none and o * v < 0.0 and absf(o - v) > WaterFieldStroke.FOOT_SEAM_JUMP:
						out[z * size.x + x] = WaterFieldStroke.NO_FOOT
	return out
