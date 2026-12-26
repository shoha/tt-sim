class_name PainterTreeFast
extends RefCounted
## The painted trees' crown masses as the camera draws them.
##
## The block-in shader discards in many places (a disabled role, the thinning and rim dissolves, the
## sun pass's erosion, the canopy fade). Any discard makes a shader's depth pre-pass run every
## fragment and takes away early-z in the opaque pass; the presence alone cost the taiga home view
## about 0.3 ms and the discards' own work about 0.3 more. So a cell's masses draw with a variant
## compiled with TREE_FAST, which has none (the two whole-fragment kills collapse the mass in the
## vertex stage), and cast no shadow; a twin node over the same MultiMesh, SHADOWS_ONLY with the
## full shader, casts the crown's shadow with its eroded edge and gaps. Play always draws the
## discard-free masses; only while an authoring fade is live (a brush's window or the Village
## tool's cut, which are discards) do the camera masses draw with the full shader again.
## docs/history/painter_log.md "The cost of a discard".

const SHADER := "res://painter/shaders/painter_tree_blockin_fast.gdshader"
## The same in a bare season (TREE_BARE as well).
const BARE_SHADER := "res://painter/shaders/painter_tree_blockin_fast_bare.gdshader"
## The index of the twin among a cell's nodes (0..4 are the block-in's two and the stroke levels').
const SHADOW_NODE := 5
## Orthographic camera span (meters) entering overview shadow-caster gating: sub-pixel bush
## shadow twins drop and retained tree crown shadow twins switch to the discard-free fast shader
## (depth-only early-Z in the shadow pass) with 6% hysteresis matching ShadowCascades.
const OVERVIEW_SHADOW_ENTER_M := 140.0
const OVERVIEW_SHADOW_HYSTERESIS := 0.06
const OVERVIEW_SHADOW_EXIT_M := OVERVIEW_SHADOW_ENTER_M * (1.0 - OVERVIEW_SHADOW_HYSTERESIS)
## Extreme full-map overview span (meters) where solitary 1-tree sparse cells drop sub-pixel
## shadows while multi-tree groves keep full canopy shadows.
const EXTREME_SHADOW_THIN_M := 220.0
const EXTREME_SHADOW_THIN_EXIT_M := EXTREME_SHADOW_THIN_M * (1.0 - OVERVIEW_SHADOW_HYSTERESIS)
const EXTREME_MIN_TREES_PER_CELL := 2
## Full-board overview span (meters) where heavy multi-ellipsoid crown shadow twins (10M+ tris)
## swap to low-poly octahedron crown shadow proxies (8 tris/tree) with 6% hysteresis while keeping
## directional canopy shadows intact across the entire board.
const EXTREME_SHADOW_PROXY_M := 260.0
const EXTREME_SHADOW_PROXY_EXIT_M := EXTREME_SHADOW_PROXY_M * (1.0 - OVERVIEW_SHADOW_HYSTERESIS)
## Tactical span (meters) on large maps where bare-winter limb shadows drop (6% hysteresis).
const TACTICAL_BARE_LIMB_CUTOFF_M := 48.0
const TACTICAL_BARE_LIMB_EXIT_M := TACTICAL_BARE_LIMB_CUTOFF_M * (1.0 - OVERVIEW_SHADOW_HYSTERESIS)
const _META_FULL_SHADOW_MM := &"tactical_full_shadow_mm"
const _META_LOW_SHADOW_MM := &"tactical_low_shadow_mm"
## Uniforms mirrored from PainterTrees.materials()[1] onto the discard-free TREE_FAST limb
## material so retone(), table updates, and water give-way stay in step without coupling
## PainterTrees._all_materials().
const _LIMB_SYNC_PARAMS: Array[StringName] = [
	&"palette",
	&"role_params",
	&"mass_tex",
	&"tree_tex",
	&"row_map",
	&"occ_tex",
	&"crown_occ",
	&"leaf_fall",
	&"haze_col17",
	&"tone_lo",
	&"tone_hi",
	&"cut_amp",
	&"cast_amount",
	&"deposit",
	&"lod_level",
	&"water_clock",
]

static var _shadow_proxy_mesh: ArrayMesh = null
static var _shadow_proxy_mat: StandardMaterial3D = null


## Clears cached overview shadow proxy resources (called from PainterTreeImpostor.clear_cache).
static func clear_proxy_cache() -> void:
	_shadow_proxy_mesh = null
	_shadow_proxy_mat = null


## Shared 8-triangle unit octahedron used for full-board overview crown shadow proxies.
static func shadow_proxy_mesh() -> ArrayMesh:
	if _shadow_proxy_mesh != null:
		return _shadow_proxy_mesh
	var a: Array = []
	a.resize(Mesh.ARRAY_MAX)
	var verts := PackedVector3Array(
		[
			Vector3(0.0, 1.0, 0.0),
			Vector3(1.0, 0.0, 0.0),
			Vector3(0.0, 0.0, 1.0),
			Vector3(-1.0, 0.0, 0.0),
			Vector3(0.0, 0.0, -1.0),
			Vector3(0.0, -1.0, 0.0),
		]
	)
	a[Mesh.ARRAY_VERTEX] = verts
	a[Mesh.ARRAY_NORMAL] = verts
	a[Mesh.ARRAY_INDEX] = PackedInt32Array(
		[0, 1, 2, 0, 2, 3, 0, 3, 4, 0, 4, 1, 5, 2, 1, 5, 3, 2, 5, 4, 3, 5, 1, 4]
	)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, a)
	mesh.custom_aabb = AABB(Vector3(-1.0, -1.0, -1.0), Vector3(2.0, 2.0, 2.0))
	_shadow_proxy_mesh = mesh
	return _shadow_proxy_mesh


## Shared unshaded back-face-culled material for low-poly crown & trunk shadow proxies.
static func shadow_proxy_material() -> StandardMaterial3D:
	if _shadow_proxy_mat != null:
		return _shadow_proxy_mat
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.cull_mode = BaseMaterial3D.CULL_BACK
	_shadow_proxy_mat = m
	return _shadow_proxy_mat


## The shader the camera masses draw with: the discard-free variant, or (`fading`, a canopy fade is
## live) the block-in's full shader, which holds the fade's discard.
static func shader_path(is_bare: bool, fading: bool) -> String:
	if fading:
		return PainterTrees.shader_path(true, is_bare)
	return BARE_SHADER if is_bare else SHADER


## The camera masses' material: `source`'s (slot 0) uniforms under the fast shader. A copy, so the
## five-slot indexing of the host's material set stays as it was.
static func make_material(source: ShaderMaterial) -> ShaderMaterial:
	var fast := source.duplicate() as ShaderMaterial
	fast.shader = load(SHADER) as Shader
	# (tree-swap: on the full shader during a fade it still draws as this variant, so follow_fade's
	# swap back at the fade's end changes no pixel; it was a one-frame twinkle over every crown.)
	fast.set_shader_parameter(&"fast_look", true)
	for meta: StringName in source.get_meta_list():
		fast.set_meta(meta, source.get_meta(meta))
	return fast


## Gives the cell nodes `nodes` (0 the masses) their fast material and appends the shadow twin,
## which shares node 0's MultiMesh and draws with `full` (the host's slot 0). `meta` marks them
## tree nodes.
static func split_masses(
	nodes: Array, fast: ShaderMaterial, full: ShaderMaterial, name_stem: String, meta: StringName
) -> void:
	var camera_node := nodes[0] as MultiMeshInstance3D
	camera_node.material_override = fast
	camera_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var twin := MultiMeshInstance3D.new()
	twin.multimesh = camera_node.multimesh
	twin.material_override = full
	twin.custom_aabb = camera_node.custom_aabb
	twin.name = "%s_%d" % [name_stem, SHADOW_NODE]
	twin.set_meta(meta, true)
	twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	nodes.append(twin)


## Puts the shader `fast` should draw with now on it: the full one while a canopy fade is live or
## `ghosting` (a brush-window ghost stands, PainterTreeSettle; a shader swap compiles, so only when
## one starts or ends), else the discard-free one.
static func follow_fade(fast: ShaderMaterial, is_bare: bool, ghosting: bool = false) -> void:
	if fast == null:
		return
	var want := shader_path(is_bare, CanopyFade.live() or ghosting)
	if fast.shader == null or fast.shader.resource_path != want:
		fast.shader = load(want) as Shader


## Whether overview shadow-caster gating should be active for `camera` (6% Schmitt hysteresis).
## Pure.
static func should_gate_overview_shadows(camera: Camera3D, was_gated: bool) -> bool:
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if was_gated:
		return camera.size > OVERVIEW_SHADOW_EXIT_M
	return camera.size >= OVERVIEW_SHADOW_ENTER_M


## Whether extreme-overview sparse-cell shadow thinning should be active for `camera` (6% Schmitt
## hysteresis). Pure.
static func should_thin_sparse_shadows(camera: Camera3D, was_thinned: bool) -> bool:
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if was_thinned:
		return camera.size > EXTREME_SHADOW_THIN_EXIT_M
	return camera.size >= EXTREME_SHADOW_THIN_M


## Whether full-board overview crown shadow proxies should replace multi-ellipsoid crown shadow
## twins for `camera` (6% Schmitt hysteresis). Pure.
static func should_use_shadow_proxy(camera: Camera3D, was_proxied: bool) -> bool:
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if was_proxied:
		return camera.size > EXTREME_SHADOW_PROXY_EXIT_M
	return camera.size >= EXTREME_SHADOW_PROXY_M


## Whether bare-winter limb shadows should drop at tactical zoom on large maps (6% hysteresis).
## Pure.
static func should_drop_bare_limb_shadows(camera: Camera3D, was_dropped: bool) -> bool:
	if camera == null or camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		return false
	if was_dropped:
		return camera.size > TACTICAL_BARE_LIMB_EXIT_M
	return camera.size >= TACTICAL_BARE_LIMB_CUTOFF_M


## Swaps a cell's shadow twin MultiMesh between its full camera MultiMesh (`low_poly = false`)
## and a cached low-poly shadow MultiMesh (`PainterTreeMeshes.block_shadow`, 3x fewer tris for
## trees and 10.7x fewer for bushes while keeping all crown ellipsoids/bush pads). Zero GPU
## readbacks because MultiMeshCpu retains the CPU instance buffer.
static func set_shadow_twin_mesh_lod(nodes: Array, bush: bool, low_poly: bool) -> void:
	if nodes.size() <= SHADOW_NODE:
		return
	var camera_node := nodes[0] as MultiMeshInstance3D
	var twin := nodes[SHADOW_NODE] as MultiMeshInstance3D
	if (
		camera_node == null
		or twin == null
		or not is_instance_valid(camera_node)
		or not is_instance_valid(twin)
	):
		return
	var full_mm := camera_node.multimesh
	if full_mm == null:
		return
	if not low_poly:
		if twin.multimesh != full_mm:
			twin.multimesh = full_mm
		return
	var cached_full: Variant = (
		twin.get_meta(_META_FULL_SHADOW_MM) if twin.has_meta(_META_FULL_SHADOW_MM) else null
	)
	var low_mm: MultiMesh = (
		twin.get_meta(_META_LOW_SHADOW_MM) as MultiMesh
		if twin.has_meta(_META_LOW_SHADOW_MM)
		else null
	)
	if low_mm == null or cached_full != full_mm or low_mm.instance_count != full_mm.instance_count:
		var per_ell := PainterTrees.BUSH_ELL_PER_INST if bush else PainterTreePack.ELL_PER_INST
		low_mm = MultiMesh.new()
		low_mm.transform_format = MultiMesh.TRANSFORM_3D
		low_mm.use_custom_data = true
		low_mm.mesh = PainterTreeMeshes.block_shadow(per_ell, bush)
		low_mm.instance_count = full_mm.instance_count
		var buf := full_mm.buffer
		if not buf.is_empty():
			MultiMeshCpu.set_buffer(low_mm, buf)
		twin.set_meta(_META_FULL_SHADOW_MM, full_mm)
		twin.set_meta(_META_LOW_SHADOW_MM, low_mm)
	if twin.multimesh != low_mm:
		twin.multimesh = low_mm


## Updates a cell's crown shadow twin (`nodes[SHADOW_NODE]`): selects `fast` (discard-free) vs
## `full` (eroded edge) material and toggles both `visible` and `cast_shadow` together so a
## disabled SHADOWS_ONLY node never leaks into the visible camera pass.
static func set_shadow_twin_state(
	nodes: Array,
	cast_enabled: bool,
	use_fast_material: bool,
	fast: ShaderMaterial,
	full: ShaderMaterial
) -> void:
	if nodes.size() <= SHADOW_NODE:
		return
	var twin := nodes[SHADOW_NODE] as GeometryInstance3D
	if twin == null or not is_instance_valid(twin):
		return
	var want_mat: ShaderMaterial = fast if (use_fast_material and fast != null) else full
	if want_mat != null and twin.material_override != want_mat:
		twin.material_override = want_mat
	if cast_enabled:
		twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		twin.visible = true
	else:
		twin.visible = false
		twin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## Whether wood limb ribbons (`nodes[1]`) should draw with the discard-free TREE_FAST shader
## (in-leaf orthographic views with no canopy fade active; bare winter keeps full snow-overhang
## and twig-break discards). Pure.
static func should_use_fast_limbs(
	is_enabled: bool, is_ortho: bool, is_bare: bool, fade_active: bool
) -> bool:
	return is_enabled and is_ortho and not is_bare and not fade_active


## Builds a discard-free TREE_FAST limb material copying `source` (PainterTrees.materials()[1]:
## `kind10 = 1.0`, `cast_tint = BARK_CAST_TINT`, and all shared tree uniforms).
static func make_limb_material(source: ShaderMaterial) -> ShaderMaterial:
	var fast := source.duplicate() as ShaderMaterial
	fast.shader = load(SHADER) as Shader
	fast.set_shader_parameter(&"fast_look", true)
	for meta: StringName in source.get_meta_list():
		fast.set_meta(meta, source.get_meta(meta))
	return fast


## Mirrors dynamic tone/table/clock uniforms from `source` (`materials()[1]`) onto `fast_limb`
## when any value has changed.
static func sync_limb_material(fast_limb: ShaderMaterial, source: ShaderMaterial) -> void:
	if fast_limb == null or source == null:
		return
	for param: StringName in _LIMB_SYNC_PARAMS:
		var want: Variant = source.get_shader_parameter(param)
		if fast_limb.get_shader_parameter(param) != want:
			fast_limb.set_shader_parameter(param, want)


## Assigns the discard-free `fast_limb` or full `full_limb` material onto a tree cell's limb
## ribbon node (`nodes[1]`).
static func set_limb_material(
	nodes: Array, use_fast: bool, fast_limb: ShaderMaterial, full_limb: ShaderMaterial
) -> void:
	if nodes.size() < 2 or nodes[1] == null or not is_instance_valid(nodes[1]):
		return
	var want: ShaderMaterial = fast_limb if (use_fast and fast_limb != null) else full_limb
	var limb := nodes[1] as GeometryInstance3D
	if want != null and limb.material_override != want:
		limb.material_override = want
