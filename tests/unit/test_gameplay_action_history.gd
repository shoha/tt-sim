extends GutTest

## Tests for GameplayActionHistory undo stack.

const TEST_TOKEN_ID := "test_token_1"


## Minimal stand-in for BoardToken's relevant public API. Used to verify that
## undo replays through a live token's real mutators (not just GameState),
## without standing up a full BoardToken scene tree.
class FakeToken:
	var token_name: String = "Goblin"
	var current_health: int = 100
	var max_health: int = 100
	var is_visible_to_players: bool = true
	var heal_calls: Array[int] = []
	var take_damage_calls: Array[int] = []
	var set_max_health_calls: Array[int] = []
	var set_visible_calls: Array[bool] = []

	func heal(amount: int) -> void:
		heal_calls.append(amount)
		current_health = min(max_health, current_health + amount)

	func take_damage(amount: int) -> void:
		take_damage_calls.append(amount)
		current_health = max(0, current_health + amount)

	func set_max_health(new_max: int) -> void:
		set_max_health_calls.append(new_max)
		max_health = new_max

	func set_visible_to_players(is_visible_value: bool) -> void:
		set_visible_calls.append(is_visible_value)
		is_visible_to_players = is_visible_value


var _history: GameplayActionHistory


func before_each() -> void:
	_history = GameplayActionHistory.new()
	add_child(_history)
	_register_test_token(TEST_TOKEN_ID)


func after_each() -> void:
	FoliageDensityController.fraction = 1.0
	_history.queue_free()
	GameState.remove_token_state(TEST_TOKEN_ID)


func _register_test_token(nid: String) -> void:
	var state := TokenState.new()
	state.network_id = nid
	state.current_health = 100
	state.max_health = 100
	state.is_visible_to_players = true
	state.is_alive = true
	GameState.register_token(state)


func test_empty_stack_cannot_undo() -> void:
	assert_false(_history.can_undo())
	assert_eq(_history.undo(), "")


func test_record_and_undo_property_change() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 80)
	assert_true(_history.can_undo())
	assert_eq(_history.get_count(), 1)


func test_undo_returns_description() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 80)
	var desc := _history.undo()
	assert_string_contains(desc, "damage")


func test_undo_pops_from_stack() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 80)
	_history.undo()
	assert_false(_history.can_undo())
	assert_eq(_history.get_count(), 0)


func test_max_history_evicts_oldest() -> void:
	for i in range(GameplayActionHistory.MAX_HISTORY + 5):
		_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 100 - i)
	assert_eq(_history.get_count(), GameplayActionHistory.MAX_HISTORY)


func test_clear_empties_stack() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 80)
	_history.record_property_change(TEST_TOKEN_ID, "is_visible_to_players", true, false)
	_history.clear()
	assert_false(_history.can_undo())
	assert_eq(_history.get_count(), 0)


func test_compound_action_records_as_one() -> void:
	var changes: Array[Dictionary] = [
		{
			"network_id": "t1",
			"property": "current_health",
			"old_value": 100,
			"new_value": 50,
			"description": "dealt 50 damage",
		},
		{
			"network_id": "t1",
			"property": "max_health",
			"old_value": 100,
			"new_value": 50,
			"description": "max HP change",
		},
	]
	_history.record_compound_property_change(changes)
	assert_eq(_history.get_count(), 1)


func test_removal_record_and_undo_emits_signal() -> void:
	var received := []
	_history.removal_undo_requested.connect(func(a: Dictionary) -> void: received.append(a))
	# Directly push a removal record (bypassing the BoardToken-based API)
	var removal_action := {
		"type": GameplayActionHistory.ActionType.TOKEN_REMOVAL,
		"network_id": TEST_TOKEN_ID,
		"token_state_dict": {},
		"pack_id": "test_pack",
		"asset_id": "test_asset",
		"variant_id": "default",
		"description": 'removed "Goblin"',
	}
	_history._push(removal_action)
	_history.undo()
	assert_eq(received.size(), 1)
	assert_eq(received[0].network_id, TEST_TOKEN_ID)


## The removal toast's Undo takes its own entry back even after later actions, which stay;
## an entry already undone (Ctrl+Z got there first) is nothing to undo.
func test_undo_action_takes_one_entry_out_of_turn() -> void:
	var received := []
	_history.removal_undo_requested.connect(func(a: Dictionary) -> void: received.append(a))
	var removal_action := {
		"type": GameplayActionHistory.ActionType.TOKEN_REMOVAL,
		"network_id": TEST_TOKEN_ID,
		"description": 'removed "Goblin"',
	}
	_history._push(removal_action)
	_history.record_property_change(TEST_TOKEN_ID, "is_visible_to_players", true, false)
	assert_eq(_history.undo_action(removal_action), 'removed "Goblin"')
	assert_eq(received.size(), 1)
	assert_eq(_history.get_count(), 1, "the later action stays")
	assert_eq(_history.undo_action(removal_action), "", "already undone")
	assert_eq(received.size(), 1)


func test_visibility_description() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "is_visible_to_players", true, false)
	var desc := _history.undo()
	assert_eq(desc, "toggled visibility")


func test_heal_description() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "current_health", 80, 100)
	var desc := _history.undo()
	assert_string_contains(desc, "healed")


func test_undo_applies_to_live_token_not_just_game_state() -> void:
	# Regression test: undo must mutate the live token through its real
	# public API (heal/take_damage/etc.), not just GameState's copy —
	# otherwise Ctrl+Z shows a toast but nothing visibly changes.
	var fake_token := FakeToken.new()
	fake_token.current_health = 80
	_history.set_token_lookup(
		func(nid: String): return fake_token if nid == TEST_TOKEN_ID else null
	)

	_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 80)
	_history.undo()

	assert_eq(fake_token.current_health, 100)
	assert_eq(fake_token.heal_calls, [20])


func test_undo_applies_visibility_to_live_token() -> void:
	var fake_token := FakeToken.new()
	fake_token.is_visible_to_players = false
	_history.set_token_lookup(
		func(nid: String): return fake_token if nid == TEST_TOKEN_ID else null
	)

	_history.record_property_change(TEST_TOKEN_ID, "is_visible_to_players", true, false)
	_history.undo()

	assert_true(fake_token.is_visible_to_players)
	assert_eq(fake_token.set_visible_calls, [true])


func test_undo_rename_uses_the_rename_callable() -> void:
	var fake := FakeToken.new()
	fake.token_name = "New"
	_history.set_token_lookup(func(_id: String) -> Variant: return fake)
	var renames: Array[String] = []
	_history.set_rename_callable(
		func(_t: Variant, new_name: String) -> void: renames.append(new_name)
	)
	_history.record_property_change(TEST_TOKEN_ID, "token_name", "Old", "New")

	_history.undo()

	assert_eq(renames, ["Old"])


func test_rename_description_names_both_names() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "token_name", "Old", "New")
	var desc := _history.undo()
	assert_eq(desc, "renamed “Old” to “New”")


func test_undo_spawn_uses_the_remove_callable() -> void:
	var fake := FakeToken.new()
	fake.token_name = "Goblin Copy"
	_history.set_token_lookup(func(_id: String) -> Variant: return fake)
	var removed: Array = []
	_history.set_remove_callable(
		func(t: Variant) -> bool:
			removed.append(t)
			return true
	)
	_history.record_token_spawn(TEST_TOKEN_ID, fake.token_name)

	var desc := _history.undo()

	assert_eq(removed.size(), 1, "Undoing a spawn should remove the spawned token")
	assert_eq(removed[0], fake)
	assert_eq(desc, "duplicated “Goblin Copy”")


func test_undo_spawn_without_a_remove_callable_is_a_no_op() -> void:
	_history.record_token_spawn(TEST_TOKEN_ID, "Goblin Copy")
	assert_eq(_history.undo(), "duplicated “Goblin Copy”")
	assert_false(_history.can_undo())


# -- Redo stack (A12) ------------------------------------------------------------------------


func test_empty_redo_stack_cannot_redo() -> void:
	assert_false(_history.can_redo())
	assert_eq(_history.get_redo_count(), 0)
	assert_eq(_history.redo(), "")


func test_redo_property_change_restores_new_value_on_game_state_and_live_token() -> void:
	var fake := FakeToken.new()
	fake.current_health = 80
	_history.set_token_lookup(func(nid: String): return fake if nid == TEST_TOKEN_ID else null)
	_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 80)

	assert_eq(_history.undo(), "dealt 20 damage")
	assert_eq(fake.current_health, 100)
	assert_true(_history.can_redo())
	assert_eq(_history.get_redo_count(), 1)

	var desc := _history.redo()
	assert_eq(desc, "dealt 20 damage")
	assert_eq(fake.current_health, 80)
	assert_eq(fake.take_damage_calls, [-20])
	assert_eq(GameState.get_token_state(TEST_TOKEN_ID).current_health, 80)
	assert_false(_history.can_redo())
	assert_true(_history.can_undo())


func test_redo_compound_property_change_replays_in_forward_order() -> void:
	var fake := FakeToken.new()
	fake.max_health = 60
	fake.current_health = 60
	_history.set_token_lookup(func(nid: String): return fake if nid == TEST_TOKEN_ID else null)
	var changes: Array[Dictionary] = [
		{
			"network_id": TEST_TOKEN_ID,
			"property": "max_health",
			"old_value": 100,
			"new_value": 60,
			"description": "max HP 100 -> 60",
		},
		{
			"network_id": TEST_TOKEN_ID,
			"property": "current_health",
			"old_value": 100,
			"new_value": 60,
			"description": "dealt 40 damage",
		},
	]
	_history.record_compound_property_change(changes)
	_history.undo()
	assert_eq(fake.max_health, 100)
	assert_eq(fake.current_health, 100)

	_history.redo()
	assert_eq(fake.max_health, 60)
	assert_eq(fake.current_health, 60)


func test_new_action_clears_redo_stack_and_clear_empties_both() -> void:
	_history.record_property_change(TEST_TOKEN_ID, "is_visible_to_players", true, false)
	_history.undo()
	assert_true(_history.can_redo())
	_history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 90)
	assert_false(_history.can_redo(), "recording a new action clears redo stack")
	_history.undo()
	assert_true(_history.can_redo())
	_history.clear()
	assert_false(_history.can_undo())
	assert_false(_history.can_redo())


func test_redo_token_removal_removes_restored_token_again() -> void:
	var fake := FakeToken.new()
	_history.set_token_lookup(func(nid: String): return fake if nid == TEST_TOKEN_ID else null)
	var removed: Array = []
	_history.set_remove_callable(
		func(t: Variant) -> bool:
			removed.append(t)
			return true
	)
	var restored: Array = []
	_history.removal_undo_requested.connect(func(a: Dictionary) -> void: restored.append(a))
	(
		_history
		. _push(
			{
				"type": GameplayActionHistory.ActionType.TOKEN_REMOVAL,
				"network_id": TEST_TOKEN_ID,
				"description": "removed “Goblin”",
			}
		)
	)
	assert_eq(_history.undo(), "removed “Goblin”")
	assert_eq(restored.size(), 1)
	assert_eq(_history.redo(), "removed “Goblin”")
	assert_eq(removed, [fake], "redo removes the restored token again")


func test_redo_token_spawn_emits_spawn_redo_requested() -> void:
	var fake := FakeToken.new()
	fake.token_name = "Goblin Copy"
	_history.set_token_lookup(func(_id: String) -> Variant: return fake)
	_history.set_remove_callable(func(_t: Variant) -> bool: return true)
	var redone: Array = []
	_history.spawn_redo_requested.connect(func(a: Dictionary) -> void: redone.append(a))
	_history.record_token_spawn(TEST_TOKEN_ID, fake.token_name)

	_history.undo()
	assert_true(_history.can_redo())
	assert_eq(_history.redo(), "duplicated “Goblin Copy”")
	assert_eq(redone.size(), 1)
	assert_eq(redone[0].network_id, TEST_TOKEN_ID)


func test_game_map_input_routes_ui_undo_and_ui_redo_in_play_only() -> void:
	var map_scene: PackedScene = load("res://scenes/states/playing/game_map.tscn")
	var game_map := map_scene.instantiate() as GameMap
	var stand_in := Node.new()
	get_tree().root.add_child(stand_in)
	var old_scene := get_tree().current_scene
	get_tree().current_scene = stand_in
	add_child_autofree(game_map)
	get_tree().current_scene = old_scene
	stand_in.free()

	var fake := FakeToken.new()
	fake.current_health = 70
	var history := game_map.get_action_history()
	history.set_token_lookup(func(nid: String): return fake if nid == TEST_TOKEN_ID else null)
	history.record_property_change(TEST_TOKEN_ID, "current_health", 100, 70)

	var undo_ev := InputEventAction.new()
	undo_ev.action = &"ui_undo"
	undo_ev.pressed = true
	game_map._input(undo_ev)
	assert_eq(fake.current_health, 100, "ui_undo replays undo in play")
	assert_true(history.can_redo())

	var redo_ev := InputEventAction.new()
	redo_ev.action = &"ui_redo"
	redo_ev.pressed = true
	game_map._input(redo_ev)
	assert_eq(fake.current_health, 70, "ui_redo replays redo in play")
	assert_true(history.can_undo())

	# In authoring_mode, GameMap leaves ui_undo / ui_redo to AuthoringController.
	game_map.authoring_mode = true
	game_map._input(undo_ev)
	assert_eq(fake.current_health, 70, "authoring_mode skips GameplayActionHistory undo")
	game_map.free()
