class_name SurfaceWait
extends RefCounted

## Work a panel does with library surface pictures, spread over later frames so building a
## panel never pays for every picture in its own frame.
##
## A caller hands over the work. Each frame runs waiting work in the order it came, within the
## load's frame budget (MapSourceLoader.frame_budget_usec) and at least one piece. A picture made
## this way is shown at once as a placeholder texture the work repaints in place
## (ImageTexture.set_image keeps the texture, so every control showing it updates):
## BiomeThumbnail.of's `deferred`.
##
## Start-up code reaches it by path (SURFACE_WAIT, load() on first use), not by class name, so the
## start-up script graph does not grow (test_boot_graph.gd).

## The work waiting, oldest first.
static var _waiting: Array[Callable] = []


## Runs `work` (func() -> void) in a later frame, within that frame's budget, behind the work
## already waiting: a picture painted from the maps' files (SurfaceStore.picture_image, which
## never bakes) still costs a few ms, so a panel of them spreads over frames.
static func later(work: Callable) -> void:
	_waiting.append(work)
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and not tree.process_frame.is_connected(_poll):
		tree.process_frame.connect(_poll)


## How many pieces of work wait.
static func waiting() -> int:
	return _waiting.size()


## Runs the waiting work, oldest first, within the frame budget.
static func _poll() -> void:
	var started := Time.get_ticks_usec()
	var budget := MapSourceLoader.frame_budget_usec()
	var ran := false
	while not _waiting.is_empty():
		if ran and Time.get_ticks_usec() - started >= budget:
			break
		var work: Callable = _waiting.pop_front()
		work.call()
		ran = true
	if _waiting.is_empty():
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null and tree.process_frame.is_connected(_poll):
			tree.process_frame.disconnect(_poll)
