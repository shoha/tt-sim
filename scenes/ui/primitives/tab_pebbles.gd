class_name TabPebbles
extends HBoxContainer

## A row of pebble tabs (docs/THEME_GUIDE.md "UI Primitives"; plan card 2): the browser's Add
## token tabs, Settings' sections. Every tab is a Pebble (never bare words, round 4); the picked
## one is PebblePicked, the ink fill with cream words, as every pick among small controls is.
## tab_selected fires only for a click; select() is silent. Each tab is named for its id.

signal tab_selected(id: StringName)

var selected: StringName = &""

var _tabs: Dictionary = {}


func _init() -> void:
	theme_type_variation = &"TabRow"
	mouse_filter = Control.MOUSE_FILTER_IGNORE


## Adds a tab `id` with `label` and an optional icon; the first one added is picked.
func add_tab(id: StringName, label: String, icon_name: String = "") -> Pebble:
	var tab := Pebble.make(label, icon_name)
	tab.name = String(id)
	tab.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	tab.pressed.connect(_on_pressed.bind(id))
	add_child(tab)
	_tabs[id] = tab
	if selected.is_empty():
		select(id)
	return tab


## Picks `id` without a signal.
func select(id: StringName) -> void:
	if not _tabs.has(id):
		return
	selected = id
	for other: StringName in _tabs:
		var tab: Pebble = _tabs[other]
		tab.kind = Pebble.Kind.PICKED if other == id else Pebble.Kind.QUIET


## The tab `id`, or null.
func tab(id: StringName) -> Pebble:
	return _tabs.get(id)


func _on_pressed(id: StringName) -> void:
	if id == selected:
		return
	select(id)
	tab_selected.emit(id)
