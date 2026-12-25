class_name ShadowCascades
extends RefCounted

## Shadow cascades: how the sun's shadow map is split over the view and whether neighboring
## splits blend (Settings > Graphics, beside Shadow quality; per player, never networked).
##
## The model. The sun draws its shadows into cascades, PSSM splits by view depth
## (LevelEnvironmentManager builds the sun with four). With blending on, the engine shades every
## lit pixel from two cascades and mixes them near each split, not only the pixels in a blend
## band, so blending costs a second filtered shadow lookup across the whole frame: about
## 0.45-0.5 ms of GPU at 1920x1080 on an RTX 3080, at the home view and at the eye. A single
## cascade (SHADOW_ORTHOGONAL) is one lookup with no split selection and a much cheaper shadow
## map at the eye, but its texels cover the whole shadow distance, so far shadows go soft and
## faint at wide zoom (docs/history/performance_log.md "Shadow cascades and foliage edges").
## Two splits
## instead of four was measured too and buys almost nothing (0.03 ms at home, 0.14 at the eye),
## so it is not offered.
##
## BLENDED is the default: the engine's default (off) drops a large share of the far trees'
## shadows at a low camera pitch and brings them back as the camera tilts, so tilting the view
## popped tree shadows in and out (on the wild valley the shadowed share of the frame went 5.2 %
## at pitch 21.6 to 9.3 % at 25, with block changes 3 to 5 times a pan step's; with blending it is
## 9.3 to 9.8 % and smooth; docs/lighting-and-environment.md).
## UNBLENDED drops the blend (pixel-identical at the home pose measured, but the tilt pop
## returns); SINGLE is the lowest tier, for slow GPUs.

## Four splits, blended: the sun as LevelEnvironmentManager builds it.
const BLENDED := 0
## Four splits, no blending between them.
const UNBLENDED := 1
## One cascade over the whole shadow distance.
const SINGLE := 2
## The Settings choices, in menu order (the item ids in settings_menu.tscn).
const CHOICES: Array[int] = [BLENDED, UNBLENDED, SINGLE]
## The choice for a player with no saved one.
const DEFAULT := BLENDED
## The settings file key, in the [graphics] section.
const KEY := "shadow_cascades"

## Minimum map horizontal extent (meters) before overview cascade scaling engages.
## Small and medium maps (< 250 m) keep the player's chosen cascades at every zoom.
const OVERVIEW_LARGE_MAP_MIN_M := 250.0
## Vertical tabletop span (meters) entering 2-split unblended overview shadows.
const OVERVIEW_WIDE_ENTER_M := 95.0
## Schmitt-trigger hysteresis ratio (6%) preventing shadow tier pop near thresholds.
const OVERVIEW_HYSTERESIS := 0.06
## Exit threshold from 2-split overview back to normal table cascades (89.3 m).
const OVERVIEW_WIDE_EXIT_M := OVERVIEW_WIDE_ENTER_M * (1.0 - OVERVIEW_HYSTERESIS)
## Vertical tabletop span (meters) entering single-cascade overview shadows.
const OVERVIEW_FAR_ENTER_M := 140.0
## Exit threshold from single-cascade overview back to 2-split (131.6 m).
const OVERVIEW_FAR_EXIT_M := OVERVIEW_FAR_ENTER_M * (1.0 - OVERVIEW_HYSTERESIS)
## Split 1 ratio in 2-split overview mode: 0.5 splits the visible map instead of placing split 1
## at 0.1 inside the empty air in front of the elevated orthographic camera.
const OVERVIEW_TWO_SPLIT_RATIO := 0.5
## Engine default split_1 restored whenever returning to 4-split table cascades.
const DEFAULT_SPLIT_1 := 0.1
## Minimum orthographic camera vertical span (meters) engaging single-cascade full-atlas
## (4096x4096) orthographic shadows on large maps (>= OVERVIEW_LARGE_MAP_MIN_M). Below
## TACTICAL_ORTHO_EXIT_M (macro miniature close-ups) full 4-split cascades remain active;
## perspective cameras (EyeView, PerspectiveOrbitView) always keep the player's cascade mode.
const TACTICAL_ORTHO_ENTER_M := 12.0
const TACTICAL_ORTHO_EXIT_M := TACTICAL_ORTHO_ENTER_M * (1.0 - OVERVIEW_HYSTERESIS)
## Metadata keys set on a DirectionalLight3D by PainterScene while a large Painted map is active.
const META_TACTICAL_EXTENT := &"shadow_tactical_map_extent_m"
const META_TACTICAL_ORTHO_ACTIVE := &"shadow_tactical_ortho_active"

## Overview cascade tiers:
##   TIER_TABLE: normal play/table zoom (player's ShadowCascades.current untouched)
##   TIER_WIDE_2SPLIT: wide overview (>= 95 m on >= 250 m maps) -> 2-split unblended
##   TIER_FAR_SINGLE: far/full overview (>= 140 m on >= 250 m maps) -> single orthogonal cascade
const TIER_TABLE := 0
const TIER_WIDE_2SPLIT := 1
const TIER_FAR_SINGLE := 2

## The applied choice. Root sets it from the settings file at startup, Settings sets it on
## Apply, and LevelEnvironmentManager reads it whenever it builds the sun.
static var current: int = DEFAULT


## [param choice] if it is one of CHOICES, else DEFAULT (a hand-edited or stale value).
static func sanitize(choice: int) -> int:
	return choice if CHOICES.has(choice) else DEFAULT


## The saved choice in a loaded settings file (DEFAULT when absent or not a known choice).
static func stored(config: ConfigFile) -> int:
	var value: Variant = config.get_value("graphics", KEY, DEFAULT)
	return sanitize(int(value)) if value is int or value is float else DEFAULT


## The DirectionalLight3D shadow mode for [param choice].
static func mode_for(choice: int) -> DirectionalLight3D.ShadowMode:
	if sanitize(choice) == SINGLE:
		return DirectionalLight3D.SHADOW_ORTHOGONAL
	return DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS


## Whether [param choice] blends neighboring splits.
static func blends(choice: int) -> bool:
	return sanitize(choice) == BLENDED


## Sets [param light]'s shadow mode and split blending for [param choice].
static func apply_to(light: DirectionalLight3D, choice: int) -> void:
	if light == null:
		return
	if light.has_meta(META_TACTICAL_ORTHO_ACTIVE):
		light.set_meta(META_TACTICAL_ORTHO_ACTIVE, false)
	light.directional_shadow_mode = mode_for(choice)
	light.directional_shadow_blend_splits = blends(choice)
	light.directional_shadow_split_1 = DEFAULT_SPLIT_1


## Records the active world map extent on [param light] so apply_overview_to() can engage
## full-atlas single-cascade orthographic shadows on large maps (>= OVERVIEW_LARGE_MAP_MIN_M).
static func mark_tactical_map(light: DirectionalLight3D, map_extent_m: float) -> void:
	if light == null:
		return
	if map_extent_m >= OVERVIEW_LARGE_MAP_MIN_M:
		light.set_meta(META_TACTICAL_EXTENT, map_extent_m)
	else:
		clear_tactical_map(light)


## Removes large-map tactical shadow metadata from [param light] on sun release or reload.
static func clear_tactical_map(light: DirectionalLight3D) -> void:
	if light == null:
		return
	if light.has_meta(META_TACTICAL_EXTENT):
		light.remove_meta(META_TACTICAL_EXTENT)
	if light.has_meta(META_TACTICAL_ORTHO_ACTIVE):
		light.remove_meta(META_TACTICAL_ORTHO_ACTIVE)


## Whether a large orthographic map view should use a single full-atlas (4096x4096) orthogonal
## shadow cascade instead of overlapping blended PSSM splits (6% hysteresis at 12.0 m / 11.28 m).
## Perspective cameras (EyeView, PerspectiveOrbitView) and maps < 250 m always return false. Pure.
static func should_use_single_ortho_cascade(
	map_extent_m: float, camera: Camera3D, was_active: bool
) -> bool:
	if map_extent_m < OVERVIEW_LARGE_MAP_MIN_M:
		return false
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if was_active:
		return camera.size > TACTICAL_ORTHO_EXIT_M
	return camera.size >= TACTICAL_ORTHO_ENTER_M


## Resolves the overview cascade tier from the map's largest horizontal extent `map_extent_m`,
## the tabletop vertical span `span_m`, and `previous_tier` using 6% hysteresis. Pure.
static func resolve_overview_tier(map_extent_m: float, span_m: float, previous_tier: int) -> int:
	if map_extent_m < OVERVIEW_LARGE_MAP_MIN_M:
		return TIER_TABLE
	if previous_tier >= TIER_FAR_SINGLE:
		if span_m > OVERVIEW_FAR_EXIT_M:
			return TIER_FAR_SINGLE
		return TIER_WIDE_2SPLIT if span_m > OVERVIEW_WIDE_EXIT_M else TIER_TABLE
	if previous_tier == TIER_WIDE_2SPLIT:
		if span_m >= OVERVIEW_FAR_ENTER_M:
			return TIER_FAR_SINGLE
		return TIER_WIDE_2SPLIT if span_m > OVERVIEW_WIDE_EXIT_M else TIER_TABLE
	if span_m >= OVERVIEW_FAR_ENTER_M:
		return TIER_FAR_SINGLE
	if span_m >= OVERVIEW_WIDE_ENTER_M:
		return TIER_WIDE_2SPLIT
	return TIER_TABLE


## DirectionalLight3D shadow mode for player `choice` under overview `tier` (never upgrades a
## player who selected SINGLE). Pure.
static func overview_mode_for(choice: int, tier: int) -> DirectionalLight3D.ShadowMode:
	if sanitize(choice) == SINGLE or tier >= TIER_FAR_SINGLE:
		return DirectionalLight3D.SHADOW_ORTHOGONAL
	if tier == TIER_WIDE_2SPLIT:
		return DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	return mode_for(choice)


## Whether neighboring splits blend for player `choice` under overview `tier`. Pure.
static func overview_blends(choice: int, tier: int) -> bool:
	if tier > TIER_TABLE:
		return false
	return blends(choice)


## Split 1 ratio for overview `tier` (restores DEFAULT_SPLIT_1 at TIER_TABLE). Pure.
static func overview_split_1(tier: int) -> float:
	return OVERVIEW_TWO_SPLIT_RATIO if tier == TIER_WIDE_2SPLIT else DEFAULT_SPLIT_1


## Applies player `choice` stepped down for overview `tier` to `light`, writing only properties
## that changed so per-frame calls are no-ops at rest. On large orthographic maps marked by
## PainterScene (META_TACTICAL_EXTENT >= 250 m, camera.size >= 12 m with 6% hysteresis), engages
## single full-atlas SHADOW_ORTHOGONAL so casters are never rendered 2x-2.7x across overlapping
## uniform-width orthographic PSSM splits.
static func apply_overview_to(light: DirectionalLight3D, choice: int, tier: int) -> void:
	if light == null:
		return
	var want_mode := overview_mode_for(choice, tier)
	var want_blend := overview_blends(choice, tier)
	var want_split1 := overview_split_1(tier)
	if light.has_meta(META_TACTICAL_EXTENT):
		var map_ext := float(light.get_meta(META_TACTICAL_EXTENT, 0.0))
		var vp := light.get_viewport()
		var cam := vp.get_camera_3d() if vp != null else null
		var was_active := (
			bool(light.get_meta(META_TACTICAL_ORTHO_ACTIVE))
			if light.has_meta(META_TACTICAL_ORTHO_ACTIVE)
			else false
		)
		var use_single := should_use_single_ortho_cascade(map_ext, cam, was_active)
		if use_single != was_active:
			light.set_meta(META_TACTICAL_ORTHO_ACTIVE, use_single)
		if use_single:
			want_mode = DirectionalLight3D.SHADOW_ORTHOGONAL
			want_blend = false
			want_split1 = DEFAULT_SPLIT_1
	if light.directional_shadow_mode != want_mode:
		light.directional_shadow_mode = want_mode
	if light.directional_shadow_blend_splits != want_blend:
		light.directional_shadow_blend_splits = want_blend
	if not is_equal_approx(light.directional_shadow_split_1, want_split1):
		light.directional_shadow_split_1 = want_split1


## Applies [param choice] to every DirectionalLight3D directly under [param world] (the sun lives
## there; LevelEnvironmentManager adds it to the world viewport). Returns how many.
static func apply_in(world: Node, choice: int) -> int:
	if world == null:
		return 0
	var count := 0
	for child in world.get_children():
		if child is DirectionalLight3D:
			apply_to(child as DirectionalLight3D, choice)
			count += 1
	return count
