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
## only under an enclosed mood (pools_read), whose room palette take publishes.

## The sheet roles of the light pools' room palette, in step order (shade, middle, lit, core).
const PALETTE_ROLES: Array[String] = ["pool-shade", "pool-mid", "pool-lit", "pool-core"]

## The scene host, made with this face.
var scene := PainterScene.new()
## The life in the air, null until make_life (and freed with the world it was added to).
var life: PainterLife = null
## The surfaces, null until the first attach_surfaces.
var surfaces: PainterSurfaces = null
var _weather: Dictionary = {}


func take(
	env: Environment, sun: DirectionalLight3D, sheet_id: String, mood: String, elevation: float
) -> bool:
	var taken := scene.take(env, sun, sheet_id, mood, elevation)
	var field := LightPoolField.shared()
	if pools_read(scene.is_active(), sheet_id, mood):
		field.set_palette(palette_of(PainterSheet.load_sheet(sheet_id), mood))
		field.set_mode(LightPoolField.Mode.ENCLOSED)
	else:
		var out_strength := outdoor_pool_strength(scene.is_active(), sheet_id, mood, elevation)
		if out_strength > 0.001:
			var pinned := (
				PainterLife.clock_override >= 0.0 or (Wind != null and Wind.is_clock_pinned())
			)
			var pinned_t := (
				PainterLife.clock_override
				if PainterLife.clock_override >= 0.0
				else (Wind.clock() if Wind != null and pinned else 0.0)
			)
			field.set_mode(LightPoolField.Mode.OUTDOOR, out_strength, pinned, pinned_t)
		else:
			field.set_mode(LightPoolField.Mode.OFF)
	return taken


## The room palette of `mood` in the compiled sheet `compiled`, as LightPoolField.set_palette
## takes it (sRGB): the PALETTE_ROLES tones, each a Vector4 whose xyz is the colour; the shade's w
## is pool-own-hue. Empty for an empty sheet. Pure.
static func palette_of(compiled: Dictionary, mood: String) -> Array[Vector4]:
	var out: Array[Vector4] = []
	if compiled.is_empty():
		return out
	var el := PainterSheet.clock_elevation(compiled, mood, 50.0)
	for role in PALETTE_ROLES:
		var c := PainterSheet.tone(compiled, mood, role, el)
		out.append(Vector4(c.r, c.g, c.b, 0.0))
	out[0].w = clampf(PainterSheet.number(compiled, mood, "pool-own-hue", el), 0.0, 1.0)
	return out


## Whether a painted board reads enclosed room-repaint light pools (Mode.ENCLOSED). Pure.
static func pools_read(painted: bool, sheet_id: String, mood: String) -> bool:
	return painted and PainterSheet.is_enclosed(PainterSheet.load_sheet(sheet_id), mood)


## Open-sky dusk/night additive warm-lift pool strength (0..1) for `mood` of `sheet_id` at sun
## `elevation` degrees: 0 for Classic, enclosed/held moods, and bright daytime; smoothly rises
## through dusk to 1.0 at night via LightPoolField.outdoor_weight_for_sun(). Pure.
static func outdoor_pool_strength(
	painted: bool, sheet_id: String, mood: String, elevation: float
) -> float:
	if not painted:
		return 0.0
	var sheet := PainterSheet.load_sheet(sheet_id)
	if sheet.is_empty() or not sheet.has(mood) or PainterSheet.is_still(sheet, mood):
		return 0.0
	var high := smoothstep(0.0, FoliageLight.SUN_HIGH, sin(deg_to_rad(maxf(elevation, 0.0))))
	var energy := clampf(float(PainterSheet.number(sheet, mood, "sun-energy", elevation)), 0.0, 1.0)
	return LightPoolField.outdoor_weight_for_sun(energy * high)


func release() -> void:
	scene.release()
	LightPoolField.shared().set_mode(LightPoolField.Mode.OFF)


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


func set_sky_style(style_id: String) -> void:
	scene.set_sky_style(style_id)


func set_weather(weather: Dictionary) -> void:
	_weather = weather.duplicate()
	scene.set_weather(_weather)
	if surfaces != null:
		surfaces.set_weather(_weather)


func has_life() -> bool:
	return is_instance_valid(life)


func make_life(parent: Node, map_bounds: AABB, span: Vector2) -> void:
	scene.sync_shadow_bounds(map_bounds)
	if scene.air != null:
		scene.air.map_bounds = map_bounds
	life = PainterLife.new()
	parent.add_child(life)
	life.place(map_bounds, span)


func place_life(map_bounds: AABB, span: Vector2) -> void:
	scene.sync_shadow_bounds(map_bounds)
	if scene.air != null:
		scene.air.map_bounds = map_bounds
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
	surfaces.set_weather(_weather)
	surfaces.attach(manager, map_container)


func set_contour_overlay(mode: int, step_m: float = 1.5) -> void:
	if surfaces != null:
		surfaces.set_contour_overlay(mode, step_m)
