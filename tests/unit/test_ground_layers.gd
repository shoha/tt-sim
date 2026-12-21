extends GutTest

## Pure CPU GroundLayers coverage helper tests.


func test_biome_coverage_sums_density_per_biome() -> void:
	var slots := PackedByteArray([1, 1, 2, 2, 2, 3, 0])
	var density := PackedByteArray([255, 255, 100, 100, 100, 255, 255])
	assert_eq(GroundLayers.biome_coverage(slots, density, 3), PackedInt64Array([510, 300, 255]))
