class_name LightPoolOccluders
extends RefCounted

## What stops a light pool on a map: the outlines LightPoolField's line of sight is cut by, in map
## XZ (docs/systems/painter.md "Light pools").
##
## Two kinds of thing stand between a source and the ground beyond it:
##   - a drawn wall (AuthoredWalls): each upright face of its collision is one segment, the face's
##     run along the ground (its two farthest points in plan). A wall's two faces both stand in the
##     way, so a pool stops at the face turned to its source and the far side stays dark;
##   - a building (AuthoredStructures, through PainterBuildings): its plan (PainterFootprint), a
##     closed turned rectangle. A source inside a building's plan is not stopped by it
##     (LightPoolField skips an outline that holds its source), so a lamp in a hall lights the hall;
##   - a drawn room's walls and the rock they are cut into (RoomView.occluders: each wall run's
##     line less its doorways, and the standing rock's outline), as two-point segments.
## Faces lower than LOW_M (a kerb, a step) or shorter than SHORT_M along the ground stop nothing.
## Read on demand: LightPoolField asks for them only when it has sources.

## An upright face: its normal's height under this.
const UPRIGHT := 0.3
## A face lower than this (meters) or shorter along the ground stops no light.
const LOW_M := 0.5
const SHORT_M := 0.2


## The outlines of map container `map`'s walls and of the structures under `structures` (the
## PainterBuildings' structures node; null: none).
static func of_map(map: Node3D, structures: Node) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	if map == null or not is_instance_valid(map):
		return out
	var walls := map.get_node_or_null(NodePath(AuthoredWalls.NODE_NAME))
	if walls != null:
		for shape: CollisionShape3D in walls.find_children("*", "CollisionShape3D", true, false):
			var faces := shape.shape as ConcavePolygonShape3D
			if faces != null and shape.is_inside_tree():
				out.append_array(wall_segments(faces.get_faces(), shape.global_transform))
	var rooms := map.get_node_or_null(NodePath(RoomView.NODE_NAME)) as RoomView
	if rooms != null:
		out.append_array(rooms.occluders)
	if structures != null and is_instance_valid(structures):
		for child: Node in structures.get_children():
			var root := child as Node3D
			if root == null or not root.is_inside_tree():
				continue
			var plan := PainterFootprint.of_structure(root)
			if not plan.is_empty():
				out.append(plan_outline(plan["center"], plan["half"], float(plan["yaw"])))
	return out


## The upright faces of triangle soup `faces` under `to_world`, each as its run along the ground
## (a two-point outline in map XZ). Pure.
static func wall_segments(
	faces: PackedVector3Array, to_world: Transform3D
) -> Array[PackedVector2Array]:
	var out: Array[PackedVector2Array] = []
	for t in range(0, faces.size() - 2, 3):
		var a := to_world * faces[t]
		var b := to_world * faces[t + 1]
		var c := to_world * faces[t + 2]
		var n := (b - a).cross(c - a)
		if n.length_squared() < 1e-8 or absf(n.normalized().y) > UPRIGHT:
			continue
		if maxf(a.y, maxf(b.y, c.y)) - minf(a.y, minf(b.y, c.y)) < LOW_M:
			continue
		var pts := [Vector2(a.x, a.z), Vector2(b.x, b.z), Vector2(c.x, c.z)]
		var best := Vector2i(0, 1)
		var far := -1.0
		for i in 3:
			for j in range(i + 1, 3):
				var d: float = (pts[i] as Vector2).distance_squared_to(pts[j])
				if d > far:
					far = d
					best = Vector2i(i, j)
		if far >= SHORT_M * SHORT_M:
			out.append(PackedVector2Array([pts[best.x], pts[best.y]]))
	return out


## A building plan's closed outline: the rectangle of half size `half` at `center`, its +x axis
## turned `yaw` from world +x toward +z. Pure.
static func plan_outline(center: Vector2, half: Vector2, yaw: float) -> PackedVector2Array:
	var ax := Vector2(cos(yaw), sin(yaw)) * half.x
	var az := Vector2(-sin(yaw), cos(yaw)) * half.y
	return PackedVector2Array(
		[center - ax - az, center + ax - az, center + ax + az, center - ax + az]
	)
