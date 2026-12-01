class_name SettingsSession
extends RefCounted

## What the open Settings menu knows about itself beyond its rows: the defaults every control would
## take, "Reset this section", and applying every change at once (UI mix card 3, approved with the
## mix's Settings: "Changes apply at once."). There is no Apply and nothing unsaved.
##
## Defaults are not listed twice: they are what SettingsMenu._show_defaults puts on the controls,
## read once into a dictionary (control name to value) when the menu opens. The four preferences
## that save the moment they change through their own handlers are not part of _show_defaults, so
## SettingsSpec.LIVE_DEFAULTS names theirs.
##
## Applying: a change is gathered for one frame, then applied and saved. The rows the board
## previews cheaply go through SettingsApply.preview (a shadow, water or grid change shows on the
## board behind the sheet as the row moves); the rows in SettingsSpec.FULL_APPLY go through the
## whole of SettingsApply.all, once per change. A slider previews while it is dragged and saves on
## release, so a drag never writes the file per tick. The display rows that can strand a player
## (SettingsSpec.UNDO_ROWS) offer Undo in the footer (footer_undo), which puts the value before the
## change back.

## Reset this section says so beside its Undo in the footer.
const UNDO_TEXT := "This section is back to its defaults."
## How long the footer's Undo stands.
const INLINE_UNDO_S := 8.0
## Loaded by path, not named, so the start-up script graph does not grow (test_boot_graph).
const CHROME_SCRIPT := "res://scenes/ui/settings_chrome.gd"

## Set once the menu has finished opening: before that and after it closes nothing applies.
var live := false
## The control names whose change offered Undo, in order (what a test reads).
var offered_undo: Array[String] = []

var _menu: SettingsMenu
var _layout: SettingsLayout
var _chrome  # SettingsChrome: the footer's More below and the small-text warning
var _defaults := {}
## The value of every control as last applied, by name (what an Undo puts back).
var _applied := {}
## Control names changed since the last flush; null keys a change made without a signal.
var _pending := {}
var _flush_queued := false
## Sliders held by a drag: the file waits for their release.
var _dragging := 0
var _save_waiting := false
## An Undo is being applied: it offers no Undo of its own.
var _undoing := false
var _slider_tween: Tween


func _init(menu: SettingsMenu, layout: SettingsLayout) -> void:
	_menu = menu
	_layout = layout


## Wires the controls and the footer. Call after the saved values are on the controls.
func start() -> void:
	_chrome = (load(CHROME_SCRIPT) as GDScript).new(_menu)
	_chrome.start()
	for control in value_controls():
		_connect_changed(control)
	_compute_defaults()
	_applied = read_all()
	refresh()


## Every control that holds a setting's value, in tree order (a mirror's own slider is a face of
## its OptionButton, not a setting).
func value_controls() -> Array[Control]:
	var out: Array[Control] = []
	for node in _menu.tab_container.find_children("*", "Control", true, false):
		if node.has_meta(SettingsMirrors.META):
			continue
		if node is HSlider or node is CheckButton or node is OptionButton:
			out.append(node as Control)
	return out


## Control name to value, for every value control.
func read_all() -> Dictionary:
	var out := {}
	for control in value_controls():
		out[String(control.name)] = value_of(control)
	return out


## Puts `values` (a read_all result) on the controls without firing any handler.
func write_all(values: Dictionary) -> void:
	for control in value_controls():
		if values.has(String(control.name)):
			show_value(control, values[String(control.name)])


static func value_of(control: Control) -> Variant:
	if control is OptionButton:
		return (control as OptionButton).get_selected_id()
	if control is CheckButton:
		return (control as CheckButton).button_pressed
	return (control as HSlider).value


static func show_value(control: Control, value: Variant) -> void:
	if control is OptionButton:
		var option := control as OptionButton
		var index := option.get_item_index(int(value))
		option.select(index if index >= 0 else 0)
	elif control is CheckButton:
		(control as CheckButton).set_pressed_no_signal(bool(value))
	else:
		(control as HSlider).set_value_no_signal(float(value))


static func same(a: Variant, b: Variant) -> bool:
	if a is float or b is float:
		return is_equal_approx(float(a), float(b))
	return a == b


## The default value of every control, by name (computed on first use).
func defaults() -> Dictionary:
	if _defaults.is_empty():
		_compute_defaults()
	return _defaults


## Re-reads the controls: the mirrors follow their options, and Reset this section is off while
## the section on show is already at its defaults.
func refresh() -> void:
	_layout.mirrors.sync()
	var group := current_group()
	_menu.reset_button.disabled = group.is_empty() or group_at_defaults(group)
	if _chrome:
		_chrome.refresh()


## The section on show (an entry of SettingsLayout.groups).
func current_group() -> Dictionary:
	return _layout.group_for_tab(String(_menu.section_rail.selected))


## Whether every section's rows already hold their defaults.
func all_at_defaults() -> bool:
	for group in _layout.groups:
		if not group_at_defaults(group):
			return false
	return true


func group_at_defaults(group: Dictionary) -> bool:
	var table := defaults()
	for control in group.controls:
		var key := String(control.name)
		if table.has(key) and not same(value_of(control), table[key]):
			return false
	return true


## Reset this section: puts every control of the section on show back on its default and offers
## the way back in a toast, since the reset is undone safely instead of confirmed first.
func reset_current() -> void:
	var group := current_group()
	if group.is_empty() or group_at_defaults(group):
		return
	var before := read_all()
	reset_group(group)
	footer_undo(UNDO_TEXT, restore.bind(before))


## Puts `values` (a read_all result) back, the four preferences that save at once through their
## own handlers, and applies them.
func restore(values: Dictionary) -> void:
	for control in value_controls():
		var key := String(control.name)
		if not values.has(key):
			continue
		if SettingsSpec.LIVE_DEFAULTS.has(key):
			_set_live(control, values[key])
		else:
			show_value(control, values[key])
		_pending[key] = true
	_after_silent_change()


## Puts every control of `group` back on its default. The four preferences that save at once go
## through their own handlers; the rest show the default and apply with the next flush. Sliders
## glide there (UiMotion.STATE_S) and snap under Reduce motion.
func reset_group(group: Dictionary) -> void:
	var table := defaults()
	var sliders: Array = []
	for control in group.controls:
		var key := String(control.name)
		if not table.has(key):
			continue
		if SettingsSpec.LIVE_DEFAULTS.has(key):
			_set_live(control, table[key])
		elif control is HSlider:
			sliders.append([control, table[key]])
		else:
			show_value(control, table[key])
			_pending[key] = true
	_glide(sliders)
	_after_silent_change()


## Something changed a control without a signal: re-read the controls and apply.
func touch() -> void:
	_pending[""] = true
	_queue_flush()


## The menu closes: a change still waiting (a drag's release, a queued frame) is applied and saved
## now, and nothing applies after.
func finish() -> void:
	if _flush_queued or _save_waiting or not _pending.is_empty():
		_dragging = 0
		_flush()
	live = false


func _after_silent_change() -> void:
	if _menu.has_method(&"_refresh_quality"):
		_menu.call(&"_refresh_quality")
	touch()


func _set_live(control: Control, value: Variant) -> void:
	if control is OptionButton:
		var option := control as OptionButton
		var index := option.get_item_index(int(value))
		if index != option.selected:
			option.select(index)
			option.item_selected.emit(index)
	elif control is CheckButton:
		(control as CheckButton).button_pressed = bool(value)


func _glide(sliders: Array) -> void:
	if sliders.is_empty():
		return
	if _slider_tween and _slider_tween.is_valid():
		_slider_tween.kill()
	_menu._resetting = true
	if UiMotion.reduced():
		for pair in sliders:
			(pair[0] as HSlider).value = pair[1]
		_menu._resetting = false
		return
	_slider_tween = _menu.create_tween()
	_slider_tween.set_parallel(true)
	_slider_tween.set_ease(Tween.EASE_OUT)
	_slider_tween.set_trans(UiMotion.ARRIVE_TRANS)
	for pair in sliders:
		_slider_tween.tween_property(pair[0], "value", pair[1], UiMotion.STATE_S)
	_slider_tween.finished.connect(_on_glide_finished.bind(_slider_tween))


func _on_glide_finished(tween: Tween) -> void:
	if tween == _slider_tween:
		_menu._resetting = false


func _compute_defaults() -> void:
	var saved := read_all()
	_menu._show_defaults(true)
	_defaults = read_all()
	for key in SettingsSpec.LIVE_DEFAULTS:
		_defaults[key] = SettingsSpec.LIVE_DEFAULTS[key]
	write_all(saved)
	_menu._update_value_labels()
	if _menu.has_method(&"_refresh_quality"):
		_menu.call(&"_refresh_quality")


func _connect_changed(control: Control) -> void:
	var key := String(control.name)
	if control is HSlider:
		var slider := control as HSlider
		slider.value_changed.connect(_changed.bind(key))
		slider.drag_started.connect(_on_drag_started)
		slider.drag_ended.connect(_on_drag_ended)
	elif control is CheckButton:
		(control as CheckButton).toggled.connect(_changed.bind(key))
	else:
		(control as OptionButton).item_selected.connect(_changed.bind(key))


func _changed(_value: Variant, key: String) -> void:
	_pending[key] = true
	_queue_flush()


func _on_drag_started() -> void:
	_dragging += 1


func _on_drag_ended(_value_changed: bool) -> void:
	_dragging = maxi(_dragging - 1, 0)
	if _dragging == 0 and _save_waiting:
		_queue_flush()


func _queue_flush() -> void:
	if not _flush_queued:
		_flush_queued = true
		_flush.call_deferred()


## Applies what changed since the last flush and saves, or waits for a drag's release to save.
func _flush() -> void:
	_flush_queued = false
	var names := _pending.keys()
	_pending.clear()
	refresh()
	if not live:
		return
	var full := names.has("")
	var previews := full
	for key: String in names:
		full = full or SettingsSpec.FULL_APPLY.has(key)
		previews = previews or not SettingsSpec.LIVE_DEFAULTS.has(key)
	if full:
		_menu._apply_settings()
	elif previews:
		_menu._apply_preview()
	if _dragging > 0:
		_save_waiting = previews or _save_waiting
		return
	if previews or _save_waiting:
		_menu._save_settings()
	_save_waiting = false
	if not _undoing:
		for key: String in names:
			if SettingsSpec.UNDO_ROWS.has(key) and _applied.has(key):
				_offer_undo(key, _applied[key])
	_undoing = false
	_applied = read_all()


## A display change that can strand the player says what changed and offers to put `previous` back,
## in the footer's free middle (footer_undo).
func _offer_undo(key: String, previous: Variant) -> void:
	offered_undo.append(key)
	var control := _menu.get_node_or_null("%" + key) as Control
	footer_undo(undo_words(key, control), _undo.bind(key, previous))


## Settings' one home for Undo, at every window size (ui-mix-settings r4, ruling 4): the footer's
## free middle reads `words` and an Undo ghost pebble for INLINE_UNDO_S, then empties. It stands
## inside the footer's spacer, so nothing moves when it comes or goes, and no toast is raised. A
## second change within the time replaces it: the footer names the newest, and Undo reverts that.
func footer_undo(words: String, undo: Callable) -> void:
	var spacer := _menu.reset_button.get_parent().get_node_or_null(^"Spacer") as Control
	if spacer == null:
		return
	_clear_footer_undo(spacer)
	var note := HBoxContainer.new()
	note.name = "FooterUndo"
	note.alignment = BoxContainer.ALIGNMENT_CENTER
	note.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	note.theme_type_variation = &"SettingRow"
	var label := Label.new()
	label.name = "Words"
	label.text = words
	# Body ink, not the caption's soft role (4.30:1 at 720 in r4's first capture).
	label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	note.add_child(label)
	var pebble := Pebble.make("Undo", "arrow-back-up", Pebble.Kind.GHOST)
	pebble.name = "Undo"
	pebble.tooltip_text = "Put the previous value back"
	pebble.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	note.add_child(pebble)
	spacer.add_child(note)
	# A weak reference: the timer can outlive a note a newer change replaced.
	var held: WeakRef = weakref(note)
	var gone := func() -> void:
		var shown := held.get_ref() as Node
		if shown != null and shown.get_parent() != null:
			shown.get_parent().remove_child(shown)
			shown.queue_free()
	pebble.pressed.connect(gone)
	pebble.pressed.connect(undo)
	_menu.get_tree().create_timer(INLINE_UNDO_S).timeout.connect(gone)


static func _clear_footer_undo(spacer: Control) -> void:
	var old := spacer.get_node_or_null(^"FooterUndo")
	if old:
		spacer.remove_child(old)
		old.queue_free()


## What the footer says after a change to `key`: the setting's name and its new value ("Render
## scale 100%."), so the Undo beside it is unambiguous.
static func undo_words(key: String, control: Control) -> String:
	match key:
		"RenderScaleOption":
			var id := (control as OptionButton).get_selected_id() if control else RenderScale.FULL
			return "Render scale %s." % ("Auto" if id == RenderScale.AUTO else "%d%%" % id)
		"FullscreenCheck":
			var on := control != null and (control as BaseButton).button_pressed
			return "Fullscreen %s." % ("on" if on else "off")
	return String(SettingsSpec.UNDO_ROWS.get(key, "Changed")) + "."


func _undo(key: String, previous: Variant) -> void:
	if not is_instance_valid(_menu) or not _menu.is_inside_tree():
		return
	var control := _menu.get_node_or_null("%" + key) as Control
	if control == null:
		return
	show_value(control, previous)
	_undoing = true
	if _menu.has_method(&"_refresh_quality"):
		_menu.call(&"_refresh_quality")
	_pending[key] = true
	_queue_flush()
