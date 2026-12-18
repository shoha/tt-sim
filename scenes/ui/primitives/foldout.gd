class_name Foldout
extends VBoxContainer

## Animated collapsible section: a clickable header (chevron + caption title)
## above a body slot. The body's clip height tweens between 0 and its natural
## height. Children authored under a Foldout in a .tscn are moved into
## [member body] on ready, so scenes can declare foldout content directly.

signal expanded_changed(expanded: bool)

const CHEVRON_SIZE := 16.0
const ICON_SIZE := 28.0
## The gap between the header's chevron, picture and title.
const HEADER_GAP := 6
## How far a nested body stands in: the chevron and the header's gap, to the title's left edge.
const NEST_INDENT := CHEVRON_SIZE + HEADER_GAP

@export var title: String = "Advanced":
	set(value):
		title = value
		if _title_label:
			_title_label.text = value

## The title's label variation: Caption (the soft role), or FoldoutTitle (ink, the same size)
## for a foldout that heads a group of choices. Set before the foldout is ready.
@export var title_variation: StringName = &"Caption"

## Optional picture beside the title (a biome thumbnail heading a group of tiles).
@export var icon: Texture2D = null

@export var expanded: bool = false:
	set(value):
		if expanded == value:
			return
		expanded = value
		if is_node_ready():
			_animate_body()
			expanded_changed.emit(value)

## Set before the foldout is ready when its body holds buttons that sit at the body's edge: the
## clip (which cuts a button's shadow and focus ring) then reaches out by the glass ring's room on
## every side (ShadowOutset) while the body stays exactly where it was.
var button_room: bool = false

## Set before the foldout is ready when its body holds foldouts of its own: the body stands in by
## NEST_INDENT, so a child's chevron sits under this one's title and the two levels read apart.
var nested: bool = false

var body: VBoxContainer

var _header: HBoxContainer
var _chevron: TextureRect
var _title_label: Label
var _clip: Control
var _tween: Tween
var _target_height: float = 0.0
## The height the button room adds to the clip's own minimum (0 without button_room).
var _extra: float = 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 4)
	var authored: Array[Node] = []
	for child in get_children():
		authored.append(child)
	_build_header()
	_build_body()
	for child in authored:
		# remove_child() clears `owner` on the moved subtree, which would break
		# the host scene's %unique_name lookups for rows authored under the
		# Foldout in a .tscn. Record and restore.
		var owners := _collect_owners(child)
		remove_child(child)
		body.add_child(child)
		for node in owners:
			node.owner = owners[node]
	_apply_state_immediately()


func _notification(what: int) -> void:
	# The chevron is a white icon tinted by hand, so it follows a paper or glass parent here.
	if what == NOTIFICATION_THEME_CHANGED and _chevron:
		_chevron.self_modulate = ThemeColors.of(self, ThemeColors.TEXT_SOFT)


func toggle() -> void:
	expanded = not expanded
	AudioManager.play(&"tick")


func _build_header() -> void:
	_header = HBoxContainer.new()
	_header.name = "Header"
	_header.mouse_filter = Control.MOUSE_FILTER_STOP
	_header.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_header.add_theme_constant_override("separation", HEADER_GAP)
	_header.gui_input.connect(_on_header_gui_input)
	add_child(_header)

	# The chevron rotates inside a plain Control holder, never as a direct child
	# of the header: a Container resets its children's rotation and scale every
	# time it re-sorts them (confirmed by probe on 4.7), so hiding and showing
	# the pane a Foldout sits on snapped an expanded chevron back to "closed"
	# while the body stayed open.
	var chevron_holder := Control.new()
	chevron_holder.name = "ChevronHolder"
	chevron_holder.custom_minimum_size = Vector2(CHEVRON_SIZE, CHEVRON_SIZE)
	chevron_holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chevron_holder.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_header.add_child(chevron_holder)

	# expand_mode goes before size: under the default EXPAND_KEEP_SIZE the
	# texture's own size (the icon SVGs import at 72 px) is the minimum, so a
	# size set first is clamped up to 72 and stays there, hanging the chevron
	# over the title below the header.
	_chevron = TextureRect.new()
	_chevron.name = "Chevron"
	_chevron.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_chevron.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_chevron.texture = IconButton.load_icon("chevron-right")
	_chevron.size = Vector2(CHEVRON_SIZE, CHEVRON_SIZE)
	_chevron.pivot_offset = Vector2(CHEVRON_SIZE, CHEVRON_SIZE) / 2.0
	_chevron.self_modulate = ThemeColors.of(self, ThemeColors.TEXT_SOFT)
	_chevron.mouse_filter = Control.MOUSE_FILTER_IGNORE
	chevron_holder.add_child(_chevron)

	if icon:
		var picture := TextureRect.new()
		picture.name = "Icon"
		picture.texture = icon
		picture.custom_minimum_size = Vector2(ICON_SIZE, ICON_SIZE)
		picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
		picture.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		_header.add_child(picture)

	_title_label = Label.new()
	_title_label.name = "Title"
	_title_label.text = title
	_title_label.theme_type_variation = title_variation
	_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_header.add_child(_title_label)


func _build_body() -> void:
	_clip = Control.new()
	_clip.name = "Clip"
	_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_clip.clip_contents = true
	_clip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var room := Vector4.ZERO
	if button_room:
		room = ShadowGutter.margins(ShadowGutter.Kind.GLASS_RING)
		_extra = room.y + room.w
		var holder := ShadowOutset.new()
		holder.name = "ClipOutset"
		holder.room = room
		holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		holder.add_child(_clip)
		add_child(holder)
	else:
		add_child(_clip)

	body = VBoxContainer.new()
	body.name = "Body"
	body.mouse_filter = Control.MOUSE_FILTER_IGNORE
	body.theme_type_variation = &"BoxContainerSpaced"
	body.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	if button_room:
		# Held in from the clip's edge by its room, so the body is where it would be without it.
		body.offset_left = room.x
		body.offset_right = -room.z
		body.offset_top = room.y
		body.offset_bottom = room.y
	if nested:
		body.offset_left += NEST_INDENT
	body.resized.connect(_on_body_resized)
	_clip.add_child(body)


func _apply_state_immediately() -> void:
	body.visible = expanded
	_clip.custom_minimum_size.y = (
		_open_height(body.get_combined_minimum_size().y) if expanded else 0.0
	)
	_chevron.rotation = PI / 2.0 if expanded else 0.0


func _animate_body() -> void:
	if expanded:
		body.visible = true
	_retarget(_open_height(body.get_combined_minimum_size().y) if expanded else 0.0)


## The clip's height for a body of `body_height` (the body's own plus the button room).
func _open_height(body_height: float) -> float:
	return body_height + _extra


## Start (or restart) the height tween towards [param height]. A body that
## wraps after its first layout reports a taller size mid-tween; retargeting
## from the clip's current height keeps the motion continuous.
func _retarget(height: float) -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	_target_height = height
	var target_rotation := PI / 2.0 if expanded else 0.0
	_tween = create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	_tween.set_parallel(true)
	_tween.tween_property(_clip, "custom_minimum_size:y", height, Constants.ANIM_FOLDOUT)
	_tween.tween_property(_chevron, "rotation", target_rotation, Constants.ANIM_FOLDOUT)
	_tween.chain().tween_callback(_on_animation_finished)


func _on_animation_finished() -> void:
	body.visible = expanded
	if expanded:
		# The body is laid out by now; never leave the clip short of it.
		_clip.custom_minimum_size.y = _open_height(body.size.y)
		# After the layout that change asks for, so the scroll's range has grown.
		_bring_into_view.call_deferred()


## Opened inside a scroll whose view the body runs past, the heading glides to the top of the
## view, so the rows it opened show whole rather than the first of them cut by the foot's fade
## (the Sky card's Advanced at 720p would show only Background). A body that fits is left where
## it is; the scroll's own range stops a heading near the end short of the top.
func _bring_into_view() -> void:
	var scroll := _scroll_parent()
	if scroll == null or not expanded or not is_visible_in_tree():
		return
	var view := scroll.get_global_rect()
	var mine := get_global_rect()
	if mine.end.y <= view.end.y + 0.5:
		return
	var top := view.position.y + scroll.get_theme_stylebox(&"panel").get_margin(SIDE_TOP)
	var target := scroll.scroll_vertical + roundi(mine.position.y - top)
	if target <= scroll.scroll_vertical:
		return
	var glide := create_tween().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	glide.tween_property(scroll, "scroll_vertical", target, Constants.ANIM_FOLDOUT)


## The nearest ScrollContainer above the foldout, or null.
func _scroll_parent() -> ScrollContainer:
	var node := get_parent()
	while node != null and not (node is ScrollContainer):
		node = node.get_parent()
	return node as ScrollContainer


## Content that grows (a weather row appearing, a tile row wrapping on its
## first layout) must grow the clip with it: retarget a running expand tween,
## or snap when idle. Collapsed bodies are hidden and never resize.
func _on_body_resized() -> void:
	if not expanded:
		return
	if _tween and _tween.is_valid() and _tween.is_running():
		if not is_equal_approx(_open_height(body.size.y), _target_height):
			_retarget(_open_height(body.size.y))
		return
	_clip.custom_minimum_size.y = _open_height(body.size.y)


func _on_header_gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mouse_event := event as InputEventMouseButton
		if mouse_event.pressed and mouse_event.button_index == MOUSE_BUTTON_LEFT:
			toggle()
			accept_event()


static func _collect_owners(root: Node) -> Dictionary:
	var owners := {}
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node.owner:
			owners[node] = node.owner
		for child in node.get_children():
			stack.append(child)
	return owners
