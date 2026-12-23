class_name PainterMannerNative
extends RefCounted

## The native manner-mesh builder's one door (native/src/manner_mesh_core.{h,cpp} via
## TTMannerNative). Discovered by ClassDB so every script still parses where the native library
## is absent, and strictly validates version() against EXPECTED_VERSION so a stale binary falls
## back cleanly to exact GDScript (PainterMannerMesh.build_gdscript / collider_gdscript).
## Thread-safe: called from WorkerThreadPool tasks in PainterMannerHost.

const CLASS_NAME := "TTMannerNative"
const EXPECTED_VERSION := "ttmanner 2 fit_batch flush mesh_build collider"

## Test switches (registered in PainterStateReset.switches).
static var force_gdscript := false
static var version_override_for_tests := ""

static var _mutex := Mutex.new()
static var _native: Object = null
static var _checked := false


## Whether TTMannerNative is registered in ClassDB.
static func available() -> bool:
	return ClassDB.class_exists(CLASS_NAME)


## The loaded library's version string, or "" when unavailable.
static func version() -> String:
	if not version_override_for_tests.is_empty():
		return version_override_for_tests
	var inst := _instance()
	return String(inst.call("version")) if inst != null else ""


## Whether the native mesh builder is loaded, unforced, and matches EXPECTED_VERSION.
static func active() -> bool:
	if force_gdscript:
		return false
	return version() == EXPECTED_VERSION


## Runs PainterMannerMesh.build() in pure C++17, or returns {} when unavailable /
## version-mismatched so the caller falls back to GDScript.
static func build_mesh(
	arrays: Array,
	tags: PackedInt32Array,
	table: PackedStringArray,
	records: Dictionary,
	opts: Dictionary
) -> Dictionary:
	if not active():
		return {}
	var inst := _instance()
	if inst == null or not inst.has_method("build_mesh"):
		return {}
	var out: Variant = inst.call("build_mesh", arrays, tags, table, records, opts)
	return out as Dictionary if out is Dictionary else {}


## Runs PainterMannerMesh.collider() in pure C++17, or returns null when unavailable /
## version-mismatched so the caller falls back to GDScript.
static func build_collider(faces: PackedVector3Array, opts: Dictionary) -> Variant:
	if not active():
		return null
	var inst := _instance()
	if inst == null or not inst.has_method("build_collider"):
		return null
	return inst.call("build_collider", faces, opts)


static func _instance() -> Object:
	_mutex.lock()
	if not _checked:
		_checked = true
		if ClassDB.class_exists(CLASS_NAME):
			_native = ClassDB.instantiate(CLASS_NAME)
	var inst := _native
	_mutex.unlock()
	return inst
