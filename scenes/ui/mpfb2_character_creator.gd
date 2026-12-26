extends AnimatedCanvasLayerPanel

## Paper-themed 7-tab MPFB2 Character Creator modal.
##
## Exposes ONLY the 7 concise macro body-type sliders from CharacterCreatorRecipe.SLIDER_DEFS,
## preserves the locked invisible miniature defaults under the hood, builds its 7 tabs lazily
## via PaneStack.add_pane_builder(), previews the live Mpfb2TokenView on a warm painted diorama
## turntable with Summer / Dusk / Tavern Board Mood lighting + rear-3/4 back-pack orbit, and
## plugs lazily by path into AvatarRoster, in-game AvatarTab, and right-click Edit avatar
## without growing test_boot_graph.gd past its startup limit.

signal create_confirmed(recipe: Dictionary, token_name: String)
signal edit_confirmed(
	token: BoardToken,
	original: Dictionary,
	recipe: Dictionary,
	original_name: String,
	token_name: String
)
signal canceled
signal library_saved(entry: Dictionary)

const SCENE_PATH := "res://scenes/ui/mpfb2_character_creator.tscn"
const PREVIEW_PATH := "res://scenes/ui/mpfb2_character_creator_preview.gd"
const PANES_PATH := "res://scenes/ui/mpfb2_character_creator_panes.gd"
const GEAR_PANES_PATH := "res://scenes/ui/mpfb2_character_creator_gear_panes.gd"
const MOODS_PATH := "res://utils/mpfb2_preview_moods.gd"
const ASSET_CACHE_PATH := "res://addons/character_creator/mpfb2_asset_cache.gd"
const LIBRARY_META := &"avatar_library_id"

const PLACE_LABEL := "Place on the table"
const APPLY_LABEL := "Apply changes"
const SAVE_LABEL := "Save character"
const DEFAULT_NAME := "Hero"

## Seven unique-icon tabs matching the creator's vertical IconRail + lazy PaneStack.
const TABS := [
	[&"archetypes", "sparkles", "Archetypes"],
	[&"body", "adjustments", "Body"],
	[&"hair_face", "mood-smile", "Hair & Face"],
	[&"wardrobe", "shirt", "Clothing"],
	[&"gear", "sword", "Gear"],
	[&"colors", "palette", "Colors"],
	[&"stance", "walk", "Stance"],
]

## Skinned headgear IDs (routed to garments.head; all other headgear IDs route to props.head).
const SKINNED_HEADGEAR_IDS: PackedStringArray = ["hat_wizard", "circlet_royal", "hood_ranger"]
## Skinned face-accessory garment IDs (routed to garments.accessory; others to props).
const SKINNED_FACE_ACCESSORY_IDS: PackedStringArray = ["visor_scifi"]

## Wardrobe slots that gently ease the stage camera to a face/head Portrait view.
const PORTRAIT_WARDROBE_SLOTS := ["hair", "facial_hair", "head", "accessory"]
## Prop slots that gently ease the stage camera to Portrait view.
const PORTRAIT_PROP_SLOTS := ["head", "head_feature", "face_accessory", "ear_accessory"]
## Body sliders that gently ease the stage camera to Portrait vs Full-Body.
const PORTRAIT_SLIDERS := ["demeanor"]

## Panel sizing within 1280x720 and 1920x1080 virtual canvases (UI_TASTE S5: wide sheet 1280).
const PANEL_SHARE := Vector2(0.90, 0.88)
const PANEL_MIN := Vector2(880.0, 560.0)
const PANEL_MAX := Vector2(1280.0, 880.0)
const WINDOW_MARGIN := 24.0
const PREVIEW_ASPECT := 0.50
const PREVIEW_MIN := Vector2(300.0, 340.0)
const PREVIEW_MAX_WIDTH_SHARE := 0.37
const NAME_INPUT_MIN_W := 220.0
const NAME_MAX_LENGTH := 32

static var _open_creator_count := 0

## Normalized working recipe (format 2, engine "mpfb2").
var recipe: Dictionary = {}
## Placed BoardToken being edited (null for new or library mode).
var token: BoardToken = null
var token_name := ""
## True when opened from Title / Room AvatarRoster (always saves to AvatarLibrary).
var library_mode := false
## Library entry being edited or linked to the placed token.
var library_entry: Dictionary = {}
## Entry written by the last confirm() when saved to AvatarLibrary.
var saved_entry: Dictionary = {}

var name_input: LineEdit
var confirm_button: Button
var preview_well: Panel
var preview: Control
var rail: IconRail
var stack: PaneStack
var camera_pills: SegmentPills
var mood_pills: SegmentPills

var archetype_buttons: Dictionary = {}
var archetype_genre_pills: SegmentPills
var slider_rows: Dictionary = {}
var wardrobe_rows: Dictionary = {}
var prop_rows: Dictionary = {}
var headgear_tiles: TileRow
var face_style_pills: SegmentPills
var hair_filter_pills: SegmentPills
var face_accessory_tiles: TileRow
var face_mark_tiles: TileRow
var clothing_filter_pills: SegmentPills
var gear_filter_pills: SegmentPills
var offhand_badge: Label
var offhand_item_ids: Array = []
var color_swatch_rows: Dictionary = {}
var color_pickers: Dictionary = {}
var stance_tiles: TileRow
var base_tiles: TileRow
var seated_stance_note: Label
var surprise_button: Button
var reset_body_button: Button

var _original: Dictionary = {}
var _original_name := ""
var _rng := RandomNumberGenerator.new()
var _pending_sliders: Dictionary = {}
var _name_edited := false
var _closing := false
var _counted_open := false
var _save_choice: AvatarSaveChoice = null
var _moods: Variant = null
var _panes_mod: Variant = null
var _gear_panes_mod: Variant = null

@onready var panel: PanelContainer = %PanelContainer
@onready var content: VBoxContainer = %Content
@onready var header_slot: VBoxContainer = %HeaderSlot
@onready var preview_slot: VBoxContainer = %PreviewSlot
@onready var rail_slot: VBoxContainer = %RailSlot
@onready var pane_slot: Control = %PaneSlot
@onready var footer: HBoxContainer = %Footer
@onready var cancel_button: Button = %CancelButton


## Opens the creator for a new in-game character ("Place on the table").
static func open_for_new(parent: Node, start: Dictionary = {}, start_name: String = "") -> Node:
	var creator := _instantiate()
	creator.recipe = start.duplicate(true)
	creator.token_name = start_name
	parent.add_child(creator)
	return creator


## Opens the creator on an existing placed MPFB2 BoardToken ("Apply changes").
static func open_for_token(parent: Node, target: BoardToken) -> Node:
	var creator := _instantiate()
	creator.token = target
	creator.recipe = target.avatar_recipe.duplicate(true)
	creator.token_name = target.token_name
	creator.library_entry = AvatarLibrary.get_entry(String(target.get_meta(LIBRARY_META, "")))
	parent.add_child(creator)
	return creator


## Opens the creator from Title / Room AvatarRoster ("Save character").
static func open_for_library(parent: Node, entry: Dictionary = {}) -> Node:
	var creator := _instantiate()
	creator.library_mode = true
	creator.library_entry = entry.duplicate(true)
	if entry.get("recipe") is Dictionary:
		creator.recipe = (entry.get("recipe") as Dictionary).duplicate(true)
	creator.token_name = String(entry.get("name", ""))
	parent.add_child(creator)
	return creator


static func _instantiate() -> Node:
	var scene := load(SCENE_PATH) as PackedScene
	return scene.instantiate()


## Target sheet size inside `window`, respecting PANEL_MIN, PANEL_MAX, and WINDOW_MARGIN.
static func panel_size(window: Vector2) -> Vector2:
	var wanted := (window * PANEL_SHARE).clamp(PANEL_MIN, PANEL_MAX)
	return wanted.min(window - Vector2.ONE * WINDOW_MARGIN * 2.0).max(Vector2.ZERO)


## Turntable preview stage minimum size inside a panel of `panel_px`.
static func preview_size(panel_px: Vector2) -> Vector2:
	var width := minf(panel_px.y * PREVIEW_ASPECT, panel_px.x * PREVIEW_MAX_WIDTH_SHARE)
	return Vector2(maxf(width, PREVIEW_MIN.x), PREVIEW_MIN.y)


func _on_panel_ready() -> void:
	_open_creator_count += 1
	_counted_open = true
	_rng.randomize()
	_moods = load(MOODS_PATH)

	if recipe.is_empty() or not CharacterCreatorRecipe.is_mpfb2_recipe(recipe):
		recipe = CharacterCreatorRecipe.default_recipe()
	else:
		recipe = CharacterCreatorRecipe.normalized(recipe)

	var editing := token != null or (library_mode and not library_entry.is_empty())
	if token_name.is_empty():
		var arch := CharacterCreatorRecipe.archetype_def(String(recipe.archetype))
		token_name = String(arch.get("label", DEFAULT_NAME))
	_original = recipe.duplicate(true)
	_original_name = token_name
	_name_edited = editing

	_build_header(editing)
	_build_preview_column()
	_build_tabs()
	_build_footer()

	UIManager.register_overlay($ColorRect as Control)
	preview.set_recipe(recipe)
	_sync_controls()

	get_viewport().size_changed.connect(_fit_to_window)
	_fit_to_window()


func _stagger_targets() -> Array[Control]:
	return UiMotion.visible_children(content)


## ESC handler wired through UIManager's overlay stack.
func request_close() -> void:
	cancel()


func _process(_delta: float) -> void:
	if token != null and not is_instance_valid(token) and not _closing:
		token = null
		cancel()
		return
	flush_pending_sliders()


## Applies any queued slider drag updates immediately (called per-frame and by tests).
func flush_pending_sliders() -> void:
	if _pending_sliders.is_empty():
		return
	var next := recipe.duplicate(true)
	var sliders: Dictionary = (next.get("sliders", {}) as Dictionary).duplicate(true)
	for sid in _pending_sliders.keys():
		sliders[sid] = float(_pending_sliders[sid])
	_pending_sliders.clear()
	next["sliders"] = sliders
	if next.sliders != recipe.sliders:
		_apply(next)


# --- Public editor actions ---------------------------------------------------------------------


## Switches the active right-hand tab (&"archetypes", &"body", &"hair_face", &"wardrobe",
## &"gear", &"colors", &"stance").
func select_tab(tab_id: StringName) -> void:
	if rail != null and rail.has_item(tab_id):
		rail.select(tab_id)


## Applies one of the 19 tabletop archetype templates.
func pick_archetype(archetype_id: String) -> void:
	var next := CharacterCreatorRecipe.from_archetype(archetype_id)
	if not _name_edited:
		var arch := CharacterCreatorRecipe.archetype_def(String(next.archetype))
		token_name = String(arch.get("label", DEFAULT_NAME))
		if name_input != null:
			name_input.text = token_name
	_apply(next)
	set_portrait(false)


## Queues a macro body-type slider update (applied once per frame) and gently eases camera.
func set_slider(slider_id: String, value: float) -> void:
	if CharacterCreatorRecipe.slider_def(slider_id).is_empty():
		return
	_pending_sliders[slider_id] = value
	set_portrait(PORTRAIT_SLIDERS.has(slider_id))


## Resets all 7 body-type sliders to their balanced defaults (keeping wardrobe & colors).
func reset_body() -> void:
	_pending_sliders.clear()
	var next := recipe.duplicate(true)
	var sliders: Dictionary = {}
	for def in CharacterCreatorRecipe.SLIDER_DEFS:
		sliders[String(def.id)] = float(def.default)
	next["sliders"] = sliders
	AudioManager.play(&"tick")
	_apply(next)


## Equips `garment_id` in wardrobe `slot_id` (empty string removes the optional slot).
func pick_garment(slot_id: String, garment_id: String) -> void:
	var next := recipe.duplicate(true)
	var garments: Dictionary = (next.get("garments", {}) as Dictionary).duplicate(true)
	var props: Dictionary = (next.get("props", {}) as Dictionary).duplicate(true)
	if garment_id.is_empty():
		garments.erase(slot_id)
	else:
		garments[slot_id] = garment_id
	if slot_id == "head":
		props.erase("head")
	elif slot_id == "accessory" and not garment_id.is_empty():
		props.erase("face_accessory")
	next["garments"] = garments
	next["props"] = props
	_apply(next)
	set_portrait(PORTRAIT_WARDROBE_SLOTS.has(slot_id))


## Equips rigid 1-bone `prop_id` in prop `slot_id` (empty clears).
## Back items smoothly orbit the stage turntable to a rear-3/4 preview.
func pick_prop(slot_id: String, prop_id: String) -> void:
	var next := recipe.duplicate(true)
	var props: Dictionary = (next.get("props", {}) as Dictionary).duplicate(true)
	var garments: Dictionary = (next.get("garments", {}) as Dictionary).duplicate(true)
	if prop_id.is_empty():
		props.erase(slot_id)
	else:
		props[slot_id] = prop_id
	if slot_id == "head":
		garments.erase("head")
	elif slot_id == "face_accessory" and not prop_id.is_empty():
		garments.erase("accessory")
	elif slot_id == "weapon_main" and not prop_id.is_empty():
		props.erase("aid_crutch_r")
		if CharacterCreatorRecipe.is_two_handed_prop(prop_id):
			props.erase("aid_crutch_l")
			props.erase("weapon_offhand")
	elif slot_id == "weapon_offhand" and not prop_id.is_empty():
		props.erase("aid_crutch_l")
	elif slot_id == "aid_crutch_r" and not prop_id.is_empty():
		props.erase("weapon_main")
	elif slot_id == "aid_crutch_l" and not prop_id.is_empty():
		props.erase("weapon_offhand")
		var mw := String(props.get("weapon_main", ""))
		if not mw.is_empty() and CharacterCreatorRecipe.is_two_handed_prop(mw):
			props.erase("weapon_main")
	next["props"] = props
	next["garments"] = garments
	_apply(next)
	if slot_id == "back_item":
		set_rear_view(not prop_id.is_empty())
	elif PORTRAIT_PROP_SLOTS.has(slot_id):
		set_portrait(true)
	else:
		set_portrait(false)


## Unified headgear picker routing skinned headgear (from GarmentCatalog) to `garments.head`
## and rigid props to `props.head` (mutually exclusive so characters never wear two hats at once).
func pick_headgear(item_id: String) -> void:
	if item_id.is_empty():
		var next := recipe.duplicate(true)
		var garments: Dictionary = (next.get("garments", {}) as Dictionary).duplicate(true)
		var props: Dictionary = (next.get("props", {}) as Dictionary).duplicate(true)
		garments.erase("head")
		props.erase("head")
		next["garments"] = garments
		next["props"] = props
		_apply(next)
		set_portrait(true)
		return
	if SKINNED_HEADGEAR_IDS.has(item_id) or CharacterCreatorRecipe.is_skinned_garment(item_id):
		pick_garment("head", item_id)
	else:
		pick_prop("head", item_id)


## Unified face-accessory picker routing skinned accessories to `garments.accessory` and rigid
## face props to `props.face_accessory` (leaving `ear_accessory` free to combine simultaneously).
func pick_face_accessory(item_id: String) -> void:
	if item_id.is_empty():
		var next := recipe.duplicate(true)
		var garments: Dictionary = (next.get("garments", {}) as Dictionary).duplicate(true)
		var props: Dictionary = (next.get("props", {}) as Dictionary).duplicate(true)
		garments.erase("accessory")
		props.erase("face_accessory")
		next["garments"] = garments
		next["props"] = props
		_apply(next)
		set_portrait(true)
		return
	if (
		SKINNED_FACE_ACCESSORY_IDS.has(item_id)
		or CharacterCreatorRecipe.is_skinned_garment(item_id)
	):
		pick_garment("accessory", item_id)
	else:
		pick_prop("face_accessory", item_id)


## Selects the H4 2D painted face style ("minimal_mini", "graphic_cel", or "sculpted_iconic").
func pick_face_style(style_id: String) -> void:
	var next := recipe.duplicate(true)
	next["face_style"] = CharacterCreatorRecipe.normalize_face_style(style_id)
	_apply(next)
	set_portrait(true)


## Selects or clears the zero-geometry UV2 face mark (`scar_eye`, `vitiligo_face`, etc.)
## and initializes `colors.face_mark` to the mark's curated default tint.
func pick_face_mark(mark_id: String) -> void:
	var next := recipe.duplicate(true)
	next["face_mark"] = mark_id
	var mdef := CharacterCreatorRecipe.face_mark_def(mark_id)
	var def_col := String(mdef.get("default_color", "")).strip_edges()
	if not def_col.is_empty():
		var colors: Dictionary = (next.get("colors", {}) as Dictionary).duplicate(true)
		colors["face_mark"] = def_col
		next["colors"] = colors
	_apply(next)
	set_portrait(true)


## Updates a semantic color slot (`skin`, `eyes`, `hair`, `primary`, `secondary`, `accent`,
## `metal`, `leather`, `wood`, `face_mark`) with a hex string.
func pick_color(color_slot: String, hex_color: String) -> void:
	var next := recipe.duplicate(true)
	var colors: Dictionary = (next.get("colors", {}) as Dictionary).duplicate(true)
	colors[color_slot] = hex_color
	next["colors"] = colors
	_apply(next)


## Selects the tabletop stance / idle animation.
func pick_stance(stance_id: String) -> void:
	var next := recipe.duplicate(true)
	next["stance"] = stance_id
	_apply(next)
	set_portrait(false)


## Selects the sculpted miniature round base plinth style ("none", "stone", "wood", "brass").
func pick_base_style(base_style_id: String) -> void:
	var next := recipe.duplicate(true)
	next["base_style"] = base_style_id
	_apply(next)
	set_portrait(false)


## Switches the stage's Board Mood lighting preview (&"summer", &"dusk", &"tavern").
func set_mood(mood_id: StringName) -> void:
	if preview != null:
		preview.set_mood(mood_id)
	if mood_pills != null:
		mood_pills.select(mood_id)


## Switches between Full-Body (`false`) and Portrait (`true`) camera framing.
func set_portrait(on: bool) -> void:
	if preview != null:
		preview.set_portrait(on)
	if camera_pills != null:
		camera_pills.select(&"portrait" if on else &"full")


## Smoothly orbits the stage preview to a rear-3/4 angle to inspect Back & Packs gear.
func set_rear_view(on: bool) -> void:
	if preview != null:
		preview.set_rear_view(on)
	if camera_pills != null:
		camera_pills.select(&"full")


## Rolls a harmonious random tabletop miniature while keeping locked defaults immutable.
func surprise() -> void:
	_pending_sliders.clear()
	var next: Dictionary = _moods.surprise_recipe(_rng)
	if not _name_edited:
		token_name = String(_moods.pick_name(_rng))
		if name_input != null:
			name_input.text = token_name
	AudioManager.play(&"tick")
	_apply(next)
	set_portrait(false)


## Returns the in-game library save checkbox (null in library_mode).
func save_choice() -> AvatarSaveChoice:
	return _save_choice


## Commits the character: saves to AvatarLibrary when requested and emits confirm signal.
func confirm() -> void:
	if _closing:
		return
	flush_pending_sliders()
	_closing = true
	var final_name := name_input.text.strip_edges() if name_input != null else ""
	if final_name.is_empty():
		final_name = _original_name if not _original_name.is_empty() else DEFAULT_NAME
	var final_recipe := CharacterCreatorRecipe.normalized(recipe)
	_save_to_library(final_name, final_recipe)
	if token != null and is_instance_valid(token):
		edit_confirmed.emit(token, _original, final_recipe, _original_name, final_name)
	else:
		create_confirmed.emit(final_recipe, final_name)
	AudioManager.play(&"confirm")
	animate_out()


## Cancels editing and restores the placed token's original recipe if changed.
func cancel() -> void:
	if _closing:
		return
	_closing = true
	if token != null and is_instance_valid(token) and recipe != _original:
		AvatarTokenFactory.set_recipe(token, _original)
	canceled.emit()
	AudioManager.play(&"cancel")
	animate_out()


func _on_before_animate_out() -> void:
	UIManager.unregister_overlay($ColorRect as Control)
	_release_live_templates_if_last()


func _exit_tree() -> void:
	_release_live_templates_if_last()
	super._exit_tree()


func _release_live_templates_if_last() -> void:
	if not _counted_open:
		return
	_counted_open = false
	_open_creator_count = maxi(_open_creator_count - 1, 0)
	if _open_creator_count == 0 and ResourceLoader.has_cached(ASSET_CACHE_PATH):
		load(ASSET_CACHE_PATH).call("release_live_creator_templates")


# --- Internal construction ---------------------------------------------------------------------


func _build_header(editing: bool) -> void:
	var header := MenuHeader.new()
	header.name = "Header"
	header_slot.add_child(header)
	header.setup("Edit character" if editing else "Character creator", "", true)
	header.close_requested.connect(cancel)

	var row := header.title_label.get_parent() as HBoxContainer
	row.theme_type_variation = &"BoxContainerSnug"
	var name_label := Label.new()
	name_label.name = "NameLabel"
	name_label.text = "Name"
	name_label.theme_type_variation = &"Caption"
	name_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER

	name_input = LineEdit.new()
	name_input.name = "NameInput"
	name_input.custom_minimum_size = Vector2(NAME_INPUT_MIN_W, 0.0)
	name_input.placeholder_text = "Character name"
	name_input.max_length = NAME_MAX_LENGTH
	name_input.text = token_name
	name_input.text_changed.connect(_on_name_changed)
	name_input.text_submitted.connect(func(_text: String) -> void: confirm())

	row.add_child(name_label)
	row.add_child(name_input)
	if header.close_button != null:
		row.move_child(header.close_button, -1)


func _build_preview_column() -> void:
	var top_bar := HBoxContainer.new()
	top_bar.name = "StageTopBar"
	top_bar.theme_type_variation = &"BoxContainerSnug"
	top_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var orbit_hint := Label.new()
	orbit_hint.name = "OrbitHint"
	orbit_hint.text = "Drag to orbit"
	orbit_hint.theme_type_variation = &"Caption"
	orbit_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	orbit_hint.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	top_bar.add_child(orbit_hint)

	camera_pills = SegmentPills.new()
	camera_pills.name = "CameraPills"
	camera_pills.add_segment(&"full", "Full Body", "Show the whole miniature")
	camera_pills.add_segment(&"portrait", "Portrait", "Zoom in on face and hair")
	camera_pills.select(&"full")
	camera_pills.segment_selected.connect(
		func(id: StringName) -> void:
			AudioManager.play(&"tick")
			set_portrait(id == &"portrait")
	)
	top_bar.add_child(camera_pills)
	preview_slot.add_child(top_bar)

	preview_well = Panel.new()
	preview_well.name = "StagePreviewWell"
	preview_well.theme_type_variation = &"CardThumb"
	preview_well.clip_children = CanvasItem.CLIP_CHILDREN_AND_DRAW
	preview_well.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview_well.size_flags_vertical = Control.SIZE_EXPAND_FILL
	preview_well.mouse_filter = Control.MOUSE_FILTER_PASS
	preview_slot.add_child(preview_well)

	var preview_script: Variant = load(PREVIEW_PATH)
	preview = preview_script.new()
	preview.name = "StagePreview"
	preview.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	preview_well.add_child(preview)

	var mood_bar := HBoxContainer.new()
	mood_bar.name = "MoodBar"
	mood_bar.alignment = BoxContainer.ALIGNMENT_CENTER
	mood_bar.theme_type_variation = &"BoxContainerSnug"
	mood_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var mood_label := Label.new()
	mood_label.name = "MoodLabel"
	mood_label.text = "Mood"
	mood_label.theme_type_variation = &"Caption"
	mood_label.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	mood_bar.add_child(mood_label)

	mood_pills = SegmentPills.new()
	mood_pills.name = "MoodPills"
	for mood_id: StringName in _moods.MOOD_ORDER:
		var def: Dictionary = _moods.mood_def(mood_id)
		var pill := mood_pills.add_segment(mood_id, String(def.label), String(def.tooltip))
		pill.icon = IconButton.load_icon(String(def.icon))
	mood_pills.select(_moods.DEFAULT_MOOD)
	mood_pills.segment_selected.connect(
		func(id: StringName) -> void:
			AudioManager.play(&"tick")
			set_mood(id)
	)
	mood_bar.add_child(mood_pills)
	preview_slot.add_child(mood_bar)


func _build_tabs() -> void:
	rail = IconRail.new()
	rail.name = "Rail"
	rail.vertical = true
	rail.show_labels = true
	rail.indicator_at_end = true
	rail_slot.add_child(rail)

	stack = PaneStack.new()
	stack.name = "Panes"
	stack.slide_from_right = false
	stack.more_below_fade = true
	stack.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pane_slot.add_child(stack)

	for entry in TABS:
		rail.add_item(entry[0] as StringName, String(entry[1]), String(entry[2]))

	stack.add_pane_builder(&"archetypes", _build_archetypes_tab)
	stack.add_pane_builder(&"body", _build_body_tab)
	stack.add_pane_builder(&"hair_face", _build_hair_face_tab)
	stack.add_pane_builder(&"wardrobe", _build_wardrobe_tab)
	stack.add_pane_builder(&"gear", _build_gear_tab)
	stack.add_pane_builder(&"colors", _build_colors_tab)
	stack.add_pane_builder(&"stance", _build_stance_tab)
	stack.pane_built.connect(func(_id: StringName, _pane: Control) -> void: _sync_controls())

	rail.selection_changed.connect(_on_rail_selected)
	rail.select(&"archetypes")


func _panes() -> Variant:
	if _panes_mod == null:
		_panes_mod = load(PANES_PATH)
	return _panes_mod


func _gear_panes() -> Variant:
	if _gear_panes_mod == null:
		_gear_panes_mod = load(GEAR_PANES_PATH)
	return _gear_panes_mod


func _build_archetypes_tab() -> Control:
	var built: Dictionary = _panes().build_archetypes_pane(pick_archetype, surprise)
	archetype_buttons = built.buttons
	surprise_button = built.surprise_button
	archetype_genre_pills = built.genre_pills
	return built.pane as Control


func _build_body_tab() -> Control:
	var built: Dictionary = _panes().build_body_pane(set_slider, reset_body)
	slider_rows = built.rows
	reset_body_button = built.reset_button
	return built.pane as Control


func _build_hair_face_tab() -> Control:
	var built: Dictionary = _gear_panes().build_hair_face_pane(
		pick_face_style, pick_garment, pick_prop, pick_face_accessory, pick_face_mark
	)
	face_style_pills = built.face_style_pills
	hair_filter_pills = built.hair_filter_pills
	for sid in (built.garment_rows as Dictionary).keys():
		wardrobe_rows[sid] = built.garment_rows[sid]
	for sid in (built.prop_rows as Dictionary).keys():
		prop_rows[sid] = built.prop_rows[sid]
	face_accessory_tiles = built.face_accessory_tiles
	face_mark_tiles = built.face_mark_tiles
	return built.pane as Control


func _build_wardrobe_tab() -> Control:
	var built: Dictionary = _gear_panes().build_clothing_pane(pick_garment, pick_headgear)
	clothing_filter_pills = built.filter_pills
	for sid in (built.rows as Dictionary).keys():
		wardrobe_rows[sid] = built.rows[sid]
	headgear_tiles = built.headgear_tiles
	return built.pane as Control


func _build_gear_tab() -> Control:
	var built: Dictionary = _gear_panes().build_gear_pane(pick_prop, pick_garment)
	gear_filter_pills = built.filter_pills
	for sid in (built.prop_rows as Dictionary).keys():
		prop_rows[sid] = built.prop_rows[sid]
	for sid in (built.get("garment_rows", {}) as Dictionary).keys():
		wardrobe_rows[sid] = (built["garment_rows"] as Dictionary)[sid]
	offhand_badge = built.offhand_badge
	offhand_item_ids = built.offhand_item_ids
	return built.pane as Control


func _build_colors_tab() -> Control:
	var built: Dictionary = _panes().build_colors_pane(pick_color)
	color_swatch_rows = built.swatch_rows
	color_pickers = built.pickers
	return built.pane as Control


func _build_stance_tab() -> Control:
	var built: Dictionary = _panes().build_stance_pane(pick_stance, pick_base_style)
	stance_tiles = built.stance_tiles
	base_tiles = built.base_tiles
	seated_stance_note = built.get("seated_stance_note") as Label
	return built.pane as Control


func _build_footer() -> void:
	cancel_button.pressed.connect(cancel)
	if not library_mode:
		_save_choice = AvatarSaveChoice.new()
		_save_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_save_choice.setup(library_entry)
		footer.add_child(_save_choice)
		footer.move_child(_save_choice, 0)

	var cta_label := PLACE_LABEL
	var cta_icon := "chess"
	if library_mode:
		cta_label = SAVE_LABEL
		cta_icon = "device-floppy"
	elif token != null:
		cta_label = APPLY_LABEL
		cta_icon = "circle-check"

	confirm_button = UiActions.primary(cta_label, cta_icon, "", footer)
	confirm_button.name = "ConfirmButton"
	confirm_button.custom_minimum_size = Vector2(0.0, UiActions.SECONDARY_HEIGHT)
	confirm_button.pressed.connect(confirm)


# --- Recipe sync & sizing ----------------------------------------------------------------------


func _apply(next: Dictionary) -> void:
	recipe = CharacterCreatorRecipe.normalized(next)
	if preview != null:
		preview.set_recipe(recipe)
	if token != null and is_instance_valid(token):
		AvatarTokenFactory.set_recipe(token, recipe)
	_sync_controls()


func _sync_controls() -> void:
	var active_arch := String(recipe.get("archetype", ""))
	for aid in archetype_buttons.keys():
		(archetype_buttons[aid] as Button).set_pressed_no_signal(aid == active_arch)

	var sliders: Dictionary = recipe.get("sliders", {})
	for sid in slider_rows.keys():
		var row := slider_rows[sid] as PropertyRow
		var def := CharacterCreatorRecipe.slider_def(String(sid))
		row.set_value_no_signal(float(sliders.get(sid, def.get("default", 0.0))))

	var garments: Dictionary = recipe.get("garments", {})
	for slot_id in wardrobe_rows.keys():
		var gid := String(garments.get(slot_id, ""))
		(wardrobe_rows[slot_id] as TileRow).select(StringName(gid))

	var props: Dictionary = recipe.get("props", {})
	for slot_id in prop_rows.keys():
		var pid := String(props.get(slot_id, ""))
		(prop_rows[slot_id] as TileRow).select(StringName(pid))

	if headgear_tiles != null:
		var head_id := String(props.get("head", ""))
		if head_id.is_empty():
			head_id = String(garments.get("head", ""))
		headgear_tiles.select(StringName(head_id))

	if face_style_pills != null:
		face_style_pills.select(
			StringName(
				CharacterCreatorRecipe.normalize_face_style(
					String(recipe.get("face_style", CharacterCreatorRecipe.DEFAULT_FACE_STYLE))
				)
			)
		)

	if face_accessory_tiles != null:
		var face_acc := String(props.get("face_accessory", ""))
		if face_acc.is_empty():
			face_acc = String(garments.get("accessory", ""))
		face_accessory_tiles.select(StringName(face_acc))

	if face_mark_tiles != null:
		face_mark_tiles.select(StringName(String(recipe.get("face_mark", ""))))

	if prop_rows.has("weapon_offhand") and _gear_panes_mod != null:
		var main_w := String(props.get("weapon_main", ""))
		var locked := not main_w.is_empty() and CharacterCreatorRecipe.is_two_handed_prop(main_w)
		_gear_panes_mod.sync_offhand_lock(
			prop_rows["weapon_offhand"] as TileRow, offhand_badge, offhand_item_ids, locked
		)

	var colors: Dictionary = recipe.get("colors", {})
	for cid in color_swatch_rows.keys():
		var hex := String(colors.get(cid, "#ffffff")).strip_edges().to_lower()
		var tiles := color_swatch_rows[cid] as TileRow
		if tiles.has_tile(StringName(hex)):
			tiles.select(StringName(hex))
		else:
			tiles.clear_selection()
		if color_pickers.has(cid):
			var picker := color_pickers[cid] as ColorPickerButton
			picker.color = CharacterCreatorRecipe.parse_color(hex, Color.WHITE)

	if stance_tiles != null:
		stance_tiles.select(StringName(String(recipe.get("stance", ""))))
	if seated_stance_note != null:
		seated_stance_note.visible = CharacterCreatorRecipe.has_mobility_chair(recipe)
	if base_tiles != null:
		base_tiles.select(StringName(String(recipe.get("base_style", ""))))


func _save_to_library(final_name: String, final_recipe: Dictionary) -> void:
	var update_id := String(library_entry.get("id", ""))
	if not library_mode:
		if _save_choice == null or not _save_choice.wants_save():
			return
		update_id = _save_choice.update_id()
	saved_entry = AvatarLibrary.save(final_name, final_recipe, update_id)
	if saved_entry.is_empty():
		UIManager.show_error("Could not save the character to your avatars")
		return
	if token != null and is_instance_valid(token):
		token.set_meta(LIBRARY_META, String(saved_entry.id))
	library_saved.emit(saved_entry)


func _on_rail_selected(id: StringName) -> void:
	if stack != null:
		stack.show_pane(id)
	if id == &"hair_face":
		set_portrait(true)
	elif id in [&"archetypes", &"wardrobe", &"gear", &"stance"]:
		set_portrait(false)


func _on_name_changed(_text: String) -> void:
	_name_edited = true


func _fit_to_window() -> void:
	var window := get_viewport().get_visible_rect().size
	var panel_px := panel_size(window)
	panel.custom_minimum_size = panel_px
	if preview_well != null:
		preview_well.custom_minimum_size = preview_size(panel_px)
