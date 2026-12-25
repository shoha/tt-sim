class_name GroundGridLod
extends RefCounted

## Shared edge-stitched geometric LOD mesh pool and camera-distance LOD selector for GroundGrid.
##
## Every full derive tile (TILE x TILE = 128 x 128 derive samples) shares one flat unit ArrayMesh
## per (lod, stitch_mask) key instead of allocating a unique mesh per tile. The vertex shader
## (shaders/ground_grid.gdshaderinc) offsets local UV by the per-instance `grid_tile.xy` derive
## origin and displaces each vertex from `grid_h2`, so adjacent tiles of LOD L and L + 1 evaluate
## bit-identical global samples along their stitched edge with zero cracks or skirts.

const TILE := 128
const MAX_LOD := 3
## 4-bit neighbor-coarser stitch mask (N = -Z, E = +X, S = +Z, W = -X).
const STITCH_N := 1
const STITCH_E := 2
const STITCH_S := 4
const STITCH_W := 8
## 6% deadband around every zoom and distance threshold to prevent LOD thrashing.
const HYSTERESIS := 0.06
## Orthographic camera.size thresholds (meters): 18-60 m tabletop stays 100% LOD 0 across visible
## tiles; 150 m uses LOD 1 near center; 320 m uses LOD 2/3.
const ORTHO_ZOOM_L1 := 85.0
const ORTHO_ZOOM_L2 := 190.0
const ORTHO_ZOOM_L3 := 290.0
## Perspective camera (EyeView) ground-distance thresholds (meters).
const PERSP_DIST_L1 := 40.0
const PERSP_DIST_L2 := 90.0
const PERSP_DIST_L3 := 180.0
## High-relief and wet tiles cap at LOD 2 (1.0 m spacing) so river beds and ridges stay crisp.
const RELIEF_LOD2_M := 1.5
const FLAT_M := 0.02
const TILE_UNIFORM := &"grid_tile"

var _step := Vector2.ONE
var _material: Material = null
## Vector4i(dx_samples, dz_samples, lod, stitch_mask) -> shared ArrayMesh.
var _meshes: Dictionary = {}


func _init(step: Vector2 = Vector2.ONE, material: Material = null) -> void:
	_step = step
	_material = material


## Returns the cached shared ArrayMesh for a tile spanning `dx_samples x dz_samples` derive
## samples at `lod` with neighbor `stitch_mask`, creating it on first request.
func get_mesh(dx_samples: int, dz_samples: int, lod: int, stitch_mask: int) -> ArrayMesh:
	var full := dx_samples == TILE and dz_samples == TILE
	var use_lod := clampi(lod, 0, MAX_LOD) if full else 0
	var use_mask := stitch_mask & 15 if full and use_lod < MAX_LOD else 0
	var key := Vector4i(dx_samples, dz_samples, use_lod, use_mask)
	var cached: Variant = _meshes.get(key, null)
	if cached != null:
		return cached as ArrayMesh
	var arrays := build_unit_arrays(dx_samples, dz_samples, _step, use_lod, use_mask)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if _material != null:
		mesh.surface_set_material(0, _material)
	_meshes[key] = mesh
	return mesh


## Number of unique shared ArrayMesh resources currently cached for this grid.
func cached_count() -> int:
	return _meshes.size()


## Releases all cached shared ArrayMesh references.
func clear() -> void:
	_meshes.clear()


## Derive-sample stride between adjacent vertices at `lod` (2, 4, 8, 16 -> 0.25, 0.5, 1.0, 2.0 m).
static func stride_for_lod(lod: int) -> int:
	return 2 << clampi(lod, 0, MAX_LOD)


## Builds flat tile-local mesh arrays (VERTEX, NORMAL, UV, UV2, INDEX) matching
## PainterWarmup.LAYOUT_GROUND. UV holds local derive sample offsets (0..dx_samples, 0..dz_samples)
## added to per-instance `grid_tile.xy` in shaders/ground_grid.gdshaderinc.
static func build_unit_arrays(
	dx_samples: int, dz_samples: int, step: Vector2, lod: int, stitch_mask: int
) -> Array:
	var full := dx_samples == TILE and dz_samples == TILE
	var use_lod := clampi(lod, 0, MAX_LOD) if full else 0
	var use_mask := stitch_mask & 15 if full and use_lod < MAX_LOD else 0
	var stride := stride_for_lod(use_lod)
	var columns := dx_samples / stride + 1
	var rows := dz_samples / stride + 1
	var vcount := columns * rows
	var vertices := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var uv2s := PackedVector2Array()
	vertices.resize(vcount)
	normals.resize(vcount)
	uvs.resize(vcount)
	uv2s.resize(vcount)
	for row in rows:
		var lz := mini(row * stride, dz_samples)
		var z_m := lz * step.y
		var base := row * columns
		for column in columns:
			var lx := mini(column * stride, dx_samples)
			var idx := base + column
			vertices[idx] = Vector3(lx * step.x, 0.0, z_m)
			normals[idx] = Vector3.UP
			uvs[idx] = Vector2(lx, lz)
	var indices := (
		_build_plain_indices(columns, rows)
		if use_mask == 0
		else _build_stitched_indices(columns, rows, use_mask)
	)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


## Standard 2-triangle-per-quad grid indices (clockwise from +Y, matching TerrainMeshBuilder).
static func _build_plain_indices(columns: int, rows: int) -> PackedInt32Array:
	var indices := PackedInt32Array()
	indices.resize((columns - 1) * (rows - 1) * 6)
	var k := 0
	for row in rows - 1:
		var r0 := row * columns
		for column in columns - 1:
			var a := r0 + column
			indices[k] = a
			indices[k + 1] = a + 1
			indices[k + 2] = a + columns
			indices[k + 3] = a + 1
			indices[k + 4] = a + columns + 1
			indices[k + 5] = a + columns
			k += 6
	return indices


## Edge-stitched indices for a full even-quad grid (quads >= 8): plain interior quads surrounded
## by a 2-quad border ring of 2x2 super-cells fanning clockwise (+Y) from each super-cell center,
## omitting odd edge vertices along every stitched outer side. Zero T-junctions, even at corners.
static func _build_stitched_indices(columns: int, rows: int, mask: int) -> PackedInt32Array:
	var qx := columns - 1
	var qz := rows - 1
	if qx < 4 or qz < 4 or (qx & 1) != 0 or (qz & 1) != 0:
		return _build_plain_indices(columns, rows)
	var max_tris := qx * qz * 2
	var indices := PackedInt32Array()
	indices.resize(max_tris * 3)
	var k := 0
	# Interior quads: [2, qx - 2) x [2, qz - 2).
	for row in range(2, qz - 2):
		var r0 := row * columns
		for column in range(2, qx - 2):
			var a := r0 + column
			indices[k] = a
			indices[k + 1] = a + 1
			indices[k + 2] = a + columns
			indices[k + 3] = a + 1
			indices[k + 4] = a + columns + 1
			indices[k + 5] = a + columns
			k += 6
	# Border 2x2 super-cells around all four edges (corners visited once).
	var sn := (mask & STITCH_N) != 0
	var se := (mask & STITCH_E) != 0
	var ss := (mask & STITCH_S) != 0
	var sw := (mask & STITCH_W) != 0
	for cz in range(0, qz, 2):
		var on_n := cz == 0
		var on_s := cz == qz - 2
		for cx in range(0, qx, 2):
			var on_w := cx == 0
			var on_e := cx == qx - 2
			if not (on_n or on_s or on_w or on_e):
				continue
			k = _emit_supercell(
				indices, k, columns, cx, cz, on_n and sn, on_e and se, on_s and ss, on_w and sw
			)
	indices.resize(k)
	return indices


static func _emit_supercell(
	indices: PackedInt32Array,
	k: int,
	columns: int,
	cx: int,
	cz: int,
	cut_n: bool,
	cut_e: bool,
	cut_s: bool,
	cut_w: bool
) -> int:
	var r0 := cz * columns + cx
	var r1 := r0 + columns
	var r2 := r1 + columns
	var nw := r0
	var nm := r0 + 1
	var ne := r0 + 2
	var wm := r1
	var center := r1 + 1
	var em := r1 + 2
	var sw_v := r2
	var sm := r2 + 1
	var se_v := r2 + 2
	# North side (nw -> ne around center).
	if cut_n:
		indices[k] = nw
		indices[k + 1] = ne
		indices[k + 2] = center
		k += 3
	else:
		indices[k] = nw
		indices[k + 1] = nm
		indices[k + 2] = center
		indices[k + 3] = nm
		indices[k + 4] = ne
		indices[k + 5] = center
		k += 6
	# East side (ne -> se around center).
	if cut_e:
		indices[k] = ne
		indices[k + 1] = se_v
		indices[k + 2] = center
		k += 3
	else:
		indices[k] = ne
		indices[k + 1] = em
		indices[k + 2] = center
		indices[k + 3] = em
		indices[k + 4] = se_v
		indices[k + 5] = center
		k += 6
	# South side (se -> sw around center).
	if cut_s:
		indices[k] = se_v
		indices[k + 1] = sw_v
		indices[k + 2] = center
		k += 3
	else:
		indices[k] = se_v
		indices[k + 1] = sm
		indices[k + 2] = center
		indices[k + 3] = sm
		indices[k + 4] = sw_v
		indices[k + 5] = center
		k += 6
	# West side (sw -> nw around center).
	if cut_w:
		indices[k] = sw_v
		indices[k + 1] = nw
		indices[k + 2] = center
		k += 3
	else:
		indices[k] = sw_v
		indices[k + 1] = wm
		indices[k + 2] = center
		indices[k + 3] = wm
		indices[k + 4] = nw
		indices[k + 5] = center
		k += 6
	return k


## Orthographic zoom base LOD with 6% hysteresis around ORTHO_ZOOM_L1..L3.
static func base_ortho_lod(cam_size: float, prev_base: int) -> int:
	var thresholds := PackedFloat32Array([ORTHO_ZOOM_L1, ORTHO_ZOOM_L2, ORTHO_ZOOM_L3])
	return _tiered_hysteresis(cam_size, prev_base, thresholds)


static func _tiered_hysteresis(val: float, prev: int, thresholds: PackedFloat32Array) -> int:
	var n := thresholds.size()
	if prev < 0 or prev > n:
		for i in n:
			if val < thresholds[i]:
				return i
		return n
	var lod := prev
	while lod < n and val >= thresholds[lod] * (1.0 + HYSTERESIS):
		lod += 1
	while lod > 0 and val <= thresholds[lod - 1] * (1.0 - HYSTERESIS):
		lod -= 1
	return lod


## Pure per-tile LOD and 4-bit stitch-mask selection with 6% hysteresis, hole-tile LOD 0 locking,
## wet/high-relief LOD <= 2 capping, and 1-level cardinal neighbor clamping (|lod(A)-lod(B)| <= 1).
static func select_lods(params: Dictionary) -> Dictionary:
	var tx: int = int(params["tx"])
	var ty: int = int(params["ty"])
	var n := tx * ty
	var lods := PackedByteArray()
	var masks := PackedByteArray()
	lods.resize(n)
	masks.resize(n)
	if n <= 0:
		return {"lods": lods, "masks": masks, "base": 0}
	var gw: int = int(params["w"])
	var gh: int = int(params["h"])
	var origin: Vector2 = params["origin"]
	var step: Vector2 = params["step"]
	var present: PackedByteArray = params["present"]
	var ranges: PackedVector2Array = params["ranges"]
	var wet_tiles: PackedByteArray = params["wet_tiles"]
	var hole_tiles: PackedByteArray = params["hole_tiles"]
	var prev_lods: PackedByteArray = params.get("prev_lods", PackedByteArray())
	var prev_base: int = int(params.get("prev_base", -1))
	var focus: Vector2 = params["focus"]
	var focus_y: float = float(params.get("focus_y", NAN))
	var cam_size: float = float(params["cam_size"])
	var is_ortho: bool = bool(params["is_ortho"])
	var use_3d := not is_ortho and is_finite(focus_y)

	var base := base_ortho_lod(cam_size, prev_base) if is_ortho else 0
	var r0 := maxf(cam_size * 1.15, 24.0)
	var r1 := r0 + maxf(cam_size * 0.75, 48.0)
	var r2 := r1 + maxf(cam_size * 0.75, 64.0)
	var ortho_rings := PackedFloat32Array([r0, r1, r2])
	var persp_rings := PackedFloat32Array([PERSP_DIST_L1, PERSP_DIST_L2, PERSP_DIST_L3])
	var has_prev := prev_lods.size() == n
	var partial_tiles := PackedInt32Array()

	for t in n:
		if present[t] == 0:
			continue
		var cx := t % tx
		var cz := t / tx
		var i0 := cx * TILE
		var j0 := cz * TILE
		var i1 := mini(i0 + TILE, gw - 1)
		var j1 := mini(j0 + TILE, gh - 1)
		if i1 - i0 != TILE or j1 - j0 != TILE:
			lods[t] = 0
			partial_tiles.append(t)
			continue
		var x0 := origin.x + i0 * step.x
		var z0 := origin.y + j0 * step.y
		var x1 := origin.x + i1 * step.x
		var z1 := origin.y + j1 * step.y
		var dx := maxf(maxf(x0 - focus.x, focus.x - x1), 0.0)
		var dz := maxf(maxf(z0 - focus.y, focus.y - z1), 0.0)
		var dy := (
			maxf(maxf(ranges[t].x - focus_y, focus_y - ranges[t].y), 0.0)
			if use_3d and t < ranges.size()
			else 0.0
		)
		var dist := sqrt(dx * dx + dy * dy + dz * dz)
		var prev_t := int(prev_lods[t]) if has_prev else -1
		var span_y := ranges[t].y - ranges[t].x if t < ranges.size() else 0.0
		var is_wet := t < wet_tiles.size() and wet_tiles[t] != 0
		var flat_boost := 1 if (is_ortho and base >= 1 and not is_wet and span_y <= FLAT_M) else 0
		var lod: int
		if is_ortho:
			var prev_ring := clampi(prev_t - base - flat_boost, 0, MAX_LOD) if prev_t >= 0 else -1
			var ring := _tiered_hysteresis(dist, prev_ring, ortho_rings)
			lod = mini(base + ring + flat_boost, MAX_LOD)
		else:
			lod = _tiered_hysteresis(dist, prev_t, persp_rings)
		if is_wet or span_y > RELIEF_LOD2_M:
			lod = mini(lod, 2)
		lods[t] = lod

	# Lock partial border tiles (dx != TILE or dz != TILE) and their immediate cardinal neighbors
	# to LOD 0 so partial tiles never border a coarser neighbor (masks[partial] is always 0,
	# eliminating T-junction cracks on non-multiple-of-64 maps even for 1-quad/odd-quad borders).
	for t in partial_tiles:
		lods[t] = 0
		var cx := t % tx
		var cz := t / tx
		if cz > 0:
			lods[t - tx] = 0
		if cz + 1 < ty:
			lods[t + tx] = 0
		if cx > 0:
			lods[t - 1] = 0
		if cx + 1 < tx:
			lods[t + 1] = 0

	# Lock terrain-hole tiles and their 4 cardinal neighbors to LOD 0 (stitch mask 0) so
	# triangle diagonals stay 1:1 with Jolt HeightMapShape3D and static chunks.
	if hole_tiles.size() == n:
		for t in n:
			if hole_tiles[t] == 0:
				continue
			lods[t] = 0
			var cx := t % tx
			var cz := t / tx
			if cz > 0:
				lods[t - tx] = 0
			if cz + 1 < ty:
				lods[t + tx] = 0
			if cx > 0:
				lods[t - 1] = 0
			if cx + 1 < tx:
				lods[t + 1] = 0

	# Enforce |lod(A) - lod(B)| <= 1 across cardinal neighbors (at most MAX_LOD relaxation passes).
	for _pass in MAX_LOD:
		var changed := false
		for t in n:
			if present[t] == 0:
				continue
			var cur := int(lods[t])
			if cur == 0:
				continue
			var cx := t % tx
			var cz := t / tx
			var cap := cur
			if cz > 0 and present[t - tx] != 0:
				cap = mini(cap, int(lods[t - tx]) + 1)
			if cz + 1 < ty and present[t + tx] != 0:
				cap = mini(cap, int(lods[t + tx]) + 1)
			if cx > 0 and present[t - 1] != 0:
				cap = mini(cap, int(lods[t - 1]) + 1)
			if cx + 1 < tx and present[t + 1] != 0:
				cap = mini(cap, int(lods[t + 1]) + 1)
			if cap < cur:
				lods[t] = cap
				changed = true
		if not changed:
			break

	# Compute 4-bit stitch mask: bit set when cardinal neighbor exists and is coarser.
	for t in n:
		if present[t] == 0:
			continue
		var cur := int(lods[t])
		if cur >= MAX_LOD:
			continue
		var cx := t % tx
		var cz := t / tx
		var m := 0
		if cz > 0 and present[t - tx] != 0 and int(lods[t - tx]) > cur:
			m |= STITCH_N
		if cx + 1 < tx and present[t + 1] != 0 and int(lods[t + 1]) > cur:
			m |= STITCH_E
		if cz + 1 < ty and present[t + tx] != 0 and int(lods[t + tx]) > cur:
			m |= STITCH_S
		if cx > 0 and present[t - 1] != 0 and int(lods[t - 1]) > cur:
			m |= STITCH_W
		masks[t] = m

	return {"lods": lods, "masks": masks, "base": base}
