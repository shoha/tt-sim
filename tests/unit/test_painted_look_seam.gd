extends GutTest

## The painted look's seam with the level environment (docs/systems/lazy_loading.md, the seam base
## pattern): LevelEnvironmentManager makes the painter side by path and holds it through
## PaintedLookBase and PaintedWarmupBase, keeping painter scripts off the start-up graph until the
## first level environment apply.

var _root: Node3D = null


func before_each() -> void:
	_root = Node3D.new()


func after_each() -> void:
	_root.free()


func _manager() -> LevelEnvironmentManager:
	var level := LevelData.new()
	level.environment_preset = "outdoor_day"
	level.visual_settings.sun.mode = "on"
	level.visual_settings.sun.elevation_degrees = 40.0
	var manager := LevelEnvironmentManager.new()
	manager.apply_level_environment(level, _root)
	return manager


func test_each_painter_face_extends_its_seam_base() -> void:
	var look: GDScript = load(LevelEnvironmentManager.PAINTED_LOOK)
	var warmup: GDScript = load(LevelEnvironmentManager.PAINTED_WARMUP)
	assert_eq(look.get_base_script().get_global_name(), &"PaintedLookBase")
	assert_eq(warmup.get_base_script().get_global_name(), &"PaintedWarmupBase")


func test_fresh_manager_has_no_painter_until_first_apply() -> void:
	var manager := LevelEnvironmentManager.new()
	assert_null(manager.get_painter(), "no painted look before first level apply")
	assert_null(manager.get("_warmup"), "no warm-up face before first level apply")


func test_level_apply_makes_the_look_and_clear_releases_it() -> void:
	var manager := _manager()
	assert_true(manager.get("_warmup") is PaintedWarmupBase, "the warm-up checked through its face")
	var look := manager.get_painter() as PaintedLook
	assert_not_null(look, "Painted makes a PaintedLook")
	if look == null:
		return
	assert_true(look.is_active(), "the look holds the light")
	assert_eq(look.is_active(), look.scene.is_active(), "the face forwards to the scene host")
	manager.clear()
	assert_false(look.is_active(), "clear releases the light")
	assert_eq(manager.get_painter(), look, "the look is kept for the manager's lifetime")
