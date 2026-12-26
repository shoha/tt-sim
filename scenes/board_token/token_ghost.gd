class_name TokenGhost
extends RefCounted

## Token ghost — Architecture E (A2 2-Pass Stencil Union Outline + B Low-Poly MPFB2 Proxy +
## C Occlusion-Gated Activation + D Low-Tier / Overflow Pin+Ring Fallback).
##
## A token hidden behind foliage, a trunk, a bush, a rock, a wall or a roof draws ONE crisp
## double-stroke outline around only the outer silhouette of its covered part (no fill, no
## interior part edges, no DEPTH writes, no hint_depth_texture reads):
## - Pass 1 (`shaders/token_ghost_mark.gdshader`, priority 7): writes GROUND_STENCIL (1) across
##   the token's un-extruded union silhouette with `depth_test_disabled + depth_draw_never`.
## - Pass 2 (`shaders/token_ghost.gdshader`, priority 8): extrudes along NORMAL with
##   `depth_test_inverted + depth_draw_never + stencil_mode read, write, compare_not_equal, 1`,
##   so ground/meadow (`GROUND_STENCIL = 1`), the token's own interior, and unoccluded pixels are
##   skipped with zero overdraw and zero depth-buffer corruption.
## - One single shared ShaderMaterial serves every token via 2 instance uniforms pinned to
##   `instance_index(14..15)` (`ghost_line_color` with `.a = width_scale`, `ghost_line_inner`).
## - Baked MPFB2 board tokens route ghosting exclusively to their single ~1.5K-2.4K-tri
##   smooth-normal skinned `GhostProxy` mesh (excluding alpha hair cards), cutting MPFB2 ghost
##   draw calls by 94% and ghost triangles by 98%; AvatarKit, Folk and Beasts use A2 directly.
## - Occlusion-gated activation (`apply_budget`) tests Layer-1 physics + `PaintedTreesView` +
##   `AvatarShadeCache` with `0.3 s` off-hysteresis (always active while dragged or highlighted),
##   keeping unoccluded battlefield ghost draw calls at 0.
## - On Low/Lowest graphics tier or occluded overflow past `BUDGET_TOKENS = 16`, occluded tokens
##   cleanly fall back to boosted 44 px `TokenMarkers` pins + 1-MultiMesh occluded ground rings.

const DEFAULT_ENABLED := true
const SHADER := preload("res://shaders/token_ghost.gdshader")
const MASK_SHADER := preload("res://shaders/token_ghost_mark.gdshader")
## The stencil value the ground, meadow grass, and Pass 1 union silhouette write, and Pass 2 skips.
const GROUND_STENCIL := 1
## The shader files that write GROUND_STENCIL for ground / meadow exclusion.
const GROUND_STENCIL_WRITERS: Array[String] = [
	"res://painter/shaders/painter_ground_body.gdshaderinc",
	"res://painter/shaders/painter_grass_mark.gdshader",
]
## Meta on the shared ghost ShaderMaterial.
const GHOST_META := &"token_ghost"
## Meta on a BoardToken left undressed by the 16-slot budget or Low-tier fallback.
const TRIMMED_META := &"token_ghost_trimmed"
## Meta on a BoardToken currently unoccluded (0 ghost draw calls in open field).
const UNOCCLUDED_META := &"token_ghost_unoccluded"
## Drawn after foliage and water.
const RENDER_PRIORITY := 8
## The rim of a selected or hovered token's ghost (the selection glow's gold).
const SELECTED_RIM := Color.GOLD
## Double-stroke screen pixel widths at 1080p: dark outer LINE_PX + bright inner INNER_PX.
const LINE_PX := 1.5
const INNER_PX := 2.7
## A selected or hovered token's line is this much wider.
const SELECTED_WIDTH := 1.35
## At most this many occluded on-screen tokens draw 3D ghosts at once, and update cadence.
const BUDGET_TOKENS := 16
const BUDGET_PERIOD_S := 0.25
## Seconds an occluded ghost stays active after clearing cover (prevents edge flicker).
const OCCLUSION_HYSTERESIS_S := 0.30
## Occlusion ray sample heights above a token's feet (chest and head), meters.
const CHEST_HEIGHT_M := 0.85
const HEAD_HEIGHT_M := 1.40
## Ray distance back from the token along orthographic view direction and stop margin before body.
const ORTHO_RAY_LENGTH_M := 60.0
const RAY_BODY_MARGIN_M := 0.40
## Instance uniform parameter names pinned to slots 14..15 in shaders/token_ghost.gdshader.
const PARAM_LINE_COLOR := &"ghost_line_color"
const PARAM_LINE_INNER := &"ghost_line_inner"
## Child names excluded from body mesh discovery (placeholders, shadows, eye overlays, proxies).
const SKIPPED_NAMES: Array[StringName] = [
	&"PlaceholderModel",
	&"ContactShadowBlob",
	&"EyeTearLine",
	&"EyeCornea",
	&"ShadowProxy",
	&"GhostProxy",
]

static var enabled := DEFAULT_ENABLED
## True on Low / Lowest graphics quality tiers: routes occluded cues to Option D pin+ring fallback.
static var low_tier := false
## The single globally shared ghost ShaderMaterial (Pass 2) + shared mask next_pass (Pass 1).
static var _shared: ShaderMaterial = null
static var _mask: ShaderMaterial = null
## Active 3D occluded ghost cap (BUDGET_TOKENS; render probes may override).
static var budget := BUDGET_TOKENS
static var _trimmed := false
static var _last_seen := PackedFloat64Array()
## BoardToken instance id -> expiry tick msec for OCCLUSION_HYSTERESIS_S off-delay.
static var _occluded_until: Dictionary = {}
## BoardToken instance id -> expiry tick msec for deep (chest+head) occlusion off-delay.
static var _deep_occluded_until: Dictionary = {}
## BoardToken instance id -> {"color": Color, "highlighted": bool} for Option D pin+ring fallback.
static var _fallbacks: Dictionary = {}
## BoardToken instance id -> true while that token has a live 3D ghost rendered on any mesh/proxy.
static var _active_ghost_ids: Dictionary = {}


## Turns the ghost on or off for every token under `tree` and for tokens made later.
static func set_enabled(on: bool, tree: SceneTree) -> void:
	enabled = on
	_trimmed = false
	_last_seen = PackedFloat64Array()
	_occluded_until.clear()
	_deep_occluded_until.clear()
	_fallbacks.clear()
	_active_ghost_ids.clear()
	if tree != null:
		for node in tree.get_nodes_in_group(BoardToken.GROUP_NAME):
			if node.has_meta(TRIMMED_META):
				node.remove_meta(TRIMMED_META)
			if node.has_meta(UNOCCLUDED_META):
				node.remove_meta(UNOCCLUDED_META)
		refresh_all(tree)


## Sets Low/Lowest graphics tier fallback mode (Option D: boosted pin + occluded ground ring).
static func set_low_tier(is_low: bool, tree: SceneTree = null) -> void:
	if low_tier == is_low:
		return
	low_tier = is_low
	_last_seen = PackedFloat64Array()
	if tree != null:
		refresh_all(tree)


## Clears cached budget / hysteresis / fallback state (tests and map clears).
static func reset_budget_state() -> void:
	_trimmed = false
	_last_seen = PackedFloat64Array()
	_occluded_until.clear()
	_deep_occluded_until.clear()
	_fallbacks.clear()
	_active_ghost_ids.clear()


## Whether any token currently has an active 3D ghost or Option D stencil fallback ring
## (used by PainterGrassMarks to disable grass stencil writes when 0 ghosts are active).
static func has_active_ghosts() -> bool:
	if not enabled:
		return false
	if not _fallbacks.is_empty():
		return true
	if _active_ghost_ids.is_empty():
		return false
	for id: int in _active_ghost_ids.keys():
		if is_instance_id_valid(id):
			return true
		_active_ghost_ids.erase(id)
	return false


## Whether any occluded tokens are currently using the Option D pin+ring fallback.
static func has_fallbacks() -> bool:
	return not _fallbacks.is_empty()


## Whether `token_id` is currently using the Option D pin+ring fallback.
static func is_fallback(token_id: int) -> bool:
	return _fallbacks.has(token_id)


## Option D fallback info `{"color": Color, "highlighted": bool}` for `token_id`, or `{}`.
static func fallback_info(token_id: int) -> Dictionary:
	return _fallbacks.get(token_id, {}) as Dictionary


## Dresses every token under `tree` to match the current setting (after a map load).
static func refresh_all(tree: SceneTree) -> void:
	if tree == null:
		return
	for node in tree.get_nodes_in_group(BoardToken.GROUP_NAME):
		dress(node as BoardToken)


## Whether `token` gets no 3D ghost right now.
static func suppressed(token: BoardToken) -> bool:
	if (
		low_tier
		or not token.is_visible_to_players
		or token.is_hidden_by_fow()
		or (token.rigid_body != null and not token.rigid_body.visible)
		or token.has_meta(TRIMMED_META)
	):
		return true
	if token.has_meta(UNOCCLUDED_META) and not token.is_highlighted and not _is_dragging(token):
		return true
	var draggable := token.get_dragging_object()
	return draggable != null and draggable.is_submerged_cue_shown()


## Returns the single smooth-normal low-poly `GhostProxy` mesh for a baked MPFB2 board token,
## or null for AvatarKit, Folk, Beasts, pack tokens, and live Character Creator views.
static func proxy_of(body: Node) -> MeshInstance3D:
	if body == null:
		return null
	var mv := body.get_node_or_null("Mpfb2View")
	if mv != null and mv.has_method(&"ghost_proxy"):
		var proxy: Variant = mv.call(&"ghost_proxy")
		if proxy is MeshInstance3D and is_instance_valid(proxy):
			return proxy as MeshInstance3D
	return null


## Dresses `token` with the shared A2 stencil outline (via `GhostProxy` on baked MPFB2 tokens,
## or `material_overlay` on body meshes for other families), or strips/hides it when suppressed.
static func dress(token: BoardToken) -> void:
	if token == null or token.rigid_body == null:
		return
	var token_id := token.get_instance_id()
	var on := enabled and not suppressed(token)
	var proxy := proxy_of(token.rigid_body)
	var meshes := meshes_of(token.rigid_body)
	if proxy != null:
		for mi in meshes:
			_strip_mesh(mi)
		if on:
			var vivid := TokenColors.vivid_of_meshes(meshes, true)
			proxy.material_override = shared_material()
			proxy.visible = true
			_set_instance_stroke(proxy, token.is_highlighted, vivid)
			_active_ghost_ids[token_id] = true
		else:
			proxy.visible = false
			_active_ghost_ids.erase(token_id)
		return

	var vivid := TokenColors.vivid_of_meshes(meshes, true) if on else Color.WHITE
	for mi in meshes:
		if on:
			if overlay_of(mi) != shared_material():
				mi.material_overlay = shared_material()
			_set_instance_stroke(mi, token.is_highlighted, vivid)
		else:
			_strip_mesh(mi)
	if on and not meshes.is_empty():
		_active_ghost_ids[token_id] = true
	else:
		_active_ghost_ids.erase(token_id)


## Whether `token` currently has an active 3D ghost rendered on any mesh or proxy.
static func is_active_on(token: BoardToken) -> bool:
	if token == null or token.rigid_body == null:
		return false
	var proxy := proxy_of(token.rigid_body)
	if proxy != null:
		return proxy.visible and overlay_of(proxy) != null
	for mi in meshes_of(token.rigid_body):
		if overlay_of(mi) != null:
			return true
	return false


## The token body's bounding cylinder in the body's own frame and meters: {"center": Vector3,
## "radius": float, "half_height": float}. For skinned meshes (MPFB2, Beasts) prefers the
## body's CollisionShape3D capsule/hull so posed bounds are returned instead of oversized T-pose
## rest AABBs (used by PainterOcclusion grass parting and diagnostics).
static func body_bounds(body: Node3D, meshes: Array[MeshInstance3D]) -> Dictionary:
	if not body.is_inside_tree():
		return {}
	var has_skinned := false
	for mi in meshes:
		if mi.skin != null:
			has_skinned = true
			break
	if has_skinned:
		var shape_local := _collision_box_local(body)
		if shape_local.has_volume():
			return {
				"center": shape_local.get_center(),
				"radius": maxf(shape_local.size.x, shape_local.size.z) * 0.5,
				"half_height": shape_local.size.y * 0.5,
			}
	var to_body := body.global_transform.affine_inverse()
	var corners := PackedVector3Array()
	for mi in meshes:
		if not mi.is_inside_tree():
			continue
		var aabb := mi.get_aabb()
		var rel := to_body * mi.global_transform
		for i in 8:
			corners.append(rel * aabb.get_endpoint(i))
	if corners.is_empty():
		return {}
	var lo := corners[0]
	var hi := corners[0]
	for p in corners:
		lo = lo.min(p)
		hi = hi.max(p)
	var center := (lo + hi) * 0.5
	var radius := 0.0
	for p in corners:
		radius = maxf(radius, Vector2(p.x - center.x, p.z - center.z).length())
	return {"center": center, "radius": radius, "half_height": (hi.y - lo.y) * 0.5}


static func _collision_box_local(body: Node3D) -> AABB:
	var box := AABB()
	var first := true
	var inv := body.global_transform.affine_inverse()
	for node in body.find_children("*", "CollisionShape3D", true, false):
		var shape_node := node as CollisionShape3D
		if shape_node.shape == null or shape_node.disabled or not shape_node.is_inside_tree():
			continue
		var local := (
			(inv * shape_node.global_transform) * TokenMarkers.shape_extent(shape_node.shape)
		)
		box = local if first else box.merge(local)
		first = false
	return box


## Every visual MeshInstance3D of a token's body (excluding selection glow, submerged marker,
## placeholders, contact shadows, eye overlays, and Shadow/Ghost proxies).
static func meshes_of(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for child in node.get_children():
		if (
			child is SelectionGlowRenderer
			or child is SubmergedMarker
			or SKIPPED_NAMES.has(child.name)
		):
			continue
		if child is MeshInstance3D and (child as MeshInstance3D).mesh != null:
			out.append(child as MeshInstance3D)
		out.append_array(meshes_of(child))
	return out


## The active ghost ShaderMaterial on `mi` (`material_overlay` or proxy `material_override`),
## or null.
static func overlay_of(mi: MeshInstance3D) -> ShaderMaterial:
	var current := mi.material_overlay
	if current is ShaderMaterial and current.has_meta(GHOST_META):
		return current as ShaderMaterial
	var over := mi.material_override
	if over is ShaderMaterial and over.has_meta(GHOST_META):
		return over as ShaderMaterial
	return null


static func _strip_mesh(mi: MeshInstance3D) -> void:
	var current := mi.material_overlay
	if current is ShaderMaterial and current.has_meta(GHOST_META):
		mi.material_overlay = null


## What a mesh's colors come from:
## - AvatarKit: its palette Texture2D;
## - TokenToon / pack tokens: its original BaseMaterial3D;
## - MPFB2 painted meshes: authentic primary outfit/character tint(s) from merged mesh metadata
##   or ShaderMaterial instance/material tint parameters (never falling back to generic periwinkle).
static func source_of(mi: MeshInstance3D) -> Variant:
	var own := mi.material_override
	var first: Material = own
	if first == null and mi.get_surface_override_material_count() > 0:
		first = mi.get_surface_override_material(0)
	if first is ShaderMaterial:
		var palette: Variant = (first as ShaderMaterial).get_shader_parameter("palette")
		if palette != null:
			return palette
	var src: Material = own
	if src == null:
		src = TokenToon.source_of(mi, 0)
	if src == null and mi.get_surface_override_material_count() > 0:
		src = mi.get_surface_override_material(0)
	if src == null and mi.mesh != null and mi.mesh.get_surface_count() > 0:
		src = mi.mesh.surface_get_material(0)
	if src is BaseMaterial3D:
		return src
	return _mpfb2_color_source(mi, first if first is ShaderMaterial else src as ShaderMaterial)


static func _mpfb2_color_source(mi: MeshInstance3D, smat: ShaderMaterial) -> Variant:
	if mi.mesh != null and mi.mesh.has_meta(&"mpfb2_tint_colors"):
		var cached: Variant = mi.mesh.get_meta(&"mpfb2_tint_colors")
		if cached is PackedColorArray and not (cached as PackedColorArray).is_empty():
			return cached
	if smat == null:
		return null
	var preset := str(smat.get_meta("material_preset", ""))
	if preset.is_empty() and not bool(smat.get_shader_parameter("ttsim_painted")):
		return null
	# Skip small gold trim / plinth / body_cutout skin when reading unmerged garment meshes unless
	# it is the only mesh present (BaseBody still returns skin_color as fallback).
	if bool(smat.get_meta("uses_instance_tint", false)):
		var tint_v: Variant = mi.get_instance_shader_parameter(&"tint_0")
		if tint_v is Color:
			return tint_v as Color
	if preset == "hair_cards":
		var hc: Variant = smat.get_shader_parameter("hair_color")
		if hc is Color:
			return hc as Color
	var skin_v: Variant = mi.get_instance_shader_parameter(&"skin_color")
	if skin_v is Color:
		return skin_v as Color
	var alb: Variant = smat.get_shader_parameter("albedo_color")
	if alb is Color and not (alb as Color).is_equal_approx(Color.WHITE):
		return alb as Color
	return null


## The single globally shared ghost ShaderMaterial (Pass 2, priority 8) with Pass 1 next_pass.
static func shared_material() -> ShaderMaterial:
	if _shared == null:
		_shared = ShaderMaterial.new()
		_shared.shader = SHADER
		_shared.render_priority = RENDER_PRIORITY
		_shared.set_shader_parameter("line_px", LINE_PX)
		_shared.set_shader_parameter("inner_px", INNER_PX)
		_shared.set_meta(GHOST_META, true)
		_shared.next_pass = mask_material()
	return _shared


## The shared mask pass (Pass 1, priority 7): writes stencil 1 across the un-extruded union
## silhouette without modifying DEPTH.
static func mask_material() -> ShaderMaterial:
	if _mask == null:
		_mask = ShaderMaterial.new()
		_mask.shader = MASK_SHADER
		_mask.render_priority = RENDER_PRIORITY - 1
	return _mask


## `color` made readable as a line on the board: at least 60% saturated (gray stays gray)
## and bright.
static func readable(color: Color) -> Color:
	var saturation := color.s if color.s < 0.15 else maxf(color.s, 0.6)
	return Color.from_hsv(color.h, saturation, maxf(color.v, 0.92))


## The stroke colors for a token whose most vivid color is `vivid`: {"line", "inner"}, a deep
## dark of the hue outside and the readable color lightened inside (gold when highlighted).
static func stroke_colors(vivid: Color, highlighted: bool) -> Dictionary:
	var base := SELECTED_RIM if highlighted else readable(vivid)
	var dark := Color.from_hsv(base.h, minf(base.s + 0.15, 1.0), 0.22)
	var leafy := (
		base.s > 0.25
		and base.h > TokenColors.FOLIAGE_HUE_MIN
		and base.h < TokenColors.FOLIAGE_HUE_MAX
	)
	return {"line": dark, "inner": base.lerp(Color.WHITE, 0.85 if leafy else 0.6)}


## Soft storybook chalk ring colors for Option D occluded ground rings: muted warm character
## tint inside a gentle dark-ink border (never loud neon white).
static func ring_colors(vivid: Color, highlighted: bool) -> Dictionary:
	var base := SELECTED_RIM if highlighted else readable(vivid)
	var warm_chalk := Color(0.95, 0.92, 0.85)
	var inner := Color.from_hsv(base.h, clampf(base.s * 0.72, 0.0, 0.75), 0.84).lerp(
		warm_chalk, 0.30
	)
	var dark := Color.from_hsv(base.h, minf(base.s * 0.85, 0.70), 0.24)
	return {"line": dark, "inner": inner}


static func _set_instance_stroke(mi: MeshInstance3D, highlighted: bool, vivid: Color) -> void:
	var colors := stroke_colors(vivid, highlighted)
	var width := SELECTED_WIDTH if highlighted else 1.0
	var line_c: Color = colors.line
	var inner_c: Color = colors.inner
	mi.set_instance_shader_parameter(PARAM_LINE_COLOR, Color(line_c.r, line_c.g, line_c.b, width))
	mi.set_instance_shader_parameter(PARAM_LINE_INNER, Color(inner_c.r, inner_c.g, inner_c.b, 1.0))


## Which of `candidates` ({id, highlighted, distance}) stay dressed under a budget of `limit`.
static func allowed(candidates: Array[Dictionary], limit: int) -> Dictionary:
	var order := candidates.duplicate()
	order.sort_custom(
		func(a: Dictionary, b: Dictionary) -> bool:
			if a.highlighted != b.highlighted:
				return a.highlighted
			return a.distance < b.distance
	)
	var out := {}
	for i in mini(limit, order.size()):
		out[order[i].id] = true
	return out


## Occlusion-gated activation + 16-slot budget + Option D Low-tier/overflow fallback.
## Dirty-checked against camera & token transforms (skipped when nothing moved and no hysteresis
## timers are active). Run every BUDGET_PERIOD_S by VisualEffectsController.
static func apply_budget(tree: SceneTree, camera: Camera3D, map_root: Node3D = null) -> void:
	if not enabled or tree == null or camera == null:
		return
	var tokens := tree.get_nodes_in_group(BoardToken.GROUP_NAME)
	if tokens.is_empty():
		_fallbacks.clear()
		_occluded_until.clear()
		_deep_occluded_until.clear()
		_active_ghost_ids.clear()
		return
	var now_msec := Time.get_ticks_msec()
	var seen := _seen_by_budget(tokens, camera)
	var hysteresis_pending := _has_expiring_hysteresis(now_msec)
	if seen == _last_seen and not hysteresis_pending:
		return
	_last_seen = seen

	var center := camera.get_viewport().get_visible_rect().size * 0.5
	var space_state: PhysicsDirectSpaceState3D = null
	var world := camera.get_world_3d()
	if world != null:
		space_state = world.direct_space_state
	var resolved_map := map_root if map_root != null else _find_map_root(camera)
	var shade_cache := AvatarShadeCache.for_map(resolved_map) if resolved_map != null else null
	var painted_trees := _collect_painted_trees(tree)

	var candidates: Array[Dictionary] = []
	var by_id: Dictionary = {}
	var occluded_map: Dictionary = {}
	var deep_map: Dictionary = {}

	for node in tokens:
		var token := node as BoardToken
		if token == null or token.rigid_body == null or not token.rigid_body.is_inside_tree():
			continue
		var id := token.get_instance_id()
		by_id[id] = token
		if token.is_hidden_by_fow() or not token.rigid_body.visible:
			_occluded_until.erase(id)
			_deep_occluded_until.erase(id)
			occluded_map[id] = false
			deep_map[id] = false
			continue
		var sample_h := _token_sample_heights(token)
		var chest := token.rigid_body.global_position + Vector3.UP * sample_h.x
		if not camera.is_position_in_frustum(chest):
			_occluded_until.erase(id)
			_deep_occluded_until.erase(id)
			occluded_map[id] = false
			deep_map[id] = false
			continue

		var active_drag := _is_dragging(token)
		var occ_hits := _token_occlusion_hits(
			token, camera, space_state, shade_cache, painted_trees
		)
		var eff_phys := false
		if occ_hits > 0:
			_occluded_until[id] = now_msec + int(OCCLUSION_HYSTERESIS_S * 1000.0)
			eff_phys = true
		elif _occluded_until.has(id) and now_msec < int(_occluded_until[id]):
			eff_phys = true
		else:
			_occluded_until.erase(id)

		var eff_deep := false
		if occ_hits >= 2:
			_deep_occluded_until[id] = now_msec + int(OCCLUSION_HYSTERESIS_S * 1000.0)
			eff_deep = true
		elif _deep_occluded_until.has(id) and now_msec < int(_deep_occluded_until[id]):
			eff_deep = true
		else:
			_deep_occluded_until.erase(id)

		var want_3d := (not low_tier) and (eff_phys or token.is_highlighted or active_drag)
		occluded_map[id] = want_3d
		deep_map[id] = eff_deep
		if want_3d:
			(
				candidates
				. append(
					{
						"id": id,
						"highlighted": token.is_highlighted or active_drag,
						"distance": camera.unproject_position(chest).distance_to(center),
					}
				)
			)

	var keep := {} if low_tier else allowed(candidates, budget)
	_fallbacks.clear()
	_trimmed = false

	for id in by_id:
		var token: BoardToken = by_id[id]
		var want_3d := bool(occluded_map.get(id, false))
		var is_deep := bool(deep_map.get(id, false))
		var want_unocc := not want_3d and not is_deep
		var want_trim := (want_3d and not keep.has(id)) or (low_tier and is_deep)
		_trimmed = _trimmed or want_trim
		if (
			want_trim
			and is_deep
			and token.is_visible_to_players
			and not token.is_hidden_by_fow()
			and token.rigid_body.visible
		):
			var vivid := TokenColors.vivid_of_meshes(meshes_of(token.rigid_body), true)
			_fallbacks[id] = {"color": vivid, "highlighted": token.is_highlighted}

		var changed := false
		if want_unocc != token.has_meta(UNOCCLUDED_META):
			if want_unocc:
				token.set_meta(UNOCCLUDED_META, true)
			else:
				token.remove_meta(UNOCCLUDED_META)
			changed = true
		if want_trim != token.has_meta(TRIMMED_META):
			if want_trim:
				token.set_meta(TRIMMED_META, true)
			else:
				token.remove_meta(TRIMMED_META)
			changed = true
		if changed or (want_3d and not want_trim and not is_active_on(token)):
			dress(token)
	for id: int in _active_ghost_ids.keys():
		if not by_id.has(id):
			_active_ghost_ids.erase(id)


static func _has_expiring_hysteresis(now_msec: int) -> bool:
	for id in _occluded_until.keys():
		if now_msec >= int(_occluded_until[id]):
			return true
	for id in _deep_occluded_until.keys():
		if now_msec >= int(_deep_occluded_until[id]):
			return true
	return false


static func _is_dragging(token: BoardToken) -> bool:
	var draggable := token.get_dragging_object()
	return draggable != null and draggable.is_being_dragged()


static func _find_map_root(camera: Camera3D) -> Node3D:
	var vp := camera.get_viewport()
	if vp == null:
		return null
	return vp.get_node_or_null("MapContainer") as Node3D


static func _collect_painted_trees(tree: SceneTree) -> Array[PaintedTreesView]:
	var out: Array[PaintedTreesView] = []
	for scatter in tree.get_nodes_in_group(AuthoredScatter.GROUP):
		var view := PaintedTreesView.of(scatter)
		if view != null and not out.has(view):
			out.append(view)
	return out


## Returns `(chest_height_m, head_height_m)` for occlusion rays, adapting to seated tokens
## whose `measure_bounds().top` (~1.25 m) sits below standing `HEAD_HEIGHT_M` (1.40 m).
static func _token_sample_heights(token: BoardToken) -> Vector2:
	if token != null and token.rigid_body != null:
		var mv := token.rigid_body.get_node_or_null("Mpfb2View")
		if (
			mv != null
			and mv.has_method(&"is_seated")
			and bool(mv.call(&"is_seated"))
			and mv.has_method(&"measure_bounds")
		):
			var bounds: Variant = mv.call(&"measure_bounds")
			if bounds is Dictionary:
				var top := float((bounds as Dictionary).get("top", 1.25))
				return Vector2(
					clampf(top * 0.56, 0.48, CHEST_HEIGHT_M),
					clampf(top * 0.88, 0.82, HEAD_HEIGHT_M)
				)
	return Vector2(CHEST_HEIGHT_M, HEAD_HEIGHT_M)


## Counts how many of the token's vertical sample points (chest and head) are occluded along
## the camera ray by Layer-1 physics (walls, buildings, terrain), PaintedTreesView (trunk
## cylinder + tight crown ellipsoid), or AvatarShadeCache visual occluders (0 = clear,
## 1 = partial, 2 = deep chest+head occlusion required for Option D fallback rings).
static func _token_occlusion_hits(
	token: BoardToken,
	camera: Camera3D,
	space_state: PhysicsDirectSpaceState3D,
	shade_cache: AvatarShadeCache,
	painted_trees: Array[PaintedTreesView]
) -> int:
	var base := token.rigid_body.global_position
	var is_ortho := camera.projection == Camera3D.PROJECTION_ORTHOGONAL
	var cam_fwd := -camera.global_basis.z.normalized()
	var cam_pos := camera.global_position
	var sample_h := _token_sample_heights(token)
	var hits := 0

	for h: float in [sample_h.x, sample_h.y]:
		var pt := base + Vector3.UP * h
		var from: Vector3
		var to: Vector3
		if is_ortho:
			from = pt - cam_fwd * ORTHO_RAY_LENGTH_M
			to = pt - cam_fwd * RAY_BODY_MARGIN_M
		else:
			var delta := pt - cam_pos
			var dist := delta.length()
			if dist <= RAY_BODY_MARGIN_M + 0.1:
				continue
			from = cam_pos
			to = pt - (delta / dist) * RAY_BODY_MARGIN_M

		var hit := false
		if space_state != null:
			var query := PhysicsRayQueryParameters3D.create(from, to, 1)
			if not space_state.intersect_ray(query).is_empty():
				hit = true
		if not hit:
			for pt_view in painted_trees:
				if pt_view.occluder_hit(from, to):
					hit = true
					break
		if not hit and shade_cache != null and shade_cache.occluder_hit(from, to):
			hit = true
		if hit:
			hits += 1
	return hits


## Numeric fingerprint of everything a budget/occlusion pass depends on.
static func _seen_by_budget(tokens: Array[Node], camera: Camera3D) -> PackedFloat64Array:
	var xf := camera.global_transform
	var view := camera.get_viewport().get_visible_rect().size
	var b := xf.basis
	var head := [xf.origin.x, xf.origin.y, xf.origin.z, b.x.x, b.x.y, b.x.z, b.y.x, b.y.y]
	head.append_array([b.y.z, b.z.x, b.z.y, b.z.z, camera.fov, camera.size, view.x, view.y])
	head.append(budget)
	head.append(1.0 if low_tier else 0.0)
	var out := PackedFloat64Array(head)
	var i := out.size()
	out.resize(i + tokens.size() * 5)
	for node in tokens:
		var token := node as BoardToken
		var at := token.rigid_body.global_position if token.rigid_body else Vector3.INF
		out[i] = token.get_instance_id() & 0xFFFFFFFF
		out[i + 1] = at.x
		out[i + 2] = at.y
		out[i + 3] = at.z
		out[i + 4] = 1.0 if (token.is_highlighted or _is_dragging(token)) else 0.0
		i += 5
	return out
