class_name StructureMaterials
extends RefCounted

## The materials of built structures, street lots and village furnishings: the five Painted-kept
## shaders (panes, lantern glass, lantern glow halos, fountain water, and ornament/door/prop parts
## with painterly light), the yard dressing materials, and lightweight untextured base materials
## for walls, roofs, timber and stone (overridden in Painted mode by PainterBuildings and
## PainterMannerHost). Main thread only: it makes resources.

const PANE_SHADER := preload("res://shaders/structure_pane.gdshader")
## The ornaments' soft and small parts (StructureOrnaments): foliage, cloth, metal, small wood.
const ORNAMENT_SHADER := preload("res://shaders/structure_ornament.gdshader")
## A fountain's pool and jet (StructureLook.WATER): luminous aqua with a gentle shimmer.
const WATER_SHADER := preload("res://shaders/structure_water.gdshader")
## A lantern's glass (a prop's `glass` part: street lamp, shrine light): a steady warm emissive that
## the environment's glow lifts a halo round.
const LANTERN_SHADER := preload("res://shaders/structure_lantern.gdshader")
## The lantern's brightness (above EnvironmentGlow.HDR_THRESHOLD so the glow takes it); the one
## number a future time-of-day control would drive.
const LANTERN_ENERGY := 1.35
## The halo round a lantern (StructureGlow): an alpha-soft disc, camera-facing, steady.
const GLOW_SHADER := preload("res://shaders/structure_glow.gdshader")
## Metal is lifted toward a warm gold, cloth a little brighter so a stripe stays a color in shade.
const METAL_TONE := Vector3(1.25, 1.12, 0.9)
const CLOTH_TONE := Vector3(1.1, 1.08, 1.05)
const LEAF_TONE := Vector3(0.92, 1.18, 0.82)
## A prop (StructureMaterials.prop): exposure, saturation and light balance over the ornament's.
const PROP_EXPOSURE := 0.86
const PROP_SATURATION := 1.6
## A prop's cloth leans and flutters this many times a banner's (the ornament cloth is 1.0).
const PROP_CLOTH_WIND := 1.8
const PROP_SHADE_TINT := Vector3(0.95, 0.9, 0.96)
const PROP_SHADE_FLOOR := Vector3(0.34, 0.28, 0.31)
const PROP_LIT_GAIN := Vector3(1.34, 1.22, 1.06)
const PROP_STONE_TONE := Vector3(1.04, 0.98, 0.86)
## A door (StructureMaterials.door): its sRGB paint converted to linear, then this exposure and
## saturation under the prop's light balance.
const DOOR_EXPOSURE := 1.0
const DOOR_SATURATION := 1.2
## A treehouse crown is painted with less light than ivy (it is a big, lit mass) and sways this far.
const CANOPY_EXPOSURE := 0.5
const CANOPY_SWAY_M := 0.05


## The material of surface `kind` in `role` for style `style`, with the palette at `root`.
## Painted-kept shaders (water, canopy, glow, prop, ornament, door, pane) return their
## ShaderMaterial; walls, roofs, timber and stone return a lightweight untextured base
## ORMMaterial3D tinted from surface.json metadata (PainterBuildings / PainterMannerHost override
## them in Painted mode).
static func make(
	kind: String, role: String, style: String, root: String, _tone: String = ""
) -> Material:
	if role == StructureLook.WATER:
		return water()
	if role == StructureLook.CANOPY:
		return canopy()
	if kind == StructureGlow.KIND:
		return glow()
	if role == StructureLook.PROP:
		# The glass of a prop is its lantern (a well's and a trough's water is the WATER role above).
		return lantern() if kind == StructureLook.GLASS_KIND else prop(kind)
	if role == StructureLook.ORNAMENT and kind != StructureLook.GLASS_KIND:
		return ornament(kind)
	if role == StructureLook.DOOR:
		return door(kind)
	if kind == StructureLook.GLASS_KIND:
		return pane()
	return _painted_base(kind, role, style, root)


## The soft and small ornament parts (StructureLook.ORNAMENT_KINDS): the vertex color under the
## painterly light, seen from both sides. Foliage breaks into soft blotches, metal is lifted warm.
static func ornament(kind: String) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = ORNAMENT_SHADER
	match kind:
		"leaf", "leaf_b":
			# A little more green than procgen paints, so ivy in the shade of a wall stays a leaf
			# green instead of an olive gray.
			material.set_shader_parameter("tone", LEAF_TONE)
			material.set_shader_parameter("blotch", 0.6)
		"metal":
			material.set_shader_parameter("tone", METAL_TONE)
			material.set_shader_parameter("roughness_amount", 0.5)
		"cloth":
			material.set_shader_parameter("tone", CLOTH_TONE)
			# Banner, pennant and awning cloth moves in the wind (StructureCloth writes the weights).
			material.set_shader_parameter("cloth_wind", 1.0)
	return material


## A prop's part (StructureLook.PROP): the ornament material with a lighter exposure, more
## saturation and a warm light balance, so the palette procgen drew (honey wood, ruby cloth, bright
## hay) stays a color. Cloth is the ornament's cloth, with its wind sway (StructureCloth).
static func prop(kind: String) -> ShaderMaterial:
	var material := ornament(kind)
	material.set_shader_parameter("exposure", PROP_EXPOSURE)
	material.set_shader_parameter("saturation", PROP_SATURATION)
	material.set_shader_parameter("ramp_shade_tint", PROP_SHADE_TINT)
	material.set_shader_parameter("shade_floor", PROP_SHADE_FLOOR)
	material.set_shader_parameter("lit_gain", PROP_LIT_GAIN)
	if kind == "cloth":
		# Laundry and awnings are small at the home camera: lean and flutter further than a banner's.
		material.set_shader_parameter("cloth_wind", PROP_CLOTH_WIND)
	if kind == "stone":
		# Curbs and plinths read a pale lavender gray under the cool shade; warmer and a touch
		# deeper they stay a sunlit stone.
		material.set_shader_parameter("tone", PROP_STONE_TONE)
		material.set_shader_parameter("exposure", PROP_EXPOSURE * 0.9)
	return material


## A door's piece (StructureLook.DOOR: the painted wood leaf, panels and case, the metal handle):
## the prop material, so the paint procgen drew (honey oak, a green or blue door, the dark case)
## stays a confident color under the painterly light, and the handle is lifted toward gold. The
## paint is read as sRGB (the shader's `paint_srgb`): taken as linear, as props are, a blue door
## comes out a pale periwinkle gray and the dark case a red brown.
static func door(kind: String) -> ShaderMaterial:
	var material := prop(kind)
	material.set_shader_parameter("paint_srgb", true)
	material.set_shader_parameter("exposure", DOOR_EXPOSURE)
	material.set_shader_parameter("saturation", DOOR_SATURATION)
	return material


## A treehouse crown: the leaf ornament material deeper and blotchier than ivy, swaying a little.
static func canopy() -> ShaderMaterial:
	var material := ornament("leaf")
	material.set_shader_parameter("exposure", CANOPY_EXPOSURE)
	material.set_shader_parameter("blotch", 0.95)
	material.set_shader_parameter("sway", CANOPY_SWAY_M)
	return material


## A lantern's glass: unshaded warm light pushed past white so the glow blooms round it, deeper at
## the edges (shaders/structure_lantern). Steady: there is no day and night to dim or brighten it.
static func lantern() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = LANTERN_SHADER
	material.set_shader_parameter("energy", LANTERN_ENERGY)
	return material


## The halo round a lantern (StructureGlow.KIND): a warm gold disc blended over the scene, steady
## (shaders/structure_glow).
static func glow() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = GLOW_SHADER
	return material


## A fountain's pool and jet: unshaded luminous aqua with a slow shimmer (shaders/structure_water).
static func water() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = WATER_SHADER
	return material


## Panes and door leaves: the vertex color as a flat painted tone, seen from both sides. Unshaded,
## because a pane in the shade of its own reveal goes black when lit.
static func pane() -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = PANE_SHADER
	return material


## The soft ground patch and path of a building's yard (StructureDressing "ground"): vertex color
## with alpha, blended over the terrain, no specular, seen from both sides.
static func dressing_ground() -> ORMMaterial3D:
	var material := ORMMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.roughness = 1.0
	material.metallic_specular = 0.0
	return material


## The plants, stones and slabs of a building's yard (StructureDressing "props"): vertex color,
## matte, seen from both sides (the grass blades are single triangles).
static func dressing_props() -> ORMMaterial3D:
	var material := ORMMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.roughness = 1.0
	material.metallic_specular = 0.0
	return material


## Lightweight untextured base material for painted structural surfaces (walls, roofs, timber,
## stone, trims). PainterBuildings and PainterMannerHost override these with the Painted shaders;
## this base carries no PBR textures and serves shadow-only casters and un-dressed fallback views.
static func _painted_base(
	kind: String, role: String, style: String, root: String
) -> ORMMaterial3D:
	if kind == "masonry" or kind == "stone":
		var surface := AuthoredCrossings.stone_surface(style, root)
		var tint: Color = (
			AuthoredWalls.WALL_SURFACE_TINTS.get(surface, AuthoredWalls.WALL_STONE_TINT)
			* StructureLook.tint_of(role)
		)
		return AuthoredCrossings.surface_material(root, surface, tint, AuthoredWalls.STONE_NORMAL_SCALE)
	if (kind == "wood" or kind == "boards") and role != StructureLook.ROOF:
		var biome := PaletteLibrary.biome(style, root) if style != "" else {}
		var tint: Color = (
			AuthoredCrossings.WOOD_TINTS.get(
				String(biome.get("climate", "")), AuthoredCrossings.DEFAULT_WOOD_TINT
			)
			* StructureLook.tint_of(role)
		)
		return AuthoredCrossings.surface_material(
			root, LibraryBindings.crossing_planks(), tint, AuthoredWalls.WOOD_NORMAL_SCALE
		)
	var material := ORMMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.roughness = 0.9
	material.metallic_specular = 0.0
	material.albedo_color = StructureLook.tint_of(role)
	return material
