class_name SculptTool
extends ToolDescriptor

## The Sculpt tool: raises, smooths, flattens and tiers the document's own ground
## (SculptBrush; HeightEditor runs the strokes). Its pane is AuthoringPanel's four tiles. A
## dressed Blender map's ground is the GLB's, and an older map saved without a terrain section has
## fixed ground (TerraEditor.fixed_reason), so on both the tool is disabled with a tooltip saying
## why. It exists in play too, in the GM's Events pane (PlayEvents).

const ID := &"sculpt"
const LABEL := "Sculpt"
const UNAVAILABLE_TOOLTIP := "Sculpt: not on a Blender map, whose ground is the map file's"
## The pane's tiles: id (the HeightBrush operation), label, icon, tooltip.
const TILES: Array[Dictionary] = [
	{
		"op": HeightBrush.RAISE,
		"label": "Raise",
		"icon": "arrow-bar-up",
		"tooltip": "Raise a mound; hold Ctrl as you press to lower",
	},
	{
		"op": HeightBrush.SMOOTH,
		"label": "Smooth",
		"icon": "wave-sine",
		"tooltip": "Soften slopes, edges and faces (Shift with any tile)",
	},
	{
		"op": HeightBrush.FLATTEN,
		"label": "Flatten",
		"icon": "fold",
		"tooltip": "Level the ground to the height where you press",
	},
	{
		"op": HeightBrush.TIER,
		"label": "Tier",
		"icon": "stairs-up",
		"tooltip": "Build a rock-faced level one tier up; hold Ctrl as you press to cut one down",
	},
]
## The tile Soften (TerraSculpt.SOFTEN), one of the terrain core's (tiles()).
const SOFTEN_TILE := {
	"label": "Soften",
	"icon": "eraser",
	"tooltip": "Soften or take away what was sculpted, and lower hills, under the brush",
}
## Two-point Ramp / Slope tile (TerraSculpt.RAMP, kind 21).
const RAMP_TILE := {
	"label": "Ramp",
	"icon": "walk",
	"tooltip": "Drag two points to grade a walkable ramp between elevations (Shift+scroll: width)",
}
## Directional Cliff / Escarpment spline tile (TerraSculpt.CLIFF, kind 22).
const CLIFF_TILE := {
	"label": "Cliff",
	"icon": "landform-gorge",
	"tooltip": "Draw a cliff spline; Q / E flips the drop side, Shift+scroll sets width",
}
## Landform Stamp tile (TerraSculpt.STAMP: Knoll, Mesa, Crater, Ridge, Ravine).
const STAMP_TILE := {
	"label": "Stamp",
	"icon": "landform-hilltop",
	"tooltip":
	"Stamp a Knoll, Mesa, Crater, Ridge or Ravine; drag or Q / E rotates, Shift+scroll scales",
}
## Thermal & hydraulic Erosion brush tile (TerraSculpt.ERODE, kind 23).
const ERODE_TILE := {
	"label": "Erode",
	"icon": "ripple",
	"tooltip": "Relax steep slopes into natural talus scree and carve shallow hydraulic rills",
}

const TerraceTool := preload("res://utils/terraform/kinds/terrace/terrace_tool.gd")


## Every Sculpt tile, the pane's: TILES, then Terrace, Soften, Ramp, Cliff, Stamp and Erode.
static func all_tiles() -> Array[Dictionary]:
	var out: Array[Dictionary] = TILES.duplicate()
	out.append(TerraceTool.TILE.merged({"op": TerraSculpt.TERRACE}))
	out.append(SOFTEN_TILE.merged({"op": TerraSculpt.SOFTEN}))
	out.append(RAMP_TILE.merged({"op": TerraSculpt.RAMP}))
	out.append(CLIFF_TILE.merged({"op": TerraSculpt.CLIFF}))
	out.append(STAMP_TILE.merged({"op": TerraSculpt.STAMP}))
	out.append(ERODE_TILE.merged({"op": TerraSculpt.ERODE}))
	return out


func _init() -> void:
	id = ID
	label = LABEL
	summary = "Shape the ground."
	icon = "mountain"
	brush_mode = SculptBrush
	shortcut = KEY_T  # T for terrain
	contexts = AUTHORING | PLAY
	tabs = [
		{
			"id": ID,
			"label": "Terrain",
			"tool": ID,
			"tip": "Terrain: raise, smooth, tier, ramp and cliff brushes",
		},
		{
			"id": CaveTool.ID,
			"label": "Cave",
			"tool": CaveTool.ID,
			"tip": "Cave: carve cave mouths and overhangs into hillsides",
		},
	]
	unavailable_tooltip = UNAVAILABLE_TOOLTIP
	edits_ground = true
	help = [
		["Shift + Left Drag", "Smooth the ground (Sculpt, any brush tile)"],
		["Left Drag (Ramp)", "Grade a two-point ramp; Shift + scroll sets width"],
		[
			"Left Drag (Cliff)",
			"Draw a cliff spline; Q / E flips drop side, Shift + scroll sets width"
		],
		["Click / Drag (Stamp)", "Stamp a landform; drag or Q / E rotates, Shift + scroll scales"],
	]


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> SculptBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as SculptBrush


## Only where the ground is the document's.
func can_select(controller: AuthoringController) -> bool:
	return controller.editor != null and works_on(controller.editor)


func works_on(editor: AuthoringEditor) -> bool:
	return editor.can_sculpt() and ground_editable(editor)
