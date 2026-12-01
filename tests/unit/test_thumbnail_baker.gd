extends GutTest

## The background thumbnail baker's rules (utils/thumbnail_baker.gd): which listed levels it
## pictures, its queue under start() and stop(), and that it stays off under the dummy
## renderer and in any run with user arguments. The offscreen render itself needs a real
## renderer: the map-thumbs render job checks it.

const BAKER := "res://utils/thumbnail_baker.gd"

var _baker: Node = null


func after_each() -> void:
	if is_instance_valid(_baker):
		_baker.free()
	_baker = null
	if Engine.has_meta(&"tt_thumbnail_baker"):
		Engine.remove_meta(&"tt_thumbnail_baker")


func _level(path: String, thumbnail: String = "", document: String = "map.ttmap") -> Dictionary:
	return {"path": path, "thumbnail": thumbnail, "map_path": "", "map_document": document}


func test_pick_keeps_only_levels_without_a_picture_in_list_order() -> void:
	var levels := [
		_level("user://levels/b"),
		_level("user://levels/has_one", "user://levels/has_one/thumbnail.png"),
		_level("res://levels/bundled"),
		_level("user://levels/no_map", "", ""),
		_level("user://levels/a"),
		{"path": "user://levels/Old.tres", "thumbnail": "", "map_path": "x.glb", "map_document": ""},
	]
	var picked: Array = load(BAKER).pick(levels)
	var paths := picked.map(func(info: Dictionary) -> String: return info.path)
	assert_eq(paths, ["user://levels/b", "user://levels/a", "user://levels/Old.tres"])


func test_pick_skips_levels_already_tried() -> void:
	var levels := [_level("user://levels/a"), _level("user://levels/b")]
	var picked: Array = load(BAKER).pick(levels, {"user://levels/a": true})
	assert_eq(picked.size(), 1)
	assert_eq(String(picked[0].path), "user://levels/b")


func test_off_under_the_dummy_renderer_even_when_opted_in() -> void:
	Engine.set_meta(&"tt_thumbnail_baker", true)
	assert_false(load(BAKER).enabled(), "headless GUT has no renderer to bake with")


func test_start_queues_one_run_and_stop_empties_it() -> void:
	_baker = load(BAKER).new()
	_baker.start_delay_s = 60.0
	var renders := [0]
	_baker.render = func(_level: LevelData, _tree: SceneTree, _cancelled: Callable) -> Image:
		renders[0] += 1
		return null
	add_child(_baker)
	_baker.start([_level("user://levels/_baker_a"), _level("user://levels/_baker_b")])
	assert_true(_baker.is_busy())
	assert_eq(Array(_baker.queued()), ["user://levels/_baker_a", "user://levels/_baker_b"])
	# A second start replaces the queue instead of starting a second run.
	_baker.start([_level("user://levels/_baker_c")])
	assert_eq(Array(_baker.queued()), ["user://levels/_baker_c"])
	_baker.stop()
	assert_eq(_baker.queued().size(), 0)
	assert_eq(renders[0], 0, "nothing renders before the start delay")


func test_flat_level_picture_sits_beside_its_file() -> void:
	var flat := LevelManager.flat_thumbnail_path("user://levels/Old Map.tres")
	assert_eq(flat, "user://levels/Old Map.png")


## The bake's view is play's opening one: GameMap's scene camera, pose and size.
func test_bake_frames_play_opening_view() -> void:
	var doc: Variant = load(LevelThumbnail.DOCUMENT_RENDER)
	var state := (load("res://scenes/states/playing/game_map.tscn") as PackedScene).get_state()
	var found := false
	for i in state.get_node_count():
		if not String(state.get_node_path(i)).ends_with("CameraHolder/Camera3D"):
			continue
		for p in state.get_node_property_count(i):
			var value: Variant = state.get_node_property_value(i, p)
			match state.get_node_property_name(i, p):
				&"transform":
					found = true
					assert_true(
						(value as Transform3D).is_equal_approx(doc.PLAY_CAMERA),
						"PLAY_CAMERA is the scene camera's pose"
					)
				&"size":
					assert_almost_eq(float(value), doc.PLAY_ZOOM, 0.001)
	assert_true(found, "game_map.tscn has CameraHolder/Camera3D with a pose")
