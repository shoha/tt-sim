class_name AuthoringTokens
extends RefCounted

## The level's tokens in authoring mode, so what the author sees on the map is what players
## get on it, figures included. Placements spawn the way a play-time load spawns them
## (LevelPlayLoader: models preloaded, BoardTokenFactory.create_from_placement_async, grounded
## via TokenGrounding) into the same DragController, so occlusion fade, drag landing on tiers,
## decks and stones, the float rule and grid snap all come from GameMap as in play. Drag is on
## while no brush is active (GameMap._update_dragging_enabled).
##
## Encounter staging: authors can add new tokens from AssetManager's packs, select, drag, turn,
## resize, duplicate (Ctrl+D), toggle is_visible_to_players (hidden ambush!), edit name and HP,
## and remove (Delete / RMB while no brush is active) directly inside Authoring. Every mutation
## records an undoable AuthoringHistory entry (keyed by placement_id so undo/redo survives
## remove + restore sequences cleanly) and keeps LevelData.token_placements in sync for save.
##
## Re-grounding is not an edit of its own: it follows the ground, so after an edit settles
## (regrounded after a physics frame, once the collision has the new ground) a token stands
## on the new ground, and undoing the edit sets it back down on the old.

## Emitted when the author adds, moves, edits, hides, duplicates or removes a token (or undoes).
signal edited
## Emitted whenever the staged token set or any token's metadata (name, HP, visibility) changes.
signal tokens_changed
## Emitted when the selected staged token changes ("" when none is selected).
signal selection_changed(placement_id: String)

const NAME_MERGE_MS := 1200
const HP_MERGE_MS := 800

## placement_id -> BoardToken.
var tokens: Dictionary = {}
## Currently selected token placement_id, or "" when none.
var selected_id: String = ""
## Optional test seam: func(placement: TokenPlacement) -> BoardToken.
var token_factory: Callable = Callable()

var _game_map: GameMap = null
var _history: AuthoringHistory = null
var _level: LevelData = null
## placement_id -> [position, rotation, scale] where it last rested, for the next move entry.
var _rest: Dictionary = {}
var _id_serial: int = 0
var _highlighted_token: BoardToken = null
## placement_ids explicitly removed during this session, so write_placements() prunes them even
## when passed a separate LevelData copy while preserving any placement that failed to spawn.
var _removed_ids: Dictionary = {}


func _init(game_map: GameMap, history: AuthoringHistory) -> void:
	_game_map = game_map
	_history = history


## Binds the active LevelData whose token_placements stay synchronized with staging edits.
func bind_level(level: LevelData) -> void:
	_level = level


## Spawns `level`'s placements, after loading the models they use (as play does, so no
## placeholder stands in with another size). Waits a physics frame so each is set down on
## the map's collision. `is_superseded` () -> bool drops the spawn when a newer open began.
func spawn_async(level: LevelData, is_superseded: Callable) -> void:
	clear()
	_level = level
	if level == null or level.token_placements.is_empty():
		tokens_changed.emit()
		return
	var assets: Array[Dictionary] = []
	for placement in level.token_placements:
		if not placement.is_avatar():
			(
				assets
				. append(
					{
						"pack_id": placement.pack_id,
						"asset_id": placement.asset_id,
						"variant_id": placement.variant_id,
					}
				)
			)
	if not assets.is_empty():
		await AssetManager.preload_models(
			assets, func(_done: int, _total: int) -> void: pass, false
		)
	if is_superseded.call() or not is_instance_valid(_game_map):
		return
	await _game_map.get_tree().physics_frame
	if is_superseded.call() or not is_instance_valid(_game_map):
		return
	var cast_top := TokenGrounding.cast_top(_game_map)
	for placement in level.token_placements:
		var token := _build_token(placement)
		if token == null:
			continue
		_game_map.drag_and_drop_node.add_child(token)
		TokenGrounding.reground(token, cast_top)
		adopt(placement.placement_id, token)
	tokens_changed.emit()


## Takes `token` (in the tree, where it rests) as the one standing for `placement_id`: the
## author may drag it, right-click to remove it (when no brush is active), and its moves become
## history entries.
func adopt(placement_id: String, token: BoardToken) -> void:
	token.set_interactive(true)
	token.set_meta("placement_id", placement_id)
	token.transform_changed.connect(_on_transform_changed.bind(placement_id))
	var ctrl := token.get_controller_component()
	if ctrl != null and ctrl.has_signal("context_menu_requested"):
		ctrl.context_menu_requested.connect(_on_token_right_clicked.bind(placement_id))
	tokens[placement_id] = token
	_rest[placement_id] = _pose(token)


## Selects `placement_id` ("" clears selection) and highlights it on the board.
func select(placement_id: String) -> void:
	var target := placement_id if placement_id != "" and tokens.has(placement_id) else ""
	if target == selected_id and (target == "" or is_instance_valid(_highlighted_token)):
		return
	_clear_selection_highlight()
	selected_id = target
	if selected_id != "":
		var token: BoardToken = tokens.get(selected_id)
		if is_instance_valid(token):
			token.add_highlight()
			_highlighted_token = token
	selection_changed.emit(selected_id)


## Placement IDs in stable level order (followed by any adopted token outside level).
func ordered_ids() -> Array[String]:
	var out: Array[String] = []
	if _level != null:
		for placement in _level.token_placements:
			if tokens.has(placement.placement_id):
				out.append(placement.placement_id)
	for pid: String in tokens:
		if not out.has(pid):
			out.append(pid)
	return out


## Adds a new pack token onto the map (at `world_pos`, or near the camera focus when INF),
## records an undoable history entry, selects it, and returns its placement_id ("" on failure).
func add_token(
	pack_id: String,
	asset_id: String,
	variant_id: String = "default",
	world_pos: Vector3 = Vector3.INF,
	token_name: String = "",
	max_hp: int = 100,
	visible_to_players: bool = true
) -> String:
	var placement := TokenPlacement.new()
	placement.placement_id = _unique_placement_id()
	placement.pack_id = pack_id
	placement.asset_id = asset_id
	placement.variant_id = variant_id
	placement.position = _resolve_spawn_position(world_pos)
	var clean_name := token_name.strip_edges()
	placement.token_name = (
		clean_name if clean_name != "" else AssetManager.get_asset_display_name(pack_id, asset_id)
	)
	placement.max_health = maxi(1, max_hp)
	placement.current_health = placement.max_health
	placement.is_visible_to_players = visible_to_players
	placement.is_alive = true
	return add_token_from_placement(placement, "Add token")


## Spawns `placement` onto the map, appends it to the active level, selects it, and records
## an undoable history entry. Returns its placement_id, or "" when spawning failed.
func add_token_from_placement(placement: TokenPlacement, label: String = "Add token") -> String:
	if placement == null or not is_instance_valid(_game_map):
		return ""
	if placement.placement_id == "" or tokens.has(placement.placement_id):
		placement.placement_id = _unique_placement_id()
	var token := _spawn_and_register(placement)
	if token == null:
		return ""
	var pid := placement.placement_id
	var snap := _snapshot_of(pid)
	if _history != null:
		(
			_history
			. record(
				{
					"label": label,
					"undo": _undo_add.bind(pid),
					"redo": _redo_restore.bind(snap),
					"bytes": JSON.stringify(snap).length(),
				}
			)
		)
	select(pid)
	tokens_changed.emit()
	edited.emit()
	return pid


## Duplicates staged token `placement_id` beside the original (Ctrl+D), preserving stats,
## visibility and asset identity. Returns the copy's placement_id, or "" when missing.
func duplicate_token(placement_id: String) -> String:
	if not tokens.has(placement_id):
		return ""
	var snap := _snapshot_of(placement_id)
	if snap.is_empty():
		return ""
	var copy := TokenPlacement.from_dict(snap)
	copy.placement_id = _unique_placement_id()
	copy.token_name = _next_copy_name(copy.token_name)
	var step := _level.grid_cell_size if _level != null else LevelData.DEFAULT_GRID_CELL_SIZE
	copy.position = _find_free_spot(copy.position + Vector3(step, 0.0, 0.0), step)
	return add_token_from_placement(copy, "Duplicate token")


## Removes staged token `placement_id` (Delete / RMB) with full undo/redo support.
func remove_token(placement_id: String) -> bool:
	if not tokens.has(placement_id):
		return false
	var snap := _snapshot_of(placement_id)
	_despawn_and_unregister(placement_id)
	if _history != null:
		(
			_history
			. record(
				{
					"label": "Remove token",
					"undo": _redo_restore.bind(snap),
					"redo": _undo_add.bind(placement_id),
					"bytes": JSON.stringify(snap).length(),
				}
			)
		)
	tokens_changed.emit()
	edited.emit()
	return true


## Toggles or sets whether staged token `placement_id` is visible to players (false = hidden
## encounter ambush; GM sees it translucent). Recorded on AuthoringHistory.
func set_token_visible(placement_id: String, visible_to_players: bool) -> bool:
	var token: BoardToken = tokens.get(placement_id)
	if not is_instance_valid(token):
		return false
	var before := token.is_visible_to_players
	if before == visible_to_players:
		return false
	_apply_visibility(placement_id, visible_to_players)
	if _history != null:
		(
			_history
			. record(
				{
					"label": "Show token" if visible_to_players else "Hide token",
					"undo": _restore_visibility.bind(placement_id, before),
					"redo": _restore_visibility.bind(placement_id, visible_to_players),
				}
			)
		)
	tokens_changed.emit()
	edited.emit()
	return true


## Renames staged token `placement_id` with coalesced undo/redo so typing produces one step.
func set_token_name(placement_id: String, new_name: String, now_ms: int = -1) -> bool:
	var token: BoardToken = tokens.get(placement_id)
	if not is_instance_valid(token):
		return false
	var clean := new_name.strip_edges()
	if clean == "":
		clean = "Token"
	var before := token.token_name
	if before == clean:
		return false
	_apply_name(placement_id, clean)
	if _history != null:
		(
			_history
			. record_coalesced(
				{
					"label": "Rename token",
					"undo": _restore_name.bind(placement_id, before),
					"redo": _restore_name.bind(placement_id, clean),
					"bytes": before.length() + clean.length(),
					"merge_before": before,
					"merge_after": clean,
				},
				"token_name:" + placement_id,
				NAME_MERGE_MS,
				now_ms
			)
		)
	tokens_changed.emit()
	edited.emit()
	return true


## Updates current and max HP of staged token `placement_id` with coalesced undo/redo.
func set_token_health(placement_id: String, current_hp: int, max_hp: int, now_ms: int = -1) -> bool:
	var token: BoardToken = tokens.get(placement_id)
	if not is_instance_valid(token):
		return false
	var clamped_max := maxi(1, max_hp)
	var clamped_cur := clampi(current_hp, 0, clamped_max)
	var before := [token.current_health, token.max_health]
	var after := [clamped_cur, clamped_max]
	if before == after:
		return false
	_apply_health(placement_id, clamped_cur, clamped_max)
	if _history != null:
		(
			_history
			. record_coalesced(
				{
					"label": "Edit token HP",
					"undo": _restore_health.bind(placement_id, before[0], before[1]),
					"redo": _restore_health.bind(placement_id, after[0], after[1]),
					"merge_before": before,
					"merge_after": after,
				},
				"token_hp:" + placement_id,
				HP_MERGE_MS,
				now_ms
			)
		)
	tokens_changed.emit()
	edited.emit()
	return true


## Handles keyboard shortcuts for the selected staged token (Ctrl+D duplicate, Delete/Backspace
## remove) when no brush is active. Returns true when consumed.
func handle_shortcut(event: InputEvent, brush_active: bool) -> bool:
	if brush_active or selected_id == "" or not event is InputEventKey:
		return false
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return false
	if key.ctrl_pressed and not key.alt_pressed and key.keycode == KEY_D:
		return duplicate_token(selected_id) != ""
	if key.keycode == KEY_DELETE or key.keycode == KEY_BACKSPACE:
		return remove_token(selected_id)
	return false


## Toggles `card` open/closed (deactivating any active brush when opening) and binds staging.
func toggle_card(card: AuthoringTokensCard, brush: BrushTool) -> void:
	if card == null:
		return
	if not card.visible and brush != null and brush.is_active():
		brush.deactivate()
	card.bind_tokens(self)
	card.toggle()


## Places a catalog asset onto the map (deactivating any active brush) and toasts confirmation.
func place_catalog_asset(
	pack_id: String, asset_id: String, variant_id: String, brush: BrushTool
) -> String:
	if brush != null and brush.is_active():
		brush.deactivate()
	var pid := add_token(pack_id, asset_id, variant_id)
	if pid != "":
		var label := AssetManager.get_asset_display_name(pack_id, asset_id)
		UIManager.show_toast("Placed %s" % label, UIManager.TOAST_INFO, 2.0)
	return pid


## Sets every token down on the ground as it is now (TokenGrounding). Returns how many moved.
func reground_all() -> int:
	if tokens.is_empty() or not is_instance_valid(_game_map):
		return 0
	var cast_top := TokenGrounding.cast_top(_game_map)
	var moved := 0
	for pid: String in tokens:
		var token: BoardToken = tokens[pid]
		if is_instance_valid(token) and TokenGrounding.reground(token, cast_top):
			_rest[pid] = _pose(token)
			moved += 1
	return moved


## reground_all() once the physics space has the ground an edit just left (one physics
## frame on).
func reground_after_physics() -> void:
	if tokens.is_empty() or not is_instance_valid(_game_map):
		return
	await _game_map.get_tree().physics_frame
	reground_all()


## Copies each live token's transform and stats into its placement in `level`, pruning placements
## explicitly removed in this session and adding any staged token missing from `level` (preserving
## any pre-existing placement that failed to spawn).
func write_placements(level: LevelData) -> void:
	if level == null:
		return
	for i in range(level.token_placements.size() - 1, -1, -1):
		var pid := level.token_placements[i].placement_id
		if _removed_ids.has(pid) and not tokens.has(pid):
			level.token_placements.remove_at(i)
	for placement_id: String in tokens:
		var token: BoardToken = tokens[placement_id]
		if not is_instance_valid(token):
			continue
		var placement := level.get_token_placement(placement_id)
		if placement == null:
			placement = TokenPlacement.from_board_token(
				token, token.pack_id, token.asset_id, token.variant_id
			)
			placement.placement_id = placement_id
			level.add_token_placement(placement)
		else:
			placement.sync_from_board_token(token)


## Frees the tokens (a new open, or leaving).
func clear() -> void:
	_clear_selection_highlight()
	selected_id = ""
	for token in tokens.values():
		if is_instance_valid(token):
			token.queue_free()
	tokens.clear()
	_rest.clear()
	_removed_ids.clear()


func _build_token(placement: TokenPlacement) -> BoardToken:
	if token_factory.is_valid():
		var built := token_factory.call(placement) as BoardToken
		if built != null:
			built.network_id = placement.placement_id
			built.pack_id = placement.pack_id
			built.asset_id = placement.asset_id
			built.variant_id = placement.variant_id
			built.set_meta("placement_id", placement.placement_id)
			placement.apply_to_token(built)
		return built
	return BoardTokenFactory.create_from_placement_async(placement).token as BoardToken


func _spawn_and_register(placement: TokenPlacement) -> BoardToken:
	var token := _build_token(placement)
	if token == null:
		return null
	_game_map.drag_and_drop_node.add_child(token)
	var cast_top := TokenGrounding.cast_top(_game_map)
	TokenGrounding.reground(token, cast_top)
	if _level != null:
		if _level.get_token_placement(placement.placement_id) == null:
			placement.sync_from_board_token(token)
			_level.add_token_placement(placement)
		else:
			_level.get_token_placement(placement.placement_id).sync_from_board_token(token)
	_removed_ids.erase(placement.placement_id)
	adopt(placement.placement_id, token)
	return token


func _despawn_and_unregister(placement_id: String) -> void:
	var token: BoardToken = tokens.get(placement_id)
	if placement_id == selected_id:
		_clear_selection_highlight()
		selected_id = ""
		selection_changed.emit("")
	tokens.erase(placement_id)
	_rest.erase(placement_id)
	_removed_ids[placement_id] = true
	if _level != null:
		_level.remove_token_placement(placement_id)
	if is_instance_valid(token):
		var parent := token.get_parent()
		if parent != null:
			parent.remove_child(token)
		token.queue_free()


func _undo_add(placement_id: String) -> void:
	_despawn_and_unregister(placement_id)
	tokens_changed.emit()
	edited.emit()


func _redo_restore(snap: Dictionary) -> void:
	if snap.is_empty() or not is_instance_valid(_game_map):
		return
	var placement := TokenPlacement.from_dict(snap)
	if tokens.has(placement.placement_id):
		_despawn_and_unregister(placement.placement_id)
	var token := _spawn_and_register(placement)
	if token != null:
		token.set_transform_immediate(
			placement.position, Vector3(0.0, placement.rotation_y, 0.0), placement.scale
		)
		_rest[placement.placement_id] = _pose(token)
		select(placement.placement_id)
	tokens_changed.emit()
	edited.emit()


func _apply_visibility(placement_id: String, visible_to_players: bool) -> void:
	var token: BoardToken = tokens.get(placement_id)
	if is_instance_valid(token):
		token.set_visible_to_players(visible_to_players)
	if _level != null:
		var placement := _level.get_token_placement(placement_id)
		if placement != null:
			placement.is_visible_to_players = visible_to_players


func _restore_visibility(placement_id: String, visible_to_players: bool) -> void:
	_apply_visibility(placement_id, visible_to_players)
	tokens_changed.emit()
	edited.emit()


func _apply_name(placement_id: String, new_name: String) -> void:
	var token: BoardToken = tokens.get(placement_id)
	if is_instance_valid(token):
		token.token_name = new_name
		token.name = new_name
	if _level != null:
		var placement := _level.get_token_placement(placement_id)
		if placement != null:
			placement.token_name = new_name


func _restore_name(placement_id: String, target_name: String) -> void:
	_apply_name(placement_id, target_name)
	tokens_changed.emit()
	edited.emit()


func _apply_health(placement_id: String, current_hp: int, max_hp: int) -> void:
	var token: BoardToken = tokens.get(placement_id)
	if is_instance_valid(token):
		var old_hp := token.current_health
		token.max_health = maxi(1, max_hp)
		token.current_health = clampi(current_hp, 0, token.max_health)
		token.is_alive = token.current_health > 0
		token.health_changed.emit(token.current_health, token.max_health, old_hp)
	if _level != null:
		var placement := _level.get_token_placement(placement_id)
		if placement != null:
			placement.max_health = maxi(1, max_hp)
			placement.current_health = clampi(current_hp, 0, placement.max_health)
			placement.is_alive = placement.current_health > 0


func _restore_health(placement_id: String, current_hp: int, max_hp: int) -> void:
	_apply_health(placement_id, current_hp, max_hp)
	tokens_changed.emit()
	edited.emit()


func _snapshot_of(placement_id: String) -> Dictionary:
	var token: BoardToken = tokens.get(placement_id)
	if not is_instance_valid(token):
		return {}
	var placement := _level.get_token_placement(placement_id) if _level != null else null
	if placement == null:
		placement = TokenPlacement.from_board_token(
			token, token.pack_id, token.asset_id, token.variant_id
		)
		placement.placement_id = placement_id
	else:
		placement.sync_from_board_token(token)
	return placement.to_dict()


func _on_token_right_clicked(_token: BoardToken, _pos: Vector2, placement_id: String) -> void:
	if _is_brush_active():
		return
	var token: BoardToken = tokens.get(placement_id)
	var label := token.token_name if is_instance_valid(token) else "token"
	if remove_token(placement_id):
		UIManager.show_toast("Removed %s" % label, UIManager.TOAST_INFO, 2.0)


func _is_brush_active() -> bool:
	if not is_instance_valid(_game_map):
		return false
	var brush := _game_map.get_brush_tool()
	return brush != null and brush.is_active()


## A drop, turn or resize finished: one history entry from where the token last rested.
func _on_transform_changed(placement_id: String) -> void:
	var token: BoardToken = tokens.get(placement_id)
	if not is_instance_valid(token):
		return
	select(placement_id)
	var before: Array = _rest.get(placement_id, [])
	var after := _pose(token)
	_rest[placement_id] = after
	if _level != null:
		var placement := _level.get_token_placement(placement_id)
		if placement != null:
			placement.sync_from_board_token(token)
	if before.is_empty() or _same_pose(before, after):
		return  # A canceled drag, or a click that moved nothing.
	if _history != null:
		(
			_history
			. record(
				{
					"label": "Move token",
					"undo": _apply_pose.bind(placement_id, before),
					"redo": _apply_pose.bind(placement_id, after),
				}
			)
		)
	edited.emit()


func _apply_pose(placement_id: String, pose: Array) -> void:
	var token: BoardToken = tokens.get(placement_id)
	if not is_instance_valid(token):
		return
	token.set_transform_immediate(pose[0], pose[1], pose[2])
	_rest[placement_id] = pose
	if _level != null:
		var placement := _level.get_token_placement(placement_id)
		if placement != null:
			placement.sync_from_board_token(token)
	if token.get_dragging_object() != null:
		token.get_dragging_object().water.update_floating()
	edited.emit()


func _clear_selection_highlight() -> void:
	if is_instance_valid(_highlighted_token):
		_highlighted_token.remove_highlight()
	_highlighted_token = null


func _unique_placement_id() -> String:
	_id_serial += 1
	var base := "tok_%d_%d" % [Time.get_ticks_usec(), _id_serial]
	while tokens.has(base) or (_level != null and _level.get_token_placement(base) != null):
		_id_serial += 1
		base = "tok_%d_%d" % [Time.get_ticks_usec(), _id_serial]
	return base


func _resolve_spawn_position(world_pos: Vector3) -> Vector3:
	if world_pos != Vector3.INF:
		return world_pos
	var anchor := Vector3.ZERO
	if is_instance_valid(_game_map) and is_instance_valid(_game_map.cameraholder_node):
		var cam_pos := _game_map.cameraholder_node.global_position
		anchor = Vector3(cam_pos.x, 0.0, cam_pos.z)
	var step := _level.grid_cell_size if _level != null else LevelData.DEFAULT_GRID_CELL_SIZE
	return _find_free_spot(anchor, step)


func _find_free_spot(origin: Vector3, step: float) -> Vector3:
	var min_sep := maxf(step * 0.45, 0.5)
	for ring in range(0, 6):
		var count := 1 if ring == 0 else ring * 6
		for i in count:
			var angle := TAU * float(i) / float(count)
			var offset := (
				Vector3.ZERO
				if ring == 0
				else Vector3(cos(angle) * step * float(ring), 0.0, sin(angle) * step * float(ring))
			)
			var candidate := origin + offset
			if not _is_occupied(candidate, min_sep):
				return candidate
	return origin


func _is_occupied(point: Vector3, min_sep: float) -> bool:
	for token: BoardToken in tokens.values():
		if not is_instance_valid(token) or token.rigid_body == null:
			continue
		var pos := token.rigid_body.global_position
		if Vector2(pos.x - point.x, pos.z - point.z).length() < min_sep:
			return true
	return false


static func _next_copy_name(source_name: String) -> String:
	var trimmed := source_name.strip_edges()
	if trimmed == "":
		return "Token 2"
	var parts := trimmed.split(" ", false)
	if parts.size() >= 2 and parts[parts.size() - 1].is_valid_int():
		var next_num := parts[parts.size() - 1].to_int() + 1
		var stem := " ".join(parts.slice(0, parts.size() - 1))
		return "%s %d" % [stem, next_num]
	return "%s 2" % trimmed


static func _same_pose(a: Array, b: Array) -> bool:
	for i in a.size():
		if not (a[i] as Vector3).is_equal_approx(b[i]):
			return false
	return true


static func _pose(token: BoardToken) -> Array:
	return [
		token.rigid_body.global_position,
		token.rigid_body.global_rotation,
		token.get_logical_scale()
	]
