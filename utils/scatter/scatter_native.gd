class_name ScatterNative
extends RefCounted

## The native scatter generator's one door. A C++ GDExtension
## (native/, class TTScatterNative) runs ScatterGenerator's per-cell path row for row with the
## GDScript, about fifty times faster; this wrapper packs a ScatterRegen job's biome once (the
## plan as ScatterPlan.build makes it, the window's grids as document_fields and
## ScatterGround.sampler build them, each species' pattern-noise settings, the cells and the
## blockers), makes the one call, and hands back rows in generate_species_cells' form. It also
## builds a settled chunk node's instance buffer in one call (chunk; see ScatterRows.chunk).
##
## No script names the native class: a checkout without the built library (CI's tests, a fresh
## clone, an export without it) has no such class, and an identifier would fail to parse. The
## class is found through ClassDB, and wherever it is missing every job runs in GDScript, which
## stays the reference the native rows are tested against (test_scatter_native).
##
## Fallback. A job reaches the native path only when the port covers everything it can reach;
## otherwise it runs whole in GDScript, never mixed (later species read earlier species' memos).
## The port covers every branch generation has (painted surfaces, the path fringe, the rule
## noise on steep ground, wet dressing, crossings, rock blockers); a branch added to the GDScript
## later must be ported or refused here. fallbacks() counts jobs by outcome; force_gdscript sends
## every job back, for A/B runs and tests. Thread-safe: run_biome() is called from
## ScatterRegen.run on WorkerThreadPool tasks; the shared state is read-only after first use or
## under a mutex.

const CLASS_NAME := "TTScatterNative"
## The word version() carries once the library evaluates terrain response.
const CAPABILITY_CURVES := "curves"
## ... and the water_dist axis: its distance grid in the job's source, ScatterTerrain.
const CAPABILITY_WATER := "water"
## ... and builds a chunk's settled-node data, its instance buffer included.
const CAPABILITY_CHUNK := "chunk"
## ... and TerrainRules.sample_fields (rule_fields).
const CAPABILITY_FIELDS := "fields"
## ... and WaterField's hot passes (water_spill, water_derive, water_shore, water_raster), with
## the foot seam pass and the marks' CUSTOM2 in the mesh call (water_foot_seams, water_mesh's
## c2): a library of the first passes only (`wfield`) runs the whole field in GDScript.
const CAPABILITY_WFIELD := "wfield2"
## ... and window-cropped snapshots (crop_origin, full_columns, full_rows in source).
const CAPABILITY_CROP := "crop"

## Fallback switch: the game runs every job in GDScript when the library is missing; tests and
## benches force it (the GDScript path's tests, native-against-GDScript timings).
static var force_gdscript := false
## Fallback switch: the game builds chunks in GDScript (ScatterRows.chunk_gdscript) when the
## library lacks the `chunk` capability; tests force it, making chunk_active() false.
static var force_gdscript_chunks := false
## Fallback switch: the game runs TerrainRules.sample_fields in GDScript when the library lacks the
## fields capability; tests and the stroke-end bench force it while scatter jobs stay native.
static var force_gdscript_fields := false
## Fallback switch: the game runs the water field's passes (WaterFieldNative, RiverProfile.field)
## in GDScript when the library lacks `wfield2`; tests force it (test_water_field_native).
static var force_gdscript_wfield := false

static var _mutex := Mutex.new()
static var _native: Object = null
static var _consts: Dictionary = {}
static var _counts: Dictionary = {}
## Whether the loaded library reports CAPABILITY_CHUNK: -1 not asked yet, 0 no, 1 yes.
static var _chunk_capable: int = -1
## Whether the loaded library has rule_fields: 0 not checked yet, 1 yes, -1 no. A benign race:
## two first callers both check and write the same answer.
static var _fields_state := 0
## The same for the water field's passes (wfield_instance()).
static var _wfield_state := 0


## Whether the native library is loaded (the class exists).
static func available() -> bool:
	return ClassDB.class_exists(CLASS_NAME)


## Whether jobs will run natively: the library is loaded and not forced off.
static func active() -> bool:
	return not force_gdscript and available()


## The loaded library's build stamp, or "" without it.
static func version() -> String:
	var native := _instance()
	return String(native.call("version")) if native != null else ""


## Jobs per outcome since the last reset: "native", and each fallback reason ("forced",
## "missing", "grids", or a reason the library gave).
static func fallbacks() -> Dictionary:
	_mutex.lock()
	var copy := _counts.duplicate()
	_mutex.unlock()
	return copy


static func reset_counts() -> void:
	_mutex.lock()
	_counts.clear()
	_mutex.unlock()


## One biome of a ScatterRegen job (`entry`: species, cells_by_species, window, built, cliff,
## blockers) on `snapshot`, natively: generate_species_cells' rows, with the mass anchors merged
## into `anchors`; or null when the job must run in GDScript (counted by reason).
static func run_biome(
	snapshot: MapDocument, biome_id: String, entry: Dictionary, anchors: Dictionary
) -> Variant:
	var species: Array[Dictionary] = []
	species.assign(entry.species)
	var cropped := snapshot.has_meta(ScatterRegen.SCATTER_CROP_META)
	var reason := _refusal(species, cropped)
	if reason != "":
		_count(reason)
		return null
	var job := pack(
		snapshot,
		biome_id,
		species,
		entry.cells_by_species,
		entry.window,
		entry.get("built", PackedStringArray()),
		entry.get("cliff", PackedStringArray()),
		entry.get("blockers", PackedFloat32Array())
	)
	if job.is_empty():  # nothing painted for the biome: generation places nothing
		_count("native")
		return {}
	var out: Dictionary = _instance().call("generate", job)
	if out.has("error"):
		_count(String(out.error))
		return null
	_count("native")
	anchors.merge(out.anchors, true)
	return out.rows


## Runs `buckets` (ScatterRegen._parity_buckets) for one biome sharing a single pack() (plan,
## noise, source grids), returning Array of {"rows": Dictionary, "anchors": Dictionary} per bucket,
## or null when the biome must fall back to GDScript.
static func run_biome_buckets(
	snapshot: MapDocument, biome_id: String, entry: Dictionary, buckets: Array[Dictionary]
) -> Variant:
	var species: Array[Dictionary] = []
	species.assign(entry.species)
	var cropped := snapshot.has_meta(ScatterRegen.SCATTER_CROP_META)
	var reason := _refusal(species, cropped)
	if reason != "":
		_count(reason)
		return null
	var job := pack(
		snapshot,
		biome_id,
		species,
		entry.cells_by_species,
		entry.window,
		entry.get("built", PackedStringArray()),
		entry.get("cliff", PackedStringArray()),
		entry.get("blockers", PackedFloat32Array())
	)
	if job.is_empty():
		_count("native")
		var empty_out: Array[Dictionary] = []
		for _b in buckets:
			empty_out.append({"rows": {}, "anchors": {}})
		return empty_out
	var inst := _instance()
	var results: Array[Dictionary] = []
	for bucket: Dictionary in buckets:
		job["cells_by_species"] = bucket["cells_by_species"]
		var out: Dictionary = inst.call("generate", job)
		if out.has("error"):
			_count(String(out.error))
			return null
		results.append({"rows": out.rows, "anchors": out.anchors})
	_count("native")
	return results


## Why jobs cannot run natively ("" when they can). Every branch generation has is ported;
## a branch added later is refused here until it is. Terrain response (a rule's slope_min_deg or
## response curves) runs in GDScript unless the loaded library reports the "curves"
## capability in version(), and a water_dist curve unless it reports "water"; a
## stale library, which would ignore those plan keys, is thereby kept from placing different rows.
static func _refusal(
	species: Array[Dictionary] = [], cropped: bool = false, version_override: String = ""
) -> String:
	if force_gdscript:
		return "forced"
	if _instance() == null:
		return "missing"
	if WaterDressing.CHANNELS != 4:
		return "water channels"
	var ver := version_override if not version_override.is_empty() else version()
	if cropped and not ver.contains(CAPABILITY_CROP):
		return "crop"
	if species.any(ScatterPlan.has_terrain_response) and not ver.contains(CAPABILITY_CURVES):
		return "curves"
	if species.any(ScatterPlan.has_water_dist) and not ver.contains(CAPABILITY_WATER):
		return "water"
	return ""


## The native job for generate_species_cells(biome_id, species, document_fields(doc, biome_id,
## window, built, cliff), cells_by_species, blockers): {} when the biome has no paint.
static func pack(
	doc: MapDocument,
	biome_id: String,
	species: Array[Dictionary],
	cells_by_species: Array,
	window: Rect2,
	built: PackedStringArray,
	cliff: PackedStringArray,
	blockers: PackedFloat32Array
) -> Dictionary:
	var source := source_for(doc, biome_id, window, built, cliff)
	if source.is_empty():
		return {}
	var plan := ScatterPlan.build(biome_id, species, doc.map_seed)
	if species.any(ScatterPlan.has_water_dist):  # the grid only for a job that reads it
		var crop: Dictionary = doc.get_meta(&"scatter_crop", {})
		if not crop.is_empty():
			var pre: PackedFloat32Array = crop.get("water_dist", PackedFloat32Array())
			if not pre.is_empty():
				source["water_dist"] = pre
			else:
				source["water_dist"] = ScatterTerrain.water_distance_crop_from_input(
					crop.get("water_dist_input", {}), crop["rect"], doc.sample_step()
				)
		else:
			source["water_dist"] = ScatterTerrain.water_distance_grid(doc)
	var fields: Array[Dictionary] = []
	fields.assign(plan.fields)
	var noise := []
	for plan_entry: Dictionary in plan.species:
		var made := ScatterGenerator._noise(plan_entry, fields)
		if made == null:
			noise.append(null)
		else:
			noise.append(
				[made.seed, made.frequency, made.fractal_octaves, float(made.get_meta("contrast"))]
			)
	var half := doc.extent_m() * 0.5
	var job_consts := consts().duplicate()
	# The native generator always adds clumps up (its parameter is fixed); mass species are
	# excluded inside it.
	job_consts["additive_clumps"] = true
	return {
		"consts": job_consts,
		"plan": plan,
		"noise": noise,
		"source": source,
		"bounds": Rect2(-half, doc.extent_m()),
		"cells_by_species": cells_by_species,
		"blockers": blockers,
	}


## What the library builds the window's grids from: the document's own
## arrays, shared not copied, the window's sample range and the few numbers grids_for derives
## (radii, the cliff band, each surface slot's kind), or {} when the biome has no paint. The
## library's grids equal grids_for's bit for bit (test_scatter_native); computing them there
## makes a native job take about 20 ms instead of 44 (GDScript spends 24 ms in grids_for on the
## probe cell).
static func source_for(
	doc: MapDocument,
	biome_id: String,
	window: Rect2,
	built: PackedStringArray,
	cliff: PackedStringArray
) -> Dictionary:
	var crop: Dictionary = doc.get_meta(&"scatter_crop", {})
	var cropped := not crop.is_empty()
	var full_cols := doc.samples_x()
	var full_rows := doc.samples_z()
	var columns := full_cols
	var rows := full_rows
	var crop_origin := Vector2i.ZERO
	var slots_arr: PackedByteArray = doc.biome_slots
	var density_arr: PackedByteArray = doc.biome_density
	var heights_arr: PackedFloat32Array = doc.heights
	var sw_arr: PackedByteArray = doc.surface_weights
	var water_arr: PackedByteArray = doc.water_dressing
	if cropped:
		var cr: Rect2i = crop["rect"]
		crop_origin = cr.position
		columns = cr.size.x
		rows = cr.size.y
		slots_arr = crop["biome_slots"]
		density_arr = crop["biome_density"]
		heights_arr = crop["heights"]
		sw_arr = crop["surface_weights"]
		water_arr = crop["water_dressing"]
	var count := columns * rows
	var slot := doc.biome_ids.find(biome_id) + 1
	if not (slot > 0 and slots_arr.size() == count and density_arr.size() == count):
		return {}
	var low_g := Vector2i.ZERO
	var high_g := Vector2i(full_cols - 1, full_rows - 1)
	if window.has_area():
		low_g = Vector2i(doc.world_to_sample(window.position).floor()).clamp(low_g, high_g)
		high_g = Vector2i(doc.world_to_sample(window.end).ceil()).clamp(low_g, high_g)
	var low := (
		(low_g - crop_origin).clamp(Vector2i.ZERO, Vector2i(columns - 1, rows - 1))
		if cropped
		else low_g
	)
	var high := (
		(high_g - crop_origin).clamp(Vector2i.ZERO, Vector2i(columns - 1, rows - 1))
		if cropped
		else high_g
	)
	var step := doc.sample_step()
	var finest := maxf(minf(step.x, step.y), 1e-4)
	# Per surface slot what its weight counts toward (ScatterGround._painted_fields): 0 only the
	# total, 1 built, 2 rock, 3 ash.
	var kinds := PackedByteArray()
	kinds.resize(MapDocument.MAX_SURFACES)
	for s in doc.surface_ids.size():
		if built.has(doc.surface_ids[s]):
			kinds[s] = 1
		elif cliff.has(doc.surface_ids[s]):
			kinds[s] = 2
		elif doc.surface_ids[s] in ScatterGround.SCORCHED_SURFACES:
			kinds[s] = 3
	var has_surfaces := (
		not doc.surface_ids.is_empty() and sw_arr.size() == count * MapDocument.SURFACE_BYTES
	)
	var wet := water_arr.size() == count * WaterDressing.CHANNELS
	var spans := PackedFloat64Array()
	for crossing in (
		doc.crossings
		+ WallGeometry.clearance_crossings(doc)
		+ StructureGeometry.clearance_crossings(doc)
		+ VillageFieldGround.clearance_crossings(doc)
	):
		spans.append_array(
			[crossing.start.x, crossing.start.y, crossing.end.x, crossing.end.y, crossing.width_m]
		)
	var out := {
		"columns": columns,
		"rows": rows,
		"step": step,
		"half": doc.extent_m() * 0.5,
		"seed_value": doc.map_seed & 0x7FFFFFFF,
		"slot": slot,
		"low": low,
		"high": high,
		"rect":
		Rect2i(low, high - low + Vector2i.ONE).grow(1).intersection(Rect2i(0, 0, columns, rows)),
		"biome_slots": slots_arr,
		"biome_density": density_arr,
		"heights": heights_arr,
		"curvature_radius": TerrainRules.radius_samples(minf(step.x, step.y)),
		"face_radius": maxi(1, roundi(ScatterGround.FACE_NEAR_RADIUS_M / finest)),
		"fringe_radius": maxi(1, roundi(ScatterGround.FRINGE_RADIUS_M / finest)),
		"start_cos": TerrainRules.cliff_start_cos(),
		"end_cos": TerrainRules.cliff_end_cos(),
		"surfaces": 1 if has_surfaces else 0,
		"surface_weights": sw_arr,
		"kinds": kinds,
		"used": doc.surface_ids.size(),
		"entries": MapDocument.SURFACE_ENTRIES,
		"channels": MapDocument.SURFACE_CHANNELS,
		"water": water_arr if wet else PackedByteArray(),
		"crossings": spans,
	}
	if cropped:
		out["crop_origin"] = crop_origin
		out["full_columns"] = full_cols
		out["full_rows"] = full_rows
	return out


## The library's grids for `source` (source_for's), keyed as grids_for keys them; {} without the
## library. The grid parity check's call.
static func native_grids(source: Dictionary) -> Dictionary:
	var native := _instance()
	if native == null:
		return {}
	return native.call("grids", source)


## The arrays document_fields and ScatterGround.sampler build for `window` (the same calls, so
## the same values), as whole-grid PackedFloat32Arrays, or {} when the biome has no paint. The
## GDScript reference the library's grids are tested against (native_grids).
static func grids_for(
	doc: MapDocument,
	biome_id: String,
	window: Rect2,
	built: PackedStringArray,
	cliff: PackedStringArray
) -> Dictionary:
	var count := doc.sample_count()
	var columns := doc.samples_x()
	var rows := doc.samples_z()
	var slot := doc.biome_ids.find(biome_id) + 1
	if not (slot > 0 and doc.biome_slots.size() == count and doc.biome_density.size() == count):
		return {}
	var low := Vector2i.ZERO
	var high := Vector2i(columns - 1, rows - 1)
	if window.has_area():
		low = Vector2i(doc.world_to_sample(window.position).floor()).clamp(low, high)
		high = Vector2i(doc.world_to_sample(window.end).ceil()).clamp(low, high)
	var density := PackedFloat32Array()
	density.resize(count)
	for z in range(low.y, high.y + 1):
		for i in range(z * columns + low.x, z * columns + high.x + 1):
			if doc.biome_slots[i] == slot:
				density[i] = doc.biome_density[i] / 255.0
	var heights := doc.heights
	if heights.size() != count:
		heights = PackedFloat32Array()
		heights.resize(count)
	var step := doc.sample_step()
	var rect := Rect2i(low, high - low + Vector2i.ONE).grow(1).intersection(
		Rect2i(0, 0, columns, rows)
	)
	var curvature := PackedFloat32Array()
	var steep := PackedFloat32Array()
	curvature.resize(count)
	steep.resize(count)
	TerrainRules.store_fields(
		TerrainRules.sample_fields(heights, columns, rows, step, rect), columns, curvature, steep
	)
	var paint: Dictionary = ScatterGround._painted_fields(doc, rect, built, cliff)
	var paints := not (paint.total as PackedFloat32Array).is_empty()
	# The library reads WaterDressing's field as 4 bytes per sample.
	var wet := doc.water_dressing.size() == count * WaterDressing.CHANNELS
	var spans := PackedFloat64Array()
	for crossing in (
		doc.crossings
		+ WallGeometry.clearance_crossings(doc)
		+ StructureGeometry.clearance_crossings(doc)
		+ VillageFieldGround.clearance_crossings(doc)
	):
		spans.append_array(
			[crossing.start.x, crossing.start.y, crossing.end.x, crossing.end.y, crossing.width_m]
		)
	return {
		"columns": columns,
		"rows": rows,
		"step": step,
		"half": doc.extent_m() * 0.5,
		"seed_value": doc.map_seed & 0x7FFFFFFF,
		"density": density,
		"heights": heights,
		"curvature": curvature,
		"steep": steep,
		"near_face": ScatterGround.face_proximity(heights, columns, rows, step, rect),
		"paint_total": paint.total,
		"paint_built": paint.built,
		"paint_rock": paint.rock,
		"paint_ash": paint.ash,
		"fringe": ScatterGround._built_fringe(doc, rect, built) if paints else PackedFloat32Array(),
		"water": doc.water_dressing if wet else PackedByteArray(),
		"crossings": spans,
	}


## The constants the port reads by name (made once, then read-only; the native loader's names).
## pack() adds the fixed "additive_clumps" flag to its own copy.
static func consts() -> Dictionary:
	_mutex.lock()
	if _consts.is_empty():
		_consts = _make_consts()
	var made := _consts
	_mutex.unlock()
	return made


static func _make_consts() -> Dictionary:
	var made := {
		"candidates_per_bucket": ScatterPlan.CANDIDATES_PER_BUCKET,
		"clump_saturation": ScatterPlan.CLUMP_SATURATION,
		"row_step": MapDocumentIO.ROW_STEP,
		"anchor_step": MapAnchorsIO.STEP,
		"tile_m": ScatterClumps.TILE_M,
		"tile_min_buckets": ScatterClumps.TILE_MIN_BUCKETS,
		"footing_directions": GroundSnap.FOOTING_DIRECTIONS,
		"footing_sag_m": GroundSnap.FOOTING_SAG_M,
		"footing_slope_tan": GroundSnap.FOOTING_SLOPE_TAN,
		"bound_slack": GroundZones.ZONE_BOUND_SLACK,
		"flow_step": GroundZones.ZONE_FLOW_STEP_M,
		"lattice": GroundAccents._lattice(),
		"noise_cells": GroundAccents.NOISE_CELLS,
		"accent_edge": GroundAccents.EDGE,
		"detail": GroundAccents.DETAIL,
		"detail_scale": GroundAccents.DETAIL_SCALE,
		"fine": GroundAccents.FINE,
		"fine_scale": GroundAccents.FINE_SCALE,
		"detail_offset": GroundAccents.DETAIL_OFFSET,
		"fine_offset": GroundAccents.FINE_OFFSET,
		"rotation": GroundAccents.ROTATION,
		"inv_uint_max": TerrainRules.INV_UINT_MAX,
		"cliff_start_cos": TerrainRules.cliff_start_cos(),
		"cliff_end_cos": TerrainRules.cliff_end_cos(),
	}
	var rules := _constants(TerrainRules)
	for name in [
		"CLIFF_EDGE_NOISE",
		"LIP_CURVATURE_START",
		"LIP_CURVATURE_END",
		"LIP_STRENGTH",
		"LIP_SHEER_TAIL",
		"RAMP_LOW",
		"RAMP_HIGH",
		"SCREE_CURVATURE_START",
		"SCREE_CURVATURE_END",
		"SCREE_NEAR_START",
		"SCREE_NEAR_END",
		"SCREE_EDGE_NOISE",
		"SCREE_BREAKUP_SCALE_M",
		"SCREE_FAN",
		"SCREE_BREAKUP_LOW",
		"SCREE_BREAKUP_HIGH",
		"RULE_NOISE_SCALE_M",
		"RULE_NOISE_LAYER_OFFSET",
		"PAINT_EDGE_WARP_M",
		"PAINT_EDGE_SCALE_M",
		"PAINT_EDGE_NOISE",
		"PAINT_CLIFF_YIELD",
		"PAINT_WATER_YIELD",
		"PAINT_FORD_START_M",
		"PAINT_FORD_END_M",
		"CLIFF_NOISE_OFFSET",
		"SCREE_NOISE_OFFSET",
		"SCREE_BREAKUP_OFFSET",
		"PAINT_WARP_OFFSET_A",
		"PAINT_WARP_OFFSET_B",
		"PAINT_NOISE_OFFSET"
	]:
		made[String(name).to_lower()] = rules[name]
	var ground := _constants(ScatterGround)
	for name in [
		"ROLE_COVER",
		"ROLE_ROCK",
		"ROLE_TREE",
		"ROLE_SHRUB",
		"ROLE_TALL_COVER",
		"ROLE_BITS",
		"EDGE_BANK",
		"EDGE_EMERGENT",
		"FLOWER_BIT",
		"CHARRED_BIT",
		"SCREE_THIN",
		"SCREE_ROCK_BOOST",
		"FLOWER_VERGE_FILL",
		"FLOWER_VERGE_GATHER",
		"EDGE_BOOST",
		"PAVED_CLEAR_START",
		"PAVED_CLEAR_FULL",
		"TREE_FACE_START",
		"TREE_FACE_FULL",
		"SHRUB_FACE_START",
		"SHRUB_FACE_FULL",
		"FRINGE_START",
		"FRINGE_FULL",
		"ARID_BIT",
		"WET_CLEAR_START",
		"WET_CLEAR_FULL",
		"EMERGENT_DEPTH_START_M",
		"EMERGENT_DEPTH_FULL_M",
		"TREE_SHORE_START",
		"TREE_SHORE_FULL",
		"SHRUB_SHORE_START",
		"SHRUB_SHORE_FULL",
		"SHRUB_SHORE_KEEP",
		"TALL_SHORE_START",
		"TALL_SHORE_FULL",
		"FLOWER_SHORE_THIN",
		"ARID_SHORE_START",
		"ARID_SHORE_FULL"
	]:
		made[String(name).to_lower()] = ground[name]
	var crossing := _constants(CrossingGeometry)
	for name in [
		"CLEAR_MARGIN_M", "CLEAR_ANCHOR_M", "CLEAR_SOFT_M", "CLEAR_TREE_M", "CLEAR_SHRUB_M"
	]:
		made[String(name).to_lower()] = crossing[name]
	made["depth_scale"] = WaterDressing.DEPTH_SCALE
	made["water_dist_max_m"] = ScatterTerrain.WATER_DIST_MAX_M
	return made


static func _constants(script: Script) -> Dictionary:
	return script.get_script_constant_map()


## The pattern noise as the library computes it, at each (x, z) pair of `xz`: the noise parity
## check's call. Empty without the library.
static func noise_2d(
	seed_value: int, frequency: float, octaves: int, xz: PackedFloat64Array
) -> PackedFloat32Array:
	var native := _instance()
	if native == null:
		return PackedFloat32Array()
	return native.call("noise_2d", seed_value, frequency, octaves, xz)


## TerrainRules.sample_fields as the library computes it (TTScatterNative.rule_fields: the same
## Dictionary, bit for bit), or {} when the library is missing or predates it (no
## CAPABILITY_FIELDS), or when force_gdscript or force_gdscript_fields is set. Any thread.
static func rule_fields(
	heights: PackedFloat32Array,
	columns: int,
	rows: int,
	step: Vector2,
	rect: Rect2i,
	radius: int,
	start_cos: float,
	end_cos: float
) -> Dictionary:
	if force_gdscript or force_gdscript_fields:
		return {}
	var native := _fields_instance()
	if native == null:
		return {}
	return native.call(
		"rule_fields", heights, columns, rows, step, rect, radius, start_cos, end_cos
	)


## The library's instance when it has rule_fields (checked once), else null.
static func _fields_instance() -> Object:
	var native := _instance()
	if _fields_state == 0:
		var ok := native != null and String(native.call("version")).contains(CAPABILITY_FIELDS)
		_fields_state = 1 if ok else -1
	return native if _fields_state > 0 else null


## The library's instance when it has the water field's passes (CAPABILITY_WFIELD, checked once)
## and they are not forced into GDScript (force_gdscript_wfield, or force_gdscript), else null. Any
## thread. RiverProfile calls it directly (it must not name WaterFieldNative: the start-up script
## graph, test_boot_graph).
static func wfield_instance() -> Object:
	if force_gdscript or force_gdscript_wfield:
		return null
	var native := _instance()
	if _wfield_state == 0:
		var ok := native != null and String(native.call("version")).contains(CAPABILITY_WFIELD)
		_wfield_state = 1 if ok else -1
	return native if _wfield_state > 0 else null


## Whether ScatterRows.chunk runs natively: the library is loaded, reports CAPABILITY_CHUNK (an
## older build has no chunk method), and chunks are not forced into GDScript.
static func chunk_active() -> bool:
	if force_gdscript_chunks:
		return false
	if _chunk_capable < 0:  # asked once: the loaded library does not change in a run
		_chunk_capable = 1 if version().contains(CAPABILITY_CHUNK) else 0
	return _chunk_capable == 1


## A settled chunk node's data from its saved rows, natively (TTScatterNative.chunk, the
## load path's one call per chunk): {"keys", "order", "buffer", "custom"} as
## ScatterRows.chunk_gdscript returns them, or {} when the library cannot (absent, too old, or
## an index out of range). `indices` null takes every row; `seed_value` is the node name's md5
## word (ScatterRows.instance_order). Thread-safe: the call reads only its arguments.
static func chunk(
	rows: PackedFloat32Array, indices: Variant, seed_value: int, anchors: Dictionary
) -> Dictionary:
	if not chunk_active():
		return {}
	var built: Dictionary = _instance().call("chunk", rows, indices, seed_value, anchors)
	return {} if built.has("error") else built


static func _instance() -> Object:
	_mutex.lock()
	if _native == null and ClassDB.class_exists(CLASS_NAME):
		_native = ClassDB.instantiate(CLASS_NAME)
	var native := _native
	_mutex.unlock()
	return native


static func _count(reason: String) -> void:
	_mutex.lock()
	_counts[reason] = int(_counts.get(reason, 0)) + 1
	_mutex.unlock()
