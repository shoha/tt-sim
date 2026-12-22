# gdlint:disable=max-public-methods
class_name TerraDeriveFace
extends RefCounted
## The typed GDScript face of the native TerraDerive (native/src/terra_derive.h): one method per
## native method, same name, typed arguments and return, each a one-line forward. The native header
## documents each method in full; the comments here say what to expect.
##
## TerraDerive lives in the GDExtension, which may be absent (a fresh clone before the build, a
## version mismatch), so no script can name the class: a script that did would fail to parse. This
## class is the one place that calls it by string (docs/systems/lazy_loading.md, pattern 3), and it
## parses with or without the library. Everything else holds a TerraDeriveFace, so a reader sees
## what the derive offers, what each call takes and returns, and a misspelt method is a parse
## error instead of a failure at run time. TerraCore.make_derive_grid() makes one.
##
## The face holds the native object and nothing else: no state, no caching, no defaults of its own,
## so a call through it behaves exactly as the native call does, on whichever thread makes it.
## Every method the derive gains in C++ gets a method here.

## The native TerraDerive.
var _d: Object = null


func _init(native: Object) -> void:
	_d = native


## The native library's version string (TerraCore.NATIVE_VERSION when the library is current).
func version() -> String:
	return _d.call(&"version")


## Allocates a `w` by `h` sample grid over a map of `extent` meters, centered on the origin, and
## forgets the document.
func setup(w: int, h: int, extent: Vector2) -> void:
	_d.call(&"setup", w, h, extent)


## Worker threads beside the caller (0: every stage runs on the caller); the bits never depend on
## it. Set by tests: the determinism check across thread counts.
func set_threads(n: int) -> void:
	_d.call(&"set_threads", n)


## Adds or replaces primitive `id` of kind `type` from its float layout `data`; false, and nothing
## changed, when the kind is not registered.
func set_prim(id: int, type: int, data: PackedFloat32Array) -> bool:
	return _d.call(&"set_prim", id, type, data)


## Appends whole dabs `data` to primitive `id`; only the new dabs' bounds are dirtied.
func append_dabs(id: int, data: PackedFloat32Array) -> void:
	_d.call(&"append_dabs", id, data)


## Removes primitive `id`.
func remove_prim(id: int) -> void:
	_d.call(&"remove_prim", id)


## Removes every primitive.
func clear_prims() -> void:
	_d.call(&"clear_prims")


## Sets the ground rule table (TerraCore.load_rules()).
func set_rules(rows: Array) -> void:
	_d.call(&"set_rules", rows)


## Re-derives what the pending edits dirtied, on the calling thread; returns the report ("usec"
## per stage, "h2_rect" the derive samples that changed, ...).
func derive() -> Dictionary:
	return _d.call(&"derive")


## Every stage over the whole map (a first load without a cache), on the calling thread.
func derive_full() -> Dictionary:
	return _d.call(&"derive_full")


## derive() on the derive's own thread; poll is_busy(), then take_result().
func derive_async() -> void:
	_d.call(&"derive_async")


## True while the derive's own thread runs.
func is_busy() -> bool:
	return _d.call(&"is_busy")


## The async derive's report once it has finished (the thread is joined), else {}.
func take_result() -> Dictionary:
	return _d.call(&"take_result")


## A held frame's mode: while on, derive() defers the stages whose row says so. Returns true while
## a deferred region waits.
func set_held(on: bool) -> bool:
	return _d.call(&"set_held", on)


## Turns the Painted stages on from `plan` (TerraCore.painted_plan()); false when it is refused.
func set_painted_plan(plan: Dictionary) -> bool:
	return _d.call(&"set_painted_plan", plan)


## Folds the run of compose primitives `ids` into sculpt rasters, one per tile the run changed;
## empty when an async derive runs or `ids` is not such a run.
func consolidate(ids: PackedInt32Array) -> Array:
	return _d.call(&"consolidate", ids)


## A tile's collision heights over every `stride`-th sample ({"w", "d", "heights", "min", "max",
## "step"}). Read by tests.
func tile_collision(tile: int, stride: int) -> Dictionary:
	return _d.call(&"tile_collision", tile, stride)


## The grid: {"w", "h", "step": Vector2, "origin": Vector2}.
func grid() -> Dictionary:
	return _d.call(&"grid")


## Tiles per row.
func tiles_x() -> int:
	return _d.call(&"tiles_x")


## Tiles per column.
func tiles_y() -> int:
	return _d.call(&"tiles_y")


## One tile layer of tile `tile` (`kind` selects the layer; the native header lists them).
func tile_bytes(tile: int, kind: int) -> PackedByteArray:
	return _d.call(&"tile_bytes", tile, kind)


## True when tile `tile` holds water.
func tile_has_water(tile: int) -> bool:
	return _d.call(&"tile_has_water", tile)


## A tile's height range over every `stride`-th sample: Vector2(min, max).
func tile_range(tile: int, stride: int) -> Vector2:
	return _d.call(&"tile_range", tile, stride)


## The derived ground height at world (x, z).
func height_at(x: float, z: float) -> float:
	return _d.call(&"height_at", x, z)


## The derived water level at world (x, z).
func water_at(x: float, z: float) -> float:
	return _d.call(&"water_at", x, z)


## True when derive sample nearest world (x, z) is masked as a terrain hole.
func hole_at(x: float, z: float) -> bool:
	return _d.call(&"hole_at", x, z)


## The first ground hit along a ray: {"hit": bool, "pos": Vector3}.
func raycast(from: Vector3, dir: Vector3, max_dist: float) -> Dictionary:
	return _d.call(&"raycast", from, dir, max_dist)


## Fall records, 7 floats each: x, z, tx, tz, top, bottom, width.
func falls() -> PackedFloat32Array:
	return _d.call(&"falls")


## Per wall {"id", "height", "thick", "pts"}.
func walls() -> Array:
	return _d.call(&"walls")


## FNV-1a digests of every derived array and record list, by name.
func digests() -> Dictionary:
	return _d.call(&"digests")


## The checked digests of the settled derive (hashed on the derive's thread as it settled).
func checked_digests() -> Dictionary:
	return _d.call(&"checked_digests")


## Counters of where the checked hashes ran (tests).
func hash_stats() -> Dictionary:
	return _d.call(&"hash_stats")


## Bytes the derive holds.
func memory_bytes() -> int:
	return _d.call(&"memory_bytes")


## Frees sculpting-only intermediate arrays in Play mode (returns bytes reclaimed); subsequent
## derive() calls lazily re-allocate and re-seed all stages.
func release_intermediates() -> int:
	return _d.call(&"release_intermediates")


## True while sculpting/intermediate arrays are resident (false after release_intermediates()).
func has_intermediates() -> bool:
	return _d.call(&"has_intermediates")


## Re-allocates and re-derives all intermediate arrays when released; true when resident.
func restore_intermediates() -> bool:
	return _d.call(&"restore_intermediates")


## The water bodies as solved: {"rivers": [...], "ponds": [...]}.
func water_records() -> Dictionary:
	return _d.call(&"water_records")


## The stage table in run order.
func stages() -> Array:
	return _d.call(&"stages")


## Every array the stages name.
func arrays() -> Array:
	return _d.call(&"arrays")


## A per-sample array's whole-map bytes, row-major (empty for an input, a record or a bad name).
## Read by tests.
func array_bytes(name: String) -> PackedByteArray:
	return _d.call(&"array_bytes", name)


## The kind registry, sorted by id.
func kinds() -> Array:
	return _d.call(&"kinds")


## Ids registered twice when the library loaded (0 in a sound build). Read by tests.
func kind_conflicts() -> int:
	return _d.call(&"kind_conflicts")


## The world box a primitive of `kind` with `data` can change; empty for the whole map. Read by
## tests.
func kind_bounds(kind: int, data: PackedFloat32Array) -> Rect2:
	return _d.call(&"kind_bounds", kind, data)


## The kind table built from the registry's kinds taken in `order` (tests).
func debug_kinds_in_order(order: PackedInt32Array) -> Array:
	return _d.call(&"debug_kinds_in_order", order)


## Sets one sample of a per-sample array outside the chain and marks it changed (tests).
func debug_set_sample(name: String, i: int, j: int, value: float, dirty_all: bool) -> void:
	_d.call(&"debug_set_sample", name, i, j, value, dirty_all)


## H2 at the map document's samples (MapDocument.heights), the whole array.
func doc_heights() -> PackedFloat32Array:
	return _d.call(&"doc_heights")


## Hole mask at the map document's samples (1 byte per sample, 0 solid / 1 hole).
func doc_holes() -> PackedByteArray:
	return _d.call(&"doc_holes")


## Compact 1-bit-per-document-sample hole bitset ((dw * dh + 7) / 8 bytes; empty when no holes).
func doc_hole_bits() -> PackedByteArray:
	return _d.call(&"doc_hole_bits")


## H2 over document rect `rect` compared bit for bit with `heights` (`doc_w` samples a row):
## {"rect": the tight rect that differs, "values"}.
func doc_heights_diff(heights: PackedFloat32Array, doc_w: int, rect: Rect2i) -> Dictionary:
	return _d.call(&"doc_heights_diff", heights, doc_w, rect)


## The paint planes over document rect `rect` (empty: the whole map).
func doc_surfaces(rect: Rect2i) -> PackedByteArray:
	return _d.call(&"doc_surfaces", rect)


## Writes document-grid array `name` into `target` IN PLACE over `rect` (empty: the whole map) and
## returns the tight rect of the samples that changed.
func write_doc(name: String, rect: Rect2i, target: Variant) -> Rect2i:
	return _d.call(&"write_doc", name, rect, target)


## Takes `heights` into `target` in place over `rect` where they differ by more than `eps` meters;
## returns the tight rect that changed. Reads nothing of the derive.
func doc_moved(rect: Rect2i, columns: int, heights: Variant, target: Variant, eps: float) -> Rect2i:
	return _d.call(&"doc_moved", rect, columns, heights, target, eps)


## The water level WL at the map document's samples, the whole array.
func doc_water() -> PackedFloat32Array:
	return _d.call(&"doc_water")


## The water field's per-sample arrays over `rect` from `rivers` and the constants `c` (copies).
## Reads nothing of the derive, so it runs on any thread.
func water_fill(rect: Rect2i, rivers: Array, c: Dictionary) -> Dictionary:
	return _d.call(&"water_fill", rect, rivers, c)


## The Painted array `name` over document rect `rect` (empty: the whole map).
func painted_bytes(name: String, rect: Rect2i) -> PackedByteArray:
	return _d.call(&"painted_bytes", name, rect)


## The rule fields over document rect `rect`: {"rect", "curvature", "steep"}. Read by tests.
func painted_fields(rect: Rect2i) -> Dictionary:
	return _d.call(&"painted_fields", rect)


## The skirt's vertex mirror: {"count", "positions", "normals"}.
func painted_skirt() -> Dictionary:
	return _d.call(&"painted_skirt")


## The river course (x, z pairs) of a river primitive of `kind` with `data`.
func river_course(kind: int, data: PackedFloat32Array) -> PackedFloat32Array:
	return _d.call(&"river_course", kind, data)


## The snapped line and its falls for pen points `pts` of half width `hw` over this derive's ground.
## Read by tests.
func snap_preview(pts: PackedFloat32Array, hw: float) -> Dictionary:
	return _d.call(&"snap_preview", pts, hw)


## The dabbed ponds' rim build and kept-raster update of the last derive, in microseconds. Read
## by tests.
func dab_pond_us() -> Vector2:
	return _d.call(&"dab_pond_us")


## The carve's level line `x` meters past a fall's lip. Read by tests: the native profile.
func fall_level(x: float, top: float, bottom: float, depth: float) -> float:
	return _d.call(&"fall_level", x, top, bottom, depth)
