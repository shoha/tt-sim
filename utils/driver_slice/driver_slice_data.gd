class_name DriverSliceData
extends RefCounted

## The driver slice's exported data (tools/character_pipeline/export_slice.py,
## docs/systems/characters.md): one invisible driver body, the operators, the bound garments and
## accents, and the clips as kit-frame world deltas. Read once per session (load_default) and
## shared by every figure DriverSliceFigure builds. Spike code on the driver-slice branch, not a
## shipped system.
##
## Frame: meters, Y up, +Z the figure's front, +X its left, floor at y = 0. Arrays are stored as
## little-endian .bin files named in slice.json's `files`, with their shapes.

const DEFAULT_ROOT := "res://assets/driver_slice"

static var _default: DriverSliceData = null

var index: Dictionary = {}
var bones: PackedStringArray = PackedStringArray()
var parents: PackedInt32Array = PackedInt32Array()
var groups: PackedStringArray = PackedStringArray()
var bone_index: Dictionary = {}
## Driver rest: vertices, faces (flat, 3 per triangle), bone heads and tails.
var drv_v: PackedVector3Array = PackedVector3Array()
var drv_f: PackedInt32Array = PackedInt32Array()
var drv_h: PackedVector3Array = PackedVector3Array()
var drv_t: PackedVector3Array = PackedVector3Array()
## Six skin weights per driver vertex (flat).
var drv_wi: PackedInt32Array = PackedInt32Array()
var drv_ww: PackedFloat32Array = PackedFloat32Array()
var drv_dom_region: PackedInt32Array = PackedInt32Array()
var drv_tri_hide: PackedByteArray = PackedByteArray()
var root := DEFAULT_ROOT
## Figures' derived data shared by every figure built from this slice, by key (the skin pull's
## weights per outfit: DriverSliceFigure._pulled).
var derived: Dictionary = {}
var _cache: Dictionary = {}


static func load_default() -> DriverSliceData:
	if _default == null:
		_default = DriverSliceData.new()
		if not _default.read(DEFAULT_ROOT):
			_default = null
	return _default


func read(at: String) -> bool:
	root = at
	var text := FileAccess.get_file_as_string(root.path_join("slice.json"))
	if text.is_empty():
		push_error("DriverSliceData: no slice.json under %s" % root)
		return false
	index = JSON.parse_string(text)
	for b in index["bones"]:
		bone_index[String(b)] = bones.size()
		bones.append(String(b))
	for p in index["parents"]:
		parents.append(int(p))
	for g in index["groups"]:
		groups.append(String(g))
	for i in bones.size():
		if parents[i] >= i:
			push_error("DriverSliceData: bone %s's parent comes after it" % bones[i])
			return false
	drv_v = vec3("drv_V")
	drv_f = ints("drv_F")
	drv_h = vec3("drv_H")
	drv_t = vec3("drv_T")
	drv_wi = ints("drv_wi")
	drv_ww = floats("drv_ww")
	drv_dom_region = ints("drv_dom_region")
	drv_tri_hide = raw("drv_tri_hide")
	return not drv_v.is_empty()


## Arrays are read from disk once and kept (`_cache`, by name and type): every figure reads the
## same operators and bindings. Packed arrays are copied on write, so a caller cannot change the
## cached one.
func raw(name: String) -> PackedByteArray:
	return _cached("b:" + name, func() -> Variant: return _read(name))


func floats(name: String) -> PackedFloat32Array:
	return _cached("f:" + name, func() -> Variant: return _read(name).to_float32_array())


func ints(name: String) -> PackedInt32Array:
	return _cached("i:" + name, func() -> Variant: return _read(name).to_int32_array())


func vec3(name: String) -> PackedVector3Array:
	return _cached("v:" + name, func() -> Variant: return _to_vec3(_read(name)))


## A sparse operator stored as rows, cols, vals under `prefix` (`lap`, `op`).
func sparse(prefix: String) -> Array:
	return [ints(prefix + "_r"), ints(prefix + "_c"), floats(prefix + "_v")]


func _read(name: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(root.path_join(name + ".bin"))


func _cached(key: String, make: Callable) -> Variant:
	if not _cache.has(key):
		_cache[key] = make.call()
	return _cache[key]


static func _to_vec3(bytes: PackedByteArray) -> PackedVector3Array:
	var f := bytes.to_float32_array()
	var out := PackedVector3Array()
	out.resize(f.size() / 3)
	for i in out.size():
		out[i] = Vector3(f[3 * i], f[3 * i + 1], f[3 * i + 2])
	return out


## out[r] += v * x[c], for an operator from sparse() with `n_out` rows.
static func apply(op: Array, x: PackedVector3Array, n_out: int) -> PackedVector3Array:
	var rows: PackedInt32Array = op[0]
	var cols: PackedInt32Array = op[1]
	var vals: PackedFloat32Array = op[2]
	var out := PackedVector3Array()
	out.resize(n_out)
	for k in rows.size():
		out[rows[k]] += x[cols[k]] * vals[k]
	return out


## The accents a figure with these options draws: head parts of `head_style` (default round),
## and every part without a style.
func accents_for(opts: Dictionary) -> Array:
	var style := String(opts.get("head_style", "round"))
	var out := []
	for a in index["accents"]:
		if not a.has("style") or String(a["style"]) == style:
			out.append(a)
	return out


## An accent's rest vertices (neutral frame) under these options: mittens and thumbs scaled by
## `mitten_scale` about their mitten's center.
func accent_rest(a: Dictionary, opts: Dictionary) -> PackedVector3Array:
	var pts := vec3(String(a["key"]) + "_V")
	var scale := float(opts.get("mitten_scale", 1.0))
	var name := String(a["name"])
	if scale == 1.0 or not (name.begins_with("mitten_") or name.begins_with("thumb_")):
		return pts
	var center := mitten_center(name.right(1))
	var out := PackedVector3Array()
	out.resize(pts.size())
	for i in pts.size():
		out[i] = center + (pts[i] - center) * scale
	return out


## The rest center of the mitten on side `side` ("l" or "r").
func mitten_center(side: String) -> Vector3:
	for a in index["accents"]:
		if String(a["name"]) == "mitten_" + side:
			var pts := vec3(String(a["key"]) + "_V")
			var c := Vector3.ZERO
			for p in pts:
				c += p
			return c / float(pts.size())
	return Vector3.ZERO


func region_name(i: int) -> String:
	return String(index["regions"][i])
