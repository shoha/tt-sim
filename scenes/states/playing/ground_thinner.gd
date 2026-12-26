class_name GroundThinner
extends Node

## Feeds the camera's zoom to FoliageDensityController: each frame it reads the orthographic
## size, turns it into the share of ground cover to draw (keep_fraction) and, only when that
## share has moved a step, re-sizes the ground chunks. A frame that changes nothing costs a
## comparison. The eye view (a perspective camera at the ground) draws all of it.
##
## Created by GameMap and given the map so it can read the camera and the Home zoom: a map whose
## home view is zoomed further out than FoliageDensityController.FULL_UNTIL_SIZE keeps all of its
## ground cover at home.

## Tactical-to-overview ground-cover thinning thresholds above OVERVIEW_GRASS_START_M (50 m).
## Tabletop zooms (<= 50 m) keep FoliageDensityController's exact 21/32 floor and full tiny flora;
## above 50 m, screen-space tuft area shrinks as 1/span^2 so grass ramps down smoothly to 0 by
## 85 m (6% Schmitt hysteresis) and sub-pixel tiny flora hides at >= 58 m (restoring < 54.52 m).
const TACTICAL_GRASS_END_M := 85.0
const TACTICAL_GRASS_EXP := 3.5
const TACTICAL_TINY_HIDE_M := 58.0

var _game_map: GameMap = null


## Stateless tactical-to-overview grass keep curve matching FoliageDensityController.keep_fraction
## through <= 50 m and tapering smoothly by inverse screen area down to 0.0 at >= 85 m. Pure.
static func _raw_tactical_keep(
	span_m: float, full_until: float = FoliageDensityController.FULL_UNTIL_SIZE
) -> float:
	var base := FoliageDensityController.keep_fraction(span_m, full_until)
	var start := FoliageDensityController.OVERVIEW_GRASS_START_M
	if span_m <= start:
		return base
	if span_m >= TACTICAL_GRASS_END_M:
		return 0.0
	var u := clampf((span_m - start) / (TACTICAL_GRASS_END_M - start), 0.0, 1.0)
	var step := 1.0 / float(FoliageDensityController.STEPS)
	return maxf(snappedf(base * pow(1.0 - u, TACTICAL_GRASS_EXP), step), step)


## Hysteresis-guarded tactical grass keep fraction (6% pullback matching FoliageDensityController).
## Preserves keep_fraction() identically at <= 50 m (1.0 at home, 21/32 at 20..50 m). Pure.
static func tactical_keep_fraction(
	span_m: float,
	full_until: float = FoliageDensityController.FULL_UNTIL_SIZE,
	current_keep: float = -1.0
) -> float:
	var out_keep := _raw_tactical_keep(span_m, full_until)
	if current_keep < 0.0 or out_keep <= current_keep:
		return out_keep
	var base_here := FoliageDensityController.keep_fraction(span_m, full_until)
	var start := FoliageDensityController.OVERVIEW_GRASS_START_M
	if span_m <= start and current_keep >= base_here:
		return base_here
	var shifted_span := span_m / (1.0 - FoliageDensityController.OVERVIEW_HYSTERESIS)
	if shifted_span <= start:
		return base_here
	var in_keep := _raw_tactical_keep(shifted_span, full_until)
	return maxf(in_keep, current_keep)


## Applies tabletop/tactical/overview thinning and culling for camera vertical `span_m` onto `tree`
## with a single write per state transition (zero per-frame churn at steady zoom).
static func apply_camera_span(
	tree: SceneTree, span_m: float, full_until: float = FoliageDensityController.FULL_UNTIL_SIZE
) -> int:
	if span_m <= FoliageDensityController.OVERVIEW_GRASS_START_M:
		return FoliageDensityController.update_camera_span(tree, span_m, full_until)
	var next_tiny := FoliageDensityController.hysteresis_hidden(
		span_m, FoliageDensityController.tiny_cover_hidden, TACTICAL_TINY_HIDE_M
	)
	var next_keep := tactical_keep_fraction(span_m, full_until, FoliageDensityController.fraction)
	var next_dabs := FoliageDensityController.hysteresis_hidden(
		span_m, FoliageDensityController.dabs_hidden, FoliageDensityController.OVERVIEW_DABS_HIDE_M
	)
	var next_small_sh := FoliageDensityController.hysteresis_hidden(
		span_m,
		FoliageDensityController.small_solid_shadows_off,
		FoliageDensityController.OVERVIEW_SMALL_SOLID_SHADOW_M
	)
	var next_all_sh := FoliageDensityController.hysteresis_hidden(
		span_m,
		FoliageDensityController.all_solid_shadows_off,
		FoliageDensityController.OVERVIEW_SOLID_SHADOW_M
	)
	var next_small_hide := FoliageDensityController.hysteresis_hidden(
		span_m,
		FoliageDensityController.small_solids_hidden,
		FoliageDensityController.OVERVIEW_SMALL_SOLID_HIDE_M
	)
	return (
		FoliageDensityController.set_tiny_cover_hidden(tree, next_tiny)
		+ FoliageDensityController.set_fraction(tree, next_keep)
		+ FoliageDensityController.set_dabs_hidden(tree, next_dabs)
		+ FoliageDensityController.set_solid_shadow_gating(tree, next_small_sh, next_all_sh)
		+ FoliageDensityController.set_small_solids_hidden(tree, next_small_hide)
	)


## Binds the thinner to `game_map`, whose camera and camera controller it reads.
func setup(game_map: GameMap) -> void:
	_game_map = game_map


func _exit_tree() -> void:
	FoliageDensityController.reset()


## Pauses zoom tracking and resets process-wide overview culling when a map clears so thumbnails
## (ThumbnailBaker) and newly loaded maps start from full density without stale hysteresis.
func on_map_clearing() -> void:
	set_process(false)
	FoliageDensityController.reset()


## Resumes zoom tracking once a new map is installed.
func on_map_loaded() -> void:
	set_process(true)


func _process(_delta: float) -> void:
	if _game_map == null or _game_map.camera_node == null:
		return
	var camera := _game_map.camera_node
	var controller := _game_map.get_camera_controller()
	# CameraController forwards the active tabletop view's Home zoom as _home_zoom.
	var home := controller._home_zoom if controller != null else 0.0
	var span := FoliageDensityController.effective_camera_span(camera)
	apply_camera_span(get_tree(), span, home)


## The share of ground cover to draw for the camera as it is now.
func target_fraction() -> float:
	var camera := _game_map.camera_node
	if CameraRig.is_street_perspective(camera):
		return 1.0
	var controller := _game_map.get_camera_controller()
	# CameraController forwards the active tabletop view's Home zoom as _home_zoom.
	var home := controller._home_zoom if controller != null else 0.0
	return tactical_keep_fraction(
		FoliageDensityController.effective_camera_span(camera),
		home,
		FoliageDensityController.fraction
	)
