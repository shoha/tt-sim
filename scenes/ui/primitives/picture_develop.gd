class_name PictureDevelop
extends RefCounted

## A map picture that lands IN PLACE over its placeholder develops in like a photograph (board
## item 113): the background baker has just made it while the screen is open. A picture the
## screen opened with, and any later re-show of it, shows at once. One reveal for the three
## swaps: the title's level cards (LevelCard.show_picture), the title's detail panel
## (MapPanel.show_picture) and the room's shelf and stage (RoomRows.set_map_well with develop).
##
## develop() puts a per-picture copy of ui_picture_develop.gdshader on the picture for the run,
## tweens its `develop` from 0 to 1 over DEVELOP_S, and at the end hands the picture back its
## resting material (the shared card-thumb key), so a still card costs what it did. The
## placeholder never cross-fades over the print, since its cool wash over warm paper cancels to
## grey part way: it first turns to the print's blank PAPER in OKLCH, round the warm side of the
## hue circle (MapPlaceholder.turn_to_paper; its initial is gone by halfway), then lifts off the
## print, which has been developing under it from the start. Two looks, both starting from blank
## warm paper: Style.PHOTO, a darkroom print (warm sepia darks first, then the mid-tones in their
## own colour, the rest of the colour last), and Style.TRAY, a calm wipe of developer across the
## card with a narrow wet front. STYLE picks the shipped one. Under Reduce motion the placeholder
## turns to paper and lifts off the picture over REDUCED_S, a fade through warm paper. A develop
## that is cut short (the picture changes, the card is set up again, hidden, covered or leaves
## the tree) snaps to its end (UI_TASTE M6).

enum Style { PHOTO, TRAY }

## The shipped look: Style.PHOTO (A). Style.TRAY (B) is the bolder tray wipe.
const STYLE := Style.PHOTO
## One authored moment, past the UI's 0.4 s cap like the backdrop's change of light: it runs on
## a still screen (a bake starts only after 3 s with no input) and no control waits on it.
const DEVELOP_S := 1.2
## How long the placeholder takes to turn to the paper, and then to lift off the print.
const PAPER_TURN_S := 0.3
const PAPER_LIFT_S := 0.15
## The fade under Reduce motion, half turning to paper and half lifting it.
const REDUCED_S := UiMotion.ENTRANCE_S
## The blank paper the print rises from (the shader's `paper`).
const PAPER := Color(0.97, 0.93, 0.84)
## The cream the placeholder turns to before it lifts off the paper: the paper a shade warmer,
## so the lift over the barely started print never reads paler or greyer than either.
const WASH := Color(0.98, 0.925, 0.81)
const SHADER := preload("res://shaders/ui_picture_develop.gdshader")
const STATE_META := &"picture_develop"

## The look develop() uses: STYLE unless a render job switches it to compare the two.
static var style: Style = STYLE


## Whether a picture develops in: only when one lands where there was none (`had_picture`
## false). Pure.
static func should_develop(had_picture: bool, has_picture: bool) -> bool:
	return has_picture and not had_picture


## Develops `picture`'s texture in over `placeholder` (the map's painted placeholder, drawn
## over the picture) when should_develop(had_picture, ...), and returns whether it does. The
## caller has already set the texture. Otherwise, or with no tree to tween in, the picture
## shows at once and the placeholder hides. Setting the same texture again while it develops
## leaves the develop running. Input is untouched: the card stays hoverable and clickable.
static func develop(picture: TextureRect, placeholder: CanvasItem, had_picture: bool) -> bool:
	if is_developing(picture):
		if picture.get_meta(STATE_META).texture == picture.texture:
			return true
		finish(picture)
	var has_picture := picture.texture != null
	if not should_develop(had_picture, has_picture) or not picture.is_inside_tree():
		if placeholder != null:
			placeholder.visible = not has_picture
		return false
	var tween := picture.create_tween()
	var state := {
		"tween": tween,
		"rest": picture.material,
		"texture": picture.texture,
		"placeholder": placeholder,
		"alpha": placeholder.modulate.a if placeholder != null else 1.0,
		"hidden": _finish_if_hidden.bind(picture),
		"leaving": finish.bind(picture),
	}
	picture.set_meta(STATE_META, state)
	picture.visibility_changed.connect(state.hidden)
	picture.tree_exiting.connect(state.leaving)
	if placeholder != null:
		placeholder.visible = true
	var turn_s := PAPER_TURN_S
	var lift_s := PAPER_LIFT_S
	if UiMotion.reduced():
		turn_s = REDUCED_S * 0.5
		lift_s = REDUCED_S * 0.5
		tween.tween_interval(REDUCED_S)
	else:
		var material := ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter("style", int(style))
		material.set_shader_parameter("paper", PAPER)
		material.set_shader_parameter("develop", 0.0)
		picture.material = material
		tween.tween_method(_set_develop.bind(material), 0.0, 1.0, DEVELOP_S).set_trans(
			Tween.TRANS_SINE
		)
	if placeholder is MapPlaceholder:
		tween.parallel().tween_method(_turn.bind(placeholder), 0.0, 1.0, turn_s).set_trans(
			Tween.TRANS_SINE
		)
		tween.parallel().tween_property(placeholder, "modulate:a", 0.0, lift_s).set_delay(turn_s)
	elif placeholder != null:
		tween.parallel().tween_property(placeholder, "modulate:a", 0.0, turn_s + lift_s)
	tween.finished.connect(finish.bind(picture))
	return true


## Whether `picture` is developing now.
static func is_developing(picture: CanvasItem) -> bool:
	return picture.has_meta(STATE_META)


## Ends `picture`'s develop at its visible end: the picture whole on its resting material, the
## placeholder painted as it was and hidden (or shown, if the picture has gone) at its own
## opacity again.
static func finish(picture: CanvasItem) -> void:
	if not picture.has_meta(STATE_META):
		return
	var state: Dictionary = picture.get_meta(STATE_META)
	picture.remove_meta(STATE_META)
	if picture.visibility_changed.is_connected(state.hidden):
		picture.visibility_changed.disconnect(state.hidden)
	if picture.tree_exiting.is_connected(state.leaving):
		picture.tree_exiting.disconnect(state.leaving)
	var tween: Tween = state.tween
	if tween.is_valid():
		tween.kill()
	picture.material = state.rest
	var placeholder: CanvasItem = state.placeholder
	if is_instance_valid(placeholder):
		if placeholder is MapPlaceholder:
			(placeholder as MapPlaceholder).turn_to_paper(WASH,0.0)
		placeholder.modulate.a = float(state.alpha)
		placeholder.visible = picture.get("texture") == null


## A develop whose picture is hidden or covered (a screen above it hides it) snaps to its end.
static func _finish_if_hidden(picture: CanvasItem) -> void:
	if not picture.is_visible_in_tree():
		finish(picture)


static func _set_develop(value: float, material: ShaderMaterial) -> void:
	material.set_shader_parameter("develop", value)


static func _turn(value: float, placeholder: MapPlaceholder) -> void:
	if is_instance_valid(placeholder):
		placeholder.turn_to_paper(WASH,value)
