class_name WaterWarm
extends RefCounted

## The water scripts that load by path, compiled ahead of their first use. WaterEdit names them in
## its *_PATH constants and its callers load them by path (named as classes they would join the
## start-up script graph, test_boot_graph): the hints and the end decisions a river add reports
## (TerraWaterTools), the conditioner's climb test the painted field runs (WaterFieldStroke), and
## the course fit. A first compile inside the frame that uses one costs that frame its compile:
## the first river's release cost about 53 ms more than the next one's (water_ports 33.5 ms,
## water_course_fit 19.6; docs/PERFORMANCE.md). BootPrecompile compiles them behind the title (its
## ROOTS list them); warm(), at a map's opening under its loading screen, loads whatever that
## left, and holds them so they stay compiled.

## The scripts loaded by path (WaterEdit's *_PATH constants).
const PATHS: PackedStringArray = [
	WaterEdit.COURSE_FIT_PATH,
	WaterEdit.CONDITIONER_PATH,
	WaterEdit.PORTS_PATH,
	WaterEdit.HINTS_PATH,
]

## How long the last warm() took (usec; probes: the time it adds to a map's opening).
static var last_usec: int = 0
## The scripts warm() loaded, held so they stay compiled.
static var _held: Array[GDScript] = []


## Loads every PATHS script and holds it; returns how many were not loaded yet (0 when
## BootPrecompile or an earlier call had them all).
static func warm() -> int:
	var started := Time.get_ticks_usec()
	var loaded := 0
	for path in PATHS:
		if not ResourceLoader.has_cached(path):
			loaded += 1
		var script := load(path) as GDScript
		if script != null and not _held.has(script):
			_held.append(script)
	last_usec = Time.get_ticks_usec() - started
	return loaded
