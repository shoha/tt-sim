class_name LevelData
extends Resource

## Stores all data for a game level
## Includes the map model and all token placements

## On-disk schema version for level.json. Bumped whenever a field's shape
## changes in a way that needs migrating in from_dict(). Version 0 means "no
## format_version key", i.e. a level saved before versioning existed.
const FORMAT_VERSION: int = 1

## Default 1.524 = 5 feet, the standard D&D/Pathfinder grid square.
const DEFAULT_GRID_CELL_SIZE := 1.524
## Default distance-display unit label.
const DEFAULT_DISPLAY_UNIT := "ft"
## Default display units per grid cell (e.g., 5.0 for "5 ft per square").
const DEFAULT_DISPLAY_UNIT_PER_CELL := 5.0

## Schema version this instance conforms to. Always FORMAT_VERSION in memory --
## from_dict() migrates older payloads forward rather than retaining their
## version.
@export var format_version: int = FORMAT_VERSION

## Level metadata
@export var level_name: String = "Untitled Level"
@export var level_description: String = ""
@export var author: String = ""
@export var created_at: int = 0
@export var modified_at: int = 0

## Level storage location (folder name within user://levels/)
## Empty string means the level hasn't been saved yet
@export var level_folder: String = ""

## Map configuration
@export_group("Map")
## For user:// levels: relative path within level folder (e.g., "map.glb")
## For legacy res:// levels: full path (e.g., "res://assets/models/maps/map.glb")
@export var map_path: String = ""
## The authored map document (Paths.LEVEL_MAP_DOCUMENT_NAME) in the level folder, or ""
## when the level has none. A folder level has map_path, map_document, or both: a document
## alone is a map built in tt-sim; beside a GLB it dresses that map. from_dict() accepts
## only "" and the one file name, because the value arrives from the host peer.
@export var map_document: String = ""
@export var map_scale: Vector3 = Vector3.ONE
@export var map_offset: Vector3 = Vector3.ZERO

## Lighting configuration
@export_group("Lighting")
## Multiplier for all light intensities in the map's GLB file.
## Use 1.0 for GLBs exported with "Unitless" lighting mode in Blender.
## Use lower values (0.001 - 0.01) for GLBs exported with "Standard" lighting mode.
@export var light_intensity_scale: float = 1.0

## Environment configuration
@export_group("Environment")
## Environment preset name (e.g., "dungeon_dark", "outdoor_day", "tavern")
## Empty string means "use map defaults if available, otherwise PROPERTY_DEFAULTS".
## See EnvironmentPresets for available presets.
@export var environment_preset: String = ""
## The map's painted look (docs/systems/painter.md): {} for the default sheet and the preset's
## mood, or {"sheet": a painter sheet id ("" core), "mood": a sheet mood ("" the preset's,
## RenderStyle)}. Legacy saves carrying `"style"` are read cleanly and stripped on save.
@export var look: Dictionary = {}
## Optional overrides for specific environment properties
## Keys should match EnvironmentPresets property names (e.g., "ambient_light_energy", "fog_density")
## Colors should be Color objects or hex strings like "#ff0000"
@export var environment_overrides: Dictionary = {}

## A Look id (or "custom") derived from water.matching_look() every time
## to_dict() saves. Kept for older builds that only understand style names,
## and to seed water on levels saved before water_overrides existed
## (see seed_water_from_legacy_style()). Nothing applies this field directly:
## live water always goes through the full `water` resource via
## WaterGlbUtils.apply_water_settings(). See WaterPresets.
@export var water_style: String = "stylized"

## Full per-level water tuning, serialized under "water_overrides". water_style
## above is kept as the matching Look (or "custom") so older builds that only
## understand the two style names still get the closest look; a level with no
## "water_overrides" is seeded from its water_style in from_dict().
@export var water: WaterSettings = WaterSettings.default()

## Visual Effects (lo-fi shader)
@export_group("Effects")
## Lo-fi post-processing parameters. Serialized under the "lofi_overrides" key
## as a complete dictionary; older files with sparse dictionaries load with
## defaults for the missing keys. See resources/lofi_settings.gd.
@export var lofi: LofiSettings = LofiSettings.default()

## Weather effect intensities. Serialized under "weather_overrides". See
## resources/weather_settings.gd.
@export var weather: WeatherSettings = WeatherSettings.default()

## Wind-sway tuning per WindFoliage category. Serialized under
## "foliage_overrides". See resources/foliage_settings.gd.
@export var foliage: FoliageSettings = FoliageSettings.default()

## Typed visual configuration (sun and shadow). Levels saved before format version 1
## kept the sun in a flat sun_overrides dictionary; from_dict() migrates them
## on load. See resources/visual_settings.gd.
@export var visual_settings: VisualSettings = VisualSettings.default()

## Scale & Measurement
@export_group("Scale")
## Size of one grid cell in world units (meters), as measured in the loaded scene.
## Default 1.524 = 5 feet, the standard D&D/Pathfinder grid square.
## For maps authored at "1 unit = 1 square" convention, set to 1.0.
@export var grid_cell_size: float = DEFAULT_GRID_CELL_SIZE
## Unit label for distance display (e.g., "ft", "m", "in", "sq")
@export var display_unit: String = DEFAULT_DISPLAY_UNIT
## How many display units each grid cell represents (e.g., 5.0 for "5 ft per square")
@export var display_unit_per_cell: float = DEFAULT_DISPLAY_UNIT_PER_CELL

## Grid overlay & snapping
@export_group("Grid")
## Whether the grid overlay is visible by default when this level loads.
## Players can locally override with the G key.
@export var grid_visible: bool = false
## When true, dragged tokens snap to grid cell centers. GM-controlled.
@export var grid_snap_enabled: bool = true
## Auto-show the grid overlay while the measure tool is active.
@export var grid_show_on_measure: bool = true
## Auto-show the grid overlay while dragging a token.
@export var grid_show_on_drag: bool = true
## Grid line color (including alpha for opacity).
@export var grid_color: Color = Color(1.0, 1.0, 1.0, 0.0)
## XZ offset for aligning the grid to imported map geometry.
@export var grid_origin: Vector2 = Vector2.ZERO
## Grid type — currently only "square" is supported.
## Reserved for future hex support: "hex_flat", "hex_pointy".
@export var grid_type: String = "square"

## Where the session's party (the players' avatars, SessionParty) lands when this map is set
## out, when has_spawn_point; without one it lands at the camera's ground point. Optional and
## written only when set; authors have no tool for it yet.
@export_group("Party")
@export var has_spawn_point: bool = false
@export var spawn_point: Vector3 = Vector3.ZERO

## Token placements
@export_group("Tokens")
@export var token_placements: Array[TokenPlacement] = []

## Map annotations & numbered room/trap pins (G3). Stored sparsely in level.json when non-empty;
## GM-only entries are strictly stripped by NetworkManager.with_map_hashes() before network sync.
@export_group("Annotations")
@export var map_pins: Array[Dictionary] = []

## Director's Cut camera bookmarks & encounter scene beats (W1). Stored sparsely in level.json
## when non-empty; stripped from network level_dict payloads so GM staging secrets never leak.
@export_group("Director")
@export var camera_bookmarks: Array[Dictionary] = []
@export var scene_beats: Array[Dictionary] = []

## Content hash per map file (streaming variant id -> SHA-256 hex), filled only on a level
## the host broadcast (see MapFileHash). Never saved: not exported, and to_dict() writes it
## only when non-empty, which a level loaded from disk never is.
var map_hashes: Dictionary = {}


func _init() -> void:
	created_at = int(Time.get_unix_time_from_system())
	modified_at = created_at


## Absorb four legacy property names from pre-typed .tres levels: `sun_overrides`,
## `lofi_overrides`, `weather_overrides`, and `foliage_overrides`. Legacy .tres
## levels are loaded by ResourceLoader (see LevelManager.load_level()), which
## bypasses from_dict() and therefore the migration branch there, so without
## this hook their sun/lofi/weather/foliage configuration would be silently
## discarded and replaced by defaults -- and because format_version is
## @exported with a FORMAT_VERSION initializer, the object would still report
## itself as v1, leaving a later version-keyed migration no way to detect the
## loss. Water has no such branch: no build ever wrote a `water_overrides`
## property onto a .tres Resource (only into JSON, which goes through
## from_dict() and never reaches here), so a legacy .tres's water is seeded
## from its water_style instead -- see seed_water_from_legacy_style().
func _set(property: StringName, value: Variant) -> bool:
	if property == &"sun_overrides" and value is Dictionary:
		visual_settings = VisualSettings.new()
		visual_settings.sun = SunSettings.from_legacy(value)
		return true
	# Pre-typed .tres levels carry these three as Dictionaries; the JSON path goes
	# through from_dict() and never reaches here.
	if property == &"lofi_overrides" and value is Dictionary:
		lofi = LofiSettings.from_dict(value)
		return true
	if property == &"weather_overrides" and value is Dictionary:
		weather = WeatherSettings.from_dict(value)
		return true
	if property == &"foliage_overrides" and value is Dictionary:
		foliage = FoliageSettings.from_dict(value)
		return true
	return false


## Legacy .tres levels are loaded by ResourceLoader, which sets water_style
## directly and never runs from_dict(), so their water stays at the defaults
## while water_style still names the look they were saved with. A level saved
## by this build always has water_style == water.matching_look(), so a default
## water that disagrees with its style can only be such a legacy (or hand-edited)
## file; rebuild the water its style meant.
func seed_water_from_legacy_style() -> void:
	if water.to_dict() != WaterSettings.default().to_dict():
		return
	if water_style == water.matching_look():
		return
	water = WaterSettings.from_style(water_style)


## Add a new token placement
func add_token_placement(placement: TokenPlacement) -> void:
	token_placements.append(placement)
	_update_modified_time()


## Remove a token placement by ID
func remove_token_placement(placement_id: String) -> bool:
	for i in range(token_placements.size()):
		if token_placements[i].placement_id == placement_id:
			token_placements.remove_at(i)
			_update_modified_time()
			return true
	return false


## Get a token placement by ID
func get_token_placement(placement_id: String) -> TokenPlacement:
	for placement in token_placements:
		if placement.placement_id == placement_id:
			return placement
	return null


## Update a token placement
func update_token_placement(placement: TokenPlacement) -> void:
	for i in range(token_placements.size()):
		if token_placements[i].placement_id == placement.placement_id:
			token_placements[i] = placement
			_update_modified_time()
			return


func _update_modified_time() -> void:
	modified_at = int(Time.get_unix_time_from_system())


## Get the absolute path to the map file
## Handles both user:// (folder-based) and res:// (legacy) paths
func get_absolute_map_path() -> String:
	if map_path == "":
		return ""

	# If map_path is already absolute (res:// or user://), return as-is
	if map_path.begins_with("res://") or map_path.begins_with("user://"):
		return map_path

	# Otherwise, it's a relative path within the level folder
	if level_folder != "":
		return Paths.get_level_folder(level_folder) + map_path

	# No level folder set - can't resolve relative path
	return ""


## The absolute path of the map document, or "" when the level has none or no folder.
func get_absolute_map_document_path() -> String:
	if map_document == "" or level_folder == "":
		return ""
	return Paths.get_level_folder(level_folder) + map_document


## True when the level names at least one map file (a GLB, a document, or both).
func has_map() -> bool:
	return map_path != "" or map_document != ""


## Check if this level uses the new folder-based storage
func is_folder_based() -> bool:
	return level_folder != "" and not map_path.begins_with("res://")


## Create a duplicate of this level data
## Note: level_folder is NOT copied - duplicates need their own folder
func duplicate_level() -> LevelData:
	var new_level = LevelData.new()
	new_level.level_name = level_name + " (Copy)"
	new_level.level_description = level_description
	new_level.author = author
	new_level.level_folder = ""  # Duplicates need to be saved to a new folder
	new_level.format_version = format_version
	new_level.map_path = map_path
	new_level.map_document = map_document
	new_level.map_scale = map_scale
	new_level.map_offset = map_offset
	new_level.light_intensity_scale = light_intensity_scale
	new_level.environment_preset = environment_preset
	new_level.look = look.duplicate()
	new_level.environment_overrides = environment_overrides.duplicate()
	new_level.water_style = water_style
	new_level.water = water.copy_settings()
	new_level.lofi = lofi.copy_settings()
	new_level.weather = weather.copy_settings()
	new_level.foliage = foliage.copy_settings()
	new_level.visual_settings = visual_settings.copy_settings()
	new_level.grid_cell_size = grid_cell_size
	new_level.display_unit = display_unit
	new_level.display_unit_per_cell = display_unit_per_cell
	new_level.grid_visible = grid_visible
	new_level.grid_snap_enabled = grid_snap_enabled
	new_level.grid_show_on_measure = grid_show_on_measure
	new_level.grid_show_on_drag = grid_show_on_drag
	new_level.grid_color = grid_color
	new_level.grid_origin = grid_origin
	new_level.grid_type = grid_type

	for placement in token_placements:
		var new_placement = placement.duplicate()
		new_placement.placement_id = TokenPlacement._generate_id()
		new_level.token_placements.append(new_placement)

	for pin in map_pins:
		if pin is Dictionary:
			new_level.map_pins.append(pin.duplicate(true))

	for bm in camera_bookmarks:
		if bm is Dictionary:
			new_level.camera_bookmarks.append(bm.duplicate(true))

	for beat in scene_beats:
		if beat is Dictionary:
			new_level.scene_beats.append(beat.duplicate(true))

	return new_level


## Validate the level data
func validate() -> Array[String]:
	var errors: Array[String] = []

	if level_name.strip_edges() == "":
		errors.append("Level name is required")

	if not has_map():
		errors.append("Map file is required")
	if map_path != "":
		var absolute_path = get_absolute_map_path()
		if absolute_path == "":
			errors.append("Cannot resolve map path - level_folder may not be set")
		elif not _map_file_exists(absolute_path):
			errors.append("Map file does not exist: " + absolute_path)
	if map_document != "":
		var document_path := get_absolute_map_document_path()
		if document_path == "":
			errors.append("Cannot resolve map document path - level_folder may not be set")
		elif not FileAccess.file_exists(document_path):
			errors.append("Map document does not exist: " + document_path)

	for i in range(token_placements.size()):
		var placement = token_placements[i]
		if not placement.is_avatar() and (placement.pack_id == "" or placement.asset_id == ""):
			errors.append("Token %d has no asset assigned" % (i + 1))

	return errors


## Check if a map file exists (handles both res:// and user:// paths)
func _map_file_exists(path: String) -> bool:
	if path.begins_with("res://"):
		return ResourceLoader.exists(path)
	return FileAccess.file_exists(path)


## Convert to dictionary for network transmission
func to_dict() -> Dictionary:
	var placements_array: Array[Dictionary] = []
	for placement in token_placements:
		placements_array.append(placement.to_dict())

	var data := {
		"format_version": FORMAT_VERSION,
		"level_name": level_name,
		"level_description": level_description,
		"author": author,
		"created_at": created_at,
		"modified_at": modified_at,
		"level_folder": level_folder,
		"map_path": map_path,
		"map_document": map_document,
		"light_intensity_scale": light_intensity_scale,
		"environment_preset": environment_preset,
		"look": RenderStyle.sanitize_look(look),
		"environment_overrides": EnvironmentPresets.overrides_to_json(environment_overrides),
		"water_style": water.matching_look(),
		"water_overrides": water.to_dict(),
		"lofi_overrides": lofi.to_dict(),
		"weather_overrides": weather.to_dict(),
		"foliage_overrides": foliage.to_dict(),
		"visual_settings": visual_settings.to_dict(),
		"grid_cell_size": grid_cell_size,
		"display_unit": display_unit,
		"display_unit_per_cell": display_unit_per_cell,
		"grid_visible": grid_visible,
		"grid_snap_enabled": grid_snap_enabled,
		"grid_show_on_measure": grid_show_on_measure,
		"grid_show_on_drag": grid_show_on_drag,
		"grid_color": SerializationUtils.color_to_dict(grid_color),
		"grid_origin": {"x": grid_origin.x, "y": grid_origin.y},
		"grid_type": grid_type,
		"token_placements": placements_array,
	}
	if not map_hashes.is_empty():
		data[MapFileHash.HASHES_KEY] = map_hashes.duplicate()
	# Legacy (docs/ASSET_PIPELINE.md section 11): read, written only for a level that already
	# moves its map, never for an import or a new map, which sit at 1 unit = 1 m, floor Y = 0.
	if map_scale != Vector3.ONE:
		data["map_scale"] = SerializationUtils.vec3_to_dict(map_scale)
	if map_offset != Vector3.ZERO:
		data["map_offset"] = SerializationUtils.vec3_to_dict(map_offset)
	if has_spawn_point:
		data["spawn_point"] = SerializationUtils.vec3_to_dict(spawn_point)
	if not map_pins.is_empty():
		data["map_pins"] = sanitize_map_pins(map_pins)
	if not camera_bookmarks.is_empty():
		data["camera_bookmarks"] = sanitize_camera_bookmarks(camera_bookmarks)
	if not scene_beats.is_empty():
		data["scene_beats"] = sanitize_scene_beats(scene_beats)
	return data


## Create from dictionary (for network reception)
static func from_dict(data: Dictionary) -> LevelData:
	var level = LevelData.new()
	level.level_name = data.get("level_name", "Untitled Level")
	level.level_description = data.get("level_description", "")
	level.author = data.get("author", "")
	level.created_at = data.get("created_at", 0)
	level.modified_at = data.get("modified_at", 0)
	level.level_folder = data.get("level_folder", "")
	level.map_path = data.get("map_path", "")
	# Untrusted (the host sends this dict): only "no document" or the one document name.
	var document: Variant = data.get("map_document", "")
	if document is String and document == Paths.LEVEL_MAP_DOCUMENT_NAME:
		level.map_document = document
	elif document is String and document == "":
		level.map_document = ""
	else:
		push_warning("LevelData: ignoring unexpected map_document value '%s'" % str(document))
	level.map_hashes = MapFileHash.sanitize(data.get(MapFileHash.HASHES_KEY, {}))

	level.map_scale = SerializationUtils.dict_to_vec3(data.get("map_scale", {}), Vector3.ONE)
	level.map_offset = SerializationUtils.dict_to_vec3(data.get("map_offset", {}))
	var spawn: Variant = spawn_point_from(data.get("spawn_point"))
	level.has_spawn_point = spawn is Vector3
	level.spawn_point = spawn if spawn is Vector3 else Vector3.ZERO

	level.light_intensity_scale = data.get("light_intensity_scale", 1.0)
	level.environment_preset = EnvironmentPresets.sanitize_preset_name(
		data.get("environment_preset", "")
	)
	# Untrusted like the rest: only plain sheet/mood strings survive (legacy "style" stripped,
	# and legacy season-bearing presets like arctic/desert migrate silently into look["mood"]).
	level.look = RenderStyle.migrate_legacy_look(data.get("look", {}), level.environment_preset)
	level.environment_overrides = EnvironmentPresets.overrides_from_json(
		data.get("environment_overrides", {})
	)
	level.water_style = data.get("water_style", "stylized")
	if data.has("water_overrides"):
		level.water = WaterSettings.from_dict(data["water_overrides"])
	else:
		# Pre-water-pane level: rebuild the water its style name meant.
		level.water = WaterSettings.from_style(level.water_style)
	# Keep the in-memory value in step with what to_dict() would write, so it
	# never disagrees with the water it was just seeded or restored from.
	level.water_style = level.water.matching_look()
	level.lofi = LofiSettings.from_dict(data.get("lofi_overrides", {}))
	level.weather = WeatherSettings.from_dict(data.get("weather_overrides", {}))
	level.foliage = FoliageSettings.from_dict(data.get("foliage_overrides", {}))
	# Schema migration. A missing format_version means the level predates
	# versioning, so its sun lives in the legacy flat sun_overrides dictionary.
	# SunSettings.from_legacy() reproduces the exact light state the pre-versioning runtime
	# produced -- see tests/unit/test_sun_settings_migration.gd.
	level.format_version = FORMAT_VERSION
	if int(data.get("format_version", 0)) >= 1:
		var visual_raw: Variant = data.get("visual_settings", {})
		level.visual_settings = (
			VisualSettings.from_dict(visual_raw)
			if visual_raw is Dictionary
			else VisualSettings.default()
		)
	else:
		var legacy_raw: Variant = data.get("sun_overrides", {})
		level.visual_settings = VisualSettings.new()
		level.visual_settings.sun = SunSettings.from_legacy(
			legacy_raw if legacy_raw is Dictionary else {}
		)

	level.grid_cell_size = data.get("grid_cell_size", DEFAULT_GRID_CELL_SIZE)
	level.display_unit = data.get("display_unit", DEFAULT_DISPLAY_UNIT)
	level.display_unit_per_cell = data.get("display_unit_per_cell", DEFAULT_DISPLAY_UNIT_PER_CELL)
	level.grid_visible = data.get("grid_visible", false)
	level.grid_snap_enabled = data.get("grid_snap_enabled", true)
	level.grid_show_on_measure = data.get("grid_show_on_measure", true)
	level.grid_show_on_drag = data.get("grid_show_on_drag", true)
	var gc = data.get("grid_color", {})
	if gc is Dictionary and not gc.is_empty():
		level.grid_color = SerializationUtils.dict_to_color(gc, Color(1.0, 1.0, 1.0, 0.0))
	var go = data.get("grid_origin", {})
	if go is Dictionary and not go.is_empty():
		level.grid_origin = Vector2(go.get("x", 0.0), go.get("y", 0.0))
	level.grid_type = data.get("grid_type", "square")

	level.token_placements.clear()
	var placements_data = data.get("token_placements", [])
	for placement_data in placements_data:
		if placement_data is Dictionary:
			level.token_placements.append(TokenPlacement.from_dict(placement_data))

	level.map_pins = sanitize_map_pins(data.get("map_pins", []))
	level.camera_bookmarks = sanitize_camera_bookmarks(data.get("camera_bookmarks", []))
	level.scene_beats = sanitize_scene_beats(data.get("scene_beats", []))

	return level


## Sanitizes an untrusted array of map pin dicts (pure primitive validation; keeps LevelData off
## any extra start-up boot-graph classes). Caps count at 128 and coordinate bounds at 4096 m.
static func sanitize_map_pins(raw: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not raw is Array:
		return out
	const ALLOWED_CATS: PackedStringArray = ["room", "trap", "clue", "quest", "secret"]
	for entry in raw as Array:
		if out.size() >= 128:
			break
		if not entry is Dictionary:
			continue
		var d := entry as Dictionary
		var id_v: Variant = d.get("id", "")
		if not id_v is String:
			continue
		var pin_id := (id_v as String).strip_edges().left(48)
		if pin_id.is_empty():
			continue
		var pos_dict: Variant = d.get("position", null)
		var px := 0.0
		var py := 0.0
		var pz := 0.0
		if pos_dict is Vector3:
			var pv := pos_dict as Vector3
			if not (is_finite(pv.x) and is_finite(pv.y) and is_finite(pv.z)):
				continue
			px = pv.x
			py = pv.y
			pz = pv.z
		elif pos_dict is Dictionary:
			var pd := pos_dict as Dictionary
			var xv: Variant = pd.get("x", null)
			var yv: Variant = pd.get("y", null)
			var zv: Variant = pd.get("z", null)
			if not (
				(xv is float or xv is int)
				and (yv is float or yv is int)
				and (zv is float or zv is int)
			):
				continue
			px = float(xv)
			py = float(yv)
			pz = float(zv)
			if not (is_finite(px) and is_finite(py) and is_finite(pz)):
				continue
		else:
			continue
		if absf(px) > 4096.0 or absf(py) > 4096.0 or absf(pz) > 4096.0:
			continue
		var cat_v: Variant = d.get("category", "room")
		var cat := (
			String(cat_v) if cat_v is String and ALLOWED_CATS.has(cat_v as String) else "room"
		)
		var title_v: Variant = d.get("title", "")
		var title := (title_v as String).strip_edges().left(64) if title_v is String else ""
		var body_v: Variant = d.get("body", "")
		var body := (body_v as String).strip_edges().left(512) if body_v is String else ""
		var num_v: Variant = d.get("number", 0)
		var num := clampi(int(num_v), 0, 999) if (num_v is int or num_v is float) else 0
		var gm_v: Variant = d.get("gm_only", false)
		var gm_only := bool(gm_v) if gm_v is bool else false
		var aname_v: Variant = d.get("author_name", "")
		var aname := (aname_v as String).strip_edges().left(40) if aname_v is String else ""
		(
			out
			. append(
				{
					"id": pin_id,
					"position": {"x": px, "y": py, "z": pz},
					"title": title,
					"body": body,
					"category": cat,
					"number": num,
					"gm_only": gm_only,
					"author_name": aname,
				}
			)
		)
	return out


## In-place strips every `gm_only: true` pin from a serialized level dictionary before network
## broadcast to Players.
static func strip_gm_only_pins_from_dict(level_dict: Dictionary) -> void:
	if not level_dict.has("map_pins"):
		return
	var sanitized := sanitize_map_pins(level_dict.get("map_pins", []))
	var public_pins: Array[Dictionary] = []
	for p in sanitized:
		if not bool(p.get("gm_only", false)):
			p["gm_only"] = false
			public_pins.append(p)
	if public_pins.is_empty():
		level_dict.erase("map_pins")
	else:
		level_dict["map_pins"] = public_pins


## Sanitizes an untrusted array of Director's Cut camera bookmark dicts (pure primitive validation
## so LevelData stays off extra start-up boot-graph scripts). Caps at 32 entries and 4096 m bounds.
static func sanitize_camera_bookmarks(raw: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not raw is Array:
		return out
	const ALLOWED_MODES: PackedStringArray = ["ortho", "perspective", "eye"]
	for entry in raw as Array:
		if out.size() >= 32:
			break
		if not entry is Dictionary:
			continue
		var d := entry as Dictionary
		var id_v: Variant = d.get("id", "")
		if not id_v is String:
			continue
		var bid := (id_v as String).strip_edges().left(48)
		if bid.is_empty():
			continue
		var mode_v: Variant = d.get("mode", "ortho")
		var mode := (
			(mode_v as String).strip_edges().to_lower()
			if mode_v is String and ALLOWED_MODES.has((mode_v as String).strip_edges().to_lower())
			else "ortho"
		)
		var target := _sanitize_bounded_vec3_dict(d.get("target", {"x": 0.0, "y": 0.0, "z": 0.0}))
		if target.is_empty():
			continue
		var eye_pos := _sanitize_bounded_vec3_dict(d.get("eye_pos", target))
		if eye_pos.is_empty():
			continue
		var label_v: Variant = d.get("label", "View")
		var lbl := (label_v as String).strip_edges().left(64) if label_v is String else "View"
		if lbl.is_empty():
			lbl = "View"
		var yaw := _finite_float(d.get("yaw", 45.0), 45.0)
		var pitch_min := -35.0 if mode == "eye" else 21.6
		var pitch_max := 60.0 if mode == "eye" else 90.0
		var pitch := clampf(
			_finite_float(d.get("pitch", 6.0 if mode == "eye" else 21.6), 21.6),
			pitch_min,
			pitch_max
		)
		(
			out
			. append(
				{
					"id": bid,
					"label": lbl,
					"mode": mode,
					"target": target,
					"eye_pos": eye_pos,
					"yaw": fposmod(yaw, 360.0),
					"pitch": pitch,
					"ortho_size":
					clampf(_finite_float(d.get("ortho_size", 14.0), 14.0), 1.0, 1024.0),
					"distance": clampf(_finite_float(d.get("distance", 21.5), 21.5), 0.5, 4096.0),
					"fov": clampf(_finite_float(d.get("fov", 60.0), 60.0), 40.0, 75.0),
					"transition_sec":
					clampf(_finite_float(d.get("transition_sec", 1.2), 1.2), 0.0, 5.0),
				}
			)
		)
	return out


## Sanitizes an untrusted array of custom Scene Beat dicts (pure primitive validation; caps at 24).
static func sanitize_scene_beats(raw: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not raw is Array:
		return out
	const ALLOWED_MUSIC: PackedStringArray = ["", "day", "dusk", "night", "storm", "none"]
	const ALLOWED_SFX: PackedStringArray = ["", "sfx_thunder"]
	for entry in raw as Array:
		if out.size() >= 24:
			break
		if not entry is Dictionary:
			continue
		var d := entry as Dictionary
		var id_v: Variant = d.get("id", "")
		if not id_v is String:
			continue
		var bid := (id_v as String).strip_edges().left(48)
		if bid.is_empty():
			continue
		var label_v: Variant = d.get("label", "Scene Beat")
		var lbl := (label_v as String).strip_edges().left(64) if label_v is String else "Scene Beat"
		if lbl.is_empty():
			lbl = "Scene Beat"
		var preset := EnvironmentPresets.sanitize_preset_name(str(d.get("mood_preset", "")))
		var look_v: Variant = d.get("look", {})
		var beat_look := RenderStyle.sanitize_look(look_v if look_v is Dictionary else {})
		var sun_v: Variant = d.get("sun_state", {})
		var sun_dict := _sanitize_sun_state_dict(sun_v)
		var sky_v: Variant = d.get("sky_state", {})
		var sky_dict := EnvironmentPresets.overrides_to_json(
			EnvironmentPresets.overrides_from_json(sky_v if sky_v is Dictionary else {})
		)
		var weather_v: Variant = d.get("weather_state", {})
		var weather_dict := _sanitize_weather_state_dict(weather_v)
		var music_v: Variant = d.get("music_track", "")
		var music_s := (music_v as String).strip_edges().to_lower() if music_v is String else ""
		if not ALLOWED_MUSIC.has(music_s):
			music_s = ""
		var sfx_v: Variant = d.get("sfx_cue", "")
		var sfx_s := (sfx_v as String).strip_edges().to_lower() if sfx_v is String else ""
		if not ALLOWED_SFX.has(sfx_s):
			sfx_s = ""
		var bm_v: Variant = d.get("bookmark_id", "")
		var bm_id := (bm_v as String).strip_edges().left(48) if bm_v is String else ""
		var reveal_v: Variant = d.get("reveal_token_ids", [])
		var reveals: Array[String] = []
		if reveal_v is Array:
			for item in reveal_v as Array:
				if reveals.size() >= 64:
					break
				if item is String:
					var tid := (item as String).strip_edges().left(128)
					if not tid.is_empty() and not reveals.has(tid):
						reveals.append(tid)
		var show_cam_v: Variant = d.get("show_table_camera", true)
		var show_cam := bool(show_cam_v) if show_cam_v is bool else true
		(
			out
			. append(
				{
					"id": bid,
					"label": lbl,
					"mood_preset": preset,
					"look": beat_look,
					"sun_state": sun_dict,
					"sky_state": sky_dict,
					"weather_state": weather_dict,
					"music_track": music_s,
					"sfx_cue": sfx_s,
					"bookmark_id": bm_id,
					"reveal_token_ids": reveals,
					"show_table_camera": show_cam,
				}
			)
		)
	return out


## Strips GM-only Director's Cut bookmarks and scene beats (which contain ambush reveal_token_ids)
## from a serialized level_dict before broadcasting it to Players.
static func strip_gm_only_director_data_from_dict(level_dict: Dictionary) -> void:
	level_dict.erase("camera_bookmarks")
	level_dict.erase("scene_beats")


static func _finite_float(raw: Variant, fallback: float) -> float:
	if not (raw is float or raw is int):
		return fallback
	var f := float(raw)
	return f if is_finite(f) else fallback


static func _sanitize_sun_state_dict(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return SunSettings.default().to_dict()
	var d := raw as Dictionary
	var clean := {}
	var mode_v: Variant = d.get("mode", "auto")
	if mode_v is String and (mode_v as String) in ["auto", "on", "off"]:
		clean["mode"] = mode_v as String
	for key: String in [
		"azimuth_degrees",
		"elevation_degrees",
		"energy",
		"softness",
		"shadow_darkness",
		"time_of_day",
	]:
		var v: Variant = d.get(key, null)
		if (v is float or v is int) and is_finite(float(v)):
			clean[key] = float(v)
	var sh_v: Variant = d.get("shadows_enabled", null)
	if sh_v is bool:
		clean["shadows_enabled"] = sh_v
	var col_v: Variant = d.get("color", null)
	if col_v is Color or (col_v is String and (col_v as String).begins_with("#")):
		clean["color"] = col_v
	var s := SunSettings.from_dict(clean)
	s.azimuth_degrees = fposmod(s.azimuth_degrees, 360.0)
	s.elevation_degrees = clampf(s.elevation_degrees, -90.0, 90.0)
	s.energy = clampf(s.energy, 0.0, 8.0)
	s.softness = clampf(s.softness, 0.0, 15.0)
	s.shadow_darkness = clampf(s.shadow_darkness, 0.0, 1.0)
	s.time_of_day = clampf(s.time_of_day, 0.0, 24.0)
	return s.to_dict()


static func _sanitize_weather_state_dict(raw: Variant) -> Dictionary:
	if not raw is Dictionary:
		return WeatherSettings.default().to_dict()
	var d := raw as Dictionary
	var clean := {}
	for key: String in WeatherSettings.KEYS:
		var v: Variant = d.get(key, null)
		if (v is float or v is int) and is_finite(float(v)):
			clean[key] = float(v)
	var w := WeatherSettings.from_dict(clean)
	w.rain_intensity = clampf(w.rain_intensity, 0.0, 1.0)
	w.snow_intensity = clampf(w.snow_intensity, 0.0, 1.0)
	w.fog_intensity = clampf(w.fog_intensity, 0.0, 1.0)
	w.wind_intensity = clampf(w.wind_intensity, 0.0, 1.0)
	w.wind_seed = clampf(w.wind_seed, 0.0, 16777215.0)
	if w.wind_direction_deg < 0.0:
		w.wind_direction_deg = WeatherSettings.WIND_DIRECTION_AUTO
	else:
		w.wind_direction_deg = fposmod(w.wind_direction_deg, 360.0)
	return w.to_dict()


static func _sanitize_bounded_vec3_dict(raw: Variant) -> Dictionary:
	var x := 0.0
	var y := 0.0
	var z := 0.0
	if raw is Vector3:
		var v := raw as Vector3
		x = v.x
		y = v.y
		z = v.z
	elif raw is Dictionary:
		var d := raw as Dictionary
		var xv: Variant = d.get("x", null)
		var yv: Variant = d.get("y", null)
		var zv: Variant = d.get("z", null)
		if not (
			(xv is float or xv is int) and (yv is float or yv is int) and (zv is float or zv is int)
		):
			return {}
		x = float(xv)
		y = float(yv)
		z = float(zv)
	else:
		return {}
	if not (is_finite(x) and is_finite(y) and is_finite(z)):
		return {}
	if absf(x) > 4096.0 or absf(y) > 4096.0 or absf(z) > 4096.0:
		return {}
	return {"x": x, "y": y, "z": z}


## The spawn point a level dictionary holds ({"x", "y", "z"}, each a finite number), or null
## when it has none or it is malformed (a level dictionary from the host is untrusted). Pure.
static func spawn_point_from(raw: Variant) -> Variant:
	if not raw is Dictionary:
		return null
	var axes: Array[float] = []
	for axis in ["x", "y", "z"]:
		var value: Variant = (raw as Dictionary).get(axis)
		if not (value is float or value is int) or not is_finite(float(value)):
			return null
		axes.append(float(value))
	return Vector3(axes[0], axes[1], axes[2])
