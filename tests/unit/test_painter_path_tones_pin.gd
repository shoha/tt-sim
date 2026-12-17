extends GutTest

## Pins the Painted tone of every core OUTDOOR path surface (PainterGroundPaths.tones: the two lit
## and the two shade variants, linear RGB) in summer and in winter. The numbers in PINNED_FILE are
## the tones the path code gave before the indoor floors' far-hue branch (toward, slot_ramp,
## lit_own_hue) was added, taken by running that code: a change aimed at the indoor floors must
## leave every outdoor road, cobble and plaza exactly as it was. The summer lit steps of the earth,
## sand and plank paths carry the lit step's OKLab hue mix (PainterTones.lit_turn), under 0.001
## linear from an angle turn. The indoor floors are left out;
## test_painter_ground_paths covers them.

## The surfaces pinned (each in slot 0 alone) and the mood keys: mood and sun elevation.
const IDS: Array[String] = [
	"asphalt_road",
	"cobblestone",
	"concrete_plaza",
	"dirt",
	"dirt_road_caliche",
	"dirt_road_packed",
	"flagstone",
	"flagstone_sandstone",
	"gravel",
	"gravel_sandstone",
	"paving_kerb",
	"planks",
	"stone_tiles",
]
const MOODS := [["summer", 48.0], ["winter", 24.0]]
## "<id> <mood>" -> [lit0, lit1, shade0, shade1], each three linear channels.
const PINNED_FILE := "res://tests/fixtures/painter_outdoor_path_tones.json"
const TOLERANCE := 0.0002


func _tones_of(id: String, mood: String, elevation: float) -> Array:
	var sheet := PainterSheet.load_sheet("core")
	var t := PainterGroundPaths.tones(sheet, mood, elevation, PackedStringArray([id]))
	var out := []
	for v: Vector3 in [t["lit"][0], t["lit"][1], t["shade"][0], t["shade"][1]]:
		out.append([snappedf(v.x, 0.00001), snappedf(v.y, 0.00001), snappedf(v.z, 0.00001)])
	return out


func test_every_core_outdoor_path_surface_is_one_of_the_pinned() -> void:
	var outdoor := []
	for id in DirAccess.get_directories_at("res://libraries/core/surfaces"):
		if GroundRoles.surface_role(id) != "path":
			continue
		# The indoor floors' kinds (ashlar, slabs, earth, chequer) and their boards.
		if GroundRoles.path_kind(id) >= 6 or id == "tavern_boards":
			continue
		outdoor.append(id)
	outdoor.sort()
	assert_eq(outdoor, IDS, "the pinned list is every core outdoor path surface")


func test_outdoor_path_tones_are_the_pinned_numbers() -> void:
	var pinned: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(PINNED_FILE))
	for id in IDS:
		for m: Array in MOODS:
			var key := "%s %s" % [id, m[0]]
			var got := _tones_of(id, m[0], m[1])
			if not pinned.has(key):
				gut.p('"%s": %s,' % [key, JSON.stringify(got)])
				fail_test("no pinned tone for %s" % key)
				continue
			var want: Array = pinned[key]
			for k in 4:
				for c in 3:
					assert_almost_eq(
						float(got[k][c]), float(want[k][c]), TOLERANCE, "%s step %d" % [key, k]
					)
