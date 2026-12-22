class_name PainterBuildings
extends PaintedBuildingsView

## The painted look's buildings: while a level is drawn Painted, the walls, roofs, timber and
## stone of every built structure (AuthoredStructures under the level's map) wear a sheet-driven
## stand-in (painter/shaders/painter_structure.gdshader; docs/history/painter_log.md "Buildings").
## This paints the recipe meshes as they are (the A3b look, docs/systems/painter.md); the
## hand-drawn manner (edges, piece ids, wobble) is PainterMannerHost's, over every structure
## procgen gives manner records for.
##
## PainterSurfaces makes one (on the first painted map, as it makes PainterTrees) and
## drives it from LevelEnvironmentManager.painted_look_changed: paint() swaps or re-tones,
## release() puts everything back. Events, never a poll: AuthoredStructures.child_entered_tree
## dresses a structure built later (a load's staged install, an edit's rebuild, an undo), and the
## map's child_entered_tree finds an AuthoredStructures made after the first paint.
##
## What it swaps, and the exact restore. A structure's meshes are `<role>_<kind>` MeshInstance3Ds
## (`cap_`, `wheel_`, `vane_` in front for a mill's and a vane's turning parts) sharing one Classic
## material per kind on the mesh surface. A painted part gets a material_override (the shared
## surface material is never touched); the override it had is kept per node and put back. Parts
## of kinds not in KINDS keep Classic: panes and lantern glass, doors' metal, ornaments, props,
## water, glow halos and decor plants. The yard's dressing (its planting and its ground skirt)
## takes the yard's own two shaders (YARD). Each stand-in carries META.
##
## Tones. Every color is the sheet's: a role's ramp (PainterTones.steps over the mood's ramp
## numbers moved by the buildings' own, relative ones: wall-shade-turn, wall-pull, stone-pull,
## wall-shade-lift, roof-pull, roof-shade-lift, timber-shade-turn, timber-pull, building-lit).
## Stone takes less of the pull than a lime wash: the same chroma on a darker gray read as a
## periwinkle slab.
## A tile or wooden roof holds the four roof tones it may choose from by its paint, and their
## summer middles (paint_refs) the shader turns the chosen one from to the paint itself (so a
## street keeps its red, orange and green roofs). A new elevation re-tones the same materials.

const SHADER := "res://painter/shaders/painter_structure.gdshader"
## Metadata on every material this paints with.
const META := &"painter_building"
## The structures' node under a map root (AuthoredStructures.NODE_NAME).
const STRUCTURES := "AuthoredStructures"
## (A ruin's roof remnant, its slabs and bare rafters, is painted as the roof kind it is, as
## Classic draws it; held charred, every placed ruin's remnant would read as a flat black plane.)
## The map's other wall layers: drawn walls, wall rows and the streets' lots
## (AuthoredWalls.NODE_NAME) and the villages' stone boundaries (AuthoredBoundaries.BOUNDARY_NODE).
## Their `Wall_<id>` nodes hold parts named `Stone`, `Masonry`, `Wood`, `Roof`, `Glass`,
## `<Wall|Roof|Door>_<kind>`; wall_part_key() names the structures' `<role>_<kind>` each is
## painted as (no manner records exist for them: the A3b look).
const WALL_LAYERS: Array[String] = ["AuthoredWalls", "AuthoredBoundaries", "AuthoredCrossings"]
## The wall layers' fixed part names -> the structures' key (`Glass` and `Collision` keep Classic).
const WALL_PARTS: Dictionary = {
	"Stone": "wall_stone",
	"Masonry": "wall_masonry",
	# A plank wall (a street lot's body, a yard fence, a bridge deck), not a beam: the props' honey
	# (LOT_WOOD_ROLE), so a fence matches the barrels beside it.
	"Wood": "lot_wood",
	# A street lot's roof (procgen's `wood` kind): Classic draws it with the structures' tile shader
	# in the lot's paint, so it is a tile roof that follows its paint (as `roof_wood` it would
	# never take the clay and its red tiles would read mud-brown).
	"Roof": "roof_tile",
	# A crossing's parts (AuthoredCrossings: `Wood` above, and its stone, arch and ford meshes).
	"Stones": "crossing_stone",
	"Arch": "crossing_stone",
	"Ford": "crossing_stone",
}
## The role a crossing's stone (stepping stones, arch, ford slabs) takes: the
## wall-stone tone, derived at tone time (crossing_tone) so it follows every mood and sun.
const CROSSING_ROLE := "crossing-stone"
## The role CROSSING_ROLE is derived from.
const CROSSING_FROM := "wall-stone"
## The role the wall layers' wood (a street lot's planks, a yard fence, a bridge deck) takes: the
## props' honey, derived at tone time from the timber role (PainterVillage.prop_wood_middle), so
## it follows every mood and sun as the props do (fences match the warmer props).
const LOT_WOOD_ROLE := "lot-wood"
const LOT_WOOD_FROM := "timber"
const LOT_WOOD_CHROMA := 0.85
## The second ramp of the wall layers' wood: a street house's planks (WallGeometry.house_flags),
## the board houses' own tone (HOUSE_WOOD_FROM) moved HOUSE_WOOD_HONEY of the way to the lot's
## honey, so a plank house reads as weathered warm boards and its yard fence as honey (a plank
## house less honey than its fence). Derived at tone time, so it follows every mood and sun.
const HOUSE_WOOD_ROLE := "house-wood"
const HOUSE_WOOD_FROM := "wall-boards"
const HOUSE_WOOD_HONEY := 0.3
## The prefixes of a mill's and a vane's mesh names (AuthoredStructures.mill_node, vane_node).
const PART_PREFIXES: Array[String] = ["cap_", "wheel_", "vane_"]
## A picked roof's tones, in the shader's order.
const PICK_ROLES: Array[String] = ["roof-clay", "roof-slate", "roof-shingle", "roof-turf"]
## The sheet role of a picked roof (its tone comes from its paint).
const PICK := ""
## A painted door's or shutter's tones, in the shader's order (paint_tone): unpainted wood is
## timber; a red or orange paint takes the clay, a green the turf, a blue the slate (the sheet's
## accents in every mood; Classic's red doors and orange shutters became brown under A3b).
const ACCENT_ROLES: Array[String] = ["timber", "roof-clay", "roof-turf", "roof-slate"]
## The sheet role of a door or shutter whose tone comes from its paint.
const ACCENT := "accent"
## The yard's dressing: its props (YARD_SHADER) take one of four
## ramps by their Classic color, in the shader's order, each under its own building family's
## ramp numbers; its ground skirt and path (YARD_GROUND_SHADER) the path's.
const YARD := "yard"
const YARD_ROLES: Array[String] = ["leaf", "stone", "timber", "flower-rose"]
const YARD_FAMILIES: Array[String] = ["roof", "stone", "timber", "wall"]
const YARD_GROUND_ROLE := "path"
const YARD_SHADER := "res://painter/shaders/painter_yard.gdshader"
const YARD_GROUND_SHADER := "res://painter/shaders/painter_yard_ground.gdshader"
## The pick modes (KINDS' fourth field) that draw with the yard's shaders.
const PICK_YARD := 4
const PICK_YARD_GROUND := 5
## The pick modes of a chimney's stack and of its cap and pots: the
## ramps are the stone's, the moss leaf's and the clay's (a brick stack, a terracotta pot, a
## roof's ridge cap), the shader picks among them; the tone never follows the recipe's paint.
const PICK_STACK := 6
const PICK_CAP := 7
## The pick mode of the roofs' snow: the ramps are PICK_ROLES' and
## the thatch's (a fifth), the tone comes from the kind and paint the snow mesh's vertex color
## carries (PainterMannerSnow, the shader's vertex step), so the snow can show its roof's color.
const PICK_SNOW := 8
## The ramp slots a manner material holds (PICK_ROLES' four, the thatch's, one spare).
const MANNER_RAMP_SLOTS := 30
## A roof's variant spread on a dark roof (roof_spread): the lightness from which a roof takes the
## mood's whole value-spread, and the least share it keeps.
const ROOF_SPREAD_L := 0.5
const ROOF_SPREAD_MIN := 0.4
## The mood a recipe's roof paint is read in (paint_refs): a round or Taper roof with no manner
## record turns its role's ramp by the difference between its paint and this mood's tone of the
## role, so its color follows Classic's and every other mood moves it as it moves the role.
const PAINT_REF_MOOD := "summer"
## The role a chimney's brick and pots, and a slate roof's ridge cap, take (the third ramp).
const BRICK_ROLE := "roof-clay"
## The role the roofs' snow takes its color from (winter's is the snow's white, under the
## ground's ramp numbers: snow_ramp) and the switch that lays it (0 in every mood but winter;
## above 0 the snow is on and every asset's snow body is built, snow_on: no amount).
const SNOW_ROLE := "drift"
const SNOW_NUMBER := "roof-snow"
## The sheet role of the moss and lichen on stone and slate (the second ramp of such a material).
const MOSS_ROLE := "leaf"
## The shader's patterns.
const P_PLASTER := 0
const P_STONE := 1
const P_LOG := 2
const P_BOARDS := 3
const P_TIMBER := 4
const P_TILE := 5
const P_SLATE := 6
const P_SHINGLE := 7
const P_THATCH := 8
const P_TURF := 9
## `<role>_<kind>` -> [sheet role (PICK: by the roof's paint), pattern, ramp family, pick mode].
## A roof of a kind not listed (a plaster gable end) is painted as the wall of that kind.
const KINDS: Dictionary = {
	"wall_plaster": ["plaster", P_PLASTER, "wall", 0],
	"wall_adobe": ["plaster", P_PLASTER, "wall", 0],
	"wall_masonry": ["wall-stone", P_STONE, "stone", 0],
	"wall_stone": ["wall-stone", P_STONE, "stone", 0],
	"crossing_stone": [CROSSING_ROLE, P_STONE, "stone", 0],
	"wall_brick": ["roof-clay", P_STONE, "stone", 0],
	"wall_log": ["wall-log", P_LOG, "wall", 0],
	"wall_boards": ["wall-boards", P_BOARDS, "wall", 0],
	"wall_wood": ["wall-boards", P_BOARDS, "wall", 0],
	"lot_wood": [LOT_WOOD_ROLE, P_BOARDS, "wall", 0],
	"roof_thatch": ["roof-thatch", P_THATCH, "roof", 0],
	"roof_slate": ["roof-slate", P_SLATE, "roof", 0],
	"roof_shingle": ["roof-shingle", P_SHINGLE, "roof", 0],
	"roof_turf": ["roof-turf", P_TURF, "roof", 0],
	"roof_tile": [PICK, P_TILE, "roof", 1],
	"roof_wood": [PICK, P_SHINGLE, "roof", 2],
	"roof_snow": [PICK, P_TILE, "roof", PICK_SNOW],
	"trim_stone": ["wall-stone", P_STONE, "stone", 0],
	"trim_masonry": ["wall-stone", P_STONE, "stone", 0],
	"chimney_stone": ["wall-stone", P_STONE, "stone", PICK_CAP],
	"chimney_masonry": ["wall-stone", P_STONE, "stone", PICK_STACK],
	"chimney_brick": ["roof-clay", P_STONE, "stone", PICK_STACK],
	"trim_plaster": ["plaster", P_PLASTER, "wall", 0],
	"frame_plaster": ["plaster", P_PLASTER, "wall", 0],
	"frame_stone": ["wall-stone", P_STONE, "stone", 0],
	# The toon styles' accent trim: a tone from the recipe's paint, as a door's.
	"wall_trim": [ACCENT, P_TIMBER, "timber", 3],
	"frame_trim": [ACCENT, P_TIMBER, "timber", 3],
	"door_trim": [ACCENT, P_TIMBER, "timber", 3],
	"trim_wood": ["timber", P_TIMBER, "timber", 0],
	"trim_trim": ["timber", P_TIMBER, "timber", 0],
	"frame_wood": ["timber", P_TIMBER, "timber", 0],
	"opening_wood": [ACCENT, P_TIMBER, "timber", 3],
	"door_wood": [ACCENT, P_TIMBER, "timber", 3],
	# Ornament and canopy parts; glass (a light) and metal (door and ornament ironwork) keep
	# Classic.
	"ornament_wood": ["timber", P_TIMBER, "timber", 0],
	"ornament_bark": ["timber", P_TIMBER, "timber", 0],
	"ornament_cloth": [ACCENT, P_TIMBER, "timber", 3],
	"canopy_leaf": ["roof-turf", P_TURF, "roof", 0],
	"dressing_props": [YARD, 0, "yard", PICK_YARD],
	"dressing_ground": [YARD, 0, "yard", PICK_YARD_GROUND],
}

## What is drawn now: {"sheet", "mood", "elevation"}, {} while nothing is painted.
var applied: Dictionary = {}
## The hand-drawn manner's host, made on the first dress. It draws every structure procgen gives
## manner records for; a structure without records keeps the stand-in look.
var manner: PainterMannerHost = null
## The snow bodies of the wall layers (streets, stone walls) and the settlement cells in a mood
## with roof snow.
var snow_tops := PainterSnowTops.new()

var _map: Node3D = null
var _structures: Node = null
## The map's wall layers now followed (WALL_LAYERS).
var _wall_layers: Array[Node] = []
## The map's settlement layer now followed (AuthoredSettlements), or null.
var _cells: Node = null
## `<role>_<kind>` -> the shared stand-in.
var _materials: Dictionary = {}
## Node instance id -> [node, the material_override it had].
var _swapped: Dictionary = {}
## Shared wet-bank shader parameters forwarded from PainterSurfaces._bind_wet().
var _wet_binding: Dictionary = {}


## Paints the structures of `map` (a LevelMap) in `state` ({"sheet", "mood", "elevation"}), or
## re-tones them when they are already painted; a different map than the last is released first.
## False, touching nothing, when the sheet or the mood is missing.
func paint(map: Node3D, state: Dictionary) -> bool:
	if map != _map:
		release()
	var sheet := PainterSheet.load_sheet(str(state.get("sheet", "")))
	if map == null or not sheet.has(str(state.get("mood", ""))):
		return false
	applied = {
		"sheet": str(state["sheet"]),
		"mood": str(state["mood"]),
		"elevation": float(state.get("elevation", 45.0))
	}
	# Structures built from now on bring their manner records with them (one evaluation).
	StructureGeometry.manner_records = true
	if _map == null:
		_map = map
		_map.child_entered_tree.connect(_on_map_child)
		_bind(_map.get_node_or_null(STRUCTURES))
		for layer_name in WALL_LAYERS:
			_bind_walls(_map.get_node_or_null(layer_name))
		_bind_cells(_map.get_node_or_null(AuthoredSettlements.NODE_NAME))
	_retone()
	return true


## Puts every override back as it was before the first paint() and stops following the map.
func release() -> void:
	if is_instance_valid(_map) and _map.child_entered_tree.is_connected(_on_map_child):
		_map.child_entered_tree.disconnect(_on_map_child)
	_unbind()
	_unbind_walls()
	_unbind_cells()
	snow_tops.clear()
	if manner != null:
		manner.restore_all()
	for id: int in _swapped:
		var pair: Array = _swapped[id]
		if is_instance_valid(pair[0]):
			(pair[0] as GeometryInstance3D).material_override = pair[1]
	_swapped.clear()
	_wet_binding.clear()
	for material: ShaderMaterial in _materials.values():
		material.set_shader_parameter(&"water_present", false)
		material.set_shader_parameter(&"water_weights", null)
		material.set_shader_parameter(&"water_level_map", null)
		material.set_shader_parameter(&"water_level_map_present", false)
	_map = null
	applied = {}
	StructureGeometry.manner_records = false


## Applies shared wet-bank shader parameters (water_weights, water_present, water_level_map,
## layer_grid_origin/step) to all structure, wall, crossing, yard, and manner materials.
func set_wet_binding(params: Dictionary) -> void:
	_wet_binding = params.duplicate()
	for material: ShaderMaterial in _materials.values():
		_apply_wet(material)
	if manner != null:
		manner.set_wet_binding(_wet_binding)


func _apply_wet(material: ShaderMaterial) -> void:
	if material == null:
		return
	for key: StringName in _wet_binding:
		material.set_shader_parameter(key, _wet_binding[key])


func _ensure_manner() -> PainterMannerHost:
	if manner == null:
		manner = PainterMannerHost.new(self)
		if not _wet_binding.is_empty():
			manner.set_wet_binding(_wet_binding)
	return manner


## Whether anything is painted.
func is_active() -> bool:
	return not applied.is_empty()


## The parts painted now (live MeshInstance3Ds).
func painted() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for id: int in _swapped:
		var node: Variant = _swapped[id][0]
		if is_instance_valid(node):
			out.append(node as MeshInstance3D)
	return out


## Hands the building `structure` (a child of AuthoredStructures) to an event that burns it:
## {"structure", "nodes", "burning"} where nodes are its parts painted now (the base and the
## hand-drawn shaders both carry the `burn` instance uniform, from
## painter_building_burn.gdshaderinc), or {} when nothing of it is painted. A structure's parts
## are nodes already, so no pivot is needed to burn one; the structure's own transform is the
## event's to move. StructureBurn (a fire's buildings) calls it through PaintedBuildingsView.of
## (docs/history/painter_log.md "Fire and events").
func take(structure: Node, burning: bool = true) -> Dictionary:
	var nodes: Array[MeshInstance3D] = []
	if is_instance_valid(structure):
		for node: Node in structure.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			var material := mi.material_override as ShaderMaterial
			if material != null and material.shader != null and _burnable(material.shader):
				nodes.append(mi)
	if nodes.is_empty():
		return {}
	return {"structure": structure, "nodes": nodes, "burning": burning}


## Sets the burn of a taken building (0 untouched; char climbs from the foot as it rises to about
## 1.4, FireSweep.burn_progress's scale).
func set_burn(actor: Dictionary, value: float) -> void:
	for mi: MeshInstance3D in actor.get("nodes", []):
		if is_instance_valid(mi):
			mi.set_instance_shader_parameter(&"burn", value)


## Lets a taken building go: its parts draw unburnt again.
func drop(actor: Dictionary) -> void:
	set_burn(actor, 0.0)


func _burnable(shader: Shader) -> bool:
	return shader.resource_path in [SHADER, PainterMannerHost.SHADER]


## The stand-in of `<role>_<kind>` `key` (null before it was needed).
func material_of(key: String) -> ShaderMaterial:
	return _materials.get(key)


## [sheet role, pattern, family, pick] of a structure mesh named `node_name`; [] for a part that
## keeps Classic. Pure.
static func kind_of(node_name: String) -> Array:
	var key := part_key(node_name)
	if KINDS.has(key):
		return KINDS[key]
	if key.begins_with("roof_"):
		var as_wall := "wall_" + key.trim_prefix("roof_")
		if KINDS.has(as_wall):
			return KINDS[as_wall]
	return []


## `node_name` without a mill's or a vane's prefix: its `<role>_<kind>`. Pure.
static func part_key(node_name: String) -> String:
	for prefix in PART_PREFIXES:
		if node_name.begins_with(prefix):
			return node_name.trim_prefix(prefix)
	return node_name


# ---------------------------------------------------------------- following the map


func _on_map_child(node: Node) -> void:
	if str(node.name) == STRUCTURES and node != _structures:
		_bind(node)
	elif WALL_LAYERS.has(str(node.name)):
		_bind_walls(node)
	elif str(node.name) == AuthoredSettlements.NODE_NAME:
		_bind_cells(node)


## Follows the settlement layer `layer` (null: nothing): lays its cells' snow bodies now and each
## cell's baked later, while the mood lays roof snow.
func _bind_cells(layer: Node) -> void:
	if layer == null or _cells == layer:
		return
	_unbind_cells()
	_cells = layer
	layer.child_entered_tree.connect(_snow_cell)
	for child in layer.get_children():
		_snow_cell(child)


func _unbind_cells() -> void:
	if is_instance_valid(_cells) and _cells.child_entered_tree.is_connected(_snow_cell):
		_cells.child_entered_tree.disconnect(_snow_cell)
	_cells = null


## Lays a settlement cell's snow body (its props' pads) while the mood lays roof snow, drawn with
## the hand-drawn manner's snow material.
func _snow_cell(cell: Node) -> void:
	if applied.is_empty() or not snow_on():
		return
	snow_tops.dress_cell(cell, _ensure_manner().snow_material())


## Follows wall layer `layer` (null: nothing): dresses its walls now and each one built later.
func _bind_walls(layer: Node) -> void:
	if layer == null or _wall_layers.has(layer):
		return
	_wall_layers.append(layer)
	layer.child_entered_tree.connect(_on_wall)
	for child in layer.get_children():
		_dress_wall(child)


func _on_wall(node: Node) -> void:
	_prune()
	_dress_wall(node)


## The structures' `<role>_<kind>` key a wall layer's part named `node_name` is painted as, "" for a
## part that keeps Classic (panes, collision, anything unknown). Pure.
static func wall_part_key(node_name: String) -> String:
	if WALL_PARTS.has(node_name):
		return str(WALL_PARTS[node_name])
	var at := node_name.find("_")
	if at <= 0:
		return ""
	var key := node_name.to_lower()
	return key if not kind_of(key).is_empty() else ""


## Puts the stand-ins on the painted parts of a wall node.
func _dress_wall(wall: Node) -> void:
	if applied.is_empty():
		return
	for node: Node in wall.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		var key := wall_part_key(str(node.name))
		if key.is_empty() or _swapped.has(mesh_instance.get_instance_id()):
			continue
		_swapped[mesh_instance.get_instance_id()] = [mesh_instance, mesh_instance.material_override]
		mesh_instance.material_override = _material(key)
		# The part's foot: the light pools rise up a wall's face from it (lp_wall_read). A wall
		# layer's vertex colours carry no height, as a structure's do. A wall dressed before it
		# enters the tree composes its own and its parents' transforms.
		var to_world := Transform3D.IDENTITY
		var up: Node = mesh_instance
		while up is Node3D:
			to_world = (up as Node3D).transform * to_world
			up = up.get_parent()
		var box := to_world * mesh_instance.get_aabb()
		mesh_instance.set_instance_shader_parameter(&"lp_foot_y", box.position.y)
	_snow_wall(wall)


## Lays a wall's snow bodies (a street's lots, a stone wall's copings: PainterSnowTops) while the
## mood lays roof snow, drawn with the hand-drawn manner's snow material.
func _snow_wall(wall: Node) -> void:
	if not snow_on():
		return
	snow_tops.dress_wall(wall, _ensure_manner().snow_material())


func _bind(structures: Node) -> void:
	if structures == null:
		return
	_unbind()
	_structures = structures
	# FireSweep's buildings (StructureBurn) find this view through PaintedBuildingsView.of.
	_structures.set_meta(HOST_META, weakref(self))
	_structures.child_entered_tree.connect(_on_structure)
	for child in _structures.get_children():
		_dress(child)


func _unbind() -> void:
	if is_instance_valid(_structures):
		if _structures.child_entered_tree.is_connected(_on_structure):
			_structures.child_entered_tree.disconnect(_on_structure)
		_structures.remove_meta(HOST_META)
	_structures = null


func _unbind_walls() -> void:
	for layer in _wall_layers:
		if is_instance_valid(layer) and layer.child_entered_tree.is_connected(_on_wall):
			layer.child_entered_tree.disconnect(_on_wall)
	_wall_layers.clear()


func _on_structure(node: Node) -> void:
	_prune()
	_dress(node)


## Puts the stand-ins on every painted part under a structure's node.
func _dress(structure: Node) -> void:
	if applied.is_empty():
		return
	for node: Node in structure.find_children("*", "MeshInstance3D", true, false):
		var mesh_instance := node as MeshInstance3D
		var key := part_key(str(node.name))
		if _swapped.has(mesh_instance.get_instance_id()) or kind_of(key).is_empty():
			continue
		_swapped[mesh_instance.get_instance_id()] = [mesh_instance, mesh_instance.material_override]
		mesh_instance.material_override = _material(key)
	_ensure_manner().dress(structure)


## Forgets the records of freed parts (a rebuilt structure's old node).
func _prune() -> void:
	for id: int in _swapped.keys():
		if not is_instance_valid(_swapped[id][0]):
			_swapped.erase(id)


func _material(key: String) -> ShaderMaterial:
	if _materials.has(key):
		return _materials[key]
	var kind := kind_of(key)
	var material := ShaderMaterial.new()
	var pick := int(kind[3])
	var path := SHADER
	if pick == PICK_YARD:
		path = YARD_SHADER
	elif pick == PICK_YARD_GROUND:
		path = YARD_GROUND_SHADER
	material.shader = load(path) as Shader
	material.set_meta(META, true)
	if path == SHADER:
		material.set_shader_parameter(&"pattern", int(kind[1]))
		material.set_shader_parameter(&"pick", pick)
		material.set_shader_parameter(&"house_planks", str(kind[0]) == LOT_WOOD_ROLE)
	_materials[key] = material
	if not applied.is_empty():
		_tone(material, kind, PainterSheet.load_sheet(applied["sheet"]))
	_apply_wet(material)
	return material


# ---------------------------------------------------------------- tones


func _retone() -> void:
	_prune()
	var sheet := PainterSheet.load_sheet(applied["sheet"])
	for key: String in _materials:
		_tone(_materials[key], kind_of(key), sheet)
	if manner != null:
		manner.retone(sheet)
	if not snow_on():
		snow_tops.clear()
	elif is_instance_valid(_cells):
		for cell in _cells.get_children():
			_snow_cell(cell)
	if is_instance_valid(_structures):
		for child in _structures.get_children():
			_dress(child)
	for layer in _wall_layers:
		if is_instance_valid(layer):
			for child in layer.get_children():
				_dress_wall(child)


func _tone(material: ShaderMaterial, kind: Array, sheet: Dictionary) -> void:
	var mood: String = applied["mood"]
	var elevation: float = applied["elevation"]
	var roles: Array[String] = []
	var families: Array[String] = []
	if str(kind[0]) == PICK:
		roles.assign(PICK_ROLES)
		if int(kind[3]) == PICK_SNOW:
			roles.append("roof-thatch")
	elif str(kind[0]) == ACCENT:
		roles.assign(ACCENT_ROLES)
	elif str(kind[0]) == YARD and int(kind[3]) == PICK_YARD:
		roles.assign(YARD_ROLES)
		families.assign(YARD_FAMILIES)
	elif str(kind[0]) == YARD:
		roles.append(YARD_GROUND_ROLE)
		families.append("stone")
	else:
		roles.append(str(kind[0]))
		if str(kind[0]) == LOT_WOOD_ROLE:
			roles.append(HOUSE_WOOD_ROLE)
		if int(kind[1]) == P_STONE or int(kind[1]) == P_SLATE:
			# Stone and slate carry the leaf's ramp as a second role (slots 6 to 11) for the
			# moss and lichen the manner shader lays on them, and the clay's (slots 12 to 17): a
			# chimney's brick and pots, a slate roof's ridge cap.
			roles.append(MOSS_ROLE)
			if int(kind[3]) >= PICK_STACK or int(kind[1]) == P_SLATE:
				roles.append(BRICK_ROLE)
	var ramps := PackedVector3Array()
	for k in roles.size():
		var family := families[k] if k < families.size() else str(kind[2])
		ramps.append_array(ramp(sheet, mood, roles[k], elevation, family))
	var manner := (
		material.shader != null and material.shader.resource_path.ends_with("_manner.gdshader")
	)
	ramps.resize(MANNER_RAMP_SLOTS if manner else PICK_ROLES.size() * 6)
	material.set_shader_parameter(&"ramps", ramps)
	if int(kind[1]) >= P_TILE and str(kind[0]) != ACCENT:
		# A roof: what its pieces turn from to their paint (the manner shader's pieces with no
		# record, the A3b shader's picked roofs).
		var refs := paint_refs(sheet, mood, roles, elevation)
		refs.resize(MANNER_RAMP_SLOTS / 6 if manner else PICK_ROLES.size())
		material.set_shader_parameter(&"paint_ref", refs)
		material.set_shader_parameter(&"paint_turn_share", paint_turn_share(sheet, mood, elevation))
	material.set_shader_parameter(&"snow", snow_switch(sheet, mood, elevation))
	material.set_shader_parameter(&"snow_ramp", snow_ramp(sheet, mood, elevation))
	material.set_shader_parameter(
		&"tone_lo", PainterSheet.number(sheet, mood, "tone-lo", elevation)
	)
	material.set_shader_parameter(
		&"tone_hi", PainterSheet.number(sheet, mood, "tone-hi", elevation)
	)
	material.set_shader_parameter(&"key_lit", PainterScene.key_lit_in(sheet, mood, elevation))


## Whether snow lies on the structures now: the sheet's roof-snow above 0 in the applied mood
## (false while nothing is painted). Structure snow has no amount: it is
## on or off, the bodies are built whole and the shaders' `snow` is 1 or 0 (snow_switch).
func snow_on() -> bool:
	if applied.is_empty():
		return false
	var sheet := PainterSheet.load_sheet(applied["sheet"])
	return snow_switch(sheet, applied["mood"], applied["elevation"]) > 0.0


## The structure shaders' `snow` in `mood`: 1.0 where the sheet's roof-snow is above 0, else 0.0.
## Pure.
static func snow_switch(sheet: Dictionary, mood: String, elevation: float) -> float:
	return 1.0 if PainterSheet.number(sheet, mood, SNOW_NUMBER, elevation) > 0.0 else 0.0


## The roofs' snow as three LINEAR colors [shade, mid, lit]: the drift role's white under the
## ground's own ramp numbers (the ground snow's strong blue shade), its two variants averaged.
## Pure.
static func snow_ramp(sheet: Dictionary, mood: String, elevation: float) -> PackedVector3Array:
	var colors := PainterTones.ramp(sheet, mood, SNOW_ROLE, elevation, "ground-")
	var out := PackedVector3Array()
	for step in 3:
		out.append(
			PainterTones.linear(colors[step]).lerp(PainterTones.linear(colors[step + 3]), 0.5)
		)
	return out


## The six LINEAR colors [shade0, mid0, lit0, shade1, mid1, lit1] of building role `role`
## (`family` "wall", "stone", "roof" or "timber") in `mood` at `elevation`; `middle` (lightness 0 or
## more) is the middle tone (OKLCH) to use in place of the role's own. Pure.
static func ramp(
	sheet: Dictionary,
	mood: String,
	role: String,
	elevation: float,
	family: String,
	middle: Vector3 = Vector3(-1.0, 0.0, 0.0)
) -> PackedVector3Array:
	var base := middle
	if base.x < 0.0:
		match role:
			CROSSING_ROLE:
				base = crossing_tone(sheet, mood, elevation)
			LOT_WOOD_ROLE:
				base = lot_wood_middle(sheet, mood, elevation)
			HOUSE_WOOD_ROLE:
				base = house_wood_middle(sheet, mood, elevation)
			_:
				base = PainterSheet.tone_lch(sheet, mood, role, elevation)
	var shape := shape_of(sheet, mood, elevation, family)
	var hue_spread := PainterSheet.number(sheet, mood, "hue-spread", elevation)
	var value_spread := PainterSheet.number(sheet, mood, "value-spread", elevation)
	if family != "timber":
		value_spread *= roof_spread(base.x)
	var out := PackedVector3Array()
	for variant in 2:
		var side := float(variant) * 2.0 - 1.0
		var lch := Vector3(base.x + side * value_spread, base.y, base.z + side * hue_spread)
		var steps := PainterTones.steps(lch, shape)
		steps[2] = lit_step(lch, shape)
		for step: Vector3 in steps:
			out.append(PainterTones.linear(PainterSheet.color_of_lch(step)))
	return out


## The share of the mood's value-spread a roof of middle lightness `lightness` takes between its two
## variants: all of it from ROOF_SPREAD_L up, less on a darker roof, never under ROOF_SPREAD_MIN.
## The spread is a lightness step, so on grimdark's dark roofs (about 0.32) the same 0.035 swung the
## light a third either way and the variant patches read as camouflage (splotchy); held to a share
## of the lightness it swings it as much as summer's. Walls and stone take it too; the timber
## beams, thin and dark by design, keep the whole spread. Pure.
static func roof_spread(lightness: float) -> float:
	return clampf(lightness / ROOF_SPREAD_L, ROOF_SPREAD_MIN, 1.0)


## The reference a roof with no manner record turns from to its recipe's own paint: the OKLab (L,
## a, b) of each of `roles`' middle tones in PAINT_REF_MOOD (the mood a paint is read in; the
## applied mood when the sheet has none), five slots for the manner shader's `paint_ref`. A tone
## the mood moves (grimdark's darker, cooler slate) keeps that move, turned to the paint. Pure.
static func paint_refs(
	sheet: Dictionary, mood: String, roles: Array[String], elevation: float
) -> PackedVector3Array:
	var at := PAINT_REF_MOOD if sheet.has(PAINT_REF_MOOD) else mood
	var out := PackedVector3Array()
	for role in roles:
		out.append(PainterSheet.oklab_of(PainterSheet.tone_lch(sheet, at, role, elevation)))
	out.resize(MANNER_RAMP_SLOTS / 6)
	return out


## The share of a paint's hue turn a roof takes (the sheet's paint-turn, 0 to 1; the shaders'
## paint_turn_share): 1 turns its role's ramp the whole way to the paint's hue, less keeps it nearer
## the role, so a realm's narrow palette holds roofs whose paints lie far apart in hue. Pure.
static func paint_turn_share(sheet: Dictionary, mood: String, elevation: float) -> float:
	return clampf(PainterSheet.number(sheet, mood, "paint-turn", elevation), 0.0, 1.0)


## The middle tone (OKLCH) of the wall layers' wood (LOT_WOOD_ROLE): the props' honey
## (PainterVillage.prop_wood_middle of the timber role) at `LOT_WOOD_CHROMA` of its chroma, so a
## whole street house of planks is honey and not orange, and a fence still matches a barrel. Pure.
static func lot_wood_middle(sheet: Dictionary, mood: String, elevation: float) -> Vector3:
	var honey := PainterVillage.prop_wood_middle(
		PainterSheet.tone_lch(sheet, mood, LOT_WOOD_FROM, elevation)
	)
	return Vector3(honey.x, honey.y * LOT_WOOD_CHROMA, honey.z)


## The middle tone (OKLCH) of a street house's planks (HOUSE_WOOD_ROLE): the board houses' tone
## moved HOUSE_WOOD_HONEY of the way to the lot's honey (lightness, chroma and hue), so it sits
## between the structures' boards and the fences in every mood. Pure.
static func house_wood_middle(sheet: Dictionary, mood: String, elevation: float) -> Vector3:
	var boards := PainterSheet.tone_lch(sheet, mood, HOUSE_WOOD_FROM, elevation)
	var honey := lot_wood_middle(sheet, mood, elevation)
	var t := HOUSE_WOOD_HONEY
	return Vector3(
		lerpf(boards.x, honey.x, t),
		lerpf(boards.y, honey.y, t),
		fposmod(boards.z + wrapf(honey.z - boards.z, -180.0, 180.0) * t, 360.0)
	)


## The middle tone (OKLCH) of a crossing's stone: the wall stone's, its hue turned by
## `crossing-turn` degrees, its chroma times `crossing-chroma` and its lightness times
## `crossing-value`, so the arch, the ford slabs and the stepping stones read as a darker warm gray
## that parts from sand banks and water in every mood (pale cream bleached against the sand).
## Relative, so night's cool stone stays cool. Pure.
static func crossing_tone(sheet: Dictionary, mood: String, elevation: float) -> Vector3:
	var base := PainterSheet.tone_lch(sheet, mood, CROSSING_FROM, elevation)
	var num := func(prop: String) -> float: return PainterSheet.number(sheet, mood, prop, elevation)
	return Vector3(
		clampf(base.x * float(num.call("crossing-value")), 0.05, 0.98),
		base.y * float(num.call("crossing-chroma")),
		fposmod(base.z + float(num.call("crossing-turn")), 360.0)
	)


## A building role's lit step: `lit-lift` lighter and its chroma moved toward `lit-hue` as a
## vector (as the shade's pull is), not its hue turned by an angle: a blue slate sits opposite
## summer's yellow lit hue, and turning it by an angle sends one variant to teal and the other to
## pink (h156 and h359 on one roof). Pure.
static func lit_step(lch: Vector3, shape: Dictionary) -> Vector3:
	var own := lch.y * PainterTones.LIT_CHROMA
	var pull := float(shape["lit-pull"]) * PainterTones.PULL_CHROMA
	var h := deg_to_rad(lch.z)
	var lh := deg_to_rad(float(shape["lit-hue"]))
	var ab := Vector2(own * cos(h) + pull * cos(lh), own * sin(h) + pull * sin(lh))
	return Vector3(
		minf(PainterTones.LIT_MAX_L, lch.x + float(shape["lit-lift"])),
		ab.length(),
		fposmod(rad_to_deg(ab.angle()), 360.0)
	)


## The ramp numbers of a building `family` in `mood` at `elevation`: the mood's, moved by the
## buildings' own (see the header). Pure.
static func shape_of(
	sheet: Dictionary, mood: String, elevation: float, family: String
) -> Dictionary:
	var num := func(prop: String) -> float: return PainterSheet.number(sheet, mood, prop, elevation)
	var shape := {
		"shade-hue": num.call("shade-hue"),
		"shade-pull": num.call("shade-pull"),
		"shade-depth": num.call("shade-depth"),
		"shade-keep": num.call("shade-keep"),
		"lit-hue": num.call("lit-hue"),
		"lit-pull": num.call("lit-pull") * num.call("building-lit"),
		"lit-lift": num.call("lit-lift") * num.call("building-lit"),
	}
	match family:
		"wall", "stone":
			var pull_share: String = "wall-pull" if family == "wall" else "stone-pull"
			shape["shade-hue"] = float(shape["shade-hue"]) + num.call("wall-shade-turn")
			shape["shade-pull"] = float(shape["shade-pull"]) * num.call(pull_share)
			shape["shade-depth"] = float(shape["shade-depth"]) + num.call("wall-shade-lift")
		"roof":
			shape["shade-pull"] = float(shape["shade-pull"]) * num.call("roof-pull")
			shape["shade-depth"] = float(shape["shade-depth"]) + num.call("roof-shade-lift")
		"timber":
			shape["shade-hue"] = float(shape["shade-hue"]) + num.call("timber-shade-turn")
			shape["shade-pull"] = float(shape["shade-pull"]) * num.call("timber-pull")
	shape["shade-hue"] = fposmod(float(shape["shade-hue"]), 360.0)
	shape["shade-depth"] = clampf(float(shape["shade-depth"]), 0.0, 1.0)
	return shape
