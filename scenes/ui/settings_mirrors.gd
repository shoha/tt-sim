class_name SettingsMirrors
extends RefCounted

## The mix's faces for the Settings menu's OptionButtons (UI mix card 3). The OptionButton stays
## the setting's model: every table (SettingsValues, SettingsSession, SettingsApply, the tests)
## reads and writes it as before. It is hidden on its card and a mirror stands in its place:
## - pills: a choice of at most PILL_MAX items with short words shows as SegmentPills, the picked
##   one the ink fill (the mock's Window, Shadows, Frame limit cards);
## - steps: an option the spec marks `"steps"` shows as a stepped slider with the choice's words
##   to its left (Text size). It commits on release, since an Interface size change rescales the
##   whole canvas under the pointer; a key press commits at once.
## A mirror's press selects the option and emits its item_selected, so the option's own handlers
## run as if it had been picked. Code that sets the option silently (a load, a reset, an Undo)
## is followed by sync(), which SettingsSession.refresh calls after every change.

## The most choices shown as pills, and the most characters their words may take together.
const PILL_MAX := 4
const PILL_CHARS := 30
## The stepped slider's width and its words' column (design px).
const STEP_WIDTH := 212.0
const STEP_WORDS := 120.0
## Marks a mirror's own slider, so SettingsSession does not count it as a setting.
const META := &"settings_mirror"

## One per mirror: {option, pills (SegmentPills or null), slider (HSlider or null), words (Label)}.
var _mirrors: Array[Dictionary] = []


## Whether `option`'s choices fit as pills.
static func fits_pills(option: OptionButton) -> bool:
	if option.item_count < 2 or option.item_count > PILL_MAX:
		return false
	var chars := 0
	for i in option.item_count:
		chars += option.get_item_text(i).length()
	return chars <= PILL_CHARS


## Shows `option` as pills beside it (the option is hidden, kept as the model).
func add_pills(option: OptionButton) -> SegmentPills:
	var pills := SegmentPills.new()
	pills.name = String(option.name) + "Pills"
	for i in option.item_count:
		var pill := pills.add_segment(_id(option, i), option.get_item_text(i), option.tooltip_text)
		pill.disabled = option.is_item_disabled(i)
	pills.segment_selected.connect(_on_pill.bind(option))
	_place(option, pills)
	_mirrors.append({"option": option, "pills": pills, "slider": null, "words": null})
	return pills


## Shows `option` as a stepped slider with the picked choice's words to its left.
func add_steps(option: OptionButton) -> HSlider:
	var row := HBoxContainer.new()
	row.name = String(option.name) + "Steps"
	row.theme_type_variation = &"SettingRow"
	var words := Label.new()
	words.name = "Words"
	words.theme_type_variation = &"Body"
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	words.custom_minimum_size = Vector2(STEP_WORDS, 0)
	row.add_child(words)
	var slider := HSlider.new()
	slider.name = "Slider"
	slider.set_meta(META, true)
	slider.min_value = 0
	slider.max_value = maxi(option.item_count - 1, 0)
	slider.step = 1
	slider.custom_minimum_size = Vector2(STEP_WIDTH, 0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	slider.tooltip_text = option.tooltip_text
	row.add_child(slider)
	var mirror := {"option": option, "pills": null, "slider": slider, "words": words}
	slider.value_changed.connect(_on_step_moved.bind(mirror))
	slider.drag_started.connect(slider.set_meta.bind(&"dragging", true))
	slider.drag_ended.connect(_on_step_released.bind(mirror))
	_place(option, row)
	_mirrors.append(mirror)
	return slider


## Puts every option's current choice on its mirror, without firing anything. The steps' range
## follows an option refilled for a resized window.
func sync() -> void:
	for mirror in _mirrors:
		var option := mirror.option as OptionButton
		if mirror.pills:
			(mirror.pills as SegmentPills).select(_id(option, option.selected))
		else:
			var slider := mirror.slider as HSlider
			slider.max_value = maxi(option.item_count - 1, 0)
			if not slider.has_meta(&"dragging"):
				slider.set_value_no_signal(option.selected)
			(mirror.words as Label).text = option.get_item_text(int(slider.value))


static func _id(option: OptionButton, index: int) -> StringName:
	return StringName(str(option.get_item_id(index)))


## The mirror takes the option's place in its row; the option stays there, hidden.
static func _place(option: OptionButton, mirror: Control) -> void:
	var row := option.get_parent()
	row.add_child(mirror)
	row.move_child(mirror, option.get_index() + 1)
	option.visible = false


func _on_pill(id: StringName, option: OptionButton) -> void:
	_commit(option, option.get_item_index(int(String(id))))


func _on_step_moved(value: float, mirror: Dictionary) -> void:
	var slider := mirror.slider as HSlider
	var option := mirror.option as OptionButton
	(mirror.words as Label).text = option.get_item_text(int(value))
	# A drag commits on release; a key or a click on the track commits now.
	if not slider.has_meta(&"dragging"):
		_commit(option, int(value))


func _on_step_released(changed: bool, mirror: Dictionary) -> void:
	var slider := mirror.slider as HSlider
	slider.remove_meta(&"dragging")
	if changed:
		_commit(mirror.option as OptionButton, int(slider.value))


## Selects `index` on `option` and runs its handlers, unless it is already the choice.
static func _commit(option: OptionButton, index: int) -> void:
	if index < 0 or index == option.selected:
		return
	option.select(index)
	option.item_selected.emit(index)
