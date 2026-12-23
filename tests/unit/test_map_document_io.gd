extends GutTest

## MapDocumentIO (utils/map/map_document_io.gd) at the file level: the map.ttmap round trip,
## atomic writes, serialize() refusals and the ZIP central-directory size guard. Entry
## validation is in test_map_document_validation.gd. Everything under DIR is removed in
## after_all.

const Fixtures := preload("res://tests/unit/map_document_fixtures.gd")
const DIR := "user://test_map_document_io"


func before_all() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


func after_all() -> void:
	_remove_tree(DIR)


# --- helpers ------------------------------------------------------------------------


func _entries(doc: MapDocument) -> Dictionary:
	var packed := MapDocumentIO.serialize(doc)
	assert_eq(packed["error"], "", "fixture serializes")
	return packed["entries"]


func _write_zip(path: String, entries: Dictionary) -> void:
	var packer := ZIPPacker.new()
	assert_eq(packer.open(path), OK)
	for entry_name in entries:
		packer.start_file(entry_name)
		packer.write_file(entries[entry_name])
		packer.close_file()
	packer.close()


func _write_bytes(path: String, bytes: PackedByteArray) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()


func _find_last(haystack: PackedByteArray, needle: PackedByteArray) -> int:
	for i in range(haystack.size() - needle.size(), -1, -1):
		if haystack.slice(i, i + needle.size()) == needle:
			return i
	return -1


func _remove_tree(path: String) -> void:
	if LibraryPaths.verify(path) != "":  # "" and "." mean the working directory (the project)
		return
	var dir := DirAccess.open(path)
	if dir == null:
		return
	for sub in dir.get_directories():
		_remove_tree(path.path_join(sub))
	for file_name in dir.get_files():
		dir.remove(file_name)
	DirAccess.remove_absolute(path)


func _assert_rows_close(actual: PackedFloat32Array, expected: PackedFloat32Array) -> void:
	assert_eq(actual.size(), expected.size())
	for i in mini(actual.size(), expected.size()):
		assert_eq(actual[i], expected[i], "row value %d is bit-exact" % i)


func _assert_same_document(actual: MapDocument, expected: MapDocument) -> void:
	assert_eq(actual.palette_version, expected.palette_version)
	assert_eq(actual.map_seed, expected.map_seed)
	assert_eq(actual.size_cells, expected.size_cells)
	assert_eq(actual.cell_size_m, expected.cell_size_m)
	assert_eq(actual.sample_spacing_m, expected.sample_spacing_m)
	assert_eq(actual.tier_height_m, expected.tier_height_m)
	assert_eq(actual.base_surface, expected.base_surface)
	assert_eq(actual.has_base_map, expected.has_base_map)
	assert_true(actual.heights == expected.heights, "heights are bit-exact")
	for field in ["scatter", "props"]:
		var got: Dictionary = actual.get(field)
		var want: Dictionary = expected.get(field)
		assert_eq(got.size(), want.size(), field)
		for asset_id in want:
			_assert_rows_close(got.get(asset_id, PackedFloat32Array()), want[asset_id])
	assert_true(actual.erase_mask == expected.erase_mask, "erase mask")
	assert_eq(actual.biome_ids, expected.biome_ids)
	assert_true(actual.biome_slots == expected.biome_slots, "biome slots")
	assert_true(actual.biome_density == expected.biome_density, "biome density")
	assert_eq(actual.surface_ids, expected.surface_ids)
	assert_true(actual.surface_weights == expected.surface_weights, "surface weights")
	assert_eq(actual.water_bodies.size(), expected.water_bodies.size(), "water bodies")
	for i in mini(actual.water_bodies.size(), expected.water_bodies.size()):
		var got := actual.water_bodies[i]
		var want := expected.water_bodies[i]
		assert_eq([got.id, got.kind, got.depth], [want.id, want.kind, want.depth])
		assert_eq([got.level_m, got.speed], [want.level_m, want.speed], "exact numbers")
		assert_true(got.points == want.points, "river points are bit-exact")
		assert_true(got.half_widths == want.half_widths, "half-widths are bit-exact")
	assert_true(actual.pond_mask == expected.pond_mask, "pond mask")
	assert_eq(actual.water_flow_size, expected.water_flow_size)
	assert_true(actual.water_flow == expected.water_flow, "flow map")
	assert_eq(actual.crossings.size(), expected.crossings.size(), "crossings")
	for i in mini(actual.crossings.size(), expected.crossings.size()):
		assert_true(actual.crossings[i].same_as(expected.crossings[i]), "crossing %d exact" % i)


# --- round trips ------------------------------------------------------------------


func test_round_trip_through_a_file() -> void:
	var doc := Fixtures.full_doc()
	var path := DIR.path_join("round_trip.ttmap")
	assert_eq(MapDocumentIO.write(doc, path), OK)
	assert_false(FileAccess.file_exists(path + MapDocumentIO.TEMP_SUFFIX), "temp renamed away")
	var result := MapDocumentIO.read(path)
	assert_eq(result["warnings"], PackedStringArray(), "a clean document reads without warnings")
	assert_not_null(result["document"])
	if result["document"] != null:
		_assert_same_document(result["document"], doc)


func test_round_trip_in_memory() -> void:
	var doc := Fixtures.full_doc()
	var result := MapDocumentIO.parse(_entries(doc))
	assert_eq(result["warnings"], PackedStringArray())
	_assert_same_document(result["document"], doc)


func test_flat_document_round_trips_without_optional_entries() -> void:
	var doc := MapDocument.create_flat(Vector2i(30, 30), "sand_red", "v1", -5)
	var entries := _entries(doc)
	assert_false(entries.has("erase.png"))
	assert_false(entries.has("authoring/biomes.png"))
	for water_entry in ["splines.json", "ponds.png", "water_flow.png"]:
		assert_false(entries.has(water_entry), "no water, no " + water_entry)
	var result := MapDocumentIO.parse(entries)
	assert_eq(result["warnings"], PackedStringArray())
	_assert_same_document(result["document"], doc)


func test_write_replaces_an_existing_file() -> void:
	var path := DIR.path_join("replace.ttmap")
	var first := MapDocument.create_flat(Vector2i(20, 20), "", "first", 1)
	var second := MapDocument.create_flat(Vector2i(30, 30), "", "second", 2)
	assert_eq(MapDocumentIO.write(first, path), OK)
	assert_eq(MapDocumentIO.write(second, path), OK, "rename over an existing file works")
	var doc: MapDocument = MapDocumentIO.read(path)["document"]
	assert_eq(doc.palette_version, "second")
	assert_eq(doc.size_cells, Vector2i(30, 30))


## A save is reproducible: every entry carries MapDocumentIO.ENTRY_TIME, not the wall clock
## ZIPPacker stamps by default, so a re-save of an unchanged document is the same file however
## far apart the saves are (two seconds apart, a clock stamp changed the bytes and the file's
## hash). Every local header and central record holds the one stamp, dated 1980, which no clock
## gives today.
func test_every_entry_carries_the_pinned_time_not_the_clock() -> void:
	var path := DIR.path_join("stamped.ttmap")
	var doc := Fixtures.full_doc()
	assert_eq(MapDocumentIO.write(doc, path), OK)
	var bytes := FileAccess.get_file_as_bytes(path)
	var stamps := _entry_stamps(bytes)
	var reader := ZIPReader.new()
	assert_eq(reader.open(path), OK)
	var entry_count := reader.get_files().size()
	reader.close()
	assert_gt(entry_count, 5, "the full fixture writes many entries")
	assert_eq(stamps.size(), 2 * entry_count, "a local header and a central record per entry")
	for stamp: int in stamps:
		assert_eq(stamp, stamps[0], "one stamp on every record")
	assert_eq((stamps[0] >> 25) + 1980, 1980, "the DOS date's year is 1980")
	assert_eq(MapDocumentIO.write(doc, path + ".b"), OK)
	assert_eq(FileAccess.get_file_as_bytes(path + ".b"), bytes, "a re-save is the same file")


## The DOS date and time (date << 16 | time) of every local file header, then of every
## central-directory record, of the ZIP in `bytes`, walked by the sizes the records declare.
## MapDocumentIO's archives have no data descriptors and no archive comment.
func _entry_stamps(bytes: PackedByteArray) -> Array[int]:
	var stamps: Array[int] = []
	var at := 0
	while at + 30 <= bytes.size() and bytes.decode_u32(at) == 0x04034B50:
		stamps.append(bytes.decode_u16(at + 12) << 16 | bytes.decode_u16(at + 10))
		var name_and_extra := bytes.decode_u16(at + 26) + bytes.decode_u16(at + 28)
		at += 30 + name_and_extra + bytes.decode_u32(at + 18)
	var end := bytes.size() - 22
	at = bytes.decode_u32(end + 16)
	for i in bytes.decode_u16(end + 10):
		stamps.append(bytes.decode_u16(at + 14) << 16 | bytes.decode_u16(at + 12))
		var tail := (
			bytes.decode_u16(at + 28) + bytes.decode_u16(at + 30) + bytes.decode_u16(at + 32)
		)
		at += 46 + tail
	return stamps


## This is also how an older build treats the water entries (splines.json, ponds.png,
## water_flow.png): only KNOWN_ENTRIES are read, so a map with water loads without it.
func test_unknown_entries_in_a_real_archive_are_ignored() -> void:
	var path := DIR.path_join("unknown.ttmap")
	var extra := {
		"roads.json": "[]".to_utf8_buffer(),
		"future.png": Fixtures.mask_png(Vector2i(4, 4), Image.FORMAT_RGBA8),
	}
	_write_zip(path, Fixtures.minimal_entries(extra))
	var result := MapDocumentIO.read(path)
	assert_not_null(result["document"])
	assert_eq(result["warnings"], PackedStringArray())


# --- atomic write -----------------------------------------------------------------


## Failure before a byte is written: the temp path is blocked by a directory, so
## ZIPPacker.open fails. The old document must be untouched.
func test_failed_write_leaves_the_old_file_intact() -> void:
	var path := DIR.path_join("atomic_open.ttmap")
	var old := MapDocument.create_flat(Vector2i(20, 20), "", "old", 1)
	assert_eq(MapDocumentIO.write(old, path), OK)
	DirAccess.make_dir_recursive_absolute(path + MapDocumentIO.TEMP_SUFFIX)
	var err := MapDocumentIO.write(Fixtures.full_doc(), path)
	DirAccess.remove_absolute(path + MapDocumentIO.TEMP_SUFFIX)
	assert_ne(err, OK)
	assert_eq(MapDocumentIO.read(path)["document"].palette_version, "old")


## Failure after the whole new document was written, at the commit step: a held handle
## on the target makes the rename fail on Windows. The old document must be untouched
## and the temp file removed.
func test_failed_rename_leaves_the_old_file_intact() -> void:
	var path := DIR.path_join("atomic_rename.ttmap")
	var old := MapDocument.create_flat(Vector2i(20, 20), "", "old", 1)
	assert_eq(MapDocumentIO.write(old, path), OK)
	var held := FileAccess.open(path, FileAccess.READ)
	var err := MapDocumentIO.write(Fixtures.full_doc(), path)
	held.close()
	if OS.get_name() != "Windows":
		pass_test("an open handle only blocks a rename on Windows")
		return
	assert_ne(err, OK)
	assert_false(FileAccess.file_exists(path + MapDocumentIO.TEMP_SUFFIX), "temp removed")
	assert_eq(MapDocumentIO.read(path)["document"].palette_version, "old")


func test_write_refuses_a_document_the_reader_would_reject() -> void:
	var doc := MapDocument.create_flat(Vector2i(20, 20), "", "", 0)
	doc.heights[5] = NAN
	var path := DIR.path_join("refused.ttmap")
	assert_eq(MapDocumentIO.write(doc, path), ERR_INVALID_DATA)
	assert_engine_error(1, "one warning naming the problem")
	assert_false(FileAccess.file_exists(path))


func test_serialize_refusals() -> void:
	var inf_row := PackedFloat32Array([INF, 0, 0, 0, 0, 0, 1, 1, 1, 1])
	var zero_quat := PackedFloat32Array([0, 0, 0, 0, 0, 0, 0, 1, 1, 1])
	var cases := {
		"heights": func(d: MapDocument) -> void: d.heights = PackedFloat32Array([0.0]),
		"partial row": func(d: MapDocument) -> void: d.scatter = {"a/b": PackedFloat32Array([1])},
		"asset id": func(d: MapDocument) -> void: d.props = {"": PackedFloat32Array()},
		"erase": func(d: MapDocument) -> void: d.erase_mask = PackedByteArray([1]),
		"slots": func(d: MapDocument) -> void: d.biome_slots = PackedByteArray([1]),
		"size":
		func(d: MapDocument) -> void: d.size_cells = Vector2i(MapDocument.MAX_SIZE_CELLS + 1, 20),
		"inf row": func(d: MapDocument) -> void: d.scatter = {"a/b": inf_row},
		"zero quaternion": func(d: MapDocument) -> void: d.scatter = {"a/b": zero_quat},
		"long surface": func(d: MapDocument) -> void: d.base_surface = "x".repeat(200),
	}
	for label in cases:
		var doc := MapDocument.create_flat(Vector2i(20, 20), "", "", 0)
		cases[label].call(doc)
		var packed := MapDocumentIO.serialize(doc)
		assert_ne(packed["error"], "", "refused: " + label)
		assert_true(packed["entries"].is_empty(), "nothing to write: " + label)


# --- the archive guard ------------------------------------------------------------


## An archive whose central directory declares height.bin far over its cap must be
## rejected from the directory alone: ZIPReader.read_file sizes its buffer from that
## declaration (probed: a 432-byte archive claiming 400 MB allocated 400 MB).
func test_oversized_declared_entry_is_never_read() -> void:
	var path := DIR.path_join("bomb.ttmap")
	assert_eq(MapDocumentIO.write(MapDocument.create_flat(Vector2i(20, 20), "", "", 0), path), OK)
	var raw := FileAccess.get_file_as_bytes(path)
	var record := _find_last(raw, "height.bin".to_utf8_buffer()) - 46
	assert_eq(raw.decode_u32(record), 0x02014b50, "found the central directory record")
	raw.encode_u32(record + 24, 400000000)
	_write_bytes(path, raw)
	var result := MapDocumentIO.read(path)
	assert_null(result["document"])
	assert_true(Fixtures.has_warning(result, "over its cap"), str(result["warnings"]))


func test_zip64_archive_is_refused() -> void:
	var path := DIR.path_join("zip64.ttmap")
	_write_zip(path, Fixtures.minimal_entries())
	var raw := FileAccess.get_file_as_bytes(path)
	var eocd := raw.size() - 22
	var body := raw.slice(0, eocd)
	var record := PackedByteArray()
	record.resize(56)
	record.encode_u32(0, 0x06064b50)
	var locator := PackedByteArray()
	locator.resize(20)
	locator.encode_u32(0, 0x07064b50)
	locator.encode_u64(8, body.size())
	_write_bytes(path, body + record + locator + raw.slice(eocd))
	var result := MapDocumentIO.read(path)
	assert_null(result["document"])
	assert_true(Fixtures.has_warning(result, "Zip64"), str(result["warnings"]))


func test_unreadable_archives() -> void:
	var garbage := DIR.path_join("garbage.ttmap")
	_write_bytes(garbage, "definitely not a zip archive".to_utf8_buffer())
	var not_zip := MapDocumentIO.read(garbage)
	assert_null(not_zip["document"])
	assert_true(Fixtures.has_warning(not_zip, "not a ZIP"))
	var missing := MapDocumentIO.read(DIR.path_join("nope.ttmap"))
	assert_null(missing["document"])
	assert_true(Fixtures.has_warning(missing, "no map document"))


func test_central_directory_parser_rejects_truncation() -> void:
	assert_null(ZipEntrySizes.parse_central_directory(PackedByteArray([0x50, 0x4b]), 1))
	assert_eq(ZipEntrySizes.parse_central_directory(PackedByteArray(), 0), {})


# --- libraries (S4, docs/systems/library.md) -----------------------------------------


func _manifest_of(doc: MapDocument) -> Dictionary:
	var bytes: PackedByteArray = _entries(doc)[MapDocumentIO.MANIFEST_ENTRY]
	return JSON.parse_string(bytes.get_string_from_utf8())


func test_a_core_only_map_is_format_4_and_names_core() -> void:
	assert_eq(MapDocument.FORMAT, 4)
	assert_eq(MapDocument.FORMAT_LIBRARIES, 5)
	# The game serves the shipped core (res://libraries/core), whose version a map records.
	PaletteLibrary.clear_cache()
	LibraryRegistry.clear()
	FoliageLibrary.apply()
	var manifest := _manifest_of(Fixtures.full_doc())
	assert_eq(int(manifest["format"]), 4, "binary rows: a build before format 4 refuses it")
	assert_eq(manifest["libraries"].size(), 1)
	assert_eq(manifest["libraries"][0]["id"], "core")
	assert_eq(manifest["libraries"][0]["version"], LibraryRegistry.record_of("core")["version"])
	assert_ne(manifest["libraries"][0]["version"], "")
	assert_ne(manifest["libraries"][0]["hash"], "")


func test_a_map_with_nothing_in_it_names_no_library() -> void:
	var doc := MapDocument.create_flat(Vector2i(30, 30), "", "v1", 1)
	var manifest := _manifest_of(doc)
	assert_eq(int(manifest["format"]), 4)
	assert_false(manifest.has("libraries"))


func test_a_map_using_another_library_is_written_as_format_5() -> void:
	var doc := Fixtures.full_doc()
	var rows := PackedFloat32Array([0, 0, 0, 0, 0, 0, 1, 1, 1, 1])
	doc.scatter["alienworld__crystal_basin_summer_s1/Crystal_Spire_v0"] = rows
	doc.libraries = [{"id": "alienworld", "version": "0.3.1", "hash": "ab12cd34"}]
	var manifest := _manifest_of(doc)
	assert_eq(int(manifest["format"]), 5, "an older build refuses it instead of dropping plants")
	var ids: Array = manifest["libraries"].map(func(item: Dictionary) -> String: return item["id"])
	assert_eq(ids, ["alienworld", "core"], "sorted, every library the map uses")
	assert_eq(manifest["libraries"][0]["version"], "0.3.1", "what the file claimed is kept")


func test_the_libraries_record_round_trips_and_a_format_5_document_reads() -> void:
	var doc := Fixtures.full_doc()
	doc.biome_ids = PackedStringArray(["alienworld__crystal_basin_summer_s1"])
	doc.biome_slots.fill(1)  # one biome now: every painted slot names it
	doc.libraries = [{"id": "alienworld", "version": "0.3.1", "hash": "ab12cd34"}]
	var path := DIR.path_join("libraries.ttmap")
	assert_eq(MapDocumentIO.write(doc, path), OK)
	var result := MapDocumentIO.read(path)
	assert_eq(result["warnings"], PackedStringArray())
	var read: MapDocument = result["document"]
	var by_id := {}
	for item in read.libraries:
		by_id[item["id"]] = item
	assert_eq(by_id["alienworld"], {"id": "alienworld", "version": "0.3.1", "hash": "ab12cd34"})
	assert_true(by_id.has("core"))
	assert_eq(MapDocumentIO.peek_libraries(path).size(), 2, "the manifest alone can be read")
	assert_eq(MapDocumentIO.peek_libraries(DIR.path_join("nope.ttmap")), [])


func test_a_map_without_a_libraries_record_reads_as_core_only() -> void:
	var result := MapDocumentIO.parse(Fixtures.minimal_entries())
	assert_eq(result["warnings"], PackedStringArray())
	assert_eq(result["document"].libraries, [])
	assert_eq(MapLibraries.check(result["document"].libraries)["ok"], true)


func test_malformed_libraries_entries_are_skipped_with_warnings() -> void:
	var libraries := [
		{"id": "good", "version": "1.0.0", "hash": "abcd"},
		{"id": "Bad Id", "version": "1.0.0", "hash": ""},
		{"id": "alienworld__x", "version": "1.0.0", "hash": ""},
		{"version": "1.0.0"},
		"core",
		{"id": "longhash", "version": "1.0.0", "hash": "a".repeat(65)},
		{"id": "longversion", "version": "1".repeat(200), "hash": ""},
	]
	var entries := Fixtures.minimal_entries(
		{"manifest.json": Fixtures.manifest({"format": 5, "libraries": libraries})}
	)
	var result := MapDocumentIO.parse(entries)
	assert_eq(result["document"].libraries.size(), 1)
	assert_eq(result["document"].libraries[0]["id"], "good")
	assert_eq((result["warnings"] as PackedStringArray).size(), 6)
	var not_a_list := MapDocumentIO.parse(
		Fixtures.minimal_entries({"manifest.json": Fixtures.manifest({"libraries": "core"})})
	)
	assert_true(Fixtures.has_warning(not_a_list, "libraries is not a list"))
	assert_not_null(not_a_list["document"], "a bad libraries entry never loses the map")


func test_at_most_sixteen_libraries_are_read() -> void:
	var libraries: Array = []
	for i in 20:
		libraries.append({"id": "lib%02d" % i, "version": "1.0.0", "hash": ""})
	var entries := Fixtures.minimal_entries(
		{"manifest.json": Fixtures.manifest({"format": 5, "libraries": libraries})}
	)
	var result := MapDocumentIO.parse(entries)
	assert_eq(result["document"].libraries.size(), MapDocument.MAX_LIBRARIES)
	assert_true(Fixtures.has_warning(result, "more than"))
