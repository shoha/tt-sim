class_name WaterHydrology
extends RefCounted

## Deterministic Barnes (2014) Priority-Flood spring / basin hydraulic solver with pure C++17
## native acceleration (`water_hydrology_core.{h,cpp}` via WaterBodiesNative) and an exact
## GDScript fallback when the native library is absent, stale, or forced off.
##
## Given a heightfield and a spring/basin seed, computes:
##   - `saddle_y`: exact natural lowest spill saddle elevation (m)
##   - `surface_y`: final water surface elevation (<= saddle_y, respecting optional depth/area caps)
##   - `flooded_mask`: 1 byte/sample (1 = flooded, 0 = dry)
##   - `spill_path` / `spill_path_y`: downstream steepest-descent spill polyline to the map edge

const SAFE_LIMIT := 1.0e6
const DEFAULT_MIN_DEPTH_M := 0.005
const DEFAULT_MAX_SPILL_STEPS := 4096

const _ST_UNVISITED := 0
const _ST_OPEN := 1
const _ST_BASIN := 2
const _ST_PENDING := 3
const _ST_PROBE := 4


## Solves a spring/basin fill directly on `doc` starting from map-frame XZ point `seed_xz`.
static func solve_on_document(
	doc: MapDocument,
	seed_xz: Vector2,
	max_depth_m: float = 0.0,
	max_area_cells: int = 0,
	min_depth_m: float = DEFAULT_MIN_DEPTH_M
) -> Dictionary:
	if doc == null or doc.heights.size() != doc.sample_count():
		return _empty_result()
	var sx := doc.samples_x()
	var sz := doc.samples_z()
	if sx < 2 or sz < 2:
		return _empty_result()
	var sample_f := doc.world_to_sample(seed_xz)
	var seed := Vector2i(
		clampi(roundi(sample_f.x), 0, sx - 1), clampi(roundi(sample_f.y), 0, sz - 1)
	)
	return solve_spring_basin(
		{
			"heights": doc.heights,
			"size": Vector2i(sx, sz),
			"origin": doc.sample_to_world(Vector2.ZERO),
			"step": doc.sample_step(),
			"seed": seed,
			"max_depth_m": max_depth_m,
			"max_area_cells": max_area_cells,
			"min_depth_m": min_depth_m,
		}
	)


## Solves deterministic spring/basin Priority-Flood using TTWaterBodiesNative when active,
## falling back to bit-exact GDScript when native is absent, stale, or forced off.
static func solve_spring_basin(args: Dictionary) -> Dictionary:
	if WaterBodiesNative.hydrology_active():
		var native := WaterBodiesNative.solve_spring_basin(args)
		if not native.is_empty():
			return native
	return solve_spring_basin_gdscript(args)


## Reference GDScript implementation matching native/src/water_hydrology_core.cpp exactly.
static func solve_spring_basin_gdscript(args: Dictionary) -> Dictionary:
	var out := _empty_result()
	var size: Vector2i = args.get("size", Vector2i.ZERO)
	var nx := size.x
	var nz := size.y
	var heights: PackedFloat32Array = args.get("heights", PackedFloat32Array())
	var total := nx * nz
	if nx < 2 or nz < 2 or total <= 0 or heights.size() < total:
		return out
	var seed: Vector2i = args.get("seed", Vector2i(-1, -1))
	if seed.x < 0 or seed.x >= nx or seed.y < 0 or seed.y >= nz:
		return out
	var origin: Vector2 = args.get("origin", Vector2.ZERO)
	var step: Vector2 = args.get("step", Vector2(0.25, 0.25))
	if (
		not _finite(origin.x)
		or not _finite(origin.y)
		or not _finite(step.x)
		or not _finite(step.y)
		or step.x <= 0.0
		or step.y <= 0.0
	):
		return out

	var raw_max_depth := float(args.get("max_depth_m", 0.0))
	var max_depth_m := (
		minf(raw_max_depth, SAFE_LIMIT) if _finite(raw_max_depth) and raw_max_depth > 0.0 else 0.0
	)
	var raw_min_depth := float(args.get("min_depth_m", DEFAULT_MIN_DEPTH_M))
	var min_depth_m := (
		minf(raw_min_depth, SAFE_LIMIT)
		if _finite(raw_min_depth) and raw_min_depth >= 0.0
		else DEFAULT_MIN_DEPTH_M
	)
	var raw_area := int(args.get("max_area_cells", 0))
	var has_area_cap := raw_area > 0
	var max_area_cells := mini(raw_area, total) if has_area_cap else total
	var raw_steps := int(args.get("max_spill_steps", DEFAULT_MAX_SPILL_STEPS))
	var max_spill_steps := mini(raw_steps, total) if raw_steps > 0 else DEFAULT_MAX_SPILL_STEPS

	var seed_idx := seed.y * nx + seed.x
	var seed_y := _sanitize(heights[seed_idx])
	var has_depth_cap := max_depth_m > 0.0
	var depth_cap_y := seed_y + max_depth_m if has_depth_cap else INF

	out["valid"] = true
	out["seed_ground_y"] = seed_y
	out["saddle_y"] = seed_y
	out["surface_y"] = seed_y
	var flooded_mask := PackedByteArray()
	flooded_mask.resize(total)

	var state := PackedByteArray()
	state.resize(total)
	var heap_e := PackedFloat32Array()
	var heap_i := PackedInt32Array()
	var committed := PackedInt32Array()
	var pending := PackedInt32Array()
	var level_q := PackedInt32Array()

	state[seed_idx] = _ST_OPEN
	_heap_push(heap_e, heap_i, seed_y, seed_idx)

	var escaped := false
	var capped_depth := false
	var capped_area := false
	var cur_w := seed_y
	var saddle_idx := seed_idx

	while not heap_i.is_empty():
		var next_w := heap_e[0]
		if has_depth_cap and next_w >= depth_cap_y:
			cur_w = depth_cap_y
			capped_depth = true
			break
		cur_w = next_w
		pending.clear()
		level_q.clear()
		var lq_head := 0

		while not heap_i.is_empty() and heap_e[0] == cur_w:
			var u := _heap_pop(heap_e, heap_i)
			state[u] = _ST_PENDING
			level_q.append(u)
			pending.append(u)

		while lq_head < level_q.size() and not escaped:
			var u := level_q[lq_head]
			lq_head += 1
			@warning_ignore("integer_division")
			var uz := u / nx
			var ux := u - uz * nx
			if _is_boundary(ux, uz, nx, nz):
				escaped = true
				saddle_idx = u
				break
			for v: int in [u - 1, u + 1, u - nx, u + nx]:
				if state[v] != _ST_UNVISITED:
					continue
				var hv := _sanitize(heights[v])
				if hv > cur_w:
					state[v] = _ST_OPEN
					_heap_push(heap_e, heap_i, hv, v)
				elif hv == cur_w:
					state[v] = _ST_PENDING
					level_q.append(v)
					pending.append(v)
				else:
					if _greedy_escape_probe(heights, nx, nz, v):
						escaped = true
						saddle_idx = u
						break
					var sub := _explore_sub_basin(heights, state, nx, nz, v, cur_w)
					if bool(sub["escaped"]):
						for s: int in sub["cells"]:
							state[s] = _ST_UNVISITED
						escaped = true
						saddle_idx = u
						break
					for s: int in sub["cells"]:
						state[s] = _ST_PENDING
						pending.append(s)
					for nb: int in sub["rim"]:
						if state[nb] != _ST_UNVISITED:
							continue
						var nh := _sanitize(heights[nb])
						if nh == cur_w:
							state[nb] = _ST_PENDING
							level_q.append(nb)
							pending.append(nb)
						else:
							state[nb] = _ST_OPEN
							_heap_push(heap_e, heap_i, nh, nb)

		if escaped:
			break

		if has_area_cap and committed.size() + pending.size() >= max_area_cells:
			var sorted := Array(pending)
			sorted.sort_custom(
				func(a: int, b: int) -> bool:
					var ha := _sanitize(heights[a])
					var hb := _sanitize(heights[b])
					return ha < hb or (ha == hb and a < b)
			)
			var remaining := max_area_cells - committed.size()
			for k in mini(remaining, sorted.size()):
				var idx := int(sorted[k])
				state[idx] = _ST_BASIN
				committed.append(idx)
			var next_elev := (
				_sanitize(heights[int(sorted[remaining])])
				if remaining < sorted.size()
				else (heap_e[0] if not heap_e.is_empty() else cur_w)
			)
			var max_h := seed_y
			for idx in committed:
				max_h = maxf(max_h, _sanitize(heights[idx]))
			if next_elev > max_h:
				cur_w = minf(depth_cap_y, next_elev) if has_depth_cap else next_elev
			else:
				var bumped := max_h + maxf(min_depth_m, 0.01)
				cur_w = minf(depth_cap_y, bumped) if has_depth_cap else bumped
			capped_area = true
			break

		for idx in pending:
			state[idx] = _ST_BASIN
			committed.append(idx)

	out["saddle_y"] = cur_w
	out["surface_y"] = cur_w
	var spills_over := escaped and not capped_depth and not capped_area
	out["spills_over"] = spills_over
	if escaped and saddle_idx >= 0:
		@warning_ignore("integer_division")
		var sz_cell := saddle_idx / nx
		out["saddle_cell"] = Vector2i(saddle_idx - sz_cell * nx, sz_cell)

	var x0 := nx
	var z0 := nz
	var x1 := -1
	var z1 := -1
	var flooded := 0
	for idx in committed:
		var hi := _sanitize(heights[idx])
		if cur_w - hi >= min_depth_m:
			flooded_mask[idx] = 1
			flooded += 1
			@warning_ignore("integer_division")
			var cz := idx / nx
			var cx := idx - cz * nx
			x0 = mini(x0, cx)
			z0 = mini(z0, cz)
			x1 = maxi(x1, cx)
			z1 = maxi(z1, cz)

	out["flooded_count"] = flooded
	out["has_basin"] = flooded > 0
	if flooded > 0:
		out["bounds"] = Rect2i(x0, z0, x1 - x0 + 1, z1 - z0 + 1)
	out["flooded_mask"] = flooded_mask

	if spills_over and saddle_idx >= 0:
		var traced := _trace_spill_path(
			heights, state, nx, nz, origin, step, saddle_idx, cur_w, max_spill_steps
		)
		out["spill_path"] = traced["path"]
		out["spill_path_y"] = traced["y"]
	return out


static func _explore_sub_basin(
	heights: PackedFloat32Array, state: PackedByteArray, nx: int, nz: int, start: int, cur_w: float
) -> Dictionary:
	var cells := PackedInt32Array([start])
	var rim := PackedInt32Array()
	state[start] = _ST_PROBE
	var qh := 0
	while qh < cells.size():
		var s := cells[qh]
		qh += 1
		@warning_ignore("integer_division")
		var sz := s / nx
		var sx := s - sz * nx
		if _is_boundary(sx, sz, nx, nz):
			return {"escaped": true, "cells": cells, "rim": rim}
		for nb: int in [s - 1, s + 1, s - nx, s + nx]:
			if state[nb] != _ST_UNVISITED:
				continue
			if _sanitize(heights[nb]) < cur_w:
				state[nb] = _ST_PROBE
				cells.append(nb)
			else:
				rim.append(nb)
	return {"escaped": false, "cells": cells, "rim": rim}


static func _greedy_escape_probe(heights: PackedFloat32Array, nx: int, nz: int, start: int) -> bool:
	var cur := start
	var cur_h := _sanitize(heights[cur])
	while true:
		@warning_ignore("integer_division")
		var cz := cur / nx
		var cx := cur - cz * nx
		if _is_boundary(cx, cz, nx, nz):
			return true
		var best := -1
		var best_h := cur_h
		for nb: int in [cur - 1, cur + 1, cur - nx, cur + nx]:
			var nh := _sanitize(heights[nb])
			if nh < best_h or (nh == best_h and best >= 0 and nb < best):
				best = nb
				best_h = nh
		if best < 0:
			return false
		cur = best
		cur_h = best_h
	return false


static func _trace_spill_path(
	heights: PackedFloat32Array,
	state: PackedByteArray,
	nx: int,
	nz: int,
	origin: Vector2,
	step: Vector2,
	start_idx: int,
	limit_y: float,
	max_steps: int
) -> Dictionary:
	var out_path := PackedVector2Array()
	var out_y := PackedFloat32Array()
	var total := nx * nz
	var in_path := PackedByteArray()
	in_path.resize(total)
	var bfs_stamp := PackedInt32Array()
	var bfs_parent := PackedInt32Array()
	var cur_stamp := 0

	var diag_step := sqrt(step.x * step.x + step.y * step.y)
	var dx8 := [-1, 1, 0, 0, -1, 1, -1, 1]
	var dz8 := [0, 0, -1, 1, -1, -1, 1, 1]
	var dx4 := [-1, 1, 0, 0]
	var dz4 := [0, 0, -1, 1]

	var cur := start_idx
	while out_y.size() < max_steps:
		if in_path[cur] != 0:
			break
		in_path[cur] = 1
		@warning_ignore("integer_division")
		var cz := cur / nx
		var cx := cur - cz * nx
		var cur_h := _sanitize(heights[cur])
		out_path.append(Vector2(origin.x + float(cx) * step.x, origin.y + float(cz) * step.y))
		out_y.append(cur_h)
		if _is_boundary(cx, cz, nx, nz):
			break

		var best_nb := -1
		var best_slope := -1.0
		var best_h := INF
		for d in 8:
			var nx_i := cx + int(dx8[d])
			var nz_i := cz + int(dz8[d])
			if nx_i < 0 or nx_i >= nx or nz_i < 0 or nz_i >= nz:
				continue
			var nb := nz_i * nx + nx_i
			if in_path[nb] != 0 or state[nb] == _ST_BASIN:
				continue
			var nh := _sanitize(heights[nb])
			if nh >= cur_h:
				continue
			var dist := step.x if d < 2 else (step.y if d < 4 else diag_step)
			var slope := (cur_h - nh) / dist
			var better := best_nb < 0 or slope > best_slope
			if not better and slope == best_slope:
				better = nh < best_h or (nh == best_h and nb < best_nb)
			if better:
				best_nb = nb
				best_slope = slope
				best_h = nh

		if best_nb >= 0:
			cur = best_nb
			continue

		if bfs_stamp.is_empty():
			bfs_stamp.resize(total)
			bfs_parent.resize(total)
			bfs_parent.fill(-1)
		cur_stamp += 1
		var queue := PackedInt32Array([cur])
		bfs_stamp[cur] = cur_stamp
		bfs_parent[cur] = -1
		var target := -1
		var qh := 0
		while qh < queue.size():
			var u := queue[qh]
			qh += 1
			@warning_ignore("integer_division")
			var uz := u / nx
			var ux := u - uz * nx
			if u != cur and (_sanitize(heights[u]) < cur_h or _is_boundary(ux, uz, nx, nz)):
				target = u
				break
			for d in 4:
				var vx := ux + int(dx4[d])
				var vz := uz + int(dz4[d])
				if vx < 0 or vx >= nx or vz < 0 or vz >= nz:
					continue
				var v := vz * nx + vx
				if bfs_stamp[v] == cur_stamp or in_path[v] != 0 or state[v] == _ST_BASIN:
					continue
				if _sanitize(heights[v]) > limit_y:
					continue
				bfs_stamp[v] = cur_stamp
				bfs_parent[v] = u
				queue.append(v)
		if target < 0:
			break
		var leg := PackedInt32Array()
		var node := target
		while node != cur and node >= 0:
			leg.append(node)
			node = bfs_parent[node]
		leg.reverse()
		for k in leg.size() - 1:
			if out_y.size() >= max_steps:
				break
			var sc := leg[k]
			in_path[sc] = 1
			@warning_ignore("integer_division")
			var sz_i := sc / nx
			var sx_i := sc - sz_i * nx
			out_path.append(
				Vector2(origin.x + float(sx_i) * step.x, origin.y + float(sz_i) * step.y)
			)
			out_y.append(_sanitize(heights[sc]))
		cur = target

	return {"path": out_path, "y": out_y}


static func _heap_push(
	heap_e: PackedFloat32Array, heap_i: PackedInt32Array, elev: float, idx: int
) -> void:
	var i := heap_i.size()
	heap_e.append(elev)
	heap_i.append(idx)
	while i > 0:
		var p := (i - 1) >> 2
		if not (elev < heap_e[p] or (elev == heap_e[p] and idx < heap_i[p])):
			break
		heap_e[i] = heap_e[p]
		heap_i[i] = heap_i[p]
		i = p
	heap_e[i] = elev
	heap_i[i] = idx


static func _heap_pop(heap_e: PackedFloat32Array, heap_i: PackedInt32Array) -> int:
	var out := heap_i[0]
	var last_e := heap_e[heap_e.size() - 1]
	var last_i := heap_i[heap_i.size() - 1]
	heap_e.resize(heap_e.size() - 1)
	heap_i.resize(heap_i.size() - 1)
	var n := heap_i.size()
	if n > 0:
		var i := 0
		while true:
			var c0 := (i << 2) + 1
			if c0 >= n:
				break
			var smallest := c0
			var c_end := mini(c0 + 4, n)
			for c in range(c0 + 1, c_end):
				if (
					heap_e[c] < heap_e[smallest]
					or (heap_e[c] == heap_e[smallest] and heap_i[c] < heap_i[smallest])
				):
					smallest = c
			if not (
				heap_e[smallest] < last_e
				or (heap_e[smallest] == last_e and heap_i[smallest] < last_i)
			):
				break
			heap_e[i] = heap_e[smallest]
			heap_i[i] = heap_i[smallest]
			i = smallest
		heap_e[i] = last_e
		heap_i[i] = last_i
	return out


static func _is_boundary(x: int, z: int, nx: int, nz: int) -> bool:
	return x == 0 or x == nx - 1 or z == 0 or z == nz - 1


static func _sanitize(v: float) -> float:
	if is_nan(v):
		return SAFE_LIMIT
	if v > SAFE_LIMIT:
		return SAFE_LIMIT
	if v < -SAFE_LIMIT:
		return -SAFE_LIMIT
	return 0.0 if v == 0.0 else v


static func _finite(v: float) -> bool:
	return not is_nan(v) and not is_inf(v)


static func _empty_result() -> Dictionary:
	return {
		"valid": false,
		"has_basin": false,
		"spills_over": false,
		"seed_ground_y": 0.0,
		"saddle_y": 0.0,
		"surface_y": 0.0,
		"saddle_cell": Vector2i(-1, -1),
		"flooded_count": 0,
		"bounds": Rect2i(),
		"flooded_mask": PackedByteArray(),
		"spill_path": PackedVector2Array(),
		"spill_path_y": PackedFloat32Array(),
	}
