class_name SettingsLayout
extends RefCounted

## Lays the Settings menu out as the mix's cards (UI mix card 3), per SettingsSpec, around the
## rows settings_menu.tscn declares. The scene's eight tabs become the mix's six: Audio is Sound,
## Graphics is Display and takes the Grid rows, Updates joins About, and the Interface tab is made
## from three Graphics rows. Each row then stands on its own SettingCard: the row's label is the
## card's title, the spec's sentence its second line, and what is left of the row (the control,
## and a slider's value, which moves to the slider's left) its control, centered on the card's
## middle. Short OptionButtons show as segmented pills, Text size as a stepped slider
## (SettingsMirrors). The rows keep their nodes and unique names, so no code that reads a
## control changes.
##
## There are no group headings and no per-group Reset: a tab is one section, which "Reset this
## section" puts back (groups holds one entry per tab for it). The same cards are what the search
## box filters: a card shows when every word typed is in its title, sentence or tab, and a tab
## shows in the rail when any card does. Cards whose title matches come before cards that only
## mention the words in their sentence.

const NO_RESULTS := "No settings match. Try fewer or different words."
## Names of the scene's old captions and rules, replaced by the cards' sentences.
const RETIRED := [
	"GridInfo", "NetworkInfo", "P2PDescription", "PrereleasesDescription", "HSeparator",
	"HSeparator2", "HSeparator2a",
]
## The tabs' margin (the cards start on the sheet's content column; room for the scroll handle at
## the right) and their column (12 px between cards).
const CARDS_MARGIN := &"SettingsCardsMargin"
const CARDS_COLUMN := &"BoxContainerSpaced"
## A slider on a card is this wide (design px), with its value to its left.
const SLIDER_WIDTH := 212.0

## One per tab (a section), in tab order: {id, title, tab, box (the tab's column), reset (null:
## the footer's Reset this section acts for it), controls (the value controls it puts back),
## derived (controls that refresh themselves)}.
var groups: Array[Dictionary] = []
## One per row: {block (its card, or the row when bare), row, tab, group (index into groups),
## text (lower case), label (the title, lower case), match}.
var entries: Array[Dictionary] = []
## The pills and stepped sliders that stand in for OptionButtons.
var mirrors := SettingsMirrors.new()

var _menu: SettingsMenu
var _empty: Label
## The margin the tabs stand in, which lets the list reach into the sheet's padding (_bleed_list).
var _bleed: MarginContainer


func _init(menu: SettingsMenu) -> void:
	_menu = menu


## Renames, merges and makes the tabs, then lays every tab's cards.
func build() -> void:
	var tabs := _menu.tab_container
	for tab in tabs.get_children():
		_retire(tab.get_node_or_null("Margin/Content"))
	for old_name in SettingsSpec.RENAMED:
		var renamed := tabs.get_node_or_null(String(old_name))
		if renamed:
			renamed.name = SettingsSpec.RENAMED[old_name]
	_make_interface_tab()
	for from in SettingsSpec.MERGED:
		_merge(String(from), String(SettingsSpec.MERGED[from]))
	var steam := not OS.get_environment("SteamAppId").is_empty()
	for row_name in SettingsSpec.HIDDEN + (SettingsSpec.STEAM_HIDDEN if steam else []):
		var hidden := tabs.find_child(String(row_name), true, false) as Control
		if hidden:
			hidden.visible = false
	var at := 0
	for spec in SettingsMenu.SECTIONS:
		var tab := tabs.get_node_or_null(String(spec[0]))
		if tab:
			tabs.move_child(tab, at)
			at += 1
	tabs.current_tab = 0
	for tab_name in SettingsSpec.TABS:
		_build_tab(String(tab_name))
	_bleed_list()
	_empty = Label.new()
	_empty.name = "NoResults"
	_empty.theme_type_variation = &"Caption"
	_empty.text = NO_RESULTS
	_empty.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_empty.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_empty.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_empty.visible = false
	_bleed.get_parent().add_child(_empty)
	_bleed.get_parent().move_child(_empty, _bleed.get_index() + 1)


## The list reaches past the sheet's content column into its right padding by the scroll handle's
## lane (SettingsCardsMargin's right margin and the bar's width, which every tab reserves: the
## SettingsListBleed variation), so the cards end on the column's right edge with the search field,
## the header's rule and Done, and the handle stands in the padding, as in the mix's mock.
func _bleed_list() -> void:
	var tabs := _menu.tab_container
	_bleed = MarginContainer.new()
	_bleed.name = "ListBleed"
	_bleed.theme_type_variation = &"SettingsListBleed"
	_bleed.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bleed.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := tabs.get_parent()
	box.add_child(_bleed)
	box.move_child(_bleed, tabs.get_index())
	tabs.reparent(_bleed, false)


## The section of tab `tab_name` (an entry of groups), or an empty dictionary.
func group_for_tab(tab_name: String) -> Dictionary:
	for group in groups:
		if group.tab == tab_name:
			return group
	return {}


## The section that holds `control`, or an empty dictionary.
func group_of(control: Node) -> Dictionary:
	for group in groups:
		if (group.controls as Array).has(control) or (group.derived as Array).has(control):
			return group
	return {}


## The card of row `row_name`, or null.
func card_of(row_name: String) -> SettingCard:
	for entry in entries:
		if String((entry.row as Node).name) == row_name:
			return entry.block as SettingCard
	return null


## Shows only the cards matching `text` (words separated by spaces; empty shows everything),
## hides rail sections left with none, and says so when nothing matches. Moves to the first
## section with a match when the current one has none.
func set_filter(text: String) -> void:
	var words := text.strip_edges().to_lower().split(" ", false)
	var name_hits := {}
	var tab_hits := {}
	for i in entries.size():
		var entry := entries[i]
		entry.match = _matches(entry, words)
		_sync_block(entry)
		if entry.match and (entry.row as Control).visible and not (entry.text as String).is_empty():
			tab_hits[entry.tab] = true
			if _names(entry, words):
				name_hits[i] = true
	_rank(name_hits)
	var current := String(_menu.section_rail.selected)
	var first := ""
	for spec in SettingsMenu.SECTIONS:
		var tab_name := String(spec[0])
		var shown: bool = tab_hits.has(tab_name) or words.is_empty()
		_menu.section_rail.set_item_visible(StringName(tab_name), shown)
		if shown and first.is_empty():
			first = tab_name
	if not words.is_empty() and not tab_hits.has(current) and not first.is_empty():
		_menu.section_rail.select(StringName(first))
	_menu.tab_container.visible = words.is_empty() or not tab_hits.is_empty()
	_bleed.visible = _menu.tab_container.visible
	_empty.visible = not _menu.tab_container.visible


## Whether every word is in the card's title (not only in its sentence). An empty search names
## nothing, so the cards keep their order.
func _names(entry: Dictionary, words: PackedStringArray) -> bool:
	if words.is_empty() or (entry.label as String).is_empty():
		return false
	for word in words:
		if not (entry.label as String).contains(word):
			return false
	return true


## Orders each tab's cards: those whose title matches come before those that only mention the
## words in a sentence ("Shadow quality" before "Quality"), each side in the table's order; with
## no search every card is back in its place. Cards inside a Foldout keep theirs.
func _rank(name_hits: Dictionary) -> void:
	var by_parent := {}
	for i in entries.size():
		var block := entries[i].block as Control
		var ids: Array = by_parent.get(block.get_parent(), [])
		ids.append(i)
		by_parent[block.get_parent()] = ids
	for parent: Node in by_parent:
		if parent is not VBoxContainer or parent.get_parent() is Foldout:
			continue
		var ids: Array = by_parent[parent]
		var slots: Array = ids.map(func(i: int) -> int: return (entries[i].block as Node).get_index())
		slots.sort()
		var order := ids.duplicate()
		order.sort_custom(
			func(a: int, b: int) -> bool:
				var rank_a := 0 if name_hits.has(a) else 1
				var rank_b := 0 if name_hits.has(b) else 1
				return a < b if rank_a == rank_b else rank_a < rank_b
		)
		for k in order.size():
			parent.move_child(entries[order[k]].block as Node, slots[k])


func _matches(entry: Dictionary, words: PackedStringArray) -> bool:
	if words.is_empty():
		return true
	if (entry.text as String).is_empty():
		return false
	for word in words:
		if not (entry.text as String).contains(word):
			return false
	return true


func _sync_block(entry: Dictionary) -> void:
	(entry.block as Control).visible = bool(entry.match) and (entry.row as Control).visible


## Frees the scene's old captions and rules in `content` (before any merge, whose name clashes
## would rename them).
static func _retire(content: Node) -> void:
	if content == null:
		return
	for child in content.get_children():
		if RETIRED.has(String(child.name)):
			content.remove_child(child)
			child.queue_free()


## Moves every row of tab `from` to the end of tab `into` and drops `from`.
func _merge(from: String, into: String) -> void:
	var tabs := _menu.tab_container
	var source := tabs.get_node_or_null(from)
	var target := tabs.get_node_or_null(into + "/Margin/Content")
	if source == null or target == null:
		return
	for child in source.get_node("Margin/Content").get_children():
		_move(child, target)
	tabs.remove_child(source)
	source.queue_free()


func _make_interface_tab() -> void:
	var tabs := _menu.tab_container
	var scroll := ScrollContainer.new()
	scroll.name = "Interface"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(margin)
	var content := VBoxContainer.new()
	content.name = "Content"
	content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(content)
	tabs.add_child(scroll)
	# Interface size, Reduce motion and Wind motion were Graphics rows: they come here.
	var display := tabs.get_node("Display/Margin/Content")
	for row_name in ["InterfaceSize", "ReduceMotion", "WindMotion"]:
		var row := display.find_child(row_name, true, false)
		if row:
			_move(row, content)


func _build_tab(tab_name: String) -> void:
	var tab := _menu.tab_container.get_node_or_null(tab_name) as ScrollContainer
	if tab == null:
		return
	# The bar's lane is kept whether the tab scrolls or not, so every tab's cards end on one edge.
	tab.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_RESERVE
	var margin := tab.get_node("Margin") as MarginContainer
	margin.theme_type_variation = CARDS_MARGIN
	var content := margin.get_node("Content") as VBoxContainer
	content.theme_type_variation = CARDS_COLUMN
	var group := {
		"id": StringName(tab_name),
		"title": tab_name,
		"tab": tab_name,
		"box": content,
		"reset": null,
		"controls": [],
		"derived": [],
	}
	groups.append(group)
	var listed := {}
	for name in SettingsSpec.HIDDEN:
		listed[name] = true
	for spec in SettingsSpec.TABS[tab_name]:
		listed[spec.row] = true
		listed[spec.get("desc_node", "")] = true
		listed[spec.get("foldout", "")] = true
	var specs: Array = (SettingsSpec.TABS[tab_name] as Array).duplicate()
	for child in content.get_children():
		if not listed.has(String(child.name)) and not child.is_queued_for_deletion():
			specs.append({"row": String(child.name)})
	for spec in specs:
		_build_row(content, spec, group, groups.size() - 1, tab_name)
	for child in content.get_children():
		if child is Foldout:
			content.move_child(child, -1)


func _build_row(
	content: VBoxContainer, spec: Dictionary, group: Dictionary, group_index: int, tab_name: String
) -> void:
	var row := content.find_child(String(spec.row), true, false) as Control
	if row == null:
		push_warning("SettingsLayout: no row %s in %s" % [spec.row, tab_name])
		return
	if bool(spec.get("attach", false)) and not entries.is_empty():
		# A line that belongs to the card above it (a note the row's own code shows and hides):
		# it goes under that card's sentence and takes no entry of its own.
		var above := entries.back().block as SettingCard
		if above:
			var lines := above.title_label.get_parent()
			_move(row, lines)
			# One more line gap under it, so the card's bottom padding matches the other cards' (P3-5:
			# 10.7 px under Re-detect's pebble at 720p against 14 to 15 elsewhere).
			var foot := Control.new()
			foot.name = String(row.name) + "Foot"
			foot.mouse_filter = Control.MOUSE_FILTER_IGNORE
			lines.add_child(foot)
		return
	if bool(spec.get("bare", false)) or bool(spec.get("note", false)):
		_bare(content, row, spec, group, group_index, tab_name)
		return
	var label_text := ""
	if row is HBoxContainer and row.get_child_count() > 0 and row.get_child(0) is Label:
		var label := row.get_child(0) as Label
		label_text = label.text
		row.remove_child(label)
		label.queue_free()
	var title := String(spec.get("title", label_text))
	var sentence := String(spec.get("desc", ""))
	var card := SettingCard.new()
	card.name = "Card_" + String(spec.row)
	card.setup(title, sentence)
	var parent: Node = content
	if spec.has("foldout"):
		var foldout := content.find_child(String(spec.foldout), true, false) as Foldout
		if foldout:
			parent = foldout.body
	parent.add_child(card)
	_shape(row, spec)
	var owners := {}
	_collect_owners(row, owners)
	row.get_parent().remove_child(row)
	card.set_control(row)
	for moved in owners:
		moved.owner = owners[moved]
	if spec.has("desc_node"):
		var node := content.find_child(String(spec.desc_node), true, false) as Label
		if node:
			_move(node, card.title_label.get_parent())
			node.theme_type_variation = card.sentence_label.theme_type_variation
			_left(node)
			# A hard line break in a scene label would leave a ragged second line.
			node.text = node.text.replace("\n", " ")
			sentence = node.text
	_collect_controls(row, group, bool(spec.get("derived", false)))
	var text := ("%s %s %s %s" % [title, label_text, sentence, tab_name]).to_lower()
	_add_entry(card, row, tab_name, group_index, text, title)


## A block that is not a setting (the shortcut list, a credit line) stands in the column as it is.
func _bare(
	content: VBoxContainer,
	row: Control,
	spec: Dictionary,
	group: Dictionary,
	group_index: int,
	tab_name: String
) -> void:
	content.move_child(row, -1)
	var text := ""
	if row is Label:
		_left(row as Label)
		text = ("%s %s" % [(row as Label).text, tab_name]).to_lower()
	else:
		_collect_controls(row, group, bool(spec.get("derived", false)))
	_add_entry(row, row, tab_name, group_index, text, "")


func _add_entry(
	block: Control, row: Control, tab_name: String, group_index: int, text: String, title: String
) -> void:
	var entry := {
		"block": block, "row": row, "tab": tab_name, "group": group_index, "text": text,
		"label": title.to_lower(), "match": true,
	}
	entries.append(entry)
	if block != row:
		row.visibility_changed.connect(_sync_block.bind(entry))
	_sync_block(entry)


## Fits what is left of a row to the right of its card: a slider takes a fixed width with its value
## to its left, and an OptionButton shows as pills or steps (SettingsMirrors).
func _shape(row: Control, spec: Dictionary) -> void:
	row.size_flags_horizontal = Control.SIZE_SHRINK_END
	row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if row is HBoxContainer:
		row.theme_type_variation = &"SettingRow"
	for child in row.get_children():
		if child is HSlider:
			var slider := child as HSlider
			slider.size_flags_horizontal = Control.SIZE_SHRINK_END
			slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			slider.custom_minimum_size.x = SLIDER_WIDTH
			var value := row.get_child(slider.get_index() + 1) as Label
			if value:
				row.move_child(value, slider.get_index())
				value.theme_type_variation = SettingsMirrors.VALUE_WORDS
		elif child is OptionButton:
			var option := child as OptionButton
			if bool(spec.get("steps", false)):
				mirrors.add_steps(option, _auto_at(option), _auto_word(option))
			elif SettingsMirrors.fits_pills(option):
				mirrors.add_pills(option)


## Where Auto lands on this window, as a percent of the stepped option's own scale: the Interface
## size Auto picks. Render scale is measured in the window's own pixels, so its Auto is 100 %, the
## right end, at every size (no callable: SettingsMirrors reads 100).
func _auto_at(option: OptionButton) -> Callable:
	var window := _menu.get_tree().root
	var base := func() -> Vector2:
		var size := Vector2(window.content_scale_size)
		return size if size.x > 0.0 and size.y > 0.0 else InterfaceSize.BASE_SIZE
	if String(option.name) == "InterfaceSizeOption":
		return func() -> int:
			var size := Vector2(window.size)
			return roundi(InterfaceSize.auto_factor(size, base.call()) * 100.0)
	return Callable()


## The value word while Auto is the choice, or "" for the knob's percent. Render scale's Auto draws
## the screen's own pixels (the full render from 1080p up, the window's size below it), so its
## word is "Native": a percent under 100 would read as a lowered setting (ui-mix-settings r4).
static func _auto_word(option: OptionButton) -> String:
	return "Native" if String(option.name) == "RenderScaleOption" else ""


func _collect_controls(row: Node, group: Dictionary, derived: bool) -> void:
	for node in row.find_children("*", "Control", true, false):
		if node.has_meta(SettingsMirrors.META):
			continue
		if node is HSlider or node is CheckButton or node is OptionButton:
			(group.derived if derived else group.controls).append(node)


static func _left(label: Label) -> void:
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL


## Moves `node` under `parent` and keeps the owner of everything in its subtree: remove_child
## clears them, and every `%UniqueName` lookup on the menu goes with them (Foldout does the same).
static func _move(node: Node, parent: Node) -> void:
	var owners := {}
	_collect_owners(node, owners)
	if node.get_parent():
		node.get_parent().remove_child(node)
	parent.add_child(node)
	for moved in owners:
		moved.owner = owners[moved]


static func _collect_owners(node: Node, out: Dictionary) -> void:
	if node.owner:
		out[node] = node.owner
	for child in node.get_children():
		_collect_owners(child, out)
