class_name Mpfb2AsyncLod
extends RefCounted

## Asynchronous WorkerThreadPool coordinator for MPFB2 tabletop `LOD1` mesh simplification.
##
## Eliminates the 54–62 ms synchronous main-thread hitch on the first tabletop LOD step of
## unseen distinct recipes:
## - Main thread passes pre-built CPU surface arrays directly (falling back to
##   `surface_get_arrays(0)` only if CPU arrays were not supplied) and submits
##   a pure-CPU decimation + compaction job to `WorkerThreadPool.add_task()` (worker thread
##   touches ONLY plain `Array` / `Packed*Array` data and a local `ImporterMesh` — never
##   `SceneTree`, `Node`, or `RenderingServer`).
## - Concurrent requests for the same `lod_key` deduplicate into ONE background task and
##   deliver the built `ArrayMesh` to every still-alive waiter upon completion.
## - Main thread polls `SceneTree.process_frame` ONLY while tasks are in flight, constructs
##   the final `ArrayMesh`, caches it in `Mpfb2AssetCache`, and hot-swaps smoothly while
##   `LOD0` stayed visible throughout.
## - `flush_pending()` waits deterministically for tests; `cancel_and_drain()` joins all
##   in-flight tasks cleanly on map unload / cache teardown (`0` thread leaks or warnings).

const PENDING_CPU_ARRAYS_MAX := 48

static var _in_flight: Dictionary = {}  # lod_key -> {"task_id", "job", "src_mesh", "waiters"}
static var _pending_cpu_arrays: Dictionary = {}  # mesh_id -> {"ref": WeakRef, "arrays": Array}
static var _polling := false
static var _stats_started := 0
static var _stats_deduped := 0
static var _stats_completed := 0
static var _stats_readbacks := 0


## Registers already-constructed CPU surface arrays for `mesh` so the initial async `LOD1`
## request avoids a synchronous Metal/Vulkan GPU->CPU `surface_get_arrays(0)` readback.
## Popped immediately on first `request_lod1()`, bounded in size, and cleared on drain.
static func register_cpu_arrays(mesh: ArrayMesh, arrays: Array) -> void:
	if mesh == null or arrays.is_empty():
		return
	var mid := mesh.get_instance_id()
	if _pending_cpu_arrays.has(mid):
		_pending_cpu_arrays.erase(mid)
	_pending_cpu_arrays[mid] = {"ref": weakref(mesh), "arrays": arrays}
	if _pending_cpu_arrays.size() > PENDING_CPU_ARRAYS_MAX:
		_prune_pending_cpu_arrays()


## Requests tabletop `LOD1` for `lod_key` asynchronously.
## Returns the cached (or trivially unchanged) `ArrayMesh` immediately on hit, or `null`
## when queued onto `WorkerThreadPool` (invoking `waiter.call(lod1_mesh)` on the main thread
## once ready; caller keeps `LOD0` rendered seamlessly in the meantime).
## Uses `cpu_arrays` (or arrays registered via `register_cpu_arrays()`) to avoid GPU readback,
## falling back to `src_mesh.surface_get_arrays(0)` only if no CPU arrays were supplied.
static func request_lod1(
	lod_key: String,
	src_mesh: ArrayMesh,
	target_tris: int,
	preserve_uv2_face: bool,
	waiter: Callable,
	cpu_arrays: Array = []
) -> ArrayMesh:
	if src_mesh == null:
		return null
	var cached := Mpfb2AssetCache.get_cached_lod1_mesh(lod_key)
	if cached != null:
		_take_cpu_arrays(src_mesh)
		return cached
	if _in_flight.has(lod_key):
		_stats_deduped += 1
		if waiter.is_valid():
			((_in_flight[lod_key] as Dictionary)["waiters"] as Array).append(waiter)
		return null
	if src_mesh.get_surface_count() == 0:
		return src_mesh

	var registered := _take_cpu_arrays(src_mesh)
	var src_arr: Array = cpu_arrays if not cpu_arrays.is_empty() else registered
	if src_arr.is_empty():
		_stats_readbacks += 1
		src_arr = src_mesh.surface_get_arrays(0)
	if src_arr.is_empty():
		return src_mesh
	var idx_v: Variant = src_arr[Mesh.ARRAY_INDEX]
	if not (idx_v is PackedInt32Array):
		return src_mesh
	var orig_tris := (idx_v as PackedInt32Array).size() / 3
	if orig_tris <= target_tris or orig_tris < 120:
		Mpfb2AssetCache.store_cached_lod1_mesh(lod_key, src_mesh)
		return src_mesh

	var job := {
		"src_arr": src_arr,
		"target_tris": target_tris,
		"preserve_uv2_face": preserve_uv2_face,
		"result": {},
	}
	var task_id := WorkerThreadPool.add_task(_worker_build_lod1.bind(job), false, "mpfb2_lod1")
	var waiters: Array = []
	if waiter.is_valid():
		waiters.append(waiter)
	_in_flight[lod_key] = {
		"task_id": task_id,
		"job": job,
		"src_mesh": src_mesh,
		"waiters": waiters,
	}
	_stats_started += 1
	_ensure_polling()
	return null


## Polls any finished worker tasks on the main thread right now; returns number completed.
static func poll() -> int:
	if _in_flight.is_empty():
		_stop_polling()
		return 0
	var done_keys: Array[String] = []
	for key_v in _in_flight.keys():
		var key := String(key_v)
		var entry := _in_flight[key] as Dictionary
		if WorkerThreadPool.is_task_completed(int(entry["task_id"])):
			done_keys.append(key)
	for key in done_keys:
		_finish_entry(key, false)
	if _in_flight.is_empty():
		_stop_polling()
	return done_keys.size()


## Blocks cleanly on the main thread until all in-flight `LOD1` tasks finish, constructs and
## caches their `ArrayMesh`es, and delivers them to all alive waiters. Returns flushed count.
static func flush_pending() -> int:
	var flushed := 0
	while not _in_flight.is_empty():
		var keys: Array = _in_flight.keys()
		for key_v in keys:
			var key := String(key_v)
			if _in_flight.has(key):
				_finish_entry(key, false)
				flushed += 1
	_stop_polling()
	return flushed


## Waits for all in-flight tasks to finish safely without caching or swapping into torn-down
## tokens, disconnecting polling so map unload & process exit emit zero thread warnings.
static func cancel_and_drain() -> void:
	while not _in_flight.is_empty():
		var keys: Array = _in_flight.keys()
		for key_v in keys:
			var key := String(key_v)
			if _in_flight.has(key):
				_finish_entry(key, true)
	_pending_cpu_arrays.clear()
	_stop_polling()


## Resets diagnostic counters (called by `Mpfb2AssetCache.clear_caches()`).
static func reset_stats() -> void:
	_stats_started = 0
	_stats_deduped = 0
	_stats_completed = 0
	_stats_readbacks = 0


## Returns diagnostic task counters for unit tests and profiling.
static func get_stats() -> Dictionary:
	return {
		"in_flight": _in_flight.size(),
		"started": _stats_started,
		"deduped": _stats_deduped,
		"completed": _stats_completed,
		"readbacks": _stats_readbacks,
		"pending_cpu_arrays": _pending_cpu_arrays.size(),
	}


static func _take_cpu_arrays(mesh: ArrayMesh) -> Array:
	if mesh == null:
		return []
	var mid := mesh.get_instance_id()
	if not _pending_cpu_arrays.has(mid):
		return []
	var rec := _pending_cpu_arrays[mid] as Dictionary
	_pending_cpu_arrays.erase(mid)
	var ref := rec.get("ref") as WeakRef
	if ref == null or ref.get_ref() != mesh:
		return []
	return rec.get("arrays", []) as Array


static func _prune_pending_cpu_arrays() -> void:
	var dead: Array = []
	for k in _pending_cpu_arrays.keys():
		var rec := _pending_cpu_arrays[k] as Dictionary
		var ref := rec.get("ref") as WeakRef
		if ref == null or ref.get_ref() == null:
			dead.append(k)
	for k in dead:
		_pending_cpu_arrays.erase(k)
	while _pending_cpu_arrays.size() > PENDING_CPU_ARRAYS_MAX:
		_pending_cpu_arrays.erase(_pending_cpu_arrays.keys()[0])


static func _worker_build_lod1(job: Dictionary) -> void:
	job["result"] = Mpfb2MeshOptimizer.build_lod1_arrays_cpu(
		job["src_arr"] as Array, int(job["target_tris"]), bool(job["preserve_uv2_face"])
	)


static func _finish_entry(lod_key: String, discard: bool) -> void:
	var entry := _in_flight[lod_key] as Dictionary
	_in_flight.erase(lod_key)
	WorkerThreadPool.wait_for_task_completion(int(entry["task_id"]))
	if discard:
		return
	var src_mesh := entry["src_mesh"] as ArrayMesh
	var job := entry["job"] as Dictionary
	var lod1 := Mpfb2MeshOptimizer.finalize_lod1_mesh(src_mesh, job["result"] as Dictionary)
	Mpfb2AssetCache.store_cached_lod1_mesh(lod_key, lod1)
	_stats_completed += 1
	var waiters: Array = entry["waiters"]
	for w_v in waiters:
		var cb := w_v as Callable
		if cb.is_valid():
			cb.call(lod1)


static func _on_process_frame() -> void:
	poll()


static func _ensure_polling() -> void:
	if _polling:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	if not tree.process_frame.is_connected(_on_process_frame):
		tree.process_frame.connect(_on_process_frame)
	_polling = true


static func _stop_polling() -> void:
	if not _polling:
		return
	_polling = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_on_process_frame):
		tree.process_frame.disconnect(_on_process_frame)
