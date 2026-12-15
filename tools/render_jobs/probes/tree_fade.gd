extends RefCounted

## Render-job probe (`call` op). Sets the brush's canopy fade radius factor (step.factor; 0 turns
## the brush fade off). step.params is ignored.


static func run(base: Node, step: Dictionary) -> String:
	var gm: GameMap = base.get("_game_map")
	if step.has("factor"):
		gm.get_brush_tool().fade_radius_factor = float(step.factor)
	return "brush fade factor %.2f" % gm.get_brush_tool().fade_radius_factor
