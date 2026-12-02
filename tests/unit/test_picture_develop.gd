extends GutTest

## The develop-in rule of a map picture (scenes/ui/primitives/picture_develop.gd): only a
## picture that lands in place over a placeholder develops; one the screen opened with, and any
## re-show, shows at once. Drives a real TextureRect and placeholder in the tree, and the room's
## map well (RoomRows.set_map_well), which every swap goes through.

var _texture: Texture2D
var _other: Texture2D


func before_each() -> void:
	_texture = ImageTexture.create_from_image(Image.create(8, 8, false, Image.FORMAT_RGBA8))
	_other = ImageTexture.create_from_image(Image.create(4, 4, false, Image.FORMAT_RGBA8))


func _picture() -> Array:
	var picture := TextureRect.new()
	var placeholder := Control.new()
	picture.add_child(placeholder)
	add_child_autofree(picture)
	return [picture, placeholder]


func test_rule_develops_only_a_picture_landing_where_there_was_none() -> void:
	assert_true(PictureDevelop.should_develop(false, true), "lands over a placeholder")
	assert_false(PictureDevelop.should_develop(true, true), "replaces a picture")
	assert_false(PictureDevelop.should_develop(false, false), "no picture yet")
	assert_false(PictureDevelop.should_develop(true, false), "picture gone")


func test_a_picture_that_was_there_shows_at_once() -> void:
	var parts := _picture()
	var picture: TextureRect = parts[0]
	var placeholder: Control = parts[1]
	var rest := picture.material
	picture.texture = _texture
	assert_false(PictureDevelop.develop(picture, placeholder, true))
	assert_false(PictureDevelop.is_developing(picture))
	assert_false(placeholder.visible, "the placeholder hides at once")
	assert_eq(picture.material, rest)


func test_a_picture_landing_in_place_develops_then_rests() -> void:
	var parts := _picture()
	var picture: TextureRect = parts[0]
	var placeholder: Control = parts[1]
	var rest := ShaderMaterial.new()
	picture.material = rest
	picture.texture = _texture
	assert_true(PictureDevelop.develop(picture, placeholder, false))
	assert_true(PictureDevelop.is_developing(picture))
	assert_true(placeholder.visible, "the placeholder fades over the developing print")
	if not UiMotion.reduced():
		assert_ne(picture.material, rest, "the develop runs on its own material")
	# The same picture set again leaves it developing; the end snaps to rest.
	assert_true(PictureDevelop.develop(picture, placeholder, false))
	PictureDevelop.finish(picture)
	assert_false(PictureDevelop.is_developing(picture))
	assert_eq(picture.material, rest)
	assert_false(placeholder.visible)
	assert_eq(placeholder.modulate.a, 1.0)


func test_a_develop_runs_out_on_its_own() -> void:
	var parts := _picture()
	var picture: TextureRect = parts[0]
	picture.texture = _texture
	assert_true(PictureDevelop.develop(picture, parts[1], false))
	await wait_seconds(PictureDevelop.DEVELOP_S + 0.3)
	assert_false(PictureDevelop.is_developing(picture))
	assert_false((parts[1] as Control).visible)


func test_map_well_develops_only_with_develop_over_a_placeholder() -> void:
	var well := RoomRows.map_well(Vector2(64, 36), null, "_develop_test", "")
	add_child_autofree(well)
	var picture := well.get_node("Picture") as TextureRect
	var placeholder := well.get_node("Placeholder") as Control
	# A repaint without develop (a screen opening, a re-show) shows the picture at once.
	RoomRows.set_map_well(well, _texture, "_develop_test", "")
	assert_false(PictureDevelop.is_developing(picture))
	assert_false(placeholder.visible)
	# A baked picture over the placeholder develops; a repaint with the same one keeps it going.
	RoomRows.set_map_well(well, null, "_develop_test", "")
	RoomRows.set_map_well(well, _texture, "_develop_test", "", "", true)
	assert_true(PictureDevelop.is_developing(picture))
	RoomRows.set_map_well(well, _texture, "_develop_test", "")
	assert_true(PictureDevelop.is_developing(picture), "a re-show of the same picture")
	# Another picture shows at once, even asked to develop: the well had one.
	RoomRows.set_map_well(well, _other, "_develop_test", "", "", true)
	assert_false(PictureDevelop.is_developing(picture))
	assert_eq(picture.texture, _other)
	assert_false(placeholder.visible)
