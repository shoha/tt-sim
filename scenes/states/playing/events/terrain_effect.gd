@abstract
class_name TerrainEffect
extends Node3D
## What TerrainEvents asks of the effect node it plays for one terrain event: BridgeCollapse,
## ForestFall and FireSweep (a ForestFall) extend it. TerrainEvents holds the node as this base and
## drives it through exactly these four methods, in this order each frame: step, then is_played and
## is_removed once its change may land, and release once, when the event is done and the node is
## freed. Every method is called on the main thread, and only on a node that is still valid.


## Plays the effect `elapsed` seconds in, with `delta` seconds since the previous call.
@abstract func step(elapsed: float, delta: float) -> void


## True once the effect has played and its dust has settled.
@abstract func is_played(elapsed: float) -> bool


## Whether the change the effect stands in for has landed (the hidden originals are gone).
@abstract func is_removed() -> bool


## Lets go of whatever the effect holds hidden or held, so the board shows its real state again.
@abstract func release() -> void
