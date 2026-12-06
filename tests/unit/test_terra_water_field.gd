extends GutTest
## The water field from the derive (card terraform-p3-water; TerraWaterField,
## TerraDerive.water_fill). Over the corpus map with the switch on (TerraRig): the field filled from
## the derive's WL, H2, water records and fall records equals WaterField built on the bridged
## document (the bodies the bridge converted from the same records) where the look reads it: the
## same wet samples but for a thin band at the waterline, the same surface within a few
## centimetres on the reaches, and water where the bridged field lays a film (its profile finds the
## derive's deeper carve undermined; found by this card: a quarter of the corpus river's samples
## show a 3 cm film on the switch today). A fall's curtain keeps today's soft lip: the derived
## river's surface down the face is WaterCarve.fall_shape's bank, monotone, never a step. A rect
## update equals a whole build.

## Shares of the samples wet in either field that may be wet in only one (the waterline band: the
## derive's carve and the bridged profile place the bank a sample apart in places). 0.065 since
## card fall-release (corpus river 8 holds its source reach 0.6 m higher once the notch is
## bridged: 165 of 2706 against main's 159 of 2711).
const WET_DISAGREE_MAX := 0.065
## The mean and 95th percentile surface difference (m) over samples wet in both and no film in the
## bridged field (measured on the corpus 2026-11-29: mean 0.012, p95 0.100, max 0.21).
const LEVEL_MEAN_MAX := 0.03
const LEVEL_P95_MAX := 0.12
## The share of the bridged field's film samples where the derived field holds water instead
## (measured 622 of 645).
const FILM_HELD_MIN := 0.9

var _rigs: Array[TerraRig] = []


func after_each() -> void:
	TerraCore.switch_override = null
	for rig in _rigs:
		if is_instance_valid(rig.root):
			rig.root.free()
	_rigs.clear()


func _rig() -> TerraRig:
	TerraCore.switch_override = true
	var rig := await TerraRig.build(self)
	_rigs.append(rig)
	assert_true(await TerraRig.settle(get_tree(), [rig]), "the corpus map loads")
	return rig


static func _wet(f: WaterField, i: int) -> bool:
	return f.w[i] != WaterGeometry.DRY and f.depth[i] > 0.0


func test_the_derived_field_equals_the_bridged_one() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	var derive: Object = rig.session().settled_derive()
	var derived := TerraWaterField.build(derive, rig.doc)
	var bridged := WaterField.build(rig.doc)
	var a := derived.field
	var b := bridged
	assert_eq(a.size, b.size, "one grid")
	var either := 0
	var only := 0
	var films := 0
	var held := 0
	var diffs := PackedFloat32Array()
	for i in a.w.size():
		var wa := _wet(a, i)
		var wb := _wet(b, i)
		if wa or wb:
			either += 1
		if wa != wb:
			only += 1
		elif wa and absf(b.w[i] - b.ground[i] - WaterField.FILM_M) < 1e-4:
			# The bridged field's film: its profile finds the derive's deeper carve undermined (the
			# bed under its own), so it lays FILM_M over the bed where WL stands as water.
			films += 1
			held += 1 if a.w[i] - a.ground[i] > WaterField.FILM_M * 2.0 else 0
		elif wa:
			diffs.append(absf(a.w[i] - b.w[i]))
	diffs.sort()
	var mean := 0.0
	for d in diffs:
		mean += d
	mean /= maxf(diffs.size(), 1.0)
	var p95 := diffs[int(diffs.size() * 0.95)] if not diffs.is_empty() else 0.0
	var share := float(only) / maxf(either, 1.0)
	(
		gut
		. p(
			(
				(
					"wet either %d, only one %d (%.3f), bridged film %d (water there %d), both %d: level"
					+ " mean %.4f p95 %.4f max %.4f; %s"
				)
				% [
					either,
					only,
					share,
					films,
					held,
					diffs.size(),
					mean,
					p95,
					diffs[-1] if diffs else 0.0,
					derived.timings
				]
			)
		)
	)
	assert_gte(
		float(held) / maxf(films, 1.0),
		FILM_HELD_MIN,
		"where the bridged field lays a film the derived one holds WL's water"
	)
	assert_gt(diffs.size(), 1000, "the corpus has water")
	assert_lte(share, WET_DISAGREE_MAX, "the same wet samples but for the waterline band")
	assert_lte(mean, LEVEL_MEAN_MAX, "the same surface on average")
	assert_lte(p95, LEVEL_P95_MAX, "the same surface almost everywhere")
	# Every river of the records owns samples of the derived field.
	var owned := {}
	for o in a.owner:
		owned[o] = true
	for r: Dictionary in derive.call("water_records").rivers:
		assert_true(owned.has(int(r.id) + 2), "river %d owns its samples" % int(r.id))


func test_a_rect_update_equals_a_build() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var rig := await _rig()
	var derive: Object = rig.session().settled_derive()
	var snap := TerraWaterField.snapshot(derive)
	var grid := Rect2i(Vector2i.ZERO, Vector2i(rig.doc.samples_x(), rig.doc.samples_z()))
	# The level raised 5 cm over a block in the middle (a pond filling, a reach lifted): the block
	# refilled on the field of before equals a whole build of after.
	var block := Rect2i(grid.size / 3, grid.size / 3)
	var raised := snap.duplicate()
	var wl: PackedFloat32Array = (snap["wl"] as PackedFloat32Array).duplicate()
	for z in range(block.position.y, block.end.y):
		for x in range(block.position.x, block.end.x):
			wl[z * grid.size.x + x] += 0.05
	raised["wl"] = wl
	var whole := TerraWaterField.new()
	whole.update_from(raised, rig.doc, grid)
	var part := TerraWaterField.build(derive, rig.doc)
	part.update_from(raised, rig.doc, block)
	var keys: Array[String] = [
		"w", "ew", "depth", "energy", "steep", "shore", "lateral", "flow_u", "foot", "owner"
	]
	for key in keys:
		var want: Variant = whole.field.get(key)
		var got: Variant = part.field.get(key)
		assert_true(got == want, key + " equals the whole build")


func test_a_falls_curtain_keeps_the_soft_lip() -> void:
	var line := PackedFloat32Array([10.0, 10.0, 7.0, 7.0, 7.0, 7.0])
	var pts := PackedVector2Array()
	for x: float in [0.0, 4.0, 4.5, 9.0, 14.0, 18.0]:
		pts.append(Vector2(x, 0.0))
	var river := {"points": pts, "hw": 1.0, "depth": 0.5}
	var arc := PackedFloat32Array([0.0, 4.0, 4.5, 9.0, 14.0, 18.0])
	river["arc"] = arc
	river["total"] = 18.0
	# The record's step lies between points 1 and 2: the lip at point 1's arc.
	var falls := PackedFloat32Array([4.25, 0.0, 1.0, 0.0, 10.0, 7.0, 2.0])
	var steps := TerraWaterField._steps(river, falls)
	assert_eq(steps.size(), 1, "the record names its step")
	var table := TerraWaterField.table(river, line, steps)
	var lev: PackedFloat32Array = table["level"]
	var ts := WaterFieldStroke.TABLE_STEP
	var lip := steps[0].x
	var biggest := 0.0
	for t in range(1, lev.size()):
		assert_lte(lev[t], lev[t - 1] + 1e-6, "never rises downstream (%d)" % t)
		biggest = maxf(biggest, lev[t - 1] - lev[t])
		var x := t * ts - lip
		if x >= 0.0 and x <= steps[0].y - lip:
			var want := WaterCarve.fall_shape(x, 10.0, 7.0, 0.5).x
			assert_almost_eq(lev[t], want, 1e-5, "the face is today's fall shape at %.2f" % x)
	gut.p("largest drop between table entries %.3f m of 3 m" % biggest)
	assert_lt(biggest, 0.6, "the water curves over and down, never one step")
	assert_true(bool(table["has_fall"]), "the fall's white and foot are made")


## The carve's level line over a fall record (card terraform-p3-falls, look study P6: the native
## fall_level, WaterCarve.fall_profile and HeightBrush.soft_tier_offset ported) is the GDScript's
## soft lip, fall_shape's bank, to a millimetre for drops of 0.75 to 4 m and the channel depths,
## from before the lip to past the foot: the bed and the curtain the field draws from it agree.
func test_the_carve_s_fall_line_is_the_soft_lip() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var n: Object = ClassDB.instantiate(TerraCore.CLASS_NAME)
	var worst := 0.0
	for drop: float in [0.75, 1.0, 1.5, 2.0, 3.0, 4.0]:
		for depth: float in [0.1, 0.3, 0.5, 0.8, 1.2]:
			var foot := WaterCarve.fall_foot(drop, depth)
			for i in int((foot + 1.5) / 0.02):
				var x := -0.5 + i * 0.02
				var want := (
					WaterCarve.fall_shape(x, 10.0, 10.0 - drop, depth).x if x > 0.0 else 10.0
				)
				var got: float = n.call("fall_level", x, 10.0, 10.0 - drop, depth)
				worst = maxf(worst, absf(got - want))
	gut.p("largest native - GDScript difference %.6f m" % worst)
	assert_lt(worst, 0.001, "the soft lip to a millimetre")
