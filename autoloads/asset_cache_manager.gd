extends Node

## Unified cache manager for asset downloads.
## Single source of truth for all cached assets (HTTP downloads and P2P streaming).
## Provides LRU eviction to prevent unbounded disk growth.
##
## Architecture:
##   - Manages the cache at Paths.ASSET_CACHE_DIR (user://asset_cache/), indexed in
##     Paths.ASSET_CACHE_INDEX_PATH; a test data root (Paths) moves both
##   - Tracks file sizes and access times for LRU eviction
##   - Emits signals when cache is updated
##   - Thread-safe cache operations
##
## Usage:
##   AssetCacheManager.get_cached_path("pack", "asset", "variant") -> path or ""
##   AssetCacheManager.store_asset("pack", "asset", "variant", data) -> stored path
##   AssetCacheManager.has_cached("pack", "asset", "variant") -> bool

## Emitted when an asset is added to the cache
signal cache_updated(cache_key: String, path: String)

## Emitted when assets are evicted from cache
signal cache_evicted(cache_keys: Array[String])

## Emitted when cache is cleared
signal cache_cleared

const MAX_CACHE_SIZE_MB := 500

## Cache index: cache_key -> CacheEntry
var _cache_index: Dictionary = {}

## Total size of cached files in bytes
var _total_cache_size: int = 0

## Lock for thread safety
var _cache_mutex := Mutex.new()


## Cache entry structure
class CacheEntry:
	var path: String
	var size_bytes: int
	var last_access: float  # Unix timestamp
	var file_type: String  # "model", "icon" or Paths.LEVEL_MAP_DOCUMENT_FILE_TYPE
	## SHA-256 of the file (MapFileHash), or "" until someone needs it: set when a file is
	## stored from memory, computed once on first comparison otherwise.
	var content_hash: String = ""

	func _init(p: String = "", s: int = 0, t: String = "model", h: String = "") -> void:
		path = p
		size_bytes = s
		last_access = Time.get_unix_time_from_system()
		file_type = t
		content_hash = h

	func to_dict() -> Dictionary:
		return {
			"path": path,
			"size_bytes": size_bytes,
			"last_access": last_access,
			"file_type": file_type,
			"content_hash": content_hash,
		}

	static func from_dict(data: Dictionary) -> CacheEntry:
		var entry = CacheEntry.new()
		entry.path = data.get("path", "")
		entry.size_bytes = data.get("size_bytes", 0)
		entry.last_access = data.get("last_access", 0.0)
		entry.file_type = data.get("file_type", "model")
		var stored: Variant = data.get("content_hash", "")
		entry.content_hash = stored if MapFileHash.is_valid_hash(stored) else ""
		return entry


func _ready() -> void:
	_ensure_cache_dir()
	_load_cache_index()
	_validate_cache_index()


# =============================================================================
# PUBLIC API
# =============================================================================


## Get the cached path for an asset (model)
## Returns empty string if not cached
func get_cached_path(
	pack_id: String, asset_id: String, variant_id: String, file_type: String = "model"
) -> String:
	var key = _make_key(pack_id, asset_id, variant_id, file_type)

	_cache_mutex.lock()
	var entry: CacheEntry = _cache_index.get(key)
	_cache_mutex.unlock()

	if not entry:
		return ""

	# Verify file still exists
	if not FileAccess.file_exists(entry.path):
		_remove_from_index(key)
		return ""

	# Update access time
	_update_access_time(key)
	return entry.path


## get_cached_path(), but only for a file whose content hash is `expected_hash`: a cached
## file with a different hash is stale (its source changed since it was cached), so it is
## removed and "" returned, which makes the caller download it again. An empty
## `expected_hash` accepts any cached file. The hash is stored in the index beside the
## entry, computed from the file once if the entry predates hashing.
func get_cached_path_matching(
	pack_id: String, asset_id: String, variant_id: String, file_type: String, expected_hash: String
) -> String:
	var path := get_cached_path(pack_id, asset_id, variant_id, file_type)
	if path == "" or expected_hash == "":
		return path
	if get_cached_hash(pack_id, asset_id, variant_id, file_type) == expected_hash:
		return path
	print("AssetCacheManager: %s is stale; downloading it again" % path)
	remove_cached(pack_id, asset_id, variant_id, file_type)
	return ""


## The stored content hash of a cached file, computing and storing it once when missing;
## "" when not cached.
func get_cached_hash(
	pack_id: String, asset_id: String, variant_id: String, file_type: String = "model"
) -> String:
	var key = _make_key(pack_id, asset_id, variant_id, file_type)
	_cache_mutex.lock()
	var entry: CacheEntry = _cache_index.get(key)
	_cache_mutex.unlock()
	if not entry:
		return ""
	if entry.content_hash == "":
		entry.content_hash = MapFileHash.hash_file(entry.path)
		_save_cache_index()
	return entry.content_hash


## Check if an asset is cached
func has_cached(
	pack_id: String, asset_id: String, variant_id: String, file_type: String = "model"
) -> bool:
	return get_cached_path(pack_id, asset_id, variant_id, file_type) != ""


## Store an asset in the cache
## Returns the cache path on success, empty string on failure
func store_asset(
	pack_id: String,
	asset_id: String,
	variant_id: String,
	data: PackedByteArray,
	file_type: String = "model"
) -> String:
	var key = _make_key(pack_id, asset_id, variant_id, file_type)
	var cache_path = _get_cache_path(pack_id, asset_id, variant_id, file_type)

	# Ensure subdirectory exists
	var cache_dir = cache_path.get_base_dir()
	if not DirAccess.dir_exists_absolute(cache_dir):
		var err = DirAccess.make_dir_recursive_absolute(cache_dir)
		if err != OK:
			push_error("AssetCacheManager: Failed to create cache directory: %s" % cache_dir)
			return ""

	# Check if we need to evict before storing
	var data_size = data.size()
	_evict_if_needed(data_size)

	# Write the file
	var file = FileAccess.open(cache_path, FileAccess.WRITE)
	if not file:
		push_error("AssetCacheManager: Failed to open cache file for writing: %s" % cache_path)
		return ""

	file.store_buffer(data)
	file.close()

	# Add to index. Level map files carry their content hash (hashed while the bytes are in
	# memory) because get_cached_path_matching() compares it on every level load. A recipe-first
	# map.ttmap v7 archive carries the host's full disk SHA-256 as `source_hash` in manifest.json
	# so subsequent loads hit the cache cleanly instead of re-downloading.
	var content_hash := ""
	if pack_id == Paths.LEVEL_MAPS_PACK_ID:
		if file_type == Paths.LEVEL_MAP_DOCUMENT_FILE_TYPE:
			content_hash = MapDocumentIO.peek_source_hash(cache_path)
		if content_hash == "":
			content_hash = MapFileHash.hash_bytes(data)
	_add_to_index(key, cache_path, data_size, file_type, content_hash)

	print("AssetCacheManager: Cached %s (%d bytes)" % [key, data_size])
	cache_updated.emit(key, cache_path)

	return cache_path


## Store an asset that's already been written to disk (by HTTP download)
## Call this to register an externally-written file in the cache index
func register_cached_file(
	pack_id: String,
	asset_id: String,
	variant_id: String,
	file_path: String,
	file_type: String = "model"
) -> void:
	if not FileAccess.file_exists(file_path):
		push_error("AssetCacheManager: Cannot register non-existent file: %s" % file_path)
		return

	var key = _make_key(pack_id, asset_id, variant_id, file_type)
	var file = FileAccess.open(file_path, FileAccess.READ)
	var file_size = file.get_length() if file else 0

	_add_to_index(key, file_path, file_size, file_type)
	cache_updated.emit(key, file_path)


## Get the expected cache path for an asset (whether it exists or not)
func get_expected_cache_path(
	pack_id: String, asset_id: String, variant_id: String, file_type: String = "model"
) -> String:
	return _get_cache_path(pack_id, asset_id, variant_id, file_type)


## Remove a specific asset from cache
func remove_cached(
	pack_id: String, asset_id: String, variant_id: String, file_type: String = "model"
) -> void:
	var key = _make_key(pack_id, asset_id, variant_id, file_type)

	_cache_mutex.lock()
	var entry: CacheEntry = _cache_index.get(key)
	_cache_mutex.unlock()

	if entry:
		# Delete the file; the index is on disk, so its paths must still be inside the cache
		SafeDelete.file(entry.path, Paths.ASSET_CACHE_DIR)
		_remove_from_index(key)


## Clear the entire cache
func clear_cache() -> void:
	_cache_mutex.lock()

	# Delete all cached files
	for key in _cache_index:
		var entry: CacheEntry = _cache_index[key]
		SafeDelete.file(entry.path, Paths.ASSET_CACHE_DIR)

	_cache_index.clear()
	_total_cache_size = 0

	_cache_mutex.unlock()

	_save_cache_index()

	# Clean up empty directories
	_cleanup_empty_dirs(Paths.ASSET_CACHE_DIR)

	print("AssetCacheManager: Cache cleared")
	cache_cleared.emit()


## Get current cache size in MB
func get_cache_size_mb() -> float:
	return float(_total_cache_size) / (1024.0 * 1024.0)


# =============================================================================
# PRIVATE HELPERS
# =============================================================================


## Create a unique key for a cached asset
func _make_key(pack_id: String, asset_id: String, variant_id: String, file_type: String) -> String:
	return "%s/%s/%s/%s" % [pack_id, asset_id, variant_id, file_type]


## Get the cache path for an asset
func _get_cache_path(
	pack_id: String, asset_id: String, variant_id: String, file_type: String
) -> String:
	return (
		Paths.ASSET_CACHE_DIR
		+ "%s/%s/%s%s" % [pack_id, asset_id, variant_id, extension_for(file_type)]
	)


## Cache file extension per file type: a streamed map document is a .ttmap (MapDocumentIO
## reads any path, but a recognisable name keeps the cache inspectable), models are .glb,
## everything else (icons) .png.
static func extension_for(file_type: String) -> String:
	match file_type:
		"model":
			return ".glb"
		Paths.LEVEL_MAP_DOCUMENT_FILE_TYPE:
			return ".ttmap"
	return ".png"


## Ensure the cache directory exists
func _ensure_cache_dir() -> void:
	if not DirAccess.dir_exists_absolute(Paths.ASSET_CACHE_DIR):
		DirAccess.make_dir_recursive_absolute(Paths.ASSET_CACHE_DIR)


## Add an entry to the cache index
func _add_to_index(
	key: String, path: String, size: int, file_type: String, content_hash: String = ""
) -> void:
	_cache_mutex.lock()

	# Remove old entry if exists (updating)
	if _cache_index.has(key):
		var old_entry: CacheEntry = _cache_index[key]
		_total_cache_size -= old_entry.size_bytes

	var entry = CacheEntry.new(path, size, file_type, content_hash)
	_cache_index[key] = entry
	_total_cache_size += size

	_cache_mutex.unlock()

	_save_cache_index()


## Remove an entry from the cache index
func _remove_from_index(key: String) -> void:
	_cache_mutex.lock()

	if _cache_index.has(key):
		var entry: CacheEntry = _cache_index[key]
		_total_cache_size -= entry.size_bytes
		_cache_index.erase(key)

	_cache_mutex.unlock()

	_save_cache_index()


## Update access time for an entry (for LRU tracking)
func _update_access_time(key: String) -> void:
	_cache_mutex.lock()

	if _cache_index.has(key):
		var entry: CacheEntry = _cache_index[key]
		entry.last_access = Time.get_unix_time_from_system()

	_cache_mutex.unlock()


## Evict old entries if needed to make room for new data
func _evict_if_needed(incoming_size: int) -> void:
	var max_bytes = MAX_CACHE_SIZE_MB * 1024 * 1024
	var target_size = max_bytes - incoming_size

	if _total_cache_size <= target_size:
		return

	# Get all entries sorted by last access (oldest first)
	var entries: Array[Dictionary] = []

	_cache_mutex.lock()
	for key in _cache_index:
		var entry: CacheEntry = _cache_index[key]
		entries.append({"key": key, "entry": entry})
	_cache_mutex.unlock()

	entries.sort_custom(func(a, b): return a.entry.last_access < b.entry.last_access)

	# Evict until we're under target
	var evicted_keys: Array[String] = []
	for item in entries:
		if _total_cache_size <= target_size:
			break

		var key: String = item.key
		var entry: CacheEntry = item.entry

		# Delete the file
		SafeDelete.file(entry.path, Paths.ASSET_CACHE_DIR)

		_cache_mutex.lock()
		_total_cache_size -= entry.size_bytes
		_cache_index.erase(key)
		_cache_mutex.unlock()

		evicted_keys.append(key)
		print(
			(
				"AssetCacheManager: Evicted %s (%.1f MB freed)"
				% [key, entry.size_bytes / 1024.0 / 1024.0]
			)
		)

	if evicted_keys.size() > 0:
		_save_cache_index()
		cache_evicted.emit(evicted_keys)


## Save cache index to disk
func _save_cache_index() -> void:
	var data: Dictionary = {}

	_cache_mutex.lock()
	for key in _cache_index:
		var entry: CacheEntry = _cache_index[key]
		data[key] = entry.to_dict()
	_cache_mutex.unlock()

	var file = FileAccess.open(Paths.ASSET_CACHE_INDEX_PATH, FileAccess.WRITE)
	if file:
		file.store_string(JSON.stringify(data, "  "))
		file.close()


## Load cache index from disk
func _load_cache_index() -> void:
	if not FileAccess.file_exists(Paths.ASSET_CACHE_INDEX_PATH):
		return

	var file = FileAccess.open(Paths.ASSET_CACHE_INDEX_PATH, FileAccess.READ)
	if not file:
		return

	var json = JSON.new()
	var err = json.parse(file.get_as_text())
	file.close()

	if err != OK:
		push_warning("AssetCacheManager: Failed to parse cache index")
		return

	var data: Dictionary = json.data

	_cache_mutex.lock()
	_cache_index.clear()
	_total_cache_size = 0

	for key in data:
		var entry = CacheEntry.from_dict(data[key])
		_cache_index[key] = entry
		_total_cache_size += entry.size_bytes

	_cache_mutex.unlock()

	print(
		(
			"AssetCacheManager: Loaded cache index with %d entries (%.1f MB)"
			% [_cache_index.size(), get_cache_size_mb()]
		)
	)


## Validate cache index against actual files
func _validate_cache_index() -> void:
	var invalid_keys: Array[String] = []

	_cache_mutex.lock()
	for key in _cache_index:
		var entry: CacheEntry = _cache_index[key]
		if not FileAccess.file_exists(entry.path):
			invalid_keys.append(key)
	_cache_mutex.unlock()

	# Remove invalid entries
	for key in invalid_keys:
		_remove_from_index(key)

	if invalid_keys.size() > 0:
		print("AssetCacheManager: Removed %d stale cache entries" % invalid_keys.size())


## Clean up empty directories recursively
func _cleanup_empty_dirs(path: String) -> void:
	var dir = DirAccess.open(path)
	if not dir:
		return

	dir.list_dir_begin()
	var file_name = dir.get_next()

	while file_name != "":
		var full_path = path.path_join(file_name)
		if dir.current_is_dir():
			_cleanup_empty_dirs(full_path)
			# Check if subdir is now empty
			var subdir = DirAccess.open(full_path)
			if subdir:
				subdir.list_dir_begin()
				if subdir.get_next() == "":
					DirAccess.remove_absolute(full_path)
				subdir.list_dir_end()
		file_name = dir.get_next()
	dir.list_dir_end()
