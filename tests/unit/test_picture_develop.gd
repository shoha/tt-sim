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


## A level card on its own canvas layer above GUT's, at a known rect, with no picture yet.
func _card() -> LevelCard:
	var layer := CanvasLayer.new()
	layer.layer = 100
	add_child_autofree(layer)
	var card := LevelCard.new()
	layer.add_child(card)
	card.position = Vector2(40, 40)
	card.size = Vector2(240, 220)
	card.setup({"name": "Develop Test", "folder": "_develop_test"})
	return card


func _png() -> String:
	var path := "user://_picture_develop_test.png"
	var image := Image.create(16, 9, false, Image.FORMAT_RGB8)
	image.fill(Color(0.3, 0.55, 0.3))
	image.save_png(path)
	return path


func _click(at: Vector2, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.pressed = down
	event.position = at
	event.global_position = at
	get_tree().root.push_input(event)


func test_a_card_with_its_picture_at_open_shows_it_at_once() -> void:
	var path := _png()
	var card := _card()
	card.setup({"name": "Develop Test", "folder": "_develop_test", "thumbnail": path})
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var thumb := card.get("_thumb") as TextureRect
	assert_not_null(thumb.texture, "the picture is on the card")
	assert_false(PictureDevelop.is_developing(thumb), "and shows at once, no develop")
	assert_ne((thumb.material as ShaderMaterial).shader, PictureDevelop.SHADER, "on its rest")
	assert_false((card.get("_placeholder") as Control).visible, "with no placeholder over it")


func test_hover_and_click_stay_live_while_a_picture_develops() -> void:
	var path := _png()
	var card := _card()
	card.show_picture(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	var thumb := card.get("_thumb") as TextureRect
	assert_true(PictureDevelop.is_developing(thumb), "the baked picture develops in")
	# Hover: the picture still zooms under the pointer while it develops.
	card.mouse_entered.emit()
	await wait_seconds(0.2)
	assert_gt(thumb.scale.x, 1.0, "hover zooms the developing picture")
	assert_true(PictureDevelop.is_developing(thumb), "and leaves the develop running")
	# Click: a real press and release over the developing picture reaches the card.
	watch_signals(card)
	# In window pixels: the root's stretch maps the canvas onto the window.
	var at := get_tree().root.get_final_transform() * card.get_global_rect().get_center()
	_click(at, true)
	_click(at, false)
	assert_signal_emitted(card, "pressed", "nothing the develop draws takes the click")
	card.mouse_exited.emit()


func test_a_develop_hidden_or_covered_mid_way_snaps_to_its_end() -> void:
	var path := _png()
	var card := _card()
	var thumb := card.get("_thumb") as TextureRect
	var placeholder := card.get("_placeholder") as MapPlaceholder
	var rest := (thumb.material as ShaderMaterial).shader
	card.show_picture(path)
	await wait_seconds(0.1)
	assert_true(PictureDevelop.is_developing(thumb))
	# A screen above covers the title by hiding it: the develop snaps to its visible end.
	card.get_parent().visible = false
	assert_false(PictureDevelop.is_developing(thumb), "hidden mid-way, it ends")
	assert_ne((thumb.material as ShaderMaterial).shader, PictureDevelop.SHADER, "on its rest")
	assert_false(placeholder.visible, "the picture whole, the placeholder gone")
	assert_eq(placeholder.modulate.a, 1.0, "at its own opacity for a later show")
	assert_eq((placeholder.get_node("Initial") as Control).modulate.a, 1.0, "its initial back")
	# One that leaves the tree mid-way ends too.
	card.get_parent().visible = true
	card.setup({"name": "Develop Test", "folder": "_develop_test"})
	card.show_picture(path)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	assert_true(PictureDevelop.is_developing(thumb))
	card.get_parent().remove_child(card)
	assert_false(PictureDevelop.is_developing(thumb), "taken out mid-way, it ends")
	assert_eq((thumb.material as ShaderMaterial).shader, rest)
	card.free()


## The placeholder turns to the paper round the warm side: every mood's stops keep at least the
## lower of their own and the paper's chroma all the way, never pass through green, and end on
## the paper.
func test_the_placeholder_turns_to_paper_round_the_warm_side() -> void:
	var paper := BackdropPaint.to_oklch(
		Vector3(PictureDevelop.PAPER.r, PictureDevelop.PAPER.g, PictureDevelop.PAPER.b)
	)
	for mood in BackdropPaint.MOODS.size():
		var stops := BackdropPaint.uniforms(MapPlaceholder.look_for(mood))
		for step in 11:
			var k := step / 10.0
			var turned := MapPlaceholder.toward_paper(stops, PictureDevelop.PAPER, k)
			for key: String in stops:
				var from: Vector3 = stops[key]
				var lch: Vector3 = turned[key]
				var floor_c := minf(from.y, paper.y) - 0.0001
				assert_gte(lch.y, floor_c, "mood %d %s at %.1f keeps its chroma" % [mood, key, k])
				var hue := rad_to_deg(fposmod(lch.z, TAU))
				var green := hue > 130.0 and hue < 200.0
				var from_hue := rad_to_deg(fposmod(from.z, TAU))
				var was_green := from_hue > 120.0 and from_hue < 200.0
				assert_true(
					not green or was_green or from.y < 0.03,
					"mood %d %s at %.1f stays off green (%.0f)" % [mood, key, k, hue]
				)
				if step == 10:
					assert_almost_eq(lch.x, paper.x, 0.0001, "ends at the paper's lightness")
					assert_almost_eq(lch.y, paper.y, 0.0001, "and chroma")
					assert_almost_eq(angle_difference(lch.z, paper.z), 0.0, 0.0001, "and hue")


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
