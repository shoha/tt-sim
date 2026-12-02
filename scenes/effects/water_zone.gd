class_name WaterZone
extends Area3D

## Auto-generated per `-water` mesh by WaterGlbUtils.process_water_meshes(), mirroring
## how GlbUtils._process_single_collision_node() adds a sibling StaticBody3D for
## collision meshes -- same "one node per source mesh, mapmaker does zero setup"
## convention, just Area3D instead of StaticBody3D since this only needs to detect
## token overlap, not provide real collision.
##
## Detects tokens (RigidBody3D on collision layer 2, see board_token_factory.gd)
## entering/exiting the water's footprint and drives the splash/ripple/submersion
## interactions -- see the design spec
## (docs/superpowers/specs/2026-08-15-water-token-interaction-design.md).

const TOKEN_COLLISION_LAYER_MASK := 2
const SUBMERSION_DEPTH := 4.0  # how far below the surface the detection box reaches
const SURFACE_MARGIN := 0.05  # thin slab above the surface, so grazing it still counts
const MIN_FOOTPRINT_SIZE := 0.0001  # below this, treat the mesh AABB as degenerate

## True while this zone is leaving the scene tree (see _exit_tree()).
var _leaving_tree := false


## Build a WaterZone sized to mesh_node's AABB, or null if the mesh's XZ footprint is
## degenerate (zero/near-zero size -- an authoring mistake; there's nothing useful to
## detect against) or it has no mesh at all. A BoxShape3D approximates the footprint
## rather than the exact mesh trimesh -- a zero-thickness exact shape risks flaky
## touching-vs-overlapping detection right at the resting height where tokens sit; a
## real slab guarantees real volume overlap.
##
## The slab hangs BELOW the surface (top at surface + SURFACE_MARGIN, bottom at
## surface - SUBMERSION_DEPTH) rather than straddling it, because a terrain-paint
## `-water` mesh is a single plane spanning the map's whole footprint -- the visible
## river or lake is simply wherever the terrain dips under that plane. A box centered
## on the surface therefore also swallows the dry banks standing above it: on the river
## map (banks at y = 0, water plane at y = -0.59) the earlier symmetric +/-2.0 band put
## every token inside the zone from the moment the level loaded, so no token ever
## crossed the boundary and neither the splash nor the ripple ever fired. Anything
## below the surface within the footprint is under water; anything above it is on dry
## land. SUBMERSION_DEPTH bounds how far down that claim reaches, so a water plane
## suspended over a valley does not claim tokens on the valley floor far beneath it.
##
## The caller is responsible for matching this node's transform to mesh_node's and
## adding it as a sibling (see WaterGlbUtils.process_water_meshes()). Both constants are
## in the mesh's local space, which is all this function can work in -- it runs before
## the mesh is in the scene tree, so there is no world transform or physics space to
## query yet.
static func create_for_mesh(mesh_node: MeshInstance3D) -> WaterZone:
	if not mesh_node.mesh:
		return null
	var aabb := mesh_node.mesh.get_aabb()
	if aabb.size.x <= MIN_FOOTPRINT_SIZE or aabb.size.z <= MIN_FOOTPRINT_SIZE:
		return null

	var zone := WaterZone.new()
	zone.name = mesh_node.name + "_zone"
	zone.collision_layer = 0
	zone.collision_mask = TOKEN_COLLISION_LAYER_MASK
	zone.monitoring = true
	zone.monitorable = false

	var slab_height := SUBMERSION_DEPTH + SURFACE_MARGIN
	var shape := BoxShape3D.new()
	shape.size = Vector3(aabb.size.x, slab_height, aabb.size.z)

	var centre := aabb.position + aabb.size / 2.0
	var surface_y := aabb.position.y + aabb.size.y
	var collision_shape := CollisionShape3D.new()
	collision_shape.name = "CollisionShape3D"
	collision_shape.shape = shape
	collision_shape.position = Vector3(
		centre.x, surface_y + SURFACE_MARGIN - slab_height / 2.0, centre.z
	)
	zone.add_child(collision_shape)

	return zone


## A WaterZone for one flat authored body (AuthoredWater): its surface at `level` and its
## footprint `tiles` (map-frame XZ rectangles, WaterMeshBuilder's per-tile bounds of the
## body's water), one slab box per tile hanging below the surface as in create_for_mesh().
## The zone's own origin sits on the surface (Y = `level`, in the frame of the parent it is
## added to), so the splash height (global_position.y) is the surface. Bodies at different
## levels each get their own zone, so a token in the lower reach of a river is under that
## reach's surface, not the upper one's. Null with no tile of real size.
##
## `levels`, when given, holds one surface per tile, so one zone is one sloped body: a chute's ramp
## (TerraWaterBodies), whose slabs step down with its water, each slab's top at its own level;
## `level` is then the highest, and the splash stands on the slab under the token (_surface_y).
static func create_for_footprint(
	zone_name: String, level: float, tiles: Array[Rect2], levels := PackedFloat32Array()
) -> WaterZone:
	var zone: WaterZone = null
	var slab_height := SUBMERSION_DEPTH + SURFACE_MARGIN
	for t in tiles.size():
		var tile := tiles[t]
		if tile.size.x <= MIN_FOOTPRINT_SIZE or tile.size.y <= MIN_FOOTPRINT_SIZE:
			continue
		var rise := levels[t] - level if t < levels.size() else 0.0
		if zone == null:
			zone = WaterZone.new()
			zone.name = zone_name
			zone.collision_layer = 0
			zone.collision_mask = TOKEN_COLLISION_LAYER_MASK
			zone.monitoring = true
			zone.monitorable = false
			zone.position = Vector3(0.0, level, 0.0)
		var shape := BoxShape3D.new()
		shape.size = Vector3(tile.size.x, slab_height, tile.size.y)
		var collision_shape := CollisionShape3D.new()
		collision_shape.name = "Tile%d" % zone.get_child_count()
		collision_shape.shape = shape
		var centre := tile.get_center()
		collision_shape.position = Vector3(
			centre.x, rise + SURFACE_MARGIN - slab_height / 2.0, centre.y
		)
		zone.add_child(collision_shape)
	return zone


## The water's surface (world Y) under world point `p`: the top of the slab over p's XZ whose
## surface lies nearest p's height (a sloped zone's step under the token), else the zone's own.
func _surface_y(p: Vector3) -> float:
	var out := global_position.y
	var best := INF
	for child in get_children():
		var shape := child as CollisionShape3D
		var box := shape.shape as BoxShape3D if shape != null else null
		if box == null:
			continue
		var c := shape.global_position
		if absf(p.x - c.x) > box.size.x * 0.5 or absf(p.z - c.z) > box.size.z * 0.5:
			continue
		var top := c.y + box.size.y * 0.5 - SURFACE_MARGIN
		if absf(top - p.y) < best:
			best = absf(top - p.y)
			out = top
	return out


## Lets go of every token this zone holds without a splash, before the zone is replaced
## (AuthoredWater.apply()): a freed Area3D does not report its bodies leaving, so the ripple
## registry would keep them registered and the token sunk for good. The replacement zone
## registers them again when it sees them.
func release_bodies() -> void:
	if not is_inside_tree():
		return
	for body in get_overlapping_bodies():
		if not WaterRippleRegistry.unregister(body.get_instance_id()):
			continue
		_set_submerged(body, false)


## Sinks or raises the visuals of the DraggableToken that owns `body`, if it has one. Named by
## method, not by class: the token's script stays off the start-up graph (perf audit boot2).
func _set_submerged(body: Node3D, submerged: bool) -> void:
	var token := body.get_parent()
	if token != null and token.has_method(&"set_submerged"):
		token.set_submerged(submerged)


func _ready() -> void:
	body_entered.connect(_on_body_entered)
	body_exited.connect(_on_body_exited)


## An Area3D leaving the tree reports every body it holds as leaving, from inside the removal
## (the table's teardown): no splash then, since the viewport may be busy removing children,
## where add_child() fails ("Parent node is busy setting up children") and orphans the splash.
## Runs before the Area3D's own exit handling, which emits those body_exited signals.
func _exit_tree() -> void:
	_leaving_tree = true


func _enter_tree() -> void:
	_leaving_tree = false


## Handle a token's collision shape entering the water zone -- registers it for the
## persistent ripple, sinks its visuals, and spawns an entry splash. See the design
## spec's "Token water detection" section for why this is safe to key purely off
## body.get_parent() (the documented DraggableToken hierarchy) rather than needing the
## token to register itself with water in advance. The registry is refcounted (see
## WaterRippleRegistry.register()), so entering a second, overlapping WaterZone while
## already submerged is a no-op here -- only the true 0->1 transition sinks visuals and
## spawns a splash. The splash spawns at the token's XZ but this zone's own Y (the water
## surface), not the token's collision height, which sits somewhere in the SUBMERSION_DEPTH
## of water below it.
func _on_body_entered(body: Node3D) -> void:
	var first_entry := WaterRippleRegistry.register(body.get_instance_id(), body)
	if not first_entry:
		return
	_set_submerged(body, true)
	var p := body.global_position
	var splash := SplashBurst.create_at(Vector3(p.x, _surface_y(p), p.z), true)
	body.get_viewport().add_child(splash)
	AudioManager.play(&"splash_enter")


## Handle a token's collision shape exiting the water zone -- mirrors
## _on_body_entered(). Two guards: (1) the body may already be freed (e.g. deleted
## mid-drag) before this signal is processed, in which case there's nothing to read from
## it at all; (2) even when valid, Godot also emits body_exited when a body leaves the
## scene tree (not only when it leaves the detection volume), e.g. token deletion or
## level teardown while submerged -- in that case body.get_viewport() would be a
## viewport that's being torn down, so visual/audio side-effects are skipped. Both cases
## still unregister from WaterRippleRegistry so it doesn't leak an entry for a token
## that's gone. The registry is refcounted, so exiting one of several overlapping zones
## is also a no-op here unless this was the token's last active zone (true 1->0
## transition). The exit splash waits for the end of the frame (_splash_out): body_exited
## also fires from inside a removal (the table's teardown: the zone leaving, or the tokens
## leaving while the zone stays), where the viewport is busy and add_child() fails, and a
## token removed from the water should not splash at all.
func _on_body_exited(body: Node3D) -> void:
	if not is_instance_valid(body):
		return
	var fully_exited := WaterRippleRegistry.unregister(body.get_instance_id())
	if not fully_exited or not body.is_inside_tree():
		return
	_set_submerged(body, false)
	if _leaving_tree or not is_inside_tree():
		return
	_splash_out.call_deferred(body)


## The exit splash and its sound, once the frame's removals are done: only for a token that
## walked out, still in the world with this zone.
func _splash_out(body: Node3D) -> void:
	if not is_instance_valid(body) or not body.is_inside_tree() or not is_inside_tree():
		return
	if body.is_queued_for_deletion():
		return
	var p := body.global_position
	var splash := SplashBurst.create_at(Vector3(p.x, _surface_y(p), p.z), false)
	body.get_viewport().add_child(splash)
	AudioManager.play(&"splash_exit")


## Ask WaterRippleRegistry to push the latest submerged-token disturbance state onto
## the shared water material, at most once per frame across every live WaterZone and
## only when it changed -- see WaterRippleRegistry.flush_disturbances().
func _process(_delta: float) -> void:
	WaterRippleRegistry.flush_disturbances()
