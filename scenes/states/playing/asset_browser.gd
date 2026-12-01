class_name AssetBrowser
extends VBoxContainer

## A tabbed browser for all asset packs.
## Each tab contains assets from one pack with its own search filter. The first tab,
## "Avatar" (AvatarTab), lists the player's saved avatars to place and opens the avatar
## builder for a player figure built from the kit every client ships rather than from a
## pack.

signal asset_selected(pack_id: String, asset_id: String, variant_id: String)
signal asset_drag_started(pack_id: String, asset_id: String, variant_id: String, icon: Texture2D)
signal avatar_build_requested
## A saved avatar (AvatarLibrary entry) picked in the Avatar tab, to place.
signal library_avatar_chosen(entry: Dictionary)
## A saved avatar dragged out of the Avatar tab, to drag-place; `icon` is its card's picture.
signal library_avatar_drag_started(entry: Dictionary, icon: Texture2D)

const AssetPackTabScene = preload("res://scenes/states/playing/asset_pack_tab.tscn")
const AvatarTabScene = preload("res://scenes/states/playing/avatar_tab.tscn")

var _tabs: Dictionary = {}  # pack_id -> AssetPackTab
var _avatar_tab: AvatarTab = null

@onready var tab_container: TabContainer = $TabContainer


func _ready() -> void:
	# The kinds mark their pick as the Settings sections do (one constant for both strips).
	tab_container.theme_type_variation = IconRail.strip_variation(IconRail.STRIP_PICK)
	_add_avatar_tab()
	# Wait for AssetManager to be ready
	if AssetManager.get_packs().size() > 0:
		_create_tabs()
	else:
		AssetManager.packs_loaded.connect(_on_packs_loaded, CONNECT_ONE_SHOT)


func _on_packs_loaded() -> void:
	_create_tabs()


func _create_tabs() -> void:
	# Disconnect before clearing to avoid stale connections
	if tab_container.tab_changed.is_connected(_on_tab_changed):
		tab_container.tab_changed.disconnect(_on_tab_changed)

	# Remove existing tabs immediately (not queue_free) to avoid dual-children
	# issues where old and new tabs coexist in the TabContainer
	var old_children = tab_container.get_children()
	for child in old_children:
		if child == _avatar_tab:
			continue
		tab_container.remove_child(child)
		child.queue_free()
	_tabs.clear()

	# Create a tab for each pack
	var packs = AssetManager.get_packs()
	print("AssetBrowser: _create_tabs() — creating %d tabs" % packs.size())
	for pack in packs:
		var tab = AssetPackTabScene.instantiate() as AssetPackTab
		tab.name = pack.display_name
		tab_container.add_child(tab)
		tab_container.set_tab_tooltip(tab.get_index(), pack_tooltip(pack))
		tab.setup(pack.pack_id)
		tab.asset_selected.connect(_on_asset_selected)
		tab.asset_drag_started.connect(_on_asset_drag_started)
		_tabs[pack.pack_id] = tab

	# Refresh the first tab
	if tab_container.get_child_count() > 0:
		_refresh_current_tab()

	# Connect to tab changes
	tab_container.tab_changed.connect(_on_tab_changed)


## The tooltip of a pack's tab: "Built in" (LibraryNames.BUILT_IN) for a pack that ships with
## the game, then the pack's credit line, one per line; "" for a user pack that declares neither
## (no tooltip).
static func pack_tooltip(pack: AssetPack) -> String:
	var lines := PackedStringArray()
	if pack.is_builtin:
		lines.append(LibraryNames.BUILT_IN)
	var credit := pack.credit_line()
	if credit != "":
		lines.append(credit)
	return "\n".join(lines)


## Add a tab for a newly-completed pack download, or refresh it if a tab for
## this pack_id already exists. Unlike _create_tabs(), this touches only the
## one affected tab instead of tearing down and rebuilding every tab (which
## would reset the user's tab selection/search filter and block the main
## thread once per existing tab via AssetPackTab._exit_tree()'s thread join).
func _add_or_refresh_tab(pack_id: String) -> void:
	if _tabs.has(pack_id):
		_tabs[pack_id].refresh()
		return

	var pack = AssetManager.get_pack(pack_id)
	if pack == null:
		push_warning("AssetBrowser: _add_or_refresh_tab called for unknown pack_id: " + pack_id)
		return

	var tab = AssetPackTabScene.instantiate() as AssetPackTab
	tab.name = pack.display_name
	tab_container.add_child(tab)
	tab_container.set_tab_tooltip(tab.get_index(), pack_tooltip(pack))
	tab.setup(pack.pack_id)
	tab.asset_selected.connect(_on_asset_selected)
	tab.asset_drag_started.connect(_on_asset_drag_started)
	_tabs[pack_id] = tab

	# _create_tabs() may not have run yet (e.g. this pack finished downloading
	# before the initial catalog loaded), so make sure tab_changed is wired up.
	if not tab_container.tab_changed.is_connected(_on_tab_changed):
		tab_container.tab_changed.connect(_on_tab_changed)


## The "Avatar" tab, first and kept across pack tab rebuilds; absent while avatars are a
## dev feature (DevFeatures.avatars), so get_avatar_tab returns null in releases.
func _add_avatar_tab() -> void:
	if not DevFeatures.avatars:
		return
	_avatar_tab = AvatarTabScene.instantiate() as AvatarTab
	_avatar_tab.name = AvatarTab.TAB_TITLE
	tab_container.add_child(_avatar_tab)
	tab_container.move_child(_avatar_tab, 0)
	_avatar_tab.build_requested.connect(_on_avatar_build_requested)
	_avatar_tab.avatar_chosen.connect(library_avatar_chosen.emit)
	_avatar_tab.avatar_drag_started.connect(library_avatar_drag_started.emit)


## The "Avatar" tab.
func get_avatar_tab() -> AvatarTab:
	return _avatar_tab


func _on_avatar_build_requested() -> void:
	avatar_build_requested.emit()


func _on_tab_changed(_tab_index: int) -> void:
	_refresh_current_tab()
	TabUtils.animate_tab_change(tab_container, self)


func _refresh_current_tab() -> void:
	var current_tab = tab_container.get_current_tab_control()
	if current_tab and current_tab is AssetPackTab:
		current_tab.refresh()


func _on_asset_selected(pack_id: String, asset_id: String, variant_id: String) -> void:
	print("AssetBrowser: relaying asset_selected %s/%s/%s" % [pack_id, asset_id, variant_id])
	asset_selected.emit(pack_id, asset_id, variant_id)


func _on_asset_drag_started(
	pack_id: String, asset_id: String, variant_id: String, icon: Texture2D
) -> void:
	asset_drag_started.emit(pack_id, asset_id, variant_id, icon)


## Focus the search field in the current tab
func focus_current_search() -> void:
	var current_tab = tab_container.get_current_tab_control()
	if current_tab and current_tab is AssetPackTab:
		current_tab.focus_search()
		return
	# A tab with no search (Avatar): the sheet's first stop is still its content, the picked tab,
	# never the header's "Add a pack" (UI mix card 2 round 4, ruling 9: Enter there started an
	# import).
	var bar := tab_container.get_tab_bar()
	if bar and bar.is_visible_in_tree():
		bar.focus_mode = Control.FOCUS_ALL
		bar.grab_focus()


## Get the number of loaded packs
func get_pack_count() -> int:
	return _tabs.size()
