extends GutTest

## The water probe's timings line (tools/render_jobs/probes/water.gd parts_text): WaterEditor's
## timings hold microsecond numbers and one dictionary (`compute_parts`, the compute's own parts),
## and float() of the dictionary was a SCRIPT ERROR on every carve and pond a render job made (card
## water-painted-body). The line keeps the numbers and skips anything else.

const WATER_PROBE := preload("res://tools/render_jobs/probes/water.gd")


func test_numbers_in_milliseconds_and_a_dictionary_skipped() -> void:
	var timings := {
		"compute": 12500,
		"compute_parts": {"field": 3000, "mesh": 900},
		"lower": 2500.0,
		"note": "text",
	}
	var line: String = WATER_PROBE.parts_text(timings)
	assert_eq(line, "parts ms: compute 12.5, lower 2.5", "numbers only, in ms")


func test_empty_timings() -> void:
	assert_eq(WATER_PROBE.parts_text({}), "parts ms: ", "no parts, no error")
