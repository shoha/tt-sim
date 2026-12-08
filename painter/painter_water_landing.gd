class_name PainterWaterLanding
extends RefCounted
## How a held river's fall lands in the painted water (card water-draw round 2, a probe for the
## owner's choice; off by default, held strokes only).
##
## Today a held landing that brings a new fall draws in two steps: the ground's carve and the live
## water grid land in the derive's frame (TerraBridge.land), the painted field, curtain included,
## one or two frames later from its worker (PainterWaterField.follow), so for a frame the grid
## draws the new foot pool with a jagged edge and no curtain. The options, by `mode`:
## - CONSISTENT: the follow whose derive brings a new fall (its falls() count grew since the last
##   follow) is updated on the main thread in the landing's own frame, the job in flight landed
##   first, so ground, grid and painted water, curtain and foot pool, show in one frame.
## - UNROLL: CONSISTENT, and the landing's new water unrolls down the flow from the lip over
##   UNROLL_S (PainterWaterArrival.unroll): the rock face is there at once and the water flows
##   over it. Held frames after it let the unroll's rises run out (no hold() stop).

const TODAY := 0
const CONSISTENT := 1
const UNROLL := 2
## The unroll's spread: the lip's water starts first, the new water's far end this much later.
const UNROLL_S := 0.25
## Floats per fall in TerraDerive.falls().
const FALL_STRIDE := 7

## The option drawn (the film's switch; TODAY in the game and every test).
static var mode := TODAY


## Whether this follow, whose take is `took` (TerraWaterField.take), lands on the main thread now:
## a held one whose derive holds more falls than the follow before it (`seen`, the count the view
## keeps, updated through the returned pair). Returns [lands_now, falls now].
static func decide(took: Dictionary, held: bool, seen: int) -> Array:
	var snap: Dictionary = took.get("snap", {})
	var falls: PackedFloat32Array = snap.get("falls", PackedFloat32Array())
	var now := falls.size() / FALL_STRIDE
	return [mode != TODAY and held and now > seen, now]


## Whether held frames keep rises under way (UNROLL) instead of stopping them (hold()).
static func keeps_rises() -> bool:
	return mode == UNROLL
