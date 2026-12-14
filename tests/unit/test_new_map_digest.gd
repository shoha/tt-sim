extends GutTest

## The new-map recipe is deterministic to the byte: the same size, landform, biome and seed give
## the same document, written out (MapDocumentIO.serialize), as the frozen digest. Frozen before
## the recipe's whole-map loops read the sample grid once instead of per sample (perfaudit
## sysopen, 2026-11-09), so it proves that hoist changed no byte, and it catches any later change
## that moves a new map's bytes by accident. A change meant to move them (the recipe, the core
## library's biome or surfaces, the document format: re-pinned for format 4 on 2026-11-09, the
## manifest's number and the row entries' names; re-pinned on 2026-11-09 for card texwebp, whose
## core rebuild moves the core library's hash in the manifest; re-pinned hilltop only on
## 2026-11-18 for card painter-fall-lip, whose deeper fall crest, WaterCarve.fall_crest_depth(),
## moves the ground of the hilltop's carved river fall; again for card painter-fall-continuity,
## whose flat crest across a channel, WaterCarve.FALL_CREST_TOE_SOFT_M, moves it once more; and
## for card painter-river-profile, whose sill runs on past the lip down the face uneased,
## RiverProfile.at(), so the fall keeps its width through the lip; and for card look-wood-walls,
## whose log-built styles' structure documents gain `log_ends`, moving the core library's hash;
## and on 2026-12-14 for the American spelling pass, whose biome key `keep_color` and license
## text move the core library's hash: with the old bytes every map matched, so no map content
## moved) refreshes the digests: run each case and paste what it prints.

const BIOME := "temperate_forest_summer_s1"
const SEED := 1234
## [size_ft, landform, the first 16 hex digits of the digest].
const CASES: Array = [
	[100, "flat", "efbb33305f675fd2"],
	[100, "valley", "a42da335258deb2b"],
	[100, "hilltop", "dd1d5d8abc5f3421"],
	[100, "terraces", "321b08d16a6e250d"],
	[100, "lakeshore", "41187dfeec77c3f9"],
	[100, "gorge", "c85a11e659bf0a20"],
	[200, "valley", "4877904b830f7c1f"],
]


func test_new_maps_match_their_frozen_digests() -> void:
	# The hilltop and lakeshore bytes differ on Linux (a9ce9f0145e8e05d, 72b9086d15b3d589:
	# measured in CI and in WSL, 2026-11-14; main's Linux CI has failed here since 2026-11-10),
	# so like the library row parity the digests are Windows' float bytes.
	if OS.get_name() != "Windows":
		pending("new-map digests are Windows' float bytes")
		return
	for case: Array in CASES:
		var doc := NewMap.create(int(case[0]), BIOME, SEED, PaletteLibrary.DEFAULT_ROOT, case[1])
		var got := digest(doc).substr(0, 16)
		assert_eq(got, String(case[2]), "%d ft %s" % [case[0], case[1]])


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
