class_name PictureDevelop
extends RefCounted

## A map picture that lands IN PLACE over its placeholder develops in like a photograph (board
## item 113): the background baker has just made it while the screen is open. A picture the
## screen opened with, and any later re-show of it, shows at once. One reveal for the three
## swaps: the title's level cards (LevelCard.show_picture), the title's detail panel
## (MapPanel.show_picture) and the room's shelf and stage (RoomRows.set_map_well with develop).
##
## develop() puts a per-picture copy of ui_picture_develop.gdshader on the picture for the run,
## tweens its `develop` from 0 to 1 over DEVELOP_S while the placeholder (its pastel wash and the
## map's letter) fades out over it, and at the end hands the picture back its resting material
## (the shared card-thumb key), so a still card costs what it did. Two looks, both starting from
## blank warm paper: Style.PHOTO, a darkroom print (warm sepia darks first, then the mid-tones,
## colour last), and Style.TRAY, a calm wipe of developer across the card with a narrow wet
## front. STYLE picks the shipped one. Under Reduce motion the placeholder only cross-fades away
## over REDUCED_S. A develop that is cut short (the picture changes, the card is set up again)
## snaps to its end (UI_TASTE M6).

enum Style { PHOTO, TRAY }

## The shipped look: Style.PHOTO (A). Style.TRAY (B) is the bolder tray wipe.
const STYLE := Style.PHOTO
## One authored moment, past the UI's 0.4 s cap like the backdrop's change of light: it runs on
## a still screen (a bake starts only after 3 s with no input) and no control waits on it.
const DEVELOP_S := 1.6
## How long the placeholder takes to fade off the developing print.
const PLACEHOLDER_FADE_S := 0.55
## The cross-fade under Reduce motion.
const REDUCED_S := UiMotion.ENTRANCE_S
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
## leaves the develop running.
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
	}
	picture.set_meta(STATE_META, state)
	if placeholder != null:
		placeholder.visible = true
	if UiMotion.reduced():
		if placeholder != null:
			tween.tween_property(placeholder, "modulate:a", 0.0, REDUCED_S)
		else:
			tween.tween_interval(REDUCED_S)
	else:
		var material := ShaderMaterial.new()
		material.shader = SHADER
		material.set_shader_parameter("style", int(style))
		material.set_shader_parameter("develop", 0.0)
		picture.material = material
		tween.tween_method(_set_develop.bind(material), 0.0, 1.0, DEVELOP_S).set_trans(
			Tween.TRANS_SINE
		)
		if placeholder != null:
			tween.parallel().tween_property(placeholder, "modulate:a", 0.0, PLACEHOLDER_FADE_S)
	tween.finished.connect(finish.bind(picture))
	return true


## Whether `picture` is developing now.
static func is_developing(picture: CanvasItem) -> bool:
	return picture.has_meta(STATE_META)


## Ends `picture`'s develop at its visible end: the picture whole on its resting material, the
## placeholder hidden (or shown, if the picture has gone) at its own opacity again.
static func finish(picture: CanvasItem) -> void:
	if not picture.has_meta(STATE_META):
		return
	var state: Dictionary = picture.get_meta(STATE_META)
	picture.remove_meta(STATE_META)
	var tween: Tween = state.tween
	if tween.is_valid():
		tween.kill()
	picture.material = state.rest
	var placeholder: CanvasItem = state.placeholder
	if is_instance_valid(placeholder):
		placeholder.modulate.a = float(state.alpha)
		placeholder.visible = picture.get("texture") == null


static func _set_develop(value: float, material: ShaderMaterial) -> void:
	material.set_shader_parameter("develop", value)
