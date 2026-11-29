extends GutTest
## The golden digests of the derive (docs/systems/terraform.md): the corpus on a square 200 ft map
## and on a 200 x 240 ft one (whose two axes have different steps) must derive to exactly the
## digests in tests/fixtures/terra_corpus_digests.json. CI runs this on Windows, Linux and macOS
## (.github/native/parity.sh), so it proves the derive gives the same bits on every platform: a
## platform that disagrees is a bug in native/src/terra_math.h, never in the fixture.
##
## A change that moves the derive on purpose (a stage, a constant, the ground rules) regenerates
## the fixture: the failure prints the new cases as JSON, which replace the file's "cases".

const FIXTURE := "res://tests/fixtures/terra_corpus_digests.json"
## The cases: name -> map size in cells (x, z). A "terraced_" case is the corpus with the terrace
## stroke (TerraCorpus.build_terraced), the registry's proof kind; a "sculpted_" case adds the
## level and sculpt kinds and a smooth stroke (build_sculpted), and a "folded_" case is that one
## with its strokes, levels and terraces folded by TerraDerive.consolidate; the built-in cases
## never move when a kind is added.
const CASES := {
	"square_40": Vector2i(40, 40),
	"wide_40x48": Vector2i(40, 48),
	"terraced_40": Vector2i(40, 40),
	"sculpted_40": Vector2i(40, 40),
	"folded_40x48": Vector2i(40, 48),
	"switchback_40": Vector2i(40, 40),
}
## The surfaces the corpus document names for the Painted stages' zone map (path, rock, shore,
## char, floor), so the corpus's paint slots move its channels.
const PAINTED_SURFACES := [
	"path_dirt", "rock_grey", "sand", "ash_burnt", "forest_floor", "gravel_path"
]


func _digests(name: String, cells: Vector2i) -> Dictionary:
	var c: TerraCorpus
	if name.begins_with("terraced_"):
		c = TerraCorpus.build_terraced(cells)
	elif name.begins_with("sculpted_") or name.begins_with("folded_"):
		c = TerraCorpus.build_sculpted(cells)
	else:
		c = TerraCorpus.build(cells)
	if name.begins_with("switchback_"):
		c.add(TerraCore.PATH, c.line([2.0, 0], _switchback()))
	if name.begins_with("folded_"):
		var run := c.sculpt_run()
		c.splice(c.fold_splice(run, c.make_derive().call("consolidate", PackedInt32Array(run)))["edit"])
	var n := c.make_derive()
	# The Painted stages too (card terraform-p3-painted-native), with surfaces of every zone role.
	c.map_doc.surface_ids = PackedStringArray(PAINTED_SURFACES)
	TerraCore.set_painted(n, c.map_doc)
	n.call("derive_full")
	var d: Dictionary = n.call("digests")
	var out := {}
	for k in d:
		out[k] = str(d[k])
	return out


## A path that turns back on itself across the west hill's flank (layout units): its two stretches,
## 3.5 apart, stand in each other's reach, so the case runs the path stage's switchback blend.
func _switchback() -> Array:
	var pts: Array = [6.0, 23.0, 18.0, 23.0]
	for k in range(1, 8):
		var a := -PI * 0.5 + PI * k / 8.0
		pts.append_array([18.0 + cos(a) * 1.75, 24.75 + sin(a) * 1.75])
	pts.append_array([18.0, 26.5, 6.0, 26.5])
	return pts


func test_version() -> void:
	if not ClassDB.class_exists(TerraCore.CLASS_NAME):
		pending(TerraCorpus.NO_LIBRARY)
		return
	var n: RefCounted = ClassDB.instantiate(TerraCore.CLASS_NAME)
	assert_eq(n.call("version"), TerraCore.NATIVE_VERSION, "rebuild native/ (AGENTS.md)")


func test_golden_digests() -> void:
	if not TerraCore.native_available():
		pending(TerraCorpus.NO_LIBRARY)
		return
	var fixture: Variant = JSON.parse_string(FileAccess.get_file_as_string(FIXTURE))
	var want: Dictionary = fixture.get("cases", {}) if fixture is Dictionary else {}
	var got := {}
	var matched := 0
	var bad: Array = []
	for name: String in CASES:
		got[name] = _digests(name, CASES[name])
		var w: Dictionary = want.get(name, {})
		for k: String in got[name]:
			if w.get(k) == got[name][k]:
				matched += 1
			else:
				bad.append("%s.%s" % [name, k])
		assert_eq(w.size(), got[name].size(), "%s: the fixture has every digest" % name)
	assert_eq(fixture.get("version") if fixture is Dictionary else null, TerraCore.NATIVE_VERSION)
	assert_eq(bad, [], "digests that differ from the fixture")
	if not bad.is_empty():
		gut.p("terra golden: new cases %s" % JSON.stringify(got, "", true))
	if bad.is_empty():
		var where := "%s %s" % [OS.get_name(), Engine.get_architecture_name()]
		gut.p("terra golden: %d digests matched on %s" % [matched, where])
