class_name FoliageDensityController
extends RefCounted

## Zoom-keyed thinning of ground cover: writes MultiMesh.visible_instance_count on the scatter
## chunks of ground cover (the wind category "grass": grass cards, sprig clumps, litter and
## flowers) so that, zoomed out, a share of them is not drawn.
##
## Why: the audit (docs/history/performance_log.md "Zoom-keyed ground thinning") found ground
## cover the
## largest foliage cost per instance (a card is a lit fragment, and a filled map draws three or
## four layers of them per pixel), that its cost follows the drawn instances almost linearly, and
## that zoomed out the canopy hides most of the ground the cards lie on while each card is
## smaller on screen. Thinning to two thirds at the far end (measured numbers in PERFORMANCE.md)
## costs less GPU there and nothing at the zoom the table is played at, where the ground cover
## is all visible at 1:1. A triangle budget would count triangles, which are not what foliage
## costs, and never engages on a reference map.
##
## No instance moves or fades: every chunk is shuffled at build (ScatterGlbUtils for a GLB's
## scatter, ScatterRows.instance_order for an authored map's, both deterministic and seeded by the
## chunk's name), so a prefix of it is a spatially even sample and a thinner draw keeps the
## instances of a fuller one. The same instances stay while the camera zooms (no shimmer); the
## fraction moves in 1/STEPS steps over six meters of camera size, so a step drops about three
## percent of the ground cover, scattered over every chunk at once, while the zoom itself moves.
##
## Only ground cover is thinned: trees, bushes, rocks and a structure's decor are drawn in full at
## every zoom. Flowers are ground cover here on purpose: a flower is about four ground cards of
## cost (352-400 triangles, three surfaces, the full shader), so thinning the cards alone saved
## only 0.07 ms at zoom 20 on the reference map.
##
## The fraction is one process-wide value, set by GroundThinner (the play scene's node) from the
## camera, and read by whoever sizes a chunk (AuthoredScatter when it builds one, apply() at
## load). The view's eye mode, a perspective camera at the ground, never thins.

## Camera size (Camera3D.size, the orthographic height in meters) up to which every instance
## is drawn: the home zoom of a 100 ft map is 13.85, and ground cover missing there would be
## visible at 1:1. A map whose home zoom is larger keeps its own home (keep_fraction's
## `full_until`).
const FULL_UNTIL_SIZE := 14.0
## The camera size at which the thinning reaches GROUND_KEEP for a map whose home is
## FULL_UNTIL_SIZE; the span scales with a larger home, so the ramp keeps its shape. It is also
## the default far end of the orbit zoom range.
const FLOOR_AT_SIZE := 20.0
## The share of ground cover still drawn at the far end of the ramp and beyond.
## Two thirds, a gentle thinning, which the 1 / STEPS quantization makes 21 / 32 = 0.656 at the
## far end.
const GROUND_KEEP := 2.0 / 3.0
## The fraction moves in steps of 1 / STEPS (1.0, 0.969, ... 0.656), so a zoom does not rewrite
## every chunk each frame.
const STEPS := 32
## Group of the ground-cover chunks that have been sized, so the thinner finds them without
## walking the tree.
const GROUP := &"ground_cover_chunk"
## Group of tiny ground-cover chunks (pebbles, wildflowers, litter, sprigs, small ferns) hidden
## past OVERVIEW_TINY_HIDE_M so wide overviews submit zero sub-pixel draw calls for them.
const TINY_GROUP := &"tiny_ground_cover_chunk"
## Group joined by PainterDabs' holder node so overview zoom hides sub-pixel 0.25 m contact dabs
## without coupling play code to painter classes (test_boot_graph).
const DABS_GROUP := &"painter_dabs_root"
## Group of non-tiny scatter solid MultiMesh chunks (rocks, boulders, stumps, logs) managed for
## overview shadow-caster gating (zero shadow draws past OVERVIEW_SOLID_SHADOW_M).
const SOLID_GROUP := &"overview_solid_chunk"
## Group of small/low non-prop scatter solid chunks (medium rocks, stone clusters, stumps, logs;
## height <= 0.80 m) hidden past OVERVIEW_SMALL_SOLID_HIDE_M while landmark boulders stay visible.
const SMALL_SOLID_GROUP := &"small_overview_solid_chunk"
const MULTIMESH_SUFFIX := "_MultiMesh"
const _META_GROUND := &"is_ground_cover_chunk"
const _META_TINY := &"is_tiny_ground_cover_chunk"
const _META_SOLID := &"is_overview_solid_chunk"
const _META_SMALL_SOLID := &"is_small_overview_solid_chunk"
const _META_ORIG_SHADOW := &"overview_orig_cast_shadow"
## Overview zoom band (vertical view span in meters, orthographic Camera3D.size or
## PerspectiveOrbitView equivalent height): below OVERVIEW_GRASS_START_M normal tabletop zoom keeps
## the GROUND_KEEP (21/32) floor unchanged; between START and END grass ramps smoothly to 0 and
## hides (`visible = false`) at OVERVIEW_GRASS_END_M with OVERVIEW_HYSTERESIS (6%) pullback.
const OVERVIEW_GRASS_START_M := 50.0
const OVERVIEW_GRASS_END_M := 130.0
const OVERVIEW_HYSTERESIS := 0.06
## Overview span (m) at which PainterDabs hides (restores below 65 * 0.94 = ~61.1 m).
const OVERVIEW_DABS_HIDE_M := 65.0
## Overview span (m) at which tiny ground-cover scatter hides (restores below 95 * 0.94 = ~89.3 m).
const OVERVIEW_TINY_HIDE_M := 95.0
## Overview span (m) at which low/small solid chunks drop directional shadow casting (restores
## below 85 * 0.94 = 79.9 m; 18-60 m tabletop stays 100% untouched).
const OVERVIEW_SMALL_SOLID_SHADOW_M := 85.0
## Overview span (m) at which all scatter solid chunks drop directional shadow casting and
## non-prop low/small solids hide (restores below 140 * 0.94 = 131.6 m; boulders stay visible).
const OVERVIEW_SOLID_SHADOW_M := 140.0
const OVERVIEW_SMALL_SOLID_HIDE_M := 140.0

## The share of ground cover drawn now (1.0 = all, 0.0 = overview-culled). Process-wide: one
## camera looks at one map.
static var fraction: float = 1.0
## Whether tiny ground-cover chunks are currently hidden by overview culling.
static var tiny_cover_hidden: bool = false
## Whether PainterDabs root nodes are currently hidden by overview culling.
static var dabs_hidden: bool = false
## Whether small/low solid chunks have overview shadow casting disabled (>= 85 m, 6% hysteresis).
static var small_solid_shadows_off: bool = false
## Whether all scatter solid chunks have overview shadow casting disabled (>= 140 m, 6% hysteresis).
static var all_solid_shadows_off: bool = false
## Whether non-prop small/low solid chunks are hidden at overview (>= 140 m, 6% hysteresis).
static var small_solids_hidden: bool = false


## Resets process-wide thinning and overview-culling state (tests and PainterStateReset).
static func reset() -> void:
	fraction = 1.0
	tiny_cover_hidden = false
	dabs_hidden = false
	small_solid_shadows_off = false
	all_solid_shadows_off = false
	small_solids_hidden = false


## The share of ground cover to draw at orthographic camera `camera_size`, `full_until` being
## the size up to which all of it is drawn (at least FULL_UNTIL_SIZE). 1.0 up to it, GROUND_KEEP
## from `full_until` times FLOOR_AT_SIZE / FULL_UNTIL_SIZE, a smoothstep between, quantized to
## 1 / STEPS.
static func keep_fraction(camera_size: float, full_until: float = FULL_UNTIL_SIZE) -> float:
	var start := maxf(full_until, FULL_UNTIL_SIZE)
	var span := start * (FLOOR_AT_SIZE / FULL_UNTIL_SIZE - 1.0)
	var t := clampf((camera_size - start) / span, 0.0, 1.0)
	var eased := t * t * (3.0 - 2.0 * t)
	return snappedf(lerpf(1.0, GROUND_KEEP, eased), 1.0 / STEPS)


## Schmitt-trigger hide decision at `span_m` with `hysteresis` fractional pullback (default 6%):
## hides at `span_m >= hide_at_m` and restores below `hide_at_m * (1.0 - hysteresis)`. Pure.
static func hysteresis_hidden(
	span_m: float, currently_hidden: bool, hide_at_m: float, hysteresis: float = OVERVIEW_HYSTERESIS
) -> bool:
	if currently_hidden:
		return span_m >= hide_at_m * (1.0 - hysteresis)
	return span_m >= hide_at_m


## Stateless overview grass keep curve: identical to keep_fraction() up to OVERVIEW_GRASS_START_M,
## then ramps smoothly in 1 / STEPS increments down to 1 / STEPS before hitting 0.0 at
## OVERVIEW_GRASS_END_M.
static func _raw_overview_grass_keep(span_m: float, full_until: float = FULL_UNTIL_SIZE) -> float:
	var base := keep_fraction(span_m, full_until)
	if span_m <= OVERVIEW_GRASS_START_M:
		return base
	if span_m >= OVERVIEW_GRASS_END_M:
		return 0.0
	var t := clampf(
		(span_m - OVERVIEW_GRASS_START_M) / (OVERVIEW_GRASS_END_M - OVERVIEW_GRASS_START_M),
		0.0,
		1.0
	)
	var eased := t * t * (3.0 - 2.0 * t)
	var step := 1.0 / STEPS
	return maxf(snappedf(lerpf(base, 0.0, eased), step), step)


## Overview-aware grass keep fraction with 6% hysteresis (OVERVIEW_HYSTERESIS) across the overview
## ramp (OVERVIEW_GRASS_START_M .. OVERVIEW_GRASS_END_M). Pass `current_keep < 0.0` for the
## stateless curve, or the live `fraction` during zoom to prevent boundary flicker.
static func overview_keep_fraction(
	span_m: float, full_until: float = FULL_UNTIL_SIZE, current_keep: float = -1.0
) -> float:
	var out_keep := _raw_overview_grass_keep(span_m, full_until)
	if current_keep < 0.0 or out_keep <= current_keep:
		return out_keep
	var base_here := keep_fraction(span_m, full_until)
	if span_m <= OVERVIEW_GRASS_START_M and current_keep >= base_here:
		return base_here
	var shifted_span := span_m / (1.0 - OVERVIEW_HYSTERESIS)
	if shifted_span <= OVERVIEW_GRASS_START_M:
		return base_here
	var in_keep := _raw_overview_grass_keep(shifted_span, full_until)
	return maxf(in_keep, current_keep)


## Vertical world span (m) of a perspective tabletop camera at `distance_m` with vertical FOV
## `fov_deg` (inverse of PerspectiveOrbitView.distance_for_size). Pure.
static func perspective_span_for_distance(distance_m: float, fov_deg: float) -> float:
	if distance_m <= 0.0:
		return 0.0
	return 2.0 * distance_m * tan(deg_to_rad(clampf(fov_deg, 1.0, 179.0)) * 0.5)


## Active vertical view span (m) driving overview culling for `camera`: orthographic Camera3D.size,
## PerspectiveOrbitView's mirrored equivalent view height (camera.size), or 0.0 for street-level
## EyeView (which never thins or culls).
static func effective_camera_span(camera: Camera3D) -> float:
	if camera == null or CameraRig.is_street_perspective(camera):
		return 0.0
	return maxf(camera.size, 0.0)


## How many of `count` instances of a ground-cover chunk are drawn at `keep`: 0 when overview
## culled (`keep <= 0.0`), all when `keep >= 1.0`, else ceil(count * keep) (at least 1).
static func thinned_count(count: int, keep: float) -> int:
	if count <= 0 or keep <= 0.0:
		return 0
	if keep >= 1.0:
		return count
	return clampi(ceili(float(count) * keep), 1, count)


## True for a scatter chunk of ground cover: named like a chunk (`<species>_MultiMesh...`, which
## a structure's decor is not) and of the wind category "grass" (grass cards, sprig clumps, litter
## and flowers; trees, bushes and rocks are not). Cached on the node.
static func is_ground(chunk: MultiMeshInstance3D) -> bool:
	if chunk.has_meta(_META_GROUND):
		return chunk.get_meta(_META_GROUND)
	if chunk.multimesh == null or chunk.multimesh.mesh == null:
		return false
	var ground := (
		String(chunk.name).contains(MULTIMESH_SUFFIX)
		and String(chunk.get_meta("wind_foliage_category", "")) == "grass"
	)
	chunk.set_meta(_META_GROUND, ground)
	return ground


## True for a tiny non-structural ground-cover scatter chunk (pebbles, wildflowers, litter,
## sprigs, small ferns). AuthoredScatter caches _META_TINY from the species' original mesh before
## PainterGrassMarks can swap multimesh.mesh; GLB scatter chunks fall back to mesh AABB + name.
static func is_tiny_ground_cover(chunk: MultiMeshInstance3D) -> bool:
	if chunk.has_meta(_META_TINY):
		return bool(chunk.get_meta(_META_TINY))
	if chunk.multimesh == null or chunk.multimesh.mesh == null:
		return false
	var node_name := String(chunk.name)
	if not node_name.contains(MULTIMESH_SUFFIX):
		chunk.set_meta(_META_TINY, false)
		return false
	var cat := String(chunk.get_meta("wind_foliage_category", ""))
	var aabb := chunk.multimesh.mesh.get_aabb()
	var height := maxf(aabb.size.y, 0.0)
	var footprint := maxf(aabb.size.x, aabb.size.z)
	var tiny := ScatterChunker.is_tiny_ground_cover(cat, height, footprint, false, node_name)
	chunk.set_meta(_META_TINY, tiny)
	return tiny


## True for a non-tiny non-wind scatter solid chunk (boulders, medium rocks, stone clusters,
## stumps, logs). Cached on the node.
static func is_scatter_solid(chunk: MultiMeshInstance3D) -> bool:
	if chunk.has_meta(_META_SOLID):
		return bool(chunk.get_meta(_META_SOLID))
	if chunk.multimesh == null or chunk.multimesh.mesh == null:
		return false
	var node_name := String(chunk.name)
	if not node_name.contains(MULTIMESH_SUFFIX):
		chunk.set_meta(_META_SOLID, false)
		return false
	var cat := String(chunk.get_meta("wind_foliage_category", ""))
	var aabb := chunk.multimesh.mesh.get_aabb()
	var solid := ScatterChunker.is_scatter_solid(
		cat, maxf(aabb.size.y, 0.0), maxf(aabb.size.x, aabb.size.z), node_name
	)
	chunk.set_meta(_META_SOLID, solid)
	return solid


## True for a low/small non-tiny scatter solid chunk (height <= 0.80 m: medium rocks, stone
## clusters, stumps, fallen logs). Cached on the node.
static func is_small_overview_solid(chunk: MultiMeshInstance3D) -> bool:
	if chunk.has_meta(_META_SMALL_SOLID):
		return bool(chunk.get_meta(_META_SMALL_SOLID))
	if not is_scatter_solid(chunk) or chunk.multimesh == null or chunk.multimesh.mesh == null:
		chunk.set_meta(_META_SMALL_SOLID, false)
		return false
	var node_name := String(chunk.name)
	var cat := String(chunk.get_meta("wind_foliage_category", ""))
	var aabb := chunk.multimesh.mesh.get_aabb()
	var small := ScatterChunker.is_small_overview_solid(
		cat, maxf(aabb.size.y, 0.0), maxf(aabb.size.x, aabb.size.z), node_name
	)
	chunk.set_meta(_META_SMALL_SOLID, small)
	return small


## Single conflict-free visibility rule combining tiny-cover hide and grass overview 0-cutoff.
static func _chunk_should_be_visible(chunk: MultiMeshInstance3D) -> bool:
	if is_tiny_ground_cover(chunk) and tiny_cover_hidden:
		return false
	if is_ground(chunk) and fraction <= 0.0:
		return false
	return true


static func _solid_want_shadow(
	chunk: MultiMeshInstance3D
) -> GeometryInstance3D.ShadowCastingSetting:
	var orig := int(chunk.get_meta(_META_ORIG_SHADOW, chunk.cast_shadow))
	if all_solid_shadows_off:
		return GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if small_solid_shadows_off and is_small_overview_solid(chunk):
		return GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return orig as GeometryInstance3D.ShadowCastingSetting


static func _is_hand_placed_prop(chunk: MultiMeshInstance3D) -> bool:
	var p := chunk.get_parent()
	return p != null and p.name == "AuthoredProps"


## The visible_instance_count `chunk` should have now: all of its instances, except a
## ground-cover chunk at the current fraction. A ground chunk joins GROUP here.
static func visible_count(chunk: MultiMeshInstance3D) -> int:
	var count := chunk.multimesh.instance_count
	if not is_ground(chunk):
		return count
	if not chunk.is_in_group(GROUP):
		chunk.add_to_group(GROUP)
	return thinned_count(count, fraction)


## Registers `chunk` in its density/overview groups, ensures cast_shadow = OFF on tiny ground
## cover, applies visible_instance_count, solid shadow gating and overview visibility, and returns
## the visible count.
static func size_chunk(chunk: MultiMeshInstance3D) -> int:
	var mm := chunk.multimesh
	if mm == null:
		return 0
	var tiny := is_tiny_ground_cover(chunk)
	if tiny:
		if not chunk.is_in_group(TINY_GROUP):
			chunk.add_to_group(TINY_GROUP)
		if chunk.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	elif is_scatter_solid(chunk):
		if not chunk.has_meta(_META_ORIG_SHADOW):
			chunk.set_meta(_META_ORIG_SHADOW, int(chunk.cast_shadow))
		if not chunk.is_in_group(SOLID_GROUP):
			chunk.add_to_group(SOLID_GROUP)
		var small_solid := is_small_overview_solid(chunk) and not _is_hand_placed_prop(chunk)
		if small_solid and not chunk.is_in_group(SMALL_SOLID_GROUP):
			chunk.add_to_group(SMALL_SOLID_GROUP)
		var want_sh := _solid_want_shadow(chunk)
		if chunk.cast_shadow != want_sh:
			chunk.cast_shadow = want_sh
		if small_solid:
			chunk.visible = not small_solids_hidden
	var count := visible_count(chunk)
	mm.visible_instance_count = count
	if is_ground(chunk) or tiny:
		chunk.visible = _chunk_should_be_visible(chunk)
	return count


## Sizes every scatter chunk under `map_root` (the load-time pass: every node carrying the
## "wind_foliage_category" meta, deny-listed rocks included) and returns the ground chunks.
static func apply(map_root: Node) -> int:
	var ground := 0
	for child in map_root.get_children():
		if child is MultiMeshInstance3D and child.has_meta("wind_foliage_category"):
			var chunk := child as MultiMeshInstance3D
			if chunk.multimesh != null:
				size_chunk(chunk)
				if is_ground(chunk):
					ground += 1
		ground += apply(child)
	return ground


## Moves the fraction to `keep` and re-sizes every ground chunk whose visible count or overview
## visibility changes; returns how many it wrote. Does nothing when it is already there.
static func set_fraction(tree: SceneTree, keep: float) -> int:
	if is_equal_approx(keep, fraction):
		return 0
	fraction = keep
	var written := 0
	for node in tree.get_nodes_in_group(GROUP):
		var chunk := node as MultiMeshInstance3D
		if chunk == null:
			continue
		var mm := chunk.multimesh
		if mm == null:
			continue
		var want := thinned_count(mm.instance_count, keep)
		var want_vis := _chunk_should_be_visible(chunk)
		var changed := false
		if mm.visible_instance_count != want:
			mm.visible_instance_count = want
			changed = true
		if chunk.visible != want_vis:
			chunk.visible = want_vis
			changed = true
		if changed:
			written += 1
	return written


## Toggles overview hiding on all tiny ground-cover MultiMesh chunks; returns nodes updated.
static func set_tiny_cover_hidden(tree: SceneTree, hidden: bool) -> int:
	if hidden == tiny_cover_hidden:
		return 0
	tiny_cover_hidden = hidden
	var written := 0
	for node in tree.get_nodes_in_group(TINY_GROUP):
		var chunk := node as MultiMeshInstance3D
		if chunk == null:
			continue
		var want_vis := _chunk_should_be_visible(chunk)
		if chunk.visible != want_vis:
			chunk.visible = want_vis
			written += 1
	return written


## Toggles overview hiding on all PainterDabs holder nodes (DABS_GROUP); returns nodes updated.
static func set_dabs_hidden(tree: SceneTree, hidden: bool) -> int:
	dabs_hidden = hidden
	var written := 0
	var want_vis := not hidden
	for node in tree.get_nodes_in_group(DABS_GROUP):
		var root := node as Node3D
		if root != null and root.visible != want_vis:
			root.visible = want_vis
			written += 1
	return written


## Toggles overview shadow-caster gating on scatter solid chunks (SOLID_GROUP); returns nodes
## updated.
static func set_solid_shadow_gating(tree: SceneTree, drop_small: bool, drop_all: bool) -> int:
	if drop_small == small_solid_shadows_off and drop_all == all_solid_shadows_off:
		return 0
	small_solid_shadows_off = drop_small
	all_solid_shadows_off = drop_all
	var written := 0
	for node in tree.get_nodes_in_group(SOLID_GROUP):
		var chunk := node as MultiMeshInstance3D
		if chunk == null:
			continue
		var want_sh := _solid_want_shadow(chunk)
		if chunk.cast_shadow != want_sh:
			chunk.cast_shadow = want_sh
			written += 1
	return written


## Toggles overview hiding on non-prop low/small solid chunks (SMALL_SOLID_GROUP); returns nodes
## updated.
static func set_small_solids_hidden(tree: SceneTree, hidden: bool) -> int:
	if hidden == small_solids_hidden:
		return 0
	small_solids_hidden = hidden
	var written := 0
	var want_vis := not hidden
	for node in tree.get_nodes_in_group(SMALL_SOLID_GROUP):
		var chunk := node as MultiMeshInstance3D
		if chunk != null and chunk.visible != want_vis:
			chunk.visible = want_vis
			written += 1
	return written


## Updates grass thinning, tiny ground-cover overview hiding, PainterDabs overview hiding, and
## scatter solid shadow/visibility overview gating from camera vertical view span `span_m`
## (<= 0.0 for street-level EyeView restores 100% visibility and shadows).
static func update_camera_span(
	tree: SceneTree, span_m: float, full_until: float = FULL_UNTIL_SIZE
) -> int:
	if span_m <= 0.0:
		return (
			set_tiny_cover_hidden(tree, false)
			+ set_fraction(tree, 1.0)
			+ set_dabs_hidden(tree, false)
			+ set_solid_shadow_gating(tree, false, false)
			+ set_small_solids_hidden(tree, false)
		)
	var next_tiny := hysteresis_hidden(span_m, tiny_cover_hidden, OVERVIEW_TINY_HIDE_M)
	var next_keep := overview_keep_fraction(span_m, full_until, fraction)
	var next_dabs := hysteresis_hidden(span_m, dabs_hidden, OVERVIEW_DABS_HIDE_M)
	var next_small_sh := hysteresis_hidden(
		span_m, small_solid_shadows_off, OVERVIEW_SMALL_SOLID_SHADOW_M
	)
	var next_all_sh := hysteresis_hidden(span_m, all_solid_shadows_off, OVERVIEW_SOLID_SHADOW_M)
	var next_small_hide := hysteresis_hidden(
		span_m, small_solids_hidden, OVERVIEW_SMALL_SOLID_HIDE_M
	)
	return (
		set_tiny_cover_hidden(tree, next_tiny)
		+ set_fraction(tree, next_keep)
		+ set_dabs_hidden(tree, next_dabs)
		+ set_solid_shadow_gating(tree, next_small_sh, next_all_sh)
		+ set_small_solids_hidden(tree, next_small_hide)
	)
