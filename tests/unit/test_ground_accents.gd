extends GutTest

## Ground accents (GroundAccents): patch coverage of the CPU noise mask used by ScatterMass,
## the order-aware coverage split, row_params packing, and TerrainSkirt.edge_surface.

const FOREST := "temperate_forest_summer_s1"


func before_all() -> void:
	PaletteLibrary.clear_cache()


func after_all() -> void:
	PaletteLibrary.clear_cache()


func _accent(surface: String, coverage: float, scale_m: float = 6.0) -> Dictionary:
	return {"surface": surface, "coverage": coverage, "scale_m": scale_m}


## Mean of the CPU mask over a regular grid of `side` x `side` points spaced `step` meters.
func _mean_mask(threshold: float, scale_m: float, seed_value: int, side: int, step: float) -> float:
	var offset := GroundAccents.surface_offset("moss", seed_value)
	var total := 0.0
	for z in side:
		for x in side:
			var xz := Vector2(x * step + 0.37, z * step - 0.61)
			total += GroundAccents.mask(xz, threshold, scale_m, offset)
	return total / float(side * side)


# --- the mask -------------------------------------------------------------------------


func test_the_covered_share_is_the_coverage() -> void:
	# 150 x 150 points 2 m apart: a 300 m square, about 2500 patches of 6 m.
	for coverage in [0.1, 0.2, 0.3, 0.5]:
		for seed_value in [3, 77]:
			var mean := _mean_mask(GroundAccents.threshold(coverage), 6.0, seed_value, 150, 2.0)
			assert_almost_eq(mean, coverage, 0.03, "coverage %s seed %d" % [coverage, seed_value])


func test_no_coverage_draws_nothing_and_full_draws_everything() -> void:
	assert_eq(_mean_mask(GroundAccents.threshold(0.0), 6.0, 1, 30, 1.7), 0.0)
	assert_eq(_mean_mask(GroundAccents.threshold(1.0), 6.0, 1, 30, 1.7), 1.0)


func test_patches_are_about_scale_m_across() -> void:
	# The mean patch width along a line (covered run lengths) grows with scale_m and is of
	# its order at 30 % coverage.
	var widths := []
	for scale_m in [4.0, 12.0]:
		var runs := 0
		var covered := 0
		var inside := false
		var t := GroundAccents.threshold(0.3)
		for row in 20:
			for i in 4000:
				var xz := Vector2(i * 0.1, row * 37.0)
				var on := GroundAccents.mask(xz, t, scale_m, Vector2(3.1, 7.7)) > 0.5
				covered += 1 if on else 0
				if on and not inside:
					runs += 1
				inside = on
			inside = false
		widths.append(covered * 0.1 / maxf(runs, 1))
	assert_between(widths[0], 4.0 * 0.3, 4.0 * 1.5, "4 m patches: %s m runs" % widths[0])
	assert_between(widths[1], 12.0 * 0.3, 12.0 * 1.5, "12 m patches: %s m runs" % widths[1])
	assert_gt(widths[1], widths[0] * 2.0)


func test_drawn_coverages_keep_each_accents_own_share() -> void:
	var drawn := GroundAccents.drawn_coverages(PackedFloat32Array([0.3, 0.2, 0.1]))
	assert_almost_eq(drawn[0], 0.3, 1e-5)
	assert_almost_eq(drawn[1], 0.2 / 0.7, 1e-5)
	assert_almost_eq(drawn[2], 0.1 / 0.5, 1e-5)
	# Drawn in order, each taking its share of what is left: 0.3, 0.7 * 0.2857 = 0.2, ...
	var left := 1.0
	var shares := []
	for c in drawn:
		shares.append(left * c)
		left -= left * c
	assert_almost_eq(shares[1], 0.2, 1e-5)
	assert_almost_eq(shares[2], 0.1, 1e-5)
	var over := GroundAccents.drawn_coverages(PackedFloat32Array([0.7, 0.5]))
	assert_eq(over[1], 1.0, "a list over 1 is clamped, never negative or above 1")


func test_two_accents_in_order_cover_their_own_shares() -> void:
	var drawn := GroundAccents.drawn_coverages(PackedFloat32Array([0.25, 0.15]))
	var offsets := [
		GroundAccents.surface_offset("moss", 9), GroundAccents.surface_offset("grass", 9)
	]
	var totals := [0.0, 0.0]
	var side := 120
	for z in side:
		for x in side:
			var xz := Vector2(x * 2.3, z * 2.3)
			var remaining := 1.0
			for i in 2:
				var share: float = (
					remaining
					* GroundAccents.mask(xz, GroundAccents.threshold(drawn[i]), 6.0, offsets[i])
				)
				remaining -= share
				totals[i] += share
	assert_almost_eq(totals[0] / (side * side), 0.25, 0.03)
	assert_almost_eq(totals[1] / (side * side), 0.15, 0.03)


func test_surface_offsets_are_stable_and_distinct_per_surface_and_seed() -> void:
	assert_eq(GroundAccents.surface_offset("moss", 4), GroundAccents.surface_offset("moss", 4))
	assert_ne(GroundAccents.surface_offset("moss", 4), GroundAccents.surface_offset("grass", 4))
	assert_ne(GroundAccents.surface_offset("moss", 4), GroundAccents.surface_offset("moss", 5))
	var offset := GroundAccents.surface_offset("grass", -12345)
	assert_between(offset.x, 0.0, float(GroundAccents.NOISE_CELLS))
	assert_between(offset.y, 0.0, float(GroundAccents.NOISE_CELLS))


func test_an_octave_is_smooth_value_noise_on_the_lattice() -> void:
	var image := GroundAccents.noise_image()
	assert_eq(image.get_size(), Vector2i(GroundAccents.NOISE_CELLS, GroundAccents.NOISE_CELLS))
	# On a lattice point the octave is that cell's value; halfway it is the mean of the two.
	var a := image.get_pixel(5, 7).g
	var b := image.get_pixel(6, 7).g
	assert_almost_eq(GroundAccents.octave(Vector2(5.0, 7.0), 1), a, 1e-5)
	assert_almost_eq(GroundAccents.octave(Vector2(5.5, 7.0), 1), (a + b) * 0.5, 1e-5)
	# It tiles every NOISE_CELLS cells, also for negative coordinates.
	var cells := float(GroundAccents.NOISE_CELLS)
	assert_almost_eq(
		GroundAccents.octave(Vector2(2.3, -4.6), 0),
		GroundAccents.octave(Vector2(2.3 + cells, -4.6 + 2.0 * cells), 0),
		1e-4
	)
	# The channels are independent octaves.
	assert_ne(image.get_pixel(3, 3).r, image.get_pixel(3, 3).b)


# --- uniforms ---------------------------------------------------------------------------


func test_row_params_packs_thresholds_scales_and_offsets() -> void:
	var entries := [
		_accent("moss", 0.25, 8.0),
		_accent("grass", 0.15, 5.0),
	]
	var params := GroundAccents.row_params(entries, 21)
	assert_eq(params.size(), 2)
	var first: Vector4 = params[0]
	assert_almost_eq(first.x, GroundAccents.threshold(0.25), 1e-5)
	assert_almost_eq(first.y, 1.0 / 8.0, 1e-6)
	var offset := GroundAccents.surface_offset("moss", 21)
	assert_almost_eq(first.z, offset.x, 1e-4)
	assert_almost_eq(first.w, offset.y, 1e-4)
	var second: Vector4 = params[1]
	assert_almost_eq(second.x, GroundAccents.threshold(0.15 / 0.75), 1e-5, "order-aware")
	assert_almost_eq(second.y, 1.0 / 5.0, 1e-6)
	assert_eq(GroundAccents.row_params([], 1).size(), 0)


func _forest_doc() -> MapDocument:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "forest_floor", "test", 11)
	doc.biome_ids = PackedStringArray([FOREST])
	var full := PackedByteArray()
	full.resize(doc.sample_count())
	full.fill(1)
	doc.biome_slots = full
	var density := PackedByteArray()
	density.resize(doc.sample_count())
	density.fill(255)
	doc.biome_density = density
	return doc


func test_edge_surface_identifies_a_surface_painted_over_the_map_edge() -> void:
	var doc := _forest_doc()
	var slot := doc.ensure_surface("grass")
	assert_eq(TerrainSkirt.edge_surface(doc), -1, "nothing painted yet")
	var last_x := doc.samples_x() - 1
	var last_z := doc.samples_z() - 1
	for z in doc.samples_z():
		for x in doc.samples_x():
			if x == 0 or z == 0 or x == last_x or z == last_z:
				doc.set_surface_weight(doc.sample_index(x, z), slot, 255)
	assert_eq(TerrainSkirt.edge_surface(doc), slot)
