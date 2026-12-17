class_name LightTool
extends ToolDescriptor

## The Light tool: places the light sources that light an enclosed place's pools (a torch, a lamp,
## a hearth, a shaft of daylight). LightBrush does the gestures, LightEditor the edit, LightView the
## pools and the stand-in marks, LightToolPane the four kind tiles and Delete
## (docs/systems/lights.md). Its own rail entry in the Make run: a light is something added to the
## map, as water, buildings and fire are. Under an open-sky mood the pools are not read, so a light
## placed there shows only once the map's mood is enclosed; the pane's caption says so.

const ID := &"light"
const LABEL := "Light"


func _init() -> void:
	id = ID
	label = LABEL
	summary = "Light that pools in enclosed places."
	icon = "lantern"
	brush_mode = LightBrush
	shortcut = KEY_L
	contexts = AUTHORING
	help = [
		["Click (Light)", "Place the picked kind of light; hold to see its pool before letting go"],
		["Drag a light", "Move it; a torch near a wall hangs on the wall"],
		["Drag its ring", "Set how far it reaches"],
		["Delete (Light)", "Remove the picked light"],
		["Escape (Light)", "Drop a light being moved, or let the picked one go"],
	]


## The tool's mode on `brush`.
static func of(brush: BrushTool) -> LightBrush:
	return brush.mode_for(ToolRegistry.find(ID)) as LightBrush


func build_pane(_panel: AuthoringPanel) -> Control:
	return LightToolPane.new()


## The rows of the hint bar: what a press does where the pointer is (LightBrush.hint_rows).
func key_hints(brush: BrushTool) -> Array:
	return of(brush).hint_rows()


## The kind tiles set what a press places, or with a light picked change THAT light's kind (one
## history entry), and pick the tool again; Delete removes the picked light. The button, the tiles'
## caption and the picked tile follow the pick; the open-sky caption follows the mood.
func connect_pane(controller: AuthoringController, pane: Control) -> void:
	var light_pane := pane as LightToolPane
	if light_pane == null or controller.brush == null:
		return
	var mode := of(controller.brush)
	light_pane.select_kind(mode.kind)
	light_pane.kind_selected.connect(
		func(kind: String) -> void:
			var editor := controller.brush.editor
			if mode.picked >= 0 and editor != null:
				editor.lights.change_light(mode.picked, {"kind": kind})
			else:
				mode.kind = kind
			controller.pick_tool(ID)
	)
	light_pane.delete_requested.connect(
		func() -> void: mode.delete_picked(controller.brush.editor)
	)
	mode.picked_changed.connect(
		func(id: int) -> void:
			var editor := controller.brush.editor
			var r := editor.lights.record(id) if id >= 0 and editor != null else {}
			light_pane.show_picked(id, String(r.get("kind", mode.kind)))
	)
	light_pane.follow_sky(LightPoolField.shared())
