class_name TerraCore
extends RefCounted
## The terraforming core's GDScript entry (docs/systems/terraform.md): finds the native derive,
## sizes its grid from a map document and loads the ground rule table.
##
## The core is a C++ class, TerraDerive, in the native library beside the scatter generator. It
## turns an ordered list of typed primitives (the terrain document) into every derived array of
## the map, by a fixed chain of stages over dirty tiles. GDScript never names the class as an
## identifier: it is found through ClassDB, so every script parses where the library is absent
## and every terra test shows as pending there. make_derive_grid() hands the instance out behind
## TerraDeriveFace, the one script that calls it by name; everything else holds the face.
##
## The derive grid is the map document's own frame, doubled: 2 (n - 1) + 1 samples per axis of
## the document's n, corner-aligned and centered, so every second derive sample is a document
## sample. Primitive positions are world meters in that frame (the origin is the map center).
##
## The core is the game's terrain: it runs as a TerraSession on every loaded map that has a
## terrain section (docs/systems/terraform.md "The session"). A map has no session only when the
## native library is missing or at another version (native_available() false: the map loads and
## draws from its saved arrays, read-only) or when it was saved without a terrain section.

## The native class's name, for ClassDB only.
const CLASS_NAME := "TerraDerive"
## What TerraDerive.version() must return; a library built from older sources fails the tests.
const NATIVE_VERSION := "terra 56 erode stamp"
## Required capabilities reported by TerraDerive.open_core_capabilities() for PERF-3A fast open.
const OPEN_CORE_CAPS: Array[String] = [
	"ground_zones",
	"starting_cover",
	"paint_sparse",
	"paint_open",
	"paint_line",
]
## The ground rule table (rows of [field, lo, hi, soft] terms, later rows over earlier ones).
const RULES_PATH := "res://utils/terraform/rules/ground_rules.json"
## Rule term fields by name, in the order of the native Field enum (terra_stages.h).
const FIELDS := {
	"depth": 0,
	"slope": 1,
	"dist_water": 2,
	"dist_path": 3,
	"dist_foot": 4,
	"wetness": 5,
	"paint": 6,
	"height": 7,
	"path_cov": 8,
	"curv": 9,
	"rise": 10,
	"bank": 11,
}
## A class's "wet" key: the wet dressing channel its rows paint (the derive's wet stage), as
## TerraDerive.set_rules reads it after a row's terms.
const WET_CHANNELS := {"bed": 1, "shore": 2}

## The built-in kinds' ids, for code that names one. Each kind's script in the registry
## (TerraKinds, utils/terraform/kinds/) is its source and holds its float layout; test_terra_kinds
## checks that each of these equals its script's ID. 9 is the folded sculpt raster (SCULPT), 10 to
## 15 are reserved; new kinds start at 16. RIVER and POND are the shapes a generator writes (a
## finished course, a closed outline), RIVER_DRAWN and POND_DABS the shapes the Water tool draws
## (the line as drawn with its flow sign, the brush's dabs).
const PLANE := 0
const HILL := 1
const RIDGE := 2
const STROKE := 3
const RIVER := 4
const POND := 5
const PATH := 6
const WALL := 7
const PAINT := 8
const SCULPT := 9
const RIVER_DRAWN := 18
const POND_DABS := 19
const HOLE := 20
const RAMP := 21
const CLIFF := 22
const ERODE := 23

## Native library availability states returned by native_status() / status_for_version().
const STATUS_READY := &"ready"
const STATUS_MISSING := &"missing"
const STATUS_MISMATCH := &"version_mismatch"

## Fallback switch: the game takes the other side when the native library is missing; tests force
## it. While true, native_available() is false, so a load takes the read-only fallback and New map
## is refused. Production never sets it; each test that sets it restores it to false.
static var native_missing_for_tests := false
## Test seam: when non-null (a String), native_version() returns it instead of probing ClassDB,
## so tests can simulate ready (NATIVE_VERSION), missing ("") or stale ("terra ...") builds
## regardless of whether native/ is compiled in this checkout. Production never sets it; each
## test that sets it restores it to null.
static var native_version_override_for_tests: Variant = null
## TerraDerive instances made by make_derive_grid() since start-up (tests: the missing-library
## contract is that a load makes none).
static var derives_made := 0
## Test seam: forces GDScript fallback for open-core helpers (parity tests; restore in after_each).
static var open_core_fallback_for_tests := false
static var _open_core_mutex := Mutex.new()
static var _open_core_inst: Object = null
static var _open_core_checked := false


## The loaded TerraDerive's version string, or "" when the native library is absent (or simulated
## missing via native_missing_for_tests).
static func native_version() -> String:
	if native_missing_for_tests:
		return ""
	if native_version_override_for_tests != null:
		return String(native_version_override_for_tests)
	if not ClassDB.class_exists(CLASS_NAME):
		return ""
	var probe: RefCounted = ClassDB.instantiate(CLASS_NAME)
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return String(probe.call("version"))


## Status of the native terrain library: {"ready": bool, "status": StringName, "loaded_version":
## String, "expected_version": String}. `status` is STATUS_READY when the loaded TerraDerive
## matches NATIVE_VERSION, STATUS_MISSING when the library is not built or loaded, or
## STATUS_MISMATCH when another native version is loaded.
static func native_status() -> Dictionary:
	return status_for_version(native_version())


## Pure classification of a loaded version string (`""` when missing) against NATIVE_VERSION.
static func status_for_version(loaded: String) -> Dictionary:
	var status := STATUS_READY
	if loaded.is_empty():
		status = STATUS_MISSING
	elif loaded != NATIVE_VERSION:
		status = STATUS_MISMATCH
	return {
		"ready": status == STATUS_READY,
		"status": status,
		"loaded_version": loaded,
		"expected_version": NATIVE_VERSION,
	}


## True when the native library holds TerraDerive at this version (and no test simulates it
## missing, native_missing_for_tests).
static func native_available() -> bool:
	return native_version() == NATIVE_VERSION


## True when TerraDerive's stateless PERF-3A open-core helpers are loaded and advertise all
## required OPEN_CORE_CAPS (respects native_missing_for_tests and open_core_fallback_for_tests).
static func open_core_available() -> bool:
	if native_missing_for_tests or open_core_fallback_for_tests:
		return false
	if native_version_override_for_tests != null:
		if String(native_version_override_for_tests) != NATIVE_VERSION:
			return false
	return _open_core() != null


## Capabilities reported by TerraDerive.open_core_capabilities(), or empty when unavailable.
static func open_core_capabilities() -> PackedStringArray:
	var inst := _open_core()
	if inst == null:
		return PackedStringArray()
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return inst.call(&"open_core_capabilities")


static func _open_core() -> Object:
	if native_missing_for_tests or open_core_fallback_for_tests:
		return null
	if (
		native_version_override_for_tests != null
		and String(native_version_override_for_tests) != NATIVE_VERSION
	):
		return null
	_open_core_mutex.lock()
	if _open_core_checked:
		var cached := _open_core_inst
		_open_core_mutex.unlock()
		return cached
	_open_core_checked = true
	if ClassDB.class_exists(CLASS_NAME):
		var obj: Object = ClassDB.instantiate(CLASS_NAME)
		# By name: TerraDerive is the native class, which has no GDScript class to name.
		if (
			obj != null
			and String(obj.call(&"version")) == NATIVE_VERSION
			and obj.has_method(&"open_core_capabilities")
		):
			var caps: PackedStringArray = obj.call(&"open_core_capabilities")
			var ok := true
			for req in OPEN_CORE_CAPS:
				if not caps.has(req):
					ok = false
					break
			if ok:
				_open_core_inst = obj
	var out := _open_core_inst
	_open_core_mutex.unlock()
	return out


## Native GroundZoneMaps.zone_region (empty when unavailable or refused).
static func open_zone_region(
	plan: Dictionary,
	out: Rect2i,
	slots: PackedByteArray,
	density: PackedByteArray,
	weights: PackedByteArray,
	wet: PackedByteArray,
	local_weights: bool,
	allow_threads: bool
) -> PackedByteArray:
	var inst := _open_core()
	if inst == null:
		return PackedByteArray()
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return inst.call(
		&"open_zone_region", plan, out, slots, density, weights, wet, local_weights, allow_threads
	)


## Native GroundZoneMaps.char_region (empty when unavailable or refused).
static func open_char_region(
	plan: Dictionary,
	out: Rect2i,
	weights: PackedByteArray,
	local_weights: bool,
	allow_threads: bool
) -> PackedByteArray:
	var inst := _open_core()
	if inst == null:
		return PackedByteArray()
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return inst.call(&"open_char_region", plan, out, weights, local_weights, allow_threads)


## Native GroundZoneMaps.biome_region (empty when unavailable or refused).
static func open_biome_region(
	plan: Dictionary,
	out: Rect2i,
	slots: PackedByteArray,
	density: PackedByteArray,
	allow_threads: bool
) -> PackedByteArray:
	var inst := _open_core()
	if inst == null:
		return PackedByteArray()
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return inst.call(&"open_biome_region", plan, out, slots, density, allow_threads)


## Native compact sub-rect slicer for GroundZoneMaps.update_async snapshots (empty if unavailable).
static func open_slice_zone_inputs(
	sx: int,
	sz: int,
	src: Rect2i,
	slots: PackedByteArray,
	density: PackedByteArray,
	weights: PackedByteArray,
	wet: PackedByteArray
) -> Dictionary:
	var inst := _open_core()
	if inst == null:
		return {}
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return inst.call(&"open_slice_zone_inputs", sx, sz, src, slots, density, weights, wet)


## Native NewMap.paint_starting_cover ({slots, density} or empty when unavailable).
static func open_paint_starting_cover(params: Dictionary) -> Dictionary:
	var inst := _open_core()
	if inst == null:
		return {}
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return inst.call(&"open_paint_starting_cover", params)


## Native LandformPlacement.paint_sparse (mutates `surface_weights` in place; false if unavailable).
static func open_paint_sparse(
	params: Dictionary, biome_density: PackedByteArray, surface_weights: PackedByteArray
) -> bool:
	var inst := _open_core()
	if inst == null:
		return false
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return bool(inst.call(&"open_paint_sparse", params, biome_density, surface_weights))


## Native LandformPlacement.paint_open (mutates `surface_weights` in place; false if unavailable).
static func open_paint_open(params: Dictionary, surface_weights: PackedByteArray) -> bool:
	var inst := _open_core()
	if inst == null:
		return false
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return bool(inst.call(&"open_paint_open", params, surface_weights))


## Native StartingLandform.paint_line (mutates `surface_weights` in place; -1 if unavailable).
static func open_paint_line(params: Dictionary, surface_weights: PackedByteArray) -> int:
	var inst := _open_core()
	if inst == null:
		return -1
	# By name: TerraDerive is the native class, which has no GDScript class to name.
	return int(inst.call(&"open_paint_line", params, surface_weights))


## True for a river kind (the generators' course or the drawn line).
static func is_river(kind: int) -> bool:
	return kind == RIVER or kind == RIVER_DRAWN


## True for a pond kind (the generators' outline or the brush's dabs).
static func is_pond(kind: int) -> bool:
	return kind == POND or kind == POND_DABS


## True for any water kind (a river or a pond).
static func is_water(kind: int) -> bool:
	return is_river(kind) or is_pond(kind)


## The derive grid of a map document: {"size": Vector2i samples per axis, "extent": Vector2
## meters}. Each axis has 2 (n - 1) + 1 samples, so the step is half the document's.
static func grid_for(doc: MapDocument) -> Dictionary:
	var n := Vector2i(doc.samples_x(), doc.samples_z())
	return {"size": Vector2i(2 * (n.x - 1) + 1, 2 * (n.y - 1) + 1), "extent": doc.extent_m()}


## A TerraDerive on the grid of `doc` with the ground rules set and no primitives, or null when
## the library is not built.
static func make_derive(doc: MapDocument) -> TerraDeriveFace:
	var gd := grid_for(doc)
	return make_derive_grid(gd["size"], gd["extent"])


## A TerraDerive on a `size` grid over a map of `extent` meters (tests and probes), behind its
## typed face, or null.
static func make_derive_grid(size: Vector2i, extent: Vector2) -> TerraDeriveFace:
	if not native_available() or not ClassDB.class_exists(CLASS_NAME):
		return null
	var n := TerraDeriveFace.new(ClassDB.instantiate(CLASS_NAME))
	derives_made += 1
	n.setup(size.x, size.y, extent)
	n.set_rules(load_rules())
	return n


## The whole-map inputs of the derive's Painted stages for `doc`
## (docs/systems/terraform.md "The stage chain"), as TerraDerive.set_painted_plan reads them: the
## document grid's step and extent, the rule fields' constants (TerrainRules), the zone map's plan
## (GroundZoneMaps.plan; the zone stage runs only for a map without biomes) and the skirt's fall
## and ring distances (TerrainMeshBuilder.skirt_vertex's, with AuthoredTerrain's width and fade).
## Every value is the one the game's own pass computes, so the stages' bytes are the game's.
static func painted_plan(doc: MapDocument) -> Dictionary:
	var step := doc.sample_step()
	var zone := GroundZoneMaps.plan(doc)
	var base: Vector4 = zone["base"]
	# Loaded by path, as TerrainMeshBuilder does: naming AuthoredTerrain would put the terrain node
	# on this class's graph.
	var terrain: Variant = load("res://scenes/terrain/authored_terrain.gd")
	var width: float = terrain.skirt_width_m()
	var fade: float = terrain.SKIRT_FADE_M
	var rings := PackedFloat64Array()
	for ring in TerrainMeshBuilder.SKIRT_RINGS + 1:
		rings.append(
			(
				width
				* pow(
					float(ring) / TerrainMeshBuilder.SKIRT_RINGS,
					TerrainMeshBuilder.SKIRT_RING_SPACING_POWER
				)
			)
		)
	return {
		"step": step,
		"extent": doc.extent_m(),
		"rule_r": TerrainRules.radius_samples(minf(step.x, step.y)),
		"start_cos": TerrainRules.cliff_start_cos(),
		"end_cos": TerrainRules.cliff_end_cos(),
		"zone": not zone["has_biomes"],
		"base": PackedFloat32Array([base.x, base.y, base.z, base.w]),
		"channel": zone["surface_channel"],
		"target": zone["surface_target"],
		"char": zone["surface_char"],
		"skirt_fall": fade if fade > 0.0 else width,
		"skirt_rings": rings,
	}


## Turns on the Painted stages of `derive` for `doc` (its plan). The next derive runs them over the
## whole map, the wet dressing among them; false when the derive refuses the plan.
static func set_painted(derive: TerraDeriveFace, doc: MapDocument) -> bool:
	return derive.set_painted_plan(painted_plan(doc))


## The ground table from ground_rules.json, packed as TerraDerive.set_rules reads it: per row
## [class, term count, (field, lo, hi, soft) per term, wet channel]; class -1 is the painted
## surface, a null bound is unbounded, and the wet channel is the row's class's "wet" key
## (WET_CHANNELS; 0 for none).
static func load_rules() -> Array:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(RULES_PATH))
	if not data is Dictionary:
		push_warning("TerraCore: %s is not a JSON object" % RULES_PATH)
		return []
	var classes: Array = []
	var wet: Array = []
	for c: Dictionary in data.get("classes", []):
		classes.append(c.get("name", ""))
		wet.append(WET_CHANNELS.get(c.get("wet", ""), 0))
	var rows: Array = []
	for row: Dictionary in data.get("rows", []):
		var cls: Variant = row.get("class", 0)
		var at := -1 if cls is float else classes.find(cls)
		var packed := PackedFloat32Array([float(at)])
		var terms: Array = row.get("terms", [])
		packed.append(float(terms.size()))
		for t: Array in terms:
			packed.append(float(FIELDS[t[0]]))
			packed.append(-1e9 if t[1] == null else float(t[1]))
			packed.append(1e9 if t[2] == null else float(t[2]))
			packed.append(float(t[3]))
		packed.append(float(wet[at]) if at >= 0 else 0.0)
		rows.append(packed)
	return rows


## The class names of the ground table, in the order the control bytes index them.
static func class_names() -> PackedStringArray:
	var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(RULES_PATH))
	var out := PackedStringArray()
	if data is Dictionary:
		for c: Dictionary in data.get("classes", []):
			out.append(String(c.get("name", "")))
	return out
