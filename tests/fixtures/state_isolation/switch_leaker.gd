extends GutTest

## Part of the state guard's proof (tests/unit/test_painter_test_isolation.gd runs it in a child
## GUT process, before checker.gd): a script that leaves a watched switch
## (PainterStateReset.switches) changed and does not restore it, so the run must fail and name it.
## It is not named test_*, so no config's directory scan collects it.


func test_leave_a_switch_changed() -> void:
	WaterCarve.cut_banks = not WaterCarve.cut_banks
	assert_true(true, "the switch is left changed")
