class_name SettingsMirrors
extends RefCounted

## The mix's faces for the Settings menu's OptionButtons (UI mix card 3). The OptionButton stays
## the setting's model: every table (SettingsValues, SettingsSession, SettingsApply, the tests)
## reads and writes it as before. It is hidden on its card and a mirror stands in its place:
## - pills: a choice of at most PILL_MAX items with short words shows as SegmentPills, the picked
##   one the ink fill (the mock's Window, Shadows, Frame limit cards);
## - steps: an option the spec marks `"steps"` (Text size, Render scale) shows as a stepped slider
##   over its fixed choices, smallest at the left, a dot at each stop, with the value word to its
##   left (the mock's Render scale "90%"). The choice with id AUTO_ID is not a stop: it is an
##   "Auto" pill at the row's left, picked while Auto is the choice, and the knob and the value
##   word then stand where Auto lands on this window (`auto_at`, a percent), so Auto never reads as
##   the smallest size. Moving the knob picks that fixed size; pressing the picked Auto pill keeps
##   the size under the knob as a fixed one. A drag commits on release, since an Interface size
##   change rescales the whole canvas under the pointer; a key press commits at once.
## A mirror's press selects the option and emits its item_selected, so the option's own handlers
## run as if it had been picked. Code that sets the option silently (a load, a reset, an Undo)
## is followed by sync(), which SettingsSession.refresh calls after every change and the menu
## calls when the window resizes (Auto's place moves with it).

## The most choices shown as pills, and the most characters their words may take together.
const PILL_MAX := 4
const PILL_CHARS := 30
## The stepped slider's width and its value word's column (design px).
const STEP_WIDTH := 212.0
const STEP_WORDS := 56.0
## The item id of an option's Auto choice (InterfaceSize.AUTO and RenderScale.AUTO); the other
## ids of a stepped option are percents.
const AUTO_ID := 0
## An option's meta naming the item id whose pill stands apart (add_pills).
const APART_META := &"pills_apart"
## A setting's value word: the numeric role (Inter 600, tabular) in ink (ui-mix-settings r3).
const VALUE_WORDS := &"SettingValue"
## Marks a mirror's own slider, so SettingsSession does not count it as a setting.
const META := &"settings_mirror"

## One per mirror: {option, pills (SegmentPills or null), slider (HSlider or null), words (Label),
## auto (the Auto pill or null), auto_at (Callable returning Auto's percent here)}.
var _mirrors: Array[Dictionary] = []


## Whether `option`'s choices fit as pills.
static func fits_pills(option: OptionButton) -> bool:
	if option.item_count < 2 or option.item_count > PILL_MAX:
		return false
	var chars := 0
	for i in option.item_count:
		chars += option.get_item_text(i).length()
	return chars <= PILL_CHARS


## Shows `option` as pills beside it (the option is hidden, kept as the model). An option whose
## APART_META names an item id stands that item's pill apart behind a gap (Quality's Custom).
func add_pills(option: OptionButton) -> SegmentPills:
	var pills := SegmentPills.new()
	pills.name = String(option.name) + "Pills"
	var apart := int(option.get_meta(APART_META, -1))
	for i in option.item_count:
		if option.get_item_id(i) == apart and i > 0:
			pills.add_gap()
		var pill := pills.add_segment(_id(option, i), option.get_item_text(i), option.tooltip_text)
		pill.disabled = option.is_item_disabled(i)
	pills.segment_selected.connect(_on_pill.bind(option))
	_place(option, pills)
	_mirrors.append({"option": option, "pills": pills, "slider": null, "words": null})
	return pills


## Shows `option` as a stepped slider over its fixed choices with the value word to its left, and
## an Auto pill before them when the option has an Auto choice. `auto_at` returns the percent Auto
## picks on this window (where the knob stands while Auto is the choice); `auto_word`, when not
## empty, is the value word while Auto is the choice (Render scale's "Native").
func add_steps(
	option: OptionButton, auto_at: Callable = Callable(), auto_word: String = ""
) -> HSlider:
	var row := HBoxContainer.new()
	row.name = String(option.name) + "Steps"
	row.theme_type_variation = &"SettingRow"
	var auto: Button = null
	if option.get_item_index(AUTO_ID) >= 0:
		auto = Button.new()
		auto.name = "Auto"
		auto.text = "Auto"
		auto.toggle_mode = true
		auto.theme_type_variation = &"SegmentPill"
		auto.custom_minimum_size = Vector2(SegmentPills.MIN_WIDTH, SegmentPills.HEIGHT)
		auto.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		auto.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		row.add_child(auto)
	var words := Label.new()
	words.name = "Words"
	words.theme_type_variation = VALUE_WORDS
	words.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	words.custom_minimum_size = Vector2(STEP_WORDS, 0)
	row.add_child(words)
	var slider := HSlider.new()
	slider.name = "Slider"
	slider.set_meta(META, true)
	slider.min_value = 0
	slider.step = 1
	slider.ticks_on_borders = true
	slider.ticks_position = Slider.TICK_POSITION_CENTER
	slider.custom_minimum_size = Vector2(STEP_WIDTH, 0)
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)
	var mirror := {
		"option": option, "pills": null, "slider": slider, "words": words, "auto": auto,
		"auto_at": auto_at, "auto_word": auto_word,
	}
	_fit_stops(mirror)
	slider.value_changed.connect(_on_step_moved.bind(mirror))
	slider.drag_started.connect(slider.set_meta.bind(&"dragging", true))
	slider.drag_ended.connect(_on_step_released.bind(mirror))
	if auto:
		auto.pressed.connect(_on_auto.bind(mirror))
	_place(option, row)
	_mirrors.append(mirror)
	return slider


## Puts every option's current choice on its mirror, without firing anything.
func sync() -> void:
	for mirror in _mirrors:
		var option := mirror.option as OptionButton
		if mirror.pills:
			var pills := mirror.pills as SegmentPills
			for i in option.item_count:
				var pill := pills.segment(_id(option, i))
				if pill:
					pill.disabled = option.is_item_disabled(i)
			pills.select(_id(option, option.selected))
			continue
		var slider := mirror.slider as HSlider
		_fit_stops(mirror)
		var is_auto := _is_auto(mirror)
		if mirror.auto:
			(mirror.auto as Button).set_pressed_no_signal(is_auto)
		if not slider.has_meta(&"dragging"):
			slider.set_value_no_signal(_stop_at(mirror, _shown_percent(mirror)))
		_show_words(mirror, int(slider.value))
		var tip := option.tooltip_text
		var now := option.get_item_text(option.selected) if option.selected >= 0 else ""
		slider.tooltip_text = tip if now.is_empty() else "%s\n\nNow: %s" % [tip, now]
		if mirror.auto:
			(mirror.auto as Button).tooltip_text = slider.tooltip_text


## The option's fixed choices (every item but Auto), as item indices ordered by id, smallest first.
static func stops(option: OptionButton) -> Array[int]:
	var out: Array[int] = []
	for i in option.item_count:
		if option.get_item_id(i) != AUTO_ID:
			out.append(i)
	out.sort_custom(func(a: int, b: int) -> bool: return option.get_item_id(a) < option.get_item_id(b))
	return out


static func _id(option: OptionButton, index: int) -> StringName:
	return StringName(str(option.get_item_id(index)))


## The mirror takes the option's place in its row; the option stays there, hidden.
static func _place(option: OptionButton, mirror: Control) -> void:
	var row := option.get_parent()
	row.add_child(mirror)
	row.move_child(mirror, option.get_index() + 1)
	option.visible = false


## The slider's range and dots follow the option's stops (an option refilled for a resized window).
static func _fit_stops(mirror: Dictionary) -> void:
	var slider := mirror.slider as HSlider
	var count := stops(mirror.option as OptionButton).size()
	slider.max_value = maxi(count - 1, 0)
	slider.tick_count = count


static func _is_auto(mirror: Dictionary) -> bool:
	return mirror.auto != null and (mirror.option as OptionButton).get_selected_id() == AUTO_ID


## The percent the knob shows: Auto's on this window while Auto is the choice, else the choice's.
static func _shown_percent(mirror: Dictionary) -> int:
	var option := mirror.option as OptionButton
	if _is_auto(mirror):
		var auto_at := mirror.auto_at as Callable
		return int(auto_at.call()) if auto_at.is_valid() else 100
	return option.get_selected_id()


## The stop nearest `percent`.
static func _stop_at(mirror: Dictionary, percent: int) -> int:
	var option := mirror.option as OptionButton
	var all := stops(option)
	var best := 0
	for k in all.size():
		var gap := absi(option.get_item_id(all[k]) - percent)
		if gap < absi(option.get_item_id(all[best]) - percent):
			best = k
	return best


static func _show_words(mirror: Dictionary, stop: int) -> void:
	var option := mirror.option as OptionButton
	var all := stops(option)
	var auto_word := String(mirror.get("auto_word", ""))
	# While a drag leaves Auto the pill is already off, so the word follows the knob.
	if _is_auto(mirror) and (mirror.auto as Button).button_pressed and not auto_word.is_empty():
		(mirror.words as Label).text = auto_word
	elif stop >= 0 and stop < all.size():
		(mirror.words as Label).text = "%d%%" % option.get_item_id(all[stop])


func _on_pill(id: StringName, option: OptionButton) -> void:
	_commit(option, option.get_item_index(int(String(id))))


func _on_step_moved(value: float, mirror: Dictionary) -> void:
	var slider := mirror.slider as HSlider
	if mirror.auto:
		(mirror.auto as Button).set_pressed_no_signal(false)
	_show_words(mirror, int(value))
	# A drag commits on release; a key or a click on the track commits now.
	if not slider.has_meta(&"dragging"):
		_commit_stop(mirror, int(value))


func _on_step_released(changed: bool, mirror: Dictionary) -> void:
	var slider := mirror.slider as HSlider
	slider.remove_meta(&"dragging")
	if changed:
		_commit_stop(mirror, int(slider.value))
	else:
		sync()


## The Auto pill: picks Auto, or, pressed while picked, keeps the size under the knob as fixed.
func _on_auto(mirror: Dictionary) -> void:
	var option := mirror.option as OptionButton
	if _is_auto(mirror):
		_commit_stop(mirror, int((mirror.slider as HSlider).value))
	else:
		_commit(option, option.get_item_index(AUTO_ID))
	sync()


static func _commit_stop(mirror: Dictionary, stop: int) -> void:
	var all := stops(mirror.option as OptionButton)
	if stop >= 0 and stop < all.size():
		_commit(mirror.option as OptionButton, all[stop])


## Selects `index` on `option` and runs its handlers, unless it is already the choice.
static func _commit(option: OptionButton, index: int) -> void:
	if index < 0 or index == option.selected:
		return
	option.select(index)
	option.item_selected.emit(index)
