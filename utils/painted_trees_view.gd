@abstract class_name PaintedTreesView
extends RefCounted
## The seam between the code that changes a map's trees (the terrain model's held water,
## TerraBridge; the terrain events that topple and burn them, ForestFall and FireSweep) and the
## view that draws them as painted trees (the Painted look's trees, painter/trees/painter_trees.gd).
## Those callers name this base and never the look that implements it, so none of them compiles the
## tree painter (docs/systems/lazy_loading.md "The seam base pattern").
##
## The contract runs both ways. The view marks every plant source it draws (AuthoredScatter,
## AuthoredFieldPlants) with HOST_META, a WeakRef to itself, when it paints a map, and removes the
## mark when it lets the map go; a caller finds it with of(). Under Classic, or before the first
## painted map, no source is marked and of() returns null: every caller then keeps its own GLB
## stand-ins and does nothing more. Every method is called on the main thread.

## The plant source's meta that holds a WeakRef to the view drawing its trees (of()).
const HOST_META := &"painter_trees_host"


## The view drawing the trees of `source` (a plant source node), null when none does (Classic, or a
## freed source).
static func of(source: Object) -> PaintedTreesView:
	if not is_instance_valid(source) or not source.has_meta(HOST_META):
		return null
	var ref: Variant = source.get_meta(HOST_META)
	return (ref as WeakRef).get_ref() as PaintedTreesView if ref is WeakRef else null


## A terrain event takes the painted tree standing at `position` (a scatter row's place, map frame):
## it is drawn by its own nodes under a pivot added to `parent` that the event moves, with the burn
## shaders when `burning`. Returns the actor ({"key", "pivot", "nodes", "burning"}), or {} when no
## painted tree stands there (the event then keeps its own stand-in).
@abstract func take(position: Vector3, parent: Node3D, burning: bool) -> Dictionary

## Sets the burn of a burning actor (take): 0 green, about 1.4 gone and charred
## (FireSweep.burn_progress's scale).
@abstract func set_burn(actor: Dictionary, value: float) -> void

## Lets every actor of `actors` (take's) go at once: a tree whose row left the scatter meanwhile is
## erased, any other stands in its cell again.
@abstract func drop_all(actors: Array) -> void

## A held water landing (TerraBridge, in the frame the landing draws, after the water grid has
## taken it): every tree in the world x, z box `box` that `grid` now holds in water starts its eased
## give-way. Returns the trees it started.
@abstract func water_reached(grid: WaterGrid, box: Rect2) -> int


## Whether the world-space segment `from -> to` intersects any painted tree or bush AABB drawn by
## this view (used by TokenGhost's occlusion gate without naming painter/ classes).
func occluder_hit(_from: Vector3, _to: Vector3) -> bool:
	return false
