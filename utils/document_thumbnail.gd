extends RefCounted

## The offscreen picture of a level built and dressed the way play builds it (LevelThumbnail's
## render_document_async, the background baker's render). The map root comes from the game's own
## MapSourceLoader (an authored map.ttmap's terrain, ground layers, water, crossings, walls,
## structures, settlements and scatter, over or instead of a map.glb), then stands in its own
## SubViewport and World3D. Its light is the game's own: a LevelEnvironmentManager of its own
## does what MapSourceLoader.install has play's do (the map's embedded environment, the level's
## preset, overrides, rendering toggles, reflection probe and sun, then the render style), so a
## Painted level is painted here by the same PainterScene and PainterSurfaces as on the table. The
## picture is taken at the point play's own capture at load waits for
## (LevelThumbnail.dressed_async): the furnished streets stand, the painter is no longer pending,
## SETTLE_FRAMES later.
##
## The view is the one a player gets when the map opens for play, so a baked card reads like a
## saved one (play's and authoring's pictures are that camera's view): GameMap's scene camera
## (PLAY_CAMERA, PLAY_ZOOM), which OrbitView.activate takes as the orbit's home, its holder at
## the world origin (the map's centre), pulled back along its view axis above the highest ground
## the way OrbitView keeps its near plane clear. A level has no saved camera, so there is no
## other opening view. The camera stands there before the map dresses, so everything that reads
## the camera while it builds (PainterTrees' distance tiers and growth order, PainterSurfaces'
## stroke direction) sees the view the picture is taken from.
##
## The lo-fi pass is not drawn: on the table it is a canvas material on the GameMap's viewport
## container, outside the world viewport that play's and authoring's pictures are read from, so
## a saved picture carries none either. Weather (fog, rain) is left out the same way a saved
## picture taken before the weather came in would have none.
##
## Loaded by path (LevelThumbnail.DOCUMENT_RENDER) so MapSourceLoader's script graph stays out
## of start-up. One render at a time: the caller (ThumbnailBaker) queues them. Shared state it
## touches (the water and foliage-light global uniforms, the painted flags of TokenGhost and
## FireVariants) is written again by the next level load, and cleared here when it ends.

## GameMap's scene camera in its holder (game_map.tscn, CameraHolder/Camera3D): play's opening
## pose. test_thumbnail_baker checks it against the scene.
const PLAY_CAMERA := Transform3D(
	Basis(
		Vector3(0.7071068, 0.0, -0.7071068),
		Vector3(-0.26030335, 0.9297765, -0.26030335),
		Vector3(0.6574513, 0.36812454, 0.6574513)
	),
	Vector3(11.088, 8.0, 11.088)
)
## That camera's size: play's opening zoom (the 16:9 reference height; the picture is 16:9).
const PLAY_ZOOM := 13.85
## That camera's near and far planes (game_map.tscn). _pose pulls the near plane back over the
## canopies the way OrbitView does, so the camera itself stays where play's stands.
const PLAY_NEAR := 0.001
const PLAY_FAR := 1000.0

## The step the render in flight is in (&"load", &"install", &"settle", &"shoot", or empty
## between renders), for a profiling probe that times the frames around a bake.
static var phase: StringName = &""
## The last render's wall time per step, in ms.
static var last_phases: Dictionary = {}


## What a LevelEnvironmentManager reads from its GameMap: the map's container (the reflection
## probe's bounds, the painted surfaces' host) and the lo-fi pass, which a picture does not carry.
class Table:
	extends Node
	var map_container: Node3D = null

	func apply_lofi_overrides(_overrides: Dictionary) -> void:
		pass


## The level's picture, or null when this process cannot render, the level has no map file
## here, the build fails, or `cancelled` (func() -> bool) turns true while it waits; anything
## built is freed either way.
static func render_async(level: LevelData, tree: SceneTree, cancelled: Callable) -> Image:
	if level == null or tree == null or not LevelThumbnail.can_render():
		return null
	var glb_path := ""
	if level.map_path != "":
		glb_path = level.get_absolute_map_path()
		if not (glb_path.begins_with("res://") or FileAccess.file_exists(glb_path)):
			return null
	var document_path := ""
	if level.map_document != "":
		document_path = level.get_absolute_map_document_path()
		if not FileAccess.file_exists(document_path):
			document_path = ""
	if glb_path == "" and document_path == "":
		return null
	last_phases = {}
	var clock := [Time.get_ticks_usec()]
	_enter(&"load", clock)
	var loader := MapSourceLoader.new(tree)
	loader.light_intensity_scale = level.light_intensity_scale
	loader.foliage_overrides = level.foliage.to_dict()
	loader.is_superseded = cancelled
	var root := await loader.load_async(glb_path, document_path)
	if root == null or cancelled.call():
		if root != null:
			root.free()
		_enter(&"", clock)
		return null
	_enter(&"install", clock)
	var viewport := _stage()
	var table := Table.new()
	table.map_container = Node3D.new()
	table.map_container.name = "MapContainer"
	viewport.add_child(table.map_container)
	var environment := LevelEnvironmentManager.new()
	environment.setup(table)
	# MapSourceLoader.install's order: the embedded environment out before the map joins.
	environment.extract_and_strip_map_environment(root)
	table.map_container.add_child(root)
	root.scale = level.map_scale
	root.position = level.map_offset
	tree.root.add_child(viewport)
	var ground := _ground_range(root)
	_pose(viewport.get_node(^"Camera") as Camera3D, ground.y)
	environment.store_original_light_energies(root)
	environment.store_wind_materials(root)
	environment.apply_level_environment(level, viewport)
	WaterGlbUtils.apply_water_settings(level.water.to_dict())
	var image: Image = null
	_enter(&"settle", clock)
	if await _settled(tree, root, environment, cancelled):
		_enter(&"shoot", clock)
		image = await _shoot(viewport, environment, ground.x)
	_enter(&"", clock)
	environment.clear()
	viewport.queue_free()
	table.free()
	return image


## Closes the step in flight (its time into last_phases) and opens `next`.
static func _enter(next: StringName, clock: Array) -> void:
	var now := Time.get_ticks_usec()
	if phase != &"":
		last_phases[phase] = (now - int(clock[0])) / 1000.0
	clock[0] = now
	phase = next


## The stage: an own-world SubViewport holding the camera; the LevelEnvironmentManager adds the
## environment, the sun and the reflection probe.
static func _stage() -> SubViewport:
	var viewport := SubViewport.new()
	viewport.name = "DocumentThumbnailStage"
	viewport.own_world_3d = true
	viewport.size = LevelThumbnail.RENDER_SIZE
	# GameMap's world viewport: the player's Antialiasing setting (no MSAA by default) and
	# debanding. MSAA 4x here drew the canopies in their antialiased form, paler than play's.
	viewport.msaa_3d = VisualEffectsController.saved_antialiasing_level() as Viewport.MSAA
	viewport.use_debanding = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	camera.name = "Camera"
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.size = PLAY_ZOOM
	camera.current = true
	_pose(camera, 0.0)
	viewport.add_child(camera)
	return viewport


## Play's opening view exactly, as read from a running table (round 4): the camera at
## PLAY_CAMERA with PLAY_ZOOM, and the near plane pulled back (OrbitView.near_plane_hold) until
## the frame's bottom edge stands CameraController.CANOPY_CLEARANCE over the highest ground
## `ground_top`, so no canopy is cut. Backing the camera off instead (rounds 2 and 3) moved what
## measures from the camera, the sun's shadow cascades among it.
static func _pose(camera: Camera3D, ground_top: float) -> void:
	var axes := PLAY_CAMERA.basis
	var aspect := float(LevelThumbnail.RENDER_SIZE.x) / float(LevelThumbnail.RENDER_SIZE.y)
	var half := Vector2(PLAY_ZOOM * aspect, PLAY_ZOOM) * 0.5
	var bottom := PLAY_CAMERA.origin.y - axes.y.y * half.y - absf(axes.x.y) * half.x
	var floor_y := ground_top + CameraController.CANOPY_CLEARANCE
	camera.transform = PLAY_CAMERA
	camera.near = PLAY_NEAR - OrbitView.near_plane_hold(bottom, floor_y, axes.z.y)
	camera.far = PLAY_FAR


## Gives the map's foliage the shader form play gives it for the stage's antialiasing level
## (VisualEffectsController.apply_foliage_antialiasing): a freshly loaded map's foliage takes
## the antialiased form, which play swaps out when MSAA is off.
static func _match_foliage_edges(viewport: SubViewport) -> void:
	var container := viewport.get_node_or_null(^"MapContainer")
	var antialiased := FoliageEdges.uses_antialiased_shader(
		int(viewport.msaa_3d), FoliageEdges.current
	)
	if container == null or (not antialiased and not WindFoliage.get_shader_no_aa()):
		return
	for mat in WindFoliage.collect_foliage_shader_materials(container):
		mat.shader = WindFoliage.shader_for(mat, antialiased)


## The authored ground's world height range (lowest, highest), 0..0 without one (MapViewFit's).
static func _ground_range(root: Node3D) -> Vector2:
	var terrain := root.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	return terrain.world_height_range() if terrain else Vector2.ZERO


## Waits for the furnished streets' cells, then for the dressed look (LevelThumbnail.dressed_async).
## False when cancelled.
static func _settled(
	tree: SceneTree, root: Node3D, environment: LevelEnvironmentManager, cancelled: Callable
) -> bool:
	if not await StructureLoadWait.wait_settlements_async(tree, root, cancelled):
		return false
	var gone := func() -> bool: return cancelled.call() or not is_instance_valid(root)
	return await LevelThumbnail.dressed_async(tree, environment, gone)


## Fits the sun's shadows to the view the way MapViewFit.follow does on the table, then draws
## the view once.
static func _shoot(
	viewport: SubViewport, environment: LevelEnvironmentManager, ground_low: float
) -> Image:
	var camera := viewport.get_node(^"Camera") as Camera3D
	_match_foliage_edges(viewport)
	environment.fit_shadow_distance_to_view(
		camera, Vector2(LevelThumbnail.RENDER_SIZE), AABB(), ground_low
	)
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	return LevelThumbnail.capture(viewport)
