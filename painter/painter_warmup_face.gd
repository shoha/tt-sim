class_name PainterWarmupFace
extends PaintedWarmupBase

## The painted look's warm-up as a level environment sees it (PaintedWarmupBase): each method
## forwards to one of PainterWarmup's static functions, with no state of its own, so the warm-up
## stays the one process-wide run Root started at the title. It names only PainterWarmup, which
## names no painter script, so making it compiles none of the painter's GDScript on the main thread.


func available() -> bool:
	return PainterWarmup.available()


func request(again: bool) -> void:
	PainterWarmup.request(again)


func is_ready(bare: bool) -> bool:
	return PainterWarmup.is_ready(bare)


func needs_bare(sheet: String, mood: String, elevation: float) -> bool:
	return PainterWarmup.needs_bare(sheet, mood, elevation)
