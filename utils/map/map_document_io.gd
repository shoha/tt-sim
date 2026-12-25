class_name MapDocumentIO
extends RefCounted

## Reads and writes `map.ttmap`, the ZIP document holding everything authored in tt-sim
## for one level (MapDocument is the in-memory form and documents the geometry). The
## format is tt-sim-internal, not a producer contract; it is summarized in
## docs/ARCHITECTURE.md "Map document (map.ttmap)".
##
## Format 4 entries:
##   manifest.json          {"format": 4 (5 with a non-core library), "palette_version",
##                          "map_seed", "size_cells": [w, h], "cell_size_m",
##                          "sample_spacing_m", "tier_height_m", "base_surface",
##                          "has_base_map", "libraries": [{id, version, hash}]
##                          (optional, MapLibraries)}                              required
##   height.bin             float32 little-endian heights on the sample grid        required
##   scatter.bin            per asset id the rows [lx, ly, lz, qx, qy, qz, qw, sx, sy, sz] on
##                          the ROW_STEP grid, column-wise binary (MapRowsCodec)
##   props.bin              same form, hand-placed assets
##   erase.png              8-bit grayscale on the sample grid, > 127 = erased
##   authoring/biomes.png   R = biome slot (0 none, else index + 1), G = density
##   authoring/biomes.json  {"biomes": [palette biome id, ...]}; required with biomes.png
##   surfaces.json          {"surfaces": [palette surface name, ...]}, at most 64
##   surfaces_index.png     RGBA8 on the sample grid: four indices into surfaces.json
##   surfaces_weight.png    RGBA8 on the sample grid: their four weights, high to low, 0 =
##                          unused (MapDocument's header has the canonical form)
##   splines.json           water bodies and flow map metadata         (MapWaterIO)
##   ponds.png              8-bit pond ids on the sample grid           (MapWaterIO)
##   water_flow.png         the baked flow map, RG8 as RGB              (MapWaterIO)
##   crossings.json         plank bridges and stepping stones           (MapCrossingIO)
##   walls.json             stone walls and fences                      (MapWallIO)
##   structures.json        buildings: recipe, footprint, seed, params  (MapStructureIO)
##   settlements.json       dressed streets: kit, seed, overrides       (MapSettlementIO)
##   rooms.json             the enclosed floor: base, rooms, corridors  (MapRoomIO)
##   lights.json            the light sources the author placed         (MapLightIO)
##   fire.png               8-bit grayscale fire intensity on the sample grid, 0 = no fire;
##                          never written all zero, and an all-zero one reads as none
##   mass_anchors.bin       grass-mass anchors, (dx, dz) per scatter row   (MapAnchorsIO)
##   terrain/prims.bin      the terrain primitive list, format 6 only      (MapTerrainIO)
##   terrain/derived.bin    the derived record (digests), beside it only   (TerraCache)
## Unknown entries are ignored (_known_entries and _extract_entries only look at
## KNOWN_ENTRIES), so the surfaces, water, crossings, fire and anchors entries needed no
## format bump: an older build reads a document with water as if it had none, and one with
## crossings, fire or anchors as if it had none. Format 2 replaced format 1's surfaces.png
## (slots 0-3 in R, G, B, A) and surfaces_b.png (slots 4-7, at most 8 surfaces) with the
## entry pair, so it is a bump: a format 1 build refuses a format 2 document rather than
## read it as unpainted and lose the paint on its next save. MapSurfacesIO reads and writes the
## surface entries.
##
## Format 4 stores the rows in binary instead of JSON
## (`scatter.json`, `props.json` and `mass_anchors.json` of formats 1 to 3), 3.4 times smaller
## at 320 ft; MapRowsCodec holds the layout and the quantization. It is a hard bump: this build
## reads 4 and 5 only, and refuses a document of an older format with a warning that names the
## format and the remedy (read() returns a null document), while a build older than this one
## refuses 4 and 5 the same way. No migration: the suite has no users to carry old maps (rule
## "Nothing is off limits").
##
## Format 6 is written only by a document with a terrain section
## (MapDocument.terra, `terrain/prims.bin`, MapTerrainIO), and is read only in format 6: a build
## that knows no terrain refuses it rather than dropping the section on its next save, as for
## format 2. A document without a section writes 4 or 5 with its entries unchanged.
##
## Documents arrive from a host peer, so everything read is untrusted input, validated in
## the style of PaletteLibrary.validate_palette(): caps are checked before anything is
## allocated, NaN and Inf are rejected, a malformed row or optional entry is skipped with
## a warning, and nothing here raises. A document too broken to use (no manifest, bad
## geometry, missing or inconsistent heights) comes back as null with its warnings.
## JSON is parsed with JSON, PNGs with Image, heights by reinterpreting bytes; nothing
## goes through bytes_to_var.
##
## ZIPReader.read_file() sizes its buffer from the size the archive declares, so read()
## first reads every declared size from the ZIP central directory (ZipEntrySizes, which
## documents the probe) and only calls read_file on an entry within its cap and the total.
##
## write() is atomic: the new document is packed into `<path>.tmp` in the same directory
## and renamed over the target, so a failure at any step leaves the previous file as it
## was. Probed on Windows (4.7.1): DirAccess.rename_absolute over an existing file
## replaces it, so no remove-first window is needed; while another handle holds the target
## open, the rename fails with ERR_FAILED and both files are left untouched.
##
## write() is reproducible: the same document packs to the same bytes. ZIPPacker stamps each
## entry with the wall clock unless given a time (a DOS time, two-second steps), so two saves of
## one document either side of a step would differ in those bytes alone, which would change the
## file's MapFileHash (a client re-downloads an unchanged map) and now and then fail a
## byte-for-byte re-save test. Every entry carries ENTRY_TIME instead.
##
## Writing is two halves (MapDocumentSnapshot): a capture on the main thread (copy-on-write
## copies of the packed data, the manifest and the object lists' entries) and an encode that
## runs anywhere, so the authoring saves serialize, deflate and write on a worker
## (MapDocumentWriter) and the frame pays only the capture.

const MANIFEST_ENTRY := "manifest.json"
const HEIGHT_ENTRY := "height.bin"
const SCATTER_ENTRY := "scatter.bin"
const PROPS_ENTRY := "props.bin"
const ERASE_ENTRY := "erase.png"
const BIOMES_PNG_ENTRY := "authoring/biomes.png"
const BIOMES_JSON_ENTRY := "authoring/biomes.json"
const SURFACES_JSON_ENTRY := "surfaces.json"
const SURFACES_INDEX_ENTRY := "surfaces_index.png"
const SURFACES_WEIGHT_ENTRY := "surfaces_weight.png"
const FIRE_ENTRY := "fire.png"
## The terrain section (format 6), read and written by MapTerrainIO through terrain_io().
const TERRAIN_ENTRY := "terrain/prims.bin"
## The derived record beside it (TerraCache, through MapTerrainIO): digests only, format 6 only.
const TERRAIN_DERIVED_ENTRY := "terrain/derived.bin"
## The enclosed floor (MapRoomIO.ENTRY, through rooms_io()).
const ROOMS_ENTRY := "rooms.json"
## The light sources (MapLightIO.ENTRY, through lights_io()).
const LIGHTS_ENTRY := "lights.json"
## Cave mouths & overhang collars (MapCaveIO.ENTRY, through caves_io()).
const CAVES_ENTRY := "caves.json"
## Enterable multi-story buildings (BuildingCatalog.ENTRY, through buildings_io()).
const BUILDINGS_ENTRY := "buildings.json"
## Every entry this format reads, in the order they are written and read.
const KNOWN_ENTRIES: Array[String] = [
	MANIFEST_ENTRY,
	HEIGHT_ENTRY,
	SCATTER_ENTRY,
	PROPS_ENTRY,
	ERASE_ENTRY,
	BIOMES_JSON_ENTRY,
	BIOMES_PNG_ENTRY,
	SURFACES_JSON_ENTRY,
	SURFACES_INDEX_ENTRY,
	SURFACES_WEIGHT_ENTRY,
	MapWaterIO.SPLINES_ENTRY,
	MapWaterIO.PONDS_ENTRY,
	MapWaterIO.FLOW_ENTRY,
	MapCrossingIO.ENTRY,
	MapWallIO.ENTRY,
	MapStructureIO.ENTRY,
	MapSettlementIO.ENTRY,
	ROOMS_ENTRY,
	LIGHTS_ENTRY,
	CAVES_ENTRY,
	BUILDINGS_ENTRY,
	FIRE_ENTRY,
	MapAnchorsIO.ENTRY,
	TERRAIN_ENTRY,
	TERRAIN_DERIVED_ENTRY,
]
const TEMP_SUFFIX := ".tmp"
## The modification time stamped on every entry (Unix seconds; 0 would mean "now" to
## ZIPPacker): 1980-01-02 00:00 UTC, which ZIPPacker turns into a local DOS date that stays in
## 1980, the format's first year, in every time zone. ENTRY_PERMISSIONS is ZIPPacker's default.
const ENTRY_TIME := 315619200
const ENTRY_PERMISSIONS := 0x1A4
## rename_over(): tries and the wait between them (at most about 0.1 s for a held target).
const RENAME_TRIES := 20
const RENAME_RETRY_MS := 5

## Uncompressed bytes per entry, scaled safely for 512 m maps (up to 2,049 x 2,049 samples and
## 4,000,000 rows) while strictly guarding untrusted archives against ZIP bombs.
const ENTRY_CAPS := {
	MANIFEST_ENTRY: 64 * 1024,
	HEIGHT_ENTRY: MapDocument.MAX_SAMPLES_PER_AXIS * MapDocument.MAX_SAMPLES_PER_AXIS * 4,
	SCATTER_ENTRY: 128 * 1024 * 1024,
	PROPS_ENTRY: 16 * 1024 * 1024,
	ERASE_ENTRY: 8 * 1024 * 1024,
	BIOMES_PNG_ENTRY: 16 * 1024 * 1024,
	BIOMES_JSON_ENTRY: 64 * 1024,
	SURFACES_JSON_ENTRY: 64 * 1024,
	SURFACES_INDEX_ENTRY: 24 * 1024 * 1024,
	SURFACES_WEIGHT_ENTRY: 24 * 1024 * 1024,
	MapWaterIO.SPLINES_ENTRY: 4 * 1024 * 1024,
	MapWaterIO.PONDS_ENTRY: 8 * 1024 * 1024,
	MapWaterIO.FLOW_ENTRY: 8 * 1024 * 1024,
	MapCrossingIO.ENTRY: 256 * 1024,
	MapWallIO.ENTRY: 1024 * 1024,
	MapStructureIO.ENTRY: 2 * 1024 * 1024,
	MapSettlementIO.ENTRY: 1024 * 1024,
	ROOMS_ENTRY: 1024 * 1024,
	LIGHTS_ENTRY: 256 * 1024,
	CAVES_ENTRY: 256 * 1024,
	BUILDINGS_ENTRY: 512 * 1024,
	FIRE_ENTRY: 8 * 1024 * 1024,
	MapAnchorsIO.ENTRY: 32 * 1024 * 1024,
	TERRAIN_ENTRY: MapDocument.MAX_TERRA_SECTION_BYTES,
	TERRAIN_DERIVED_ENTRY: MapDocument.MAX_TERRA_DERIVED_BYTES,
}
const MAX_TOTAL_BYTES := 256 * 1024 * 1024
## The archive file itself, checked before it is opened.
const MAX_ARCHIVE_BYTES := 128 * 1024 * 1024
const MAX_ARCHIVE_ENTRIES := 1024
const MAX_CENTRAL_DIRECTORY_BYTES := 1024 * 1024
const MAX_ROWS_PER_ASSET := 1000000
const MAX_TOTAL_ROWS := 4000000
const MAX_ASSETS := 8192
const MAX_ID_LENGTH := 200
const MAX_TEXT_LENGTH := 128
## Entries omitted in a recipe-first format 7 network archive (regenerated by peers).
const RECIPE_OMITTED_ENTRIES: Array[String] = [
	HEIGHT_ENTRY,
	SCATTER_ENTRY,
	MapAnchorsIO.ENTRY,
	MapWaterIO.FLOW_ENTRY,
	TERRAIN_DERIVED_ENTRY,
]
## Row components beyond this are corrupt (and 1e300 would become Inf as float32).
const MAX_ROW_COMPONENT := 100000.0
## Integers survive a JSON double exactly up to 2^53.
const MAX_SEED := 9007199254740992
## At most this many warnings are kept; the rest are counted in one closing line.
const MAX_WARNINGS := 50
## Row components per meter-or-unit the rows are snapped to: 1024 steps, so a snapped value is
## an exact float32 multiple of ROW_STEP and MapRowsCodec's integer codes are exact. 0.98 mm in
## position, about 0.1 degree in a rotation, 0.1 % in a scale: not visible at tabletop zoom
## (a 1 um grid costs 3.4 times the bytes). The
## native scatter generator snaps with the same step (`row_step` in ScatterNative.consts), so a
## regenerated cell and the same cell read back are bit-equal.
const ROW_UNIT := 1024
## The step the rows are snapped to (snap_rows).
const ROW_STEP := 1.0 / 1024.0

const _PNG_SIGNATURE := [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

## Monotonic counter for unique temporary ZIP packing paths (parallel-safe).
static var _pack_seq: int = 0
static var _pack_mutex := Mutex.new()


## Bounded warning collector: keeps the first MAX_WARNINGS and counts the rest, so a
## document with a million bad rows cannot build a million strings.
class _WarningLog:
	var items: PackedStringArray = PackedStringArray()
	var dropped: int = 0

	func add(message: String) -> void:
		if items.size() < MAX_WARNINGS:
			items.append(message)
		else:
			dropped += 1

	func result() -> PackedStringArray:
		var out := items.duplicate()
		if dropped > 0:
			out.append("%d more problems not listed" % dropped)
		return out


## Writes `doc` to `path` atomically (see the header), on the calling thread. Returns OK, or
## the error of the step that failed; a document that violates the reader's caps is refused
## with ERR_INVALID_DATA and a warning naming the problem, so nothing is ever written that
## read() would reject or trim. The authoring saves write off the main thread instead
## (MapDocumentSnapshot.capture, then write_snapshot on a MapDocumentWriter task).
static func write(doc: MapDocument, path: String) -> Error:
	var snapshot := MapDocumentSnapshot.capture(doc)
	var err := write_snapshot(snapshot, path)
	if err == ERR_INVALID_DATA:
		push_warning("MapDocumentIO: not writing %s: %s" % [path, snapshot.error])
	if err == OK:
		MapFileHash.invalidate(path)
	return err


## Encodes `snapshot` and writes it to `path` atomically: packed into `<path>.tmp` in the same
## folder, then renamed over the target (see the header). Any thread: touches only the snapshot
## and the files, so the caller calls MapFileHash.invalidate(path) after an OK on the main
## thread. ERR_INVALID_DATA leaves the rule broken in `snapshot.error`; nothing is written.
static func write_snapshot(snapshot: MapDocumentSnapshot, path: String) -> Error:
	var packed := snapshot.encode()
	if packed["error"] != "":
		return ERR_INVALID_DATA
	var temp_path := path + TEMP_SUFFIX
	var err := _write_zip(temp_path, packed["entries"])
	if err == OK:
		err = rename_over(temp_path, path)
	if err != OK and FileAccess.file_exists(temp_path):
		DirAccess.remove_absolute(temp_path)
	return err


## Renames `temp` over `path`, trying again RENAME_TRIES times RENAME_RETRY_MS apart while it
## fails: on Windows the rename fails while any handle holds the target open (see the header),
## and a reader is usually brief (the main thread hashing the file, a peer's download, a test
## reading it back), so a worker's save waits it out instead of failing (without the retries, a
## quit-during-write test that read the file while the worker renamed lost one save in three).
## Either way the target stays a whole document. Any thread.
static func rename_over(temp: String, path: String) -> Error:
	var err := DirAccess.rename_absolute(temp, path)
	var tries := 1
	while err != OK and tries < RENAME_TRIES and FileAccess.file_exists(temp):
		OS.delay_msec(RENAME_RETRY_MS)
		err = DirAccess.rename_absolute(temp, path)
		tries += 1
	return err


## Reads and validates the document at `path`. Returns {"document": MapDocument or null,
## "warnings": PackedStringArray}; never raises and never prints (the caller decides how
## to surface warnings).
static func read(path: String) -> Dictionary:
	var warn_log := _WarningLog.new()
	var entries: Variant = _extract_entries(path, warn_log)
	var doc: MapDocument = null
	if entries is Dictionary:
		doc = _parse_document(entries, warn_log)
	return {"document": doc, "warnings": warn_log.result()}


## The libraries the document at `path` names in its manifest ({id, version, hash} each, [] for
## none, for a map saved before libraries and for any file that cannot be read), without reading
## the rest of the archive: the open flow checks them before it builds anything.
static func peek_libraries(path: String) -> Array[Dictionary]:
	var warn_log := _WarningLog.new()
	var sizes: Variant = _entry_sizes(path, warn_log) if FileAccess.file_exists(path) else null
	if not sizes is Dictionary or not (sizes as Dictionary).has(MANIFEST_ENTRY):
		return []
	if int(sizes[MANIFEST_ENTRY]) > ENTRY_CAPS[MANIFEST_ENTRY]:
		return []
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		return []
	var bytes := PackedByteArray()
	if reader.file_exists(MANIFEST_ENTRY):
		bytes = reader.read_file(MANIFEST_ENTRY)
	reader.close()
	var data: Variant = _json(bytes, MANIFEST_ENTRY, warn_log)
	return _parse_libraries(data.get("libraries"), warn_log) if data is Dictionary else []


## Validates already-extracted entries (entry name -> PackedByteArray), with the same
## caps read() applies. Pure: the testable core of read().
static func parse(entries: Dictionary) -> Dictionary:
	var warn_log := _WarningLog.new()
	var doc := _parse_document(entries, warn_log)
	return {"document": doc, "warnings": warn_log.result()}


## The entries write() would store: {"entries": Dictionary[String, PackedByteArray],
## "error": String}. Pure. `error` is non-empty (and `entries` empty) when the document
## breaks a rule the reader enforces. Main thread (the capture half reads the library
## registry); MapDocumentSnapshot splits it for a worker.
static func serialize(doc: MapDocument) -> Dictionary:
	return MapDocumentSnapshot.capture(doc).encode()


# --- writing --------------------------------------------------------------------------


static func _write_zip(path: String, entries: Dictionary) -> Error:
	var packer := ZIPPacker.new()
	var err := packer.open(path)
	if err != OK:
		return err
	for entry_name in KNOWN_ENTRIES:
		if not entries.has(entry_name):
			continue
		err = packer.start_file(entry_name, ENTRY_PERMISSIONS, ENTRY_TIME)
		if err == OK:
			err = packer.write_file(entries[entry_name])
		if err == OK:
			err = packer.close_file()
		if err != OK:
			packer.close()
			return err
	return packer.close()


## True when `doc` uses any content library other than `core` (so multiplayer partial library
## transfer via LibraryTransfer.plan() needs scatter/asset lists preserved). Pure.
static func _has_non_core_library(doc: MapDocument) -> bool:
	for id: String in MapLibraries.used_ids(doc):
		if id != LibraryContracts.CORE_ID:
			return true
	for item: Dictionary in doc.libraries:
		var lib_id := String(item.get("id", ""))
		if lib_id != "" and lib_id != LibraryContracts.CORE_ID:
			return true
	return false


static func _manifest_has_non_core_library(manifest: Dictionary) -> bool:
	var libs: Variant = manifest.get("libraries", [])
	if libs is Array:
		for item: Variant in libs as Array:
			if item is Dictionary:
				var lib_id := String((item as Dictionary).get("id", ""))
				if lib_id != "" and lib_id != LibraryContracts.CORE_ID:
					return true
	return false


## True when `doc` can be exported as a recipe-first format 7 archive omitting regenerable terrain
## caches (`height.bin`, `water_flow.png`, `terrain/derived.bin`): requires an authoritative
## TerraDoc (`doc.terra`), no GLB base map, no refused newer terrain section, and core-only
## libraries (maps using non-core collections keep their full archive so LibraryTransfer.plan()
## can resolve every required collection asset). Pure.
static func can_export_recipe(doc: MapDocument) -> bool:
	if doc == null or doc.terra == null or not doc.terra_kept.is_empty() or doc.has_base_map:
		return false
	if _has_non_core_library(doc):
		return false
	return true


## True when a recipe-first format 7 export of `doc` may also omit `scatter.bin` and
## `mass_anchors.bin`: scatter must either be empty or verified reproducible from authoritative
## biome masks (core-only, `scatter_reproducible` true, no fire damage, matching palette version).
static func can_omit_scatter(doc: MapDocument) -> bool:
	if not can_export_recipe(doc):
		return false
	if doc.scatter.is_empty():
		return true
	if doc.biome_ids.is_empty() or doc.biome_slots.is_empty():
		return false
	if not doc.scatter_reproducible or has_fire(doc.fire_mask):
		return false
	var current_pv := PaletteLibrary.palette_version()
	if current_pv != "" and doc.palette_version != "" and doc.palette_version != current_pv:
		return false
	return true


## Writes `doc` as a recipe-first format 7 archive (omitting derived caches) to `path` atomically.
static func write_recipe(doc: MapDocument, path: String, source_hash: String = "") -> Error:
	var snapshot := MapDocumentSnapshot.capture_recipe(doc, source_hash)
	var err := write_snapshot(snapshot, path)
	if err == ERR_INVALID_DATA:
		push_warning("MapDocumentIO: not writing recipe %s: %s" % [path, snapshot.error])
	if err == OK:
		MapFileHash.invalidate(path)
	return err


## Serializes `doc` as a recipe-first format 7 entry dictionary: {"entries", "error"}.
static func serialize_recipe(doc: MapDocument, source_hash: String = "") -> Dictionary:
	return MapDocumentSnapshot.capture_recipe(doc, source_hash).encode()


## Packs already-encoded `entries` into deterministic ZIP archive bytes using ENTRY_TIME.
static func pack_entries_to_bytes(entries: Dictionary) -> PackedByteArray:
	_pack_mutex.lock()
	_pack_seq += 1
	var seq := _pack_seq
	_pack_mutex.unlock()
	var temp_path := "user://_ttmap_pack_%d_%d.zip" % [OS.get_process_id(), seq]
	var err := _write_zip(temp_path, entries)
	var out := PackedByteArray()
	if err == OK:
		out = FileAccess.get_file_as_bytes(temp_path)
	if FileAccess.file_exists(temp_path):
		DirAccess.remove_absolute(temp_path)
	return out


## Fast zero-decode recipe-first format 7 repacker for P2P streaming: reads an existing `.ttmap`
## archive on disk, checks if it holds an authoritative `terrain/prims.bin` (format >= 6, not a
## dressed GLB, and with biome masks whenever `scatter.bin` is present), strips derived caches
## (`height.bin`, `scatter.bin`, `mass_anchors.bin`, `water_flow.png`, `terrain/derived.bin`),
## strips `"flow"` metadata from `splines.json`, embeds `"source_hash"` (disk SHA-256) in
## `manifest.json` (`format = 7`, `recipe_only = true`), and returns deterministic ZIP bytes.
## Returns empty PackedByteArray when the file is not recipe-eligible or unreadable.
static func export_recipe_bytes_from_file(path: String) -> PackedByteArray:
	if not FileAccess.file_exists(path):
		return PackedByteArray()
	var warn_log := _WarningLog.new()
	var sizes: Variant = _entry_sizes(path, warn_log)
	if not sizes is Dictionary:
		return PackedByteArray()
	var size_map: Dictionary = sizes
	if not size_map.has(MANIFEST_ENTRY) or not size_map.has(TERRAIN_ENTRY):
		return PackedByteArray()
	if int(size_map[MANIFEST_ENTRY]) > ENTRY_CAPS[MANIFEST_ENTRY]:
		return PackedByteArray()
	var has_scatter := size_map.has(SCATTER_ENTRY)
	var has_biomes := size_map.has(BIOMES_JSON_ENTRY) and size_map.has(BIOMES_PNG_ENTRY)
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		return PackedByteArray()
	var raw_manifest := reader.read_file(MANIFEST_ENTRY)
	var manifest_val: Variant = _json(raw_manifest, MANIFEST_ENTRY, warn_log)
	if not manifest_val is Dictionary:
		reader.close()
		return PackedByteArray()
	var manifest: Dictionary = manifest_val
	var fmt: Variant = _integer(
		manifest.get("format"), MapDocument.FORMAT_TERRAIN, MapDocument.MAX_FORMAT
	)
	if fmt == null or bool(manifest.get("has_base_map", false)):
		reader.close()
		return PackedByteArray()
	if _manifest_has_non_core_library(manifest):
		reader.close()
		return PackedByteArray()
	if bool(manifest.get("recipe_only", false)):
		reader.close()
		return FileAccess.get_file_as_bytes(path)
	var scatter_empty := not has_scatter or int(size_map[SCATTER_ENTRY]) <= 9
	var current_pv := PaletteLibrary.palette_version()
	var saved_pv := String(manifest.get("palette_version", ""))
	var palette_ok := current_pv == "" or saved_pv == "" or saved_pv == current_pv
	var omit_scatter := (
		scatter_empty
		or (
			bool(manifest.get("scatter_reproducible", false))
			and has_biomes
			and not size_map.has(FIRE_ENTRY)
			and palette_ok
		)
	)
	var out_entries: Dictionary = {}
	var total := 0
	for entry_name: String in KNOWN_ENTRIES:
		if entry_name == MANIFEST_ENTRY:
			continue
		if (
			entry_name == HEIGHT_ENTRY
			or entry_name == MapWaterIO.FLOW_ENTRY
			or entry_name == TERRAIN_DERIVED_ENTRY
		):
			continue
		if omit_scatter and (entry_name == SCATTER_ENTRY or entry_name == MapAnchorsIO.ENTRY):
			continue
		if not size_map.has(entry_name):
			continue
		var declared: int = size_map[entry_name]
		if not _size_allowed(entry_name, declared, total, warn_log):
			reader.close()
			return PackedByteArray()
		if not reader.file_exists(entry_name):
			continue
		total += declared
		var blob := reader.read_file(entry_name)
		if entry_name == MapWaterIO.SPLINES_ENTRY:
			blob = _strip_flow_from_splines(blob)
		out_entries[entry_name] = blob
	reader.close()
	if not out_entries.has(TERRAIN_ENTRY):
		return PackedByteArray()
	# Validate terrain/prims.bin BEFORE omitting height.bin so damaged or newer-version terrain
	# archives keep their fallback height.bin intact on the wire.
	var decoded_terra: Dictionary = terrain_io().decode(out_entries[TERRAIN_ENTRY])
	if decoded_terra.get("terra") == null:
		return PackedByteArray()
	var disk_hash := MapFileHash.hash_file_cached(path)
	var next_manifest := manifest.duplicate(true)
	next_manifest["format"] = MapDocument.FORMAT_RECIPE
	next_manifest["recipe_only"] = true
	if MapFileHash.is_valid_hash(disk_hash):
		next_manifest["source_hash"] = disk_hash
	out_entries[MANIFEST_ENTRY] = (
		JSON.stringify(next_manifest, "\t", false, true).to_utf8_buffer()
	)
	return pack_entries_to_bytes(out_entries)


## Strips the derived `"flow"` metadata key from `splines.json` bytes without touching MapWaterIO.
static func _strip_flow_from_splines(raw: PackedByteArray) -> PackedByteArray:
	var parsed: Variant = JSON.parse_string(raw.get_string_from_utf8())
	if not parsed is Dictionary or not (parsed as Dictionary).has("flow"):
		return raw
	var clean := (parsed as Dictionary).duplicate(true)
	clean.erase("flow")
	return JSON.stringify(clean, "", false, true).to_utf8_buffer()


## Reads only `manifest.json` from `path` and returns its validated `"source_hash"` when the file
## is a recipe-first format 7 archive, else "". Used by AssetCacheManager so a streamed lean v7
## archive matches the host's announced full-file map_hashes["ttmap"].
static func peek_source_hash(path: String) -> String:
	var warn_log := _WarningLog.new()
	var sizes: Variant = _entry_sizes(path, warn_log) if FileAccess.file_exists(path) else null
	if not sizes is Dictionary or not (sizes as Dictionary).has(MANIFEST_ENTRY):
		return ""
	if int(sizes[MANIFEST_ENTRY]) > ENTRY_CAPS[MANIFEST_ENTRY]:
		return ""
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		return ""
	var bytes := PackedByteArray()
	if reader.file_exists(MANIFEST_ENTRY):
		bytes = reader.read_file(MANIFEST_ENTRY)
	reader.close()
	var data: Variant = _json(bytes, MANIFEST_ENTRY, warn_log)
	if not data is Dictionary:
		return ""
	if not bool((data as Dictionary).get("recipe_only", false)):
		return ""
	var sh: Variant = (data as Dictionary).get("source_hash", "")
	return String(sh) if MapFileHash.is_valid_hash(sh) else ""


## The manifest. `libraries` is recomputed from the document's ids (MapLibraries.record_for, the
## versions as the registry serves them now). Writes format 4/5/6 for maps within v6 limits, or
## format 7 (FORMAT_RECIPE) for recipe-only exports and maps exceeding legacy v6 dimensions.
static func _manifest(
	doc: MapDocument, recipe_only: bool = false, source_hash: String = ""
) -> Dictionary:
	var libraries := MapLibraries.record_for(doc)
	var format := MapLibraries.format_for(libraries)
	if doc.terra != null or not doc.terra_kept.is_empty():
		format = MapDocument.FORMAT_TERRAIN
	var total_rows := MapDocument.row_count(doc.props) + MapDocument.row_count(doc.scatter)
	var exceeds_v6 := (
		doc.size_cells.x > MapDocument.LEGACY_MAX_SIZE_CELLS
		or doc.size_cells.y > MapDocument.LEGACY_MAX_SIZE_CELLS
		or doc.samples_x() > MapDocument.LEGACY_MAX_SAMPLES_PER_AXIS
		or doc.samples_z() > MapDocument.LEGACY_MAX_SAMPLES_PER_AXIS
		or total_rows > MapDocument.LEGACY_MAX_TOTAL_ROWS
	)
	if recipe_only or exceeds_v6:
		format = MapDocument.FORMAT_RECIPE
	var manifest := {
		"format": format,
		"palette_version": doc.palette_version,
		"map_seed": doc.map_seed,
		"size_cells": [doc.size_cells.x, doc.size_cells.y],
		"cell_size_m": doc.cell_size_m,
		"sample_spacing_m": doc.sample_spacing_m,
		"tier_height_m": doc.tier_height_m,
		"base_surface": doc.base_surface,
		"has_base_map": doc.has_base_map,
	}
	if doc.scatter_reproducible and not doc.scatter.is_empty() and not has_fire(doc.fire_mask):
		manifest["scatter_reproducible"] = true
	if recipe_only:
		manifest["recipe_only"] = true
		if MapFileHash.is_valid_hash(source_hash):
			manifest["source_hash"] = source_hash
	if not libraries.is_empty():
		manifest["libraries"] = libraries
	return manifest


## The manifest's `libraries` list, validated: at most MapDocument.MAX_LIBRARIES entries, each
## {id (a library id), version (at most 64 characters), hash (at most 64 hex characters)}. A
## malformed entry is skipped with a warning; a missing list is an empty one (core only).
static func _parse_libraries(raw: Variant, warn_log: _WarningLog) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if raw == null:
		return out
	if not raw is Array:
		warn_log.add("manifest.json: libraries is not a list; ignored")
		return out
	for item: Variant in raw as Array:
		if out.size() >= MapDocument.MAX_LIBRARIES:
			warn_log.add("manifest.json: more than %d libraries; the rest ignored" % out.size())
			break
		if not item is Dictionary or not (item as Dictionary).get("id") is String:
			warn_log.add("manifest.json: a libraries entry is malformed; skipped")
			continue
		var entry: Dictionary = item
		var id := String(entry["id"])
		var version: Variant = entry.get("version", "")
		var digest: Variant = entry.get("hash", "")
		var good := LibraryIds.library_problems(id).is_empty()
		good = good and version is String and String(version).length() <= MAX_TEXT_LENGTH
		good = good and digest is String and String(digest).length() <= 64
		if not good:
			warn_log.add("manifest.json: library '%s' is malformed; skipped" % _label(id))
			continue
		var record := {"id": id, "version": String(version), "hash": String(digest)}
		# The library's link, when it had one, so a player who lacks it is told where to look
		# (MapLibraryGate). Optional; anything that is not a plain http(s) link is dropped.
		var link: Variant = entry.get("url", "")
		if link is String and MapLibraries.is_link(String(link)):
			record["url"] = String(link)
		out.append(record)
	return out


## Rounds every value of `rows`, in place, to the ROW_STEP grid, as writing and reading
## map.ttmap does (MapRowsCodec): ScatterGenerator snaps the rows it generates, so a cell
## regenerated in a session and the same cell loaded from the saved file are equal bit for bit
## (no difference to flip MapFingerprint's 1 mm rounding). Each value is the float32 the array
## holds, as when it is written. Idempotent.
static func snap_rows(rows: PackedFloat32Array) -> void:
	for i in rows.size():
		rows[i] = snappedf(rows[i], ROW_STEP)


## A PNG of one grid-sized byte buffer. FORMAT_RG8 is stored as an RGB PNG with B = 0
## (PNG has no two-channel color type other than gray + alpha; probed on 4.7.1), and
## the reader converts back to RG8.
static func _png(data: PackedByteArray, doc: MapDocument, format: Image.Format) -> PackedByteArray:
	var image := Image.create_from_data(doc.samples_x(), doc.samples_z(), false, format, data)
	return image.save_png_to_buffer()


static func _interleave(first: PackedByteArray, second: PackedByteArray) -> PackedByteArray:
	var native_rg: PackedByteArray = codec().interleave_biomes(first, second)
	if native_rg.size() == first.size() * 2:
		return native_rg
	var out := PackedByteArray()
	out.resize(first.size() * 2)
	for i in first.size():
		out[i * 2] = first[i]
		out[i * 2 + 1] = second[i]
	return out


## The first rule the reader enforces that `doc`'s geometry, scalars or object lists break,
## or "": the half of the writer's checks that MapDocumentSnapshot.capture runs (main thread).
static func capture_problem(doc: MapDocument) -> String:
	if doc == null:
		return "no document"
	var geometry := _geometry_problem(
		doc.size_cells, doc.cell_size_m, doc.sample_spacing_m, doc.tier_height_m
	)
	if geometry != "":
		return geometry
	if doc.palette_version.length() > MAX_TEXT_LENGTH:
		return "palette_version is too long"
	if doc.base_surface.length() > MAX_TEXT_LENGTH:
		return "base_surface is too long"
	if absi(doc.map_seed) > MAX_SEED:
		return "map_seed does not fit a JSON number exactly"
	for problem in [
		MapWaterIO.bodies_problem(doc),
		MapCrossingIO.problem(doc),
		MapWallIO.problem(doc),
		MapStructureIO.problem(doc),
		MapSettlementIO.problem(doc),
		"" if doc.rooms == null else rooms_io().problem(doc),
		"" if doc.lights.is_empty() else lights_io().problem(doc),
		"" if doc.caves.is_empty() else caves_io().problem(doc),
		"" if doc.buildings.is_empty() else buildings_io().problem(doc),
	]:
		if problem != "":
			return problem
	return ""


## The first rule the reader enforces that `doc`'s packed data break, or "": heights, masks,
## biomes, surfaces, the water grids (`ponds`: MapWaterIO.pond_ids) and rows. Reads only packed
## fields, so MapDocumentSnapshot.encode runs it on any thread.
static func data_problem(doc: MapDocument, ponds: Dictionary) -> String:
	var count := doc.sample_count()
	if doc.heights.size() != count:
		return "heights hold %d samples, the grid has %d" % [doc.heights.size(), count]
	if _first_bad_height(doc.heights) >= 0:
		return "heights hold a NaN, Inf or out-of-range value"
	if not doc.erase_mask.is_empty() and doc.erase_mask.size() != count:
		return "erase_mask does not match the sample grid"
	if not doc.fire_mask.is_empty() and doc.fire_mask.size() != count:
		return "fire_mask does not match the sample grid"
	var biomes := _biomes_problem(doc, count)
	if biomes != "":
		return biomes
	var surfaces := MapSurfacesIO.problem(doc, count)
	if surfaces != "":
		return surfaces
	var water := MapWaterIO.grids_problem(doc, ponds)
	if water != "":
		return water
	if doc.terra != null:
		var terrain: String = terrain_io().problem(doc)
		if terrain != "":
			return terrain
	var total_rows := 0
	for rows_by_asset in [doc.props, doc.scatter]:
		var rows_problem := _rows_problem(rows_by_asset)
		if rows_problem != "":
			return rows_problem
		total_rows += MapDocument.row_count(rows_by_asset)
	if total_rows > MAX_TOTAL_ROWS:
		return "%d rows in total, over %d" % [total_rows, MAX_TOTAL_ROWS]
	return ""


static func _biomes_problem(doc: MapDocument, count: int) -> String:
	if doc.biome_ids.size() > MapDocument.MAX_BIOMES:
		return "more than %d biomes" % MapDocument.MAX_BIOMES
	for biome_id in doc.biome_ids:
		if not _is_id(biome_id):
			return "biome id '%s' is empty or too long" % _label(biome_id)
	if doc.biome_slots.is_empty():
		return "" if doc.biome_density.is_empty() else "biome_density without biome_slots"
	if doc.biome_ids.is_empty():
		return "biome_slots without biome_ids"
	if doc.biome_slots.size() != count or doc.biome_density.size() != count:
		return "biome masks do not match the sample grid"
	for slot in doc.biome_slots:
		if slot > doc.biome_ids.size():
			return "a biome slot names biome %d of %d" % [slot, doc.biome_ids.size()]
	return ""


@warning_ignore("integer_division")
static func _rows_problem(rows_by_asset: Dictionary[String, PackedFloat32Array]) -> String:
	if rows_by_asset.size() > MAX_ASSETS:
		return "more than %d asset ids" % MAX_ASSETS
	for asset_id in rows_by_asset:
		if not _is_id(asset_id):
			return "asset id '%s' is empty or too long" % _label(asset_id)
		var flat: PackedFloat32Array = rows_by_asset[asset_id]
		if flat.size() % MapDocument.ROW_STRIDE != 0:
			return "asset '%s' has a partial row" % asset_id
		if flat.size() / MapDocument.ROW_STRIDE > MAX_ROWS_PER_ASSET:
			return "asset '%s' has more than %d rows" % [asset_id, MAX_ROWS_PER_ASSET]
		var bad_native: int = codec().first_bad_row(flat, MAX_ROW_COMPONENT)
		if bad_native != -2:
			if bad_native >= 0:
				return "asset '%s' has a non-finite or degenerate row" % asset_id
			continue
		for start in range(0, flat.size(), MapDocument.ROW_STRIDE):
			if not row_ok(flat, start):
				return "asset '%s' has a non-finite or degenerate row" % asset_id
	return ""


# --- reading the archive --------------------------------------------------------------


## Known entries of the archive at `path` (name -> bytes), each read only after its
## declared size passed its cap and the running total; null when the file is missing,
## oversized, or not a ZIP this reader will open.
static func _extract_entries(path: String, warn_log: _WarningLog) -> Variant:
	if not FileAccess.file_exists(path):
		warn_log.add("no map document at %s" % path)
		return null
	var sizes: Variant = _entry_sizes(path, warn_log)
	if not sizes is Dictionary:
		return null
	var reader := ZIPReader.new()
	if reader.open(path) != OK:
		warn_log.add("%s cannot be opened as a ZIP" % path)
		return null
	var entries := {}
	var total := 0
	for entry_name in KNOWN_ENTRIES:
		if not sizes.has(entry_name):
			continue
		var declared: int = sizes[entry_name]
		if not _size_allowed(entry_name, declared, total, warn_log):
			continue
		if not reader.file_exists(entry_name):
			warn_log.add("%s is listed but cannot be read; ignored" % entry_name)
			continue
		total += declared
		entries[entry_name] = reader.read_file(entry_name)
	reader.close()
	return entries


## Declared uncompressed size of every entry (name -> bytes, the larger one for a
## repeated name), read from the ZIP central directory without trusting anything else;
## null (with a warning) when the file is not a plain ZIP within the caps (ZipEntrySizes).
static func _entry_sizes(path: String, warn_log: _WarningLog) -> Variant:
	var found := ZipEntrySizes.read(
		path, MAX_ARCHIVE_BYTES, MAX_ARCHIVE_ENTRIES, MAX_CENTRAL_DIRECTORY_BYTES
	)
	if found["error"] != "":
		warn_log.add(found["error"])
	return found["sizes"]


## True when an entry of `size` bytes may be kept after `total` bytes already were.
static func _size_allowed(entry_name: String, size: int, total: int, warn_log: _WarningLog) -> bool:
	if size > ENTRY_CAPS[entry_name]:
		warn_log.add(
			(
				"%s is %d bytes, over its cap of %d; ignored"
				% [entry_name, size, ENTRY_CAPS[entry_name]]
			)
		)
		return false
	if total + size > MAX_TOTAL_BYTES:
		warn_log.add(
			"%s would take the document over %d bytes; ignored" % [entry_name, MAX_TOTAL_BYTES]
		)
		return false
	return true


# --- validating entries ---------------------------------------------------------------


static func _parse_document(entries: Dictionary, warn_log: _WarningLog) -> MapDocument:
	var blobs := _known_entries(entries, warn_log)
	if not blobs.has(MANIFEST_ENTRY):
		warn_log.add("no usable manifest.json")
		return null
	var meta := {}
	var doc := _parse_manifest(blobs[MANIFEST_ENTRY], warn_log, meta)
	if doc == null:
		return null
	var terrain_entries := blobs.has(TERRAIN_ENTRY) or blobs.has(TERRAIN_DERIVED_ENTRY)
	if doc.recipe_only:
		# Recipe-first format 7 strictly requires a valid terrain/prims.bin to regenerate heights.
		if meta["format"] >= MapDocument.FORMAT_TERRAIN or terrain_entries:
			terrain_io().parse(blobs, doc, meta["format"], warn_log)
		if doc.terra == null:
			warn_log.add("recipe-only format 7 document requires a valid %s" % TERRAIN_ENTRY)
			return null
		if blobs.has(HEIGHT_ENTRY):
			var heights: Variant = _parse_heights(blobs[HEIGHT_ENTRY], doc.sample_count(), warn_log)
			if heights == null:
				return null
			doc.heights = heights
		else:
			var flat := PackedFloat32Array()
			flat.resize(doc.sample_count())
			doc.heights = flat
			doc.needs_derived_regen = true
	else:
		if not blobs.has(HEIGHT_ENTRY):
			warn_log.add("no usable height.bin")
			return null
		var heights: Variant = _parse_heights(blobs[HEIGHT_ENTRY], doc.sample_count(), warn_log)
		if heights == null:
			return null
		doc.heights = heights
	# Props first: hand-placed assets are the scarcer work if the row budget runs out.
	doc.props = _rows_of(blobs, PROPS_ENTRY, MAX_TOTAL_ROWS, warn_log)
	var remaining := MAX_TOTAL_ROWS - MapDocument.row_count(doc.props)
	doc.scatter = _rows_of(blobs, SCATTER_ENTRY, remaining, warn_log)
	if blobs.has(ERASE_ENTRY):
		doc.erase_mask = _parse_mask(
			blobs[ERASE_ENTRY], doc, Image.FORMAT_L8, ERASE_ENTRY, warn_log
		)
	_parse_biomes(blobs, doc, warn_log)
	MapSurfacesIO.parse(blobs, doc, warn_log)
	MapWaterIO.parse(blobs, doc, warn_log)
	MapCrossingIO.parse(blobs, doc, warn_log)
	MapWallIO.parse(blobs, doc, warn_log)
	MapStructureIO.parse(blobs, doc, warn_log)
	MapSettlementIO.parse(blobs, doc, warn_log)
	if blobs.has(ROOMS_ENTRY):
		rooms_io().parse(blobs, doc, warn_log)
	if blobs.has(LIGHTS_ENTRY):
		lights_io().parse(blobs, doc, warn_log)
	if blobs.has(CAVES_ENTRY):
		caves_io().parse(blobs, doc, warn_log)
	if blobs.has(BUILDINGS_ENTRY):
		buildings_io().parse(blobs, doc, warn_log)
	if blobs.has(FIRE_ENTRY):
		var fire := _parse_mask(blobs[FIRE_ENTRY], doc, Image.FORMAT_L8, FIRE_ENTRY, warn_log)
		doc.fire_mask = fire if has_fire(fire) else PackedByteArray()
	MapAnchorsIO.parse(blobs, doc, warn_log)
	if not doc.recipe_only and (meta["format"] == MapDocument.FORMAT_TERRAIN or terrain_entries):
		terrain_io().parse(blobs, doc, meta["format"], warn_log)
	if doc.recipe_only:
		if (
			doc.scatter.is_empty()
			and not doc.biome_ids.is_empty()
			and not doc.biome_slots.is_empty()
		):
			doc.needs_derived_regen = true
		if doc.water_flow.is_empty() and not doc.water_bodies.is_empty():
			doc.needs_derived_regen = true
	return doc


## True when `fire_mask` holds any burning sample (a mask that is all zero is no fire: it is
## never written, and reads as empty). Pure.
static func has_fire(fire_mask: PackedByteArray) -> bool:
	return not fire_mask.is_empty() and fire_mask.count(0) != fire_mask.size()


## The known entries of `entries` that are byte buffers within their caps, in
## KNOWN_ENTRIES order. Unknown names are ignored without a warning.
static func _known_entries(entries: Dictionary, warn_log: _WarningLog) -> Dictionary:
	var blobs := {}
	var total := 0
	for entry_name in KNOWN_ENTRIES:
		if not entries.has(entry_name):
			continue
		var bytes: Variant = entries[entry_name]
		if not bytes is PackedByteArray:
			warn_log.add("%s is not a byte buffer; ignored" % entry_name)
			continue
		if not _size_allowed(entry_name, bytes.size(), total, warn_log):
			continue
		total += bytes.size()
		blobs[entry_name] = bytes
	return blobs


## The document's geometry and scalars from manifest.json, or null; `meta` receives the
## "format" read (MIN_FORMAT..FORMAT).
static func _parse_manifest(
	bytes: PackedByteArray, warn_log: _WarningLog, meta: Dictionary
) -> MapDocument:
	var data: Variant = _json(bytes, MANIFEST_ENTRY, warn_log)
	if not data is Dictionary:
		warn_log.add("manifest.json is not a JSON object")
		return null
	var format: Variant = _integer(
		data.get("format"), MapDocument.MIN_FORMAT, MapDocument.MAX_FORMAT
	)
	if format == null:
		var older: Variant = _integer(data.get("format"), 1, MapDocument.MIN_FORMAT - 1)
		if older != null:
			(
				warn_log
				. add(
					(
						(
							"map document format %d is from an older version: its scatter rows are JSON,"
							+ " which this version (formats %d to %d) no longer reads. Open it in the"
							+ " older version or build the map again."
						)
						% [older, MapDocument.MIN_FORMAT, MapDocument.MAX_FORMAT]
					)
				)
			)
		else:
			warn_log.add("unsupported map document format %s" % _label(data.get("format")))
		return null
	meta["format"] = format
	var cells: Variant = data.get("size_cells")
	var width: Variant = null
	var height: Variant = null
	if cells is Array and cells.size() == 2:
		width = _integer(cells[0], MapDocument.MIN_SIZE_CELLS, MapDocument.MAX_SIZE_CELLS)
		height = _integer(cells[1], MapDocument.MIN_SIZE_CELLS, MapDocument.MAX_SIZE_CELLS)
	var cell_size: Variant = _number(data.get("cell_size_m"))
	var spacing: Variant = _number(data.get("sample_spacing_m"))
	var tier: Variant = _number(data.get("tier_height_m"))
	if width == null or height == null or cell_size == null or spacing == null:
		warn_log.add("manifest.json needs size_cells, cell_size_m and sample_spacing_m")
		return null
	var geometry := _geometry_problem(
		Vector2i(width, height), cell_size, spacing, tier if tier != null else cell_size
	)
	if geometry != "":
		warn_log.add("manifest.json: " + geometry)
		return null
	var doc := MapDocument.new()
	doc.size_cells = Vector2i(width, height)
	doc.cell_size_m = cell_size
	doc.sample_spacing_m = spacing
	if tier != null:
		doc.tier_height_m = tier
	else:
		warn_log.add("manifest.json: no tier_height_m, using one cell")
		doc.tier_height_m = cell_size
	doc.palette_version = _text_field(data, "palette_version", MAX_TEXT_LENGTH, warn_log)
	doc.libraries = _parse_libraries(data.get("libraries"), warn_log)
	doc.base_surface = _text_field(data, "base_surface", MAX_TEXT_LENGTH, warn_log)
	var seed_value: Variant = _integer(data.get("map_seed"), -MAX_SEED, MAX_SEED)
	if seed_value == null:
		warn_log.add("manifest.json: map_seed missing or not an integer, using 0")
	doc.map_seed = seed_value if seed_value != null else 0
	var base_map: Variant = data.get("has_base_map")
	if not base_map is bool:
		warn_log.add("manifest.json: has_base_map missing or not a bool, using false")
	doc.has_base_map = base_map if base_map is bool else false
	if data.has("recipe_only"):
		var raw_recipe: Variant = data.get("recipe_only")
		if not raw_recipe is bool:
			warn_log.add("manifest.json: recipe_only is not a bool, using false")
		elif raw_recipe and int(format) < MapDocument.FORMAT_RECIPE:
			warn_log.add("manifest.json: recipe_only ignored in format %d" % int(format))
		else:
			doc.recipe_only = raw_recipe
	if doc.recipe_only and data.has("source_hash"):
		var sh: Variant = data.get("source_hash")
		if MapFileHash.is_valid_hash(sh):
			doc.source_hash = String(sh)
	if data.has("scatter_reproducible") and data.get("scatter_reproducible") is bool:
		doc.scatter_reproducible = bool(data.get("scatter_reproducible"))
	return doc


## "" when the geometry is inside every domain limit, else what is wrong. Pure; shared by
## the reader (before any grid is allocated) and the writer.
static func _geometry_problem(
	cells: Vector2i, cell_size: float, spacing: float, tier: float
) -> String:
	var low := MapDocument.MIN_SIZE_CELLS
	var high := MapDocument.MAX_SIZE_CELLS
	if cells.x < low or cells.x > high or cells.y < low or cells.y > high:
		return "size_cells %s outside %d..%d" % [cells, low, high]
	if not _within(cell_size, MapDocument.MIN_CELL_SIZE_M, MapDocument.MAX_CELL_SIZE_M):
		return "cell_size_m %s out of range" % cell_size
	if not _within(spacing, MapDocument.MIN_SAMPLE_SPACING_M, MapDocument.MAX_SAMPLE_SPACING_M):
		return "sample_spacing_m %s out of range" % spacing
	if not _within(tier, MapDocument.MIN_TIER_HEIGHT_M, MapDocument.MAX_TIER_HEIGHT_M):
		return "tier_height_m %s out of range" % tier
	var extent := Vector2(cells) * cell_size
	var samples := Vector2i(
		MapDocument.samples_for(extent.x, spacing), MapDocument.samples_for(extent.y, spacing)
	)
	if samples.x > MapDocument.MAX_SAMPLES_PER_AXIS or samples.y > MapDocument.MAX_SAMPLES_PER_AXIS:
		return "%s samples, over %d per axis" % [samples, MapDocument.MAX_SAMPLES_PER_AXIS]
	return ""


## The heights, or null (with a warning) unless the buffer holds exactly `count` finite
## float32 values within MAX_ABS_HEIGHT_M. The size is checked before decoding.
## to_float32_array() reads the host's byte order; every platform Godot ships is
## little-endian, which is what the format specifies.
static func _parse_heights(bytes: PackedByteArray, count: int, warn_log: _WarningLog) -> Variant:
	if bytes.size() != count * 4:
		warn_log.add(
			"height.bin is %d bytes, the grid needs exactly %d" % [bytes.size(), count * 4]
		)
		return null
	var heights := bytes.to_float32_array()
	var bad := _first_bad_height(heights)
	if bad >= 0:
		warn_log.add("height.bin sample %d is NaN, Inf or out of range" % bad)
		return null
	return heights


static func _first_bad_height(heights: PackedFloat32Array) -> int:
	var bad_native: int = codec().first_bad_height(heights, MapDocument.MAX_ABS_HEIGHT_M)
	if bad_native != -2:
		return bad_native
	for i in heights.size():
		var h := heights[i]
		if is_nan(h) or is_inf(h) or absf(h) > MapDocument.MAX_ABS_HEIGHT_M:
			return i
	return -1


## Asset id -> flat rows from the rows entry `entry_name` of `blobs`, keeping at most `budget`
## rows (none when the entry is absent). Malformed assets are skipped and malformed rows
## dropped, each with a warning (MapRowsCodec.decode_rows).
static func _rows_of(
	blobs: Dictionary, entry_name: String, budget: int, warn_log: _WarningLog
) -> Dictionary[String, PackedFloat32Array]:
	var rows: Dictionary[String, PackedFloat32Array] = {}
	if blobs.has(entry_name):
		rows.assign(codec().decode_rows(blobs[entry_name], budget, entry_name, warn_log))
	return rows


## MapRowsCodec (the binary rows, MapAnchorsIO's offsets), loaded on first use and named by path
## so the start-up script graph (test_boot_graph.gd) does not compile it: MapDocumentIO is
## reached at start-up, the first map read or written is not. Call its statics on the result.
static func codec() -> Variant:
	return load("res://utils/map/map_rows_codec.gd")


## MapTerrainIO (the terrain section), loaded on first use and named by path for the same reason
## as codec(): only a map with terrain needs it. Call its statics on the result.
static func terrain_io() -> Variant:
	return load("res://utils/terraform/map_terrain_io.gd")


## MapRoomIO, loaded by path so the start-up script graph does not name the rooms code.
static func rooms_io() -> Variant:
	return load("res://utils/map/map_room_io.gd")


## MapLightIO, loaded by path as rooms_io() is: only a map with lights needs it.
static func lights_io() -> Variant:
	return load("res://utils/map/map_light_io.gd")


## MapCaveIO, loaded by path as lights_io() is: only a map with caves needs it.
static func caves_io() -> Variant:
	return load("res://utils/map/map_cave_io.gd")


## BuildingCatalog, loaded by path so the start-up script graph never compiles BuildingPlan code.
static func buildings_io() -> Variant:
	return load("res://utils/buildings/building_catalog.gd")


## MapRecipeRegen, loaded by path so the start-up script graph never compiles TerraDerive/Scatter.
static func recipe_regen() -> Variant:
	return load("res://utils/map/map_recipe_regen.gd")


## True when the row at `start` is finite, within MAX_ROW_COMPONENT, and has a rotation
## that normalizes (a zero quaternion would turn into a NaN basis). The writer, the reader and
## a live edit's decoder (LiveEditReader) check every row with it.
static func row_ok(flat: PackedFloat32Array, start: int) -> bool:
	for k in MapDocument.ROW_STRIDE:
		var value := flat[start + k]
		if is_nan(value) or is_inf(value) or absf(value) > MAX_ROW_COMPONENT:
			return false
	var rotation := Vector4(flat[start + 3], flat[start + 4], flat[start + 5], flat[start + 6])
	return rotation.length_squared() > 1e-6


## One grid-sized mask from a PNG, or empty (with a warning). The PNG header's size is
## checked against the grid before decoding, so a small file cannot declare a huge image.
static func _parse_mask(
	bytes: PackedByteArray,
	doc: MapDocument,
	format: Image.Format,
	label: String,
	warn_log: _WarningLog
) -> PackedByteArray:
	var grid := Vector2i(doc.samples_x(), doc.samples_z())
	var declared := _png_size(bytes)
	if declared == Vector2i.ZERO:
		warn_log.add("%s is not a PNG; ignored" % label)
		return PackedByteArray()
	if declared != grid:
		warn_log.add("%s is %s, the sample grid is %s; ignored" % [label, declared, grid])
		return PackedByteArray()
	var image := Image.new()
	if image.load_png_from_buffer(bytes) != OK or image.get_size() != grid:
		warn_log.add("%s could not be decoded; ignored" % label)
		return PackedByteArray()
	if image.get_format() != format:
		image.convert(format)
	return image.get_data()


## Width and height from a PNG's IHDR chunk, or Vector2i.ZERO when `bytes` does not
## start like a PNG. Pure; reads 24 bytes and allocates nothing.
static func _png_size(bytes: PackedByteArray) -> Vector2i:
	if bytes.size() < 24:
		return Vector2i.ZERO
	for i in _PNG_SIGNATURE.size():
		if bytes[i] != _PNG_SIGNATURE[i]:
			return Vector2i.ZERO
	if bytes.slice(12, 16).get_string_from_ascii() != "IHDR":
		return Vector2i.ZERO
	return Vector2i(_u32_big_endian(bytes, 16), _u32_big_endian(bytes, 20))


static func _u32_big_endian(bytes: PackedByteArray, at: int) -> int:
	return (bytes[at] << 24) | (bytes[at + 1] << 16) | (bytes[at + 2] << 8) | bytes[at + 3]


## Fills the biome fields from authoring/biomes.json and authoring/biomes.png. Both are
## authoring-only (regenerable), so any problem drops them with a warning instead of
## rejecting the document. The mask needs the id list; the list alone is kept.
static func _parse_biomes(blobs: Dictionary, doc: MapDocument, warn_log: _WarningLog) -> void:
	var has_png := blobs.has(BIOMES_PNG_ENTRY)
	if not blobs.has(BIOMES_JSON_ENTRY):
		if has_png:
			warn_log.add("authoring/biomes.png without authoring/biomes.json; ignored")
		return
	var ids: Variant = _parse_biome_ids(blobs[BIOMES_JSON_ENTRY], warn_log)
	if ids == null:
		return
	doc.biome_ids = ids
	if not has_png:
		return
	var data := _parse_mask(
		blobs[BIOMES_PNG_ENTRY], doc, Image.FORMAT_RG8, BIOMES_PNG_ENTRY, warn_log
	)
	if data.is_empty():
		return
	var count := doc.sample_count()
	var native_biomes: Dictionary = codec().deinterleave_biomes(data, count, ids.size())
	if not native_biomes.is_empty():
		var unknown_n := int(native_biomes["unknown"])
		if unknown_n > 0:
			warn_log.add(
				"authoring/biomes.png: %d samples name no listed biome, cleared" % unknown_n
			)
		doc.biome_slots = native_biomes["slots"]
		doc.biome_density = native_biomes["density"]
		return
	var slots := PackedByteArray()
	var density := PackedByteArray()
	slots.resize(count)
	density.resize(count)
	var unknown := 0
	for i in count:
		var slot := data[i * 2]
		if slot > ids.size():
			unknown += 1
			slot = 0
		slots[i] = slot
		density[i] = data[i * 2 + 1]
	if unknown > 0:
		warn_log.add("authoring/biomes.png: %d samples name no listed biome, cleared" % unknown)
	doc.biome_slots = slots
	doc.biome_density = density


static func _parse_biome_ids(bytes: PackedByteArray, warn_log: _WarningLog) -> Variant:
	var data: Variant = _json(bytes, BIOMES_JSON_ENTRY, warn_log)
	var list: Variant = data.get("biomes") if data is Dictionary else null
	if not list is Array or list.size() > MapDocument.MAX_BIOMES:
		warn_log.add(
			"authoring/biomes.json needs a biomes list of at most %d" % MapDocument.MAX_BIOMES
		)
		return null
	var ids := PackedStringArray()
	for biome_id in list:
		if not _is_id(biome_id):
			warn_log.add(
				"authoring/biomes.json: biome id '%s' malformed; biomes ignored" % _label(biome_id)
			)
			return null
		ids.append(biome_id)
	return ids


# --- small pure helpers ---------------------------------------------------------------


## Parsed JSON, or null with a warning. Bytes that are not UTF-8 decode to garbage the
## parser then rejects.
static func _json(bytes: PackedByteArray, label: String, warn_log: _WarningLog) -> Variant:
	var json := JSON.new()
	if json.parse(bytes.get_string_from_utf8()) != OK:
		warn_log.add(
			(
				"%s is not valid JSON (line %d: %s)"
				% [label, json.get_error_line(), json.get_error_message()]
			)
		)
		return null
	return json.data


## A finite number as float, else null. JSON numbers are all floats; a bool is not one.
static func _number(value: Variant) -> Variant:
	if value is bool or not (value is float or value is int):
		return null
	var number := float(value)
	if is_nan(number) or is_inf(number):
		return null
	return number


## A whole number within [low, high] as int, else null.
static func _integer(value: Variant, low: int, high: int) -> Variant:
	var number: Variant = _number(value)
	if number == null or number != floorf(number) or number < low or number > high:
		return null
	return int(number)


static func _within(value: float, low: float, high: float) -> bool:
	return not is_nan(value) and value >= low and value <= high


## An optional short string field; "" with a warning when present but wrong.
static func _text_field(
	data: Dictionary, field: String, max_length: int, warn_log: _WarningLog
) -> String:
	var value: Variant = data.get(field)
	if value is String and value.length() <= max_length:
		return value
	warn_log.add('manifest.json: %s missing, not a string or too long; using ""' % field)
	return ""


## Palette ids (asset, biome and surface) are opaque here: any non-empty String up to
## MAX_ID_LENGTH. Unknown ids are kept; they are resolved against the palette at load.
static func _is_id(value: Variant) -> bool:
	return value is String and value != "" and value.length() <= MAX_ID_LENGTH


static func _label(value: Variant) -> String:
	var text := str(value)
	return text if text.length() <= 48 else text.substr(0, 48) + "..."
