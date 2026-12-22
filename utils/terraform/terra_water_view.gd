@abstract class_name TerraWaterView
extends RefCounted
## The seam between the terrain model and the water view that draws a session's derive water: what
## the model (TerraBridge, TerraWaterLive) asks of whatever draws its water, so the
## model names this base and never the look that implements it (the Painted look's field surface,
## painter/painter_water_field.gd). A model file that held the view's class would compile the whole
## water painter with it (docs/systems/lazy_loading.md "The seam base pattern").
##
## The contract runs both ways. The view registers itself with the session's bridge when it attaches
## to a map whose TerraSession it can follow (TerraBridge.set_water_view(self)) and lets go when it
## detaches (set_water_view(null)); the bridge holds it weakly. While it is set:
## - every land() of the derive, settled or held, hands the view the derive (follow());
## - a released stroke's preview and the plants hidden in its water wait for the view's new water
##   to show (waiting(), through TerraBridge.water_waiting) and for its worker update to land
##   (updating(), TerraWaterLive's drop);
## - each frame of a held live stroke joins the view's update in flight before the draw (join()), so
##   the ground and the water of one derive draw in the same frame (the pairing log,
##   TerraBridge.water_seq, which the view writes);
## - the live water grid of a held stroke (WaterGrid) draws in the view's material
##   (grid_material()), so the grid's water and the view's read as one surface.
## Every method is called on the main thread.

## Takes the landed derive (TerraBridge.land, settled or held; the derive idle): the view redoes
## what moved since the last follow, on a worker or (`at_once`) on this thread. `held`: a held
## frame's landing, whose water shows at once; a settled one may time its new water's arrival.
## `at_once`: an undo's or a redo's landing, drawn in this frame with its carve. `h2_rect` and
## `wl_rect` (document samples; negative size means scan the whole grid) bound what changed in H2
## and WL since the last follow.
@abstract func follow(
	derive: TerraDeriveFace,
	held := false,
	at_once := false,
	h2_rect := Rect2i(-1, -1, -1, -1),
	wl_rect := Rect2i(-1, -1, -1, -1)
) -> void

## True while the new water of a settled follow is not drawn yet. The stroke's preview and the hide
## of the plants standing in its water hold while this is true, so a release never draws a frame
## with neither the preview nor the water.
@abstract func waiting() -> bool

## True while a worker update of the view is in flight. TerraWaterLive keeps the live water grid
## standing until it lands.
@abstract func updating() -> bool

## The same-frame join, late in each frame of a held live stroke (TerraWaterLive's Joiner): lands
## the held follow's update in flight now, waiting for what is left of it, so this frame draws the
## water of the landing its ground shows. Nothing when no held update is in flight.
@abstract func join() -> void

## The material the live water grid (WaterGrid.attach, WaterGrid.prime) draws its water in, so the
## grid's water matches the view's; null when the view has none (the grid then draws in its own).
@abstract func grid_material() -> Material
