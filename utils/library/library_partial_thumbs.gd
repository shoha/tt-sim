class_name LibraryPartialThumbs
extends RefCounted

## The asset pictures a partial library carries (docs/systems/library.md "Multiplayer"), so a
## guest's browser shows a host's pieces with pictures. The host re-encodes each kept asset's
## catalog `thumb` (PNG, JPG or WebP, any size) into a small lossy WebP at the fixed path
## `assets/thumbs/<asset id>.webp` and names that path in the partial's catalog. The picture is
## cropped to its visible pixels first (the renders leave a wide transparent border), then fitted
## to SIDE pixels, so the piece keeps its detail at the size a tile draws (the designer's picture
## area at Interface size 1.5 is 138 x 96 px). The core library's 293 pictures come to about
## 1 MB this way against 3.7 MB of 256 px PNGs.
##
## Bounded: a picture over MAX_BYTES, one past the per-library budget (LIBRARY_BYTES and MAX_COUNT,
## spent in catalog order) or a source that does not decode is left out and its entry carries no
## `thumb`; the client then draws the kind's icon, as for any entry without a picture. The encode
## is a pure function of the source bytes (libwebp is deterministic), so a quote and its bundle
## agree and a resumed transfer sees the same bytes; it is cached by file, size and time so a
## quote and the bundle that follows encode each picture once.
##
## Client side, check() runs inside LibraryPartial.inspect: a catalog `thumb` must be the fixed
## path of its id, and the file a WebP of at most MAX_BYTES and MAX_SIDE pixels a side. A named
## picture that did not arrive is a warning, not a refusal (the icon draws).

const DIR := "assets/thumbs/"
const EXTENSION := ".webp"
## The longest side of a sent picture, after the transparent border is cropped.
const SIDE := 160
## Lossy WebP quality (the alpha channel stays lossless).
const QUALITY := 0.8
## The transparent margin kept around the visible pixels (AssetThumbnails.TRIM_MARGIN).
const TRIM_MARGIN := 4
## A source picture is read at most this many pixels a side before it is cropped.
const SOURCE_SIDE := 1024
## Caps: one picture on the wire, and the pictures of one library part.
const MAX_BYTES := 32 * 1024
const MAX_SIDE := 256
const LIBRARY_BYTES := 2 * 1024 * 1024
const MAX_COUNT := 1024
const CACHE_CAP := 1024

## "<file>|<size>|<time>" -> encoded bytes (empty for a source that failed), oldest first.
static var _cache: Dictionary = {}
static var stats: Dictionary = {"encodes": 0, "hits": 0}
## The host's budgets (MAX_BYTES and LIBRARY_BYTES; a test lowers them, clear() restores them).
static var byte_cap: int = MAX_BYTES
static var library_cap: int = LIBRARY_BYTES


## The path of asset `asset_id`'s picture inside a partial library.
static func wire_path(asset_id: String) -> String:
	return DIR + asset_id + EXTENSION


## `picture` as the wire's WebP: cropped to its visible pixels plus TRIM_MARGIN, its transparent
## pixels given their neighbours' colour (so the shrink leaves no dark fringe), fitted to SIDE and
## encoded lossy at QUALITY. Pure; an empty picture gives empty bytes.
static func encode_image(picture: Image) -> PackedByteArray:
	if picture == null or picture.is_empty():
		return PackedByteArray()
	var work := picture.duplicate() as Image
	if work.is_compressed() and work.decompress() != OK:
		return PackedByteArray()
	work.convert(Image.FORMAT_RGBA8)
	var used := work.get_used_rect()
	if used.size.x > 0 and used.size.y > 0:
		used = used.grow(TRIM_MARGIN).intersection(Rect2i(Vector2i.ZERO, work.get_size()))
		work = work.get_region(used)
	work.fix_alpha_edges()
	var longest := maxi(work.get_width(), work.get_height())
	if longest > SIDE:
		var scale := float(SIDE) / longest
		work.resize(
			maxi(1, roundi(work.get_width() * scale)),
			maxi(1, roundi(work.get_height() * scale)),
			Image.INTERPOLATE_LANCZOS
		)
	return work.save_webp_to_buffer(true, QUALITY)


## The wire bytes of the picture file `file` (absolute), cached; empty when it does not decode.
static func encode_file(file: String) -> PackedByteArray:
	if not FileAccess.file_exists(file):
		return PackedByteArray()
	var handle := FileAccess.open(file, FileAccess.READ)
	if handle == null:
		return PackedByteArray()
	var key := "%s|%d|%d" % [file, handle.get_length(), FileAccess.get_modified_time(file)]
	handle.close()
	if _cache.has(key):
		var kept: PackedByteArray = _cache[key]
		_cache.erase(key)
		_cache[key] = kept
		stats["hits"] = int(stats["hits"]) + 1
		return kept
	stats["encodes"] = int(stats["encodes"]) + 1
	var made := encode_image(SurfaceStore.thumbnail_image(file, SOURCE_SIDE))
	_cache[key] = made
	while _cache.size() > CACHE_CAP:
		_cache.erase(_cache.keys()[0])
	return made


## Gives the partial catalog's `entries` (LibraryPartial.trim_catalog's, in catalog order) their
## pictures from the host's library `folder`: each entry whose source `thumb` (read["catalog"])
## encodes within the caps gets `thumb` = wire_path(id). Returns {files: {path: bytes, empty
## without `with_data`}, sizes: {path: int}, bytes}. The sizes are the real encoded sizes either
## way, so a quote equals its bundle.
static func attach(
	folder: String, read: Dictionary, entries: Array, with_data: bool
) -> Dictionary:
	var out := {"files": {}, "sizes": {}, "bytes": 0}
	var catalog: Dictionary = read.get("catalog", {})
	var count := 0
	for entry: Dictionary in entries:
		var id := String(entry.get("id", ""))
		var source: Variant = (catalog.get(id, {}) as Dictionary).get("thumb")
		if not source is String or String(source) == "" or count >= MAX_COUNT:
			continue
		if not LibraryIds.path_problems(String(source)).is_empty():
			continue
		var data := encode_file(folder.path_join(String(source)))
		if data.is_empty() or data.size() > mini(byte_cap, MAX_BYTES):
			continue
		if int(out["bytes"]) + data.size() > library_cap:
			continue
		var path := wire_path(id)
		entry["thumb"] = path
		(out["files"] as Dictionary)[path] = data if with_data else PackedByteArray()
		(out["sizes"] as Dictionary)[path] = data.size()
		out["bytes"] = int(out["bytes"]) + data.size()
		count += 1
	return out


## The picture paths a received catalog may name: {wire_path(id): true} for each entry whose
## `thumb` is its fixed path (LibraryPartial's extra-file check allows exactly these).
static func allowed(read: Dictionary) -> Dictionary:
	var out := {}
	var catalog: Dictionary = read.get("catalog", {})
	for id: String in catalog:
		if String((catalog[id] as Dictionary).get("thumb", "")) == wire_path(id):
			out[wire_path(id)] = true
	return out


## Checks the pictures of a received library ({relative path: bytes}, its reader result): every
## catalog `thumb` is the fixed path of its id (else E_INVALID) and each file a WebP within
## MAX_BYTES and MAX_SIDE (else E_CAPS). LIBRARY_BYTES is the host's budget for one part and is not
## checked here: a kept copy that deltas were merged into unites several parts' budgets, and the
## library's own caps (LibraryPartial.MAX_TOTAL_BYTES, MAX_ENTRIES) still bound it. A named picture
## that is not among the files is a warning.
static func check(files: Dictionary, read: Dictionary, errors: Array, warnings: Array) -> void:
	var catalog: Dictionary = read.get("catalog", {})
	var ids: Array = catalog.keys()
	ids.sort()
	for id: String in ids:
		var raw: Variant = (catalog[id] as Dictionary).get("thumb")
		if raw == null or (raw is String and String(raw) == ""):
			continue
		if not raw is String or String(raw) != wire_path(id):
			errors.append(
				{
					"code": LibraryPartial.E_INVALID,
					"text": "catalog %s: its picture must be %s" % [id, wire_path(id)]
				}
			)
			continue
		if not files.has(String(raw)):
			warnings.append("catalog %s: its picture did not arrive (the icon draws)" % id)
			continue
		var data: PackedByteArray = files[String(raw)]
		var problem := picture_problem(data)
		if problem != "":
			errors.append({"code": LibraryPartial.E_CAPS, "text": "catalog %s: %s" % [id, problem]})


## "" when `data` is a sendable picture (a WebP of at most MAX_BYTES and MAX_SIDE a side), else
## why not.
static func picture_problem(data: PackedByteArray) -> String:
	if data.size() > MAX_BYTES:
		return "its picture is %d bytes, over %d" % [data.size(), MAX_BYTES]
	var header := SurfaceBake.webp_header(data.slice(0, SurfaceBake.WEBP_HEADER_BYTES), data.size())
	if not bool(header.get("ok", false)):
		return "its picture is not a WebP"
	if int(header["width"]) > MAX_SIDE or int(header["height"]) > MAX_SIDE:
		return "its picture is over %d px" % MAX_SIDE
	return ""


static func clear() -> void:
	_cache.clear()
	stats = {"encodes": 0, "hits": 0}
	byte_cap = MAX_BYTES
	library_cap = LIBRARY_BYTES
