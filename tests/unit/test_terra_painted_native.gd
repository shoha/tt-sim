extends GutTest
## The derive's Painted stages (native/src/terra_painted.h): on
## the bridged document (MapDocument.heights and surface_weights written from the derive, as
## TerraBridge writes them), each stage's bytes equal today's GDScript pass, after a build and after
## a held raise over a river: the shade texels (GroundShadeField), the rule fields
## (TerrainRules.sample_fields over each tile's document block, and the whole grid's), the zone and
## char maps (GroundZoneMaps, over the wet stage's dressing as TerraBridge.land_wet writes it into
## the document) and the skirt's vertex mirror (skirt_vertex_mirror). The incremental
## derive of the raise equals a fresh whole-map one for every digest, old and new; the tile exports
## the displaced grid reads (tile_bytes kinds 4 and 5, tile_range) agree with the arrays they copy.

## Surfaces with every role the zone maps read (path, rock, shore, char, floor), so the corpus's
## paint and path slots move every channel.
const SURFACES := ["path_dirt", "rock_gray", "sand", "ash_burnt", "forest_floor", "gravel_path"]
## The digests the Painted stages add (TerraDerive.digests()).
const PAINTED := ["SHB", "SHS", "SHG", "SHT", "SHD", "RF", "WD", "ZN", "ZC", "SKP", "SKN"]
const TILE := 128


func _corpus() -> TerraCorpus:
	var c := TerraCorpus.build()
	c.map_doc.surface_ids = PackedStringArray(SURFACES)
	return c


func _painted(c: TerraCorpus) -> RefCounted:
	var n := c.make_derive()
	assert_true(TerraCore.set_painted(n, c.map_doc), "the derive takes the plan")
	return n


## What TerraBridge writes into the document from the derive.
func _bridge(n: RefCounted, doc: MapDocument) -> void:
	doc.heights = n.call("doc_heights")
	doc.surface_weights = n.call("doc_surfaces", Rect2i())
	doc.water_dressing = n.call("painted_bytes", "WD", Rect2i())


func _fields_bytes(curvature: PackedFloat32Array, steep: PackedFloat32Array) -> PackedByteArray:
	var out := PackedByteArray()
	out.resize(curvature.size() * 8)
	for k in curvature.size():
		out.encode_float(k * 8, curvature[k])
		out.encode_float(k * 8 + 4, steep[k])
	return out


## sample_fields in GDScript over each derive tile's document block, the stage's partition.
func _block_fields(n: RefCounted, doc: MapDocument) -> PackedByteArray:
	var w := doc.samples_x()
	var h := doc.samples_z()
	var curvature := PackedFloat32Array()
	var steep := PackedFloat32Array()
	curvature.resize(w * h)
	steep.resize(w * h)
	var half := TILE / 2
	for ty in int(n.call("tiles_y")):
		for tx in int(n.call("tiles_x")):
			var block := Rect2i(tx * half, ty * half, half, half).intersection(Rect2i(0, 0, w, h))
			var f := TerrainRules.sample_fields_gdscript(
				doc.heights, w, h, doc.sample_step(), block
			)
			TerrainRules.store_fields(f, w, curvature, steep)
	return _fields_bytes(curvature, steep)


## Every Painted output of `n` against the GDScript passes on the bridged `doc`.
func _check_bytes(n: RefCounted, doc: MapDocument, label: String) -> void:
	_bridge(n, doc)
	var shade := GroundShadeField.new()
	shade.bake(doc)
	assert_true(n.call("painted_bytes", "SHD", Rect2i()) == shade.bytes(), "%s: shade" % label)
	var fields: Dictionary = n.call("painted_fields", Rect2i())
	var native_fields := _fields_bytes(fields["curvature"], fields["steep"])
	assert_true(native_fields == _block_fields(n, doc), "%s: rule fields per tile block" % label)
	# The whole grid's call (grid_fields, the game's build) starts its sliding sums at the map's
	# corner, so it differs from the blocks in the last bits only (the sums are not exact); the game's
	# own edits (settle_heights over the dirty rect) differ from it the same way.
	var grid := TerrainMeshBuilder.grid_fields(doc)
	var whole := _fields_bytes(grid["curvature"], grid["steep"])
	assert_eq(native_fields.size(), whole.size(), "%s: rule fields cover the grid" % label)
	var differ := 0
	var worst := 0.0
	for k in mini(whole.size(), native_fields.size()) / 4:
		if whole.decode_u32(k * 4) != native_fields.decode_u32(k * 4):
			differ += 1
			worst = maxf(worst, absf(whole.decode_float(k * 4) - native_fields.decode_float(k * 4)))
	gut.p(
		(
			"%s: rule fields against grid_fields: %d of %d floats differ, at most %.10f"
			% [label, differ, whole.size() / 4, worst]
		)
	)
	assert_lt(worst, 1e-5, "%s: rule fields equal the whole grid's but for the last bits" % label)
	var zone := GroundZoneMaps.zone_image(doc)
	assert_true(n.call("painted_bytes", "ZN", Rect2i()) == zone.get_data(), "%s: zone" % label)
	var char_map := GroundZoneMaps.char_image(doc)
	assert_not_null(char_map, "%s: the plan names an ash surface" % label)
	if char_map != null:
		assert_true(
			n.call("painted_bytes", "ZC", Rect2i()) == char_map.get_data(), "%s: char" % label
		)
	var mirror := TerrainMeshBuilder.skirt_vertex_mirror(
		doc, AuthoredTerrain.skirt_width_m(), AuthoredTerrain.SKIRT_FADE_M
	)
	var skirt: Dictionary = n.call("painted_skirt")
	assert_eq(skirt["count"], mirror["count"], "%s: skirt loop" % label)
	assert_true(skirt["positions"] == mirror["positions"], "%s: skirt positions" % label)
	assert_true(skirt["normals"] == mirror["normals"], "%s: skirt normals" % label)


func _check_same(n: RefCounted, c: TerraCorpus, label: String) -> void:
	var fresh := _painted(c)
	fresh.call("derive_full")
	var da: Dictionary = n.call("digests")
	var db: Dictionary = fresh.call("digests")
	var bad: Array = []
	for k in db:
		if da.get(k) != db[k]:
			bad.append(k)
	assert_eq(bad, [], "%s: digests that differ from a full build" % label)
	for k: String in PAINTED:
		assert_true(db.has(k), "%s: digest %s" % [label, k])


## Per Painted stage: [microseconds, tiles] summed over `results`.
func _cost(results: Array) -> Dictionary:
	var out := {}
	for r: Dictionary in results:
		for s: String in r["work"]:
			if not s.begins_with("shade") and not s in ["rule_fields", "wet", "zone", "skirt"]:
				continue
			var acc: Array = out.get(s, [0, 0])
			out[s] = [acc[0] + int(r["usec"][s]), acc[1] + int(r["work"][s])]
	return out


## Per stage: microseconds a tile run (tiles run), and a derive's mean over `derives`.
func _print_cost(label: String, cost: Dictionary, derives: int) -> void:
	var parts: Array = []
	var total := 0
	for s: String in cost:
		var tiles: int = cost[s][1]
		total += int(cost[s][0])
		parts.append(
			(
				"%s %.1f us/tile (%d tiles, %.0f us/derive)"
				% [s, float(cost[s][0]) / maxi(tiles, 1), tiles, float(cost[s][0]) / derives]
			)
		)
	gut.p("painted %s: %.0f us/derive; %s" % [label, float(total) / derives, ", ".join(parts)])


func test_build_equals_the_game() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := _corpus()
	var n := _painted(c)
	var built: Dictionary = n.call("derive_full")
	_print_cost("build", _cost([built]), 1)
	_check_bytes(n, c.map_doc, "build")


func test_held_raise_over_a_river() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := _corpus()
	var n := _painted(c)
	n.call("derive_full")
	# A held raise, one dab per derive, across the tributary and the main river.
	var a := c.at(20.0, 22.0)
	var data := PackedFloat32Array([a.x, a.y, 2.0, 0.15, 0])
	var stroke := c.add(TerraCore.STROKE, data)
	n.call("set_prim", stroke, TerraCore.STROKE, data)
	var results: Array = [n.call("derive")]
	for k in 40:
		var p := c.at(20.0 + k * 0.35, 22.0 + k * 0.2)
		var dab := PackedFloat32Array([p.x, p.y, 2.0, 0.15, 0])
		c.append(stroke, dab)
		n.call("append_dabs", stroke, dab)
		results.append(n.call("derive"))
	_print_cost("held raise", _cost(results), results.size())
	# The wet dressing follows the raised bank (the wet stage), and the zone map's shore with it.
	var wet := Rect2i()
	for r: Dictionary in results:
		wet = wet.merge(r["painted"]["WD"]) if wet.has_area() else Rect2i(r["painted"]["WD"])
	assert_true(wet.has_area(), "a raise over the river moves the wet dressing")
	_check_bytes(n, c.map_doc, "held raise over a river")
	_check_same(n, c, "held raise over a river")


## The ground table's wet rows (ground_rules.json "bed" and "shore") on the corpus's river,
## tributary and pond: the wet stage's bed covers the water past the bed row's floor, its shore
## band runs along the water on low banks, nothing is wet high above the water or past the water
## distance's cap, and the wet line is whole under water.
func test_the_wet_rows_on_the_corpus() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := _corpus()
	var n := _painted(c)
	n.call("derive_full")
	var g: Dictionary = n.call("grid")
	var w: int = g["w"]
	var h2 := PackedByteArray(n.call("array_bytes", "H2")).to_float32_array()
	var wl := PackedByteArray(n.call("array_bytes", "WL")).to_float32_array()
	var dw := PackedByteArray(n.call("array_bytes", "DW")).to_float32_array()
	var ln := PackedByteArray(n.call("array_bytes", "LN")).to_float32_array()
	var wd: PackedByteArray = n.call("painted_bytes", "WD", Rect2i())
	var cols := (w - 1) / 2 + 1
	var rows := (int(g["h"]) - 1) / 2 + 1
	assert_eq(wd.size(), cols * rows * 4, "one RGBA8 texel per document sample")
	# [samples, of them as the row says]
	var deep := [0, 0]
	var bank := [0, 0]
	var raised := [0, 0]
	var wide := [0, 0]
	var high := [0, 0]
	var far := [0, 0]
	for b in rows:
		for a in cols:
			var o := 2 * b * w + 2 * a
			var t := (b * cols + a) * 4
			var depth := wl[o] - h2[o]
			var rise := h2[o] - ln[o] if ln[o] > -1e8 else 1e3
			if depth > 0.1:
				deep[0] += 1
				deep[1] += int(wd[t] >= 250 and wd[t + 3] == 255)
			elif depth <= 0.0 and dw[o] <= 0.3 and rise <= 0.1:
				bank[0] += 1
				bank[1] += int(wd[t + 1] >= 128)
			elif depth <= 0.0 and dw[o] <= 0.6 and rise >= 0.35 and rise < 0.7:
				raised[0] += 1
				raised[1] += int(wd[t + 1] >= 128)
			elif depth <= 0.0 and dw[o] >= 1.0 and dw[o] <= 2.0 and rise <= 0.2:
				wide[0] += 1
				wide[1] += int(wd[t + 1] >= 128)
			elif depth <= 0.0 and rise >= 0.7:
				high[0] += 1
				high[1] += int(wd[t] == 0 and wd[t + 1] == 0)
			if dw[o] >= 5.99:
				far[0] += 1
				far[1] += int(wd.decode_u32(t) == 0)
	gut.p(
		(
			"wet rows: deep %s, low bank %s, raised bank %s, apron %s, high bank %s, far %s"
			% [deep, bank, raised, wide, high, far]
		)
	)
	assert_gt(deep[0], 50, "the corpus has a bed under water")
	assert_eq(deep[1], deep[0], "a bed under water, everywhere")
	# A narrow strip at every low waterline (the shore strip row), the grass to the water where the
	# bank rises within reach of it, and the broad apron coming and going a meter or two out (the
	# bank's wander: no even ring, no sameness).
	assert_gt(bank[0], 50, "the corpus has low banks")
	assert_eq(bank[1], bank[0], "a sand strip at every low waterline")
	assert_gt(raised[0], 10, "the corpus has banks that rise near the water")
	assert_lt(raised[1], raised[0] * 0.6, "the grass reaches the water where the bank is high")
	assert_gt(wide[0], 50, "the corpus has low ground a meter or two from the water")
	assert_gt(wide[1], wide[0] * 0.15, "the apron reaches out in places")
	assert_lt(wide[1], wide[0] * 0.85, "and not all round")
	assert_gt(high[0], 50, "the corpus has banks high above its water")
	assert_eq(high[1], high[0], "no bed or shore high above the water")
	assert_gt(far[0], 1000, "the corpus is mostly far from water")
	assert_eq(far[1], far[0], "nothing wet past the water distance's cap")


## The scree row (CT's class 3, "scree drift") lands at the feet of steep ground (a riser's, a
## cliff's or a gorge wall's: steeper than STEEP_DEG within REACH samples), not on a gentle hollow
## far from any face.
func test_the_scree_row_sits_at_the_feet_of_steep_ground() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	const SCREE := 3
	const STEEP_DEG := 40.0
	const REACH := 16
	var c := _corpus()
	var n := _painted(c)
	n.call("derive_full")
	var g: Dictionary = n.call("grid")
	var w: int = g["w"]
	var h: int = g["h"]
	var ct: PackedByteArray = n.call("array_bytes", "CT")
	var sl := PackedByteArray(n.call("array_bytes", "SL")).to_float32_array()
	var scree := 0
	var near := 0
	for j in h:
		for i in w:
			if ct[(j * w + i) * 4] != SCREE:
				continue
			scree += 1
			var found := false
			for dj in range(-REACH, REACH + 1, 2):
				var jj := clampi(j + dj, 0, h - 1)
				for di in range(-REACH, REACH + 1, 2):
					if sl[jj * w + clampi(i + di, 0, w - 1)] >= STEEP_DEG:
						found = true
						break
				if found:
					break
			near += int(found)
	gut.p("scree %d, near ground past %.0f deg: %d" % [scree, STEEP_DEG, near])
	assert_gt(scree, 20, "the corpus has scree")
	assert_gt(near, scree * 0.9, "scree sits at the feet of steep ground")


func test_tile_exports() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := _corpus()
	var n := _painted(c)
	n.call("derive_full")
	var g: Dictionary = n.call("grid")
	var w: int = g["w"]
	var h2: PackedByteArray = n.call("array_bytes", "H2")
	var rf: PackedByteArray = n.call("painted_bytes", "RF", Rect2i())
	var dw := (w - 1) / 2 + 1
	var dh := (int(g["h"]) - 1) / 2 + 1
	var apron := TILE + 2
	var doc_tile := TILE / 2
	var doc_apron := doc_tile + 2
	var tx: int = n.call("tiles_x")
	for t: int in [0, tx + 1, int(n.call("tiles_y")) * tx - 1]:
		var heights: PackedByteArray = n.call("tile_bytes", t, 4)
		assert_eq(heights.size(), apron * apron * 16, "kind 4 is %d x %d RGBAF" % [apron, apron])
		var ground: PackedByteArray = n.call("tile_bytes", t, 0)
		for k in apron * apron:
			if heights.decode_u32(k * 16) != ground.decode_u32(k * 8):
				fail_test("tile %d: kind 4 is kind 0's ground" % t)
				break
		var fields: PackedByteArray = n.call("tile_bytes", t, 5)
		assert_eq(
			fields.size(),
			doc_apron * doc_apron * 8,
			"kind 5 is %d x %d RGF" % [doc_apron, doc_apron]
		)
		var ox := (t % tx) * doc_tile - 1
		var oy := (t / tx) * doc_tile - 1
		var same := true
		for ly in doc_apron:
			var y := clampi(oy + ly, 0, dh - 1)
			for lx in doc_apron:
				var x := clampi(ox + lx, 0, dw - 1)
				var at := (ly * doc_apron + lx) * 8
				if fields.slice(at, at + 8) != rf.slice((y * dw + x) * 8, (y * dw + x) * 8 + 8):
					same = false
		assert_true(same, "tile %d: kind 5 is the rule fields of its document block" % t)
		var span: Dictionary = n.call("tile_collision", t, 2)
		var r: Vector2 = n.call("tile_range", t, 2)
		assert_eq(
			r, Vector2(span["min"], span["max"]), "tile %d: tile_range is tile_collision's" % t
		)
	assert_eq(h2.size(), w * int(g["h"]) * 4)


func test_off_until_a_plan() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var c := _corpus()
	var n := c.make_derive()
	var r: Dictionary = n.call("derive_full")
	assert_eq(int(r["work"]["shade_blur"]), 0, "no plan: the Painted stages wait")
	assert_eq(PackedByteArray(n.call("painted_bytes", "SHD", Rect2i())).size(), 0)
	var plan := TerraCore.painted_plan(c.map_doc)
	plan["rule_r"] = 99
	assert_false(n.call("set_painted_plan", plan), "a radius past RULE_R_MAX is refused")
	assert_true(TerraCore.set_painted(n, c.map_doc))
	var on: Dictionary = n.call("derive")
	assert_eq(int(on["work"]["shade_blur"]), int(n.call("tiles_x")) * int(n.call("tiles_y")))
	assert_true(Rect2i(on["painted"]["SHD"]).has_area(), "the plan runs them whole")
