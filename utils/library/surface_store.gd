class_name SurfaceStore
extends RefCounted

## Content-library surface metadata and biome/asset thumbnail store.
##
## LibraryRegistry.apply registers each served library's surface.json metadata (label, role,
## tile_m, albedo_mean_linear, paint) and its biome thumbnails (thumbnails/*.jpg or .png).
## Painted mode reads surface metadata only (no Classic PBR texture maps are decoded or baked).
## Biome and asset thumbnails are decoded from raw file bytes via Image, never through
## ResourceLoader, so no untrusted library file is ever loaded as a Godot resource or script.
##
## Names. A surface is named by its palette name (`ash`, or `mylib__crystal` for a non-core
## library: LibraryIds.runtime_surface) or by `lib://<library id>/<surface name>`
## (LibraryIds.surface_ref); runtime_name() normalizes either into the palette name.

## A library biome's thumbnail: at most this many bytes on disk and this many pixels a side
## (larger ones are shrunk to the side).
const MAX_THUMB_BYTES := 4 * 1024 * 1024
const MAX_THUMB_PX := 1024
## SurfaceWait's script, loaded on first use by start-up code (the start-up script graph).
const SURFACE_WAIT := "res://utils/library/surface_wait.gd"

## "<root>|<palette-relative path>" -> the absolute JPG or PNG of a library biome's own thumbnail,
## read as an image and never as a resource, at most MAX_THUMB_BYTES and MAX_THUMB_PX.
static var _thumbs: Dictionary = {}
## Runtime surface name -> {library, name, info, dir, root}.
static var _surfaces: Dictionary = {}
## Absolute thumbnail file -> Texture2D, kept for the process.
static var _textures: Dictionary = {}

# ---- names ----


## The palette surface name `ref` stands for: `lib://core/ash` is `ash`, `lib://mylib/crystal` is
## `mylib__crystal`, anything else (a plain name) is returned as given.
static func runtime_name(ref: String) -> String:
	var parsed := LibraryIds.parse_surface_ref(ref)
	if parsed.is_empty():
		return ref
	return LibraryIds.runtime_surface(String(parsed["library"]), String(parsed["name"]))


## The `lib://<library id>/<name>` form of a palette surface name: a registered library surface
## answers with its library, a name with a `<lib>__` prefix with that library, any other name
## with core.
static func ref_of(name: String) -> String:
	if _surfaces.has(name):
		var found: Dictionary = _surfaces[name]
		return LibraryIds.surface_ref(String(found["library"]), String(found["name"]))
	if LibraryIds.SEPARATOR in name:
		var library := name.get_slice(LibraryIds.SEPARATOR, 0)
		return LibraryIds.surface_ref(library, name.substr(library.length() + 2))
	return LibraryIds.surface_ref(LibraryContracts.CORE_ID, name)


# ---- registration (LibraryRegistry.apply) ----


## Registers the surface metadata of a compiled library (BiomeCompiler.compile's `surfaces`)
## found under `folder`, for the palette at `root`. Replaces an earlier registration of the same
## names.
static func register_library(root: String, folder: String, surfaces: Dictionary) -> void:
	for runtime: String in surfaces:
		var found: Dictionary = surfaces[runtime]
		var dir := folder.path_join("surfaces").path_join(String(found["name"]))
		_surfaces[runtime] = {
			"library": String(found["library"]),
			"name": String(found["name"]),
			"info": (found["info"] as Dictionary).duplicate(true),
			"dir": dir,
			"root": root,
		}


## Registers the biome thumbnails of a compiled library (BiomeCompiler.compile's `thumbnails`:
## {palette-relative path: absolute file}) for the palette at `root`.
static func register_thumbnails(root: String, thumbnails: Dictionary) -> void:
	for relative: String in thumbnails:
		_thumbs[_key(root, relative)] = String(thumbnails[relative])
		_textures.erase(String(thumbnails[relative]))


## Forgets every registered library surface and cached thumbnail texture.
static func clear_libraries() -> void:
	_thumbs.clear()
	_surfaces.clear()
	_textures.clear()


## Releases cached thumbnail ImageTextures while preserving surface/thumbnail registrations.
static func clear_textures() -> void:
	_textures.clear()


## Forgets what was registered for the palette at `root` only (LibraryRegistry.apply serving one
## root leaves another root's registrations alone).
static func clear_libraries_of(root: String) -> void:
	var prefix := root + "|"
	for key: String in _thumbs.keys():
		if key.begins_with(prefix):
			_thumbs.erase(key)
	for runtime: String in _surfaces.keys():
		if String((_surfaces[runtime] as Dictionary).get("root", "")) == root:
			_surfaces.erase(runtime)
	_textures.clear()


## True when the palette-relative path is a library biome's own thumbnail (registered by
## register_thumbnails).
static func is_library_thumbnail(root: String, relative: String) -> bool:
	return _thumbs.has(_key(root, relative))


## True when `name` (a runtime name or a lib:// reference) is a registered library surface.
static func is_library_surface(name: String) -> bool:
	return _surfaces.has(runtime_name(name))


## The readable name from the library's surface.json (`label`), "" for a surface that is not a
## registered library surface.
static func label_of(name: String) -> String:
	var found: Dictionary = _surfaces.get(runtime_name(name), {})
	return String((found.get("info", {}) as Dictionary).get("label", ""))


## A copy of the surface.json fields of a registered library surface, {} otherwise.
static func info_of(name: String) -> Dictionary:
	var found: Dictionary = _surfaces.get(runtime_name(name), {})
	return (found.get("info", {}) as Dictionary).duplicate(true)


# ---- thumbnails ----


## True when the biome thumbnail at palette-relative `relative` under `root` exists on disk.
static func available(root: String, relative: String) -> bool:
	if relative == "":
		return false
	var key := _key(root, relative)
	if _thumbs.has(key):
		return FileAccess.file_exists(String(_thumbs[key]))
	return false


## The texture of the registered biome thumbnail at palette-relative `relative` under `root`,
## decoded from its file bytes (never ResourceLoader), or null when unregistered or unreadable.
static func texture(root: String, relative: String) -> Texture2D:
	if relative == "":
		return null
	var key := _key(root, relative)
	if _thumbs.has(key):
		return _thumbnail_texture(String(_thumbs[key]))
	return null


## {ok, width, height, bit_depth, color_type, interlace} of the PNG at `path`, read from its
## first bytes; {ok: false, error} when it is missing, unreadable or not a PNG.
static func png_header_of(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {"ok": false, "error": "cannot be opened"}
	var bytes := file.get_buffer(SurfaceBake.PNG_HEADER_BYTES)
	file.close()
	return SurfaceBake.png_header(bytes)


## The JPG, PNG or WebP `file` decoded from its bytes (never loaded as a resource), shrunk to at
## most `max_side` pixels a side, or null for a missing, oversized (MAX_THUMB_BYTES, or a header
## over MAX_GLB_TEXTURE_PX) or undecodable file. Biome thumbnails and AssetThumbnails use it (a
## host-sent library's asset pictures are WebP, LibraryPartialThumbs).
static func thumbnail_image(file: String, max_side: int) -> Image:
	if not FileAccess.file_exists(file):
		return null
	var handle := FileAccess.open(file, FileAccess.READ)
	if handle == null or handle.get_length() > MAX_THUMB_BYTES:
		return null
	var bytes := handle.get_buffer(handle.get_length())
	handle.close()
	# The size is read from the header before anything is decoded.
	var extension := file.get_extension().to_lower()
	var dims := _picture_size(bytes, extension)
	var limit := LibraryContracts.MAX_GLB_TEXTURE_PX
	if dims == Vector2i.ZERO or dims.x > limit or dims.y > limit:
		return null
	var picture := Image.new()
	var err: Error
	match extension:
		"png":
			err = picture.load_png_from_buffer(bytes)
		"webp":
			err = picture.load_webp_from_buffer(bytes)
		_:
			err = picture.load_jpg_from_buffer(bytes)
	if err != OK or picture.is_empty():
		return null
	var side := maxi(picture.get_width(), picture.get_height())
	if side > max_side:
		var scale := float(max_side) / side
		picture.resize(
			maxi(1, int(picture.get_width() * scale)), maxi(1, int(picture.get_height() * scale))
		)
	return picture


# ---- internals ----


static func _key(root: String, relative: String) -> String:
	return root + "|" + relative


static func _thumbnail_texture(file: String) -> Texture2D:
	if _textures.has(file):
		return _textures[file]
	var picture := thumbnail_image(file, MAX_THUMB_PX)
	if picture == null:
		return null
	var made := ImageTexture.create_from_image(picture)
	_textures[file] = made
	return made


## The pixel size a picture's header declares (PNG and JPG through GlbGuard, WebP through
## SurfaceBake.webp_header), Vector2i.ZERO when the header does not read.
static func _picture_size(bytes: PackedByteArray, extension: String) -> Vector2i:
	if extension == "webp":
		var header := SurfaceBake.webp_header(
			bytes.slice(0, SurfaceBake.WEBP_HEADER_BYTES), bytes.size()
		)
		if not bool(header.get("ok", false)):
			return Vector2i.ZERO
		return Vector2i(int(header["width"]), int(header["height"]))
	return GlbGuard.image_size(bytes.slice(0, GlbGuard.HEAD_BYTES))
