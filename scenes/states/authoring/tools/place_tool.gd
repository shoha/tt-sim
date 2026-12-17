class_name PlaceTool
extends ToolDescriptor

## The Place tool: sets one hero tree, rock or log where the author clicks (PlaceBrush; props
## are PropRows rows in AuthoredProps). Its pane is AuthoringPanel's species tiles, one group
## per palette biome; a tile picked there is the rule the next click places
## (AuthoringController._on_place_selected). Removing and resizing the prop under the cursor
## are in the help overlay's shared rows. On an enclosed map the pane shows only the enclosed
## places' groups, the map's own leading with its first piece picked (AuthoringPanel.offer_place,
## lead_biome), and a piece stands on a room's floor (PlaceBrush's header).

const ID := &"place"
## The label of the first tab (the tool itself stays Place: rail tooltip, key P, pane title).
const ADD_LABEL := "Add"


func _init() -> void:
	id = ID
	label = "Place"
	summary = "Set a hero tree, rock or log."
	icon = "map-pin"
	brush_mode = PlaceBrush
	shortcut = KEY_P
	# Thin / Clear is Place's erase mode: its own tool and brush, a tab of this one on the rail. The
	# first tab says "Add", not "Place": a card titled Place whose tab is also Place reads as the
	# same word twice.
	tabs = [
		{
			"id": ID,
			"label": ADD_LABEL,
			"tool": ID,
			"tip": "Add: set a hero tree, rock or log where you click",
		},
		{
			"id": ThinTool.ID,
			"label": "Thin / Clear",
			"tool": ThinTool.ID,
			"tip": "Thin / Clear: brush away trees and plants (Ctrl: clear the ground)",
		},
	]


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> PlaceBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as PlaceBrush


## The hint row on a map with a floor: what a press does where the pointer is (PlaceBrush
## .hint_rows). An open map keeps the base keys.
func key_hints(brush: BrushTool) -> Array:
	return of(brush).hint_rows()


## The enclosed place whose pieces lead the Place pane on `doc`: the palette biome under `root`
## tagged PaletteLibrary.ENCLOSED_TAG whose floor is the map's base surface, else the first one
## tagged, else "".
static func lead_biome(doc: MapDocument, root: String) -> String:
	var first := ""
	for entry in PaletteLibrary.biomes(root):
		if not PaletteLibrary.ENCLOSED_TAG in (entry.get("tags", []) as Array):
			continue
		var id := String(entry["id"])
		if doc != null and String(entry.get("ground_surface", "")) == doc.base_surface:
			return id
		if first == "":
			first = id
	return first
