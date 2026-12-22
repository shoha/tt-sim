class_name ScatterMass
extends RefCounted

## Grass gathered into masses (contract: docs/ASSET_PIPELINE.md section 9, "Species clump, mass
## fields"). A clumped species whose clump sets `mass` 1 (ScatterPlan.MASS_FIELDS) keeps the
## union of its clumps (never the additive sum), its clumps may be ellipses turned per parent,
## its tufts grow toward each clump's core into one mound, and each placed row remembers its
## clump parent, the mass anchor, where the grass shader reads the zone color so every tuft of
## one mass takes one hue. Fewer, larger swathes are dropped whole by the zones the ground draws
## (GroundZones, through the entry's zone record: zone_keep, zone_family, zone_core, zone_share,
## zone_fill) and kept off the biome's bare openings (`bare`) and back from where the ground
## thins (`shoulder_m`).
##
## Anchors. The rows (MapDocument.ROW_STRIDE) have no slot for the anchor, so the anchors travel
## beside them as a table keyed by the row's saved (x, z) position, its value the offset from the
## row to its parent: ScatterGenerator.generate_species_cells fills a caller's table (collect),
## ScatterRegen.run returns it as "anchors", and AuthoredScatter keeps one table on the main
## thread and hands it to ScatterGlbUtils.build_multimesh, which writes each offset into the
## instance's custom data as Color(0, dx, dz, 1) (.x stays 0: wind_foliage_burn reads it on
## burning trees; .w 1 marks an anchored instance). A level saves the table as its optional
## anchors entry (anchors_entry, MapDocument.mass_anchors) and a load rebuilds it (table_of).
##
## Every function here is pure or writes only a caller-owned table, and reads the zone record
## from the plan entry, so the worker threads share nothing mutable.

## Past this many anchors a holder's table starts over (a long session of regenerated maps).
const MAX_ANCHORS := 2000000
## Sentinel key identifying the compact per-(cell, asset) PackedFloat32Array anchor store.
const COMPACT_KEY := &"_scatter_mass_compact"
## Sentinel for IEEE-754 float32 -0.0 in signed 32-bit int form (canonicalized to +0.0).
const _NEG_ZERO_I32 := -2147483648
## The hash salt of a mass parent's zone keep (zone_kept).
const SALT_ZONE := 0x4C957F2D
## Each zone its own family (clump zone_family when absent).
const FAMILY_SELF := [0, 1, 2, 3]
## The shoulder's four probe directions and its ease (shoulder_keep).
const SHOULDER_DIRS := [Vector2.RIGHT, Vector2.LEFT, Vector2.DOWN, Vector2.UP]
const SHOULDER_LO := 0.5
const SHOULDER_HI := 0.9
## The rings (shares of the swathe's reach) and spokes a parent's fill is sampled on, and the
## rings under FILL_CORE_RING that drop their parent when in a bare opening (filled).
const FILL_RINGS := [0.0, 0.45, 0.85]
const FILL_SPOKES := 8
const FILL_CORE_RING := 0.5
## Slack (meters) over a rule's reach a loaded anchor offset may have (float32 rounding).
const ANCHOR_SLACK_M := 0.01


## Creates an empty compact anchor store backed by parallel PackedFloat32Array (dx, dz) arrays
## and sorted PackedInt64Array (x, z) bit keys per (cell, asset) (~16 B/anchor vs ~100 B/anchor
## for a flat Vector2-keyed GDScript Dictionary).
static func new_compact() -> Dictionary:
	return {COMPACT_KEY: true, "cells": {}, "count": 0}


## True when `table` uses the compact per-(cell, asset) packed array layout.
static func is_compact(table: Dictionary) -> bool:
	return table.has(COMPACT_KEY)


## Total number of anchors stored in `table` (compact or legacy flat Dictionary).
static func anchor_count(table: Dictionary) -> int:
	if table.is_empty():
		return 0
	if table.has(COMPACT_KEY):
		return int(table.get("count", 0))
	return table.size()


## Packed payload bytes held by a compact table's keys + dx + dz arrays (tests/benchmarks).
static func memory_bytes(table: Dictionary) -> int:
	if not table.has(COMPACT_KEY):
		return 0
	var total := 0
	var cells: Dictionary = table["cells"]
	for cell_dict: Dictionary in cells.values():
		for bucket: Dictionary in cell_dict.values():
			total += (bucket["keys"] as PackedInt64Array).size() * 8
			total += (bucket["dx"] as PackedFloat32Array).size() * 4
			total += (bucket["dz"] as PackedFloat32Array).size() * 4
	return total


## Packs canonical float32 (x, z) bits into a lossless signed 64-bit lookup key (-0.0 == +0.0).
static func pack_key(x: float, z: float) -> int:
	var buf := PackedByteArray()
	buf.resize(8)
	buf.encode_float(0, 0.0 if x == 0.0 else x)
	buf.encode_float(4, 0.0 if z == 0.0 else z)
	var bx := buf.decode_s32(0)
	var bz := buf.decode_s32(4)
	return (bx << 32) | (bz & 0xFFFFFFFF)


## Converts any anchor table (compact or flat) into a flat {Vector2: Vector2} Dictionary (tests).
static func to_flat_dict(table: Dictionary) -> Dictionary:
	if not table.has(COMPACT_KEY):
		return table.duplicate()
	var out := {}
	var cells: Dictionary = table["cells"]
	for cell_dict: Dictionary in cells.values():
		for bucket: Dictionary in cell_dict.values():
			_append_bucket_to_flat(bucket, out)
	return out


## Extracts a tiny transient {Vector2: Vector2} Dictionary covering ONLY `cell_list` and
## `asset_id` (plus "" fallback) for native chunk building; returns {} in O(1) when unanchored.
static func flat_for_cells(
	table: Dictionary, cell_list: Array[Vector2i], asset_id: String = ""
) -> Dictionary:
	if table.is_empty():
		return {}
	if not table.has(COMPACT_KEY):
		return table
	if int(table.get("count", 0)) == 0:
		return {}
	var cells: Dictionary = table["cells"]
	var out := {}
	for cell: Vector2i in cell_list:
		var per_asset: Variant = cells.get(cell)
		if per_asset == null:
			continue
		var cell_dict: Dictionary = per_asset
		if asset_id != "":
			if cell_dict.has(asset_id):
				_append_bucket_to_flat(cell_dict[asset_id], out)
			if cell_dict.has(""):
				_append_bucket_to_flat(cell_dict[""], out)
		else:
			for bucket: Dictionary in cell_dict.values():
				_append_bucket_to_flat(bucket, out)
	return out


## The offset from a placed mass row at `origin` (the rows' frame) to its clump parent in
## `table` (compact or legacy flat), or null.
static func anchor_in(table: Dictionary, origin: Vector3, asset_id: String = "") -> Variant:
	if table.is_empty():
		return null
	if not table.has(COMPACT_KEY):
		return table.get(Vector2(origin.x, origin.z))
	if int(table.get("count", 0)) == 0:
		return null
	var cell := ScatterChunker.cell_for(origin, ScatterChunker.CHUNK_SIZE_WORLD_UNITS)
	var per_asset: Variant = (table["cells"] as Dictionary).get(cell)
	if per_asset == null:
		return null
	var cell_dict: Dictionary = per_asset
	var key := pack_key(origin.x, origin.z)
	if asset_id != "":
		if cell_dict.has(asset_id):
			var hit: Variant = _bucket_lookup(cell_dict[asset_id], key)
			if hit != null:
				return hit
		if cell_dict.has(""):
			return _bucket_lookup(cell_dict[""], key)
		return null
	for bucket: Dictionary in cell_dict.values():
		var hit: Variant = _bucket_lookup(bucket, key)
		if hit != null:
			return hit
	return null


## The instance custom data of `transforms` under `table` (ScatterGlbUtils.build_multimesh):
## Color(0, dx, dz, 1) for an anchored instance, null for one without an anchor, or [] when none
## is anchored (the MultiMesh then has no custom data).
static func custom_data(
	table: Dictionary, transforms: Array[Transform3D], asset_id: String = ""
) -> Array:
	if table.is_empty() or (table.has(COMPACT_KEY) and int(table.get("count", 0)) == 0):
		return []
	var out := []
	out.resize(transforms.size())
	var any := false
	for i in transforms.size():
		var offset: Variant = anchor_in(table, transforms[i].origin, asset_id)
		if offset != null:
			out[i] = Color(0.0, offset.x, offset.y, 1.0)
			any = true
	return out if any else []


## Adds each placed row's offset to its parent to `out` (caller-owned, never shared between
## threads): `anchors` holds one parent (x, z) per row of `placed`, keyed by the row's saved
## position (MapDocumentIO.snap_rows, idempotent), the offset snapped as the level saves it
## (MapAnchorsIO.snap), so a reopened level's offsets equal the session's. Writes compact parallel
## PackedFloat32Array buckets when `out` is compact (new_compact()), else legacy Vector2 entries.
@warning_ignore("integer_division")
static func collect(
	placed: PackedFloat32Array,
	anchors: PackedFloat32Array,
	out: Dictionary,
	asset_id: String = ""
) -> void:
	var rows := placed.duplicate()
	MapDocumentIO.snap_rows(rows)
	var stride := MapDocument.ROW_STRIDE
	var count := anchors.size() / 2
	if count <= 0:
		return
	if out.has(COMPACT_KEY):
		var bits := rows.to_byte_array().to_int32_array()
		var staged_keys: Dictionary = {}
		var staged_dx: Dictionary = {}
		var staged_dz: Dictionary = {}
		var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
		for r in count:
			var base := r * stride
			var x := rows[base]
			var z := rows[base + 2]
			var cell := Vector2i(floori(x / size), floori(z / size))
			var bx := bits[base]
			var bz := bits[base + 2]
			if bx == _NEG_ZERO_I32:
				bx = 0
			if bz == _NEG_ZERO_I32:
				bz = 0
			var k := (bx << 32) | (bz & 0xFFFFFFFF)
			var dx := MapAnchorsIO.snap(anchors[r * 2] - x)
			var dz := MapAnchorsIO.snap(anchors[r * 2 + 1] - z)
			if not staged_keys.has(cell):
				staged_keys[cell] = []
				staged_dx[cell] = []
				staged_dz[cell] = []
			(staged_keys[cell] as Array).append(k)
			(staged_dx[cell] as Array).append(dx)
			(staged_dz[cell] as Array).append(dz)
		for cell: Vector2i in staged_keys:
			_insert_compact_bucket(
				out,
				cell,
				asset_id,
				PackedInt64Array(staged_keys[cell]),
				PackedFloat32Array(staged_dx[cell]),
				PackedFloat32Array(staged_dz[cell])
			)
		return
	for r in count:
		var x := rows[r * stride]
		var z := rows[r * stride + 2]
		out[Vector2(x, z)] = Vector2(
			MapAnchorsIO.snap(anchors[r * 2] - x), MapAnchorsIO.snap(anchors[r * 2 + 1] - z)
		)


## Merges a job's `fresh` anchors into a holder's `table`, starting over past MAX_ANCHORS.
## Accepts compact or legacy flat `fresh` into either compact or legacy flat `table`.
static func merge_into(table: Dictionary, fresh: Dictionary, asset_id: String = "") -> void:
	var fresh_count := anchor_count(fresh)
	if fresh_count == 0:
		return
	if table.has(COMPACT_KEY):
		if int(table.get("count", 0)) + fresh_count > MAX_ANCHORS:
			(table["cells"] as Dictionary).clear()
			table["count"] = 0
		if fresh.has(COMPACT_KEY):
			var src_cells: Dictionary = fresh["cells"]
			for cell: Vector2i in src_cells:
				var per_asset: Dictionary = src_cells[cell]
				for aid: String in per_asset:
					var b: Dictionary = per_asset[aid]
					_insert_compact_bucket(table, cell, aid, b["keys"], b["dx"], b["dz"])
		else:
			_ingest_flat_into_compact(table, fresh, asset_id)
		return
	if table.size() + fresh_count > MAX_ANCHORS:
		table.clear()
	if fresh.has(COMPACT_KEY):
		table.merge(to_flat_dict(fresh), true)
	else:
		table.merge(fresh, true)


## Merges a ScatterRegen job's `fresh` anchors into compact `table`, associating each anchor with
## its exact (cell, asset_id) bucket from `rows_by_cell` ({cell -> {asset_id -> rows}}).
@warning_ignore("integer_division")
static func merge_for_cells(
	table: Dictionary, fresh: Dictionary, rows_by_cell: Dictionary
) -> void:
	var fresh_count := anchor_count(fresh)
	if fresh_count == 0:
		return
	if not table.has(COMPACT_KEY):
		merge_into(table, fresh)
		return
	if int(table.get("count", 0)) + fresh_count > MAX_ANCHORS:
		(table["cells"] as Dictionary).clear()
		table["count"] = 0
	if fresh.has(COMPACT_KEY):
		merge_into(table, fresh)
		return
	var matched := {}
	var stride := MapDocument.ROW_STRIDE
	for cell: Vector2i in rows_by_cell:
		var per_asset: Dictionary = rows_by_cell[cell]
		for asset_id: String in per_asset:
			var rows: PackedFloat32Array = per_asset[asset_id]
			var n := rows.size() / stride
			if n <= 0:
				continue
			var ks := PackedInt64Array()
			var dxs := PackedFloat32Array()
			var dzs := PackedFloat32Array()
			var bits := PackedInt32Array()
			for r in n:
				var x := rows[r * stride]
				var z := rows[r * stride + 2]
				var vkey := Vector2(x, z)
				var off: Variant = fresh.get(vkey)
				if off == null:
					continue
				if bits.is_empty():
					bits = rows.to_byte_array().to_int32_array()
				var bx := bits[r * stride]
				var bz := bits[r * stride + 2]
				if bx == _NEG_ZERO_I32:
					bx = 0
				if bz == _NEG_ZERO_I32:
					bz = 0
				ks.append((bx << 32) | (bz & 0xFFFFFFFF))
				dxs.append((off as Vector2).x)
				dzs.append((off as Vector2).y)
				matched[vkey] = true
			if not ks.is_empty():
				_insert_compact_bucket(table, cell, asset_id, ks, dxs, dzs)
	if matched.size() < fresh.size():
		var rest := {}
		for vkey: Vector2 in fresh:
			if not matched.has(vkey):
				rest[vkey] = fresh[vkey]
		_ingest_flat_into_compact(table, rest, "")


## A level's anchors entry for `rows_by_asset` (MapDocument.scatter's form) under `table`: per
## asset id with any anchored row, (dx, dz) per row in row order. A row of such an asset without
## an anchor (a row no mass placed) gets (0, 0), its own anchor. Pure.
@warning_ignore("integer_division")
static func anchors_entry(
	table: Dictionary, rows_by_asset: Dictionary
) -> Dictionary[String, PackedFloat32Array]:
	var out: Dictionary[String, PackedFloat32Array] = {}
	if anchor_count(table) == 0:
		return out
	var stride := MapDocument.ROW_STRIDE
	var compact := table.has(COMPACT_KEY)
	var cells: Dictionary = table["cells"] if compact else {}
	var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	for asset_id: String in rows_by_asset:
		var rows: PackedFloat32Array = rows_by_asset[asset_id]
		var n := rows.size() / stride
		var offsets := PackedFloat32Array()
		offsets.resize(n * 2)
		var any := false
		if compact:
			var bits := rows.to_byte_array().to_int32_array()
			for r in n:
				var base := r * stride
				var cell := Vector2i(floori(rows[base] / size), floori(rows[base + 2] / size))
				var per_asset: Variant = cells.get(cell)
				if per_asset == null:
					continue
				var cell_dict: Dictionary = per_asset
				var bx := bits[base]
				var bz := bits[base + 2]
				if bx == _NEG_ZERO_I32:
					bx = 0
				if bz == _NEG_ZERO_I32:
					bz = 0
				var key := (bx << 32) | (bz & 0xFFFFFFFF)
				var off: Variant = null
				if cell_dict.has(asset_id):
					off = _bucket_lookup(cell_dict[asset_id], key)
				if off == null and cell_dict.has(""):
					off = _bucket_lookup(cell_dict[""], key)
				if off != null:
					offsets[r * 2] = (off as Vector2).x
					offsets[r * 2 + 1] = (off as Vector2).y
					any = true
		else:
			for r in n:
				var offset: Variant = table.get(Vector2(rows[r * stride], rows[r * stride + 2]))
				if offset != null:
					offsets[r * 2] = offset.x
					offsets[r * 2 + 1] = offset.y
					any = true
		if any:
			out[asset_id] = offsets
	return out


## The compact anchor table of a level's anchors `entry` over its `rows_by_asset`: an asset's
## offsets are dropped with a warning when their count is not two per row, when the asset belongs
## to no mass rule (`reach_table`, reach_by_asset()'s form) or when one lies beyond its rule's
## reach. Returns {} when no anchors survive, else a compact per-(cell, asset) packed store.
@warning_ignore("integer_division")
static func table_of(
	entry: Dictionary,
	rows_by_asset: Dictionary,
	reach_table: Dictionary,
	warnings: Array[String]
) -> Dictionary:
	var table := new_compact()
	var stride := MapDocument.ROW_STRIDE
	var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	for asset_id: String in entry:
		var offsets: PackedFloat32Array = entry[asset_id]
		var rows: PackedFloat32Array = rows_by_asset.get(asset_id, PackedFloat32Array())
		var reach := float(reach_table.get(asset_id, 0.0))
		var problem := ""
		if offsets.size() != rows.size() / stride * 2:
			problem = "%d offsets for %d rows" % [offsets.size() / 2, rows.size() / stride]
		elif reach <= 0.0:
			problem = "not a grass-mass asset"
		elif _farthest(offsets) > reach + ANCHOR_SLACK_M:
			problem = "an offset beyond the reach of %.2f m" % reach
		if problem != "":
			warnings.append("mass anchors of '%s' dropped: %s" % [asset_id, problem])
			continue
		var n := rows.size() / stride
		if n <= 0:
			continue
		var bits := rows.to_byte_array().to_int32_array()
		var staged_keys: Dictionary = {}
		var staged_dx: Dictionary = {}
		var staged_dz: Dictionary = {}
		for r in n:
			var base := r * stride
			var cell := Vector2i(floori(rows[base] / size), floori(rows[base + 2] / size))
			var bx := bits[base]
			var bz := bits[base + 2]
			if bx == _NEG_ZERO_I32:
				bx = 0
			if bz == _NEG_ZERO_I32:
				bz = 0
			var k := (bx << 32) | (bz & 0xFFFFFFFF)
			if not staged_keys.has(cell):
				staged_keys[cell] = []
				staged_dx[cell] = []
				staged_dz[cell] = []
			(staged_keys[cell] as Array).append(k)
			(staged_dx[cell] as Array).append(offsets[r * 2])
			(staged_dz[cell] as Array).append(offsets[r * 2 + 1])
		for cell: Vector2i in staged_keys:
			_insert_compact_bucket(
				table,
				cell,
				asset_id,
				PackedInt64Array(staged_keys[cell]),
				PackedFloat32Array(staged_dx[cell]),
				PackedFloat32Array(staged_dz[cell])
			)
	return {} if int(table["count"]) == 0 else table


static func _bucket_lookup(bucket: Dictionary, key: int) -> Variant:
	var keys: PackedInt64Array = bucket["keys"]
	if keys.is_empty():
		return null
	var idx := keys.bsearch(key)
	if idx < keys.size() and keys[idx] == key:
		var dx: PackedFloat32Array = bucket["dx"]
		var dz: PackedFloat32Array = bucket["dz"]
		return Vector2(dx[idx], dz[idx])
	return null


static func _append_bucket_to_flat(bucket: Dictionary, out: Dictionary) -> void:
	var keys: PackedInt64Array = bucket["keys"]
	var n := keys.size()
	if n <= 0:
		return
	var dx: PackedFloat32Array = bucket["dx"]
	var dz: PackedFloat32Array = bucket["dz"]
	var i32 := PackedInt32Array()
	i32.resize(n * 2)
	for i in n:
		var k := keys[i]
		i32[i * 2] = k >> 32
		i32[i * 2 + 1] = k & 0xFFFFFFFF
	var xz := i32.to_byte_array().to_float32_array()
	for i in n:
		out[Vector2(xz[i * 2], xz[i * 2 + 1])] = Vector2(dx[i], dz[i])


static func _ingest_flat_into_compact(
	table: Dictionary, flat: Dictionary, asset_id: String
) -> void:
	var size := ScatterChunker.CHUNK_SIZE_WORLD_UNITS
	var staged_keys: Dictionary = {}
	var staged_dx: Dictionary = {}
	var staged_dz: Dictionary = {}
	for vkey: Vector2 in flat:
		var off: Vector2 = flat[vkey]
		var cell := Vector2i(floori(vkey.x / size), floori(vkey.y / size))
		var k := pack_key(vkey.x, vkey.y)
		if not staged_keys.has(cell):
			staged_keys[cell] = []
			staged_dx[cell] = []
			staged_dz[cell] = []
		(staged_keys[cell] as Array).append(k)
		(staged_dx[cell] as Array).append(off.x)
		(staged_dz[cell] as Array).append(off.y)
	for cell: Vector2i in staged_keys:
		_insert_compact_bucket(
			table,
			cell,
			asset_id,
			PackedInt64Array(staged_keys[cell]),
			PackedFloat32Array(staged_dx[cell]),
			PackedFloat32Array(staged_dz[cell])
		)


static func _insert_compact_bucket(
	table: Dictionary,
	cell: Vector2i,
	asset_id: String,
	new_keys: PackedInt64Array,
	new_dx: PackedFloat32Array,
	new_dz: PackedFloat32Array
) -> void:
	if new_keys.is_empty():
		return
	var cells: Dictionary = table["cells"]
	if not cells.has(cell):
		cells[cell] = {}
	var per_asset: Dictionary = cells[cell]
	var prev_size := 0
	var ks := new_keys.duplicate()
	var dxs := new_dx.duplicate()
	var dzs := new_dz.duplicate()
	if per_asset.has(asset_id):
		var old: Dictionary = per_asset[asset_id]
		var ok: PackedInt64Array = old["keys"]
		prev_size = ok.size()
		var combined_k := ok.duplicate()
		var combined_dx: PackedFloat32Array = (old["dx"] as PackedFloat32Array).duplicate()
		var combined_dz: PackedFloat32Array = (old["dz"] as PackedFloat32Array).duplicate()
		combined_k.append_array(ks)
		combined_dx.append_array(dxs)
		combined_dz.append_array(dzs)
		ks = combined_k
		dxs = combined_dx
		dzs = combined_dz
	var built := _sort_and_dedup(ks, dxs, dzs)
	per_asset[asset_id] = built
	table["count"] = int(table["count"]) + (built["keys"] as PackedInt64Array).size() - prev_size


## Sorts parallel (keys, dx, dz) arrays ascending by key with latest-wins deduplication using
## Godot's native C++ PackedInt64Array.sort() and PackedInt64Array.bsearch().
static func _sort_and_dedup(
	ks: PackedInt64Array, dxs: PackedFloat32Array, dzs: PackedFloat32Array
) -> Dictionary:
	var n := ks.size()
	if n <= 1:
		return {"keys": ks, "dx": dxs, "dz": dzs}
	var sorted_ks := ks.duplicate()
	sorted_ks.sort()
	# Compact unique sorted keys in one linear pass (skipping writes until the first duplicate).
	var w := 1
	var has_dup := false
	for i in range(1, n):
		if sorted_ks[i] != sorted_ks[w - 1]:
			if has_dup:
				sorted_ks[w] = sorted_ks[i]
			w += 1
		else:
			has_dup = true
	if has_dup:
		sorted_ks.resize(w)
	var out_dx := PackedFloat32Array()
	var out_dz := PackedFloat32Array()
	out_dx.resize(w)
	out_dz.resize(w)
	# Native C++ bsearch maps each (dx, dz) to its sorted slot; iterating 0..n-1 gives latest-wins.
	for i in n:
		var pos := sorted_ks.bsearch(ks[i])
		out_dx[pos] = dxs[i]
		out_dz[pos] = dzs[i]
	return {"keys": sorted_ks, "dx": out_dx, "dz": out_dz}


## Asset id -> the reach (meters) of its mass rule, the farthest a row can stand from its parent,
## over the palette biomes `biome_ids`: the parent's largest radius plus the transition, times
## the ellipse's long half-axis.
static func reach_by_asset(
	biome_ids: PackedStringArray, root: String = PaletteLibrary.DEFAULT_ROOT
) -> Dictionary:
	var out := {}
	for biome_id in biome_ids:
		for rule in PaletteLibrary.species(biome_id, root):
			var clump: Variant = rule.get("clump")
			if not clump is Dictionary or float(clump.get("mass", 0.0)) < 0.5:
				continue
			var jitter := float(clump.get("radius_jitter", ScatterPlan.CLUMP_RADIUS_JITTER))
			var reach := (
				(float(clump.radius_m) * (1.0 + jitter) + float(clump.transition_m))
				* sqrt(maxf(float(clump.get("stretch", 1.0)), 1.0))
			)
			for asset_id: String in rule.assets:
				out[asset_id] = maxf(float(out.get(asset_id, 0.0)), reach)
	return out


static func _farthest(offsets: PackedFloat32Array) -> float:
	var most := 0.0
	for i in range(0, offsets.size(), 2):
		most = maxf(most, Vector2(offsets[i], offsets[i + 1]).length())
	return most


## Appends a row's scale (x, y, z) to `rows`: `scale` on every axis, except that a mass tuft
## (the plan entry's mass_core and mass_core_y: clump core_scale and core_height) grows toward
## its clump center by 1 + (core - 1) * (1 - edge^2), its width by mass_core and its height by
## mass_core_y, so the core tufts overlap into one mound and the rim ones stay the size of fine
## cover. `edge` is 0 at the clump center, 1 at its rim. The height is held at most
## mass_core_y_max (clump core_height_m over the rule's tallest asset), never below the tuft's own
## scale, so a mass grows wide and stays low.
static func append_scale(
	rows: PackedFloat32Array, scale: float, entry: Dictionary, edge: float
) -> void:
	var core: float = entry.get("mass_core", 1.0)
	var core_y: float = entry.get("mass_core_y", 1.0)
	if not entry.get("mass", false) or (core == 1.0 and core_y == 1.0):
		rows.append(scale)
		rows.append(scale)
		rows.append(scale)
		return
	var dome := _dome(edge)
	var width := scale * (1.0 + (core - 1.0) * dome)
	var height := scale * (1.0 + (core_y - 1.0) * dome)
	var cap: float = entry.get("mass_core_y_max", 0.0)
	if cap > 0.0:
		height = minf(height, maxf(cap, scale))
	rows.append(width)
	rows.append(height)
	rows.append(width)


## The growth profile over clump edge distance: 1 at the center, 0 at the rim.
static func _dome(edge: float) -> float:
	var e := clampf(edge, 0.0, 1.0)
	return 1.0 - e * e


## Clump membership at (x, z) over `parents` ([x, z, radius, angle] records, or with `stride` 6
## ScatterClumps' records, the angle's cosine and sine after it, found once per parent): x = 0..1
## (1 inside a parent's radius, smoothly to 0 across the transition), y = the distance to that
## parent over its reach (0 at the center, 1 at the outer edge). Additive clumps
## (never for a mass species) sum every clump over
## ScatterPlan.CLUMP_SATURATION and take the nearest center's y. With `stretch` > 1 each clump
## is an ellipse of the same area along its parent's angle. The chosen parent goes to ctx.anchor.
## A mass's x is then refined by its zone and shoulder keeps (refine_keep), unless `refine` is
## false: the generator applies them itself only to a candidate they can still decide.
static func membership(
	ctx: Dictionary,
	entry: Dictionary,
	parents: PackedFloat64Array,
	x: float,
	z: float,
	refine: bool = true,
	stride: int = 4
) -> Vector2:
	var transition: float = entry.rule.clump.transition_m
	var best := Vector2(0.0, 1.0)
	var stretch: float = entry.get("mass_stretch", 1.0)
	var root := sqrt(stretch)
	var mass: bool = entry.get("mass", false)
	var additive := not mass
	var turned := stride >= 6
	var total := 0.0
	var chosen := -1  # the parent ctx.anchor names, set once after the loop
	for i in range(0, parents.size(), stride):
		var dx := parents[i] - x
		var dz := parents[i + 1] - z
		if stretch > 1.0:
			# Into the ellipse's frame: the long axis shrunk, the short one grown.
			var ca := parents[i + 4] if turned else cos(parents[i + 3])
			var sa := parents[i + 5] if turned else sin(parents[i + 3])
			var along := (dx * ca + dz * sa) / root
			dz = (dz * ca - dx * sa) * root
			dx = along
		var radius := parents[i + 2]
		var d := sqrt(dx * dx + dz * dz)
		var inside := 1.0
		if d > radius:
			if transition <= 0.0 or d >= radius + transition:
				continue
			inside = 1.0 - smoothstep(radius, radius + transition, d)
		var edge := d / (radius + transition)
		total += inside
		if additive:
			if edge < best.y:
				best.y = edge
				chosen = i
		elif inside > best.x or (inside == best.x and edge < best.y):
			best = Vector2(inside, edge)
			chosen = i
	if chosen >= 0:
		ctx.anchor = Vector2(parents[chosen], parents[chosen + 1])
	if additive:
		best.x = minf(1.0, total / ScatterPlan.CLUMP_SATURATION)
	elif mass:
		best.y = held_edge(entry, best.y)
		if refine:
			best = refined(ctx, entry, best, x, z)
	return best


## A mass child's unrefined membership `best` with its x times the zone share and shoulder keeps
## at (x, z), applied to the Vector2 as membership applies them (so the same float32 x); `best`
## unchanged for any other species. Needs the ctx.anchor membership left. Each keep is 0..1, so x
## never grows.
static func refined(
	ctx: Dictionary, entry: Dictionary, best: Vector2, x: float, z: float
) -> Vector2:
	if not entry.get("mass", false):
		return best
	if best.x > 0.0:
		best.x *= zone_share_keep(ctx, entry, x, z)
	if best.x > 0.0:
		best.x *= shoulder_keep(ctx, entry, x, z)
	return best


## A mass child's clump edge distance with its core held (clump core_hold, 0..0.95): 0 out to
## that share of the reach, then rising to 1 at the rim, so the tufts of a lone swathe grow
## (append_scale) and shrink (edge_shrink) as at its center out to near its rim and it reads as
## solid as several overlapping ones; unchanged at 0.
static func held_edge(entry: Dictionary, edge: float) -> float:
	var hold: float = entry.get("mass_core_hold", 0.0)
	if hold <= 0.0:
		return edge
	return clampf((edge - hold) / (1.0 - hold), 0.0, 1.0)


## 0 where the rule's ground thins within clump shoulder_m of (x, z): the least of the species
## density at four points that far along the axes, over the density here, eased from SHOULDER_LO
## to SHOULDER_HI. A swathe so stands back from a path (and a rock or the water) by about that
## much beyond the ground's own fringe (ScatterGround); 1 without shoulder_m.
static func shoulder_keep(ctx: Dictionary, entry: Dictionary, x: float, z: float) -> float:
	var rule: Dictionary = entry.get("mass_zone", {})
	var reach := float(rule.get("shoulder", 0.0))
	if reach <= 0.0 or not ctx.has("species_density_at"):
		return 1.0
	var at := Vector2(x, z)
	var role: int = entry.ground_role
	var own: float = ctx.species_density_at.call(at, role)
	if own <= 0.0:
		return 1.0
	var least := 1.0
	for dir: Vector2 in SHOULDER_DIRS:
		least = minf(least, float(ctx.species_density_at.call(at + dir * reach, role)) / own)
	return smoothstep(SHOULDER_LO, SHOULDER_HI, least)


## A mass rule's zone fields (clump zone_keep, zone_family, zone_core, zone_share, zone_fill and
## shoulder_m) for its plan entry: {keep: PackedFloat32Array of four, family: PackedInt32Array of
## four, shoulder, core, share, fill}, or {} when the clump sets none of them.
static func zone_rule(clump: Dictionary) -> Dictionary:
	var keep := PackedFloat32Array([1.0, 1.0, 1.0, 1.0])
	var family := PackedInt32Array(FAMILY_SELF)
	var raw_keep: Variant = clump.get("zone_keep")
	var raw_family: Variant = clump.get("zone_family")
	for k in 4:
		if raw_keep is Array and raw_keep.size() == 4:
			keep[k] = clampf(float(raw_keep[k]), 0.0, 1.0)
		if raw_family is Array and raw_family.size() == 4:
			family[k] = clampi(int(raw_family[k]), 0, 3)
	var shoulder := float(clump.get("shoulder_m", 0.0))
	var core := float(clump.get("zone_core", 0.0))
	var share := float(clump.get("zone_share", 0.0))
	var fill := float(clump.get("zone_fill", 0.0))
	var any := raw_keep is Array or raw_family is Array
	if not any and maxf(maxf(shoulder, fill), maxf(core, share)) <= 0.0:
		return {}
	return {
		"keep": keep,
		"family": family,
		"shoulder": shoulder,
		"core": core,
		"share": share,
		"fill": fill,
	}


## Whether a mass parent (the candidate at cands[c]) survives its zone: kept with the share
## zone_keep of the zone that draws strongest at it, only where that zone's family holds at least
## zone_core of the drawn color, and only when its swathe fills (filled). So whole swathes are
## dropped zone by zone (calm ground without thinning any swathe). True without zone fields or a
## zone record.
static func zone_kept(entry: Dictionary, cands: PackedFloat64Array, c: int) -> bool:
	var rule: Dictionary = entry.get("mass_zone", {})
	var zones: Dictionary = entry.get("mass_zones", {})
	if rule.is_empty() or zones.is_empty():
		return true
	var keep: PackedFloat32Array = rule.keep
	var u := ScatterGenerator._unit(int(cands[c + 5]), SALT_ZONE)
	var w := GroundZones.zone_weights(zones, cands[c], cands[c + 1])
	var zone := _strongest(w)
	var family: int = rule.family[zone]
	if u >= keep[zone] or family_share(w, rule.family, family) < float(rule.core):
		return false
	return filled(entry, family, cands[c], cands[c + 1])


## 1 where the family of the zone at the child's clump parent (ctx.anchor, set by membership)
## holds at least clump zone_share of the drawn zone weights at (x, z), else 0, so a stand stays
## where its ground mostly shows its own hue's strokes. The parents' families are memoized in
## ctx. 1 without zone_share or a zone record.
static func zone_share_keep(ctx: Dictionary, entry: Dictionary, x: float, z: float) -> float:
	var rule: Dictionary = entry.get("mass_zone", {})
	var zones: Dictionary = entry.get("mass_zones", {})
	var share := float(rule.get("share", 0.0))
	if share <= 0.0 or zones.is_empty():
		return 1.0
	var memo: Dictionary = ctx.get_or_add("mass_zones", {})
	var anchor: Vector2 = ctx.anchor
	var family: PackedInt32Array = rule.family
	var home: Variant = memo.get(anchor)
	if home == null:
		home = family[_strongest(GroundZones.zone_weights(zones, anchor.x, anchor.y))]
		memo[anchor] = home
	return 1.0 if GroundZones.share_reaches(zones, x, z, family, int(home), share) else 0.0


## Whether at least clump zone_fill of a mass parent's swathe at (x, z) stands on ground its zone
## family `family` holds at zone_share or more and outside the bare openings (bare_keep a half or
## more): its center and FILL_SPOKES points on each of FILL_RINGS over its ellipse (radius_m,
## stretch, turned as parent_angle turns it, without the jitter). A parent whose swathe a zone
## edge or a clearing would clip to a few fans is so dropped whole, and one with its center or an
## inner-ring point (rings under FILL_CORE_RING) in a bare opening is dropped outright, so no
## swathe's body is cut along a clearing's rim. True without zone_fill.
static func filled(entry: Dictionary, family: int, x: float, z: float) -> bool:
	var rule: Dictionary = entry.get("mass_zone", {})
	var fill := float(rule.get("fill", 0.0))
	if fill <= 0.0:
		return true
	var zones: Dictionary = entry.get("mass_zones", {})
	var clump: Dictionary = entry.rule.clump
	var radius := float(clump.radius_m)
	var root := sqrt(maxf(float(entry.get("mass_stretch", 1.0)), 1.0))
	var angle := parent_angle(entry, x, z, deg_to_rad(float(clump.get("angle_deg", 0.0))))
	var along := Vector2(cos(angle), sin(angle)) * radius * root
	var across := Vector2(-sin(angle), cos(angle)) * radius / root
	var bare: Array = entry.get("mass_bare", [])
	var hits := 0
	var total := 0
	for ring: float in FILL_RINGS:
		for i in 1 if ring <= 0.0 else FILL_SPOKES:
			var t := TAU * i / FILL_SPOKES
			var p := Vector2(x, z) + (along * cos(t) + across * sin(t)) * ring
			total += 1
			if bare_keep(bare, p.x, p.y) < 0.5:
				if ring < FILL_CORE_RING:
					return false
				continue
			if GroundZones.share_reaches(zones, p.x, p.y, rule.family, family, float(rule.share)):
				hits += 1
	return hits >= fill * total


## The summed share of the zones of family `family` (zone_family) in weights `w`.
static func family_share(w: PackedFloat64Array, families: PackedInt32Array, family: int) -> float:
	var total := 0.0
	for k in 4:
		total += w[k] if families[k] == family else 0.0
	return total


static func _strongest(w: PackedFloat64Array) -> int:
	var best := 0
	for k in range(1, 4):
		if w[k] > w[best]:
			best = k
	return best


## A kept clump parent's long axis at (x, z) (radians; 0 for a rule that is not a mass): clump
## angle_deg turned by angle_jitter_deg times `turn` (the parent's hashed -1..1), then
## parent_angle.
static func parent_spin(entry: Dictionary, x: float, z: float, turn: float) -> float:
	if not entry.get("mass", false):
		return 0.0
	var clump: Dictionary = entry.rule.clump
	var angle := deg_to_rad(float(clump.get("angle_deg", 0.0)))
	angle += deg_to_rad(float(clump.get("angle_jitter_deg", 0.0))) * turn
	return parent_angle(entry, x, z, angle)


## A clump parent's long-axis angle (radians from +X toward +Z). A mass rule with clump `follow`
## 1 runs its swathes along the contour of the nearest zone edge at the parent
## (GroundZones.zone_flow), turned by its own angle_deg and jitter (`angle`), when the biome has a
## zone record.
static func parent_angle(entry: Dictionary, x: float, z: float, angle: float) -> float:
	var zones: Dictionary = entry.get("mass_zones", {})
	if not entry.get("mass_follow", false) or zones.is_empty():
		return angle
	return GroundZones.zone_flow(zones, x, z) + angle


## ScatterPlan.respond (the painted density through the size class's response) times bare_keep
## over the entry's mass_bare: a biome whose mass rule sets clump `bare` keeps all its grass off
## the bare openings (ScatterPlan.build), not only the masses, so no lone tuft stands in a dirt
## clearing, and a species whose rule sets `avoid_bare` keeps itself off them. With the
## candidate's uniform `u` and `shade`, the pattern keep the candidate meets next: where
## u >= the response times shade the candidate is rejected whatever the openings say
## (bare_keep is 0..1), so that product comes back, at most u, and the openings' noise is never
## evaluated (off_bare). ScatterGenerator._evaluate runs the same steps itself, asking off_bare
## only of a candidate the response keeps on an entry with openings.
static func respond_bare(
	entry: Dictionary, painted: float, x: float, z: float, u: float = -INF, shade: float = 1.0
) -> float:
	var keep := ScatterPlan.respond(painted, entry.response_lead, entry.response_lag)
	var bare: Array = entry.get("mass_bare", [])
	if keep <= 0.0 or bare.is_empty():
		return keep
	return off_bare(bare, keep, x, z, u, shade)


## respond_bare's tail for a response `keep` above 0 and openings `bare` (bare_params records).
static func off_bare(bare: Array, keep: float, x: float, z: float, u: float, shade: float) -> float:
	var bound := keep * shade
	if u >= bound:
		return bound
	return keep * bare_keep(bare, x, z)


## The biome's ground accents (PaletteLibrary.ground_accents, the bare openings the ground
## shader draws: GroundAccents' CPU twin of its patch mask) as [threshold, scale_m, offset,
## margin, stretch, stretch angle, break, seed, the angle's cosine, its sine, lattice memo]
## records on map seed `map_seed`, each threshold set for its drawn coverage as
## GroundAccents.row_params does; `margin` is the clump's `bare`. The patch shape is the zone
## record's accent shape, or round patches without one. The memo
## (TerrainRules.value_noise_memo, for the warp) is the records' one mutable part, shared by them
## since they share the seed; a plan makes its own (ScatterPlan.build), so no two threads ever
## share it. bare_keep is 0 from t - EDGE up, a little outside the patch the shader draws when the
## look narrows its ramp (accent_shape edge_scale under 1: the drawn patch starts at
## t - EDGE * edge_scale); `edge_scale` moves that zero level onto the drawn edge (a species'
## `avoid_bare`, so a plant just beside the mud keeps its place), and 1 leaves the records exactly
## as clump `bare` has always had them.
static func bare_params(
	biome_id: String, map_seed: int, margin: float, zones: Dictionary, edge_scale: float = 1.0
) -> Array:
	var accents := PaletteLibrary.ground_accents(biome_id)
	var count := mini(accents.size(), GroundAccents.PER_COMPONENT)
	var coverages := PackedFloat32Array()
	for i in count:
		coverages.append(float(accents[i].get("coverage", 0.0)))
	var drawn := GroundAccents.drawn_coverages(coverages)
	var shape := [
		float(zones.get("accent_stretch", 1.0)),
		float(zones.get("accent_stretch_angle", 0.0)),
		float(zones.get("accent_break", 0.0)),
		map_seed & 0x7fffffff,
		cos(float(zones.get("accent_stretch_angle", 0.0))),
		sin(float(zones.get("accent_stretch_angle", 0.0))),
		{},
	]
	var shift := GroundAccents.EDGE * (1.0 - edge_scale)
	var out := []
	for i in count:
		var offset := GroundAccents.surface_offset(String(accents[i].get("surface", "")), map_seed)
		var scale_m := float(accents[i].get("scale_m", 6.0))
		out.append([GroundAccents.threshold(drawn[i]) + shift, scale_m, offset, margin] + shape)
	return out


## The share of a mass child kept at (x, z) under `bare` (bare_params): 0 inside a drawn accent
## patch, rising to 1 over `margin` accent-noise units outside its drawn edge, so a mass stops
## short of a bare opening instead of growing across it. 1 with no records.
##
## Speed (every grass candidate of a biome with openings asks). Each record's ramp
## runs from `lo` to `t`, so its factor is exactly 1 for noise at or below `lo` and exactly 0 above
## `t`: _accent_noise stops adding octaves once the ones still to come cannot carry the sum across
## the ramp, and a factor of 0 ends the product. The same value as the full noise everywhere.
static func bare_keep(bare: Array, x: float, z: float) -> float:
	var keep := 1.0
	for record: Array in bare:
		var t: float = float(record[0]) - GroundAccents.EDGE
		var lo: float = t - float(record[3])
		var n := (
			_accent_noise(Vector2(x, z), record, lo, t)
			if lo <= t
			else _accent_noise(Vector2(x, z), record)  # a reversed ramp: no bound
		)
		keep *= 1.0 - smoothstep(lo, t, n)
		if keep == 0.0:
			return keep
	return keep


## The ground's accent noise (the accent domain with the look's stretch and break, then
## GroundAccents' three octaves) at world `xz` for one bare_params record. Given `below` and
## `above`, a partial sum comes back as soon as the octaves still to add (each 0..1 times its
## weight) cannot lift it above `below`, or once it is already above `above`: on the same side of
## that range as the full sum, with ZONE_BOUND_SLACK over the rounding.
static func _accent_noise(
	xz: Vector2, record: Array, below: float = -INF, above: float = INF
) -> float:
	var rot := GroundAccents.ROTATION
	var q := Vector2(rot.x * xz.x - rot.y * xz.y, rot.y * xz.x + rot.x * xz.y)
	var stretch := float(record[4])
	var warp := float(record[6])
	var p: Vector2
	if stretch != 1.0 or warp > 0.0:
		var made := record.size() > 10  # bare_params' angle and memo, else a hand-made record
		var cs := (
			Vector2(record[8], record[9])
			if made
			else Vector2(cos(float(record[5])), sin(float(record[5])))
		)
		var r := Vector2(cs.x * q.x - cs.y * q.y, cs.y * q.x + cs.x * q.y)
		r.x /= maxf(stretch, 0.1)
		p = r / float(record[1]) + Vector2(record[2])
		var s := int(record[7])
		var memo: Dictionary = record[10] if made else {}
		var w := Vector2(
			TerrainRules.value_noise_memo(p * 2.7 + Vector2(5.3, 1.7), s, memo),
			TerrainRules.value_noise_memo(p * 2.7 + Vector2(-8.1, 4.4), s, memo)
		)
		p += warp * (w - Vector2(0.5, 0.5))
	else:
		p = q / float(record[1]) + Vector2(record[2])
	var slack := GroundZones.ZONE_BOUND_SLACK
	var broad := GroundAccents.octave(p, 0) * (1.0 - GroundAccents.DETAIL - GroundAccents.FINE)
	if broad + GroundAccents.DETAIL + GroundAccents.FINE + slack <= below or broad > above + slack:
		return broad
	var detail := GroundAccents.octave(
		p * GroundAccents.DETAIL_SCALE + GroundAccents.DETAIL_OFFSET, 1
	)
	var sum := broad + detail * GroundAccents.DETAIL
	if sum + GroundAccents.FINE + slack <= below or sum > above + slack:
		return sum
	var fine := GroundAccents.octave(p * GroundAccents.FINE_SCALE + GroundAccents.FINE_OFFSET, 2)
	return sum + fine * GroundAccents.FINE
