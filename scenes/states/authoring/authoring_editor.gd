class_name AuthoringEditor
extends RefCounted

## What authoring's brushes do to the map, apart from the gestures (BrushTool): mask strokes
## on the MapDocument (MaskStroke), the ground, scatter and Blender-scatter updates each
## frame of a stroke, hand-placed props in the AuthoredProps node, and one AuthoringHistory
## entry per stroke or prop gesture. AuthoringController creates one per opened map.
##
## Frames. BrushTool hands over world points; the document, scatter rows and props are in the
## map root's frame (LevelMap: the level's map scale and offset), taken into it here, once.
##
## Per frame of a stroke, flush() takes the samples the frame's dabs changed and makes one
## update of each consumer: AuthoredTerrain.update_ground_region (the painted ground; none on
## a dressed GLB), AuthoredScatter.request_region (regeneration on workers, grown in, shown
## provisionally while the brush is down), and
## BaseScatterEraser.refresh (a dressed GLB's own scatter under the erase mask, shrunk out).
##
## History. A stroke records MaskStroke's per-block compressed diff, a prop gesture its 10 m
## cell's rows before and after; undo and redo re-apply a side and refresh exactly its area.
## The redo methods are public (apply_mask_diff, set_prop_cell, CrossingEditor.apply_list,
## TerraEditor's gesture landings): a live edit during play (LiveEditCodec) is one entry's after
## side, applied through them on a peer.
##
## The ground (Sculpt, Paint, Path, a village's paving, a wall's pad) is the terrain core's
## (docs/systems/terraform.md "The editor"): the ground tools' entry points (begin_height_stroke,
## height_dab, begin_surface_stroke, stroke_dab, flush, end_stroke, cancel_stroke; the water and
## wall hooks are TerraEditor's carve_river, paint_pond_begin, erase_water_begin and
## begin_wall_edit) ask terra.refusal() first and route to the ops of `terra` (TerraEditor). A map
## without a terrain section, and a section map whose core's library is not built, is refused
## there: its ground only draws and plays. On a Blender map's dressing (has_base_map) the ground is
## the GLB's, so can_sculpt() and can_paint() are false and the ground tools are not offered.
## `heights` (HeightEditor) owns the height work the core's landings, water edits and live edits
## share (terrain chunks, collision, plant and prop snapping within per-frame budgets).
##
## Water: River, Pond and water erase are TerraEditor gestures (`terra`'s water hooks); `water`
## (WaterEditor) lands the water the core derived (wet dressing, surface, wet rocks, followers).
## Crossings: `crossings` (CrossingEditor), following ground and water edits. Fire: `fire`
## (FireEditor) lays and puts out persistent ground fire (begin_fire_stroke, then stroke_dab etc.),
## drawn by the map's FireField (refresh_fire).

## Emitted after every change to the map (strokes, props, undo, redo), for dirty tracking.
signal edited

## Seconds after the last Shift+wheel notch on a prop before the scale edit is recorded.
const SCALE_COMMIT_SECONDS := 0.6

var document: MapDocument = null
var map_root: Node3D = null
var terrain: AuthoredTerrain = null
var scatter: AuthoredScatter = null
var props: AuthoredScatter = null
var eraser: BaseScatterEraser = null
var history: AuthoringHistory = null
var palette_root: String = PaletteLibrary.DEFAULT_ROOT
## Microseconds of the last flush() and of the last dab, for measurement.
var last_flush_usec: int = 0
var last_dab_usec: int = 0
## How many ground weight-map updates paint diffs made (tests count what a hold saved).
var ground_updates: int = 0
## Rocks survive terrain changes: the rocks a sculpt stroke keeps (made by create()).
var rock_keeper: RockKeeper = null
## The height edits, the water landing and the crossing edits, made by create().
var heights: HeightEditor = null
var water: WaterEditor = null
var crossings: CrossingEditor = null
## The wall and fence edits, made by create().
var walls: WallEditor = null
## The dressed-street (Settlement) edits, made by create().
var settlements: SettlementEditor = null
## The enclosed floor's edits (rock, rooms, corridors), made by create().
var rooms: RoomEditor = null
## The placed light sources' edits, made by create().
var lights: LightEditor = null
## The cave mouths & overhang collars' edits, made by create().
var caves: CaveEditor = null
## The enterable multi-story buildings' edits, made by create().
var buildings: BuildingEditor = null
## The structure (building) edits, made by create().
var structures: StructureEditor = null
## The fire edits, and the map's fire drawing (null without one).
var fire: FireEditor = null
var fire_field: FireField = null
## The terrain document's edits (the terraforming core's routes; see the header), made by create().
var terra: TerraEditor = null
## The presses that wait for the core's work to land (GroundPresses).
var presses: GroundPresses = null
## Multi-cell drag-move for hand-placed props (PropMoveEditor), made by create().
var prop_move: PropMoveEditor = null

var _stroke: MaskStroke = null
var _stroke_label: String = ""
## An in-progress prop gesture: {"cell", "before": cell rows, "label", "handle"}.
var _prop_edit: Dictionary = {}
var _prop_edit_age: float = 0.0
var _rng := RandomNumberGenerator.new()
## hold_ground(): how many holds are open, and the sample area whose ground update waits for the
## last release.
var _ground_holds: int = 0
var _held_ground := Rect2i()
## release_ground(true): the held updates wait for the next frame (_release_later).
var _ground_later := false


## `spread_presses`: the caller's frame loop steps the editor (AuthoringController), so a pond or
## erase release traces its outline on a worker (TerraWaterTools.use_worker), a sculpt release that
## finds the ground still busy ends on a later frame (TerraSculpt.defer_end) and the Water tool's
## strokes are live (TerraWaterLive).
static func create(
	doc: MapDocument,
	root: Node3D,
	hist: AuthoringHistory,
	root_path: String = "",
	spread_presses: bool = false
) -> AuthoringEditor:
	var editor := AuthoringEditor.new()
	editor.document = doc
	editor.map_root = root
	editor.history = hist
	if root_path != "":
		editor.palette_root = root_path
	if root:
		editor.terrain = root.get_node_or_null("AuthoredTerrain") as AuthoredTerrain
		editor.scatter = root.get_node_or_null(MapSourceLoader.SCATTER_NODE) as AuthoredScatter
		editor.props = root.get_node_or_null(MapSourceLoader.PROPS_NODE) as AuthoredScatter
		editor.fire_field = root.get_node_or_null(FireField.NODE_NAME) as FireField
		if doc.has_base_map:
			editor.eraser = BaseScatterEraser.create(root, doc)
		if is_instance_valid(editor.scatter) and is_instance_valid(editor.props):
			# Kept (and placed) rocks keep generated twins from growing inside them.
			editor.scatter.blocker_source = editor.props
	editor.rock_keeper = RockKeeper.create(doc, editor.scatter, editor.props, editor.palette_root)
	editor.heights = HeightEditor.create(editor)
	editor.water = WaterEditor.create(editor)
	editor.crossings = CrossingEditor.create(editor)
	editor.walls = WallEditor.create(editor)
	editor.structures = StructureEditor.create(editor)
	editor.settlements = SettlementEditor.create(editor)
	editor.rooms = RoomEditor.create(editor)
	editor.lights = LightEditor.create(editor)
	editor.caves = CaveEditor.create(editor)
	editor.buildings = BuildingEditor.create(editor)
	editor.fire = FireEditor.create(editor)
	editor.terra = TerraEditor.create(editor)
	editor.terra.water_tools.use_worker = spread_presses
	editor.terra.sculpt.defer_end = spread_presses
	# The game's Water strokes are live (TerraWaterLive); tests take the release path unless set.
	editor.terra.water_live.on = spread_presses
	editor.terra.water_live.defer = spread_presses
	editor.presses = GroundPresses.create(editor)
	editor.prop_move = PropMoveEditor.create(editor)
	editor._rng.randomize()
	return editor


## Loads a biome's assets in the background so its first dab does not wait on them.
func prepare_biome(biome_id: String) -> void:
	if is_instance_valid(scatter):
		scatter.prepare_biome(biome_id)


# ============================================================================
# Mask strokes
# ============================================================================


## Starts a stroke (MaskBrush.PAINT with `biome_id`, THIN or CLEAR). False when there is
## nothing it could change.
func begin_stroke(mode: int, biome_id: String = "") -> bool:
	commit_prop_edit()
	if is_stroking():
		end_stroke()
	# A sculpt release whose end is deferred records first (its entry comes before this one's).
	terra.sculpt.finish_end()
	# The last sculpt stroke's kept rocks first, so this stroke's regeneration sees them.
	heights.finish_keep(true)
	_stroke = MaskStroke.begin(document, mode, biome_id)
	if _stroke == null or not _stroke.writes_anything():
		_stroke = null
		return false
	_stroke_label = {
		MaskBrush.PAINT: "Paint biome", MaskBrush.THIN: "Thin", MaskBrush.CLEAR: "Clear"
	}[mode]
	return true


func is_stroking() -> bool:
	return _stroke != null or terra.is_stroking() or fire.is_stroking()


## Exposes the capsule from `from` to `to` (world space) of world radius `radius` for
## `seconds`, for whichever stroke is in progress (the core's sculpt, paint or water, mask, fire).
## Call flush() once after the frame's dabs.
func stroke_dab(from: Vector3, to: Vector3, radius: float, seconds: float) -> void:
	if terra.is_stroking():
		terra.dab(from, to, radius, seconds)
		return
	if fire.is_stroking():
		fire.dab(from, to, radius, seconds)
		return
	if _stroke == null:
		return
	var started := Time.get_ticks_usec()
	_stroke.dab(to_map_xz(from), to_map_xz(to), radius / map_scale(), seconds)
	last_dab_usec = Time.get_ticks_usec() - started


## Pushes this frame's changes to their consumers: mask changes to the ground, the scatter
## and the Blender scatter; a core stroke's held edits to the ground (TerraEditor.flush).
func flush() -> void:
	if terra.is_stroking():
		terra.flush()
		return
	if fire.is_stroking():
		fire.flush()
		return
	if _stroke == null:
		return
	_refresh(_stroke.take_pending(), true)


## Ends the stroke and records it for undo. True when it changed anything.
func end_stroke() -> bool:
	if terra.is_stroking():
		return terra.end_stroke()
	if fire.is_stroking():
		return fire.end()
	if _stroke == null:
		return false
	flush()
	var diff := _stroke.finish()
	_stroke = null
	if diff.is_empty():
		return false
	(
		history
		. record(
			{
				"label": _stroke_label,
				"undo": apply_mask_diff.bind(diff, false),
				"redo": apply_mask_diff.bind(diff, true),
				"bytes": int(diff.bytes),
			}
		)
	)
	edited.emit()
	return true


## Abandons the stroke in progress, putting every sample back.
func cancel_stroke() -> void:
	if terra.is_stroking():
		terra.cancel_stroke()
		return
	if fire.is_stroking():
		fire.cancel()
		return
	if _stroke == null:
		return
	var rect := _stroke.revert()
	_stroke = null
	_refresh(rect)


## Undo (`redo` false) or redo of a mask stroke (its MaskStroke diff), and a live mask edit. A
## diff that writes the fire mask redraws the fire; one that writes any other mask refreshes
## the ground and scatter, so a fire stroke's (fire_mask alone) regenerates no scatter.
func apply_mask_diff(diff: Dictionary, redo: bool) -> void:
	var rect := MaskStroke.apply_diff(document, diff, redo)
	var masks := MaskStroke.masks_of(diff)
	if masks.has(MaskStroke.FIRE):
		refresh_fire(rect)
	if masks.size() != 1 or masks[0] != MaskStroke.FIRE:
		_refresh(rect)


## Starts a Fire stroke (FireEditor): laying fire toward `target` (0..1 of the mask's 255), or
## with `erase` putting it out. False when the map's ground is not the document's.
func begin_fire_stroke(target: float, erase: bool) -> bool:
	commit_prop_edit()
	if is_stroking():
		end_stroke()
	# The fire mask needs no landed ground, and the release's entry, burnt biome and ash are a
	# press of their own (FireEditor.end, GroundPresses): nothing waits.
	return fire.begin(target, erase)


## Redraws the fire over the samples of `sample_rect` (nothing else reads the fire mask).
func refresh_fire(sample_rect: Rect2i) -> void:
	if is_instance_valid(fire_field):
		fire_field.refresh(sample_rect)


## One update of every consumer for the samples of `sample_rect`. `live`: a mask stroke's frame,
## whose scatter shows provisional results while the brush is down (AuthoredScatter).
func _refresh(sample_rect: Rect2i, live: bool = false) -> void:
	if not sample_rect.has_area():
		return
	var started := Time.get_ticks_usec()
	if is_instance_valid(terrain) and _ground_holds > 0:
		# Inside hold_ground(): the ground's update joins the held one (the scatter goes now).
		_held_ground = MaskBrush.merge_rect(_held_ground, sample_rect)
	elif is_instance_valid(terrain):
		terrain.update_ground_region(sample_rect.grow(1))
	var world := MaskBrush.sample_rect_to_world(document, sample_rect)
	if is_instance_valid(scatter):
		scatter.request_region(world, live)
	if eraser != null:
		eraser.refresh(document, world.grow(document.sample_step().x))
	last_flush_usec = Time.get_ticks_usec() - started


# ============================================================================
# Surface strokes (the Paint tool)
# ============================================================================


## True when surfaces can be painted: the map's ground is an AuthoredTerrain (a dressed
## GLB's ground is the GLB's own, drawn by its own materials).
func can_paint() -> bool:
	return can_sculpt()


## "" when palette surface `surface` can be painted now, else why not (the Paint tile's
## tooltip and the toast a refused press shows): the ground cannot be edited (terra.refusal), the
## map cannot be painted, or its surface table is full (TerraEditor.paint_refusal).
func surface_refusal(surface: String) -> String:
	var why := terra.refusal()
	if why != "":
		return why
	if not can_paint():
		return AuthoringPanel.PAINT_UNAVAILABLE_TOOLTIP
	return terra.paint_refusal(surface)


## Starts a Paint stroke: a paint coat of palette surface `surface`, or with `erase` one fading
## every painted surface back to the automatic ground (TerraEditor.begin_paint). False when the
## map cannot be painted or the press is refused (surface_refusal() says why).
func begin_surface_stroke(surface: String, erase: bool) -> bool:
	commit_prop_edit()
	if is_stroking():
		end_stroke()
	if not _terra_allows() or not can_paint():
		return false
	terra.prepare_gesture()
	return terra.begin_paint(surface, erase)


## Holds the ground's weight-map updates (_refresh, _refresh_ground) until the matching
## release_ground() (holds nest), so a run of edits over one area (a fire's burnt biome and ash,
## FireEditor; a re-dress, SettlementEditor) updates the ground once over the union of their areas.
## The document's bytes and the scatter requests are not held, and the result is what the separate
## updates made.
func hold_ground() -> void:
	_ground_holds += 1


## Ends a hold_ground(); the last one makes the held updates. Returns the rectangle of samples it
## refreshed (empty when nothing was held). With `later` the last one leaves them for the start of
## the next frame (or finish_height_work, whichever comes first), so a press that has spent its
## frame on the document (a fire's burnt biome and ash, a village's paving) draws them in the next
## one: the document, the history and the scatter requests are the same, and the ground is drawn
## from the document as it is then, as one update over the union.
func release_ground(later: bool = false) -> Rect2i:
	_ground_holds = maxi(_ground_holds - 1, 0)
	if _ground_holds > 0:
		return Rect2i()
	if later and _held_ground.has_area():
		_ground_later = true
		# (Still connected when finish_height_work drew the last one before its frame came.)
		var frame := (Engine.get_main_loop() as SceneTree).process_frame
		if not frame.is_connected(_release_later):
			frame.connect(_release_later, CONNECT_ONE_SHOT)
		return Rect2i()
	var ground := _held_ground
	_held_ground = Rect2i()
	_refresh_ground(ground)
	return ground


## The held updates release_ground(true) left (nothing when a hold opened since: its release makes
## them).
func _release_later() -> void:
	if not _ground_later:
		return
	_ground_later = false
	if _ground_holds == 0:
		release_ground()


## The ground's weight maps for the samples of `sample_rect` (no scatter: see the header). Inside
## hold_ground() the area joins the held update instead.
func _refresh_ground(sample_rect: Rect2i) -> void:
	if not sample_rect.has_area() or not is_instance_valid(terrain):
		return
	if _ground_holds > 0:
		_held_ground = MaskBrush.merge_rect(_held_ground, sample_rect)
		return
	var started := Time.get_ticks_usec()
	terrain.update_ground_region(sample_rect.grow(1))
	last_flush_usec = Time.get_ticks_usec() - started
	ground_updates += 1


# ============================================================================
# Height strokes
# ============================================================================


## True when the map's ground can be sculpted: it is an AuthoredTerrain (a dressed GLB's
## ground is the GLB's own).
func can_sculpt() -> bool:
	return (
		is_instance_valid(terrain)
		and not document.has_base_map
		and document.heights.size() == document.sample_count()
	)


## Starts a sculpt stroke of HeightBrush operation `op`. `target_y` (world height) is the
## goal of FLATTEN and TIER (the height under the press, or a tier height; see
## ground_height_at and HeightBrush.tier_height). The stroke is the core's
## (TerraEditor.begin_sculpt). False when the map cannot be sculpted or the press is refused.
func begin_height_stroke(op: int, target_y: float = 0.0) -> bool:
	commit_prop_edit()
	if is_stroking():
		end_stroke()
	if not _terra_allows():
		return false
	return terra.begin_sculpt(op, target_y)


## One frame's exposure of the sculpt stroke (as stroke_dab()). Call flush() once after the
## frame's dabs.
func height_dab(from: Vector3, to: Vector3, radius: float, seconds: float) -> void:
	if terra.is_stroking():
		terra.dab(from, to, radius, seconds)


# ============================================================================
# Terrain primitives (TerraEditor's routes)
# ============================================================================

## The water and wall hooks live on `terra` (TerraEditor.carve_river, paint_pond_begin,
## erase_water_begin, begin_wall_edit: this class is at its public-method cap). terra.refusal() is
## why a ground tool refuses any press on this map.


## Sets terra.last_refusal to terra.refusal(): true when a press may go on.
func _terra_allows() -> bool:
	return terra.allows()


## True while a sculpt (height) stroke is in progress: a core stroke whose heights the derive puts
## in (HeightEditor.is_external). It changes the ground before the collision follows, so the brush
## finds its ground with raycast_ground() over the live heights while it runs: on the stale
## collision the brush walks away from the camera as the mound grows (a held Raise put its mound
## up to 3.5 m off).
func is_sculpting() -> bool:
	return heights.is_external()


## Where a ray (world space) meets the ground of the document as it is now: {"position",
## "normal"} in world space, or {} for a miss. The collision is only brought up to date
## when a sculpt stroke ends (rebuilding the whole heightfield costs 2.3 ms on a 200 ft map
## in the running game, too much for every frame), so while one is in progress the brush
## finds the ground it is shaping here: TerrainMeshBuilder.raycast over the same triangles.
## Without `live` the ray meets the document's own heights: during a held core stroke, the
## ground as it was at the press (a live Water stroke's pointer, BrushTool._resolve_hit).
func raycast_ground(
	origin: Vector3, direction: Vector3, max_distance: float = 1000.0, live := true
) -> Dictionary:
	var inverse := (
		map_root.global_transform.affine_inverse()
		if is_instance_valid(map_root)
		else Transform3D.IDENTITY
	)
	var span := terrain.height_range() if is_instance_valid(terrain) else Vector2.ZERO
	# A held core stroke's ground is the derive's (HeightEditor.live_heights): the document's heights
	# are written once, at its release. Its span is the terrain's: the
	# displaced grid moves each changed tile's range on every held landing (GroundGrid.upload).
	var hit := TerrainMeshBuilder.raycast(
		document,
		inverse * origin,
		inverse.basis * direction,
		max_distance / map_scale(),
		span,
		heights.live_heights() if live else document.heights
	)
	if hit.is_empty():
		return {}
	var normal: Vector3 = hit.normal
	if is_instance_valid(map_root):
		normal = (map_root.global_transform.basis.inverse().transposed() * normal).normalized()
	return {"position": to_world(hit.position), "normal": normal}


## The ground height (world Y) under world point `point`, on the terrain's own triangles:
## the height Flatten holds and the one a Tier steps from. Without `live`, on the document's
## own heights (see raycast_ground).
func ground_height_at(point: Vector3, live := true) -> float:
	var local := to_map(point)
	var at := document.world_to_sample(Vector2(local.x, local.z))
	var ground := heights.live_heights() if live else document.heights
	if ground.size() != document.sample_count():
		ground = TerrainMeshBuilder.collision_heights(document)
	var y := ScatterGenerator.triangle_height(
		ground, document.samples_x(), document.samples_z(), at
	)
	return to_world(Vector3(local.x, y, local.z)).y


## The tier a Tier stroke pressed at world point `point` with a brush of world radius
## `radius` builds toward (HeightBrush.tier_target_level; `down` for a Ctrl stroke):
## {"level": int, "y": world height of that tier, "press_level": the tier the press stands
## on (the nearest)}.
func tier_target(point: Vector3, radius: float, down: bool) -> Dictionary:
	var tier_m := document.tier_height_m
	var local := to_map(point)
	var press := to_map(Vector3(point.x, ground_height_at(point), point.z)).y
	var on_level := HeightBrush.tier_level(press, tier_m)
	var near := HeightBrush.tier_neighbors(
		document,
		Vector2(local.x, local.z),
		radius / map_scale(),
		HeightBrush.tier_height(on_level, tier_m),
		tier_m
	)
	var level := HeightBrush.tier_target_level(press, tier_m, down, near.x == 1, near.y == 1)
	var y := to_world(Vector3(local.x, HeightBrush.tier_height(level, tier_m), local.z)).y
	return {"level": level, "y": y, "press_level": on_level}


## True while height work from a sculpt stroke, its undo, a water edit or a live edit is still
## being spread over frames (HeightEditor.has_work), or a ground update waits for the next frame
## (release_ground).
func has_height_work() -> bool:
	return terra.has_work() or heights.has_work() or presses.is_waiting() or _ground_later


## One frame's share of the height work, at most once per frame whoever calls (tick(), and
## AuthoringController every frame; HeightEditor.step), after a terrain landing that is ready; then
## the presses that waited for it, on a frame after its last share (GroundPresses.drain).
func step_height_work() -> void:
	var had_work := terra.has_work() or heights.has_work()
	terra.step()
	heights.step()
	presses.drain(had_work)


## Does every piece of height work still waiting at once (TerraEditor.finish_work, which waits for
## the core's derives, then HeightEditor.finish_work), then the presses that waited for it.
func finish_height_work() -> void:
	terra.finish_work()
	heights.finish_work()
	presses.finish()
	_release_later()


# ============================================================================
# Frames
# ============================================================================


## World point -> document-local XZ.
func to_map_xz(world: Vector3) -> Vector2:
	var local := to_map(world)
	return Vector2(local.x, local.z)


func to_map(world: Vector3) -> Vector3:
	if not is_instance_valid(map_root):
		return world
	return map_root.global_transform.affine_inverse() * world


func to_world(local: Vector3) -> Vector3:
	if not is_instance_valid(map_root):
		return local
	return map_root.global_transform * local


## The map root's horizontal scale (world meters per document meter).
func map_scale() -> float:
	if not is_instance_valid(map_root):
		return 1.0
	return maxf(map_root.global_transform.basis.get_scale().x, 0.0001)


# ============================================================================
# Props
# ============================================================================


## The species rule `species_key` of palette biome `biome_id`, or {}.
func species_rule(biome_id: String, species_key: String) -> Dictionary:
	for rule in PaletteLibrary.species(biome_id, palette_root):
		if rule.get("key", "") == species_key:
			return rule
	return {}


## The species rule that places palette asset `asset_id` (its biome is the id's first path
## segment), or {}.
func rule_for_asset(asset_id: String) -> Dictionary:
	var biome_id := asset_id.get_slice("/", 0)
	for rule in PaletteLibrary.species(biome_id, palette_root):
		if asset_id in rule.get("assets", []):
			return rule
	return {}


## Seeds the generator behind place_prop's variant and yaw, so a scripted run of placements
## lands the same props every time (the render-job op `place_seed`); create() randomizes it.
func seed_placement(value: int) -> void:
	_rng.seed = value


## Places one of the species' assets at world point `hit` on ground with world normal
## `normal`, random yaw and scale 1. Returns the prop's handle {"asset_id", "row"}, or {}: also
## where a map's rock stands (RoomGround.standing_at above RoomGround.STANDING_M), since a piece
## stands on a floor, never on the rock's top, and on such a map where a placed light stands
## (LightMarks.on_stand: its lamp, torch or hearth, not its pool). The gesture is recorded when
## commit_prop_edit() runs (BrushTool calls it on release).
func place_prop(rule: Dictionary, hit: Vector3, normal: Vector3) -> Dictionary:
	if document != null and document.rooms != null:
		if RoomGround.standing_at(document, to_map_xz(hit)) > RoomGround.STANDING_M:
			return {}
		if LightMarks.on_stand(document.lights, to_map_xz(hit)):
			return {}
	commit_prop_edit()
	# A prop gesture records its cell's rows: the last stroke's kept rocks must be in them.
	heights.finish_keep(true)
	if not is_instance_valid(props):
		return {}
	var assets: Array = rule.get("assets", [])
	if assets.is_empty():
		return {}
	var asset_id := String(assets[_rng.randi_range(0, assets.size() - 1)])
	var local_normal := (map_root.global_transform.basis.inverse() * normal).normalized()
	var bed := to_map(hit) - Vector3(0.0, footing_drop(rule, hit), 0.0)
	var row := PropRows.make_row(
		bed, local_normal, rule.get("align", "upright") == "normal", _rng.randf_range(-PI, PI), 1.0
	)
	var cell := PropRows.cell_of(row)
	_begin_prop_edit(cell, "Place")
	var rows := _cell_rows(cell)
	var joined: PackedFloat32Array = rows.get(asset_id, PackedFloat32Array()).duplicate()
	joined.append_array(row)
	rows[asset_id] = joined
	props.set_cells({cell: rows}, true)
	var handle := {"asset_id": asset_id, "row": row}
	_prop_edit.handle = handle
	return handle


## Turns a prop to `yaw` radians. Returns its new handle.
func turn_prop(handle: Dictionary, yaw: float) -> Dictionary:
	return _edit_prop(handle, PropRows.with_yaw(handle.row, yaw), "Turn")


## Scales a prop by `notches` wheel steps along PropRows' notch ladder (PropRows.SCALE_RANGE).
## The piece stays bedded: its footing drop (footing_drop) is taken again for its new footprint,
## so a piece grown on a slope sinks to its wider base and one shrunk rises off it. Returns its new
## handle.
func scale_prop(handle: Dictionary, notches: float) -> Dictionary:
	var row: PackedFloat32Array = handle.row
	var scale := PropRows.stepped_scale(row[7], notches)
	var scaled := PropRows.with_scale(row, scale)
	var footing := GroundSnap.footing_radius(rule_for_asset(String(handle.asset_id)))
	var at := Vector2(row[0], row[2])
	scaled[1] += (
		GroundSnap.footing_drop(document, at, footing * row[7])
		- GroundSnap.footing_drop(document, at, footing * scale)
	)
	MapDocumentIO.snap_rows(scaled)
	var edited_handle := _edit_prop(handle, scaled, "Scale")
	_prop_edit_age = 0.0
	return edited_handle


## Removes a prop (it shrinks away) and records the removal.
func remove_prop(handle: Dictionary) -> void:
	commit_prop_edit()
	heights.finish_keep(true)
	var cell := PropRows.cell_of(handle.row)
	var rows := _cell_rows(cell)
	var index := PropRows.index_of(rows, handle)
	if index < 0:
		return
	_begin_prop_edit(cell, "Remove")
	rows[handle.asset_id] = PropRows.removed(rows[handle.asset_id], index)
	props.set_cells({cell: rows}, true)
	commit_prop_edit()


## The prop under world point `point`, as a handle plus "radius" (world meters, for the
## hover ring), or {}.
func prop_at(point: Vector3) -> Dictionary:
	if not is_instance_valid(props):
		return {}
	var local := to_map_xz(point)
	var rows_by_asset := {}
	var cell := Vector2i(
		floori(local.x / ScatterChunker.CHUNK_SIZE_WORLD_UNITS),
		floori(local.y / ScatterChunker.CHUNK_SIZE_WORLD_UNITS)
	)
	# A prop's footprint never reaches past the neighboring cells.
	for dz in range(-1, 2):
		for dx in range(-1, 2):
			var rows: Dictionary = props.cell_rows(cell + Vector2i(dx, dz))
			for asset_id in rows:
				var joined: PackedFloat32Array = rows_by_asset.get(asset_id, PackedFloat32Array())
				joined.append_array(rows[asset_id])
				rows_by_asset[asset_id] = joined
	var hit := PropRows.pick(rows_by_asset, local, pick_radius)
	if hit.is_empty():
		return {}
	var row := PropRows.row_at(rows_by_asset[hit.asset_id], hit.index)
	return {
		"asset_id": hit.asset_id,
		"row": row,
		"radius": PropRows.pick_extent(pick_radius(hit.asset_id), row[7]) * map_scale(),
	}


## Pick radius of a palette asset at scale 1 (document meters; PropRows.pick_radius).
func pick_radius(asset_id: String) -> float:
	return PropRows.pick_radius(asset_id, palette_root)


## GroundSnap.footing_drop of species `rule`'s base at world `point` (map meters).
func footing_drop(rule: Dictionary, point: Vector3) -> float:
	return GroundSnap.footing_drop(document, to_map_xz(point), GroundSnap.footing_radius(rule))


## World position of a prop handle.
func prop_position(handle: Dictionary) -> Vector3:
	var row: PackedFloat32Array = handle.row
	return to_world(Vector3(row[0], row[1], row[2]))


## Records the prop gesture in progress, if any.
func commit_prop_edit() -> void:
	if prop_move != null and prop_move.is_moving():
		prop_move.commit()
	if _prop_edit.is_empty():
		return
	var cell: Vector2i = _prop_edit.cell
	var before: Dictionary = _prop_edit.before
	var after := _cell_rows(cell)
	var label: String = _prop_edit.label
	_prop_edit = {}
	if PropRows.same_rows(before, after):
		return
	(
		history
		. record(
			{
				"label": label,
				"undo": set_prop_cell.bind(cell, before),
				"redo": set_prop_cell.bind(cell, after),
				"bytes": PropRows.rows_bytes(before) + PropRows.rows_bytes(after),
			}
		)
	)
	_sync_obstacle_props(before, after)
	edited.emit()


## Drops the prop gesture in progress, putting its cell back as it was (a canceled
## placement: the new prop shrinks away and nothing is recorded).
func cancel_prop_edit() -> void:
	if prop_move != null and prop_move.is_moving():
		prop_move.cancel()
	if _prop_edit.is_empty():
		return
	var cell: Vector2i = _prop_edit.cell
	var before: Dictionary = _prop_edit.before
	_prop_edit = {}
	if is_instance_valid(props):
		props.set_cells({cell: before.duplicate(true)}, true)


## Once per frame (BrushTool calls it): carries height work a frame's budget left over
## (terrain, collision, snapping, the settling rebuilds after a stroke) and advances the idle
## timer of a scale gesture, committing it after SCALE_COMMIT_SECONDS.
func tick(delta: float) -> void:
	step_height_work()
	if _prop_edit.get("label", "") != "Scale":
		return
	_prop_edit_age += delta
	if _prop_edit_age >= SCALE_COMMIT_SECONDS:
		commit_prop_edit()


func _edit_prop(handle: Dictionary, row: PackedFloat32Array, label: String) -> Dictionary:
	heights.finish_keep(true)
	var cell := PropRows.cell_of(handle.row)
	var rows := _cell_rows(cell)
	var index := PropRows.index_of(rows, handle)
	if index < 0:
		return handle
	if _prop_edit.is_empty() or _prop_edit.cell != cell:
		commit_prop_edit()
		_begin_prop_edit(cell, label)
	props.complete_growth()
	rows[handle.asset_id] = PropRows.replaced(rows[handle.asset_id], index, row)
	props.set_cells({cell: rows}, false)
	var edited_handle := {"asset_id": handle.asset_id, "row": row}
	_prop_edit.handle = edited_handle
	return edited_handle


func _begin_prop_edit(cell: Vector2i, label: String) -> void:
	if not _prop_edit.is_empty() and _prop_edit.cell == cell:
		return
	commit_prop_edit()
	_prop_edit = {"cell": cell, "before": _cell_rows(cell), "label": label}
	_prop_edit_age = 0.0


## Sets props cell `cell` to `rows` (asset id -> rows; a copy is kept): the undo and redo of a
## prop gesture, a live props edit, and the props side of a sculpt's or water edit's. Pass
## `sync_flow` false when a multi-cell caller batches the document sync and flow refresh itself.
func set_prop_cell(
	cell: Vector2i, rows: Dictionary, animate: bool = true, sync_flow: bool = true
) -> void:
	if not is_instance_valid(props):
		return
	var before := _cell_rows(cell) if sync_flow else {}
	var after := rows.duplicate(true)
	props.set_cells({cell: after}, animate)
	if sync_flow and not PropRows.same_rows(before, after):
		_sync_obstacle_props(before, after)


func _sync_obstacle_props(before: Dictionary, after: Dictionary) -> void:
	if document == null or not is_instance_valid(props):
		return
	if not WaterEditor.has_obstacle_prop_diff(before, after):
		return
	document.props = props.rows_by_asset()
	if water != null:
		water.refresh_flow()


## A deep copy of a props cell's rows (asset id -> rows): history must not alias live arrays.
func _cell_rows(cell: Vector2i) -> Dictionary:
	return props.cell_rows(cell).duplicate(true) if is_instance_valid(props) else {}
