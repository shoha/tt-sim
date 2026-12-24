@abstract class_name NetworkGameSyncBase
extends Node

## The start-up face of NetworkGameSync (docs/systems/lazy_loading.md): the signals and methods
## callers use on NetworkManager.game_sync, so NetworkManager and its start-up callers hold a
## typed handle without compiling NetworkGameSync, LiveEditCodec, LiveEditReader, TerrainEvent
## and TokenTransformPack before multiplayer starts.

signal token_state_received(network_id: String, token_dict: Dictionary)
signal token_removed_received(network_id: String)
signal transform_batch_received(batch: Dictionary)
signal visual_settings_received(settings: Dictionary)
signal drag_lock_granted(network_id: String, locker_peer_id: int)
signal drag_lock_denied(network_id: String)
signal drag_lock_released(network_id: String)
signal client_token_transform_received(
	sender_id: int, network_id: String, position: Vector3, rotation: Vector3, scale: Vector3
)
signal client_drag_lock_claimed(sender_id: int, network_id: String)
signal client_drag_lock_released(sender_id: int, network_id: String)
signal live_edit_received(table_key: int, index: int, bytes: PackedByteArray)
signal live_edit_log_received(table_key: int, count: int)
signal live_edit_log_requested(sender_id: int)
signal terrain_event_received(bytes: PackedByteArray)

@abstract func reset() -> void
@abstract
func broadcast_token_transform(network_id: String, pos: Vector3, rot: Vector3, scl: Vector3) -> void
@abstract func send_token_transform_to_peer(
	peer_id: int, network_id: String, pos: Vector3, rot: Vector3, scl: Vector3
) -> void
@abstract func broadcast_transform_batch(transforms: Dictionary) -> void
@abstract func broadcast_reconcile(transforms: Dictionary) -> void
@abstract func broadcast_token_state(network_id: String, token_dict: Dictionary) -> void
@abstract func broadcast_token_removed(network_id: String) -> void
@abstract func broadcast_visual_settings(settings: Dictionary) -> void
@abstract func grant_drag_lock(network_id: String, peer_id: int) -> bool
@abstract func send_drag_lock_denied(peer_id: int, network_id: String) -> void
@abstract func release_drag_lock(network_id: String, peer_id: int) -> bool
@abstract func broadcast_live_edit(table_key: int, index: int, bytes: PackedByteArray) -> void
@abstract func send_live_edit_log(peer_id: int, table_key: int, ops: Array[PackedByteArray]) -> void
@abstract func broadcast_terrain_event(bytes: PackedByteArray) -> void
@abstract func after_live_edits(then: Callable) -> void
@abstract func live_edits_waiting() -> int
@abstract func send_client_token_transform(
	network_id: String, pos: Vector3, rot: Vector3, scl: Vector3
) -> void
@abstract func send_drag_lock_claim(network_id: String) -> void
@abstract func send_drag_lock_release(network_id: String) -> void
@abstract func request_live_edit_log() -> void
