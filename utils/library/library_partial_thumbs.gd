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
## agree and a resumed transfer sees the same bytes; it is cached by source file, so a quote and the
## bundle that follows encode each picture once.
##
## Off the main thread: an encode costs about 4.5 ms (decode, crop, Lanczos fit, WebP) and even a
## file's modified time about 27 us on Windows, so the host's frames carry neither on the
## transfer's path. quote_async (the channel's quote) first runs the quote with attach() only
## COLLECTING the source files it would read, hands them to WorkerThreadPool (encode_async: each
## worker reads the file's time and, when it is not the cached one, reads, decodes and encodes its
## own private Image; the main thread polls once a frame and then fills the cache), and runs the
## quote again from the cache. The bundle that follows (AssetStreamer asks for it synchronously)
## reads the same cache, so it equals the quote. A main-thread encode is left only as the fallback
## for a file outside that path (stats["sync_encodes"] counts them). stats["main_usec_max"] is the
## most main-thread time any one frame spent in this class.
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

## Absolute source file -> {time: its modified time when encoded, bytes: the encoded picture
## (empty for a source that failed)}, oldest first. Main thread only: workers hand their results
## back through a _Batch.
static var _cache: Dictionary = {}
static var stats: Dictionary = {
	"encodes": 0,
	"sync_encodes": 0,
	"hits": 0,
	"main_usec_max": 0,
	"frame": -1,
	"frame_usec": 0,
	"quote_main_usec": 0,
}
## While an Array: attach() collects the source files it would read here and encodes nothing
## (quote_async's first pass).
static var _collecting: Variant = null
## Test seam: a test lowers the host's budgets and clear() restores them; the game keeps
## MAX_BYTES and LIBRARY_BYTES.
static var byte_cap: int = MAX_BYTES
static var library_cap: int = LIBRARY_BYTES


## The path of asset `asset_id`'s picture inside a partial library.
static func wire_path(asset_id: String) -> String:
	return DIR + asset_id + EXTENSION


## `picture` as the wire's WebP: cropped to its visible pixels plus TRIM_MARGIN, its transparent
## pixels given their neighbors' color (so the shrink leaves no dark fringe), fitted to SIDE and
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


## The wire bytes of the picture file `file` (absolute) read and encoded here, uncached: what a
## worker runs. Empty when it does not decode.
static func encode_source(file: String) -> PackedByteArray:
	return encode_image(SurfaceStore.thumbnail_image(file, SOURCE_SIDE))


## The wire bytes of the picture file `file` (absolute) from the cache, empty when it does not
## decode. A cached picture is trusted as it is (quote_async's workers check the file's time); while
## quote_async's first pass runs the file is only collected; anything else is encoded here, the
## main-thread fallback.
static func encode_file(file: String) -> PackedByteArray:
	if _collecting is Array:
		(_collecting as Array).append(file)
		return PackedByteArray()
	var kept: Variant = _cache.get(file)
	if kept is Dictionary:
		stats["hits"] = int(stats["hits"]) + 1
		return (kept as Dictionary)["bytes"]
	stats["sync_encodes"] = int(stats["sync_encodes"]) + 1
	var time := _modified(file)
	var made := encode_source(file) if time >= 0 else PackedByteArray()
	_store(file, time, made)
	return made


## LibraryTransfer.quote(request, served) without encoding on the main thread: a first pass
## collects the source files the pictures come from, encode_async brings each up to date on the
## workers, and the quote is run again from the cache.
## The two passes share one memo, so a folder the registry did not scan is read once; their
## main-thread time together is stats["quote_main_usec"].
static func quote_async(request: Dictionary, served: Variant = null) -> Dictionary:
	var sources: Array[String] = []
	var memo := {}
	var started := Time.get_ticks_usec()
	_collecting = sources
	var reply := LibraryTransfer.quote(request, served, memo)
	_collecting = null
	stats["quote_main_usec"] = Time.get_ticks_usec() - started
	if sources.is_empty() or not reply["ok"]:
		return reply
	await encode_async(sources)
	started = Time.get_ticks_usec()
	reply = LibraryTransfer.quote(request, served, memo)
	stats["quote_main_usec"] = int(stats["quote_main_usec"]) + Time.get_ticks_usec() - started
	return reply


## Brings the cache up to date for `files` (absolute) on WorkerThreadPool: each worker reads its
## file's modified time and encodes only a file whose time is not the cached one. The main thread
## waits a frame at a time (it blocks only without a SceneTree), then fills the cache.
static func encode_async(files: Array[String]) -> void:
	if files.is_empty():
		return
	var known := {}
	for file in files:
		var kept: Variant = _cache.get(file)
		if kept is Dictionary:
			known[file] = int((kept as Dictionary)["time"])
	var batch := _Batch.new(files, known)
	# A quarter of the processors (at least one): the game's own pool work keeps the rest.
	var workers := maxi(1, OS.get_processor_count() / 4)
	var task := WorkerThreadPool.add_group_task(batch.run, files.size(), workers, false, "thumbs")
	var tree := Engine.get_main_loop() as SceneTree
	while tree != null and not WorkerThreadPool.is_group_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_group_task_completion(task)
	var started := Time.get_ticks_usec()
	for i in files.size():
		if batch.encoded[i]:
			_store(files[i], batch.times[i], batch.results[i])
			stats["encodes"] = int(stats["encodes"]) + 1
	_note_main(started)


## The modified time of `file`, -1 for a missing file. Safe on any thread.
static func _modified(file: String) -> int:
	if not FileAccess.file_exists(file):
		return -1
	return FileAccess.get_modified_time(file)


static func _store(file: String, time: int, data: PackedByteArray) -> void:
	_cache.erase(file)
	_cache[file] = {"time": time, "bytes": data}
	while _cache.size() > CACHE_CAP:
		_cache.erase(_cache.keys()[0])


## Adds a main-thread stretch that began at `started_usec` to this frame's total
## (stats["main_usec_max"] is the largest total any frame had).
static func _note_main(started_usec: int) -> void:
	var spent := Time.get_ticks_usec() - started_usec
	var frame := Engine.get_process_frames()
	if frame != int(stats["frame"]):
		stats["frame"] = frame
		stats["frame_usec"] = 0
	stats["frame_usec"] = int(stats["frame_usec"]) + spent
	stats["main_usec_max"] = maxi(int(stats["main_usec_max"]), int(stats["frame_usec"]))


static func _fresh_stats() -> Dictionary:
	return {
		"encodes": 0,
		"sync_encodes": 0,
		"hits": 0,
		"main_usec_max": 0,
		"frame": -1,
		"frame_usec": 0,
		"quote_main_usec": 0,
	}


## Gives the partial catalog's `entries` (LibraryPartial.trim_catalog's, in catalog order) their
## pictures from the host's library `folder`: each entry whose source `thumb` (read["catalog"])
## encodes within the caps gets `thumb` = wire_path(id). Returns {files: {path: bytes, empty
## without `with_data`}, sizes: {path: int}, bytes}. The sizes are the real encoded sizes either
## way, so a quote equals its bundle.
static func attach(folder: String, read: Dictionary, entries: Array, with_data: bool) -> Dictionary:
	var started := Time.get_ticks_usec()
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
	_note_main(started)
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
	stats = _fresh_stats()
	_collecting = null
	byte_cap = MAX_BYTES
	library_cap = LIBRARY_BYTES


## One encode_async run: the files, and the key and bytes each worker leaves at its index (under
## the mutex; the main thread reads them only after the group task completed).
class _Batch:
	extends RefCounted
	var files: Array[String] = []
	## file -> the cached picture's time (read only while the workers run).
	var known: Dictionary = {}
	var encoded: Array[bool] = []
	var times: Array[int] = []
	var results: Array[PackedByteArray] = []
	var _mutex := Mutex.new()

	func _init(sources: Array[String], cached_times: Dictionary) -> void:
		files = sources.duplicate()
		known = cached_times
		encoded.resize(files.size())
		encoded.fill(false)
		times.resize(files.size())
		results.resize(files.size())

	func run(index: int) -> void:
		var file := files[index]
		var time := LibraryPartialThumbs._modified(file)
		if known.has(file) and int(known[file]) == time:
			return
		var data := LibraryPartialThumbs.encode_source(file) if time >= 0 else PackedByteArray()
		_mutex.lock()
		encoded[index] = true
		times[index] = time
		results[index] = data
		_mutex.unlock()
