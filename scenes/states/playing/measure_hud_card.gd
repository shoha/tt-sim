class_name MeasureHudCard
extends PanelContainer

## Compact theme-compliant floating card shown while MeasureTool is active.
## Hosts shape selection (Line, Sphere, Cylinder, Cone, Cube, Ray), contextual shape
## parameters (Cone angle, Ray width, Cube anchor), Persistent/Pinned Spell Zones
## (label, tint, Pin Zone, per-zone remove & Clear All), and GM-only one-click
## Batch Damage / Heal with optional Half-on-Save.
##
## Built solely from themed primitives with zero color literals or theme overrides,
## strictly <= 336 px wide (well under the 480 px drawer-width cap) and ShadowGutter clean.

signal mode_selected(mode: int)
signal cone_angle_selected(angle_deg: float)
signal ray_width_selected(width_m: float)
signal cube_anchor_toggled(anchored_edge: bool)
signal pin_zone_requested(label: String, tint: String)
signal unpin_zone_requested(zone_id: String)
signal clear_pinned_requested
signal include_hidden_toggled(include_hidden: bool)
signal batch_health_requested(amount: int, is_heal: bool, half_on_save: bool, include_hidden: bool)

const CARD_W: float = 336.0
const ZONE_LIST_MAX_H: float = 128.0

var shape_buttons: Array[Button] = []
var angle_row: HBoxContainer
var angle_option: OptionButton
var width_row: HBoxContainer
var width_option: OptionButton
var anchor_check: CheckBox

var zone_label_edit: LineEdit
var tint_option: OptionButton
var pin_button: Button
var clear_zones_button: Button
var zones_section: VBoxContainer
var zones_scroll: ScrollContainer
var zones_list: VBoxContainer
var zones_count_label: Label

var batch_section: VBoxContainer
var target_count_label: Label
var amount_spin: SpinBox
var half_save_check: CheckBox
var include_hidden_check: CheckBox
var damage_button: Button
var heal_button: Button

var _updating: bool = false
var _grid_cell_size: float = LevelData.DEFAULT_GRID_CELL_SIZE
var _display_unit: String = LevelData.DEFAULT_DISPLAY_UNIT
var _display_unit_per_cell: float = LevelData.DEFAULT_DISPLAY_UNIT_PER_CELL


func _init() -> void:
	name = "MeasureHudCard"
	theme = ThemeColors.glass_theme()
	theme_type_variation = &"PlayCard"
	custom_minimum_size = Vector2(CARD_W, 0.0)
	visible = false


func _ready() -> void:
	var body := MarginContainer.new()
	body.name = "MeasureCardBody"
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.theme_type_variation = &"DrawerMarginRoomy"
	add_child(body)

	var root := VBoxContainer.new()
	root.name = "MeasureCardContent"
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme_type_variation = &"BoxContainerSpaced"
	body.add_child(root)

	var header := MenuHeader.new()
	header.name = "MeasureCardHeader"
	header.setup("Measure & AoE", "Tab cycles shapes, P pins an ongoing zone.")
	root.add_child(header)

	_build_shape_grid(root)
	_build_shape_params(root)
	_build_pin_controls(root)
	_build_batch_controls(root)


func _build_shape_grid(parent: VBoxContainer) -> void:
	var grid := GridContainer.new()
	grid.name = "ShapeGrid"
	grid.columns = 3
	grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(grid)

	var labels := ["Line", "Sphere", "Cylinder", "Cone", "Cube", "Ray"]
	shape_buttons.clear()
	for i in labels.size():
		var btn := Button.new()
		btn.name = "Shape_%s" % labels[i]
		btn.text = labels[i]
		btn.toggle_mode = true
		btn.theme_type_variation = &"Secondary"
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var mode_idx := i
		btn.pressed.connect(
			func() -> void:
				if not _updating:
					mode_selected.emit(mode_idx)
		)
		grid.add_child(btn)
		shape_buttons.append(btn)


func _build_shape_params(parent: VBoxContainer) -> void:
	angle_row = HBoxContainer.new()
	angle_row.name = "ConeAngleRow"
	angle_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	angle_row.theme_type_variation = &"BoxContainerSnug"
	angle_row.visible = false
	parent.add_child(angle_row)

	var ang_lbl := Label.new()
	ang_lbl.text = "Cone angle"
	ang_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	angle_row.add_child(ang_lbl)

	angle_option = OptionButton.new()
	angle_option.name = "ConeAngleOption"
	for ang: float in AoeTemplate.CONE_ANGLE_PRESETS:
		var suffix := " (5e)" if is_equal_approx(ang, AoeTemplate.DEFAULT_CONE_ANGLE_DEG) else ""
		angle_option.add_item("%d°%s" % [roundi(ang), suffix])
	angle_option.select(1)
	angle_option.item_selected.connect(_on_angle_selected)
	angle_row.add_child(angle_option)

	width_row = HBoxContainer.new()
	width_row.name = "RayWidthRow"
	width_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	width_row.theme_type_variation = &"BoxContainerSnug"
	width_row.visible = false
	parent.add_child(width_row)

	var w_lbl := Label.new()
	w_lbl.text = "Ray width"
	w_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	width_row.add_child(w_lbl)

	width_option = OptionButton.new()
	width_option.name = "RayWidthOption"
	_populate_width_options()
	width_option.item_selected.connect(_on_width_selected)
	width_row.add_child(width_option)

	anchor_check = CheckBox.new()
	anchor_check.name = "CubeAnchorCheck"
	anchor_check.text = "Anchor cube at caster edge"
	anchor_check.button_pressed = true
	anchor_check.visible = false
	anchor_check.toggled.connect(
		func(on: bool) -> void:
			if not _updating:
				cube_anchor_toggled.emit(on)
	)
	parent.add_child(anchor_check)


func _build_pin_controls(parent: VBoxContainer) -> void:
	var pin_row := HBoxContainer.new()
	pin_row.name = "PinZoneRow"
	pin_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pin_row.theme_type_variation = &"BoxContainerSnug"
	parent.add_child(pin_row)

	zone_label_edit = LineEdit.new()
	zone_label_edit.name = "ZoneLabelEdit"
	zone_label_edit.placeholder_text = "Spell zone label..."
	zone_label_edit.max_length = AoeTemplate.MAX_LABEL_LEN
	zone_label_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pin_row.add_child(zone_label_edit)

	tint_option = OptionButton.new()
	tint_option.name = "ZoneTintOption"
	for tint_id: String in AoeTemplate.ALLOWED_TINTS:
		tint_option.add_item(String(AoeTemplate.TINT_LABELS.get(tint_id, tint_id)))
	pin_row.add_child(tint_option)

	var pin_actions := HBoxContainer.new()
	pin_actions.name = "PinZoneActions"
	pin_actions.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pin_actions.theme_type_variation = &"BoxContainerSnug"
	parent.add_child(pin_actions)

	pin_button = Button.new()
	pin_button.name = "PinZoneButton"
	pin_button.text = "Pin Zone (P)"
	pin_button.icon = IconButton.load_icon("map-pin")
	pin_button.theme_type_variation = &"Secondary"
	pin_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pin_button.pressed.connect(_on_pin_pressed)
	pin_actions.add_child(pin_button)

	clear_zones_button = Button.new()
	clear_zones_button.name = "ClearZonesButton"
	clear_zones_button.text = "Clear All"
	clear_zones_button.icon = IconButton.load_icon("eraser")
	clear_zones_button.theme_type_variation = &"Secondary"
	clear_zones_button.disabled = true
	clear_zones_button.pressed.connect(clear_pinned_requested.emit)
	pin_actions.add_child(clear_zones_button)

	zones_section = VBoxContainer.new()
	zones_section.name = "PinnedZonesSection"
	zones_section.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zones_section.theme_type_variation = &"BoxContainerSnug"
	zones_section.visible = false
	parent.add_child(zones_section)

	zones_count_label = Label.new()
	zones_count_label.name = "PinnedZonesCaption"
	zones_count_label.theme_type_variation = &"Caption"
	zones_section.add_child(zones_count_label)

	zones_scroll = ScrollContainer.new()
	zones_scroll.name = "PinnedZonesScroll"
	zones_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	zones_scroll.custom_minimum_size = Vector2(0.0, ZONE_LIST_MAX_H)
	zones_section.add_child(zones_scroll)

	zones_list = VBoxContainer.new()
	zones_list.name = "PinnedZonesList"
	zones_list.mouse_filter = Control.MOUSE_FILTER_IGNORE
	zones_list.theme_type_variation = &"BoxContainerSnug"
	zones_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var gutter := ShadowGutter.wrap(zones_scroll, ShadowGutter.Kind.BUTTON)
	gutter.add_child(zones_list)


func _build_batch_controls(parent: VBoxContainer) -> void:
	batch_section = VBoxContainer.new()
	batch_section.name = "GmBatchSection"
	batch_section.mouse_filter = Control.MOUSE_FILTER_IGNORE
	batch_section.theme_type_variation = &"BoxContainerSnug"
	batch_section.visible = false
	parent.add_child(batch_section)

	var sep := HSeparator.new()
	batch_section.add_child(sep)

	target_count_label = Label.new()
	target_count_label.name = "BatchTargetCount"
	target_count_label.theme_type_variation = &"Caption"
	target_count_label.text = "0 tokens in area"
	batch_section.add_child(target_count_label)

	var amount_row := HBoxContainer.new()
	amount_row.name = "BatchAmountRow"
	amount_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	amount_row.theme_type_variation = &"BoxContainerSnug"
	batch_section.add_child(amount_row)

	var amt_lbl := Label.new()
	amt_lbl.text = "HP delta"
	amt_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	amount_row.add_child(amt_lbl)

	amount_spin = SpinBox.new()
	amount_spin.name = "BatchAmountSpin"
	amount_spin.min_value = 1
	amount_spin.max_value = 999
	amount_spin.step = 1
	amount_spin.value = 10
	amount_row.add_child(amount_spin)

	half_save_check = CheckBox.new()
	half_save_check.name = "HalfOnSaveCheck"
	half_save_check.text = "Half on save (round down)"
	batch_section.add_child(half_save_check)

	include_hidden_check = CheckBox.new()
	include_hidden_check.name = "IncludeHiddenCheck"
	include_hidden_check.text = "Include GM-hidden tokens"
	include_hidden_check.button_pressed = false
	include_hidden_check.toggled.connect(
		func(on: bool) -> void:
			if not _updating:
				include_hidden_toggled.emit(on)
	)
	batch_section.add_child(include_hidden_check)

	var btn_row := HBoxContainer.new()
	btn_row.name = "BatchActionRow"
	btn_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn_row.theme_type_variation = &"BoxContainerSnug"
	batch_section.add_child(btn_row)

	damage_button = Button.new()
	damage_button.name = "BatchDamageButton"
	damage_button.text = "Damage"
	damage_button.icon = IconButton.load_icon("flame")
	damage_button.theme_type_variation = &"Primary"
	damage_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	damage_button.pressed.connect(_on_batch_pressed.bind(false))
	btn_row.add_child(damage_button)

	heal_button = Button.new()
	heal_button.name = "BatchHealButton"
	heal_button.text = "Heal"
	heal_button.icon = IconButton.load_icon("sparkles")
	heal_button.theme_type_variation = &"Secondary"
	heal_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heal_button.pressed.connect(_on_batch_pressed.bind(true))
	btn_row.add_child(heal_button)


## Updates scale formatting for width preset items.
func configure_scale(
	grid_cell_size: float, display_unit: String, display_unit_per_cell: float
) -> void:
	_grid_cell_size = grid_cell_size
	_display_unit = display_unit
	_display_unit_per_cell = display_unit_per_cell
	if width_option != null:
		var sel := width_option.selected
		_populate_width_options()
		if sel >= 0 and sel < width_option.item_count:
			width_option.select(sel)


## Returns true when the GM has opted to include GM-hidden tokens in batch damage/heal.
func is_include_hidden() -> bool:
	return include_hidden_check != null and include_hidden_check.button_pressed


## Refreshes every control to match `MeasureTool` state without re-emitting signals.
func sync_state(
	mode: int,
	cone_angle_deg: float,
	ray_width_m: float,
	cube_anchored_edge: bool,
	has_volume: bool,
	affected_count: int,
	is_gm_view: bool,
	pinned_zones: Array[Dictionary],
	local_peer_id: int = 1
) -> void:
	_updating = true
	for i in shape_buttons.size():
		shape_buttons[i].set_pressed_no_signal(i == mode)
	if angle_row != null:
		angle_row.visible = mode == 3
		if angle_option != null:
			angle_option.select(_closest_idx(AoeTemplate.CONE_ANGLE_PRESETS, cone_angle_deg))
	if width_row != null:
		width_row.visible = mode == 5
		if width_option != null:
			width_option.select(_closest_idx(AoeTemplate.RAY_WIDTH_PRESETS_M, ray_width_m))
	if anchor_check != null:
		anchor_check.visible = mode == 4
		anchor_check.set_pressed_no_signal(cube_anchored_edge)
	if pin_button != null:
		pin_button.disabled = (
			not has_volume or pinned_zones.size() >= AoeTemplate.MAX_PINNED_ZONES
		)
	if clear_zones_button != null:
		clear_zones_button.visible = is_gm_view
		clear_zones_button.disabled = pinned_zones.is_empty()
	_rebuild_zones_list(pinned_zones, is_gm_view, local_peer_id)
	if batch_section != null:
		batch_section.visible = is_gm_view and mode != 0
		if target_count_label != null:
			var word := "token" if affected_count == 1 else "tokens"
			target_count_label.text = "%d %s in area" % [affected_count, word]
		if damage_button != null:
			damage_button.disabled = not has_volume or affected_count <= 0
		if heal_button != null:
			heal_button.disabled = not has_volume or affected_count <= 0
	_updating = false


func _populate_width_options() -> void:
	width_option.clear()
	for w_m: float in AoeTemplate.RAY_WIDTH_PRESETS_M:
		width_option.add_item(
			ScaleUtils.format_distance(w_m, _grid_cell_size, _display_unit_per_cell, _display_unit)
		)
	width_option.select(0)


func _rebuild_zones_list(
	pinned_zones: Array[Dictionary], is_gm_view: bool, local_peer_id: int
) -> void:
	if zones_section == null or zones_list == null:
		return
	zones_section.visible = not pinned_zones.is_empty()
	zones_count_label.text = (
		"Pinned zones (%d/%d)" % [pinned_zones.size(), AoeTemplate.MAX_PINNED_ZONES]
	)
	for child in zones_list.get_children():
		zones_list.remove_child(child)
		child.queue_free()
	for zone in pinned_zones:
		var row := HBoxContainer.new()
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.theme_type_variation = &"BoxContainerSnug"
		var lbl := Label.new()
		var zlabel := String(zone.get("label", "")).strip_edges()
		var spec: Dictionary = zone.get("spec", {})
		var shape_name := String(AoeTemplate.SHAPE_NAMES.get(int(spec.get("shape", 0)), "Zone"))
		lbl.text = zlabel if zlabel != "" else shape_name
		lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(lbl)
		var can_remove := is_gm_view or int(zone.get("owner_peer", -1)) == local_peer_id
		if can_remove:
			var del := Button.new()
			del.text = "Remove"
			del.theme_type_variation = &"Secondary"
			var zid := String(zone.get("id", ""))
			del.pressed.connect(func() -> void: unpin_zone_requested.emit(zid))
			row.add_child(del)
		zones_list.add_child(row)


func _on_angle_selected(idx: int) -> void:
	if not _updating and idx >= 0 and idx < AoeTemplate.CONE_ANGLE_PRESETS.size():
		cone_angle_selected.emit(AoeTemplate.CONE_ANGLE_PRESETS[idx])


func _on_width_selected(idx: int) -> void:
	if not _updating and idx >= 0 and idx < AoeTemplate.RAY_WIDTH_PRESETS_M.size():
		ray_width_selected.emit(AoeTemplate.RAY_WIDTH_PRESETS_M[idx])


func _on_pin_pressed() -> void:
	var lbl := zone_label_edit.text.strip_edges() if zone_label_edit != null else ""
	var tint_idx := tint_option.selected if tint_option != null else 0
	var tint := (
		AoeTemplate.ALLOWED_TINTS[tint_idx]
		if tint_idx >= 0 and tint_idx < AoeTemplate.ALLOWED_TINTS.size()
		else AoeTemplate.DEFAULT_TINT
	)
	pin_zone_requested.emit(lbl, tint)
	if zone_label_edit != null:
		zone_label_edit.clear()


func _on_batch_pressed(is_heal: bool) -> void:
	var amt := int(amount_spin.value) if amount_spin != null else 0
	var half := half_save_check.button_pressed if half_save_check != null else false
	var inc_hidden := include_hidden_check.button_pressed if include_hidden_check != null else false
	batch_health_requested.emit(amt, is_heal, half, inc_hidden)


static func _closest_idx(presets: Array[float], target: float) -> int:
	var best := 0
	var best_d := INF
	for i in presets.size():
		var d := absf(presets[i] - target)
		if d < best_d:
			best_d = d
			best = i
	return best
