class_name DebugRenderToggles
extends Node

## Discoverable, clickable performance-diagnostic toggles shown alongside the F3
## PerformanceOverlay -- deliberately not raw hotkeys, so they are discoverable.
##
## The four visibility/shadow toggles reset to their default (current shipped
## behavior) on every map reload -- state is never persisted across a map switch. Three
## of the four default pressed=on ("Foliage visible", "Tree shadows", "Map shadows");
## "Grass shadows" defaults unchecked/off, since grass does not cast real shadows by
## default (a measured perf fix -- see _DEFAULT_OFF_CHECKBOX_KEYS' docstring). Checking
## any shadow checkbox restores real shadow casting for that category, for diagnosis.
## Foliage antialiasing is not a toggle here: it is a persisted graphics setting -- see
## VisualEffectsController.set_foliage_antialiasing_level().
##
## "Trivial foliage shader", "Unshaded foliage (full textures)", and "Cheap lighting
## foliage" are three further, differently-defaulted (pressed=off), mutually exclusive
## toggles that each swap every wind-foliage material to a debug shader:
## - Trivial: albedo texture only, unshaded, no ORM/normal sampling, no lighting.
##   If this alone recovers the framerate, the cost is somewhere in the real
##   shader's fragment stage generally (either texture traffic or lighting).
## - Unshaded (full textures): samples the exact same textures as the real shader
##   (albedo, ORM, optional normal) but still skips Godot's lighting pass. If this
##   ALSO recovers the framerate, the cost is the lighting/BRDF evaluation, not the
##   texture reads; if it stays slow like the real shader, the cost is the texture
##   reads themselves.
## Both of the above showed the cost is the lighting evaluation (Godot's
## diffuse_burley + specular_schlick_ggx), not texture bandwidth: an M1 Xcode/
## Instruments GPU capture also showed the fragment stage dominating by ~10x
## any other stage.
## - Cheap lighting: a candidate fix, not another isolation shader -- identical
##   PBR texture sampling and wind sway to the real shader, but
##   diffuse_lambert + specular_disabled instead of diffuse_burley +
##   specular_schlick_ggx. It is a toggle rather than the shipped default so the
##   visual difference can be judged in-game.
## See WindFoliage.get_shader_debug_trivial()/get_shader_debug_unshaded()/
## get_shader_debug_cheap_lighting() and shaders/wind_foliage_debug_trivial.gdshader /
## wind_foliage_debug_unshaded.gdshader / wind_foliage_debug_cheap_lighting.gdshader.
##
## "Cheap lighting" alone does NOT recover the framerate on the M1, even though
## "Unshaded (full textures)" -- with identical texture sampling -- does.
## The difference between those two is that unshaded skips Godot's ENTIRE lighting
## pipeline (direct BRDF, shadow-map sampling, and ambient/GI lookups), while cheap
## lighting only swaps the direct BRDF term and still pays for whatever else "shaded"
## costs. "Sun shadows" isolates one specific candidate within that gap: it flips the
## level's DirectionalLight3D's own shadow_enabled (found via _find_directional_light,
## since the sun light is a sibling of map_container under the world SubViewport, not
## a descendant of it) -- unlike "Tree/Grass/Map shadows" above, which control whether
## that geometry CASTS a shadow, this controls whether the light casts one at all
## (and therefore whether every lit fragment pays for a shadow-map lookup). If turning
## this off recovers the framerate with the real (unmodified) foliage shader, the cost
## is shadow-map sampling, not the BRDF math cheap lighting targeted.
##
## The cost is the filter, not the casters: with "Grass shadows" off (grass is not a shadow
## CASTER) the framerate recovers only 2-3 FPS, far short of disabling "Sun shadows" entirely,
## which rules out caster instance count as the driver. A soft_shadow_filter_quality of 5
## (SHADOW_QUALITY_SOFT_ULTRA) is the most expensive PCF filter setting, applied
## per-fragment to every shaded pixel regardless of which geometry it belongs to --
## consistent with both of the above results (the project default is High; the tiers'
## measured cost is in docs/history/performance_log.md "Shadow quality tiers").
## "Hard sun shadows" tests this directly via
## RenderingServer.directional_soft_shadow_filter_set_quality(), swapping to
## SHADOW_QUALITY_HARD (no filtering) without touching the light's shadow_enabled or
## any material/shader. This is a global renderer setting, not tied to a specific
## node, so unlike the other toggles above it needs no map_container/world_viewport
## lookup -- just a direct RenderingServer call.

## Value the "Baked foliage AO" checkbox writes to every foliage material's
## baked_ao_strength uniform when checked -- the full baked ORM occlusion channel,
## for A/B against WindFoliage.BAKED_AO_STRENGTH (the shipped default, which ignores
## it). Exists to compare an export with self-occluded, near-black AO against one that
## writes white AO.
const DEBUG_BAKED_AO_STRENGTH: float = 1.0

## Checkbox keys refresh() should default to UNPRESSED (unlike the remaining
## visibility/shadow toggles, which default pressed=on to match current shipped
## behavior).
const _DEFAULT_OFF_CHECKBOX_KEYS := ["hard_sun_shadows", "grass_shadows", "baked_foliage_ao"]

## Checkbox keys in the same order they appear in the panel, so toggle_by_index()
## (and therefore the digit-key shortcuts) match what a reader sees on screen.
const PANEL_ORDER_KEYS := [
	"foliage_visible",
	"tree_shadows",
	"grass_shadows",
	"map_shadows",
	"sun_shadows",
	"hard_sun_shadows",
	"baked_foliage_ao",
]

## One tooltip line per PANEL_ORDER_KEYS entry (same order). These are performance
## diagnostics for A/B runs (docs/PERFORMANCE.md), not player settings: the player-facing
## options are in Settings > Graphics.
const TIPS := [
	"Show or hide every tree and grass MultiMesh.",
	"Whether tree MultiMeshes cast shadows.",
	"Whether grass MultiMeshes cast shadows (off in the shipped build).",
	"Whether map meshes cast shadows.",
	"Whether the sun light casts shadows at all.",
	"Swap the sun's soft shadow filter for the hard one, to isolate filter cost.",
	"Apply the full baked ORM occlusion channel to foliage instead of the shipped strength.",
]

var _foliage_visible: bool = true
var _tree_shadows: bool = true
## Default false, unlike the other three visibility/shadow toggles above: grass no
## longer casts real shadows by default (see _DEFAULT_OFF_CHECKBOX_KEYS' docstring).
var _grass_shadows: bool = false
var _map_shadows: bool = true
var _sun_shadows: bool = true
var _hard_sun_shadows: bool = false

## Whether the baked ORM occlusion channel is currently applied to foliage (see
## DEBUG_BAKED_AO_STRENGTH). Off by default to match WindFoliage.BAKED_AO_STRENGTH.
var _baked_foliage_ao: bool = false

var _map_container: Node3D = null
## Root to search for the level's DirectionalLight3D (see _sun_light) -- the sun light
## is a sibling of map_container under the world SubViewport, not a descendant of it,
## so it needs its own search root distinct from _map_container.
var _world_viewport: SubViewport = null

var _tree_multimeshes: Array[MultiMeshInstance3D] = []
var _grass_multimeshes: Array[MultiMeshInstance3D] = []
var _map_meshes: Array[MeshInstance3D] = []
## Every wind-foliage ShaderMaterial in the current map, cached once per map
## load (see _collect_nodes()).
var _foliage_shader_materials: Array[ShaderMaterial] = []
## The level's sun light, if any -- re-found on every refresh() since
## LevelEnvironmentManager may recreate it per map load. See "Sun shadows" in this
## class's docstring.
var _sun_light: DirectionalLight3D = null

var _panel: PanelContainer
var _checkboxes: Dictionary = {}  # String -> CheckBox


## Current state of every toggle, keyed by the exact CSV column name
## PerformanceLogFormatter uses for each -- PerformanceOverlay reads this directly
## when writing a log row.
func get_toggle_states() -> Dictionary:
	return {
		"toggle_foliage_visible": _foliage_visible,
		"toggle_tree_shadows": _tree_shadows,
		"toggle_grass_shadows": _grass_shadows,
		"toggle_map_shadows": _map_shadows,
		"toggle_sun_shadows": _sun_shadows,
		"toggle_hard_sun_shadows": _hard_sun_shadows,
		"toggle_baked_foliage_ao": _baked_foliage_ao,
	}


## Flip the toggle at [param index] in panel order, as if its checkbox were clicked.
## Assigning `button_pressed` fires the checkbox's `toggled` signal, so every existing
## handler (including the mutual-exclusion logic between the three foliage debug
## shaders) runs unchanged -- this is only an alternative way to reach them.
##
## The checkbox panel is clickable through the validation bridge: it is hit-testable, but
## `controls` reports a Control's center in CANVAS space while a raw `click` takes WINDOW
## pixels, so a raw click sent at the reported center lands somewhere else entirely -- on the 3D
## map, per `hovered_control` -- while still answering ok. `click_control` converts between the
## two spaces itself (see
## ValidationBridge._canvas_to_injected_point) and drives these checkboxes reliably;
## measured 8/8 on "Baked foliage AO" at a 1278x1360 window over a 1920x2043 viewport,
## both frozen and running. Neither the perf-overlay CanvasLayer nor its
## MOUSE_FILTER_IGNORE container blocks anything: Godot still hit-tests the children of
## an IGNORE Control, and only skips the IGNORE Control itself.
##
## The digit keys exist because sweeping ten switches by keystroke is faster and needs no
## Control lookup.
func toggle_by_index(index: int) -> void:
	if index < 0 or index >= PANEL_ORDER_KEYS.size():
		return
	var checkbox: CheckBox = _checkboxes.get(PANEL_ORDER_KEYS[index])
	if checkbox:
		checkbox.button_pressed = not checkbox.button_pressed


func setup(game_map: GameMap) -> void:
	_map_container = game_map.map_container
	_world_viewport = game_map.world_viewport
	_create_panel(game_map)
	refresh()


func set_panel_visible(should_be_visible: bool) -> void:
	if _panel:
		_panel.visible = should_be_visible


## Re-collect node references against the currently loaded map and reset every
## toggle to its default state -- pressed=on for every visibility/shadow toggle
## except "grass_shadows", which defaults to off/unchecked (see
## _DEFAULT_OFF_CHECKBOX_KEYS' docstring for why). Called once from setup() and again from
## GameMap.notify_map_loaded() whenever a new map finishes loading -- map_container's
## previous children have been queue_freed and, because map loading awaits across a
## frame, are out of the tree by then, and no toggle persists across a map switch
## (design spec, "Toggles (v1)"). Without this, the cached node lists from the first
## map would go stale (pointing at freed nodes) and the newly loaded map's foliage
## would never be collected at all.
func refresh() -> void:
	_tree_multimeshes.clear()
	_grass_multimeshes.clear()
	_map_meshes.clear()
	_collect_nodes()
	_foliage_visible = true
	_tree_shadows = true
	_grass_shadows = false
	_map_shadows = true
	_sun_shadows = true
	# Global renderer setting, not tied to the previous map's nodes -- must be
	# explicitly restored here (unlike _original_foliage_shaders below) since it
	# doesn't get reset just because the map's scene tree was torn down. Reads the
	# player's persisted choice fresh via _get_configured_shadow_quality() rather than
	# a value snapshotted once at startup.
	_hard_sun_shadows = false
	# Only when it differs: the engine's setter clears every 3D shader's pipelines even for the
	# same tier, which raced the painter warm-up's workers at each map load (SunShadowQuality).
	SunShadowQuality.set_quality(_get_configured_shadow_quality())
	# Same desync this class's _DEFAULT_OFF_CHECKBOX_KEYS docstring describes for
	# "grass_shadows": the new map's foliage materials are fresh (WindFoliage.apply_material
	# pins baked_ao_strength back to BAKED_AO_STRENGTH on every one of them), so leaving this
	# true here would make get_toggle_states() report the checkbox on while the actual
	# uniform is already back at its shipped value.
	_baked_foliage_ao = false
	for key in _checkboxes:
		_checkboxes[key].set_pressed_no_signal(key not in _DEFAULT_OFF_CHECKBOX_KEYS)


func _collect_nodes() -> void:
	if _world_viewport:
		_sun_light = _find_directional_light(_world_viewport)
	if not _map_container:
		return
	_collect_multimeshes_by_category(_map_container, "tree", _tree_multimeshes)
	_collect_multimeshes_by_category(_map_container, "grass", _grass_multimeshes)
	_collect_mesh_instances(_map_container, _map_meshes)
	_foliage_shader_materials = WindFoliage.collect_foliage_shader_materials(_map_container)


func _create_panel(overlay_parent: GameMap) -> void:
	var labels: PackedStringArray = [
		"Foliage visible",
		"Tree shadows",
		"Grass shadows",
		"Map shadows",
		"Sun shadows",
		"Hard sun shadows",
		"Baked foliage AO",
	]
	var result: Dictionary = MapOverlayUtils.create_checkbox_panel(labels)
	_panel = result.panel
	var checkboxes: Array[CheckBox] = result.checkboxes
	for i in PANEL_ORDER_KEYS.size():
		checkboxes[i].tooltip_text = "%s (key %d)\n%s" % [labels[i], (i + 1) % 10, TIPS[i]]
	_checkboxes = {
		"foliage_visible": checkboxes[0],
		"tree_shadows": checkboxes[1],
		"grass_shadows": checkboxes[2],
		"map_shadows": checkboxes[3],
		"sun_shadows": checkboxes[4],
		"hard_sun_shadows": checkboxes[5],
		"baked_foliage_ao": checkboxes[6],
	}
	# Stacked below PerformanceOverlay's metrics panel inside GameMap's shared perf
	# overlay VBoxContainer (see GameMap.get_perf_overlay_container()) -- the container
	# flows both panels automatically, so no hardcoded Y offset to keep in sync here.
	overlay_parent.get_perf_overlay_container().add_child(_panel)

	_checkboxes["foliage_visible"].toggled.connect(_on_foliage_visible_toggled)
	_checkboxes["tree_shadows"].toggled.connect(_on_tree_shadows_toggled)
	_checkboxes["grass_shadows"].toggled.connect(_on_grass_shadows_toggled)
	_checkboxes["map_shadows"].toggled.connect(_on_map_shadows_toggled)
	_checkboxes["sun_shadows"].toggled.connect(_on_sun_shadows_toggled)
	_checkboxes["hard_sun_shadows"].toggled.connect(_on_hard_sun_shadows_toggled)
	_checkboxes["baked_foliage_ao"].toggled.connect(_on_baked_foliage_ao_toggled)


func _on_foliage_visible_toggled(pressed: bool) -> void:
	_foliage_visible = pressed
	for mm_inst in _tree_multimeshes:
		if is_instance_valid(mm_inst):
			mm_inst.visible = pressed
	for mm_inst in _grass_multimeshes:
		if is_instance_valid(mm_inst):
			mm_inst.visible = pressed


func _on_tree_shadows_toggled(pressed: bool) -> void:
	_tree_shadows = pressed
	_apply_shadow_setting(_tree_multimeshes, pressed)


func _on_grass_shadows_toggled(pressed: bool) -> void:
	_grass_shadows = pressed
	_apply_shadow_setting(_grass_multimeshes, pressed)


func _on_map_shadows_toggled(pressed: bool) -> void:
	_map_shadows = pressed
	_apply_shadow_setting(_map_meshes, pressed)


## Unlike the three _apply_shadow_setting-based toggles above (which control whether
## a given category of geometry CASTS a shadow), this controls whether the sun light
## casts one AT ALL -- and therefore whether every lit fragment anywhere on the map
## pays for a shadow-map lookup. See this class's own docstring for why this toggle
## exists.
func _on_sun_shadows_toggled(pressed: bool) -> void:
	_sun_shadows = pressed
	if is_instance_valid(_sun_light):
		_sun_light.shadow_enabled = pressed


## Global renderer setting, not tied to _sun_light or any material -- swaps between
## SHADOW_QUALITY_HARD (no PCF filtering) and _get_configured_shadow_quality() (the
## player's persisted Shadow Quality setting) to isolate filter-quality cost
## specifically, independent of "Sun shadows" above (which removes shadows entirely)
## or any foliage shader.
func _on_hard_sun_shadows_toggled(pressed: bool) -> void:
	_hard_sun_shadows = pressed
	var quality := (
		RenderingServer.SHADOW_QUALITY_HARD if pressed else _get_configured_shadow_quality()
	)
	SunShadowQuality.set_quality(quality)


## Writes DEBUG_BAKED_AO_STRENGTH (checked) or WindFoliage.BAKED_AO_STRENGTH (unchecked)
## to every cached foliage ShaderMaterial's baked_ao_strength uniform. Uses
## _foliage_shader_materials so materials hidden by "Foliage visible" are covered too.
func _on_baked_foliage_ao_toggled(pressed: bool) -> void:
	_baked_foliage_ao = pressed
	var strength := DEBUG_BAKED_AO_STRENGTH if pressed else WindFoliage.BAKED_AO_STRENGTH
	for mat in _foliage_shader_materials:
		if is_instance_valid(mat):
			mat.set_shader_parameter("baked_ao_strength", strength)


## Read the player's persisted Shadow Quality choice (Settings > Graphics)
## from user://settings.cfg -- the same source SettingsMenu._load_settings()
## and apply_startup_graphics_settings() read from -- so "Hard sun shadows"
## and refresh() restore the player's actual setting instead of a value
## snapshotted once at startup, which would go stale the moment the player
## changes Shadow Quality mid-session. Falls back to SettingsMenu.DEFAULT_SHADOW_QUALITY,
## through the same SettingsMenu.saved_shadow_quality every read site uses, when
## settings.cfg has no saved value yet.
static func _get_configured_shadow_quality() -> int:
	var config := ConfigFile.new()
	config.load(Paths.SETTINGS_PATH)
	return SettingsMenu.saved_shadow_quality(config)


## Recursively collect visible MultiMeshInstance3D nodes tagged with the given
## wind_foliage_category (set by ScatterGlbUtils._build_multimesh_from_transforms, see
## WindFoliage.classify_category). Any
## category, since tree and grass shadows are toggled independently here.
static func _collect_multimeshes_by_category(
	node: Node, category: String, result: Array[MultiMeshInstance3D]
) -> void:
	for child in node.get_children():
		if (
			child is MultiMeshInstance3D
			and child.visible
			and child.get_meta("wind_foliage_category", "") == category
		):
			result.append(child as MultiMeshInstance3D)
		_collect_multimeshes_by_category(child, category, result)


## Recursively collect all visible MeshInstance3D nodes with geometry.
## Foliage is MultiMeshInstance3D, a
## different node type, so it is never included here.
static func _collect_mesh_instances(node: Node, result: Array[MeshInstance3D]) -> void:
	for child in node.get_children():
		if child is MeshInstance3D and child.visible:
			var mesh_inst := child as MeshInstance3D
			if mesh_inst.mesh:
				result.append(mesh_inst)
		_collect_mesh_instances(child, result)


## Recursively find the first DirectionalLight3D under [param node] -- the level's sun
## light (LevelEnvironmentManager._sun_light), which lives as a sibling of
## map_container under the world SubViewport rather than inside map_container itself,
## so it needs its own search separate from the MultiMesh/MeshInstance3D collectors
## above. Returns the first match; a level is expected to have at most one sun light.
static func _find_directional_light(node: Node) -> DirectionalLight3D:
	for child in node.get_children():
		if child is DirectionalLight3D:
			return child as DirectionalLight3D
		var found := _find_directional_light(child)
		if found:
			return found
	return null


## Set cast_shadow on every node in [param nodes] (MeshInstance3D or
## MultiMeshInstance3D, both GeometryInstance3D subclasses).
static func _apply_shadow_setting(nodes: Array, should_cast: bool) -> void:
	var setting := (
		GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if should_cast
		else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	)
	for node in nodes:
		if is_instance_valid(node):
			node.cast_shadow = setting
