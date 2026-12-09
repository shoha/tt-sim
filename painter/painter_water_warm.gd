class_name PainterWaterWarm
extends RefCounted
## The painted water's GPU pipelines compiled at map load (card river-hitch). A dry map draws no
## painted water until the first Water stroke, so the first held frames compiled the water's
## pipelines in their draw: two frames of 18 and 30 ms right after the press, every time (the
## render job's pipeline monitors showed two surface and one specialization compilations in each).
## Here, once the painted field attaches to a map, two tiny meshes in the painted water's material
## are drawn invisibly for PipelineWarmer.FRAMES frames: one in the field tiles' vertex format
## (PainterWaterTiles, WaterFieldMesh.FORMAT) and one in the held water grid's (WaterGrid tiles),
## each with no shadow, as the real ones draw. Nothing in a headless run or without a camera.
##
## On a map being authored (one with a TerraSession) the first water's ground layers (bed and
## shore, AuthoredTerrain.prepare_water) are queued here too: the Water pick queued them, and their
## uploads, 5 to 15 ms a frame for about six frames, met a press made soon after the pick. So are
## the press's textures (TerraBridgeLive.prime, card river-press): the plants' global textures set
## at the press marked every plant material dirty, two slow frames after every press. And the Water
## tool's falls material and flow carrier, which its first pick built (17 ms).

const NODE_NAME := "PaintedWaterPipelineWarm"


## Draws both water meshes once under `map` in `material`, and on an authored map queues its first
## water's ground layers (see the header).
static func warm(map: Node3D, material: Material) -> void:
	if map == null or material == null:
		return
	var terrain := map.get_node_or_null(^"AuthoredTerrain") as AuthoredTerrain
	var session := map.get_node_or_null(^"TerraSession")
	if terrain != null and session != null:
		terrain.prepare_water()
		TerraBridgeLive.prime(session.get("bridge") as TerraBridge)
	if not PipelineWarmer.available(map):
		return
	if terrain != null and session != null:
		# The Water tool's own warm-up (WaterTool.prepare) cost its first pick 17 ms (card
		# river-press); idempotent, so the pick then finds both built.
		AuthoredWater.warm_fall_material()
		AuthoredWater.warm_flow_carrier()
	var warmer := map.get_node_or_null(NODE_NAME) as PipelineWarmer
	if warmer == null:
		warmer = PipelineWarmer.new()
		warmer.name = NODE_NAME
		map.add_child(warmer)
	warmer.warm_mesh(field_mesh(material), "PaintedWaterField", false)
	warmer.warm_mesh(grid_mesh(material), "WaterGrid", false)


## One triangle in the field tiles' vertex format (WaterFieldMesh.to_mesh). Pure.
static func field_mesh(material: Material) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.BACK])
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array([Vector3.UP, Vector3.UP, Vector3.UP])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN])
	var custom := PackedFloat32Array()
	custom.resize(12)
	arrays[Mesh.ARRAY_CUSTOM0] = custom
	arrays[Mesh.ARRAY_CUSTOM1] = custom
	arrays[Mesh.ARRAY_CUSTOM2] = custom
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, WaterFieldMesh.FORMAT)
	mesh.surface_set_material(0, material)
	return mesh


## One triangle in the held water grid's tile format (WaterGrid: vertex, UV, UV2). Pure.
static func grid_mesh(material: Material) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.BACK])
	arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.DOWN])
	arrays[Mesh.ARRAY_TEX_UV2] = PackedVector2Array([Vector2.ZERO, Vector2.ZERO, Vector2.ZERO])
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2])
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.surface_set_material(0, material)
	return mesh
