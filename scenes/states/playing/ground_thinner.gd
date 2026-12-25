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

var _game_map: GameMap = null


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
	FoliageDensityController.update_camera_span(get_tree(), span, home)


## The share of ground cover to draw for the camera as it is now.
func target_fraction() -> float:
	var camera := _game_map.camera_node
	if CameraRig.is_street_perspective(camera):
		return 1.0
	var controller := _game_map.get_camera_controller()
	# CameraController forwards the active tabletop view's Home zoom as _home_zoom.
	var home := controller._home_zoom if controller != null else 0.0
	return FoliageDensityController.overview_keep_fraction(
		FoliageDensityController.effective_camera_span(camera),
		home,
		FoliageDensityController.fraction
	)
