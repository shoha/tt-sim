class_name TerrainSkirt
extends RefCounted

## The ground skirt's carrier material, its mesh and its in-place updates after an edit on the map
## edge (AuthoredTerrain.get_skirt(), which owns the node and the state; SkirtExits adds what runs
## on under it). PainterSurfaces replaces the rendered surface via material_override.

## The mean weight over the map's edge samples a painted surface must reach for the skirt to
## continue it instead of the base.
const EDGE_SURFACE_SHARE := 0.6

## Held frames whose edge edit follow_derive() uploaded, and the vertices (loop samples times rings)
## of the last one (tests, probes: a headless renderer keeps no vertex stream to read back).
static var held_follows := 0
static var last_held_vertices := 0


## How far past the map edge the inner ring reaches on a skirt `width_m` wide, in meters (the
## distance of ring TerrainMeshBuilder.SKIRT_SHADOW_RINGS along the edges). Pure.
static func ring_edge_m(width_m: float) -> float:
	return RiverExitMesh.skirt_distance(width_m, TerrainMeshBuilder.SKIRT_SHADOW_RINGS)


## The skirt's carrier material for ground material `ground` on map `doc`, whose skirt fades over
## `fade_m` stretched by `wobble`. PainterSurfaces supplies the painted skirt material_override.
static func material(
	ground: ShaderMaterial, doc: MapDocument, fade_m: float, wobble: float
) -> ShaderMaterial:
	var skirt := ground.duplicate() as ShaderMaterial
	skirt.render_priority = ground.render_priority
	skirt.set_shader_parameter("skirt_half_extent", doc.extent_m() * 0.5)
	skirt.set_shader_parameter("skirt_fade_m", fade_m)
	skirt.set_shader_parameter("skirt_wobble", wobble)
	return skirt


## The painted surface (an index into `doc`'s surface_ids) whose weight averages at least
## EDGE_SURFACE_SHARE over the map's edge samples, the heaviest when several do; -1 when none
## does. Pure.
static func edge_surface(doc: MapDocument) -> int:
	var slots := doc.surface_ids.size()
	if slots == 0 or doc.surface_weights.is_empty():
		return -1
	var edge := PackedInt32Array()
	var last_x := doc.samples_x() - 1
	var last_z := doc.samples_z() - 1
	for x in last_x + 1:
		edge.append(doc.sample_index(x, 0))
		edge.append(doc.sample_index(x, last_z))
	for z in range(1, last_z):
		edge.append(doc.sample_index(0, z))
		edge.append(doc.sample_index(last_x, z))
	# One walk over the edge for every slot: a walk per slot would cost about
	# 1 ms a painted surface at 320 ft on every new surface's first dab. Each slot takes what
	# MapDocument.surface_weight reads, its first entry of nonzero weight in each sample.
	var totals := PackedInt64Array()
	totals.resize(slots)
	if doc.has_surface_entries():
		var w := doc.surface_weights
		var n4 := doc.sample_count() * MapDocument.SURFACE_CHANNELS
		for i in edge:
			var at := i * MapDocument.SURFACE_CHANNELS
			for e in MapDocument.SURFACE_ENTRIES:
				var weight := w[n4 + at + e]
				var slot := w[at + e]
				if weight == 0 or slot >= slots or _earlier(w, n4, at, e, slot):
					continue
				totals[slot] += weight
	var best := -1
	var best_mean := EDGE_SURFACE_SHARE * 255.0
	for slot in slots:
		var mean := float(totals[slot]) / maxf(edge.size(), 1.0)
		if mean >= best_mean:
			best_mean = mean
			best = slot
	return best


## Whether an entry before entry `e` of the sample at index-plane byte `at` holds `slot` with a
## nonzero weight (MapDocument.surface_weight reads that one instead). Pure.
static func _earlier(w: PackedByteArray, n4: int, at: int, e: int, slot: int) -> bool:
	for f in e:
		if w[n4 + at + f] != 0 and w[at + f] == slot:
			return true
	return false


## The skirt's mesh from `arrays` (RiverExitMesh.skirt_parts() "skirt") drawn with `skirt_material`.
## With a `ring_material` and a `ring_split` (the parts' "ring_split": how many of the indices,
## from the front, are the inner rings'), the inner rings are the second surface drawn with
## `ring_material` and surface 0 holds the rest; both share the one vertex layout, so an in-place
## edge update writes both.
static func mesh(
	arrays: Array,
	skirt_material: ShaderMaterial,
	ring_material: ShaderMaterial = null,
	ring_split: int = 0
) -> ArrayMesh:
	var built := ArrayMesh.new()
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	if ring_material == null or ring_split <= 0 or ring_split >= indices.size():
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		built.surface_set_material(0, skirt_material)
	else:
		var outer := arrays.duplicate()
		outer[Mesh.ARRAY_INDEX] = indices.slice(ring_split)
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, outer)
		built.surface_set_material(0, skirt_material)
		var inner := arrays.duplicate()
		inner[Mesh.ARRAY_INDEX] = indices.slice(0, ring_split)
		built.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, inner)
		built.surface_set_material(1, ring_material)
	# In-place edge edits move vertices the build-time AABB does not know about; the skirt is
	# decoration outside every bounds walk, so a generous box costs nothing.
	var box := built.get_aabb()
	var half := AuthoredTerrain.SKIRT_AABB_HALF_HEIGHT_M
	built.custom_aabb = AABB(
		Vector3(box.position.x, -half, box.position.z), Vector3(box.size.x, 2.0 * half, box.size.z)
	)
	return built


## Rewrites in `skirt_mesh` the vertices of the boundary samples in `rect` from map `doc`'s heights,
## through `mirror` (TerrainMeshBuilder.skirt_vertex_mirror(), updated too) of a skirt `width`
## wide fading over `fade_m`: positions and normals only (surface_update_vertex_region), since
## the triangles and UVs depend on XZ alone.
static func update_in_place(
	skirt_mesh: ArrayMesh,
	mirror: Dictionary,
	doc: MapDocument,
	rect: Rect2i,
	width: float,
	fade_m: float
) -> void:
	for indices in TerrainMeshBuilder.skirt_ranges(doc, rect):
		TerrainMeshBuilder.write_skirt_region(doc, mirror, indices, width, fade_m)
		_upload_range(skirt_mesh, mirror, indices)


## A held frame of a core stroke whose heights stay in the derive: the
## skirt of `terrain` follows the edit of document rect `rect` (the samples whose heights changed)
## from the derive's own skirt mirror (TerraDerive.painted_skirt(): skirt_vertex_mirror()'s layout,
## the same bytes the document's heights would give), as AuthoredTerrain.refresh_skirt() follows a
## sculpt dab, with no document read. The terrain's own mirror is left: the stroke's end refreshes
## the skirt over the whole stroke from the document then written. The river exits' channel patch
## follows at that end only. Returns the loop ranges rewritten (0 off the boundary).
static func follow_derive(terrain: AuthoredTerrain, rect: Rect2i, derive: TerraDeriveFace) -> int:
	var doc := terrain.document
	var grid := Rect2i(0, 0, doc.samples_x(), doc.samples_z())
	var grown := rect.grow(TerrainMeshBuilder.NORMAL_RADIUS).intersection(grid)
	var skirt := terrain.get_skirt()
	if not grown.has_area() or skirt == null or grid.grow(-1).encloses(grown):
		return 0
	var derived := derive.painted_skirt()
	# TerrainMeshBuilder.boundary_samples(doc).size(), without walking the loop.
	if int(derived.count) != 2 * (grid.size.x - 1) + 2 * (grid.size.y - 1):
		return 0
	var ranges := TerrainMeshBuilder.skirt_ranges(doc, grown)
	last_held_vertices = 0
	for indices in ranges:
		_upload_range(skirt.mesh as ArrayMesh, derived, indices)
		last_held_vertices += (indices.y - indices.x) * (TerrainMeshBuilder.SKIRT_RINGS + 1)
	held_follows += 1 if not ranges.is_empty() else 0
	return ranges.size()


## Uploads loop indices [indices.x, indices.y) of every ring of `mirror` into `skirt_mesh`'s vertex
## stream (positions, then the octahedral normal and tangent pairs), on every surface.
static func _upload_range(skirt_mesh: ArrayMesh, mirror: Dictionary, indices: Vector2i) -> void:
	var count: int = mirror.count
	var total := count * (TerrainMeshBuilder.SKIRT_RINGS + 1)
	var positions: PackedFloat32Array = mirror.positions
	var normals: PackedInt32Array = mirror.normals
	for r in TerrainMeshBuilder.SKIRT_RINGS + 1:
		var first := r * count + indices.x
		var end := r * count + indices.y
		var position_bytes := positions.slice(first * 3, end * 3).to_byte_array()
		var normal_bytes := normals.slice(first * 2, end * 2).to_byte_array()
		for surface in skirt_mesh.get_surface_count():
			skirt_mesh.surface_update_vertex_region(surface, first * 12, position_bytes)
			skirt_mesh.surface_update_vertex_region(surface, total * 12 + first * 8, normal_bytes)
