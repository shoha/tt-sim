extends GutTest

## The painted look's seam with the level environment (docs/systems/lazy_loading.md, the seam base
## pattern): LevelEnvironmentManager makes the painter side by path and holds it through
## PaintedLookBase and PaintedWarmupBase. Under Classic it makes neither, so a Classic session
## reaches no painter script through the manager; under Painted it makes both and the look is a
## PaintedLook. Whether a script was ever loaded is not observable here, since every test of the
## process shares one resource cache and other tests load the painter; what the manager made is.

var _saved_choice: int = RenderStyle.DEFAULT_CHOICE
var _root: Node3D = null


func before_each() -> void:
	_saved_choice = RenderStyle.choice
	_root = Node3D.new()


func after_each() -> void:
	RenderStyle.choice = _saved_choice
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


func test_classic_makes_nothing_of_the_painter() -> void:
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	var manager := _manager()
	manager.apply_render_style()
	manager.set_valley_ground(Vector2(0.0, 4.0), AABB(Vector3(-10, 0, -10), Vector3(20, 4, 20)))
	manager.apply_rendering_toggles(false, false, false)
	assert_null(manager.get_painter(), "no painted look under Classic")
	assert_null(manager.get("_warmup"), "no warm-up face under Classic")
	manager.clear()


func test_painted_makes_the_look_and_releases_it_on_classic() -> void:
	RenderStyle.choice = RenderStyle.CHOICE_PAINTED
	var manager := _manager()
	manager.apply_render_style()
	assert_true(manager.get("_warmup") is PaintedWarmupBase, "the warm-up checked through its face")
	var look := manager.get_painter() as PaintedLook
	assert_not_null(look, "Painted makes a PaintedLook")
	if look == null:
		return
	assert_true(look.is_active(), "the look holds the light")
	assert_eq(look.is_active(), look.scene.is_active(), "the face forwards to the scene host")
	RenderStyle.choice = RenderStyle.CHOICE_CLASSIC
	manager.apply_render_style()
	assert_false(look.is_active(), "Classic releases the light")
	assert_eq(manager.get_painter(), look, "the look is kept for the manager's lifetime")
	manager.clear()
