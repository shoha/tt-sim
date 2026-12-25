class_name PainterSolidsShadow
extends RefCounted

## Tactical-zoom shadow-caster gate for non-prop low/small scatter solid chunks (medium rocks,
## stone clusters, stumps, fallen logs; height <= 0.80 m) on large maps (>= 250 m).
##
## At tabletop 18 m, 100% of small solid shadows stay active. Past
## TACTICAL_SMALL_SOLID_SHADOW_ENTER_M (48 m, 6% hysteresis -> 45.12 m), small solids become
## sub-pixel ground clutter in the shadow map while accounting for nearly half of all Forward+
## shadow draw calls (967 of 2,003 at 60 m). Gating their shadow casting while keeping landmark
## boulders (> 0.80 m) and hand-placed AuthoredProps untouched slashes tactical shadow draw calls
## without changing tabletop quality.

const TACTICAL_SMALL_SOLID_SHADOW_ENTER_M := 48.0
const TACTICAL_HYSTERESIS := 0.06
const TACTICAL_SMALL_SOLID_SHADOW_EXIT_M := (
	TACTICAL_SMALL_SOLID_SHADOW_ENTER_M * (1.0 - TACTICAL_HYSTERESIS)
)
const SMALL_SOLID_GROUP := &"small_overview_solid_chunk"
const _META_ORIG_SHADOW := &"overview_orig_cast_shadow"
const _FDC_PATH := "res://scenes/states/playing/foliage_density_controller.gd"

## Whether tactical small-solid shadow gating is currently active.
var active := false
var _last_fdc_small_off := false


## Pure hysteresis predicate: true on large maps (>= 250 m) with an orthographic camera at
## >= 48 m (exiting cleanly below 45.12 m); always false during fades or perspective views.
static func should_gate_small_solids(
	map_extent_m: float, camera: Camera3D, was_active: bool, fade_active: bool = false
) -> bool:
	if fade_active or map_extent_m < ShadowCascades.OVERVIEW_LARGE_MAP_MIN_M:
		return false
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if was_active:
		return camera.size > TACTICAL_SMALL_SOLID_SHADOW_EXIT_M
	return camera.size >= TACTICAL_SMALL_SOLID_SHADOW_ENTER_M


## True when camera zoom, fade state, or FoliageDensityController overview transitions require
## an update pass.
func needs_update(map_extent_m: float, camera: Camera3D, fade_active: bool = false) -> bool:
	var want := should_gate_small_solids(map_extent_m, camera, active, fade_active)
	if want != active:
		return true
	if want and _fdc_small_off() != _last_fdc_small_off:
		return true
	return false


## Applies or restores tactical small-solid shadow gating across SMALL_SOLID_GROUP. Pass
## `force = true` after non-fading scatter rebuilds (undo/redo) so newly built chunks re-gate.
## Returns how many MultiMeshInstance3D nodes changed `cast_shadow`.
func update(
	tree: SceneTree,
	map_extent_m: float,
	camera: Camera3D,
	fade_active: bool = false,
	force: bool = false
) -> int:
	var want := should_gate_small_solids(map_extent_m, camera, active, fade_active)
	var fdc_small := _fdc_small_off()
	if not force and want == active and (not want or fdc_small == _last_fdc_small_off):
		return 0
	active = want
	_last_fdc_small_off = fdc_small
	if tree == null:
		return 0
	var written := 0
	if want:
		for node in tree.get_nodes_in_group(SMALL_SOLID_GROUP):
			var chunk := node as MultiMeshInstance3D
			if chunk == null or not is_instance_valid(chunk):
				continue
			if not chunk.has_meta(_META_ORIG_SHADOW):
				chunk.set_meta(_META_ORIG_SHADOW, int(chunk.cast_shadow))
			if chunk.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				written += 1
		return written
	var fdc_blocked := fdc_small or _fdc_all_off()
	if fdc_blocked:
		return 0
	for node in tree.get_nodes_in_group(SMALL_SOLID_GROUP):
		var chunk := node as MultiMeshInstance3D
		if chunk == null or not is_instance_valid(chunk):
			continue
		var orig := (
			int(chunk.get_meta(_META_ORIG_SHADOW))
			if chunk.has_meta(_META_ORIG_SHADOW)
			else int(chunk.cast_shadow)
		)
		var want_sh := orig as GeometryInstance3D.ShadowCastingSetting
		if chunk.cast_shadow != want_sh:
			chunk.cast_shadow = want_sh
			written += 1
	return written


## Restores any tactically gated small solids cleanly on map release.
func release(tree: SceneTree) -> int:
	if not active:
		return 0
	return update(tree, 0.0, null, false)


static func _fdc_small_off() -> bool:
	if not ResourceLoader.has_cached(_FDC_PATH):
		return false
	var fdc: Variant = load(_FDC_PATH)
	return bool(fdc.get("small_solid_shadows_off")) if fdc != null else false


static func _fdc_all_off() -> bool:
	if not ResourceLoader.has_cached(_FDC_PATH):
		return false
	var fdc: Variant = load(_FDC_PATH)
	return bool(fdc.get("all_solid_shadows_off")) if fdc != null else false
