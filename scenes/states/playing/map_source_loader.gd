class_name MapSourceLoader
extends RefCounted

## Builds a map's root node from its files (a Blender-made map.glb, an authored map.ttmap,
## or both) and installs it into a GameMap. Shared by play-time loading (LevelPlayLoader,
## including the client download path) and authoring mode (AuthoringController), so the
## author sees exactly the nodes a player's load builds.
##
## The context a load needs (the SceneTree to wait frames on, the level's light scale and
## foliage overrides, a "was this load superseded" check) is plain fields here, not a
## LevelPlayController back-reference, so an owner without a LevelPlayController can use it.
##
## One instance per load: set the fields, await load_async() or build_async(), read
## `document` afterwards. install() is static and does the scene-side half.

## Main-thread time per frame the authored scatter build (species resolution, then cells)
## and the terrain chunk build may take before yielding, so a painted map loads without a
## long stall. While the loading sheet covers the table the budget rises to
## LoadPacing.COVERED_BUDGET_USEC (frame_budget_usec()).
const FRAME_BUDGET_USEC: int = 8000
## Map-default lighting for a map with no GLB, written as the same scene extras a
## terrain-paint GLB carries (GlbUtils.extract_lighting_config reads them into the
## map-defaults layer, below any preset or override the level sets). Authored maps have no
## Blender world to take ambient light from, and with the bare PROPERTY_DEFAULTS they read
## darker and more olive than a Blender-made map. A sky-tinted fill, a little stronger than
## the default, lifts shadows toward blue and freshens the palette greens; a brighter
## neutral fill makes the ground flatter and more khaki. Judged at the game camera beside the
## river level. The backdrop past the map (where the ground skirt fades out) is a soft
## blue-gray haze in the same family as that fill: chosen over the default 0.3 gray, a warm
## paper, a dark slate and a moss green from zoomed-out renders; it reads as mist around a
## diorama instead of a void.
const AUTHORED_MAP_LIGHTING := {
	"tt_ambient_light_color": [0.5, 0.58, 0.72],
	"tt_ambient_light_energy": 0.75,
	"tt_background_color": [0.56, 0.61, 0.67],
}
## The AuthoredScatter holding the document's generated scatter (and, when props are not
## kept apart, its props too).
const SCATTER_NODE := "AuthoredScatter"
## The AuthoredScatter holding hand-placed props, when separate_props is on.
const PROPS_NODE := "AuthoredProps"

var tree: SceneTree = null
## LevelData.light_intensity_scale of the level being loaded.
var light_intensity_scale: float = 1.0
## LevelData.foliage.to_dict() of the level being loaded, baked into wind materials.
var foliage_overrides: Dictionary = {}
## Authoring keeps the document's props in their own AuthoredScatter (PROPS_NODE) and always
## creates both nodes, even empty, because its tools edit scatter and props apart and write
## each back to the document. Play merges them into one node (fewer MultiMeshes) and creates
## it only when there are rows, except for a dressed GLB (has_base_map, props_apart()):
## fit_dressing_ground_async() settles the scatter node's rows onto the sampled ground, and
## props, bedded on the GLB's collision when placed, must not move with them.
var separate_props: bool = false
## Play of a map built from a document keeps it editable for the table's live edits
## (LiveEdits, a play-side AuthoringEditor): props in their own node and both scatter nodes
## made even empty, as separate_props does, at the cost of the props' own MultiMeshes. The
## water and crossing nodes stay as play makes them; an edit that needs one makes it
## (AuthoredWater.refresh_map, AuthoredCrossings.of_map).
var keep_props_apart: bool = false
## Play makes the structures' nodes a few a frame (AuthoredStructures.create's `staged`) and
## its load waits for them (StructureLoadWait.wait_async) instead of holding one frame for all of
## them. Authoring and tools leave it false: their structures stand when the load returns.
var staged_structures: bool = false
## When true (or when staged_structures is true) on a map with a TerraSession and native Painted
## stages, skips building AuthoredWater's Classic surface/falls meshes and flow bake during load:
## Painted is the sole look and PainterWaterField draws directly from the derive's WL, immediately
## setting AuthoredWater.drawn = false. Left false by default so standalone loader tests that check
## Classic AuthoredWater meshes keep unchanged behavior.
var defer_water_mesh: bool = false
## func() -> bool: true when a newer load or a reset replaced this one while it waited;
## everything built is freed and the load returns null.
var is_superseded: Callable = func() -> bool: return false
## The document load_async() read (or build_async() was given), or null when there is none
## or it could not be read.
var document: MapDocument = null
## FoliageLibrary.adapt_async's report for the document load_async() read ({} before one).
var library_adaptation: Dictionary = {}
## func(report) -> bool (a coroutine is fine): what to do when the document names a content
## library this game lacks or has at another major version (MapLibraryGate; the report is
## MapLibraries.check's). Authoring and play set MapLibraryGate.ask_dialog; left invalid, the
## load opens the map without those plants at once and says so in a toast.
var library_choice: Callable = Callable()
## func(doc) -> Dictionary (a coroutine): a client's request to the host for the library plants
## the document uses and this install lacks, asked before the check above
## (LibraryTransferChannel.fetch_for_document). Left invalid on the host and in solo play.
var library_fetch: Callable = Callable()
## MapLibraryGate.run's result for the document load_async() read ({} before one).
var library_gate: Dictionary = {}
## True when load_async() returned null because the player chose Cancel in the library dialog.
var library_canceled: bool = false
## The water geometry the authored root's worker built (AuthoredLoadPrep.WATER), for
## add_authored_water(); {} otherwise.
var _prepared_water: Dictionary = {}
## True while this Play load holds a LoadPacing cover (released on every exit and predelete).
var _paced: bool = false
var _pace_token: RefCounted = null
## Scatter build entries started ahead of TerraSession.attach() so species resolution and cell
## MultiMesh builds overlap the native terrain derive on worker threads.
var _prebuild: Array[Dictionary] = []


func _init(scene_tree: SceneTree = null) -> void:
	tree = scene_tree


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		MapSourceLoader._free_scatter_list(_prebuild)
		if _paced and _pace_token != null:
			_paced = false
			LoadPacing.uncover(_pace_token)
			_pace_token = null


func _begin_pacing() -> void:
	if staged_structures and not _paced:
		_paced = true
		if _pace_token == null:
			_pace_token = RefCounted.new()
		LoadPacing.cover(_pace_token)


func _end_pacing() -> void:
	if _paced:
		_paced = false
		if _pace_token != null:
			LoadPacing.uncover(_pace_token)
			_pace_token = null


## The main-thread time a load slice may take this frame: FRAME_BUDGET_USEC, or more while the
## loading sheet covers the table (LoadPacing).
static func frame_budget_usec() -> int:
	return LoadPacing.budget_usec(FRAME_BUDGET_USEC)


## Starts PainterWarmup on its background thread ahead of MapSourceLoader.install() so shader and
## pipeline compilation overlaps map creation and document loading. Loaded by path to keep painter/
## off the start-up script graph (test_boot_graph). No-op under the headless dummy renderer.
static func warm_painter_ahead() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var warmup: Variant = load("res://painter/painter_warmup.gd")
	if warmup != null:
		warmup.call(&"request", false)


## Builds the map root from its files: the GLB (with its scatter filtered by the document's
## erase mask), or a bare root with an AuthoredTerrain when there is no GLB, plus the
## document's scatter and props as AuthoredScatter children of the root. Either path may be
## "" but not both. Returns null on failure, or when superseded (anything built is freed).
##
## The document is read, validated and split into 10 m cells on a worker thread; species
## load on background threads and resolve a few per frame; cells are built within a
## per-frame time budget.
func load_async(glb_path: String, document_path: String) -> Node3D:
	var cells := {}
	_begin_pacing()
	if document_path != "":
		var work := {}
		var separate := _apart()
		var task := WorkerThreadPool.add_task(
			func() -> void: read_document_work(document_path, separate, work),
			false,
			"MapSourceLoader map document"
		)
		while not WorkerThreadPool.is_task_completed(task):
			await tree.process_frame
		WorkerThreadPool.wait_for_task_completion(task)
		if is_superseded.call():
			_end_pacing()
			return null
		for warning in work.get("warnings", PackedStringArray()):
			push_warning("MapSourceLoader: map document: " + warning)
		document = work.get("document")
		cells = work.get("cells", {})
		if document == null:
			if glb_path == "":
				push_error("MapSourceLoader: Map document could not be read: " + document_path)
				_end_pacing()
				return null
			report_document_problem("Map document could not be read: " + document_path)
		else:
			# Release pacing while an interactive missing-library dialog may prompt the user.
			_end_pacing()
			# The libraries the map names against the ones served (MapLibraryGate): renamed
			# ids, a missing library asked about, never a quiet substitution.
			library_gate = await MapLibraryGate.run(
				document, library_choice, PaletteLibrary.DEFAULT_ROOT, library_fetch
			)
			if is_superseded.call():
				return null
			if not library_gate["proceed"]:
				library_canceled = true
				document = null
				return null
			_begin_pacing()
			if library_gate["changed"]:
				cells = cells_of_document(document, props_apart(document, _apart()))
			cells = await adapt_to_library(document, cells)
			if is_superseded.call():
				_end_pacing()
				return null
	var built := await _build_async(glb_path, cells)
	_end_pacing()
	return built


## build_async() for a document already in memory (a new map, or a GLB being dressed whose
## document is not saved yet); `doc` may be null when there is a GLB. The rows are split
## into cells on the main thread, which is only cheap for a small or empty document.
func build_async(glb_path: String, doc: MapDocument) -> Node3D:
	document = doc
	var cells := {}
	if doc != null:
		cells = cells_of_document(doc, props_apart(doc, _apart()))
	return await _build_async(glb_path, cells)


## Makes the document's scatter rows resolve in the active foliage library
## (FoliageLibrary.adapt_async): rows whose assets the palette lacks (a map saved under the
## other library) are regenerated from the biome painting, announced once with a toast and a
## log line. Returns `cells` re-split when the rows changed, else `cells` itself.
func adapt_to_library(doc: MapDocument, cells: Dictionary) -> Dictionary:
	var adapted := await FoliageLibrary.adapt_async(doc, tree)
	library_adaptation = adapted
	var text := FoliageLibrary.describe(adapted)
	if text == "":
		return cells
	print("MapSourceLoader: " + text)
	UIManager.show_toast(text, UIManager.TOAST_INFO, 6.0)
	return cells_of_document(doc, props_apart(doc, _apart()))


## True when props go in their own node and both scatter nodes are made even empty.
func _apart() -> bool:
	return separate_props or keep_props_apart


func _build_async(glb_path: String, cells: Dictionary) -> Node3D:
	_begin_pacing()
	var built := await _build_async_inner(glb_path, cells)
	_abort_scatter_prebuild()
	_end_pacing()
	return built


func _build_async_inner(glb_path: String, cells: Dictionary) -> Node3D:
	var root: Node3D = null
	if glb_path != "":
		var result = await GlbUtils.load_map_async(
			glb_path,
			true,
			light_intensity_scale,
			foliage_overrides,
			document.erase_filter() if document else Callable()
		)
		if is_superseded.call():
			if result.success:
				result.scene.free()
			return null
		if not result.success:
			return null
		root = result.scene
	elif document != null:
		if not document.needs_derived_regen:
			_start_scatter_prebuild(document, cells)
		root = await _create_authored_root_async(document)
		if root == null:
			_abort_scatter_prebuild()
			return null
		# Recipe-first map.ttmap v7: TerraSession has now derived authoritative heights, water,
		# hole mask and wet dressing; deterministically regenerate omitted scatter & mass anchors.
		if document.needs_derived_regen:
			if (
				document.scatter.is_empty()
				and not document.biome_ids.is_empty()
				and not document.biome_slots.is_empty()
			):
				await FoliageLibrary.regenerate_async(document, tree)
				if is_superseded.call():
					root.free()
					return null
				cells = cells_of_document(document, props_apart(document, _apart()))
			document.needs_derived_regen = false
	else:
		push_error("MapSourceLoader: a map needs a GLB or a document")
		return null
	add_authored_water(root, document, separate_props, _prepared_water)
	_prepared_water = {}
	# The authored root has its crossings already (_create_authored_root_async); a dressed
	# GLB's root gets them here.
	if root.get_node_or_null(NodePath(AuthoredCrossings.NODE_NAME)) == null:
		add_authored_crossings(root, document, separate_props)
	if root.get_node_or_null(NodePath(AuthoredWalls.NODE_NAME)) == null:
		add_authored_walls(root, document)
	if root.get_node_or_null(NodePath(AuthoredStructures.NODE_NAME)) == null:
		add_authored_structures(root, document, {}, staged_structures)
	if root.get_node_or_null(NodePath(AuthoredSettlements.NODE_NAME)) == null:
		add_authored_settlements(root, document)
	add_fire_field(root, document)
	add_room_view(root, document)
	add_light_view(root, document)
	add_cave_view(root, document)
	add_building_manager(root, document)

	var prebuilt := {}
	for entry: Dictionary in _prebuild:
		prebuilt[String(entry.name)] = entry
	_prebuild.clear()

	var groups: Array = [[SCATTER_NODE, cells.get(SCATTER_NODE, {})]]
	if _apart() or cells.has(PROPS_NODE):
		groups.append([PROPS_NODE, cells.get(PROPS_NODE, {})])
	for group in groups:
		var group_name: String = group[0]
		var rows_by_cell: Dictionary = group[1]
		if rows_by_cell.is_empty() and not _apart():
			continue
		if prebuilt.has(group_name):
			var entry: Dictionary = prebuilt[group_name]
			prebuilt.erase(group_name)
			var pre_scatter: AuthoredScatter = entry.scatter
			root.add_child(pre_scatter)
			if not bool(entry.done) and not await _finish_scatter_entry_async(entry):
				pre_scatter.release_prepared()
				_free_scatter_map(prebuilt)
				root.free()
				return null
			continue
		var scatter := AuthoredScatter.create(PaletteLibrary.DEFAULT_ROOT, foliage_overrides)
		scatter.name = group_name
		scatter.configure_for_document(document)
		root.add_child(scatter)
		if rows_by_cell.is_empty():
			continue
		var anchors := mass_anchor_table(document) if group_name == SCATTER_NODE else {}
		if not await _build_authored_scatter_async(scatter, rows_by_cell, anchors):
			scatter.release_prepared()
			_free_scatter_map(prebuilt)
			root.free()
			return null
	_free_scatter_map(prebuilt)
	BootTrace.mark("load: scatter built")
	return root


## The root of a map that has no GLB: a bare Node3D (named LevelMap) holding the document's
## AuthoredTerrain, and carrying the authored-map lighting as scene extras so it enters the
## same map-defaults layer a GLB's extras do (see AUTHORED_MAP_LIGHTING).
static func create_authored_root(doc: MapDocument) -> Node3D:
	var root := authored_root_shell()
	root.add_child(AuthoredTerrain.create(doc))
	return root


## Adds the document's water (AuthoredWater) to a map root, authored or a dressed GLB's, and
## gives every water mesh in the root the shared water material (a dressed GLB's own planes
## were processed by its load; the pass is safe to repeat, and the authored flow map wins,
## WaterGlbUtils._flow_map_plane). `always` (authoring) adds the node even with no water
## yet, so the water tools and the grid's ground have it from the start. Nothing without a
## document. `built` is the water geometry a worker built (AuthoredWater.create). Returns
## the node or null.
static func add_authored_water(
	root: Node3D, doc: MapDocument, always: bool, built: Dictionary = {}
) -> AuthoredWater:
	if doc == null or (doc.water_bodies.is_empty() and not always):
		return null
	var defer_drawn := bool(built.get("_defer_drawn", false))
	# Beside a TerraSession the water to play on is the derive's (TerraWaterBodies; AuthoredWater).
	var water := AuthoredWater.create(doc, built, root.has_node(^"TerraSession"))
	if defer_drawn:
		water.drawn = false
	root.add_child(water)
	if not defer_drawn:
		WaterGlbUtils.process_water_meshes(root)
	return water


## Adds the document's crossings (AuthoredCrossings: plank bridges, stepping stones) to a map
## root, authored or a dressed GLB's. `always` (authoring) adds the node even with no crossing
## yet, so the grid's ground and the crossing tools have it from the start. Nothing without a
## document. `built` is the geometry a worker built (AuthoredCrossings.create). Returns the
## node or null.
static func add_authored_crossings(
	root: Node3D, doc: MapDocument, always: bool, built: Dictionary = {}
) -> AuthoredCrossings:
	if doc == null or (doc.crossings.is_empty() and not always):
		return null
	var crossings := AuthoredCrossings.create(doc, built)
	root.add_child(crossings)
	return crossings


## Adds the document's walls and fences (AuthoredWalls) to a map root. Nothing without a
## document or a wall. `built` is the geometry a worker built (AuthoredWalls.create).
static func add_authored_walls(
	root: Node3D, doc: MapDocument, built: Dictionary = {}
) -> AuthoredWalls:
	if doc == null or doc.walls.is_empty():
		return null
	var walls := AuthoredWalls.create(doc, built)
	root.add_child(walls)
	return walls


## Adds the document's furnished streets (AuthoredSettlements) to a map root, their cells baked
## over the next frames within a budget. Nothing without a document or a settlement.
static func add_authored_settlements(root: Node3D, doc: MapDocument) -> AuthoredSettlements:
	if doc == null or doc.settlements.is_empty():
		return null
	return AuthoredSettlements.refresh_map(root, doc)


## Adds the document's structures (AuthoredStructures) to a map root. Nothing without a document
## or a structure. `built` is the geometry a worker built (AuthoredStructures.create); `staged`
## leaves the nodes to be made a few a frame (StructureLoadWait waits for them).
static func add_authored_structures(
	root: Node3D, doc: MapDocument, built: Dictionary = {}, staged: bool = false
) -> AuthoredStructures:
	if doc == null or doc.structures.is_empty():
		return null
	var structures := AuthoredStructures.create(doc, built, PaletteLibrary.DEFAULT_ROOT, staged)
	root.add_child(structures)
	return structures


## Adds the document's persistent fire (FireField) to a map root whose ground is the
## document's (the Fire tool works there only), even with no fire yet, so the Fire tool and an
## undo always have it. Nothing without a document or on a dressed GLB. Returns the node or
## null.
static func add_fire_field(root: Node3D, doc: MapDocument) -> FireField:
	if doc == null or doc.has_base_map:
		return null
	var field := FireField.create(doc)
	root.add_child(field)
	return field


## Adds the view of the document's enclosed floor (RoomView: its walls, room cut and light
## occluders) to a map root whose ground is the document's, even with no floor yet, since it
## follows the plan as it is made, undone or received. Nothing without a document or on a dressed
## GLB. Returns the node or null.
static func add_room_view(root: Node3D, doc: MapDocument) -> RoomView:
	if doc == null or doc.has_base_map:
		return null
	var view := RoomView.create(doc)
	root.add_child(view)
	return view


## Adds the LightView of `doc`'s placed light sources to a map root (docs/systems/lights.md): one
## per map, with or without lights, so a light placed later shows. None without a document.
static func add_light_view(root: Node3D, doc: MapDocument) -> LightView:
	if doc == null:
		return null
	var view := LightView.create(doc)
	root.add_child(view)
	return view


## Adds the CaveView of `doc`'s placed cave overhang collars to a map root (only on authored maps
## with their own ground).
static func add_cave_view(root: Node3D, doc: MapDocument) -> CaveView:
	if doc == null or doc.has_base_map:
		return null
	var view := CaveView.create(doc)
	root.add_child(view)
	return view


## Adds the BuildingManager of `doc`'s enterable multi-story buildings to a map root (only on
## authored maps with their own ground).
static func add_building_manager(root: Node3D, doc: MapDocument) -> BuildingManager:
	if doc == null or doc.has_base_map:
		return null
	var mgr := BuildingManager.create(doc)
	root.add_child(mgr)
	return mgr


## Adds a TerraSession (the terraforming core on this map; docs/systems/terraform.md "The
## session") to a map root and attaches it to `doc`, only when the document has a terrain
## section and the native library is built (TerraCore.native_available()). Returns the node or
## null. Without a session nothing of the core runs. Before the attach the walls' pads are
## mirrored into the section (TerraWallSync.mirror, outside any history): a map whose section
## lacks its walls' pads opens on the pads a wall edit makes, here and on a late joiner alike. The
## enclosed floor's room cut is mirrored the same way (RoomGround.mirror).
static func add_terra_session(
	root: Node3D, doc: MapDocument, with_painted: bool = false
) -> TerraSession:
	if doc == null or doc.terra == null:
		return null
	if not TerraCore.native_available():
		return null
	TerraWallSync.mirror(doc)
	if doc.rooms != null:
		RoomGround.mirror(doc)
	var session := TerraSession.new()
	session.name = "TerraSession"
	root.add_child(session)
	var surfaces_synced: bool = (
		doc.surface_ids == (doc.terra as TerraDoc).surfaces or not doc.biome_ids.is_empty()
	)
	var plan := TerraCore.painted_plan(doc) if (with_painted and surfaces_synced) else {}
	session.attach(doc, plan)
	return session


## Launches only the non-water AuthoredLoadPrep parts (skirt, crossings, walls, structures) on
## workers when a Painted TerraSession map skips Classic WaterMeshBuilder/WaterFlowBaker.
static func _start_lean_prep(doc: MapDocument) -> Dictionary:
	var parts: Array[String] = [AuthoredLoadPrep.SKIRT]
	if not doc.crossings.is_empty():
		parts.append(AuthoredLoadPrep.CROSSINGS)
	if not doc.walls.is_empty():
		parts.append(AuthoredLoadPrep.WALLS)
	if not doc.structures.is_empty():
		parts.append(AuthoredLoadPrep.STRUCTURES)
		StructureRecipes.ensure_served()
	var with_info := GlbUtils.threaded_loads_safe()
	var tasks := PackedInt64Array()
	var outs: Array[Dictionary] = []
	for part in parts:
		var out := {}
		outs.append(out)
		tasks.append(
			WorkerThreadPool.add_task(
				func() -> void: AuthoredLoadPrep.work(doc, part, out, with_info),
				false,
				"AuthoredLoadPrep " + part
			)
		)
	return {"tasks": tasks, "outs": outs}


static func _lean_prep_done(job: Dictionary) -> bool:
	for task: int in job.get("tasks", PackedInt64Array()):
		if not WorkerThreadPool.is_task_completed(task):
			return false
	return true


static func _lean_prep_finish(job: Dictionary) -> Dictionary:
	var tasks: PackedInt64Array = job.get("tasks", PackedInt64Array())
	for task: int in tasks:
		WorkerThreadPool.wait_for_task_completion(task)
	job["tasks"] = PackedInt64Array()
	var merged := {}
	for out: Dictionary in job.get("outs", []):
		merged.merge(out)
	(job.get("outs", []) as Array).clear()
	return merged


static func _lean_prep_park(job: Dictionary) -> void:
	for task: int in job.get("tasks", PackedInt64Array()):
		TerraSession.park_task(task)
	job["tasks"] = PackedInt64Array()


static func _derived_water_prep(session: TerraSession, doc: MapDocument) -> Dictionary:
	if doc.water_bodies.is_empty():
		return {}
	var lw := session.water_levels_wet()
	if lw.is_empty():
		var lv := WaterGeometry.levels(doc)
		lw = {"levels": lv, "wet": WaterGeometry.wet_mask(doc, lv)}
	return {
		"arrays": [],
		"levels": lw["levels"],
		"wet": lw["wet"],
		"bodies": [],
		"falls": [],
		"falls_aabb": AABB(),
		"_defer_drawn": true,
	}


static func authored_root_shell() -> Node3D:
	var root := Node3D.new()
	root.name = "LevelMap"
	root.set_meta(GlbUtils.SCENE_EXTRAS_META, AUTHORED_MAP_LIGHTING.duplicate(true))
	return root


## create_authored_root() spread over frames: the ground and crossing textures load on
## background threads (a library surface's maps bake on SurfaceStore's prebake lane) while
## workers compute the pure data (AuthoredLoadPrep: the wet dressing,
## the water and crossing geometry, the rule fields, the skirt and every chunk's arrays), then
## the material,
## biome weights, collision and skirt are built in one frame and the chunk meshes within the
## per-frame budget. Returns null when superseded.
func _create_authored_root_async(doc: MapDocument) -> Node3D:
	var root := authored_root_shell()
	# On a map with a terrain section and the native library built: the core's load-time derive
	# runs on a worker, and its ground and water replace the document's heights, water bodies and
	# pond mask before anything is built from them (the bridge's whole swap, TerraBridge; about
	# 40 ms at 320 ft, waited a frame at a time).
	var session := add_terra_session(root, doc, true)
	var bridge: TerraBridge = null
	var use_grid := false
	var skip_water_mesh := defer_water_mesh or staged_structures
	var spec_prep: Dictionary = {}
	if session == null and doc.recipe_only and doc.needs_derived_regen:
		push_error(
			"MapSourceLoader: recipe-first map.ttmap v7 requires native TerraDerive to regenerate terrain"
		)
		root.free()
		return null
	if session != null:
		# When loading a saved document whose derived record key matches, overlap non-water prep
		# (skirt, crossings, walls, structures) with TerraSession.attach; join before mutating doc.
		if (
			skip_water_mesh
			and session.attaching()
			and not doc.needs_derived_regen
			and doc.terra != null
			and not doc.terra.derived.is_empty()
			and TerraCache.key_matches(doc.terra.derived, doc.terra, doc)
		):
			spec_prep = _start_lean_prep(doc)
		while session.attaching() or (not spec_prep.is_empty() and not _lean_prep_done(spec_prep)):
			_step_scatter_prebuild(frame_budget_usec())
			await tree.process_frame
			session.poll()
			if is_superseded.call():
				_lean_prep_park(spec_prep)
				root.free()
				return null
		var spec_prepared := _lean_prep_finish(spec_prep) if not spec_prep.is_empty() else {}
		bridge = TerraBridge.new()
		bridge.attach(session)
		var swapped_heights := bridge.swap_heights()
		if not swapped_heights and doc.recipe_only and doc.needs_derived_regen:
			push_error(
				"MapSourceLoader: recipe-first map.ttmap v7 failed to derive terrain heights"
			)
			root.free()
			return null
		bridge.swap_water()
		# Turn on the derive's Painted stages now (adopts immediately when attach computed them,
		# else runs on the derive's worker thread) so we know whether GroundGrid draws the ground:
		# when it does, skip the GDScript wet dressing, rule fields and chunk arrays in
		# AuthoredLoadPrep that GroundGrid would immediately discard.
		use_grid = session.set_painted_async()
		if use_grid:
			while not session.is_ready():
				_step_scatter_prebuild(frame_budget_usec())
				await tree.process_frame
				session.poll()
				if is_superseded.call():
					root.free()
					return null
			bridge.land_wet()
		if use_grid and skip_water_mesh:
			var lean_prepared: Dictionary = {}
			if not spec_prepared.is_empty() and session.check.get("status") == TerraCache.MATCH:
				lean_prepared = spec_prepared
			else:
				var lean := _start_lean_prep(doc)
				while not _lean_prep_done(lean):
					_step_scatter_prebuild(frame_budget_usec())
					await tree.process_frame
					if is_superseded.call():
						_lean_prep_park(lean)
						root.free()
						return null
				lean_prepared = _lean_prep_finish(lean)
			BootTrace.mark("load: ground prep ready")
			lean_prepared[AuthoredLoadPrep.DRESSING] = doc.water_dressing
			lean_prepared[AuthoredLoadPrep.FIELDS] = {}
			_prepared_water = _derived_water_prep(session, doc)
			var lean_terrain := AuthoredTerrain.create(
				doc, PaletteLibrary.DEFAULT_ROOT, false, lean_prepared
			)
			root.add_child(lean_terrain)
			BootTrace.mark("load: ground created")
			GroundGrid.attach(lean_terrain, session.settled_derive())
			session.take_grid_changed()
			session.take_fields_changed()
			session.take_shade_changed()
			session.take_zone_changed()
			BootTrace.mark("load: ground chunks built")
			return await _add_authored_features_async(root, doc, lean_prepared)
	var prep := AuthoredLoadPrep.start(doc, not use_grid)
	while not prep.is_done():
		_step_scatter_prebuild(frame_budget_usec())
		await tree.process_frame
	BootTrace.mark("load: ground prep ready")
	var prepared := prep.finish()
	if is_superseded.call():
		root.free()
		return null
	if use_grid:
		# Wet dressing came from TerraBridge.land_wet() and GroundGrid draws rule fields from the
		# derive's tiles, so AuthoredTerrain skips its synchronous GDScript fallbacks too.
		prepared[AuthoredLoadPrep.DRESSING] = doc.water_dressing
		prepared[AuthoredLoadPrep.FIELDS] = {}
	# A flow map the document was written without, or one baked from other inputs, was baked
	# again by the prep (AuthoredLoadPrep.FLOW); the water's nodes and the painter read it.
	WaterFlowBaker.store(doc, prepared.get(AuthoredLoadPrep.FLOW, {}))
	var terrain := AuthoredTerrain.create(doc, PaletteLibrary.DEFAULT_ROOT, false, prepared)
	_prepared_water = prepared.get(AuthoredLoadPrep.WATER, {})
	root.add_child(terrain)
	BootTrace.mark("load: ground created")
	var chunk_cells := TerrainMeshBuilder.chunk_cells(doc)
	# With a terrain session the displaced grid draws the ground from the settled derive's tiles
	# (GroundGrid) once its Painted stages are on (the rule fields): no chunk is built. Without
	# them (a refused plan, or no session) the chunks build.
	if use_grid:
		GroundGrid.attach(terrain, session.settled_derive())
		session.take_grid_changed()
		session.take_fields_changed()
		session.take_shade_changed()
		session.take_zone_changed()
		chunk_cells.clear()
	var next := 0
	while next < chunk_cells.size():
		await tree.process_frame
		if is_superseded.call():
			root.free()
			return null
		var start := Time.get_ticks_usec()
		var batch: Array[Vector2i] = []
		var budget := frame_budget_usec()
		while next < chunk_cells.size() and Time.get_ticks_usec() - start < budget:
			batch.assign([chunk_cells[next]])
			terrain.rebuild_chunks(batch)
			next += 1
	BootTrace.mark("load: ground chunks built")
	return await _add_authored_features_async(root, doc, prepared)


func _add_authored_features_async(root: Node3D, doc: MapDocument, prepared: Dictionary) -> Node3D:
	var covered := LoadPacing.is_covered()
	var slice_start := Time.get_ticks_usec()
	# The crossings in a frame of their own when uncovered; batched within budget while covered.
	if not doc.crossings.is_empty():
		if not covered or Time.get_ticks_usec() - slice_start >= frame_budget_usec():
			await tree.process_frame
			slice_start = Time.get_ticks_usec()
			if is_superseded.call():
				root.free()
				return null
		add_authored_crossings(root, doc, false, prepared.get(AuthoredLoadPrep.CROSSINGS, {}))
	if not doc.walls.is_empty():
		if not covered or Time.get_ticks_usec() - slice_start >= frame_budget_usec():
			await tree.process_frame
			slice_start = Time.get_ticks_usec()
			if is_superseded.call():
				root.free()
				return null
		add_authored_walls(root, doc, prepared.get(AuthoredLoadPrep.WALLS, {}))
	if not doc.structures.is_empty():
		if not covered or Time.get_ticks_usec() - slice_start >= frame_budget_usec():
			await tree.process_frame
			slice_start = Time.get_ticks_usec()
			if is_superseded.call():
				root.free()
				return null
		add_authored_structures(
			root, doc, prepared.get(AuthoredLoadPrep.STRUCTURES, {}), staged_structures
		)
	if not doc.settlements.is_empty():
		if not covered or Time.get_ticks_usec() - slice_start >= frame_budget_usec():
			await tree.process_frame
			if is_superseded.call():
				root.free()
				return null
		add_authored_settlements(root, doc)
	return root


## Worker-thread half of load_async(): reads and validates the document, then splits its
## rows into 10 m cells (cells_of_document). Touches no Node and no shared state; results
## go into `out` ("warnings", "document", "cells").
static func read_document_work(path: String, separate: bool, out: Dictionary) -> void:
	var read := MapDocumentIO.read(path)
	out["warnings"] = read["warnings"]
	var doc: MapDocument = read["document"]
	out["document"] = doc
	if doc == null:
		return
	out["cells"] = cells_of_document(doc, props_apart(doc, separate))


## Whether a load keeps `doc`'s props in their own node: always in authoring (`separate`),
## and in play for a dressed GLB (see separate_props). Pure.
static func props_apart(doc: MapDocument, separate: bool) -> bool:
	return separate or doc.has_base_map


## The document's rows split into 10 m cells, per scatter node: {SCATTER_NODE:
## rows_by_cell} with the props merged in (props are hand-placed rows of the same assets;
## the document keeps them apart for saving), or with `separate` {SCATTER_NODE: scatter
## rows_by_cell, PROPS_NODE: props rows_by_cell}. Pure.
static func cells_of_document(doc: MapDocument, separate: bool) -> Dictionary:
	if separate:
		return {
			SCATTER_NODE: AuthoredScatter.rows_by_cell_of(doc.scatter),
			PROPS_NODE: AuthoredScatter.rows_by_cell_of(doc.props),
		}
	var rows := {}
	for source in [doc.scatter, doc.props]:
		for asset_id in source:
			var flat: PackedFloat32Array = rows.get(asset_id, PackedFloat32Array())
			flat.append_array(source[asset_id])
			rows[asset_id] = flat
	return {SCATTER_NODE: AuthoredScatter.rows_by_cell_of(rows)}


## The grass-mass anchor table of `doc`'s saved anchors entry (ScatterMass.table_of against the
## mass rules of its biomes), warning about any asset's anchors it drops; {} for none (an older
## level, whose tufts take their zone's hue where they stand).
static func mass_anchor_table(doc: MapDocument) -> Dictionary:
	if doc == null or doc.mass_anchors.is_empty():
		return {}
	var warnings: Array[String] = []
	var reach := ScatterMass.reach_by_asset(doc.biome_ids)
	var table := ScatterMass.table_of(doc.mass_anchors, doc.scatter, reach, warnings)
	for warning in warnings:
		push_warning("MapSourceLoader: " + warning)
	return table


## Starts AuthoredScatter species preloading and batch tables ahead of TerraSession.attach() so
## the main thread builds scatter MultiMeshes while workers derive terrain heights.
func _start_scatter_prebuild(doc: MapDocument, cells: Dictionary) -> void:
	_abort_scatter_prebuild()
	var groups: Array = [[SCATTER_NODE, cells.get(SCATTER_NODE, {})]]
	if _apart() or cells.has(PROPS_NODE):
		groups.append([PROPS_NODE, cells.get(PROPS_NODE, {})])
	for group in groups:
		var group_name: String = group[0]
		var rows_by_cell: Dictionary = group[1]
		if rows_by_cell.is_empty():
			continue
		var scatter := AuthoredScatter.create(PaletteLibrary.DEFAULT_ROOT, foliage_overrides)
		scatter.name = group_name
		scatter.configure_for_document(doc)
		var anchors := mass_anchor_table(doc) if group_name == SCATTER_NODE else {}
		_prebuild.append(_make_scatter_entry(group_name, scatter, rows_by_cell, anchors))


func _make_scatter_entry(
	group_name: String, scatter: AuthoredScatter, rows_by_cell: Dictionary, anchors: Dictionary
) -> Dictionary:
	var assets := {}
	for cell_rows in rows_by_cell.values():
		for asset_id in cell_rows:
			assets[asset_id] = true
	scatter.prepare_assets(assets.keys())
	var batches := _scatter_batches(scatter, rows_by_cell)
	return {
		"name": group_name,
		"scatter": scatter,
		"anchors": anchors,
		"batches": batches,
		"next": 0,
		"begun": false,
		"done": false,
	}


static func _scatter_batches(
	scatter: AuthoredScatter, rows_by_cell: Dictionary
) -> Array[Dictionary]:
	var batches: Array[Dictionary] = []
	var group_factor := maxi(scatter.render_cell_factor, scatter.solid_render_cell_factor)
	if group_factor <= 1:
		for cell: Vector2i in rows_by_cell:
			batches.append({cell: rows_by_cell[cell]})
	else:
		var grouped: Dictionary = {}
		for cell: Vector2i in rows_by_cell:
			var rcell := ScatterChunker.render_cell_for(cell, group_factor)
			if not grouped.has(rcell):
				grouped[rcell] = {}
			grouped[rcell][cell] = rows_by_cell[cell]
		for batch: Dictionary in grouped.values():
			batches.append(batch)
	return batches


func _step_scatter_prebuild(budget_usec: int) -> void:
	if _prebuild.is_empty():
		return
	var start := Time.get_ticks_usec()
	for entry: Dictionary in _prebuild:
		if bool(entry.done):
			continue
		var elapsed := Time.get_ticks_usec() - start
		if elapsed >= budget_usec:
			break
		_step_scatter_entry(entry, budget_usec - elapsed)


func _step_scatter_entry(entry: Dictionary, budget_usec: int) -> void:
	var scatter: AuthoredScatter = entry.scatter
	var start := Time.get_ticks_usec()
	if scatter.has_prepared_species():
		scatter.resolve_prepared(budget_usec)
		if scatter.has_prepared_species():
			return
	if not bool(entry.begun):
		scatter.begin_build()
		var anchors: Dictionary = entry.anchors
		scatter.mass_anchors = anchors if not anchors.is_empty() else ScatterMass.new_compact()
		entry.begun = true
	var batches: Array[Dictionary] = entry.batches
	var next: int = int(entry.next)
	while next < batches.size() and Time.get_ticks_usec() - start < budget_usec:
		scatter.build_cells(batches[next])
		next += 1
	entry.next = next
	if next >= batches.size():
		scatter.end_build()
		entry.done = true


func _finish_scatter_entry_async(entry: Dictionary) -> bool:
	while not bool(entry.done):
		_step_scatter_entry(entry, frame_budget_usec())
		if not bool(entry.done):
			await tree.process_frame
			if is_superseded.call():
				return false
	return true


func _abort_scatter_prebuild() -> void:
	MapSourceLoader._free_scatter_list(_prebuild)


static func _free_scatter_list(list: Array[Dictionary]) -> void:
	for entry: Dictionary in list:
		var scatter: AuthoredScatter = entry.scatter
		if is_instance_valid(scatter):
			scatter.release_prepared()
			scatter.free()
	list.clear()


static func _free_scatter_map(prebuilt: Dictionary) -> void:
	for entry: Dictionary in prebuilt.values():
		var scatter: AuthoredScatter = entry.scatter
		if is_instance_valid(scatter):
			scatter.release_prepared()
			scatter.free()
	prebuilt.clear()


## Preloads the species `rows_by_cell` uses off the main thread, then builds its cells a
## few per frame, the scatter node with the grass-mass `anchors` (mass_anchor_table). Returns
## false when superseded mid-way.
func _build_authored_scatter_async(
	scatter: AuthoredScatter, rows_by_cell: Dictionary, anchors: Dictionary = {}
) -> bool:
	var entry := _make_scatter_entry(scatter.name, scatter, rows_by_cell, anchors)
	return await _finish_scatter_entry_async(entry)


## Gives a Blender map's grid overlay its ground (GroundHeightField.for_glb): after install(),
## waits one physics frame so the map's collision is in the space, then samples its layer-1
## collision and water surfaces (WaterSurface.WALKABLE_MASK: the grid lies on the water) on a
## GroundHeightField.grid_for_bounds() grid over the map's mesh bounds with
## DressingGround rays, FRAME_BUDGET_USEC per frame, and hands the field to
## GameMap.set_grid_ground() (null, the fixed band, for a map with no layer-1 collision or
## whose ground is at Y = 0 already). A map with authored terrain has its field already and
## is skipped. Returns {"samples", "ray_ms", "missed", "wall_ms", "follows_ground"} for
## measurement, or {} when skipped or superseded (the map left the container, or
## is_superseded()).
func fit_grid_ground_async(map: Node3D, game_map: GameMap) -> Dictionary:
	if map.get_node_or_null(^"AuthoredTerrain") != null:
		return {}
	var started := Time.get_ticks_usec()
	await tree.physics_frame
	if not _still_installed(map, game_map):
		return {}
	var to_world := map.global_transform
	var world_bounds := LevelEnvironmentManager.compute_map_bounds(map)
	var grid := GroundHeightField.grid_for_bounds(to_world.affine_inverse() * world_bounds)
	var sampler := DressingGround.begin_grid(
		map.get_world_3d(),
		to_world,
		world_bounds.end.y + DragPlaceController.TERRAIN_DOWNCAST_HEIGHT,
		grid.origin,
		grid.step,
		grid.columns,
		grid.rows,
		WaterSurface.WALKABLE_MASK
	)
	while not sampler.step(frame_budget_usec()):
		await tree.process_frame
		if not _still_installed(map, game_map):
			return {}
	var field := GroundHeightField.for_glb(
		map,
		sampler.heights,
		sampler.hits,
		grid.columns,
		grid.rows,
		grid.origin,
		grid.step,
		sampler.water
	)
	game_map.set_grid_ground(field)
	return {
		"samples": sampler.heights.size(),
		"columns": grid.columns,
		"rows": grid.rows,
		"step": grid.step,
		"ray_ms": sampler.usec / 1000.0,
		"missed": sampler.miss_count(),
		"wall_ms": (Time.get_ticks_usec() - started) / 1000.0,
		"follows_ground": field != null,
		"water_samples": sampler.water.count(1),
	}


## Samples a dressed GLB's ground into its document's heights (DressingGround), a slice per
## frame, after one physics frame so the map's collision is in the space, so the Biome brush
## generates plants on the GLB ground instead of at Y = 0; then sets the generated rows that
## no longer stand on it (a document saved before this existed, or a GLB re-exported since)
## down onto it (DressingGround.settle). Authoring and a play-time load both call it, so
## play shows the same repair authoring does. The grid overlay draws on the same ground, or,
## where the map has water, on the surface: sampled again with the water surfaces, since the
## plants need the bed. Returns {"samples", "ray_ms", "missed", "settled_rows", "wall_ms"},
## or {} when superseded (the map left the container, or is_superseded()).
func fit_dressing_ground_async(map: Node3D, game_map: GameMap, doc: MapDocument) -> Dictionary:
	var started := Time.get_ticks_usec()
	await tree.physics_frame
	if not _still_installed(map, game_map):
		return {}
	var top := (
		LevelEnvironmentManager.compute_map_bounds(map).end.y
		+ DragPlaceController.TERRAIN_DOWNCAST_HEIGHT
	)
	var excluded := AuthoredCrossings.exclude_of(map)
	excluded.append_array(AuthoredWalls.exclude_of(map))
	excluded.append_array(AuthoredStructures.exclude_of(map))
	excluded.append_array(AuthoredSettlements.exclude_of(map))
	var sampler := DressingGround.begin(
		doc, map.get_world_3d(), map.global_transform, top, excluded
	)
	while not sampler.step(frame_budget_usec()):
		await tree.process_frame
		if not _still_installed(map, game_map):
			return {}
	var scatter := map.get_node_or_null(NodePath(SCATTER_NODE)) as AuthoredScatter
	var moved := DressingGround.settle(
		doc, sampler.heights, scatter, DressingGround.aligned_assets(doc.biome_ids)
	)
	var grid := sampler
	if WaterGlbUtils.has_water(map):
		grid = DressingGround.begin_grid(
			map.get_world_3d(),
			map.global_transform,
			top,
			-doc.extent_m() * 0.5,
			doc.sample_step(),
			doc.samples_x(),
			doc.samples_z(),
			WaterSurface.WALKABLE_MASK
		)
		while not grid.step(frame_budget_usec()):
			await tree.process_frame
			if not _still_installed(map, game_map):
				return {}
	game_map.set_grid_ground(
		GroundHeightField.for_glb(
			map,
			grid.heights,
			grid.hits,
			doc.samples_x(),
			doc.samples_z(),
			-doc.extent_m() * 0.5,
			doc.sample_step(),
			grid.water
		)
	)
	return {
		"samples": sampler.heights.size(),
		"ray_ms": sampler.usec / 1000.0,
		"missed": sampler.miss_count(),
		"settled_rows": moved,
		"wall_ms": (Time.get_ticks_usec() - started) / 1000.0,
	}


func _still_installed(map: Node3D, game_map: GameMap) -> bool:
	return (
		not is_superseded.call()
		and is_instance_valid(map)
		and is_instance_valid(game_map)
		and map.is_inside_tree()
		and map.get_parent() == game_map.map_container
	)


## A document problem that does not stop the map from loading (there is a GLB to show):
## logged, and shown to the player once.
static func report_document_problem(message: String) -> void:
	push_warning("MapSourceLoader: %s; loading the Blender map without it" % message)
	UIManager.show_toast(
		"The authored map layer could not be loaded, so the map shows without it.",
		UIManager.TOAST_WARNING,
		6.0
	)


## Puts a built map root into `game_map` as LevelMap and applies everything that depends on
## the map being in the scene: the level's transform, its environment (map defaults
## extracted from the root, preset, overrides, sun, reflection probe), water, weather,
## foliage AA / camera bounds (GameMap.notify_map_loaded), the measure tool
## and grid configuration, and the wiring that hands wind materials of species first
## resolved later (AuthoredScatter.species_added) the same bookkeeping. `level` may be null
## (no level-specific settings are applied then). The foliage density budget is left to the
## caller, which knows whether to tell the player.
static func install(
	map: Node3D, game_map: GameMap, environment: LevelEnvironmentManager, level: LevelData
) -> void:
	map.name = "LevelMap"
	# Safety check: warn if transform chain is broken (non-Node3D intermediate parents)
	GlbUtils.validate_transform_chain(map)
	# Environment settings from any embedded WorldEnvironment, before the map joins the tree.
	environment.extract_and_strip_map_environment(map)
	game_map.map_container.add_child(map)
	if level:
		map.scale = level.map_scale
		map.position = level.map_offset
	# Original light energies for real-time intensity editing, wind materials for tuning.
	environment.store_original_light_energies(map)
	environment.store_wind_materials(map)
	for node_name in [SCATTER_NODE, PROPS_NODE]:
		var scatter := map.get_node_or_null(NodePath(node_name)) as AuthoredScatter
		if scatter:
			scatter.species_added.connect(
				func(materials: Array[ShaderMaterial]) -> void:
					if is_instance_valid(game_map):
						game_map.adopt_foliage_materials(materials)
					environment.add_wind_materials(materials)
			)
	if level:
		# Map geometry is under MapContainer by now, so the reflection probe can size itself.
		environment.apply_level_environment(level, game_map.world_viewport)
		WaterGlbUtils.apply_water_settings(level.water.to_dict())
		var cave_view := CaveView.of_map(map)
		if cave_view != null:
			cave_view.connect_environment(environment)
		var building_mgr := BuildingManager.of_map(map)
		if building_mgr != null:
			building_mgr.connect_environment(environment)
	# The weather renderer must come after the environment it adds fog to.
	game_map.setup_weather(environment)
	if level:
		# Unconditional: the renderer is fresh, and an all-zero WeatherSettings is a no-op.
		game_map.apply_weather_overrides(level.weather.to_dict(), level.look)
	# Foliage AA, camera bounds, debug toggles.
	game_map.notify_map_loaded()
	# An authored map's ground may rise above Y = 0 (sculpted): keep the camera's near plane
	# above it. A Blender map leaves the camera as it is.
	var terrain := map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	if terrain:
		game_map.set_ground_top(terrain.world_height_range().y)
	# The grid draws on authored ground and token drags re-resolve their height on it; a
	# Blender map (null) keeps the cursor-hit drag height, and the fixed grid band until
	# fit_grid_ground_async() has sampled its ground. Water (either kind) raises both to its
	# surface where it is deep enough to float in (WaterSurface).
	var map_has_water := (
		WaterGlbUtils.has_water(map)
		or (
			terrain != null
			and terrain.document != null
			and not terrain.document.water_bodies.is_empty()
		)
	)
	game_map.set_ground_terrain(terrain, map_has_water)
	AmbienceDirector.attach(
		game_map, environment, map, level, terrain.document if terrain != null else null
	)
	if level:
		var tool := game_map.get_measure_tool()
		if tool:
			tool.configure(level.grid_cell_size, level.display_unit, level.display_unit_per_cell)
		game_map.configure_grid(level)
	if terrain and not game_map.authoring_mode:
		terrain.release_play_intermediates()
