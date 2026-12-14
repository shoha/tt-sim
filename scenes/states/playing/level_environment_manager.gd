class_name LevelEnvironmentManager

## Manages the WorldEnvironment node, environment presets, lighting, and lo-fi
## shader overrides for a playing level.
##
## Extracted from LevelPlayController to give it a single responsibility
## (environment & lighting) while LevelPlayController focuses on level
## loading, tokens, and network sync.

## What the painted look draws changed (docs/systems/painter.md "The painted state"): entering
## Painted, or a new sheet, mood or sun elevation under it, gives {"sheet", "mood", "elevation"};
## leaving it (Classic, a classic-only preset, the level unloaded) gives {}. An apply that leaves
## the drawn state as it was emits nothing, and neither do the transient releases inside one
## apply. PainterSurfaces follows it (made here on the first Painted state); later painters can too.
signal painted_look_changed(state: Dictionary)

## Distance (world units) beyond which the sun stops casting shadows. Left at Godot's
## own default deliberately: tightening it was MEASURED and does nothing on a map of
## this scale.
##
## Swept 100.0 / 50.0 / 30.0 on the dense forest map at 1920x1080 with vsync off and a
## deterministic camera pose, normalizing each run against a "foliage hidden" reference
## sample to cancel the GPU clock drift that makes cross-run absolute times unusable
## (see docs/superpowers/specs for the measurement method). Normalized foliage cost came
## out at 2.47 / 2.44 / 2.46 -- identical within noise -- and shadow-pass primitives were
## byte-identical at 15,586,440 for all three values. Every shadow caster on that map is
## already inside 30 units, so a shorter cascade distance excludes nothing.
##
## Kept as an explicit named constant rather than reverted to an implicit engine default
## so the next person does not re-investigate this. It is the floor: past the view the old
## max zoom of 20 showed, the distance follows the view every frame
## (fit_shadow_distance_to_view, called by MapViewFit in play and authoring alike).
const SUN_SHADOW_MAX_DISTANCE: float = 100.0
## DirectionalLight3D.directional_shadow_fade_start (Godot's default, left unchanged):
## shadows fade out over the last fifth of the max distance.
const SUN_SHADOW_FADE_START: float = 0.8
## Headroom beyond the farthest visible ground when the max distance follows the view.
const SUN_SHADOW_VIEW_MARGIN: float = 5.0
## DirectionalLight3D.directional_shadow_blend_splits. ON because the engine's default (off)
## drops a large share of the far trees' shadows at a low camera pitch and brings them back as the
## camera tilts, so tilting the view popped tree shadows in and out (camerarig-3, 2026-11-02:
## on the wild valley the shadowed share of the frame went 5.2 % at pitch 21.6 to 9.3 % at 25,
## with block changes 3 to 5 times a pan step's; with blending it is 9.3 to 9.8 % and smooth).
## Costs about 0.1 ms of GPU at 1920x1080 (indicative, in-run A/B).
const SUN_SHADOW_BLEND_SPLITS: bool = true
## DirectionalLight3D.shadow_bias. Godot's default (0.1) is tuned for building-scale geometry;
## 0.02 kept small props' shadows attached but let the soft-shadow filter's outer taps (the
## kernel shadow_blur 2.0 widens) fall behind flat lit ground, which drew a fine stripe across
## every lit flat area: period about 7 cm, along the sun's azimuth, fixed to the world
## (groundband, 2026-11-08: 1 to 2 levels at shadow quality 2, gone with hard shadows, with
## shadows off and at bias 0.05 or 0.1; normal bias up to 1.0 removed only 13 %).
const SUN_SHADOW_BIAS: float = 0.05
## DirectionalLight3D.shadow_normal_bias. Godot's default (2.0) pushes the lookup far enough off
## a small token that its shadow detaches ("peter-panning"); raising this does not clear the
## stripe above (SUN_SHADOW_BIAS does).
const SUN_SHADOW_NORMAL_BIAS: float = 0.1

## Field of view Godot uses to draw the sky behind the map. The map camera is
## orthographic, and Godot draws any sky behind an orthographic camera as if the
## camera were a wide-angle perspective one, so a panorama shows up as a stretched
## fisheye horizon beyond the map edge (the old gradients had the same geometry but
## no features to reveal it). Every pixel of an orthographic camera shares one view
## direction, so the honest background is the sky sampled in that direction: a
## near-zero field of view gives exactly that, a flat tone from the sky's ground
## band. Lighting and reflections come from the baked radiance map and are
## unaffected. Checked live on 2026-09-16: 2 degrees reads as a soft flat backdrop.
const SKY_ORTHO_FOV_DEG: float = 2.0

## Fraction of the map's own extent added on each side of the reflection probe box, so
## reflections do not cut off exactly at the last mesh.
const PROBE_MARGIN_FACTOR: float = 0.1
## Floor on the probe box's height. A perfectly flat map has zero Y extent and a probe
## with a zero-height box captures nothing at all.
##
## On the deciduous map this floor is what actually sets the height: the terrain's own
## relief is under ~3.3 units across 50x50, so the box comes out 60 x 4 x 60 -- the
## terrain sits inside it, the canopy does not. That is the conservative choice, kept
## deliberately. The alternatives were measured on 2026-09-21 (deciduous, 1920x1080,
## vsync off, sun off, camera at the default pose); don't re-derive them:
##
## - No probe at all: 206/206/204 fps.
## - This shallow box:  196/196/200 fps.
## - Canopy-height box (60 x 30 x 60): 195 fps.
##
## So the ~4% is the per-pixel probe lookup, NOT the volume -- box height is very nearly
## free. The reason to stay shallow is visual, not performance: a canopy-height box pulls
## the foliage into the probe's influence and darkens it substantially, because the probe
## captures the dim forest interior rather than the bright sky. That reads as a plausible
## forest but it is a style change, not a polish, so it wants a human decision rather than
## a magic number here. Raising this constant is all it takes if that look is wanted.
##
## If the probe ever reads too flat, the step up is VoxelGI, not SDFGI: SDFGI centers its
## cascades on the camera, and _update_camera_offset() drives the camera away in
## proportion to camera.size, which is exactly what made it cascade-band across the ground
## (see docs and the sdfgi_enabled default in Constants). VoxelGI is world-anchored like
## this probe and supports dynamic lights, which matters because the sun is user-draggable
## at runtime -- LightmapGI cannot follow that, and cannot bake user-supplied GLBs loaded
## from user:// anyway. VoxelGI's cost here is unmeasured.
const PROBE_MIN_HEIGHT: float = 4.0
## The render layer (its bit) an authored map's scatter and props draw on
## (ScatterGlbUtils.build_chunk), and the probe's cull mask, which leaves that layer out.
## The probe captures once, when a map opens. A new map's starting cover grows in after
## that, while a reopened level's (and a peer's, which rebuilds it through the same load)
## is built before it, so a probe that saw the scatter captured a fresh map bare and the
## same map reopened from inside its grass: the ground and grass, inside the shallow box,
## drew 3-6 levels darker reopened, the canopy above the box not at all (2026-10-15).
## Without the scatter the capture is the sky and the ground, as PROBE_MIN_HEIGHT intends,
## however the map was opened and whatever is painted after. Every camera and light still
## sees the layer, so the scatter draws, is lit and casts shadows as before; a Blender
## map's own scatter stays on layer 1, which its probe has always captured at load.
const SCATTER_RENDER_LAYER: int = 1 << 1
const PROBE_CULL_MASK: int = 0xFFFFF & ~SCATTER_RENDER_LAYER
## The painted look's scene host (PainterScene), loaded on the first Painted level.
const PAINTER_SCENE := "res://painter/painter_scene.gd"
## The painted air's life (PainterLife: sunlit motes, mist on the water), loaded on first use.
const PAINTER_LIFE := "res://painter/painter_life.gd"
## The painted look's surfaces (PainterSurfaces), loaded on the first Painted state.
const PAINTER_SURFACES := "res://painter/painter_surfaces.gd"
## The painted look's shader and pipeline warm-up (PainterWarmup), loaded when Painted is asked for.
const PAINTER_WARMUP := "res://painter/painter_warmup.gd"

var _world_environment: WorldEnvironment = null
var _sun_light: DirectionalLight3D = null
var _map_environment_config: Dictionary = {}
var _map_sky_resource: Sky = null
var _original_light_energies: Dictionary = {}  # instance_id -> base energy
var _wind_materials: Dictionary = {}  # category (String) -> Array[ShaderMaterial]
# The overrides apply_foliage_overrides() applied last, for add_wind_materials().
var _foliage_overrides: Dictionary = {}
var _foliage_overrides_applied: bool = false
var _game_map: Node = null  # GameMap reference (for viewport & lo-fi access)
var _current_sky_key: String = ""  # sky_preset of the last resolved environment
var _sun_azimuth_deg: float = 0.0  # azimuth of the last applied SunSettings
var _reflection_probe: ReflectionProbe = null
## The painted look (docs/systems/painter.md): the level's look field, preset and sun as last
## applied, and the PainterScene that owns the light while the effective style is Painted
## (loaded by path on first use, so neither the start-up nor a Classic level compiles it).
var _look: Dictionary = {}
var _preset: String = ""
var _sun_settings: SunSettings = null
var _painter: RefCounted = null
## The map's ground range the painted valley air settles in (set_valley_ground).
var _valley_ground := Vector2.ZERO
## The valley air's relief (0 to 1, PainterScene.air_relief) MapViewFit sends with the ground.
var _valley_relief := 1.0
## The map's world bounds (set_valley_ground) and Painted's life over them (_draw_life).
var _map_bounds := AABB()
var _life: Node3D = null
## The last painted_look_changed state, and the PainterSurfaces that follows it.
var _painted_state: Dictionary = {}
var _surfaces: RefCounted = null
## True while an interactive switch to Painted waits for PainterWarmup (_hold_for_warmup).
var _warmup_held := false
## True from a level's environment apply until the first Painted check of that world asks
## PainterWarmup for a run over it (_painter_warm).
var _world_stale := false


func setup(game_map: Node) -> void:
	_game_map = game_map


# ============================================================================
# Map Environment Extraction
# ============================================================================


## Extract environment settings from any embedded WorldEnvironment nodes in a
## loaded map scene, then strip the nodes so they don't conflict with the
## programmatic LevelEnvironment.  Returns the extracted config dictionary
## (empty if the map had no WorldEnvironment).
func extract_and_strip_map_environment(root: Node3D) -> Dictionary:
	var lighting_config := GlbUtils.extract_lighting_config(root)

	var env_nodes: Array[Node] = []
	GlbUtils._find_world_environments(root, env_nodes)
	if env_nodes.is_empty():
		_map_sky_resource = null
		_map_environment_config = lighting_config.duplicate()
		return _map_environment_config

	var world_env := env_nodes[0] as WorldEnvironment
	var config := lighting_config.duplicate()
	if world_env and world_env.environment:
		var extracted := EnvironmentPresets.extract_from_environment(world_env.environment)
		for key in extracted:
			config[key] = extracted[key]
		if world_env.environment.sky:
			_map_sky_resource = world_env.environment.sky.duplicate()
			print("LevelEnvironmentManager: Extracted sky from map node '%s'" % world_env.name)
		else:
			_map_sky_resource = null
		print("LevelEnvironmentManager: Extracted environment from map node '%s'" % world_env.name)

	GlbUtils.strip_world_environments(root)
	_map_environment_config = config
	return config


# ============================================================================
# Light Intensity
# ============================================================================


## Store the original light energies from a node tree so we can scale them
## later.  Called once after the map loads so intensity editing doesn't compound.
func store_original_light_energies(node: Node) -> void:
	_original_light_energies.clear()
	_collect_light_energies(node)


func _collect_light_energies(node: Node) -> void:
	# The persistent fire's lights (FireLights) are the game's, not the map's: counted, they
	# would scale with the map's intensity and turn the level's sun off in "auto" mode.
	if node is FireField:
		return
	if node is Light3D:
		_original_light_energies[node.get_instance_id()] = node.light_energy
	for child in node.get_children():
		_collect_light_energies(child)


## Apply a light intensity scale to all lights in the loaded map.
func apply_light_intensity_scale(intensity_scale: float, level_data: LevelData = null) -> void:
	for instance_id in _original_light_energies:
		var light = instance_from_id(instance_id)
		if is_instance_valid(light) and light is Light3D:
			light.light_energy = _original_light_energies[instance_id] * intensity_scale
	if level_data:
		level_data.light_intensity_scale = intensity_scale


# ============================================================================
# Foliage Sway
# ============================================================================


## Cache every wind-sway ShaderMaterial in a loaded map's tree, keyed by the
## WindFoliage category it was built for (tagged via set_meta("wind_category", ...)
## in WindFoliage._build_shader_material). Called once after map load, mirroring
## store_original_light_energies -- lets apply_foliage_overrides() re-tune live
## materials without re-walking or reloading the scene tree on every slider drag.
func store_wind_materials(node: Node) -> void:
	_wind_materials.clear()
	_collect_wind_materials(node)


func _collect_wind_materials(node: Node) -> void:
	if node is MultiMeshInstance3D and node.multimesh and node.multimesh.mesh:
		var mesh: Mesh = node.multimesh.mesh
		for i in mesh.get_surface_count():
			var material := mesh.surface_get_material(i)
			if material is ShaderMaterial and material.has_meta("wind_category"):
				var category: String = material.get_meta("wind_category")
				if not _wind_materials.has(category):
					_wind_materials[category] = []
				if material not in _wind_materials[category]:
					_wind_materials[category].append(material)
	for child in node.get_children():
		_collect_wind_materials(child)


## Re-tune every cached wind-sway material's speed/amplitude in place, with no
## map reload. overrides uses the same flat key shape as
## LevelData.foliage.to_dict() ("<category>_sway_speed" / "<category>_sway_amplitude").
func apply_foliage_overrides(overrides: Dictionary) -> void:
	_foliage_overrides = overrides.duplicate()
	_foliage_overrides_applied = true
	for category in _wind_materials:
		_tune_wind_materials(_wind_materials[category], category, overrides)


## Adds wind materials created after store_wind_materials() (AuthoredScatter.species_added:
## a species first painted mid-session) to the cache, so later apply_foliage_overrides()
## calls reach them, and tunes them to the overrides applied last (if any), in case the
## sliders moved after the scatter baked its own copy of the level's overrides.
func add_wind_materials(materials: Array[ShaderMaterial]) -> void:
	for material in materials:
		if not material.has_meta("wind_category"):
			continue
		var category: String = material.get_meta("wind_category")
		if not _wind_materials.has(category):
			_wind_materials[category] = []
		if material in _wind_materials[category]:
			continue
		_wind_materials[category].append(material)
		if _foliage_overrides_applied:
			_tune_wind_materials([material], category, _foliage_overrides)


func _tune_wind_materials(materials: Array, category: String, overrides: Dictionary) -> void:
	var preset := WindFoliage.get_effective_preset(category, overrides)
	if preset.is_empty():
		return
	for material in materials:
		if is_instance_valid(material):
			material.set_shader_parameter("sway_speed", preset["sway_speed"])
			material.set_shader_parameter("sway_amplitude", preset["sway_amplitude"])


# ============================================================================
# Reflection probe
# ============================================================================


## Union of every MeshInstance3D's world-space AABB under `root`, or a zero-size AABB
## when the subtree holds no geometry. Decoration beyond the map
## (Constants.BOUNDS_EXEMPT_META, the authored ground skirt) does not count.
##
## Scattered foliage (MultiMeshInstance3D) is deliberately NOT included. Headless stores
## no MultiMesh instance data at all -- verified 2026-09-21: `buffer` is empty and
## `get_instance_transform()` reads back identity, so both the node's `get_aabb()` and
## any transform-derived box are unavailable in CI, and bounds built from them would
## differ silently between headless and a real renderer. Excluding the canopy costs
## nothing that exists today: geometry outside the probe box simply keeps the sky
## reflection it already gets, and the terrain -- the surface this is meant to improve --
## is always inside. This also matches CameraController's own map-bounds walk.
static func compute_map_bounds(root: Node) -> AABB:
	var bounds := AABB()
	var found := false
	var grids: Array[GroundGrid] = []
	for mesh_inst: MeshInstance3D in _mesh_instances(root, [], grids):
		var world_aabb := mesh_inst.global_transform * mesh_inst.mesh.get_aabb()
		bounds = world_aabb if not found else bounds.merge(world_aabb)
		found = true
	# The displaced grid's tiles are flat meshes (exempt): the grid's own box, from its tiles' ranges.
	for grid in grids:
		bounds = grid.world_bounds() if not found else bounds.merge(grid.world_bounds())
		found = true
	return bounds


static func _mesh_instances(
	node: Node, out: Array[MeshInstance3D] = [], grids: Array[GroundGrid] = []
) -> Array[MeshInstance3D]:
	if node is GroundGrid:
		grids.append(node)
	if (
		node is MeshInstance3D
		and (node as MeshInstance3D).mesh
		and not node.has_meta(Constants.BOUNDS_EXEMPT_META)
	):
		out.append(node)
	for child in node.get_children():
		_mesh_instances(child, out, grids)
	return out


## The world-space box a reflection probe should cover for a map with these bounds:
## the map's own bounds plus a proportional margin, floored to PROBE_MIN_HEIGHT so a
## flat map still encloses a volume. `skirt_m` widens it in X and Z by that much more on
## each side: an authored map's ground skirt, where its rivers run on past the edge (P6-1),
## so their water reflects what the map's does, not the open sky's radiance (under a low sun
## that glittered white past the edge beside the in-map river). Kept separate from the node
## so it can be reasoned about (and tested) without a scene.
static func compute_probe_box(map_bounds: AABB, skirt_m: float = 0.0) -> AABB:
	var margin := map_bounds.size * PROBE_MARGIN_FACTOR + Vector3(skirt_m, 0.0, skirt_m)
	var box := AABB(map_bounds.position - margin, map_bounds.size + margin * 2.0)
	if box.size.y < PROBE_MIN_HEIGHT:
		box.position.y -= (PROBE_MIN_HEIGHT - box.size.y) * 0.5
		box.size.y = PROBE_MIN_HEIGHT
	return box


## Create (or re-size) the level's ReflectionProbe over the currently loaded map.
##
## Every environment preset asks for REFLECTION_SOURCE_SKY, so without a probe anything
## that cannot see open sky gets no environmental reflection at all. A probe is anchored
## in world space, unlike SDFGI's camera-centered cascades, so it is unaffected by the
## orthographic camera moving away as camera.size grows.
##
## Does nothing when the map has no geometry to bound. Idempotent: re-applying (say on a
## preset change) re-sizes the existing probe rather than stacking a second one.
func apply_reflection_probe(world_viewport: Node) -> void:
	if not is_instance_valid(_game_map) or not ("map_container" in _game_map):
		return
	var map_container: Node = _game_map.map_container
	if map_container == null:
		return
	var bounds := compute_map_bounds(map_container)
	if bounds.size == Vector3.ZERO:
		return
	if not is_instance_valid(_reflection_probe):
		_reflection_probe = ReflectionProbe.new()
		_reflection_probe.name = "LevelReflectionProbe"
		world_viewport.add_child(_reflection_probe)
	var authored := map_container.find_children("AuthoredTerrain", "Node3D", true, false)
	var skirt_m := AuthoredTerrain.skirt_width_m() if not authored.is_empty() else 0.0
	configure_reflection_probe(_reflection_probe, bounds, skirt_m)


## Size and place a ReflectionProbe over a map with these bounds (`skirt_m`:
## compute_probe_box).
##
## UPDATE_ONCE, not UPDATE_ALWAYS: the map is static once loaded, so the cubemap is
## captured a single time at level load rather than re-rendered per frame -- that is
## what keeps this affordable. interior stays false so the sky still reaches the
## capture; it is the main ambient source in most outdoor presets. The cull mask leaves
## an authored map's scatter out (SCATTER_RENDER_LAYER), so when the capture happens does
## not change what it sees.
static func configure_reflection_probe(
	probe: ReflectionProbe, map_bounds: AABB, skirt_m: float = 0.0
) -> void:
	var box := compute_probe_box(map_bounds, skirt_m)
	probe.size = box.size
	probe.position = box.get_center()
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	probe.interior = false
	probe.cull_mask = PROBE_CULL_MASK


# ============================================================================
# Environment Application
# ============================================================================


## Apply environment settings from level data.
## Map defaults are passed through as a layer — when preset is ""
## (no explicit choice), the map's embedded environment is used as the base.
func apply_level_environment(level_data: LevelData, world_viewport: Node) -> void:
	# Classic writes first (the painted look, if any, lets go so it remembers Classic's values).
	# A new level: the painted surfaces let go of the last map before this one's are painted.
	_cancel_warmup_hold()
	_release_painter()
	_publish_painted({})
	# A new world: PainterWarmup's pipelines so far belong to another one (see _painter_warm).
	_world_stale = true
	_look = level_data.look
	_preset = level_data.environment_preset
	_sun_settings = level_data.visual_settings.sun
	# Create WorldEnvironment if it doesn't exist
	if not is_instance_valid(_world_environment):
		_world_environment = WorldEnvironment.new()
		_world_environment.name = "LevelEnvironment"
		world_viewport.add_child(_world_environment)

	(
		EnvironmentPresets
		. apply_to_world_environment(
			_world_environment,
			level_data.environment_preset,
			level_data.environment_overrides,
			_map_sky_resource,
			_map_environment_config,
		)
	)
	_remember_sky_key(level_data.environment_preset, level_data.environment_overrides)
	_push_water_ambient_reflection_uniform()

	var rendering_toggles_config := ConfigFile.new()
	var err := rendering_toggles_config.load(Paths.SETTINGS_PATH)
	if err != OK and err != ERR_FILE_NOT_FOUND:
		push_warning(
			"LevelEnvironmentManager: failed to load settings for rendering toggles: %d" % err
		)
	apply_rendering_toggles(
		rendering_toggles_config.get_value(
			"graphics", "ssao_enabled", Constants.RENDERING_TOGGLES_DEFAULTS["ssao_enabled"]
		),
		rendering_toggles_config.get_value(
			"graphics", "ssr_enabled", Constants.RENDERING_TOGGLES_DEFAULTS["ssr_enabled"]
		),
		rendering_toggles_config.get_value(
			"graphics", "sdfgi_enabled", Constants.RENDERING_TOGGLES_DEFAULTS["sdfgi_enabled"]
		),
	)

	# Map geometry is already parented under MapContainer by this point (see
	# LevelPlayLoader._finalize_map_loading), so its bounds are measurable here.
	apply_reflection_probe(world_viewport)

	# Create the default sun light if it doesn't exist, then configure it per
	# level_data.visual_settings.sun (mode, direction, color, energy, shadows).
	if not is_instance_valid(_sun_light):
		_sun_light = DirectionalLight3D.new()
		_sun_light.name = "LevelSunLight"
		_sun_light.shadow_blur = 2.0
		# Leave directional_shadow_mode at its engine default (cascaded
		# PARALLEL_4_SPLITS). Explicitly forcing SHADOW_ORTHOGONAL (the
		# simplest, single-frustum mode) produced no visible shadows at all
		# in this project's camera setup -- confirmed by visual A/B test:
		# switching away from SHADOW_ORTHOGONAL is what made shadows appear,
		# most likely because the single-frustum fit degenerates against this
		# project's orthogonal Camera3D (see the "Near-plane culling fix" note
		# in game_map.gd for its unusual near=0.001/far=1000 range). That no longer holds
		# with today's camera rig: the Shadow cascades setting's Single choice
		# (ShadowCascades.SINGLE) uses SHADOW_ORTHOGONAL and draws shadows at the home view
		# and zoom 20 (card gpuoptions, 2026-11-09), only softer and fainter far away.
		#
		# Godot's engine defaults for the biases (shadow_bias=0.1,
		# shadow_normal_bias=2.0) are tuned for room/building-scale geometry.
		# Tokens are small (well under 1 unit tall), so the default
		# normal_bias pushes the shadow-map lookup far enough off the surface
		# that small props can lose their shadow entirely ("peter-panning").
		# SUN_SHADOW_BIAS and SUN_SHADOW_NORMAL_BIAS keep shadows attached to
		# small objects while keeping the soft-shadow stripes off the terrain.
		#
		# shadow_enabled, light_angular_distance, and shadow_opacity are NOT set
		# here -- they are per-level artistic settings written by
		# DefaultSun.apply() on every _configure_sun_light() call. The biases
		# below are engine tuning for this project's object scale and stay fixed.
		_sun_light.shadow_bias = SUN_SHADOW_BIAS
		_sun_light.shadow_normal_bias = SUN_SHADOW_NORMAL_BIAS
		_sun_light.directional_shadow_max_distance = SUN_SHADOW_MAX_DISTANCE
		_sun_light.directional_shadow_blend_splits = SUN_SHADOW_BLEND_SPLITS
		# The Shadow cascades setting: its default (Blended) is exactly the two lines above
		# (four splits, SUN_SHADOW_BLEND_SPLITS); the other choices drop the blend or the splits.
		ShadowCascades.apply_to(_sun_light, ShadowCascades.current)
		world_viewport.add_child(_sun_light)
	# The rendering toggles above may have taken the sun for Painted: Classic writes it first.
	if _painter != null:
		_painter.call("release_sun")
	_configure_sun_light(level_data.visual_settings.sun)
	_sun_azimuth_deg = level_data.visual_settings.sun.azimuth_degrees
	_sync_sky_view()

	# Apply lo-fi shader parameters. Unlike WorldEnvironment/sun light (freshly
	# recomputed every load) and weather (a fresh WeatherRenderer every load),
	# the lo-fi ShaderMaterial is a single persistent resource reused for this
	# GameMap's whole lifetime, so every parameter must be written on every load
	# or a previous level's value survives.
	#
	# LofiSettings.to_dict() is already complete over the seven level-editable
	# parameters, so the merge is not there to fill gaps in it. It is there for
	# the three parameters LofiSettings deliberately does not model --
	# color_tint, grain_speed and grain_scale -- which are not level-editable
	# and would otherwise keep whatever the previous level left on the material.
	if is_instance_valid(_game_map):
		var lofi_config := Constants.LOFI_DEFAULTS.duplicate()
		lofi_config.merge(level_data.lofi.to_dict(), true)
		_game_map.apply_lofi_overrides(lofi_config)

	_apply_render_style()

	if level_data.environment_preset != "":
		print(
			(
				"LevelEnvironmentManager: Applied environment preset '%s'"
				% level_data.environment_preset
			)
		)
	elif not _map_environment_config.is_empty():
		print("LevelEnvironmentManager: Applied map default environment")
	else:
		print("LevelEnvironmentManager: Applied default environment")


## Apply environment settings to the live WorldEnvironment.
func apply_environment_settings(preset: String, overrides: Dictionary) -> void:
	if is_instance_valid(_world_environment):
		_release_painter_env()
		_preset = preset
		EnvironmentPresets.apply_to_world_environment(
			_world_environment, preset, overrides, _map_sky_resource, _map_environment_config
		)
		_push_water_ambient_reflection_uniform()
		_remember_sky_key(preset, overrides)
		_sync_sky_view()
		_apply_render_style()
	else:
		push_warning("LevelEnvironmentManager: WorldEnvironment is null")


## Apply sun settings to the live sun light (real-time editing). The light must
## already exist -- created by apply_level_environment() at load time.
func apply_sun_settings(settings: SunSettings) -> void:
	if not is_instance_valid(_sun_light):
		push_warning("LevelEnvironmentManager: sun light is null")
		return
	if _painter != null:
		_painter.call("release_sun")
	_sun_settings = settings
	_configure_sun_light(settings)
	_sun_azimuth_deg = settings.azimuth_degrees
	_sync_sky_view()
	_apply_render_style()


## Resolve mode ("auto" | "on" | "off") against whether the map brought its own
## lights, then show/hide and (if visible) re-apply the full sun configuration.
func _configure_sun_light(settings: SunSettings) -> void:
	var map_has_lights := not _original_light_energies.is_empty()
	var enabled: bool = settings.mode == "on" or (settings.mode == "auto" and not map_has_lights)
	_sun_light.visible = enabled
	if enabled:
		DefaultSun.apply(_sun_light, settings)
	FoliageLight.publish_sun(_sun_light if enabled else _first_map_sun())


## The first visible directional light the map brought (the painted foliage light follows it
## while the level's own sun is off), or null.
func _first_map_sun() -> DirectionalLight3D:
	for instance_id in _original_light_energies:
		var light = instance_from_id(instance_id)
		if is_instance_valid(light) and light is DirectionalLight3D and light.visible:
			return light as DirectionalLight3D
	return null


## The sky key the resolved config selected, so rotation can be recomputed when
## only the sun changes.
func _remember_sky_key(preset: String, overrides: Dictionary) -> void:
	var config := EnvironmentPresets.get_environment_config(
		preset, overrides, _map_environment_config
	)
	_current_sky_key = String(config.get("sky_preset", ""))


## An HDRI sky turns so its brightest column faces the sun's azimuth (every sun
## mode, so toggling the sun never snaps the sky); gradients stay at zero. The
## sky is also drawn at SKY_ORTHO_FOV_DEG here because apply_to_world_environment
## may have just created the Environment resource.
func _sync_sky_view() -> void:
	if not is_instance_valid(_world_environment) or not _world_environment.environment:
		return
	var environment := _world_environment.environment
	environment.sky_rotation = EnvironmentPresets.sky_rotation_for(
		_sun_azimuth_deg, _current_sky_key
	)
	environment.sky_custom_fov = SKY_ORTHO_FOV_DEG


# ============================================================================
# Accessors
# ============================================================================


func get_world_environment() -> WorldEnvironment:
	return _world_environment


## Return the level's sun light (may be null before a level is loaded).
func get_sun_light() -> DirectionalLight3D:
	return _sun_light


## The sun's shadow max distance for a view whose farthest visible ground point is
## `far_depth` meters from the camera (view depth): SUN_SHADOW_MAX_DISTANCE, or enough more
## that the fade band starts beyond that point. Pure.
##
## Why the view: the orthographic camera sits back along its view axis in proportion to
## camera.size (CameraController._update_camera_offset keeps the near plane above the
## ground), so the top edge of the screen is about 2.5 x camera.size from the camera. A zoom
## of 20 is about 57 m to the top of a 16:9 screen, inside the fixed 100 m, but the
## whole-map zoom (MapViewFit; 52.4 for a 200 ft map) puts the map's far corner 106 m away
## (measured 2026-09-26), past the fade band that starts at 80 m: with the fixed distance the
## whole far half of the map lost its shadows.
static func shadow_distance_for_depth(far_depth: float) -> float:
	var needed := far_depth / SUN_SHADOW_FADE_START + SUN_SHADOW_VIEW_MARGIN
	return maxf(SUN_SHADOW_MAX_DISTANCE, ceilf(needed))


## View depth of the farthest point of the ground plane Y = `ground_y` on screen (the top
## edge for this camera), or 0 when the top edge does not look down at the ground. Pass the
## lowest ground of a sculpted map: lower ground is seen farther away.
static func far_ground_depth(
	camera: Camera3D, viewport_size: Vector2, ground_y: float = 0.0
) -> float:
	var forward := -camera.global_basis.z
	var deepest := 0.0
	for corner in [Vector2.ZERO, Vector2(viewport_size.x, 0.0)]:
		var origin := camera.project_ray_origin(corner)
		var direction := camera.project_ray_normal(corner)
		if direction.y > -0.001:
			continue
		var ground := origin + direction * ((ground_y - origin.y) / direction.y)
		deepest = maxf(deepest, (ground - camera.global_position).dot(forward))
	return deepest


## View depth of the farthest corner of `bounds` (world space). Shadows never need to reach
## past the map, however much empty backdrop a tall window shows above it.
static func far_bounds_depth(camera: Camera3D, bounds: AABB) -> float:
	var forward := -camera.global_basis.z
	var deepest := 0.0
	for i in 8:
		deepest = maxf(deepest, (bounds.get_endpoint(i) - camera.global_position).dot(forward))
	return deepest


## Keeps the sun's shadows reaching the far side of the current view of the map (see
## shadow_distance_for_depth): the nearer of the screen's top edge and the farthest corner
## of `map_bounds` (world space; an empty AABB means the screen alone). The screen edge
## meets the ground at `ground_y`, the lowest ground (authoring passes the sculpted
## terrain's). Never below SUN_SHADOW_MAX_DISTANCE, so a view within the old zoom of 20 is
## unchanged. Returns the distance in effect. MapViewFit.follow() calls it every frame, in
## play and authoring.
func fit_shadow_distance_to_view(
	camera: Camera3D, viewport_size: Vector2, map_bounds: AABB = AABB(), ground_y: float = 0.0
) -> float:
	if not is_instance_valid(_sun_light):
		return 0.0
	var depth := far_ground_depth(camera, viewport_size, ground_y)
	if map_bounds.has_volume() or map_bounds.has_surface():
		depth = minf(depth, far_bounds_depth(camera, map_bounds))
	var wanted := shadow_distance_for_depth(depth)
	if absf(_sun_light.directional_shadow_max_distance - wanted) >= 1.0:
		_sun_light.directional_shadow_max_distance = wanted
	return _sun_light.directional_shadow_max_distance


## The same for a perspective eye at `eye` (EyeShadow): the distance that reaches the map's far
## side from where the eye stands, whatever way it faces. Returns the distance in effect.
## MapViewFit.follow() calls it instead of fit_shadow_distance_to_view while the camera is
## perspective; the first orthographic frame after refits the orthographic way.
func fit_shadow_distance_for_eye(eye: Vector3, map_bounds: AABB, map_scale: float) -> float:
	if not is_instance_valid(_sun_light):
		return 0.0
	var wanted := EyeShadow.distance(eye, map_bounds, map_scale)
	if absf(_sun_light.directional_shadow_max_distance - wanted) >= 1.0:
		_sun_light.directional_shadow_max_distance = wanted
	return _sun_light.directional_shadow_max_distance


## Write the three global rendering-quality toggles (SSAO, SSR, SDFGI) onto the
## live WorldEnvironment. Takes explicit values rather than reading
## settings.cfg itself, so both call sites can supply the right source: the
## level-load path (apply_level_environment()) reads the saved config once,
## while a live Settings-menu change passes the checkboxes' current in-memory
## state directly -- reading from disk here would show a stale (not-yet-saved)
## value on a live toggle.
func apply_rendering_toggles(ssao_enabled: bool, ssr_enabled: bool, sdfgi_enabled: bool) -> void:
	if not is_instance_valid(_world_environment) or not _world_environment.environment:
		return
	_release_painter_env()
	var env := _world_environment.environment
	env.ssao_enabled = ssao_enabled
	env.ssr_enabled = ssr_enabled
	env.sdfgi_enabled = sdfgi_enabled
	# Also how a Settings Apply reaches the live map: RenderStyle.choice is set by then.
	_apply_render_style()


# ============================================================================
# Render style (the painted look, docs/systems/painter.md)
# ============================================================================


## Re-resolves the effective style (RenderStyle.choice, the level's look, its preset) and draws
## the light in it: the Settings Look row and a changed look come in here.
func apply_render_style() -> void:
	var style := get_render_style()
	if style["style"] == RenderStyle.PAINTED and not _painter_warm(style):
		# Not released: the look stays as it is until PainterWarmup is ready (_poll_warmup).
		_hold_for_warmup()
		return
	_release_painter()
	_apply_render_style()


## Sets the level's look field ({"style", "sheet", "mood"}, LevelData.look) and redraws.
func set_look(look: Dictionary) -> void:
	_look = RenderStyle.sanitize_look(look)
	apply_render_style()


## {"style", "sheet", "mood"} the level is drawn in now (RenderStyle.resolve).
func get_render_style() -> Dictionary:
	return RenderStyle.resolve(_look, _preset)


## The painted look's scene host (a PainterScene), null until the first Painted level.
func get_painter() -> RefCounted:
	return _painter


## MapViewFit's ground range (world), [param relief] (0 to 1) for the valley air (eased after an
## edit, [param eased]; PainterScene.set_ground) and world [param bounds] for the life (place).
func set_valley_ground(ground: Vector2, bounds := AABB(), eased := false, relief := 1.0) -> void:
	_valley_ground = ground
	_valley_relief = relief
	_map_bounds = bounds if bounds.size.x > 0.0 else _map_bounds
	if _painter != null:
		_painter.call("set_ground", ground, eased, relief)
		_attach_air()
	if is_instance_valid(_life):
		_life.call("place", _map_bounds, _valley_ground)


## Draws Painted's life in the air (PainterLife) for the [param style] and sun [param elevation]
## taken (hidden when not [param taken]): made beside the WorldEnvironment on first use and placed
## over the map; the mist is a morning's while the level's time of day is before noon.
func _draw_life(style: Dictionary, elevation: float, taken: bool) -> void:
	if not taken or not is_instance_valid(_world_environment):
		if is_instance_valid(_life):
			_life.visible = false
		return
	if not is_instance_valid(_life) and _world_environment.get_parent() != null:
		_life = (load(PAINTER_LIFE) as GDScript).new()
		_world_environment.get_parent().add_child(_life)
		_life.call("place", _map_bounds, _valley_ground)
	var morning := _sun_settings == null or _sun_settings.time_of_day < 12.0
	if is_instance_valid(_life):
		_life.call("draw", style["sheet"], style["mood"], elevation, morning)


## Puts Painted's air pass (PainterAir) in the WorldEnvironment's compositor once the painter has
## made it. It stays there: outside Painted its amounts are 0 and it draws nothing.
func _attach_air() -> void:
	var effect: CompositorEffect = _painter.get("air") if _painter != null else null
	if effect == null or not is_instance_valid(_world_environment):
		return
	effect.set(&"viewport", _world_environment.get_viewport())
	var compositor := _world_environment.compositor
	if compositor != null and compositor.compositor_effects.has(effect):
		return
	compositor = Compositor.new()
	compositor.compositor_effects = [effect]
	_world_environment.compositor = compositor


## Draws the light in the effective style. Under Classic it lets go of anything Painted held;
## under Painted the scene host takes the Environment and the sun for the level sun's elevation.
## Always after the Classic writes of the same apply (see PainterScene's header).
func _apply_render_style() -> void:
	var style := get_render_style()
	if style["style"] != RenderStyle.PAINTED:
		_cancel_warmup_hold()
		_draw_life(style, 0.0, false)
		if _painter != null and _painter.call("is_active"):
			_release_painter()
			_after_style_change()
		_publish_painted({})
		return
	if not _painter_warm(style):
		# An interactive switch: the Painted pipelines compile on a worker (PainterWarmup) and the
		# look stays as it is until they are ready, instead of freezing the window on the compile.
		_hold_for_warmup()
		return
	_cancel_warmup_hold()
	if _painter == null:
		_painter = (load(PAINTER_SCENE) as GDScript).new()
	_painter.set("ground", _valley_ground)
	_painter.set("relief", _valley_relief)
	var env: Environment = (
		_world_environment.environment if is_instance_valid(_world_environment) else null
	)
	var sun: DirectionalLight3D = _sun_light if is_instance_valid(_sun_light) else null
	var elevation := _sun_settings.elevation_degrees if _sun_settings != null else 45.0
	var taken: bool = _painter.call("take", env, sun, style["sheet"], style["mood"], elevation)
	_attach_air()
	_draw_life(style, elevation, taken)
	_after_style_change()
	_publish_painted(
		{"sheet": style["sheet"], "mood": style["mood"], "elevation": elevation} if taken else {}
	)


## Whether the painter's shaders are compiled for `style` (PainterWarmup, which it starts). The
## first check after a level's environment apply asks for a new run even after an earlier one
## finished, so the pipelines are made for this level's world (a run made at the title, or for
## the last level, left the level's own first draws to compile on the main thread: measured with
## the caches off, three frames of 1.0 to 1.8 s), and nothing is taken until it is done: the
## look is applied only over a world whose pipelines exist.
func _painter_warm(style: Dictionary) -> bool:
	var warmup := load(PAINTER_WARMUP) as GDScript
	if not bool(warmup.call("available")):
		return true
	var again := _world_stale
	_world_stale = false
	warmup.call("request", again)
	# The sheet is read only once the worker is done with it (PainterWarmup parses the default one).
	if not bool(warmup.call("is_ready", false)):
		return false
	var elevation := _sun_settings.elevation_degrees if _sun_settings != null else 45.0
	var bare: bool = warmup.call("needs_bare", style["sheet"], style["mood"], elevation)
	return bool(warmup.call("is_ready", bare))


## True while a switch to Painted waits for PainterWarmup: a level load keeps its loading overlay
## up until this is false (LevelLoader).
func painter_pending() -> bool:
	return _warmup_held


## Draws the painted look once PainterWarmup is ready: polled each frame until then.
func _hold_for_warmup() -> void:
	if _warmup_held:
		return
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null:
		return
	_warmup_held = true
	tree.process_frame.connect(_poll_warmup)


func _poll_warmup() -> void:
	var style := get_render_style()
	if style["style"] == RenderStyle.PAINTED and not _painter_warm(style):
		return
	_cancel_warmup_hold()
	_apply_render_style()


func _cancel_warmup_hold() -> void:
	if not _warmup_held:
		return
	_warmup_held = false
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null and tree.process_frame.is_connected(_poll_warmup):
		tree.process_frame.disconnect(_poll_warmup)


## Emits painted_look_changed when `state` differs from the last one (see the signal). A Painted
## state first points the PainterSurfaces that follows it (made on the first one) at this table's
## map container: this manager lives on while every entry into play makes a new GameMap, so a
## surfaces host attached once followed the first table's freed container and never painted a
## second level (painter-trees-fix).
func _publish_painted(state: Dictionary) -> void:
	# Before the unchanged-state return: the flag is static and outlives the manager that set it.
	TokenGhost.set_painted(not state.is_empty(), Engine.get_main_loop() as SceneTree)
	FireVariants.set_painted(not state.is_empty())
	if state == _painted_state:
		return
	_painted_state = state
	if not state.is_empty() and is_instance_valid(_game_map):
		var container: Variant = _game_map.get("map_container")
		if container is Node3D:
			if _surfaces == null:
				_surfaces = (load(PAINTER_SURFACES) as GDScript).new()
			_surfaces.call("attach", self, container)
	painted_look_changed.emit(state)


## The light changed under the foliage and the water: publish the sun and the ambient again.
func _after_style_change() -> void:
	_push_water_ambient_reflection_uniform()
	if is_instance_valid(_sun_light) and _sun_light.visible:
		FoliageLight.publish_sun(_sun_light)
		if _painter != null and float(_painter.get("key_weight")) >= 0.0:
			FoliageLight.publish_weight(float(_painter.get("key_weight")))


func _release_painter() -> void:
	if _painter != null:
		_painter.call("release")


func _release_painter_env() -> void:
	if _painter != null:
		_painter.call("release_env")


## Push the level's actual ambient/sky color to the water shader's
## water_ambient_reflection_color global uniform, so the "realistic" Water
## Style's fresnel sky-blend (see sky_blend_strength in water.gdshader) tracks
## the current level's atmosphere instead of a hardcoded default.
func _push_water_ambient_reflection_uniform() -> void:
	if not is_instance_valid(_world_environment) or not _world_environment.environment:
		return
	var env := _world_environment.environment
	var ambient := env.ambient_light_color * env.ambient_light_energy
	RenderingServer.global_shader_parameter_set(
		"water_ambient_reflection_color", Vector3(ambient.r, ambient.g, ambient.b)
	)
	# The same ambient tints avatar figures (shaders/avatar_figure.gdshader), so a figure
	# sits in a sunset or a dungeon even where it shows unlit paint.
	RenderingServer.global_shader_parameter_set(
		"figure_ambient", Vector3(ambient.r, ambient.g, ambient.b)
	)


func get_map_environment_config() -> Dictionary:
	return _map_environment_config


func get_map_sky_resource() -> Sky:
	return _map_sky_resource


# ============================================================================
# Cleanup
# ============================================================================


## Clear environment state (called when level is unloaded).
func clear() -> void:
	_cancel_warmup_hold()
	_release_painter()
	_publish_painted({})
	_look = {}
	_preset = ""
	_sun_settings = null
	_original_light_energies.clear()
	_wind_materials.clear()
	_foliage_overrides = {}
	_foliage_overrides_applied = false
	if is_instance_valid(_world_environment):
		_world_environment.queue_free()
		_world_environment = null
	if is_instance_valid(_sun_light):
		_sun_light.queue_free()
		_sun_light = null
	if is_instance_valid(_reflection_probe):
		_reflection_probe.queue_free()
		_reflection_probe = null
	_map_environment_config = {}
	_map_sky_resource = null
	_current_sky_key = ""
	_sun_azimuth_deg = 0.0
