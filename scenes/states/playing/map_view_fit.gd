class_name MapViewFit
extends RefCounted

## One camera model for play and authoring, so the author judges a map from the views a
## player gets: the zoom-out reaches a view of the whole map (never less than the camera's
## own PLAY_MAX_ZOOM), an authored map's pan range is its own extent even where nothing
## stands yet, the near plane stays above the highest ground, and every frame the sun's
## shadows reach the far side of the part of the map in view
## (LevelEnvironmentManager.fit_shadow_distance_to_view).
##
## LevelPlayController and AuthoringController each own one: fit() once a map is installed,
## refit() when an edit (or a live map-scale change) moved what it was fit to, follow() from
## their _process, clear() when the map goes. A plain object, not a node, so a controller
## that is never set up (tests) holds one for free.
##
## Heights follow the ground's real range (sculpted ground can rise above or sink below
## Y = 0; a Blender map's is taken as 0): the zoom fit, the pan bounds and the shadow bounds
## all span the lowest ground to the highest plus CONTENT_HEIGHT_M of canopy. The extent is
## the map document's when there is one (a dressed GLB's covers the GLB), else a Blender
## map's mesh bounds (LevelEnvironmentManager.compute_map_bounds). A map with a GLB keeps
## the mesh-walk pan bounds GameMap.notify_map_loaded() gave it.

const MIN_ZOOM := 2.0
## The zoom-out limit before a map is fit, and the least any map gets (the exported
## CameraController.max_zoom).
const PLAY_MAX_ZOOM := 20.0
## Room around a whole map at the widest zoom.
const ZOOM_FIT_MARGIN := 1.08
## Height the zoom-out fit leaves room for above the ground: the tallest palette trees.
const CONTENT_HEIGHT_M := 12.0

## A/B switch (render jobs; ships true): false gives the valley air the whole ground range again,
## carved water beds included (the rule before card valley-air-range).
static var air_skips_water := true
## Debug switch (render jobs; ships true): false holds the valley air at the range it last took,
## so a film can tell the air's retint from the ground's own change.
static var air_follows := true
## Debug switch (render jobs): true prints how long each refit's range reads took.
static var log_range := false

## The world-space box the sun's shadows need to reach: the map's extent from its lowest
## ground to its highest plus CONTENT_HEIGHT_M. Empty while no map is fit.
var shadow_bounds: AABB = AABB()
## The zoom-out limit (CameraController's 16:9 reference size) the last fit set.
var max_zoom: float = PLAY_MAX_ZOOM

var _game_map: GameMap = null
var _environment: LevelEnvironmentManager = null
var _map_root: Node3D = null
## The map's extent in its root's frame, flat at Y = 0.
var _local_extent: AABB = AABB()
## Whether the pan range is the extent (an authored map with no GLB).
var _pans_on_extent: bool = false
## Whether the extent is a map document's (the eye view walks all of it, even under a GLB).
var _has_document: bool = false
## The ground range the last fit used.
var _fitted_ground: Vector2 = Vector2.ZERO
## The valley air's range the last fit gave the environment (air_range()).
var _fitted_air: Vector2 = Vector2.ZERO


## The GameMap whose camera this fits and the environment whose sun it keeps in reach.
func setup(game_map: GameMap, environment: LevelEnvironmentManager) -> void:
	_game_map = game_map
	_environment = environment
	# The zoom-out limit and the pan range depend on the view's basis: fit again once a turn
	# of the view has landed (CameraController.view_turned).
	var camera_controller := game_map.get_camera_controller()
	if camera_controller != null and not camera_controller.view_turned.is_connected(_on_turned):
		camera_controller.view_turned.connect(_on_turned)
	# A pitch change moves the basis too (the whole-map fit is steeper looking down).
	if camera_controller != null and not camera_controller.view_tilted.is_connected(_on_turned):
		camera_controller.view_tilted.connect(_on_turned)


func _on_turned(_degrees: float) -> void:
	refit()


## Fits the camera to `map_root`, already installed in the GameMap (MapSourceLoader.install).
## `document` is the map's document, or null for a Blender map without one.
func fit(map_root: Node3D, document: MapDocument) -> void:
	_map_root = map_root
	if document != null:
		var extent := document.extent_m()
		_local_extent = AABB(
			Vector3(-extent.x, 0.0, -extent.y) * 0.5, Vector3(extent.x, 0.0, extent.y)
		)
	else:
		var world := LevelEnvironmentManager.compute_map_bounds(map_root)
		_local_extent = map_root.global_transform.affine_inverse() * world
		_local_extent.position.y = 0.0
		_local_extent.size.y = 0.0
	_pans_on_extent = document != null and not document.has_base_map
	_has_document = document != null
	_set_eye_sky(document)
	refit()


## Fits again to the current ground range and the map root's current transform. Does
## nothing while no map is fit. [param eased]: an edit moved the range, so the painted valley
## air eases to it instead of re-toning the whole view in one frame.
func refit(eased := false) -> void:
	if not _has_map():
		return
	var started := Time.get_ticks_usec()
	var ground := ground_range()
	var air := air_range() if air_follows or _fitted_air == Vector2.ZERO else _fitted_air
	if log_range:
		var usec := Time.get_ticks_usec() - started
		var terrain := _map_root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
		var report := (
			terrain.ground_grid.air_report()
			if terrain != null and terrain.ground_grid != null
			else ""
		)
		print("MapViewFit: ground %s air %s in %d us %s" % [ground, air, usec, report])
	_fitted_ground = ground
	_fitted_air = air
	var bounds := view_bounds(_local_extent, _map_root.global_transform, ground)
	if is_instance_valid(_environment):
		_environment.set_valley_ground(air, bounds, eased, air_relief(air))
	var fit_size := (
		_game_map.fit_zoom_for_extent(
			Vector2(bounds.size.x, bounds.size.z), ground.y + CONTENT_HEIGHT_M, ground.x
		)
		* ZOOM_FIT_MARGIN
	)
	max_zoom = maxf(PLAY_MAX_ZOOM, fit_size)
	_game_map.set_zoom_limits(MIN_ZOOM, max_zoom)
	if _pans_on_extent:
		_game_map.set_map_bounds(bounds)
	_set_eye_bounds(bounds if _has_document else AABB())
	shadow_bounds = bounds.expand(
		Vector3(bounds.position.x, ground.y + CONTENT_HEIGHT_M, bounds.position.z)
	)


## The valley air's relief (0 to 1; PainterScene.air_relief, card valley-air-calm) over the air
## range [param air] (world): how far the typical dry ground sits above the lowest ground, from the
## authored terrain's grid (GroundGrid.relief_lows). 1 (the full air) for a map without a grid.
func air_relief(air: Vector2) -> float:
	if not _has_map():
		return 1.0
	var terrain := _map_root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	if terrain == null or terrain.ground_grid == null:
		return 1.0
	var lows := terrain.ground_grid.relief_lows()
	var scale := terrain.global_transform.basis.y.length() if terrain.is_inside_tree() else 1.0
	return PainterScene.air_relief((lows.y - lows.x) * scale, air.y - air.x)


## True when the ground's range differs from the one the last fit used (a sculpt settled).
func ground_moved() -> bool:
	return _has_map() and not ground_range().is_equal_approx(_fitted_ground)


## The per-frame half: the near plane follows raised ground at once (the range only widens
## mid-stroke), and the sun's shadow distance follows the view. Called from the owner's
## _process; does nothing while no map is fit.
func follow() -> void:
	if not _has_map():
		return
	var ground := ground_range()
	_game_map.set_ground_top(ground.y)
	var camera := _game_map.camera_node
	if camera.projection == Camera3D.PROJECTION_PERSPECTIVE:
		# The eye sees to the horizon: fit to how far the map reaches from where it stands (the
		# top-edge fit below finds no ground at most pitches). Leaving the eye needs no restore:
		# the first orthographic frame after fits the orthographic way.
		_environment.fit_shadow_distance_for_eye(
			camera.global_position, shadow_bounds, _map_root.global_transform.basis.get_scale().x
		)
		return
	_environment.fit_shadow_distance_to_view(
		camera, WorldView.canvas_size(_game_map.world_viewport), shadow_bounds, ground.x
	)


## Forgets the map and puts the zoom-out limit back to PLAY_MAX_ZOOM.
func clear() -> void:
	_map_root = null
	_has_document = false
	_set_eye_sky(null)
	_set_eye_bounds(AABB())
	shadow_bounds = AABB()
	_fitted_ground = Vector2.ZERO
	_fitted_air = Vector2.ZERO
	max_zoom = PLAY_MAX_ZOOM
	if is_instance_valid(_game_map):
		_game_map.set_zoom_limits(MIN_ZOOM, PLAY_MAX_ZOOM)


## The ground's world height range (lowest, highest): the authored terrain's, or 0..0 for a
## map without one.
func ground_range() -> Vector2:
	if not _has_map():
		return Vector2.ZERO
	var terrain := _map_root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	return terrain.world_height_range() if terrain else Vector2.ZERO


## The ground range the painted valley air settles in (world; lowest, highest): ground_range()
## with carved water beds left out of the low, which takes the lowest standing water surface
## instead (GroundGrid.air_range), so painting a pond or a river keeps the whole map's air where it
## was, while a sculpt that moves the dry ground still moves it. A chunk-drawn map (no grid, no
## water flags) keeps ground_range().
func air_range() -> Vector2:
	if not _has_map():
		return Vector2.ZERO
	var terrain := _map_root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	if terrain == null:
		return Vector2.ZERO
	if not air_skips_water or terrain.ground_grid == null:
		return terrain.world_height_range()
	var span := terrain.ground_grid.air_range()
	if not terrain.is_inside_tree():
		return span
	var low := (terrain.global_transform * Vector3(0.0, span.x, 0.0)).y
	var high := (terrain.global_transform * Vector3(0.0, span.y, 0.0)).y
	return Vector2(minf(low, high), maxf(low, high))


## The world-space box of a map whose flat extent is `local_extent` in a root at `to_world`,
## spanning the ground range `ground` (lowest, highest) in Y. Pure.
static func view_bounds(local_extent: AABB, to_world: Transform3D, ground: Vector2) -> AABB:
	var bounds := to_world * local_extent
	bounds.position.y = ground.x
	bounds.size.y = ground.y - ground.x
	return bounds


## Tell the eye view the document's extent (an empty AABB for none): it walks all of it, even
## where a dressed GLB's meshes (the pan range) end sooner.
func _set_eye_bounds(bounds: AABB) -> void:
	if not is_instance_valid(_game_map):
		return
	var camera_controller := _game_map.get_camera_controller()
	if camera_controller != null and camera_controller.eye != null:
		camera_controller.eye.set_document_bounds(bounds)


## Tell the eye view's painted sky the map's dominant biome and seed (none: the default look).
func _set_eye_sky(document: MapDocument) -> void:
	if not is_instance_valid(_game_map):
		return
	var camera_controller := _game_map.get_camera_controller()
	if camera_controller == null or camera_controller.eye == null:
		return
	if document == null:
		camera_controller.eye.sky.set_map("", 0)
		return
	var biome := StreetSkyLook.dominant_biome(document.biome_ids, document.biome_slots)
	camera_controller.eye.sky.set_map(biome, document.map_seed)


func _has_map() -> bool:
	return is_instance_valid(_map_root) and is_instance_valid(_game_map)
