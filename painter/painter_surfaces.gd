class_name PainterSurfaces
extends RefCounted

## The painted look's surfaces: while a level is drawn Painted, the authored ground and the
## scatter tt-sim builds from GLBs (bushes, ferns, grass, flowers, rocks, logs) wear painted
## materials colored from the sheet (docs/history/painter_log.md "Surfaces"). The scatter's mapped
## trees are drawn by PainterTrees (painter/trees/painter_trees.gd), which hides their GLB nodes,
## and the built structures' walls, roofs and timber by PainterBuildings
## (painter/painter_buildings.gd), the water and the falls by PainterWater
## (painter/painter_water.gd: the shader of the two shared materials);
## tokens keep their own materials (TokenToon shades them, docs/systems/token_toon.md).
##
## Events, never a poll. LevelEnvironmentManager owns one (made by path on the first Painted
## level, so neither the start-up nor a Classic level compiles it) and its signal
## painted_look_changed drives it: a state {"sheet", "mood", "elevation"} paints the level's map
## (LevelMap under the map container) or re-tones what is painted, {} puts everything back. While
## painted it follows the map: AuthoredTerrain.child_entered_tree (a chunk or the skirt built
## later, by a load, a rebuild or an edit) dresses the new node; AuthoredTerrain.ground_edited
## (a brush) redoes the edited rectangle of the zone maps once that frame (GroundZoneMaps);
## AuthoredScatter.cells_applied and species_added (a pan, a brush, a load that resolves a species
## later) paint any species not yet painted. Cells share their species' mesh, so a species is
## painted once for every cell.
##
## What it swaps, and the exact restore. The ground: material_override on every terrain chunk
## and on the skirt (painter_ground.gdshader; the material underneath is never touched); the
## previous override is kept per node and put back. The small stones' dabs (PainterDabs) are drawn
## with a third material on the dab variant of that shader, written with the other two
## (siblings()). The scatter: each species mesh surface's
## material (mesh.surface_set_material) by a STAND-IN: for a wind material a duplicate on
## painter_plant.gdshader (every wind, grow-in and fade uniform kept; WindFoliage's code is
## included by the shader, not copied), for a still asset's own material a new
## painter_solid.gdshader material. The original is kept and put back on release. A stand-in
## carries WindFoliage.META_STAND_IN, so the foliage AA swap (VisualEffectsController, also on
## entering and leaving the eye view) reaches the original in its place and never replaces the
## stand-in's shader (test_painter_surfaces.gd).
##
## Tones. Every color is the sheet's: the ground roles' ramps (GroundRoles.TONE_ROLE,
## PainterTones.ramp with the ground's numbers), each plant's role ramp (PainterPlantRoles), the
## flower accents, and the numbers for thinning, marks and the shadow step. A new elevation
## (the level's sun) re-tones the same materials.
##
## Known gaps (docs/systems/painter.md): the wind re-tuning of apply_foliage_overrides does not
## reach a stand-in made after it; a burning plant has no painted shader swap.

## The signal on LevelEnvironmentManager this follows.
const SIGNAL := &"painted_look_changed"
const GROUND_SHADER := "res://painter/shaders/painter_ground.gdshader"
const GROUND_BAKE_SHADER := "res://painter/shaders/painter_ground_bake.gdshader"
const GROUND_CLIP_SHADER := "res://painter/shaders/painter_ground_clip.gdshader"
const GROUND_CLIP_FAST_SHADER := "res://painter/shaders/painter_ground_clip_fast.gdshader"
## The small stones' dabs' shader (PainterDabs): the ground's body with their code compiled in.
const DAB_SHADER := "res://painter/shaders/painter_ground_dab.gdshader"
const PLANT_SHADER := "res://painter/shaders/painter_plant.gdshader"
const SOLID_SHADER := "res://painter/shaders/painter_solid.gdshader"
## Metadata on every material this paints with.
const META := &"painter_surface"
## The map root's name under the map container (MapSourceLoader.install).
const LEVEL_MAP := ^"LevelMap"
## While a sculpt stroke is held (AuthoredTerrain.stroke_held), the shading field and the zone maps
## follow its dabs every this many frames, not every frame: the rect of a few frames' dabs costs
## about what one frame's did (the dabs overlap), and the stroke's end redoes its whole rect exactly
## (measured: 6.0 ms of a 10.2 ms held frame).
const ZONE_HELD_EVERY := 3

## What is drawn now: {"sheet", "mood", "elevation"}, {} while nothing is painted.
var applied: Dictionary = {}
## Microseconds of the last zone rebuild that ran (_rebuild_zone) and of its path slots (probes).
var last_zone_usec := 0
var last_paths_usec := 0

var _container: Node3D = null
var _map: Node3D = null
var _terrain: AuthoredTerrain = null
## The plant sources: AuthoredScatter and AuthoredFieldPlants (answers like a scatter; untyped).
var _scatters: Array = []
## scatter instance id -> its cells_applied handler (_on_cells_applied bound to the scatter).
var _cell_handlers: Dictionary = {}
var _ground: ShaderMaterial = null
var _skirt: ShaderMaterial = null
## The small stones' dabs' material (DAB_SHADER), every ground parameter the ground's (siblings()).
var _dab: ShaderMaterial = null
## Lean Painted clipmap material (GROUND_CLIP_FAST_SHADER), assigned per chunk by GroundClipmap on
## flat settled chunks outside clip_hole to avoid Metal VGPR register pressure.
var _ground_fast: ShaderMaterial = null
## The GroundGrid the ground materials are bound to: its instance id, 0 for none, -1 before.
var _grid_bound := -1
## Node instance id -> [node, the material_override it had].
var _overrides: Dictionary = {}
## Whether the mood is enclosed, so the skirt is hidden (_sync_skirt).
var _skirt_hidden := false
## Skirt instance id -> [skirt, whether it was visible], for the skirts _sync_skirt hid.
var _hidden_skirts: Dictionary = {}
## [mesh, surface, original, stand-in, plant entry] per replaced scatter surface.
var _swapped: Array = []
## Mesh instance id -> true for every species looked at (painted or left Classic).
var _seen: Dictionary = {}
## The scatters' resolved species count at the last landing's stand-in pass (_on_cells_applied).
var _species_seen := -1
var _zone_queued := false
## The frame of the last zone rebuild while a stroke was held, and whether one waits for a later
## frame (ZONE_HELD_EVERY).
var _zone_held_frame := -1000
var _zone_waiting := false
## The painted trees (a PainterTrees), made on the first paint().
var _trees: PainterTrees = null
## The painted buildings, made on the first paint().
var _buildings: PainterBuildings = null
## The contact occlusion host, made on the first paint().
var _occlusion: PainterOcclusion = null
## The painted water, made on the first paint().
var _water: PainterWater = null
var _storm_darkness: float = 0.0
## The GLB map's host, made on the first paint().
var _glb: PainterGlbMap = null
## The ground materials the GLB host made for a map.glb's own terrain meshes (toned with the rest).
var _glb_ground: Array[ShaderMaterial] = []
## The painted village furnishings, made on the first paint().
var _village: PainterVillage = null
## The meadow grass drawn as painted marks (PainterGrassMarks).
var _marks := PainterGrassMarks.new()
var _field := PainterGroundField.new()  ## The ground's shading field and back-face caster.
var _banks := PainterBankMap.new()  ## Where a graded path moved the ground (the earth banks).
## The map's path surfaces by slot and its cliff surface (PainterGroundPaths), from the last zone
## rebuild.
var _path_ids := PackedStringArray()
var _cliff_surface := ""
## The zone maps (GroundZoneMaps), kept current per edit; the ground and the skirt share their
## textures.
var _zones := GroundZoneMaps.new()
## The samples edited since the last zone rebuild (AuthoredTerrain.ground_edited), and whether the
## next rebuild is whole (a first paint, a new or rebuilt terrain).
var _zone_dirty := Rect2i()
var _zone_whole := true
## Whether the terrain's skirt was added since the last zone rebuild (_on_terrain_child), and the
## document the maps were last built whole for ([instance id, samples x, samples z]): a skirt on
## that same document (a water swap re-adds it for the river exits) rebuilds on a worker, any
## other synchronously.
var _zone_skirt := false
var _zone_doc: Array = []
## Compact metadata key for the path slot map: [doc instance id, surface ids, base surface, sx, sz]
## (never duplicates or compares whole-map surface_weights).
var _path_meta_key: Array = []
## Samples dirtied since the last path-slot update, plus held-surface edits waiting for
## held_surfaces_written, whole-refresh flag, and monotonic generation counter.
var _path_dirty := Rect2i()
var _path_held_dirty := Rect2i()
var _path_whole := true
var _path_generation := 0
## Which surfaces are painted anywhere, kept from the dirty rect / changed rows each bind sees.
var _path_presence := PainterPathPresence.new()
## Monotonic counter bumped on whole painted-ground changes (tone, sheet, mood, fresh zone build)
## so GroundClipmap invalidates and rebakes without rebuilding on local edit patches.
var _paint_version := 0
## Compact RF waterline height texture shared with structures & props for 0.35 m wet-bank darkening.
var _water_level_tex: ImageTexture = null
## Monotonic water revision and cached bind keys so scrubs/non-water rebuilds skip _bind_wet().
var _wet_rev := 0
var _wet_key: Array = []
var _wet_bind_key: Array = []
## PainterWaterField currently connected for live TerraSession water_level_map refreshes.
var _water_field_bound: PainterWaterField = null
## Authoring-only live contour & slope overlay state (0 off; reset on release, always 0 in Play).
var _contour_mode: int = 0
var _contour_step_m: float = 1.5


## Follows `manager`'s painted_look_changed for the map under `map_container`; called again with
## each new table's container (a map painted under another container is released first).
func attach(manager: Object, map_container: Node3D) -> void:
	if map_container != _container and _map != null:
		release()
	_container = map_container
	if not manager.is_connected(SIGNAL, _on_look_changed):
		manager.connect(SIGNAL, _on_look_changed)


## Paints `map` (a LevelMap) in `state` ({"sheet", "mood", "elevation"}), or re-tones it when it
## is already painted; a different map than the last is released first. False, touching
## nothing, when the sheet or the mood is missing.
func paint(map: Node3D, state: Dictionary) -> bool:
	var same_map := map != null and map == _map
	if not same_map:
		release()
	var sheet := PainterSheet.load_sheet(str(state.get("sheet", "")))
	if map == null or not sheet.has(str(state.get("mood", ""))):
		return false
	applied = {
		"sheet": str(state["sheet"]),
		"mood": str(state["mood"]),
		"elevation": float(state.get("elevation", 45.0))
	}
	if _map == null:
		_map = map
		_bind()
		_zone_whole = true
		_rebuild_zone(false)
	# The map's own sheet: on a stated floor its loose stones take the floor's stone
	# (PainterSheet.floor_id), for every painter this one hands `applied` to.
	if is_instance_valid(_terrain) and _terrain.document != null:
		applied["sheet"] = PainterSheet.floor_id(applied["sheet"], _terrain.document.base_surface)
	var species_count := _species_count()
	if not same_map or species_count != _species_seen:
		_paint_species()
		_species_seen = species_count
	_retone()
	if same_map and _trees != null and _trees.is_active():
		_trees.retone(
			PainterSheet.load_sheet(applied["sheet"]), applied["mood"], applied["elevation"]
		)
	else:
		_paint_trees()
	_marks.sync(self)
	if not same_map or _glb == null:
		_glb = _glb if _glb != null else PainterGlbMap.new()
		_glb.paint(_map, applied, self)
	else:
		_glb.applied = applied
	_buildings = _buildings if _buildings != null else PainterBuildings.new()
	_buildings.paint(_map, applied)
	_village = _village if _village != null else PainterVillage.new()
	_village.paint(_map, applied)
	_ground_occlusion(not same_map)
	_water = _water if _water != null else PainterWater.new()
	_water.paint(_map, applied)
	_water.set_storm_darkness(_storm_darkness)
	_connect_water_field()
	# Propagate wet-bank bindings after buildings, village props, and water field are active.
	_bind_wet()
	# An enclosed place ends at the board's edge, in the void: no ground runs on past it, so the
	# skirt is hidden while the mood is enclosed and shown again under an open one.
	_skirt_hidden = PainterSheet.is_enclosed(sheet, applied["mood"])
	_sync_skirt()
	_sync_clipmap()
	return true


## Hides the terrain's skirt under an enclosed mood (_skirt_hidden), remembering whether it was
## shown so release() and an open mood give it back.
func _sync_skirt() -> void:
	var skirt: MeshInstance3D = _terrain.get_skirt() if is_instance_valid(_terrain) else null
	if skirt == null:
		return
	var id := skirt.get_instance_id()
	if _skirt_hidden and not _hidden_skirts.has(id):
		_hidden_skirts[id] = [skirt, skirt.visible]
		skirt.visible = false
	elif not _skirt_hidden:
		_show_skirts()


## Gives every skirt _sync_skirt hid its visibility back.
func _show_skirts() -> void:
	for id: int in _hidden_skirts:
		var entry: Array = _hidden_skirts[id]
		if is_instance_valid(entry[0]):
			(entry[0] as Node3D).visible = entry[1]
	_hidden_skirts.clear()


## Puts every material back as it was before the first paint() and stops following the map.
func release() -> void:
	if is_instance_valid(_terrain):
		var cm := GroundClipmap.of(_terrain)
		if cm != null and cm.has_override_target():
			cm.set_target(null)
	for host: Object in [_occlusion, _trees, _buildings, _village, _water, _glb]:
		if host != null:
			host.call(&"release")
	_disconnect_water_field()
	_clear_wet_bindings()
	set_contour_overlay(0, 1.5)
	_glb_ground.clear()
	_grid_bound = -1
	_marks.release()
	_unwatch_zone_build()
	_zones.cancel()
	_path_presence.slot_map.cancel()
	_unbind()
	if _ground != null:
		FireLook.unmirror_glow(_ground)
		FireLook.unmirror_glow(_dab)
		FireLook.unmirror_glow(_ground_fast)
	for id: int in _overrides:
		var pair: Array = _overrides[id]
		if is_instance_valid(pair[0]):
			(pair[0] as GeometryInstance3D).material_override = pair[1]
	_overrides.clear()
	_skirt_hidden = false
	_show_skirts()
	for entry: Array in _swapped:
		var mesh := entry[0] as Mesh
		if mesh != null and mesh.surface_get_material(entry[1]) == entry[3]:
			mesh.surface_set_material(entry[1], entry[2])
	_swapped.clear()
	_seen.clear()
	_species_seen = -1
	_map = null
	_terrain = null
	_scatters.clear()
	_cell_handlers.clear()
	_zone_dirty = Rect2i()
	_zone_whole = true
	_zone_skirt = false
	_zone_doc = []
	_path_meta_key = []
	_path_dirty = Rect2i()
	_path_held_dirty = Rect2i()
	_path_whole = true
	_water_level_tex = null
	applied = {}


## Whether anything is painted.
func is_active() -> bool:
	return not applied.is_empty()


## Every stand-in now on a scatter surface. Read by tests.
func stand_ins() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for entry: Array in _swapped:
		out.append(entry[3])
	return out


## The ground's material (null before the first paint()).
func ground_material() -> ShaderMaterial:
	return _ground


## Linear rock/floor tone uniforms for CaveOverhangCollar matching Painted terrain cliffs.
static func cave_collar_tones(sheet_id: String, mood: String, elevation: float) -> Dictionary:
	var sheet := PainterSheet.load_sheet(sheet_id)
	if not sheet.has(mood):
		return {}
	var cliff_base := PainterGroundPaths.cliff_tone(sheet, mood, elevation, "")
	var cliff_pull := PainterSheet.number(sheet, mood, "cliff-pull", elevation)
	var cliff_lift := PainterSheet.number(sheet, mood, "cliff-shade-lift", elevation)
	var rock_ramp := PainterTones.ramp(
		sheet,
		mood,
		GroundRoles.TONE_ROLE["rock"],
		elevation,
		"ground-",
		cliff_base,
		cliff_pull,
		cliff_lift
	)
	var floor_ramp := PainterTones.ramp(
		sheet, mood, GroundRoles.TONE_ROLE["floor"], elevation, "ground-"
	)
	return {
		&"rock_shd": PainterTones.linear(rock_ramp[0]),
		&"rock_lit": PainterTones.linear(rock_ramp[2]),
		&"floor_shd": PainterTones.linear(floor_ramp[0]),
		&"floor_lit": PainterTones.linear(floor_ramp[2]),
		&"key_lit": PainterScene.key_lit_in(sheet, mood, elevation),
	}


## The lean clipmap ground material for flat settled chunks (null before the first paint()).
func ground_fast_material() -> ShaderMaterial:
	return _ground_fast


# ---------------------------------------------------------------- following the map


func _on_look_changed(state: Dictionary) -> void:
	if state.is_empty():
		release()
		return
	var map: Node3D = null
	if is_instance_valid(_container):
		map = _container.get_node_or_null(LEVEL_MAP) as Node3D
	paint(map, state)


func _bind() -> void:
	_terrain = _map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	if _terrain != null:
		_terrain.child_entered_tree.connect(_on_terrain_child)
		_terrain.ground_edited.connect(_on_ground_edited)
		_terrain.held_surfaces_written.connect(_on_held_surfaces_written)
		for child in _terrain.get_children():
			_dress(child)
	for child in _map.get_children():
		if _is_plant_source(child):
			_bind_scatter(child)
	# A source made later (the eye view's rim, the village's field plants) is followed likewise.
	_map.child_entered_tree.connect(_on_map_child)


## True for a scatter or the village's field plants.
static func _is_plant_source(node: Node) -> bool:
	return node is AuthoredScatter or node is AuthoredFieldPlants


func _bind_scatter(scatter: Node) -> void:
	if scatter in _scatters:
		return
	var on_cells := _on_cells_applied.bind(scatter)
	_cell_handlers[scatter.get_instance_id()] = on_cells
	scatter.cells_applied.connect(on_cells)
	scatter.species_added.connect(_on_species_added)
	scatter.visibility_changed.connect(_on_scatter_shown)
	_scatters.append(scatter)


func _on_map_child(node: Node) -> void:
	if not _is_plant_source(node) or applied.is_empty():
		return
	_bind_scatter(node)
	# PainterTrees keeps the same array: it only needs its child watch on the new scatter.
	_paint_trees()


## A scatter shown or hidden (the eye view's rim): its painted trees come or go with it.
func _on_scatter_shown() -> void:
	if _trees != null:
		_trees.sync()


func _unbind() -> void:
	_field.release()
	if is_instance_valid(_map) and _map.child_entered_tree.is_connected(_on_map_child):
		_map.child_entered_tree.disconnect(_on_map_child)
	if is_instance_valid(_terrain):
		if _terrain.child_entered_tree.is_connected(_on_terrain_child):
			_terrain.child_entered_tree.disconnect(_on_terrain_child)
		if _terrain.ground_edited.is_connected(_on_ground_edited):
			_terrain.ground_edited.disconnect(_on_ground_edited)
		if _terrain.held_surfaces_written.is_connected(_on_held_surfaces_written):
			_terrain.held_surfaces_written.disconnect(_on_held_surfaces_written)
	for scatter in _scatters:
		if not is_instance_valid(scatter):
			continue
		var on_cells: Callable = _cell_handlers.get(scatter.get_instance_id(), Callable())
		if on_cells.is_valid() and scatter.cells_applied.is_connected(on_cells):
			scatter.cells_applied.disconnect(on_cells)
		if scatter.species_added.is_connected(_on_species_added):
			scatter.species_added.disconnect(_on_species_added)
		if scatter.visibility_changed.is_connected(_on_scatter_shown):
			scatter.visibility_changed.disconnect(_on_scatter_shown)


func _on_terrain_child(node: Node) -> void:
	if node is GroundClipmap:
		_sync_clipmap(node as GroundClipmap)
		return
	_dress(node)
	if str(node.name) == AuthoredTerrain.SKIRT_NAME:
		# The skirt is built last by every AuthoredTerrain.build(): the document may be new. A water
		# swap re-adds it too (apply_river_exits), on the document the maps show: _rebuild_zone.
		if _occlusion != null:
			_occlusion.ground_edited(Rect2i())
		_zone_skirt = true
		_queue_zone()


## An edit of the samples in `rect`: the next zone rebuild redoes that rectangle (GroundZoneMaps)
## and scans only `rect` for path-slot presence updates.
func _on_ground_edited(rect: Rect2i) -> void:
	_zone_dirty = _zone_dirty.merge(rect) if _zone_dirty.has_area() else rect
	_path_dirty = _path_dirty.merge(rect) if _path_dirty.has_area() else rect
	if is_instance_valid(_terrain) and _terrain.held_surfaces.is_valid():
		_path_held_dirty = _path_held_dirty.merge(rect) if _path_held_dirty.has_area() else rect
	_queue_zone()
	if _occlusion != null:
		_occlusion.ground_edited(rect)
	_queue_occlusion()


func _on_held_surfaces_written() -> void:
	if _path_held_dirty.has_area():
		_path_dirty = (
			_path_dirty.merge(_path_held_dirty) if _path_dirty.has_area() else _path_held_dirty
		)
		_path_held_dirty = Rect2i()
	else:
		_path_whole = true
	_queue_zone()


## A landing of `cells` of `scatter`: the painted trees follow those cells alone. The stand-in and
## grass-mark passes run only when the scatters' resolved species changed (a landing of known
## species alone costs 2 to 3 ms of them); a rebuilt or new node keeps or catches its stand-in and
## mark by itself. The placed props' nodes are marked on every landing of theirs
## (PainterPlantTone.mark_placed).
func _on_cells_applied(cells: Array[Vector2i], scatter: Node) -> void:
	var count := _species_count()
	if count != _species_seen:
		_species_seen = count
		_tone_new(_paint_species())
		_marks.sync(self)
	elif str(scatter.name) == MapSourceLoader.PROPS_NODE:
		PainterPlantTone.mark_placed([scatter])
	if _trees != null:
		_trees.sync_cells(scatter, cells)
	_queue_occlusion()


func _on_species_added(_materials: Array[ShaderMaterial]) -> void:
	_species_seen = _species_count()
	_tone_new(_paint_species())
	_marks.sync(self)
	if _trees != null:
		_trees.sync()
	_queue_occlusion()


# ---------------------------------------------------------------- contact occlusion


## Starts (or re-tones) the contact occlusion host (PainterOcclusion) and follows what changes its
## footprints: the painted trees' installs, the structures coming and going.
func _ground_occlusion(bind_now: bool = true) -> void:
	if _occlusion == null:
		_occlusion = PainterOcclusion.new()
		bind_now = true
	if bind_now:
		_occlusion.bind(self, _map)
	var sheet := PainterSheet.load_sheet(applied["sheet"])
	_occlusion.retone(sheet, applied["mood"], applied["elevation"])
	if _trees != null and not _trees.changed.is_connected(_queue_occlusion):
		_trees.changed.connect(_queue_occlusion)
	var structures: Node = _buildings._structures if _buildings != null else null
	if (
		structures != null
		and not structures.child_entered_tree.is_connected(_on_structures_changed)
	):
		structures.child_entered_tree.connect(_on_structures_changed)
		structures.child_exiting_tree.connect(_on_structures_changed)


func _on_structures_changed(_node: Node) -> void:
	_queue_occlusion()


func _queue_occlusion() -> void:
	if _occlusion != null and not applied.is_empty():
		_occlusion.queue()


## The contact occlusion host, null before the first paint().
func occlusion() -> PainterOcclusion:
	return _occlusion


## The ground's materials: the authored ground's (including lean clipmap) and a GLB map's terrain's.
func ground_materials() -> Array[ShaderMaterial]:
	var out := _authored_grounds()
	out.append_array(_glb_ground)
	return out


## The authored ground's three classic-layout siblings (chunks, skirt, dabs);
## test_painter_ground_siblings pins uniform parity across these three.
func siblings() -> Array[ShaderMaterial]:
	_ground_material()
	return [_ground, _skirt, _dab]


## Every authored ground material that must receive shared dynamic and tone parameters (including
## the lean clipmap material for flat settled chunks).
func _authored_grounds() -> Array[ShaderMaterial]:
	_ground_material()
	return [_ground, _skirt, _dab, _ground_fast]


## The small stones' dabs' material (PainterDabs draws its meshes with it).
func dab_material() -> ShaderMaterial:
	_ground_material()
	return _dab


## The ground a GLB map's terrain mesh is dressed in (PainterGlbMap): a copy of the authored
## ground's material, so it takes the same sheet numbers; the host sets what is the mesh's own.
func make_glb_ground() -> ShaderMaterial:
	var material := _ground_material().duplicate() as ShaderMaterial
	material.shader = load(GROUND_SHADER) as Shader
	material.set_meta(META, true)
	_glb_ground.append(material)
	return material


## A painted solid for a prop surface of `original` (a GLB map's own mesh; PainterGlbMap), null when
## `original` is not a standard material. Not toned (the host tones it).
func prop_stand_in(
	mesh: Mesh, original: Material, entry: Dictionary, height: float
) -> ShaderMaterial:
	var stand_in := stand_in_of(original, entry, height)
	if stand_in != null:
		stand_in.set_shader_parameter(&"selector_extent", mesh.get_aabb().size * 0.5)
	return stand_in


## Tones the plants `added` (swap_surface's records) now, when something is painted.
func tone_added(added: Array) -> void:
	_tone_new(added)


## The materials that darken at their base: the rocks' and logs' stand-ins and the trees' own.
func base_materials() -> Array[ShaderMaterial]:
	var out: Array[ShaderMaterial] = []
	for entry: Array in _swapped:
		if int(entry[4]["kind"]) == PainterPlantRoles.KIND_SOLID:
			out.append(entry[3])
	if _glb != null:
		out.append_array(_glb.base_materials())
	if _trees != null:
		out.append_array(_trees.materials())
		if _trees.fast_material != null:
			out.append(_trees.fast_material)
	return out


## The instance ids of the scatter meshes drawn as stones and wood (rocks, logs, stumps, and the
## bark of the trees the painter does not grow): the solids whose footprint the ground's field
## holds. Each maps to whether the mesh also carries a leaf surface (an acacia's or a palm's
## crown: a tree, whose pool is a crown's disc).
func solid_meshes() -> Dictionary:
	var out := {}
	var leafy := {}
	for entry: Array in _swapped:
		var id := (entry[0] as Mesh).get_instance_id()
		if int(entry[4]["kind"]) != PainterPlantRoles.KIND_SOLID:
			leafy[id] = true
		elif str(entry[4]["role"]) in ["stone", "bark", PainterPlantRoles.CHARCOAL_ROLE]:
			out[id] = false
	for id: int in out:
		out[id] = leafy.has(id)
	return out


## The plant sources painted: the map's scatters and its village field plants.
func scatters() -> Array:
	return _scatters


## The map's extent in meters (zero before a terrain is bound).
func map_extent() -> Vector2:
	if is_instance_valid(_terrain) and _terrain.document != null:
		return _terrain.document.extent_m()
	return Vector2.ZERO


## Draws the scatter's mapped trees painted (PainterTrees), or re-tones and re-syncs them.
func _paint_trees() -> void:
	if _trees == null:
		_trees = PainterTrees.new()
	var doc: MapDocument = _terrain.document if is_instance_valid(_terrain) else null
	_trees.paint(_map, _scatters, doc, applied)


## The painted trees, null before the first paint().
func trees() -> PainterTrees:
	return _trees


## The painted buildings, null before the first paint().
func buildings() -> PainterBuildings:
	return _buildings


## The painted water, null before the first paint().
func water() -> PainterWater:
	return _water


## Syncs weather-driven storm darkness (SK1) onto Painted water reflections.
func set_weather(weather: Dictionary) -> void:
	_storm_darkness = float(PainterScene.weather_cloud_params(0.0, weather)["cloud_storm_darkness"])
	if _water != null:
		_water.set_storm_darkness(_storm_darkness)


## The meadow grass marks host (PainterGrassMarks).
func grass_marks() -> PainterGrassMarks:
	return _marks


## The GLB map's host, null before the first paint(). Read by tests.
func glb_map() -> PainterGlbMap:
	return _glb


# ---------------------------------------------------------------- the ground


## Puts the painted ground on a terrain chunk or the skirt (anything else is left).
func _dress(node: Node) -> void:
	if node is GroundGrid:
		# The displaced grid's tiles: the ground's material (its grid uniforms: _ground_material()).
		var tiles := (node as GroundGrid).tiles()
		for t in tiles:
			_dress_as(tiles[t], _ground_material())
		return
	var geometry := node as GeometryInstance3D
	if geometry == null or _overrides.has(geometry.get_instance_id()):
		return
	var named := str(node.name)
	var material: ShaderMaterial = null
	if named.begins_with(AuthoredTerrain.CHUNK_NAME_PREFIX):
		material = _ground_material()
	elif named == AuthoredTerrain.SKIRT_NAME:
		_ground_material()
		material = _skirt
		_sync_skirt.call_deferred()
		# The channel patch where a river leaves the map is a child of the skirt with the skirt's
		# own Classic material: left so, it would show as a dark, unbrushed rectangle against the
		# painted ground. UV is the map-frame XZ, as the skirt's.
		var patch := node.get_node_or_null(SkirtExits.CHANNEL_NAME)
		if patch != null:
			_dress_as(patch as GeometryInstance3D, material)
	if material == null:
		return
	_dress_as(geometry, material)


## Draws `geometry` with `material`, remembering what it had (released with the rest).
func _dress_as(geometry: GeometryInstance3D, material: ShaderMaterial) -> void:
	if geometry == null or _overrides.has(geometry.get_instance_id()):
		return
	_overrides[geometry.get_instance_id()] = [geometry, geometry.material_override]
	geometry.material_override = material


func _ground_material() -> ShaderMaterial:
	if _ground == null:
		_ground = _new_ground(GROUND_SHADER)
		_skirt = _new_ground(GROUND_SHADER)
		_dab = _new_ground(DAB_SHADER)
		_ground_fast = _new_ground(GROUND_CLIP_FAST_SHADER)
		for material: ShaderMaterial in [_ground, _skirt, _dab]:
			material.set_shader_parameter(&"brushes", PainterBrushes.texture())
			material.set_shader_parameter(&"brushes_present", true)
		_skirt.set_shader_parameter(&"skirt", true)
		_grid_bound = -1
	# The displaced grid's uniforms (on for a terrain the grid draws, else off), on all authored
	# ground materials so lean and combined chunks stay equal; the skirt and dabs never displace.
	var grid: GroundGrid = _terrain.ground_grid if is_instance_valid(_terrain) else null
	var grid_id := grid.get_instance_id() if grid != null else 0
	if grid_id != _grid_bound:
		_grid_bound = grid_id
		for material: ShaderMaterial in [_ground, _skirt, _dab, _ground_fast]:
			GroundGrid.bind(material, grid)
	# The persistent ground fire (FireField) binds its bake to the terrain's own material, which
	# these replace: they take the same bake and draw the char and the glow their own way. (The
	# skirt lies past the map, where no fire burns.)
	for material: ShaderMaterial in [_ground, _dab, _ground_fast]:
		if not FireLook.glow_mirrors.has(material):
			FireLook.mirror_glow(
				material, _terrain.get_material() if is_instance_valid(_terrain) else null
			)
	return _ground


static func _new_ground(path: String) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = load(path) as Shader
	material.set_meta(META, true)
	return material


func _queue_zone() -> void:
	if _zone_queued:
		return
	_zone_queued = true
	_rebuild_zone.call_deferred()


## A rebuild while a stroke is held that waits for a later frame (ZONE_HELD_EVERY); the edits wait
## in the dirty rects meanwhile. The stroke's end queues its own rebuild, which runs at once.
func _wait_zone() -> void:
	if _zone_waiting:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	_zone_waiting = true
	if not tree.process_frame.is_connected(_on_zone_wait):
		tree.process_frame.connect(_on_zone_wait, CONNECT_ONE_SHOT)


func _on_zone_wait() -> void:
	if _zone_waiting:
		_zone_waiting = false
		_queue_zone()


## Brings the ground's maps up to the terrain's document, once a frame after an edit: the shading
## field (PainterGroundField), the zone maps (GroundZoneMaps: r meadow share, g path, b rock,
## a shore, and the char and biome zone maps; whole after a first paint or a terrain build, else
## the edited rectangle alone), the path slot map (only when the painted surfaces changed: a sculpt
## step leaves it) and the cliff surface.
func _rebuild_zone(bind_wet: bool = true) -> void:
	_zone_queued = false
	if not is_instance_valid(_terrain) or _terrain.document == null:
		_queue_occlusion()
		return
	if _terrain.stroke_held:
		var frame := Engine.get_process_frames()
		if frame - _zone_held_frame < ZONE_HELD_EVERY:
			_wait_zone()
			return
		_zone_held_frame = frame
	_zone_waiting = false
	_queue_occlusion()
	var started := Time.get_ticks_usec()
	var doc := _terrain.document
	var targets := _authored_grounds()
	# One field for the map and the skirt (the texture object is shared, as the zone map's): past
	# the border the skirt's reads clamp to the border's texel (painter_ground.gdshader).
	_field.sync(_terrain, targets)
	_banks.sync(doc, targets)
	var doc_key := [doc.get_instance_id(), doc.samples_x(), doc.samples_z()]
	# The water's shore is read live from the wet tiles once the ground has them
	# (GroundZoneMaps.wet_live); the change of plan rebuilds the map on a worker as any plan change.
	var grid := _terrain.ground_grid
	var live := grid != null and is_instance_valid(grid) and grid.wet_tiles()
	if live != _zones.wet_live:
		_zones.wet_live = live
		_zone_dirty = Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	var fresh := _zone_whole or _zones.zone == null or (_zone_skirt and doc_key != _zone_doc)
	if fresh:
		_zones.build(doc)
		_zone_whole = false
		_zone_skirt = false
		_zone_doc = doc_key
		_zone_dirty = Rect2i()
		_path_whole = true
		_paint_version += 1
		_wet_rev += 1
	elif _zone_skirt:
		# The skirt again on the document the maps show (a water swap's river exits): the whole build
		# still runs, as a terrain build's would, but on a worker, so the swap frame never waits for it
		# (it costs 144.5 ms there); the ground draws the maps it has until it lands, and edits
		# meanwhile wait in _zone_dirty as for any worker build.
		_zones.build_async(doc)
		_watch_zone_build()
		_zone_skirt = false
		_zone_dirty = Rect2i()
		_path_whole = true
		_wet_rev += 1
	elif _zones.building():
		pass  # Edits wait in _zone_dirty for the landing (_on_zone_frame), which queues this again.
	elif _zone_dirty.has_area() and _terrain.held_surfaces.is_valid():
		# A held paint stroke on the terrain core: the rect reads the derive's planes; its settled
		# write (held_surfaces_written, bound persistently in _bind) flushes the path slots.
		if _zones.update_from(doc, _zone_dirty, _terrain.held_surfaces):
			_zone_dirty = Rect2i()
			if _zones.building():
				_watch_zone_build()
	elif _zone_dirty.has_area() and not _terrain.water_dressing_pending():
		if _zones.wants_whole(doc, _zone_dirty):
			# A whole build after an edit (a changed plan, a rect about the whole grid) runs on a
			# worker; the ground draws the maps it has until it lands.
			_zones.build_async(doc)
			_watch_zone_build()
		elif _zones.wants_worker(doc, _zone_dirty):
			# A large rect (a river landing's: 31 ms here) on a worker too, the same bytes a frame
			# or two later.
			_zones.update_async(doc, _zone_dirty)
			_watch_zone_build()
		else:
			_zones.update(doc, _zone_dirty)
		_zone_dirty = Rect2i()
	# (The first water on a map, or the last one gone, changes the zone plan: the update would build
	# whole now, and the terrain's dressing refresh two frames on marks the grid for a second whole
	# build. The edit waits in _zone_dirty for that mark: one build.)
	var extent := doc.extent_m()
	for material: ShaderMaterial in targets:
		material.set_shader_parameter(&"zone_map", _zones.zone_texture())
		material.set_shader_parameter(&"zone_present", true)
		material.set_shader_parameter(&"char_map", _zones.char_texture())
		material.set_shader_parameter(&"char_present", _zones.char_texture() != null)
		material.set_shader_parameter(&"zone2_map", _zones.biome_texture())
		material.set_shader_parameter(&"zone2_present", _zones.biome_texture() != null)
		material.set_shader_parameter(&"layer_grid_origin", -extent * 0.5)
		material.set_shader_parameter(&"layer_grid_step", doc.sample_step())
		material.set_shader_parameter(&"half_extent", extent * 0.5)
		material.set_shader_parameter(&"skirt_fall", AuthoredTerrain.SKIRT_FADE_M)
		material.set_shader_parameter(
			&"base_meadow", 1.0 if GroundRoles.surface_role(doc.base_surface) == "meadow" else 0.0
		)
	var paths_at := Time.get_ticks_usec()
	var meta_key: Array = [
		doc.get_instance_id(), doc.surface_ids, doc.base_surface, doc.samples_x(), doc.samples_z()
	]
	var whole_paths := _path_whole or meta_key != _path_meta_key
	var paths_changed := whole_paths or _path_dirty.has_area()
	var dirty_for_paths := Rect2i() if whole_paths else _path_dirty
	var ids := PainterGroundPaths.bind(targets, doc, paths_changed, _path_presence, dirty_for_paths)
	if paths_changed:
		meta_key[1] = doc.surface_ids.duplicate()
		_path_meta_key = meta_key
		_path_whole = false
		_path_dirty = Rect2i()
		_path_generation += 1
	last_paths_usec = Time.get_ticks_usec() - paths_at
	var cliff := PainterGroundPaths.cliff_surface(doc)
	var changed := ids != _path_ids or cliff != _cliff_surface
	_path_ids = ids
	_cliff_surface = cliff
	if changed and not applied.is_empty():
		var sheet := PainterSheet.load_sheet(applied["sheet"])
		_tone_ground(sheet, applied["mood"], applied["elevation"])
	if bind_wet:
		_bind_wet()
	last_zone_usec = Time.get_ticks_usec() - started


## Gives the ground, structures, and village props the terrain's wet dressing (its wet line
## darkens the bank in a brush-edged band, and darkens stone piers, boulders, walls, and docks
## within 0.35 m above waterline when water_present and water_level_map_present are true).
## Explicitly clears stale wet uniforms when switching onto a dry authored or dry GLB map.
func _bind_wet() -> void:
	if not is_instance_valid(_terrain) or _terrain.document == null:
		_clear_wet_bindings()
		return
	var wet := _terrain.get_water_texture()
	var doc := _terrain.document
	var wf: WaterField = _water.field().field if _water != null and _water.field() != null else null
	var id_of := func(o: Object) -> int: return o.get_instance_id() if o != null else 0
	var bldg_id: int = id_of.call(_buildings)
	var vill_id: int = id_of.call(_village)
	var wet_id: int = id_of.call(wet)
	var key := [
		Vector4i(doc.get_instance_id(), wet_id, id_of.call(wf), doc.water_bodies.size()),
		Vector4i(_wet_rev, bldg_id, vill_id, _glb_ground.size()),
	]
	if key == _wet_key:
		return
	_wet_key = key
	for material: ShaderMaterial in ground_materials() if _ground != null else _glb_ground:
		material.set_shader_parameter(&"water_weights", wet)
		material.set_shader_parameter(&"water_present", wet != null)
	var extent := doc.extent_m()
	var step := doc.sample_step()
	var wl_tex := _build_water_level_texture(doc, wet != null)
	var has_wet := wet != null and wl_tex != null
	var wl_id := wl_tex.get_instance_id() if has_wet else 0
	var bind_key := [
		Vector3i(wet_id if has_wet else 0, wl_id, int(has_wet)),
		Vector2i(bldg_id, vill_id),
		extent,
		step,
	]
	if bind_key == _wet_bind_key:
		return
	_wet_bind_key = bind_key
	_set_wet_targets(wet if has_wet else null, wl_tex if has_wet else null, -extent * 0.5, step)


## Explicitly clears all wet-bank and live-water grid uniforms across ground, structures, and props
## so switching from a wet map to a dry authored or dry GLB map never leaks stale wet textures.
func _clear_wet_bindings() -> void:
	_water_level_tex = null
	_wet_key = []
	_wet_bind_key = []
	_wet_rev += 1
	for material: ShaderMaterial in ground_materials() if _ground != null else _glb_ground:
		material.set_shader_parameter(&"water_weights", null)
		material.set_shader_parameter(&"water_present", false)
		material.set_shader_parameter(&"grid_wd", null)
		material.set_shader_parameter(&"grid_wd_on", false)
	_set_wet_targets(null, null, Vector2.ZERO, Vector2.ONE)


func _set_wet_targets(
	wet: ImageTexture, wl_tex: ImageTexture, origin: Vector2, step: Vector2
) -> void:
	var on := wet != null and wl_tex != null
	var params: Dictionary = {
		&"water_weights": wet,
		&"water_present": on,
		&"water_level_map": wl_tex,
		&"water_level_map_present": on,
	}
	if on:
		params[&"layer_grid_origin"] = origin
		params[&"layer_grid_step"] = step
	if _buildings != null:
		_buildings.set_wet_binding(params)
	if _village != null:
		_village.set_wet_binding(params)


func _connect_water_field() -> void:
	var wf: PainterWaterField = _water.field() if _water != null else null
	if wf == _water_field_bound:
		return
	_disconnect_water_field()
	if wf != null and not wf.field_updated.is_connected(_on_water_field_updated):
		wf.field_updated.connect(_on_water_field_updated)
		_water_field_bound = wf


func _disconnect_water_field() -> void:
	if _water_field_bound != null and is_instance_valid(_water_field_bound):
		if _water_field_bound.field_updated.is_connected(_on_water_field_updated):
			_water_field_bound.field_updated.disconnect(_on_water_field_updated)
	_water_field_bound = null


func _on_water_field_updated() -> void:
	_wet_rev += 1
	if not applied.is_empty():
		_bind_wet()


## Builds a compact (<= 256 px) nearest-filtered FORMAT_RF texture storing local waterline Y meters
## (dilated over the bank apron so piers/walls beside water read exact waterline height; -1000 dry).
@warning_ignore("integer_division")
func _build_water_level_texture(doc: MapDocument, has_wet: bool) -> ImageTexture:
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	var n := sx * sz
	if not has_wet or sx < 2 or sz < 2:
		_water_level_tex = null
		return null
	var levels := PackedFloat32Array()
	var wf_w := PackedFloat32Array()
	if _water != null and _water.field() != null and _water.field().field != null:
		var wf: WaterField = _water.field().field
		if wf.ew.size() == n and wf.w.size() == n:
			levels = wf.ew
			wf_w = wf.w
	if levels.size() != n and is_instance_valid(_map):
		var aw := _map.get_node_or_null(NodePath(AuthoredWater.NODE_NAME)) as AuthoredWater
		if aw != null and aw.levels.size() == n:
			levels = aw.levels
	if levels.size() != n and not doc.water_bodies.is_empty():
		levels = WaterGeometry.levels(doc)
	if levels.size() != n:
		_water_level_tex = null
		return null
	var stride := maxi(1, ceili(float(maxi(sx, sz)) / 256.0))
	var nx := maxi(2, ceili(float(sx) / float(stride)))
	var nz := maxi(2, ceili(float(sz) / float(stride)))
	var grid := PackedFloat32Array()
	grid.resize(nx * nz)
	grid.fill(-1000.0)
	var heights := doc.heights
	var has_h := heights.size() == n
	var has_wf_w := wf_w.size() == n
	var dry_cut := WaterGeometry.DRY * 0.5
	var any := false
	for j in nz:
		var src_row := mini(j * stride, sz - 1) * sx
		var dst_row := j * nx
		for i in nx:
			var at := src_row + mini(i * stride, sx - 1)
			if (wf_w[at] if has_wf_w else levels[at]) > dry_cut:
				var lv := levels[at]
				if not has_h or lv > heights[at] - 0.05:
					grid[dst_row + i] = lv
					any = true
	if not any:
		_water_level_tex = null
		return null
	# Dilate waterline height across the full 1.5 m bank apron so nearest-filtered samples on any
	# structure/prop texel with water_weights.a > 0.15 always read a valid waterline Y.
	var step := doc.sample_step()
	var dilate_passes := maxi(4, ceili(1.5 / maxf(minf(step.x, step.y) * float(stride), 0.25)))
	var tmp := grid.duplicate()
	for _pass in dilate_passes:
		for j in nz:
			var row := j * nx
			for i in nx:
				var best := grid[row + i]
				if best <= -900.0:
					var nb := maxf(grid[row + maxi(i - 1, 0)], grid[row + mini(i + 1, nx - 1)])
					best = maxf(best, nb)
				tmp[row + i] = best
		for j in nz:
			var row := j * nx
			for i in nx:
				var best := tmp[row + i]
				if best <= -900.0:
					var ua := tmp[maxi(j - 1, 0) * nx + i]
					var ub := tmp[mini(j + 1, nz - 1) * nx + i]
					best = maxf(best, maxf(ua, ub))
				grid[row + i] = best
	var img := Image.create_from_data(nx, nz, false, Image.FORMAT_RF, grid.to_byte_array())
	var t := _water_level_tex
	var reuse := t != null and t.get_width() == nx and t.get_height() == nz
	if reuse and t.get_format() == Image.FORMAT_RF and DisplayServer.get_name() != "headless":
		t.update(img)
	else:
		_water_level_tex = ImageTexture.create_from_image(img)
	return _water_level_tex


## The zone maps (tests and probes).
func zones() -> GroundZoneMaps:
	return _zones


## The ground's shading field keeper (tests, probes).
func ground_field() -> PainterGroundField:
	return _field


## Lands a worker zone build or update and a worker shading update in flight now and applies the
## edits that waited for them (tests, probes); false when none was in flight.
func finish_zones() -> bool:
	var landed := false
	# The edits that waited may start another worker update; a few rounds settle any queue.
	for _round in 4:
		var shaded := _field.finish()
		var zoned := _zones.finish()
		if not (shaded or zoned):
			break
		landed = true
		_unwatch_zone_build()
		_rebuild_zone()
	return landed


## Polls the worker zone build once a frame until it lands (GroundZoneMaps.build_async).
func _watch_zone_build() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_on_zone_frame):
		tree.process_frame.connect(_on_zone_frame)


func _unwatch_zone_build() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_on_zone_frame):
		tree.process_frame.disconnect(_on_zone_frame)


## A frame while the worker zone build runs: once it has landed (its textures uploaded), the edits
## that arrived meanwhile update their rect and the materials rebind in this frame's zone rebuild.
func _on_zone_frame() -> void:
	if _zones.building() and not _zones.poll():
		return
	_unwatch_zone_build()
	_queue_zone()


# ---------------------------------------------------------------- the scatter


## How many species the plant sources have resolved (the field plants, with no count of their own,
## by their short resolved list).
func _species_count() -> int:
	var count := 0
	for scatter in _scatters:
		if not is_instance_valid(scatter):
			continue
		if scatter is AuthoredScatter:
			count += (scatter as AuthoredScatter).resolved_species_count()
		else:
			count += (scatter as AuthoredFieldPlants).resolved_species().size()
	return count


## Paints every resolved species not looked at yet; returns the new [mesh, surface, original,
## stand-in, entry] records.
func _paint_species() -> Array:
	PainterPlantTone.mark_placed(_scatters)
	var added: Array = []
	for scatter in _scatters:
		if not is_instance_valid(scatter):
			continue
		var species: Dictionary = scatter.resolved_species()
		for asset_id: String in species:
			var record: Dictionary = species[asset_id]
			var mesh := record["mesh"] as Mesh
			if mesh == null or _seen.has(mesh.get_instance_id()):
				continue
			_seen[mesh.get_instance_id()] = true
			var entry := PainterPlantRoles.of_record(asset_id, record)
			if entry.is_empty():
				continue
			for i in mesh.get_surface_count():
				var swap := swap_surface(
					mesh,
					i,
					PainterPlantRoles.for_surface(entry, mesh.surface_get_material(i), mesh, i),
					float(record["height"])
				)
				if not swap.is_empty():
					added.append(swap)
	return added


## Puts a painted stand-in of `surface_entry` (PainterPlantRoles.of's shape) on surface `i` of
## `mesh`, remembering the original (released with the rest); the new [mesh, i, original, stand-in,
## entry] record, or [] when the surface's material cannot be stood in for. Not toned: the caller
## tones what it adds (_tone_new). Shared by the authored scatter's species and a GLB map's
## (PainterGlbMap).
func swap_surface(mesh: Mesh, i: int, surface_entry: Dictionary, height: float) -> Array:
	var original := mesh.surface_get_material(i)
	var stand_in := stand_in_of(original, surface_entry, height)
	if stand_in == null:
		return []
	var extent := mesh.get_aabb().size * 0.5
	stand_in.set_shader_parameter(&"selector_extent", extent)
	if int(surface_entry["kind"]) == PainterPlantRoles.KIND_GRASS:
		# A wide tuft is cut by painted dabs from the layouts' array (PainterTuftAtlas).
		stand_in.set_shader_parameter(
			&"tuft_atlas", PainterTuftAtlas.for_tuft(extent, maxf(height, 0.05))
		)
	mesh.surface_set_material(i, stand_in)
	var swap := [mesh, i, original, stand_in, surface_entry]
	_swapped.append(swap)
	return swap


## The painted material standing in for `original` (null when it cannot: no material, or one
## that is neither a wind material nor an imported one). Static: the painted village's baked decor
## makes its own (PainterVillage). A wind material is a ShaderMaterial that carries the wind
## category's meta or the vertex wind.
static func stand_in_of(original: Material, entry: Dictionary, height: float) -> ShaderMaterial:
	var stand_in: ShaderMaterial = null
	var wind := (
		original is ShaderMaterial
		and (
			original.has_meta("wind_category")
			or original.get_shader_parameter(&"use_vertex_wind") != null
		)
	)
	if wind:
		stand_in = (original as ShaderMaterial).duplicate() as ShaderMaterial
		stand_in.shader = load(PLANT_SHADER) as Shader
	elif original is BaseMaterial3D:
		var source := original as BaseMaterial3D
		stand_in = ShaderMaterial.new()
		stand_in.shader = load(SOLID_SHADER) as Shader
		stand_in.set_shader_parameter(&"albedo_texture", source.albedo_texture)
		stand_in.set_shader_parameter(
			&"cutout", source.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
		)
		stand_in.set_shader_parameter(&"alpha_scissor", source.alpha_scissor_threshold)
	if stand_in == null:
		return null
	stand_in.set_meta(META, true)
	stand_in.set_meta(WindFoliage.META_STAND_IN, original)
	stand_in.set_shader_parameter(&"kind", int(entry["kind"]))
	stand_in.set_shader_parameter(&"selector_height", maxf(height, 0.05))
	stand_in.set_shader_parameter(&"casts_shadow", not bool(entry["ground_cover"]))
	return stand_in


# ---------------------------------------------------------------- tones


func _retone() -> void:
	if applied.is_empty():
		return
	var sheet := PainterSheet.load_sheet(applied["sheet"])
	var mood: String = applied["mood"]
	var elevation: float = applied["elevation"]
	_tone_ground(sheet, mood, elevation)
	for swap: Array in _swapped:
		PainterPlantTone.tone(swap[3], swap[4], sheet, mood, elevation)
	if _glb != null:
		_glb.retone(sheet, mood, elevation)


func _tone_new(added: Array) -> void:
	if applied.is_empty() or added.is_empty():
		return
	var sheet := PainterSheet.load_sheet(applied["sheet"])
	for swap: Array in added:
		PainterPlantTone.tone(swap[3], swap[4], sheet, applied["mood"], applied["elevation"])


func _tone_ground(sheet: Dictionary, mood: String, elevation: float) -> void:
	var lit := PackedVector3Array()
	var shade := PackedVector3Array()
	for role: String in GroundRoles.ROLES:
		var base := Vector3(-1.0, 0.0, 0.0)
		var pull := 1.0
		var shade_lift := 0.0
		if GroundRoles.DERIVED.has(role):
			base = PainterTones.derived(sheet, mood, role, elevation)
		elif role == "rock":
			# The cliff stone (PainterGroundPaths): its own tone and a lighter, less pulled shade.
			base = PainterGroundPaths.cliff_tone(sheet, mood, elevation, _cliff_surface)
			pull = PainterSheet.number(sheet, mood, "cliff-pull", elevation)
			shade_lift = PainterSheet.number(sheet, mood, "cliff-shade-lift", elevation)
		var ramp := PainterTones.ramp(
			sheet, mood, GroundRoles.TONE_ROLE[role], elevation, "ground-", base, pull, shade_lift
		)
		var colors: Array[Vector3] = []
		for at: int in [2, 5, 0, 3]:
			var c := PainterTones.linear(ramp[at])
			colors.append(GroundRoles.char_of(c) if role == "char" else c)
		lit.append_array([colors[0], colors[1]])
		shade.append_array([colors[2], colors[3]])
	var num := func(prop: String) -> float: return PainterSheet.number(sheet, mood, prop, elevation)
	var tone := func(role: String) -> Vector3:
		return PainterTones.linear(PainterSheet.tone(sheet, mood, role, elevation))
	var grounds := ground_materials()
	var paths := PainterGroundPaths.tones(sheet, mood, elevation, _path_ids)
	for material: ShaderMaterial in grounds:
		material.set_shader_parameter(&"g_lit", lit)
		material.set_shader_parameter(&"g_shd", shade)
		PainterGroundPaths.set_tones(material, paths)
		material.set_shader_parameter(&"cliff_edge", num.call("cliff-edge"))
		material.set_shader_parameter(&"cliff_strata", num.call("cliff-strata"))
		material.set_shader_parameter(&"litter_col", tone.call("litter"))
		material.set_shader_parameter(&"drift_col", tone.call("drift"))
		material.set_shader_parameter(&"drift", num.call("drift-marks"))
		material.set_shader_parameter(&"litter", num.call("litter-marks"))
		material.set_shader_parameter(&"patches", num.call("patches"))
		material.set_shader_parameter(&"marks", num.call("marks"))
		material.set_shader_parameter(&"mark_thin", num.call("mark-thin"))
		material.set_shader_parameter(
			&"mark_px", Vector2(num.call("mark-px-lo"), num.call("mark-px-hi"))
		)
		material.set_shader_parameter(&"cut_amp", num.call("cut"))
		material.set_shader_parameter(&"key_lit", PainterScene.key_lit_in(sheet, mood, elevation))
		material.set_shader_parameter(&"bank_warm", PainterBankMap.warmth(elevation))
		material.set_shader_parameter(&"stroke_dir", _stroke_dir())
		material.set_shader_parameter(
			&"foot_col", PainterTones.linear(PainterScene.foot_color(sheet, mood, elevation))
		)
		material.set_shader_parameter(&"contour_overlay_mode", _contour_mode)
		material.set_shader_parameter(&"contour_step_m", _contour_step_m)
	_paint_version += 1


## Sets the authoring-only GPU contour/slope overlay (0 off, 1 contours, 2 slope, 3 both) on every
## ground sibling material with zero CPU/RAM cost and zero new Metal varyings.
func set_contour_overlay(mode: int, step_m: float = 1.5) -> void:
	_contour_mode = clampi(mode, 0, 3)
	_contour_step_m = maxf(step_m, 0.1)
	if _ground == null and _glb_ground.is_empty():
		return
	for material in ground_materials():
		material.set_shader_parameter(&"contour_overlay_mode", _contour_mode)
		material.set_shader_parameter(&"contour_step_m", _contour_step_m)


## Attaches (when enabled) and retargets the terrain's single GroundClipmap onto Painted ground in
## both Play and Authoring so Painted bakes its static layers and patches live edits via clip_hole.
func _sync_clipmap(existing: GroundClipmap = null) -> void:
	if not is_instance_valid(_terrain) or _ground == null:
		return
	var cm: GroundClipmap = existing if existing != null else GroundClipmap.of(_terrain)
	if cm == null and GroundClipmap.flag_on():
		cm = GroundClipmap.attach(_terrain)
	if cm == null or (cm.has_override_target() and cm._target_material() == _ground):
		return
	cm.set_target(
		_ground,
		load(GROUND_BAKE_SHADER) as Shader,
		load(GROUND_CLIP_SHADER) as Shader,
		load(GROUND_SHADER) as Shader,
		_clipmap_version,
		_clipmap_busy,
		_ground_fast
	)


func _clipmap_version() -> Array:
	var field := LightPoolField.shared()
	var pub := field.published
	var enclosed_on := (
		int(pub["mode"]) == LightPoolField.Mode.ENCLOSED
		if pub.has("mode")
		else (bool(pub.get("on", false)) and field.is_enclosed())
	)
	return [
		_paint_version,
		enclosed_on,
		RoomView.last_cut,
		FoliageLight.last_sun,
	]


func _clipmap_busy() -> bool:
	return (
		_zones.building()
		or _zone_queued
		or _zone_waiting
		or _zone_dirty.has_area()
		or _field.updating()
	)


## The direction the ground's marks lie along: the camera's right in the map's XZ.
func _stroke_dir() -> Vector2:
	if _map == null or not _map.is_inside_tree():
		return Vector2.RIGHT
	var camera := _map.get_viewport().get_camera_3d()
	if camera == null:
		return Vector2.RIGHT
	var right := camera.global_basis.x
	var flat := Vector2(right.x, right.z)
	return flat.normalized() if flat.length() > 0.01 else Vector2.RIGHT
