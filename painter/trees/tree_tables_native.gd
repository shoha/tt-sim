class_name PainterTreeTablesNative
extends RefCounted
## The native tree-tables builder's one door (native/src/tree_tables_core.{h,cpp} via
## TTTreeTablesNative). Discovered by ClassDB so every script still parses where the native
## library is absent, and strictly validates version() against EXPECTED_VERSION so a stale
## binary falls back cleanly to exact GDScript (PainterTreeRows.tables_gdscript).
## Thread-safe: called from WorkerThreadPool tasks in PainterTreeTables.

const CLASS_NAME := "TTTreeTablesNative"
const EXPECTED_VERSION := "tttrees 1 tables conifer_variants"

## Test switches (registered in PainterStateReset.switches).
static var force_gdscript := false
static var version_override_for_tests := ""

static var _mutex := Mutex.new()
static var _native: Object = null
static var _checked := false
static var _species_map: Dictionary = {}
static var _species_has_variants := PackedByteArray()
static var _role_table := PackedInt32Array()
static var _variant_count := 0


## Whether the native class is registered in ClassDB.
static func available() -> bool:
	return ClassDB.class_exists(CLASS_NAME)


## The loaded library's version string, or "" when unavailable.
static func version() -> String:
	if not version_override_for_tests.is_empty():
		return version_override_for_tests
	var inst := _instance()
	return String(inst.call("version")) if inst != null else ""


## Whether the native builder is loaded, unforced, and matches EXPECTED_VERSION.
static func active() -> bool:
	if force_gdscript:
		return false
	return version() == EXPECTED_VERSION


## Builds the row map and occluder table from PainterTrees.trees via native C++17 core, or
## returns {} when unavailable / version-mismatched (caller falls back to GDScript).
static func build_tables_from_trees(
	trees: Dictionary, lines: int, map_w: int, near_m: float
) -> Dictionary:
	if not active():
		return {}
	var inst := _instance()
	if inst == null:
		return {}
	var meta := _species_meta()
	var out: Dictionary = inst.call(
		"build_tables_from_trees",
		trees,
		lines,
		map_w,
		near_m,
		meta["species_map"],
		meta["species_has_variants"],
		meta["role_table"],
		int(meta["variant_count"])
	)
	return out


## Direct flat-array entry point (tests and packed callers), or {} when unavailable.
static func build_tables(args: Dictionary) -> Dictionary:
	if not active():
		return {}
	var inst := _instance()
	if inst == null:
		return {}
	return inst.call("build_tables", args) as Dictionary


## Clears cached species/role lookup metadata (tests).
static func clear_cache() -> void:
	_mutex.lock()
	_species_map.clear()
	_species_has_variants = PackedByteArray()
	_role_table = PackedInt32Array()
	_variant_count = 0
	_mutex.unlock()


## Pre-populates the species/role lookup tables on the main thread before worker passes run.
static func warm_cache() -> void:
	_species_meta()


static func _instance() -> Object:
	_mutex.lock()
	if not _checked:
		_checked = true
		if ClassDB.class_exists(CLASS_NAME):
			_native = ClassDB.instantiate(CLASS_NAME)
	var inst := _native
	_mutex.unlock()
	return inst


static func _species_meta() -> Dictionary:
	_mutex.lock()
	if _variant_count > 0:
		var cached := {
			"species_map": _species_map,
			"species_has_variants": _species_has_variants,
			"role_table": _role_table,
			"variant_count": _variant_count,
		}
		_mutex.unlock()
		return cached
	var all_species: Array[String] = PainterTreeSpecies.names() + PainterTreeSpecies.BUSHES
	var vcount := PainterConiferVariants.count()
	var sp_map := {}
	var has_var := PackedByteArray()
	has_var.resize(all_species.size())
	var roles := PackedInt32Array()
	roles.resize(all_species.size() * vcount * PainterTreeTones.ROLE_NAMES.size())
	for si in all_species.size():
		var sp := all_species[si]
		sp_map[sp] = si
		has_var[si] = 1 if PainterTreeTones.has_variants(sp) else 0
		for v in vcount:
			var line := PainterTreeTones.role_rows(sp, v)
			var base := (si * vcount + v) * PainterTreeTones.ROLE_NAMES.size()
			for r in line.size():
				roles[base + r] = line[r]
	_species_map = sp_map
	_species_has_variants = has_var
	_role_table = roles
	_variant_count = vcount
	var out := {
		"species_map": _species_map,
		"species_has_variants": _species_has_variants,
		"role_table": _role_table,
		"variant_count": _variant_count,
	}
	_mutex.unlock()
	return out
