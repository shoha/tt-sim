class_name AssetBrowserContainer
extends AnimatedVisibilityContainer

## Container for the asset browser overlay.
## Handles showing/hiding the browser and connecting to asset selection. The play HUD's
## Tokens pebble opens and closes it through set_open; the pebble reads its picked state
## from this container's visibility, so the container holds no reference to a button.

signal asset_drag_started(pack_id: String, asset_id: String, variant_id: String, icon: Texture2D)

const AddPackDialogScene := preload("res://scenes/ui/add_pack_dialog.tscn")

@onready var asset_browser: AssetBrowser = $PanelContainer/VBox/AssetBrowser
@onready var add_pack_button: Button = %AddPackButton


# This overrides _on_ready(), not _ready(): overriding _ready() would skip the base class's
# initial hide (modulate.a = 0 + hide()), so every open's fade tween would start from full
# opacity and only the scale-in would be visible.
func _on_ready() -> void:
	# Slide in from the right instead of a pure scale-up
	scale_in_from = Vector2(0.96, 0.96)
	scale_out_to = Vector2(0.98, 0.98)
	fade_in_duration = Constants.ANIM_FADE_IN_DURATION
	fade_out_duration = Constants.ANIM_FADE_OUT_DURATION
	trans_in_type = UiMotion.ARRIVE_TRANS

	asset_browser.asset_selected.connect(_on_asset_selected)
	asset_browser.avatar_build_requested.connect(_on_avatar_build_requested)
	asset_browser.library_avatar_chosen.connect(func(_entry: Dictionary) -> void: animate_out())
	asset_browser.asset_drag_started.connect(_on_asset_drag_started)
	if add_pack_button:
		# A real icon beside "Add a pack", never a "+" glyph in the label (UI_TASTE).
		add_pack_button.icon = IconButton.load_icon("plus")
		add_pack_button.pressed.connect(_on_add_pack_pressed)
	AssetManager.pack_download_completed.connect(_on_pack_download_completed)


func _exit_tree() -> void:
	if AssetManager.pack_download_completed.is_connected(_on_pack_download_completed):
		AssetManager.pack_download_completed.disconnect(_on_pack_download_completed)


func _on_pack_download_completed(pack_id: String) -> void:
	asset_browser._add_or_refresh_tab(pack_id)


func _on_asset_selected(_pack_id: String, _asset_id: String, _variant_id: String) -> void:
	# Close the overlay after an asset is selected
	animate_out()


func _on_avatar_build_requested() -> void:
	# The builder opens over the board; the browser closes as it does for an asset
	animate_out()


func _on_asset_drag_started(
	pack_id: String, asset_id: String, variant_id: String, icon: Texture2D
) -> void:
	asset_drag_started.emit(pack_id, asset_id, variant_id, icon)
	# Browser stays open during drag-place so the player can see the viewport
	# behind it and drag again without reopening it.


## Opens (focusing the search) or closes the browser with its animation.
func set_open(open: bool) -> void:
	toggle_animated(open)
	if open:
		asset_browser.focus_current_search()


# Register with UIManager when opening
func _on_before_animate_in() -> void:
	UIManager.register_overlay(self)


# Unregister when closing. Filters persist across close/open (cleared only
# when the player clears them explicitly), including across a drag-place.
func _on_before_animate_out() -> void:
	UIManager.unregister_overlay(self)


# =============================================================================
# ADD PACK DIALOG
# =============================================================================


func _on_add_pack_pressed() -> void:
	var dialog = AddPackDialogScene.instantiate()
	get_tree().root.add_child(dialog)
