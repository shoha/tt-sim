@abstract
class_name GameMapBase
extends Node3D

## The start-up face of GameMap. The room drawer is on the start-up graph and sits under the map
## while a table is out, so it finds the map as this base and asks what it needs through it,
## without GameMap's scripts joining the start-up compile (docs/systems/lazy_loading.md).


## Whether a tool out on the table claims Tab: a brush with two shapes, or a measurement in
## progress. The room drawer and the token roster leave Tab alone while it is true.
@abstract func board_takes_tab() -> bool
