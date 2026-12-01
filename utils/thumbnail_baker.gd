extends Node

## The background thumbnail baker: every listed map gets a picture, so a card shows its
## placeholder only while one bakes. A screen that lists levels (the title screen's library)
## adds one as its child and calls start() with its list; the baker picks the levels that have
## no picture (pick()), renders them one at a time offscreen the way play builds them
## (LevelThumbnail.render_document_async), saves each through LevelManager.save_thumbnail and
## emits `baked`, so the screen swaps that one card's placeholder for the picture.
##
## stop() cancels the bake in flight at once (its build is freed, the level is not marked
## tried) and empties the queue: the screen calls it the moment a map starts loading for play
## or authoring or the screen changes; leaving the tree does the same. start() again resumes
## with whatever still has no picture. A level whose render fails is tried once per baker.
##
## Off unless the game is a normal run (enabled()): no user arguments after `--` (render jobs,
## GUT and tools always pass some), a real renderer, or a job that opts in by setting the
## Engine meta OPT_IN_META to true. So a render job in the main checkout never writes pictures
## into the owner's level folders. Loaded by path (TitleScreen.BAKER) to keep the map loader's
## script graph out of start-up.

## Emitted when `level_path`'s picture has been written to `thumbnail_path`.
signal baked(level_path: String, thumbnail_path: String)

## Engine meta a render job sets to true to run the baker (or false to keep it off).
const OPT_IN_META := &"tt_thumbnail_baker"

## How often a bake waiting for the player to go idle looks again.
const IDLE_POLL_S := 0.25

## Seconds after start() before the first bake, so a screen's entrance animation runs alone.
var start_delay_s: float = 1.5
## Seconds with no input (mouse, keys, pads) before each bake starts. A bake still holds the main
## thread for up to about half a second at two points (measured 2026-12-01 on the title: the
## map joining its stage, one synchronous block of up to 457 ms, and a first dressed frame of up
## to 429 ms), so it runs while nobody is moving the pointer or typing, when a held frame on a
## still screen cannot be seen.
var idle_s: float = 3.0
## func(level: LevelData, tree: SceneTree, cancelled: Callable) -> Image, a coroutine: the
## render. Tests swap in a stub.
var render: Callable = func(level: LevelData, tree: SceneTree, cancelled: Callable) -> Image:
	return await LevelThumbnail.render_document_async(level, tree, cancelled)
## The last bake's wall time in ms and the process's peak static memory after it, in MB.
var last_bake_ms: float = 0.0
var last_peak_mb: float = 0.0

var _queue: Array[Dictionary] = []
var _tried := {}
var _running := false
var _generation := 0
## When the last input event reached the baker (Time.get_ticks_msec); long ago at first.
var _last_input_ms: int = -1000000


## True when this run may bake: a real renderer, and a normal run or a job's opt-in.
static func enabled() -> bool:
	if not LevelThumbnail.can_render():
		return false
	if Engine.has_meta(OPT_IN_META):
		return bool(Engine.get_meta(OPT_IN_META))
	return OS.get_cmdline_user_args().is_empty()


## The entries of `levels` (LevelManager.get_saved_levels dictionaries) the baker would picture,
## in list order: a level of the user's own (not a bundled res:// one) with a map file named and
## no picture, and not in `tried`. Pure.
static func pick(levels: Array, tried: Dictionary = {}) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for entry: Variant in levels:
		var info := entry as Dictionary
		if info == null:
			continue
		var path := String(info.get("path", ""))
		if path == "" or path.begins_with("res://") or tried.has(path):
			continue
		if String(info.get("thumbnail", "")) != "":
			continue
		if String(info.get("map_path", "")) == "" and String(info.get("map_document", "")) == "":
			continue
		out.append(info)
	return out


## Queues the levels of `levels` that need a picture (pick()) and starts baking them, one at a
## time, unless the baker is already running (then the new queue replaces the old).
func start(levels: Array) -> void:
	_queue = pick(levels, _tried)
	if not _running and not _queue.is_empty() and is_inside_tree():
		_run()


## Cancels the bake in flight and empties the queue; start() resumes.
func stop() -> void:
	_generation += 1
	_queue.clear()


## True while a bake runs or waits to start.
func is_busy() -> bool:
	return _running


## The levels still queued (their paths), for tests and probes.
func queued() -> PackedStringArray:
	var out := PackedStringArray()
	for info in _queue:
		out.append(String(info.get("path", "")))
	return out


func _exit_tree() -> void:
	stop()


func _input(_event: InputEvent) -> void:
	_last_input_ms = Time.get_ticks_msec()


## True when the player has given no input for idle_s seconds.
func _idle() -> bool:
	return Time.get_ticks_msec() - _last_input_ms >= int(idle_s * 1000.0)


func _run() -> void:
	_running = true
	var generation := _generation
	if start_delay_s > 0.0:
		await get_tree().create_timer(start_delay_s).timeout
	while is_inside_tree() and not _queue.is_empty():
		if generation != _generation:
			generation = _generation
			continue
		if not _idle():
			await get_tree().create_timer(IDLE_POLL_S).timeout
			continue
		var info: Dictionary = _queue.pop_front()
		await _bake(info, generation)
	_running = false


func _bake(info: Dictionary, generation: int) -> void:
	var path := String(info.get("path", ""))
	var level := _load(path)
	if level == null or LevelThumbnail.has_picture(level, path):
		_tried[path] = true
		return
	var cancelled := func() -> bool: return generation != _generation or not is_inside_tree()
	var started := Time.get_ticks_usec()
	var image: Image = await render.call(level, get_tree(), cancelled)
	if cancelled.call():
		return
	_tried[path] = true
	if image == null or not LevelManager.save_thumbnail(level, image, path):
		return
	last_bake_ms = (Time.get_ticks_usec() - started) / 1000.0
	last_peak_mb = OS.get_static_memory_peak_usage() / 1048576.0
	var picture := (
		LevelManager.thumbnail_path(level.level_folder)
		if level.level_folder != ""
		else LevelManager.flat_thumbnail_path(path)
	)
	print("ThumbnailBaker: %s in %.0f ms" % [path.trim_suffix("/").get_file(), last_bake_ms])
	baked.emit(path, picture)


## The level at `path` without moving LevelManager's current level.
static func _load(path: String) -> LevelData:
	var previous := LevelManager.current_level
	var previous_path := LevelManager.current_level_path
	var level := LevelManager.load_level(path, false)
	LevelManager.current_level = previous
	LevelManager.current_level_path = previous_path
	return level
