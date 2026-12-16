@abstract
class_name PaintedBuildingsView
extends RefCounted
## The seam between a fire's buildings (StructureBurn) and the view that draws the map's buildings
## in the Painted look (painter/painter_buildings.gd). StructureBurn names this base and never the
## look that implements it, so the events do not compile the buildings painter
## (docs/systems/lazy_loading.md "The seam base pattern").
##
## The contract runs both ways. The view marks the structures node it dresses (AuthoredStructures)
## with HOST_META, a WeakRef to itself, when it binds to it, and removes the mark when it lets it
## go; StructureBurn finds it with of(). Under Classic no node is marked and of() returns null: no
## building plays a burn, and each becomes its ruin when the event's change lands. Every method is
## called on the main thread.

## The structures node's meta that holds a WeakRef to the view dressing its buildings (of()).
const HOST_META := &"painter_buildings_host"


## The view dressing the buildings under `structures` (an AuthoredStructures node), null when none
## does (Classic, or a freed node).
static func of(structures: Object) -> PaintedBuildingsView:
	if not is_instance_valid(structures) or not structures.has_meta(HOST_META):
		return null
	var ref: Variant = structures.get_meta(HOST_META)
	return (ref as WeakRef).get_ref() as PaintedBuildingsView if ref is WeakRef else null


## Hands the building `structure` (a child of the structures node) to a fire: {"structure",
## "nodes", "burning"}, nodes its painted parts, which carry the `burn` instance uniform; {} when
## nothing of it is painted. The structure's own transform stays the event's to move.
@abstract func take(structure: Node, burning: bool = true) -> Dictionary


## Sets the burn of a taken building (0 untouched; FireSweep.burn_progress's scale).
@abstract func set_burn(actor: Dictionary, value: float) -> void


## Lets a taken building go: its parts draw unburnt again.
@abstract func drop(actor: Dictionary) -> void
