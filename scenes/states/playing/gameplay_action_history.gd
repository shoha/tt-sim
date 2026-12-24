class_name GameplayActionHistory
extends Node

## Undo/redo stacks for gameplay actions (damage, visibility, removal, spawn).
## Host/GM only. Records actions before they happen and replays reversals on undo
## and forward changes on redo through the standard GameState API, and (when a
## token lookup is registered) through the live token's real mutators as well —
## see set_token_lookup().

signal removal_undo_requested(action: Dictionary)
signal spawn_redo_requested(action: Dictionary)

enum ActionType { PROPERTY_CHANGE, TOKEN_REMOVAL, TOKEN_SPAWN }

const MAX_HISTORY := 30

var _stack: Array[Dictionary] = []
var _redo_stack: Array[Dictionary] = []

## Optional lookup used to find the live token for a network_id so undo/redo
## can replay through the token's real mutators (heal(), take_damage(), etc.)
## instead of only writing to GameState. Set via set_token_lookup() by
## whoever owns the live tokens (LevelPlayController). Left unset in
## isolated unit tests, in which case undo falls back to GameState-only.
var _token_lookup: Callable = Callable()

## Optional Callable(token: BoardToken, new_name: String) -> void used to replay
## a "token_name" undo through TokenSpawner.rename_token (so it also updates the
## level placement and notifies property listeners), instead of just assigning
## token.token_name directly. Set via set_rename_callable() by whoever owns
## renaming (LevelPlayController). Left unset in isolated unit tests, in which
## case undo falls back to a direct assignment.
var _rename_callable: Callable = Callable()

## Optional Callable(token: BoardToken) -> bool used to undo a spawn by removing
## the token through the real removal path (TokenSpawner.remove_token), so the
## level placement, GameState and clients all learn about it. Set via
## set_remove_callable() by whoever owns the spawner (LevelPlayController). Left
## unset in isolated unit tests, in which case a spawn undo is a no-op.
var _remove_callable: Callable = Callable()

## Optional Callable(token: BoardToken, recipe: Dictionary) -> bool used to replay an
## "avatar_recipe" undo through LevelPlayController.set_avatar_recipe (which rebuilds
## the figure, updates the placement and syncs). Set via set_recipe_callable(). Left
## unset in isolated unit tests, in which case undo falls back to a direct assignment.
var _recipe_callable: Callable = Callable()


## Provide a lookup Callable(network_id: String) -> BoardToken (or any object
## that responds to the relevant mutators) used to find live tokens for
## undo/redo replay.
func set_token_lookup(lookup: Callable) -> void:
	_token_lookup = lookup


## Provide a Callable(token: BoardToken, new_name: String) -> void used to
## replay a "token_name" undo through the real rename path (TokenSpawner.rename_token).
func set_rename_callable(callable: Callable) -> void:
	_rename_callable = callable


## Provide a Callable(token: BoardToken) -> bool used to undo a spawn through the
## real removal path (TokenSpawner.remove_token).
func set_remove_callable(callable: Callable) -> void:
	_remove_callable = callable


## Provide a Callable(token: BoardToken, recipe: Dictionary) -> bool used to replay an
## "avatar_recipe" undo through the real path (LevelPlayController.set_avatar_recipe).
func set_recipe_callable(callable: Callable) -> void:
	_recipe_callable = callable


## Record a single property change. Call BEFORE applying the mutation.
func record_property_change(
	network_id: String, property: String, old_value: Variant, new_value: Variant
) -> void:
	_push(
		{
			"type": ActionType.PROPERTY_CHANGE,
			"network_id": network_id,
			"property": property,
			"old_value": old_value,
			"new_value": new_value,
			"description": _describe_property_change(property, old_value, new_value),
		}
	)


## Record multiple property changes as one compound action (undone together).
func record_compound_property_change(changes: Array[Dictionary]) -> void:
	var desc: String = (
		changes[0].get("description", "property change")
		if changes.size() > 0
		else "compound change"
	)
	_push(
		{
			"type": ActionType.PROPERTY_CHANGE,
			"compound": true,
			"changes": changes,
			"description": desc,
		}
	)


## Record one or more completed token drag moves as a single atomic undo entry.
## Skips zero-displacement drops; returns true if an undo entry was pushed.
func record_token_moves(moves: Array[Dictionary]) -> bool:
	var changes := TokenGroupDrag.build_undo_changes(moves)
	if changes.is_empty():
		return false
	if changes.size() == 1:
		var c := changes[0]
		_push(
			{
				"type": ActionType.PROPERTY_CHANGE,
				"network_id": String(c["network_id"]),
				"property": "position",
				"old_value": c["old_value"],
				"new_value": c["new_value"],
				"description": String(c["description"]),
			}
		)
	else:
		record_compound_property_change(changes)
	return true


## Record a token removal. Call BEFORE freeing the token.
## Captures the full TokenState plus asset IDs for re-creation. Returns the entry, which
## undo_action() takes back out of turn (the removal toast's Undo).
func record_token_removal(token: BoardToken, token_state: TokenState) -> Dictionary:
	var action := {
		"type": ActionType.TOKEN_REMOVAL,
		"network_id": token_state.network_id,
		"token_state_dict": token_state.to_dict(),
		"pack_id": token.pack_id,
		"asset_id": token.asset_id,
		"variant_id": token.variant_id,
		"description": "removed “%s”" % token_state.token_name,
	}
	_push(action)
	return action


## Record a token spawn (currently only duplicate). Call AFTER the spawn, since
## the new token's network_id only exists once it has been created. Undo removes
## the spawned token again via the remove callable.
func record_token_spawn(network_id: String, token_name: String) -> void:
	_push(
		{
			"type": ActionType.TOKEN_SPAWN,
			"network_id": network_id,
			"description": "duplicated “%s”" % token_name,
		}
	)


## Undo the most recent action. Returns a description string, or "" if empty.
func undo() -> String:
	if _stack.is_empty():
		return ""
	return _undo(_stack.pop_back())


## Redo the most recently undone action. Returns a description string, or "" if empty.
func redo() -> String:
	if _redo_stack.is_empty():
		return ""
	return _redo(_redo_stack.pop_back())


## Undo one recorded entry wherever it sits in the stack (a toast's Undo, when other
## actions may have followed it). Returns its description, or "" when it is no longer in
## the stack: already undone by Ctrl+Z, or dropped past MAX_HISTORY.
func undo_action(action: Dictionary) -> String:
	for i in range(_stack.size() - 1, -1, -1):
		if is_same(_stack[i], action):
			_stack.remove_at(i)
			return _undo(action)
	return ""


func _undo(action: Dictionary) -> String:
	match action.type:
		ActionType.PROPERTY_CHANGE:
			_undo_property_change(action)
		ActionType.TOKEN_REMOVAL:
			_undo_token_removal(action)
		ActionType.TOKEN_SPAWN:
			_undo_token_spawn(action)
	_redo_stack.append(action)
	if _redo_stack.size() > MAX_HISTORY:
		_redo_stack.pop_front()
	return action.get("description", "action")


func _redo(action: Dictionary) -> String:
	match action.type:
		ActionType.PROPERTY_CHANGE:
			_redo_property_change(action)
		ActionType.TOKEN_REMOVAL:
			_redo_token_removal(action)
		ActionType.TOKEN_SPAWN:
			_redo_token_spawn(action)
	_stack.append(action)
	if _stack.size() > MAX_HISTORY:
		_stack.pop_front()
	return action.get("description", "action")


## Whether there are actions to undo.
func can_undo() -> bool:
	return not _stack.is_empty()


## Whether there are undone actions to redo.
func can_redo() -> bool:
	return not _redo_stack.is_empty()


## Clear both undo and redo stacks (call on level change).
func clear() -> void:
	_stack.clear()
	_redo_stack.clear()


## Get the number of actions in the undo stack.
func get_count() -> int:
	return _stack.size()


## Get the number of actions in the redo stack.
func get_redo_count() -> int:
	return _redo_stack.size()


func _push(action: Dictionary) -> void:
	_redo_stack.clear()
	_stack.append(action)
	if _stack.size() > MAX_HISTORY:
		_stack.pop_front()


func _undo_property_change(action: Dictionary) -> void:
	if action.get("compound", false):
		var changes := _ordered_compound_changes(action.changes, true)
		GameState.begin_batch_update()
		for change: Dictionary in changes:
			GameState.update_token_property(change.network_id, change.property, change.old_value)
			_apply_property_to_live_token(change.network_id, change.property, change.old_value)
		GameState.end_batch_update()
	else:
		GameState.update_token_property(action.network_id, action.property, action.old_value)
		_apply_property_to_live_token(action.network_id, action.property, action.old_value)


func _redo_property_change(action: Dictionary) -> void:
	if action.get("compound", false):
		var changes := _ordered_compound_changes(action.changes, false)
		GameState.begin_batch_update()
		for change: Dictionary in changes:
			GameState.update_token_property(change.network_id, change.property, change.new_value)
			_apply_property_to_live_token(change.network_id, change.property, change.new_value)
		GameState.end_batch_update()
	else:
		GameState.update_token_property(action.network_id, action.property, action.new_value)
		_apply_property_to_live_token(action.network_id, action.property, action.new_value)


## Orders a compound action's property changes for replay (reversed on undo, forward on redo),
## keeping `max_health` ahead of `current_health` so `heal()` is never clamped by a stale lower cap.
static func _ordered_compound_changes(changes: Array, reverse: bool) -> Array[Dictionary]:
	var max_hp: Array[Dictionary] = []
	var rest: Array[Dictionary] = []
	var count := changes.size()
	for idx in count:
		var change: Dictionary = changes[count - 1 - idx if reverse else idx]
		if change.get("property", "") == "max_health":
			max_hp.append(change)
		else:
			rest.append(change)
	max_hp.append_array(rest)
	return max_hp


## Replay a property reversal through the live token's real mutators (in
## addition to the GameState write above), so undo flows through the same
## signal chain as a forward action (local visual update, GameState sync via
## LevelPlayController._on_token_property_changed, and network broadcast).
## No-ops quietly if no lookup is registered, the token can't be found, or
## the property has no known live-token mutator.
func _apply_property_to_live_token(network_id: String, property: String, value: Variant) -> void:
	if not _token_lookup.is_valid():
		return
	var token = _token_lookup.call(network_id)
	if not is_instance_valid(token):
		return

	match property:
		"token_name":
			if _rename_callable.is_valid():
				_rename_callable.call(token, str(value))
			else:
				token.token_name = str(value)
		"current_health":
			var diff: int = int(value) - int(token.current_health)
			if diff > 0:
				token.heal(diff)
			elif diff < 0:
				token.take_damage(diff)
		"max_health":
			token.set_max_health(int(value))
		"is_visible_to_players":
			token.set_visible_to_players(bool(value))
		"position":
			var pos_v := value as Vector3
			var rigid_body_p: RigidBody3D = token.get_rigid_body()
			var rot_p: Vector3 = (
				rigid_body_p.global_rotation if rigid_body_p else token.global_rotation
			)
			var scl_p: Vector3 = (
				token.get_logical_scale()
				if token.has_method(&"get_logical_scale")
				else (rigid_body_p.scale if rigid_body_p else Vector3.ONE)
			)
			token.set_transform_immediate(pos_v, rot_p, scl_p)
			var drag_obj: Variant = (
				token.get_dragging_object() if token.has_method(&"get_dragging_object") else null
			)
			if drag_obj != null and drag_obj.has_method(&"_sync_parent_position"):
				drag_obj.call(&"_sync_parent_position")
			else:
				token.global_position = pos_v
				token.transform_changed.emit()
		"status_effects":
			var eff_arr := value as Array
			if token.has_method(&"set_status_effects"):
				token.call(&"set_status_effects", eff_arr)
			else:
				token.status_effects = eff_arr.duplicate()
		"rotation":
			var rigid_body: RigidBody3D = token.get_rigid_body()
			var position: Vector3 = rigid_body.global_position if rigid_body else Vector3.ZERO
			var scale: Vector3 = rigid_body.scale if rigid_body else Vector3.ONE
			token.set_transform_immediate(position, value, scale)
		"scale":
			var rigid_body2: RigidBody3D = token.get_rigid_body()
			var position2: Vector3 = rigid_body2.global_position if rigid_body2 else Vector3.ZERO
			var rotation2: Vector3 = rigid_body2.global_rotation if rigid_body2 else Vector3.ZERO
			token.set_transform_immediate(position2, rotation2, value)
		"avatar_recipe":
			if _recipe_callable.is_valid():
				_recipe_callable.call(token, value)
			else:
				token.avatar_recipe = value
		_:
			pass  # No live-token mutator for this property; GameState write above still applies


func _undo_token_removal(action: Dictionary) -> void:
	removal_undo_requested.emit(action)


## Redo a token removal: remove the restored token again through the real removal path.
func _redo_token_removal(action: Dictionary) -> void:
	if not _token_lookup.is_valid() or not _remove_callable.is_valid():
		return
	var token = _token_lookup.call(action.network_id)
	if not is_instance_valid(token):
		return
	if token is BoardToken:
		var board_token := token as BoardToken
		action["token_state_dict"] = TokenState.from_board_token(board_token).to_dict()
	_remove_callable.call(token)


## Undo a spawn: snapshot the live token for a possible redo, then remove it through
## the real removal path. No-ops quietly if no lookup/remove callable is registered
## or the token is already gone.
func _undo_token_spawn(action: Dictionary) -> void:
	if not _token_lookup.is_valid() or not _remove_callable.is_valid():
		return
	var token = _token_lookup.call(action.network_id)
	if not is_instance_valid(token):
		return
	if token is BoardToken:
		var board_token := token as BoardToken
		action["token_state_dict"] = TokenState.from_board_token(board_token).to_dict()
		action["pack_id"] = board_token.pack_id
		action["asset_id"] = board_token.asset_id
		action["variant_id"] = board_token.variant_id
	_remove_callable.call(token)


## Redo an undone spawn: ask the spawner to recreate the token from the snapshot taken on undo.
func _redo_token_spawn(action: Dictionary) -> void:
	spawn_redo_requested.emit(action)


func _describe_property_change(property: String, old_value: Variant, new_value: Variant) -> String:
	match property:
		"current_health":
			var diff: int = int(new_value) - int(old_value)
			if diff > 0:
				return "healed %d HP" % diff
			return "dealt %d damage" % abs(diff)
		"max_health":
			return "max HP %d -> %d" % [old_value, new_value]
		"is_visible_to_players":
			return "toggled visibility"
		"is_alive":
			return "toggled alive state"
		"token_name":
			return "renamed “%s” to “%s”" % [old_value, new_value]
		"avatar_recipe":
			return "edited avatar"
		"position":
			return "moved token"
		"status_effects":
			return "updated conditions"
		_:
			return "%s changed" % property
