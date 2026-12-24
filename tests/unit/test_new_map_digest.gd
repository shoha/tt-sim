extends GutTest

## The new-map recipe is deterministic to the byte: the same size, landform, biome and seed give
## the same document, written out (MapDocumentIO.serialize), as the frozen digest, so it catches
## any change that moves a new map's bytes by accident. A change meant to move them (the recipe,
## the core library's biome or surfaces, the document format or the manifest's keys) refreshes
## the digests: run each case and paste what it prints. The commit that re-pins says which
## bytes moved and why.

const BIOME := "temperate_forest_summer_s1"
const SEED := 1234
## [size_ft, landform, the first 16 hex digits of the digest].
const CASES: Array = [
	[100, "flat", "adf8e52f6b637d0b"],
	[100, "valley", "fff10bf94f1d8025"],
	[100, "hilltop", "72ba56a3571d085c"],
	[100, "terraces", "57485278e5de5bab"],
	[100, "lakeshore", "87a380e38f732bff"],
	[100, "gorge", "2000caddf37cce9e"],
	[200, "valley", "054de3ae682111d8"],
]


func test_new_maps_match_their_frozen_digests() -> void:
	# The hilltop and lakeshore bytes differ on Linux (a9ce9f0145e8e05d, 72b9086d15b3d589:
	# measured in CI and in WSL), so like the library row parity the digests are Windows' float
	# bytes.
	if OS.get_name() != "Windows":
		pending("new-map digests are Windows' float bytes")
		return
	# A landform is built on primitives, derived by the terraforming library.
	if not TerraCore.native_available():
		pending("no terraforming library")
		return
	var matched := 0
	for case: Array in CASES:
		var doc := NewMap.create(int(case[0]), BIOME, SEED, PaletteLibrary.DEFAULT_ROOT, case[1])
		var got := digest(doc).substr(0, 16)
		var want := String(case[2])
		if got == want:
			matched += 1
		else:
			gut.p(
				(
					'new map digest mismatch: [%d, "%s", "%s"] (expected %s)'
					% [int(case[0]), String(case[1]), got, want]
				)
			)
		assert_eq(got, want, "%d ft %s" % [case[0], case[1]])
	if matched == CASES.size():
		var where := "%s %s" % [OS.get_name(), Engine.get_architecture_name()]
		gut.p("new map digest: %d digests matched on %s" % [matched, where])


## SHA-256 (hex) of `doc` as MapDocumentIO.serialize writes it: each top-level key in sorted
## order ("entries", "error"), its name then its value's var_to_bytes.
static func digest(doc: MapDocument) -> String:
	var written := MapDocumentIO.serialize(doc)
	var keys := written.keys()
	keys.sort()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	for key in keys:
		ctx.update(String(key).to_utf8_buffer())
		ctx.update(var_to_bytes(written[key]))
	return ctx.finish().hex_encode()
