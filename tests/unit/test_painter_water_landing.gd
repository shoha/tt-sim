extends GutTest
## The held fall's consistent landing (card water-draw round 2, PainterWaterField._land_now): a held
## follow whose derive holds more falls than the follow before it is updated on the main thread in
## its own frame. PainterFallLanding.falls_in() is the count it compares: TerraDerive.falls() holds
## 7 floats per fall.


func _took(floats: int) -> Dictionary:
	var f := PackedFloat32Array()
	f.resize(floats)
	return {"snap": {"falls": f}}


func test_falls_in_counts_the_derive_s_falls() -> void:
	assert_eq(PainterFallLanding.falls_in({}), 0, "no snap")
	assert_eq(PainterFallLanding.falls_in({"snap": {}}), 0, "no falls")
	assert_eq(PainterFallLanding.falls_in(_took(0)), 0)
	assert_eq(PainterFallLanding.falls_in(_took(7)), 1)
	assert_eq(PainterFallLanding.falls_in(_took(21)), 3)
