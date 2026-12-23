@abstract class_name PaintedLookBase
extends RefCounted

## What a level's environment asks of the painted look (docs/systems/painter.md). The look is three
## objects with one lifetime: the scene host that takes the Environment and the sun (PainterScene),
## the life in the air beside the WorldEnvironment (PainterLife) and the surfaces that repaint the
## map (PainterSurfaces). LevelEnvironmentManager loads with every level, Classic ones included, and
## makes the painter side (PaintedLook) by path on the first Painted draw, so it holds it as this
## base: every call is typed and documented here, and nothing the manager names reaches the look's
## own scripts (docs/systems/lazy_loading.md, the seam base pattern). The warm-up that must finish
## before this is made has its own face, PaintedWarmupBase. This script names no script of
## painter/: the painter's own types appear as built-in ones, each with a comment naming the real
## one (test_boot_graph.gd walks the manager's names).

# --- The scene host: the light, the sky and the valley air ---

## Takes the Environment and the sun for the look (`sheet_id`, `mood`) at the level sun's
## `elevation`, saving what it changes; true when it took them (PainterScene.take).
@abstract func take(
	env: Environment, sun: DirectionalLight3D, sheet_id: String, mood: String, elevation: float
) -> bool

## Restores the Environment and the sun to what take found.
@abstract func release() -> void

## Restores the Environment only, before a Classic write to it.
@abstract func release_env() -> void

## Restores the sun only, before a Classic write to it.
@abstract func release_sun() -> void

## Whether the look holds the Environment or the sun.
@abstract func is_active() -> bool

## The map's ground range and its dry ground's depth (MapViewFit.dry_depth: meters, below 0 for
## none) the next take settles the valley air in; the look turns the depth into the air's relief.
@abstract func hold_ground(ground: Vector2, dry_depth: float) -> void

## Moves the valley air to a new ground range and the relief of `dry_depth` (as hold_ground),
## eased over a short time after an edit (`eased`) or at once after a fit (PainterScene.set_ground).
@abstract func set_ground(span: Vector2, eased: bool, dry_depth: float) -> void

## The air pass (a PainterAir) the manager puts in the WorldEnvironment's compositor, null until
## the valley air first draws.
@abstract func air() -> CompositorEffect

## The published sun's weight while the key is aimed away from the level's sun, -1 otherwise.
@abstract func key_weight() -> float

## Sets the active procedural skybox style preset (RenderStyle.SKY_STYLES).
@abstract func set_sky_style(style_id: String) -> void

## Sets the active weather dictionary (rain/snow/wind) driving skybox clouds and storm darkness.
@abstract func set_weather(weather: Dictionary) -> void

# --- The life in the air: motes in the sun, mist on the water ---

## Whether the life exists and is not freed (it is freed with the world it was added to).
@abstract func has_life() -> bool

## Makes the life as a child of `parent` and places it over `map_bounds` and the ground `span`.
@abstract func make_life(parent: Node, map_bounds: AABB, span: Vector2) -> void

## Places the life over `map_bounds` and the ground `span`, when it exists.
@abstract func place_life(map_bounds: AABB, span: Vector2) -> void

## Draws the life for the look at the sun's `elevation`, a morning's mist when `morning`, when it
## exists (PainterLife.draw).
@abstract func draw_life(sheet_id: String, mood: String, elevation: float, morning: bool) -> void

## Hides the life, when it exists.
@abstract func hide_life() -> void

# --- The surfaces: the map repainted ---

## Points the surfaces (made on the first call) at `map_container`; `manager` is the
## LevelEnvironmentManager whose painted_look_changed they follow.
@abstract func attach_surfaces(manager: Object, map_container: Node3D) -> void

## Sets the authoring-only GPU contour & slope overlay (0 off, 1 contours, 2 slope, 3 both).
@abstract func set_contour_overlay(mode: int, step_m: float = 1.5) -> void
