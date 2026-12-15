extends RefCounted

## The implementation of tools/export_core_structures.gd, which loads this script only once the
## autoloads exist (a `--script` main script compiles before they do, and every script that names
## one, `Wind` for instance, then fails to compile, StructureGeometry among them, with its static
## initializers never run: `textured` would read false and nine houses pin at ten times the
## triangles; docs/systems/structures.md "Determinism"). `run` takes the SceneTree to quit.
##
## Headless: writes the `structures/` kind of the core library: the starter recipes as
## `structures/<id>.structure.json` (procgen's ProcgenRecipes documents, unmodified), the index
## `structures/index.json` and `structures/pins.txt` (one line per structure, the digest of what
## tt-sim's pipeline builds at the fixed footprint and seed). The files are DATA committed in the
## core-library repo; this tool is how they were made and how a change to a recipe or to the
## pipeline is re-pinned on purpose.
##
##   godot --headless --path D:/dev/tabletop/tt-sim
##       --script res://tools/export_core_structures.gd --
##       --out D:/dev/tabletop/core-library [--check 1]
##
## --check 1 writes nothing and exits 1 when a file on disk differs from what the tool makes.
## pins.txt lines: `<id> <pipeline digest> <triangles> <procgen digest>`. The pipeline digest is
## StructureGeometry.digest_of (the surfaces split by material role, what a host reads), the
## procgen digest ProcgenBuildingCases.digest (procgen's raw surfaces). The footprint is a 6 by 4 m
## rectangle centered on the origin of a flat 20 by 20 cell map, the seed 5, `textured` on, the
## same inputs as tests/fixtures/structure_digests.txt.
##
## The starter set is data, in two scripts beside this one: core_starters_town.gd (its STARTERS
## documents every key) and core_starters_world.gd. `_starters` joins them in index order.

const TownStarters = preload("res://tools/core_starters_town.gd")
const WorldStarters = preload("res://tools/core_starters_world.gd")
const PIN_SEED := 5
## The props' pins (one line per prop and draw seed), beside pins.txt, which keeps its lines for the
## placeable structures only.
const PROP_PINS_FILE := "structures/prop_pins.txt"
## The starters' default `wonk` (0..1).
const HANDMADE_WONK := 0.7


func run(tree: SceneTree) -> void:
	var args := _args()
	var out_dir := String(args.get("out", ""))
	if out_dir == "":
		printerr("--out <core-library folder> is required")
		tree.quit(2)
		return
	var check := String(args.get("check", "")) in ["1", "true"]
	var made := _make()
	var problems := 0
	for relative: String in made["files"]:
		var path := out_dir.path_join(relative)
		var text := String(made["files"][relative])
		if check:
			var have := FileAccess.get_file_as_string(path).replace("\r\n", "\n")
			if have != text:
				printerr("differs: %s" % relative)
				problems += 1
			continue
		DirAccess.make_dir_recursive_absolute(path.get_base_dir())
		var file := FileAccess.open(path, FileAccess.WRITE)
		if file == null:
			printerr("cannot write %s" % path)
			tree.quit(2)
			return
		file.store_string(text)
		file.close()
	for line: String in made["pins"]:
		print(line)
	for warning: String in made["warnings"]:
		printerr("warning: " + warning)
	print("%d files %s" % [(made["files"] as Dictionary).size(), "checked" if check else "written"])
	tree.quit(1 if problems > 0 else 0)


## The whole starter set in index order: the town starters, then the world starters.
func _starters() -> Array[Dictionary]:
	var all: Array[Dictionary] = []
	all.append_array(TownStarters.STARTERS)
	all.append_array(WorldStarters.STARTERS)
	return all


## {files: {library-relative path: text}, pins: [line], warnings: [text]}. The pins are built with
## `textured` on whatever the process had it at (the pins' definition), which is put back after.
func _make() -> Dictionary:
	var was_textured := StructureGeometry.textured
	StructureGeometry.textured = true
	var made := _make_with_textured_on()
	StructureGeometry.textured = was_textured
	return made


func _make_with_textured_on() -> Dictionary:
	var files := {}
	var warnings: Array[String] = []
	var entries: Array = []
	var texts := {}
	var starters := _starters()
	for starter in starters:
		var id := String(starter["id"])
		var style := _style_of(starter)
		var doc := _document_of_starter(starter, style)
		var text := doc.to_json()
		# The shipped recipes are procgen's builders with glazing on (a pane in every window, a leaf
		# in every door), so they differ from procgen's committed `recipes/` files by that node.
		files[LibraryStructures.recipe_path(id)] = text
		texts["core:" + id] = text
		var declares_textured := false
		for entry in doc.interface:
			declares_textured = declares_textured or String(entry.get("name", "")) == "textured"
		var size: Dictionary = style.get("size", {})
		var round_spec := _round_spec(starter)
		if not round_spec.is_empty():
			var rmax: float = round_spec["radius_max"]
			size = {
				"default": [2.0 * float(round_spec["radius"]), 2.0 * float(round_spec["radius"])],
				"min_side": 2.0 * float(round_spec["radius_min"]),
				"max_side": 2.0 * rmax,
				"max_area": 4.0 * rmax * rmax,
			}
		(
			entries
			. append(
				_with_sides(
					{
						"id": id,
						"name": starter["name"],
						"family": starter["family"],
						"variant": starter["variant"],
						"tags": _tags_of(starter, style),
						"file": LibraryStructures.recipe_path(id),
						"default_size_m": size.get("default", [6, 4]),
						"min_side_m":
						starter.get(
							"min_side_m", size.get("min_side", LibraryStructures.DEFAULT_MIN_SIDE_M)
						),
						"max_side_m":
						starter.get(
							"max_side_m", size.get("max_side", LibraryStructures.DEFAULT_MAX_SIDE_M)
						),
						"max_area_m2":
						starter.get(
							"max_area_m2",
							size.get("max_area", LibraryStructures.DEFAULT_MAX_AREA_M2)
						),
						"plans":
						[StructurePlacement.ROUND_PLAN] if not round_spec.is_empty() else ["rect"],
						"expose": _exposed(starter, style, doc),
						"textured": declares_textured,
						"thumb": LibraryStructures.thumb_path(id),
					},
					round_spec
				)
			)
		)
	var prop_rows: Array[Dictionary] = []
	for prop_name in ProcgenProps.NAMES:
		var prop_style := ProcgenPropStyles.named(prop_name)
		var prop_entry := _prop_entry(prop_name, prop_style)
		entries.append(prop_entry)
		prop_rows.append(prop_entry)
		for k in LibraryStructures.PROP_VARIANTS:
			var prop_text := ProcgenPropStyles.document(prop_style, k).to_json()
			files[LibraryStructures.variant_path(prop_name, k)] = prop_text
			texts["core:" + LibraryStructures.variant_id(prop_name, k)] = prop_text
	files[LibraryStructures.INDEX_FILE] = LibraryStructures.index_text(entries)
	StructureRecipes.resolver = func(ref: String) -> Dictionary:
		return {"text": texts[ref]} if texts.has(ref) else {}
	_serve_props(files, warnings)
	var rows := {}
	for entry: Dictionary in entries:
		rows[String(entry["id"])] = entry
	var pins: Array[String] = []
	var doc := MapDocument.create_flat(Vector2i(20, 20), "grass", "v", 9)
	for starter in starters:
		var ref := "core:" + String(starter["id"])
		var plan := _pin_plan_of(starter, rows[String(starter["id"])] as Dictionary)
		var parts := StructureGeometry.build_one(doc, Structure.make(1, ref, plan, PIN_SEED))
		if String(parts["problem"]) != "":
			warnings.append("%s: %s" % [ref, parts["problem"]])
		pins.append(
			(
				"%s %s %d %s"
				% [
					starter["id"],
					StructureGeometry.digest_of(parts),
					StructureGeometry.triangle_count(parts),
					_raw_digest(doc, ref, plan)
				]
			)
		)
	files[LibraryStructures.PINS_FILE] = "\n".join(pins) + "\n"
	# The props' pins: one line per prop and draw seed, `<id> <seed> <digest> <triangles> <procgen
	# digest>`, built at the prop's own default footprint (ProcgenProps.footprint) and PIN_SEED.
	var prop_pins: Array[String] = []
	# The footprint is the SERVED row's, what the game and the tests read back: the reader clamps a
	# default size into the entry's side limits (yard_gate: 0.4 m deep in the style, 0.5 m served),
	# so the style's own `entry` would pin a footprint nobody builds.
	var served := {}
	for row: Dictionary in LibraryStructureStore.props("core"):
		served[String(row["id"])] = row
	for entry: Dictionary in prop_rows:
		var size_m: Array = (served[String(entry["id"])] as Dictionary)["default_size_m"]
		var prop_plan := ProcgenProps.footprint(Vector2(float(size_m[0]), float(size_m[1])))
		for k in LibraryStructures.PROP_VARIANTS:
			var prop_ref := "core:" + LibraryStructures.variant_id(String(entry["id"]), k)
			var parts := StructureGeometry.build_one(doc, Structure.make(1, prop_ref, prop_plan, PIN_SEED))
			if String(parts["problem"]) != "":
				warnings.append("%s: %s" % [prop_ref, parts["problem"]])
			prop_pins.append(
				(
					"%s %d %s %d %s"
					% [
						entry["id"],
						k,
						StructureGeometry.digest_of(parts),
						StructureGeometry.triangle_count(parts),
						_raw_digest(doc, prop_ref, prop_plan)
					]
				)
			)
	files[PROP_PINS_FILE] = "\n".join(prop_pins) + "\n"
	pins.append_array(prop_pins)
	LibraryStructureStore.clear()
	StructureRecipes.resolver = Callable()
	return {"files": files, "pins": pins, "warnings": warnings}


## The index entry of built-in prop `prop_name` from its `style` (ProcgenPropStyles.named): the
## style's own size, clearance, slots, collision hint and tint; the tags `prop`, `prop/<name>`, the
## style's and the slots.
static func _prop_entry(prop_name: String, style: Dictionary) -> Dictionary:
	var size: Dictionary = style.get("size", {})
	var tags: Array = ["prop", "prop/" + prop_name]
	for tag: Variant in (style.get("tags", []) as Array) + (style.get("slots", []) as Array):
		if tags.size() < LibraryStructures.MAX_TAGS and not tag in tags:
			tags.append(tag)
	return {
		"id": prop_name,
		"name": style.get("label", prop_name),
		"family": ProcgenStructureIndex.PROP,
		"variant": "",
		"tags": tags,
		"file": LibraryStructures.recipe_path(prop_name),
		"default_size_m": size.get("default", [1.0, 1.0]),
		"min_side_m": size.get("min_side", 0.5),
		"max_side_m": size.get("max_side", 4.0),
		"max_area_m2": size.get("max_area", 12.0),
		"plans": [ProcgenStructureIndex.PROP],
		"expose": [],
		"textured": false,
		"thumb": LibraryStructures.thumb_path(prop_name),
		"slots": style.get("slots", []),
		"radius_m": style.get("radius_m", 0.5),
		"blocks": style.get("blocks", "none"),
		"tint": style.get("tint", "none"),
	}


## Serves the made structures index and recipes through the real reader and the store (as the
## registry would), so the prop plan rules see a prop row; reader warnings are export warnings.
static func _serve_props(files: Dictionary, warnings: Array[String]) -> void:
	var recipes := {}
	for relative: String in files:
		var is_recipe := relative.ends_with(LibraryStructures.RECIPE_SUFFIX)
		if relative.begins_with(LibraryStructures.DIR) and is_recipe:
			recipes[relative.get_file()] = files[relative]
	var read := {"warnings": [] as Array[String]}
	var raw := {"index": files[LibraryStructures.INDEX_FILE], "recipes": recipes}
	LibraryStructures.read(raw, [], false, read)
	for warning: String in read["warnings"]:
		warnings.append("reader: " + warning)
	var sources := {"structures": raw}
	LibraryStructureStore.begin()
	LibraryStructureStore.register(
		{
			"id": "core",
			"folder": "",
			"read": read,
			"structure_texts": LibraryStructureStore.texts_of(sources, read),
		}
	)
	LibraryStructureStore.publish()


## The ProcgenRecipes document of starter recipe `spec` (see TownStarters.STARTERS), with glazing,
## the ridge choice and the handmade look on (ProcgenRecipes.building's last three arguments; the
## named builders do not pass them). The handmade look is the starter set's default:
## `wonk` (default 0.7) for every starter, `fringe` (the ragged thatch edge, meters)
## only where the recipe names it, on the timber gable cottages.
func _document_of(spec: Dictionary) -> PlantGraphDocument:
	var trim: Array = []
	match String(spec.get("trim", "")):
		"townhouse":
			trim = ProcgenRecipes.TOWNHOUSE_TRIM
		"cottage":
			trim = ProcgenRecipes.COTTAGE_TRIM
	var doc := ProcgenRecipes.building(
		String(spec["roof"]),
		String(spec["walls"]),
		String(spec["style"]),
		trim,
		spec["furniture"] as Array,
		true,
		true,
		true
	)
	_set_default(doc, "wonk", float(spec.get("wonk", HANDMADE_WONK)))
	for key: String in ["height", "chimneys", "ridge", "window_width", "fringe"]:
		if spec.has(key):
			_set_default(doc, key, float(spec[key]))
	return doc


## What a round starter is made for: {"sides", "radius", "radius_min", "radius_max"} (meters), the
## kind's ProcgenRecipesRound.info with the starter's own keys over it; {} for any other starter.
static func _round_spec(starter: Dictionary) -> Dictionary:
	if not starter.has("round"):
		return _round_style_spec(starter)
	var spec: Dictionary = starter["round"]
	var info: Dictionary = ProcgenRecipesRound.info(String(spec.get("kind", "")))
	var out := {
		"sides": int(spec.get("sides", info.get("sides", 8))),
		"radius": float(spec.get("radius", info.get("radius", 3.0))),
		"radius_min": float(spec.get("radius_min", info.get("radius_min", 2.0))),
		"radius_max": float(spec.get("radius_max", info.get("radius_max", 5.0))),
	}
	return out


## The round spec of a starter whose building STYLE has a `round` key (the toon lab and lighthouse):
## the corner count is that of ProcgenRecipesToon.footprint(style), the radius the style's own, and
## the limits half its size range. {} for any other starter.
static func _round_style_spec(starter: Dictionary) -> Dictionary:
	if not starter.has("bundle"):
		return {}
	var style := ProcgenBuildingStyles.named(String(starter["bundle"]))
	var polygon := ProcgenRecipesToon.footprint(style)
	if polygon.is_empty():
		return {}
	var size: Dictionary = style.get("size", {})
	var radius: float = float((style["round"] as Dictionary).get("radius", 3.0))
	return {
		"sides": polygon.size(),
		"radius": radius,
		"radius_min": float(size.get("min_side", 2.0 * radius * 0.6)) * 0.5,
		"radius_max": float(size.get("max_side", 2.0 * radius * 1.6)) * 0.5,
	}


## The footprint the starter is pinned at: the fixed 6 by 4 m rectangle, or a round starter's own
## regular polygon at its default radius (turn 0), or for a row whose least side is 8 m or more (the
## courtyards, which show the plain building under their 9 by 8 m minimum) its default rectangle.
## `row` is the starter's index entry (StructurePlacement.pin_plan decides).
func _pin_plan_of(starter: Dictionary, row: Dictionary) -> PackedVector2Array:
	var round_spec := _round_spec(starter)
	if round_spec.is_empty():
		return StructurePlacement.pin_plan(row)
	return StructurePlacement.round_plan(
		Vector2.ZERO, float(round_spec["radius"]), 0.0, int(round_spec["sides"])
	)


## The building style a starter is a draw of ({} for a starter written as a `recipe`).
static func _style_of(starter: Dictionary) -> Dictionary:
	if not starter.has("bundle"):
		return {}
	var style := ProcgenBuildingStyles.named(String(starter["bundle"]))
	if starter.has("kit_index"):
		# One of the style's kit patches, always drawn.
		var kit: Array = style.get("kit", [])
		style["kit"] = [[(kit[int(starter["kit_index"])] as Array)[0], 1]]
	return _merged(style, starter.get("style_patch", {}) as Dictionary)


## `patch` laid over `base`: dictionaries merge key by key, anything else (an array too) replaces.
static func _merged(base: Dictionary, patch: Dictionary) -> Dictionary:
	var out := base.duplicate(true)
	for key: String in patch:
		if out.get(key) is Dictionary and patch[key] is Dictionary:
			out[key] = _merged(out[key] as Dictionary, patch[key] as Dictionary)
		else:
			out[key] = patch[key]
	return out


## `entry` with the `sides` key of a round starter (its `round_spec`, empty for a rectangle).
static func _with_sides(entry: Dictionary, round_spec: Dictionary) -> Dictionary:
	if round_spec.is_empty():
		return entry
	var out := entry.duplicate()
	out["sides"] = int(round_spec["sides"])
	return out


## The tags of `starter`: its own, else its style's and `regional` (StreetSplit.REGIONAL_TAG: a
## street's generic lots do not pick a regional style).
static func _tags_of(starter: Dictionary, style: Dictionary) -> Array:
	var round_spec := _round_spec(starter)
	if not round_spec.is_empty():
		# A round plan is never a street's lot (its lots are rectangles) and belongs to a region.
		var tags: Array = (starter.get("tags", style.get("tags", [])) as Array).duplicate()
		for extra: String in [StructurePlacement.ROUND_PLAN, StreetSplit.REGIONAL_TAG]:
			if not extra in tags:
				tags.append(extra)
		return tags
	if starter.has("tags"):
		return starter["tags"]
	var tags: Array = (style.get("tags", []) as Array).duplicate()
	for gone: Variant in starter.get("tags_drop", []) as Array:
		tags.erase(gone)
	for extra: Variant in starter.get("tags_add", []) as Array:
		if not extra in tags:
			tags.append(extra)
	if starter.has("bundle"):
		tags.append(StreetSplit.REGIONAL_TAG)
	return tags


## The recipe document of `starter`: a seeded draw of its style (`bundle`, `seed`, `overrides`), or
## the builder's document of its `recipe`.
func _document_of_starter(starter: Dictionary, style: Dictionary) -> PlantGraphDocument:
	if starter.has("round"):
		var spec: Dictionary = starter["round"]
		if spec.has("make"):
			return ProcgenRecipesRound.make(spec["make"] as Dictionary)
		if String(spec["kind"]) == "tower":
			return ProcgenRecipesRound.tower(String(spec.get("shape", "pyramid")))
		return ProcgenRecipesRound.named(String(spec["kind"]))
	if starter.has("bundle"):
		var doc := ProcgenRecipes.building_from(
			ProcgenBuildingStyles.draw(
				style, int(starter.get("seed", 0)), starter.get("overrides", {}) as Dictionary
			)
		)
		# A draw keeps one wall tone; a library structure keeps the style's whole list, so each
		# placement draws its own (StructurePaint.palette_of).
		var walls: Array = (style.get("palette", {}) as Dictionary).get("wall", [])
		if walls.size() > 1:
			for id in doc.nodes_of_type("output"):
				doc.set_param(id, "palette_wall", ",".join(PackedStringArray(walls)))
		return doc
	return _document_of(starter["recipe"] as Dictionary)


## The starter's `expose` list plus the handmade look's controls (`wonk` on all, `fringe` where
## set). A style's own list is kept to the names its drawn recipe declares (the interface differs
## by roof and furniture), and already holds what its style wants.
static func _exposed(starter: Dictionary, style: Dictionary, doc: PlantGraphDocument) -> Array:
	if starter.has("round"):
		var declared := PackedStringArray()
		for entry in doc.interface:
			declared.append(String(entry["name"]))
		return (starter["expose"] as Array).filter(
			func(name: Variant) -> bool: return String(name) in declared
		)
	if starter.has("bundle"):
		var names := PackedStringArray()
		for entry in doc.interface:
			names.append(String(entry["name"]))
		var kept: Array = []
		var wanted: Array = (style.get("expose", []) as Array).duplicate()
		wanted.append_array(starter.get("expose_add", []) as Array)
		for name: Variant in wanted:
			if String(name) in names and not name in kept:
				kept.append(name)
		return kept
	var out: Array = (starter["expose"] as Array).duplicate()
	out.append("wonk")
	if (starter["recipe"] as Dictionary).has("fringe"):
		out.append("fringe")
	return out


static func _set_default(doc: PlantGraphDocument, name: String, value: float) -> void:
	for entry in doc.interface:
		if entry["name"] == name:
			entry["default"] = value


## procgen's own digest of the same build (ProcgenBuildingCases.digest of the first LOD).
func _raw_digest(doc: MapDocument, ref: String, plan: PackedVector2Array) -> String:
	var recipe := StructureRecipes.document(ref)
	if recipe == null:
		return "-"
	var structure := Structure.make(1, ref, plan, PIN_SEED)
	var evaluator := PlantGraphEvaluator.new(recipe.registry)
	var plant: Variant = evaluator.evaluate_structure(
		recipe, StructureGeometry.inputs_for(doc, structure, recipe), true
	)
	if plant == null:
		return "-"
	return ProcgenBuildingCases.digest((plant as Dictionary)["lods"][0])


func _args() -> Dictionary:
	var out := {}
	var raw := OS.get_cmdline_user_args()
	var i := 0
	while i < raw.size():
		if raw[i].begins_with("--") and i + 1 < raw.size():
			out[raw[i].trim_prefix("--")] = raw[i + 1]
			i += 2
		else:
			i += 1
	return out
