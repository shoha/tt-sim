class_name TokenGroupDrag
extends RefCounted

## Pure math helpers for multi-token selection, Shift-marquee screen-box picking, group-drag
## relative grid offset preservation, and atomic GameplayActionHistory move records.

## Minimum squared world displacement (m^2) required to record a drag undo entry.
const MIN_MOVE_DIST_SQ := 0.0004


## Computes the relative XZ (and vertical Y) offsets from `leader_start` to each follower in
## `follower_starts`.
static func compute_offsets(
	leader_start: Vector3, follower_starts: Array[Vector3]
) -> Array[Vector3]:
	var offsets: Array[Vector3] = []
	for pos in follower_starts:
		offsets.append(pos - leader_start)
	return offsets


## Resolves each follower's ground position for `leader_ground`, preserving exact relative XZ
## offsets (which automatically preserves grid-cell spacing when the leader snaps to grid centers).
## When `resolver` (`Callable(Vector3) -> Vector3`) is valid, each follower's ground Y is resolved
## on the terrain under its own XZ cell; otherwise it keeps `leader_ground.y + offset.y`.
static func resolve_follower_ground(
	leader_ground: Vector3, offset: Vector3, resolver: Callable = Callable()
) -> Vector3:
	var candidate := Vector3(
		leader_ground.x + offset.x, leader_ground.y + offset.y, leader_ground.z + offset.z
	)
	if resolver.is_valid():
		var resolved: Variant = resolver.call(candidate)
		if resolved is Vector3 and (resolved as Vector3) != Vector3.INF:
			return resolved as Vector3
	return candidate


## Builds a normalized screen-space rectangle from two drag corners (always non-negative size).
static func marquee_rect(start: Vector2, end: Vector2) -> Rect2:
	var pos := Vector2(minf(start.x, end.x), minf(start.y, end.y))
	var sz := Vector2(absf(end.x - start.x), absf(end.y - start.y))
	return Rect2(pos, sz)


## Returns indices of `screen_points` lying inside `rect`.
static func points_in_rect(screen_points: PackedVector2Array, rect: Rect2) -> Array[int]:
	var hits: Array[int] = []
	for i in screen_points.size():
		if rect.has_point(screen_points[i]):
			hits.append(i)
	return hits


## Converts completed drag moves ([{"network_id", "token_name", "old_position", "new_position"}])
## into a list of non-trivial GameplayActionHistory property-change dictionaries.
static func build_undo_changes(moves: Array[Dictionary]) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for move in moves:
		var nid := String(move.get("network_id", ""))
		if nid.is_empty():
			continue
		var old_v: Variant = move.get("old_position", Vector3.ZERO)
		var new_v: Variant = move.get("new_position", Vector3.ZERO)
		if not old_v is Vector3 or not new_v is Vector3:
			continue
		var old_pos := old_v as Vector3
		var new_pos := new_v as Vector3
		if old_pos.distance_squared_to(new_pos) < MIN_MOVE_DIST_SQ:
			continue
		var tname := String(move.get("token_name", "token"))
		(
			out
			. append(
				{
					"network_id": nid,
					"property": "position",
					"old_value": old_pos,
					"new_value": new_pos,
					"description": "moved “%s”" % tname,
				}
			)
		)
	if out.size() > 1:
		var group_desc := "moved %d tokens" % out.size()
		for entry in out:
			entry["description"] = group_desc
	return out
