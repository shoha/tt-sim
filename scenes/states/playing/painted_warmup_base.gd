@abstract
class_name PaintedWarmupBase
extends RefCounted

## What a level's environment asks of the painted look's warm-up (PainterWarmup,
## docs/history/painter_log.md "Warm-up"): whether the painter's shaders and pipelines are
## compiled for a look, and a
## run over a new world. The warm-up is process-wide: Root starts it at the title, before any level,
## and it must be ready before the painted look itself (PaintedLookBase) is made, since making that
## compiles the painter's scripts, which the warm-up loads on its worker. So it is a face of its
## own, made by path on the first Painted check; its painter side (PainterWarmupFace) names only
## PainterWarmup, which names no painter script. This script names no script of painter/.


## Whether the engine has anything to warm (false headless, where nothing draws).
@abstract func available() -> bool


## Starts a full warm-up run, with `again` even after an earlier one finished (a new world).
@abstract func request(again: bool) -> void


## Whether the summer look (or, with `bare`, the bare season's tree shaders too) is compiled.
@abstract func is_ready(bare: bool) -> bool


## Whether the look (`sheet` id, `mood`, sun `elevation`) draws its trees bare.
@abstract func needs_bare(sheet: String, mood: String, elevation: float) -> bool
