class_name PaintedLook
extends PaintedLookBase

## The painted look as one level environment sees it: the scene host (PainterScene), the life in
## the air (PainterLife) and the surfaces (PainterSurfaces), behind the typed face
## LevelEnvironmentManager holds (PaintedLookBase). The manager makes one by path on its first
## Painted draw, once the warm-up is ready, and keeps it for its own lifetime. The scene host is
## made with it; the life is made beside the WorldEnvironment when the manager asks (and freed with
## that world, so every life call checks it is still there); the surfaces on the first attach.
## Each method forwards to one of them and adds no state or defaults of its own; the ground's two
## turn the map's dry depth into the valley air's relief by the scene host's rule (relief_of), and
## take and release switch the shared light pools (LightPoolField) on and off with the look, on
## only under an enclosed mood (pools_read).

## The scene host, made with this face.
var scene := PainterScene.new()
## The life in the air, null until make_life (and freed with the world it was added to).
var life: PainterLife = null
## The surfaces, null until the first attach_surfaces.
var surfaces: PainterSurfaces = null


func take(
	env: Environment, sun: DirectionalLight3D, sheet_id: String, mood: String, elevation: float
) -> bool:
	var taken := scene.take(env, sun, sheet_id, mood, elevation)
	LightPoolField.shared().set_active(pools_read(scene.is_active(), sheet_id, mood))
	return taken


## Whether a painted board reads the light pools: only under an enclosed mood. Pure.
static func pools_read(painted: bool, sheet_id: String, mood: String) -> bool:
	return painted and PainterSheet.is_enclosed(PainterSheet.load_sheet(sheet_id), mood)


func release() -> void:
	scene.release()
	LightPoolField.shared().set_active(false)


func release_env() -> void:
	scene.release_env()


func release_sun() -> void:
	scene.release_sun()


func is_active() -> bool:
	return scene.is_active()


func hold_ground(ground: Vector2, dry_depth: float) -> void:
	scene.ground = ground
	scene.relief = PainterScene.relief_of(ground, dry_depth)


func set_ground(span: Vector2, eased: bool, dry_depth: float) -> void:
	scene.set_ground(span, eased, PainterScene.relief_of(span, dry_depth))


func air() -> CompositorEffect:
	return scene.air


func key_weight() -> float:
	return scene.key_weight


func has_life() -> bool:
	return is_instance_valid(life)


func make_life(parent: Node, map_bounds: AABB, span: Vector2) -> void:
	life = PainterLife.new()
	parent.add_child(life)
	life.place(map_bounds, span)


func place_life(map_bounds: AABB, span: Vector2) -> void:
	if is_instance_valid(life):
		life.place(map_bounds, span)


func draw_life(sheet_id: String, mood: String, elevation: float, morning: bool) -> void:
	if is_instance_valid(life):
		life.draw(sheet_id, mood, elevation, morning)


func hide_life() -> void:
	if is_instance_valid(life):
		life.visible = false


func attach_surfaces(manager: Object, map_container: Node3D) -> void:
	if surfaces == null:
		surfaces = PainterSurfaces.new()
	surfaces.attach(manager, map_container)
