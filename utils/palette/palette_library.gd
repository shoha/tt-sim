class_name PaletteLibrary
extends RefCounted

## The palette the game places and paints from: biomes, their per-species placement rules,
## ground surfaces, and the asset GLBs those rules place. The file format is
## docs/ASSET_PIPELINE.md section 9; read it before changing anything here, since the consumer
## owns that contract.
##
## The palette at DEFAULT_ROOT is not a folder: it is whatever LibraryRegistry serves (the
## official libraries under res://libraries, led by `core`, the user's, the developer
## override), compiled and laid into this cache on first use. DEFAULT_ROOT is only the name of
## that served palette (the cache key and the `root` parameter every caller passes); a
## palette.json under any other root is read from disk, which is how tests build palettes on
## the fly.
##
## Everything read from palette.json is validated as untrusted input even though the
## palette ships with the game: the same rules will read authored map documents that
## arrive from network peers. Counts and string lengths are capped before anything is
## kept, wrong types are rejected field by field, a malformed entry is skipped with a
## warning, and nothing here ever raises. A missing or unreadable palette is an empty
## palette, not an error, so a build without one still starts cleanly.
##
## Loaded lazily on first use and cached per palette root; the cache is the only state.
## The root is a parameter so tests can point at a palette they build on the fly.
## validate_palette() is pure, so the validation rules are testable without files.

## The served palette's name (a virtual root; no folder of this name holds a palette.json).
const DEFAULT_ROOT := "res://libraries"
const PALETTE_FILE := "palette.json"
## The palette contract's constants live in PaletteFields (the validators' shared base) and are
## re-exported here so every caller keeps reading them as PaletteLibrary.<NAME>.
const FORMAT := PaletteFields.FORMAT
const WIND_CATEGORIES := PaletteFields.WIND_CATEGORIES
const ALIGN_MODES := PaletteFields.ALIGN_MODES
const SURFACE_MAPS := PaletteFields.SURFACE_MAPS
const SURFACE_ROLES := PaletteFields.SURFACE_ROLES
const MAX_BIOMES := PaletteFields.MAX_BIOMES
const MAX_SPECIES_PER_BIOME := PaletteFields.MAX_SPECIES_PER_BIOME
const MAX_ASSETS := PaletteFields.MAX_ASSETS
const MAX_ASSETS_PER_SPECIES := PaletteFields.MAX_ASSETS_PER_SPECIES
const MAX_SURFACES := PaletteFields.MAX_SURFACES
const MAX_RELATIONS := PaletteFields.MAX_RELATIONS
const MAX_ACCENTS := PaletteFields.MAX_ACCENTS
const MAX_PATH_SURFACES := PaletteFields.MAX_PATH_SURFACES
const MAX_PATTERN_KEYS := PaletteFields.MAX_PATTERN_KEYS
const MAX_VERBATIM_DEPTH := PaletteFields.MAX_VERBATIM_DEPTH
const MAX_ID_LENGTH := PaletteFields.MAX_ID_LENGTH
const MAX_TEXT_LENGTH := PaletteFields.MAX_TEXT_LENGTH
const MAX_PATH_LENGTH := PaletteFields.MAX_PATH_LENGTH
const DEFAULT_ACCENT_SCALE_M := PaletteFields.DEFAULT_ACCENT_SCALE_M
const MAX_ACCENT_SCALE_M := PaletteFields.MAX_ACCENT_SCALE_M
const WATER_SURFACE_DEFAULTS := PaletteFields.WATER_SURFACE_DEFAULTS
const DEFAULT_WATER_SURFACES := PaletteFields.DEFAULT_WATER_SURFACES
## Hard caps on the palette file and on one asset GLB (docs/ASSET_PIPELINE.md section 9).
const MAX_FILE_BYTES := 4 * 1024 * 1024
const MAX_ASSET_FILE_BYTES := PaletteAssetFiles.MAX_ASSET_FILE_BYTES
## At most this many individual warnings are printed per palette load; the rest are
## summarized in one line so a badly broken file cannot flood the log.
const MAX_WARNINGS_PRINTED := 20
## The biome-def tag of an indoor place with a roof over it (is_enclosed).
const ENCLOSED_TAG := "enclosed"

## palette root -> validated palette (see validate_palette for the shape).
static var _palettes: Dictionary = {}
## "<root>|<asset id>" -> the Mesh loaded from that asset's GLB, or null when the load
## failed (cached too, so a broken asset warns once rather than on every map load).
static var _source_meshes: Dictionary = {}
## What the registry's roots, override and settings file were when the default palette was last
## served (LibraryRegistry.config_signature), and the frame it was last compared: a default
## palette served under another configuration (a test that pointed the roots at a scratch world
## and put them back) is served again on the next read instead of being believed.
static var _served_signature: String = ""
static var _signature_frame: int = -1


## The registry's configuration changed: compare it with the served one on the next read even
## within the frame of the last comparison (the frame throttle in get_palette would otherwise
## believe a palette served under the old configuration until the next frame).
static func recheck_configuration() -> void:
	_signature_frame = -1


## The validated palette under `root`, loading it on first use. The returned Dictionary
## is the cached one; callers must not mutate it (the typed getters below hand out
## copies).
static func get_palette(root: String = DEFAULT_ROOT) -> Dictionary:
	if root == DEFAULT_ROOT and _palettes.has(root):
		var frame := Engine.get_process_frames()
		if frame != _signature_frame:
			_signature_frame = frame
			if _served_signature != "" and _served_signature != LibraryRegistry.config_signature():
				_palettes.erase(root)
	if not _palettes.has(root):
		if root == DEFAULT_ROOT:
			# Cached empty first: the registry reads this root's surfaces and base while it serves.
			_palettes[root] = PaletteValidator.empty_palette()
			_serve_default(root)
		else:
			_palettes[root] = _load_palette(root)
	return _palettes[root]


## Makes sure the cache holds a palette for `root` WITHOUT serving the libraries, and returns it:
## LibraryRegistry.apply lays the libraries onto this base (empty for the default root, the
## palette.json under any other root). Keeps apply() from re-entering itself through get_palette.
static func base_for_serving(root: String = DEFAULT_ROOT) -> Dictionary:
	if not _palettes.has(root):
		_palettes[root] = (
			PaletteValidator.empty_palette() if root == DEFAULT_ROOT else _load_palette(root)
		)
	return _palettes[root]


## LibraryRegistry.apply calls it when it serves the default root: remembers the configuration
## the palette now in the cache was served under.
static func note_default_served() -> void:
	_served_signature = LibraryRegistry.config_signature()
	_signature_frame = Engine.get_process_frames()


## Serves the libraries (LibraryRegistry.apply) into the cache of the default root, warning about
## what could not be served. The one place a read of the served palette triggers a serve.
static func _serve_default(root: String) -> void:
	var content := LibraryRegistry.apply(root)  # records the signature through note_default_served
	if not content["ok"]:
		push_warning("PaletteLibrary: %s" % content["error"])
	for line: String in content["errors"]:
		push_warning("PaletteLibrary: %s" % line)


## Drops every cached palette and source mesh. For tests and a future palette reload;
## meshes already handed out by resolve() are independent duplicates and unaffected. Also
## forgets the content library's registered assets (AssetStore): LibraryRegistry.apply registers
## them again after the palette they belong to is laid back.
static func clear_cache() -> void:
	_palettes.clear()
	_source_meshes.clear()
	AssetStore.clear()
	# The warm-up's representatives and the layout guard are picked from the default palette.
	WindFoliage.reset_caches()


## Caches a LibraryLayer.lay report (LibraryRegistry's compiled library laid over the palette);
## not ok: no change. The meshes of the assets it replaced are dropped from the mesh cache.
static func install_overlay(report: Dictionary, root: String = DEFAULT_ROOT) -> Dictionary:
	if not report["ok"]:
		return report
	_palettes[root] = report["palette"]
	for asset_id: String in report["dropped"]:
		_source_meshes.erase(root + "|" + asset_id)
	return report


static func palette_version(root: String = DEFAULT_ROOT) -> String:
	return get_palette(root)["palette_version"]


## Every valid biome, in file order. Each is {id, biome, season, seed, name, climate,
## thumbnail, ground_surface, cliff_surface, scree_surface, water_bed_surface,
## shore_surface, ground_accents, path_surfaces, ground_look (GroundLook.validate's merged look,
## {} when the biome has none), species}; paths are relative to the palette
## root. cliff_surface names a role-cliff surface or is "" when the palette has none;
## scree_surface names a role-ground surface or is "" (keep the ground);
## water_bed_surface and shore_surface name role-ground surfaces (the palette's, else
## WATER_SURFACE_DEFAULTS) or are "" (keep the ground). ground_accents is an Array of
## {surface, coverage, scale_m} in priority order (role-ground surfaces other than the
## biome's ground; coverage 0..1, scale_m > 0), path_surfaces an Array[String] of role-built
## surfaces; both [] when the palette lists none (an older palette without those lists). A
## biome whose def carries tags also has `tags` (Array[String]); an untagged one has no key.
static func biomes(root: String = DEFAULT_ROOT) -> Array[Dictionary]:
	var copies: Array[Dictionary] = []
	for entry in get_palette(root)["biomes"]:
		copies.append((entry as Dictionary).duplicate(true))
	return copies


## Whether `biome` (an entry of biomes()) is an enclosed indoor place (a dungeon, crypt or cave:
## its def is tagged ENCLOSED_TAG). New map offers these in a group of their own and makes such a
## map flat, filled with rock and drawn in the enclosed mood (NewMap.is_enclosed_spec,
## RenderStyle.ENCLOSED_MOOD).
static func is_enclosed(biome: Dictionary) -> bool:
	return (biome.get("tags", []) as Array).has(ENCLOSED_TAG)


## One biome by id, or {} when there is no such biome.
static func biome(biome_id: String, root: String = DEFAULT_ROOT) -> Dictionary:
	for entry in get_palette(root)["biomes"]:
		if entry["id"] == biome_id:
			return (entry as Dictionary).duplicate(true)
	return {}


## The species rules of one biome, in file order (large classes first, the order
## treecube writes and a generator should honor), or [] for an unknown biome. Each rule
## also carries `height_m` and `width_m`, the tallest and widest of its assets (manifest
## dimensions_m y, and the larger of x and z; 0 when none is known), which
## ScatterGround.role_of and GroundSnap.footing_radius read.
static func species(biome_id: String, root: String = DEFAULT_ROOT) -> Array[Dictionary]:
	var rules: Array[Dictionary] = []
	var entry := biome(biome_id, root)
	var assets: Dictionary = get_palette(root)["assets"]
	for rule in entry.get("species", []):
		var tallest := 0.0
		var widest := 0.0
		for asset_id in rule.get("assets", []):
			var size: Variant = (assets.get(asset_id, {}) as Dictionary).get("dimensions_m")
			if size is Vector3:
				tallest = maxf(tallest, size.y)
				widest = maxf(widest, maxf(size.x, size.z))
		# A grass mass grown in its core (ScatterPlan.MASS_FIELDS) is as tall as its tallest core
		# tuft, held under core_height_m; base_height_m keeps the ungrown height (the cap's base).
		rule["base_height_m"] = tallest
		var clump: Variant = rule.get("clump")
		if clump is Dictionary and float(clump.get("mass", 0.0)) >= 0.5:
			var core := maxf(1.0, float(clump.get("core_scale", 1.0)))
			var grown := tallest * maxf(1.0, float(clump.get("core_height", core)))
			var cap := float(clump.get("core_height_m", 0.0))
			tallest = minf(grown, maxf(cap, tallest)) if cap > 0.0 else grown
		rule["height_m"] = tallest
		rule["width_m"] = widest
		rules.append(rule)
	return rules


## Surface preset name (treecube's, e.g. "grass_alpine", not the kind "grass") ->
## {albedo, normal, orm, height, tile_m, kind, role}; map paths are relative to the palette
## root and a map the palette does not ship is "". role is one of SURFACE_ROLES; kind is
## the treecube surface kind ("grass" for "grass_alpine"), "" when the palette omits it.
static func surfaces(root: String = DEFAULT_ROOT) -> Dictionary:
	return (get_palette(root)["surfaces"] as Dictionary).duplicate(true)


## The stated paint of surface `name` (SurfacePaint, in its JSON shape: {role, kind, tones as
## arrays of three linear numbers, scale_m}), or {} when it states none or is unknown. Reads one
## entry, without copying the whole table.
static func surface_paint(name: String, root: String = DEFAULT_ROOT) -> Dictionary:
	var entry: Variant = (get_palette(root)["surfaces"] as Dictionary).get(name)
	if not entry is Dictionary:
		return {}
	return ((entry as Dictionary).get("paint", {}) as Dictionary).duplicate(true)


## The ground surface of biome `biome_id`, a compiled id (`dungeon_summer_s1`) or a biome-def's
## (`dungeon`: the first compiled biome of that def), or "" when no biome matches.
static func biome_ground(biome_id: String, root: String = DEFAULT_ROOT) -> String:
	for entry in get_palette(root)["biomes"]:
		if entry["id"] == biome_id or str(entry.get("biome", "")) == biome_id:
			return str(entry.get("ground_surface", ""))
	return ""


## A biome's merged ground look (GroundLook.validate: every contract key, the biome's overrides
## over GroundLook.BASE), or {} when the biome has none or is unknown.
static func ground_look(biome_id: String, root: String = DEFAULT_ROOT) -> Dictionary:
	for entry in get_palette(root)["biomes"]:
		if entry["id"] == biome_id:
			return (entry.get("ground_look", {}) as Dictionary).duplicate(true)
	return {}


## The names of the surfaces with `role` ("ground", "cliff" or "built"), in file order.
static func surfaces_with_role(role: String, root: String = DEFAULT_ROOT) -> Array[String]:
	return PaletteSurfaces.names_with_role(get_palette(root)["surfaces"], role)


## The ground accents of one biome ({surface, coverage, scale_m}, priority order), or [] for
## an unknown biome or one without accents.
static func ground_accents(biome_id: String, root: String = DEFAULT_ROOT) -> Array[Dictionary]:
	var accents: Array[Dictionary] = []
	accents.assign(biome(biome_id, root).get("ground_accents", []))
	return accents


## The path surfaces the Paint tool shows first on one biome, in order, or [].
static func path_surfaces(biome_id: String, root: String = DEFAULT_ROOT) -> Array[String]:
	var names: Array[String] = []
	names.assign(biome(biome_id, root).get("path_surfaces", []))
	return names


## The manifest entry of one asset ({file, node, wind_category, size_class,
## dimensions_m}), or {} for an unknown id.
static func asset(asset_id: String, root: String = DEFAULT_ROOT) -> Dictionary:
	var assets: Dictionary = get_palette(root)["assets"]
	return (assets.get(asset_id, {}) as Dictionary).duplicate(true)


## Template for ScatterGlbUtils.build_scatter(): {"mesh", "wind_category", "name"}, or
## {} (with a warning) when the id is unknown or its GLB cannot be loaded, so a level
## that names an asset this build lacks loads without it instead of failing.
##
## The mesh is a fresh duplicate on every call. WindFoliage.apply_material replaces a
## mesh's surface materials in place, so handing out the cached source would leave the
## first map load's wind overrides baked into every later one. A shallow
## Mesh.duplicate() is enough: probed on a real library GLB, the duplicate
## is a separate ArrayMesh with its own RID and its own surface-material slots (initially
## pointing at the same StandardMaterial3D objects), and apply_material on it leaves the
## source's surfaces as StandardMaterial3D. Vertex data is re-uploaded per duplicate,
## which is the price of that independence; it is freed with the map that used it.
##
## The wind category comes from the manifest, never WindFoliage.classify_category():
## palette ids contain biome names (birch_woodland) the keyword heuristic would misread.
## "name" is the id made node-name-safe, so two biomes' same-named objects stay separate
## species for FoliageDensityController.
static func resolve(asset_id: String, root: String = DEFAULT_ROOT) -> Dictionary:
	var assets: Dictionary = get_palette(root)["assets"]
	if not assets.has(asset_id):
		push_warning("PaletteLibrary: unknown asset id '%s' in %s" % [asset_id, root])
		return {}
	var entry: Dictionary = assets[asset_id]
	var source := _source_mesh(root, asset_id, entry)
	if source == null:
		return {}
	return {
		"mesh": source.duplicate() as Mesh,
		"wind_category": entry["wind_category"],
		"flower": entry.get("flower", false) == true,
		"name": asset_id.validate_node_name(),
	}


## resolve() bound to one palette root, in the shape build_scatter() takes.
static func resolver(root: String = DEFAULT_ROOT) -> Callable:
	return func(asset_id: String) -> Dictionary: return resolve(asset_id, root)


## Validates a parsed palette.json document. Pure: returns {"palette": Dictionary,
## "warnings": Array[String]} and never touches files, caches or the log.
##
## The palette is always well-formed, even for garbage input:
## {"format": int, "palette_version": String, "surfaces": Dictionary,
##  "biomes": Array[Dictionary], "assets": Dictionary}. Assets are validated first, so a
## species keeps only asset ids that resolve, and a species left with none is dropped.
static func validate_palette(data: Variant) -> Dictionary:
	return PaletteValidator.validate_palette(data)


## Loads and validates <root>/palette.json. A root without one is an empty palette and a
## single warning, which is the expected state until a palette ships.
static func _load_palette(root: String) -> Dictionary:
	var path := root.path_join(PALETTE_FILE)
	if not FileAccess.file_exists(path):
		push_warning("PaletteLibrary: no palette at %s; the palette is empty" % path)
		return PaletteValidator.empty_palette()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("PaletteLibrary: cannot open %s; the palette is empty" % path)
		return PaletteValidator.empty_palette()
	if file.get_length() > MAX_FILE_BYTES:
		push_warning("PaletteLibrary: %s exceeds %d bytes; ignored" % [path, MAX_FILE_BYTES])
		return PaletteValidator.empty_palette()
	var text := file.get_as_text()
	file.close()
	var json := JSON.new()
	if json.parse(text) != OK:
		push_warning(
			(
				"PaletteLibrary: %s is not valid JSON (line %d: %s)"
				% [path, json.get_error_line(), json.get_error_message()]
			)
		)
		return PaletteValidator.empty_palette()
	var result := validate_palette(json.data)
	_print_warnings(path, result["warnings"])
	return result["palette"]


static func _print_warnings(path: String, warnings: Array[String]) -> void:
	for i in mini(warnings.size(), MAX_WARNINGS_PRINTED):
		push_warning("PaletteLibrary: %s: %s" % [path, warnings[i]])
	if warnings.size() > MAX_WARNINGS_PRINTED:
		push_warning(
			(
				"PaletteLibrary: %s: %d more problems not shown"
				% [path, warnings.size() - MAX_WARNINGS_PRINTED]
			)
		)


## The cached source mesh for one asset, loading its GLB on first use.
static func _source_mesh(root: String, asset_id: String, entry: Dictionary) -> Mesh:
	var cache_key := root + "|" + asset_id
	if not _source_meshes.has(cache_key):
		var rel := String(entry.get("file", ""))
		var mesh: Mesh = null
		if rel != "":
			var path := root.path_join(rel)
			if AssetStore.serves(asset_id, root):
				# A content-library asset: AssetStore parses its GLB lazily (and warns itself).
				mesh = AssetStore.mesh_for(asset_id, root)
			else:
				mesh = PaletteAssetFiles.load_mesh(path, entry["node"])
				if mesh == null:
					push_warning(
						"PaletteLibrary: asset '%s' could not be loaded from %s" % [asset_id, path]
					)
		_source_meshes[cache_key] = mesh
		# After caching, so the guard's own resolve of the representative cannot recurse here.
		WindFoliage.check_layout(root, asset_id, mesh, String(entry.get("wind_category", "")))
	return _source_meshes[cache_key]
