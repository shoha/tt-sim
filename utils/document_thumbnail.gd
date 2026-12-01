extends RefCounted

## The offscreen picture of a level built the way play builds it (LevelThumbnail's
## render_document_async, the background baker's render): the map root comes from the game's
## own MapSourceLoader (an authored map.ttmap's terrain, ground layers, water, crossings, walls,
## structures, settlements and scatter, over or instead of a map.glb), then stands in its own
## SubViewport and World3D under the level's environment preset, overrides and sun, framed whole
## from the table camera's angle (LevelThumbnail.frame). Nothing joins the GameMap and no
## autoload state changes but the shared water uniforms, which the next level load writes again.
##
## Loaded by path (LevelThumbnail.DOCUMENT_RENDER) so MapSourceLoader's script graph stays out
## of start-up. One render at a time: the caller (ThumbnailBaker) queues them.

## Frames to wait after the settlements stand, so the ground layers' baked maps, the water's
## materials and the scatter's first frame have landed before the one capture.
const SETTLE_FRAMES := 12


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
	var lighting := GlbUtils.extract_lighting_config(root)
	GlbUtils.strip_world_environments(root)
	root.scale = level.map_scale
	root.position = level.map_offset
	var viewport := _stage(level, lighting)
	viewport.add_child(root)
	WaterGlbUtils.apply_water_settings(level.water.to_dict())
	tree.root.add_child(viewport)
	var image: Image = null
	if await _settled(tree, root, cancelled):
		image = await _shoot(viewport, root)
	viewport.queue_free()
	return image


## The stage: an own-world SubViewport holding the level's environment and sun and the camera.
static func _stage(level: LevelData, lighting: Dictionary) -> SubViewport:
	var viewport := SubViewport.new()
	viewport.name = "DocumentThumbnailStage"
	viewport.own_world_3d = true
	viewport.size = LevelThumbnail.RENDER_SIZE
	viewport.msaa_3d = Viewport.MSAA_4X
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	var world := WorldEnvironment.new()
	EnvironmentPresets.apply_to_world_environment(
		world, level.environment_preset, level.environment_overrides, null, lighting
	)
	viewport.add_child(world)
	var settings := level.visual_settings.sun
	if settings.mode != "off":
		var sun := DirectionalLight3D.new()
		sun.shadow_bias = LevelEnvironmentManager.SUN_SHADOW_BIAS
		sun.shadow_normal_bias = LevelEnvironmentManager.SUN_SHADOW_NORMAL_BIAS
		sun.directional_shadow_max_distance = LevelEnvironmentManager.SUN_SHADOW_MAX_DISTANCE
		DefaultSun.apply(sun, settings)
		viewport.add_child(sun)
	var camera := Camera3D.new()
	camera.name = "Camera"
	camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	camera.basis = LevelThumbnail.view_basis()
	viewport.add_child(camera)
	return viewport


## Waits for the furnished streets' cells and SETTLE_FRAMES more. False when cancelled.
static func _settled(tree: SceneTree, root: Node3D, cancelled: Callable) -> bool:
	if not await StructureLoadWait.wait_settlements_async(tree, root, cancelled):
		return false
	for i in SETTLE_FRAMES:
		await tree.process_frame
		if cancelled.call() or not is_instance_valid(root):
			return false
	return true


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
