class_name WaterGlbUtils
extends RefCounted

## Shared water-mesh material utilities extracted from GlbUtils to keep both files
## under this repo's gdlint max-file-lines gate. See utils/glb_utils.gd for GLB
## loading/processing in general.

const _WATER_SUFFIX := "-water"
## Loaded by path so utils/ keeps zero painter/ script or preload edges (test_boot_graph).
const WATER_SHADER_PATH := "res://painter/shaders/painter_water.gdshader"
## Shared-material sampler the level's flow map is set on (painter_water.gdshader).
const FLOW_MAP_PARAM := "water_flow_map"
## Shared-material flag enabling B/A analytical obstacle bow-wave & wake reads on RGBA8 flow maps.
const FLOW_HAS_OBSTACLES_PARAM := &"water_flow_has_obstacles"
## Explicit metadata tag placed on RGBA8 ImageTextures produced by WaterFlowBaker/PainterWaterField
## so untagged legacy/Blender RGBA8 emission textures (with opaque A=255) never trigger wake foam.
const FLOW_OBSTACLES_META := &"tt_water_flow_obstacles"
## Per-instance flag on the one plane the flow map was baked for.
const FLOW_PRESENT_PARAM := &"water_flow_present"
## On the authored water's merged mesh (AuthoredWater): it brings its own WaterZones and
## surface bodies (one per body, each at its level), and its flow map wins (_flow_map_plane).
const AUTHORED_META := &"tt_authored_water"
## On a mesh whose WaterZone and surface body are attached, so a second pass over the same
## tree (a dressed map: the GLB's load, then the authored water's) adds no duplicates.
const PROCESSED_META := &"tt_water_processed"
## The WaterSettings keys shaders/waterfall.gdshader declares under the same names as
## water.gdshader (the palette and the motion), forwarded onto the shared fall material by
## apply_water_settings() so the Water pane restyles waterfalls live and over the network with
## no field of its own (test_glb_utils_water.gd checks each is a uniform there).
const FALL_SETTINGS_KEYS: Array[String] = [
	"water_color",
	"shore_color",
	"foam_color",
	"wave_speed",
	"bob_height",
	"flow_strength",
	"foam_strength",
]

static var _water_material: ShaderMaterial = null


## Releases the shared water ShaderMaterial and its flow-map texture reference (exit teardown).
static func clear_cache() -> void:
	if _water_material != null:
		_water_material.set_shader_parameter(FLOW_MAP_PARAM, null)
		_water_material = null


## Get the shared water ShaderMaterial, building it once on first use. Every "-water"
## suffixed mesh across every loaded map shares this single instance -- there's no
## per-map tuning, matching the naming-convention-only water feature (see
## terrain-paint's README "Water" section for the Blender-side naming convention).
static func _get_water_material() -> ShaderMaterial:
	if _water_material == null:
		_water_material = ShaderMaterial.new()
		_water_material.shader = load(WATER_SHADER_PATH) as Shader
	return _water_material


## The shared water ShaderMaterial (see _get_water_material), for water drawn outside a
## "-water" mesh: a river's ribbon past the map edge (AuthoredTerrain).
static func water_material() -> ShaderMaterial:
	return _get_water_material()


## The shared waterfall ShaderMaterial (AuthoredWater.fall_material(), made on first use):
## every authored map's falls draw with it, and apply_water_settings() keeps its shared keys
## in step with the water material's.
static func _get_fall_material() -> ShaderMaterial:
	var water: Variant = load("res://scenes/terrain/authored_water.gd")
	return water.fall_material()


## Apply the shared water shader to any mesh named with a "-water" suffix (case-
## insensitive), e.g. a terrain-paint "Lake-water" plane. Mirrors
## _find_collision_mesh_nodes' suffix-matching approach so water gets the same
## zero-manual-setup treatment as collision meshes. Also attaches a WaterZone sibling
## to each mesh so token/water interaction (see WaterZone) works with the same
## zero-setup convention.
##
## Flow map: terrain-paint bakes the level's river direction into the water preview
## material's emission texture. That texture is lifted onto the shared material here and
## the plane it belongs to is flagged with a per-instance uniform; every other plane renders
## still water. A level whose water planes carry no map clears the sampler so the previous
## level's rivers cannot leak into it.
##
## A scene with no "-water" mesh at all must NOT touch the sampler: every GLB comes
## through here, including token models loaded after the level (AssetModelCache ->
## GlbUtils.load_glb_with_processing), and clearing on that path wiped the River level's
## flow map the moment the first token model loaded. The sampler only matters to a
## plane that is flagged, and flagged planes die with their level, so a stale texture
## left behind by a level without water is inert.
##
## Each plane also gets a surface body on WaterSurface.LAYER (_attach_surface_body), the
## surface the grid, the measure tool and the float rule find. The authored water mesh
## (AUTHORED_META) brings its own zones and bodies. Safe to run twice over one tree
## (PROCESSED_META): a dressed map runs it for its GLB and again with the authored water.
static func process_water_meshes(node: Node) -> void:
	var water_nodes: Array[MeshInstance3D] = []
	_find_water_mesh_nodes(node, water_nodes)
	if water_nodes.is_empty():
		return
	var material := _get_water_material()
	var flow_plane := _flow_map_plane(water_nodes, node)
	var flow_map: Texture2D = _extract_flow_map(flow_plane) if flow_plane else null
	material.set_shader_parameter(FLOW_MAP_PARAM, flow_map)
	var has_obs: bool = flow_map != null and flow_map.get_meta(FLOW_OBSTACLES_META, false) == true
	material.set_shader_parameter(FLOW_HAS_OBSTACLES_PARAM, has_obs)
	for mesh_node in water_nodes:
		mesh_node.material_override = material
		mesh_node.set_instance_shader_parameter(FLOW_PRESENT_PARAM, mesh_node == flow_plane)
		if mesh_node.has_meta(AUTHORED_META) or mesh_node.has_meta(PROCESSED_META):
			continue
		mesh_node.set_meta(PROCESSED_META, true)
		_attach_water_zone(mesh_node)
		_attach_surface_body(mesh_node)


## The imported material's emission texture, which terrain-paint uses to carry the
## level's flow map, or null when the plane carries none. Reads the mesh's own surface
## material: material_override is what this loader is about to set, never the imported one.
## Convention, not content inspection: any emission texture on a "-water" plane is taken
## as a flow map, so a hand-authored emissive water material would be misread as one.
static func _extract_flow_map(mesh_node: MeshInstance3D) -> Texture2D:
	if mesh_node == null or mesh_node.mesh == null:
		return null
	if mesh_node.mesh.get_surface_count() == 0:
		return null
	var imported := mesh_node.mesh.surface_get_material(0) as BaseMaterial3D
	if imported == null:
		return null
	return imported.emission_texture


## XZ footprint of mesh_node in the space of `root`, accumulated through the node
## transforms between them: the map is not in the tree yet, so global_transform is
## unavailable, and the mesh's own AABB is the unscaled 1x1 quad terrain-paint exports
## (the size lives on the node's scale, as glTF carries it).
static func _footprint_area(mesh_node: MeshInstance3D, root: Node) -> float:
	var to_root := Transform3D.IDENTITY
	var current: Node = mesh_node
	while current != null and current != root:
		if current is Node3D:
			to_root = (current as Node3D).transform * to_root
		current = current.get_parent()
	var box: AABB = to_root * mesh_node.mesh.get_aabb()
	return box.size.x * box.size.z


## The plane whose flow map is used: the largest XZ footprint among the planes that carry
## one, measured in the map's space through each mesh's node-transform chain (see
## _footprint_area()) -- the mesh's own local AABB is the same unscaled 1x1 quad for
## every terrain-paint water plane, so it cannot tell a river from a pond. terrain-paint
## bakes for its largest "-water" plane but shares one preview material across all of
## them, so every plane arrives carrying the same texture.
##
## Dressed maps (a Blender map.glb plus a document with water): the authored water's mesh
## wins whenever it carries a flow map (the document has a river), whatever its size; the
## GLB's planes then render still water, sharing the same material. The author drew those
## rivers on top of the Blender map, the newer and explicit intent, and a GLB plane covers
## the whole map, so a largest-footprint rule would always silence them. A document with
## only ponds carries no flow map, so the GLB's river keeps flowing.
static func _flow_map_plane(water_nodes: Array[MeshInstance3D], root: Node) -> MeshInstance3D:
	for mesh_node in water_nodes:
		if mesh_node.has_meta(AUTHORED_META) and _extract_flow_map(mesh_node) != null:
			return mesh_node
	var best: MeshInstance3D = null
	var best_area := 0.0
	for mesh_node in water_nodes:
		if _extract_flow_map(mesh_node) == null:
			continue
		var area := _footprint_area(mesh_node, root)
		if best == null or area > best_area:
			best = mesh_node
			best_area = area
	return best


## Attach a WaterZone sibling to mesh_node, mirroring
## GlbUtils._process_single_collision_node()'s StaticBody3D-sibling convention. No-op if
## the mesh's footprint is degenerate (see WaterZone.create_for_mesh()) or it has no
## parent to attach a sibling to.
static func _attach_water_zone(mesh_node: MeshInstance3D) -> void:
	var parent := mesh_node.get_parent()
	if not parent:
		return
	var zone := WaterZone.create_for_mesh(mesh_node)
	if not zone:
		return
	zone.transform = mesh_node.transform
	parent.add_child(zone)


## Attach a surface body (WaterSurface.make_body: layer WaterSurface.LAYER, the plane's own
## triangles) as a sibling of mesh_node with its transform. A Blender plane has no depth
## class, so the body carries no float flag and the float rule reads the depth
## (WaterSurface.FLOAT_DEPTH_M).
static func _attach_surface_body(mesh_node: MeshInstance3D) -> void:
	var parent := mesh_node.get_parent()
	if not parent or not mesh_node.mesh:
		return
	var faces := mesh_node.mesh.get_faces()
	if faces.is_empty():
		return
	var body := WaterSurface.make_body(mesh_node.name + "_surface", faces, null)
	body.transform = mesh_node.transform
	parent.add_child(body)


## Push the latest submerged-token disturbance points onto the shared water material's
## water_disturbance_points uniform (see water.gdshader). Called every frame by every
## live WaterZone (see WaterZone._process()) -- redundant if multiple zones exist, but
## harmless since it's the same small fixed-size array written to the same shared
## material each time.
static func push_disturbance_points(points: Array) -> void:
	_get_water_material().set_shader_parameter("water_disturbance_points", points)


## True when `node`'s tree holds a water mesh (a `-water` plane or the authored water).
static func has_water(node: Node) -> bool:
	var water_nodes: Array[MeshInstance3D] = []
	_find_water_mesh_nodes(node, water_nodes)
	return not water_nodes.is_empty()


static func _find_water_mesh_nodes(node: Node, result: Array[MeshInstance3D]) -> void:
	if node is MeshInstance3D and node.name.to_lower().ends_with(_WATER_SUFFIX):
		result.append(node)
	for child in node.get_children():
		_find_water_mesh_nodes(child, result)


## Apply a WaterSettings.to_dict() (or any subset of it) to the shared water
## ShaderMaterial. Called from the level editor (live, on every edit), from the
## runtime level-load path, and from the client receive path -- the material is
## a single shared instance created lazily on first use (see
## _get_water_material()), so this is the one seam every path goes through.
## Colors arrive as Color from in-process callers and as hex strings from JSON
## and the network; both are accepted. Keys the shader does not declare are
## skipped so a payload from a newer build cannot error here. The keys the
## waterfall shader shares (FALL_SETTINGS_KEYS) go onto the fall material too.
static func apply_water_settings(settings: Dictionary) -> void:
	var material := _get_water_material()
	var fall_material := _get_fall_material()
	for key: String in settings:
		if key not in WaterSettings.KEYS:
			continue
		var value: Variant = settings[key]
		if key in WaterSettings.COLOR_KEYS:
			var current: Variant = material.get_shader_parameter(key)
			var fallback: Color = current if current is Color else Color.WHITE
			var color := WaterSettings.color_from_value(value, fallback)
			material.set_shader_parameter(key, color)
			if key in FALL_SETTINGS_KEYS:
				fall_material.set_shader_parameter(key, color)
		else:
			material.set_shader_parameter(key, float(value))
			if key in FALL_SETTINGS_KEYS:
				fall_material.set_shader_parameter(key, float(value))
