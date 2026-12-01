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
## The lo-fi pass is not drawn: on the table it is a canvas material on the GameMap's viewport
## container, outside the world viewport that play's and authoring's pictures are read from, so
## a saved picture carries none either. Weather (fog, rain) is left out the same way a saved
## picture taken before the weather came in would have none.
##
## Loaded by path (LevelThumbnail.DOCUMENT_RENDER) so MapSourceLoader's script graph stays out
## of start-up. One render at a time: the caller (ThumbnailBaker) queues them. Shared state it
## touches (the water and foliage-light global uniforms, the painted flags of TokenGhost and
## FireVariants) is written again by the next level load, and cleared here when it ends.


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
	var loader := MapSourceLoader.new(tree)
	loader.light_intensity_scale = level.light_intensity_scale
	loader.foliage_overrides = level.foliage.to_dict()
	loader.is_superseded = cancelled
	var root := await loader.load_async(glb_path, document_path)
	if root == null:
		return null
	if cancelled.call():
		root.free()
		return null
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
	environment.store_original_light_energies(root)
	environment.store_wind_materials(root)
	environment.apply_level_environment(level, viewport)
	WaterGlbUtils.apply_water_settings(level.water.to_dict())
	var image: Image = null
	if await _settled(tree, root, environment, cancelled):
		image = await _shoot(viewport, root)
	environment.clear()
	viewport.queue_free()
	table.free()
	return image


## The stage: an own-world SubViewport holding the camera; the LevelEnvironmentManager adds the
## environment, the sun and the reflection probe.
static func _stage() -> SubViewport:
	var viewport := SubViewport.new()
	viewport.name = "DocumentThumbnailStage"
	viewport.own_world_3d = true
	viewport.size = LevelThumbnail.RENDER_SIZE
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var camera := Camera3D.new()
	camera.name = "Camera"
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.basis = LevelThumbnail.view_basis()
	viewport.add_child(camera)
	return viewport


## Waits for the furnished streets' cells, then for the dressed look (LevelThumbnail.dressed_async).
## False when cancelled.
static func _settled(
	tree: SceneTree, root: Node3D, environment: LevelEnvironmentManager, cancelled: Callable
) -> bool:
	if not await StructureLoadWait.wait_settlements_async(tree, root, cancelled):
		return false
	var gone := func() -> bool: return cancelled.call() or not is_instance_valid(root)
	return await LevelThumbnail.dressed_async(tree, environment, gone)


## Frames the whole map and draws it once.
static func _shoot(viewport: SubViewport, root: Node3D) -> Image:
	var camera := viewport.get_node(^"Camera") as Camera3D
	var bounds: AABB = LevelEnvironmentManager.compute_map_bounds(root)
	var size := LevelThumbnail.RENDER_SIZE
	var view := LevelThumbnail.frame(bounds, camera.basis, float(size.x) / float(size.y))
	camera.size = maxf(view.size, 0.1)
	camera.position = view.position
	camera.far = view.far
	camera.current = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	await RenderingServer.frame_post_draw
	return LevelThumbnail.capture(viewport)
